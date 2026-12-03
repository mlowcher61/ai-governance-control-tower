# RB-11 Database backup and restore

**Purpose.** Keep restorable copies of the governance database (inventory, findings, remediations, approvals and the
hash-chained audit trail), prove they restore, and recover the database when it is lost or damaged.

**Trigger.** Routine (daily backup, weekly drill), before a risky change (migrations, cluster upgrades), or a lost or
damaged database or cluster.

## What runs on its own

| Schedule | Job | What it does |
|---|---|---|
| Daily 01:30 UTC | **Back Up Governance Database** | `pg_dump` (custom format) into the volume `governance-db-backups` in the governance namespace, a SHA-256 file, a readability check, the audit position (the last audit event the backup contains, from the same snapshot), and a **full audit hash chain verification** (the hourly sweep checks only new events). Keeps the newest 5 (`aigov_db_backup_keep`). A broken chain fails the job and keeps the backup as evidence (RB-09). With the off-cluster copy set up, it also uploads the backup to S3 and checks the copy (below) |
| Sundays 01:45 UTC | **Restore Governance Database** (drill) | Restores the newest backup in the cluster into a scratch database, checks it, drops it. The live database is untouched |

## The off-cluster copy

The backups in the cluster protect against data loss and damage, not against losing the cluster. With
`aigov_db_backup_offsite: true`, every backup is also copied to an S3 bucket in the governed AWS account:

- **Bucket** `aigov-db-backups-<account>-<region>` (stack `aigov-db-backups`): versioned, encrypted (SSE-S3), public
  access blocked, TLS only. S3 deletes each copy after `aigov_db_backup_offsite_retention_days` (**5**), so the S3
  copies reach back as far as the 5 backups in the cluster. The bucket is kept if the stack is deleted.
- **Write-only uploads.** The backup job uploads with the role `AIGovBackupWriterRole`, which can add copies but never
  read, list or delete them, or change the bucket's policy, versioning or lifecycle. Every backup proves it: after the
  upload the job checks the copy is whole (size, and the SHA-256 recorded with it) and that the writer role is
  **refused** when it tries to read the copy back. A failed copy fails the job; the backup in the cluster stands.
- **Reading a copy** needs the AWS bootstrap credential (*Restore Governance Database* with
  `aigov_restore_source: offsite`) or an AWS administrator. The backup job also holds the bootstrap credential, to
  assume the writer role and to check the copy, so the write-only role limits what the upload itself can do; it does
  not protect the copies from someone who has the bootstrap credential. In production, keep the bootstrap identity
  narrow and its key rotated (RB-10), and consider longer retention or a second account for the copies.

## Preconditions

The AAP credential *OpenShift or Kubernetes API Bearer Token* (`aigov_openshift_credential`) on the two job
templates (config as code attaches it). For the off-cluster copy, the AWS bootstrap credential
(`aigov_aws_bootstrap_credential`), which deploys the bucket.

## Steps: set up the off-cluster copy (once)

1. Run `configure_aap.yml` (it creates the credential *AI Governance - AWS Backup Writer Role*, with a random external
   ID that never leaves AAP, and the job **Deploy Backup Bucket**).
2. Launch **Deploy Backup Bucket**. It creates the bucket and the writer role, with the retention from
   `aigov_db_backup_offsite_retention_days` (5).
3. Set `aigov_db_backup_offsite: true` in `customer.yml` and run `configure_aap.yml` again: Back Up Governance Database
   gets the bootstrap and writer credentials, Restore Governance Database the bootstrap credential.
4. Launch **Back Up Governance Database**: `offsite_status: uploaded` and the copy's `offsite_uri`.

To change the retention, change `aigov_db_backup_offsite_retention_days`, run `configure_aap.yml`, then launch
**Deploy Backup Bucket** again.

## Steps: back up now

Launch **Back Up Governance Database**. The artifacts give `backup_file`, `backup_bytes`, `backup_sha256`,
`backups_kept`, `audit_events`, `last_audit_id`, `audit_chain`, and `offsite_status` (`uploaded`, `failed` or
`not_configured`) with `offsite_uri`.

