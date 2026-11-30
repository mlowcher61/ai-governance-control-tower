# mlowcher61.ai_governance

Project collection for the [AI Governance Control Tower](../../../../README.md).

It contains **only** content that certified collections do not provide. Each module documents the
verified content gap that justifies it (see `docs/plan/06-technical-dependencies.md`).

| Module | Type | Purpose |
|---|---|---|
| `iam_role_permissions_info` | read-only | The full permission picture of an IAM role: trust policy, tags, **documents** of attached managed policies, inline policies and the permissions boundary, normalized to the contract `identity` shape. No certified module returns managed policy documents or the boundary |
| `bedrock_agent_details_info` | read-only | Bedrock Agents Classic details missing from `amazon.ai` 1.0.1: tags, guardrail, KMS key, knowledge bases with their S3 data sources and bucket classification, collaborators. Never returns the agent instruction |
| `iam_policy_simulation_info` | read-only | `iam:SimulatePrincipalPolicy` checks with expected outcomes (negative tests, remediation verification), and the contract `simulation` map for discovery |
| `agentcore_runtime_info` | read-only | Amazon Bedrock AgentCore runtimes with role, status, network mode, protocol, authorizer, endpoints and tags. Never returns environment variables. Temporary until a certified `amazon.ai` 2.x is on the hub |
| `cloudwatch_metric_data_info` | read-only | Lists Amazon CloudWatch metrics and reads their data points (GetMetricData), for AI usage (T3.07). No certified module returns metric data |
| `agentcore_runtime_invoke` | action (demo) | Invokes an AgentCore runtime a few times in one session, only to give the demo agents usage (T3.07) |
| `jwt_hs256` | utility | Signs the Inventory API tokens (HS256, standard library only) |

**Evidence, not failure.** The read modules never treat a permission problem as "nothing found". Each
returns `evidence_status` (`collected`, `access_denied`, `error`, …) per evidence area, plus an `errors`
list, so the discovery run records the gap and the policies return `unknown` instead of `pass`.
`iam_policy_simulation_info` does this with `on_error: report`; by default it fails, which is right for
verification jobs.

Shared code lives in `plugins/module_utils/`: `evidence.py` (AWS error to evidence status) and
`iam_normalize.py` (IAM documents to the contract statement shape).

Tests: unit tests use the botocore Stubber, so they run without AWS
(`cd collections && PYTHONPATH=$PWD python -m pytest ansible_collections/mlowcher61/ai_governance/tests/unit`).
`ansible-test sanity --venv --python 3.12` runs from the collection directory. Both run in CI.

| Role / plugin | Purpose |
|---|---|
| `discover_ai_agents` | Discovery orchestration: per scope, assume the discovery role, check the account, start a run, call the platform adapters, validate every record against the contract, record them in batches, close the run, publish artifacts |
| `discover_aws_agentcore` | Adapter for AgentCore runtimes (platform `aws.bedrock_agentcore_runtime`) |
| `discover_aws_bedrock_agents` | Adapter for Bedrock Agents Classic (platform `aws.bedrock_agents_classic`, T1.05): certified `amazon.ai` lists agents, aliases and action groups (instructions never kept), `bedrock_agent_details_info` adds tags, guardrail, knowledge bases and collaborators |
| filter `bedrock_agent_discovery_record` | Classic module outputs to a discovery record (tested from recorded API responses against the `claims_triage_classic` fixture) |
| `inventory_api` | Calls the Inventory API (`rpc` and `view` task files) without ever printing the token |
| `otel_emit` | Sends OpenTelemetry traces (OTLP/HTTP JSON) to the Collector (T3.09) |
| filter `otlp_traces` | Governance runs to OpenTelemetry traces: trace ID = run ID, one span per AAP job with its real timing and status, audit events as span events (T3.09) |
| filter `agentcore_discovery_record` | Module outputs to a discovery record (`schemas/discovery-record.v1.json`) |
| filters `control_results`, `control_status_counts`, `csv_text`, `manifest_files` | Decide each technical control's result (effective, exceptions, not exercised, no evidence) from the evidence of a period and `compliance/controls.yml`; CSV extracts and manifest entries for the compliance report packs (T3.08) |
| filters `usage_queries`, `usage_api_queries`, `usage_rows` | CloudWatch metrics to one daily query per metric and agent or model (no double counting), and data points to daily usage rows with the estimated cost (usage x unit prices) |

Planned: `bedrock_agent_alias_state` and `bedrock_agent_tags` (Stage 2).

The collection is installed into Ansible Automation Platform projects from the repository itself
(`collections/requirements.yml`, `type: dir`).
