-- V019 (T3.08): evidence for the compliance reports (docs/plan/05 sections 7-8). Read by the aigov_auditor role only.
--   * api.compliance_evidence(period_start, period_end): every evidence section the Posture Report and the Control
--     Evidence Pack need for a period - inventory, discovery, latest policy results per policy, findings and exceptions,
--     coverage, trend, MTTD/MTTR, remediations, approvals (and approval gaps), audit chain checks, policy revisions,
--     change events and drift, usage, and the remediation runs of the period. The control catalog
--     (compliance/controls.yml) turns these into control results; the database holds no catalog.
--   * api.remediation_evidence(governance_run_id): the Remediation Evidence Record of one run - the run, each
--     remediation with OPA authorization, AI advisory output, before/after state and verification, the approvals with
--     identity and notes, the evaluations with their bundle revision, and every audit event in chain order with its hash
--     recomputed (hash-chain proof) and the chain check that covers it, plus api.audit_completeness.
--   * aigov.compliance_reports + api.record_compliance_report(report): one row per generated report pack (manifest
--     SHA-256, storage location, object versions); append-only for the auditor, audited as compliance.report_generated.
-- Forward-only: add V020+ for changes.

CREATE TABLE aigov.compliance_reports (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  report_type       text NOT NULL CHECK (report_type IN ('posture', 'control_evidence', 'remediation_evidence')),
  period_start      timestamptz,
  period_end        timestamptz,
  governance_run_id uuid REFERENCES aigov.governance_runs (id),
  generated_at      timestamptz NOT NULL DEFAULT now(),
  generated_by      text NOT NULL,
  manifest_sha256   text NOT NULL CHECK (manifest_sha256 ~ '^[0-9a-f]{64}$'),
  files             jsonb NOT NULL,
  storage_uri       text NOT NULL,
  bundle_revision   text,
  audit_chain       jsonb NOT NULL DEFAULT '{}',
  job_ref           text
);
CREATE INDEX compliance_reports_generated_idx ON aigov.compliance_reports (report_type, generated_at);
REVOKE ALL ON aigov.compliance_reports FROM PUBLIC;

CREATE FUNCTION api.compliance_evidence(period_start timestamptz, period_end timestamptz)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  ps timestamptz := period_start;
  pe timestamptz := period_end;
  out jsonb;
