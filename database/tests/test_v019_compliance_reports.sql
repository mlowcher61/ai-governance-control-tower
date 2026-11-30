-- SQL assertions for V019: the evidence for the compliance reports on seeded history, the Remediation Evidence Record
-- with its hash-chain proof, and the append-only report record (auditor only).
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  IF NOT has_function_privilege('aigov_auditor', 'api.compliance_evidence(timestamp with time zone,timestamp with time zone)', 'EXECUTE')
     OR NOT has_function_privilege('aigov_auditor', 'api.remediation_evidence(uuid)', 'EXECUTE')
     OR NOT has_function_privilege('aigov_auditor', 'api.record_compliance_report(jsonb)', 'EXECUTE')
     OR has_function_privilege('aigov_reader', 'api.compliance_evidence(timestamp with time zone,timestamp with time zone)', 'EXECUTE')
     OR has_function_privilege('aigov_remediator', 'api.record_compliance_report(jsonb)', 'EXECUTE')
     OR has_table_privilege('grafana_ro', 'aigov.compliance_reports', 'SELECT') THEN
    RAISE EXCEPTION 'V019 grants are wrong';
  END IF;
END $$;

INSERT INTO aigov.cloud_accounts (id, provider, account_ref) VALUES ('00000000-0000-0000-0000-00000000f901', 'aws', '919191919191');
INSERT INTO aigov.governance_runs (id, run_type, trigger_type, started_at) VALUES
  ('00000000-0000-0000-0000-00000000f902', 'assessment', 'schedule', '2001-06-02 02:00+00'),
  ('00000000-0000-0000-0000-00000000f903', 'remediation', 'manual', '2001-06-03 10:00+00');
INSERT INTO aigov.ai_agents (id, provider, platform, account_id, region, external_id, resource_ref, name, content_hash, compliance_status, risk_category, risk_score) VALUES
  ('00000000-0000-0000-0000-00000000f911', 'aws', 'aws.bedrock_agentcore_runtime', '00000000-0000-0000-0000-00000000f901', 'r', 'c1', 'arn:c1', 'comp-one', 'h', 'noncompliant', 'critical', 90),
  ('00000000-0000-0000-0000-00000000f912', 'aws', 'aws.bedrock_agentcore_runtime', '00000000-0000-0000-0000-00000000f901', 'r', 'c2', 'arn:c2', 'comp-two', 'h', 'compliant', 'low', 10);
INSERT INTO aigov.discovery_runs (governance_run_id, provider, scope, started_at, status) VALUES
  ('00000000-0000-0000-0000-00000000f902', 'aws', '{}', '2001-06-02 02:00+00', 'succeeded'),
  ('00000000-0000-0000-0000-00000000f902', 'aws', '{}', '2001-06-02 03:00+00', 'partial');
INSERT INTO aigov.policy_evaluations (id, agent_id, governance_run_id, bundle_revision, input_hash, overall_status, risk_score, risk_category, risk_factors, evaluated_at, purpose) VALUES
  ('00000000-0000-0000-0000-00000000f921', '00000000-0000-0000-0000-00000000f911', '00000000-0000-0000-0000-00000000f902', 'abc1234', 'i', 'noncompliant', 90, 'critical', '[]', '2001-06-02 02:05+00', 'assessment'),
  ('00000000-0000-0000-0000-00000000f922', '00000000-0000-0000-0000-00000000f912', '00000000-0000-0000-0000-00000000f902', 'abc1234', 'i', 'compliant', 10, 'low', '[]', '2001-06-02 02:05+00', 'assessment'),
  ('00000000-0000-0000-0000-00000000f923', '00000000-0000-0000-0000-00000000f911', '00000000-0000-0000-0000-00000000f903', 'abc1234', 'i', 'compliant', 20, 'low', '[]', '2001-06-03 10:30+00', 'verification');
