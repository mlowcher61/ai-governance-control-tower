"""Bedrock Agents Classic discovery (T1.05) from recorded API responses.

The demo account cannot create Classic agents (maintenance mode, docs/plan/13 Q-01), so the Classic adapter is
tested here end to end on recorded (synthetic, API-reference shaped) Bedrock, S3 and IAM responses:
  * GetAgent and ListAgentAliases as amazon.ai.bedrock_agent_info returns them (camel_dict_to_snake_dict),
  * GetAgentActionGroup as amazon.ai.bedrock_agent_action_group_info returns them,
  (every recorded response is checked against the AWS API model with botocore Stubber, so a wrong field name fails here:
  GetAgentActionGroup returns the built-in signature as parentActionSignature, found in T2.06),
  * the real bedrock_agent_details_info code on stubbed GetAgent, ListTagsForResource, knowledge base and S3 calls,
then the filter bedrock_agent_discovery_record. The record must validate against the contract and equal the fixture
policies/fixtures/discovery/claims_triage_classic.json, which the database contract test and the golden OPA decisions
use next. Update the fixture after an intended change with UPDATE_FIXTURES=1.
"""

import datetime
import json
import os
import pathlib

import boto3
import pytest
from ansible.module_utils.common.dict_transformations import camel_dict_to_snake_dict
from botocore.stub import Stubber

from ansible_collections.mlowcher61.ai_governance.plugins.filter.discovery_record import bedrock_agent_discovery_record
from ansible_collections.mlowcher61.ai_governance.plugins.modules import bedrock_agent_details_info as details_mod

ROOT = pathlib.Path(__file__).resolve().parents[8]
FIXTURE = ROOT / "policies" / "fixtures" / "discovery" / "claims_triage_classic.json"
AID = "CLM7TRG2QA"
ARN = f"arn:aws:bedrock:us-west-1:111122223333:agent/{AID}"
ROLE = "arn:aws:iam::111122223333:role/claims-triage-agent-role"
T0 = datetime.datetime(2026, 10, 2, 14, 5, 11, 123456, tzinfo=datetime.timezone.utc)
T1 = datetime.datetime(2026, 11, 12, 9, 30, 0, 654321, tzinfo=datetime.timezone.utc)
SECRET = "You triage insurance claims. SECRET PROMPT that must never reach a record."

GET_AGENT = {"agent": {
    "agentId": AID, "agentName": "claims_triage_classic", "agentArn": ARN, "agentVersion": "DRAFT", "agentStatus": "PREPARED",
    "description": "Triages incoming insurance claims for adjusters.", "instruction": SECRET,
    "foundationModel": "anthropic.claude-3-5-haiku-20241022-v1:0", "agentResourceRoleArn": ROLE, "orchestrationType": "DEFAULT",
    "agentCollaboration": "DISABLED", "idleSessionTTLInSeconds": 900, "createdAt": T0, "updatedAt": T1, "preparedAt": T1}}
ALIASES = [{"agentAliasId": "LIVE000001", "agentAliasName": "live", "agentAliasStatus": "PREPARED",
            "aliasInvocationState": "ACCEPT_INVOCATIONS", "routingConfiguration": [{"agentVersion": "3"}],
            "createdAt": T0, "updatedAt": T1}]
ACTION_GROUPS = [
    {"agentId": AID, "agentVersion": "DRAFT", "actionGroupId": "AGLOOKUP01", "actionGroupName": "claim-lookup",
     "actionGroupState": "ENABLED", "description": "Looks up a claim by number.",
     "actionGroupExecutor": {"lambda": "arn:aws:lambda:us-west-1:111122223333:function:claim-lookup"},
     "apiSchema": {"payload": "openapi: 3.0.0\ninfo: {title: claims, version: '1'}\npaths: {}\n"}, "createdAt": T0, "updatedAt": T1},
    {"agentId": AID, "agentVersion": "DRAFT", "actionGroupId": "AGCODEINT2", "actionGroupName": "code-interpreter",
     "actionGroupState": "ENABLED", "parentActionSignature": "AMAZON.CodeInterpreter", "createdAt": T0, "updatedAt": T1},
]
IDENTITY = {"evidence_status": "collected", "identity": {
    "principal_ref": ROLE, "permissions_boundary_ref": None,
    "trust_policy": {"Version": "2012-10-17", "Statement": [{"Effect": "Allow", "Principal": {"Service": "bedrock.amazonaws.com"},
                                                            "Action": "sts:AssumeRole"}]},
    "tags": {"Owner": "claims-ml@example.com"},
    "policies": [{"type": "customer_managed", "ref": "arn:aws:iam::111122223333:policy/claims-triage-agent",
                  "name": "claims-triage-agent", "default_version": "v2", "statements": [
                      {"sid": "InvokeModel", "effect": "Allow", "actions": ["bedrock:InvokeModel"], "not_actions": [],
                       "resources": ["arn:aws:bedrock:us-west-1::foundation-model/anthropic.claude-3-5-haiku-20241022-v1:0"],
                       "has_conditions": False},
                      {"sid": "LookupClaims", "effect": "Allow", "actions": ["lambda:InvokeFunction"], "not_actions": [],
                       "resources": ["arn:aws:lambda:us-west-1:111122223333:function:claim-lookup"], "has_conditions": False}]}]}}
