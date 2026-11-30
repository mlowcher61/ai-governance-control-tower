# RB-04 Add or change a governance policy

**Purpose.** Change what the control tower checks (a Rego policy or its settings), or how a finding is remediated
(the policy-to-action map and the action catalog), without ever serving an untested policy.

**Trigger.** A new requirement (regulation, internal standard), a false positive, or a new remediation action.

## Preconditions

- A local clone with OPA 1.22.4 (the server's version), Python 3, and the project's test tools (see
  [policies/README.md](../../policies/README.md)).
- The governance owner reviews the pull request.

## Steps

1. **Edit**, in `policies/`:
   - a policy: `governance/policies/<id>.rego` (package `governance.policies.<id>`, with a `meta` block: ID,
     version, title, severity, remediation summary). Every package under `governance.policies` is evaluated
     automatically;
   - settings (approved models, required tags, high-risk tools, risk weights): `data/governance/config/data.json`;
   - remediation: `data/governance/policy_actions/data.json` (which actions fix which policy) and
     `data/governance/remediation_catalog/data.json` (impact, reversible, auto-eligible);
   - control mapping for the compliance reports: `compliance/controls.yml` (at the repository root).
2. **Test** (the same checks CI runs):

   ```bash
   opa fmt --write policies/
   opa check --strict policies/governance policies/data policies/tests
   opa test --coverage --threshold 90 policies/governance policies/data policies/tests
   python3 scripts/golden_decisions.py            # the fixture agents still get the expected decisions
   python3 scripts/golden_decisions.py --update   # only after an intended change; review the diff
   pytest schemas/tests compliance/tests
   ```

   Add unit tests in `policies/tests/` for every new rule, and a fixture in `policies/fixtures/` when a new kind of
   agent is needed.
3. **Review and merge.** Open a pull request; CI runs the checks again; the governance owner approves.
4. **Publish.** Sync the project in AAP, then launch **Publish Governance Policies** with the profile that should be
   live (`aigov_policy_profile: production`, `demo` or `default`; see RB-01). The job tests the bundle with the
   server's OPA image and **refuses** it on any failure; after publishing it asks the live server for the golden
   decisions and **rolls back** on a mismatch.
5. **Re-evaluate.** Launch **Run Nightly Assessment** (or wait for 02:00 UTC). Findings open and close according to
   the new policy; a fixed agent's findings close as `no_longer_detected`.

## Verification

- The Publish job's last line names the bundle revision (your commit) and the policies served.
- The assessment's summary (Publish Assessment Summary job, or the *Executive Overview* dashboard) shows the expected
  change in findings.

## Rollback

Revert the commit, sync, and publish again. Publishing keeps the previous bundle until the new one passes, so a
failed publish needs no rollback.

## Audit evidence

The pull request and review, CI results, the Publish job (bundle revision = Git commit), and every evaluation
record, which stores the bundle revision it was made with.

## Dry run

| Step | Where | Result |
|---|---|---|
| Refusal of a failing bundle (`aigov_publish_self_test: true`) | mk6hb, T1.08 | Passed |
| Change end to end (fixtures, golden decisions, tests, publish) | T1.05 added a fixture agent and its golden decisions this way; T2.01 added the remediation policies | Passed |
