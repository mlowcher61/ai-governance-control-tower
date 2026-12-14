# Operational runbooks

Step-by-step procedures for running the AI Governance Control Tower day to day and when something goes wrong
(task T3.11; planned in [docs/plan/05 §10](../plan/05-stage-three-plan.md#10-operational-runbooks)). Each runbook
describes the system **as built** and follows the same template:

**Purpose → Trigger / symptoms → Preconditions → Steps → Verification → Rollback → Audit evidence**

| Runbook | Use it when |
|---|---|
| [RB-01 Enable remediation for an account](RB-01-enable-remediation.md) | The governance board approves automated remediation for an AWS account |
| [RB-02 Emergency stop (kill switch)](RB-02-emergency-stop.md) | Remediation must stop now: an incident, unexpected changes, a change freeze |
| [RB-03 Onboard an AWS account or Region](RB-03-onboard-account-or-region.md) | A new AWS account or Region with AI agents must be governed |
| [RB-04 Add or change a governance policy](RB-04-add-or-change-a-policy.md) | A policy, its settings or its remediation mapping changes |
| [RB-05 Remediation failed](RB-05-remediation-failed.md) | Execute Remediation ended `failed` |
| [RB-06 Verification failed](RB-06-verification-failed.md) | Verify Remediation ended `verification_failed` |
| [RB-07 Approval SLA breach](RB-07-approval-sla-breach.md) | A remediation waits for approval too long, or its approval expired |
| [RB-08 Event pipeline degraded](RB-08-event-pipeline-degraded.md) | Change events stop arriving, or dead letters appear |
| [RB-09 Audit chain verification failure](RB-09-audit-chain-failure.md) | Reconcile and Sweep reports a broken audit hash chain |
| [RB-10 Rotate credentials](RB-10-rotate-credentials.md) | A secret is due for rotation or may be exposed |
| [RB-11 Database backup and restore](RB-11-database-backup-and-restore.md) | Backups, restore drills, or recovering the governance database |
| [RB-12 Reset the demo environment](RB-12-reset-demo-environment.md) | Before or after a customer demo |

**Jobs end in `Error` instead of `Failed`** ("Unexpected empty line encountered during worker stream", "unable to
retrieve container logs"): AAP lost the job pod, not the playbook. Launch **AI Governance - Check Cluster Health**
(read-only). It reports node pressure and free disk, warning events (evictions, image garbage collection) and AAP pods
that restarted, which usually names the cause. Short, frequent jobs such as Export Governance Traces show it first.
On a single-node cluster, a node low on disk evicts job pods: free disk space on the node. **AI Governance - Delete Failed Pods** removes the evicted and crashed pods in a namespace (default `aap`), which still hold disk space and keep their images from being cleaned up. **AI Governance - Demo Cluster Components** inspects, and on confirmation removes, the optional products that take the most disk on a single-node demo cluster (the Lightspeed chatbot, the AAP portal, OpenShift Virtualization).

## Conventions

- **"Launch *Name*"** means: in Ansible Automation Platform, **Automation Execution → Templates → AI Governance -
  *Name* → Launch**. Every job template, workflow and schedule name starts with `AI Governance - `; the runbooks leave
  the prefix out.
  Extra variables are typed in the launch prompt as YAML, for example `aigov_policy_profile: production`. Templates
  that ask for variables at launch show the prompt; for the others, the job template defaults apply.
- Every job keeps its full output in AAP. **The AAP job ID is evidence**: write it in the change or incident ticket.
- **Dashboards** are in Grafana, folder *AI Governance* (Executive Overview, Operations, Audit Explorer, Agent
  Detail, Inventory and Findings, Value and ROI). The Grafana URL is printed by *Deploy Platform Services*.
- **Approvals** are given in automation orchestrator (AO), in the WF-02 execution waiting for a decision. An approval
  expires after **4 hours** and is then treated as a rejection (recorded as `expired`). When ServiceNow is configured,
  each approval request also opens a ServiceNow incident for the approver group, resolved when the decision is
  recorded (RB-07). Who may approve is set in
  `ao_workflows/config/approvers.yml` (AAP user names); each approver must have signed in to AO once before **Apply AO
  Workflows** runs, otherwise any authorized AO user can approve.
- **Finding IDs** (needed by several jobs) are in the ServiceNow incident (correlation ID `aigov-finding-<ID>`), in the
  input of a WF-02 execution, and in the artifact `findings_for_explanation` of an Evaluate Governance Policies job.
  The dashboards do not show them.
- **Settings** for your platform live in `aap_config/vars/customer.yml` (copied from `customer.example.yml`); after a
  change, run `ansible-playbook aap_config/configure_aap.yml` again (see [aap_config/README.md](../../aap_config/README.md)).
- Nobody, including administrators, edits the audit trail (`aigov.audit_events`). The runbooks never ask for it.

## Roles

| Role | Does |
|---|---|
| Platform administrator | Runs the platform jobs (deploy, publish, backup, restore, credentials) in AAP |
| Governance owner | Owns the policies and the remediation profile; approves policy changes |
| Approver | Approves or rejects remediations and rollbacks in AO (never the agent's owner); listed in `ao_workflows/config/approvers.yml` |
| Break glass | Members of the AAP team *AI Governance - Break Glass*: the only people who may launch Execute and Rollback Remediation directly |
| Agent owner | Named in the registry; contacted when their agent is affected |

## How these runbooks were checked

See the table at the end of each runbook ("Dry run"). The steps that change nothing were run on the demo cluster;
the disruptive ones (a full database replace, a real security incident) were rehearsed where it is safe: a local
PostgreSQL for the restore, a drill for the kill switch. A desk walkthrough against the code (every job, variable,
default and path) found 10 contradictions and a list of gaps, all fixed (T3.11 progress log). A **walkthrough by a
second engineer** on your team is still the acceptance step for T3.11.
