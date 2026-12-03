# RB-02 Emergency stop (kill switch)

**Purpose.** Stop every automated change to AWS at once, including remediations that were already approved.

**Trigger / symptoms.** Unexpected changes made by remediation, an incident in the governed account, a change
freeze, or any doubt about the remediation behaviour. **When in doubt, stop first and investigate after.**

## Preconditions

None. An AAP user who may launch **Publish Governance Policies** can do it.

## Steps (fastest first)

1. **Switch remediation off.** Launch **Publish Governance Policies** with `aigov_policy_profile: default`
   (about 3 minutes: the policies are tested with the server's OPA image, then published). From that moment OPA
   answers **`detect_only`** for every request:
   - Plan Remediation halts every new remediation (`route: halt`);
   - **Execute Remediation asks OPA again before changing anything** and refuses a remediation that was approved
     earlier (the remediation is marked `skipped`, error phase `precheck`). Once AAP's policy-as-code guard is enforced
     (T2.11, not yet in the demo), AAP refuses the launch itself; the remediation then stays `approved` until Reconcile
     and Sweep marks it `skipped` after 2 hours (`aigov_sweep_stale_minutes`);
   - detection, findings, reports and dashboards keep working.
2. **Stop jobs that are running now** (only if one is changing AWS at this moment). In AAP, **Automation Execution →
   Jobs**, filter on *Execute Remediation* and *Rollback Remediation*, and cancel the running ones. Then follow RB-05
   for each cancelled remediation. The managed-policy replacement attaches the approved policy before detaching
   anything, so a cancelled run never leaves an agent without permissions; the inline-policy removal deletes and
   attaches nothing. A cancelled remediation stays `executing` until Reconcile and Sweep marks it `failed` (stuck)
   after `aigov_sweep_stale_minutes` (120); only then can a rollback run. With the guard enforced, Rollback is also
   refused while remediation is disabled: publish the profile again (RB-01) for the rollback, or have a person with
   IAM rights restore the pre-state by hand.
3. **Optional: stop new work arriving.** Only when the event pipeline itself is the problem: **Automation Decisions →
   Rulebook Activations → AI Governance - AWS Change Events → Disable**. Events wait in the SQS queue (kept 4 days)
   and are processed when the activation is enabled again; changes made meanwhile make the hourly sweep open a
   "change events waiting" incident after 10 minutes, which it resolves once the queue drains (RB-08). With
   remediation off (step 1), leaving the activation on is safe: change events still update findings.
4. **Optional: clear pending approvals.** In AO, reject the WF-02 approvals that are waiting (or let them expire after
   4 hours). Execute would refuse them anyway after step 1.

## Verification

- The Publish job's last line says `remediation disabled (detect_only)`.
- A **Plan Remediation** preview (`aigov_plan_preview: true`, see RB-01) on an open finding returns `route: halt`
  with `route_precheck: detect_only`.
- The **Operations** dashboard shows no new executions.

## Rollback (resume)

Follow RB-01 to publish the profile that should be live again, and enable the rulebook activation if you disabled it.

## Audit evidence

- The Publish job (who launched it, when, the bundle revision, the live settings).
- Refused Execute jobs: `OPA no longer authorizes ...` and remediation records `skipped` with phase `precheck`.
- Cancelled jobs in AAP, AO approval decisions, and the AAP activity stream for the activation change.

## Dry run

| Step | Where | Result |
|---|---|---|
| Publish `default` (last line: `remediation disabled (detect_only)`), Plan preview halts with `route_precheck: detect_only`, publish the demo profile back | mk6hb, jobs 1262, 1264, 1266 | Passed |
| WF-02 ends in `detect_only` with the default profile | Stage 2 failure suite, F-16 (`77d0f704`) | Passed |
| Execute refuses an approved remediation once OPA no longer authorizes it | By design (`playbooks/remediation/execute.yml` asks OPA again); not run live, because it needs a real approval | Not run |
