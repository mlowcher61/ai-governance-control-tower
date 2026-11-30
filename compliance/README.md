# Compliance evidence

This folder turns the governance data into **evidence an auditor can check**. It holds the technical control
catalog, the report templates and their tests. The job **AI Governance - Generate Compliance Report** uses them every
week (schedule *Weekly Compliance Report*, Mondays 07:00 UTC), or whenever you launch it.

> The reports are technical evidence produced by automated controls. They support an assessment against NIST AI RMF
> or ISO/IEC 42001, but they do not certify compliance. The framework references are indicative: have your
> compliance team review them against the official texts.

## What you get

| Report | For | What it contains |
|---|---|---|
| **Posture Report** | CISO, risk committee | Agents and their compliance, risk, shadow agents, open findings and top violations, trend, time to detect and to remediate, coverage, open approvals, usage |
| **Control Evidence Pack** | Compliance team | One result per control in [`controls.yml`](controls.yml): effective, exceptions, not exercised or no evidence, with the figures, the exceptions, the owner and the indicative framework references |
| **Remediation Evidence Record** | Auditors, change management | One per governance run that remediated something: the policy decision, the AI's advice (advisory only), who approved with notes, the state before and after, the verification, and every audit event in order with its hash recomputed |

Each report is a **pack**:
- the report in Markdown;
- the raw evidence as JSON and CSV;
- a `manifest.json` with the SHA-256 of every file.

## How the evidence is protected

1. The job checks the pack against its manifest before it uploads anything.
2. It uploads the pack to the evidence bucket (stack `aigov-evidence`, job **AI Governance - Deploy Evidence
   Bucket**). The bucket uses **S3 Object Lock**: every object keeps a default retention.
   - **Governance mode** (this demo, 30 days): nobody can delete or overwrite an object without the special
     `s3:BypassGovernanceRetention` permission.
   - **Compliance mode** (recommended in production, for example 2555 days, 7 years): nobody, not even the account
     root, can delete it or shorten the retention.

   Set `aigov_evidence_lock_mode` and `aigov_evidence_retention_days` in `aap_config/vars/customer.yml`.
3. The upload uses the role **AIGovEvidenceWriterRole**. It can add and read evidence, and it is explicitly denied
   deleting objects, changing retention or bypassing it.
4. The job downloads the stored copy, verifies it against the manifest again, and checks that the lock was applied.
5. It records the pack in the governance database, with the manifest SHA-256 and the location. It also writes an
   audit event, `compliance.report_generated`, to the hash-chained audit log. The Audit Explorer dashboard lists every
   pack in its *Compliance reports* panel.

## Verify a pack yourself

```bash
aws s3 cp --recursive s3://<evidence bucket>/reports/control-evidence/2026/11/<pack name>/ ./pack/
python3 scripts/verify_evidence_manifest.py ./pack --manifest-sha256 <SHA-256 from the Audit Explorer>
```

`OK` means every file matches the manifest, and the manifest is the one recorded in the audit log.

## Change the controls

Edit [`controls.yml`](controls.yml). Each control names its owner, its objective and its evidence `rule`, and may
list the governance policies it covers. Every governance policy must belong to a control: a unit test checks this.

The rules, implemented in the collection filter `control_results`:

| Rule | Exceptions when |
|---|---|
| `inventory` | a discovery run was partial or failed, or an agent was not evaluated |
| `policies` | an agent fails one of the listed policies, or the policy could not decide (missing evidence) |
| `policy_as_code` | an evaluation used a policy bundle that is not a Git commit |
| `approvals` | a remediation that policy routed to approval ran without a recorded decision |
| `remediation` | an executed remediation was not verified (failed, verification failed, rolled back) |
| `audit_chain` | a chain check found the audit log altered |
| `monitoring` | drift reached an agent without a change event, or change events are in the dead-letter queue |
| `usage` | (no exceptions; no evidence when nothing was collected) |

The templates are in [`templates/`](templates/). After you change one, refresh the snapshots and review the
difference:

```bash
UPDATE_SNAPSHOTS=1 python3 -m pytest compliance/tests
git diff compliance/tests/expected
```

## Run it without the evidence bucket

Launch the job with `aigov_evidence_upload: false`, and with `aigov_report_output_dir` to keep a local copy. The
packs are still verified and recorded, with the location `local (not uploaded)`.
