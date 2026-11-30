#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
module: bedrock_agent_alias_state
short_description: Pause or resume an Amazon Bedrock Agents Classic alias (the agent kill switch)
version_added: "0.1.0"
description:
  - Sets the alias invocation state to C(REJECT_INVOCATIONS) (paused) or C(ACCEPT_INVOCATIONS), keeping its name, routing
    and description. A paused alias refuses InvokeAgent calls; nothing else about the agent changes.
  - Used by the remediation action C(bedrock_pause_agent_alias) and its rollback (task T2.06). The certified
    C(amazon.ai.bedrock_agent_alias) does not expose the invocation state.
options:
  agent_id:
    description: The agent ID.
    type: str
    required: true
  alias_id:
    description: The alias ID.
    type: str
    required: true
  invocation_state:
    description: The wanted invocation state.
    type: str
    choices: [ACCEPT_INVOCATIONS, REJECT_INVOCATIONS]
    required: true
  test_alias_id:
    description: The test alias (it routes to DRAFT and cannot be updated); refused.
    type: str
    default: TSTALIASID
extends_documentation_fragment:
  - amazon.aws.common.modules
  - amazon.aws.region.modules
  - amazon.aws.boto3
notes:
  - Requires bedrock:GetAgentAlias and bedrock:UpdateAgentAlias.
author:
  - AI Governance Control Tower contributors (@mlowcher61)
"""

EXAMPLES = r"""
- name: Pause the live alias
  mlowcher61.ai_governance.bedrock_agent_alias_state:
    agent_id: CLM7TRG2QA
    alias_id: LIVE000001
    invocation_state: REJECT_INVOCATIONS
"""

RETURN = r"""
state_before:
  description: The invocation state before the module ran.
  returned: always
  type: str
state_after:
  description: The invocation state after the module ran (unchanged in check mode).
  returned: always
  type: str
alias:
  description: ID, name, status and routed versions of the alias.
  returned: always
  type: dict
"""

try:
    import botocore
except ImportError:
    pass  # Handled by AnsibleAWSModule

from ansible_collections.amazon.aws.plugins.module_utils.modules import AnsibleAWSModule
from ansible_collections.amazon.aws.plugins.module_utils.retries import AWSRetry


def summary(alias):
    return dict(alias_id=alias.get("agentAliasId"), name=alias.get("agentAliasName"), status=alias.get("agentAliasStatus"),
                invocation_state=alias.get("aliasInvocationState"),
                versions=[r.get("agentVersion") for r in alias.get("routingConfiguration") or [] if r.get("agentVersion")])


def update_request(alias, agent_id, state):
    """UpdateAgentAlias parameters: name, routing and description unchanged, only the invocation state changed."""
    req = dict(agentId=agent_id, agentAliasId=alias["agentAliasId"], agentAliasName=alias["agentAliasName"],
               aliasInvocationState=state)
    if alias.get("routingConfiguration"):
        req["routingConfiguration"] = [{k: v for k, v in r.items() if k in ("agentVersion", "provisionedThroughput")}
                                       for r in alias["routingConfiguration"]]
    if alias.get("description"):
        req["description"] = alias["description"]
    return req


def run(client, params, check_mode):
    if params["alias_id"] == params.get("test_alias_id", "TSTALIASID"):
        raise ValueError("alias %s is the test alias; it cannot be paused" % params["alias_id"])
    current = client.get_agent_alias(agentId=params["agent_id"], agentAliasId=params["alias_id"])["agentAlias"]
    before = current.get("aliasInvocationState") or "ACCEPT_INVOCATIONS"
    wanted = params["invocation_state"]
    if before == wanted or check_mode:
        return dict(changed=before != wanted, state_before=before, state_after=before, alias=summary(current))
    updated = client.update_agent_alias(**update_request(current, params["agent_id"], wanted)).get("agentAlias") or {}
    alias = dict(current, **{k: v for k, v in updated.items() if v is not None})
    return dict(changed=True, state_before=before, state_after=alias.get("aliasInvocationState") or wanted, alias=summary(alias))


def main():
    module = AnsibleAWSModule(
        argument_spec=dict(
            agent_id=dict(type="str", required=True),
            alias_id=dict(type="str", required=True),
            invocation_state=dict(type="str", required=True, choices=["ACCEPT_INVOCATIONS", "REJECT_INVOCATIONS"]),
            test_alias_id=dict(type="str", default="TSTALIASID"),
        ),
        supports_check_mode=True,
    )
    client = module.client("bedrock-agent", retry_decorator=AWSRetry.jittered_backoff())
    try:
        result = run(client, module.params, module.check_mode)
    except ValueError as e:
        module.fail_json(msg=str(e))
    except (botocore.exceptions.ClientError, botocore.exceptions.BotoCoreError) as e:
        module.fail_json_aws(e, msg="Failed to change alias %s" % module.params["alias_id"])
    module.exit_json(**result)


if __name__ == "__main__":
    main()
