# Prompt: slide deck for the AI Governance Control Tower demo

Copy everything below the line into the AI tool that will build the slides.

---

## Your task

Create a **10-slide PowerPoint deck** (minimum 8, maximum 10) for a technical seller to present around a **live
product demo**. The slides frame the demo. They don't replace it. The whole session is 30 minutes: a 20-minute live
demo, then 10 minutes of questions. The slides should take only about **6–7 minutes** of that time. Slides 1–6 come
before the presenter switches to the live demo, and slides 7–10 come after it and lead into Q&A.

If you can create a `.pptx` file, do so and put the speaker notes in each slide's notes pane. If you can't, return the
deck as structured text in the output format at the end of this prompt.

## Audience

- CISO office
- Cloud security
- Platform and automation teams
- Risk and compliance

They are technical and skeptical of AI hype. They care about control, safety, evidence, and reuse of tools they already
own. Write for a security leader who has 20 seconds per slide.

## The one message to land

> **AI explains, policy decides, humans approve, Ansible executes, and the platform verifies and records everything.**

Treat this sentence as the deck's backbone. Show it word for word on slide 3, and bring it back visually on later slides.

## Accuracy rules (important)

1. Use **only** the facts in the fact sheet below. Don't invent statistics, customer names, quotes, prices, market
   figures, analyst claims, or features.
2. Don't show ROI or cost figures. The demo's ROI inputs are illustrative, not measured.
3. Never say the solution makes anyone "compliant" or "certified". Say it produces evidence **mapped to NIST AI RMF and
   ISO/IEC 42001 control areas** that **supports** an assessment.
4. Never suggest that the AI makes decisions or takes actions. It only explains.
5. The solution governs agent **configuration and identity**. It doesn't block agent requests at runtime. Don't claim it
   does.
6. Microsoft Foundry and Google Vertex AI are **on the roadmap**, not built. Today's coverage is AWS: Amazon Bedrock
   AgentCore runtimes and Amazon Bedrock Agents.
7. Position ServiceNow as **complementary**, not as a competitor to beat. The solution already opens and updates
   ServiceNow incidents.
8. Product naming: "Red Hat Ansible Automation Platform" (AAP after first use), "automation orchestrator" (lowercase,
   an AAP component), "Event-Driven Ansible", "Open Policy Agent (OPA)". Spell out every acronym the first time it
   appears.
9. If something you need isn't in the fact sheet, leave a clearly marked placeholder such as `[PRESENTER: add ...]`.
   Don't guess.

## Fact sheet

**Name:** AI Governance Control Tower, powered by Red Hat Ansible Automation Platform automation orchestrator.
**Demo title:** "Govern the AI agents you didn't know you had."

**The problem**
- Teams are deploying AI agents faster than anyone can govern them.
- Each agent runs with a cloud **machine identity** (an AWS IAM role), uses **tools** that can change real systems, and
  reads **company data**.
- Many agents have administrator rights, no owner, no risk review, and no record in any inventory. "Just give it admin
  so it works" is how it happens.
- Security teams can't answer three questions: *What agents do we have, and who owns them? Which ones break our
  policies, and how risky are they? When we find a problem, can we fix it quickly and safely, and prove we did?*
- Most AI governance tools stop at an inventory and a dashboard (the first two questions). This solution closes the loop
  on the third: an approved, verified, recorded fix.

**How it works (the closed loop)**
1. **Discover:** AAP jobs read every AI agent in the AWS account (model, tools, data sources, tags, and the exact
   permissions of its IAM role) through a **read-only** role and Red Hat certified Ansible content.
2. **Evaluate:** OPA checks each agent against governance rules written as policy as code (Rego) in Git. The rules are
   code-reviewed and unit-tested. OPA returns a decision, a severity, the evidence, and a risk score. **Missing
   information is never treated as compliant**; the agent is marked "unknown".
3. **Explain:** an AI task agent in automation orchestrator rewrites each finding in plain language. It has no tools,
   can't call AWS, and its output never drives a decision.
4. **Authorize:** OPA decides whether a fix is allowed, which fix to apply, and whether a human must approve it. A
   critical issue in production needs human approval.
5. **Approve:** a named approver sees the exact planned change (a dry run), its blast radius, and the rollback plan,
   then approves or rejects it in automation orchestrator. A ServiceNow incident tracks the approval.
