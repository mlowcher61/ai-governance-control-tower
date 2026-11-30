"""Bedrock Agents Classic remediation (task T2.06): target selection, applicable actions, candidate actions and the
rollback plan, on the recorded Classic agent policies/fixtures/discovery/claims_triage_classic.json (the demo account has
no Classic agents, docs/plan/13 Q-01)."""

import copy
import json
import pathlib

from ansible_collections.mlowcher61.ai_governance.plugins.filter.remediation import (
    reassessment_outcome,
    remediation_applicable_actions,
    remediation_classic_state,
    remediation_classic_targets,
    remediation_governance_tags,
    remediation_rollback_plan,
)

REPO = pathlib.Path(__file__).resolve().parents[8]
FIX = REPO / "policies" / "fixtures"
CLASSIC = "aws.bedrock_agents_classic"
HIGH_RISK = json.loads((REPO / "policies" / "data" / "governance" / "config" / "data.json").read_text())["high_risk_tool_signatures"]
ADMIN_ARNS = ["arn:aws:iam::aws:policy/AdministratorAccess"]


def _record():
    return json.loads((FIX / "discovery" / "claims_triage_classic.json").read_text())


def test_targets_are_what_the_tools_policy_fails_on():
    t = remediation_classic_targets(_record(), HIGH_RISK, [])
    assert [g["id"] for g in t["disable"]] == ["AGCODEINT2"]
    assert t["disable"][0]["parent_signature"] == "AMAZON.CodeInterpreter"
    assert {g["id"] for g in t["action_groups"]} >= {"AGCODEINT2", "AGLOOKUP01"}  # every group is pre-state
    assert [a["id"] for a in t["pause"]] == ["LIVE000001"] and t["agent_tags"]["Owner"] == "claims-ml@example.com"


def test_approved_or_disabled_tools_are_not_targets():
    assert remediation_classic_targets(_record(), HIGH_RISK, ["AMAZON.CodeInterpreter"])["disable"] == []
    rec = _record()
    for tool in rec["tools"]:
        if tool.get("parent_signature") == "AMAZON.CodeInterpreter":
            tool["state"] = "disabled"
    assert remediation_classic_targets(rec, HIGH_RISK, [])["disable"] == []


def test_paused_and_test_aliases_are_not_targets():
    rec = _record()
    rec["attributes"]["aliases"] = [
        {"id": "LIVE000001", "name": "live", "invocation_state": "REJECT_INVOCATIONS", "versions": ["3"]},
        {"id": "TSTALIASID", "name": "AgentTestAlias", "invocation_state": "ACCEPT_INVOCATIONS", "versions": ["DRAFT"]},
        {"id": "BETA000001", "name": "beta", "invocation_state": None, "versions": ["2"]},
    ]
    assert [a["id"] for a in remediation_classic_targets(rec, HIGH_RISK, [])["pause"]] == ["BETA000001"]


def test_applicable_actions_follow_the_targets():
    record = _record()
    identity = record["identity"]
    targets = remediation_classic_targets(record, HIGH_RISK, [])
    acts = remediation_applicable_actions(identity, ADMIN_ARNS, CLASSIC, targets)
    assert acts[-3:] == ["bedrock_apply_governance_tags", "bedrock_pause_agent_alias", "bedrock_disable_action_group"]
    assert "agentcore_apply_governance_tags" not in acts
    none = dict(targets, disable=[], pause=[])
    acts = remediation_applicable_actions(identity, ADMIN_ARNS, CLASSIC, none)
    assert "bedrock_disable_action_group" not in acts and "bedrock_pause_agent_alias" not in acts
    # Execute re-authorizes without targets (the modules act on the planned IDs only): all three stay applicable
    assert remediation_applicable_actions(identity, ADMIN_ARNS, CLASSIC)[-2:] == ["bedrock_pause_agent_alias", "bedrock_disable_action_group"]


