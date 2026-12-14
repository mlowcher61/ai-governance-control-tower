# Progress log

What was built, what it proved, what went wrong and how it was fixed, and what was decided, task by task.
The README's *Implementation status* table has the one-line summary; this log has the detail. Environment
facts are in [plan/environment-validation.md](plan/environment-validation.md), verified automation orchestrator
executions in [../ao_workflows/reference/VERIFIED.md](../ao_workflows/reference/VERIFIED.md), and decisions in
[plan/13-open-questions.md](plan/13-open-questions.md).

**Stage 1 is complete (2026-11-20).** Stage 0 and T1.01 were built on cluster **t5d26** (2026-11-17 to 2026-11-19); see environment-validation.md
sections 1-7. Everything below runs on cluster **mk6hb**.

---

## 2026-11-19 - Move to cluster mk6hb, rebuilt from config as code only

**What happened.** Work moved to mk6hb (AAP controller 4.8.13; AO API 1.3.2; a separate, empty AWS sandbox,
account 505889097019). The environment was rebuilt with the repository's config as code only, which also tested
the new-user steps.

**Results.** Check Environment (job 40) found the AWS account; governance roles (43) and demo agents (44)
deployed; Verify AWS Baseline (46) passed with all four AgentCore runtimes `READY`; Deploy Platform Services (48)
passed every acceptance check; V001 applied (49) and the re-run changed nothing (51).

**Problems found and fixed.**
- `~/.ansible/collections` on the workstation contains ansible-lint *mock* modules (empty stubs) for
  `ansible.controller`, `kubernetes.core` and others, so config as code failed. Real collections were installed into
  the repository's git-ignored `./collections`, which `ansible.cfg` searches first. The home directory was not
  changed; reinstall those collections there if other projects need them.
- `customer.example.yml` now starts with the prebuilt public EE (`quay.io/locust61/ai-governance-ee:0.1.0`), which
  is what made a fresh cluster work immediately.

## 2026-11-19 - T1.02 Inventory API layer

**Built.** Migration V002: the Stage 1 `api` functions (discovery runs and records, registry load, evaluation
inputs and results, the finding lifecycle, AI explanations, audit append), read-only views, and one PostgreSQL
role per caller. The `jwt_hs256` module and **AI Governance - Issue API Tokens** sign one token per role and store
it in the AAP credential *AI Governance - Inventory API (role)*. SQL tests cover the whole privilege matrix and
every function; HTTP tests run through a real PostgREST (CI and `database/tests/run_local.sh`).

**Results.** V002 applied (job 55); tokens issued and checked (job 56: every token runs as its own role, 15/15
read-only HTTP checks, no token in the job output).

**Problems found and fixed.**
- Functions called inside a view run with the *caller's* privileges: the evaluator needed the two date helpers.
- **Config as code wiped the issued tokens on every run.** The credential module treats a different set of input
  keys as a change; the credentials did not send `token`, so each run patched it away. They now send an empty
  `token` key, and a re-run keeps all six tokens.

## 2026-11-19 - automation orchestrator on mk6hb

**Results.** After the AO service account `claude-work-access` was made project-admin in `default` (a fresh token
was needed after the grant), `configure_ao.yml` created `aigov-trigger` (`project-user`) and stored its client
credential in AAP; **Apply AO Workflows** (job 62, as `aigov-trigger`) published the test workflows; the loader test
and LLM smoke test executions completed.

**SSRF allowlist.** The AO UI could only grant project roles, so no AO identity could change AO settings. New job
template **AI Governance - Configure AO Network Allowlist** sets `APP_INTEGRATION_URL_ALLOWED_HOSTS` in the
`ao-admin-settings` ConfigMap that every AO deployment loads (the same approach as sales.demos). It **merges**: the
existing value also held `maas-rhdp.apps.maas.redhatworkshops.io`, which the LiteMaaS integration needs.
First run restarted AO (job 71); re-runs (87, 89) change nothing; the value is checked inside a running ao-worker pod.

**Problems found and fixed.** The execution environment runs ansible-core 2.16: it parsed the stored JSON value into
a list, `union` reordered hosts on every run (so AO restarted every time), and a templated `"[...]"` string turns back
into a list. The job now sorts, compares sets, decides the restart in its own step, and writes one key as a merge patch.

**Watch out.** sales.demos' "AAP Ecosystem - Configure Automation Orchestrator" writes the same ConfigMap with only
the AAP host. Re-run Configure AO Network Allowlist after it.

## 2026-11-19 - T1.03 Contracts

**Built.** Nine versioned JSON Schemas in `schemas/` (discovery record, registry, policy input, policy result,
evaluation result, findings for explanation, AI explanation, job artifacts, shared definitions), with the key rules
written into the schemas: explicit evidence status, no silent compliance, risk category bands, remediation only on
fail, AI output cannot carry decisions, AI input excludes owner-controlled text. Fixtures for the four demo agents
in `policies/fixtures/`. A database test proves the Inventory API turns the discovery fixtures into exactly the
policy-input fixtures.

**Decision.** Risk bands: medium starts at 21 (low is 20 or less), so the payments agent (score 20) is low, as the
plan's demo table intended.

## 2026-11-19 - T1.04 Custom read modules

**Built.** `iam_role_permissions_info` (trust policy, tags, managed and inline policy documents, permissions
boundary, in the contract identity shape), `bedrock_agent_details_info` (Bedrock Agents Classic: tags, guardrail,
KMS key, knowledge bases and S3 data sources with bucket classification, collaborators; never returns the agent
instruction), and an evidence mode plus the contract simulation map for `iam_policy_simulation_info`. AccessDenied
always becomes the evidence status `access_denied`, never "nothing found". 37 unit tests with the botocore Stubber;
the full `ansible-test sanity` suite is clean and runs in CI.

**Results.** Verify AWS Baseline (job 94) reads the four demo execution roles through the discovery role:
AdministratorAccess, and allowed administrator actions, only on `quick_helper_bot`.

**Problems found and fixed.** Sanity found invalid YAML in the T1.02 `jwt_hs256` documentation.

**Limitation.** AWS put Bedrock Agents into maintenance mode on 2026-07-30 ("Bedrock Agents Classic"): `CreateAgent`
is refused for accounts with no Bedrock Agents activity in the past 12 months, which includes these accounts (never
used; inferred from the documented rule, not called). The Classic module is therefore tested with stubbed responses only.

## 2026-11-19 - T1.06 AgentCore discovery

**Built.** `agentcore_runtime_info` (never returns runtime environment variables), the `agentcore_discovery_record`
filter (unit tests rebuild the four demo fixtures exactly), roles `discover_ai_agents`, `discover_aws_agentcore` and
`inventory_api` (API calls that never print the token), self-contained schema copies in `schemas/bundled/` for
`ansible.utils.validate`, and job templates **Discover AI Agents** and **Check Inventory**.

**Results.** Discovery (job 98) recorded the four agents; the repeat (99) found all four unchanged (no new history);
Check Inventory (103) confirmed evidence collected, valid policy inputs, and AdministratorAccess only on
`quick_helper_bot`.

**Decision.** ansible-lint's `var-naming[no-role-prefix]` is skipped: the project deliberately shares `aigov_`
variables across roles and credentials (reason recorded in `.ansible-lint`).

## 2026-11-19 - T1.07 Governance registry as code

**Built.** `inventory/registry/owners.yml` and `registrations.yml` (the demo scenario; `quick_helper_bot`
deliberately unregistered; matching includes the account ID) and **Load Governance Registry**, which validates the
files, records the Git commit, and re-matches every agent. Contract tests keep the files valid and in step with the
fixture registry.

**Results.** Job 106 registered three agents; job 108 recorded commit `9ae5d1c` and re-matched none (stable); a
later discovery (111) kept the registrations; Check Inventory (110, 113) confirmed them.

**Problem found and fixed.** An AAP job's project copy has no `.git`; AAP passes the synced commit in the
`PROJECT_REVISION` environment variable, which the job now uses.

## 2026-11-19 - T1.08 Governance policies (OPA / Rego)

**Decision: Rego library.** The suggested library
[ynotbhatc/rego_policy_libraries](https://github.com/ynotbhatc/rego_policy_libraries) (Apache-2.0; its tests pass on
OPA 1.22.4) evaluates organization-level attestations (ISO 42001, EU AI Act, NIST AI RMF) and AI actions, not
individual cloud agents, and uses a different input/output format. Chosen approach (hybrid): our own library and 10
per-agent policies in our contract; each result cites the library's control IDs, pinned to commit `9d26ac4`
(for example AIGOV-IAM-001 automates CIS AWS v7 7.1.3, which CIS lists as a manual check). A Stage 3 roll-up that
feeds our findings into the library's framework modules is planned.

**Built.** `policies/governance` (library, 10 policies, risk score, entry point), settings in `data.json`, 55 unit
tests (99.2% coverage), golden decisions for the four demo agents (contract-checked in CI), and **Publish Governance
Policies**: tests the bundle in a Kubernetes Job with the server's own OPA image and refuses failures, replaces the
policies and restarts OPA only on change, verifies the golden decisions on the live server, and rolls back on a
mismatch. The plan's §7 sketches were corrected where testing showed wrong results (AgentCore data sensitivity from
the tag or registry, approvals by date, IAM-002 wildcard matching, remediation only on fail, explicit nulls).

**Results.** Job 141 published and verified; job 143 (negative self-test) was refused (`FAIL: 1/56`) without touching
the live policies; job 145 needed no restart.

**Problems found and fixed.** OPA loaded every file twice from the ConfigMap's hidden `..data` folders (fixed with
`--ignore=.*` on the server and the check Job); ConfigMap keys broke on ansible-core 2.16 regex backreferences; a
finished check Job was reused for different content, so the first self-test passed (the Job name is now a hash of the
exact content).

**Not done.** The Regal linter: downloading and running it was blocked by the permission checker. Correctness is
covered by `opa check --strict`, the tests and the golden decisions.

## 2026-11-20 - T1.10 Evaluate job

