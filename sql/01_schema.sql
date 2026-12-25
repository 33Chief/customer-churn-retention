-- 01_schema.sql
-- Creates every table. Safe to re-run: it rebuilds from zero.

DROP SCHEMA IF EXISTS churn CASCADE;
CREATE SCHEMA churn;
SET search_path TO churn;

-- The snapshot date keeps results the same no matter when this is run.
-- The offer settings are assumptions used in Q10. Change them to test others.
CREATE TABLE report_params (
    as_of               DATE    NOT NULL,
    offer_cost_months   NUMERIC NOT NULL,  -- 20% off for 3 months = 0.6 months of revenue
    months_if_saved     NUMERIC NOT NULL,  -- extra months a saved customer stays
    gross_margin        NUMERIC NOT NULL
);
INSERT INTO report_params VALUES ('2025-12-31', 0.6, 6, 0.80);

CREATE TABLE plans (
    plan          TEXT PRIMARY KEY,
    monthly_price NUMERIC(8,2) NOT NULL
);
INSERT INTO plans VALUES ('Starter', 29), ('Team', 99), ('Business', 299);

CREATE TABLE customers (
    customer_id          INT PRIMARY KEY,
    signup_date          DATE NOT NULL,
    channel              TEXT NOT NULL,
    contract             TEXT NOT NULL CHECK (contract IN ('Monthly', 'Annual')),
    setup_completed_date DATE
);

CREATE TABLE stg_subscription_events (
    event_id INT, customer_id INT, event_date DATE,
    event_type TEXT, plan TEXT, cancel_reason TEXT
);

CREATE TABLE subscription_events (
    event_id      INT PRIMARY KEY,
    customer_id   INT  NOT NULL REFERENCES customers,
    event_date    DATE NOT NULL,
    event_type    TEXT NOT NULL CHECK (event_type IN
        ('start', 'upgrade', 'downgrade', 'cancel', 'reactivate')),
    plan          TEXT NOT NULL REFERENCES plans,
    cancel_reason TEXT
);
-- Most queries look up one customer's history, so this index matters most
CREATE INDEX ix_events_customer_date ON subscription_events (customer_id, event_date);

CREATE TABLE invoices (
    customer_id  INT  NOT NULL REFERENCES customers,
    attempt_date DATE NOT NULL,
    amount       NUMERIC(8,2) NOT NULL,
    status       TEXT NOT NULL CHECK (status IN ('paid', 'failed'))
);
CREATE INDEX ix_invoices_customer_date ON invoices (customer_id, attempt_date);

CREATE TABLE usage_monthly (
    customer_id INT  NOT NULL REFERENCES customers,
    usage_month DATE NOT NULL,
    active_days INT  NOT NULL
);
CREATE INDEX ix_usage_customer_month ON usage_monthly (customer_id, usage_month);
