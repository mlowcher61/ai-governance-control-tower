-- SQL assertions for V021: recording a report about a run logs the event outside the run (run ID in the details),
-- and the run's Remediation Evidence Record neither includes report events nor loses its chain-check coverage.
\set ON_ERROR_STOP on
BEGIN;
INSERT INTO aigov.cloud_accounts (id, provider, account_ref) VALUES ('00000000-0000-0000-0000-00000000fb01', 'aws', '212121212121');
INSERT INTO aigov.governance_runs (id, run_type, trigger_type) VALUES ('00000000-0000-0000-0000-00000000fb02', 'remediation', 'manual');
SELECT aigov.audit('remediation.planned', 'service', 'aap', 'aap', '00000000-0000-0000-0000-00000000fb02');
-- an event V019 attached to the run before this fix
SELECT aigov.audit('compliance.report_generated', 'service', 'aap', 'aap', '00000000-0000-0000-0000-00000000fb02', details => '{"report_id": "old"}');
INSERT INTO aigov.audit_checkpoints (verified_from_id, verified_to_id, status) SELECT 0, max(id), 'intact' FROM aigov.audit_events;
DO $$
DECLARE r json; rec jsonb;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_auditor';
  PERFORM set_config('request.jwt.claims', '{"role": "aigov_auditor", "sub": "report-test"}', true);
  r := api.record_compliance_report(jsonb_build_object('report_type', 'remediation_evidence', 'governance_run_id', '00000000-0000-0000-0000-00000000fb02',
         'manifest_sha256', repeat('c', 64), 'files', '[]'::jsonb, 'storage_uri', 's3://x/'));
  rec := api.remediation_evidence('00000000-0000-0000-0000-00000000fb02')::jsonb;
  RESET ROLE;
  IF NOT EXISTS (SELECT FROM aigov.audit_events WHERE event_type = 'compliance.report_generated' AND governance_run_id IS NULL
                   AND details ->> 'report_id' = r ->> 'report_id' AND details ->> 'governance_run_id' = '00000000-0000-0000-0000-00000000fb02') THEN
    RAISE EXCEPTION 'report event not logged outside the run';
  END IF;
  IF (rec #>> '{chain_proof,events}')::int <> 1 OR rec #>> '{audit_events,0,event_type}' <> 'remediation.planned'
     OR rec #>> '{chain_proof,covered_by_check,status}' <> 'intact' THEN
    RAISE EXCEPTION 'record should hold only the run''s own event and stay covered: %', rec -> 'chain_proof';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v021_report_events_outside_runs: all assertions passed'
