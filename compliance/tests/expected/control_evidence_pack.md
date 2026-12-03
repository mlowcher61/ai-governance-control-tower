# AI Governance - Control Evidence Pack

| | |
|---|---|
| Period | 2026-11-21T00:00:00Z to 2026-11-28T00:00:00Z (UTC) |
| Generated | 2026-11-28T07:00:00Z by AAP job 1234 |
| Report ID | `control-evidence-20261128T070000Z` |
| Policy bundle in use | 9f2e8d1 |
| Audit chain | intact (verified through event 1530) |

> **This report is technical evidence produced by automated controls. It supports, but does not replace, an assessment against the frameworks referenced: it does not certify compliance or show that any framework is fully met. Framework references are indicative and must be reviewed by your compliance team against the official texts.**

## Summary

| Control | Title | Result | Evidence |
|---|---|---|---|
| AIGOV-C01 | Automated AI agent inventory with history | **Effective** | 7 discovery run(s), 4 agent(s) in the inventory, evidence coverage 95.0% |
| AIGOV-C02 | Accountable ownership for production agents | **Exceptions** | AIGOV-REG-001, AIGOV-OWN-001, AIGOV-TAG-001: 3 pass, 1 fail, 0 unknown, 0 not applicable |
| AIGOV-C03 | Risk assessment required before production | **No evidence** | AIGOV-RSK-001: 0 pass, 0 fail, 0 unknown, 0 not applicable |
| AIGOV-C04 | Least-privilege machine identity for agents | **Exceptions** | AIGOV-IAM-001, AIGOV-IAM-002: 7 pass, 1 fail, 0 unknown, 0 not applicable |
| AIGOV-C05 | Sensitive data access approval | **No evidence** | AIGOV-DATA-001: 0 pass, 0 fail, 0 unknown, 0 not applicable |
| AIGOV-C06 | Approved model usage | **Exceptions** | AIGOV-MDL-001: 2 pass, 0 fail, 2 unknown, 0 not applicable |
| AIGOV-C07 | Policy-as-code with change control | **Effective** | 1 policy bundle revision(s) used by 31 evaluation(s): 9f2e8d1 |
| AIGOV-C08 | Human approval for high-impact changes | **Effective** | 1 decision(s): 1 approved, 0 rejected, 0 expired; 0 pending now |
| AIGOV-C09 | Remediation with independent verification | **Effective** | 1 executed, 1 verified, 0 contained, 0 not verified; mean time to remediate 41.5 min |
| AIGOV-C10 | Tamper-evident audit logging | **Effective** | 168 chain check(s): 168 intact, 0 broken; 420 audit event(s) in the period |
| AIGOV-C11 | Continuous monitoring of configuration change | **Exceptions** | 40 change event(s) (9 mapped), 168 sweep(s), mean time to detect 3.2 min |
| AIGOV-C12 | Usage and cost visibility | **Effective** | 1 day(s) of usage, 20 invocation(s), estimated cost 0.0143 USD |
| AIGOV-C13 | Approved tools and safety guardrails | **Not exercised** | AIGOV-TOOL-001, AIGOV-GRD-001: 0 pass, 0 fail, 0 unknown, 4 not applicable |

Results: **Effective** - the control operated and found no problems. **Exceptions** - the control operated and found
problems (listed below). **Not exercised** - nothing the control governs happened in the period. **No evidence** - the
control produced no evidence in the period.

## AIGOV-C01 Automated AI agent inventory with history

- **Result:** Effective - 7 discovery run(s), 4 agent(s) in the inventory, evidence coverage 95.0%
- **Objective:** Every AI agent in the governed cloud accounts is discovered, recorded with its configuration history, and evaluated.
- **Owner:** AI platform owner
- **Evidence produced:** Discovery runs, agent snapshots, evaluation coverage
- **NIST AI RMF (indicative):** GOVERN 1.6 (inventory of AI systems); MAP 1
- **ISO/IEC 42001 Annex A (indicative):** A.4 Resources for AI systems; A.6 AI system life cycle