BEGIN
  IF ps IS NULL OR pe IS NULL OR pe <= ps THEN PERFORM aigov.api_error('period_end must be after period_start'); END IF;
  out := jsonb_build_object(
    'period', jsonb_build_object('start', ps, 'end', pe),
    'generated_at', now(),
    'inventory', (SELECT jsonb_build_object(
        'agents', count(*),
        'compliant', count(*) FILTER (WHERE compliance_status = 'compliant'),
        'noncompliant', count(*) FILTER (WHERE compliance_status = 'noncompliant'),
        'unknown', count(*) FILTER (WHERE compliance_status IN ('unknown', 'error')),
        'not_evaluated', count(*) FILTER (WHERE compliance_status = 'not_evaluated'),
        'unregistered', count(*) FILTER (WHERE registration_status = 'unregistered'),
        'compliant_pct', CASE WHEN count(*) > 0 THEN round(100.0 * count(*) FILTER (WHERE compliance_status = 'compliant') / count(*), 1) END,
        'by_risk', jsonb_build_object('critical', count(*) FILTER (WHERE risk_category = 'critical'),
                                      'high', count(*) FILTER (WHERE risk_category = 'high'),
                                      'medium', count(*) FILTER (WHERE risk_category = 'medium'),
                                      'low', count(*) FILTER (WHERE risk_category = 'low'),
                                      'not_evaluated', count(*) FILTER (WHERE risk_category = 'not evaluated')),
        'unregistered_agents', coalesce(jsonb_agg(name ORDER BY name) FILTER (WHERE registration_status = 'unregistered'), '[]'),
        'agents_list', coalesce(jsonb_agg(jsonb_build_object('name', name, 'platform', platform, 'compliance', compliance_status,
                                                             'risk', risk_category, 'score', risk_score, 'owner', owner_name,
                                                             'registration', registration_status, 'open_findings', open_findings)
                                          ORDER BY risk_rank, name), '[]'))
      FROM reporting.agent_current),
    'discovery', (SELECT jsonb_build_object(
        'runs', count(*), 'succeeded', count(*) FILTER (WHERE status = 'succeeded'),
        'partial', count(*) FILTER (WHERE status = 'partial'), 'failed', count(*) FILTER (WHERE status = 'failed'),
        'last_run_at', max(started_at),
        'snapshots', (SELECT count(*) FROM aigov.agent_snapshots s WHERE s.observed_at >= ps AND s.observed_at < pe))
      FROM aigov.discovery_runs WHERE started_at >= ps AND started_at < pe),
    'policy_results', (SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'policy_id'), '[]') FROM (
        SELECT jsonb_build_object('policy_id', policy_id,
                 'pass', count(*) FILTER (WHERE decision = 'pass'), 'fail', count(*) FILTER (WHERE decision = 'fail'),
                 'unknown', count(*) FILTER (WHERE decision = 'unknown'),
                 'not_applicable', count(*) FILTER (WHERE decision = 'not_applicable'),
                 'error', count(*) FILTER (WHERE decision = 'error'),
                 'failing_agents', coalesce(jsonb_agg(agent_name ORDER BY agent_name) FILTER (WHERE decision IN ('fail', 'error')), '[]'),
                 'unknown_agents', coalesce(jsonb_agg(agent_name ORDER BY agent_name) FILTER (WHERE decision = 'unknown'), '[]'),
                 'library_controls', (SELECT coalesce(jsonb_agg(DISTINCT c ORDER BY c), '[]')
                                      FROM reporting.policy_results_latest r2, unnest(r2.controls) c WHERE r2.policy_id = r.policy_id),
                 'last_evaluated_at', max(evaluated_at)) AS x
        FROM reporting.policy_results_latest r JOIN aigov.ai_agents a ON a.id = r.agent_id AND a.missing_since IS NULL
        GROUP BY policy_id) q),
    'findings', jsonb_build_object(
        'open_by_severity', (SELECT jsonb_build_object('critical', count(*) FILTER (WHERE severity = 'critical'),
                               'high', count(*) FILTER (WHERE severity = 'high'), 'medium', count(*) FILTER (WHERE severity = 'medium'),
                               'low', count(*) FILTER (WHERE severity IN ('low', 'info'))) FROM reporting.findings_open),
        'top_policies', (SELECT coalesce(jsonb_agg(jsonb_build_object('policy_id', policy_id, 'open', n) ORDER BY n DESC, policy_id), '[]')
                         FROM (SELECT policy_id, count(*) AS n FROM reporting.findings_open WHERE finding_type = 'violation'
                               GROUP BY policy_id ORDER BY count(*) DESC, policy_id LIMIT 10) t),
        'opened_in_period', (SELECT count(*) FROM aigov.findings WHERE first_detected_at >= ps AND first_detected_at < pe),
        'resolved_in_period', (SELECT count(*) FROM aigov.findings WHERE resolved_at >= ps AND resolved_at < pe),
        'resolved_by_resolution', (SELECT coalesce(jsonb_object_agg(coalesce(resolution, 'unspecified'), n), '{}')
                                   FROM (SELECT resolution, count(*) AS n FROM aigov.findings WHERE resolved_at >= ps AND resolved_at < pe
                                         GROUP BY resolution) t),
        'exceptions', (SELECT coalesce(jsonb_agg(jsonb_build_object('finding_id', f.id, 'agent', a.name, 'policy_id', f.policy_id,
                                                                    'status', f.status, 'severity', f.severity,
                                                                    'since', f.first_detected_at) ORDER BY f.first_detected_at), '[]')
                       FROM aigov.findings f JOIN aigov.ai_agents a ON a.id = f.agent_id
                       WHERE f.status IN ('risk_accepted', 'suppressed'))),
    'coverage', (SELECT to_jsonb(c) FROM reporting.evidence_coverage c),
    'trend', (SELECT coalesce(jsonb_agg(jsonb_build_object('day', day, 'agents', agents, 'compliant_pct', compliant_pct,
                                                           'noncompliant', noncompliant, 'source', source) ORDER BY day), '[]')
              FROM reporting.compliance_history WHERE day >= (ps AT TIME ZONE 'UTC')::date AND day < (pe AT TIME ZONE 'UTC')::date + 1),
    'mttd', (SELECT jsonb_build_object('findings', count(*), 'mean_minutes', round(avg(detect_minutes), 2), 'max_minutes', max(detect_minutes))
             FROM reporting.findings_event_attributed WHERE first_detected_at >= ps AND first_detected_at < pe),
    'mttr', (SELECT jsonb_build_object('remediated', count(*), 'mean_minutes', round(avg(remediate_minutes), 2),
                                       'automatic', count(*) FILTER (WHERE route = 'automatic'),
                                       'automatic_mean_minutes', round(avg(remediate_minutes) FILTER (WHERE route = 'automatic'), 2),
                                       'after_approval', count(*) FILTER (WHERE route = 'approval'),
                                       'after_approval_mean_minutes', round(avg(remediate_minutes) FILTER (WHERE route = 'approval'), 2))
             FROM reporting.findings_remediated WHERE resolved_at >= ps AND resolved_at < pe),
    'remediations', jsonb_build_object(
        'by_status', (SELECT coalesce(jsonb_object_agg(status, n), '{}') FROM
                        (SELECT status, count(*) AS n FROM aigov.remediation_actions WHERE created_at >= ps AND created_at < pe GROUP BY status) t),
        'executed', (SELECT coalesce(jsonb_agg(jsonb_build_object('remediation_id', r.remediation_id, 'agent', r.agent_name,
                                                                  'policy_id', r.policy_id, 'action', r.action_type, 'status', r.status,
                                                                  'route', r.route, 'decided_by', r.decided_by, 'created_at', r.created_at,
                                                                  'updated_at', r.updated_at,
                                                                  'governance_run_id', (SELECT q.governance_run_id FROM aigov.remediation_actions q
                                                                                        WHERE q.id = r.remediation_id))
                                               ORDER BY r.created_at), '[]')
                     FROM reporting.remediations r
                     WHERE r.created_at >= ps AND r.created_at < pe
                       AND r.status IN ('succeeded', 'verified', 'verification_failed', 'failed', 'rolled_back', 'rollback_failed')),
        'pending_approvals', (SELECT count(*) FROM reporting.pending_approvals)),
    'approvals', (SELECT coalesce(jsonb_agg(jsonb_build_object('remediation_id', ap.remediation_action_id, 'kind', ap.kind,
                                                               'decision', ap.decision, 'decided_by', ap.decided_by, 'decided_at', ap.decided_at,
                                                               'notes', ap.decision_notes, 'agent', a.name, 'policy_id', f.policy_id)
                                            ORDER BY ap.decided_at), '[]')
                  FROM aigov.approvals ap JOIN aigov.remediation_actions r ON r.id = ap.remediation_action_id
                  JOIN aigov.findings f ON f.id = r.finding_id JOIN aigov.ai_agents a ON a.id = f.agent_id
                  WHERE ap.decided_at >= ps AND ap.decided_at < pe),
    -- remediations OPA sent to approval that went past the approval without a recorded decision
    'approval_gaps', (SELECT coalesce(jsonb_agg(jsonb_build_object('remediation_id', r.id, 'status', r.status) ORDER BY r.created_at), '[]')
                      FROM aigov.remediation_actions r
                      WHERE r.created_at >= ps AND r.created_at < pe AND r.authz_decision ->> 'approval_required' = 'yes'
                        AND r.status NOT IN ('planned', 'awaiting_approval', 'skipped', 'expired', 'rejected')
                        AND NOT EXISTS (SELECT FROM aigov.approvals ap WHERE ap.remediation_action_id = r.id AND ap.kind = 'remediation'
                                          AND ap.decision = 'approved')),
    'audit_chain', jsonb_build_object(
        'checks', (SELECT count(*) FROM aigov.audit_checkpoints WHERE checked_at >= ps AND checked_at < pe),
        'intact', (SELECT count(*) FROM aigov.audit_checkpoints WHERE checked_at >= ps AND checked_at < pe AND status = 'intact'),
        'broken', (SELECT count(*) FROM aigov.audit_checkpoints WHERE checked_at >= ps AND checked_at < pe AND status = 'broken'),
        'events_in_period', (SELECT count(*) FROM aigov.audit_events WHERE occurred_at >= ps AND occurred_at < pe),
        'last', (SELECT to_jsonb(s) FROM reporting.audit_chain_status s)),
    'bundle_revisions', (SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'last_used_at'), '[]') FROM (
                           SELECT jsonb_build_object('revision', e.bundle_revision, 'evaluations', count(*),
                                                     'first_used_at', min(e.evaluated_at), 'last_used_at', max(e.evaluated_at),
                                                     'is_commit', e.bundle_revision ~ '^[0-9a-f]{7,40}$') AS x
                           FROM aigov.policy_evaluations e WHERE e.evaluated_at >= ps AND e.evaluated_at < pe
                           GROUP BY e.bundle_revision) t),
    'monitoring', jsonb_build_object(
        'change_events', (SELECT jsonb_build_object('received', count(*), 'mapped', count(*) FILTER (WHERE status = 'mapped'),
                                                    'ignored', count(*) FILTER (WHERE status = 'ignored'),
                                                    'suppressed', count(*) FILTER (WHERE status = 'suppressed'),
                                                    'reassessments', count(*) FILTER (WHERE ao_execution_id IS NOT NULL))
                          FROM aigov.change_events WHERE received_at >= ps AND received_at < pe),
        'drift_attributed', (SELECT count(*) FROM reporting.drift_events WHERE occurred_at >= ps AND occurred_at < pe AND attributed),
        'drift_unattributed', (SELECT count(*) FROM reporting.drift_events WHERE occurred_at >= ps AND occurred_at < pe AND NOT attributed),
        'unattributed_agents', (SELECT coalesce(jsonb_agg(DISTINCT agent_name), '[]') FROM reporting.drift_events
                                WHERE occurred_at >= ps AND occurred_at < pe AND NOT attributed),
        'sweeps', (SELECT count(*) FROM aigov.audit_events WHERE event_type = 'reconcile.sweep_completed' AND occurred_at >= ps AND occurred_at < pe),
        'dead_letters', (SELECT dead_letters FROM aigov.sweep_state WHERE id = 1)),
    'usage', (SELECT jsonb_build_object('days', count(*), 'invocations', coalesce(sum(agent_invocations), 0),
                                        'sessions', coalesce(sum(agent_sessions), 0),
                                        'estimated_cost', round(coalesce(sum(estimated_cost), 0), 4), 'currency', max(currency))
              FROM reporting.usage_summary_daily WHERE day >= (ps AT TIME ZONE 'UTC')::date AND day < (pe AT TIME ZONE 'UTC')::date + 1),
    'remediation_runs', (SELECT coalesce(jsonb_agg(jsonb_build_object('governance_run_id', g.id, 'started_at', g.started_at,
                                                                      'finished_at', g.finished_at, 'status', g.status,
                                                                      'remediations', (SELECT count(*) FROM aigov.remediation_actions r
                                                                                       WHERE r.governance_run_id = g.id))
                                               ORDER BY g.started_at), '[]')
                         FROM aigov.governance_runs g
                         WHERE g.run_type = 'remediation' AND g.started_at >= ps AND g.started_at < pe
                           AND EXISTS (SELECT FROM aigov.remediation_actions r WHERE r.governance_run_id = g.id)));
  RETURN out;
