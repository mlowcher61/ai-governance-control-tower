# RB-08 Event pipeline degraded

**Purpose.** Restore the change-event path (AWS → EventBridge → SQS → Event-Driven Ansible → WF-03), and catch up on
anything it missed.

**Trigger / symptoms.**
- The *Operations* dashboard: change events per day drop to zero, dead letters above zero; the *Executive Overview*:
  time to detect rising.
- Reconcile and Sweep (hourly, at :15) opens or updates a ServiceNow incident:
  - **change events waiting**: the oldest change event has waited more than 10 minutes in the queue
    (`aigov_sweep_event_backlog_minutes`), so the activation is not reading it (steps 1 and 2);
  - **CloudTrail**: no trail logs the management events change detection needs any more (step 3);
  - **dead letters**: events that failed 5 times (step 4).

  The first two are resolved by the sweep itself once the condition has cleared (audited
  `reconcile.alert_<kind>_cleared`); a dead-letter incident stays open until a person has dealt with it. A stopped
  pipeline is therefore reported within about 70 minutes of the first change it misses. While nothing changes in AWS,
  a stopped activation misses nothing and raises no alert.
- The rulebook activation *AI Governance - AWS Change Events* is not `Running`, or restarts repeatedly.

## Preconditions

AAP access to Automation Decisions; read access to the AWS account (console) helps for steps 2 to 4. The sweep reads
CloudWatch and CloudTrail with the AWS bootstrap credential (`cloudwatch:GetMetricData`, `cloudtrail:DescribeTrails`,
`cloudtrail:GetTrailStatus`).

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
   failed receives. Find out why first (**Capture Change Events**, the activation log), fix the cause, then move them
   back in the AWS console: **SQS → aigov-change-events-dlq → Start DLQ redrive** to the source queue. This stays a
   manual step on purpose. The next hourly Reconcile and Sweep records the new count.
5. **Catch up.** When the activation is running again it works through the waiting events by itself: the queue keeps
   events 4 days, so a shorter outage loses nothing. Launch **Run Nightly Assessment** now if the outage lasted longer
   than 4 days or CloudTrail was not logging (those changes never reached the queue): a full assessment re-collects
   every agent and opens or closes findings for anything the events missed. Otherwise the nightly run at 02:00 UTC is
   enough. This stays a manual decision on purpose.

## Verification

- The activation is `Running` without restarts.
- A test change (add a tag to an agent) appears in *Operations* within about a minute and starts WF-03. Use an agent
  without open findings (on the demo account `payments_dispute_assistant`): a change to an agent with open findings
  makes WF-03 start WF-02 for each of them, which opens approval requests and incidents.
- The next Reconcile and Sweep reports `event_backlog_minutes: 0`, `cloudtrail_logging: true` and zero
  `dead_letters`, and has resolved its change-events and CloudTrail incidents (launch it now instead of waiting for
  :15; CloudWatch may need a few minutes after the queue drains).

## Rollback

Not applicable.

## Audit evidence

The activation history in AAP, the change events and their processing status (*Operations*, *Audit Explorer*), the
Reconcile and Sweep jobs (`event_backlog_minutes`, `cloudtrail_logging`, `dead_letters`), the audit events
`reconcile.alert_event_backlog`, `reconcile.alert_cloudtrail`, `reconcile.alert_dead_letters` and their `_cleared`
resolutions, and the ServiceNow incidents.

## Dry run

| Step | Where | Result |
|---|---|---|
| Events reach EDA within seconds; remediation's own changes suppressed | T3.02/T3.03 on mk6hb | Passed |
| Activation down: the event waits in SQS, no finding meanwhile; after the restart the finding opens (44 s) (F-20) | Stage 3 End-to-End Test, job 1316 | Passed |
| Capture Change Events read-only | mk6hb (T3.01, job 868) | Passed |
| Healthy pipeline: the sweep reads the queue age from CloudWatch (per-minute data), CloudTrail logging, no incident | mk6hb, job 2363 (walkthrough) | Passed |
| Activation stopped, a test tag change waits: after 12 minutes the sweep opens the "change events waiting" incident (INC0011679, audited); after the restart the event is processed (`mapped`) and the next sweep resolves the incident (audited) | mk6hb, jobs 2368, 2370, 2396 (walkthrough) | Passed |
| CloudTrail alert | Not run live (stopping the organization trail is not ours to do); the same check as Deploy AWS Event Plumbing, and the decision logic tested on ansible-core 2.16 with logging, stopped, single-Region and no trails | Not run |
