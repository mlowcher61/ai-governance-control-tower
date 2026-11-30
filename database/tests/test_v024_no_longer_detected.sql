-- SQL assertions for V024: WF-02's no_longer_detected outcome resolves the finding when the run's live reassessment
-- (purpose pre_remediation) shows the finding's policy passing; it leaves the finding open without such evidence.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO aigov.cloud_accounts (id, provider, account_ref) VALUES ('00000000-0000-0000-0000-00000000a241', 'aws', '999900002424');
INSERT INTO aigov.ai_agents (id, provider, platform, account_id, region, external_id, resource_ref, name, content_hash)
VALUES ('00000000-0000-0000-0000-00000000a242', 'aws', 'aws.bedrock_agentcore_runtime', '00000000-0000-0000-0000-00000000a241', 'r', 'v24', 'arn:v24', 'v24', 'h');
-- two open violations: IAM-001 (the reassessment passes) and TAG-001 (the reassessment still fails)
INSERT INTO aigov.findings (id, agent_id, policy_id, finding_type, severity, fingerprint, deterministic_explanation) VALUES
  ('00000000-0000-0000-0000-00000000a243', '00000000-0000-0000-0000-00000000a242', 'AIGOV-IAM-001', 'violation', 'critical', 'f1', 'x'),
  ('00000000-0000-0000-0000-00000000a244', '00000000-0000-0000-0000-00000000a242', 'AIGOV-TAG-001', 'violation', 'medium', 'f2', 'x'),
  ('00000000-0000-0000-0000-00000000a249', '00000000-0000-0000-0000-00000000a242', 'AIGOV-OWN-001', 'violation', 'high', 'f3', 'x');
INSERT INTO aigov.governance_runs (id, run_type, trigger_type) VALUES
  ('00000000-0000-0000-0000-00000000a245', 'remediation', 'event'),
  ('00000000-0000-0000-0000-00000000a248', 'remediation', 'event');
INSERT INTO aigov.policy_evaluations (id, governance_run_id, agent_id, bundle_revision, input_hash, overall_status, risk_score,
                                      risk_category, risk_factors, purpose) VALUES
  ('00000000-0000-0000-0000-00000000a246', '00000000-0000-0000-0000-00000000a245', '00000000-0000-0000-0000-00000000a242', 'r', 'i',
   'noncompliant', 10, 'low', '[]', 'pre_remediation');
INSERT INTO aigov.policy_results (evaluation_id, policy_id, policy_version, decision, severity, explanation) VALUES
  ('00000000-0000-0000-0000-00000000a246', 'AIGOV-IAM-001', '1', 'pass', 'critical', 'no admin'),
  ('00000000-0000-0000-0000-00000000a246', 'AIGOV-TAG-001', '1', 'fail', 'medium', 'tags missing'),
  ('00000000-0000-0000-0000-00000000a246', 'AIGOV-OWN-001', '1', 'pass', 'high', 'owner approved');
DO $$
DECLARE r json;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_remediator';
  -- the policy passes in this run's reassessment: resolved
  r := api.record_outcome('00000000-0000-0000-0000-00000000a245', '00000000-0000-0000-0000-00000000a243', 'no_longer_detected', '["t"]');
  IF NOT (r ->> 'finding_resolved')::boolean THEN RAISE EXCEPTION 'passing policy not resolved: %', r; END IF;
  -- the policy still fails: left open
  r := api.record_outcome('00000000-0000-0000-0000-00000000a245', '00000000-0000-0000-0000-00000000a244', 'no_longer_detected', '["t"]');
  IF (r ->> 'finding_resolved')::boolean THEN RAISE EXCEPTION 'failing policy resolved: %', r; END IF;
  -- no reassessment in THIS run (another run's evaluation does not count): left open
  r := api.record_outcome('00000000-0000-0000-0000-00000000a248', '00000000-0000-0000-0000-00000000a249', 'no_longer_detected', '["t"]');
  IF (r ->> 'finding_resolved')::boolean THEN RAISE EXCEPTION 'resolved without this run''s evidence: %', r; END IF;
  -- other outcomes never resolve
  r := api.record_outcome('00000000-0000-0000-0000-00000000a245', '00000000-0000-0000-0000-00000000a249', 'detect_only', '["t"]');
  IF (r ->> 'finding_resolved')::boolean THEN RAISE EXCEPTION 'detect_only resolved a finding'; END IF;
  RESET ROLE;
  IF (SELECT status || '/' || resolution FROM aigov.findings WHERE id = '00000000-0000-0000-0000-00000000a243') <> 'resolved/no_longer_detected'
     OR (SELECT latest_evaluation_id FROM aigov.findings WHERE id = '00000000-0000-0000-0000-00000000a243') <> '00000000-0000-0000-0000-00000000a246' THEN
    RAISE EXCEPTION 'finding not resolved with the reassessment';
  END IF;
  IF (SELECT count(*) FROM aigov.findings WHERE id IN ('00000000-0000-0000-0000-00000000a244', '00000000-0000-0000-0000-00000000a249') AND status = 'open') <> 2 THEN
    RAISE EXCEPTION 'findings without passing evidence were changed';
  END IF;
  IF (SELECT count(*) FROM aigov.audit_events WHERE event_type = 'finding.auto_closed' AND finding_id = '00000000-0000-0000-0000-00000000a243'
        AND details ->> 'via' = 'remediation.outcome') <> 1 THEN
    RAISE EXCEPTION 'resolution not audited';
  END IF;
  IF (SELECT count(*) FROM aigov.audit_events WHERE event_type = 'remediation.outcome'
        AND finding_id = '00000000-0000-0000-0000-00000000a243' AND (details ->> 'finding_resolved')::boolean) <> 1 THEN
    RAISE EXCEPTION 'outcome does not say the finding was resolved';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v024_no_longer_detected: all assertions passed'
