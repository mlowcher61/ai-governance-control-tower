-- V025 (T3.11 walkthrough of RB-06): a containment remediation ends "contained", not "verification_failed".
-- Quarantine tags on an unregistered agent and pausing a Bedrock agent alias hold the risk but cannot make the finding's
-- policy pass (REG-001, TAG-001, DATA-001 need the owner). They used to end verification_failed, and WF-02 then offered a
-- rollback approval that would UNDO the containment if an approver accepted it. Now:
--   * Plan marks such changes planned_change.containment = true; Verify reports whether the containment is in effect
--     on an independent re-collection (checks.containment);
--   * api.record_verification gives status contained (audit verification.contained) when the containment is in effect and
--     nothing else is wrong (no regression, probes, agent ready); the finding stays open;
--   * contained is terminal for WF-02 (outcome contained, no cooldown, no rollback offered). A person can still lift a
--     containment once the cause is fixed: record a rollback approval and run Rollback Remediation (contained ->
--     rolled_back);
--   * the remediation status constraint, transitions, audit completeness, the remediation funnel and the compliance
--     evidence know the new status.
-- Forward-only: add V026+ for changes.

ALTER TABLE aigov.remediation_actions DROP CONSTRAINT remediation_actions_status_check;
ALTER TABLE aigov.remediation_actions ADD CONSTRAINT remediation_actions_status_check CHECK (status IN (
  'planned', 'awaiting_approval', 'approved', 'rejected', 'expired', 'executing', 'succeeded', 'failed', 'verified',
  'verification_failed', 'contained', 'rolled_back', 'rollback_failed', 'skipped'));

INSERT INTO aigov.remediation_transitions VALUES
  ('succeeded', 'contained'), ('contained', 'rolled_back'), ('contained', 'rollback_failed');

CREATE OR REPLACE FUNCTION api.record_verification(remediation_id uuid, result jsonb, input_hash text, checks jsonb,
                                        aap_job_id bigint DEFAULT NULL, opa_decision_id text DEFAULT NULL)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  ra aigov.remediation_actions;
  f aigov.findings;
  ev json;
  eval_id uuid;
  baseline uuid;
  target text;
  regressed text[];
  sim text := coalesce(checks ->> 'simulation_admin_probes', 'unknown');
  agent_status text := coalesce(checks ->> 'agent_status', 'unknown');
  ok boolean;
  contained boolean;
  containment text := coalesce(checks ->> 'containment', 'not_applicable');
  new_status text;
  report jsonb;
