-- 04_analysis.sql
-- Each query answers one business question.

SET search_path TO churn;

\echo '--- Q1. What is moving monthly recurring revenue (MRR)?'
-- A FULL JOIN of each month to the one before it shows who arrived, left,
-- or changed plan.
WITH changes AS (
    SELECT COALESCE(c.month_end, (DATE_TRUNC('month', p.month_end) + INTERVAL '2 months - 1 day')::date) AS month_end,
           COALESCE(c.customer_id, p.customer_id) AS customer_id,
           COALESCE(p.mrr, 0)                     AS mrr_before,
           COALESCE(c.mrr, 0)                     AS mrr_after
    FROM mrr_month_end c
    FULL JOIN mrr_month_end p
      ON p.customer_id = c.customer_id
     AND p.month_end = (DATE_TRUNC('month', c.month_end) - INTERVAL '1 day')::date
),
typed AS (
    SELECT ch.month_end, ch.mrr_before, ch.mrr_after,
           CASE WHEN mrr_before = 0 AND DATE_TRUNC('month', k.signup_date) = DATE_TRUNC('month', ch.month_end) THEN 'new'
                WHEN mrr_before = 0         THEN 'returned'
                WHEN mrr_after = 0          THEN 'churned'
                WHEN mrr_after > mrr_before THEN 'upgraded'
                WHEN mrr_after < mrr_before THEN 'downgraded' END AS change_type
    FROM changes ch
    JOIN customers k USING (customer_id)
)
SELECT TO_CHAR(DATE_TRUNC('quarter', month_end), 'YYYY "Q"Q')                         AS quarter,
       SUM(mrr_after - mrr_before) FILTER (WHERE change_type = 'new')                 AS new_mrr,
       SUM(mrr_after - mrr_before) FILTER (WHERE change_type = 'returned')            AS returned,
       SUM(mrr_after - mrr_before) FILTER (WHERE change_type = 'upgraded')            AS upgraded,
       SUM(mrr_after - mrr_before) FILTER (WHERE change_type = 'downgraded')          AS downgraded,
       SUM(mrr_after - mrr_before) FILTER (WHERE change_type = 'churned')             AS churned,
       SUM(mrr_after - mrr_before)                                                    AS net_change,
       SUM(SUM(mrr_after - mrr_before)) OVER (ORDER BY DATE_TRUNC('quarter', month_end)) AS mrr_at_end
FROM typed
CROSS JOIN report_params r
WHERE month_end <= r.as_of
GROUP BY DATE_TRUNC('quarter', month_end)
ORDER BY DATE_TRUNC('quarter', month_end);

\echo '--- Q2. When do customers leave?'
-- A survival curve. Each month counts only customers who signed up long enough
-- ago to have completed it, so recent signups do not distort the result.
WITH months AS (SELECT GENERATE_SERIES(1, 15) AS month_no),
risk_set AS (
    SELECT m.month_no,
           COUNT(*)                                       AS at_risk,
           COUNT(*) FILTER (WHERE l.churn_month = m.month_no) AS left_this_month
    FROM months m
    JOIN customer_life l ON l.months_observed >= m.month_no
                        AND (l.churn_month IS NULL OR l.churn_month >= m.month_no)
    GROUP BY m.month_no
)
SELECT month_no,
       at_risk,
       left_this_month,
       ROUND(100.0 * left_this_month / at_risk, 1)        AS churn_pct,
       ROUND((100 * EXP(SUM(LN(1 - left_this_month::numeric / at_risk)) OVER (ORDER BY month_no)))::numeric, 1)
                                                          AS still_customers_pct
FROM risk_set
ORDER BY month_no;

\echo '--- Q3. Are newer customers staying longer? (percent still active)'
-- Shows a value only when everyone in the group has reached that month.
WITH cohorts AS (
    SELECT DATE_TRUNC('quarter', signup_date)::date AS cohort,
           m.month_no,
           COUNT(*)                                       AS customers,
           BOOL_AND(l.months_observed >= m.month_no)      AS is_complete,
           100.0 * AVG((l.churn_month IS NULL OR l.churn_month > m.month_no)::int) AS retained_pct
    FROM customer_life l
    CROSS JOIN (VALUES (1), (3), (6), (9), (12)) AS m (month_no)
    GROUP BY 1, 2
)
SELECT TO_CHAR(cohort, 'YYYY "Q"Q')                                             AS signup_quarter,
       MAX(customers)                                                           AS customers,
       ROUND(MAX(retained_pct) FILTER (WHERE month_no = 1  AND is_complete), 1) AS month_1,
       ROUND(MAX(retained_pct) FILTER (WHERE month_no = 3  AND is_complete), 1) AS month_3,
       ROUND(MAX(retained_pct) FILTER (WHERE month_no = 6  AND is_complete), 1) AS month_6,
       ROUND(MAX(retained_pct) FILTER (WHERE month_no = 9  AND is_complete), 1) AS month_9,
       ROUND(MAX(retained_pct) FILTER (WHERE month_no = 12 AND is_complete), 1) AS month_12