**Built.** Migration V003 `api.findings_for_explanation` (what the AI may see: structured fields, owner-controlled
values masked, safe characters only, length limits, next steps from the policy's remediation text; evaluator only)
and **Evaluate Governance Policies** (policy inputs, OPA, contract check, record the result, sanitized findings,
artifacts). The CI database test now runs the whole chain from fixtures to AI-safe findings. Check Inventory also
checks compliance, risk and the exact open findings per agent.

**Results.** Job 154: 1 compliant, 2 noncompliant, 1 unknown, 9 findings for the AI; the repeat (156) opened no
duplicates; Check Inventory (157) confirmed everything.

**Not shown live yet.** Automatic closing of a finding once fixed (covered by SQL tests); planned for T1.13.

## 2026-11-20 - T1.11 WF-01 Governance Assessment

**Built.** WF-01 (Discover, Evaluate, condition, AI explanation, Record, Summary; each branch ends in its own summary
node because AO's join behavior is unproven), **Record AI Explanations**, **Publish Assessment Summary**, and
migration V004 `api.complete_governance_run`.

**Results.** Execution `98433f4f` recorded 9 of 9 AI explanations; execution `c559f2d6` took the nothing-to-explain
branch (see VERIFIED.md). Confirmed on this AO build: condition ports are `true`/`false`; numbers compare; an array
from the AI step reaches the AAP job as a JSON list.

**Problems found and fixed.**
- **Config as code wiped the AO trigger credential** (same class as the tokens: an empty `client_id` counted as a
  change). Config as code now only creates that credential (`state: exists`).
- `configure_ao.yml` could not recover: it now re-issues the credential when AAP no longer holds a working one and
  disables the orphaned one (`nx_sa_13274b...`).
- The local podman VM clock drifted 19 minutes after sleep, which broke the local token tests (environment only):
  `podman machine ssh "sudo date -u -s @$(date -u +%s)"`.

## 2026-11-20 - T1.12 Grafana dashboards

**Built.** Migration V005: 11 reporting views (the only thing the dashboards query, as `grafana_ro`). Dashboards
**AI Governance - Inventory and Findings** and **AI Governance - Agent Detail** in `dashboards/json/`, published by
Deploy Platform Services, which restarts Grafana only on change and checks the dashboards live. CI runs every panel
query as `grafana_ro` on the demo data.

**Results.** Job 182: both dashboards loaded once each; 24 panel queries ran through Grafana.

**Open.** A visual review of the layout for customer demos (the automated checks prove the queries and data).
The README's getting-started steps now run the AO allowlist right after configuring AO.

## 2026-11-20 - T1.13 Demo reset, Stage 1 end-to-end test, rehearsal

**Built.**
- Migration V006: `api.reset_demo`, which works on demo-tagged agents only. It resolves their open findings as
  `demo_reset`, marks them not evaluated, deletes nothing, and writes a `demo.reset` audit event. Only the remediator
  role may call it. It also adds the views `api.agent_assessment` and `api.governance_runs` for the acceptance checks.
- Modules `iam_role_managed_policies` and `agentcore_runtime_tags`. The certified `amazon.aws.iam_role` module also
  manages instance profiles and role paths, which needs permissions the least-privilege `AIGovDemoResetRole` rightly lacks.
- `playbooks/demo/vars/demo_baseline.yml`, contract-tested against the demo CloudFormation and the deploy playbook's
  stack tags. Job template **Reset Demo Agents** and the AAP workflow **Reset Demo Environment**
  (Reset Demo Agents → Load Governance Registry → Publish Governance Policies).
- **Stage 1 End-to-End Test**: three cycles of reset + WF-01, checking acceptance A1-1 to A1-7 per cycle, then A1-8
  (identical end state) and A1-9 (VERIFIED.md). The AO run steps are shared with `run_workflow.yml`
  (`ao_workflows/tasks/run_one.yml`).
- The demo script (docs/plan/11) and README use the real workflow, dashboard and Rego file names, and the README has a
  *Running the Stage 1 demo* section.

**Results.** Reset Demo Environment ran and was idempotent (workflow jobs 201, then 206 with no changes). **Job 224:
Stage 1 acceptance A1-1 to A1-9 passed in 3 consecutive cycles with an identical end state:**

| Agent | Registration | Status | Risk | Open findings |
|---|---|---|---|---|
| payments_dispute_assistant | registered | compliant | low (20) | none |
| quick_helper_bot | unregistered | noncompliant | critical (100) | DATA-001, IAM-001, MDL-001, OWN-001, REG-001, RSK-001, TAG-001 |
| hr_faq_agent | registered | noncompliant | low (10) | RSK-001 |
| research_runtime | registered | unknown | low (5) | MDL-001 |

**Problems found and fixed.**
- **A YAML `true` became the tag value `"True"`.** That would silently break the IAM conditions, which compare against
  `"true"`. Tag values are now normalized (caught by a unit test).
- **AWS refuses to remove `aws:` system tags.** CloudFormation adds `aws:cloudformation:*` tags to every runtime. The module
  now never touches `aws:` tags (found on the first live run).
- **The first reset removed the stack tags `aigov:component` and `aigov:managed-by`.** CloudFormation propagates them from the
  stack, not from the template, and the baseline missed them. They are now part of the baseline, contract-tested, and restored.
- **The first end-to-end run (job 211) failed at its own acceptance check.** Counts are strings on ansible-core 2.16 (the EE),
  and my local simulation used 2.21. The checks now convert counts to numbers, and the simulation is run on ansible-core 2.16 too.

## 2026-11-20 - Stage 2 begins: T2.01 Remediation catalog, authorization and route policies

**Built.**
- `policies/data/governance/remediation_catalog`: every remediation the solution can perform, with impact,
  reversibility, platforms and automatic eligibility. It adds `agentcore_apply_governance_tags`, because the demo agents are
  AgentCore runtimes and the T1.13 `agentcore_runtime_tags` module can implement it.
- `policies/data/governance/policy_actions`: policy → actions. This is now the **single source** for the `action_types`
  in each failing result (they were listed per policy, and some named actions that did not exist).
- `governance.remediation.authz`: eligibility (enabled, account allowlist, violation only, attempts, cooldown, exempt),
  action choice (narrowed by `applicable_actions` that the Plan job derives from the real pre-state), and approval reasons.
- `governance.remediation.route`: halt, simulate, approval or auto. Anything uncertain forces approval.
- **The committed default stays detection-only** (`enabled: false`, `mode: detect_only`, enforced by a test). The demo
  profile (`policies/overlays/demo/remediation.json`) is applied only by **Publish Governance Policies** with
  `aigov_policy_profile: demo`, and allows only `aigov_aws_account_id`. The platform info reports the active
  remediation mode, and the publish job checks it on the live server.

**Tests.** 29 new Rego tests (84 total, 99.4% coverage): every denial and approval reason, every route row, catalog
consistency. They were mutation-checked: enabling remediation in the default, or naming an unknown action, makes the tests fail.

**Results.** Publish Governance Policies (job 259): 84/84 tests in the server's OPA image; golden decisions 4/4 on the
live server; remediation disabled (detect_only).

**Decisions (plan refinements).**
- Approval is required for every environment except development and sandbox. That includes unknown environments,
  fail-closed (the plan said production only).
- Approval is also required when the catalog marks an action as not automatically eligible (in addition to the
  configured automatic list).

**Problems found and fixed.** On ansible-core 2.16 (the EE), `fileglob` returns nothing for a wildcard directory
(`*/data.json`); the publish job uses `find`. Found by simulating on 2.16 before deploying, as T1.13 taught.

## 2026-11-20 - T2.02 Remediation lifecycle in the database

**Built.** Migration V007: `api.get_finding_context`, `begin_remediation`, `update_remediation`, `record_approval`,
`close_finding` and `record_outcome` (remediator role only), the view `api.remediations`, an approval `kind`
(remediation or rollback), and an explicit table of allowed status transitions. The finding's status follows its remediation
(planned → awaiting approval → remediating → verifying → resolved, or back to open).

**Safety rules enforced by the database itself, whatever a job sends** (beyond the plan's function list):
- only the action OPA selected, only for an eligible violation (never for insufficient evidence), only on an open finding;
- straight from `planned` to `approved` only when OPA permitted automatic remediation; otherwise only `record_approval`
  approves, rejects or expires it, and approvals and rejections need a named approver;
- a dry run never reaches `executing`;
- `rolled_back` only after an approved **rollback** approval (plan §9.2: rollback is never automatic);
- `close_finding` needs a verified remediation and a *verification* evaluation in which the finding's policy passed;
- one active remediation per finding: a second attempt is a conflict (HTTP 409);
- rejected, failed and rolled-back outcomes start the cooldown that OPA checks;
- every step writes an audit event (`remediation.planned`, `approval.requested`, `approval.decided` as the human
  approver, `remediation.executed`, `verification.passed`, `finding.resolved`, `rollback.executed`, ...).

**Tests.** `database/tests/test_v007_remediation.sql` follows the approval path end to end, then the automatic path, a dry run,
a failure with rollback, cooldown, rejection and the concurrency conflict. It was mutation-checked: removing the
approval-bypass guard or the selected-action guard makes the matching test fail.

**Results.** V007 applied on mk6hb (job 261). CI green.

## 2026-11-20 - T2.03 Get Finding Context and Reassess Agent

**Built.**
- **AI Governance - Get Finding Context** (remediator credential): reads `api.get_finding_context` and publishes the
  finding, agent, environment, attempts, cooldown and exempt status, with a new remediation run ID. An unknown finding
  does not fail the job: it reports `finding_status: not_found`, so WF-02 can branch on it.
- **AI Governance - Reassess Agent** (discovery AWS role + evaluator credential): re-collects one agent from AWS (the
  AgentCore adapter, filtered to that runtime), then rebuilds its policy input with the live state (new filter
  `policy_input_refresh`; registration and IDs from the inventory). It asks OPA and records the evaluation with purpose
  `pre_remediation`, which never changes findings. The finding's policy gives the assessment: `compliant` (the finding is
  stale), `noncompliant`, `missing_evidence` or `error` (filter `reassessment_outcome`). Errors are reported as
  `assessment: error`, never as a failed job.
- The decision does not depend on the last discovery run, and the job cannot rewrite the inventory. Verify Remediation
  (T2.07) will reuse it.
- Contracts: `artifacts.v1` gains `finding_context` and `reassess`. The `inventory_api` wrapper can accept expected
  error responses.

**Tests.** The refresh filter rebuilds all four stored policy inputs exactly from their discovery records; the outcome
filter is tested for every decision, including a stale finding (live pass gives `compliant`). Get Finding Context
artifacts were simulated on ansible-core 2.16 for both the found and the not-found case.

**Results on mk6hb.** Get Finding Context: `quick_helper_bot` IAM-001 (job 266, full context), unknown finding (268,
`not_found`). Reassess: IAM-001 `noncompliant` critical (274), MDL-001 `missing_evidence` (275), HR RSK-001
`noncompliant` (277), unknown finding `error` with the reason (278). Check Inventory (279): findings unchanged.

**Not shown live.** A stale finding (`compliant`) needs AWS or the registry to change after an assessment. It is covered by
unit tests and will be shown live in T2.07: after a remediation, the reassessment of the fixed finding must be compliant.

---

## 2026-11-20 - T2.04 Plan Remediation

**Built.**
- **AI Governance - Plan Remediation** (`playbooks/remediation/plan.yml`; AWS bootstrap + discovery role + Inventory API
  remediator credentials). For one open violation it:
  1. reads the finding context and captures the **pre-state** read-only (execution role policies, boundary, trust policy,
     tags; runtime tags);
  2. works out the actions that fit the pre-state (filter `remediation_applicable_actions`) and asks OPA
     `governance.remediation.authz`;
  3. **dry-runs** the selected action with the real modules in check mode (managed policies, boundary, runtime tags);
  4. checks the AI recommendation against `schemas/ai-recommendation.v1.json` (`remediation_ai_check`). It is advisory only:
     output that fails its contract is neither shown to the approver nor stored;
  5. computes the **blast radius** (`remediation_blast_radius`): other agents on the same role, or a trust policy that
     admits other principals, gives `yes`; incomplete evidence gives `unknown`;
  6. asks OPA `governance.remediation.route` for `auto`, `approval`, `simulate` or `halt`;
  7. records the remediation (`begin_remediation`, always with OPA's action) and moves it to `awaiting_approval`,
     `approved` or `skipped` (simulate); writes a Markdown **approval summary** (finding, planned change, blast radius,
     rollback, OPA reasons and bundle, AI advisory, owner and separation of duties).
  Any problem gives `route: halt` with the reason; nothing is changed in AWS.
- **V008**: `get_finding_context` adds `agents_sharing_role`, tags and the registry facts (owner, environment, data
  classification).
- New filter `remediation_governance_tags`: registry values when the agent is registered, quarantine tags otherwise;
  owners are never invented.
- Contracts: `ai-recommendation.v1.json` and `artifacts.v1.json#/$defs/plan`, with examples.

**Problem found and fixed.** The demo profile could never be published: the overlay was included in the data of the
policy check Job, so the test "the committed default is detect_only" refused the bundle (job 286; the live policies
were not touched). The check Job now always tests the committed settings. The profile changes only the serving bundle,
whose remediation settings are checked on the live server (commit b7257f4).

**ansible-core 2.16 findings** (simulated before deploying): a `set_fact` of the string `yes` becomes boolean `true`, so
yes/no values are kept as booleans and converted where used. `omit` inside a nested dict is not removed, so request
bodies are built with `combine`. The template lookup trims newlines after block tags, so the summary template keeps
each tag on its own line.

**Tests.** Unit tests for the four filters (76 in total), V008 SQL tests, schema examples (128), and the plan Jinja on
ansible-core 2.16 with the AI recommendation as an object, as JSON text, invalid, and empty.

**Results on mk6hb.** V008 applied (job 282). Default settings: route `halt`, with every OPA reason (job 285). Demo
profile published (job 288). `quick_helper_bot` IAM-001 (job 291): route `approval`, remediation
`320f53ea-43db-4feb-9ede-155870a7fa14` awaiting approval. Planned change: attach `aigov-approved-agentcore-runtime-basic`,
detach `AdministratorAccess`. Blast radius `no`, rollback `yes`, AI agrees. Finding status `awaiting_approval` (job 293).
A second plan halts (job 294). Reassess still finds the role noncompliant, so the dry run changed nothing in AWS (job 295).

**Not shown live.** The `auto` and `simulate` routes and an invalid AI recommendation (covered by unit tests, the
simulation and the OPA route tests). The OPA decision ID is empty because OPA decision logging is not enabled; the
bundle revision identifies the policy version.

**Left in place for T2.05.** The demo profile stays published on mk6hb, and remediation `320f53ea…` awaits approval.
Republish with the default profile to turn remediation off.

---

## 2026-11-22 - T2.05 Execute Remediation (IAM actions)

**Built.**
- **AI Governance - Execute Remediation** (`playbooks/remediation/execute.yml`; AWS bootstrap + **remediation role** +
  Inventory API remediator). It acts only on the recorded remediation (`api.get_remediation`); the action, target and
  pre-state come from the database. The job template takes only the two IDs (survey) and runs one at a time.
  1. Preconditions. Any failure gives `status: refused`, changes nothing, and marks an approved remediation `skipped`:
     - the remediation is `approved`, in `enforce` mode, and belongs to the run;
     - the action is implemented;
     - the execution role did not change since the pre-state (filter `remediation_state_drift`: managed policies, boundary,
       inline policies);
     - OPA authorizes the same action again now (approval is not authorization by itself).
  2. Executes with `AIGovRemediationRole`. The session name contains the governance run ID (CloudTrail correlation).
  3. Re-reads the role and stores `succeeded` or `failed` with the post-state.
- Role `remediate_ai_agent`, one task file per action:
  - `iam_replace_managed_policy`: attach the approved policy, then detach admin policies (`remediation_policy_sets`);
  - `iam_apply_permissions_boundary`;
  - `iam_remove_inline_policy`: certified `amazon.aws.iam_policy`;
  - `agentcore_apply_governance_tags`.
- **V009**: `api.get_remediation`. `record_approval` refuses an approval by the agent's registered owner (by owner ID,
  e-mail or name), which is separation of duties enforced in the database.
- **AI Governance - Record Approval Decision** (interim): records a named approver's decision. Only AAP administrators can
  launch it. T2.10 replaces the typed approver with the decision read from the AO approvals API.
- Contracts: `artifacts.v1.json#/$defs/execute` and `approval_decision`.

**Decisions.**
- Managed policies and boundary use the project module `iam_role_managed_policies`, not certified `amazon.aws.iam_role`.
  `iam_role` requires the trust policy on every call and would rewrite it if it differed, and the remediation role is
  deliberately not allowed to change trust policies.
- `iam_tag_role` is in the catalog but no policy maps to it, so OPA never selects it; it is not implemented (refused if
  ever selected).
- Bedrock Agents Classic actions follow in T2.06.

**Problems found and fixed.**
- New API functions were not callable after a migration (PostgREST schema cache, job 309). `migrate.sh` now sends
  `NOTIFY pgrst, 'reload schema'` on every run (job 313).
- The local tool environments in `/tmp` were lost in a restart. They were rebuilt in `~/.cache/aigov`.

**Tests.** Unit tests for the three new filters (80 in total), V009 SQL tests (grants, record, owner refused by ID,
e-mail and name, another approver accepted), schema examples (140), and the Execute Jinja on ansible-core 2.16
(succeeded and refused paths).

**Results on mk6hb** (remediation `320f53ea-43db-4feb-9ede-155870a7fa14`, `quick_helper_bot` IAM-001):

| Step | Job | Result |
|---|---|---|
| V009 applied; schema cache reload | 307, 313 | done |
| Execute before approval | 315 | `refused`; nothing changed; still awaiting approval |
| Approval recorded by the user (human) | 316 | `approved` |
| Execute | 318 | `succeeded`: attached `aigov-approved-agentcore-runtime-basic`, detached `AdministratorAccess` |
| Execute again | 320 | `refused` (remediation is `succeeded`) |
| Reassess | 321 | IAM-001 `pass` (the stale-finding case from T2.03, now shown live) |
| Get Finding Context | 322 | finding `verifying` |

**Not shown live.** Drift refusal, failed execution, the boundary, inline-removal and tag actions (unit tests and
simulation). There is no AO approval yet, because WF-02 is T2.09. The approval was recorded with the interim AAP job.

**Left in place for T2.07.** The `quick_helper_bot` role is remediated and the finding awaits verification. Reset Demo
Agents restores the original policies.

---

## 2026-11-22 - T2.07 Verify Remediation

**Built.**
- **AI Governance - Verify Remediation** (`playbooks/remediation/verify.yml`; AWS bootstrap + **discovery** role +
  Inventory API remediator):
  1. For IAM actions, IAM policy simulation of the administrator probes (`admin_probe_actions` from OPA), retried 6 × 10 s
     until they are denied (IAM is eventually consistent).
  2. Independent re-collection of the agent with the read-only discovery role and the discovery adapter, never the
     remediation role. Then an OPA evaluation with purpose `verification`.
  3. `api.record_verification` decides. Problems before the decision give `status: error` and leave the remediation
     unchanged, so Verify can run again. The functional smoke test (P1) is not implemented (`functional_check: skipped`).
- **V010 `api.record_verification`**: in one transaction it records the verification evaluation and computes two checks
  itself:
  - the target policy decision;
  - regressions: policies that passed in the agent's last evaluation before the remediation and fail now.

  It combines them with the AWS checks the job reports (probes denied, agent READY). If all pass, the remediation is
  `verified` and `api.close_finding` resolves the finding as `remediated`. Otherwise it is `verification_failed`, with a
  check-by-check report in the record and the audit. A regression also opens a new finding.
- Filters `remediation_probe_check` and `remediation_simulation_checks`. Contract `artifacts.v1.json#/$defs/verify`.

**Decision.** Verify must both record an evaluation and change the remediation, and AAP allows only one credential of
each custom type per template. So the decision is one remediator database function, and the remediator also reads
`api.evaluation_inputs` (the privilege-matrix test was updated). The database, not the playbook, decides "verified",
as with the other safety rules.

**Tests.** V010 SQL tests:
- grants;
- invalid check values refused;
- verified, with the finding resolved as remediated;
- a second verification refused;
- a regression (TAG-001 pass to fail) fails and opens a new finding;
- an admin probe still allowed fails even when OPA says pass.

Also unit tests (82), schema examples (150), and the Verify Jinja on ansible-core 2.16.

**Results on mk6hb.** V010 applied (job 326). **Verify (job 327): `verified`.** Details: IAM-001 `pass`, 0 regressions,
probes `all_denied`, agent `READY`, finding `resolved` (remediated), verification evaluation `4597cdca`. This is the
first full closed loop on the demo: detect, plan, human approval, execute, verify, resolve. A second Verify makes no
decision (job 329, `error`, remediation unchanged).

Check Inventory now fails (job 331) as expected: it compares with the demo baseline, which still expects IAM-001 on
`quick_helper_bot`. Reset Demo Environment restores the baseline.

**Not shown live.** `verification_failed` (regression, probes still allowed, agent not READY): covered by the SQL tests.

---

## 2026-11-22 - T2.08 Rollback Remediation

**Built.**
- **AI Governance - Rollback Remediation** (`playbooks/remediation/rollback.yml`; AWS bootstrap + remediation role +
  Inventory API remediator). The job template takes only the two IDs (survey) and runs one at a time.
  - Preconditions (refused, nothing changed): the remediation is `failed` or `verification_failed`, a human-approved
    rollback approval is recorded, and a pre-state exists.
  - Rollback plan (filter `remediation_rollback_plan`), from the pre-state and what AWS shows now:
    - `nothing`: already at the pre-state;
    - `automated`: every step is allowed to `AIGovRemediationRole`. That covers detaching the approved policy after a
      partial failure, removing a boundary that was not there before, and undoing governance tags (only the keys the
      remediation added; other tags are kept);
    - `manual`: a step would re-attach a non-approved policy (for example AdministratorAccess), set another boundary or
      recreate an inline policy. The remediation role is denied these by design (**Q-11, decision a**). Nothing is
      changed, and the steps are listed in the artifacts and in a `rollback.manual_required` audit event.
  - Automated: runs the steps, re-reads AWS, requires the pre-state to be restored, and stores `rolled_back` or
    `rollback_failed`. The database requires the rollback approval for both.
- **Record Approval Decision** takes `aigov_approval_kind` (`remediation` or `rollback`).
- Contract `artifacts.v1.json#/$defs/rollback`.

**Problem found and fixed.** `agentcore_runtime_info` first lists all runtimes (`ListAgentRuntimes`), which the
remediation role may not do. Execute's post-state had silently recorded no runtime tags. `agentcore_runtime_tags` now
returns `tags_before`. A check-mode call with no tags reads them using only `ListTagsForResource`, and Execute and
Rollback both use it, so the role did not have to be widened.

**Tests.** The rollback plan in unit tests (89 in total):
- replacing an admin policy rolls back manually;
- a partial failure rolls back automatically;
- the pre-state needs nothing;
- boundary rollback is automated or manual depending on the previous boundary;
- inline rollback is manual;
- tags are restored for the remediation's keys only;
- an unknown action is manual.

Also schema examples (158) and the Rollback Jinja on ansible-core 2.16 (automated tags, manual admin).

**Results on mk6hb** (`quick_helper_bot` AIGOV-REG-001, remediation `9368225f-8c95-4184-9084-762fc4219138`):

| Step | Job | Result |
|---|---|---|
| Plan | 337 | `approval`: quarantine tags (`aigov:status`, `aigov:finding`, `aigov:policy`) |
| Remediation approved by the user | 338 | `approved` |
| Execute | 340 | `succeeded`: tags added |
| Verify | 341 | `verification_failed`: REG-001 still fails (tags contain a shadow agent but do not register it), 0 regressions, agent READY |
| Rollback without a rollback approval | 343 | `refused`, nothing changed |
| Rollback approved by the user | 344 | `kind: rollback`, `approved` |
| Rollback | 346 | `rolled_back`: removed exactly the three tags; the pre-state was confirmed from AWS |
| Rollback again | 348 | `refused` (already rolled back) |
| Rollback of the verified IAM fix `320f53ea…` | 349 | `refused` (verified remediations are not rolled back) |
| Get Finding Context | 351 | REG-001 `open` again (the real fix is registering the agent) |

**Not shown live.** `manual_required` and `rollback_failed`: covered by unit tests and the 2.16 simulation. A live
manual case needs a failed IAM remediation.

---

## 2026-11-22 - T2.09 WF-02 Closed-Loop Remediation

**Built.**
- **WF-02** (`ao_workflows/definitions/wf02_closed_loop_remediation.yml`, 33 steps), loaded from YAML by the loader job.
  For one finding: Get Finding Context → Reassess (live) → switch on the assessment:
  - compliant → outcome `no_longer_detected`;
  - missing evidence → outcome `missing_evidence`;
  - noncompliant → AI recommendation (advisory, continue on failure) → Plan → route switch;
  - anything else → outcome `assessment_error`.

  The route switch:
  - `approval` → AO approval → record the decision from AO → Execute → Verify → outcome → (rollback offered) AO rollback
    approval → record it from AO → Rollback → outcome;
  - `auto` → its own copy of that execute chain;
  - `simulate` → outcome `simulated`;
  - anything else → the halt outcome (`detect_only`, `denied` or `halted`).

  A rejection is recorded from AO, followed by the `rejected` outcome.
- **Record Approval Decision, source `ao`**: finds the decided approval in `GET /api/v1/approvals`, matched on the WF-02
  workflow name, the approval node and the remediation ID in the prompt. It takes the approver, notes, time and AO
  approval ID from AO. The manual source stays for testing outside WF-02.
- **Record Remediation Outcome** job: one outcome, or `from_remediation` (derived from the remediation record), plus
  `rollback_offer`. A run for an unknown finding is audited instead of failing.
- **V011**: `record_outcome` accepts `no_longer_detected`, `missing_evidence`, `assessment_error`, `halted`.
- Plan:
  - unreadable AI output counts as no recommendation (forces approval, never halts);
  - the approval summary starts with the remediation ID and is capped at AO's 2000-character prompt limit;
  - publishes `route_precheck` and `halt_outcome`.
- Reassess publishes the policy's candidate actions (for the platform) and remediation summary for the AI prompt.

**Deviations from the design (docs/plan/04 sections 2-3), and why.**
1. **No OPA `http_request` node.** Plan already asks OPA with the live pre-state; a separate call without it could
   select a different action.
2. **The route switch defaults to the halt outcome, never to Execute.**
3. **No joins.** On AO API 1.3.2 a step is skipped as soon as ANY incoming branch is skipped:
   - a `converge` node was skipped in execution `24c8f3f9`;
   - a step with two incoming edges was skipped in `f108e75b`.

   Execute → Verify → Outcome now run in a straight line (Verify reports `error` without changes when nothing was
   executed). The automatic route has its own chain, and each branch ends in its own outcome node.
4. **Approval capture moved forward from T2.10.** It was needed so Execute can run after an AO approval. Finalize and
   notify stay in T2.10.

**Problems found and fixed.**
- AO validation: `converge` with `strategy: any` needs `n_required` (job 356).
- An outcome for an unknown finding failed (job 366); it is now audited.
- **Record Approval Decision ignored the AO decision** (execution `9e55d522`, job 382). The job template defines
  `aigov_decision` as an extra var, and extra vars override `set_fact`, so the value read from AO became `""`. The
  decision now lives in internal facts (proved on ansible-core 2.16).
- The two join failures above (`24c8f3f9`, `f108e75b`).

**Recovery (user decisions).** The failed runs left remediations that the user had approved in AO but that never
executed: `16cd4b47`, `38a1dbd1` and `a308dde1`. Each blocked its finding. The user chose:
- to record the AO decision from AO (job 385);
- then to execute, verify and record each one with the AAP jobs (jobs 401-408 and 443-446). All verifications failed
  honestly (quarantine tags do not fix REG-001 or TAG-001);
- then to reset the demo (workflow job 409), re-detect with WF-01 (execution `52256fcf`) and republish the demo profile
  (job 420).

**Results on mk6hb** (see `ao_workflows/reference/VERIFIED.md`):

| Branch | Execution | Result |
|---|---|---|
| Assessment error | `1154be7e` | outcome `assessment_error` (job 379) |
| Missing evidence | `27838776` | outcome `missing_evidence` (job 369) |
| Halted (no automated fix) | `2e33123a` | AI ran, Plan `halt`, outcome `denied` (job 372) |
| **Approval → execute → verify → rollback** | `292eac34` | user approved in AO → recorded from AO (434) → executed (435) → `verification_failed` (436, 438) → user approved the rollback in AO → recorded (439) → `rolled_back` (441, 442) |

**Not shown live.**
- The `rejected` branch: the user approved run `f108e75b` instead of rejecting it.
- The automatic route and the simulate route: no demo agent qualifies.
- The compliant (stale finding) branch.

These are for T2.12 (failure suite and E2E).

---

## 2026-11-22 - T2.10 Approval capture, Finalize Audit and Notify

**Built.**
- Approval capture was done in T2.09: Record Approval Decision reads each decision from the AO approvals API.
- **V012 `api.audit_completeness(governance_run_id)`** (remediator, auditor). For every remediation of the run it
  requires the events its status implies:
  - planned;
  - a human approval decision when OPA required approval (or the expiry);
  - executing plus executed or failed;
  - verification passed or failed;
  - the finding resolved after verification;
  - for a rollback, a human rollback approval plus the rollback result.

  It also requires an outcome for the run, and checks that the hash chain is intact from the run's first event.
- **Record Remediation Outcome finalizes every WF-02 branch.** After recording the outcome it runs the completeness
  check, then notifies ServiceNow (`playbooks/remediation/tasks/notify_servicenow.yml`, certified `servicenow.itsm`
  2.17.0). There is one incident per finding (correlation ID `aigov-finding-<id>`):
  - outcomes that need a person (failed, verification failed, escalated, rolled back, rejected, expired, missing
    evidence, denied, assessment error, halted) open the incident, or add a work note to the open one;
  - remediated and no longer detected resolve it;
  - simulated and detect-only do nothing.

  The result is audited (`notification.created`, `updated`, `resolved`, `skipped`, `failed` or `not_needed`) and
  published with `audit_complete` and `audit_missing`. Neither an incomplete audit nor a ServiceNow problem fails the run.
- Credential type and credential **AI Governance - ServiceNow** (env `SN_HOST`, `SN_USERNAME`, `SN_PASSWORD`). It is
  created once and never overwritten. An empty instance means notifications are skipped. The collection is pinned for
  project sync, the EE definition and CI.
- WF-02: the rollback-rejected branches end in an outcome step (`escalated`), so every branch is finalized.
- Decision (user): **notify through ServiceNow incidents** (13-open-questions section 1.2).

**Problem found and fixed before deploying.** The unknown-finding audit call reset the HTTP status the outcome step
relied on. The status is now captured right after `record_outcome`.

**Tests.**
- V012 SQL tests: a complete run, a missing rollback approval, a run without events, and a tampered event breaking the
  chain.
- The notification tasks on ansible-core 2.16: not needed, not configured (skipped), configured but unreachable
  (reported as failed, run continues), and the urgency and assignment-group expressions.
- Schema examples (172).

**Results on mk6hb.** V012 applied (job 449); WF-02 updated (job 450).

| Run | Execution | Result |
|---|---|---|
| Missing evidence, ServiceNow empty | `9c95822d` | job 455: audit complete, notification `skipped` (audited) |
| Missing evidence, ServiceNow set | `4ac2a227` | job 459: audit complete, incident **INC0011650 created** |
| Same finding again | `dd5723d8` | job 463: audit complete, **work note added to INC0011650** |

**Not shown live.** Resolving an incident needs a finding that first gets an incident and is later remediated. For
example, reject a WF-02 run for IAM-001 (incident opened), then after the 60-minute cooldown approve a new run (verified,
so the incident is resolved). This also proves the rejected branch, so it belongs in T2.12.

---

## 2026-11-23 - T2.12 Failure suite, Stage 2 end-to-end test and rehearsal - STAGE 2 COMPLETE

**Built.**
- **AI Governance - Stage 2 Automated Test** (`playbooks/e2e/stage2_automated.yml`). It covers every WF-02 branch and
  failure case that needs no human, run through automation orchestrator and checked against expected step results:
  - F-16 detect-only;
  - missing evidence, assessment error, no automated fix;
  - F-15 not allowlisted, simulate, F-17 stale finding;
  - F-05 invalid AI, F-04 AI step failure;
  - the automatic route with F-12 concurrency and F-06 prompt injection.

  It resets the demo before and after, and never decides an approval: runs paused at one are cancelled.
- **Set Demo Scenario** (demo reset role): `development_environment`, `required_tags`.
- Publish options `aigov_demo_mode`, `aigov_demo_allowed_accounts` and `aigov_demo_cooldown_minutes`.
- **Plan preview mode** (`aigov_plan_preview`).
- CloudFormation **TEST switch** `TestFaultDenyDetach` (default off) for F-09.
- Test workflows: the AI failure probe, and a generated 120-second WF-02 copy (CI checks it is current; not needed in
  the end, see F-08).
- Decisions (user): the CFN test switch for F-09, a separate AO test credential for F-04, and F-18 left to T2.11
  (13-open-questions section 1.2).

**Defects found and fixed by the tests.**
1. **An AI outage failed WF-02** (F-04, job 468): AO continues past a failed AI step, but
   `${activity_recommend.result.content}` then fails to resolve. WF-02 passes the whole step output, and Plan extracts
   the content.
2. **The successful AI output was judged invalid** (job 565): its wrapper has no `invocation_id`. Plan now recognizes the
   AO output by its shape. The automatic route had been forced to approval; this failed safe.
3. **The cooldown setting was ignored**: Record Remediation Outcome never passed `cooldown_minutes`, so the database
   default of 60 minutes always applied. It now reads the published setting.
4. **A remediation planned on its last allowed attempt could never execute** (job 781). Execute's OPA re-check counted
   the current attempt. It now passes the attempts made before it. This failed safe (refused, escalated).
5. Execute reported `changed: no` after a partial failure. It now reports what was changed.
6. Test expectation: F-12's second plan can be refused by the finding status or by the database rule; both are correct.

**Results.**
- Automated test: **13 of 13 cases pass** (job 653; first runs 468 and 565 found defects 1 and 2).
- Interactive session with the user's decisions in AO:
  - F-08 (`6156f6bd`): expired on the real 1-hour window;
  - F-07 (`32d3a298`): rejected;
  - F-09/A2-6 (`837563b6`): failed halfway, then approved rollback, restored;
  - A2-2 (`44f55f3e`): approved, executed, verified, resolved.

  See `ao_workflows/reference/VERIFIED.md`.

| Acceptance | Result | Evidence |
|---|---|---|
| A2-1 all 9 branches | **Pass** | compliant `80b39abb`, noncompliant/approval/success `44f55f3e`, missing evidence `f656f904`, auto `2e3ab0e1`, rejected `32d3a298`, remediation failed `837563b6`, verification failed `2e3ab0e1` (also `292eac34`) |
| A2-2 demo scenario | **Pass** | `44f55f3e`: AdministratorAccess replaced, IAM-001 pass, finding resolved (jobs 831-836) |
| A2-3 safety F-04 to F-18 | **Pass, with three exceptions** | see below: F-10 variant, F-13 (Stage 3), F-18 (T2.11) |
| A2-4 audit completeness | **Pass** | `audit_complete: yes` and hash chain intact on every outcome, including the demo run (job 836) |
| A2-5 timing ≤ 6 min | **Pass** | 4.8 minutes excluding the 84-second approval |
| A2-6 rollback | **Pass** | `837563b6`: rollback restored the pre-state, confirmed by re-reading AWS (job 825) |
| A2-7 WF-02 importability | **Pass** | `ao_workflows/reference/VERIFIED.md` |

| Failure case | Result |
|---|---|
| F-04 AI step failure | Pass: AO continues, Plan requires approval (`efc4fc94`) |
| F-05 invalid AI | Pass: valid AI gives `auto`, invalid gives `approval`, `ai_agrees: invalid` (jobs 711, 713) |
| F-06 prompt injection | Pass: the agent's description never reaches the AI step input (`2e3ab0e1`) |
| F-07 approval rejected | Pass: recorded from AO, cooldown, incident updated (`32d3a298`) |
| F-08 approval expired | Pass: treated as rejection, recorded `expired` (`6156f6bd`, real 1-hour window) |
| F-09 partial failure | Pass: attach succeeded, detach denied, `failed`, post-state recorded, rollback offered and done (`837563b6`) |
| F-10 verification failure | Variant: verification failed naturally (quarantine tags do not register an agent: `2e3ab0e1`, `292eac34`). The second-inline-policy injection was not run, because no governance role may write inline policies |
| F-11 IAM propagation | Pass: Verify's probe retries; A2-2 verified with all probes denied |
| F-12 concurrent runs | Pass: the second plan is refused (`3710698a`) |
| F-13 remediation loop | Not applicable yet: the EDA rulebook is Stage 3 (T3.02) |
| F-14 max attempts | Pass: OPA denied `maximum attempts (3) reached` (job 781), plus the OPA unit tests |
| F-15 not allowlisted | Pass (`75324c1a`) |
| F-16 detect-only default | Pass (`77d0f704`) |
| F-17 stale finding | Pass (`80b39abb`) |
| F-18 enforcement against administrators | Enable `FEATURE_POLICY_AS_CODE_ENABLED` in the AAP installation (AAP administrator); then rerun the direct-launch test: an admin launch of Execute must be refused with the guard's violation message. Until then superusers can launch Execute/Rollback directly (Execute's prechecks still refuse anything not approved) |

**Left behind by the tests.**
- ServiceNow test incidents in `ven07621` (INC0011665 is resolved). Close the others.
- Stale remediation records on findings the resets resolved (for example `d5d1a062`), until the Stage 3 sweeper exists.
- The test credential "AI Governance - Invalid LLM Key (test)" and the two test workflows in AO.
- The demo profile is published with a 1-minute cooldown. Republish with `aigov_policy_profile: demo` (60 minutes) or
  `default` (remediation off).

---

## 2026-11-23 - T2.11 AAP launch guard and RBAC (enforcement pending)

**Built.**
- **Policy `aap.remediation_guard`** (`policies/governance/aap/remediation_guard.rego`, settings `config.aap_guard`,
  7 tests, 91 OPA tests in total). AAP policy-as-code asks it before launching Execute or Rollback Remediation. It
  refuses unless:
  - the launcher is `svc-aigov-ao` or in the **AI Governance - Break Glass** team;
  - the extra variables are the expected ones;
  - remediation is enabled.

  Refusals carry a violation message.
- **Config as code** (`aap_config/group_vars/all/access.yml`):
  - the AAP user `svc-aigov-ao` and the break-glass team;
  - RBAC: `svc-aigov-ao` may run exactly the templates the AO workflows use; the team may run Execute and Rollback;
  - AAP's policy-as-code connection pointed at the governance OPA;
  - the guard path on Execute and Rollback, set through the API because the certified modules do not manage
    `opa_query_path`.
- **Issue AO Service Account** job: sets a random password for `svc-aigov-ao` in AAP and writes it into the AO credential
  **AI Governance - AAP Service Account**. All governance workflows now launch with it instead of an administrator.
- **Publish Governance Policies** checks the guard on the live server on every publish.

**Findings and decisions.**
- AAP's policy-as-code setting pointed at `opa.policy-as-code.svc.cluster.local`, but that namespace does not exist.
  The governance OPA is the only OPA in the cluster, and no job template, organization or inventory used a policy path.
  User decision: point AAP at the governance OPA (configurable with `aigov_pac_manage` and `aigov_pac_opa_host`).
- **`FEATURE_POLICY_AS_CODE_ENABLED` is not enabled in this AAP 2.7.** It is not among the platform's feature flags, so
  AAP never asks OPA: an administrator launched Execute directly (job 851; it refused harmlessly in its own precheck).
  User decision: document it, and enforce later. Enabling the flag is an AAP installation change.

**Results on mk6hb.**
- Config as code applied (user, team, RBAC, OPA connection, guard path on Execute 117 and Rollback 119).
- Policies published with the guard (job 845). AO credential issued (job 848). Workflows reloaded (job 850).
- **WF-01 ran entirely as `svc-aigov-ao`** (execution `3bf07059`, jobs 853, 855, 856).
- Live guard check (job 859): admin **refused** ("admin may not launch AI Governance - Execute Remediation: only
  svc-aigov-ao or a member of AI Governance - Break Glass may"); `svc-aigov-ao` **allowed**.
- Execute and Rollback access lists: `svc-aigov-ao` (Execute) and AAP superusers only.

**F-18 status.** Non-administrators cannot launch Execute or Rollback (RBAC). AAP superusers still can until the feature
flag is enabled; Execute's own prechecks still refuse anything not approved through the recorded lifecycle (job 851).

---

## 2026-11-23 - STAGE 3 - T3.01 AWS event plumbing

**Built.**
- `aws/cloudformation/aigov-events.yaml` (agent Region, stack `aigov-events`):
  - queue `aigov-change-events`, with SSE, 4-day retention, and a DLQ after 5 receives;
  - EventBridge rules `aigov-agent-changes` (Bedrock Agents and AgentCore configuration calls) and `aigov-iam-changes`
    (role permission changes), with a queue policy limited to those two rules;
  - IAM user `aigov-eda-reader`, allowed only to receive and delete messages on the queue. Its key will be issued
    straight into the EDA credential in T3.02.
- `aws/cloudformation/aigov-events-iam-forwarder.yaml` (us-east-1): IAM's CloudTrail events reach only the us-east-1
  bus, so they are forwarded to the agent Region's default bus. An EventBridge rule can target SQS only in its own
  Region.
- **Deploy AWS Event Plumbing**: checks a trail is logging (EventBridge needs one), then deploys both stacks.
- **Capture Change Events**: reads the queue and summarizes each event. Options: `aigov_capture_bodies` publishes the
  bodies with the account ID masked; `aigov_capture_delete` drains the queue.
- Module `sqs_messages_info` (certified amazon.aws has no SQS module) and filter `change_event_summary` (source, name,
  caller, target), with unit tests (96 in total).

**Results on mk6hb.**
- Event plumbing deployed (job 863). CloudTrail: the organization trail `RHOrganization` is multi-Region and logging.
- **Set Demo Scenario** and **Reset Demo Agents** generated changes. Within a minute the queue held four real events
  (job 868), and the DLQ was empty:
  - AgentCore `TagResource` and `UntagResource` (`source: aws.bedrock-agentcore`,
    `eventSource: bedrock-agentcore.amazonaws.com`);
  - IAM `AttachRolePolicy` and `DetachRolePolicy` (`aws.iam`, forwarded from us-east-1).

  The values the plan had marked unconfirmed are now confirmed for AgentCore and IAM. Bedrock Agents Classic values
  cannot be captured (no Classic agents).
- The bodies were saved as fixtures with the account ID, IP and key IDs masked (`eda/fixtures/events/`), and the queue
  was drained (job 872).
- The reset also returned the demo to its baseline (findings reset); run WF-01 to detect again.

---

## 2026-11-24 - T3.02 EDA rulebook, Process Change Event and EDA credentials

**Built.**
- **Rulebook** `extensions/eda/rulebooks/aigov_aws_change_events.yml`:
  - the source is the certified `amazon.aws.aws_sqs_queue` on the queue `aigov-change-events`;
  - changes made by `AIGovRemediationRole` or `AIGovDemoResetRole` are dropped (loop prevention, F-13);
  - agent changes are throttled per resource (one rule per event shape) and IAM role changes per role, at most one job
    per 2 minutes;
  - surviving events launch **AI Governance - Process Change Event**.
- **V013** `aigov.change_events` and `api.record_change_event`:
  - each event is stored once, by its CloudTrail event ID (SQS may redeliver);
  - it is mapped to agents: a runtime or agent ID to that agent, an IAM role to the agents running as it;
  - its status is `mapped`, `ignored` (`not_agent_related`, `failed_call`) or `suppressed`, and it is audited;
  - also `api.update_change_event` and a reader view.
- **Process Change Event** (Inventory API discovery and AO credentials): records and maps the event. For mapped events
  it starts WF-03 once that exists (T3.03); until then it reports `reassessment: pending`.
- **Issue EDA Credentials**: a new access key for `aigov-eda-reader` (older keys deleted) and a new password for the new
  AAP user `svc-aigov-eda` (execute on Process Change Event only). Both are written into EDA credentials, and the
  activation is restarted.
- **Config as code** (`aap_config/group_vars/all/eda.yml`, `access.yml`): the EDA credential type
  "AI Governance - AWS SQS Reader", the GitHub EDA credential, the EDA project, and the activation (`aigov_eda_enabled`),
  plus `svc-aigov-eda` and its role. EDA credentials have no `update_secrets`, so the secret-bearing ones are managed
  by the Issue job.
- **Set Demo Scenario**: `developer_tag` and `developer_attach` act as the bootstrap user, so EDA can be tested with
  changes it must act on.

**Problems found and fixed on the live decision environment.**
1. "Missing queue name": the source takes the queue name. The `ansible.eda` source is also deprecated, so the rulebook
   uses the certified `amazon.aws` one.
2. **Real AgentCore events were consumed but no rule fired.** The list membership test (`in [...]`) never matched;
   conditions now use `==` with `or`. Shown by capturing a waiting event with EDA stopped (job 894).
3. EDA updates an activation only when it is stopped and disabled, and copies the rulebook when the activation is
   created. A rulebook change therefore means recreating the activation (done twice). Noted for operators.

**Results on mk6hb** (V013 job 876; credentials job 878; activation running as `svc-aigov-eda`):

| Test | Result |
|---|---|
| F-13 loop prevention | Governance-role changes (scenario, reset) dropped by the first rule; no job (also after the final reset: 2 drops, 0 jobs) |
| IAM change by a developer | `AttachRolePolicy`, forwarded from us-east-1, mapped to `quick_helper_bot` (job 890) |
| Agent tag change by a developer | `TagResource` mapped to `quick_helper_bot` (job 897) after fix 2 |
| Throttle | Two tag changes 45 s apart gave one job (902) |
| Unrelated role | `ignored`, `not_agent_related` (job 903, direct launch with a modified fixture) |
| F-20 EDA down | An event waited in SQS while the activation was stopped and was processed after restart (job 897) |

**Not done yet.** The re-assessment for mapped events (WF-03, T3.03). Two mapped events are recorded with
`reassessment: pending`.

---

## 2026-11-27 - T3.03 WF-03 Targeted Re-assessment

**Built.**
- **WF-03** (`ao_workflows/definitions/wf03_targeted_reassessment.yml`, loaded by job 928): Assess Agents → new or worsened
  violations? → Trigger Remediation Workflows. Process Change Event starts it with `{agent_ids, change_event_id}`.
- **Assess Agents** (discovery role, evaluator): live re-collection of only the affected agents, OPA, then
  `assessment` evaluations (findings open, update and close). The inventory is not rewritten, so agents that were not
  assessed are never marked missing.
- **V014**:
  - `api.start_targeted_assessment` opens an event-triggered `targeted_reassessment` run;
  - `api.complete_targeted_assessment` computes, in the database, the new violations (opened in the run) and the
    worsened ones (severity raised in the run). It stamps new findings with the change's event time (`source_change_at`,
    for time-to-detect) and closes the run with an audit entry.
- **Trigger Remediation Workflows** (remediator, AO): one WF-02 per candidate finding. It skips findings that are not
  open, have an active remediation or are in cooldown.
- RBAC: `svc-aigov-ao` may run both new templates. Contracts `assess_agents` and `trigger_remediation`.
- **Set Demo Scenario** `developer_grant_admin`: AdministratorAccess on the compliant payments agent's role, as the
  bootstrap user (privilege escalation).

**Problems found and fixed.**
1. **Config as code failed on every run while the EDA activation was running** (job log `cac_t303`): the EDA role always
   tried to update the activation. `configure_aap.yml` now checks first and only creates it. `eda.yml` documents how to
   change it (disable, delete, re-run).
2. Assess Agents looked for `agent.external_id` in the discovery records; they carry `external_id` at the top level
   (job 941). Fixed, and WF-03 rerun for the same change event.

**End-to-end result on mk6hb (privilege escalation on a compliant agent).**

| Time (UTC) | Step | Evidence |
|---|---|---|
| 17:06:34 | A developer (bootstrap user) attaches AdministratorAccess to `payments_dispute_assistant`'s role | job 938 |
| 17:06:35 | EDA launches **Process Change Event** (as `svc-aigov-eda`): mapped, WF-03 started | job 939 |
| 17:09 | **Assess Agents** (rerun after fix 2): one new violation, IAM-001, critical, stamped with the change time | job 943 |
| 17:10 | **Trigger Remediation Workflows** starts WF-02 | job 945, execution `58102f3a` |
| | WF-02: reassessed noncompliant → plan `iam_replace_managed_policy`, route approval (production, critical) | jobs 946-949 |
| | The user approved in AO → recorded from AO → executed → **verified** → finding **resolved** (`remediated`, audit complete) | jobs 950-954 |
| 17:16:56 | The remediation role's own `DetachRolePolicy` was **dropped** by the loop prevention; no Process Change Event | EDA audit rule |

So the platform turned a live AWS change into a verified fix, with a human approval in between. The fix left the
payments role at its baseline, so no reset was needed.

---

## 2026-11-28 - T3.04 Reconcile and Sweep, nightly assessment, schedules

**Built.**
- **V015 `api.reconcile_sweep(stale_minutes, missing_hours)`** (remediator):
  - verifies the audit hash chain incrementally from the last intact checkpoint (`aigov.audit_checkpoints`), writing
    `audit.chain_broken` when a row was altered (F-19);
  - expires remediations nobody acted on: awaiting approval becomes expired (as a rejection); planned or approved
    becomes skipped; stuck executing becomes failed;
  - confirms agents missing for more than 24 h (`agent.missing_confirmed`, once per absence);
  - explains configuration drift since the last sweep. `aigov.jsonb_diff_paths` lists the changed paths between an
    agent's snapshot and the previous one. The drift counts as attributed when a mapped change event was received
    between the two snapshots, and unattributed otherwise.

  Everything is audited (`reconcile.sweep_completed`).
- **Reconcile and Sweep** job: the sweep, plus the change-event dead-letter queue depth. A broken chain or dead letters
  open or update a ServiceNow incident (one per kind) and are audited; a broken chain also fails the job.
  Contract `reconcile`.
- **Run Nightly Assessment** job: starts WF-01 (every scope) through the AO API and waits.
- **Schedules** as code (`aap_config/group_vars/all/schedules.yml`, `aigov_schedules_enabled`): hourly sweep at :15,
  nightly assessment at 02:00 UTC.

**Decision (design deviation).** AO's `scheduled_trigger` takes `{schedule_type: interval|cron, cron, timezone}`, found by
probing `POST /workflows/validate`. It cannot carry input values, and WF-01 reads `${trigger.scope_name}`, which would
fail to resolve. The nightly run is therefore an AAP schedule on a job that starts WF-01.

**Tests.** V015 SQL tests:
- the path diff;
- all four stale states;
- the missing agent confirmed once;
- attributed and unattributed drift with the changed paths;
- a second sweep is idempotent and the checkpoint advances;
- **F-19**: a superuser alters an audit row after the checkpoint, and the next sweep reports `audit.chain_broken` and
  audits it.

Also schema examples (193) and the sweep artifacts on ansible-core 2.16.

**Results on mk6hb.**
- V015 applied (job 962). Schedules created; next runs 17:15 UTC (hourly) and 02:00 UTC.
- First sweep (job 964):
  - chain **intact across all 1,508 audit events**;
  - **1 stale remediation expired** (a Stage 2 test approval nobody decided);
  - **8 historical drifts** of `quick_helper_bot` explained: 1 attributed (the T3.02 developer tag, captured by EDA)
    and 7 unattributed (changes before event detection existed, or by governance roles, which EDA drops by design);
  - no dead letters, no long-missing agents.
- Second sweep (job 966): verified only the 20 new events (to 1528), nothing repeated.

**Not shown live.** F-19 tampering (altering a live audit row would permanently mark this environment's history; the SQL
test proves detection and the alert path is the same code) and a long-missing agent (it would require deleting a demo
runtime).

## 2026-11-28 - T3.05 Reporting views, daily compliance snapshot, MTTD and MTTR

**Built.** Migration V016 (read by `grafana_ro` and `aigov_auditor`, never by the API roles):
- **Daily compliance snapshot.** The table `aigov.compliance_snapshots` holds one row per UTC day: agents by compliance
  status, unregistered agents, open findings by severity, open remediations and pending approvals. The function
  `api.capture_compliance_snapshot()` (remediator) writes it, and **Reconcile and Sweep** calls it every hour, so each
  day's row ends up holding its last state of the day. Past rows stay as history even when agents or findings are
  removed later. Dashboards read the rows through `reporting.compliance_trend`, which adds `compliant_pct`.
- **Time to detect.** (Corrected in T3.06/V017: the first version counted every finding, see that entry.)
  `reporting.findings_event_attributed` lists findings an AWS change led to. Their
  `source_change_at` is the CloudTrail event time, stamped by `api.complete_targeted_assessment` (T3.03). The view
  links each finding to its change event through the WF-03 run that opened it. `reporting.mttd_daily` gives the
  average and maximum minutes from the change to the finding, per day.
- **Time to remediate.** `reporting.findings_remediated` lists findings closed by a verified remediation (resolution
  `remediated`) with the route OPA chose: automatic, or after approval. `reporting.mttr_daily` gives the average
  minutes from first detection to resolution, per day, overall and per route.
- **Operations views** for the T3.06 Operations dashboard:
  - `reporting.remediations`: every remediation with a status group (open, verified, failed, closed), route, age,
    approver, AO execution and AAP jobs;
  - `reporting.pending_approvals`: remediations awaiting approval and how long they have waited (AO expires them after
    1 hour);
  - `reporting.remediation_funnel`: planned → approved or automatic → executed → verified;
  - `reporting.change_events_daily`: events received, mapped, ignored and suppressed per day, re-assessments started,
    and the average delivery delay from CloudTrail to the database;
  - `reporting.drift_events`: drift explained by the sweep, attributed or not, with the changed paths.
- The Reconcile and Sweep artifacts (contract `reconcile`) gain `snapshot_day`, `snapshot_agents` and
  `snapshot_compliant`.

**Decision (design deviation).** The plan named the snapshot `reporting.compliance_daily` ("daily snapshot table"). That
name is already a V005 view, which derives each day from the latest assessment per agent, and the Inventory and
Findings dashboard uses it. The snapshot is stored in `aigov.compliance_snapshots` instead (only the reporting schema is
readable by Grafana), and `reporting.compliance_trend` exposes it. The V005 view stays: it covers the days before
snapshots existed.

**Tests.** V016 SQL tests on seeded history (2001-02-03/04, so other test data cannot change the figures):
- MTTD of 3.00 minutes from findings detected 2 and 4 minutes after the change, attributed to the change event; a
  finding without a change time is excluded;
- MTTR of 75 minutes from 30 (automatic) and 120 (after approval). The failed first attempt of the approved remediation
  is ignored;
- the remediation status groups, the approver and route, a pending approval's waiting time, the change-event day
  counts and delivery delay (20 s), drift with its paths, and the funnel (5, 3, 2, 2);
- the snapshot run as the remediator: the missing agent and its finding are excluded, a second capture on the same day
  updates the row, and a past day stays as history (75 % compliant);
- grants: Grafana and the auditor read every new view but not the snapshot table; only the remediator may capture.

All 16 SQL test files pass, as do the HTTP and contract tests, the panel queries, the schema examples (193), lint, and
the new artifacts on ansible-core 2.16.

**Results on mk6hb.**
- V016 applied (job 968, project revision 820a40a).
- Reconcile and Sweep (job 970) captured the first snapshot: **2026-11-28, 4 agents, 1 compliant**, which matches the
  demo inventory. The chain was intact to event 1530.
- The views' figures on live data are checked in T3.06, when the dashboard panels query them through Grafana.

## 2026-11-28 - T3.06 Grafana dashboards: Executive, Operations, Agent Detail, Audit Explorer

**Built.**
- **AI Governance - Executive Overview** (section 6.1):
  - headline tiles: agents, % compliant, noncompliant, unregistered, **mean time to detect** (target line at 5 minutes),
    **mean time to remediate**;
  - compliance status, agents by risk and by platform, violations by policy, open findings by severity, evidence
    coverage;
  - trends: % compliant, noncompliant agents with open critical or high findings, time to detect per day, time to
    remediate per day (automatic and after approval).
- **AI Governance - Operations** (section 6.2):
  - tiles: open findings, in progress, pending approvals, verified, failed, dead-letter events;
  - pending approvals with minutes waited (yellow from 45, red from 60, when automation orchestrator expires them);
  - remediations in progress, open findings by severity and age, verified remediations per day, the funnel, failed
    remediations;
  - AWS change events per day (mapped, ignored, suppressed) and the event pipeline, configuration drift, recent runs.
- **AI Governance - Agent Detail** (section 6.3) gains tools and data sources (with high-risk tool approval),
  configuration drift and remediations. The audit timeline links each run to the Audit Explorer.
- **AI Governance - Audit Explorer** (section 6.4):
  - hash-chain status from the last sweep, the event it verified to, events since, when;
  - one governance run (selector) with every audit event in chain order, actors shown as ⚙️ service, 📜 policy,
    🤖 AI, 👤 human;
  - human and AI actions across runs, the policy bundle revisions (linked to their Git commits), every chain check.
- **Links** to automation orchestrator executions (`/executions/<id>`, found in the AO web app), AAP jobs and policy
  commits. The dashboards hold placeholders that **Deploy Platform Services** fills in from config as code
  (`aigov_aap_hostname`, `aigov_ao_url`, `aigov_project_scm_url`).
- **Migration V017**:
  - `reporting.audit_chain_status`, `audit_chain_checks`, `audit_timeline`, `bundle_revisions`, `compliance_history`
    (snapshots, or assessments before them) and `agent_resources`;
  - `api.record_dead_letters`, which Reconcile and Sweep now calls every hour so Grafana can show the dead-letter depth.
- **One palette** for all five dashboards, checked with a color-blind validator on Grafana's dark and light themes:
  - status colors have one meaning everywhere and are always written as text too;
  - series are blue, orange and aqua;
  - colored text instead of solid blocks, and thin bars.

  The Stage 1 dashboards were brought onto the same palette, and the Inventory donut became bars.
- The live check in Deploy Platform Services:
  - substitutes the run variable;
  - lists the panels that have no data on the platform;
  - prints the Executive headline figures.

  CI substitutes Grafana's time macro and the run variable. It names the 13 panels the CI demo data cannot fill;
  every other panel must return rows.

**Found and fixed.**
- **Time to detect counted every finding (T3.05 bug).**
  - V002 stamps every new finding with `source_change_at` = the agent's last update time (the Stage 1 fallback), so
    V016's "has a change time" test included ordinary assessment findings. The first render showed MTTD of 5 days.
  - V017 replaces `reporting.findings_event_attributed`: only findings opened by an event-triggered targeted
    re-assessment count, measured from that change event's CloudTrail time. A regression test reproduces V002's
    behavior.
  - V016's own test had missed it, because its seeded findings had no change time, which real assessments never
    produce.
- **Two Stage 1 Agent Detail tiles always showed "No data"** (since T1.12): Compliance (a text value) and Last
  evaluated (a timestamp). A Grafana stat reads only numeric fields unless told otherwise. The Audit Explorer's chain
  status tile had the same problem. The live check had only verified that queries succeed, so a visual review caught
  it.
- **A table's "no data" text also fills empty cells**. Empty-table explanations moved to the panel descriptions.

**How it was reviewed.** The dashboards were rendered locally with the production Grafana image (13.3.1):
- PostgreSQL with the CI demo data plus 12 days of seeded Stage 2/3 history;
- headless Chrome screenshots, dark and light themes.

Four rounds fixed clipped labels, hairline bars, misleading lines between sparse days (now points), a hidden target
line and layout overflow.

**Tests.**
- V017 SQL tests:
  - chain status and checks, with event IDs that are not contiguous (the hash trigger draws the sequence twice);
  - the timeline of a run in chain order;
  - bundle revisions in use;
  - compliance history (the snapshot wins over assessments);
  - tool approval;
  - dead letters (the remediator only, no negatives);
  - the MTTD regression.
- All 17 SQL files, HTTP, contract and panel-query tests, lint, schema examples (193), and the new Jinja on
  ansible-core 2.16.

**Results on mk6hb.**
- V017 applied (job 976). Config as code set the link hosts on Deploy Platform Services. The sweep recorded the
  dead-letter count (job 979).
- **Deploy Platform Services (job 983)**: 5 dashboards loaded once each; **68 panel queries ran through Grafana, 65
  with data**. The 3 without data are correct: nothing is waiting for approval, nothing is in progress, and AgentCore
  runtimes link no tools.
- Executive headline (last 90 days): 4 agents, 25 % compliant, 2 noncompliant, 1 unregistered, **mean time to detect
  3.2 minutes** (event-detected findings from T3.02-T3.03, under the 5-minute target), mean time to remediate 1,166
  minutes. That is high because most verified fixes so far were Stage 2 tests on findings open since the Stage 1
  assessments days earlier; the per-day chart splits it by day and route.

**A3-3** (all required panels populated with demo data; MTTD and MTTR computed): met on mk6hb. Usage and cost panels
come with T3.07 (P1).

## 2026-11-28 - T3.07 Usage and cost collection (P1)

**Decisions (user, 2026-11-28).**
- **Add a demo-traffic job.** The demo agents are never used, so the usage panels would stay empty.
- **Estimate only.** Cost is usage x unit prices; no Cost Explorer calls (per-request charges, and possible access
  limits for organization member accounts).

Both are recorded in [13-open-questions §1.2](plan/13-open-questions.md).

**Built.**
- **AI Governance - Collect Usage and Cost** (daily 06:00 UTC, schedule as code). With the read-only discovery role it:
  - lists the metrics CloudWatch has in `AWS/Bedrock-AgentCore`, `AWS/Bedrock/Agents` and `AWS/Bedrock`. A metric is
    listed only with data in the past two weeks, so names the plan could not confirm are found, not assumed;
  - keeps one daily series per metric and agent (`Resource` or `AgentAliasArn`) or model (`ModelId`). It takes the
    smallest dimension set and sums its series, so a runtime's endpoint series and account totals are not counted
    twice;
  - reads complete UTC days, the last 14 up to yesterday. `aigov_usage_include_today` adds today so far, and
    re-collecting a day replaces it;
  - estimates cost as AgentCore vCPU-hours and GB-hours, and model tokens, times the unit prices.
- New modules:
  - `cloudwatch_metric_data_info`, read-only (ListMetrics and GetMetricData, paginated);
  - `agentcore_runtime_invoke`, demo only.
- New filters `usage_queries`, `usage_api_queries` and `usage_rows` (unit tested).
- **Migration V018**:
  - `aigov.usage_metrics` (one row per day, metric and agent or model; source `cloudwatch` or `estimate`, with
    `cost_explorer` reserved);
  - `api.record_usage`, discovery role only. It links rows to agents by runtime ARN, or by agent ID inside an alias
    ARN, reports usage from unknown agents, and is audited as `usage.collected`;
  - views `reporting.usage_daily` (with `cost_kind`), `usage_agent_daily` and `usage_summary_daily`.
- **Unit prices**:
  - `pricing/model_prices.yml` has the structure and **no figures**, as the plan intends;
  - `aigov_unit_prices` in customer.yml overrides it and goes to the job through config as code;
  - mk6hb's `customer.yml` uses the AWS list prices for AgentCore Runtime v2 consumption (0.1276 USD per vCPU-hour,
    0.0169 per GB-hour), with the source and date.
