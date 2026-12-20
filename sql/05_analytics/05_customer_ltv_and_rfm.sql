-- =============================================================================
-- ANALYTICS 05: CUSTOMER LTV & HEALTH / RISK SEGMENTATION
-- Business Question: Who are our highest-value customers, and which ACTIVE
--                    accounts need immediate Customer Success outreach today?
-- =============================================================================

WITH customer_lifetime AS (
    SELECT
        c.customer_key,
        c.account_id,
        c.company_name,
        c.segment,
        c.region,
        c.acquisition_channel,
        p.plan_name AS current_plan,
        c.subscription_status,
        c.churn_type,
        COUNT(m.revenue_month) AS active_months,
        ROUND(SUM(m.mrr_usd), 2) AS lifetime_billed_usd,
        ROUND(AVG(m.mrr_usd), 2) AS avg_monthly_mrr_usd,
        MAX(m.revenue_month) AS last_active_month
    FROM gold.dim_customer c
    INNER JOIN gold.dim_plan p
        ON c.current_plan_id = p.plan_id
    INNER JOIN gold.fact_monthly_mrr m
        ON c.customer_key = m.customer_key
    GROUP BY
        c.customer_key, c.account_id, c.company_name, c.segment, c.region,
        c.acquisition_channel, p.plan_name, c.subscription_status, c.churn_type
),
latest_health AS (
    SELECT
        customer_key,
        mrr_usd AS latest_mrr_usd,
        seat_utilization_rate,
        feature_adoption_score,
        tickets_opened,
        high_severity_tickets,
        avg_csat
    FROM gold.fact_monthly_mrr
    QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_key ORDER BY revenue_month DESC) = 1
),
scored AS (
    SELECT
        cl.*,
        lh.latest_mrr_usd,
        lh.seat_utilization_rate,
        lh.feature_adoption_score,
        lh.high_severity_tickets,
        lh.avg_csat,
        -- Composite 0-100 Customer Health Score
        ROUND(
            (lh.seat_utilization_rate * 40.0)
            + (lh.feature_adoption_score * 0.40)
            + (COALESCE(lh.avg_csat, 3.8) / 5.0 * 20.0)
            - (lh.high_severity_tickets * 8.0),
            1
        ) AS health_score
    FROM customer_lifetime cl
    INNER JOIN latest_health lh
        ON cl.customer_key = lh.customer_key
)
SELECT
    account_id,
    company_name,
    segment,
    region,
    acquisition_channel,
    current_plan,
    subscription_status,
    churn_type,
    active_months,
    latest_mrr_usd,
    lifetime_billed_usd,
    ROUND(seat_utilization_rate * 100, 1) AS seat_utilization_pct,
    feature_adoption_score,
    high_severity_tickets,
    COALESCE(avg_csat, 0.0) AS avg_csat,
    GREATEST(0.0, LEAST(100.0, health_score)) AS health_score,
    CASE
        WHEN subscription_status = 'churned' THEN 'Churned'
        WHEN health_score < 45 THEN 'High Risk'
        WHEN health_score < 65 THEN 'Watchlist'
        ELSE 'Healthy'
    END AS health_tier
FROM scored
ORDER BY
    CASE WHEN subscription_status = 'active' THEN 0 ELSE 1 END,
    health_score ASC,
    latest_mrr_usd DESC;
