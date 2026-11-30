-- V020 (T3.08): WF-02 governance runs were recorded with run_type 'assessment'.
--   WF-02 first re-assesses the agent (record_evaluation -> ensure_governance_run with the default type 'assessment'),
--   and begin_remediation's ensure_governance_run(..., 'remediation') then kept the existing row. Reports and
--   dashboards therefore saw no remediation runs. ensure_governance_run now upgrades a run from 'assessment' to
--   'remediation' when a remediation starts in it, and the runs that already hold remediation actions are reclassified.
--   Only the classification column changes; audit events (and so the hash chain) are untouched.
-- Forward-only: add V021+ for changes.

CREATE OR REPLACE FUNCTION aigov.ensure_governance_run(run_id uuid, run_type text DEFAULT 'assessment',
                                                       trigger_type text DEFAULT 'manual') RETURNS uuid
LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $$
  INSERT INTO aigov.governance_runs AS g (id, run_type, trigger_type)
  VALUES (coalesce(run_id, gen_random_uuid()), coalesce(run_type, 'assessment'), coalesce(trigger_type, 'manual'))
  ON CONFLICT (id) DO UPDATE
    SET run_type = CASE WHEN g.run_type = 'assessment' AND EXCLUDED.run_type = 'remediation' THEN 'remediation' ELSE g.run_type END
  RETURNING id
$$;

UPDATE aigov.governance_runs g SET run_type = 'remediation'
WHERE g.run_type = 'assessment' AND EXISTS (SELECT FROM aigov.remediation_actions r WHERE r.governance_run_id = g.id);
