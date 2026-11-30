-- V023 (T3.10): the ROI model (docs/plan/05 section 9). Every money figure is an ESTIMATE built from customer inputs
-- (aigov.roi_assumptions, loaded from roi/assumptions.yml and customer.yml by Load ROI Assumptions) and what the
-- governance records measured in the window (default the last 90 days, annualized x 365 / window).
--   Value  = labor savings + avoided incident cost (optional input) + license consolidation (optional input)
--            labor savings = annualized verified remediations x (manual minutes per fix - human minutes in the automated
--            flow) / 60 x loaded hourly rate; human minutes = 0 for automatic fixes, the review allowance for approved
--            ones (approval waiting time is shown as a response time, not counted as work)
--   Cost   = subscription share + infrastructure share (inputs) + LLM inference (annualized AI explanations x tokens x
--            price) + platform operating effort (hours per month x 12 x rate)
--   ROI %  = (value - cost) / cost; payback months = cost / (value / 12)
--   Response times: measured time to detect and to remediate against the customer's manual baseline.
-- Views: reporting.roi_assumptions (every input, set or not), reporting.roi_summary (one row), reporting.roi_line_items,
-- reporting.roi_response_times. api.load_roi_assumptions (registry role), api.roi_estimate (auditor, for the report).
-- Forward-only: add V024+ for changes.

CREATE TABLE aigov.roi_assumptions (
  key         text PRIMARY KEY,
  value       numeric CHECK (value IS NULL OR value >= 0),
  text_value  text,
  source      text,
  updated_at  timestamptz NOT NULL DEFAULT now(),
  updated_by  text NOT NULL
);
REVOKE ALL ON aigov.roi_assumptions FROM PUBLIC;

-- The input catalog (also documented in roi/assumptions.yml)
CREATE VIEW aigov.roi_input_catalog AS
SELECT * FROM (VALUES
  (1,  'loaded_hourly_rate',                       'currency per hour',  'value', true,  'Loaded cost of one hour of security or operations work'),
  (2,  'baseline_manual_minutes_per_remediation',  'minutes',            'value', true,  'Manual effort to investigate and fix one violation without automation'),
  (3,  'review_minutes_per_approval',              'minutes',            'value', true,  'Human effort per approval in the automated flow (reading the summary, deciding)'),
  (4,  'avoided_incident_cost_per_year',           'currency per year',  'value', false, 'Optional risk model: expected incident cost avoided per year'),
  (5,  'license_consolidation_per_year',           'currency per year',  'value', false, 'Optional: tooling no longer needed per year'),
  (6,  'subscription_share_per_year',              'currency per year',  'cost',  true,  'Share of the AAP and automation orchestrator subscription used by AI governance'),
  (7,  'infrastructure_per_year',                  'currency per year',  'cost',  true,  'Share of OpenShift capacity, PostgreSQL, OPA, Grafana and telemetry'),
  (8,  'llm_tokens_per_explanation',               'tokens',             'cost',  false, 'Average tokens per AI explanation or recommendation'),
  (9,  'llm_price_per_million_tokens',             'currency',           'cost',  false, 'Price per million tokens of the LLM used by automation orchestrator'),
  (10, 'operating_hours_per_month',                'hours per month',    'cost',  false, 'Effort to run the governance platform'),
  (11, 'baseline_manual_detect_hours',             'hours',              'time',  false, 'Manual time to notice a risky change (for example a periodic review)'),
  (12, 'baseline_manual_remediate_hours',          'hours',              'time',  false, 'Manual time from detection to a fix'),
  (13, 'measurement_window_days',                  'days',               'model', false, 'Window of measured activity, annualized (default 90)')
) AS c (ord, key, unit, category, required, description);

