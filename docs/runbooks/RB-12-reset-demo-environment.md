# RB-12 Reset the demo environment

**Purpose.** Put the demo back to its Git state before (or after) a customer demo: the four demo agents' AWS
settings, their findings, the registry and the policies.

**Trigger.** Before a demo, after a demo or a test that changed the demo agents (remediated roles, quarantine tags,
a scenario set by **Set Demo Scenario**).

## Preconditions

- Only for the demo account: the reset role may change only resources tagged `aigov:demo=true`.
- No WF-02 execution waiting for approval (reject it in AO, or let it expire).

## Steps

1. Launch the workflow **Reset Demo Environment** (**Automation Execution → Templates**). It runs in order:
   **Reset Demo Agents** (AWS baseline back, including the deliberately risky administrator policy on
   `quick_helper_bot`; findings reset as `demo_reset`, audited) → **Load Governance Registry** → **Publish Governance
   Policies**.
2. Optional full proof, before the next step: launch **Stage 1 End-to-End Test** (three reset-and-assess cycles,
   acceptance A1-1 to A1-9, an identical end state each time). It runs the reset workflow again each cycle.
3. The workflow publishes the job template's default profile (**detection only**). For a remediation demo, launch
   **Publish Governance Policies** with:

   ```yaml
   aigov_policy_profile: demo
   ```

   The demo profile enables remediation for the demo account only, with governance tags automatic and everything
   else behind an approval.
4. Launch **Run Nightly Assessment** so the findings are fresh for the demo (or wait for 02:00 UTC).

## Verification

- **Check Inventory** passes (it fails while the demo is off its baseline, for example after a remediation).
- The Publish job's last line shows the profile you meant (`remediation enabled ... demo account` for a remediation
  demo).
- The *Executive Overview* dashboard shows the four agents with the baseline findings (`quick_helper_bot`
  noncompliant with the administrator policy).

## Rollback

Not applicable: the reset is the way back to the baseline.

## Audit evidence

The workflow job and its three jobs, the `demo_reset` audit events, and the published bundle revision. Evidence
packs already uploaded to the evidence bucket stay locked until their retention ends.

## Dry run

| Step | Where | Result |
|---|---|---|
| Reset Demo Environment, then Stage 1 End-to-End Test (3 cycles) | mk6hb, T1.13 (job 224) and T2.09 (workflow job 409) | Passed |
| Demo profile publish after the reset | mk6hb (job 420, and Publish jobs 845 and 859) | Passed |