- **AI Governance - Generate Demo Agent Traffic**:
  - invokes each demo runtime 5 times in one session, with a harmless prompt;
  - runs as AIGovDemoResetRole, which gained `bedrock-agentcore:InvokeAgentRuntime` only on runtimes tagged
    `aigov:demo`. The endpoint resource is also listed, which grants nothing on its own;
  - has a daily schedule (05:30 UTC) that exists but stays off unless `aigov_demo_traffic_enabled` is true.
- **Dashboards**:
  - Executive Overview: AI usage for the period (invocations, sessions, tokens, estimated cost), invocations per day,
    and estimated cost per day labelled "not a bill";
  - Agent Detail: invocations per day, and usage and estimated cost per day.

  Both were rendered locally and fixed: a clipped value, and dates shown a day early in Pacific time (now plain text).
- Artifact contract `usage`.

**Found on the real account.**
- CloudWatch lists the AgentCore metrics `Invocations`, `Sessions` (the guide says Session Count), `Latency`,
  `Duration`, `Errors`, `SystemErrors`, `UserErrors`, `Throttles` and `ActiveSessionCount`. The job now collects
  `Sessions`. It leaves out the `Errors` total, because it would double count the error types it already collects.
- The resource-usage metrics `CPUUsed-vCPUHours` and `MemoryUsed-GBHours`, which the cost estimate needs, were not yet
  listed 10 minutes after the traffic. They appeared within an hour, as AWS documents (up to 60 minutes).
