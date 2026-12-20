-- =============================================================================
-- LAYER 2: SILVER (CLEANSED, CONFORMED, DEDUPLICATED & QUARANTINED)
-- Purpose:
--   1. Standardize casing, whitespace, region codes, channels, and null tokens.
--   2. Parse mixed date formats (YYYY-MM-DD, MM/DD/YYYY, DD-MM-YYYY) safely.
--   3. Deduplicate CDC / webhook retries keeping latest record per primary key.
--   4. Quarantine invalid/orphan/QA records instead of silently dropping them.
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS silver;

-- Central audit table for rejected records (observability pattern)
CREATE OR REPLACE TABLE silver.quarantine_records (
    source_table      VARCHAR,
    record_id         VARCHAR,
    rejection_reason  VARCHAR,
    raw_payload       VARCHAR,
    quarantined_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- -----------------------------------------------------------------------------
-- 1. CRM Accounts (deduplicated + standardized)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE _stg_crm_accounts AS
SELECT
    TRIM(account_id) AS account_id,
    TRIM(REGEXP_REPLACE(company_name, '\s+\(OLD\)$', '')) AS company_name,
    CASE
        WHEN contact_email IS NULL OR TRIM(contact_email) = '' OR contact_email NOT LIKE '%@%'
            THEN NULL
        ELSE LOWER(TRIM(contact_email))
    END AS contact_email,
    CASE LOWER(TRIM(segment))
        WHEN 'smb' THEN 'SMB'
        WHEN 'mid-market' THEN 'Mid-Market'
        WHEN 'enterprise' THEN 'Enterprise'
        ELSE 'Unknown'
    END AS segment,
    CASE LOWER(TRIM(region))
        WHEN 'na' THEN 'NA'
        WHEN 'n.a.' THEN 'NA'
        WHEN 'north america' THEN 'NA'
        WHEN 'u.s./na' THEN 'NA'
        WHEN 'emea' THEN 'EMEA'
        WHEN 'europe' THEN 'EMEA'
        WHEN 'apac' THEN 'APAC'
        WHEN 'asia-pacific' THEN 'APAC'
        WHEN 'latam' THEN 'LATAM'
        WHEN 'latin america' THEN 'LATAM'
        ELSE 'Unknown'
    END AS region,
    CASE
        WHEN industry IS NULL OR LOWER(TRIM(industry)) IN ('', 'n/a', 'null', 'none')
            THEN 'Unspecified'
        ELSE TRIM(industry)
    END AS industry,
    CASE LOWER(TRIM(acquisition_channel))
        WHEN 'organic search' THEN 'Organic Search'
        WHEN 'paid search' THEN 'Paid Search'
        WHEN 'product-led viral' THEN 'Product-Led Viral'
        WHEN 'partner referral' THEN 'Partner Referral'
        WHEN 'outbound sales' THEN 'Outbound Sales'
        ELSE 'Other'
    END AS acquisition_channel,
    COALESCE(
        TRY_STRPTIME(TRIM(signup_date), '%Y-%m-%d'),
        TRY_STRPTIME(TRIM(signup_date), '%m/%d/%Y'),
        TRY_STRPTIME(TRIM(signup_date), '%d-%m-%Y')
    )::DATE AS signup_date,
    TRY_CAST(TRIM(updated_at) AS TIMESTAMP) AS updated_at,
    LOWER(TRIM(source_system)) AS source_system
FROM bronze.crm_accounts
QUALIFY ROW_NUMBER() OVER (
    PARTITION BY TRIM(account_id)
    ORDER BY TRY_CAST(TRIM(updated_at) AS TIMESTAMP) DESC NULLS LAST
) = 1;

INSERT INTO silver.quarantine_records (source_table, record_id, rejection_reason, raw_payload)
SELECT
    'bronze.crm_accounts',
    account_id,
    CASE
        WHEN source_system = 'qa_sandbox' THEN 'qa_sandbox_record'
        WHEN signup_date IS NULL THEN 'invalid_signup_date'
        ELSE 'unknown_account_defect'
    END,
    CONCAT('company=', COALESCE(company_name, ''), '|signup_date=', COALESCE(CAST(signup_date AS VARCHAR), 'NULL'))
FROM _stg_crm_accounts
WHERE source_system = 'qa_sandbox'
   OR signup_date IS NULL;

CREATE OR REPLACE TABLE silver.crm_accounts AS
SELECT *
FROM _stg_crm_accounts
WHERE source_system <> 'qa_sandbox'
  AND signup_date IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 2. CRM Plan History (valid SCD2 source spans)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE silver.crm_plan_history AS
SELECT
    TRIM(h.history_id) AS history_id,
    TRIM(h.account_id) AS account_id,
    TRIM(h.plan_id) AS plan_id,
    TRY_STRPTIME(TRIM(h.effective_from), '%Y-%m-%d')::DATE AS effective_from,
    TRY_STRPTIME(TRIM(NULLIF(h.effective_to, '')), '%Y-%m-%d')::DATE AS effective_to,
    LOWER(TRIM(h.change_reason)) AS change_reason
FROM bronze.crm_plan_history h
INNER JOIN silver.crm_accounts a
    ON TRIM(h.account_id) = a.account_id;

-- -----------------------------------------------------------------------------
-- 3. Billing Subscriptions
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE silver.billing_subscriptions AS
SELECT
    TRIM(s.subscription_id) AS subscription_id,
    TRIM(s.account_id) AS account_id,
    TRIM(s.initial_plan_id) AS initial_plan_id,
    TRIM(s.current_plan_id) AS current_plan_id,
    LOWER(TRIM(s.billing_cycle)) AS billing_cycle,
    COALESCE(
        TRY_STRPTIME(TRIM(s.start_date), '%Y-%m-%d'),
        TRY_STRPTIME(TRIM(s.start_date), '%m/%d/%Y'),
        TRY_STRPTIME(TRIM(s.start_date), '%d-%m-%Y')
    )::DATE AS start_date,
    TRY_STRPTIME(TRIM(NULLIF(s.end_date, '')), '%Y-%m-%d')::DATE AS end_date,
    LOWER(TRIM(s.status)) AS status,
    NULLIF(LOWER(TRIM(s.churn_type)), '') AS churn_type,
    ROUND(TRY_CAST(s.current_mrr_usd AS DOUBLE), 2) AS current_mrr_usd,
    ROUND(COALESCE(TRY_CAST(s.discount_pct AS DOUBLE), 0.0), 4) AS discount_pct
FROM bronze.billing_subscriptions s
INNER JOIN silver.crm_accounts a
    ON TRIM(s.account_id) = a.account_id;

-- -----------------------------------------------------------------------------
-- 4. Billing Invoices (quarantine invalid amounts, bad dates, orphan FKs, QA)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE _stg_billing_invoices AS
SELECT
    TRIM(i.invoice_id) AS invoice_id,
    TRIM(i.subscription_id) AS subscription_id,
    TRIM(i.account_id) AS account_id,
    TRIM(i.plan_id) AS plan_id,
    TRY_STRPTIME(TRIM(i.invoice_month), '%Y-%m-%d')::DATE AS invoice_month,
    COALESCE(
        TRY_STRPTIME(TRIM(i.invoice_date), '%Y-%m-%d'),
        TRY_STRPTIME(TRIM(i.invoice_date), '%m/%d/%Y'),
        TRY_STRPTIME(TRIM(i.invoice_date), '%d-%m-%Y')
    )::DATE AS invoice_date,
    TRY_STRPTIME(TRIM(i.due_date), '%Y-%m-%d')::DATE AS due_date,
    ROUND(TRY_CAST(i.amount_usd AS DOUBLE), 2) AS amount_usd,
    ROUND(COALESCE(TRY_CAST(i.discount_pct AS DOUBLE), 0.0), 4) AS discount_pct,
    LOWER(TRIM(i.status)) AS status,
    LOWER(TRIM(i.source_system)) AS source_system,
    (a.account_id IS NOT NULL) AS has_valid_account
FROM bronze.billing_invoices i
LEFT JOIN silver.crm_accounts a
    ON TRIM(i.account_id) = a.account_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY TRIM(i.invoice_id) ORDER BY i._ingested_at DESC) = 1;

