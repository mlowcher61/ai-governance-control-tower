# RB-07 Approval SLA breach

**Purpose.** Keep remediations moving when approvers do not answer, without ever approving on anyone's behalf.

**Trigger / symptoms.**
- The *Operations* dashboard (pending approvals, remediation funnel) shows remediations waiting for approval.
- An AO approval expired: WF-02 waited 1 hour (`decision_window: 3600`), treated it as a rejection
  (`fallback_decision: reject`), recorded the decision as **`expired`**, and ended with the outcome `expired`.

## Preconditions

The finding ID (WF-02 execution, *Audit Explorer*, the ServiceNow incident when notifications are on).

## Steps

1. **Before the hour is up**: contact an approver. The approval prompt in AO carries the whole case (finding, planned
   change from the dry run, blast radius, rollback availability, the AI's advisory opinion, the owner). The approver
   must not be the agent's owner.
2. **After it expired**, the remediation is closed as `expired` and the finding stays open. Nothing changed in AWS.
   An expiry starts **no cooldown** (only a rejection, a failure, a failed verification or a rollback do), so you can
   start again at once. Reconcile and Sweep also expires any remediation still `awaiting_approval` after 2 hours
   (`aigov_sweep_stale_minutes`), likewise without a cooldown.
3. **Start again when the approver is available**: launch **Trigger Remediation Workflows** with
   `aigov_finding_ids: [<finding ID>]`. It skips findings that are not open, already have an active remediation, or
   are still in cooldown, and starts one WF-02 execution per remaining finding. WF-02 plans again from the live
   state, so the approver sees the current situation, not the old one.
4. **Repeated breaches**: add approvers to `ao_workflows/config/approvers.yml` (each signs in to AO once first),
   commit, sync, and launch **Apply AO Workflows**; or agree an approval rota. The approval window itself is part of
   the WF-02 definition (`ao_workflows/definitions/wf02_closed_loop_remediation.yml`) and changes through a reviewed
   pull request, then **Apply AO Workflows**.

## Verification

A new WF-02 execution waits for approval in AO with a fresh approval summary; the *Operations* funnel moves on after
the decision.

## Rollback

Not applicable (nothing changed in AWS).

## Audit evidence

The AO approval record (no decision; fallback), the Record Approval Decision job (decision `expired`), the audit
events of the decision and the run outcome, and the ServiceNow incident.

## Dry run

| Step | Where | Result |
|---|---|---|
| Expired approval treated as rejection, recorded `expired` | Stage 2 F-08 (`6156f6bd`, real 1-hour window) | Passed |
| Restart through Trigger Remediation Workflows (skips findings in cooldown or with an active remediation) | T3.03 (jobs 938-954) | Passed |