INSERT INTO aigov.policy_results (evaluation_id, policy_id, policy_version, decision, severity, explanation, controls) VALUES
  ('00000000-0000-0000-0000-00000000f921', 'AIGOV-IAM-001', '1', 'fail', 'critical', 'admin', ARRAY['CIS-AWS-v7:7.1.3']),
  ('00000000-0000-0000-0000-00000000f921', 'AIGOV-OWN-001', '1', 'unknown', 'high', 'no evidence', ARRAY['NIST-AI-RMF:GOVERN-2.1']),
  ('00000000-0000-0000-0000-00000000f922', 'AIGOV-IAM-001', '1', 'pass', 'critical', 'ok', ARRAY['CIS-AWS-v7:7.1.3']),
  ('00000000-0000-0000-0000-00000000f923', 'AIGOV-IAM-001', '1', 'pass', 'critical', 'fixed', ARRAY['CIS-AWS-v7:7.1.3']);
INSERT INTO aigov.findings (id, agent_id, policy_id, finding_type, severity, fingerprint, deterministic_explanation, status, first_detected_at, resolved_at, resolution) VALUES
  ('00000000-0000-0000-0000-00000000f931', '00000000-0000-0000-0000-00000000f911', 'AIGOV-IAM-001', 'violation', 'critical', 'x1', 'admin', 'resolved', '2001-06-02 02:05+00', '2001-06-03 10:30+00', 'remediated'),
  ('00000000-0000-0000-0000-00000000f932', '00000000-0000-0000-0000-00000000f911', 'AIGOV-TAG-001', 'violation', 'medium', 'x2', 'tags', 'risk_accepted', '2001-06-02 02:05+00', NULL, NULL);
INSERT INTO aigov.remediation_actions (id, governance_run_id, finding_id, action_type, mode, status, authz_decision, planned_change, pre_state, post_state,
                                       attempt_number, created_at, updated_at, aap_job_ids) VALUES
  ('00000000-0000-0000-0000-00000000f941', '00000000-0000-0000-0000-00000000f903', '00000000-0000-0000-0000-00000000f931', 'iam_replace_managed_policy', 'enforce',
   'verified', '{"approval_required": "yes", "allowed": true}', '{"route": {"route": "approval"}, "detach": ["AdministratorAccess"]}',
   '{"managed_policies": ["AdministratorAccess"]}', '{"managed_policies": ["approved"]}', 1, '2001-06-03 10:00+00', '2001-06-03 10:30+00', ARRAY[501, 502]);
INSERT INTO aigov.approvals (remediation_action_id, approvers_required, decision, decided_by, decision_notes, decided_at) VALUES
  ('00000000-0000-0000-0000-00000000f941', ARRAY['AI Governance Approvers'], 'approved', 'approver@example.com', 'least privilege', '2001-06-03 10:10+00');
SELECT aigov.audit('remediation.planned', 'service', 'aap', 'aap', '00000000-0000-0000-0000-00000000f903', '00000000-0000-0000-0000-00000000f911',
                   '00000000-0000-0000-0000-00000000f931', remediation_action_id => '00000000-0000-0000-0000-00000000f941');
SELECT aigov.audit('approval.decided', 'human', 'approver@example.com', 'ao', '00000000-0000-0000-0000-00000000f903', '00000000-0000-0000-0000-00000000f911',
                   '00000000-0000-0000-0000-00000000f931', details => '{"kind": "remediation", "decision": "approved"}',
                   remediation_action_id => '00000000-0000-0000-0000-00000000f941');
INSERT INTO aigov.audit_checkpoints (checked_at, verified_from_id, verified_to_id, status) SELECT '2001-06-03 11:00+00', 0, max(id), 'intact' FROM aigov.audit_events;
INSERT INTO aigov.change_events (event_id, received_at, event_time, event_source, event_name, status, raw) VALUES
  ('ce-c1', '2001-06-02 12:00+00', '2001-06-02 11:59+00', 'iam.amazonaws.com', 'AttachRolePolicy', 'mapped', '{}'),
  ('ce-c2', '2001-06-02 12:05+00', '2001-06-02 12:04+00', 'iam.amazonaws.com', 'GetRole', 'ignored', '{}');