INSERT INTO silver.quarantine_records (source_table, record_id, rejection_reason, raw_payload)
SELECT
    'bronze.billing_invoices',
    invoice_id,
    CASE
        WHEN source_system = 'qa_sandbox' THEN 'qa_sandbox_record'
        WHEN NOT has_valid_account THEN 'orphan_account_fk'
        WHEN invoice_date IS NULL OR invoice_month IS NULL THEN 'invalid_invoice_date'
        WHEN amount_usd IS NULL OR amount_usd <= 0 THEN 'non_positive_amount'
        ELSE 'unknown_invoice_defect'
    END,
    CONCAT('account_id=', account_id, '|amount=', COALESCE(CAST(amount_usd AS VARCHAR), 'NULL'), '|source=', source_system)
FROM _stg_billing_invoices
WHERE source_system = 'qa_sandbox'
   OR NOT has_valid_account
   OR invoice_date IS NULL
   OR invoice_month IS NULL
   OR amount_usd IS NULL
   OR amount_usd <= 0;

CREATE OR REPLACE TABLE silver.billing_invoices AS
SELECT
    invoice_id,
    subscription_id,
    account_id,
    plan_id,
    invoice_month,
    invoice_date,
    due_date,
    amount_usd,
    discount_pct,
    status,
    source_system
