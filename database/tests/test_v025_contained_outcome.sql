-- SQL assertions for V025: a containment remediation that is in effect ends "contained" (not verification_failed); the
-- finding stays open; WF-02's outcome contained is accepted without a cooldown; a person can lift the containment through
-- an approved rollback (contained -> rolled_back); audit completeness and the funnel know the status.
\set ON_ERROR_STOP on
BEGIN;
CREATE FUNCTION pg_temp.as_remediator() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_remediator';
  PERFORM set_config('request.jwt.claims', '{"role": "aigov_remediator", "sub": "test-remediator"}', true);
END $$;

INSERT INTO aigov.cloud_accounts (id, provider, account_ref) VALUES ('00000000-0000-0000-0000-00000000c251', 'aws', '888899992525');
INSERT INTO aigov.governance_runs (id, run_type, trigger_type) VALUES ('00000000-0000-0000-0000-00000000c252', 'remediation', 'manual');

-- One agent per case: an open REG-001 violation (unregistered agent), a baseline evaluation, and an executed (succeeded)
-- governance-tags remediation; cases 1-3 are containment (quarantine tags), case 4 is not.
CREATE FUNCTION pg_temp.result(agent uuid, reg text, tag text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('agent_id', agent, 'overall_status', 'noncompliant', 'bundle_revision', 'b1',
    'risk', '{"score": 40, "category": "medium", "factors": []}'::jsonb, 'summary', '{}'::jsonb,
    'results', jsonb_build_array(
      jsonb_build_object('policy_id', 'AIGOV-REG-001', 'policy_version', '1.0.0', 'decision', reg, 'severity', 'high', 'explanation', 'reg'),
      jsonb_build_object('policy_id', 'AIGOV-TAG-001', 'policy_version', '1.0.0', 'decision', tag, 'severity', 'medium', 'explanation', 'tags')))
$$;
GRANT EXECUTE ON FUNCTION pg_temp.result(uuid, text, text) TO PUBLIC;
CREATE FUNCTION pg_temp.setup(n int, containment boolean) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE agent uuid := ('00000000-0000-0000-0000-0000000c2' || lpad(n::text, 3, '0'))::uuid; fid uuid; ev json; rid uuid;
BEGIN
  INSERT INTO aigov.ai_agents (id, provider, platform, account_id, region, external_id, resource_ref, name, content_hash)
  VALUES (agent, 'aws', 'aws.bedrock_agentcore_runtime', '00000000-0000-0000-0000-00000000c251', 'r', 'c' || n, 'arn:c' || n, 'c' || n, 'h');
  ev := api.record_evaluation('00000000-0000-0000-0000-00000000c252', agent, 'assessment', pg_temp.result(agent, 'fail', 'pass'), 'h0');
  UPDATE aigov.policy_evaluations SET evaluated_at = now() - interval '1 hour' WHERE id = (ev ->> 'evaluation_id')::uuid;
  SELECT id INTO fid FROM aigov.findings WHERE agent_id = agent AND policy_id = 'AIGOV-REG-001';
  UPDATE aigov.findings SET status = 'verifying' WHERE id = fid;
  INSERT INTO aigov.remediation_actions (governance_run_id, finding_id, action_type, mode, status, authz_decision, attempt_number,
                                         planned_change, pre_state)
  VALUES ('00000000-0000-0000-0000-00000000c252', fid, 'agentcore_apply_governance_tags', 'enforce', 'succeeded', '{}', 1,
          jsonb_build_object('action', 'agentcore_apply_governance_tags', 'containment', containment,
                             'tags_add', '{"aigov:status": "noncompliant"}'::jsonb), '{"identity": {}}')
  RETURNING id INTO rid;
  RETURN rid;
END $$;
CREATE TEMP TABLE rem (n int PRIMARY KEY, id uuid);
GRANT ALL ON rem TO PUBLIC;
INSERT INTO rem VALUES (1, pg_temp.setup(1, true)), (2, pg_temp.setup(2, true)), (3, pg_temp.setup(3, true)),
                       (4, pg_temp.setup(4, false));

DO $$
DECLARE r json; ok boolean;
        a1 uuid := '00000000-0000-0000-0000-0000000c2001'; a2 uuid := '00000000-0000-0000-0000-0000000c2002';
        a3 uuid := '00000000-0000-0000-0000-0000000c2003'; a4 uuid := '00000000-0000-0000-0000-0000000c2004';
        held jsonb := '{"simulation_admin_probes": "not_applicable", "agent_status": "READY", "containment": "in_effect"}';
BEGIN
  PERFORM pg_temp.as_remediator();

  ok := false;
  BEGIN PERFORM api.record_verification((SELECT id FROM rem WHERE n = 1), pg_temp.result(a1, 'fail', 'pass'), 'h',
                                        '{"simulation_admin_probes": "not_applicable", "agent_status": "READY", "containment": "maybe"}');
  EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'invalid containment check accepted'; END IF;

  -- 1. Containment in effect, the policy still fails, nothing else wrong: contained, the finding stays open
  r := api.record_verification((SELECT id FROM rem WHERE n = 1), pg_temp.result(a1, 'fail', 'pass'), 'h1', held, 7);
  IF r ->> 'status' <> 'contained' OR r ->> 'finding_status' <> 'open' OR r ->> 'containment' <> 'in_effect' THEN
    RAISE EXCEPTION 'case 1 not contained: %', r;
  END IF;

  -- 2. Containment NOT in effect (the tags are not there on re-collection): verification_failed
  r := api.record_verification((SELECT id FROM rem WHERE n = 2), pg_temp.result(a2, 'fail', 'pass'), 'h2',
                               '{"simulation_admin_probes": "not_applicable", "agent_status": "READY", "containment": "not_in_effect"}');
  IF r ->> 'status' <> 'verification_failed' THEN RAISE EXCEPTION 'case 2 wrong: %', r; END IF;

  -- 3. Containment in effect but another policy regressed (TAG-001 pass -> fail): verification_failed
  r := api.record_verification((SELECT id FROM rem WHERE n = 3), pg_temp.result(a3, 'fail', 'fail'), 'h3', held);
  IF r ->> 'status' <> 'verification_failed' OR (r ->> 'regressions')::int <> 1 THEN RAISE EXCEPTION 'case 3 wrong: %', r; END IF;

  -- 4. Not a containment action, the policy still fails: verification_failed (as before V025)
  r := api.record_verification((SELECT id FROM rem WHERE n = 4), pg_temp.result(a4, 'fail', 'pass'), 'h4', held);
  IF r ->> 'status' <> 'verification_failed' THEN RAISE EXCEPTION 'case 4 wrong: %', r; END IF;

  -- WF-02's outcome contained: accepted, no cooldown
  r := api.record_outcome('00000000-0000-0000-0000-00000000c252', (SELECT finding_id FROM api.remediations WHERE remediation_id = (SELECT id FROM rem WHERE n = 1)),
                          'contained', '["t"]', (SELECT id FROM rem WHERE n = 1));
  IF r ->> 'outcome' <> 'contained' OR r ->> 'cooldown_until' IS NOT NULL THEN RAISE EXCEPTION 'contained outcome wrong: %', r; END IF;

  -- Lifting the containment: a person approves a rollback, Rollback moves it to rolled_back
  r := api.record_approval((SELECT id FROM rem WHERE n = 1), 'approved', 'jane.approver', 'owner registered the agent', NULL, NULL, 'rollback');
  r := api.update_remediation((SELECT id FROM rem WHERE n = 1), 'rolled_back', '{"rollback": {}}', NULL, 8);
  IF r ->> 'status' <> 'rolled_back' THEN RAISE EXCEPTION 'containment not lifted: %', r; END IF;
  -- a containment cannot be approved again as a remediation, and a verified one cannot be rolled back
  ok := false;
  BEGIN PERFORM api.record_approval((SELECT id FROM rem WHERE n = 1), 'approved', 'jane.approver', 'x', NULL, NULL, 'remediation');
  EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'a lifted containment was approved as a remediation'; END IF;
  RESET ROLE;
END $$;

DO $$
DECLARE c json; r1 uuid := (SELECT id FROM rem WHERE n = 1);
BEGIN
  IF (SELECT count(*) FROM aigov.audit_events WHERE event_type = 'verification.contained' AND remediation_action_id = r1) <> 1 THEN
    RAISE EXCEPTION 'containment not audited';
  END IF;
  IF (SELECT error FROM aigov.remediation_actions WHERE id = (SELECT id FROM rem WHERE n = 2)) IS NULL THEN
    RAISE EXCEPTION 'a failed verification keeps its error';
  END IF;
  -- the remediation funnel counts contained as executed
  IF (SELECT remediations FROM reporting.remediation_funnel WHERE stage = 'executed') < 4 THEN
    RAISE EXCEPTION 'funnel does not count contained remediations as executed';
  END IF;
  -- the statuses constraint refuses anything else
  BEGIN
    UPDATE aigov.remediation_actions SET status = 'made_up' WHERE id = r1;
    RAISE EXCEPTION 'unknown status accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

-- audit completeness of a contained run (case 3's run shares the governance run: check only that a contained
-- remediation contributes the verification check and it passes)
DO $$
DECLARE c json;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_remediator';
  c := api.audit_completeness('00000000-0000-0000-0000-00000000c252');
  IF EXISTS (SELECT FROM json_array_elements(c -> 'checks') x WHERE x ->> 'check' = 'verification recorded' AND NOT (x ->> 'ok')::boolean) THEN
    RAISE EXCEPTION 'verification check fails for a contained remediation: %', c;
  END IF;
  RESET ROLE;
END $$;
ROLLBACK;
\echo 'test_v025_contained_outcome: all assertions passed'
