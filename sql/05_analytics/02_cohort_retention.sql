-- =============================================================================
-- ANALYTICS 02: MONTHLY COHORT RETENTION (LOGO & NET REVENUE)
-- Business Question: After Month 0, what % of customers AND what % of initial
--                    MRR do we retain across each signup cohort?
-- =============================================================================

WITH cohort_base AS (
    SELECT
        cohort_month,
        COUNT(DISTINCT customer_key) AS cohort_customers,
        ROUND(SUM(mrr_usd), 2) AS cohort_initial_mrr
    FROM gold.fact_monthly_mrr
    WHERE months_since_signup = 0
    GROUP BY cohort_month
),
cohort_activity AS (
    SELECT
        cohort_month,
        months_since_signup,
        COUNT(DISTINCT customer_key) AS active_customers,
        ROUND(SUM(mrr_usd), 2) AS retained_mrr
    FROM gold.fact_monthly_mrr
    WHERE months_since_signup BETWEEN 0 AND 12
    GROUP BY cohort_month, months_since_signup
)
SELECT
    a.cohort_month,
    STRFTIME(a.cohort_month, '%Y-%m') AS cohort_label,
    b.cohort_customers,
    b.cohort_initial_mrr,
    a.months_since_signup,
    a.active_customers,
    a.retained_mrr,
    ROUND(100.0 * a.active_customers / NULLIF(b.cohort_customers, 0), 1) AS logo_retention_pct,
    ROUND(100.0 * a.retained_mrr / NULLIF(b.cohort_initial_mrr, 0), 1) AS net_revenue_retention_pct
FROM cohort_activity a
INNER JOIN cohort_base b
    ON a.cohort_month = b.cohort_month
ORDER BY a.cohort_month, a.months_since_signup;
