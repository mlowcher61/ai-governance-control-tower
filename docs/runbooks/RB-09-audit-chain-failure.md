# RB-09 Audit chain verification failure

**Purpose.** Respond to evidence that the audit trail was altered. Every audit event carries the hash of the one
before it; a broken link means a row was changed or removed outside the application. **Treat it as a security
incident.**

**Trigger / symptoms.**
- **Reconcile and Sweep** (hourly) fails with a broken chain: its artifacts give `chain_status: broken`; the failure
  message and the ServiceNow incident it opens or updates give the first broken event ID and the reason
  (`prev_hash does not match the previous row`, or a row whose content no longer matches its hash). It also writes an
  `audit.chain_broken` event. The hourly check covers the events written since its last intact check.
- **Back Up Governance Database** (daily) fails with `the audit hash chain is broken at event <ID>`: it verifies the
  **whole** chain, so it also catches a change to an older row the hourly check no longer re-reads.

## Preconditions

- Open a security incident and name an incident lead. Keep everything below in the incident record.
- **Never edit or delete audit rows to "repair" the chain.** The chain cannot be re-anchored by any tool, by design.

## Steps

1. **Record the facts**: the failed Reconcile and Sweep job ID, the broken event ID and the reason.
2. **Preserve the evidence now.** Launch **Back Up Governance Database**. The backup captures the database as it is,
   including the altered row; note its file name and SHA-256 from the job artifacts. Each new backup deletes the
   oldest beyond `aigov_db_backup_keep` (14): copy the backups off the cluster now, or raise `aigov_db_backup_keep`
   in `customer.yml` (then `configure_aap.yml`), before more backups run and remove the last intact one.
3. **Freeze writes**, so nothing else changes while you investigate:
   - set `aigov_schedules_enabled: false` in `customer.yml` and run `configure_aap.yml` (or disable the schedules in
     **Automation Execution → Schedules**);
   - disable the rulebook activation *AI Governance - AWS Change Events*;
   - **revoke every Inventory API token**: launch **Deploy Platform Services** with
     `aigov_rotate_api_jwt_secret: true`. Do **not** run Issue API Tokens yet. All jobs that write through the API now
     fail; Grafana keeps reading (it uses its own read-only database role), so the dashboards stay available.
4. **Find the last intact backup.** Launch **Restore Governance Database** (drill) for the newest backups in turn:

   ```yaml
   aigov_restore_mode: drill
   aigov_restore_file: aigov-20261130T013000Z.dump
   ```

   The drill reports `chain: intact` or refuses the backup (`broken`), with the last audit event it contains. The
   newest intact backup whose `last_audit_id` is at or after the broken event holds the original row.
5. **Investigate** with the database administrator: who had database superuser or pod access around the time of the
   broken event (OpenShift audit log: `oc exec` or `oc rsh` into `governance-db`; PostgreSQL logs). To compare rows,
   restore the intact backup into a separate database by hand (`pg_restore` in the database pod) and compare the
   broken event with the original.
6. **Recover**, as decided by the incident lead and the governance owner:
   - **restore the last intact backup** (RB-11, `replace`, steps 1 to 3 only; the tokens are still revoked, so do
     step 7 below before RB-11's step 4). The current database is kept as `aigov_replaced_<time>` for the
     investigation; events written after the backup stay there and are accounted for in the incident record (the AAP
     job history shows what ran in that window);
   - continuing on the broken chain is not an option: Reconcile and Sweep keeps reporting the break.
7. **Resume**: launch **Issue API Tokens** first, then (after a restore) **Apply Database Migrations**; enable the
   activation and the schedules again, and launch **Reconcile and Sweep** and **Run Nightly Assessment**.

## Verification

- Reconcile and Sweep succeeds with `chain_status: intact`, and the next backup reports `audit_chain: intact`.
- **Issue API Tokens** passes its own checks (each token reaches its database role).

## Rollback

A `replace` restore keeps the previous database (RB-11 describes how to swap back).

## Audit evidence

The failed and the passing Reconcile and Sweep jobs, the `audit.chain_broken` and `db.restored` events, the backup
files with their SHA-256, the drill results, the kept `aigov_replaced_<time>` database, and the incident record.

## Dry run

| Step | Where | Result |
|---|---|---|
| A changed audit row is detected (F-19) | SQL tests (`database/tests`); not done on the live database by policy | Passed |
| A backup with a broken chain is refused by the drill; the backup's full check reports the broken event | Local PostgreSQL 16 (T3.11) | Passed |
| Token revocation (`aigov_rotate_api_jwt_secret`): an API job gets HTTP 401; Issue API Tokens; the job works again | mk6hb, jobs 1267, 1269, 1271, 1272 | Passed |
