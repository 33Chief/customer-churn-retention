-- 03_views.sql
-- Shared definitions, so every query counts customers and revenue the same way.

SET search_path TO churn;

-- One row for each stretch of time a customer spent on one plan.
CREATE MATERIALIZED VIEW plan_periods AS
WITH ordered AS (
    SELECT customer_id, event_type, plan,
           event_date                       AS started,
           LEAD(event_date) OVER w          AS ended,
           LEAD(event_type) OVER w          AS ended_by
    FROM subscription_events
    WINDOW w AS (PARTITION BY customer_id ORDER BY event_date, event_id)
)
SELECT o.customer_id, o.plan, p.monthly_price AS mrr, o.started, o.ended, o.ended_by
FROM ordered o
JOIN plans p USING (plan)
WHERE o.event_type <> 'cancel';

CREATE INDEX ix_plan_periods_customer ON plan_periods (customer_id, started);
ANALYZE plan_periods;

-- Active customers and monthly recurring revenue (MRR) at each month end.
CREATE MATERIALIZED VIEW mrr_month_end AS
SELECT m.month_end, pp.customer_id, pp.plan, pp.mrr
FROM report_params r
CROSS JOIN LATERAL (
    SELECT (d + INTERVAL '1 month - 1 day')::date AS month_end
    FROM GENERATE_SERIES(DATE '2024-01-01', r.as_of, INTERVAL '1 month') d
) m
JOIN plan_periods pp
  ON pp.started <= m.month_end
 AND (pp.ended IS NULL OR pp.ended > m.month_end);

CREATE UNIQUE INDEX ux_mrr_month_end ON mrr_month_end (month_end, customer_id);

-- One row per customer, measured to the first cancellation.
-- Customers who are still active have only been observed so far, so
-- months_observed says how long we have watched them.
CREATE MATERIALIZED VIEW customer_life AS
SELECT c.customer_id, c.signup_date, c.channel, c.contract,
       s.plan                                    AS first_plan,
       c.setup_completed_date IS NOT NULL        AS completed_setup,
       x.event_date                              AS cancel_date,
       x.cancel_reason,
       x.event_date IS NOT NULL                  AS has_churned,
       -- Month in which the customer left (1 = first month)
       FLOOR((x.event_date - c.signup_date) / 30.4375)::int + 1 AS churn_month,
       FLOOR((r.as_of - c.signup_date) / 30.4375)::int          AS months_observed
FROM customers c
CROSS JOIN report_params r
JOIN subscription_events s ON s.customer_id = c.customer_id AND s.event_type = 'start'
LEFT JOIN LATERAL (
    SELECT e.event_date, e.cancel_reason
    FROM subscription_events e
    WHERE e.customer_id = c.customer_id AND e.event_type = 'cancel'
    ORDER BY e.event_date
    LIMIT 1
) x ON TRUE;

CREATE UNIQUE INDEX ux_customer_life ON customer_life (customer_id);

-- Scores every active customer on any month end, using only what was known
-- that day. This lets the score be tested against the past.
--   3 points  usage fell 40% or more against the prior three months
--   3 points  the latest payment attempt failed
--   2 points  in the first 90 days and never finished setup
--   -2 points on an annual contract with more than 60 days left
CREATE FUNCTION risk_as_of(p_date DATE)
RETURNS TABLE (
    customer_id INT, plan TEXT, mrr NUMERIC, usage_drop BOOLEAN,
    payment_failed BOOLEAN, no_setup BOOLEAN, risk_tier TEXT
)
LANGUAGE sql STABLE AS $$
    WITH active AS (
        SELECT pp.customer_id, pp.plan, pp.mrr, c.signup_date, c.contract, c.setup_completed_date,
               (p_date - (
                   SELECT MAX(e.event_date) FROM churn.subscription_events e
                   WHERE e.customer_id = pp.customer_id
                     AND e.event_type IN ('start', 'reactivate') AND e.event_date <= p_date
               )) % 365 AS days_into_year
        FROM churn.plan_periods pp
        JOIN churn.customers c USING (customer_id)
        WHERE pp.started <= p_date AND (pp.ended IS NULL OR pp.ended > p_date)
    ),
    signals AS (
        SELECT a.*,
               COALESCE(u.this_month < 0.6 * u.prior_avg, FALSE)              AS usage_drop,
               COALESCE(i.status = 'failed', FALSE)                           AS payment_failed,
               p_date - a.signup_date <= 90
                   AND (a.setup_completed_date IS NULL OR a.setup_completed_date > p_date) AS no_setup
        FROM active a
        LEFT JOIN LATERAL (
            SELECT MAX(x.active_days) FILTER (WHERE x.usage_month = DATE_TRUNC('month', p_date)) AS this_month,
                   AVG(x.active_days) FILTER (WHERE x.usage_month < DATE_TRUNC('month', p_date)) AS prior_avg
            FROM churn.usage_monthly x
            WHERE x.customer_id = a.customer_id
              AND x.usage_month <= p_date
              AND x.usage_month >= DATE_TRUNC('month', p_date) - INTERVAL '3 months'
              AND x.usage_month > a.signup_date          -- skip the partial first month
        ) u ON TRUE
        LEFT JOIN LATERAL (
            SELECT v.status
            FROM churn.invoices v
            WHERE v.customer_id = a.customer_id AND v.attempt_date <= p_date
            ORDER BY v.attempt_date DESC
            LIMIT 1
        ) i ON TRUE
    ),
    scored AS (
        SELECT s.*,
               3 * usage_drop::int + 3 * payment_failed::int + 2 * no_setup::int
               - CASE WHEN contract = 'Annual' AND days_into_year < 305 THEN 2 ELSE 0 END AS points
        FROM signals s
    )
    SELECT customer_id, plan, mrr, usage_drop, payment_failed, no_setup,
           CASE WHEN points >= 3 THEN 'High' WHEN points >= 1 THEN 'Medium' ELSE 'Low' END
    FROM scored
$$;
