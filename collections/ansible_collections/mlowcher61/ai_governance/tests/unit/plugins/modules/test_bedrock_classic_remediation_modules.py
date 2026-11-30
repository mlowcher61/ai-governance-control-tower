"""Unit tests for the Bedrock Agents Classic remediation modules (task T2.06): bedrock_agent_action_group_state,
bedrock_agent_alias_state and bedrock_agent_tags. botocore Stubber validates every request against the AWS API model;
no AWS calls are made. Both directions are tested: the remediation and its rollback."""

import boto3
import pytest
from botocore.exceptions import ClientError
from botocore.stub import Stubber

from ansible_collections.mlowcher61.ai_governance.plugins.modules import bedrock_agent_action_group_state as ag_mod
from ansible_collections.mlowcher61.ai_governance.plugins.modules import bedrock_agent_alias_state as alias_mod
from ansible_collections.mlowcher61.ai_governance.plugins.modules import bedrock_agent_tags as tags_mod

AGENT = "CLM7TRG2QA"
AGENT_ARN = f"arn:aws:bedrock:us-west-1:111122223333:agent/{AGENT}"
TS = "2026-11-12T09:30:00Z"


@pytest.fixture
def bedrock():
    client = boto3.client("bedrock-agent", region_name="us-west-1", aws_access_key_id="x", aws_secret_access_key="x")
    with Stubber(client) as stub:
        yield client, stub


def _code_interpreter(state):
    """A built-in signature action group: no executor and no schema (amazon.ai.bedrock_agent_action_group cannot update it).
    AWS returns the signature as parentActionSignature and takes it back as parentActionGroupSignature."""
    return {"agentId": AGENT, "agentVersion": "DRAFT", "actionGroupId": "AGCODEINT2", "actionGroupName": "code-interpreter",
            "parentActionSignature": "AMAZON.CodeInterpreter", "actionGroupState": state, "createdAt": TS, "updatedAt": TS}


def _lambda_group(state):
    return {"agentId": AGENT, "agentVersion": "DRAFT", "actionGroupId": "AGLOOKUP01", "actionGroupName": "claim-lookup",
            "description": "Look up a claim", "actionGroupState": state, "createdAt": TS, "updatedAt": TS,
            "actionGroupExecutor": {"lambda": "arn:aws:lambda:us-west-1:111122223333:function:claim-lookup"},
            "functionSchema": {"functions": [{"name": "get_claim", "parameters": {"claim_id": {"type": "string", "required": True}}}]}}


def _ag_params(groups=("AGCODEINT2",), **kw):
    return dict(dict(agent_id=AGENT, agent_version="DRAFT", state="DISABLED", prepare=True, wait_timeout=60,
                     action_group_ids=list(groups)), **kw)


def _get_group(stub, group):
    stub.add_response("get_agent_action_group", {"agentActionGroup": group},
                      {"agentId": AGENT, "agentVersion": "DRAFT", "actionGroupId": group["actionGroupId"]})


def _prepare(stub, statuses=("PREPARING", "PREPARED")):
    stub.add_response("prepare_agent", {"agentId": AGENT, "agentStatus": "PREPARING", "agentVersion": "DRAFT", "preparedAt": TS},
                      {"agentId": AGENT})
    for status in statuses:
        stub.add_response("get_agent", {"agent": {"agentId": AGENT, "agentName": "claims_triage_classic", "agentArn": AGENT_ARN,
                                                  "agentVersion": "DRAFT", "agentStatus": status, "idleSessionTTLInSeconds": 900,
                                                  "agentResourceRoleArn": "arn:aws:iam::111122223333:role/r", "createdAt": TS,
                                                  "updatedAt": TS}}, {"agentId": AGENT})


def _run(client, params, check_mode=False):
    return ag_mod.run(client, params, check_mode, sleep=lambda _s: None)


# ---- bedrock_agent_action_group_state -----------------------------------------------------------------------------

def test_disable_builtin_signature_group_keeps_its_signature_prepares_and_waits(bedrock):
    client, stub = bedrock
    _get_group(stub, _code_interpreter("ENABLED"))
    stub.add_response("update_agent_action_group", {"agentActionGroup": _code_interpreter("DISABLED")},
                      {"agentId": AGENT, "agentVersion": "DRAFT", "actionGroupId": "AGCODEINT2", "actionGroupName": "code-interpreter",
                       "parentActionGroupSignature": "AMAZON.CodeInterpreter", "actionGroupState": "DISABLED"})
    _prepare(stub)
    out = _run(client, _ag_params())
    stub.assert_no_pending_responses()
    assert out["changed"] and out["prepared"] and out["agent_status"] == "PREPARED"
    (entry,) = out["action_groups"]
    assert (entry["state_before"], entry["state_after"], entry["parent_signature"]) == ("ENABLED", "DISABLED", "AMAZON.CodeInterpreter")