- Fixed during testing:
  - `required_by` made a listing-only call fail, because `queries` defaults to an empty list;
  - the time window used local time on a naive UTC datetime. The EE runs in UTC so the job was unaffected, but the
    2.16 simulation caught it on this workstation;
  - the return key `values` and two DOCUMENTATION strings were flagged by `ansible-test sanity`.

**Tests.**
- V018 SQL tests:
  - grants;
  - linking by runtime ARN and by alias ARN, and unknown agents reported;
  - re-collection replaces a day;
  - bad input is refused;
  - per-agent and per-day sums with the estimate;
  - the audit event.
- Unit tests (109): series selection without double counting, sums and averages, pricing (priced, partial, not set,
  no usage), both modules with the botocore Stubber.
- All 18 SQL files, HTTP, contract and panel-query tests, `ansible-test sanity`, lint (including cfn-lint), schema
  examples (197), and the new Jinja on ansible-core 2.16 in two time zones.

**Results on mk6hb.**
- Governance roles stack updated (job 986), V018 applied (job 989). Config as code created both templates and the
  schedules: the daily usage run starts 2026-11-29 06:00 UTC, and the demo traffic schedule is off.
- Deploy Platform Services (job 992): 73 panel queries ran through Grafana.
- **Generate Demo Agent Traffic (job 995): 20 of 20 invocations succeeded** on the 4 demo runtimes through the
  restricted role.
