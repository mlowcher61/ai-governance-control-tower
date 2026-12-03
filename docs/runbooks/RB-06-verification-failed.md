# RB-06 Verification failed

**Purpose.** Understand why **Verify Remediation** did not confirm a fix, and decide between waiting, rolling back,
and escalating; and handle a **contained** risk, including lifting the containment once its cause is fixed.

**Trigger / symptoms.**
- A WF-02 execution ends `verification_failed` and offers a rollback approval; a ServiceNow incident is updated; the
  finding stays open.
- A WF-02 execution ends **`contained`**: a containment change is in effect but the policy still fails (see
  [Contained](#contained-not-a-failure) below). No rollback is offered; a ServiceNow incident is opened for the owner.

## Preconditions

The remediation ID, the finding ID and the governance run ID (WF-02 execution, Verify job artifacts, ServiceNow
incident); Reassess Agent needs the last two.

## Steps

1. **Read the Verify job's artifacts.** The database decided the result from these checks:
   - `target_policy_decision`: the finding's policy, evaluated on a fresh, independent re-collection (`pass` needed);
   - `regressions`: other policies that got worse than before the remediation;
   - `simulation_admin_probes` (IAM actions): `all_denied` needed; Verify already waited up to 6 × 10 seconds for IAM
     to propagate;
   - `agent_status`: the agent must be `READY` (AgentCore) or `PREPARED` (Bedrock Agents Classic).
2. **Find the cause.**
   - **A containment that is not in effect.** A containment change (quarantine tags, a paused alias) normally ends
     `contained`; when it ends `verification_failed` instead, the re-collected agent does not show it (`containment:
     not_in_effect`): someone removed the tags or resumed the alias in the meantime. Find out who before anything else.
   - **IAM still propagating.** Rare after the built-in wait. Launch **Reassess Agent** a few minutes later
     (`aigov_finding_id`, `aigov_governance_run_id`; read-only, records a `pre_remediation` evaluation): when the
     policy now passes, the next assessment closes the finding as `no_longer_detected`.
   - **Something else changed the agent** (a `regressions` entry, or a drift event in *Operations* at the same time):
     another change raced the remediation. Talk to the owner before anything else.
   - **The agent is not ready**: check it in the AWS console (a failed prepare, a runtime update in progress).
3. **Decide** with the agent owner:
   - keep the change (decline the rollback approval in AO, or let it expire);
   - roll back (approve the rollback in AO; see RB-05 for the results);
   - escalate (the owner fixes the root cause; the next assessment closes the finding).

## Contained (not a failure)

Quarantine tags (governance tags on an **unregistered** agent: the registry values that would fix TAG-001 do not exist)
and pausing a Bedrock agent alias **hold** the risk but cannot make REG-001, TAG-001 or DATA-001 pass: those need the
owner. Plan marks such a change as containment (the approval summary says so), and Verify then checks the containment
is visible on an independent re-collection, with no regression and the agent ready. The result is **`contained`**:

- the remediation ends `contained`, the WF-02 outcome is `contained`, and **no rollback is offered** (approving a
  rollback here would undo the containment);
- the finding **stays open**, and a ServiceNow incident asks the owner to act (register the agent, record the data
  approval);
- **Agent Detail → Remediations** shows the remediation as **contained** (amber); the *Operations* funnel counts it as
  executed but not verified (its tables list in-progress and failed remediations only).

**When the owner has fixed the cause:**
1. The next assessment (nightly, or **Run Nightly Assessment**) sees the policy pass and closes the finding.
2. **Lift the containment** (remove the quarantine tags, resume the alias): the approver's decision is recorded with
   **Record Approval Decision** (`aigov_approval_kind: rollback`, `aigov_approval_source: manual`, decision, approver,
   notes), then a member of *AI Governance - Break Glass* launches **Rollback Remediation** for the remediation. The
   result is `rolled_back` (see RB-05).

## Verification

- Reassess Agent shows the current state of the finding's policy.
- After the owner's fix, the next assessment resolves the finding (`no_longer_detected`).

## Rollback

Through the rollback approval (RB-05).

## Audit evidence

The Verify job and its verification evaluation (stored with the bundle revision), the remediation record, the
approval decision, and the ServiceNow incident.

## Dry run

| Step | Where | Result |
|---|---|---|
| `verification_failed` then rollback approval and `rolled_back` (before V025, with quarantine tags) | mk6hb T2.08 (jobs 338-346) | Passed |
| `contained`: the decision rules (in effect, not in effect, regression, not a containment), the outcome, lifting by an approved rollback, audit completeness | SQL tests `test_v025_contained_outcome.sql`; filter unit tests | Passed |
| `contained` live: automatic quarantine tags on `quick_helper_bot` -> Verify `contained` -> outcome `contained`, rollback approval skipped | Stage 2 Automated Test, job 2181 (13 of 13) | Passed |
| Verified IAM fix after the propagation wait | mk6hb T2.07 (job 327) | Passed |
