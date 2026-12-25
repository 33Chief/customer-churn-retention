-- 02_load_and_clean.sql
-- Loads the exports and cleans the subscription history.
-- Run from the repository root so the file paths resolve.

SET search_path TO churn;

\copy customers FROM 'data/customers.csv' WITH (FORMAT csv, HEADER)
\copy stg_subscription_events FROM 'data/subscription_events.csv' WITH (FORMAT csv, HEADER)
\copy invoices FROM 'data/invoices.csv' WITH (FORMAT csv, HEADER)
\copy usage_monthly FROM 'data/usage_monthly.csv' WITH (FORMAT csv, HEADER)

-- Step 1: standardize labels and number the copies of each event
CREATE TEMP TABLE labeled AS
SELECT event_id, customer_id, event_date,
       LOWER(TRIM(event_type)) AS event_type,
       plan, cancel_reason,
       event_type <> LOWER(TRIM(event_type)) AS label_fixed,
       ROW_NUMBER() OVER (
           PARTITION BY customer_id, event_date, LOWER(TRIM(event_type)), plan
           ORDER BY event_id
       ) AS copy_no
FROM stg_subscription_events;

-- Step 2: find cancellations logged again after the customer already left
CREATE TEMP TABLE sequenced AS
SELECT *,
       event_type = 'cancel'
       AND LAG(event_type) OVER (PARTITION BY customer_id ORDER BY event_date, event_id) = 'cancel'
           AS is_repeat_cancel
FROM labeled
WHERE copy_no = 1;

\echo '--- DQ. Problems found in the subscription history'
SELECT 'Total rows' AS check_name, COUNT(*) AS row_count FROM stg_subscription_events
UNION ALL
SELECT 'Inconsistent labels fixed', COUNT(*) FROM labeled WHERE label_fixed
UNION ALL
SELECT 'Duplicate rows removed', COUNT(*) FROM labeled WHERE copy_no > 1
UNION ALL
SELECT 'Repeated cancellations removed', COUNT(*) FROM sequenced WHERE is_repeat_cancel;

INSERT INTO subscription_events
SELECT event_id, customer_id, event_date, event_type, plan, cancel_reason
FROM sequenced
WHERE is_repeat_cancel IS NOT TRUE;

ANALYZE;
