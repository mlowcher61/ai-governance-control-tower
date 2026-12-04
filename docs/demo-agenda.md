# AI Governance Control Tower: Demo Agenda

**30 minutes:** 20-minute live demo, then 10 minutes of Q&A
**For:** CISO office, cloud security, platform automation, risk and compliance

## The problem

Teams are deploying AI agents faster than anyone can govern them. Each agent has a cloud identity, tools that can change
real systems, and access to company data. Many have administrator rights, no owner, and no record in any inventory.

## What you will see

A developer gives an AI agent administrator rights. **Within about a minute, with nobody launching anything,** the
platform notices the change and judges it against policy. It explains the risk in plain language and asks a named human to
approve the fix. After approval, Ansible makes the fix, the platform proves it worked, and the evidence is saved for auditors.

> **AI explains, policy decides, humans approve, Ansible executes, and the platform verifies and records everything.**

## Agenda

| Time | Segment | What you will see | Why it matters |
|---|---|---|---|
| 0:00 | **The blind spot** | Four AI agents in one AWS account. Which ones are risky? Who owns them? | The cloud console can't tell you, and most inventories can't either |
| 0:03 | **A risky change, live** | A "developer in a hurry" gives a compliant agent `AdministratorAccess` | This is how drift really happens. From here on, nobody runs anything |
| 0:04 | **Detect and assess** | The AWS change event reaches Event-Driven Ansible in under a minute. Policy flags a **critical** violation, with the evidence and a risk score | Governance runs continuously, not once a quarter. The rules are policy as code that your security team owns in Git |
| 0:07 | **Explain** | An AI agent describes the risk and the fix in plain language | AI makes the finding easy to understand, but it never makes a decision |
| 0:09 | **Decide and approve** | Policy requires a human approval. The approver sees the exact planned change (a dry run), its blast radius, and the rollback plan | Decisions follow fixed rules, and nothing unreviewed reaches production |
| 0:11 | **Fix and prove** | Ansible removes the admin rights using a separate, narrowly scoped role. The platform re-reads the agent, AWS's policy simulator confirms admin actions are denied, and the policy passes again | The platform doesn't assume the fix worked. It proves it |
| 0:14 | **Show the evidence** | Dashboards show the posture change. A tamper-evident audit trail records every step under one ID. A ServiceNow incident is updated, and compliance evidence is stored in locked storage | Evidence is ready for auditors, mapped to NIST AI RMF and ISO/IEC 42001 control areas |
| 0:17 | **Why Ansible Automation Platform** | The solution reuses your AAP credentials, RBAC, certified content, and operations team. Everything is configured as code, and the pattern extends to other clouds and agent platforms | You extend a platform you already trust instead of buying another silo |
| 0:20 | **Q&A** | | |

## Proof points (rehearsed 2026-12-01)

- **41 seconds** from the change to detection (95th percentile of 77 seconds across 10 trials, against a 5-minute target)
- **11 minutes** from the change to a verified fix, 6 of them waiting for the human decision
- **Zero** manual job launches between the risky change and the approval request
- **Every** observation, decision, approval, change, and verification is in one hash-chained audit trail

## Three things to remember

1. **See:** every AI agent, who owns it, and what is wrong with it, all the time.
2. **Fix safely:** policy decides, a human approves, Ansible executes, and the platform verifies.
3. **Prove it:** evidence that auditors can use, produced every time without extra work.

---

*Presenters:* the full script, setup checklist, persona talking points, and likely questions are in
[plan/11-customer-demo.md](plan/11-customer-demo.md). Before the demo, the AAP job **AI Governance - Check Demo
Readiness** (`aigov_demo_variant: B`) must report `READY`. This agenda follows **Variant B** (event-driven). If the event
path isn't ready, run Variant A (start WF-01 by hand) and the agenda still applies. Reset afterwards with
[RB-12](runbooks/RB-12-reset-demo-environment.md).
