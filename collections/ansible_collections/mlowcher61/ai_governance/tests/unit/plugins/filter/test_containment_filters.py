"""Containment remediations (V025): which planned changes contain a risk without fixing the policy, and whether the
containment is visible on a fresh re-collection."""

from ansible_collections.mlowcher61.ai_governance.plugins.filter.remediation import (
    remediation_containment_check,
    remediation_is_containment,
)

REGISTERED = {"registration": {"registration_id": "REG-0001", "owner_email": "o@example.com"}}
UNREGISTERED = {"registration": None}


def test_containment_actions():
    assert remediation_is_containment("bedrock_pause_agent_alias", REGISTERED)
    assert remediation_is_containment("agentcore_apply_governance_tags", UNREGISTERED)   # quarantine tags
    assert remediation_is_containment("bedrock_apply_governance_tags", {})
    assert not remediation_is_containment("agentcore_apply_governance_tags", REGISTERED)  # registry tags fix TAG-001
    assert not remediation_is_containment("iam_replace_managed_policy", UNREGISTERED)
    assert not remediation_is_containment("iam_apply_permissions_boundary", UNREGISTERED)  # a boundary can pass IAM-001


def test_quarantine_tags_in_effect():
    planned = {"containment": True, "tags_add": {"aigov:status": "noncompliant", "aigov:policy": "AIGOV-REG-001"}}
    record = {"tags": {"aigov:status": "noncompliant", "aigov:policy": "AIGOV-REG-001", "team": "x"}}
    assert remediation_containment_check(planned, record) == "in_effect"
    record["tags"]["aigov:status"] = "compliant"
    assert remediation_containment_check(planned, record) == "not_in_effect"
    assert remediation_containment_check(planned, {"tags": {}}) == "not_in_effect"


def test_paused_alias_in_effect():
    planned = {"containment": True, "aliases": [{"id": "LIVE000001", "name": "live"}]}
    paused = {"attributes": {"aliases": [{"id": "LIVE000001", "invocation_state": "REJECT_INVOCATIONS"}]}}
    resumed = {"attributes": {"aliases": [{"id": "LIVE000001", "invocation_state": "ACCEPT_INVOCATIONS"}]}}
    assert remediation_containment_check(planned, paused) == "in_effect"
    assert remediation_containment_check(planned, resumed) == "not_in_effect"
    assert remediation_containment_check(planned, {}) == "not_in_effect"


def test_not_a_containment_or_nothing_planned():
    assert remediation_containment_check({"containment": False, "tags_add": {"a": "b"}}, {"tags": {"a": "b"}}) == "not_applicable"
    assert remediation_containment_check(None, {}) == "not_applicable"
    assert remediation_containment_check({"containment": True}, {"tags": {}}) == "not_in_effect"


def test_tags_already_present_still_count():
    # a second containment run: the dry run adds nothing, the full quarantine set is what must be there
    planned = {"containment": True, "tags_add": {}, "containment_tags": {"aigov:status": "noncompliant"}}
    assert remediation_containment_check(planned, {"tags": {"aigov:status": "noncompliant"}}) == "in_effect"
    assert remediation_containment_check(planned, {"tags": {}}) == "not_in_effect"