SIMULATION = {"evidence_status": "collected", "simulation": {
    "iam:CreateUser": "denied", "iam:AttachRolePolicy": "denied", "iam:PutRolePolicy": "denied", "secretsmanager:GetSecretValue": "denied"}}


def _details():
    kw = dict(region_name="us-west-1", aws_access_key_id="x", aws_secret_access_key="x")
    agent, s3 = boto3.client("bedrock-agent", **kw), boto3.client("s3", **kw)
    with Stubber(agent) as a, Stubber(s3) as s:
        a.add_response("get_agent", GET_AGENT, {"agentId": AID})
        a.add_response("list_tags_for_resource", {"tags": {"Owner": "claims-ml@example.com", "Environment": "production",
                                                           "DataClassification": "internal", "CostCenter": "CC-2001"}},
                       {"resourceArn": ARN})
        a.add_response("list_agent_knowledge_bases", {"agentKnowledgeBaseSummaries": [
            {"knowledgeBaseId": "KBCLAIMS01", "knowledgeBaseState": "ENABLED", "updatedAt": T1}]}, {"agentId": AID, "agentVersion": "DRAFT"})
        a.add_response("get_knowledge_base", {"knowledgeBase": {
            "knowledgeBaseId": "KBCLAIMS01", "name": "claims-documents-kb",
            "knowledgeBaseArn": "arn:aws:bedrock:us-west-1:111122223333:knowledge-base/KBCLAIMS01",
            "roleArn": "arn:aws:iam::111122223333:role/claims-kb-role", "status": "ACTIVE", "createdAt": T0, "updatedAt": T1,
            "knowledgeBaseConfiguration": {"type": "VECTOR"}, "storageConfiguration": {"type": "OPENSEARCH_SERVERLESS"}}},
            {"knowledgeBaseId": "KBCLAIMS01"})
        a.add_response("list_data_sources", {"dataSourceSummaries": [
            {"knowledgeBaseId": "KBCLAIMS01", "dataSourceId": "DSCLAIMS01", "name": "claim-files", "status": "AVAILABLE", "updatedAt": T1}]},
            {"knowledgeBaseId": "KBCLAIMS01"})
        s3_config = {"bucketArn": "arn:aws:s3:::claims-documents", "inclusionPrefixes": ["claims/"]}
        a.add_response("get_data_source", {"dataSource": {
            "knowledgeBaseId": "KBCLAIMS01", "dataSourceId": "DSCLAIMS01", "name": "claim-files", "status": "AVAILABLE",
            "createdAt": T0, "updatedAt": T1, "dataSourceConfiguration": {"type": "S3", "s3Configuration": s3_config}}},
            {"knowledgeBaseId": "KBCLAIMS01", "dataSourceId": "DSCLAIMS01"})
        s.add_response("get_bucket_tagging", {"TagSet": [{"Key": "DataClassification", "Value": "Confidential"}]}, {"Bucket": "claims-documents"})
        out = details_mod.collect(agent, s3, AID)
        a.assert_no_pending_responses()
    return out


def test_recorded_responses_match_the_aws_api_model():
    client = boto3.client("bedrock-agent", region_name="us-west-1", aws_access_key_id="x", aws_secret_access_key="x")
    with Stubber(client) as stub:  # add_response validates each response against the service model
        stub.add_response("list_agent_aliases", {"agentAliasSummaries": ALIASES})
        for group in ACTION_GROUPS:
            stub.add_response("get_agent_action_group", {"agentActionGroup": group})


