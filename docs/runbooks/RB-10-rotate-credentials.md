# RB-10 Rotate credentials

**Purpose.** Replace a secret on schedule or after a suspected exposure, without breaking the automation.

**Trigger.** A rotation date, a person with access leaving, or a secret that may have been exposed (then rotate
first, investigate after).

## Preconditions

- Rotate in a quiet window: launch nothing that uses the credential while it changes. For the AWS role credentials,
  disable the schedules first (**Automation Execution → Schedules**), and enable them again at the end.
- Secrets live only in AAP, AO, EDA and Kubernetes Secrets, never in Git. Never paste them into tickets or chat.

## Steps

| Secret | Where it lives | How to rotate | Then check |
|---|---|---|---|
| **Inventory API tokens** (one JWT per database role; 90-day expiry) | AAP credentials *AI Governance - Inventory API (<role>)* | Launch **Issue API Tokens**. New tokens are issued; old ones stay valid until they expire | The job tests each token against its database role |
| **All Inventory API tokens at once** (suspected exposure) | The PostgREST signing secret (Kubernetes Secret `governance-api`) | Launch **Deploy Platform Services** with `aigov_rotate_api_jwt_secret: true`, then **Issue API Tokens**. Every old token stops working immediately | Issue API Tokens passes; a governance job (for example **Reconcile and Sweep**) succeeds |
| **AWS role external IDs** (discovery, remediation, demo reset, evidence writer, backup writer) | AAP credentials *AI Governance - AWS ... Role* (`external_id`) | Edit the credential in AAP: set a new random value (40 letters and digits). Then launch **Deploy AWS Governance Roles** (**Deploy Evidence Bucket** for the evidence writer role, **Deploy Backup Bucket** for the backup writer role): the stacks update the roles' trust policies from the credentials. Jobs that assume the role fail between the two steps | **Verify AWS Baseline** passes; for the backup writer, the next **Back Up Governance Database** reports `offsite_status: uploaded` |
| **AWS bootstrap access key** | AAP credential `aigov_aws_bootstrap_credential` (type Amazon Web Services) | Create a new key in IAM, update the AAP credential, then deactivate and delete the old key | **Check Environment** passes |
| **EDA reader key and service user** | EDA credentials *AI Governance - EDA Queue Reader* and *AI Governance - EDA AAP Service Account* (AAP user `svc-aigov-eda`) | Launch **Issue EDA Credentials**: a new access key for `aigov-eda-reader` (older keys deleted afterwards) and a new password; it restarts the activation *AI Governance - AWS Change Events* | The activation runs; a test change arrives (RB-08) |
| **AO service account** used to launch governance jobs | AAP user `svc-aigov-ao`, AO credential *AI Governance - AAP Service Account* | Launch **Issue AO Service Account** | A WF-02 or WF-01 run starts its jobs |
| **AO client used by AAP** to start workflows (`aigov-trigger`) | AAP credential *AI Governance - Automation Orchestrator* | AO shows a client secret only once, so a new one is issued only when AAP does not hold a working one. The job template logs in to AO with that same credential, so do this **from a workstation**: in AO, disable the current client credential of `aigov-trigger`; then run `ansible-playbook ao_workflows/configure_ao.yml` with `AO_URL`, `AO_CLIENT_ID` and `AO_CLIENT_SECRET` of an AO project administrator, and `AAP_SERVER` and `AAP_API_TOKEN` of an AAP administrator. It issues a new client credential and writes it into the AAP credential | **Run Nightly Assessment** starts WF-01 |
| **LLM key** for the AI steps | The AO LLM integration | Replace it in the AO UI; an AO administrator re-validates the integration | The next WF-01 records AI explanations (deterministic explanations remain if the AI step fails) |
| **ServiceNow** account | AAP credential *AI Governance - ServiceNow* | Change the password in ServiceNow, then in the AAP credential | The next Record Remediation Outcome or Reconcile and Sweep with an incident succeeds |
| **Source control and automation hub tokens** | AAP credentials *AI Governance - GitHub*, *Private Hub ...* | Export the new tokens (`AIGOV_SCM_TOKEN`, `AIGOV_HUB_TOKEN`) and run `configure_aap.yml` | A project sync succeeds |
| **Database passwords, Grafana admin** | Kubernetes Secrets `governance-db`, `grafana-admin` | Generated once by Deploy Platform Services, kept in the namespace, never printed or stored elsewhere. **No rotation job is built**: plan it as a change (new value in the Secret, the PostgreSQL role password changed to match, the dependent pods restarted) and test it on a non-production cluster first | Deploy Platform Services' checks pass |

## Verification

The "Then check" column, plus the next scheduled runs (Reconcile and Sweep hourly, the nightly assessment) succeed.

## Rollback

A rotated secret cannot be "un-rotated"; if a step fails, finish the rotation (for example re-run the deploy job
that applies the new value). For external IDs, setting the credential back to the old value and re-running the
deploy restores the previous trust.

## Audit evidence

The AAP activity stream (who changed which credential, when; never the value), the jobs that issued or applied the
secrets, and CloudFormation stack events for trust policy changes.

## Dry run

| Step | Where | Result |
|---|---|---|
| Issue API Tokens (re-issue and test) | mk6hb, T1.02 and later | Passed |
| Revoke all tokens (`aigov_rotate_api_jwt_secret`), HTTP 401 for the old token, then re-issue | mk6hb, jobs 1267, 1269, 1271, 1272 | Passed |
| Issue EDA Credentials, Issue AO Service Account, first issue of the AO client by `configure_ao.yml` | mk6hb, T3.02, T2.11, T0.08 | Passed |
| External ID rotation | Not run (a CloudFormation update from the credentials, as at first deploy) | Not run |