def test_candidate_actions_drop_the_other_platform():
    result = json.loads((FIX / "expected" / "claims_triage_classic.json").read_text())
    tool = reassessment_outcome(result, "AIGOV-TOOL-001", CLASSIC)
    assert tool["assessment"] == "noncompliant" and tool["candidate_actions"] == ["bedrock_disable_action_group"]
    for r in result["results"]:
        if r["policy_id"] == "AIGOV-TAG-001":
            r["decision"] = "fail"
            r["remediation"] = {"summary": "tag it", "action_types": ["agentcore_apply_governance_tags", "bedrock_apply_governance_tags"]}
    assert reassessment_outcome(result, "AIGOV-TAG-001", CLASSIC)["candidate_actions"] == ["bedrock_apply_governance_tags"]


def test_governance_tags_never_invent_an_owner():
    assert remediation_governance_tags({"finding_id": "f1", "policy_id": "AIGOV-TAG-001", "registration": None}) == {
        "aigov:status": "noncompliant", "aigov:finding": "f1", "aigov:policy": "AIGOV-TAG-001"}


def _pre():
    t = remediation_classic_targets(_record(), HIGH_RISK, [])
    return {"identity": _record()["identity"], "agent_tags": t["agent_tags"], "action_groups": t["action_groups"], "aliases": t["aliases"]}


def test_rollback_reenables_the_disabled_action_group():
    plan = remediation_rollback_plan("bedrock_disable_action_group", _pre(), {}, {}, "", "",
                                     current_classic={"action_groups": [{"id": "AGCODEINT2", "state": "DISABLED"}]})
    assert plan["mode"] == "automated"
    assert plan["action_groups"] == [{"id": "AGCODEINT2", "name": "code-interpreter", "current": "DISABLED", "state": "ENABLED"}]
    assert plan["summary"] == ["set action group code-interpreter back to ENABLED"]
    done = remediation_rollback_plan("bedrock_disable_action_group", _pre(), {}, {}, "", "",
                                     current_classic={"action_groups": [{"id": "AGCODEINT2", "state": "ENABLED"}]})
    assert done["mode"] == "nothing"


def test_rollback_resumes_the_paused_alias():
    plan = remediation_rollback_plan("bedrock_pause_agent_alias", _pre(), {}, {}, "", "",
                                     current_classic={"aliases": [{"id": "LIVE000001", "invocation_state": "REJECT_INVOCATIONS"}]})
    assert plan["mode"] == "automated" and plan["aliases"][0]["invocation_state"] == "ACCEPT_INVOCATIONS"


def test_rollback_without_the_current_state_is_manual():
    plan = remediation_rollback_plan("bedrock_pause_agent_alias", _pre(), {}, {}, "", "")
    assert plan["mode"] == "manual" and "was not read" in plan["manual_steps"][0]


def test_rollback_of_classic_governance_tags():
    pre = _pre()
    cur = dict(copy.deepcopy(pre["agent_tags"]), **{"aigov:status": "noncompliant", "later": "kept"})
    plan = remediation_rollback_plan("bedrock_apply_governance_tags", pre, {}, cur, "", "", tags_added={"aigov:status": "noncompliant"})
    assert plan["mode"] == "automated" and plan["tags"] == dict(pre["agent_tags"], later="kept")
    assert plan["summary"] == ["restore the agent tags ['aigov:status']"]


def test_classic_state_from_the_check_mode_reads():
    groups = {"changed": True, "action_groups": [{"action_group_id": "AGCODEINT2", "state_before": "DISABLED", "state_after": "DISABLED"}]}
    aliases = {"changed": True, "results": [{"item": {"id": "LIVE000001"}, "alias": {"alias_id": "LIVE000001"},
                                             "state_before": "REJECT_INVOCATIONS"}]}
    assert remediation_classic_state(groups, aliases) == {
        "action_groups": [{"id": "AGCODEINT2", "state": "DISABLED"}],
        "aliases": [{"id": "LIVE000001", "invocation_state": "REJECT_INVOCATIONS"}]}
    assert remediation_classic_state({"skipped": True}, {"skipped": True, "results": []}) == {"action_groups": None, "aliases": None}
