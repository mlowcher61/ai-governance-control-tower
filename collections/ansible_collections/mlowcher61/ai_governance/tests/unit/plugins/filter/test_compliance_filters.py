"""Unit tests for control_results (Generate Compliance Report, T3.08)."""

import pathlib

import yaml

from ansible_collections.mlowcher61.ai_governance.plugins.filter.compliance import control_results, control_status_counts, csv_text, manifest_files

CATALOG = {"controls": [
    {"id": "C01", "rule": "inventory"},
    {"id": "C04", "rule": "policies", "policies": ["AIGOV-IAM-001", "AIGOV-IAM-002"]},
    {"id": "C05", "rule": "policies", "policies": ["AIGOV-DATA-001"]},
    {"id": "C07", "rule": "policy_as_code"},
    {"id": "C08", "rule": "approvals"},
    {"id": "C09", "rule": "remediation"},
    {"id": "C10", "rule": "audit_chain"},
    {"id": "C11", "rule": "monitoring"},
    {"id": "C12", "rule": "usage"},
    {"id": "CX", "rule": "nonsense"},
]}

EVIDENCE = {
    "inventory": {"agents": 4, "not_evaluated": 0},
    "discovery": {"runs": 3, "succeeded": 2, "partial": 1, "failed": 0, "snapshots": 2},
    "coverage": {"coverage_pct": 95.0},
    "policy_results": [
        {"policy_id": "AIGOV-IAM-001", "pass": 3, "fail": 1, "unknown": 0, "failing_agents": ["quick_helper_bot"],
         "unknown_agents": [], "library_controls": ["CIS-AWS-v7:7.1.3"]},
        {"policy_id": "AIGOV-IAM-002", "pass": 4, "fail": 0, "unknown": 0, "failing_agents": [], "unknown_agents": [],
         "library_controls": ["CIS-AWS-v7:7.1.3", "NIST-AI-RMF:MANAGE-2.4"]},
    ],
    "bundle_revisions": [{"revision": "abc1234", "evaluations": 8, "is_commit": True}, {"revision": "local", "evaluations": 1, "is_commit": False}],
    "approvals": [{"decision": "approved"}, {"decision": "expired"}],
    "approval_gaps": [],
    "remediations": {"executed": [{"status": "verified"}, {"status": "verification_failed", "action": "tags", "agent": "a", "policy_id": "P"}],
                     "pending_approvals": 1},
    "mttr": {"mean_minutes": 12.5},
    "audit_chain": {"checks": 24, "intact": 24, "broken": 0, "events_in_period": 300},
    "monitoring": {"change_events": {"received": 10, "mapped": 3}, "sweeps": 24, "drift_attributed": 1, "drift_unattributed": 2,
                   "unattributed_agents": ["quick_helper_bot"], "dead_letters": 0},
    "mttd": {"mean_minutes": 2.1},
    "usage": {"days": 0},
}


def _by_id(results):
    return {r["id"]: r for r in results}


def test_control_results_per_rule():
    r = _by_id(control_results(EVIDENCE, CATALOG))
    assert r["C01"]["status"] == "exceptions" and r["C01"]["exceptions"] == ["1 discovery run(s) partial or failed"]
    assert r["C04"]["status"] == "exceptions" and r["C04"]["exceptions"] == ["AIGOV-IAM-001 fails on quick_helper_bot"]
    assert r["C04"]["figures"]["pass"] == 7 and r["C04"]["library_controls"] == ["CIS-AWS-v7:7.1.3", "NIST-AI-RMF:MANAGE-2.4"]
    assert r["C05"]["status"] == "no_evidence"
    assert r["C07"]["status"] == "exceptions" and "local" in r["C07"]["exceptions"][0]
    assert r["C08"]["status"] == "effective" and r["C08"]["figures"]["expired"] == 1 and r["C08"]["figures"]["pending"] == 1
    assert r["C09"]["status"] == "exceptions" and r["C09"]["exceptions"] == ["tags on a (P): verification failed"]
    assert "12.5" in r["C09"]["summary"]
    assert r["C10"]["status"] == "effective"
    assert r["C11"]["status"] == "exceptions" and "quick_helper_bot" in r["C11"]["exceptions"][0]
    assert r["C12"]["status"] == "no_evidence" and r["CX"]["status"] == "no_evidence"


