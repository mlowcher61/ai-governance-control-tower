# RB-01 Enable remediation for an account

**Purpose.** Switch an AWS account from *detection only* (the committed default: findings, no changes) to
**enforced remediation**: WF-02 may plan, and after a human approval execute, the catalog actions for that account.

**Trigger.** The governance board approves remediation for the account (record the decision in your change ticket).

## Preconditions

- The governance roles stack is deployed in the account and **Verify AWS Baseline** passes (RB-03).
- The agents' execution roles that may be changed carry the tag **`aigov:managed=true`**. The remediation role
  can change only roles with that tag; others fail safely at Execute.
- The approvers are listed in `ao_workflows/config/approvers.yml` (AAP user names; the default is `admin` only), each
  has signed in to AO once, and **Apply AO Workflows** ran after that. Otherwise any authorized AO user can approve.
  The approver must not be the agent's owner (enforced when the approval is recorded).
- ServiceNow notifications, if wanted: `aigov_servicenow_instance` in `customer.yml` is applied when the credential
  *AI Governance - ServiceNow* is first created; later changes are made in that AAP credential.

## Steps

1. **Review the profile.** Remediation settings are switched by a reviewed *profile*, never by editing the committed
   default (a policy test keeps `policies/data/governance/config/data.json` at detection only):

   | Profile | File | Automatic actions |
   |---|---|---|
   | `production` | `policies/overlays/production/remediation.json` | **None**: every action waits for an approval |
   | `demo` | `policies/overlays/demo/remediation.json` | Governance tags only (low impact, reversible) |

   To change a profile (for example the cooldown), open a pull request and have the governance owner review it.
   Protect `policies/` with a `CODEOWNERS` entry and branch protection that requires the governance owner's review.
2. **Start with a dry run (recommended for a week).** Launch **Publish Governance Policies** with:

   ```yaml
   aigov_policy_profile: production
   aigov_remediation_mode: dry_run
   aigov_remediation_allowed_accounts: ["111122223333"]   # optional; default is aigov_aws_account_id
   ```

   In `dry_run`, WF-02 plans every remediation, records it as simulated (`skipped`), and changes nothing in AWS.
   WF-02 starts on its own only for **new or worsened** violations (change events, WF-03); for findings that were
   already open, launch **Trigger Remediation Workflows** with `aigov_finding_ids: [<ID>, <ID>]`. Review the planned
   changes in the **Operations** dashboard (remediation funnel) with the agent owners.
3. **Enforce.** Launch **Publish Governance Policies** again with `aigov_policy_profile: production` (mode
   `enforce` is the default).
4. Read the last line of the Publish job. It is read back from the live OPA server, for example:
   `Published governance policies 7dff28b (profile production: remediation enabled, mode enforce, accounts 111122223333)`.

> **Publishing always sets the profile you give it.** The job template's default is `default` (detection only). When
> you later publish a policy change (RB-04) or reset the demo (RB-12), pass the profile that should stay live.

## Verification

- The Publish job's last line shows `remediation enabled, mode enforce` and the right accounts.
- Take an open finding's ID (see "Finding IDs" in the [conventions](README.md#conventions)), launch **Get Finding
  Context** with `aigov_finding_id: <ID>` to read its `governance_run_id`, then launch **Plan Remediation** with a
  preview, which records nothing:

  ```yaml
  aigov_finding_id: <finding UUID>
  aigov_governance_run_id: <the governance_run_id Get Finding Context reported>
  aigov_plan_preview: true
  ```

  With `production`, the route is **`approval`** (never `auto`). A finding in another account gives `halt`
  (`denied`).

## Rollback

Publish with `aigov_policy_profile: default` (RB-02). Remediations already approved are then refused by Execute,
which asks OPA again before changing anything.

## Audit evidence

- The Publish job: bundle revision (the Git commit), profile, and the live settings it read back.
- Git history of `policies/overlays/<profile>/remediation.json` and its pull request review.
- Every remediation record stores OPA's authorization decision with the bundle revision it was made under.

## Dry run

| Step | Where | Result |
|---|---|---|
| Plan preview with the demo profile (route `approval`, nothing recorded) | mk6hb, job 1230 | Passed |
| Publish through the generic profile path (`demo`), read back from the live OPA | mk6hb, job 1266 | Passed |
| The `production` overlay | Contract tests (replaces every setting; runs nothing automatically) | Passed |
| Publish `production` live; a Plan preview of a governance-tags fix (automatic under `demo`) routes to `approval` with "action is not on the auto-remediation list"; publish `demo` back | mk6hb, jobs 1669, 1671, 1673 (walkthrough) | Passed |