BEGIN
  SELECT * INTO ra FROM aigov.remediation_actions x WHERE x.id = record_verification.remediation_id FOR UPDATE;
  IF NOT FOUND THEN PERFORM aigov.api_error('unknown remediation_id'); END IF;
  IF ra.status <> 'succeeded' THEN
    PERFORM aigov.api_error(format('only an executed (succeeded) remediation is verified; this one is %s', ra.status));
  END IF;
  SELECT * INTO f FROM aigov.findings WHERE id = ra.finding_id FOR UPDATE;
  IF sim NOT IN ('all_denied', 'some_allowed', 'unknown', 'not_applicable') THEN
    PERFORM aigov.api_error('checks.simulation_admin_probes must be all_denied, some_allowed, unknown or not_applicable');
  END IF;

  -- The baseline for the regression check: the agent's last evaluation before the remediation was planned
  SELECT e.id INTO baseline FROM aigov.policy_evaluations e
  WHERE e.agent_id = f.agent_id AND e.evaluated_at < ra.created_at ORDER BY e.evaluated_at DESC LIMIT 1;

  ev := api.record_evaluation(ra.governance_run_id, f.agent_id, 'verification', result, input_hash, opa_decision_id);
  eval_id := (ev ->> 'evaluation_id')::uuid;

  SELECT pr.decision INTO target FROM aigov.policy_results pr WHERE pr.evaluation_id = eval_id AND pr.policy_id = f.policy_id;
  SELECT coalesce(array_agg(b.policy_id ORDER BY b.policy_id), '{}') INTO regressed
  FROM aigov.policy_results b JOIN aigov.policy_results n ON n.policy_id = b.policy_id AND n.evaluation_id = eval_id
  WHERE b.evaluation_id = baseline AND b.decision = 'pass' AND n.decision = 'fail';

  ok := target = 'pass' AND cardinality(regressed) = 0 AND sim IN ('all_denied', 'not_applicable')
        AND upper(agent_status) IN ('READY', 'PREPARED');
  -- V025: a containment action (planned_change.containment) that is in effect, with nothing else wrong, is contained:
  -- the risk is held but the finding's policy still fails until the owner fixes the cause. No rollback is offered.
  IF containment NOT IN ('in_effect', 'not_in_effect', 'not_applicable') THEN
    PERFORM aigov.api_error('checks.containment must be in_effect, not_in_effect or not_applicable');
  END IF;
  contained := NOT ok AND coalesce((ra.planned_change ->> 'containment')::boolean, false) AND containment = 'in_effect'
               AND cardinality(regressed) = 0 AND sim IN ('all_denied', 'not_applicable')
               AND upper(agent_status) IN ('READY', 'PREPARED');
  new_status := CASE WHEN ok THEN 'verified' WHEN contained THEN 'contained' ELSE 'verification_failed' END;
  report := jsonb_build_object('evaluation_id', eval_id, 'baseline_evaluation_id', baseline,
                               'target_policy_decision', coalesce(target, 'missing'), 'regressions', cardinality(regressed),
                               'regressed_policies', to_jsonb(regressed), 'simulation_admin_probes', sim,
                               'agent_status', agent_status, 'functional_check', coalesce(checks ->> 'functional_check', 'skipped'),
                               'containment', containment);

  UPDATE aigov.remediation_actions x
  SET status = new_status, updated_at = now(),
      post_state = coalesce(x.post_state, '{}'::jsonb) || jsonb_build_object('verification', report),
      error = CASE WHEN ok OR contained THEN x.error ELSE jsonb_build_object('phase', 'verify', 'checks', report) END,
      aap_job_ids = CASE WHEN record_verification.aap_job_id IS NULL OR record_verification.aap_job_id = ANY (x.aap_job_ids)
                         THEN x.aap_job_ids ELSE x.aap_job_ids || record_verification.aap_job_id END
  WHERE x.id = ra.id;
  UPDATE aigov.findings x SET status = aigov.finding_status_for(new_status)
  WHERE x.id = f.id AND x.status NOT IN ('resolved', 'false_positive');
  PERFORM aigov.audit(CASE WHEN ok THEN 'verification.passed' WHEN contained THEN 'verification.contained' ELSE 'verification.failed' END,
                      'service', aigov.api_actor(),
                      'aap', ra.governance_run_id, f.agent_id, f.id, aap_job_id::text,
                      jsonb_build_object('from', 'succeeded', 'to', new_status, 'action_type', ra.action_type) || report, ra.id);
  IF ok THEN
    PERFORM api.close_finding(f.id, eval_id, 'remediated');
  END IF;

  SELECT * INTO f FROM aigov.findings WHERE id = ra.finding_id;
  RETURN jsonb_build_object('remediation_id', ra.id, 'status', new_status, 'finding_status', f.status) || report;
END
$$;

CREATE OR REPLACE FUNCTION api.record_approval(remediation_id uuid, decision text, decided_by text DEFAULT NULL,
                                    decision_notes text DEFAULT NULL, ao_approval_id text DEFAULT NULL,
                                    decided_at timestamptz DEFAULT NULL, kind text DEFAULT 'remediation',
                                    approvers_required text[] DEFAULT '{}', prompt text DEFAULT NULL)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  ra aigov.remediation_actions;
  f aigov.findings;
  aid uuid;
  new_status text;