FROM _stg_billing_invoices
WHERE source_system <> 'qa_sandbox'
  AND has_valid_account
  AND invoice_date IS NOT NULL
  AND invoice_month IS NOT NULL
  AND amount_usd > 0;

-- -----------------------------------------------------------------------------
-- 5. Billing Payments (deduplicate webhook retries)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE silver.billing_payments AS
SELECT
    TRIM(p.payment_id) AS payment_id,
    TRIM(p.invoice_id) AS invoice_id,
    TRIM(p.account_id) AS account_id,
    COALESCE(
        TRY_STRPTIME(TRIM(p.payment_date), '%Y-%m-%d'),
        TRY_STRPTIME(TRIM(p.payment_date), '%m/%d/%Y'),
        TRY_STRPTIME(TRIM(p.payment_date), '%d-%m-%Y')
    )::DATE AS payment_date,
    ROUND(TRY_CAST(p.amount_usd AS DOUBLE), 2) AS amount_usd,
    LOWER(TRIM(p.payment_method)) AS payment_method,
    LOWER(TRIM(p.status)) AS status,
    TRY_CAST(p.attempt_number AS INTEGER) AS attempt_number,
    NULLIF(LOWER(TRIM(p.failure_reason)), '') AS failure_reason
FROM bronze.billing_payments p
INNER JOIN silver.billing_invoices i
    ON TRIM(p.invoice_id) = i.invoice_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY TRIM(p.payment_id) ORDER BY p._ingested_at DESC) = 1;

-- -----------------------------------------------------------------------------
-- 6. Product Monthly Usage Telemetry
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE silver.product_monthly_usage AS
SELECT
    TRIM(u.usage_id) AS usage_id,
    TRIM(u.account_id) AS account_id,
    TRY_STRPTIME(TRIM(u.usage_month), '%Y-%m-%d')::DATE AS usage_month,
    TRY_CAST(u.active_users AS INTEGER) AS active_users,
    TRY_CAST(u.provisioned_seats AS INTEGER) AS provisioned_seats,
    ROUND(
        LEAST(1.0, GREATEST(0.0, TRY_CAST(u.active_users AS DOUBLE) / NULLIF(TRY_CAST(u.provisioned_seats AS DOUBLE), 0))),
        4
    ) AS seat_utilization_rate,
    TRY_CAST(u.api_calls AS BIGINT) AS api_calls,
    TRY_CAST(u.dashboards_viewed AS INTEGER) AS dashboards_viewed,
    ROUND(TRY_CAST(u.feature_adoption_score AS DOUBLE), 1) AS feature_adoption_score
FROM bronze.product_monthly_usage u
INNER JOIN silver.crm_accounts a
    ON TRIM(u.account_id) = a.account_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY TRIM(u.usage_id) ORDER BY u._ingested_at DESC) = 1;

-- -----------------------------------------------------------------------------
-- 7. Support Tickets
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE silver.support_tickets AS
SELECT
    TRIM(t.ticket_id) AS ticket_id,
    TRIM(t.account_id) AS account_id,
    COALESCE(
        TRY_STRPTIME(TRIM(t.created_date), '%Y-%m-%d'),
        TRY_STRPTIME(TRIM(t.created_date), '%m/%d/%Y'),
        TRY_STRPTIME(TRIM(t.created_date), '%d-%m-%Y')
    )::DATE AS created_date,
    DATE_TRUNC('month', COALESCE(
        TRY_STRPTIME(TRIM(t.created_date), '%Y-%m-%d'),
        TRY_STRPTIME(TRIM(t.created_date), '%m/%d/%Y'),
        TRY_STRPTIME(TRIM(t.created_date), '%d-%m-%Y')
    ))::DATE AS ticket_month,
    TRIM(t.category) AS category,
    LOWER(TRIM(t.severity)) AS severity,
    ROUND(TRY_CAST(t.resolution_hours AS DOUBLE), 1) AS resolution_hours,
    LOWER(TRIM(t.status)) AS status,
    TRY_CAST(NULLIF(TRIM(t.csat_score), '') AS INTEGER) AS csat_score
FROM bronze.support_tickets t
INNER JOIN silver.crm_accounts a
    ON TRIM(t.account_id) = a.account_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY TRIM(t.ticket_id) ORDER BY t._ingested_at DESC) = 1;
