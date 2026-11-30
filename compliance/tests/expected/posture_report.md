# AI Governance - Posture Report

| | |
|---|---|
| Period | 2026-11-21T00:00:00Z to 2026-11-28T00:00:00Z (UTC) |
| Generated | 2026-11-28T07:00:00Z by AAP job 1234 |
| Report ID | `control-evidence-20261128T070000Z` |

> **This report is technical evidence produced by automated controls. It supports, but does not replace, an assessment against the frameworks referenced: it does not certify compliance or show that any framework is fully met. Framework references are indicative and must be reviewed by your compliance team against the official texts.**

## Headline

| Measure | Value |
|---|---|
| AI agents in the inventory | 4 |
| Compliant | 1 (25.0 %) |
| Noncompliant | 2 |
| Unknown (evidence missing) | 1 |
| Not evaluated | 0 |
| Unregistered (shadow) agents | 1 - quick_helper_bot |
| Evidence coverage | 95.0 % |
| Mean time to detect (event-detected findings) | 3.2 min (1 finding(s)) |
| Mean time to remediate (verified fixes) | 41.5 min (1 fix(es)) |
| Open approvals | 0 |
| Controls | effective 6, exceptions 4, no evidence 2, not exercised 1 |

## Risk distribution

| Critical | High | Medium | Low | Not evaluated |
|---|---|---|---|---|
| 1 | 0 | 0 | 3 | 0 |

## Open findings

| Critical | High | Medium | Low |
|---|---|---|---|
| 1 | 5 | 3 | 0 |

Opened in the period: 3. Resolved in the period: 2 (demo reset 1, remediated 1).

Top violations:

| Policy | Open violations |
|---|---|
| AIGOV-RSK-001 | 2 |
| AIGOV-IAM-001 | 1 |

## Agents

| Agent | Platform | Compliance | Risk | Score | Owner | Registration | Open findings |
|---|---|---|---|---|---|---|---|
| quick_helper_bot | aws.bedrock_agentcore_runtime | noncompliant | critical | 100 | - | unregistered | 7 |
| hr_faq_agent | aws.bedrock_agentcore_runtime | noncompliant | low | 10 | HR Digital | registered | 1 |
| payments_dispute_assistant | aws.bedrock_agentcore_runtime | compliant | low | 20 | Payments ML | registered | 0 |
| research_runtime | aws.bedrock_agentcore_runtime | unknown | low | 5 | Research Lab | registered | 1 |

## Trend

| Day | Agents | Compliant % | Noncompliant | Source |
|---|---|---|---|---|
| 2026-11-26 | 4 | 25.0 | 2 | assessments |
| 2026-11-27 | 4 | 25.0 | 2 | snapshot |

## Remediation and monitoring

| Measure | Value |
|---|---|
| Remediations created (by status) | expired 1, verified 1 |
| Approval decisions | 1 |
| AWS change events (mapped) | 40 (9) |
| Drift attributed / unattributed | 1 / 1 |
| Audit chain checks (broken) | 168 (0) |
| AI usage: invocations, estimated cost | 20, 0.0143 USD (estimate, not a bill) |

## Value (estimates)

> **Estimates**, not a forecast or a bill: your inputs (below) and the activity measured in the last 90
> days, annualized x 4.056. Status: estimate.

| Line | Annual amount (USD) | Kind | How it is calculated |
|---|---|---|---|
| Labor savings | 8862.50 | estimate | annualized verified fixes (6 automatic, 6 after approval in 90 days) x (manual minutes per fix - review minutes for approved fixes) / 60 x hourly rate |
| Avoided incident cost | not set | customer input | your risk model (optional) |
| Annual cost | 35120.00 | estimate | sum of the cost lines |

| ROI | Payback |
|---|---|
| -74.8 % | 47.6 months |

| Response time | Automated (measured) | Manual (your baseline) |
|---|---|---|
| Time to detect | 0.029 h | 84 h |
| Time to remediate | 1.26 h | 72 h |

Inputs (Illustrative demo assumptions - replace with your baseline):
- Loaded cost of one hour of security or operations work: 95 currency per hour
- Optional risk model: expected incident cost avoided per year: not set
