-- SQL assertions for V023: the ROI estimate from customer inputs and measured activity (90-day window, annualized),
-- every input listed (set or not), inputs validated, the registry role loads them and the auditor reads the estimate.
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF NOT has_function_privilege('aigov_registry', 'api.load_roi_assumptions(jsonb,text,text)', 'EXECUTE')
     OR has_function_privilege('aigov_reader', 'api.load_roi_assumptions(jsonb,text,text)', 'EXECUTE')
     OR NOT has_function_privilege('aigov_auditor', 'api.roi_estimate()', 'EXECUTE')
     OR has_table_privilege('grafana_ro', 'aigov.roi_assumptions', 'SELECT')
     OR NOT has_table_privilege('grafana_ro', 'reporting.roi_line_items', 'SELECT') THEN
    RAISE EXCEPTION 'V023 grants are wrong';
  END IF;
  -- before any input: every input is listed as not set and the estimate says what is missing
  IF (SELECT count(*) FROM reporting.roi_assumptions WHERE status = 'not set') <> 13 THEN RAISE EXCEPTION 'catalog not listed'; END IF;
  IF (SELECT label FROM reporting.roi_result) NOT LIKE 'estimate (incomplete: loaded_hourly_rate%' OR (SELECT annual_value FROM reporting.roi_result) IS NOT NULL THEN
    RAISE EXCEPTION 'missing inputs not reported';
  END IF;
END $$;

-- measured activity in the window: 2 automatic and 1 approved verified fix, 6 AI explanations
INSERT INTO aigov.cloud_accounts (id, provider, account_ref) VALUES ('00000000-0000-0000-0000-00000000fd01', 'aws', '313131313131');
INSERT INTO aigov.governance_runs (id, run_type, trigger_type) VALUES ('00000000-0000-0000-0000-00000000fd02', 'remediation', 'manual');
INSERT INTO aigov.ai_agents (id, provider, platform, account_id, region, external_id, resource_ref, name, content_hash) VALUES
  ('00000000-0000-0000-0000-00000000fd11', 'aws', 'aws.bedrock_agentcore_runtime', '00000000-0000-0000-0000-00000000fd01', 'r', 'roi1', 'arn:roi1', 'roi-one', 'h');
INSERT INTO aigov.findings (id, agent_id, policy_id, finding_type, severity, fingerprint, deterministic_explanation, status, first_detected_at, resolved_at, resolution)
SELECT ('00000000-0000-0000-0000-00000000fd2' || g)::uuid, '00000000-0000-0000-0000-00000000fd11', 'AIGOV-TAG-001', 'violation', 'medium', 'roi' || g, 'x',
       'resolved', now() - interval '2 days', now() - interval '2 days' + make_interval(hours => g), 'remediated'
FROM generate_series(1, 3) g;
INSERT INTO aigov.remediation_actions (id, governance_run_id, finding_id, action_type, mode, status, authz_decision, planned_change, attempt_number, created_at, updated_at)
SELECT ('00000000-0000-0000-0000-00000000fd3' || g)::uuid, '00000000-0000-0000-0000-00000000fd02', ('00000000-0000-0000-0000-00000000fd2' || g)::uuid,
       'agentcore_apply_governance_tags', 'enforce', 'verified', '{}',
       jsonb_build_object('route', jsonb_build_object('route', CASE WHEN g = 3 THEN 'approval' ELSE 'auto' END)), 1,
       now() - interval '2 days', now() - interval '2 days' + make_interval(hours => g)
FROM generate_series(1, 3) g;
INSERT INTO aigov.approvals (remediation_action_id, approvers_required, decision, decided_by, decided_at) VALUES
  ('00000000-0000-0000-0000-00000000fd33', ARRAY['x'], 'approved', 'approver@example.com', now() - interval '2 days' + interval '30 minutes');
SELECT aigov.audit('ai.explanation_generated', 'ai', 'llm', 'ao') FROM generate_series(1, 6);

