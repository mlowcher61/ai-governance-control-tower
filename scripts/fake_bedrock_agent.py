#!/usr/bin/env python3
"""A local stand-in for the Amazon Bedrock Agents control plane (bedrock-agent), for testing the Bedrock Agents Classic
remediation actions (task T2.06) without AWS: the demo account cannot create Classic agents (docs/plan/13 Q-01).

It serves the operations the remediation modules call (GetAgent, PrepareAgent, Get/UpdateAgentActionGroup,
Get/UpdateAgentAlias, List/Tag/UntagResource) on one in-memory agent shaped like the recorded agent
policies/fixtures/discovery/claims_triage_classic.json. Every request body is checked against the botocore service model
(an unknown or missing field gives a 400 ValidationException, as AWS does), and so is every response before it is sent.
After PrepareAgent the agent reports PREPARING once, then PREPARED. The test alias TSTALIASID cannot be updated.

Test endpoints: GET /_state (agent status, action group and alias states, tags), GET /_calls (operations called),
POST /_reset (back to the seed). Not a security boundary and not for production use; it listens on 127.0.0.1 only.

    python3 scripts/fake_bedrock_agent.py --port 4599
    AWS_ENDPOINT_URL_BEDROCK_AGENT=http://127.0.0.1:4599 ansible-playbook playbooks/e2e/classic_remediation_local.yml
"""

import argparse
import copy
import hashlib
import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

import boto3
from botocore.validate import ParamValidator

ACCOUNT, REGION, AGENT = "111122223333", "us-west-1", "CLM7TRG2QA"
AGENT_ARN = f"arn:aws:bedrock:{REGION}:{ACCOUNT}:agent/{AGENT}"
T0 = 1790000000.0

