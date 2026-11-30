-- V022 (T3.09): governance runs as OpenTelemetry traces (docs/plan/05 section 5).
--   * api.runs_to_trace(max_runs, quiet_minutes): governance runs not yet exported that are done - finished, or with no
--     audit event for quiet_minutes (remediation runs have no finish time) - with their audit events and the AAP jobs
--     those events reference. Export Governance Traces turns each run into one trace (trace ID = the run ID).
--   * api.mark_runs_traced(runs): records the exported runs (aigov.trace_exports), so each run is exported once.
--   * reporting.trace_exports for Grafana (the live check opens the latest exported trace).
-- Forward-only: add V023+ for changes.

CREATE TABLE aigov.trace_exports (
  governance_run_id uuid PRIMARY KEY REFERENCES aigov.governance_runs (id),
  exported_at       timestamptz NOT NULL DEFAULT now(),
  spans             int NOT NULL,
  aap_job_ids       bigint[] NOT NULL DEFAULT '{}'
);
REVOKE ALL ON aigov.trace_exports FROM PUBLIC;

CREATE FUNCTION api.runs_to_trace(max_runs int DEFAULT 50, quiet_minutes int DEFAULT 30)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER STABLE SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF max_runs IS NULL OR max_runs < 1 OR max_runs > 500 THEN PERFORM aigov.api_error('max_runs must be 1-500'); END IF;
  RETURN (SELECT coalesce(json_agg(r ORDER BY r.started_at), '[]') FROM (
    SELECT g.id AS governance_run_id, g.run_type, g.trigger_type, g.trigger_ref, g.ao_execution_id, g.status, g.started_at,
           coalesce(g.finished_at, ev.last_at) AS finished_at, ev.events, ev.aap_job_ids, ev.agent_ids
    FROM aigov.governance_runs g
    JOIN LATERAL (
      SELECT max(e.occurred_at) AS last_at,
             jsonb_agg(jsonb_build_object('id', e.id, 'occurred_at', e.occurred_at, 'event_type', e.event_type,
                                          'actor_type', e.actor_type, 'actor_id', e.actor_id, 'source_system', e.source_system,
                                          'source_ref', e.source_ref, 'agent_id', e.agent_id) ORDER BY e.id) AS events,
             coalesce(jsonb_agg(DISTINCT e.source_ref::bigint) FILTER (WHERE e.source_system = 'aap' AND e.source_ref ~ '^[0-9]{1,15}$'), '[]')
               AS aap_job_ids,
             coalesce(jsonb_agg(DISTINCT e.agent_id) FILTER (WHERE e.agent_id IS NOT NULL), '[]') AS agent_ids
      FROM aigov.audit_events e WHERE e.governance_run_id = g.id) ev ON ev.last_at IS NOT NULL
    WHERE NOT EXISTS (SELECT FROM aigov.trace_exports t WHERE t.governance_run_id = g.id)
      AND (g.finished_at IS NOT NULL OR ev.last_at < now() - make_interval(mins => quiet_minutes))
    ORDER BY g.started_at
    LIMIT max_runs) r);
END
$$;

CREATE FUNCTION api.mark_runs_traced(runs jsonb)
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE n int;
BEGIN
  IF jsonb_typeof(runs) IS DISTINCT FROM 'array' THEN PERFORM aigov.api_error('runs must be an array'); END IF;
  INSERT INTO aigov.trace_exports (governance_run_id, spans, aap_job_ids)
  SELECT (r ->> 'governance_run_id')::uuid, coalesce((r ->> 'spans')::int, 0),
         coalesce(ARRAY(SELECT jsonb_array_elements_text(coalesce(r -> 'aap_job_ids', '[]'))::bigint), '{}')
  FROM jsonb_array_elements(runs) r
  ON CONFLICT (governance_run_id) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN json_build_object('marked', n);
END
$$;

CREATE VIEW reporting.trace_exports AS
SELECT t.governance_run_id, replace(t.governance_run_id::text, '-', '') AS trace_id, g.run_type, g.started_at, t.exported_at,
       t.spans, cardinality(t.aap_job_ids) AS aap_jobs
FROM aigov.trace_exports t JOIN aigov.governance_runs g ON g.id = t.governance_run_id;

REVOKE ALL ON reporting.trace_exports FROM PUBLIC;
GRANT SELECT ON reporting.trace_exports TO grafana_ro, aigov_auditor;
REVOKE ALL ON FUNCTION api.runs_to_trace(int, int), api.mark_runs_traced(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.runs_to_trace(int, int), api.mark_runs_traced(jsonb) TO aigov_remediator;