- **Collect Usage and Cost (job 1003)**: 67 series listed, 24 read, **20 invocations recorded for all 4 agents**, no
  unknown agents. Estimate status `no_usage`, because AWS had not yet published the resource-usage metrics.
- **An hour later (job 1009)**: 85 series listed, now including vCPU-hours and GB-hours. 32 series read, 36 rows
  recorded (32 usage, 4 estimates), all 4 agents matched. **Estimated cost 0.0143 USD** for the 20 demo invocations,
  status `priced`, labelled an estimate everywhere.

## 2026-11-30 - T3.08 Compliance control catalog, report generation, evidence bucket

**Decision (user, 2026-11-30, Q-14).** **S3 with Object Lock in governance mode, 30-day retention.** Compliance mode
cannot be shortened or deleted by anyone, which in a demo account would keep the objects for the full period.
Compliance mode with 2555 days (7 years) is documented for production. Recorded in
[13-open-questions](plan/13-open-questions.md) (Q-14 resolved and §1.2).

**Built.**
- **Control catalog** [`compliance/controls.yml`](../compliance/README.md):
  - 13 controls: the plan's 12, plus **C13 Approved tools and safety guardrails** for TOOL-001 and GRD-001. TAG-001
    sits under C02, so every governance policy belongs to a control, which a unit test checks;
  - each control has an owner, an objective, an evidence rule and indicative NIST AI RMF / ISO/IEC 42001 references,
    with the disclaimer on every report;
  - results are decided by the collection filter `control_results`: effective, exceptions, not exercised or no
    evidence. A policy that is not applicable everywhere counts as not exercised.