SEED = {
    "agent": {"agentId": AGENT, "agentName": "claims_triage_classic", "agentArn": AGENT_ARN, "agentVersion": "DRAFT",
              "agentStatus": "PREPARED", "idleSessionTTLInSeconds": 900, "createdAt": T0, "updatedAt": T0, "preparedAt": T0,
              "agentResourceRoleArn": f"arn:aws:iam::{ACCOUNT}:role/claims-triage-agent-role",
              "foundationModel": "anthropic.claude-3-5-haiku-20241022-v1:0", "orchestrationType": "DEFAULT"},
    "action_groups": {
        "AGLOOKUP01": {"agentId": AGENT, "agentVersion": "DRAFT", "actionGroupId": "AGLOOKUP01", "actionGroupName": "claim-lookup",
                       "description": "Looks up a claim by number.", "actionGroupState": "ENABLED", "createdAt": T0, "updatedAt": T0,
                       "actionGroupExecutor": {"lambda": f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:claim-lookup"},
                       "apiSchema": {"payload": "openapi: 3.0.0\ninfo: {title: claims, version: '1'}\npaths: {}\n"}},
        "AGCODEINT2": {"agentId": AGENT, "agentVersion": "DRAFT", "actionGroupId": "AGCODEINT2", "actionGroupName": "code-interpreter",
                       "actionGroupState": "ENABLED", "parentActionSignature": "AMAZON.CodeInterpreter", "createdAt": T0, "updatedAt": T0},
    },
    "aliases": {
        "LIVE000001": {"agentId": AGENT, "agentAliasId": "LIVE000001", "agentAliasName": "live", "description": "Production alias",
                       "agentAliasArn": f"arn:aws:bedrock:{REGION}:{ACCOUNT}:agent-alias/{AGENT}/LIVE000001",
                       "routingConfiguration": [{"agentVersion": "3"}], "agentAliasStatus": "PREPARED",
                       "aliasInvocationState": "ACCEPT_INVOCATIONS", "createdAt": T0, "updatedAt": T0},
        "TSTALIASID": {"agentId": AGENT, "agentAliasId": "TSTALIASID", "agentAliasName": "AgentTestAlias",
                       "agentAliasArn": f"arn:aws:bedrock:{REGION}:{ACCOUNT}:agent-alias/{AGENT}/TSTALIASID",
                       "routingConfiguration": [{"agentVersion": "DRAFT"}], "agentAliasStatus": "PREPARED",
                       "aliasInvocationState": "ACCEPT_INVOCATIONS", "createdAt": T0, "updatedAt": T0},
    },
    "tags": {"Owner": "claims-ml@example.com", "Environment": "production", "DataClassification": "internal", "CostCenter": "CC-2001"},
}

MODEL = boto3.client("bedrock-agent", region_name=REGION, aws_access_key_id="x", aws_secret_access_key="x").meta.service_model
ROUTES = [
    ("GET", r"^/agents/(?P<agentId>[^/]+)/agentversions/(?P<agentVersion>[^/]+)/actiongroups/(?P<actionGroupId>[^/]+)/$",
     "GetAgentActionGroup"),
    ("PUT", r"^/agents/(?P<agentId>[^/]+)/agentversions/(?P<agentVersion>[^/]+)/actiongroups/(?P<actionGroupId>[^/]+)/$",
     "UpdateAgentActionGroup"),
    ("GET", r"^/agents/(?P<agentId>[^/]+)/agentaliases/(?P<agentAliasId>[^/]+)/$", "GetAgentAlias"),
    ("PUT", r"^/agents/(?P<agentId>[^/]+)/agentaliases/(?P<agentAliasId>[^/]+)/$", "UpdateAgentAlias"),
    ("GET", r"^/agents/(?P<agentId>[^/]+)/$", "GetAgent"),
    ("POST", r"^/agents/(?P<agentId>[^/]+)/$", "PrepareAgent"),
    ("GET", r"^/tags/(?P<resourceArn>.+)$", "ListTagsForResource"),
    ("POST", r"^/tags/(?P<resourceArn>.+)$", "TagResource"),
    ("DELETE", r"^/tags/(?P<resourceArn>.+)$", "UntagResource"),
]


class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


class Store:
    def __init__(self):
        self.lock = threading.Lock()
        self.reset()

    def reset(self):
        self.state = copy.deepcopy(SEED)
        self.calls = []
        self.preparing_polls = 0

    def view(self):
        s = self.state
        keep = ("agentActionGroup", "actionGroupState", "createdAt", "updatedAt")
        return {"agent_status": s["agent"]["agentStatus"],
                # each action group's definition without its state: a remediation must keep it unchanged
                "definitions": {k: hashlib.sha256(json.dumps({f: x for f, x in v.items() if f not in keep}, sort_keys=True).encode()).hexdigest()
                                for k, v in s["action_groups"].items()},
                "alias_definitions": {k: [v.get("agentAliasName"), v.get("description"), v.get("routingConfiguration")]
                                      for k, v in s["aliases"].items()},
                "action_groups": {k: v["actionGroupState"] for k, v in s["action_groups"].items()},
                "aliases": {k: v["aliasInvocationState"] for k, v in s["aliases"].items()},
                "tags": dict(s["tags"])}


def _validate_request(op_name, params):
    report = ParamValidator().validate(params, MODEL.operation_model(op_name).input_shape)
    if report.has_errors():
        raise ApiError(400, "ValidationException", report.generate_report())


def _validate_response(op_name, body):
    shape = MODEL.operation_model(op_name).output_shape
    if shape is not None:
        report = ParamValidator().validate(body, shape)
        if report.has_errors():
            raise ApiError(500, "InternalServerException", "fake response does not match the model: " + report.generate_report())


def handle(store, op, params):
    s = store.state
    if params.get("agentId", AGENT) != AGENT:
        raise ApiError(404, "ResourceNotFoundException", "agent not found")
    if op == "GetAgent":
        if s["agent"]["agentStatus"] == "PREPARING":
            store.preparing_polls += 1
            if store.preparing_polls > 1:
                s["agent"].update(agentStatus="PREPARED", preparedAt=time.time())
        return {"agent": s["agent"]}
    if op == "PrepareAgent":
        s["agent"]["agentStatus"], store.preparing_polls = "PREPARING", 0
        return {"agentId": AGENT, "agentStatus": "PREPARING", "agentVersion": "DRAFT", "preparedAt": time.time()}
    if op in ("GetAgentActionGroup", "UpdateAgentActionGroup"):
        group = s["action_groups"].get(params["actionGroupId"])
        if group is None or (params["agentVersion"] != "DRAFT" and op == "UpdateAgentActionGroup"):
            raise ApiError(404, "ResourceNotFoundException", "action group not found")
        if op == "UpdateAgentActionGroup":
            if bool(group.get("parentActionSignature")) != bool(params.get("parentActionGroupSignature")):
                raise ApiError(400, "ValidationException", "the built-in signature must be sent unchanged")
            new = {k: v for k, v in params.items() if k not in ("agentId", "agentVersion", "actionGroupId")}
            sig = new.pop("parentActionGroupSignature", None)
            group.clear()
            group.update(agentId=AGENT, agentVersion="DRAFT", actionGroupId=params["actionGroupId"], createdAt=T0, updatedAt=time.time(),
                         **new)
            if sig:
                group["parentActionSignature"] = sig
            s["agent"]["agentStatus"] = "NOT_PREPARED"
        return {"agentActionGroup": group}
    if op in ("GetAgentAlias", "UpdateAgentAlias"):
        alias = s["aliases"].get(params["agentAliasId"])
        if alias is None:
            raise ApiError(404, "ResourceNotFoundException", "alias not found")
        if op == "UpdateAgentAlias":
            if params["agentAliasId"] == "TSTALIASID":
                raise ApiError(400, "ValidationException", "the test alias cannot be updated")
            alias.update(agentAliasName=params["agentAliasName"], aliasInvocationState=params.get("aliasInvocationState", "ACCEPT_INVOCATIONS"),
                         updatedAt=time.time())
            for key in ("description", "routingConfiguration"):
                if key in params:
                    alias[key] = params[key]
                else:
                    alias.pop(key, None)  # UpdateAgentAlias replaces the alias: an omitted field is cleared
        return {"agentAlias": alias}
    if params["resourceArn"] != AGENT_ARN:
        raise ApiError(404, "ResourceNotFoundException", "resource not found")
    if op == "ListTagsForResource":
        return {"tags": dict(s["tags"])}
    if op == "TagResource":
        s["tags"].update(params["tags"])
        return {}
    if op == "UntagResource":
        for key in params["tagKeys"]:
            s["tags"].pop(key, None)
        return {}
    raise ApiError(400, "UnknownOperationException", op)


def make_handler(store):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass

        def _send(self, status, body):
            data = json.dumps(body, default=str).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            if status >= 400:
                self.send_header("x-amzn-ErrorType", body.get("code", "Error"))
            self.end_headers()
            self.wfile.write(data)

        def _dispatch(self, method):
            url = urlparse(self.path)
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length) or b"{}") if length else {}
            with store.lock:
                if url.path == "/_state" and method == "GET":
                    return self._send(200, store.view())
                if url.path == "/_calls" and method == "GET":
                    return self._send(200, {"calls": store.calls})
                if url.path == "/_reset" and method == "POST":
                    store.reset()
                    return self._send(200, store.view())
                for verb, pattern, op in ROUTES:
                    m = re.match(pattern, url.path)
                    if verb == method and m:
                        params = dict(body, **{k: unquote(v) for k, v in m.groupdict().items()})
                        if op == "UntagResource":
                            params["tagKeys"] = parse_qs(url.query).get("tagKeys", [])
                        store.calls.append(op)
                        try:
                            _validate_request(op, params)
                            out = handle(store, op, params)
                            _validate_response(op, out)
                        except ApiError as e:
                            return self._send(e.status, {"message": e.message, "code": e.code})
                        status = MODEL.operation_model(op).http.get("responseCode", 200)
                        return self._send(status, out)
                return self._send(404, {"message": f"no route for {method} {url.path}", "code": "UnknownOperationException"})

        def do_GET(self):
            self._dispatch("GET")

        def do_PUT(self):
            self._dispatch("PUT")

        def do_POST(self):
            self._dispatch("POST")

        def do_DELETE(self):
            self._dispatch("DELETE")

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--port", type=int, default=4599)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(Store()))
    print(f"fake bedrock-agent on http://127.0.0.1:{args.port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
