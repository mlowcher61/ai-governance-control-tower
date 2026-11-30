-- V024 (T3.12): WF-02's "no longer detected" outcome resolves the finding.
-- WF-02 reassesses the agent live (Reassess Agent, purpose pre_remediation, which by itself never changes findings). When
-- that reassessment shows the finding's policy passing, WF-02 records the outcome no_longer_detected, but until now the
-- finding stayed open until the next assessment (failure case F-17 expects it resolved; found by the Stage 3 test).
-- api.record_outcome now resolves the finding for that outcome, when the governance run's latest pre_remediation
-- evaluation of the agent gives the finding's policy pass or not_applicable, and audits it as finding.auto_closed (the
-- same event an assessment writes). Without such an evaluation the finding is left open, as before.
-- Forward-only: add V025+ for changes.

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
                     'no_longer_detected', 'missing_evidence', 'assessment_error', 'halted') THEN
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

REVOKE ALL ON FUNCTION api.record_outcome(uuid, uuid, text, jsonb, uuid, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.record_outcome(uuid, uuid, text, jsonb, uuid, int) TO aigov_remediator;
