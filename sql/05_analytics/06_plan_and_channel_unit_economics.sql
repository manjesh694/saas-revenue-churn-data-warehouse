-- =============================================================================
-- ANALYTICS 06: ACQUISITION CHANNEL, SEGMENT & PLAN UNIT ECONOMICS
-- Business Question: Which channels and segments bring the highest LTV,
--                    lowest churn, and strongest upgrade rate?
-- =============================================================================

WITH customer_rollup AS (
    SELECT
        c.customer_key,
        c.acquisition_channel,
        c.segment,
        c.region,
        c.subscription_status,
        c.initial_plan_id,
        c.current_plan_id,
        ip.tier_rank AS initial_tier,
        cp.tier_rank AS current_tier,
        SUM(m.mrr_usd) AS realized_ltv_usd,
        AVG(m.mrr_usd) AS avg_mrr_usd,
        COUNT(m.revenue_month) AS tenure_months
    FROM gold.dim_customer c
    INNER JOIN gold.dim_plan ip ON c.initial_plan_id = ip.plan_id
    INNER JOIN gold.dim_plan cp ON c.current_plan_id = cp.plan_id
    INNER JOIN gold.fact_monthly_mrr m ON c.customer_key = m.customer_key
    GROUP BY
        c.customer_key, c.acquisition_channel, c.segment, c.region,
        c.subscription_status, c.initial_plan_id, c.current_plan_id,
        ip.tier_rank, cp.tier_rank
)
SELECT
    acquisition_channel,
    segment,
    COUNT(*) AS total_accounts,
    COUNT(*) FILTER (WHERE subscription_status = 'active') AS active_accounts,
    ROUND(100.0 * COUNT(*) FILTER (WHERE subscription_status = 'churned') / NULLIF(COUNT(*), 0), 1) AS logo_churn_rate_pct,
    ROUND(100.0 * COUNT(*) FILTER (WHERE current_tier > initial_tier) / NULLIF(COUNT(*), 0), 1) AS upgrade_rate_pct,
    ROUND(AVG(tenure_months), 1) AS avg_tenure_months,
    ROUND(AVG(avg_mrr_usd), 2) AS avg_arpu_usd,
    ROUND(AVG(realized_ltv_usd), 2) AS avg_realized_ltv_usd,
    ROUND(SUM(realized_ltv_usd), 2) AS total_revenue_usd
FROM customer_rollup
GROUP BY acquisition_channel, segment
ORDER BY total_revenue_usd DESC;
