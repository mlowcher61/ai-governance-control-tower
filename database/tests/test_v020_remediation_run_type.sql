-- SQL assertions for V020: a run that starts as an assessment (WF-02's re-assessment) becomes a remediation run when a
-- remediation starts in it; other types are never changed; no assessment run holds remediation actions.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE rid uuid := '00000000-0000-0000-0000-00000000fa01';
BEGIN
  PERFORM aigov.ensure_governance_run(rid);                              -- the re-assessment creates it
  IF (SELECT run_type FROM aigov.governance_runs WHERE id = rid) <> 'assessment' THEN RAISE EXCEPTION 'not created as assessment'; END IF;
  PERFORM aigov.ensure_governance_run(rid, 'remediation', 'manual');     -- begin_remediation
  IF (SELECT run_type FROM aigov.governance_runs WHERE id = rid) <> 'remediation' THEN RAISE EXCEPTION 'not upgraded to remediation'; END IF;
  PERFORM aigov.ensure_governance_run(rid);                              -- later writes keep it
  IF (SELECT run_type FROM aigov.governance_runs WHERE id = rid) <> 'remediation' THEN RAISE EXCEPTION 'downgraded'; END IF;
  INSERT INTO aigov.governance_runs (id, run_type, trigger_type) VALUES ('00000000-0000-0000-0000-00000000fa02', 'targeted_reassessment', 'event');
  PERFORM aigov.ensure_governance_run('00000000-0000-0000-0000-00000000fa02', 'remediation', 'manual');
  IF (SELECT run_type FROM aigov.governance_runs WHERE id = '00000000-0000-0000-0000-00000000fa02') <> 'targeted_reassessment' THEN
    RAISE EXCEPTION 'a targeted re-assessment changed type';
  END IF;
  IF EXISTS (SELECT FROM aigov.governance_runs g WHERE g.run_type = 'assessment'
               AND EXISTS (SELECT FROM aigov.remediation_actions r WHERE r.governance_run_id = g.id)) THEN
    RAISE EXCEPTION 'an assessment run still holds remediation actions';
  END IF;
END $$;
ROLLBACK;
\echo 'test_v020_remediation_run_type: all assertions passed'