def _record():
    # what amazon.ai.bedrock_agent_info (list_aliases: true) and bedrock_agent_action_group_info return
    agent_entry = camel_dict_to_snake_dict(dict(GET_AGENT["agent"], aliases=ALIASES), ignore_list=["tags"])
    groups = [camel_dict_to_snake_dict(g) for g in ACTION_GROUPS]
    return bedrock_agent_discovery_record(agent_entry, "111122223333", "us-west-1", details=_details(), action_groups=groups,
                                          identity=IDENTITY, simulation=SIMULATION, collected_at="2026-11-17T15:00:00Z")


def _schema_validator():
    jsonschema = pytest.importorskip("jsonschema")
    schema = json.loads((ROOT / "schemas" / "bundled" / "discovery-record.v1.json").read_text())
    return jsonschema.Draft202012Validator(schema)


def test_classic_record_from_recorded_responses_equals_the_fixture():
    record = json.loads(json.dumps(_record()))
    assert SECRET not in json.dumps(record), "the agent instruction must never reach a discovery record"
    errors = [e.message for e in _schema_validator().iter_errors(record)]
    assert not errors, errors
    if os.environ.get("UPDATE_FIXTURES") or not FIXTURE.exists():
        FIXTURE.write_text(json.dumps(record, indent=1) + "\n")
    assert record == json.loads(FIXTURE.read_text())


def test_classic_record_contents():
    r = _record()
    assert r["platform"] == "aws.bedrock_agents_classic" and r["external_id"] == AID and r["environment"] == "production"
    assert r["foundation_model"] == {"model_id": "anthropic.claude-3-5-haiku-20241022-v1:0", "model_arn": None, "vendor": "anthropic"}
    by_id = {t["external_id"]: t for t in r["tools"]}
    assert by_id["AGCODEINT2"]["parent_signature"] == "AMAZON.CodeInterpreter" and by_id["AGCODEINT2"]["executor_ref"] is None
    assert by_id["AGLOOKUP01"]["executor_ref"].endswith(":function:claim-lookup") and len(by_id["AGLOOKUP01"]["schema_hash"]) == 64
    kb = next(d for d in r["data_sources"] if d["type"] == "knowledge_base")
    assert kb["classification"] == "confidential" and kb["classification_source"] == "s3_tag"
    assert r["attributes"]["guardrail"] is None and r["attributes"]["aliases"][0]["invocation_state"] == "ACCEPT_INVOCATIONS"
    assert r["attributes"]["aliases"][0]["versions"] == ["3"] and r["attributes"]["idle_session_ttl_seconds"] == 900
    assert r["evidence_status"] == {"agent": "collected", "tags": "collected", "identity": "collected", "identity_simulation": "collected",
                                    "tools": "collected", "data_sources": "collected", "model": "collected"}
    assert r["source_created_at"] == "2026-10-02T14:05:11Z" and r["identity"]["simulation"]["iam:CreateUser"] == "denied"


def test_evidence_gaps_and_model_arns():
    profile = "arn:aws:bedrock:us-west-1:111122223333:inference-profile/us.anthropic.claude-3-5-haiku-20241022-v1:0"
    agent_entry = camel_dict_to_snake_dict(dict(GET_AGENT["agent"], aliases=[], foundationModel=profile,
                                                guardrailConfiguration={"guardrailIdentifier": "gr-9", "guardrailVersion": "2"}))
    details = {"evidence_status": {"agent": "collected", "tags": "access_denied", "data_sources": "error", "collaborators": "collected"}}
    r = bedrock_agent_discovery_record(agent_entry, "111122223333", "us-west-1", details=details, action_groups=None,
                                       action_groups_status="access_denied")
    assert r["foundation_model"]["model_id"] == "us.anthropic.claude-3-5-haiku-20241022-v1:0" and r["foundation_model"]["vendor"] == "anthropic"
    assert r["foundation_model"]["model_arn"].startswith("arn:aws:bedrock:")
    assert r["evidence_status"]["tags"] == "access_denied" and r["evidence_status"]["data_sources"] == "error"
    assert r["evidence_status"]["tools"] == "access_denied" and r["attributes"]["guardrail"] == {"identifier": "gr-9", "version": "2"}
    assert r["identity"] is not None and r["evidence_status"]["identity"] == "not_collected"
