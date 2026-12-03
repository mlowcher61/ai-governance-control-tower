-- SQL assertions for V026: the sweep expires a remediation awaiting approval only after approval_stale_minutes (the AO
-- approval window plus a margin), while planned, approved and stuck executing remediations keep stale_minutes.
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF NOT has_function_privilege('aigov_remediator', 'api.reconcile_sweep(integer,integer,integer)', 'EXECUTE')
     OR has_function_privilege('aigov_reader', 'api.reconcile_sweep(integer,integer,integer)', 'EXECUTE') THEN
    RAISE EXCEPTION 'reconcile_sweep grants are wrong';
  END IF;
  IF to_regprocedure('api.reconcile_sweep(integer,integer)') IS NOT NULL THEN RAISE EXCEPTION 'the old two-argument sweep still exists'; END IF;
END $$;
INSERT INTO aigov.cloud_accounts (id, provider, account_ref) VALUES ('00000000-0000-0000-0000-00000000f601', 'aws', '777766662626');
INSERT INTO aigov.governance_runs (id, run_type, trigger_type) VALUES ('00000000-0000-0000-0000-00000000f602', 'remediation', 'manual');
INSERT INTO aigov.ai_agents (id, provider, platform, account_id, region, external_id, resource_ref, name, content_hash) VALUES
  ('00000000-0000-0000-0000-00000000f611', 'aws', 'aws.bedrock_agentcore_runtime', '00000000-0000-0000-0000-00000000f601', 'r', 't1', 'arn:t1', 't1', 'h');
INSERT INTO aigov.findings (id, agent_id, policy_id, finding_type, severity, fingerprint, deterministic_explanation, status) VALUES
  ('00000000-0000-0000-0000-00000000f621', '00000000-0000-0000-0000-00000000f611', 'AIGOV-IAM-001', 'violation', 'critical', 'g1', 'x', 'awaiting_approval'),
  ('00000000-0000-0000-0000-00000000f622', '00000000-0000-0000-0000-00000000f611', 'AIGOV-TAG-001', 'violation', 'medium', 'g2', 'x', 'remediating'),
  ('00000000-0000-0000-0000-00000000f623', '00000000-0000-0000-0000-00000000f611', 'AIGOV-REG-001', 'violation', 'high', 'g3', 'x', 'awaiting_approval');
INSERT INTO aigov.remediation_actions (id, governance_run_id, finding_id, action_type, mode, status, authz_decision, attempt_number, updated_at) VALUES
  -- waiting 3 hours: still inside the 4-hour approval window, must NOT expire
  ('00000000-0000-0000-0000-00000000f631', '00000000-0000-0000-0000-00000000f602', '00000000-0000-0000-0000-00000000f621', 'iam_replace_managed_policy', 'enforce', 'awaiting_approval', '{}', 1, now() - interval '3 hours'),
  -- executing for 3 hours: stuck, released after stale_minutes (120)
  ('00000000-0000-0000-0000-00000000f632', '00000000-0000-0000-0000-00000000f602', '00000000-0000-0000-0000-00000000f622', 'agentcore_apply_governance_tags', 'enforce', 'executing', '{}', 1, now() - interval '3 hours'),
  -- waiting 6 hours: past the window plus margin, expires
  ('00000000-0000-0000-0000-00000000f633', '00000000-0000-0000-0000-00000000f602', '00000000-0000-0000-0000-00000000f623', 'agentcore_apply_governance_tags', 'enforce', 'awaiting_approval', '{}', 1, now() - interval '6 hours');

DO $$
DECLARE r json;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_remediator';
  PERFORM set_config('request.jwt.claims', '{"role": "aigov_remediator", "sub": "sweep-test"}', true);
  r := api.reconcile_sweep(120, 24);   -- approval_stale_minutes defaults to 300
  RESET ROLE;
  IF EXISTS (SELECT FROM json_array_elements_text(r -> 'expired_remediations') x WHERE x = '00000000-0000-0000-0000-00000000f631') THEN
    RAISE EXCEPTION 'an approval inside the window was expired: %', r;
  END IF;
  IF NOT EXISTS (SELECT FROM json_array_elements_text(r -> 'expired_remediations') x WHERE x = '00000000-0000-0000-0000-00000000f633') THEN
    RAISE EXCEPTION 'an approval past the window was not expired: %', r;
  END IF;
  IF NOT EXISTS (SELECT FROM json_array_elements_text(r -> 'failed_remediations') x WHERE x = '00000000-0000-0000-0000-00000000f632') THEN
    RAISE EXCEPTION 'a stuck execution was not released after stale_minutes: %', r;
  END IF;
  IF (SELECT status FROM aigov.remediation_actions WHERE id = '00000000-0000-0000-0000-00000000f631') <> 'awaiting_approval' THEN
    RAISE EXCEPTION 'the waiting approval changed';
  END IF;
  IF (SELECT details ->> 'notes' FROM aigov.audit_events WHERE remediation_action_id = '00000000-0000-0000-0000-00000000f633'
        AND event_type = 'approval.decided') NOT LIKE '%300 minutes%' THEN
    RAISE EXCEPTION 'the expiry note does not name the approval threshold';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v026_approval_stale_threshold: all assertions passed'
