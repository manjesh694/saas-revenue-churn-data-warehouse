-- =============================================================================
-- AUTOMATED DATA QUALITY & RECONCILIATION TEST SUITE
-- Returns a structured scorecard across Silver & Gold layers.
-- Severity: CRITICAL (fails CI) | INFO (audit visibility)
-- =============================================================================

SELECT
    'pk_unique_dim_customer' AS check_name,
    'gold' AS layer,
    'CRITICAL' AS severity,
    COUNT(*) - COUNT(DISTINCT account_id) AS failed_count,
    CASE WHEN COUNT(*) = COUNT(DISTINCT account_id) THEN 'PASS' ELSE 'FAIL' END AS status,
    'Every account_id must appear exactly once in gold.dim_customer' AS details
FROM gold.dim_customer

UNION ALL

SELECT
    'pk_unique_fact_invoices',
    'gold',
    'CRITICAL',
    COUNT(*) - COUNT(DISTINCT invoice_id),
    CASE WHEN COUNT(*) = COUNT(DISTINCT invoice_id) THEN 'PASS' ELSE 'FAIL' END,
    'No duplicate invoice_id allowed in gold.fact_invoices'
FROM gold.fact_invoices

UNION ALL

SELECT
    'pk_unique_fact_payments',
    'gold',
    'CRITICAL',
    COUNT(*) - COUNT(DISTINCT payment_id),
    CASE WHEN COUNT(*) = COUNT(DISTINCT payment_id) THEN 'PASS' ELSE 'FAIL' END,
    'Webhook retries must be deduplicated in silver/gold payments'
FROM gold.fact_payments

UNION ALL

SELECT
    'pk_unique_fact_monthly_mrr_grain',
    'gold',
    'CRITICAL',
    COUNT(*) - COUNT(DISTINCT (customer_key, revenue_month)),
    CASE WHEN COUNT(*) = COUNT(DISTINCT (customer_key, revenue_month)) THEN 'PASS' ELSE 'FAIL' END,
    'Grain must be unique on (customer_key, revenue_month)'
FROM gold.fact_monthly_mrr

UNION ALL

SELECT
    'fk_integrity_invoices_to_customer',
    'gold',
    'CRITICAL',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Zero orphan customer_key references in gold.fact_invoices'
FROM gold.fact_invoices i
LEFT JOIN gold.dim_customer c ON i.customer_key = c.customer_key
WHERE c.customer_key IS NULL

UNION ALL

SELECT
    'fk_integrity_payments_to_invoices',
    'gold',
    'CRITICAL',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Zero orphan invoice_id references in gold.fact_payments'
FROM gold.fact_payments p
LEFT JOIN gold.fact_invoices i ON p.invoice_id = i.invoice_id
WHERE i.invoice_id IS NULL

UNION ALL

SELECT
    'domain_positive_invoice_amounts',
    'gold',
    'CRITICAL',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'All billed invoice amounts must be strictly > 0'
FROM gold.fact_invoices
WHERE amount_usd IS NULL OR amount_usd <= 0

UNION ALL

SELECT
    'domain_standardized_regions',
    'gold',
    'CRITICAL',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'All regions must conform to NA, EMEA, APAC, or LATAM'
FROM gold.dim_customer
WHERE region NOT IN ('NA', 'EMEA', 'APAC', 'LATAM')

UNION ALL

SELECT
    'domain_valid_utilization_bounds',
    'gold',
    'CRITICAL',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'Seat utilization rate must stay within [0.0, 1.0]'
FROM gold.fact_monthly_mrr
WHERE seat_utilization_rate < 0.0 OR seat_utilization_rate > 1.0

UNION ALL

SELECT
    'scd2_valid_date_ranges',
    'gold',
    'CRITICAL',
    COUNT(*),
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END,
    'SCD2 effective_from must be <= effective_to'
FROM gold.dim_customer_plan_scd2
WHERE effective_from > effective_to

UNION ALL

SELECT
    'reconciliation_silver_vs_gold_mrr',
    'gold',
    'CRITICAL',
    CASE
        WHEN ABS(
            (SELECT ROUND(SUM(amount_usd), 2) FROM silver.billing_invoices)
            - (SELECT ROUND(SUM(mrr_usd), 2) FROM gold.fact_monthly_mrr)
        ) < 0.01 THEN 0 ELSE 1
    END,
    CASE
        WHEN ABS(
            (SELECT ROUND(SUM(amount_usd), 2) FROM silver.billing_invoices)
            - (SELECT ROUND(SUM(mrr_usd), 2) FROM gold.fact_monthly_mrr)
        ) < 0.01 THEN 'PASS' ELSE 'FAIL'
    END,
    'Total billed revenue in Silver must reconcile to Gold fact_monthly_mrr within $0.01'

UNION ALL

SELECT
    'audit_quarantine_records_captured',
    'silver',
    'INFO',
    COUNT(*),
    CASE WHEN COUNT(*) > 0 THEN 'PASS' ELSE 'WARN' END,
    'Confirms corrupt/QA/orphan raw records were routed to silver.quarantine_records'
FROM silver.quarantine_records;
