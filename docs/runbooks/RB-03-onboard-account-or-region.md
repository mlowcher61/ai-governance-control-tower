# RB-03 Onboard an AWS account or Region

**Purpose.** Bring AI agents in a new AWS account or Region under governance: discovery, evaluation, change events
and (optionally) remediation.

**Trigger.** A team runs AI agents in an account or Region the control tower does not cover yet.

> **As built:** one installation governs **one AWS account** (`aigov_aws_account_id`), in **any number of Regions**.
> Change events come from the primary Region (`aigov_aws_region`) and from IAM (through us-east-1); other Regions are
> covered by the nightly assessment (detection within 24 hours instead of about a minute). Governing a second account
> from the same installation needs per-account role credentials, which are not built yet; use a second organization
> or installation, or extend the discovery scopes with per-scope credentials.
>
> **Remediation is for the primary Region.** The approved least-privilege policy that the IAM action attaches
> (stack `aigov-governance-roles`) is written for the stack's Region (logs, code bucket, workload identity there). Do
> not enable IAM remediation for agents in other Regions until that policy covers them; detection works everywhere.

## Preconditions

- AAP config as code has run once (`aap_config/README.md`), with the AWS bootstrap credential
  (`aigov_aws_bootstrap_credential`) able to deploy CloudFormation stacks in the account.
- You know the Regions where agents run (Amazon Bedrock AgentCore and Bedrock Agents are Regional).

## Steps: add a Region to the governed account

1. Add the Region to the discovery scope in `aap_config/vars/customer.yml`:

   ```yaml
   aigov_discovery_scopes:
     - name: primary
       provider: aws
       account_ref: "111122223333"
       regions: [us-west-1, us-east-2]
       platforms: [aws.bedrock_agentcore_runtime, aws.bedrock_agents_classic]
   ```

2. Run `ansible-playbook aap_config/configure_aap.yml` (it sets the scope on **Discover AI Agents**). The discovery
   role is an IAM role, so it already reads every Region.
3. Launch **Run Nightly Assessment** (or wait for 02:00 UTC).
4. Register the new agents: add owners and registrations to `inventory/registry/owners.yml` and
   `registrations.yml`, commit, sync the project, and launch **Load Governance Registry**. Unregistered agents get
   AIGOV-REG-001 (shadow agent) findings until then, which is the point.

## Steps: onboard the account (first installation, or moving to another account)

1. Set `aigov_aws_account_id` and `aigov_aws_region` in `customer.yml` and run `configure_aap.yml`. It creates the
   role credentials (*AI Governance - AWS Discovery Role*, *Remediation Role*, *Demo Reset Role*, *Evidence Writer
   Role*) with random external IDs that never leave AAP.
2. Launch **Deploy AWS Governance Roles**, then **Verify AWS Baseline** (least-privilege negative tests; must pass).
3. Tag the agent execution roles that remediation may change with **`aigov:managed=true`** (others are detected but
   never changed).
4. Change events: launch **Deploy AWS Event Plumbing** (checks CloudTrail, creates the EventBridge rules and the
   queue), then **Issue EDA Credentials**, set `aigov_eda_enabled: true` and run `configure_aap.yml` again (it creates
   the rulebook activation *AI Governance - AWS Change Events*).
5. Evidence: set `aigov_evidence_lock_mode` and `aigov_evidence_retention_days` in `customer.yml` (production:
   `COMPLIANCE`, 2555 days), run `configure_aap.yml`, then launch **Deploy Evidence Bucket**. `COMPLIANCE` cannot be
   undone or shortened, by anyone, for objects already written.
6. Database backups off the cluster: launch **Deploy Backup Bucket**, set `aigov_db_backup_offsite: true` in
   `customer.yml` and run `configure_aap.yml` (RB-11).
7. Launch **Run Nightly Assessment**, then register the agents (step 4 above).
8. Remediation stays off until RB-01.

## Verification

- The Discover AI Agents job reports each Region of the scope, with no `access_denied` scope errors; the *Inventory
  and Findings* dashboard lists the agents with their Region. (**Check Inventory** checks the four demo agents only:
  use it on the demo account.)
- For the primary Region: change a tag on an agent; the *Operations* dashboard shows the change event within about
  a minute (the Stage 3 test measured 56-77 s from an IAM change to the finding).

## Rollback

- Remove the Region from `aigov_discovery_scopes` and run `configure_aap.yml`. Its agents are then no longer
  refreshed and **not** marked missing (discovery marks agents missing only in the Regions it scans), so their
  findings stay open. Retiring agents from the inventory is not built as a job; prefer keeping the Region in scope
  until its agents are deleted in AWS (then discovery marks them missing).
- For an account: delete the stacks `aigov-events`, `aigov-events-iam-forwarder` (us-east-1) and
  `aigov-governance-roles` in CloudFormation. The evidence bucket keeps its locked objects until their retention ends.
  Delete `aigov-db-backups` only after moving the database to the new account's bucket: the bucket itself is kept
  (empty it and delete it by hand when its copies are no longer needed).

## Audit evidence

Discovery runs and scope results (AAP jobs, *Audit Explorer*), CloudFormation stack events, the registry commit, and
the Verify AWS Baseline job.

## Dry run

| Step | Where | Result |
|---|---|---|
| Account onboarding (roles, baseline, events, evidence) | mk6hb was rebuilt from config as code only (jobs 46-56, then T3.01 and T3.08) | Passed |
| Region scope through `aigov_discovery_scopes` (wired into config as code in T3.11) | Discovery scopes with several Regions are covered by the discovery role's design; a second Region was not run (the demo agents are in one Region) | Not run |
