-- =============================================================================
-- ANALYTICS 04: FAILED PAYMENT RECOVERY (DUNNING) & INVOLUNTARY CHURN
-- Business Question: Which payment failure reasons cost us the most revenue,
--                    and how effective is our retry/recovery workflow?
-- =============================================================================

WITH first_failures AS (
    SELECT
        invoice_id,
        customer_key,
        invoice_month,
        amount_usd,
        failure_reason,
        payment_method
    FROM gold.fact_payments
    WHERE attempt_number = 1
      AND payment_status = 'failed'
),
retry_outcomes AS (
    SELECT
        f.invoice_id,
        f.invoice_month,
        f.amount_usd,
        f.failure_reason,
        f.payment_method,
        MAX(CASE WHEN p.is_recovered_retry THEN 1 ELSE 0 END) AS was_recovered
    FROM first_failures f
    LEFT JOIN gold.fact_payments p
        ON f.invoice_id = p.invoice_id
       AND p.attempt_number > 1
    GROUP BY f.invoice_id, f.invoice_month, f.amount_usd, f.failure_reason, f.payment_method
)
SELECT
    failure_reason,
    COUNT(*) AS failed_invoices,
    SUM(was_recovered) AS recovered_invoices,
    COUNT(*) - SUM(was_recovered) AS unrecovered_invoices,
    ROUND(100.0 * SUM(was_recovered) / NULLIF(COUNT(*), 0), 1) AS recovery_rate_pct,
    ROUND(SUM(amount_usd), 2) AS total_at_risk_usd,
    ROUND(SUM(CASE WHEN was_recovered = 1 THEN amount_usd ELSE 0 END), 2) AS recovered_usd,
    ROUND(SUM(CASE WHEN was_recovered = 0 THEN amount_usd ELSE 0 END), 2) AS lost_revenue_usd
FROM retry_outcomes
GROUP BY failure_reason
ORDER BY lost_revenue_usd DESC;
