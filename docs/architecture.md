# Architecture & Engineering Design Notes

## 1. Medallion Architecture Rationale

| Layer | Schema | Responsibility | Key Patterns |
| :--- | :--- | :--- | :--- |
| **Bronze** | `bronze.*` | Raw landing zone (immutable copy of upstream extracts) | All fields loaded as `VARCHAR` + `_ingested_at` and `_source_file` audit metadata |
| **Silver** | `silver.*` | Cleansed, deduplicated, conformed entities | `QUALIFY ROW_NUMBER()` CDC dedup, multi-format `TRY_STRPTIME()` parsing, region/channel standardization, **`silver.quarantine_records`** audit table |
| **Gold** | `gold.*` | Kimball Star Schema + business marts | Surrogate integer keys, `dim_customer_plan_scd2` (SCD Type 2), `fact_monthly_mrr` (account × month SaaS grain) |

## 2. Why Quarantine Instead of Silent `DELETE`?
In production warehouses, silently dropping malformed records hides upstream bugs and causes finance reconciliation gaps. Here:
- QA sandbox accounts (`qa_sandbox`)
- Unparseable signup/invoice dates
- Non-positive invoice amounts (`<= 0`)
- Orphan foreign keys (`account_id` missing from CRM)

are **routed to `silver.quarantine_records`** with a structured `rejection_reason` and raw payload, keeping the Gold layer clean while preserving 100% auditability.

## 3. SCD Type 2 Plan Tracking
`gold.dim_customer_plan_scd2` tracks every customer upgrade/downgrade with `effective_from`, `effective_to` (sentinel `9999-12-31` for active records), `is_current`, and `change_reason` — enabling point-in-time historical reporting.

## 4. Analytical Grain & SaaS Definitions
- **MRR Movement:** Computed with SQL `LAG()` / `LEAD()` window functions over `account_id × revenue_month`.
- **NRR (Net Revenue Retention):**
  $$\text{NRR} = \frac{\text{Beginning MRR} + \text{Expansion} + \text{Contraction} + \text{Churned MRR}}{\text{Beginning MRR}}$$
- **GRR (Gross Revenue Retention):** Same as NRR, excluding Expansion MRR (capped at 100%).
- **Portability:** Pure ANSI/DuckDB SQL — easily portable to Snowflake, BigQuery, Databricks SQL, or PostgreSQL.
