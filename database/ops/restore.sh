#!/bin/bash
# Restore the governance database from a backup made by backup.sh (task T3.11, runbook RB-11).
#
#   RESTORE_MODE=drill    (default) restore into a scratch database, verify it, drop it. The live database is untouched.
#   RESTORE_MODE=replace  restore into a new database, verify it, then swap names: the live database is RENAMED (kept,
#                         as <db>_replaced_<time>), never dropped, and the restored one takes its name. Requires
#                         RESTORE_CONFIRM="replace <db>". Stop the database clients first (the restore job does).
#   RESTORE_MODE=forensic restore into <db>_forensic_<time> and KEEP it, read-only, reachable only by the database
#                         administrator (no grants for the API or Grafana), to compare rows during an investigation
#                         (runbook RB-09). A broken chain is reported, not refused: inspecting it is the point. Drop the
#                         database by hand when the investigation is closed.
#
# Verification (both modes): the SHA-256 file matches, the archive restores without error, the live database's
# database-level grants are copied (they are not in the archive), the audit hash chain of the restored copy is intact
# from the first event (aigov.verify_audit_chain(0)), and the schema has migrations (the version is reported next to the
# live one: run Apply Database Migrations after a replace when the backup is older).
# Connection: libpq variables as the database administrator (PGDATABASE = the live database name).
# Env: BACKUP_DIR (default /backups), RESTORE_FILE (default: the newest backup), RESTORE_ACTOR (who started it),
# RESTORE_DISCARD_FILE=yes (a copy fetched from the backup bucket: remove it and its SHA-256 file afterwards).
# Last line, read by the job: AIGOV_RESTORE mode=... file=... chain=intact|broken audit_events=<n> last_audit_id=<n>
#                             last_audit_at=<time> schema_version=<V###> agents=<n> findings=<n> [replaced_db=<name>]
set -euo pipefail
dir=${BACKUP_DIR:-/backups}
mode=${RESTORE_MODE:-drill}
live=${PGDATABASE:?PGDATABASE is the live database name}
actor=${RESTORE_ACTOR:-unknown}
stamp=$(date -u +%Y%m%dT%H%M%SZ)
q() { psql -X -v ON_ERROR_STOP=1 -qtA "$@"; }

case "$mode" in
  drill) target="${live}_restore_check" ;;
  replace)
    [[ "${RESTORE_CONFIRM:-}" == "replace ${live}" ]] || { echo "ERROR: set RESTORE_CONFIRM=\"replace ${live}\" to replace the live database" >&2; exit 2; }
    target="${live}_restore_${stamp}" ;;
  forensic) target="${live}_forensic_${stamp}" ;;
  *) echo "ERROR: RESTORE_MODE must be drill, replace or forensic" >&2; exit 2 ;;
esac

file=${RESTORE_FILE:-$(ls -1t "$dir/${live}"-*.dump 2>/dev/null | head -1 | xargs -r basename)}
# A copy fetched from the backup bucket is staged only for this restore: removed afterwards, whatever happens
discard() {
  if [[ "${RESTORE_DISCARD_FILE:-no}" == "yes" && "$file" =~ ^[A-Za-z0-9_.-]+\.dump$ ]]; then
    rm -f "$dir/$file" "$dir/$file.sha256" && echo "removed the staged copy $file" >&2
  fi
  return 0
}
trap discard EXIT
[[ -n "$file" && "$file" =~ ^[A-Za-z0-9_.-]+\.dump$ && -f "$dir/$file" ]] || { echo "ERROR: backup '$file' not found in $dir" >&2; exit 3; }
(cd "$dir" && sha256sum --check --quiet "$file.sha256") || { echo "ERROR: $file does not match its SHA-256 file" >&2; exit 4; }
echo "restoring $file into $target (mode $mode)"

# A failed check drops the scratch copy; the live database is never touched before the swap
cleanup() { [[ "${swapped:-no}" == "yes" ]] || q -d postgres -c "DROP DATABASE IF EXISTS \"$target\"" || true; discard; }
trap cleanup EXIT
owner=$(q -d postgres -c "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = '$live'")
q -d postgres -c "DROP DATABASE IF EXISTS \"$target\"" -c "CREATE DATABASE \"$target\" OWNER \"${owner:-postgres}\""
pg_restore --exit-on-error --no-password --dbname="$target" "$dir/$file"

