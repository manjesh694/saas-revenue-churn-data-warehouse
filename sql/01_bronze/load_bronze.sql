-- =============================================================================
-- LAYER 1: BRONZE (RAW LANDING ZONE)
-- Purpose: Ingest raw source extracts as-is (all VARCHAR where formats vary)
--          with ingestion audit metadata (_ingested_at, _source_file).
--          No business transformations or filtering happen in Bronze.
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS bronze;

CREATE OR REPLACE TABLE bronze.crm_accounts AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/crm_accounts.csv' AS _source_file
FROM read_csv('data/raw/crm_accounts.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE bronze.crm_plan_history AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/crm_plan_history.csv' AS _source_file
FROM read_csv('data/raw/crm_plan_history.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE bronze.billing_subscriptions AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/billing_subscriptions.csv' AS _source_file
FROM read_csv('data/raw/billing_subscriptions.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE bronze.billing_invoices AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/billing_invoices.csv' AS _source_file
FROM read_csv('data/raw/billing_invoices.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE bronze.billing_payments AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/billing_payments.csv' AS _source_file
FROM read_csv('data/raw/billing_payments.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE bronze.product_monthly_usage AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/product_monthly_usage.csv' AS _source_file
FROM read_csv('data/raw/product_monthly_usage.csv', all_varchar = true, header = true);

CREATE OR REPLACE TABLE bronze.support_tickets AS
SELECT
    *,
    CURRENT_TIMESTAMP AS _ingested_at,
    'data/raw/support_tickets.csv' AS _source_file
FROM read_csv('data/raw/support_tickets.csv', all_varchar = true, header = true);
