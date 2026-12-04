# RB-12 Reset the demo environment

**Purpose.** Put the demo back to its Git state before (or after) a customer demo: the four demo agents' AWS
settings, their findings, the registry and the policies.

**Trigger.** Before a demo, after a demo or a test that changed the demo agents (remediated roles, quarantine tags,
a scenario set by **Set Demo Scenario**).

## Preconditions

- Only for the demo account: the reset role may change only resources tagged `aigov:demo=true`.
- No WF-02 execution waiting for approval (reject it in AO, or let it expire): the reset does not close
  remediations, and **Check Demo Readiness** reports them.

## Steps

1. Launch the workflow **Reset Demo Environment** (**Automation Execution → Templates**). It runs in order:
   **Reset Demo Agents** (AWS baseline back, including the deliberately risky administrator policy on
   `quick_helper_bot`; findings reset as `demo_reset`, audited) → **Load Governance Registry** → **Publish Governance
   Policies**.
2. Optional full proof, before the next step: launch **Stage 1 End-to-End Test** (three reset-and-assess cycles,
   acceptance A1-1 to A1-9, an identical end state each time). It runs the reset workflow again each cycle.
3. The workflow publishes the job template's default profile (**detection only**). After a demo, stop here:
   remediation stays off. Before a demo (both variants remediate), launch **Publish Governance Policies** with:

   ```yaml
   aigov_policy_profile: demo
   ```

   The demo profile enables remediation for the demo account only, with governance tags automatic and everything
   else behind an approval.
4. For the event-driven Variant B, start **WF-01 Governance Assessment** in AO (or launch **Run Nightly
   Assessment**, which starts it) so the inventory shows the evaluated baseline. For Variant A, WF-01 runs live
   during the demo.
5. Launch **Check Demo Readiness** with `aigov_demo_variant: A` or `B`. Fix every `FAIL` (its `TO DO` line says how)
   and launch it again until it reports `READY`
   ([docs/plan/09](../plan/09-testing-and-validation.md#7-demo-readiness-checklist-run-before-every-customer-demo)
   section 7 lists the checks).

## Verification

- **Check Demo Readiness** reports `READY` for the variant. It includes the Check Inventory checks, the AWS baseline,
  the live profile, leftover remediations and approvals, the workflows, the AI step, every dashboard panel and the
  event path.
- After a demo: the reset's Publish job's last line says `remediation disabled (detect_only)`.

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
| Check Demo Readiness right after a reset (Variant B): `NOT READY` with exactly the two expected failures (agents not evaluated, detection-only profile) and their fixes; the other checks pass, including the AWS baseline, the LLM smoke test and 83 panel queries | mk6hb, job 2646 | Passed |
| Check Demo Readiness with nothing reachable: every check reports its failure and fix, the report still matches its contract | Local, ansible-core 2.16 | Passed |
