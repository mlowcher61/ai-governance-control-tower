# RB-07 Approval SLA breach

**Purpose.** Keep remediations moving when approvers do not answer, without ever approving on anyone's behalf.

**Trigger / symptoms.**
- The *Operations* dashboard (pending approvals, remediation funnel) shows remediations waiting for approval.
- A ServiceNow incident *AI governance approval needed: ...* is open for the approver group (correlation ID
  `aigov-approval-<remediation ID>`): Plan Remediation opens it when a remediation waits for approval.
- An AO approval expired: WF-02 waited **4 hours** (`decision_window: 14400`), treated it as a rejection
  (`fallback_decision: reject`), recorded the decision as **`expired`**, and ended with the outcome `expired`.

## Preconditions

The finding ID (WF-02 execution, *Audit Explorer*, the ServiceNow incident when notifications are on).

## Steps

1. **Before the 4 hours are up**: the approver group already has the ServiceNow approval incident, with the approval
   summary and the deadline; chase it there or contact an approver directly. The approval prompt in AO carries the
   whole case (finding, planned change from the dry run, blast radius, rollback availability, the AI's advisory
   opinion, the owner). The approver must not be the agent's owner. The incident is resolved automatically when the
   decision is recorded (approved, rejected or expired).
2. **After it expired**, the remediation is closed as `expired` and the finding stays open. Nothing changed in AWS.
   An expiry starts **no cooldown** (only a rejection, a failure, a failed verification or a rollback do), so you can
   start again at once. Reconcile and Sweep also expires any remediation still `awaiting_approval` after 5 hours
   (`aigov_sweep_approval_stale_minutes`: the window plus a margin, for a WF-02 run that stopped), likewise without a
   cooldown, and resolves its approval incident.
   **There is no automatic retry** (a deliberate choice): the finding stays open until someone restarts it (step 3) or
   a new change event raises it again.
3. **Start again when the approver is available**: launch **Trigger Remediation Workflows** with
   `aigov_finding_ids: [<finding ID>]`. It skips findings that are not open, already have an active remediation, or
   are still in cooldown, and starts one WF-02 execution per remaining finding. WF-02 plans again from the live
   state, so the approver sees the current situation, not the old one.
4. **Repeated breaches**: add approvers to `ao_workflows/config/approvers.yml` (each signs in to AO once first),
   commit, sync, and launch **Apply AO Workflows**; or agree an approval rota. Route the ServiceNow approval incidents
   to the right group with `aigov_servicenow_approver_group` in `customer.yml` (default: the assignment group). The approval window itself is part of
   the WF-02 definition (`ao_workflows/definitions/wf02_closed_loop_remediation.yml`) and changes through a reviewed
   pull request, then **Apply AO Workflows**.

## Verification

A new WF-02 execution waits for approval in AO with a fresh approval summary; the *Operations* funnel moves on after
the decision.

## Rollback

Not applicable (nothing changed in AWS).

## Audit evidence

The AO approval record (no decision; fallback), the Record Approval Decision job (decision `expired`), the audit
events of the decision (`approval.decided`), of the approval incident (`notification.approval_requested`,
`notification.approval_decided`) and of the run outcome, and the ServiceNow incidents.

## Dry run

| Step | Where | Result |
|---|---|---|
| Expired approval treated as rejection, recorded `expired` | Stage 2 F-08 (`6156f6bd`, real 1-hour window) | Passed |
| Restart through Trigger Remediation Workflows (skips findings in cooldown or with an active remediation) | T3.03 (jobs 938-954) | Passed |
| ServiceNow approval incident opened with the plan (INC0011678), decision taken in AO by a person, incident resolved with the decision and the approver's note; then Execute, Verify, outcome `remediated` | mk6hb walkthrough: Trigger 2294, Plan 2298, Record Approval Decision 2299, Execute 2301, Verify 2302, Outcome 2303 | Passed |
| Sweep keeps approvals inside the 4-hour window and expires them after 5 hours; stuck executions still after 2 | SQL tests `test_v026_approval_stale_threshold.sql` | Passed |