- **Migration V019**:
  - `api.compliance_evidence(period)` returns every evidence section: inventory, discovery, latest policy results with
    the library control IDs, findings and exceptions, coverage, trend, MTTD/MTTR, remediations, approvals and approval
    gaps, chain checks, bundle revisions, monitoring, usage, and the period's remediation runs;
  - `api.remediation_evidence(run)` returns the record of one run, with every audit event's hash recomputed, its link
    to the previous event of the whole chain, the chain check that covers it, and `api.audit_completeness`;
  - `aigov.compliance_reports` with `api.record_compliance_report`, append-only and audited. All of it is for the
    auditor role only.
- **AI Governance - Generate Compliance Report** (weekly, Monday 07:00 UTC):
  - writes the Posture Report, the Control Evidence Pack, and a Remediation Evidence Record per remediation run of the
    period;
  - each pack is Markdown plus JSON/CSV evidence and `manifest.json` (SHA-256 of every file);
  - verifies the pack locally, uploads it, downloads the stored copy and verifies it again against the manifest and its
    recorded hash, confirms the Object Lock retention, then records it.
- **Evidence stack `aigov-evidence`** (job **Deploy Evidence Bucket**):
  - bucket with versioning, Object Lock default retention, encryption, public access blocked and TLS only;
  - **AIGovEvidenceWriterRole**, which can put and get objects but is denied deleting, changing retention, bypassing
    governance retention and changing bucket policy or lock settings;
  - a new credential type with a generated external ID, like the other governance roles.
- **`scripts/verify_evidence_manifest.py`**: auditors verify a downloaded pack offline. The job uses the same script.
- The Audit Explorer gained a *Compliance reports* panel. New artifact contract `compliance_report`.

**Found and fixed on the real data.**
- **WF-02 runs were recorded as assessments (Stage 2 bug, V020).** WF-02 re-assesses first, which created its
  governance run with the default type `assessment`, and starting the remediation kept that type. The report found no
  remediation runs, and the dashboards showed the wrong type. `ensure_governance_run` now upgrades assessment to
  remediation, and the existing runs with remediation actions were reclassified. That column is not part of the audit
  hash, so the chain is unaffected.
- **A report changed the trail it documents (V021).** V019 logged `compliance.report_generated` on the run itself, so
  every report added an event to the run, and the newest event was never yet covered by a chain check. Report events
  are now logged outside the run, with the run ID in the details, and records leave them out. The events already
  written stay, because the audit log is append-only.
- **ansible-core 2.16:**
  - `find` cannot compute SHA-256, so the job uses `stat`. A local end-to-end run against the test database found
    this;
  - the remediation record was a lazy reference that a later API call overwrote. The files were already rendered,
    so no pack was wrong, but it is now a fact.
- `amazon.aws.s3_object` reads object tags after an upload, so the writer role gained `s3:GetObjectTagging`.
  `s3_object_info` returns retention as `object_retention.retention.mode`.
- A YAML syntax error was pushed once (commit 017e864, a colon in a task name), because a failed lint did not stop the
  commit command. It was fixed in the next commit (45d8358). Commits now run only after lint and a syntax check pass.
- A template read an optional OPA field (the route reason) unconditionally. Fixed, with a minimal-record test.

**Tests.**
- SQL (21 files):
  - V019: evidence sections on seeded history; the record with approval identity and notes, before and after state,
    verification and chain proof; report record grants and auditing;
  - V020: run type upgrade, and other types unchanged;
  - V021: report events outside the run, and coverage kept.
- Unit tests (116):
  - every control rule;
  - not exercised versus no evidence;
  - CSV quoting;
  - manifest entries;
  - every policy mapped.
- `compliance/tests`: report snapshots of all three reports from fixed evidence, a record with minimal data, and the
  verifier on intact and tampered packs. Now in CI.
- Lint, cfn-lint, sanity, schema examples (201), and the playbook run end to end on ansible-core 2.16 against the
  local database (upload off).

**Results on mk6hb.**
- V019, V020 and V021 applied (jobs 1126, 1148, 1159).
- Bucket `aigov-evidence-505889097019-us-west-1`, governance mode, 30 days (job 1129).
- **Generate Compliance Report (job 1161), period 2026-11-23 to 2026-11-30: 7 packs**, the Posture Report, the
  Control Evidence Pack and 5 Remediation Evidence Records. **Every one was verified from S3 against its manifest and
  locked (GOVERNANCE until 2026-12-30).**
