# -*- coding: utf-8 -*-

# Copyright: Contributors to the AI Governance Control Tower project
# GNU General Public License v3.0+ (see https://www.gnu.org/licenses/gpl-3.0.txt)

DOCUMENTATION = r"""
---
name: control_results
short_description: Decide the result of each technical control from the evidence of a period
version_added: "0.1.0"
description:
  - Input is the output of the Inventory API function C(compliance_evidence) for a period; O(catalog) is
    C(compliance/controls.yml). Each control's C(rule) decides its result deterministically - C(effective),
    C(exceptions) (the control found problems), C(not_exercised) (nothing it governs happened) or C(no_evidence).
  - Used by Generate Compliance Report (task T3.08) for the Control Evidence Pack.
positional: _input
options:
  _input:
    description: The evidence (api.compliance_evidence).
    type: dict
    required: true
  catalog:
    description: The control catalog (the parsed compliance/controls.yml).
    type: dict
    required: true
"""

EXAMPLES = r"""
controls: "{{ evidence | mlowcher61.ai_governance.control_results(lookup('ansible.builtin.file', 'compliance/controls.yml') | from_yaml) }}"
"""

RETURN = r"""
_value:
  description: One entry per control (id, title, owner, objective, produced, nist_ai_rmf, iso_42001, rule, status,
    summary, figures, exceptions, library_controls).
  type: list
  elements: dict
"""

import csv  # noqa: E402
import io  # noqa: E402

STATUSES = ("effective", "exceptions", "not_exercised", "no_evidence")


def csv_text(rows, columns):
    """CSV (RFC 4180 quoting, header row) of a list of dicts; lists are joined with "; "."""
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(columns)
    for row in rows or []:
        values = []
        for col in columns:
            v = (row or {}).get(col)
            values.append("; ".join(str(x) for x in v) if isinstance(v, (list, tuple)) else ("" if v is None else v))
        writer.writerow(values)
    return out.getvalue()


def _n(value):
    try:
        return int(value or 0)
    except (TypeError, ValueError):
        return 0


def _inventory(ev, _control):
    d, inv = ev.get("discovery") or {}, ev.get("inventory") or {}
    runs, failed = _n(d.get("runs")), _n(d.get("failed")) + _n(d.get("partial"))
    figures = dict(discovery_runs=runs, succeeded=_n(d.get("succeeded")), partial_or_failed=failed,
                   agents=_n(inv.get("agents")), not_evaluated=_n(inv.get("not_evaluated")),
                   coverage_pct=(ev.get("coverage") or {}).get("coverage_pct"), snapshots=_n(d.get("snapshots")))
    exceptions = []
    if failed:
        exceptions.append("%d discovery run(s) partial or failed" % failed)
    if figures["not_evaluated"]:
        exceptions.append("%d agent(s) not evaluated" % figures["not_evaluated"])
    status = "no_evidence" if runs == 0 else ("exceptions" if exceptions else "effective")
    summary = "%d discovery run(s), %d agent(s) in the inventory, evidence coverage %s%%" % (
        runs, figures["agents"], figures["coverage_pct"] if figures["coverage_pct"] is not None else "-")
    return status, summary, figures, exceptions, []


def _policies(ev, control):
    wanted = control.get("policies") or []
    rows = {r.get("policy_id"): r for r in ev.get("policy_results") or []}
    found = [rows[p] for p in wanted if p in rows]
    figures = dict(policies=len(wanted), with_results=len(found))
    for key in ("pass", "fail", "unknown", "not_applicable", "error"):
        figures[key] = sum(_n(r.get(key)) for r in found)
    exceptions, library = [], set()
    for r in found:
        library.update(r.get("library_controls") or [])
        for agent in r.get("failing_agents") or []:
            exceptions.append("%s fails on %s" % (r["policy_id"], agent))
        for agent in r.get("unknown_agents") or []:
            exceptions.append("%s could not decide for %s (evidence missing)" % (r["policy_id"], agent))
    decided = figures["pass"] + figures["fail"] + figures["unknown"] + figures["error"]
    if not found:
        status = "no_evidence"
    elif exceptions:
        status = "exceptions"
    elif decided == 0:
        status = "not_exercised"  # every result is not applicable (for example tools on AgentCore runtimes)
    else:
        status = "effective"
    summary = "%s: %d pass, %d fail, %d unknown, %d not applicable" % (
        ", ".join(wanted), figures["pass"], figures["fail"] + figures["error"], figures["unknown"], figures["not_applicable"])
    return status, summary, figures, exceptions, sorted(library)


