"""Unit tests for otlp_traces (Export Governance Traces, T3.09)."""

import pytest

from ansible_collections.mlowcher61.ai_governance.plugins.filter.telemetry import otlp_traces, to_unix_nanos

RUN = {"governance_run_id": "8b3d0000-0000-4000-8000-000000000301", "run_type": "remediation", "trigger_type": "manual",
       "trigger_ref": None, "ao_execution_id": "44f55f3e", "status": "running",
       "started_at": "2026-11-27T18:00:00+00:00", "finished_at": "2026-11-27T18:30:00.5+00:00",
       "aap_job_ids": [950, 951], "agent_ids": ["a1"],
       "events": [
           {"id": 1, "occurred_at": "2026-11-27T18:01:00Z", "event_type": "remediation.planned", "actor_type": "service",
            "actor_id": "svc", "source_system": "aap", "source_ref": "950"},
           {"id": 2, "occurred_at": "2026-11-27T18:10:00.123456+00:00", "event_type": "approval.decided", "actor_type": "human",
            "actor_id": "approver@example.com", "source_system": "ao", "source_ref": None},
           {"id": 3, "occurred_at": "2026-11-27T18:29:00+00:00", "event_type": "remediation.failed", "actor_type": "service",
            "actor_id": "svc", "source_system": "aap", "source_ref": "951"}]}
JOBS = {"950": {"id": 950, "name": "AI Governance - Plan Remediation", "status": "successful",
                "started": "2026-11-27T18:00:30.000000Z", "finished": "2026-11-27T18:01:30.000000Z"},
        951: {"id": 951, "status": "failed", "started": "2026-11-27T18:28:00Z", "finished": "2026-11-27T18:31:00Z",
              "summary_fields": {"job_template": {"name": "AI Governance - Execute Remediation"}}}}


def test_to_unix_nanos():
    assert to_unix_nanos("1970-01-01T00:00:01Z") == "1000000000"
    assert to_unix_nanos("1970-01-01T00:00:01.5+00:00") == "1500000000"
    assert to_unix_nanos("1970-01-01 01:00:00+0100") == "0"
    assert to_unix_nanos(None) is None and to_unix_nanos("") is None
    with pytest.raises(ValueError):
        to_unix_nanos("yesterday")


def test_one_trace_per_run_with_job_spans():
    out = otlp_traces([RUN], JOBS)
    spans = out["payload"]["resourceSpans"][0]["scopeSpans"][0]["spans"]
    root, plan, execute = spans
    assert {s["traceId"] for s in spans} == {"8b3d00000000400080000000000003" + "01"}
    assert root["parentSpanId"] == "" and plan["parentSpanId"] == root["spanId"] == execute["parentSpanId"]
    assert plan["name"] == "AI Governance - Plan Remediation" and execute["name"] == "AI Governance - Execute Remediation"
    assert execute["status"]["code"] == 2 and plan["status"]["code"] == 1 and root["status"]["code"] == 2
    assert [e["name"] for e in plan["events"]] == ["remediation.planned"]
    assert [e["name"] for e in root["events"]] == ["approval.decided"]
    # the run ends with its last job, which finished after the run's last audit event
    assert root["endTimeUnixNano"] == execute["endTimeUnixNano"] == to_unix_nanos("2026-11-27T18:31:00Z")
    assert out["runs"] == [{"governance_run_id": RUN["governance_run_id"], "trace_id": root["traceId"], "spans": 3,
                            "aap_job_ids": [950, 951]}]
    attrs = {a["key"]: a["value"] for a in root["attributes"]}
    assert attrs["aigov.run_type"] == {"stringValue": "remediation"} and attrs["aigov.audit_events"] == {"intValue": "3"}


def test_deterministic_and_missing_jobs():
    a, b = otlp_traces([RUN], JOBS), otlp_traces([RUN], JOBS)
    assert a == b
    no_jobs = otlp_traces([RUN], {})["payload"]["resourceSpans"][0]["scopeSpans"][0]["spans"]
    assert no_jobs[1]["name"] == "AAP job 950" and no_jobs[1]["startTimeUnixNano"] == to_unix_nanos("2026-11-27T18:01:00Z")
    assert no_jobs[1]["status"]["code"] == 1
    assert otlp_traces([], {}) == {"payload": {"resourceSpans": []}, "runs": []}