- Control results: 5 effective (C01 inventory, C07 policy as code, C08 approvals, C10 audit chain, C12 usage), 7 with
  exceptions (the demo's deliberate violations, one remediation rolled back, unattributed drift), and C13 not
  exercised (AgentCore links no tools).
- The 5 records (outcomes verified x2, rolled back, expired, skipped): hashes valid, links valid, covered by a chain
  check, audit trail complete.
- Deploy Platform Services (job 1163): 74 panel queries; only the 3 known panels without data.
- **A3-4 met:** the Control Evidence Pack and the Remediation Evidence Records were generated, and their manifests
  verify.

**Left in the bucket.** Earlier runs while fixing the job (1132, 1139, 1145, 1150, 1153, 1156) also wrote packs; most
were recorded. Two incomplete or unrecorded posture packs (`posture-20261130T161321Z`, `posture-20261130T161657Z`)
stay under their 30-day retention, then can be deleted. Nothing else depends on them.

## 2026-11-30 - T3.09 OpenTelemetry (P1)

**User direction.** "Don't skip the P1 tasks". The open P1 tasks are done in order before the Stage 3 end-to-end test:
T3.09, T3.10, then T1.05 and T2.06 (Bedrock Agents Classic).

**Built.**
- **Platform**: Deploy Platform Services runs the **Red Hat build of OpenTelemetry**:
  - the Collector (`registry.redhat.io/rhosdt/opentelemetry-collector-rhel9:v0.158.7-1`; OTLP HTTP 4318 and gRPC 4317,
    memory limiter, batch, health check) exporting to **Tempo** (`rhosdt/tempo-rhel9:rhosdt-3.11.4`, single binary,
    local storage on a 5 GiB PVC, 30-day retention);
  - both as plain Deployments, with no operator to install;
  - NetworkPolicies: AAP job pods and the AO worker to the Collector, the Collector to Tempo, Grafana to Tempo;
  - a Grafana Tempo data source;
  - `aigov_telemetry_enabled` (default true).
- **Traces**: **AI Governance - Export Governance Traces** runs every 15 minutes (schedule as code).
  - V022 `api.runs_to_trace` offers each run that is done (finished, or no audit event for 30 minutes, because
    remediation runs have no finish time), with its audit events and the AAP jobs they reference.
  - The job reads those jobs from the AAP API, and the new filter `otlp_traces` builds **one trace per run**:
    - trace ID = run ID;
    - a root span for the run;
    - one child span per AAP job, with its real start, end and status (failed jobs show as errors);
    - audit events as span events;
    - span IDs derived from the IDs, so a run always gives the same trace.
  - The new role `otel_emit` sends OTLP/HTTP JSON to the Collector. `api.mark_runs_traced` records each export once.
- **Grafana**: the Audit Explorer shows the **trace of the selected run** (Tempo, hidden `trace_id` variable). Deploy
  Platform Services' live check:
  - posts an empty OTLP request to the Collector from the job pod;
  - checks the Tempo data source health;
  - opens the latest exported trace through Grafana.

  Contract `trace_export`.

**Decision (design deviation).** Plan section 5 had each governance job emit its own span. The traces are derived after
each run from the hash-chained audit trail and the AAP job records instead. Reasons:
- no change to every governance playbook;
- a job that fails before its last task still appears, with its real status;
- the past runs could be backfilled;
- the pipeline is the same, OTLP to the Red Hat Collector to Tempo to Grafana.

Recorded in 13-open-questions §1.2.

**Found and fixed.**
- ansible-doc could not parse a tuple assignment in the filter (sanity).
- The live trace check failed before the first export: Grafana returns no column for an empty result.
- My docs script stopped early but the commit command still ran, so commit c596137 holds only the README and the
  decisions table. The next commit completes it.

**Tests.**
- V022 SQL tests:
  - finished and quiet runs are offered, while a still-active run is not;
  - audit events and AAP job IDs are included;
  - export happens once, and marking is idempotent;
  - grants;
  - the trace ID.
- Unit tests (119): nanosecond times (any fraction length or offset), one trace per run with parent links, job names
  and statuses, events placed on the span that wrote them, determinism, missing AAP jobs.
- **Local end to end**: the Collector and Tempo (upstream images with the same configuration, rendered from the
  template), the local database and Grafana. The export playbook ran on ansible-core 2.16, reading real job records
  from mk6hb's AAP. Tempo returned the trace with the run span and two job spans named after their templates, and the
  Audit Explorer panel showed it with the jobs' real durations.

**Results on mk6hb.**
- V022 applied (job 1169). Config as code created the job template and schedule.
- Deploy Platform Services (job 1172) brought up the Collector and Tempo. Its new check failed before the first
  export; that was fixed.
- **Export Governance Traces: all 73 past runs exported** (job 1175: 50 runs, 113 spans, 63 AAP jobs; job 1177: 23
  runs, 74 spans, 43 AAP jobs). The Collector answered 200.
- **Deploy Platform Services (job 1179)**: the Collector accepts OTLP from an AAP job pod, the Tempo data source is
  healthy, and **the latest governance trace opened through Grafana**. All 74 SQL panel queries ran.
- **Acceptance met**: one trace per governance run, visible in Grafana.

## 2026-11-30 - T3.10 ROI model inputs and panel (P1)

**Decision (user, 2026-11-30).** The demo shows **illustrative demo values**, labelled as such:
- 95 USD per hour;
- 120 minutes of manual work per fix, 10 minutes of review per approval;
- 20,000 per year subscription share and 6,000 per year infrastructure;
- 1,500 tokens per AI explanation at 1.00 per million tokens;
- 8 hours a month of operating effort;
- a manual baseline of 84 hours to detect and 72 hours to remediate;
- a 90-day window.

They are in mk6hb's git-ignored customer.yml. `roi/assumptions.yml` ships the structure without figures.

**Built.**
- **Migration V023**:
  - the input catalog (13 inputs, with required and optional marked) and `aigov.roi_assumptions`;
  - `api.load_roi_assumptions`, registry role. It refuses unknown keys and negative numbers and is audited as
    `roi.assumptions_loaded`;
  - views:
    - `reporting.roi_result`: labor savings, value, cost, net, ROI, payback, measured response times, and the label
      "estimate" or "estimate (incomplete: missing inputs)";
    - `reporting.roi_line_items`: 10 lines, each with its kind (estimate or customer input) and how it is calculated;
    - `reporting.roi_response_times`;
    - `reporting.roi_assumptions`: every input, set or not;
  - `api.roi_estimate` for the auditor role.
- **AI Governance - Load ROI Assumptions**: `roi/assumptions.yml` overridden by `aigov_roi_assumptions`, which config
  as code passes to the job. Contract `roi_load`.
- **Dashboard AI Governance - Value and ROI**:
  - estimate tiles for annual value, annual cost, net, ROI and payback;
  - the activity measured in the window;
  - the line items;
  - response times, automated (measured) against your manual baseline, with the baseline in gray as context;
  - the inputs table.
- **Posture Report**: a *Value (estimates)* section with the same lines, ROI and payback, response times and inputs.
  The live check now also prints the Value tiles.

**Decision (design deviation).** Plan section 9.1 counted approval *dwell time* as human effort. It counts only the
review allowance per approval; the dwell is shown as a measured response time. Waiting is not work, and counting it
would make savings negative whenever approvers are slow. Recorded in 13-open-questions §1.2.

**Tests.**
- V023 SQL tests, with figures computed by hand:
  - labor 2,247.45, LLM 0.04, operating 9,120, cost 35,120.04, net -32,872.59, ROI -93.6 %, payback 187.5 months;
  - the incomplete label before any input;
  - unknown and negative inputs refused;
  - grants;
  - the audit event.
- Report snapshot with the ROI section, and a report without inputs.
- The loader's Jinja on ansible-core 2.16.
- Local end to end: the dashboard rendered with the inputs loaded, and fixed for rounded money tiles, a clipped title
  and a short table. The Posture Report with ROI was generated on 2.16 and its pack verified.
- All 23 SQL files, panel queries, lint, schema and report tests (217).

**Results on mk6hb.**
- V023 applied (job 1189). Load ROI Assumptions set 11 inputs with no required input missing (job 1191).
- Deploy Platform Services: 6 dashboards, 83 panel queries (job 1193; job 1198 with the Value tiles in the headline).
- Posture Report with the Value section uploaded, verified from S3 and locked (job 1195).
- **Live estimate**, over the last 90 days annualized:
  - **3 verified fixes**, all after approval, and about 127 AI explanations;
  - value **2,119 USD**, cost **35,121 USD** a year, net **-33,002 USD**, **ROI -94 %**, payback about 199 months.

  A 4-agent demo cannot pay back a platform, and the inputs are illustrative; the estimate says so plainly instead of
  flattering the demo.
- **Acceptance met**: the ROI panel shows labelled estimates, with every assumption visible.

## 2026-11-30 - T1.05 Bedrock Agents Classic discovery adapter (P1)

**Built.**
- **Role `discover_aws_bedrock_agents`**, for platform `aws.bedrock_agents_classic`, now in the default discovery platforms:
  - **certified `amazon.ai.bedrock_agent_info`** lists the agents and their aliases. It returns each agent's
    instruction and prompt templates, so the task is `no_log` and `ansible.utils.remove_keys` strips those fields
    before anything else uses the data. AAP stores task results in its job events;
  - **certified `amazon.ai.bedrock_agent_action_group_info`** returns each action group (signature, executor, schema);
  - **`bedrock_agent_details_info`** (T1.04) adds tags, guardrail, KMS key, knowledge bases with their S3 data
    sources and bucket classification, and collaborators;
  - the IAM modules read the execution role and simulate the probe actions;
  - a failed listing is a scope-level error, and a failed action-group read is an evidence gap on that agent.
- **Filter `bedrock_agent_discovery_record`**:
  - the foundation model, including inference-profile ARNs;
  - action groups as tools (parent signature, Lambda or return-control executor, schema hash) plus collaborators;
  - knowledge bases and S3 data sources;
  - the guardrail in `attributes.guardrail`, where policy GRD-001 reads it;
  - aliases with their invocation state, which T2.06 needs;
  - the least complete evidence status per domain.
- **Fixture agent `claims_triage_classic`**: discovery record, policy input, golden decisions, and a registry entry
  REG-0004 with an approved owner and a valid risk assessment.

**How it is tested.** The demo account cannot create Classic agents (Q-01), so the adapter is tested from **recorded
API responses**. These are synthetic, shaped like the API reference:
- GetAgent and ListAgentAliases, converted as `amazon.ai` converts them;
- GetAgentActionGroup;
- the real `bedrock_agent_details_info` code on stubbed Bedrock and S3 calls.

The record:
- validates against the contract;
- contains no instruction text;
- **equals the fixture**.

From the fixture:
- the database contract test checks the policy input the API builds;
- the golden OPA decisions are: **noncompliant, risk 55**, with TOOL-001 failing (Code Interpreter without approval),
  GRD-001 failing (no guardrail in production), DATA-001 failing (confidential knowledge base without a data
  approval), and the other seven policies passing.

The contract test now expects 12 open findings, of which the AI explanation batch takes the first 10 (its contract
caps a batch at 10).

**Found.** My first change raised the contract test's findings limit, and the contract rejected the result: the cap
of 10 is deliberate. Restored.

**Results on mk6hb.**
- Discover AI Agents with both platforms (job 1212), then with the new default (job 1214): the **certified
  `amazon.ai` listing ran in the real ansible-core 2.16 EE** (despite its 2.17 declaration) and found no Classic
  agents. The run succeeded, with the 4 AgentCore agents unchanged.
- The per-agent paths had nothing to process live; they are covered by the recorded-response test.

**Acceptance met**: Classic fixture agents are normalized correctly from recorded API responses (unit and component).

---

## 2026-11-30 - T2.06 Bedrock Agents Classic remediation actions (P1)

**Built.**
- **Three project modules** for the Classic catalog actions and their rollback. Certified content has a gap here:
  `amazon.ai.bedrock_agent_action_group` needs a Lambda ARN and an inline OpenAPI schema, so it cannot update
  built-in signature groups (Code Interpreter and the Anthropic computer-use tools, exactly what AIGOV-TOOL-001 is
  about), and `amazon.ai` does not expose an alias's invocation state or agent tags.
  - `bedrock_agent_action_group_state` sets action groups ENABLED or DISABLED on the DRAFT version and keeps each
    definition (signature, executor, schema). It reads every group before changing any, prepares the agent once, and
    waits until it is PREPARED again (verification requires PREPARED). If it fails part-way, it reports what changed.
  - `bedrock_agent_alias_state` pauses (`REJECT_INVOCATIONS`) or resumes an alias, keeping its name, routing and
    description. It refuses the test alias `TSTALIASID`.
  - `bedrock_agent_tags` sets, adds or reads agent tags; `aws:` system tags are never touched (the tag logic is now
    shared with `agentcore_runtime_tags` in `module_utils/tags.py`).
- **Plan Remediation** re-collects a Classic agent for its pre-state (tags, action groups, aliases) and works out the
  **targets** (filter `remediation_classic_targets`):
  - disable: the enabled high-risk built-in action groups that are not in the registration's `approved_tools`, which
    is what TOOL-001 fails on;
  - pause: the aliases that accept invocations (never the test alias).

  Pause and disable are offered to OPA only when there is a target. Each action is dry-run in check mode
  (`tasks/classic_dry_run.yml`), the targets go into `planned_change`, and the approval summary lists them. When a
  disabled tool stays reachable through an alias on a numbered version, the summary says so.
- **Execute Remediation** implements `bedrock_disable_action_group`, `bedrock_pause_agent_alias` and
  `bedrock_apply_governance_tags` and acts only on the planned targets. It refuses a Classic remediation without
  targets and records the agent tags in the post-state.
- **Rollback Remediation** reads the remediated action groups and aliases in check mode (`tasks/classic_read_state.yml`).
  `remediation_rollback_plan` then restores them: re-enable and prepare, resume, or restore the tags
  (`tasks/classic_rollback.yml`). If a part could not be read, the rollback becomes manual instead of assuming nothing
  changed.
- **One re-collection task** (`discover_ai_agents` `tasks/recollect.yml`) picks the adapter by platform. Plan, Reassess
  Agent, Verify Remediation and Assess Agents use it, so they no longer refuse Classic agents. For Classic agents, the
  candidate actions no longer include AgentCore actions.

**How it is tested.** The demo account has no Classic agents (Q-01).
- **Unit tests** use botocore Stubber, which checks every request and response against the AWS API model. They cover:
  both directions, several groups, a partial failure, idempotence, check mode and the test alias; plus the target,
  applicability, candidate-action and rollback filters on the recorded agent `claims_triage_classic`.
- **A local run of the real job files.** `playbooks/e2e/classic_remediation_local.yml` runs `classic_dry_run`, the
  three action files, `classic_read_state` and `classic_rollback` on ansible-core 2.16 (the EE's version). It runs
  against `scripts/fake_bedrock_agent.py`, a stand-in Bedrock Agents endpoint that checks every request and response
  against the AWS model. For each action:
  - the dry run changes nothing;
  - the action changes exactly what was planned (definitions unchanged, agent PREPARED);
  - a second run changes nothing;
  - the rollback returns the agent to its exact pre-state.

  That is 34 calls over 9 operations. No approval is recorded anywhere.

**Found.**
- **A T1.05 bug.** AWS returns an action group's built-in signature as `parentActionSignature` but takes it back as
  `parentActionGroupSignature`. T1.05's recorded responses used the request name and were not checked against the
  model. On real data, AIGOV-TOOL-001 would therefore never have seen a high-risk tool on a Classic agent. Fixed in
  the discovery filter, and the recorded responses are now checked against the model.
- **CI had been failing since T1.05.** ansible-lint could not resolve `amazon.ai`, which Galaxy does not publish. CI
  now builds amazon.ai 1.0.1 from its upstream source tag. Two contract tests also learned that the Classic fixture
  agent is not in the demo registry.
- **A drift guard that could never fire.** The guard I first gave the modules (`expected_state`) is meaningless:
  an action group and an alias each have only two states. Removed. The modules are idempotent and act only on the
  planned IDs.
- **A 2.16 gotcha in the new test.** On ansible-core 2.16, `assert` rejects a `fail_msg` that renders to a dict, even
  when the assertion passes.

**What it means for verification.**
- Disabling the action group fixes TOOL-001, so Verify can confirm it.
- Pausing an alias is **containment, not a fix**. DATA-001 and REG-001 still fail afterwards, so Verify reports
  `verification_failed`, as it does for quarantine tags.
- A person then decides at the rollback approval: decline to keep the alias paused, or approve to resume it.

**Results on mk6hb.**
- Assess Agents on `payments_dispute_assistant` through the new re-collection task (job 1224): 1 agent evaluated,
  nothing new, and the Classic step had nothing to collect.
- Plan Remediation preview on `quick_helper_bot` REG-001 (job 1230): route `approval` with
  `agentcore_apply_governance_tags`, dry run OK, nothing recorded.
- The remediation role already allowed the Classic calls, so CloudFormation is unchanged.
- The Classic paths themselves cannot run live without a Classic agent.

**Acceptance.** The roadmap's "each action plus its rollback works" is met against the model-checked stand-in, not
against AWS. U-14 (whether a DRAFT change reaches aliases on numbered versions) is still unverified.

---

## 2026-11-30 - T3.11 Runbooks and enterprise architecture refresh

**Built.**
- **Twelve runbooks** in `docs/runbooks/` (RB-01 to RB-12), each with Purpose, Trigger, Preconditions, Steps,
  Verification, Rollback, Audit evidence and a "Dry run" table that says where each step was proven. They are written
  against the system as built, with the real job templates, variables, defaults and limits.
- **Back Up Governance Database** (daily 01:30 UTC). It runs `pg_dump` into the volume `governance-db-backups`, writes
  a SHA-256 file, and records the audit position from the same snapshot (the last audit event the backup contains). It
  also runs a **full audit hash-chain verification**: the hourly sweep checks only events written since its last
  intact checkpoint, so a change to an older row was invisible to it. Keeps 14 backups.
- **Restore Governance Database**:
  - `drill` (weekly) restores into a scratch database, checks it, and drops it;
  - `replace` (needs `aigov_restore_confirm: "replace aigov"`) stops the Inventory API and Grafana, restores into a
    new database and checks it. Only then does it rename the live database to `aigov_replaced_<time>` (kept, never
    dropped) and record a `db.restored` audit event.

  The checks: the SHA-256, the restore itself, the database grants, the full chain, and the schema version next to the
  live one.
- **Token revocation**: Deploy Platform Services with `aigov_rotate_api_jwt_secret: true` replaces the PostgREST
  signing secret, so every API token stops working at once (RB-09, RB-10).
- **Profiles**: Publish accepts any reviewed overlay in `policies/overlays/`. A new **production** profile enables
  remediation with **no automatic actions**. Discover AI Agents takes `aigov_discovery_scopes` from customer.yml
  (several Regions, RB-03).
- **Enterprise architecture refresh**: section 11.1 of the Stage 3 plan has the as-built deployment diagram and, for
  each concern, the next step toward the enterprise design.

**Walkthrough.** The roadmap asks for each runbook to be dry-run by a second engineer. An independent reviewer (a
fresh agent with no stake in the text) followed every step against the code and found **10 contradictions**. All are
fixed:
- an expired approval is recorded `expired` and starts **no** cooldown (the draft said rejected, with a cooldown);
- removing a Region does **not** mark its agents missing;
- no dashboard shows pre-state and post-state (the Remediation Evidence Record does);
- only the Break Glass team may launch Rollback;
- the AO client secret cannot be rotated from its own job template;
- the sweep's artifacts are flat;
- the Stage 1 end-to-end test re-publishes the default profile;
- Check Inventory checks only the demo agents;
- "attach before detach" holds only for the managed-policy replacement.

It also found two **code bugs**, both fixed:
- **a replaced database lost its grants** (`pg_dump` without `--create` carries no database-level ACL; the restore
  now copies and checks them);
- **the sweep named the wrong dead-letter queue** in its alerts.

The gaps it listed are now covered too: approvers, finding IDs, Region-scoped remediation, irreversible COMPLIANCE
mode, the effect of Capture Change Events on the DLQ count, and the step order between RB-09 and RB-11.

**Found while testing.**
- **A 2.16 lazy-evaluation bug.** The backup Job's name contained `now()` and was passed as an include variable. It
  was re-templated at every use, so the Job was created under one name and polled under another, and the job waited
  for its limit with "no pod". A `set_fact` pins the name. The first two "stuck" runs had in fact written their
  backups.
- **Diagnostics.** The database jobs now poll the Job and explain a Job that does not finish (pod state and events),
  instead of waiting for a `Complete` condition that a failed Job never reaches.

**Tests.**
- **Local PostgreSQL 16** with all migrations:
  - backup and retention;
  - drill, and replace after post-backup activity (grants kept, `db.restored` written, the old database kept);
  - refusals: wrong confirmation, a checksum mismatch, and a broken chain (an audit row altered in the throwaway
    container only). The full-chain check in the backup reports the broken event.
- **Contract tests** cover every policy overlay.

**Results on mk6hb.**
- Backup: 878 audit events, full chain intact (job 1252). Restore drill verified, V023 (job 1254). Replace without the
  confirmation refused before anything stopped (job 1256).
- Kill switch (RB-02):
  - publish `default` (job 1262);
  - a Plan preview halts with `route_precheck: detect_only`, nothing recorded (job 1264);
  - the demo profile is back through the generic profile path (job 1266).
- Token revocation (RB-09, RB-10):
  - the secret rotated (job 1267);
  - the old token gets HTTP 401 (job 1269);
  - tokens re-issued (job 1271), and the same job works again (job 1272);
  - no scheduled job failed in the window.

**Not run live**, by design or for lack of a second account:
- a database replace on the cluster (the same script as the local test);
- external ID rotation;
- the `production` profile on the demo cluster;
- a second Region.

**Acceptance**: the runbooks exist and were walked through against the code, with the safe steps drilled live. **The
peer walkthrough by a second engineer on your team is still open.**

---

## 2026-11-30 - T3.12 Stage 3 end-to-end test

**Built.** **AI Governance - Stage 3 End-to-End Test** (`playbooks/e2e/stage3_e2e.yml`) checks every Stage 3 criterion on
the live platform and records a result for each.
- **Setup**: reset the demo (default profile, so every WF-02 run a change starts ends `detect_only` and no approval is
  left waiting), generate demo traffic, and run the nightly assessment.
- **A3-1**: N trials. In each, the bootstrap user (a "developer", not a governance role, whose changes would be
  suppressed) grants AdministratorAccess to the compliant agent's role. The IAM-001 finding must open and, after the
  revoke, close again.
- **A3-6 / F-20**: the EDA activation is disabled, then a change is made. The event must wait in SQS (counts only;
  reading messages would push them toward the dead-letter queue) and no finding may appear. After the restart, the
  finding must open.
- **A3-2**: the scheduled nightly run, the agents' last sightings, and drift between two discovery runs, one with the
  admin policy and one without, which the sweep must attribute to the change events.
- **F-19**: Back Up Governance Database's full chain verification.
- **A3-4, A3-5, A3-3**: Generate Compliance Report, Collect Usage and Cost, and Deploy Platform Services' live
  dashboard check. That check now publishes its results as artifacts.
- **Teardown** restores the agent, the activation and the demo profile. A run that stops still publishes what it
  gathered.

The result expressions were tested on 2.16 with passing and failing inputs before the first live run.

**First run (job 1284): two defects found.**
- **The EDA throttle lost changes.** The rulebook throttled each role with `once_within: 2 minutes`. That keeps the
  first event of a burst and drops the rest, on the stated assumption that "Process Change Event re-reads the current
  state, so nothing is lost". The revoke, made about 80 s after the grant, was dropped: its finding stayed open. The
  same flaw works the other way: an escalation made right after another change on the same role would have waited for
  the nightly assessment. Dropping is safe only while the window is shorter than the time before the first event's
  re-collection reads AWS (two fresh job pods start first: at least about 35-45 s). The window is now **15 seconds**
  for all four throttled rules, and the activation was recreated. `once_after` was ruled out from the upstream docs:
  it passes the collected events to the action instead of one event.
- **A stale finding stayed open.** WF-02's grant run reassessed live after the revoke and recorded
  `no_longer_detected`, but **left the finding open**: the reassessment's purpose (`pre_remediation`) never changes
  findings. F-17 expects the finding resolved; the T2.12 test had checked only the outcome. **V024**: `record_outcome`
  now resolves the finding when the run's own live reassessment shows the policy passing (SQL tests: resolved; left
  open when the policy still fails or the evidence is from another run; other outcomes never resolve).

**Second run (job 1316, 41 minutes): every criterion passed.**

| Criterion | Result |
|---|---|
| A3-1 change detection latency | Detection in **56-77 s** over 10 trials: P95 **77 s** (limit 300 s), median 67 s. Each revoke closed its finding in 56-78 s |
| A3-6 event pipeline resilience (F-20) | With the activation off, 1 event waited in SQS and no finding appeared; **44 s** after the restart the finding opened, and it closed after the revoke |
| A3-2 reconciliation | Scheduled nightly run successful 21.8 h earlier; all 4 agents seen within 26 h; **drift attributed 2, unattributed 0**; chain intact |
| F-19 audit tamper detection | Whole live chain verified from the first event (1,107 events). Detecting an altered row is proven by the SQL tests and the local backup test, never on the live audit log |
| A3-4 reporting | Control Evidence Pack with **13 of 13 controls** (5 effective, 7 exceptions, 1 not exercised), verified from the evidence bucket; disclaimer present |
| A3-5 usage and cost | 72 usage rows for all 4 agents, 60 invocations, estimate priced (0.04 USD); cost panels say "estimated" |
| A3-3 dashboards | 6 dashboards, 83 panel queries, **0 failed**. Empty only where empty by nature (nothing pending, nothing in progress, AgentCore has no tools). MTTD 1.2 min, MTTR 1166 min |

**Not demonstrated live.**
- Missing-agent confirmation: it would require deleting a demo agent. It is covered by the SQL tests of
  `api.reconcile_sweep` and by discovery's scope rule.
- The event-driven demo with a human approver (demo script Variant B: grant, then WF-03, WF-02, approval in AO,
  Execute, Verify) needs a person to approve in AO. It is the remaining rehearsal step, and it ran end to end once in
  T3.03 (jobs 938-954).

**Acceptance met**: A3-1 to A3-6 pass.

---

## 2026-12-01 - T3.12 rehearsal: the event-driven demo with a human approver

Demo script Variant B, on mk6hb, with the user as the approver in automation orchestrator. Nobody launched anything
between the change and the approval.

| Time (UTC) | Step | Job |
|---|---|---|
| 16:29:24 | A "developer" (the bootstrap user) attaches AdministratorAccess to the compliant agent `payments_dispute_assistant` | Set Demo Scenario 1646 |
| 16:30:05 | Process Change Event receives the `AttachRolePolicy` event (41 s later) | 1648 |
| 16:30:26 | Assess Agents (WF-03) opens a new IAM-001 violation | 1649 |
| 16:31:02 | WF-03 starts WF-02 for the finding | Trigger Remediation Workflows 1651 |
| 16:32:05 | Reassess confirms it live: noncompliant | 1654 |
| 16:32:41 | Plan: dry run, AI agrees (advisory), route **approval** (production, critical, high impact); remediation `34e83152` | 1655 |
| 16:38:25 | **The user approved in AO**; WF-02 recorded the decision from the AO approvals API (`decided_by: admin`, source `ao`) | 1657 |
| 16:39:12 | Execute: step 1 attaches the approved policy (already present), step 2 detaches AdministratorAccess | 1659 |
| 16:39:48 | Verify: independent re-collection, IAM-001 **pass**, administrator probes **all denied**, no regressions, runtime READY; finding **resolved** | 1660 |
| 16:40:41 | Outcome `remediated`, audit trail complete | 1663 |

From the change to a verified fix took **11 minutes**: about 5 of machine time and 6 waiting for the human decision.
Every governance job ran as `svc-aigov-ao`. The agent is back at its baseline, so no reset is needed.

One operator note: an interrupted launch of Set Demo Scenario had in fact started (job 1646). The retry (1650) found
the policy already attached and changed nothing, because the modules are idempotent.

## 2026-12-03 - Customer demo agenda

Added [demo-agenda.md](demo-agenda.md): a one-page agenda for the audience (30 minutes: a 20-minute live demo and Q&A). It
follows the event-driven Variant B and uses the timings from the 2026-12-01 rehearsal. The presenter script
[plan/11-customer-demo.md](plan/11-customer-demo.md) links to it. Added [elevator_pitch.md](elevator_pitch.md): the demo
in one sentence and in 30 seconds, with four value points. Added [slide-deck-prompt.md](slide-deck-prompt.md): a prompt
for another AI to build a 10-slide deck around the live demo, with a fixed fact sheet and accuracy rules (no ROI figures,
no certification claims, Foundry and Vertex AI shown as roadmap). Documentation only: no code or environment changes.

## 2026-12-04 - Check Demo Readiness job

The demo script told presenters to "run the demo readiness checklist", but docs/plan/09 section 7 was a list of manual
checks. It also pointed at the Stage 1 End-to-End Test (three reset-and-assess cycles, far too long before a demo), and
it missed a trap: **Reset Demo Environment publishes the detection-only profile**, so WF-02 would stop at the policy
check in Act 5 of either variant unless the demo profile is published again. By the user's decision the checklist is
now a job.

**AI Governance - Check Demo Readiness** (`playbooks/demo/check_readiness.yml`, about 2 minutes) checks 12 things and
reports each as pass, warn or fail, with a `TO DO` line saying how to fix it. It fails (`NOT READY`) when a check the
chosen variant needs has failed (`aigov_demo_variant: A`, or `B` for event-driven):

| # | Check | How |
|---|---|---|
| 1 | Demo agents in AWS | The reset's own modules in check mode: would the reset change a role or a tag? (The inventory can be stale right after a reset, so AWS is asked directly.) |
| 2 | Inventory baseline | The Check Inventory checks, now shared through `playbooks/discovery/tasks/inventory_problems.yml`; Variant B also needs every agent evaluated |
| 3 | Remediation profile | OPA's live settings: enabled, `enforce`, the demo account allowed |
| 4 | Live policies match Git | The published commit against the project's commit (warning only) |
| 5, 6 | Leftovers | Open remediations of the demo agents, undecided AO approvals (the approver would see them during the demo) |
| 7, 8 | Automation orchestrator | WF-01 to WF-03 published; the LLM smoke test workflow completes |
| 9 | Dashboards | Every dashboard once, every panel query (the Deploy Platform Services check) |
| 10, 11 | Event path | The activation is running; no dead letters, no change event waiting more than 5 minutes (Variant B) |
| 12 | ServiceNow | Reachable, with the open governance incidents (warning only) |

Live on mk6hb (job 2646), right after a reset the user ran: **`NOT READY`** with exactly the two expected failures,
the agents not yet evaluated and the detection-only profile, each with its fix; the other ten checks passed,
including the LLM smoke test and 83 panel queries. A local run on ansible-core 2.16 with nothing reachable showed
every check failing cleanly into its fix. Docs updated: the demo script's setup (now: choose the variant, reset,
publish the demo profile, WF-01 for Variant B, check readiness, two manual checks), with Variant B notes naming
`payments_dispute_assistant`; docs/plan/09 section 7; RB-12; the README demo section; the agenda's presenter note.