DO $$
DECLARE ev jsonb; rec jsonb; r json; pol jsonb;
BEGIN
  EXECUTE 'SET LOCAL ROLE aigov_auditor';
  PERFORM set_config('request.jwt.claims', '{"role": "aigov_auditor", "sub": "report-test"}', true);
  ev := api.compliance_evidence('2001-06-01 00:00+00', '2001-06-08 00:00+00')::jsonb;
  rec := api.remediation_evidence('00000000-0000-0000-0000-00000000f903')::jsonb;
  BEGIN
    PERFORM api.compliance_evidence('2001-06-08 00:00+00', '2001-06-01 00:00+00');
    RAISE EXCEPTION 'reversed period accepted';
  EXCEPTION WHEN raise_exception THEN RAISE; WHEN OTHERS THEN NULL;
  END;
  RESET ROLE;

  IF (ev #>> '{discovery,runs}')::int <> 2 OR (ev #>> '{discovery,partial}')::int <> 1 THEN RAISE EXCEPTION 'discovery wrong: %', ev -> 'discovery'; END IF;
  SELECT x INTO pol FROM jsonb_array_elements(ev -> 'policy_results') x WHERE x ->> 'policy_id' = 'AIGOV-IAM-001';
  IF (pol ->> 'pass')::int < 1 OR (pol ->> 'fail')::int < 1 OR NOT (pol -> 'failing_agents') ? 'comp-one'
     OR NOT (pol -> 'library_controls') ? 'CIS-AWS-v7:7.1.3' THEN
    RAISE EXCEPTION 'policy_results wrong: %', pol;
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(ev -> 'policy_results') x WHERE x ->> 'policy_id' = 'AIGOV-OWN-001' AND (x -> 'unknown_agents') ? 'comp-one') THEN
    RAISE EXCEPTION 'unknown agents missing';
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(ev #> '{findings,exceptions}') x WHERE x ->> 'status' = 'risk_accepted' AND x ->> 'agent' = 'comp-one') THEN
    RAISE EXCEPTION 'risk acceptance exception missing';
  END IF;
  IF (ev #>> '{findings,resolved_in_period}')::int < 1 OR (ev #>> '{findings,resolved_by_resolution,remediated}')::int < 1 THEN
    RAISE EXCEPTION 'resolved findings wrong';
  END IF;
  IF (ev #>> '{mttr,remediated}')::int <> 1 OR (ev #>> '{mttr,mean_minutes}')::numeric <> 1945.00 OR (ev #>> '{mttr,after_approval}')::int <> 1 THEN
    RAISE EXCEPTION 'mttr wrong: %', ev -> 'mttr';
  END IF;
  IF (ev #>> '{remediations,by_status,verified}')::int <> 1 OR jsonb_array_length(ev #> '{remediations,executed}') <> 1
     OR ev #>> '{remediations,executed,0,governance_run_id}' <> '00000000-0000-0000-0000-00000000f903' THEN
    RAISE EXCEPTION 'remediations wrong: %', ev -> 'remediations';
  END IF;
  IF jsonb_array_length(ev -> 'approvals') <> 1 OR ev #>> '{approvals,0,decided_by}' <> 'approver@example.com'
     OR ev #>> '{approvals,0,notes}' <> 'least privilege' OR jsonb_array_length(ev -> 'approval_gaps') <> 0 THEN
    RAISE EXCEPTION 'approvals wrong';
  END IF;
  IF (ev #>> '{audit_chain,checks}')::int <> 1 OR (ev #>> '{audit_chain,broken}')::int <> 0 THEN RAISE EXCEPTION 'audit chain wrong'; END IF;
  IF ev #>> '{bundle_revisions,0,revision}' <> 'abc1234' OR NOT (ev #>> '{bundle_revisions,0,is_commit}')::boolean THEN
    RAISE EXCEPTION 'bundle revisions wrong: %', ev -> 'bundle_revisions';
  END IF;
  IF (ev #>> '{monitoring,change_events,received}')::int <> 2 OR (ev #>> '{monitoring,change_events,mapped}')::int <> 1 THEN
    RAISE EXCEPTION 'monitoring wrong';
  END IF;
  IF jsonb_array_length(ev -> 'remediation_runs') <> 1 OR (ev #>> '{remediation_runs,0,remediations}')::int <> 1 THEN
    RAISE EXCEPTION 'remediation runs wrong';
  END IF;

  -- Remediation Evidence Record: approval with identity and notes, before/after state, verification, chain proof
  IF rec #>> '{remediations,0,status}' <> 'verified' OR rec #>> '{remediations,0,route,route}' <> 'approval'
     OR rec #> '{remediations,0,pre_state,managed_policies}' <> '["AdministratorAccess"]'
     OR (rec #> '{remediations,0,planned_change}') ? 'route' THEN
    RAISE EXCEPTION 'remediation record wrong: %', rec -> 'remediations';
  END IF;
  IF rec #>> '{approvals,0,decided_by}' <> 'approver@example.com' OR rec #>> '{approvals,0,notes}' <> 'least privilege' THEN
    RAISE EXCEPTION 'approval record wrong';
  END IF;
  IF NOT EXISTS (SELECT FROM jsonb_array_elements(rec -> 'evaluations') x WHERE x ->> 'purpose' = 'verification'
                 AND x #>> '{results,0,decision}' = 'pass' AND x ->> 'bundle_revision' = 'abc1234') THEN
    RAISE EXCEPTION 'verification evaluation missing';
  END IF;
  IF (rec #>> '{chain_proof,events}')::int <> 2 OR NOT (rec #>> '{chain_proof,hashes_valid}')::boolean
     OR NOT (rec #>> '{chain_proof,links_valid}')::boolean OR rec #>> '{chain_proof,covered_by_check,status}' <> 'intact' THEN
    RAISE EXCEPTION 'chain proof wrong: %', rec -> 'chain_proof';
  END IF;
  IF rec #>> '{audit_events,0,event_type}' <> 'remediation.planned' OR rec #>> '{audit_events,1,actor_type}' <> 'human' THEN
    RAISE EXCEPTION 'audit events not in chain order';
  END IF;
  IF rec -> 'completeness' IS NULL THEN RAISE EXCEPTION 'completeness missing'; END IF;

  -- The report record: auditor only, audited, sha checked
  EXECUTE 'SET LOCAL ROLE aigov_auditor';
  r := api.record_compliance_report(jsonb_build_object('report_type', 'control_evidence', 'period_start', '2001-06-01T00:00:00Z',
         'period_end', '2001-06-08T00:00:00Z', 'manifest_sha256', repeat('a', 64), 'files', '[{"name": "pack.md"}]'::jsonb,
         'storage_uri', 's3://aigov-evidence/reports/x/', 'bundle_revision', 'abc1234', 'audit_chain', '{"status": "intact"}'::jsonb, 'job_ref', '77'));
  BEGIN
    PERFORM api.record_compliance_report(jsonb_build_object('report_type', 'posture', 'manifest_sha256', repeat('b', 64),
                                         'files', 'not-an-array', 'storage_uri', 's3://x'));
    RAISE EXCEPTION 'non-array files accepted';
  EXCEPTION WHEN raise_exception THEN RAISE; WHEN OTHERS THEN NULL;
  END;
  BEGIN
    PERFORM api.record_compliance_report('{"report_type": "posture", "manifest_sha256": "nothex", "files": [], "storage_uri": "s3://x"}');
    RAISE EXCEPTION 'bad sha accepted';
  EXCEPTION WHEN raise_exception THEN RAISE; WHEN OTHERS THEN NULL;
  END;
  RESET ROLE;
  IF NOT EXISTS (SELECT FROM reporting.compliance_reports WHERE report_id = (r ->> 'report_id')::uuid AND files = 1 AND chain_status = 'intact') THEN
    RAISE EXCEPTION 'report record missing';
  END IF;
  IF NOT EXISTS (SELECT FROM aigov.audit_events WHERE event_type = 'compliance.report_generated' AND details ->> 'report_id' = r ->> 'report_id') THEN
    RAISE EXCEPTION 'report not audited';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v019_compliance_reports: all assertions passed'