CREATE FUNCTION api.load_roi_assumptions(assumptions jsonb, source text DEFAULT NULL, currency text DEFAULT 'USD')
RETURNS json
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE bad text; n int;
BEGIN
  IF jsonb_typeof(assumptions) IS DISTINCT FROM 'object' THEN PERFORM aigov.api_error('assumptions must be an object'); END IF;
  SELECT string_agg(k, ', ') INTO bad FROM jsonb_object_keys(assumptions) k WHERE k NOT IN (SELECT c.key FROM aigov.roi_input_catalog c);
  IF bad IS NOT NULL THEN PERFORM aigov.api_error('unknown ROI inputs: ' || bad); END IF;
  SELECT string_agg(e.key, ', ') INTO bad FROM jsonb_each(assumptions) e
  WHERE NOT (jsonb_typeof(e.value) = 'null' OR (jsonb_typeof(e.value) = 'number' AND (e.value #>> '{}')::numeric >= 0));
  IF bad IS NOT NULL THEN PERFORM aigov.api_error('ROI inputs must be numbers of 0 or more, or null: ' || bad); END IF;
  IF currency IS NULL OR currency !~ '^[A-Z]{3}$' THEN PERFORM aigov.api_error('currency must be an ISO 4217 code'); END IF;

  DELETE FROM aigov.roi_assumptions;
  INSERT INTO aigov.roi_assumptions (key, value, source, updated_by)
  SELECT e.key, CASE WHEN jsonb_typeof(e.value) = 'number' THEN (e.value #>> '{}')::numeric END, source, aigov.api_actor()
  FROM jsonb_each(assumptions) e;
  INSERT INTO aigov.roi_assumptions (key, text_value, source, updated_by) VALUES ('currency', currency, source, aigov.api_actor());
  SELECT count(*) INTO n FROM aigov.roi_assumptions WHERE value IS NOT NULL;
  PERFORM aigov.audit('roi.assumptions_loaded', 'service', aigov.api_actor(), 'aap',
                      details => jsonb_build_object('source', source, 'currency', currency, 'inputs_set', n,
                                                    'keys', (SELECT jsonb_agg(k ORDER BY k) FROM jsonb_object_keys(assumptions) k)));
  RETURN json_build_object('inputs_set', n, 'currency', currency);
END
$$;

CREATE VIEW reporting.roi_assumptions AS
SELECT c.ord, c.key, c.category, c.unit, c.required, c.description, a.value,
       CASE WHEN a.value IS NULL THEN 'not set' ELSE 'customer input' END AS status,
       a.source, a.updated_at
FROM aigov.roi_input_catalog c LEFT JOIN aigov.roi_assumptions a ON a.key = c.key;

CREATE VIEW reporting.roi_summary AS
WITH a AS (
  SELECT max(value) FILTER (WHERE key = 'loaded_hourly_rate') AS rate,
         max(value) FILTER (WHERE key = 'baseline_manual_minutes_per_remediation') AS manual_min,
         max(value) FILTER (WHERE key = 'review_minutes_per_approval') AS review_min,
         max(value) FILTER (WHERE key = 'avoided_incident_cost_per_year') AS avoided,
         max(value) FILTER (WHERE key = 'license_consolidation_per_year') AS license,
         max(value) FILTER (WHERE key = 'subscription_share_per_year') AS subscription,
         max(value) FILTER (WHERE key = 'infrastructure_per_year') AS infrastructure,
         max(value) FILTER (WHERE key = 'llm_tokens_per_explanation') AS tokens,
         max(value) FILTER (WHERE key = 'llm_price_per_million_tokens') AS token_price,
         max(value) FILTER (WHERE key = 'operating_hours_per_month') AS ops_hours,
         max(value) FILTER (WHERE key = 'baseline_manual_detect_hours') AS manual_detect_h,
         max(value) FILTER (WHERE key = 'baseline_manual_remediate_hours') AS manual_fix_h,
         coalesce(max(value) FILTER (WHERE key = 'measurement_window_days'), 90) AS window_days,
         coalesce(max(text_value) FILTER (WHERE key = 'currency'), 'USD') AS currency,
         max(source) AS source
  FROM aigov.roi_assumptions),
m AS (
  SELECT (SELECT count(*) FROM reporting.findings_remediated r WHERE r.resolved_at >= now() - make_interval(days => a.window_days::int)
            AND r.route = 'automatic') AS fixed_auto,
         (SELECT count(*) FROM reporting.findings_remediated r WHERE r.resolved_at >= now() - make_interval(days => a.window_days::int)
            AND r.route = 'approval') AS fixed_approval,
         (SELECT avg(r.remediate_minutes) / 60.0 FROM reporting.findings_remediated r
          WHERE r.resolved_at >= now() - make_interval(days => a.window_days::int)) AS fix_hours,
         (SELECT avg(d.detect_minutes) / 60.0 FROM reporting.findings_event_attributed d
          WHERE d.first_detected_at >= now() - make_interval(days => a.window_days::int)) AS detect_hours,
         (SELECT avg(extract(epoch FROM (ap.decided_at - ra.created_at)) / 60.0) FROM aigov.approvals ap
          JOIN aigov.remediation_actions ra ON ra.id = ap.remediation_action_id
          WHERE ap.kind = 'remediation' AND ap.decided_at >= now() - make_interval(days => a.window_days::int)) AS approval_wait_min,
         (SELECT count(*) FROM aigov.audit_events e WHERE e.event_type = 'ai.explanation_generated'
            AND e.occurred_at >= now() - make_interval(days => a.window_days::int)) AS explanations
  FROM a),
c AS (
  SELECT a.*, m.*, 365.0 / a.window_days AS factor,
         round((365.0 / a.window_days) * (m.fixed_auto * a.manual_min + m.fixed_approval * greatest(a.manual_min - a.review_min, 0))
               / 60.0 * a.rate, 2) AS labor_savings,
         round((365.0 / a.window_days) * m.explanations * a.tokens * a.token_price / 1000000.0, 2) AS llm_inference,
         round(a.ops_hours * 12 * a.rate, 2) AS operating_effort
  FROM a, m)
SELECT c.currency, c.window_days, round(c.factor, 3) AS annualization_factor, c.source,
       c.fixed_auto AS remediations_automatic, c.fixed_approval AS remediations_after_approval, c.explanations AS ai_explanations,
       c.labor_savings, c.avoided AS avoided_incident_cost, c.license AS license_consolidation,
       c.subscription AS subscription_share, c.infrastructure AS infrastructure, c.llm_inference, c.operating_effort,
       CASE WHEN c.labor_savings IS NOT NULL THEN c.labor_savings + coalesce(c.avoided, 0) + coalesce(c.license, 0) END AS annual_value,
       CASE WHEN coalesce(c.subscription, c.infrastructure, c.llm_inference, c.operating_effort) IS NOT NULL
            THEN coalesce(c.subscription, 0) + coalesce(c.infrastructure, 0) + coalesce(c.llm_inference, 0) + coalesce(c.operating_effort, 0)
       END AS annual_cost,
       round(c.fix_hours, 2) AS automated_remediate_hours, round(c.detect_hours, 3) AS automated_detect_hours,
       round(c.approval_wait_min, 1) AS approval_wait_minutes, c.manual_fix_h AS manual_remediate_hours, c.manual_detect_h AS manual_detect_hours,
       (SELECT string_agg(ic.key, ', ' ORDER BY ic.ord) FROM aigov.roi_input_catalog ic
        WHERE ic.required AND NOT EXISTS (SELECT FROM aigov.roi_assumptions x WHERE x.key = ic.key AND x.value IS NOT NULL)) AS missing_inputs
FROM c;

-- Net value, ROI and payback on top of the summary
CREATE VIEW reporting.roi_result AS
SELECT s.*, CASE WHEN s.annual_value IS NOT NULL AND s.annual_cost IS NOT NULL THEN s.annual_value - s.annual_cost END AS net_annual_value,
       CASE WHEN s.annual_cost > 0 AND s.annual_value IS NOT NULL THEN round(100.0 * (s.annual_value - s.annual_cost) / s.annual_cost, 1) END AS roi_pct,
       CASE WHEN s.annual_value > 0 AND s.annual_cost IS NOT NULL THEN round(s.annual_cost / (s.annual_value / 12.0), 1) END AS payback_months,
       CASE WHEN s.missing_inputs IS NULL THEN 'estimate' ELSE 'estimate (incomplete: ' || s.missing_inputs || ')' END AS label
FROM reporting.roi_summary s;

CREATE VIEW reporting.roi_line_items AS
SELECT li.ord, li.category, li.item, li.amount, r.currency, li.kind, li.basis
FROM reporting.roi_result r,
LATERAL (VALUES
  (1, 'value', 'Labor savings', r.labor_savings, 'estimate',
   'annualized verified fixes (' || r.remediations_automatic || ' automatic, ' || r.remediations_after_approval || ' after approval in '
   || r.window_days || ' days) x (manual minutes per fix - review minutes for approved fixes) / 60 x hourly rate'),
  (2, 'value', 'Avoided incident cost', r.avoided_incident_cost, 'customer input', 'your risk model (optional)'),
  (3, 'value', 'License consolidation', r.license_consolidation, 'customer input', 'tools no longer needed (optional)'),
  (4, 'cost', 'Subscription share (AAP, automation orchestrator)', r.subscription_share, 'customer input', 'your subscription share'),
  (5, 'cost', 'Infrastructure share', r.infrastructure, 'customer input', 'OpenShift capacity, PostgreSQL, OPA, Grafana, telemetry'),
  (6, 'cost', 'LLM inference', r.llm_inference, 'estimate',
   'annualized AI explanations (' || r.ai_explanations || ' in ' || r.window_days || ' days) x tokens per explanation x price per token'),
  (7, 'cost', 'Platform operating effort', r.operating_effort, 'estimate', 'hours per month x 12 x hourly rate'),
  (8, 'total', 'Annual value', r.annual_value, 'estimate', 'sum of the value lines'),
  (9, 'total', 'Annual cost', r.annual_cost, 'estimate', 'sum of the cost lines'),
  (10, 'total', 'Net annual value', r.net_annual_value, 'estimate', 'annual value - annual cost')
) AS li (ord, category, item, amount, kind, basis);

CREATE VIEW reporting.roi_response_times AS
SELECT x.ord, x.measure, x.approach, x.hours, x.kind
FROM reporting.roi_result r,
LATERAL (VALUES
  (1, 'time to detect', 'automated (measured)', r.automated_detect_hours, 'measured'),
  (2, 'time to detect', 'manual (your baseline)', r.manual_detect_hours, 'customer input'),
  (3, 'time to remediate', 'automated (measured)', r.automated_remediate_hours, 'measured'),
  (4, 'time to remediate', 'manual (your baseline)', r.manual_remediate_hours, 'customer input')
) AS x (ord, measure, approach, hours, kind);

CREATE FUNCTION api.roi_estimate()
RETURNS json
LANGUAGE sql SECURITY DEFINER STABLE SET search_path = pg_catalog, pg_temp AS $$
  SELECT json_build_object(
    'result', (SELECT row_to_json(r) FROM reporting.roi_result r),
    'line_items', (SELECT coalesce(json_agg(l ORDER BY l.ord), '[]') FROM reporting.roi_line_items l),
    'response_times', (SELECT coalesce(json_agg(t ORDER BY t.ord), '[]') FROM reporting.roi_response_times t),
    'assumptions', (SELECT coalesce(json_agg(a ORDER BY a.ord), '[]') FROM reporting.roi_assumptions a))
$$;

REVOKE ALL ON aigov.roi_input_catalog FROM PUBLIC;
REVOKE ALL ON reporting.roi_assumptions, reporting.roi_summary, reporting.roi_result, reporting.roi_line_items,
  reporting.roi_response_times FROM PUBLIC;
GRANT SELECT ON reporting.roi_assumptions, reporting.roi_summary, reporting.roi_result, reporting.roi_line_items,
  reporting.roi_response_times TO grafana_ro, aigov_auditor;
REVOKE ALL ON FUNCTION api.load_roi_assumptions(jsonb, text, text), api.roi_estimate() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.load_roi_assumptions(jsonb, text, text) TO aigov_registry;
GRANT EXECUTE ON FUNCTION api.roi_estimate() TO aigov_auditor;