BEGIN
  IF decision NOT IN ('approved', 'rejected', 'expired') THEN PERFORM aigov.api_error('decision must be approved, rejected or expired'); END IF;
  IF kind NOT IN ('remediation', 'rollback') THEN PERFORM aigov.api_error('kind must be remediation or rollback'); END IF;
  IF decision IN ('approved', 'rejected') AND coalesce(decided_by, '') = '' THEN
    PERFORM aigov.api_error('decided_by (the approver) is required for an approval or rejection');
  END IF;
  SELECT * INTO ra FROM aigov.remediation_actions x WHERE x.id = record_approval.remediation_id FOR UPDATE;
  IF NOT FOUND THEN PERFORM aigov.api_error('unknown remediation_id'); END IF;
  IF kind = 'remediation' AND ra.status <> 'awaiting_approval' THEN
    PERFORM aigov.api_error(format('remediation is %s, not awaiting_approval', ra.status));
  END IF;
  IF kind = 'rollback' AND ra.status NOT IN ('failed', 'verification_failed', 'contained') THEN
    PERFORM aigov.api_error(format('rollback can be approved only after a failure or a containment (remediation is %s)', ra.status));
  END IF;
  -- Separation of duties (docs/plan/04 section 8): the agent's registered owner cannot approve its remediation.
  IF decision = 'approved' AND EXISTS (
       SELECT FROM aigov.findings f2
       JOIN aigov.ai_agents a ON a.id = f2.agent_id
       JOIN aigov.agent_registrations g ON g.registration_id = a.registration_id
       JOIN aigov.owners o ON o.id = g.owner_id
       WHERE f2.id = ra.finding_id
         AND lower(btrim(decided_by)) IN (lower(o.id), lower(coalesce(o.email, '')), lower(coalesce(o.name, '')))) THEN
    PERFORM aigov.api_error('the agent owner cannot approve its own remediation (separation of duties)');
  END IF;

  INSERT INTO aigov.approvals (remediation_action_id, ao_approval_id, prompt, approvers_required, decision, decided_by,
                               decision_notes, decided_at, kind)
  VALUES (ra.id, ao_approval_id, prompt, coalesce(approvers_required, '{}'), decision, decided_by, left(decision_notes, 2000),
          coalesce(decided_at, now()), kind)
  RETURNING id INTO aid;

  IF kind = 'remediation' THEN
    new_status := decision;   -- approved, rejected or expired
    UPDATE aigov.remediation_actions x SET status = new_status, updated_at = now() WHERE x.id = ra.id;
    UPDATE aigov.findings x SET status = aigov.finding_status_for(new_status)
    WHERE x.id = ra.finding_id AND x.status NOT IN ('resolved', 'false_positive');
  END IF;
  SELECT * INTO f FROM aigov.findings WHERE id = ra.finding_id;
  PERFORM aigov.audit('approval.decided', CASE WHEN decision = 'expired' THEN 'service' ELSE 'human' END,
                      coalesce(nullif(decided_by, ''), aigov.api_actor()), 'ao', ra.governance_run_id, f.agent_id, f.id,
                      ao_approval_id, jsonb_build_object('kind', kind, 'decision', decision, 'notes', left(decision_notes, 2000),
                                                         'recorded_by', aigov.api_actor()), ra.id);
  RETURN json_build_object('approval_id', aid, 'remediation_status', coalesce(new_status, ra.status));
END
$$;

CREATE OR REPLACE FUNCTION api.record_outcome(governance_run_id uuid, finding_id uuid, outcome text, reasons jsonb DEFAULT '[]',
                                   remediation_id uuid DEFAULT NULL, cooldown_minutes int DEFAULT 60)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  f aigov.findings;
  cool timestamptz;
  gov uuid;
  dec text;
  eval_id uuid;
  resolved boolean := false;