FROM cohorts
GROUP BY cohort
ORDER BY cohort;

\echo '--- Q4. Does finishing setup matter? (monthly contracts, first 90 days)'
SELECT first_plan                                                               AS plan,
       COUNT(*)                                                                 AS customers,
       ROUND(100.0 * AVG(completed_setup::int), 1)                              AS finished_setup_pct,
       ROUND(100.0 * AVG((COALESCE(churn_month, 99) <= 3)::int) FILTER (WHERE completed_setup), 1) AS early_churn_finished,
       ROUND(100.0 * AVG((COALESCE(churn_month, 99) <= 3)::int) FILTER (WHERE NOT completed_setup), 1) AS early_churn_skipped
FROM customer_life
WHERE contract = 'Monthly' AND months_observed >= 3
GROUP BY ROLLUP (first_plan)
ORDER BY GROUPING(first_plan), MIN(customer_id);

\echo '--- Q5. Which plans and contracts lose the most?'
-- Churn rate = cancellations divided by months of customer time.
WITH exposure AS (
    SELECT first_plan, contract,
           SUM(COALESCE(cancel_date, r.as_of) - signup_date) / 30.4375          AS customer_months,
           COUNT(*) FILTER (WHERE has_churned)                                  AS churned
    FROM customer_life
    CROSS JOIN report_params r
    GROUP BY first_plan, contract
)
SELECT e.first_plan                                                             AS plan,
       e.contract,
       e.churned,
       ROUND(100.0 * e.churned / e.customer_months, 2)                          AS monthly_churn_pct,
       ROUND(e.churned * p.monthly_price)                                       AS mrr_lost,
       ROUND(100.0 * e.churned * p.monthly_price / SUM(e.churned * p.monthly_price) OVER (), 1) AS pct_of_mrr_lost
FROM exposure e
JOIN plans p ON p.plan = e.first_plan
ORDER BY p.monthly_price, e.contract;

\echo '--- Q6. Which channels bring customers who stay?'
SELECT channel,
       COUNT(*)                                                                 AS customers,
       ROUND(100.0 * COUNT(*) FILTER (WHERE has_churned)
             / (SUM(COALESCE(cancel_date, r.as_of) - signup_date) / 30.4375), 2) AS monthly_churn_pct,
       RANK() OVER (ORDER BY COUNT(*) FILTER (WHERE has_churned)
             / (SUM(COALESCE(cancel_date, r.as_of) - signup_date) / 30.4375))   AS best_rank
FROM customer_life
CROSS JOIN report_params r
GROUP BY channel
ORDER BY best_rank;

\echo '--- Q7. Why do customers leave?'
SELECT cancel_reason,
       COUNT(*)                                                                 AS cancellations,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)                       AS pct_of_total,
       SUM(p.monthly_price)                                                     AS mrr_lost,
       ROUND(100.0 * SUM(p.monthly_price) / SUM(SUM(p.monthly_price)) OVER (), 1) AS pct_of_mrr_lost
FROM subscription_events e
JOIN plans p USING (plan)
WHERE event_type = 'cancel'
GROUP BY cancel_reason
ORDER BY cancellations DESC;

\echo '--- Q8. Can we spot customers before they leave? Test it against the past'
-- Score customers on four past dates, then see who left in the next 60 days.
WITH tested AS (
    SELECT t.score_date, r.risk_tier, r.mrr,
           EXISTS (
               SELECT 1 FROM subscription_events e
               WHERE e.customer_id = r.customer_id AND e.event_type = 'cancel'
                 AND e.event_date > t.score_date AND e.event_date <= t.score_date + 60
           ) AS left_within_60
    FROM (VALUES (DATE '2025-01-31'), (DATE '2025-04-30'),
                 (DATE '2025-07-31'), (DATE '2025-10-31')) AS t (score_date)
    CROSS JOIN LATERAL risk_as_of(t.score_date) r
)
SELECT risk_tier,
       COUNT(*)                                                                 AS customers_scored,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)                       AS pct_of_customers,
       COUNT(*) FILTER (WHERE left_within_60)                                   AS left_within_60_days,
       ROUND(100.0 * AVG(left_within_60::int), 1)                               AS left_pct,
       ROUND(100.0 * COUNT(*) FILTER (WHERE left_within_60)
             / SUM(COUNT(*) FILTER (WHERE left_within_60)) OVER (), 1)          AS pct_of_all_churn
