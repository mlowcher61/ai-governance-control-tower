-- V021 (T3.08): a report about a governance run must not change the run's own audit trail.
--   V019 logged compliance.report_generated with the run's governance_run_id, so each Remediation Evidence Record
--   added an event to the trail it documents (and its newest event was never covered by a chain check yet).
--   api.record_compliance_report now logs the event without a run (the run ID is in the details), and
--   api.remediation_evidence leaves report events out of a run's trail. Events already written stay (append-only).
-- Forward-only: add V022+ for changes.

CREATE OR REPLACE FUNCTION api.remediation_evidence(governance_run_id uuid)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  run aigov.governance_runs;
  last_id bigint;
  events jsonb;
  cover jsonb;
BEGIN
  SELECT * INTO run FROM aigov.governance_runs g WHERE g.id = remediation_evidence.governance_run_id;
  IF NOT FOUND THEN PERFORM aigov.api_error('unknown governance_run_id'); END IF;

  -- Every audit event of the run in chain order, with its hash recomputed and its link to the previous event in the
  -- whole chain (which may belong to another run)
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'id', e.id, 'occurred_at', e.occurred_at, 'event_type', e.event_type, 'actor_type', e.actor_type, 'actor_id', e.actor_id,
           'source_system', e.source_system, 'source_ref', e.source_ref, 'remediation_action_id', e.remediation_action_id,
           'finding_id', e.finding_id, 'details', e.details, 'prev_hash', e.prev_hash, 'hash', e.hash,
           'hash_valid', e.hash = encode(sha256(convert_to(e.prev_hash || '|' || aigov.audit_canonical(e), 'UTF8')), 'hex'),
           'link_valid', e.prev_hash = coalesce((SELECT p.hash FROM aigov.audit_events p WHERE p.id < e.id ORDER BY p.id DESC LIMIT 1),
                                                repeat('0', 64)))
         ORDER BY e.id), '[]'), max(e.id)
  INTO events, last_id
  FROM aigov.audit_events e WHERE e.governance_run_id = run.id AND e.event_type <> 'compliance.report_generated';

  SELECT to_jsonb(k) INTO cover FROM (
    SELECT c.id AS check_id, c.checked_at, c.status, c.verified_from_id, c.verified_to_id FROM aigov.audit_checkpoints c
    WHERE c.verified_to_id >= last_id ORDER BY c.id LIMIT 1) k;

  RETURN jsonb_build_object(
    'generated_at', now(),
    'run', jsonb_build_object('governance_run_id', run.id, 'run_type', run.run_type, 'trigger_type', run.trigger_type,
                              'trigger_ref', run.trigger_ref, 'ao_execution_id', run.ao_execution_id, 'status', run.status,
                              'started_at', run.started_at, 'finished_at', run.finished_at),
    'remediations', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                        'remediation_id', r.id, 'status', r.status, 'action_type', r.action_type, 'mode', r.mode,
                        'attempt_number', r.attempt_number, 'created_at', r.created_at, 'updated_at', r.updated_at,
                        'agent', a.name, 'agent_resource', a.resource_ref, 'finding_id', f.id, 'policy_id', f.policy_id,
                        'severity', f.severity, 'finding_status', f.status, 'resolution', f.resolution,
                        'deterministic_explanation', f.deterministic_explanation,
                        'authz_decision', r.authz_decision, 'route', r.planned_change -> 'route',
                        'ai_recommendation', r.ai_recommendation, 'ai_recommendation_accepted', r.ai_recommendation_accepted,
                        'planned_change', r.planned_change - 'route', 'pre_state', r.pre_state, 'post_state', r.post_state,
                        'error', r.error, 'aap_job_ids', to_jsonb(r.aap_job_ids), 'ao_execution_id', r.ao_execution_id)
                      ORDER BY r.created_at), '[]')
                     FROM aigov.remediation_actions r JOIN aigov.findings f ON f.id = r.finding_id
                     JOIN aigov.ai_agents a ON a.id = f.agent_id WHERE r.governance_run_id = run.id),
    'approvals', (SELECT coalesce(jsonb_agg(jsonb_build_object('remediation_id', ap.remediation_action_id, 'kind', ap.kind,
                                                               'decision', ap.decision, 'decided_by', ap.decided_by,
                                                               'decided_at', ap.decided_at, 'requested_at', ap.requested_at,
                                                               'notes', ap.decision_notes, 'approvers_required', to_jsonb(ap.approvers_required),
                                                               'ao_approval_id', ap.ao_approval_id) ORDER BY ap.decided_at), '[]')
                  FROM aigov.approvals ap JOIN aigov.remediation_actions r ON r.id = ap.remediation_action_id
                  WHERE r.governance_run_id = run.id),
    'evaluations', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                       'evaluation_id', e.id, 'purpose', e.purpose, 'agent', a.name, 'evaluated_at', e.evaluated_at,
                       'bundle_revision', e.bundle_revision, 'opa_decision_id', e.opa_decision_id, 'overall_status', e.overall_status,
                       'risk_score', e.risk_score,
                       'results', (SELECT coalesce(jsonb_agg(jsonb_build_object('policy_id', pr.policy_id, 'decision', pr.decision,
                                                                                'explanation', pr.explanation) ORDER BY pr.policy_id), '[]')
                                   FROM aigov.policy_results pr WHERE pr.evaluation_id = e.id
                                     AND pr.policy_id IN (SELECT f.policy_id FROM aigov.remediation_actions r
                                                          JOIN aigov.findings f ON f.id = r.finding_id WHERE r.governance_run_id = run.id)))
                     ORDER BY e.evaluated_at), '[]')
                    FROM aigov.policy_evaluations e JOIN aigov.ai_agents a ON a.id = e.agent_id WHERE e.governance_run_id = run.id),
    'audit_events', events,
    'chain_proof', jsonb_build_object(
        'events', jsonb_array_length(events),
        'hashes_valid', NOT EXISTS (SELECT FROM jsonb_array_elements(events) x WHERE NOT (x ->> 'hash_valid')::boolean),
        'links_valid', NOT EXISTS (SELECT FROM jsonb_array_elements(events) x WHERE NOT (x ->> 'link_valid')::boolean),
        'covered_by_check', cover),
    'completeness', CASE WHEN jsonb_array_length(events) > 0 AND EXISTS (SELECT FROM aigov.remediation_actions r WHERE r.governance_run_id = run.id)
                         THEN api.audit_completeness(run.id)::jsonb END)::json;
