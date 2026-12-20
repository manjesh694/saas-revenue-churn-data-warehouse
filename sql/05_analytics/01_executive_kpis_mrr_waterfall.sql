-- =============================================================================
-- ANALYTICS 01: EXECUTIVE KPIs & MONTHLY MRR WATERFALL
-- Business Question: How is our ARR growing, and how much growth comes from
--                    New Logos vs. Expansion vs. Contraction vs. Churn?
--                    What are our monthly NRR (Net Revenue Retention) and GRR?
-- =============================================================================

WITH monthly_totals AS (
    SELECT
        revenue_month,
        COUNT(DISTINCT customer_key) AS active_customers,
        ROUND(SUM(mrr_usd), 2) AS ending_mrr_usd,
        ROUND(SUM(mrr_usd) * 12, 2) AS arr_usd,
        ROUND(SUM(new_mrr_usd), 2) AS new_mrr_usd,
        ROUND(SUM(expansion_mrr_usd), 2) AS expansion_mrr_usd,
        ROUND(SUM(contraction_mrr_usd), 2) AS contraction_mrr_usd,
        ROUND(SUM(CASE WHEN churned_next_month THEN mrr_usd ELSE 0 END), 2) AS churned_mrr_next_month_usd,
        COUNT(*) FILTER (WHERE churned_next_month) AS churned_logos_next_month,
        ROUND(AVG(mrr_usd), 2) AS arpu_usd
    FROM gold.fact_monthly_mrr
    GROUP BY revenue_month
),
waterfall AS (
    SELECT
        revenue_month,
        COALESCE(LAG(ending_mrr_usd) OVER (ORDER BY revenue_month), 0.0) AS beginning_mrr_usd,
        new_mrr_usd,
        expansion_mrr_usd,
        contraction_mrr_usd,
        COALESCE(LAG(churned_mrr_next_month_usd) OVER (ORDER BY revenue_month), 0.0) * -1 AS churned_mrr_usd,
        ending_mrr_usd,
        arr_usd,
        active_customers,
        COALESCE(LAG(churned_logos_next_month) OVER (ORDER BY revenue_month), 0) AS churned_logos,
        arpu_usd
    FROM monthly_totals
)
SELECT
    revenue_month,
    active_customers,
    beginning_mrr_usd,
    new_mrr_usd,
    expansion_mrr_usd,
    contraction_mrr_usd,
    churned_mrr_usd,
    ending_mrr_usd,
    arr_usd,
    arpu_usd,
    ROUND(
        CASE WHEN beginning_mrr_usd > 0
             THEN ((ending_mrr_usd - beginning_mrr_usd) / beginning_mrr_usd) * 100
        END, 2
    ) AS mom_mrr_growth_pct,
    ROUND(
        CASE WHEN beginning_mrr_usd > 0
             THEN ((beginning_mrr_usd + expansion_mrr_usd + contraction_mrr_usd + churned_mrr_usd) / beginning_mrr_usd) * 100
        END, 2
    ) AS nrr_pct,
    ROUND(
        CASE WHEN beginning_mrr_usd > 0
             THEN ((beginning_mrr_usd + contraction_mrr_usd + churned_mrr_usd) / beginning_mrr_usd) * 100
        END, 2
    ) AS grr_pct,
    ROUND(
        AVG(ending_mrr_usd) OVER (ORDER BY revenue_month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW),
        2
    ) AS mrr_3m_rolling_avg_usd
FROM waterfall
ORDER BY revenue_month;