6. **Remediate:** AAP runs an Ansible playbook with a **separate, narrowly scoped** remediation role. It attaches the
   approved least-privilege policy first and then removes `AdministratorAccess`, so the agent is never left broken. No
   one can run this job directly; only the orchestrated, approved path can.
7. **Verify:** the platform re-reads the agent, AWS's IAM policy simulator confirms that administrator actions are now
   denied, the same policy re-runs and passes, and it checks that the agent is still running. Only then does it close the
   finding.
8. **Record:** every step is written to an append-only, **hash-chained (tamper-evident) audit trail** under one
   correlation ID. The ServiceNow incident is updated, and compliance evidence is stored in write-once storage (Amazon
   S3 Object Lock) with SHA-256 manifests.

**Continuous governance**
- AWS change events flow from AWS CloudTrail to Amazon EventBridge to Amazon SQS to **Event-Driven Ansible**, which
  starts the governance workflow automatically. Nobody has to launch anything.
- An hourly reconcile-and-sweep job catches drift and checks the audit chain. It also alerts if the event pipeline goes
  silent. A nightly full assessment and a weekly compliance report run on schedules.
- Grafana dashboards: Executive Overview, Operations, Inventory and Findings, Agent Detail, and Audit Explorer. Each
  governance run is also an OpenTelemetry trace.

**Architecture components**
- *AWS (the governed estate):* Amazon Bedrock AgentCore runtimes and Amazon Bedrock Agents, IAM roles, AWS CloudTrail,
  Amazon EventBridge, Amazon SQS, Amazon S3 Object Lock (evidence).
- *Red Hat Ansible Automation Platform:* Event-Driven Ansible (listens for changes), job templates (discover,
  remediate, verify), automation orchestrator (workflows, the AI task agent, human approvals), credentials, and role-based
  access control (RBAC).
- *Governance services on Red Hat OpenShift:* OPA (policy decisions), PostgreSQL with a REST API (inventory and audit
  trail), Grafana (dashboards), Red Hat build of OpenTelemetry Collector and Tempo (traces).
- *Integrations:* ServiceNow (incidents and approval tracking).
- Everything (AAP, workflows, Event-Driven Ansible, policies, dashboards, database) is **configured as code from Git**.
  The demo environment was rebuilt from that code alone.

**Safe by design**
- Detection only by default. Automatic fixes must be turned on deliberately, per policy profile. A production profile
  allows no automatic actions.
- The read-only discovery role and the remediation role are separate.
- Every fix has a dry run, a blast-radius check, and an approval-gated rollback from the captured "before" state.
- Only the approved, orchestrated path can run remediation. AAP RBAC enforces this; a break-glass team exists for
  emergencies.
- An emergency stop and 12 operational runbooks are documented.
- "Unknown" is never "compliant".

**The live demo storyline (what the audience will see)**
1. *The blind spot:* four AI agents in one AWS account. Which are risky? Who owns them? The cloud console can't say.
2. *A risky change, live:* a "developer in a hurry" gives a compliant agent `AdministratorAccess`. From here on, nobody
   launches anything.
3. *Detect and assess:* the change reaches Event-Driven Ansible in under a minute. Policy flags a **critical**
   violation with evidence and a risk score.
4. *Explain:* the AI describes the risk and the fix in plain language.
5. *Decide and approve:* policy requires a human. The approver sees the dry run, blast radius, and rollback plan.
6. *Fix and prove:* Ansible removes the admin rights. The policy simulator confirms admin actions are denied, and the
   policy passes again.
7. *Show the evidence:* dashboards, the audit trail, the ServiceNow incident, and stored compliance evidence.

**Proof points (from the rehearsal on 2026-12-01)**
- **41 seconds** from the risky change to detection.
- **77 seconds** at the 95th percentile across 10 trials, against a 5-minute target.
- **11 minutes** from the change to a verified fix, **6** of them waiting for the human decision.
- **Zero** manual job launches between the risky change and the approval request.
- **Every** observation, decision, approval, change, and verification is in one hash-chained audit trail.

**Why Ansible Automation Platform**
- It fixes problems, not just finds them: enforcement and remediation are built in.
- It's safe by design: the AI never decides; policy and named humans do.
- It produces proof: auditor-ready evidence on every run, with no extra work.
- It's not another silo: it reuses the AAP credentials, RBAC, execution environments, certified content, and operations
  team the customer already has.
- Open, portable policy: rules are Rego in Git, testable in CI, and reusable elsewhere.
- The pattern extends to other clouds, other agent platforms, and every system Ansible already automates.

