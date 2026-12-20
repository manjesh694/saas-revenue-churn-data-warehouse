# PulseFlow SaaS Revenue & Churn Data Warehouse

[![Data Warehouse Pipeline CI](https://github.com/manjesh694/saas-revenue-churn-data-warehouse/actions/workflows/ci.yml/badge.svg)](https://github.com/manjesh694/saas-revenue-churn-data-warehouse/actions/workflows/ci.yml)

An end-to-end **B2B SaaS Data Warehouse, Automated Data Quality Suite, Advanced SQL Analytics Engine, and Interactive Executive Dashboard** built on the **Medallion Architecture (Bronze → Silver → Gold)** using **DuckDB (ANSI SQL)**, **Python**, **Streamlit**, **Plotly**, and **GitHub Actions CI**.

Instead of splitting into disconnected beginner exercises, this repository combines **Data Warehousing**, **Data Cleaning/EDA**, and **Advanced Business Analytics** into one production-style, single-command reproducible project.

---

## Architecture Overview

```mermaid
flowchart LR
    subgraph Sources["Upstream Sources (Messy Raw CSVs)"]
        CRM["CRM (Accounts & Plan History)"]
        BILL["Billing (Subs, Invoices, Payments)"]
        PROD["Product & Support (Usage, Tickets)"]
    end

    subgraph DWH["DuckDB Medallion Data Warehouse"]
        B["Bronze Layer\n(Immutable Raw + Audit Meta)"]
        S["Silver Layer\n(Dedup, Cast, Standardize)"]
        Q["silver.quarantine_records\n(Bad / Orphan / QA Rows)"]
        G["Gold Layer\n(Kimball Star Schema + SCD2)"]
    end

    subgraph Trust["Observability & CI"]
        DQ["12 Automated DQ Checks\n(PK, FK, Domain, Recon)"]
        CI["GitHub Actions CI\n(Fail on CRITICAL error)"]
    end

    subgraph Consume["Consumption"]
        SQL["6 Advanced SQL Marts\n(MRR, Cohorts, LTV, Dunning)"]
        DASH["Streamlit + Plotly\nExecutive Dashboard"]
    end

    CRM & BILL & PROD --> B --> S
    S -->|Rejected rows| Q
    S --> G --> DQ --> CI
    G --> SQL --> DASH
```

---

## Gold Layer Star Schema (ERD)

```mermaid
erDiagram
    DIM_CUSTOMER ||--o{ FACT_MONTHLY_MRR : "generates"
    DIM_PLAN ||--o{ FACT_MONTHLY_MRR : "assigned"
    DIM_CUSTOMER ||--o{ DIM_CUSTOMER_PLAN_SCD2 : "tracks history"
    DIM_PLAN ||--o{ DIM_CUSTOMER_PLAN_SCD2 : "plan tier"
    DIM_CUSTOMER ||--o{ FACT_INVOICES : "billed"
    DIM_CUSTOMER ||--o{ FACT_PAYMENTS : "pays"
    FACT_INVOICES ||--o{ FACT_PAYMENTS : "settled by"
    DIM_CUSTOMER ||--o{ FACT_SUPPORT_TICKETS : "opens"
    DIM_DATE ||--o{ FACT_INVOICES : "invoice date"
```

---

## Key Engineering Features

- **Realistic Messy Raw Data (`scripts/generate_raw_data.py`):** 24 months (Jan 2025 – Dec 2026) of deterministic multi-source B2B SaaS data across 1,200 accounts with **intentional real-world defects**:
  - Stale duplicate CRM records (`28` duplicates removed via `QUALIFY ROW_NUMBER()`)
  - Duplicate payment webhook retries (`35` duplicates removed)
  - Mixed date formats (`YYYY-MM-DD`, `MM/DD/YYYY`, `DD-MM-YYYY`)
  - Inconsistent casing/whitespace (`" North America "`, `"emea"`, `"  Organic Search  "`)
  - Corrupt / QA / orphan records cleanly routed to **`silver.quarantine_records`** (`5` rejected rows instead of silently dropped)
- **Kimball Star Schema + SCD Type 2 (`sql/03_gold/build_gold.sql`):** Surrogate keys, `dim_date`, `dim_plan`, `dim_customer`, `dim_customer_plan_scd2` (tracks upgrade/downgrade history), and `fact_monthly_mrr` (`account × month`).
- **Automated Data Quality Gate (`sql/04_quality/data_quality_checks.sql`):** 12 checks covering PK uniqueness, FK referential integrity, domain bounds, SCD2 date validity, Silver-to-Gold revenue reconciliation (`<$0.01` delta), and quarantine observability. **11/11 CRITICAL checks passing.**
- **CI/CD Ready (`.github/workflows/ci.yml`):** Rebuilds data and warehouse from scratch on every push and fails the workflow on any critical data quality regression.

---

## Executive Snapshot & Verified Business Insights

*(Numbers generated directly from `python scripts/run_pipeline.py --regenerate-data --fail-on-dq-error` — Dec 2026 snapshot)*

| Metric | Latest Value |
| :--- | ---: |
| **Active Customers** | **709** |
| **Ending MRR** | **\$359,879.60** (+5.87% MoM) |
| **Run-Rate ARR** | **\$4,318,555.20** |
| **ARPU** | **\$507.59** |
| **NRR / GRR (Nov 2026)** | **99.15% / 96.20%** |
| **DQ Gate Status** | **11/11 CRITICAL PASS** (5 corrupt rows quarantined) |

### 1. Leading Indicators Predict Churn 1 Month Early
Comparing accounts that **churn next month** (`n=491` account-months) vs. **retained** (`n=8,010`):
- **Seat utilization** drops from **72.1% → 40.0%**
- **API calls MoM change** swings from **+15.1% → -11.8%**
- **Feature adoption score** falls from **66.6 → 49.3**
- **High-severity support tickets** spike **2.85×** (**0.20 → 0.57** / month)
- **CSAT** drops from **3.92 → 2.53**

> **Recommendation:** Trigger automated Customer Success outreach when an account drops below 50% seat utilization *or* logs ≥1 high-severity ticket with CSAT ≤ 3.

### 2. Failed Payments & Dunning Recovery Opportunity
Across **646 failed initial invoices** (\$198,358.40 at risk), automated retries recovered **\$117,206.20 (59.1%)** — leaving **\$81,152.20** in lost involuntary churn revenue.

| Failure Reason | Failed Invoices | Recovery Rate | Lost Revenue |
| :--- | ---: | ---: | ---: |
| `insufficient_funds` | 233 | 54.5% | \$36,557.95 |
| `card_expired` | 179 | 69.8% | \$19,239.50 |
| `bank_declined` | 150 | 58.7% | \$15,587.15 |
| `network_timeout` | 84 | 56.0% | \$9,767.60 |

> **Recommendation:** Adding pre-expiration card reminders and smarter payday retry windows for `insufficient_funds` targets **\$55.8k** of preventable loss.

### 3. Acquisition Channel Unit Economics
- **Highest LTV:** `Partner Referral` × `Enterprise` — **\$15,559.19 avg realized LTV** and **8.3%** logo churn.
- **Lowest Churn:** `Product-Led Viral` × `Enterprise` — **3.8%** logo churn.
- **Inefficient Spend:** `Paid Search` × `SMB` — **65.2%** logo churn and only **\$859.35 avg LTV** (less than 1/18th of Enterprise Partner Referral).

---

## Quickstart (3 Commands)

```bash
# 1. Install dependencies
pip install -r requirements.txt

# 2. Generate data, build Bronze -> Silver -> Gold DWH, run DQ & export SQL analytics
python scripts/run_pipeline.py --regenerate-data --fail-on-dq-error

# 3. Launch the interactive executive dashboard
streamlit run dashboard/app.py
```

---

## Repository Structure

```text
├── .github/workflows/ci.yml                 # Automated pipeline + DQ CI workflow
├── data/raw/                                # 7 raw messy source CSV extracts
├── sql/
│   ├── 01_bronze/load_bronze.sql            # Raw ingestion + audit columns
│   ├── 02_silver/build_silver.sql           # Dedup, cleansing & quarantine table
│   ├── 03_gold/build_gold.sql               # Star schema + SCD Type 2 + fact_monthly_mrr
│   ├── 04_quality/data_quality_checks.sql   # 12 automated DQ & reconciliation checks
│   └── 05_analytics/                        # 6 executive SQL analytics queries
├── scripts/
│   ├── generate_raw_data.py                 # Deterministic B2B SaaS dataset generator
│   └── run_pipeline.py                      # One-command ETL + DQ + analytics runner
├── dashboard/app.py                         # 5-tab Streamlit + Plotly BI dashboard
├── tests/test_warehouse.py                  # Automated Pytest warehouse, DQ & UI checks
├── docs/
│   ├── architecture.md                      # Medallion, quarantine & KPI design notes
│   └── data_dictionary.md                   # Complete Gold star schema documentation
└── outputs/
    ├── dq_report.csv                        # Latest DQ check scorecard
    └── analytics/                           # CSV exports from all 6 SQL queries
```

---

## Sample SQL Analytics Covered
- `01_executive_kpis_mrr_waterfall.sql` — Beginning/New/Expansion/Contraction/Churned/Ending MRR, ARR, NRR, GRR, 3-month rolling average (`LAG`, `LEAD`, rolling windows)
- `02_cohort_retention.sql` — Monthly Logo & Net Revenue Retention cohort matrix (M0–M12)
- `03_churn_risk_and_usage_signals.sql` — Pre-churn product usage & support friction signal analysis
- `04_payment_failure_recovery.sql` — Dunning recovery rate and lost revenue by failure reason
- `05_customer_ltv_and_rfm.sql` — Realized LTV & 0–100 composite Customer Health scoring + At-Risk Watchlist
- `06_plan_and_channel_unit_economics.sql` — Channel × Segment churn, upgrade rate, ARPU & LTV

---

## Resume-Ready Summary

> *Built an end-to-end B2B SaaS Revenue & Churn Data Warehouse using DuckDB (SQL), Python, Streamlit, and GitHub Actions CI. Engineered a Medallion architecture (Bronze → Silver → Gold) with CDC deduplication, mixed-date standardization, quarantine observability, and an SCD Type 2 Kimball star schema. Implemented 12 automated data quality/reconciliation checks (11/11 CRITICAL passing) and 6 advanced SQL analytics marts (MRR waterfall, NRR/GRR, cohort retention, dunning recovery, churn signals, LTV) surfaced in an interactive 5-tab executive dashboard.*