END
$$;

CREATE FUNCTION api.remediation_evidence(governance_run_id uuid)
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
  FROM aigov.audit_events e WHERE e.governance_run_id = run.id;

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

CREATE FUNCTION api.record_compliance_report(report jsonb)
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
                      nullif(report ->> 'governance_run_id', '')::uuid, source_ref => nullif(report ->> 'job_ref', ''),
                      details => jsonb_build_object('report_id', rid, 'report_type', report ->> 'report_type',
                                                    'manifest_sha256', report ->> 'manifest_sha256',
                                                    'storage_uri', report ->> 'storage_uri',
                                                    'files', jsonb_array_length(report -> 'files')));
  RETURN json_build_object('report_id', rid);
END
$$;

CREATE VIEW reporting.compliance_reports AS
SELECT id AS report_id, report_type, period_start, period_end, governance_run_id, generated_at, generated_by, manifest_sha256,
       jsonb_array_length(files) AS files, storage_uri, bundle_revision, audit_chain ->> 'status' AS chain_status, job_ref
FROM aigov.compliance_reports;

REVOKE ALL ON reporting.compliance_reports FROM PUBLIC;
GRANT SELECT ON reporting.compliance_reports TO grafana_ro, aigov_auditor;
REVOKE ALL ON FUNCTION api.compliance_evidence(timestamptz, timestamptz), api.remediation_evidence(uuid),
  api.record_compliance_report(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.compliance_evidence(timestamptz, timestamptz), api.remediation_evidence(uuid),
  api.record_compliance_report(jsonb) TO aigov_auditor;
