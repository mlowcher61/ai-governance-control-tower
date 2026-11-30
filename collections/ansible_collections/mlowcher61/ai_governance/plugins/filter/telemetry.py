# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
name: otlp_traces
short_description: Turn governance runs into OpenTelemetry traces (OTLP/HTTP JSON)
version_added: "0.1.0"
description:
  - Input is the output of the Inventory API function C(runs_to_trace) - each governance run with its audit events and
    the AAP job IDs they reference. O(jobs) maps an AAP job ID to the job record from the AAP API (name, status,
    started, finished).
  - Each run becomes one trace whose trace ID is the run ID without dashes. A root span covers the run; each AAP job is
    a child span with the job's real start, end and status (failed jobs are included); the audit events are span
    events on the job span that wrote them, or on the root span. Span IDs are derived from the run and job IDs, so the
    same run always gives the same trace.
  - Used by Export Governance Traces (task T3.09).
positional: _input
options:
  _input:
    description: Runs (api.runs_to_trace).
    type: list
    elements: dict
    required: true
  jobs:
    description: AAP job ID (string) to job record (id, name, status, started, finished).
    type: dict
    default: {}
  service_name:
    description: The OTel C(service.name) resource attribute.
    type: str
    default: ai-governance-control-tower
"""

EXAMPLES = r"""
traces: "{{ runs | mlowcher61.ai_governance.otlp_traces(jobs) }}"
"""

RETURN = r"""
_value:
  description: payload (OTLP/HTTP JSON for POST /v1/traces) and runs (governance_run_id, trace_id, spans, aap_job_ids).
  type: dict
