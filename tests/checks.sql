-- checks.sql
-- Every check returns the number of failures. Any failure raises an error.

SET search_path TO churn;

DROP TABLE IF EXISTS check_results;
CREATE TEMP TABLE check_results AS
SELECT 'Every customer appears once' AS check_name,
       ABS((SELECT COUNT(*) FROM customers) - (SELECT COUNT(*) FROM customer_life)) AS failures
UNION ALL
SELECT 'Plan periods never overlap', COUNT(*)
FROM plan_periods a
JOIN plan_periods b ON b.customer_id = a.customer_id AND b.started > a.started
WHERE a.ended IS NULL OR a.ended > b.started
UNION ALL
SELECT 'No event follows a cancellation except a return', COUNT(*)
FROM (SELECT event_type, LAG(event_type) OVER (PARTITION BY customer_id ORDER BY event_date, event_id) AS previous
      FROM subscription_events) x
WHERE previous = 'cancel' AND event_type <> 'reactivate'
UNION ALL
-- Starts minus cancellations must equal the customers active at the end
SELECT 'Active customers match events', ABS(
    (SELECT COUNT(*) FILTER (WHERE event_type IN ('start', 'reactivate'))
          - COUNT(*) FILTER (WHERE event_type = 'cancel') FROM subscription_events)
  - (SELECT COUNT(*) FROM mrr_month_end WHERE month_end = (SELECT as_of FROM report_params)))
UNION ALL
SELECT 'Risk score covers every active customer', ABS(
    (SELECT COUNT(*) FROM risk_as_of('2025-06-30'))
  - (SELECT COUNT(*) FROM mrr_month_end WHERE month_end = '2025-06-30'))
UNION ALL
SELECT 'Annual customers cancel by choice only at renewal', COUNT(*)
FROM customer_life
WHERE contract = 'Annual' AND cancel_reason <> 'Payment failed' AND churn_month % 12 <> 0;

-- Hide everything after a past date, score that date again, and compare.
-- If the score ever used later information, the two results would differ.
DROP TABLE IF EXISTS score_before;
CREATE TEMP TABLE score_before AS SELECT * FROM risk_as_of('2025-06-30');
BEGIN;
DELETE FROM subscription_events WHERE event_date   > '2025-06-30';
DELETE FROM invoices            WHERE attempt_date > '2025-06-30';
DELETE FROM usage_monthly       WHERE usage_month  > '2025-06-30';
REFRESH MATERIALIZED VIEW plan_periods;
CREATE TEMP TABLE score_after AS SELECT * FROM risk_as_of('2025-06-30');
SELECT COUNT(*) AS leaks
FROM ((TABLE score_before EXCEPT TABLE score_after)
      UNION ALL
      (TABLE score_after EXCEPT TABLE score_before)) x
\gset
ROLLBACK;
INSERT INTO check_results VALUES ('Risk score never uses the future', :leaks);

\echo '--- Checks (failures should all be 0)'
SELECT * FROM check_results;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM check_results WHERE failures > 0) THEN
        RAISE EXCEPTION 'FAILED: see the check results';
    END IF;
    RAISE NOTICE 'ALL CHECKS PASSED';
END $$;