| Figure | Value |
|---|---|
| agents | 4 |
| coverage pct | 95.0 |
| discovery runs | 7 |
| not evaluated | 0 |
| partial or failed | 0 |
| snapshots | 3 |
| succeeded | 7 |

Exceptions: none.

## AIGOV-C02 Accountable ownership for production agents

- **Result:** Exceptions - AIGOV-REG-001, AIGOV-OWN-001, AIGOV-TAG-001: 3 pass, 1 fail, 0 unknown, 0 not applicable
- **Objective:** Every agent is registered, every production agent has an approved owner, and agents carry the governance tags (owner, environment, data classification, cost center).
- **Owner:** AI governance lead
- **Evidence produced:** REG-001, OWN-001 and TAG-001 results; registry history in Git
- **NIST AI RMF (indicative):** GOVERN 2 (roles and responsibilities)
- **ISO/IEC 42001 Annex A (indicative):** A.3 Internal organization
- **Automated tests:** AIGOV-REG-001, AIGOV-OWN-001, AIGOV-TAG-001 (latest result for every agent)
- **Policy library controls cited by the results:** NIST-AI-RMF:GOVERN-1.6

| Figure | Value |
|---|---|
| error | 0 |
| fail | 1 |
| not applicable | 0 |
| pass | 3 |
| policies | 3 |
| unknown | 0 |
| with results | 1 |

Exceptions:

- AIGOV-REG-001 fails on quick_helper_bot

## AIGOV-C03 Risk assessment required before production

- **Result:** No evidence - AIGOV-RSK-001: 0 pass, 0 fail, 0 unknown, 0 not applicable
- **Objective:** A production agent has a current risk assessment recorded in its registration.
- **Owner:** AI risk manager
- **Evidence produced:** RSK-001 results; risk assessment references in the registry
- **NIST AI RMF (indicative):** MAP 5 (impacts); MEASURE 1
- **ISO/IEC 42001 Annex A (indicative):** A.5 Assessing impacts of AI systems
- **Automated tests:** AIGOV-RSK-001 (latest result for every agent)

| Figure | Value |
|---|---|
| error | 0 |
| fail | 0 |
| not applicable | 0 |
| pass | 0 |
| policies | 1 |
| unknown | 0 |
| with results | 0 |

Exceptions: none.

## AIGOV-C04 Least-privilege machine identity for agents

- **Result:** Exceptions - AIGOV-IAM-001, AIGOV-IAM-002: 7 pass, 1 fail, 0 unknown, 0 not applicable
- **Objective:** No agent execution role has administrator or dangerous permissions.
- **Owner:** Cloud security
- **Evidence produced:** IAM-001 and IAM-002 results with IAM policy simulation evidence; remediation records
- **NIST AI RMF (indicative):** MANAGE 2; MEASURE 2.7 (security and resilience)
- **ISO/IEC 42001 Annex A (indicative):** A.6 AI system life cycle; Enterprise identity and access controls
- **Automated tests:** AIGOV-IAM-001, AIGOV-IAM-002 (latest result for every agent)
- **Policy library controls cited by the results:** CIS-AWS-v7:7.1.3, NIST-AI-RMF:MANAGE-2.4

| Figure | Value |
|---|---|
| error | 0 |
| fail | 1 |
| not applicable | 0 |
| pass | 7 |
| policies | 2 |
| unknown | 0 |
| with results | 2 |

Exceptions:

- AIGOV-IAM-001 fails on quick_helper_bot

## AIGOV-C05 Sensitive data access approval

- **Result:** No evidence - AIGOV-DATA-001: 0 pass, 0 fail, 0 unknown, 0 not applicable
- **Objective:** An agent that can reach sensitive data has a recorded approval.
- **Owner:** Data protection officer
- **Evidence produced:** DATA-001 results; approval references in the registry
- **NIST AI RMF (indicative):** MAP 4; MANAGE 1
- **ISO/IEC 42001 Annex A (indicative):** A.7 Data for AI systems
- **Automated tests:** AIGOV-DATA-001 (latest result for every agent)