END
$$;

CREATE OR REPLACE FUNCTION api.record_compliance_report(report jsonb)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE rid uuid;
BEGIN
  IF NOT (report ? 'report_type' AND report ? 'manifest_sha256' AND report ? 'files' AND report ? 'storage_uri') THEN
    PERFORM aigov.api_error('report needs report_type, manifest_sha256, files and storage_uri');
  END IF;
  IF jsonb_typeof(report -> 'files') <> 'array' THEN PERFORM aigov.api_error('files must be an array'); END IF;
  INSERT INTO aigov.compliance_reports (report_type, period_start, period_end, governance_run_id, generated_by, manifest_sha256,
                                        files, storage_uri, bundle_revision, audit_chain, job_ref)
  VALUES (report ->> 'report_type', (report ->> 'period_start')::timestamptz, (report ->> 'period_end')::timestamptz,
          nullif(report ->> 'governance_run_id', '')::uuid, aigov.api_actor(), report ->> 'manifest_sha256', report -> 'files',
          report ->> 'storage_uri', nullif(report ->> 'bundle_revision', ''), coalesce(report -> 'audit_chain', '{}'),
          nullif(report ->> 'job_ref', ''))
  RETURNING id INTO rid;
  PERFORM aigov.audit('compliance.report_generated', 'service', aigov.api_actor(), 'aap',
                      NULL, source_ref => nullif(report ->> 'job_ref', ''),
                      details => jsonb_build_object('report_id', rid, 'report_type', report ->> 'report_type',
                                                    'governance_run_id', nullif(report ->> 'governance_run_id', ''),
                                                    'manifest_sha256', report ->> 'manifest_sha256',
                                                    'storage_uri', report ->> 'storage_uri',
                                                    'files', jsonb_array_length(report -> 'files')));
  RETURN json_build_object('report_id', rid);
END
$$;