FROM tested
GROUP BY risk_tier
ORDER BY left_pct DESC;

\echo '--- Q8b. Is the score steady from one date to the next?'
SELECT t.score_date,
       COUNT(*) FILTER (WHERE r.risk_tier = 'High')                             AS high_risk_customers,
       ROUND(100.0 * AVG(x.has_left::int) FILTER (WHERE r.risk_tier = 'High'), 1) AS high_left_pct,
       ROUND(100.0 * AVG(x.has_left::int) FILTER (WHERE r.risk_tier = 'Low'), 1)  AS low_left_pct
FROM (VALUES (DATE '2025-01-31'), (DATE '2025-04-30'),
             (DATE '2025-07-31'), (DATE '2025-10-31')) AS t (score_date)
CROSS JOIN LATERAL risk_as_of(t.score_date) r
CROSS JOIN LATERAL (
    SELECT EXISTS (
        SELECT 1 FROM subscription_events e
        WHERE e.customer_id = r.customer_id AND e.event_type = 'cancel'
          AND e.event_date > t.score_date AND e.event_date <= t.score_date + 60
    ) AS has_left
) x
GROUP BY t.score_date
ORDER BY t.score_date;

\echo '--- Q9. Who is at risk right now?'
SELECT r.risk_tier,
       COUNT(*)                                                                 AS customers,
       SUM(r.mrr)                                                               AS mrr,
       ROUND(100.0 * SUM(r.mrr) / SUM(SUM(r.mrr)) OVER (), 1)                   AS pct_of_mrr,
       COUNT(*) FILTER (WHERE r.usage_drop)                                     AS usage_drop,
       COUNT(*) FILTER (WHERE r.payment_failed)                                 AS payment_failed,
       COUNT(*) FILTER (WHERE r.no_setup)                                       AS no_setup
FROM report_params p
CROSS JOIN LATERAL risk_as_of(p.as_of) r
GROUP BY r.risk_tier
ORDER BY MIN(CASE r.risk_tier WHEN 'High' THEN 1 WHEN 'Medium' THEN 2 ELSE 3 END);

\echo '--- Q10. Which customers are worth a retention offer?'
-- The offer is 20% off for 3 months. Everyone who gets it costs money, even
-- those who would have stayed. The break-even rate is the share of leaving
-- customers the offer must save to pay for itself. Customers with a failed
-- payment are left out, because they need a new card, not a discount.
WITH past AS (
    SELECT r.risk_tier,
           AVG(EXISTS (
               SELECT 1 FROM subscription_events e
               WHERE e.customer_id = r.customer_id AND e.event_type = 'cancel'
                 AND e.event_date > t.score_date AND e.event_date <= t.score_date + 60
           )::int) AS leave_rate
    FROM (VALUES (DATE '2025-01-31'), (DATE '2025-04-30'),
                 (DATE '2025-07-31'), (DATE '2025-10-31')) AS t (score_date)
    CROSS JOIN LATERAL risk_as_of(t.score_date) r
    WHERE NOT r.payment_failed
    GROUP BY r.risk_tier
),
today AS (
    SELECT r.risk_tier, COUNT(*) AS customers, SUM(r.mrr) AS mrr
    FROM report_params p
    CROSS JOIN LATERAL risk_as_of(p.as_of) r
    WHERE NOT r.payment_failed
    GROUP BY r.risk_tier
)
SELECT t.risk_tier,
       t.customers,
       ROUND(100 * a.leave_rate, 1)                                             AS expected_to_leave_pct,
       ROUND(t.mrr * p.offer_cost_months)                                       AS offer_cost,
       ROUND(t.mrr * a.leave_rate * p.months_if_saved * p.gross_margin)         AS value_if_all_saved,
       ROUND(100 * p.offer_cost_months / (a.leave_rate * p.months_if_saved * p.gross_margin), 1) AS break_even_save_pct,
       CASE WHEN p.offer_cost_months > a.leave_rate * p.months_if_saved * p.gross_margin
                THEN 'Loses money'
            WHEN p.offer_cost_months > a.leave_rate * p.months_if_saved * p.gross_margin / 3
                THEN 'Must save over 1 in 3'
            ELSE 'Worth testing' END                                            AS verdict
FROM today t
JOIN past a USING (risk_tier)
CROSS JOIN report_params p
ORDER BY a.leave_rate DESC;
