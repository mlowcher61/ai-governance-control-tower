# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
name: policy_input_refresh
short_description: Rebuild a policy input with freshly collected cloud state
version_added: "0.1.0"
description:
  - Takes the stored policy input of an agent (from C(api.evaluation_inputs)) and replaces everything that comes from the
    cloud (agent attributes, tags, identity and permissions, simulation, tools, data sources, evidence) with a freshly
    collected discovery record. Registration and IDs stay as stored.
  - Used by the Reassess Agent and Verify Remediation jobs, so that a decision is based on what AWS shows now, not on the
    last discovery run.
positional: _input
options:
  _input:
    description: The stored policy input (C(schemas/policy-input.v1.json) without the evaluation block).
    type: dict
    required: true
  record:
    description: A freshly collected discovery record (C(schemas/discovery-record.v1.json)).
    type: dict
    required: true
author:
  - AI Governance Control Tower contributors (@mlowcher61)
"""

EXAMPLES = r"""
- name: Rebuild the input with live state
  ansible.builtin.set_fact:
    fresh_input: "{{ stored_input | mlowcher61.ai_governance.policy_input_refresh(record=fresh_record) }}"
"""

RETURN = r"""
_value:
  description: The refreshed policy input.
  type: dict
"""

import copy  # noqa: E402 - Ansible plugins keep DOCUMENTATION first


def policy_input_refresh(stored, record):
    out = copy.deepcopy(stored)
    agent = out.setdefault("agent", {})
    attributes = record.get("attributes") or {}
    agent.update(
        status=record.get("status"),
        environment=record.get("environment"),
        tags=record.get("tags") or {},
        attributes=attributes,
        guardrail=attributes.get("guardrail"),
        foundation_model=(record.get("foundation_model") or {}).get("model_id"),
        source_created_at=record.get("source_created_at"),
        source_updated_at=record.get("source_updated_at"),
    )
    identity = record.get("identity")
    if identity is None:
        out["identity"] = None
    else:
        out["identity"] = dict(
            principal_ref=identity.get("principal_ref"),
            permissions_boundary_ref=identity.get("permissions_boundary_ref"),
            policies=[dict(type=p["type"], ref=p["ref"], name=p.get("name"), statements=p.get("statements") or [])
                      for p in sorted(identity.get("policies") or [], key=lambda p: (p["type"], p["ref"]))],
            simulation=identity.get("simulation") or {},
        )
    out["tools"] = [dict(type=t["type"], external_id=t["external_id"], name=t.get("name"), state=t.get("state"),
                         executor_ref=t.get("executor_ref"), parent_signature=t.get("parent_signature"))
                    for t in record.get("tools") or []]
    out["data_sources"] = [dict(type=d["type"], external_id=d["external_id"], name=d.get("name"), storage_ref=d.get("storage_ref"),
                                classification=d.get("classification"), classification_source=d.get("classification_source"))
                           for d in record.get("data_sources") or []]
    evidence = dict(record.get("evidence_status") or {})
    evidence["registration"] = (stored.get("evidence") or {}).get("registration", "collected")
    out["evidence"] = evidence
    return out


def reassessment_outcome(result, policy_id, platform=None):
    """compliant / noncompliant / missing_evidence / error for one policy of an evaluation result, with the policy's
    candidate remediation actions (catalog actions for other platforms removed) and its remediation summary."""
    if not isinstance(result, dict) or result.get("overall_status") == "error" or result.get("input_errors"):
        return dict(assessment="error", decision=None, severity=None)
    for r in result.get("results") or []:
        if r.get("policy_id") == policy_id:
            decision = r.get("decision")
            assessment = {"pass": "compliant", "not_applicable": "compliant", "fail": "noncompliant",
                          "unknown": "missing_evidence"}.get(decision, "error")
            rem = r.get("remediation") or {}
            other = {"aws.bedrock_agentcore_runtime": "bedrock_", "aws.bedrock_agents_classic": "agentcore_"}.get(platform or "")
            actions = [a for a in rem.get("action_types") or [] if not (other and a.startswith(other))]
            return dict(assessment=assessment, decision=decision, severity=r.get("severity"),
                        candidate_actions=actions, remediation_summary=rem.get("summary") or "")
    return dict(assessment="error", decision=None, severity=None)


ADMIN_ACTIONS = ("*", "*:*", "iam:*")
AGENT_SERVICES = ("bedrock-agentcore.amazonaws.com", "bedrock.amazonaws.com")


def _statement_is_admin(st):
    if st.get("effect") != "Allow" or "*" not in (st.get("resources") or []):
        return False
    return any(a in ADMIN_ACTIONS for a in st.get("actions") or []) or bool(st.get("not_actions"))


def remediation_applicable_actions(identity, admin_policy_arns, platform, classic_targets=None):
    """Catalog actions that fit the real pre-state (which admin grant exists, which platform). For Bedrock Agents Classic,
    classic_targets (filter remediation_classic_targets) limits the alias pause to agents with an alias to pause and the
    action group disable to agents with an enabled, unapproved high-risk action group; without it both are listed."""
    identity = identity or {}
    policies = identity.get("policies") or []
    out = []
    if any(p.get("type") in ("aws_managed", "customer_managed") and p.get("ref") in (admin_policy_arns or []) for p in policies):
        out.append("iam_replace_managed_policy")
    if any(p.get("type") == "inline" and any(_statement_is_admin(s) for s in p.get("statements") or []) for p in policies):
        out.append("iam_remove_inline_policy")
    if identity.get("principal_ref"):
        out += ["iam_apply_permissions_boundary", "iam_tag_role"]
    if platform == "aws.bedrock_agentcore_runtime":
        out.append("agentcore_apply_governance_tags")
    if platform == "aws.bedrock_agents_classic":
        out.append("bedrock_apply_governance_tags")
        if classic_targets is None or classic_targets.get("pause"):
            out.append("bedrock_pause_agent_alias")
        if classic_targets is None or classic_targets.get("disable"):
            out.append("bedrock_disable_action_group")
    return out


TEST_ALIAS_ID = "TSTALIASID"


def remediation_classic_targets(record, high_risk_signatures=None, approved_tools=None):
    """Pre-state and targets of the Bedrock Agents Classic actions (task T2.06), from a freshly collected discovery record.

    agent_tags, action_groups (id, name, state, parent_signature) and aliases (id, name, invocation_state, versions) are the
    pre-state. disable: the action groups AIGOV-TOOL-001 fails on (a high-risk built-in signature, not DISABLED, not in the
    registration's approved_tools). pause: the aliases that accept invocations; the test alias (TSTALIASID, routed to DRAFT)
    cannot be updated and is never a target."""
    record = record or {}
    high, approved = set(high_risk_signatures or []), set(approved_tools or [])
    groups = [dict(id=t.get("external_id"), name=t.get("name"), state=str(t.get("state") or "ENABLED").upper(),
                   parent_signature=t.get("parent_signature"))
              for t in record.get("tools") or [] if t.get("type") == "action_group"]
    aliases = [dict(id=a.get("id"), name=a.get("name"), invocation_state=a.get("invocation_state") or "ACCEPT_INVOCATIONS",
                    versions=list(a.get("versions") or []))
               for a in (record.get("attributes") or {}).get("aliases") or []]
    disable = [g for g in groups if g["parent_signature"] in high and g["state"] != "DISABLED" and g["parent_signature"] not in approved]
    pause = [a for a in aliases if a["invocation_state"] != "REJECT_INVOCATIONS" and a["id"] != TEST_ALIAS_ID]
    return dict(agent_tags=dict(record.get("tags") or {}), action_groups=groups, aliases=aliases, disable=disable, pause=pause)


def _principals(statement):
    principal = statement.get("Principal")
    if principal == "*":
        return [("AWS", "*")]
    out = []
    for kind, value in (principal or {}).items():
        for v in value if isinstance(value, list) else [value]:
            out.append((kind, v))
    return out


def remediation_blast_radius(agents_sharing_role, identity, identity_evidence="collected"):
    """shared_role yes / no / unknown, with the reason. Unknown forces approval (docs/plan/04 section 7.2)."""
    if identity_evidence != "collected" or not (identity or {}).get("principal_ref") or agents_sharing_role is None:
        return dict(shared_role="unknown", detail="the execution role could not be read completely")
    if int(agents_sharing_role) > 0:
        return dict(shared_role="yes", detail="the role is also used by %d other agent(s) in the inventory" % int(agents_sharing_role))
    trust = (identity or {}).get("trust_policy") or {}
    statements = trust.get("Statement") or []
    if isinstance(statements, dict):
        statements = [statements]
    others = sorted(set("%s:%s" % (k, v) for st in statements if st.get("Effect", "Allow") == "Allow" and
                        "sts:AssumeRole" in (st.get("Action") if isinstance(st.get("Action"), list) else [st.get("Action")])
                        for k, v in _principals(st) if not (k == "Service" and v in AGENT_SERVICES)))
    if others:
        return dict(shared_role="yes", detail="other principals may assume the role: " + ", ".join(others))
    if not statements:
        return dict(shared_role="unknown", detail="the trust policy could not be read")
    return dict(shared_role="no", detail="role used by this agent only; only the agent service may assume it")


def remediation_ai_check(recommendation, recommendation_errors, decision):
    """ai_agrees yes / no / invalid, and whether the AI's recommended action is one OPA allows."""
    if not isinstance(recommendation, dict) or not recommendation:
        return dict(ai_agrees="invalid", accepted=False, detail="no AI recommendation was returned")
    if recommendation_errors:
        return dict(ai_agrees="invalid", accepted=False, detail="the AI recommendation does not match its contract")
    accepted = recommendation.get("recommended_action") in (decision.get("allowed_actions") or [])
    agrees = recommendation.get("agrees_with_selected_action") == "yes" and \
        recommendation.get("recommended_action") == decision.get("selected_action")
    detail = "agrees with %s" % decision.get("selected_action") if agrees else \
        "recommends %s instead of %s" % (recommendation.get("recommended_action"), decision.get("selected_action"))
    return dict(ai_agrees="yes" if agrees else "no", accepted=accepted, detail=detail)


def remediation_governance_tags(context):
    """Tags for agentcore_apply_governance_tags and bedrock_apply_governance_tags: registry values when registered, else
    quarantine tags.
    Owner values are never invented (docs/plan/04 section 6.1)."""
    reg = context.get("registration") or None
    if reg:
        tags = {"Owner": reg.get("owner_email") or reg.get("owner_id"), "Environment": reg.get("environment"),
                "DataClassification": reg.get("data_classification"), "aigov:registration": reg.get("registration_id")}
        return dict((k, str(v)) for k, v in tags.items() if v)
    return {"aigov:status": "noncompliant", "aigov:finding": str(context.get("finding_id")), "aigov:policy": str(context.get("policy_id"))}


TAG_ACTIONS = ("agentcore_apply_governance_tags", "bedrock_apply_governance_tags")


def remediation_is_containment(action_type, context=None):
    """True when the action contains the risk but cannot make the finding's policy pass: quarantine tags (governance tags
    on an UNREGISTERED agent - the registry values that would fix TAG-001 do not exist) and pausing a Bedrock agent alias.
    Verify then reports contained instead of verification_failed (V025)."""
    if action_type == "bedrock_pause_agent_alias":
        return True
    return action_type in TAG_ACTIONS and not (context or {}).get("registration")


def remediation_containment_check(planned_change, record):
    """in_effect / not_in_effect / not_applicable: whether a containment change is visible on a fresh re-collection
    (the planned tags with their values; the planned aliases paused)."""
    planned_change = planned_change or {}
    if not planned_change.get("containment"):
        return "not_applicable"
    record = record or {}
    tags = record.get("tags") or {}
    # the full set of quarantine tags (tags_add lists only those the dry run found missing)
    wanted = planned_change.get("containment_tags") or planned_change.get("tags_add") or {}
    tags_ok = all(tags.get(k) == v for k, v in wanted.items())
    aliases = dict((a.get("id"), a.get("invocation_state")) for a in (record.get("attributes") or {}).get("aliases") or [])
    paused_ok = all(aliases.get(a.get("id")) == "REJECT_INVOCATIONS" for a in planned_change.get("aliases") or [])
    planned_something = bool(wanted) or bool(planned_change.get("aliases"))
    return "in_effect" if planned_something and tags_ok and paused_ok else "not_in_effect"


MANAGED_TYPES = ("aws_managed", "customer_managed")


def _managed_refs(identity):
    return sorted(p.get("ref") for p in (identity or {}).get("policies") or [] if p.get("type") in MANAGED_TYPES)


def remediation_admin_inline_policies(identity):
    """Names of the inline policies that grant administrator access (what iam_remove_inline_policy deletes)."""
    return sorted(p.get("name") or p.get("ref") for p in (identity or {}).get("policies") or []
                  if p.get("type") == "inline" and any(_statement_is_admin(s) for s in p.get("statements") or []))


def remediation_policy_sets(identity, admin_policy_arns, approved_policy_arn):
    """The two managed-policy sets of iam_replace_managed_policy (docs/plan/04 section 6.1), attach before detach:
    step 1 = current + approved (nothing detached), step 2 = current - administrator policies + approved."""
    current = _managed_refs(identity)
    step1 = sorted(set(current) | {approved_policy_arn})
    step2 = sorted((set(current) - set(admin_policy_arns or [])) | {approved_policy_arn})
    return dict(step1=step1, step2=step2, detach=sorted(set(current) & set(admin_policy_arns or [])),
                attach=[] if approved_policy_arn in current else [approved_policy_arn])


def remediation_state_drift(pre_identity, current_identity):
    """What changed on the execution role since the pre-state was captured: managed policies, permissions boundary,
    inline policy names. Execute refuses to act on a role that drifted, because the approval was for the old state."""
    pre, cur = pre_identity or {}, current_identity or {}
    out = []
    if _managed_refs(pre) != _managed_refs(cur):
        added = sorted(set(_managed_refs(cur)) - set(_managed_refs(pre)))
        removed = sorted(set(_managed_refs(pre)) - set(_managed_refs(cur)))
        out.append("managed policies changed (added %s, removed %s)" % (added or "none", removed or "none"))
    if (pre.get("permissions_boundary_ref") or None) != (cur.get("permissions_boundary_ref") or None):
        out.append("permissions boundary changed (%s -> %s)" % (pre.get("permissions_boundary_ref"), cur.get("permissions_boundary_ref")))
    inline = [sorted(p.get("name") or p.get("ref") for p in i.get("policies") or [] if p.get("type") == "inline") for i in (pre, cur)]
    if inline[0] != inline[1]:
        out.append("inline policies changed (%s -> %s)" % (inline[0], inline[1]))
    return out


def remediation_probe_check(simulation, probe_actions, action_type):
    """Effective-permission proof for verification (docs/plan/04 section 9.1): all_denied when every administrator probe
    is denied, some_allowed when one is still allowed, unknown when a probe is missing. Non-IAM actions do not change
    permissions: not_applicable."""
    if not str(action_type or "").startswith("iam_"):
        return "not_applicable"
    simulation = simulation or {}
    decisions = [simulation.get(a) for a in probe_actions or []]
    if not decisions or any(d is None for d in decisions):
        return "unknown"
    return "some_allowed" if "allowed" in decisions else "all_denied"


def remediation_simulation_checks(probe_actions):
    """The checks argument of iam_policy_simulation_info for the administrator probes."""
    return [dict(action=a) for a in probe_actions or []]


def _inline_names(identity):
    return sorted(p.get("name") or p.get("ref") for p in (identity or {}).get("policies") or [] if p.get("type") == "inline")


def _was_read(result):
    return isinstance(result, dict) and not result.get("skipped") and not result.get("failed")


def remediation_classic_state(action_groups_read=None, aliases_read=None):
    """The current state of the remediated Bedrock Agents Classic resources, from bedrock_agent_action_group_state and a
    loop of bedrock_agent_alias_state run in check mode (how Rollback reads them). A part that was not read (skipped task)
    is None, which makes the rollback plan manual instead of assuming nothing changed."""
    groups = ([dict(id=g.get("action_group_id"), state=g.get("state_before")) for g in action_groups_read.get("action_groups") or []]
              if _was_read(action_groups_read) else None)
    aliases = ([dict(id=(r.get("alias") or {}).get("alias_id") or (r.get("item") or {}).get("id"), invocation_state=r.get("state_before"))
                for r in aliases_read.get("results") or [] if not r.get("skipped")]
               if _was_read(aliases_read) else None)
    return dict(action_groups=groups, aliases=aliases)


def _restore_states(pre_items, current_items, key):
    """Entries whose current state differs from the pre-state: [{id, name, <key>: pre-state value, current}]."""
    pre = dict((i.get("id"), i) for i in pre_items or [])
    return [dict(id=c.get("id"), name=(pre[c.get("id")].get("name") or c.get("name")), current=c.get(key),
                 **{key: pre[c.get("id")].get(key)})
            for c in current_items or [] if c.get("id") in pre and c.get(key) != pre[c.get("id")].get(key)]


def remediation_rollback_plan(action_type, pre_state, current_identity, current_tags, approved_policy_arn,
                              boundary_policy_arn, tags_added=None, current_classic=None):
    """How to restore the pre-state (docs/plan/04 section 9.2, open question Q-11 decision a).

    mode: nothing (already at the pre-state), automated (AIGovRemediationRole may do every step), or manual (a step would
    re-attach a non-approved policy, restore a different boundary or recreate an inline policy, which the remediation
    role is denied by design: a person does it, with the steps listed). Reports the operations to run.
    Bedrock Agents Classic (T2.06): current_tags are the agent tags, and current_classic holds the current state of the
    remediated action groups ([{id, state}]) and aliases ([{id, invocation_state}]); pre_state has agent_tags,
    action_groups and aliases."""
    pre_state = pre_state or {}
    pre = pre_state.get("identity") or {}
    cur = current_identity or {}
    out = dict(mode="nothing", managed_policies=None, boundary=None, tags=None, action_groups=None, aliases=None,
               manual_steps=[], summary=[])
    if action_type in ("iam_replace_managed_policy", "iam_apply_permissions_boundary", "iam_remove_inline_policy"):
        attach = sorted(set(_managed_refs(pre)) - set(_managed_refs(cur)))
        detach = sorted(set(_managed_refs(cur)) - set(_managed_refs(pre)))
        if attach or detach:
            out["managed_policies"] = _managed_refs(pre)
            out["summary"].append("restore managed policies (attach %s, detach %s)" % (attach or "none", detach or "none"))
            out["manual_steps"] += ["attach managed policy %s (the remediation role may attach only the approved policy)" % a
                                    for a in attach if a != approved_policy_arn]
        pre_b, cur_b = pre.get("permissions_boundary_ref") or None, cur.get("permissions_boundary_ref") or None
        if pre_b != cur_b:
            out["boundary"] = pre_b or ""
            out["summary"].append("restore the permissions boundary (%s -> %s)" % (cur_b, pre_b))
            if pre_b and pre_b != boundary_policy_arn:
                out["manual_steps"].append("set permissions boundary %s (the remediation role may set only the approved boundary)" % pre_b)
        missing = sorted(set(_inline_names(pre)) - set(_inline_names(cur)))
        if missing:
            out["summary"].append("recreate inline policies %s from the pre-state documents" % missing)
            out["manual_steps"] += ["recreate inline policy %s from the document saved in the pre-state "
                                    "(the remediation role cannot create policies)" % n for n in missing]
    elif action_type in ("agentcore_apply_governance_tags", "bedrock_apply_governance_tags"):
        where = "runtime" if action_type.startswith("agentcore_") else "agent"
        pre_tags, cur_tags = pre_state.get(where + "_tags") or {}, dict(current_tags or {})
        keys = sorted(tags_added or {}) or sorted(set(cur_tags) - set(pre_tags))
        wanted = dict(cur_tags)
        for k in keys:
            if k in pre_tags:
                wanted[k] = pre_tags[k]
            else:
                wanted.pop(k, None)
        if wanted != cur_tags:
            out["tags"] = wanted
            out["summary"].append("restore the %s tags %s" % (where, keys))
    elif action_type in ("bedrock_disable_action_group", "bedrock_pause_agent_alias"):
        kind, key, label = (("action_groups", "state", "action group") if action_type == "bedrock_disable_action_group"
                            else ("aliases", "invocation_state", "alias"))
        current = (current_classic or {}).get(kind)
        if current is None:
            out["manual_steps"].append("the current state of the %ss was not read; check them in the AWS console" % label)
        else:
            restore = _restore_states(pre_state.get(kind), current, key)
            if restore:
                out[kind] = restore
                out["summary"].append("set %s %s back to %s" % (
                    label, ", ".join(r["name"] or r["id"] for r in restore), "/".join(sorted(set(r[key] for r in restore)))))
    else:
        out["manual_steps"].append("no automated rollback is implemented for %s" % action_type)
    if out["manual_steps"]:
        out["mode"] = "manual"
    elif out["summary"]:
        out["mode"] = "automated"
    return out


class FilterModule:
    def filters(self):
        return {"policy_input_refresh": policy_input_refresh, "reassessment_outcome": reassessment_outcome,
                "remediation_applicable_actions": remediation_applicable_actions,
                "remediation_blast_radius": remediation_blast_radius, "remediation_ai_check": remediation_ai_check,
                "remediation_governance_tags": remediation_governance_tags,
                "remediation_admin_inline_policies": remediation_admin_inline_policies,
                "remediation_policy_sets": remediation_policy_sets, "remediation_state_drift": remediation_state_drift,
                "remediation_probe_check": remediation_probe_check,
                "remediation_simulation_checks": remediation_simulation_checks,
                "remediation_rollback_plan": remediation_rollback_plan,
                "remediation_classic_targets": remediation_classic_targets,
                "remediation_classic_state": remediation_classic_state,
                "remediation_is_containment": remediation_is_containment,
                "remediation_containment_check": remediation_containment_check}
