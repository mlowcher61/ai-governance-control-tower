# RB-05 Remediation failed

**Purpose.** Decide what to do when **Execute Remediation** ends `failed`: AWS may be partly changed, and the finding
is still open.

**Trigger / symptoms.**
- A WF-02 execution in AO ends with the outcome `failed` (it offers a rollback approval first).
- A ServiceNow incident for the finding is opened or updated (correlation ID `aigov-finding-<finding ID>`).
- The *Operations* dashboard shows the remediation as failed; Reconcile and Sweep marks a remediation stuck in
  `executing` for longer than 2 hours as `failed`.

## Preconditions

The remediation ID and the governance run ID: both are in the WF-02 execution in AO, the Execute job's artifacts, the
ServiceNow incident, and the *Audit Explorer* dashboard.

## Steps

1. **Read the Execute job** (AO links to it, or **Automation Execution → Jobs**). Its artifacts give `status`,
   `changed` (whether anything in AWS changed before the failure) and `error_summary`. Typical causes:
   - *AccessDenied*: the execution role lacks the tag `aigov:managed=true`, or a service control policy blocks the
     remediation role;
   - a throttling or service error: safe to plan again later;
   - for the managed-policy replacement: the approved policy was attached and a detach failed. The agent kept its
     permissions (that action attaches before it detaches), but now has both. The inline-policy removal deletes and
     attaches nothing.
2. **Compare the pre-state and the post-state** stored with the remediation: the execution role's managed policies,
   boundary and inline policies; the runtime or agent tags; for Bedrock Agents Classic, the action group and alias
   states. Quick look: the Plan job ("Show the plan": the planned change) and the Execute job ("Show the result"). Full
   record: launch **Generate Compliance Report** with `aigov_report_types: [remediation_evidence]` and
   `aigov_report_governance_run_ids: [<governance run ID>]`; the Remediation Evidence Record contains the pre-state,
   the post-state and the run's audit trail with its hash-chain proof (stored in the evidence bucket).
3. **Decide with the agent owner** (named in the approval summary):
   - **Roll back** (restore the pre-state): approve the **rollback** in the same WF-02 execution in AO, within the
     hour. WF-02 then runs **Rollback Remediation** and verifies the result. Outside WF-02 (the approval expired, or a
     run started by hand), the approver's decision is recorded with **Record Approval Decision**:

     ```yaml
     aigov_remediation_id: <remediation ID>
     aigov_approval_kind: rollback
     aigov_approval_source: manual
     aigov_decision: approved
     aigov_decided_by: <the approver's name>
     aigov_decision_notes: <why, and the ticket number>
     ```

     The approver must be a person other than the agent owner. Then a member of the AAP team *AI Governance - Break
     Glass* launches **Rollback Remediation** (survey: governance run ID, remediation ID). Rollback needs the
     remediation in `failed`, `verification_failed` or `contained` (lifting a containment, RB-06); a cancelled run is `executing` until Reconcile and Sweep marks
     it `failed` (2 hours). With AAP's policy-as-code guard enforced (T2.11), the launch is also refused while
     remediation is disabled (RB-02).
   - **Fix forward**: leave the change, fix the cause (for example add the tag), and let the next assessment open or
     update the finding; start a new remediation with **Trigger Remediation Workflows**
     (`aigov_finding_ids: [<finding ID>]`) after the cooldown (60 minutes).
4. **Read the rollback result.** Rollback Remediation reports one of:
   - `rolled_back`: the pre-state is restored (re-read and compared);
   - `manual_required`: a step is denied to the remediation role **by design** (re-attaching an administrator
     policy, setting another boundary, recreating an inline policy). The job lists the steps; a person with IAM
     rights does them, and records it in the ticket;
   - `rollback_failed`: escalate to the platform administrator with the job output.

## Verification

- The remediation's final status (`rolled_back`, or `failed` when you fixed forward) in **Agent Detail → Remediations**
  or **Operations → Failed remediations**; the run's events in *Audit Explorer* (audit timeline of the run).
- **Reassess Agent** (`aigov_finding_id`, `aigov_governance_run_id`) re-collects the agent read-only and reports
  whether the finding's policy now passes.
- The ServiceNow incident shows the outcome.

## Rollback

Not applicable: this runbook is the rollback decision.

## Audit evidence

The Execute and Rollback jobs, the remediation record (pre-state, post-state, rollback state), the approval records
(who, when, notes), the audit events of the run, the ServiceNow incident, and the weekly *Remediation Evidence
Records* report.

## Dry run

| Step | Where | Result |
|---|---|---|
| Partial failure, rollback approval, `rolled_back` | Stage 2 F-09 with the CloudFormation test switch (jobs in the T2.12 progress log) | Passed |
| `manual_required` for an administrator re-grant | Unit tests of `remediation_rollback_plan` | Passed |
