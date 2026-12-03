# Runbook walkthrough record (T3.11 acceptance)

The roadmap asks for each runbook to be walked through by a second engineer before it is accepted. This is the
record of that walkthrough: reviewer, date, verdict, and the changes made as a result. Earlier checks (a desk
walkthrough against the code, live drills of the safe steps) are in the progress log under T3.11.

**Reviewer:** the solution architect (repository owner). **Date:** 2026-12-01. **Format:** each runbook was presented in
condensed form with the points that need a judgment; the reviewer accepted it or asked for changes, which were made
before moving on.

| Runbook | Verdict | Points decided | Changes |
|---|---|---|---|
| RB-02 Emergency stop | Accepted | Time to stop about 3 minutes (Publish tests the policies first): acceptable, no skip-the-tests switch. Step 2 (cancel running jobs) kept. Execute refusing an already-approved remediation stays "Not run" (needs a real approval) | None |
| RB-01 Enable remediation | Accepted | `production` keeps no automatic actions (even governance tags need approval). The one-week dry run stays the recommendation. No `CODEOWNERS` file for now (recommendation only). The `production` profile proven live during the walkthrough | Dry-run table: live proof of `production` added (jobs 1669, 1671, 1673) |
| RB-05 Remediation failed | Accepted | The manual rollback path outside WF-02 stays (decision recorded as `manual`, launched by Break Glass). `manual_required` steps are left to "a person with IAM rights" (no team named) | Verification points to Agent Detail → Remediations and Operations → Failed remediations for the final status (Audit Explorer shows the run's events, not a status) |
| RB-06 Verification failed | Accepted after a change | **Containment trap**: a containment that ended `verification_failed` made WF-02 offer a rollback that would undo it. Decision: a new outcome **`contained`** (built: V025, Plan/Verify/Outcome/Rollback, dashboards, compliance control, tests). The 60-second IAM propagation wait stays | RB-06 rewritten: `contained` section, lifting a containment by an approved rollback; RB-05 allows rollback from `contained`. Agent Detail shows contained in amber (render-checked). Live: Stage 2 Automated Test 13 of 13, the automatic case now ends `contained` with no rollback offered (job 2181) |
| RB-07 Approval SLA breach | Accepted after changes | (1) **Notify approvers**: a ServiceNow incident per approval request for the approver group, resolved when the decision is recorded (built). (2) **Approval window 4 hours** (was 1), for remediation and rollback approvals (built). (3) **No automatic retry** after an expiry: restart stays manual | Built: Plan opens the approval incident, Record Approval Decision and the sweep resolve it (audited); V026 gives the sweep a separate 5-hour threshold for approvals so it does not expire approvals AO is still waiting on; `aigov_servicenow_approver_group` in customer.yml. RB-07, RB-02, RB-05 and the conventions updated. **Live check with the reviewer**: INC0011678 opened with the plan and resolved with the reviewer's AO decision (approved, with a note); the remediation then completed and verified (jobs 2294-2303). Found and fixed: the resolution named no finding or run (now read from the remediation record) |
