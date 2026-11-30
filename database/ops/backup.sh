#!/bin/bash
# Back up the governance database (task T3.11, runbook RB-11): pg_dump in custom format into BACKUP_DIR, a SHA-256 file
# next to it, a readability check (pg_restore --list), then keep only the newest BACKUP_KEEP backups.
#
# Connection: libpq variables (PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD); run as the database administrator so
# every object is readable. Env: BACKUP_DIR (default /backups), BACKUP_KEEP (default 14).
# It also verifies the WHOLE audit hash chain in the same snapshot (the hourly sweep checks only new events), and exits 6
# after writing the backup when the chain is broken: the backup is kept as evidence (runbook RB-09).
# Last line, read by the job:
#   AIGOV_BACKUP file=<name> bytes=<n> sha256=<hex> kept=<n> audit_events=<n> last_audit_id=<n> chain=intact|broken
set -euo pipefail
dir=${BACKUP_DIR:-/backups}
keep=${BACKUP_KEEP:-14}
[[ "$keep" =~ ^[1-9][0-9]*$ ]] || { echo "ERROR: BACKUP_KEEP must be a positive number" >&2; exit 2; }
name="${PGDATABASE}-$(date -u +%Y%m%dT%H%M%SZ).dump"

# One snapshot for the dump and the audit position, so the reported last audit event is exactly the last one in the
# backup (a restore of it loses every event after that ID).
coproc SNAP { psql -X -v ON_ERROR_STOP=1 -qtA -F ' '; }
echo "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SELECT pg_export_snapshot();" >&"${SNAP[1]}"
read -r snapshot <&"${SNAP[0]}"
echo "SELECT count(*), coalesce(max(id), 0) FROM aigov.audit_events;" >&"${SNAP[1]}"
read -r events last_id <&"${SNAP[0]}"
echo "SELECT coalesce(min(broken_id)::text, 'none') FROM aigov.verify_audit_chain(0);" >&"${SNAP[1]}"
read -r broken_id <&"${SNAP[0]}"
pg_dump --format=custom --no-password --snapshot="$snapshot" --file="$dir/$name.part"
echo "COMMIT;" >&"${SNAP[1]}"
exec {SNAP[1]}>&-
wait "$SNAP_PID" || true
mv "$dir/$name.part" "$dir/$name"
pg_restore --list "$dir/$name" > /dev/null
sum=$(sha256sum "$dir/$name" | cut -d' ' -f1)
echo "$sum  $name" > "$dir/$name.sha256"
bytes=$(stat -c %s "$dir/$name")

toc=$(pg_restore --list "$dir/$name" | grep -c 'TABLE DATA aigov audit_events' || true)
[[ "$toc" == "1" ]] || { echo "ERROR: the backup has no audit_events data" >&2; exit 3; }

ls -1t "$dir/${PGDATABASE}"-*.dump | tail -n +$((keep + 1)) | while read -r old; do rm -f "$old" "$old.sha256"; done
kept=$(ls -1 "$dir/${PGDATABASE}"-*.dump | wc -l)
echo "backups now in $dir:"; ls -1t "$dir/${PGDATABASE}"-*.dump | xargs -n1 basename
chain=$([[ "$broken_id" == "none" ]] && echo intact || echo broken)
echo "AIGOV_BACKUP file=$name bytes=$bytes sha256=$sum kept=$kept audit_events=$events last_audit_id=$last_id chain=$chain broken_id=$broken_id"
if [[ "$chain" == "broken" ]]; then
  echo "ERROR: the audit hash chain is broken at event $broken_id; the backup is kept as evidence (runbook RB-09)" >&2
  exit 6
fi
