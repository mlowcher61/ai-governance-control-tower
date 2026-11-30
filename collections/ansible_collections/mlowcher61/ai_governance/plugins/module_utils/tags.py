# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

"""Tag planning shared by agentcore_runtime_tags and bedrock_agent_tags."""


def tag_value(value):
    """Tag values are strings; a YAML boolean becomes "true"/"false" (IAM conditions compare "true", not "True")."""
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


def system_tag(key):
    """AWS-managed tags (for example aws:cloudformation:stack-name) cannot be changed or removed."""
    return key.lower().startswith("aws:")


def plan(current, wanted, purge):
    """Return (to_add, to_remove) for the current and wanted tag dicts. aws: system tags are never touched."""
    wanted = dict((k, tag_value(v)) for k, v in wanted.items() if not system_tag(k))
    to_add = dict((k, v) for k, v in wanted.items() if current.get(k) != v)
    to_remove = sorted(k for k in current if k not in wanted and not system_tag(k)) if purge else []
    return to_add, to_remove
