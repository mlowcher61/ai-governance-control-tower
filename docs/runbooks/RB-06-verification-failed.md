# RB-06 Verification failed

**Purpose.** Understand why **Verify Remediation** did not confirm a fix, and decide between waiting, rolling back,
and escalating.

**Trigger / symptoms.** A WF-02 execution ends `verification_failed` and offers a rollback approval; a ServiceNow
incident is updated; the finding stays open.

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
   - **Containment, not a fix (expected).** Quarantine tags (governance tags on an unregistered agent) and pausing a
     Bedrock agent alias contain the risk but do not satisfy REG-001, TAG-001 or DATA-001. The result is honest:
     the risk remains until the owner registers the agent or the data approval is recorded.
   - **IAM still propagating.** Rare after the built-in wait. Launch **Reassess Agent** a few minutes later
     (`aigov_finding_id`, `aigov_governance_run_id`; read-only, records a `pre_remediation` evaluation): when the
     policy now passes, the next assessment closes the finding as `no_longer_detected`.
   - **Something else changed the agent** (a `regressions` entry, or a drift event in *Operations* at the same time):
     another change raced the remediation. Talk to the owner before anything else.
   - **The agent is not ready**: check it in the AWS console (a failed prepare, a runtime update in progress).
3. **Decide** with the agent owner:
   - keep the change (decline the rollback approval in AO, or let it expire) - the right choice for containment;
   - roll back (approve the rollback in AO; see RB-05 for the results);
   - escalate (the owner fixes the root cause; the next assessment closes the finding).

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
| `verification_failed` for containment (quarantine tags), rollback approval, `rolled_back` | mk6hb T2.08 (jobs 338-346) | Passed |
| Verified IAM fix after the propagation wait | mk6hb T2.07 (job 327) | Passed |
