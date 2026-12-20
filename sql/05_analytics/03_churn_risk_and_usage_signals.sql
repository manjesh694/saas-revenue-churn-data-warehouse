-- =============================================================================
-- ANALYTICS 03: CHURN LEADING INDICATORS (USAGE DROP & SUPPORT FRICTION)
-- Business Question: Do product usage drops, high-severity tickets, and low
--                    CSAT predict churn 1-2 months before cancellation?
-- =============================================================================

WITH customer_signals AS (
    SELECT
        m.customer_key,
        m.revenue_month,
        c.segment,
        m.mrr_usd,
        m.seat_utilization_rate,
        m.api_calls,
        m.feature_adoption_score,
        m.tickets_opened,
        m.high_severity_tickets,
        m.avg_csat,
        m.churned_next_month,
        LAG(m.api_calls) OVER (PARTITION BY m.customer_key ORDER BY m.revenue_month) AS prev_api_calls,
        ROUND(
            100.0 * (m.api_calls - LAG(m.api_calls) OVER (PARTITION BY m.customer_key ORDER BY m.revenue_month))
            / NULLIF(LAG(m.api_calls) OVER (PARTITION BY m.customer_key ORDER BY m.revenue_month), 0),
            1
        ) AS api_calls_mom_pct
    FROM gold.fact_monthly_mrr m
    INNER JOIN gold.dim_customer c
        ON m.customer_key = c.customer_key
    WHERE m.revenue_month < DATE '2026-12-01'
)
SELECT
    CASE WHEN churned_next_month THEN 'Churned Next Month' ELSE 'Retained Next Month' END AS outcome_group,
    COUNT(*) AS account_months,
    ROUND(AVG(mrr_usd), 2) AS avg_mrr_usd,
    ROUND(AVG(seat_utilization_rate) * 100, 1) AS avg_seat_utilization_pct,
    ROUND(AVG(feature_adoption_score), 1) AS avg_feature_adoption_score,
    ROUND(AVG(api_calls_mom_pct), 1) AS avg_api_calls_mom_change_pct,
    ROUND(AVG(tickets_opened), 2) AS avg_tickets_opened,
    ROUND(AVG(high_severity_tickets), 2) AS avg_high_sev_tickets,
    ROUND(AVG(avg_csat), 2) AS avg_csat_score
FROM customer_signals
GROUP BY outcome_group
ORDER BY outcome_group DESC;