| Figure | Value |
|---|---|
| error | 0 |
| fail | 0 |
| not applicable | 0 |
| pass | 0 |
| policies | 1 |
| unknown | 0 |
| with results | 0 |

Exceptions: none.

## AIGOV-C06 Approved model usage

- **Result:** Exceptions - AIGOV-MDL-001: 2 pass, 0 fail, 2 unknown, 0 not applicable
- **Objective:** Agents use only approved foundation models, and the model in use is known.
- **Owner:** AI platform owner
- **Evidence produced:** MDL-001 results; approved model list history in Git
- **NIST AI RMF (indicative):** MAP 4 (third-party components); GOVERN 6
- **ISO/IEC 42001 Annex A (indicative):** A.10 Third-party and customer relationships
- **Automated tests:** AIGOV-MDL-001 (latest result for every agent)
- **Policy library controls cited by the results:** CIS-AWS-v7:7.1.4

| Figure | Value |
|---|---|
| error | 0 |
| fail | 0 |
| not applicable | 0 |
| pass | 2 |
| policies | 1 |
| unknown | 2 |
| with results | 1 |

Exceptions:

- AIGOV-MDL-001 could not decide for quick_helper_bot (evidence missing)
- AIGOV-MDL-001 could not decide for research_runtime (evidence missing)

## AIGOV-C07 Policy-as-code with change control

- **Result:** Effective - 1 policy bundle revision(s) used by 31 evaluation(s): 9f2e8d1
- **Objective:** Every decision is made by a policy bundle published from a reviewed, tested Git commit.
- **Owner:** AI governance lead
- **Evidence produced:** Policy bundle revisions used by evaluations (Git commits), publish tests
- **NIST AI RMF (indicative):** GOVERN 1.2 (policies and procedures)
- **ISO/IEC 42001 Annex A (indicative):** A.2 Policies related to AI

| Figure | Value |
|---|---|
| evaluations | 31 |
| revisions | 1 |

Exceptions: none.

## AIGOV-C08 Human approval for high-impact changes

- **Result:** Effective - 1 decision(s): 1 approved, 0 rejected, 0 expired; 0 pending now
- **Objective:** A remediation that policy routes to approval runs only after a named person approves it.
- **Owner:** Change manager
- **Evidence produced:** Approval records with identity, decision, time and notes
- **NIST AI RMF (indicative):** GOVERN 3 (human oversight); MANAGE 2
- **ISO/IEC 42001 Annex A (indicative):** A.9 Use of AI systems; A.6 AI system life cycle

| Figure | Value |
|---|---|
| approved | 1 |
| decisions | 1 |
| expired | 0 |
| gaps | 0 |
| pending | 0 |
| rejected | 0 |

Exceptions: none.

## AIGOV-C09 Remediation with independent verification

- **Result:** Effective - 1 executed, 1 verified, 0 contained, 0 not verified; mean time to remediate 41.5 min
- **Objective:** Every executed remediation is verified by a fresh evaluation, and failures are rolled back or escalated.
- **Owner:** Cloud security
- **Evidence produced:** Remediation records, verification evaluations, rollback records
- **NIST AI RMF (indicative):** MANAGE 2.4 (deactivation and response mechanisms); MANAGE 4
- **ISO/IEC 42001 Annex A (indicative):** A.6 AI system life cycle

| Figure | Value |
|---|---|
| awaiting verification | 0 |
| contained | 0 |
| executed | 1 |
| not verified | 0 |
| verified | 1 |

Exceptions: none.

## AIGOV-C10 Tamper-evident audit logging