def test_several_groups_are_read_first_then_changed_then_prepared_once(bedrock):
    client, stub = bedrock
    bash = dict(_code_interpreter("ENABLED"), actionGroupId="AGBASH0001", actionGroupName="bash", parentActionSignature="ANTHROPIC.Bash")
    _get_group(stub, _code_interpreter("ENABLED"))
    _get_group(stub, bash)
    stub.add_response("update_agent_action_group", {"agentActionGroup": _code_interpreter("DISABLED")})
    stub.add_response("update_agent_action_group", {"agentActionGroup": dict(bash, actionGroupState="DISABLED")})
    _prepare(stub, ("PREPARED",))
    out = _run(client, _ag_params(groups=("AGCODEINT2", "AGBASH0001")))
    stub.assert_no_pending_responses()
    assert [e["state_after"] for e in out["action_groups"]] == ["DISABLED", "DISABLED"]


def test_rollback_reenables_a_lambda_group_with_its_executor_and_schema(bedrock):
    client, stub = bedrock
    before = _lambda_group("DISABLED")
    _get_group(stub, before)
    expected = {k: before[k] for k in ("agentId", "agentVersion", "actionGroupId", "actionGroupName", "description",
                                       "actionGroupExecutor", "functionSchema")}
    stub.add_response("update_agent_action_group", {"agentActionGroup": _lambda_group("ENABLED")},
                      dict(expected, actionGroupState="ENABLED"))
    _prepare(stub)
    out = _run(client, _ag_params(groups=("AGLOOKUP01",), state="ENABLED"))
    stub.assert_no_pending_responses()
    (entry,) = out["action_groups"]
    assert (entry["state_before"], entry["state_after"], out["changed"]) == ("DISABLED", "ENABLED", True)


def test_action_group_already_in_state_is_not_changed(bedrock):
    client, stub = bedrock
    _get_group(stub, _code_interpreter("DISABLED"))
    out = _run(client, _ag_params())
    stub.assert_no_pending_responses()  # no update, no prepare
    assert not out["changed"] and not out["prepared"] and out["action_groups"][0]["state_after"] == "DISABLED"


def test_action_group_check_mode_reads_only(bedrock):
    client, stub = bedrock
    _get_group(stub, _code_interpreter("ENABLED"))
    out = _run(client, _ag_params(), check_mode=True)
    stub.assert_no_pending_responses()
    assert out["changed"] and out["action_groups"][0]["state_after"] == "ENABLED" and not out["prepared"]


def test_missing_group_fails_before_any_change(bedrock):
    client, stub = bedrock
    _get_group(stub, _code_interpreter("ENABLED"))
    stub.add_client_error("get_agent_action_group", "ResourceNotFoundException", "no such action group")
    with pytest.raises(ClientError):
        _run(client, _ag_params(groups=("AGCODEINT2", "AGGONE0001")))
    stub.assert_no_pending_responses()  # nothing was updated


def test_partial_failure_reports_what_changed(bedrock):
    client, stub = bedrock
    bash = dict(_code_interpreter("ENABLED"), actionGroupId="AGBASH0001", actionGroupName="bash", parentActionSignature="ANTHROPIC.Bash")
    _get_group(stub, _code_interpreter("ENABLED"))
    _get_group(stub, bash)
    stub.add_response("update_agent_action_group", {"agentActionGroup": _code_interpreter("DISABLED")})
    stub.add_client_error("update_agent_action_group", "ConflictException", "agent is busy")
    results = []
    with pytest.raises(ClientError):
        ag_mod.run(client, _ag_params(groups=("AGCODEINT2", "AGBASH0001")), False, results)
    assert [r["changed"] for r in results] == [True]


def test_wait_stops_at_the_timeout():
    class Client:
        def get_agent(self, **_kw):
            return {"agent": {"agentStatus": "PREPARING"}}

    ticks = iter(range(0, 1000, 30))
    assert ag_mod.wait_prepared(Client(), AGENT, 60, sleep=lambda _s: None, clock=lambda: next(ticks)) == "PREPARING"


def test_update_request_copies_only_the_current_definition():
    req = ag_mod.update_request(dict(_lambda_group("ENABLED"), apiSchema={}, parentActionSignature=""), AGENT, "DRAFT", "DISABLED")
    assert req["actionGroupState"] == "DISABLED"
    assert "apiSchema" not in req and "parentActionGroupSignature" not in req  # empty values are not sent
    assert "createdAt" not in req and "updatedAt" not in req


# ---- bedrock_agent_alias_state ------------------------------------------------------------------------------------

def _alias(state, alias_id="LIVE000001", name="live"):
    return {"agentId": AGENT, "agentAliasId": alias_id, "agentAliasName": name, "description": "Production alias",
            "agentAliasArn": f"arn:aws:bedrock:us-west-1:111122223333:agent-alias/{AGENT}/{alias_id}",
            "routingConfiguration": [{"agentVersion": "3"}], "createdAt": TS, "updatedAt": TS,
            "agentAliasStatus": "PREPARED", "aliasInvocationState": state}


def _get_alias(stub, alias):
    stub.add_response("get_agent_alias", {"agentAlias": alias}, {"agentId": AGENT, "agentAliasId": alias["agentAliasId"]})