## 2026-12-08 - Variant B fallback recording

The user recorded the event-driven demo (Variant B) as the fallback recording from the demo checklist. Before it:
the demo profile published (job 3702) and **Check Demo Readiness** `READY` with no warnings (jobs 3704, 3716). The
user recorded the browser and approved in automation orchestrator; Claude made the "developer" change and cued
each stage from the AAP API. Nobody launched anything between the change and the approval.

| Time (UTC) | Step | Job |
|---|---|---|
| 18:37:42 | A "developer" (the bootstrap user) attaches AdministratorAccess to `payments_dispute_assistant` | Set Demo Scenario |
| 18:37:53 | Process Change Event: `AttachRolePolicy` mapped | 3720 |
| 18:38:15 | Assess Agents (WF-03): new IAM-001 violation | 3721 |
| 18:38:53 | WF-03 starts WF-02 | Trigger Remediation Workflows 3722 |
| 18:40:05 | Plan: route **approval**, remediation `dfa3f476` | 3726 |
| 18:40:46 | **The user approved in AO** (`decided_by: admin`) | Record Approval Decision 3729 |
| 18:41:15 | Execute: approved policy attached, AdministratorAccess detached | 3730 |
| 18:41:58 | Verify: `verified` | 3731 |
| 18:42:21 | Outcome `remediated` | 3733 |

About **5 minutes** from the change to a verified fix, 41 seconds of them for the decision (the 2026-12-01
rehearsal took 11 minutes, 6 of them waiting for the decision). Afterwards Reset Demo Environment (workflow job 3734)
and Check Demo Readiness (job 3739): `NOT READY` with exactly the two failures expected after a demo, agents not
evaluated and the detection-only profile, so remediation is off again.

## 2026-12-14 - Export Governance Traces ends in Error: the cluster node was low on disk (fixed)

Since 2026-12-12 about 15:10 UTC, about 80% of the **Export Governance Traces** runs (every 15 minutes) ended in
`Error` ("Unexpected empty line encountered during worker stream", "unable to retrieve container logs for cri-o://").
Not the playbook: its work takes 2-4 seconds, the errors came at random points (some before any task), errored runs
often reached the last task, and no traces were lost (nothing was waiting to be exported). Nothing changed in AAP (no
activity-stream changes; the instance groups unchanged since 2026-11-18; the controller healthy). Other jobs were
rarely hit because they run less often and longer.

New read-only job **AI Governance - Check Cluster Health** (`playbooks/platform/cluster_health.yml`, OpenShift
credential). Its first run was itself evicted (job 5270); the second got through after 5.5 minutes waiting to be
scheduled (job 5272) and showed the cause:

- mk6hb is a **single node** (control plane and worker), OpenShift 4.20.46, unchanged since 2026-11-18;
- its filesystem has **17.9% free**; the kubelet's eviction threshold is about 16 GB and the node hovers below it:
  `EvictionThresholdMet: Attempting to reclaim ephemeral-storage` 793 times, and image garbage collection fails
  ("only found 0 bytes eligible to free");
- AAP job pods are **evicted** (the errored jobs 5266 and 5270: "The node was low on resource: ephemeral-storage") or
  wait unschedulable behind the `disk-pressure` taint;
- the AAP **Lightspeed chatbot** (`aap-lightspeed-chatbot-api`) is in an evict-and-recreate loop. It is a victim,
  not the cause: it used 96 KiB when evicted, but reserves no disk, so the kubelet evicts it first.

The fix is on the cluster (free disk on the node), not in this repository. **Delete Failed Pods** (new housekeeping
job, `playbooks/platform/delete_failed_pods.yml`) removed **764 failed pods** from the `aap` namespace (jobs 5279,
which hit its 15-minute limit after 760, and 5285). Free disk rose from 17.9% to 20.8% (job 5290), still too close to
the kubelet's threshold of about 16 GB on a filesystem of about 107 GB: evictions continued (job pods 5286 and 5288 at
17:27 UTC).

**Where the disk went** (Check Cluster Health now reports it, job 5308): of 91 GB used, at least 55 GB were container
images (the kubelet could remove none: nearly all in use), 10 GB pods' ephemeral storage, about 26 GB the system and
the rest; every volume claim is on external Ceph, not on the node. This project's share was small (about 2-3 GB of
images, 0.6 GB Grafana scratch space). The single node simply ran too many products for its 107 GB disk.

**By the user's decision, three optional products were removed** with the new housekeeping job **Demo Cluster
Components** (`playbooks/platform/cluster_components.yml`: inspect by default, removal behind a confirmation, refuses
OpenShift Virtualization while a virtual machine exists). The inspection (job 5315) found no virtual machines, the
portal installed as the Helm release `rhaap-portal`, and the chatbot configured on the AAP instance. Removed (jobs
5318, 5322, 5327): **OpenShift Virtualization** (HyperConverged instance, operator, namespace), the **AAP portal**
(Developer Hub; namespace `aap-portal` with its database), and the **Lightspeed chatbot** only (the Lightspeed code
assistant stays). Found and handled: removing `chatbot_config_secret_name` from the AAP instance does not delete the
chatbot; the setting had to be cleared on the Lightspeed instance too and the leftover deployment deleted (not
recreated within 2 minutes).

**Result** (job 5331, 20:15 UTC): free disk **25.6%** (27.4 GB; was 14.7%), no disk pressure, no eviction since
19:41 UTC, and every job since has succeeded: Export Governance Traces in 11 seconds (74 seconds before the
evictions), Check Cluster Health in 22 seconds (5.5 minutes under pressure). The chatbot's 5.1 GB image is still on
the node; the kubelet removes unused images only above 85% use, so it stays until the space is needed.

---

## Open items (2026-11-23)

| Item | Notes |
|---|---|
| Visual review of the Grafana dashboards | Rendered and reviewed locally in T3.06 (production Grafana image, seeded data). Worth a look on the live data: `https://grafana-ai-governance.apps.cluster-mk6hb.dyn.redhatworkshops.io`, folder *AI Governance* |
| Regal (Rego linter) | Blocked locally by the permission checker; could run as a CI-only step if wanted |
| Live demonstration of finding auto-close | Covered by SQL tests; not shown live yet (the reset resolves findings as `demo_reset`). A good Stage 2 demo moment: renew HR's risk assessment and re-run WF-01 |
| Bedrock Agents Classic live test | The listing runs live (no Classic agents in the demo account); the per-agent discovery paths are tested from recorded API responses (T1.05), and the remediation actions with model-checked unit tests and the local stand-in run (T2.06). A full live test needs an AWS account with Classic agents; it would also settle U-14 |
| `claude-work-access` has an extra `project-user` assignment | `project-admin` covers it; can be removed |
| Demo profile published on mk6hb | Still on. `quick_helper_bot` IAM-001 was remediated and verified, so the demo is off its baseline and Check Inventory fails (job 331) until Reset Demo Environment runs. Republish with `aigov_policy_profile: default` to turn remediation off |
| Manual approval recording | WF-02 records decisions from the AO approvals API; the manual source of Record Approval Decision remains for tests outside WF-02 (administrators only) |
| Quarantine tags on `quick_helper_bot` | Remediation `a308dde1` (TAG-001) was executed and failed verification; its tags stay until a rollback or the next Reset Demo Environment |
| Stage 2 leftovers | ServiceNow test incidents to close. Stale remediation records are now expired by the hourly sweep (one expired on 2026-11-28) |
| F-18 direct launch bypass | T2.11: AAP RBAC so only the AO service account can launch Execute and Rollback, plus the policy-as-code guard |
| F-10 inline-policy injection | Not run: no governance role may write inline policies; verification failure shown naturally instead |
| ServiceNow incident INC0011650 | Opened by the T2.10 test for finding `48d2d805` (MDL-001, missing evidence); close it in ServiceNow when no longer needed |
| OPA decision IDs | Empty in plan records until OPA decision logging is enabled; the bundle revision identifies the policy version |
| Workstation `~/.ansible/collections` mock modules | Reinstall the real collections there if other projects need them |
| Runbook walkthrough by a second engineer | T3.11 acceptance: the runbooks were checked against the code by an independent reviewer and the safe steps drilled live; a person on your team should walk through them |
| Finding IDs on the dashboards | Several runbooks need a finding ID; the dashboards do not show it (ServiceNow correlation ID, WF-02 input or the Evaluate job artifacts do). A column in *Inventory and Findings* would help (render-check it first) |
| Multi-account governance | One AWS account per installation; per-scope role credentials (then StackSets) are the next step (RB-03, Stage 3 plan section 11.1) |
| Off-cluster backups | Backups stay in the governance namespace; production should copy them off the cluster (OADP or object storage) |
| `CODEOWNERS` for `policies/` | Recommended in RB-01 with branch protection; not added (it names real reviewers) |