BEGIN
  IF outcome NOT IN ('remediated', 'detect_only', 'denied', 'simulated', 'rejected', 'expired', 'failed',
                     'verification_failed', 'rolled_back', 'escalated',
                     -- V011 (WF-02): outcomes of the reassessment and plan branches
                     'no_longer_detected', 'missing_evidence', 'assessment_error', 'halted',
                     -- V025: the risk is contained, the policy still fails, a person must fix the cause
                     'contained') THEN
    PERFORM aigov.api_error(format('unknown outcome %s', outcome));
  END IF;
  SELECT * INTO f FROM aigov.findings x WHERE x.id = record_outcome.finding_id FOR UPDATE;
  IF NOT FOUND THEN PERFORM aigov.api_error('unknown finding_id'); END IF;
  IF outcome IN ('rejected', 'failed', 'verification_failed', 'rolled_back') THEN
    cool := now() + make_interval(mins => greatest(coalesce(cooldown_minutes, 60), 0));
    UPDATE aigov.findings x SET cooldown_until = cool WHERE x.id = f.id;
  END IF;
  gov := aigov.ensure_governance_run(governance_run_id, 'remediation', 'manual');
  -- V024: the run's live reassessment shows the policy passing -> the finding is resolved
  IF outcome = 'no_longer_detected' AND f.status NOT IN ('resolved', 'false_positive') THEN
    SELECT pr.decision, e.id INTO dec, eval_id
    FROM aigov.policy_evaluations e
    JOIN aigov.policy_results pr ON pr.evaluation_id = e.id AND pr.policy_id = f.policy_id
    WHERE e.governance_run_id = record_outcome.governance_run_id AND e.agent_id = f.agent_id AND e.purpose = 'pre_remediation'
    ORDER BY e.evaluated_at DESC
    LIMIT 1;
    IF dec IN ('pass', 'not_applicable') THEN
      UPDATE aigov.findings x SET status = 'resolved', resolution = 'no_longer_detected', resolved_at = now(),
                                  latest_evaluation_id = eval_id
      WHERE x.id = f.id;
      PERFORM aigov.audit('finding.auto_closed', 'policy', aigov.api_actor(), 'opa', gov, f.agent_id, f.id,
                          details => jsonb_build_object('policy_id', f.policy_id, 'finding_type', f.finding_type, 'decision', dec,
                                                        'evaluation_id', eval_id, 'via', 'remediation.outcome'));
      resolved := true;
    END IF;
  END IF;
  PERFORM aigov.audit('remediation.outcome', 'service', aigov.api_actor(), 'aap', gov,
                      f.agent_id, f.id, details => jsonb_build_object('outcome', outcome, 'reasons', coalesce(reasons, '[]'),
                                                                     'cooldown_until', cool, 'finding_resolved', resolved),
                      remediation_action_id => remediation_id);
  RETURN json_build_object('ok', true, 'outcome', outcome, 'cooldown_until', cool, 'finding_resolved', resolved);
END
$$;

CREATE OR REPLACE FUNCTION api.audit_completeness(governance_run_id uuid)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  run uuid := audit_completeness.governance_run_id;
  ra aigov.remediation_actions;
  checks jsonb := '[]';
  first_id bigint;
  broken record;
  has_outcome boolean;

  -- one check: the event exists for this remediation (optionally with details->>'kind' and actor type)
  ok boolean;