def _alias_params(**kw):
    return dict(dict(agent_id=AGENT, alias_id="LIVE000001", invocation_state="REJECT_INVOCATIONS", test_alias_id="TSTALIASID"),
                **kw)


def test_pause_alias_keeps_name_routing_and_description(bedrock):
    client, stub = bedrock
    _get_alias(stub, _alias("ACCEPT_INVOCATIONS"))
    stub.add_response("update_agent_alias", {"agentAlias": _alias("REJECT_INVOCATIONS")},
                      {"agentId": AGENT, "agentAliasId": "LIVE000001", "agentAliasName": "live", "description": "Production alias",
                       "routingConfiguration": [{"agentVersion": "3"}], "aliasInvocationState": "REJECT_INVOCATIONS"})
    out = alias_mod.run(client, _alias_params(), False)
    stub.assert_no_pending_responses()
    assert (out["state_before"], out["state_after"], out["changed"]) == ("ACCEPT_INVOCATIONS", "REJECT_INVOCATIONS", True)
    assert out["alias"]["versions"] == ["3"]


def test_rollback_resumes_a_paused_alias(bedrock):
    client, stub = bedrock
    _get_alias(stub, _alias("REJECT_INVOCATIONS"))
    stub.add_response("update_agent_alias", {"agentAlias": _alias("ACCEPT_INVOCATIONS")})
    out = alias_mod.run(client, _alias_params(invocation_state="ACCEPT_INVOCATIONS"), False)
    stub.assert_no_pending_responses()
    assert (out["state_before"], out["state_after"]) == ("REJECT_INVOCATIONS", "ACCEPT_INVOCATIONS")


def test_alias_already_paused_and_check_mode_read_only(bedrock):
    client, stub = bedrock
    _get_alias(stub, _alias("REJECT_INVOCATIONS"))
    assert not alias_mod.run(client, _alias_params(), False)["changed"]
    _get_alias(stub, _alias("ACCEPT_INVOCATIONS"))
    out = alias_mod.run(client, _alias_params(), True)
    stub.assert_no_pending_responses()
    assert out["changed"] and out["state_after"] == "ACCEPT_INVOCATIONS"


def test_alias_without_invocation_state_counts_as_accepting(bedrock):
    client, stub = bedrock
    alias = _alias("ACCEPT_INVOCATIONS")
    del alias["aliasInvocationState"]
    _get_alias(stub, alias)
    assert alias_mod.run(client, _alias_params(), True)["state_before"] == "ACCEPT_INVOCATIONS"


def test_the_test_alias_is_never_paused():
    class Client:
        def get_agent_alias(self, **_kw):
            raise AssertionError("must not be read")

    with pytest.raises(ValueError, match="test alias"):
        alias_mod.run(Client(), _alias_params(alias_id="TSTALIASID"), False)


# ---- bedrock_agent_tags -------------------------------------------------------------------------------------------

def _list_tags(stub, tags):
    stub.add_response("list_tags_for_resource", {"tags": tags}, {"resourceArn": AGENT_ARN})


def test_governance_tags_are_added_without_purging(bedrock):
    client, stub = bedrock
    _list_tags(stub, {"Owner": "claims-ml@example.com", "aws:cloudformation:stack-name": "x"})
    stub.add_response("tag_resource", {}, {"resourceArn": AGENT_ARN, "tags": {"aigov:status": "noncompliant", "aigov:policy": "AIGOV-TAG-001"}})
    out = tags_mod.run(client, AGENT_ARN, {"aigov:status": "noncompliant", "aigov:policy": "AIGOV-TAG-001", "Owner": "claims-ml@example.com"},
                       False, False)
    stub.assert_no_pending_responses()
    assert out["changed"] and out["removed"] == [] and set(out["added"]) == {"aigov:status", "aigov:policy"}


def test_tag_rollback_restores_values_and_removes_added_keys(bedrock):
    client, stub = bedrock
    _list_tags(stub, {"Owner": "claims-ml@example.com", "Environment": "production", "aigov:status": "noncompliant",
                      "aws:cloudformation:stack-name": "x"})
    stub.add_response("untag_resource", {}, {"resourceArn": AGENT_ARN, "tagKeys": ["aigov:status"]})
    stub.add_response("tag_resource", {}, {"resourceArn": AGENT_ARN, "tags": {"Environment": "prod"}})
    out = tags_mod.run(client, AGENT_ARN, {"Owner": "claims-ml@example.com", "Environment": "prod"}, True, False)
    stub.assert_no_pending_responses()  # the aws: system tag is never removed
    assert out["removed"] == ["aigov:status"] and out["added"] == {"Environment": "prod"}


def test_tags_read_only(bedrock):
    client, stub = bedrock
    _list_tags(stub, {"Owner": "o"})
    out = tags_mod.run(client, AGENT_ARN, {}, False, True)
    stub.assert_no_pending_responses()
    assert out == {"changed": False, "added": {}, "removed": [], "tags_before": {"Owner": "o"}}