def test_effective_and_not_exercised():
    ev = dict(EVIDENCE, discovery={"runs": 1, "succeeded": 1}, approvals=[], remediations={"executed": []},
              audit_chain={"checks": 0}, monitoring={"change_events": {"received": 0}, "sweeps": 0}, usage={"days": 7, "invocations": 20})
    r = _by_id(control_results(ev, CATALOG))
    assert r["C01"]["status"] == "effective" and r["C08"]["status"] == "not_exercised"
    assert r["C09"]["status"] == "not_exercised" and r["C10"]["status"] == "no_evidence"
    assert r["C11"]["status"] == "no_evidence" and r["C12"]["status"] == "effective"
    gap = dict(ev, approval_gaps=[{"remediation_id": "x", "status": "verified"}])
    assert _by_id(control_results(gap, CATALOG))["C08"]["status"] == "exceptions"


def test_counts_and_empty_inputs():
    counts = control_status_counts(control_results(EVIDENCE, CATALOG))
    assert counts == {"effective": 2, "exceptions": 5, "not_exercised": 0, "no_evidence": 3}
    assert control_results(None, None) == [] and control_results({}, CATALOG)[0]["status"] == "no_evidence"


def test_repository_catalog_is_complete():
    root = pathlib.Path(__file__).resolve().parents[8]
    catalog = yaml.safe_load((root / "compliance" / "controls.yml").read_text())
    results = control_results({}, catalog)
    assert len(results) == len(catalog["controls"]) >= 13
    assert all(r["rule"] in ("inventory", "policies", "policy_as_code", "approvals", "remediation", "audit_chain",
                             "monitoring", "usage") for r in results)
    ids = [c["id"] for c in catalog["controls"]]
    assert len(ids) == len(set(ids))
    policies = {p for c in catalog["controls"] for p in c.get("policies", [])}
    rego = {p.stem.upper().replace("_", "-") for p in (root / "policies" / "governance" / "policies").glob("*.rego")}
    assert {"AIGOV-" + r for r in rego} == policies  # every governance policy belongs to a control


def test_not_applicable_everywhere_is_not_exercised():
    ev = {"policy_results": [{"policy_id": "AIGOV-DATA-001", "pass": 0, "fail": 0, "unknown": 0, "not_applicable": 4,
                              "failing_agents": [], "unknown_agents": []}]}
    assert _by_id(control_results(ev, CATALOG))["C05"]["status"] == "not_exercised"


def test_csv_text_quotes_and_joins():
    out = csv_text([{"id": "C1", "summary": 'a, "b"', "exceptions": ["x", "y"], "n": None}], ["id", "summary", "exceptions", "n"])
    assert out == 'id,summary,exceptions,n\nC1,"a, ""b""",x; y,\n'
    assert csv_text(None, ["a"]) == "a\n"


def test_manifest_files():
    found = [{"path": "/tmp/p/z.csv", "checksum": "b" * 64, "size": 3}, {"path": "/tmp/p/manifest.json", "checksum": "c", "size": 1},
             {"path": "/tmp/p/a.md", "checksum": "a" * 64, "size": "10"}]
    assert manifest_files(found) == [{"name": "a.md", "sha256": "a" * 64, "bytes": 10}, {"name": "z.csv", "sha256": "b" * 64, "bytes": 3}]
    assert manifest_files(None) == []


def test_contained_remediation_is_not_an_exception():
    ev = dict(EVIDENCE, remediations={"executed": [{"status": "verified"}, {"status": "contained", "action": "tags", "agent": "q", "policy_id": "REG"}]})
    c09 = _by_id(control_results(ev, CATALOG))["C09"]
    assert c09["status"] == "effective" and c09["exceptions"] == []
    assert c09["figures"]["contained"] == 1 and "1 contained" in c09["summary"]
