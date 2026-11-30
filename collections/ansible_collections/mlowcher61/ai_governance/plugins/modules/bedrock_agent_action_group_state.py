#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
module: bedrock_agent_action_group_state
short_description: Enable or disable Amazon Bedrock Agents Classic action groups, keeping their definitions
version_added: "0.1.0"
description:
  - Reads each action group, and when its state differs from O(state) updates it with its current definition unchanged
    (built-in signature such as C(AMAZON.CodeInterpreter), Lambda or return-control executor, API or function schema).
    When anything changed, prepares the agent once and waits until it is C(PREPARED) again, so the DRAFT version uses the
    change.
  - Used by the remediation action C(bedrock_disable_action_group) and its rollback (task T2.06). The certified
    C(amazon.ai.bedrock_agent_action_group) needs a Lambda ARN and an inline OpenAPI schema, so it cannot update built-in
    signature action groups (what the high-risk tools policy AIGOV-TOOL-001 is about) or function and S3 schemas.
  - In check mode, only reads; RV(action_groups[].state_before) is then the current state (used by Rollback to read).
options:
  agent_id:
    description: The agent ID.
    type: str
    required: true
  agent_version:
    description: Agent version (only DRAFT can be changed).
    type: str
    default: DRAFT
  action_group_ids:
    description: IDs of the action groups to set.
    type: list
    elements: str
    required: true
  state:
    description: The wanted state of every listed action group.
    type: str
    choices: [ENABLED, DISABLED]
    required: true
  prepare:
    description: Prepare the agent when an action group changed.
    type: bool
    default: true
  wait_timeout:
    description: Seconds to wait for the agent to be PREPARED after preparing it (0 = do not wait).
    type: int
    default: 180
extends_documentation_fragment:
  - amazon.aws.common.modules
  - amazon.aws.region.modules
  - amazon.aws.boto3
notes:
  - Requires bedrock:GetAgentActionGroup, bedrock:UpdateAgentActionGroup, bedrock:PrepareAgent and bedrock:GetAgent.
  - Numbered agent versions are immutable; an alias that points at one keeps using the action group until a new version
    is created. Pause the alias (bedrock_agent_alias_state) to stop a production alias.
author:
  - AI Governance Control Tower contributors (@mlowcher61)
"""

EXAMPLES = r"""
- name: Disable the code interpreter of an agent
  mlowcher61.ai_governance.bedrock_agent_action_group_state:
    agent_id: CLM7TRG2QA
    action_group_ids: [AGCODEINT2]
    state: DISABLED
"""

RETURN = r"""
action_groups:
  description: One entry per listed action group.
  returned: always
  type: list
  elements: dict
  contains:
    action_group_id:
      description: The action group ID.
      type: str
    name:
      description: The action group name.
      type: str
    parent_signature:
      description: The built-in signature, if any.
      type: str
    state_before:
      description: The state before the module ran.
      type: str
    state_after:
      description: The state after the module ran (unchanged in check mode).
      type: str
    changed:
      description: Whether this action group was (or in check mode would be) changed.
      type: bool
prepared:
  description: Whether the agent was prepared.
  returned: always
  type: bool
agent_status:
  description: The agent status after preparing (empty when the agent was not prepared).
  returned: always
  type: str
