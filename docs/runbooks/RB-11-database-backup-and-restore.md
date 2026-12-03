# RB-11 Database backup and restore

**Purpose.** Keep restorable copies of the governance database (inventory, findings, remediations, approvals and the
hash-chained audit trail), prove they restore, and recover the database when it is lost or damaged.

**Trigger.** Routine (daily backup, weekly drill), before a risky change (migrations, cluster upgrades), or a lost or
damaged database.

## What runs on its own

| Schedule | Job | What it does |
|---|---|---|
| Daily 01:30 UTC | **Back Up Governance Database** | `pg_dump` (custom format) into the volume `governance-db-backups` in the governance namespace, a SHA-256 file, a readability check, the audit position (the last audit event the backup contains, from the same snapshot), and a **full audit hash chain verification** (the hourly sweep checks only new events). Keeps the newest 14 (`aigov_db_backup_keep`). A broken chain fails the job and keeps the backup as evidence (RB-09) |
| Sundays 01:45 UTC | **Restore Governance Database** (drill) | Restores the newest backup into a scratch database, checks it, drops it. The live database is untouched |

> The backups stay in the cluster. They protect against data loss and damage, not against losing the cluster. In
> production, also copy the backup volume off the cluster, for example with **OpenShift API for Data Protection
> (OADP)**, and keep PostgreSQL on storage with snapshots.

## Preconditions

The AAP credential *OpenShift or Kubernetes API Bearer Token* (`aigov_openshift_credential`) on the two job
templates (config as code attaches it).

## Steps: back up now

Launch **Back Up Governance Database**. The artifacts give `backup_file`, `backup_bytes`, `backup_sha256`,
`backups_kept`, `audit_events`, `last_audit_id` and `audit_chain`.

## Steps: prove a backup restores (drill)

Launch **Restore Governance Database** (it asks for variables; the defaults run a drill of the newest backup):

```yaml
aigov_restore_mode: drill
aigov_restore_file: ""        # or a file name from a backup job, for example aigov-20261201T013000Z.dump
```

The drill checks that the SHA-256 matches, the archive restores without error, the database-level grants match the
live database (they are not in the archive, so they are copied), the audit chain is intact from the first event, and
the schema has migrations. It reports `restore_result: verified` with what the backup contains (audit events, the last
audit event and its time, schema version next to the live one, agents, findings), or refuses the backup.

## Steps: keep a read-only copy for an investigation (forensic)

For an audit-chain investigation (RB-09): `aigov_restore_mode: forensic` with the backup to inspect. The copy
`aigov_forensic_<time>` is kept, read-only, with no access for the Inventory API or Grafana; a broken chain is reported,
not refused; making the copy is audited (`db.forensic_copy`) in the live trail. Drop it by hand when the investigation
is closed.

## Steps: recover the live database (replace)

Use this only when the live database is lost or damaged, with the incident lead's agreement.

1. **Stop remediation** (RB-02) and disable the schedules, so nothing runs during the restore.
2. Pick the backup: the newest one whose drill passed (or run a drill on it now).
3. Launch **Restore Governance Database** with:

   ```yaml
   aigov_restore_mode: replace
   aigov_restore_file: aigov-20261201T013000Z.dump
   aigov_restore_confirm: replace aigov
   ```

   The job stops the Inventory API and Grafana, restores into a new database, runs the drill's checks, and only then
   **renames** the live database to `aigov_replaced_<time>` (it is kept, never dropped) and gives the restored copy the
   name `aigov`. It records a `db.restored` audit event in the restored database, and starts the Inventory API and
   Grafana again whatever happens. A failed check changes nothing.
4. If the Inventory API tokens were revoked (RB-09), launch **Issue API Tokens** first. Then launch **Apply Database
   Migrations** (needed when `schema_version` is older than `live_schema_version`), **Reconcile and Sweep** (chain
   check) and **Run Nightly Assessment** (the inventory catches up with AWS).
5. **Account for the gap.** Audit events written after the backup (after `last_audit_id`) are not in the restored
   database; they remain in `aigov_replaced_<time>`. Record the gap in the incident: the AAP job history shows every
   job that ran in that window. Enable the schedules and publish the remediation profile again (RB-01).

## Verification

- Drill: `restore_result: verified`, `chain: intact`.
- Replace: the job reports `replaced`; Reconcile and Sweep succeeds with an intact chain; the dashboards show data
  and the nightly assessment succeeds (on the demo account, **Check Inventory** also passes).

## Rollback (undo a replace)

The previous database is kept. A database administrator swaps the names back in the database pod, with the Inventory
API and Grafana scaled to zero:

```bash
oc -n ai-governance scale deployment/governance-api deployment/grafana --replicas=0
oc -n ai-governance exec -it governance-db-0 -- psql -d postgres \
  -c 'ALTER DATABASE aigov RENAME TO aigov_restored_<time>' \
  -c 'ALTER DATABASE "aigov_replaced_<time>" RENAME TO aigov'
oc -n ai-governance scale deployment/governance-api deployment/grafana --replicas=1
```

Drop a kept database only when the incident is closed and its contents are no longer needed as evidence.

## Audit evidence

The backup jobs (file, SHA-256, audit position, chain status), the drill jobs, the restore job, the `db.restored`
audit event, and the kept `aigov_replaced_<time>` database.

## Dry run

| Step | Where | Result |
|---|---|---|
| Backup, retention, drill, replace after later activity, undo-ready rename, database grants kept | Local PostgreSQL 16 with all migrations (T3.11) | Passed |
| Refusals: wrong confirmation, checksum mismatch, broken audit chain (drill and backup) | Local PostgreSQL 16 (T3.11) | Passed |
| Backup (full chain intact, 878 events) and drill on the live cluster; replace refused without the confirmation | mk6hb, jobs 1252, 1254, 1256 | Passed |
| Replace on the live cluster | Not run on mk6hb (disruptive); the same script and checks as the local test | Not run |