"""

import datetime  # noqa: E402
import hashlib  # noqa: E402
import re  # noqa: E402

_OK = 1          # OTLP status code OK
_ERROR = 2       # OTLP status code ERROR
_INTERNAL = 1    # OTLP span kind INTERNAL
_FAILED_JOB = ("failed", "error", "canceled")
_FAILED_RUN = ("failed", "error", "completed_with_errors")


def to_unix_nanos(text):
    """ISO 8601 (any fraction length, Z or offset) to Unix nanoseconds as a string; None when empty."""
    if not text:
        return None
    m = re.match(r"^(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:?\d{2})?$", str(text).strip())
    if not m:
        raise ValueError("not an ISO 8601 time: %s" % text)
    base, frac, tz = m.group(1).replace(" ", "T"), (m.group(2) or ""), m.group(3) or "Z"
    tz = "+00:00" if tz == "Z" else (tz if ":" in tz else tz[:3] + ":" + tz[3:])
    dt = datetime.datetime.fromisoformat(base + tz)
    seconds = int(dt.timestamp())
    nanos = int((frac + "000000000")[:9])
    return str(seconds * 1000000000 + nanos)


def _span_id(*parts):
    return hashlib.sha256(":".join(str(p) for p in parts).encode("utf-8")).hexdigest()[:16]


def _attrs(values):
    out = []
    for k, v in values.items():
        if v is None or v == "":
            continue
        if isinstance(v, bool):
            out.append({"key": k, "value": {"boolValue": v}})
        elif isinstance(v, int):
            out.append({"key": k, "value": {"intValue": str(v)}})
        else:
            out.append({"key": k, "value": {"stringValue": str(v)}})
    return out


def _event(e):
    return {"timeUnixNano": to_unix_nanos(e.get("occurred_at")), "name": e.get("event_type", "event"),
            "attributes": _attrs({"aigov.audit_event_id": e.get("id"), "aigov.actor_type": e.get("actor_type"),
                                  "aigov.actor_id": e.get("actor_id"), "aigov.source_system": e.get("source_system")})}


def otlp_traces(runs, jobs=None, service_name="ai-governance-control-tower"):
    jobs = dict((str(k), v) for k, v in (jobs or {}).items())
    spans, summary = [], []
    for run in runs or []:
        run_id = str(run["governance_run_id"])
        trace_id = run_id.replace("-", "").lower()
        root_id = _span_id("root", run_id)
        events = run.get("events") or []
        job_ids = [str(j) for j in run.get("aap_job_ids") or []]
        run_start = to_unix_nanos(run.get("started_at"))
        if run_start is None and events:
            run_start = to_unix_nanos(events[0]["occurred_at"])
        run_end = to_unix_nanos(run.get("finished_at")) or run_start
        if int(run_end) < int(run_start):
            run_end = run_start
        job_spans, any_failed = [], False
        for job_id in job_ids:
            job = jobs.get(job_id) or {}
            mine = [e for e in events if str(e.get("source_ref")) == job_id and e.get("source_system") == "aap"]
            start = to_unix_nanos(job.get("started")) or (to_unix_nanos(mine[0]["occurred_at"]) if mine else run_start)
            end = to_unix_nanos(job.get("finished")) or (to_unix_nanos(mine[-1]["occurred_at"]) if mine else start)
            if int(end) < int(start):
                end = start
            status = str(job.get("status") or "unknown")
            failed = status in _FAILED_JOB
            any_failed = any_failed or failed
            template = ((job.get("summary_fields") or {}).get("job_template") or {}).get("name") or job.get("name")
            job_spans.append({
                "traceId": trace_id, "spanId": _span_id("job", run_id, job_id), "parentSpanId": root_id,
                "name": template or ("AAP job %s" % job_id), "kind": _INTERNAL, "startTimeUnixNano": start, "endTimeUnixNano": end,
                "attributes": _attrs({"aigov.governance_run_id": run_id, "aap.job.id": int(job_id), "aap.job.status": status,
                                      "aap.job_template": template, "aap.job.launch_type": job.get("launch_type")}),
                "events": [_event(e) for e in mine],
                "status": {"code": _ERROR if failed else _OK, "message": status if failed else ""},
            })
            # a job may run longer than the run's last audit event
            run_end = str(max(int(run_end), int(end)))
        root_events = [e for e in events if not (e.get("source_system") == "aap" and str(e.get("source_ref")) in job_ids)]
        run_failed = any_failed or str(run.get("status")) in _FAILED_RUN
        spans.append({
            "traceId": trace_id, "spanId": root_id, "parentSpanId": "",
            "name": "governance run: %s" % str(run.get("run_type", "run")).replace("_", " "), "kind": _INTERNAL,
            "startTimeUnixNano": run_start, "endTimeUnixNano": run_end,
            "attributes": _attrs({"aigov.governance_run_id": run_id, "aigov.run_type": run.get("run_type"),
                                  "aigov.trigger_type": run.get("trigger_type"), "aigov.trigger_ref": run.get("trigger_ref"),
                                  "aigov.ao_execution_id": run.get("ao_execution_id"), "aigov.run_status": run.get("status"),
                                  "aigov.audit_events": len(events), "aigov.agents": len(run.get("agent_ids") or [])}),
            "events": [_event(e) for e in root_events],
            "status": {"code": _ERROR if run_failed else _OK, "message": "a job failed" if any_failed else ""},
        })
        spans.extend(job_spans)
        summary.append({"governance_run_id": run_id, "trace_id": trace_id, "spans": 1 + len(job_spans),
                        "aap_job_ids": [int(j) for j in job_ids]})
    payload = {"resourceSpans": [{
        "resource": {"attributes": _attrs({"service.name": service_name, "service.namespace": "aigov",
                                           "telemetry.source": "governance audit trail"})},
        "scopeSpans": [{"scope": {"name": "mlowcher61.ai_governance.otlp_traces", "version": "0.1.0"}, "spans": spans}],
    }]} if spans else {"resourceSpans": []}
    return {"payload": payload, "runs": summary}


class FilterModule:
    def filters(self):
        return {"otlp_traces": otlp_traces}