DO $$
DECLARE r record; e json;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_registry';
  PERFORM set_config('request.jwt.claims', '{"role": "aigov_registry", "sub": "roi-test"}', true);
  BEGIN
    PERFORM api.load_roi_assumptions('{"hourly": 95}', 'test');
    RAISE EXCEPTION 'unknown input accepted';
  EXCEPTION WHEN raise_exception THEN RAISE; WHEN OTHERS THEN NULL;
  END;
  BEGIN
    PERFORM api.load_roi_assumptions('{"loaded_hourly_rate": -1}', 'test');
    RAISE EXCEPTION 'negative input accepted';
  EXCEPTION WHEN raise_exception THEN RAISE; WHEN OTHERS THEN NULL;
  END;
  PERFORM api.load_roi_assumptions('{"loaded_hourly_rate": 95, "baseline_manual_minutes_per_remediation": 120, "review_minutes_per_approval": 10,
    "subscription_share_per_year": 20000, "infrastructure_per_year": 6000, "llm_tokens_per_explanation": 1500, "llm_price_per_million_tokens": 1.0,
    "operating_hours_per_month": 8, "baseline_manual_detect_hours": 84, "baseline_manual_remediate_hours": 72,
    "avoided_incident_cost_per_year": null}', 'illustrative test values', 'USD');
  RESET ROLE;

  SELECT * INTO r FROM reporting.roi_result;
  IF r.remediations_automatic <> 2 OR r.remediations_after_approval <> 1 OR r.ai_explanations <> 6 THEN RAISE EXCEPTION 'measured wrong: %', r; END IF;
  IF r.labor_savings <> 2247.45 OR r.llm_inference <> 0.04 OR r.operating_effort <> 9120 OR r.annual_value <> 2247.45
     OR r.annual_cost <> 35120.04 OR r.net_annual_value <> -32872.59 OR r.roi_pct <> -93.6 OR r.payback_months <> 187.5 THEN
    RAISE EXCEPTION 'ROI figures wrong: %', r;
  END IF;
  IF r.label <> 'estimate' OR r.currency <> 'USD' OR r.approval_wait_minutes <> 30.0 THEN RAISE EXCEPTION 'label/currency/wait wrong: %', r; END IF;
  IF (SELECT kind FROM reporting.roi_line_items WHERE item = 'Labor savings') <> 'estimate'
     OR (SELECT kind FROM reporting.roi_line_items WHERE item = 'Subscription share (AAP, automation orchestrator)') <> 'customer input'
     OR (SELECT amount FROM reporting.roi_line_items WHERE item = 'Avoided incident cost') IS NOT NULL
     OR (SELECT count(*) FROM reporting.roi_line_items) <> 10 THEN
    RAISE EXCEPTION 'line items wrong';
  END IF;
  IF (SELECT hours FROM reporting.roi_response_times WHERE measure = 'time to remediate' AND kind = 'customer input') <> 72
     OR (SELECT hours FROM reporting.roi_response_times WHERE measure = 'time to remediate' AND kind = 'measured') <> 2.00 THEN
    RAISE EXCEPTION 'response times wrong';
  END IF;
  IF (SELECT status FROM reporting.roi_assumptions WHERE key = 'loaded_hourly_rate') <> 'customer input'
     OR (SELECT status FROM reporting.roi_assumptions WHERE key = 'avoided_incident_cost_per_year') <> 'not set' THEN
    RAISE EXCEPTION 'assumption status wrong';
  END IF;
  IF NOT EXISTS (SELECT FROM aigov.audit_events WHERE event_type = 'roi.assumptions_loaded' AND details ->> 'source' = 'illustrative test values') THEN
    RAISE EXCEPTION 'load not audited';
  END IF;
  EXECUTE 'SET LOCAL ROLE aigov_auditor';
  e := api.roi_estimate();
  RESET ROLE;
  IF json_array_length(e -> 'line_items') <> 10 OR (e -> 'result' ->> 'roi_pct')::numeric <> -93.6 OR json_array_length(e -> 'assumptions') <> 13 THEN
    RAISE EXCEPTION 'roi_estimate wrong';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v023_roi_model: all assertions passed'
