"""Snapshot tests for the compliance reports (task T3.08) and the manifest verifier.

The templates are rendered with plain Jinja2 configured like Ansible's template module (trim_blocks, strict
undefined) plus to_nice_json, from fixed evidence (fixtures/), and compared with the committed expected output.
Update the snapshots after an intended change with:  UPDATE_SNAPSHOTS=1 python3 -m pytest compliance/tests
"""

import hashlib
import json
import os
import pathlib
import sys

import jinja2
import pytest
import yaml

ROOT = pathlib.Path(__file__).resolve().parents[2]
HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / "collections"))
sys.path.insert(0, str(ROOT / "scripts"))

import verify_evidence_manifest  # noqa: E402

from ansible_collections.mlowcher61.ai_governance.plugins.filter.compliance import control_results, control_status_counts  # noqa: E402

CATALOG = yaml.safe_load((ROOT / "compliance" / "controls.yml").read_text())
EVIDENCE = json.loads((HERE / "fixtures" / "evidence.json").read_text())
RECORD = json.loads((HERE / "fixtures" / "remediation_evidence.json").read_text())
ROI = json.loads((HERE / "fixtures" / "roi.json").read_text())


def to_nice_json(value, indent=4, sort_keys=True):
    return json.dumps(value, indent=indent, sort_keys=sort_keys, separators=(",", ": "))


def render(template, **context):
    env = jinja2.Environment(loader=jinja2.FileSystemLoader(str(ROOT / "compliance" / "templates")), trim_blocks=True,
                             keep_trailing_newline=True, undefined=jinja2.StrictUndefined)
    env.filters["to_nice_json"] = to_nice_json
    return env.get_template(template).render(**context)


REPORT = {"name": "control-evidence-20261128T070000Z", "period_start": "2026-11-21T00:00:00Z", "period_end": "2026-11-28T00:00:00Z",
          "generated_at": "2026-11-28T07:00:00Z", "generator": "AAP job 1234", "bundle_revision": "9f2e8d1",
          "chain_status": "intact", "chain_verified_to": 1530}


@pytest.mark.parametrize("template,expected,context", [
    ("control_evidence_pack.md.j2", "control_evidence_pack.md",
     {"controls": control_results(EVIDENCE, CATALOG), "evidence": EVIDENCE}),
    ("posture_report.md.j2", "posture_report.md",
     {"controls": control_results(EVIDENCE, CATALOG), "evidence": EVIDENCE, "roi": ROI,
      "control_counts": control_status_counts(control_results(EVIDENCE, CATALOG))}),
    ("remediation_evidence_record.md.j2", "remediation_evidence_record.md", {"record": RECORD}),
])
def test_report_snapshot(template, expected, context):
    out = render(template, report=REPORT, catalog=CATALOG, **context)
    path = HERE / "expected" / expected
    if os.environ.get("UPDATE_SNAPSHOTS") or not path.exists():
        path.write_text(out)
    assert out == path.read_text(), "%s changed; review and run with UPDATE_SNAPSHOTS=1" % expected


def test_reports_carry_the_disclaimer_and_results():
    pack = (HERE / "expected" / "control_evidence_pack.md").read_text()
    assert CATALOG["disclaimer"].split()[0] in pack and "does not certify compliance" in pack
    assert "| AIGOV-C04 | Least-privilege machine identity for agents | **Exceptions** |" in pack
    assert "AIGOV-IAM-001 fails on quick_helper_bot" in pack
    record = (HERE / "expected" / "remediation_evidence_record.md").read_text()
    assert "| Every event's hash matches its content | yes |" in record and "approver@example.com" in record
    assert "AI recommendation (advisory" in record


def _pack(tmp_path):
    files = {"report.md": b"# report\n", "evidence.json": b'{"a": 1}\n', "sub/extract.csv": b"a,b\n1,2\n"}
    entries = []
    for name, data in files.items():
        p = tmp_path / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)
        entries.append({"name": name, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
    (tmp_path / "manifest.json").write_text(json.dumps({"manifest_version": 1, "files": entries}))
    return hashlib.sha256((tmp_path / "manifest.json").read_bytes()).hexdigest()


def test_manifest_verifies(tmp_path):
    sha = _pack(tmp_path)
    assert verify_evidence_manifest.verify(tmp_path, sha) == []
    assert verify_evidence_manifest.main([str(tmp_path), "--manifest-sha256", sha]) == 0


def test_manifest_detects_tampering(tmp_path):
    sha = _pack(tmp_path)
    (tmp_path / "report.md").write_bytes(b"# altered\n")
    (tmp_path / "extra.txt").write_text("x")
    problems = verify_evidence_manifest.verify(tmp_path, "0" * 64)
    assert "manifest.json does not match the recorded SHA-256" in problems
    assert any(p.startswith("report.md:") for p in problems) and "extra.txt: not in the manifest" in problems
    (tmp_path / "evidence.json").unlink()
    assert "evidence.json: missing" in verify_evidence_manifest.verify(tmp_path)
    assert verify_evidence_manifest.main([str(tmp_path), "--manifest-sha256", sha]) == 1
    assert verify_evidence_manifest.verify(tmp_path / "nowhere") == ["manifest.json is missing"]


def test_record_with_minimal_data_renders():
    """Real records may lack optional fields (route reason, approvals, evaluations, chain check, completeness)."""
    minimal = json.loads(json.dumps(RECORD))
    minimal["remediations"][0].update(route={"route": "auto"}, ai_recommendation=None, planned_change=None, pre_state=None,
                                      post_state=None, resolution=None, aap_job_ids=[])
    minimal.update(approvals=[], evaluations=[], completeness=None)
    minimal["chain_proof"]["covered_by_check"] = None
    out = render("remediation_evidence_record.md.j2", report=REPORT, catalog=CATALOG, record=minimal)
    assert "| Route (OPA) | auto |" in out and "No approval was needed" in out and "not yet (the next hourly" in out
    empty = dict(minimal, remediations=[], audit_events=[])
    assert "## Approvals" in render("remediation_evidence_record.md.j2", report=REPORT, catalog=CATALOG, record=empty)


def test_posture_report_labels_the_roi_estimate_and_handles_no_inputs():
    out = (HERE / "expected" / "posture_report.md").read_text()
    assert "## Value (estimates)" in out and "**Estimates**, not a forecast or a bill" in out
    assert "| Labor savings | 8862.50 | estimate |" in out and "| Avoided incident cost | not set | customer input |" in out
    assert "| -74.8 % | 47.6 months |" in out and "Illustrative demo assumptions" in out
    empty = render("posture_report.md.j2", report=REPORT, catalog=CATALOG, evidence=EVIDENCE, roi={},
                   controls=control_results(EVIDENCE, CATALOG), control_counts=control_status_counts(control_results(EVIDENCE, CATALOG)))
    assert "No ROI inputs loaded" in empty
