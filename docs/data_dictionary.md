# Gold Layer Data Dictionary

## Dimensions

### `gold.dim_date`
Calendar table from `2025-01-01` to `2026-12-31` (grain: 1 row per day).
- `date_key` (INT, PK): `YYYYMMDD` surrogate key
- `full_date` (DATE)
- `month_start` (DATE)
- `year`, `quarter`, `month_number` (INT)
- `year_month` (`YYYY-MM`), `month_label` (`Mon YYYY`)
- `is_month_start`, `is_weekend` (BOOLEAN)

### `gold.dim_plan`
Conformed subscription plan catalog (grain: 1 row per plan tier).
- `plan_key` (INT, PK)
- `plan_id` (VARCHAR, NK): `PLN-STR`, `PLN-GRW`, `PLN-BUS`, `PLN-ENT`
- `plan_name` (VARCHAR): Starter, Growth, Business, Enterprise
- `tier_rank` (INT): 1–4 ordering for upgrade/downgrade detection
- `list_mrr_usd` (DOUBLE)
- `seat_limit` (INT)

### `gold.dim_customer`
Current snapshot of B2B customer accounts joined with subscription state (grain: 1 row per `account_id`).
- `customer_key` (INT, PK)
- `account_id` (VARCHAR, NK)
- `company_name`, `contact_email`
- `segment`: `SMB`, `Mid-Market`, `Enterprise`
- `region`: `NA`, `EMEA`, `APAC`, `LATAM`
- `industry`, `acquisition_channel`
- `signup_date`, `cohort_month`
- `subscription_id`, `billing_cycle`, `initial_plan_id`, `current_plan_id`
- `subscription_status`: `active`, `churned`
- `churn_type`: `active`, `voluntary`, `involuntary`
- `churn_date`, `current_mrr_usd`, `discount_pct`

### `gold.dim_customer_plan_scd2`
Slowly Changing Dimension Type 2 tracking every customer's plan transitions (grain: 1 row per account × plan span).
- `scd_key` (INT, PK)
- `customer_key`, `account_id`, `plan_key`, `plan_id`, `plan_name`
- `effective_from`, `effective_to` (`9999-12-31` if open)
- `is_current` (BOOLEAN)
- `change_reason`: `upgrade`, `downgrade`, `active`, `churned`

## Facts

### `gold.fact_monthly_mrr` (Core Analytical Mart)
Grain: 1 row per `(customer_key, revenue_month)`.
- `customer_key`, `plan_key`, `revenue_month`, `cohort_month`, `months_since_signup`
- `mrr_usd`, `prev_mrr_usd`, `new_mrr_usd`, `expansion_mrr_usd`, `contraction_mrr_usd`
- `mrr_movement_type`: `new`, `expansion`, `contraction`, `retained`
- `churned_next_month` (BOOLEAN)
- `invoice_status`
- `active_users`, `provisioned_seats`, `seat_utilization_rate`, `api_calls`, `feature_adoption_score`
- `tickets_opened`, `high_severity_tickets`, `avg_resolution_hours`, `avg_csat`

### `gold.fact_invoices`
Grain: 1 row per `invoice_id`.

### `gold.fact_payments`
Grain: 1 row per `payment_id` (deduplicated webhook attempts). Includes `attempt_number`, `failure_reason`, and `is_recovered_retry`.

### `gold.fact_support_tickets`
Grain: 1 row per `ticket_id`.
