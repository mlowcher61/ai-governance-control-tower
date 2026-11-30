# RB-08 Event pipeline degraded

**Purpose.** Restore the change-event path (AWS → EventBridge → SQS → Event-Driven Ansible → WF-03), and catch up on
anything it missed.

**Trigger / symptoms.**
- The *Operations* dashboard: change events per day drop to zero, dead letters above zero; the *Executive Overview*:
  time to detect rising.
- Reconcile and Sweep opens or updates a ServiceNow incident for dead letters.
- The rulebook activation *AI Governance - AWS Change Events* is not `Running`, or restarts repeatedly.

## Preconditions

AAP access to Automation Decisions; read access to the AWS account (console) helps for steps 3 and 5.

## Steps

1. **Check the activation.** **Automation Decisions → Rulebook Activations → AI Governance - AWS Change Events**:
   status, restart count, and the instance log (*History* tab). Common causes:
   - the reader's AWS key was rotated or deleted: launch **Issue EDA Credentials** (it issues new credentials and
     restarts the activation);
   - the activation was disabled (RB-02): enable it.
2. **Check that events reach the queue.** In the AWS console, **SQS → aigov-change-events → Monitoring**: messages
   sent per minute while agents are being changed. (While the activation runs, EDA empties the queue, so an empty
   queue is normal. **Capture Change Events** with `aigov_capture_delete: false` shows the waiting events while the
   activation is stopped; use it sparingly: each read counts as a receive, and after 5 receives an event moves to the
   dead-letter queue.) No messages sent while agents change points to AWS:
3. **Check AWS.** **Deploy AWS Event Plumbing** first checks that a CloudTrail trail is logging (EventBridge receives
   management events only then), and re-applies the rules in the agent Region and the IAM forwarder in us-east-1.
   Re-running it is safe.
4. **Dead letters.** A message goes to the dead-letter queue (`aigov-change-events-dlq`, kept 14 days) after 5
   failed receives. After fixing the cause, move them back in the AWS console: **SQS → aigov-change-events-dlq →
   Start DLQ redrive** to the source queue. The next hourly Reconcile and Sweep records the new count.
5. **Catch up.** Launch **Run Nightly Assessment** now. A full assessment re-collects every agent and opens or closes
   findings for anything the events missed. The queue keeps events 4 days, so a short outage loses nothing; for a
   longer one the full assessment is the safety net.

## Verification

- The activation is `Running` without restarts.
- A test change (add a tag to a demo agent) appears in *Operations* within about a minute and starts WF-03.
- The next Reconcile and Sweep reports zero dead letters.

## Rollback

Not applicable.

## Audit evidence

The activation history in AAP, the change events and their processing status (*Operations*, *Audit Explorer*), the
Reconcile and Sweep jobs, and the ServiceNow incident.

## Dry run

| Step | Where | Result |
|---|---|---|
| Events reach EDA within seconds; remediation's own changes suppressed | T3.02/T3.03 on mk6hb | Passed |
| Activation down: the event waits in SQS, no finding meanwhile; after the restart the finding opens (44 s) (F-20) | Stage 3 End-to-End Test, job 1316 | Passed |
| Capture Change Events read-only | mk6hb (T3.01, job 868) | Passed |
