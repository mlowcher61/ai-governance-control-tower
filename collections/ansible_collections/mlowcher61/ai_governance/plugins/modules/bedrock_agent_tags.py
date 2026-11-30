#!/usr/bin/python
# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
module: bedrock_agent_tags
short_description: Set the tags of an Amazon Bedrock Agents Classic agent or alias
version_added: "0.1.0"
description:
  - Makes the tags of a Bedrock agent (or agent alias) equal to O(tags) (with O(purge_tags)), or adds them.
  - AWS system tags (keys starting with C(aws:)) are never changed or removed.
  - Used by the remediation action C(bedrock_apply_governance_tags), its rollback (task T2.06), and to read the tags
    (empty O(tags), O(purge_tags=false), check mode). The certified C(amazon.ai) collection does not manage agent tags.
options:
  resource_arn:
    description: ARN of the agent or agent alias.
    type: str
    required: true
  tags:
    description: Tags the resource must have.
    type: dict
    required: true
  purge_tags:
    description: Remove tags that are not in O(tags).
    type: bool
    default: true
extends_documentation_fragment:
  - amazon.aws.common.modules
  - amazon.aws.region.modules
  - amazon.aws.boto3
notes:
  - Supports check mode.
  - "Permissions used: bedrock:ListTagsForResource, bedrock:TagResource, bedrock:UntagResource."
author:
  - AI Governance Control Tower contributors (@mlowcher61)
"""

EXAMPLES = r"""
- name: Apply quarantine tags, keeping the other tags
  mlowcher61.ai_governance.bedrock_agent_tags:
    resource_arn: arn:aws:bedrock:us-west-1:111122223333:agent/CLM7TRG2QA
    tags: {"aigov:status": noncompliant}
    purge_tags: false

- name: Read the tags only
  mlowcher61.ai_governance.bedrock_agent_tags:
    resource_arn: arn:aws:bedrock:us-west-1:111122223333:agent/CLM7TRG2QA
    tags: {}
    purge_tags: false
  check_mode: true
  register: agent_tags
"""

RETURN = r"""
added:
  description: Tags that were (or in check mode would be) added or changed.
  returned: always
  type: dict
removed:
  description: Tag keys that were (or would be) removed.
  returned: always
  type: list
  elements: str
tags_before:
  description: The tags of the resource before the call.
  returned: always
  type: dict
"""

try:
    import botocore
except ImportError:
    pass  # Handled by AnsibleAWSModule

from ansible_collections.amazon.aws.plugins.module_utils.modules import AnsibleAWSModule
from ansible_collections.amazon.aws.plugins.module_utils.retries import AWSRetry
from ansible_collections.mlowcher61.ai_governance.plugins.module_utils.tags import plan


def run(client, arn, wanted, purge, check_mode):
    current = client.list_tags_for_resource(resourceArn=arn).get("tags") or {}
    to_add, to_remove = plan(current, wanted, purge)
    if not check_mode:
        if to_remove:
            client.untag_resource(resourceArn=arn, tagKeys=to_remove)
        if to_add:
            client.tag_resource(resourceArn=arn, tags=to_add)
    return dict(changed=bool(to_add or to_remove), added=to_add, removed=to_remove, tags_before=current)


def main():
    module = AnsibleAWSModule(
        argument_spec=dict(
            resource_arn=dict(type="str", required=True),
            tags=dict(type="dict", required=True),
            purge_tags=dict(type="bool", default=True),
        ),
        supports_check_mode=True,
    )
    client = module.client("bedrock-agent", retry_decorator=AWSRetry.jittered_backoff())
    arn = module.params["resource_arn"]
    try:
        result = run(client, arn, module.params["tags"], module.params["purge_tags"], module.check_mode)
    except (botocore.exceptions.ClientError, botocore.exceptions.BotoCoreError) as e:
        module.fail_json_aws(e, msg="Failed to set the tags of {0}".format(arn))
    module.exit_json(**result)


if __name__ == "__main__":
    main()