def _policy_as_code(ev, _control):
    revs = ev.get("bundle_revisions") or []
    exceptions = ["revision %s is not a Git commit" % r.get("revision") for r in revs if not r.get("is_commit")]
    figures = dict(revisions=len(revs), evaluations=sum(_n(r.get("evaluations")) for r in revs))
    status = "no_evidence" if not revs else ("exceptions" if exceptions else "effective")
    summary = "%d policy bundle revision(s) used by %d evaluation(s): %s" % (
        len(revs), figures["evaluations"], ", ".join(str(r.get("revision")) for r in revs) or "none")
    return status, summary, figures, exceptions, []


def _approvals(ev, _control):
    approvals, gaps = ev.get("approvals") or [], ev.get("approval_gaps") or []
    figures = dict(decisions=len(approvals), approved=sum(1 for a in approvals if a.get("decision") == "approved"),
                   rejected=sum(1 for a in approvals if a.get("decision") == "rejected"),
                   expired=sum(1 for a in approvals if a.get("decision") == "expired"), gaps=len(gaps),
                   pending=_n((ev.get("remediations") or {}).get("pending_approvals")))
    exceptions = ["remediation %s (%s) went past approval without a recorded decision" % (g.get("remediation_id"), g.get("status"))
                  for g in gaps]
    if exceptions:
        status = "exceptions"
    elif not approvals:
        status = "not_exercised"
    else:
        status = "effective"
    summary = "%d decision(s): %d approved, %d rejected, %d expired; %d pending now" % (
        figures["decisions"], figures["approved"], figures["rejected"], figures["expired"], figures["pending"])
    return status, summary, figures, exceptions, []


def _remediation(ev, _control):
    executed = (ev.get("remediations") or {}).get("executed") or []
    bad = [r for r in executed if r.get("status") in ("failed", "verification_failed", "rollback_failed", "rolled_back")]
    # contained (V025): the containment worked as designed; the risk stays open as a finding until the owner acts
    figures = dict(executed=len(executed), verified=sum(1 for r in executed if r.get("status") == "verified"),
                   contained=sum(1 for r in executed if r.get("status") == "contained"),
                   not_verified=len(bad), awaiting_verification=sum(1 for r in executed if r.get("status") == "succeeded"))
    exceptions = ["%s on %s (%s): %s" % (r.get("action"), r.get("agent"), r.get("policy_id"), str(r.get("status")).replace("_", " "))
                  for r in bad]
    if not executed:
        status = "not_exercised"
    elif exceptions:
        status = "exceptions"
    else:
        status = "effective"
    mttr = ev.get("mttr") or {}
    summary = "%d executed, %d verified, %d contained, %d not verified; mean time to remediate %s min" % (
        figures["executed"], figures["verified"], figures["contained"], figures["not_verified"],
        mttr.get("mean_minutes") if mttr.get("mean_minutes") is not None else "-")
    return status, summary, figures, exceptions, []


def _audit_chain(ev, _control):
    c = ev.get("audit_chain") or {}
    figures = dict(checks=_n(c.get("checks")), intact=_n(c.get("intact")), broken=_n(c.get("broken")),
                   events_in_period=_n(c.get("events_in_period")))
    exceptions = ["%d chain check(s) found the audit log altered" % figures["broken"]] if figures["broken"] else []
    status = "no_evidence" if figures["checks"] == 0 else ("exceptions" if exceptions else "effective")
    summary = "%d chain check(s): %d intact, %d broken; %d audit event(s) in the period" % (
        figures["checks"], figures["intact"], figures["broken"], figures["events_in_period"])
    return status, summary, figures, exceptions, []