## Steps: prove a backup restores (drill)

Launch **Restore Governance Database** (it asks for variables; the defaults run a drill of the newest backup):

```yaml
aigov_restore_mode: drill
aigov_restore_source: cluster # or offsite: the copy in S3
aigov_restore_file: ""        # or a file name from a backup job, for example aigov-20261201T013000Z.dump
```

With `aigov_restore_source: offsite` the job downloads the copy (by default the newest in the bucket), checks it
against the SHA-256 recorded at upload, stages it in the backup volume as `offsite-<file>`, restores it, and removes the
staged file afterwards. Run an off-cluster drill now and then: it proves the copies you would need after losing the
cluster actually restore.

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

   **If the cluster or the backup volume is lost**, first rebuild the platform: **Deploy Platform Services** (a new,
   empty database and backup volume) and **Apply Database Migrations**. Then launch the restore with
   `aigov_restore_source: offsite` (and `aigov_restore_file: ""` for the newest copy). The empty new database is the
   one kept as `aigov_replaced_<time>`. If AAP was rebuilt too, `configure_aap.yml` gives the writer role credential a
   new external ID: launch **Deploy Backup Bucket** before the next backup.
4. If the Inventory API tokens were revoked (RB-09), launch **Issue API Tokens** first. Then launch **Apply Database
   Migrations** (needed when `schema_version` is older than `live_schema_version`), **Reconcile and Sweep** (chain
   check) and **Run Nightly Assessment** (the inventory catches up with AWS).
5. **Account for the gap.** Audit events written after the backup (after `last_audit_id`) are not in the restored
   database; they remain in `aigov_replaced_<time>` (after losing the cluster, they are lost with it). Record the gap
   in the incident: the AAP job history shows every job that ran in that window. Enable the schedules and publish the
   remediation profile again (RB-01).

## Verification

- Drill: `restore_result: verified`, `chain: intact`; from S3 also `restore_source: offsite` and the `source_uri`.
- Off-cluster copy: each backup reports `offsite_status: uploaded`; its log shows *Check the copy is whole* and *Check
  the writer role is write-only* passed.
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

The backup jobs (file, SHA-256, audit position, chain status, the S3 copy and its checks), the drill jobs, the
restore job (with the S3 copy it used), the `db.restored` audit event, the kept `aigov_replaced_<time>` database, and
the S3 objects with their recorded SHA-256 (versioned).

## Dry run

| Step | Where | Result |
|---|---|---|
| Backup, retention, drill, replace after later activity, undo-ready rename, database grants kept | Local PostgreSQL 16 with all migrations (T3.11) | Passed |
| Refusals: wrong confirmation, checksum mismatch, broken audit chain (drill and backup) | Local PostgreSQL 16 (T3.11) | Passed |
| Backup (full chain intact, 878 events) and drill on the live cluster; replace refused without the confirmation | mk6hb, jobs 1252, 1254, 1256 | Passed |
| Replace on the live cluster | Not run on mk6hb (disruptive); the same script and checks as the local test. Skipped again in the walkthrough, by decision | Not run |
| Deploy Backup Bucket; first off-cluster copy (`offsite_status: uploaded`, 5 kept) | mk6hb, jobs 2331, 2334 (walkthrough) | Passed |
| Every backup proves the copy: whole (size and SHA-256), and the writer role refused reading it back (HTTP 403) | mk6hb, job 2342 | Passed |
| Drill from the off-cluster copy (newest copy, `verified`, chain intact, 1,342 events), staged file removed; the in-cluster drill still takes the newest cluster backup | mk6hb, jobs 2350, 2352 | Passed |
| A staged copy that does not match its SHA-256 is refused and still removed; backups never rotate a staged copy; a cluster backup is never removed | Local PostgreSQL 16 (walkthrough) | Passed |
| Replace from the off-cluster copy after losing the cluster | Not run (needs a lost cluster); the same fetch as the S3 drill and the same replace as the local test | Not run |