BEGIN
  SELECT min(e.id) INTO first_id FROM aigov.audit_events e WHERE e.governance_run_id = run;
  IF first_id IS NULL THEN PERFORM aigov.api_error('no audit events for this governance run'); END IF;

  has_outcome := EXISTS (SELECT FROM aigov.audit_events e WHERE e.governance_run_id = run
                           AND e.event_type IN ('remediation.outcome', 'remediation.outcome_unknown_finding'));
  checks := checks || jsonb_build_object('check', 'outcome recorded', 'ok', has_outcome);

  FOR ra IN SELECT * FROM aigov.remediation_actions r WHERE r.governance_run_id = run ORDER BY r.created_at LOOP
    -- planned
    ok := EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id AND e.event_type = 'remediation.planned');
    checks := checks || jsonb_build_object('check', 'planned', 'remediation_id', ra.id, 'ok', ok);
    -- a human (or the expiry) decided when OPA required approval and the remediation went past the approval
    IF ra.authz_decision ->> 'approval_required' = 'yes'
       AND ra.status NOT IN ('planned', 'awaiting_approval', 'skipped') THEN
      ok := EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id AND e.event_type = 'approval.decided'
                      AND e.details ->> 'kind' = 'remediation'
                      AND (e.actor_type = 'human' OR e.details ->> 'decision' = 'expired'));
      checks := checks || jsonb_build_object('check', 'approval decided by a person', 'remediation_id', ra.id, 'ok', ok);
    END IF;
    -- executed (or failed)
    IF ra.status IN ('executing', 'succeeded', 'failed', 'verified', 'verification_failed', 'contained', 'rolled_back', 'rollback_failed') THEN
      ok := EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id AND e.event_type = 'remediation.executing')
            AND (ra.status = 'executing' OR EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id
                                                    AND e.event_type IN ('remediation.executed', 'remediation.failed')));
      checks := checks || jsonb_build_object('check', 'execution recorded', 'remediation_id', ra.id, 'ok', ok);
    END IF;
    -- verified (or failed verification)
    IF ra.status IN ('verified', 'verification_failed', 'contained') THEN
      ok := EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id
                      AND e.event_type IN ('verification.passed', 'verification.failed', 'verification.contained'));
      checks := checks || jsonb_build_object('check', 'verification recorded', 'remediation_id', ra.id, 'ok', ok);
    END IF;
    IF ra.status = 'verified' THEN
      ok := EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id AND e.event_type = 'finding.resolved');
      checks := checks || jsonb_build_object('check', 'finding resolved after verification', 'remediation_id', ra.id, 'ok', ok);
    END IF;
    -- rollback: approved by a person, then executed (or failed)
    IF ra.status IN ('rolled_back', 'rollback_failed') THEN
      ok := EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id AND e.event_type = 'approval.decided'
                      AND e.details ->> 'kind' = 'rollback' AND e.details ->> 'decision' = 'approved' AND e.actor_type = 'human')
            AND EXISTS (SELECT FROM aigov.audit_events e WHERE e.remediation_action_id = ra.id
                          AND e.event_type IN ('rollback.executed', 'rollback.failed'));
      checks := checks || jsonb_build_object('check', 'rollback approved and recorded', 'remediation_id', ra.id, 'ok', ok);
    END IF;
  END LOOP;

  SELECT * INTO broken FROM aigov.verify_audit_chain(first_id) LIMIT 1;
  checks := checks || jsonb_build_object('check', 'audit hash chain intact', 'ok', broken.broken_id IS NULL,
                                         'broken_id', broken.broken_id, 'reason', broken.reason);

  RETURN json_build_object(
    'governance_run_id', run,
    'complete', NOT EXISTS (SELECT FROM jsonb_array_elements(checks) c WHERE (c ->> 'ok')::boolean IS NOT TRUE),
    'missing', (SELECT coalesce(json_agg(c ->> 'check' || coalesce(' (' || (c ->> 'remediation_id') || ')', '')), '[]'::json)
                FROM jsonb_array_elements(checks) c WHERE (c ->> 'ok')::boolean IS NOT TRUE),
    'events', (SELECT count(*) FROM aigov.audit_events e WHERE e.governance_run_id = run),
    'checks', checks);
END
$$;

CREATE OR REPLACE FUNCTION api.compliance_evidence(period_start timestamptz, period_end timestamptz)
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
                       AND r.status IN ('succeeded', 'verified', 'verification_failed', 'contained', 'failed', 'rolled_back', 'rollback_failed')),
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

CREATE OR REPLACE VIEW reporting.remediation_funnel AS
SELECT s.stage, s.stage_order,
       (SELECT count(*) FROM aigov.remediation_actions r WHERE r.status = ANY (s.statuses)) AS remediations
FROM (VALUES
  ('planned', 1, ARRAY['planned', 'awaiting_approval', 'approved', 'rejected', 'expired', 'executing', 'succeeded', 'failed',
                       'verified', 'verification_failed', 'contained', 'rolled_back', 'rollback_failed', 'skipped']),
  ('approved or automatic', 2, ARRAY['approved', 'executing', 'succeeded', 'failed', 'verified', 'verification_failed',
                                     'contained', 'rolled_back', 'rollback_failed']),
  ('executed', 3, ARRAY['succeeded', 'verified', 'verification_failed', 'contained', 'rolled_back', 'rollback_failed']),
  ('verified', 4, ARRAY['verified'])) AS s (stage, stage_order, statuses);
