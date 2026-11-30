# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
name: agentcore_discovery_record
short_description: Build a discovery record for an AgentCore runtime
version_added: "0.1.0"
description:
  - Combines the outputs of C(agentcore_runtime_info), C(iam_role_permissions_info) and
    C(iam_policy_simulation_info) into one discovery record (C(schemas/discovery-record.v1.json)).
  - AgentCore does not link tools, data sources or the foundation model to a runtime in its control plane,
    so those evidence domains are C(not_supported); the registry supplies them.
positional: _input
options:
  _input:
    description: One runtime from C(agentcore_runtime_info).
    type: dict
    required: true
  account_ref:
    description: AWS account ID.
    type: str
    required: true
  region:
    description: AWS region.
    type: str
    required: true
  identity:
    description: The registered result of C(iam_role_permissions_info) for the runtime role, or omit.
    type: dict
  simulation:
    description: The registered result of C(iam_policy_simulation_info) for the runtime role, or omit.
    type: dict
  collected_at:
    description: Collection time (RFC 3339).
    type: str
  environment_tag:
    description: Tag key that holds the environment name.
    type: str
    default: Environment
author:
  - AI Governance Control Tower contributors (@mlowcher61)
"""

EXAMPLES = r"""
- name: Build the record
  ansible.builtin.set_fact:
    aigov_record: >-
      {{ runtime | mlowcher61.ai_governance.agentcore_discovery_record(account_ref='111122223333', region='us-west-1',
         identity=role_result, simulation=sim_result, collected_at=now(utc=true).isoformat()) }}
"""

RETURN = r"""
_value:
  description: A discovery record (schemas/discovery-record.v1.json).
  type: dict
