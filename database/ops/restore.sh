#!/bin/bash
# Restore the governance database from a backup made by backup.sh (task T3.11, runbook RB-11).
#
#   RESTORE_MODE=drill    (default) restore into a scratch database, verify it, drop it. The live database is untouched.
#   RESTORE_MODE=replace  restore into a new database, verify it, then swap names: the live database is RENAMED (kept,
#                         as <db>_replaced_<time>), never dropped, and the restored one takes its name. Requires
#                         RESTORE_CONFIRM="replace <db>". Stop the database clients first (the restore job does).
#
# Verification (both modes): the SHA-256 file matches, the archive restores without error, the audit hash chain of the
# restored copy is intact from the first event (aigov.verify_audit_chain(0)), and the schema has migrations.
# Connection: libpq variables as the database administrator (PGDATABASE = the live database name).
# Env: BACKUP_DIR (default /backups), RESTORE_FILE (default: the newest backup), RESTORE_ACTOR (who started it).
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
  *) echo "ERROR: RESTORE_MODE must be drill or replace" >&2; exit 2 ;;
esac

file=${RESTORE_FILE:-$(ls -1t "$dir/${live}"-*.dump 2>/dev/null | head -1 | xargs -r basename)}
[[ -n "$file" && "$file" =~ ^[A-Za-z0-9_.-]+\.dump$ && -f "$dir/$file" ]] || { echo "ERROR: backup '$file' not found in $dir" >&2; exit 3; }
(cd "$dir" && sha256sum --check --quiet "$file.sha256") || { echo "ERROR: $file does not match its SHA-256 file" >&2; exit 4; }
echo "restoring $file into $target (mode $mode)"

# A failed check drops the scratch copy; the live database is never touched before the swap
cleanup() { [[ "${swapped:-no}" == "yes" ]] || q -d postgres -c "DROP DATABASE IF EXISTS \"$target\"" || true; }
trap cleanup EXIT
owner=$(q -d postgres -c "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = '$live'")
q -d postgres -c "DROP DATABASE IF EXISTS \"$target\"" -c "CREATE DATABASE \"$target\" OWNER \"${owner:-postgres}\""
pg_restore --exit-on-error --no-password --dbname="$target" "$dir/$file"

broken=$(q -d "$target" -c "SELECT count(*) FROM aigov.verify_audit_chain(0)")
chain=$([[ "$broken" == "0" ]] && echo intact || echo broken)
read -r events last_id last_at <<< "$(q -d "$target" -F ' ' -c "SELECT count(*), coalesce(max(id), 0),
  coalesce(to_char(max(occurred_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'), '-') FROM aigov.audit_events")"
version=$(q -d "$target" -c "SELECT coalesce(max(version), '-') FROM aigov.schema_migrations")
agents=$(q -d "$target" -c "SELECT count(*) FROM aigov.ai_agents")
findings=$(q -d "$target" -c "SELECT count(*) FROM aigov.findings")
facts="file=$file chain=$chain audit_events=$events last_audit_id=$last_id last_audit_at=$last_at schema_version=$version agents=$agents findings=$findings"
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