# Database-level grants are not in the archive (pg_dump without --create): copy the live database's, so the restored
# copy keeps the bootstrap hardening (no PUBLIC access, CONNECT only for the API and Grafana roles). A forensic copy gets
# no grants at all: only the administrator reaches it.
if [[ "$mode" == "forensic" ]]; then
  q -d postgres -c "REVOKE ALL ON DATABASE \"$target\" FROM PUBLIC" \
               -c "ALTER DATABASE \"$target\" SET default_transaction_read_only = on"
elif [[ -n "$(q -d postgres -c "SELECT datacl FROM pg_database WHERE datname = '$live' AND datacl IS NOT NULL")" ]]; then
  q -d postgres -c "REVOKE ALL ON DATABASE \"$target\" FROM PUBLIC"
  q -d postgres -c "SELECT format('GRANT %s ON DATABASE %I TO %s', a.privilege_type, '$target',
                      CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE quote_ident(pg_get_userbyid(a.grantee)) END)
                    FROM pg_database d, aclexplode(d.datacl) a WHERE d.datname = '$live' AND a.grantee <> d.datdba" |
    while read -r grant; do q -d postgres -c "$grant"; done
fi
acl_of() { q -d postgres -c "SELECT coalesce(string_agg(DISTINCT pg_get_userbyid(a.grantee) || ':' || a.privilege_type, ',' ORDER BY
           pg_get_userbyid(a.grantee) || ':' || a.privilege_type), 'default') FROM pg_database d LEFT JOIN LATERAL aclexplode(d.datacl) a
           ON a.grantee <> d.datdba WHERE d.datname = '$1'"; }
if [[ "$mode" != "forensic" ]]; then
  [[ "$(acl_of "$target")" == "$(acl_of "$live")" ]] || { echo "ERROR: the restored database's grants differ from the live database's" >&2; exit 6; }
fi

broken=$(q -d "$target" -c "SELECT count(*) FROM aigov.verify_audit_chain(0)")
chain=$([[ "$broken" == "0" ]] && echo intact || echo broken)
read -r events last_id last_at <<< "$(q -d "$target" -F ' ' -c "SELECT count(*), coalesce(max(id), 0),
  coalesce(to_char(max(occurred_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'), '-') FROM aigov.audit_events")"
version=$(q -d "$target" -c "SELECT coalesce(max(version), '-') FROM aigov.schema_migrations")
live_version=$(q -d "$live" -c "SELECT coalesce(max(version), '-') FROM aigov.schema_migrations" 2>/dev/null || echo "-")
agents=$(q -d "$target" -c "SELECT count(*) FROM aigov.ai_agents")
findings=$(q -d "$target" -c "SELECT count(*) FROM aigov.findings")
facts="file=$file chain=$chain audit_events=$events last_audit_id=$last_id last_audit_at=$last_at schema_version=$version live_schema_version=$live_version agents=$agents findings=$findings"
if [[ "$mode" == "forensic" ]]; then
  swapped=yes   # keep it
  # a forensic copy is access to evidence: record who made which copy, in the live audit trail
  q -d "$live" -c "SELECT aigov.audit('db.forensic_copy', 'human', '$(printf '%s' "$actor" | tr -cd 'A-Za-z0-9@._-')', 'db',
    details => jsonb_build_object('backup', '$file', 'database', '$target', 'chain', '$chain', 'last_audit_id', $last_id))" > /dev/null
  echo "AIGOV_RESTORE mode=forensic result=kept $facts forensic_db=$target"
  exit 0
fi
[[ "$chain" == "intact" && "$version" != "-" ]] || { echo "AIGOV_RESTORE mode=$mode result=refused $facts"; exit 5; }

if [[ "$mode" == "drill" ]]; then
  echo "AIGOV_RESTORE mode=drill result=verified $facts"
  exit 0
fi

# replace: keep the current database under a new name, give the restored copy the live name, record the restore
replaced="${live}_replaced_${stamp}"
q -d postgres -c "SELECT count(pg_terminate_backend(pid)) FROM pg_stat_activity WHERE datname = '$live' AND pid <> pg_backend_pid()" > /dev/null
q -d postgres -c "ALTER DATABASE \"$live\" RENAME TO \"$replaced\"" -c "ALTER DATABASE \"$target\" RENAME TO \"$live\""
swapped=yes
q -d "$live" -c "SELECT aigov.audit('db.restored', 'human', '$(printf '%s' "$actor" | tr -cd 'A-Za-z0-9@._-')', 'db',
  details => jsonb_build_object('backup', '$file', 'replaced_database', '$replaced', 'restored_last_audit_id', $last_id,
                                'note', 'audit events written after the backup are not in this database; see $replaced'))" > /dev/null
echo "AIGOV_RESTORE mode=replace result=replaced $facts replaced_db=$replaced"
