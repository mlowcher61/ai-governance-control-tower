-- SQL assertions for V022: finished or quiet runs are offered once, with their audit events and AAP job IDs; running
-- runs that are still active are not; marking is idempotent; only the remediator may export.
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF NOT has_function_privilege('aigov_remediator', 'api.runs_to_trace(integer,integer)', 'EXECUTE')
     OR has_function_privilege('aigov_reader', 'api.mark_runs_traced(jsonb)', 'EXECUTE')
     OR NOT has_table_privilege('grafana_ro', 'reporting.trace_exports', 'SELECT') THEN
    RAISE EXCEPTION 'V022 grants are wrong';
  END IF;
END $$;
-- Remove what other tests or migrations may have left so the set is predictable inside this transaction
INSERT INTO aigov.trace_exports (governance_run_id, spans) SELECT id, 0 FROM aigov.governance_runs ON CONFLICT DO NOTHING;
INSERT INTO aigov.governance_runs (id, run_type, trigger_type, started_at, finished_at, status) VALUES
  ('00000000-0000-0000-0000-00000000fc01', 'assessment', 'schedule', now() - interval '2 hours', now() - interval '1 hour', 'succeeded'),
  ('00000000-0000-0000-0000-00000000fc02', 'remediation', 'manual', now() - interval '3 hours', NULL, 'running'),
  ('00000000-0000-0000-0000-00000000fc03', 'remediation', 'manual', now() - interval '10 minutes', NULL, 'running');
INSERT INTO aigov.audit_events (occurred_at, governance_run_id, event_type, actor_type, actor_id, source_system, source_ref, details, prev_hash, hash) VALUES
  (now() - interval '100 minutes', '00000000-0000-0000-0000-00000000fc01', 'discovery.run_started', 'service', 'aap', 'aap', '901', '{}', '', ''),
  (now() - interval '70 minutes', '00000000-0000-0000-0000-00000000fc01', 'policy.evaluated', 'policy', 'opa', 'opa', NULL, '{}', '', ''),
  (now() - interval '170 minutes', '00000000-0000-0000-0000-00000000fc02', 'remediation.planned', 'service', 'aap', 'aap', '950', '{}', '', ''),
  (now() - interval '160 minutes', '00000000-0000-0000-0000-00000000fc02', 'approval.decided', 'human', 'approver@example.com', 'ao', NULL, '{}', '', ''),
  (now() - interval '150 minutes', '00000000-0000-0000-0000-00000000fc02', 'remediation.executed', 'service', 'aap', 'aap', '951', '{}', '', ''),
  (now() - interval '5 minutes', '00000000-0000-0000-0000-00000000fc03', 'remediation.planned', 'service', 'aap', 'aap', '990', '{}', '', '');
DO $$
DECLARE r json; m json;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_remediator';
  PERFORM set_config('request.jwt.claims', '{"role": "aigov_remediator", "sub": "trace-test"}', true);
  r := api.runs_to_trace(50, 30);
  IF json_array_length(r) <> 2 THEN RAISE EXCEPTION 'expected the finished and the quiet run: %', r; END IF;
  IF r -> 0 ->> 'governance_run_id' <> '00000000-0000-0000-0000-00000000fc02' OR (r -> 0 -> 'aap_job_ids')::jsonb <> '[950, 951]'
     OR json_array_length(r -> 0 -> 'events') <> 3 OR r -> 0 ->> 'finished_at' IS NULL THEN
    RAISE EXCEPTION 'quiet remediation run wrong: %', r -> 0;
  END IF;
  IF (r -> 1 -> 'aap_job_ids')::jsonb <> '[901]' THEN RAISE EXCEPTION 'finished run jobs wrong: %', r -> 1; END IF;
  m := api.mark_runs_traced(json_build_array(json_build_object('governance_run_id', '00000000-0000-0000-0000-00000000fc02', 'spans', 3,
                                                               'aap_job_ids', json_build_array(950, 951)))::jsonb);
  IF (m ->> 'marked')::int <> 1 THEN RAISE EXCEPTION 'mark wrong'; END IF;
  m := api.mark_runs_traced('[{"governance_run_id": "00000000-0000-0000-0000-00000000fc02", "spans": 3}]');
  IF (m ->> 'marked')::int <> 0 THEN RAISE EXCEPTION 'marking twice should do nothing'; END IF;
  IF json_array_length(api.runs_to_trace(50, 30)) <> 1 THEN RAISE EXCEPTION 'an exported run was offered again'; END IF;
  RESET ROLE;
  IF (SELECT trace_id FROM reporting.trace_exports WHERE governance_run_id = '00000000-0000-0000-0000-00000000fc02')
     <> '0000000000000000000000000000fc02' THEN
    RAISE EXCEPTION 'trace id wrong';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v022_trace_exports: all assertions passed'