- **Result:** Effective - 168 chain check(s): 168 intact, 0 broken; 420 audit event(s) in the period
- **Objective:** Every governance action is in a hash-chained audit log that is verified regularly.
- **Owner:** Internal audit
- **Evidence produced:** Audit chain verification results (Reconcile and Sweep)
- **NIST AI RMF (indicative):** GOVERN 4 (accountability); MEASURE 4
- **ISO/IEC 42001 Annex A (indicative):** A.6.2.8 AI system recording of event logs

| Figure | Value |
|---|---|
| broken | 0 |
| checks | 168 |
| events in period | 420 |
| intact | 168 |

Exceptions: none.

## AIGOV-C11 Continuous monitoring of configuration change

- **Result:** Exceptions - 40 change event(s) (9 mapped), 168 sweep(s), mean time to detect 3.2 min
- **Objective:** Changes to AI agents are detected as they happen and explained; drift without a change event is investigated.
- **Owner:** AI platform owner
- **Evidence produced:** Change events, time to detect, drift (attributed and unattributed), dead letters
- **NIST AI RMF (indicative):** MEASURE 3 (tracking over time); MANAGE 4.1 (post-deployment monitoring)
- **ISO/IEC 42001 Annex A (indicative):** A.6.2.6 AI system operation and monitoring

| Figure | Value |
|---|---|
| change events | 40 |
| dead letters | 0 |
| drift attributed | 1 |
| drift unattributed | 1 |
| mapped | 9 |
| mttd minutes | 3.2 |
| sweeps | 168 |

Exceptions:

- 1 unattributed drift(s) (quick_helper_bot): a change reached the agent without a change event

## AIGOV-C12 Usage and cost visibility

- **Result:** Effective - 1 day(s) of usage, 20 invocation(s), estimated cost 0.0143 USD
- **Objective:** The usage of AI agents and its estimated cost are recorded per agent.
- **Owner:** FinOps
- **Evidence produced:** Usage records and estimated cost (unit prices x usage)
- **NIST AI RMF (indicative):** MEASURE 2; GOVERN 1
- **ISO/IEC 42001 Annex A (indicative):** A.4 Resources for AI systems

| Figure | Value |
|---|---|
| currency | USD |
| days | 1 |
| estimated cost | 0.0143 |
| invocations | 20 |
| sessions | 4 |

Exceptions: none.

## AIGOV-C13 Approved tools and safety guardrails

- **Result:** Not exercised - AIGOV-TOOL-001, AIGOV-GRD-001: 0 pass, 0 fail, 0 unknown, 4 not applicable
- **Objective:** High-risk tools are enabled only with a recorded approval, and agents that need a guardrail have one.
- **Owner:** AI platform owner
- **Evidence produced:** TOOL-001 and GRD-001 results; approved tools in the registry
- **NIST AI RMF (indicative):** MANAGE 2; MEASURE 2.6 (safety)
- **ISO/IEC 42001 Annex A (indicative):** A.6 AI system life cycle; A.10 Third-party and customer relationships
- **Automated tests:** AIGOV-TOOL-001, AIGOV-GRD-001 (latest result for every agent)

| Figure | Value |
|---|---|
| error | 0 |
| fail | 0 |
| not applicable | 4 |
| pass | 0 |
| policies | 2 |
| unknown | 0 |
| with results | 1 |

Exceptions: none.

## Exceptions and risk acceptance

| Finding | Agent | Policy | Status | Severity | Since |
|---|---|---|---|---|---|
| `6f1c0000-0000-4000-8000-000000000101` | research_runtime | AIGOV-TAG-001 | risk accepted | medium | 2026-11-20T02:03:00+00:00 |

## Raw evidence in this pack

| File | Contents |
|---|---|
| `evidence.json` | Everything the control results were decided from (api.compliance_evidence for the period) |
| `controls.csv` | One row per control: result, summary, exceptions |
| `policy_results.csv` | Latest result counts per policy, with failing and undecided agents |
| `manifest.json` | SHA-256 of every file; verify with `scripts/verify_evidence_manifest.py` |

The evidence is reproducible from the governance inventory, the hash-chained audit log, the policy bundle revision and
the Git history of this repository.