"""

import hashlib  # noqa: E402
import json  # noqa: E402
import re  # noqa: E402 - Ansible plugins keep DOCUMENTATION first

PLATFORM = "aws.bedrock_agentcore_runtime"


def _ts(value):
    """ISO timestamps from boto3 to the contract form: no fractional seconds, UTC as Z."""
    if not value:
        return None
    text = re.sub(r"\.\d+", "", str(value).replace(" ", "T"))
    return text[:-6] + "Z" if text.endswith("+00:00") else text


def agentcore_discovery_record(runtime, account_ref, region, identity=None, simulation=None, collected_at=None,
                               environment_tag="Environment"):
    tags = dict(runtime.get("tags") or {})
    runtime_evidence = runtime.get("evidence_status") or {}
    environment = (tags.get(environment_tag) or "").strip().lower() or None

    identity_obj = None
    identity_status = "not_collected"
    simulation_status = "not_collected"
    if runtime.get("role_arn"):
        identity = identity or {}
        found = identity.get("identity") or {}
        identity_status = identity.get("evidence_status") or "not_collected"
        identity_obj = dict(
            principal_ref=found.get("principal_ref") or runtime["role_arn"],
            permissions_boundary_ref=found.get("permissions_boundary_ref"),
            trust_policy=found.get("trust_policy"),
            tags=found.get("tags") or {},
            simulation=(simulation or {}).get("simulation") or {},
            policies=found.get("policies") or [],
        )
        if collected_at:
            identity_obj["collected_at"] = collected_at
        if simulation:
            simulation_status = simulation.get("evidence_status") or "collected"

    record = dict(
        schema_version="1.0",
        provider="aws",
        platform=PLATFORM,
        account_ref=str(account_ref),
        region=region,
        external_id=runtime["id"],
        resource_ref=runtime["arn"],
        name=runtime["name"],
        status=runtime.get("status"),
        environment=environment,
        tags=tags,
        attributes=dict(
            description=runtime.get("description"),
            agent_runtime_version=runtime.get("version"),
            network_mode=runtime.get("network_mode"),
            protocol=runtime.get("protocol"),
            code_runtime=runtime.get("code_runtime"),
            authorizer=runtime.get("authorizer"),
            endpoints=runtime.get("endpoints") or [],
        ),
        evidence_status=dict(
            agent=runtime_evidence.get("agent", "collected"),
            tags=runtime_evidence.get("tags", "collected"),
            identity=identity_status,
            identity_simulation=simulation_status,
            tools="not_supported",
            data_sources="not_supported",
            model="not_supported",
        ),
        source_created_at=_ts(runtime.get("created_at")),
        source_updated_at=_ts(runtime.get("updated_at")),
        foundation_model=None,
        identity=identity_obj,
        tools=[],
        data_sources=[],
    )
    if collected_at:
        record["collected_at"] = collected_at
    return record


CLASSIC_PLATFORM = "aws.bedrock_agents_classic"
_WORST = ["collected", "not_collected", "not_supported", "access_denied", "error"]


def _worst(*statuses):
    """The least complete of several evidence statuses (error beats access_denied beats collected)."""
    present = [s for s in statuses if s]
    return max(present, key=lambda s: _WORST.index(s) if s in _WORST else len(_WORST)) if present else "not_collected"


def _identity(role_arn, identity, simulation, collected_at):
    if not role_arn:
        return None, "not_collected", "not_collected"
    identity = identity or {}
    found = identity.get("identity") or {}
    obj = dict(principal_ref=found.get("principal_ref") or role_arn, permissions_boundary_ref=found.get("permissions_boundary_ref"),
               trust_policy=found.get("trust_policy"), tags=found.get("tags") or {},
               simulation=(simulation or {}).get("simulation") or {}, policies=found.get("policies") or [])
    if collected_at:
        obj["collected_at"] = collected_at
    return obj, identity.get("evidence_status") or "not_collected", (simulation or {}).get("evidence_status") or (
        "collected" if simulation else "not_collected")


def _model(model):
    """foundationModel is a model ID, or the ARN of a model or inference profile."""
    if not model:
        return None
    model_id = model.rsplit("/", 1)[-1] if model.startswith("arn:") else model
    vendor = model_id.split(".")[-2] if model_id.count(".") >= 2 and model_id.split(".")[0] in ("us", "eu", "apac", "global") \
        else model_id.split(".")[0]
    return dict(model_id=model_id, model_arn=model if model.startswith("arn:") else None, vendor=vendor or None)


def _schema_hash(group):
    schema = group.get("api_schema") or group.get("function_schema")
    if not schema:
        return None
    return hashlib.sha256(json.dumps(schema, sort_keys=True, default=str).encode("utf-8")).hexdigest()


def _action_group_tool(group):
    executor = group.get("action_group_executor") or {}
    return dict(type="action_group", external_id=group["action_group_id"], name=group.get("action_group_name"),
                state=group.get("action_group_state"), executor_ref=executor.get("lambda") or executor.get("custom_control"),
                parent_signature=group.get("parent_action_signature") or group.get("parent_action_group_signature"),
                schema_hash=_schema_hash(group),
                attributes={"description": group.get("description")} if group.get("description") else {})


def bedrock_agent_discovery_record(agent, account_ref, region, details=None, action_groups=None, identity=None, simulation=None,
                                   collected_at=None, environment_tag="Environment", action_groups_status="collected"):
    """A Bedrock Agents Classic discovery record (schemas/discovery-record.v1.json).

    agent:         one entry of amazon.ai.bedrock_agent_info (list_aliases: true); its instruction is never copied
    details:       mlowcher61.ai_governance.bedrock_agent_details_info (tags, guardrail, KMS key, data sources, collaborators)
    action_groups: amazon.ai.bedrock_agent_action_group_info action_groups (signature, executor, schema)
    """
    details = details or {}
    found = details.get("evidence_status") or {}
    tags = dict(details.get("tags") or {})
    environment = (tags.get(environment_tag) or "").strip().lower() or None
    info = details.get("agent") or {}
    guardrail = details.get("guardrail")
    if guardrail is None and agent.get("guardrail_configuration"):
        g = agent["guardrail_configuration"]
        guardrail = dict(identifier=g.get("guardrail_identifier"), version=g.get("guardrail_version"))
    aliases = [dict(id=a.get("agent_alias_id"), name=a.get("agent_alias_name"), status=a.get("agent_alias_status"),
                    invocation_state=a.get("alias_invocation_state"),
                    versions=[r.get("agent_version") for r in a.get("routing_configuration") or [] if r.get("agent_version")])
               for a in agent.get("aliases") or []]
    identity_obj, identity_status, simulation_status = _identity(agent.get("agent_resource_role_arn"), identity, simulation, collected_at)
    tools = [_action_group_tool(g) for g in sorted(action_groups or [], key=lambda g: g.get("action_group_id", ""))]
    tools += list(details.get("collaborators") or [])
    model = _model(agent.get("foundation_model") or info.get("foundation_model"))
    record = dict(
        schema_version="1.0",
        provider="aws",
        platform=CLASSIC_PLATFORM,
        account_ref=str(account_ref),
        region=region,
        external_id=agent["agent_id"],
        resource_ref=agent.get("agent_arn") or info.get("arn"),
        name=agent.get("agent_name") or info.get("name"),
        status=agent.get("agent_status") or info.get("status"),
        environment=environment,
        tags=tags,
        attributes=dict(
            description=agent.get("description"),
            orchestration_type=info.get("orchestration_type") or agent.get("orchestration_type"),
            collaboration=info.get("collaboration") or agent.get("agent_collaboration"),
            idle_session_ttl_seconds=agent.get("idle_session_ttl_in_seconds"),
            customer_encryption_key_arn=info.get("customer_encryption_key_arn"),
            guardrail=guardrail,
            aliases=sorted(aliases, key=lambda a: a.get("name") or ""),
            prepared_at=_ts(agent.get("prepared_at")),
        ),
        evidence_status=dict(
            agent=found.get("agent", "collected"),
            tags=found.get("tags", "collected"),
            identity=identity_status,
            identity_simulation=simulation_status,
            tools=_worst(action_groups_status, found.get("collaborators", "collected")),
            data_sources=found.get("data_sources", "collected"),
            model="collected" if model else "not_collected",
        ),
        source_created_at=_ts(agent.get("created_at")),
        source_updated_at=_ts(agent.get("updated_at")),
        foundation_model=model,
        identity=identity_obj,
        tools=tools,
        data_sources=list(details.get("data_sources") or []),
    )
    if collected_at:
        record["collected_at"] = collected_at
    return record


class FilterModule:
    def filters(self):
        return {"agentcore_discovery_record": agentcore_discovery_record,
                "bedrock_agent_discovery_record": bedrock_agent_discovery_record}