"""

import time

try:
    import botocore
except ImportError:
    pass  # Handled by AnsibleAWSModule

from ansible_collections.amazon.aws.plugins.module_utils.modules import AnsibleAWSModule
from ansible_collections.amazon.aws.plugins.module_utils.retries import AWSRetry

# Fields UpdateAgentActionGroup accepts, copied from the current definition. GetAgentActionGroup returns the built-in
# signature as parentActionSignature; UpdateAgentActionGroup takes it as parentActionGroupSignature.
_KEEP = ("actionGroupName", "description", "actionGroupExecutor", "apiSchema", "functionSchema", "parentActionGroupSignatureParams")
_SIGNATURE_OUT = "parentActionSignature"
_SIGNATURE_IN = "parentActionGroupSignature"
_SETTLED = ("PREPARED", "FAILED", "NOT_PREPARED", "DELETING")


def update_request(group, agent_id, agent_version, state):
    """UpdateAgentActionGroup parameters: the current definition with only the state changed."""
    req = dict(agentId=agent_id, agentVersion=agent_version, actionGroupId=group["actionGroupId"], actionGroupState=state)
    for key in _KEEP:
        if group.get(key) not in (None, {}, ""):
            req[key] = group[key]
    signature = group.get(_SIGNATURE_OUT) or group.get(_SIGNATURE_IN)
    if signature:
        req[_SIGNATURE_IN] = signature
    return req


def _entry(group, before, after, changed):
    return dict(action_group_id=group.get("actionGroupId"), name=group.get("actionGroupName"),
                parent_signature=group.get(_SIGNATURE_OUT) or group.get(_SIGNATURE_IN), state_before=before, state_after=after,
                changed=changed)


def wait_prepared(client, agent_id, timeout, sleep=time.sleep, clock=time.time):
    """Poll GetAgent until the agent leaves PREPARING; returns the last status."""
    deadline = clock() + timeout
    while True:
        status = client.get_agent(agentId=agent_id)["agent"].get("agentStatus", "")
        if status in _SETTLED or clock() >= deadline:
            return status
        sleep(5)


def run(client, params, check_mode, results=None, sleep=time.sleep, clock=time.time):
    """Read every group first (a missing group fails before anything changes), then update, then prepare once.
    `results` collects the entries as they are made, so a failure part-way can report what changed."""
    results = [] if results is None else results
    agent_id, version, wanted = params["agent_id"], params["agent_version"], params["state"]
    current = []
    for group_id in params["action_group_ids"]:
        group = client.get_agent_action_group(agentId=agent_id, agentVersion=version, actionGroupId=group_id)["agentActionGroup"]
        current.append((group, group.get("actionGroupState") or "ENABLED"))
    for group, before in current:
        if before == wanted or check_mode:
            results.append(_entry(group, before, before, before != wanted))
            continue
        updated = client.update_agent_action_group(**update_request(group, agent_id, version, wanted)).get("agentActionGroup") or {}
        results.append(_entry(group, before, updated.get("actionGroupState") or wanted, True))
    changed = any(r["changed"] for r in results)
    prepared, status = False, ""
    if changed and not check_mode and params["prepare"]:
        client.prepare_agent(agentId=agent_id)
        prepared = True
        status = wait_prepared(client, agent_id, params["wait_timeout"], sleep, clock) if params["wait_timeout"] > 0 else "PREPARING"
    return dict(changed=changed, action_groups=results, prepared=prepared, agent_status=status)


def main():
    module = AnsibleAWSModule(
        argument_spec=dict(
            agent_id=dict(type="str", required=True),
            agent_version=dict(type="str", default="DRAFT"),
            action_group_ids=dict(type="list", elements="str", required=True),
            state=dict(type="str", required=True, choices=["ENABLED", "DISABLED"]),
            prepare=dict(type="bool", default=True),
            wait_timeout=dict(type="int", default=180),
        ),
        supports_check_mode=True,
    )
    client = module.client("bedrock-agent", retry_decorator=AWSRetry.jittered_backoff())
    results = []
    try:
        result = run(client, module.params, module.check_mode, results)
    except (botocore.exceptions.ClientError, botocore.exceptions.BotoCoreError) as e:
        module.fail_json_aws(e, msg="Failed to set the action groups of agent %s" % module.params["agent_id"],
                             changed=any(r["changed"] for r in results), action_groups=results)
    if result["prepared"] and result["agent_status"] != "PREPARED":
        module.fail_json(msg="Agent %s is %s after preparing (expected PREPARED)" % (module.params["agent_id"], result["agent_status"]),
                         **result)
    module.exit_json(**result)


if __name__ == "__main__":
    main()