def _monitoring(ev, _control):
    m = ev.get("monitoring") or {}
    ce = m.get("change_events") or {}
    figures = dict(change_events=_n(ce.get("received")), mapped=_n(ce.get("mapped")), sweeps=_n(m.get("sweeps")),
                   drift_attributed=_n(m.get("drift_attributed")), drift_unattributed=_n(m.get("drift_unattributed")),
                   dead_letters=_n(m.get("dead_letters")), mttd_minutes=(ev.get("mttd") or {}).get("mean_minutes"))
    exceptions = []
    if figures["drift_unattributed"]:
        exceptions.append("%d unattributed drift(s) (%s): a change reached the agent without a change event" % (
            figures["drift_unattributed"], ", ".join(m.get("unattributed_agents") or [])))
    if figures["dead_letters"]:
        exceptions.append("%d change event(s) in the dead-letter queue" % figures["dead_letters"])
    if figures["change_events"] == 0 and figures["sweeps"] == 0:
        status = "no_evidence"
    else:
        status = "exceptions" if exceptions else "effective"
    summary = "%d change event(s) (%d mapped), %d sweep(s), mean time to detect %s min" % (
        figures["change_events"], figures["mapped"], figures["sweeps"],
        figures["mttd_minutes"] if figures["mttd_minutes"] is not None else "-")
    return status, summary, figures, exceptions, []


def _usage(ev, _control):
    u = ev.get("usage") or {}
    figures = dict(days=_n(u.get("days")), invocations=_n(u.get("invocations")), sessions=_n(u.get("sessions")),
                   estimated_cost=u.get("estimated_cost"), currency=u.get("currency") or "")
    status = "no_evidence" if figures["days"] == 0 else "effective"
    summary = "%d day(s) of usage, %d invocation(s), estimated cost %s %s" % (
        figures["days"], figures["invocations"], figures["estimated_cost"] if figures["estimated_cost"] is not None else "-",
        figures["currency"])
    return status, summary, figures, [], []


_RULES = {"inventory": _inventory, "policies": _policies, "policy_as_code": _policy_as_code, "approvals": _approvals,
          "remediation": _remediation, "audit_chain": _audit_chain, "monitoring": _monitoring, "usage": _usage}


def manifest_files(found):
    """ansible.builtin.find results (get_checksum, sha256) to manifest entries {name, sha256, bytes}, by name, without
    manifest.json itself."""
    out = []
    for f in found or []:
        name = str(f.get("path", "")).replace("\\", "/").rsplit("/", 1)[-1]
        if name and name != "manifest.json":
            out.append(dict(name=name, sha256=f.get("checksum"), bytes=int(f.get("size") or 0)))
    return sorted(out, key=lambda e: e["name"])


def control_results(evidence, catalog):
    out = []
    for control in (catalog or {}).get("controls") or []:
        rule = _RULES.get(control.get("rule"))
        if rule is None:
            status, summary, figures, exceptions, library = "no_evidence", "unknown rule %s" % control.get("rule"), {}, [], []
        else:
            status, summary, figures, exceptions, library = rule(evidence or {}, control)
        out.append(dict(id=control.get("id"), title=control.get("title"), owner=control.get("owner"),
                        objective=control.get("objective"), produced=control.get("produced"),
                        nist_ai_rmf=control.get("nist_ai_rmf") or [], iso_42001=control.get("iso_42001") or [],
                        rule=control.get("rule"), policies=control.get("policies") or [], status=status, summary=summary,
                        figures=figures, exceptions=exceptions, library_controls=library))
    return out


def control_status_counts(results):
    """{effective, exceptions, not_exercised, no_evidence} counts of control_results."""
    counts = dict((s, 0) for s in STATUSES)
    for r in results or []:
        counts[r.get("status")] = counts.get(r.get("status"), 0) + 1
    return counts


class FilterModule:
    def filters(self):
        return {"control_results": control_results, "control_status_counts": control_status_counts, "csv_text": csv_text,
                "manifest_files": manifest_files}
