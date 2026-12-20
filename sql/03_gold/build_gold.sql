-- =============================================================================
-- LAYER 3: GOLD (DIMENSIONAL STAR SCHEMA + SCD TYPE 2 + ANALYTICS MARTS)
-- Purpose: Business-ready Kimball Star Schema optimized for BI & Executive SQL.
--   Dimensions:
--     - gold.dim_date
--     - gold.dim_plan
--     - gold.dim_customer
--     - gold.dim_customer_plan_scd2   (Slowly Changing Dimension Type 2)
--   Facts:
--     - gold.fact_monthly_mrr         (Grain: account_id x month)
--     - gold.fact_invoices            (Grain: invoice_id)
--     - gold.fact_payments            (Grain: payment_id)
--     - gold.fact_support_tickets     (Grain: ticket_id)
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS gold;

-- -----------------------------------------------------------------------------
-- Dimension: Date (2025-01-01 through 2026-12-31)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.dim_date AS
SELECT
    CAST(STRFTIME(d, '%Y%m%d') AS INTEGER) AS date_key,
    d::DATE AS full_date,
    DATE_TRUNC('month', d)::DATE AS month_start,
    EXTRACT(YEAR FROM d)::INTEGER AS year,
    EXTRACT(QUARTER FROM d)::INTEGER AS quarter,
    EXTRACT(MONTH FROM d)::INTEGER AS month_number,
    STRFTIME(d, '%Y-%m') AS year_month,
    STRFTIME(d, '%b %Y') AS month_label,
    (d = DATE_TRUNC('month', d)) AS is_month_start,
    (EXTRACT(ISODOW FROM d) IN (6, 7)) AS is_weekend
FROM GENERATE_SERIES(DATE '2025-01-01', DATE '2026-12-31', INTERVAL 1 DAY) AS t(d);

-- -----------------------------------------------------------------------------
-- Dimension: Plan
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.dim_plan AS
SELECT
    ROW_NUMBER() OVER (ORDER BY tier_rank)::INTEGER AS plan_key,
    plan_id,
    plan_name,
    tier_rank,
    list_mrr_usd,
    seat_limit
FROM (VALUES
    ('PLN-STR', 'Starter',    1,   49.00,   5),
    ('PLN-GRW', 'Growth',     2,  199.00,  20),
    ('PLN-BUS', 'Business',   3,  599.00,  75),
    ('PLN-ENT', 'Enterprise', 4, 1499.00, 300)
) AS p(plan_id, plan_name, tier_rank, list_mrr_usd, seat_limit);

-- -----------------------------------------------------------------------------
-- Dimension: Customer (current snapshot with subscription attributes)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.dim_customer AS
SELECT
    ROW_NUMBER() OVER (ORDER BY a.account_id)::INTEGER AS customer_key,
    a.account_id,
    a.company_name,
    COALESCE(a.contact_email, 'missing@unknown') AS contact_email,
    a.segment,
    a.region,
    a.industry,
    a.acquisition_channel,
    a.signup_date,
    DATE_TRUNC('month', a.signup_date)::DATE AS cohort_month,
    s.subscription_id,
    s.billing_cycle,
    s.initial_plan_id,
    s.current_plan_id,
    s.status AS subscription_status,
    COALESCE(s.churn_type, 'active') AS churn_type,
    s.end_date AS churn_date,
    s.current_mrr_usd,
    s.discount_pct
FROM silver.crm_accounts a
INNER JOIN silver.billing_subscriptions s
    ON a.account_id = s.account_id;

-- -----------------------------------------------------------------------------
-- Dimension: Customer Plan History (SCD Type 2)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.dim_customer_plan_scd2 AS
SELECT
    ROW_NUMBER() OVER (ORDER BY h.account_id, h.effective_from, h.history_id)::INTEGER AS scd_key,
    c.customer_key,
    h.account_id,
    p.plan_key,
    h.plan_id,
    p.plan_name,
    h.effective_from,
    COALESCE(h.effective_to, DATE '9999-12-31') AS effective_to,
    (h.effective_to IS NULL) AS is_current,
    h.change_reason
FROM silver.crm_plan_history h
INNER JOIN gold.dim_customer c
    ON h.account_id = c.account_id
INNER JOIN gold.dim_plan p
    ON h.plan_id = p.plan_id;

-- -----------------------------------------------------------------------------
-- Fact: Invoices
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.fact_invoices AS
SELECT
    i.invoice_id,
    c.customer_key,
    p.plan_key,
    CAST(STRFTIME(i.invoice_date, '%Y%m%d') AS INTEGER) AS invoice_date_key,
    i.invoice_month,
    i.invoice_date,
    i.due_date,
    i.amount_usd,
    i.discount_pct,
    i.status AS invoice_status
FROM silver.billing_invoices i
INNER JOIN gold.dim_customer c
    ON i.account_id = c.account_id
INNER JOIN gold.dim_plan p
    ON i.plan_id = p.plan_id;