**Three things to remember**
1. **See:** every AI agent, who owns it, and what's wrong with it, all the time.
2. **Fix safely:** policy decides, a human approves, Ansible executes, and the platform verifies.
3. **Prove it:** evidence auditors can use, produced every time without extra work.

## Slide plan

Follow this plan. You may tighten the wording, but keep the order and the intent of each slide.

| # | Title (suggested) | Purpose | Content and visual |
|---|---|---|---|
| 1 | Govern the AI agents you didn't know you had | Title | Subtitle: "AI Governance Control Tower, powered by Red Hat Ansible Automation Platform". Placeholders for presenter name, title, and date |
| 2 | The AI agent blind spot | The problem | An agent at the center with three risk lines out to *machine identity (often admin)*, *tools that change real systems*, *company data*, plus "no owner, no inventory". Then the three questions security can't answer. Add the line "Most tools stop at a dashboard." |
| 3 | AI explains. Policy decides. Humans approve. Ansible executes. The platform verifies. | The principle | The one-sentence message as five labeled chips, each with its owner (AI task agent, OPA, named approver, AAP, platform) and what it is **not** allowed to do (for example "AI: no tools, no decisions"). These five chips are the visual motif for the rest of the deck |
| 4 | How it works: a closed loop | The process | A left-to-right or circular flow: Discover → Evaluate → Explain → Authorize → Approve → Remediate → Verify → Record, colored with the slide 3 chips. One short line under each step |
| 5 | Under the hood | Architecture | Three zones: AWS estate, Red Hat Ansible Automation Platform, governance services on OpenShift, plus ServiceNow. Show the event path CloudTrail → EventBridge → SQS → Event-Driven Ansible → automation orchestrator. Footer: "Everything configured as code from Git" |
| 6 | What you're about to see | Demo setup | A timeline of the seven demo moments, with the line "From the risky change on, nobody launches anything." Ends with a cue to switch to the live demo |
| 7 | What just happened, by the numbers | Proof points | Big numbers: 41 s to detect, 77 s P95 (target 5 min), 11 min to a verified fix (6 waiting on a human), 0 manual launches. One line: "Every step in one tamper-evident audit trail" |
| 8 | Safe by design, ready for audit | Trust and evidence | Two columns. **Safety:** detection-only default, separate read and write roles, dry run and blast radius, approval-gated rollback, unknown is never compliant. **Evidence:** hash-chained audit trail, ServiceNow incident, write-once evidence store, mapped to NIST AI RMF and ISO/IEC 42001 control areas |
| 9 | Why Ansible Automation Platform | Business value | Four value points (fixes not just finds; safe by design; produces proof; not another silo), plus "open, portable policy" and "extends to other clouds and agent platforms (roadmap)" |
| 10 | Three things to remember | Close and Q&A | See / Fix safely / Prove it, as three large icons with one line each. Then "Questions?" and placeholders for contact details and next steps |

If you must cut to 8 slides, merge slide 4 into slide 5, and merge slide 7 into slide 8.

## Design guidance

- A clean, modern enterprise style: one dark or white background, one accent color, and lots of white space. If the
  presenter uses Red Hat branding, use Red Hat red (#EE0000) as the accent and the Red Hat Display and Red Hat Text
  fonts.
- **No more than 5 bullets per slide and no more than about 35 words of on-slide text** (slide 5 may carry more labels).
  Put the detail in the speaker notes.
- Use simple diagrams and icons, not stock photos. Avoid robot, brain, and glowing-circuit imagery.
- Use text labels for products. Don't invent or redraw logos you don't have.
- Make the numbers on slide 7 very large; they are the "wow" slide.
- Keep the five-chip motif from slide 3 consistent in color and order wherever the steps appear.

## Speaker notes

For every slide, write speaker notes of **60–120 words** in a confident, conversational first-person voice ("Here's what
I want you to watch for..."). Notes should add the detail that isn't on the slide, and should never contradict the
fact sheet. On slide 6, end the notes with a clear handoff to the live demo. On slide 7, open the notes by tying the
numbers to what the audience just watched. On slide 10, end with an invitation to ask questions.

## Output format (if you're returning text instead of a file)

For each slide:

```
Slide N: <title>
On-slide text: <exact text, bullets as they should appear>
Visual: <layout, diagram, or chart description>
Speaker notes: <60–120 words>
```

After the last slide, list any placeholders you left and any assumptions you made.
