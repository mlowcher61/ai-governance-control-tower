# AI Governance - Remediation Evidence Record

| | |
|---|---|
| Governance run | `8b3d0000-0000-4000-8000-000000000301` (remediation, event) |
| Status | succeeded, 2026-11-27T18:00:30+00:00 to 2026-11-27T18:43:00+00:00 |
| automation orchestrator execution | 44f55f3e-0000-4000-8000-000000000401 |
| Generated | 2026-11-28T07:00:00Z by AAP job 1234 |
| Report ID | `control-evidence-20261128T070000Z` |

> **This report is technical evidence produced by automated controls. It supports, but does not replace, an assessment against the frameworks referenced: it does not certify compliance or show that any framework is fully met. Framework references are indicative and must be reviewed by your compliance team against the official texts.**

## Hash-chain proof

| Check | Result |
|---|---|
| Audit events of this run | 3 |
| Every event's hash matches its content | yes |
| Every event links to the previous event of the chain | yes |
| Covered by chain check | #42 at 2026-11-27T19:15:01+00:00: intact (events 1380-1450) |
| Audit trail complete | yes |

## Remediation 1: iam_replace_managed_policy on payments_dispute_assistant

| | |
|---|---|
| Remediation | `7a2c0000-0000-4000-8000-000000000201` (attempt 1, enforce) |
| Finding | `6f1c0000-0000-4000-8000-000000000102` AIGOV-IAM-001 (critical), now resolved - remediated |
| Outcome | **verified** (2026-11-27T18:01:00+00:00 to 2026-11-27T18:42:30+00:00) |
| Route (OPA) | approval - approval required: production |
| AAP jobs | 950, 951, 953 |

**Why (deterministic policy explanation):** Execution role has AdministratorAccess.

**OPA authorization:**

```json
{
  "allowed": true,
  "approval_required": "yes",
  "bundle_revision": "9f2e8d1",
  "reasons": [
    "production agent"
  ],
  "selected_action": "iam_replace_managed_policy"
}
```

**AI recommendation (advisory; it cannot change the decision) - accepted:**

```json
{
  "confidence": "high",
  "summary": "Replace AdministratorAccess with the approved runtime policy."
}
```

**Planned change:**

```json
{
  "attach": [
    "aigov-approved-agentcore-runtime-basic"
  ],
  "detach": [
    "AdministratorAccess"
  ]
}
```

**Before:**

```json
{
  "managed_policies": [
    "AdministratorAccess"
  ]
}
```

**After:**

```json
{
  "managed_policies": [
    "aigov-approved-agentcore-runtime-basic"
  ]
}
```

## Approvals

| Remediation | Kind | Decision | By | When | Notes |
|---|---|---|---|---|---|
| `7a2c0000-0000-4000-8000-000000000201` | remediation | **approved** | approver@example.com | 2026-11-27T18:20:00+00:00 | Remove AdministratorAccess |

## Evaluations (verification evidence)

| When | Purpose | Agent | Bundle revision | Overall | Results for the remediated policies |
|---|---|---|---|---|---|
| 2026-11-27T18:00:50+00:00 | pre remediation | payments_dispute_assistant | 9f2e8d1 | noncompliant | AIGOV-IAM-001 fail |
| 2026-11-27T18:42:00+00:00 | verification | payments_dispute_assistant | 9f2e8d1 | compliant | AIGOV-IAM-001 pass |

## Audit events (chain order)

| # | Time | Event | Actor | Source | Hash | Valid |
|---|---|---|---|---|---|---|
| 1401 | 2026-11-27T18:01:00+00:00 | remediation.planned | service: svc-aigov-ao | aap 950 | `0000000000000000` | yes |
| 1405 | 2026-11-27T18:20:00+00:00 | approval.decided | human: approver@example.com | ao | `0000000000000000` | yes |
| 1412 | 2026-11-27T18:42:30+00:00 | remediation.verified | policy: opa | opa 953 | `0000000000000000` | yes |

The full events, with their details and complete hashes, are in `record.json` in this pack.