-- -----------------------------------------------------------------------------
-- Fact: Payments (tracks attempts, failures & recovery)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.fact_payments AS
SELECT
    pay.payment_id,
    pay.invoice_id,
    c.customer_key,
    CAST(STRFTIME(pay.payment_date, '%Y%m%d') AS INTEGER) AS payment_date_key,
    pay.payment_date,
    i.invoice_month,
    pay.amount_usd,
    pay.payment_method,
    pay.status AS payment_status,
    pay.attempt_number,
    pay.failure_reason,
    (pay.attempt_number > 1 AND pay.status = 'succeeded') AS is_recovered_retry
FROM silver.billing_payments pay
INNER JOIN gold.dim_customer c
    ON pay.account_id = c.account_id
INNER JOIN silver.billing_invoices i
    ON pay.invoice_id = i.invoice_id;

-- -----------------------------------------------------------------------------
-- Fact: Support Tickets
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.fact_support_tickets AS
SELECT
    t.ticket_id,
    c.customer_key,
    CAST(STRFTIME(t.created_date, '%Y%m%d') AS INTEGER) AS created_date_key,
    t.created_date,
    t.ticket_month,
    t.category,
    t.severity,
    t.resolution_hours,
    t.status AS ticket_status,
    t.csat_score
FROM silver.support_tickets t
INNER JOIN gold.dim_customer c
    ON t.account_id = c.account_id;

-- -----------------------------------------------------------------------------
-- Fact: Monthly MRR & Product Health (Core SaaS Mart: account x month)
-- Uses LAG/LEAD to compute New, Expansion, Contraction, Retained & Churned MRR.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE gold.fact_monthly_mrr AS
WITH invoice_monthly AS (
    SELECT
        c.customer_key,
        c.account_id,
        c.cohort_month,
        i.invoice_month AS revenue_month,
        p.plan_key,
        p.plan_id,
        i.amount_usd AS mrr_usd,
        i.status AS invoice_status
    FROM silver.billing_invoices i
    INNER JOIN gold.dim_customer c
        ON i.account_id = c.account_id
    INNER JOIN gold.dim_plan p
        ON i.plan_id = p.plan_id
),
ticket_monthly AS (
    SELECT
        account_id,
        ticket_month,
        COUNT(*) AS tickets_opened,
        COUNT(*) FILTER (WHERE severity IN ('high', 'critical')) AS high_severity_tickets,
        ROUND(AVG(resolution_hours), 1) AS avg_resolution_hours,
        ROUND(AVG(csat_score), 2) AS avg_csat
    FROM silver.support_tickets
    GROUP BY account_id, ticket_month
),
mrr_with_lags AS (
    SELECT
        im.*,
        LAG(im.mrr_usd) OVER (PARTITION BY im.customer_key ORDER BY im.revenue_month) AS prev_mrr_usd,
        LEAD(im.revenue_month) OVER (PARTITION BY im.customer_key ORDER BY im.revenue_month) AS next_revenue_month,
        DATE_DIFF('month', im.cohort_month, im.revenue_month) AS months_since_signup
    FROM invoice_monthly im
)
SELECT
    m.customer_key,
    m.plan_key,
    m.revenue_month,
    m.cohort_month,
    m.months_since_signup,
    m.mrr_usd,
    COALESCE(m.prev_mrr_usd, 0.0) AS prev_mrr_usd,
    CASE WHEN m.prev_mrr_usd IS NULL THEN m.mrr_usd ELSE 0.0 END AS new_mrr_usd,
    CASE WHEN m.prev_mrr_usd IS NOT NULL AND m.mrr_usd > m.prev_mrr_usd THEN ROUND(m.mrr_usd - m.prev_mrr_usd, 2) ELSE 0.0 END AS expansion_mrr_usd,
    CASE WHEN m.prev_mrr_usd IS NOT NULL AND m.mrr_usd < m.prev_mrr_usd THEN ROUND(m.mrr_usd - m.prev_mrr_usd, 2) ELSE 0.0 END AS contraction_mrr_usd,
    CASE
        WHEN m.prev_mrr_usd IS NULL THEN 'new'
        WHEN m.mrr_usd > m.prev_mrr_usd THEN 'expansion'
        WHEN m.mrr_usd < m.prev_mrr_usd THEN 'contraction'
        ELSE 'retained'
    END AS mrr_movement_type,
    (m.next_revenue_month IS NULL AND m.revenue_month < DATE '2026-12-01') AS churned_next_month,
    m.invoice_status,
    COALESCE(u.active_users, 0) AS active_users,
    COALESCE(u.provisioned_seats, 0) AS provisioned_seats,
    COALESCE(u.seat_utilization_rate, 0.0) AS seat_utilization_rate,
    COALESCE(u.api_calls, 0) AS api_calls,
    COALESCE(u.feature_adoption_score, 0.0) AS feature_adoption_score,
    COALESCE(t.tickets_opened, 0) AS tickets_opened,
    COALESCE(t.high_severity_tickets, 0) AS high_severity_tickets,
    t.avg_resolution_hours,
    t.avg_csat
FROM mrr_with_lags m
LEFT JOIN silver.product_monthly_usage u
    ON m.account_id = u.account_id
   AND m.revenue_month = u.usage_month
LEFT JOIN ticket_monthly t
    ON m.account_id = t.account_id
   AND m.revenue_month = t.ticket_month;
