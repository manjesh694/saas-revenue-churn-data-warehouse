"""Interactive Executive Dashboard for PulseFlow SaaS Revenue & Churn DWH.

Run with:
    streamlit run dashboard/app.py
"""

from __future__ import annotations

from pathlib import Path

import duckdb
import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import streamlit as st

ROOT_DIR = Path(__file__).resolve().parent.parent
DB_PATH = ROOT_DIR / "warehouse.duckdb"
SQL_DIR = ROOT_DIR / "sql"

st.set_page_config(
    page_title="PulseFlow SaaS Revenue & Churn DWH",
    page_icon="📊",
    layout="wide",
    initial_sidebar_state="expanded",
)


@st.cache_resource
def get_connection() -> duckdb.DuckDBPyConnection:
    if not DB_PATH.exists():
        st.error(
            "Warehouse database not found. Run `python scripts/run_pipeline.py` first."
        )
        st.stop()
    return duckdb.connect(str(DB_PATH), read_only=True)


def run_sql_file(rel_path: str) -> pd.DataFrame:
    con = get_connection()
    sql = (SQL_DIR / rel_path).read_text(encoding="utf-8")
    return con.execute(sql).df()


def query_df(sql: str) -> pd.DataFrame:
    con = get_connection()
    return con.execute(sql).df()


# ---------------------------------------------------------------------------
# Sidebar Controls
# ---------------------------------------------------------------------------
st.sidebar.title("PulseFlow Cloud DWH")
st.sidebar.caption("B2B SaaS Medallion Warehouse (Bronze → Silver → Gold)")

segments = ["All"] + sorted(
    query_df("SELECT DISTINCT segment FROM gold.dim_customer")["segment"].tolist()
)
regions = ["All"] + sorted(
    query_df("SELECT DISTINCT region FROM gold.dim_customer")["region"].tolist()
)

selected_segment = st.sidebar.selectbox("Customer Segment", segments, index=0)
selected_region = st.sidebar.selectbox("Region", regions, index=0)

where_clauses = []
if selected_segment != "All":
    where_clauses.append(f"c.segment = '{selected_segment}'")
if selected_region != "All":
    where_clauses.append(f"c.region = '{selected_region}'")
filter_sql = ("WHERE " + " AND ".join(where_clauses)) if where_clauses else ""

st.sidebar.markdown("---")
st.sidebar.markdown(
    """
**Architecture**
- **Engine:** DuckDB (ANSI SQL)
- **Pattern:** Medallion + Kimball Star Schema
- **History:** SCD Type 2 Plan Tracking
- **Observability:** Silver Quarantine + Automated DQ
"""
)

# ---------------------------------------------------------------------------
# Header
# ---------------------------------------------------------------------------
st.title("SaaS Revenue, Retention & Churn Analytics")
st.caption(
    "Executive analytics powered directly by the **Gold Star Schema** (`warehouse.duckdb`). "
    "Use sidebar filters to slice live metrics across segments and regions."
)

# Filtered monthly KPIs directly from Gold layer
mrr_df = query_df(
    f"""
    WITH monthly AS (
        SELECT
            m.revenue_month,
            COUNT(DISTINCT m.customer_key) AS active_customers,
            ROUND(SUM(m.mrr_usd), 2) AS ending_mrr_usd,
            ROUND(SUM(m.mrr_usd) * 12, 2) AS arr_usd,
            ROUND(SUM(m.new_mrr_usd), 2) AS new_mrr_usd,
            ROUND(SUM(m.expansion_mrr_usd), 2) AS expansion_mrr_usd,
            ROUND(SUM(m.contraction_mrr_usd), 2) AS contraction_mrr_usd,
            ROUND(SUM(CASE WHEN m.churned_next_month THEN m.mrr_usd ELSE 0 END), 2) AS churn_next,
            ROUND(AVG(m.mrr_usd), 2) AS arpu_usd
        FROM gold.fact_monthly_mrr m
        INNER JOIN gold.dim_customer c ON m.customer_key = c.customer_key
        {filter_sql}
        GROUP BY m.revenue_month
    )
    SELECT
        revenue_month,
        active_customers,
        COALESCE(LAG(ending_mrr_usd) OVER (ORDER BY revenue_month), 0.0) AS beginning_mrr_usd,
        new_mrr_usd,
        expansion_mrr_usd,
        contraction_mrr_usd,
        COALESCE(LAG(churn_next) OVER (ORDER BY revenue_month), 0.0) * -1 AS churned_mrr_usd,
        ending_mrr_usd,
        arr_usd,
        arpu_usd
    FROM monthly
    ORDER BY revenue_month
    """
)

latest = mrr_df.iloc[-1]
prev = mrr_df.iloc[-2] if len(mrr_df) > 1 else latest
mom_growth = (
    ((latest["ending_mrr_usd"] - prev["ending_mrr_usd"]) / prev["ending_mrr_usd"]) * 100
    if prev["ending_mrr_usd"] > 0
    else 0.0
)
nrr_latest = (
    (
        (
            latest["beginning_mrr_usd"]
            + latest["expansion_mrr_usd"]
            + latest["contraction_mrr_usd"]
            + latest["churned_mrr_usd"]
        )
        / latest["beginning_mrr_usd"]
    )
    * 100
    if latest["beginning_mrr_usd"] > 0
    else 100.0
)

k1, k2, k3, k4, k5 = st.columns(5)
k1.metric("ARR Run-Rate", f"${latest['arr_usd']:,.0f}", f"{mom_growth:+.1f}% MoM")
k2.metric("Ending MRR", f"${latest['ending_mrr_usd']:,.0f}")
k3.metric("Active Customers", f"{int(latest['active_customers']):,}")
k4.metric("ARPU", f"${latest['arpu_usd']:,.2f}")
k5.metric("Net Revenue Retention", f"{nrr_latest:.1f}%")

st.markdown("---")

# ---------------------------------------------------------------------------
# Tabs
# ---------------------------------------------------------------------------
tab1, tab2, tab3, tab4, tab5 = st.tabs(
    [
        "MRR & Growth Waterfall",
        "Cohort Retention",
        "Churn Signals & Health",
        "Payment Recovery",
        "Data Quality & Lineage",
    ]
)

with tab1:
    c1, c2 = st.columns([3, 2])
    with c1:
        fig_mrr = px.area(
            mrr_df,
            x="revenue_month",
            y="ending_mrr_usd",
            title="Monthly Recurring Revenue (MRR) Trend",
            labels={"revenue_month": "Month", "ending_mrr_usd": "MRR (USD)"},
            color_discrete_sequence=["#2563EB"],
        )
        fig_mrr.update_layout(height=360, hovermode="x unified")
        st.plotly_chart(fig_mrr, width="stretch")

    with c2:
        mov_df = mrr_df.melt(
            id_vars=["revenue_month"],
            value_vars=["new_mrr_usd", "expansion_mrr_usd", "contraction_mrr_usd", "churned_mrr_usd"],
            var_name="Movement",
            value_name="USD",
        )
        mov_labels = {
            "new_mrr_usd": "New MRR",
            "expansion_mrr_usd": "Expansion",
            "contraction_mrr_usd": "Contraction",
            "churned_mrr_usd": "Churned MRR",
        }
        mov_df["Movement"] = mov_df["Movement"].map(mov_labels)
        fig_mov = px.bar(
            mov_df,
            x="revenue_month",
            y="USD",
            color="Movement",
            title="MRR Movement Breakdown",
            barmode="relative",
            color_discrete_map={
                "New MRR": "#10B981",
                "Expansion": "#3B82F6",
                "Contraction": "#F59E0B",
                "Churned MRR": "#EF4444",
            },
        )
        fig_mov.update_layout(height=360, hovermode="x unified", legend_title_text="")
        st.plotly_chart(fig_mov, width="stretch")

    st.subheader("Unit Economics by Acquisition Channel & Segment")
    ue_df = run_sql_file("05_analytics/06_plan_and_channel_unit_economics.sql")
    if selected_segment != "All":
        ue_df = ue_df[ue_df["segment"] == selected_segment]
    fig_ue = px.bar(
        ue_df.groupby("acquisition_channel", as_index=False)[
            ["total_revenue_usd", "avg_realized_ltv_usd"]
        ].agg({"total_revenue_usd": "sum", "avg_realized_ltv_usd": "mean"}),
        x="acquisition_channel",
        y="total_revenue_usd",
        color="avg_realized_ltv_usd",
        title="Total Realized Revenue by Acquisition Channel (colored by Avg LTV)",
        color_continuous_scale="Blues",
        labels={"acquisition_channel": "Channel", "total_revenue_usd": "Total Revenue ($)", "avg_realized_ltv_usd": "Avg LTV ($)"},
    )
    st.plotly_chart(fig_ue, width="stretch")

with tab2:
    st.subheader("Monthly Cohort Retention Matrix")
    metric_mode = st.radio(
        "Retention Metric",
        ["Logo Retention (%)", "Net Revenue Retention (%)"],
        horizontal=True,
    )
    cohort_df = run_sql_file("05_analytics/02_cohort_retention.sql")
    value_col = "logo_retention_pct" if "Logo" in metric_mode else "net_revenue_retention_pct"
    pivot = cohort_df.pivot(
        index="cohort_label", columns="months_since_signup", values=value_col
    ).sort_index(ascending=False)

    fig_heat = go.Figure(
        data=go.Heatmap(
            z=pivot.values,
            x=[f"M{c}" for c in pivot.columns],
            y=pivot.index,
            colorscale="YlGnBu",
            text=pivot.round(1).astype(str).replace("nan", ""),
            texttemplate="%{text}",
            colorbar=dict(title="%"),
        )
    )
    fig_heat.update_layout(
        title=f"{metric_mode} by Signup Cohort",
        xaxis_title="Months Since Signup",
        yaxis_title="Signup Cohort",
        height=540,
    )
    st.plotly_chart(fig_heat, width="stretch")

with tab3:
    st.subheader("Leading Indicators of Churn (Month Prior to Cancellation)")
    sig_df = run_sql_file("05_analytics/03_churn_risk_and_usage_signals.sql")
    st.dataframe(sig_df, width="stretch", hide_index=True)

    st.subheader("Active Account Health & At-Risk Watchlist")
    ltv_df = run_sql_file("05_analytics/05_customer_ltv_and_rfm.sql")
    if selected_segment != "All":
        ltv_df = ltv_df[ltv_df["segment"] == selected_segment]
    if selected_region != "All":
        ltv_df = ltv_df[ltv_df["region"] == selected_region]

    active_df = ltv_df[ltv_df["subscription_status"] == "active"]
    tier_counts = active_df["health_tier"].value_counts().reset_index()
    tier_counts.columns = ["health_tier", "accounts"]

    col_a, col_b = st.columns([1, 2])
    with col_a:
        fig_pie = px.pie(
            tier_counts,
            names="health_tier",
            values="accounts",
            title="Active Accounts by Health Tier",
            color="health_tier",
            color_discrete_map={
                "Healthy": "#10B981",
                "Watchlist": "#F59E0B",
                "High Risk": "#EF4444",
            },
            hole=0.45,
        )
        st.plotly_chart(fig_pie, width="stretch")

    with col_b:
        st.markdown("**Top At-Risk Active Accounts (Immediate CS Outreach)**")
        at_risk = (
            active_df[active_df["health_tier"].isin(["High Risk", "Watchlist"])]
            .sort_values(["health_score", "latest_mrr_usd"], ascending=[True, False])
            .head(20)
        )
        st.dataframe(
            at_risk[
                [
                    "account_id",
                    "company_name",
                    "segment",
                    "current_plan",
                    "latest_mrr_usd",
                    "seat_utilization_pct",
                    "high_severity_tickets",
                    "health_score",
                    "health_tier",
                ]
            ],
            width="stretch",
            hide_index=True,
        )

with tab4:
    st.subheader("Failed Payment Recovery (Dunning Performance)")
    pay_df = run_sql_file("05_analytics/04_payment_failure_recovery.sql")
    fig_pay = px.bar(
        pay_df.melt(
            id_vars=["failure_reason"],
            value_vars=["recovered_usd", "lost_revenue_usd"],
            var_name="Outcome",
            value_name="USD",
        ),
        x="failure_reason",
        y="USD",
        color="Outcome",
        barmode="group",
        title="Recovered vs. Lost Revenue by Payment Failure Reason",
        color_discrete_map={"recovered_usd": "#10B981", "lost_revenue_usd": "#EF4444"},
    )
    st.plotly_chart(fig_pay, width="stretch")
    st.dataframe(pay_df, width="stretch", hide_index=True)

with tab5:
    st.subheader("Automated Data Quality Scorecard")
    dq_df = run_sql_file("04_quality/data_quality_checks.sql")
    st.dataframe(dq_df, width="stretch", hide_index=True)

    st.subheader("Silver Layer Quarantine Audit (Rejected Corrupt / QA / Orphan Rows)")
    q_df = query_df("SELECT * FROM silver.quarantine_records ORDER BY source_table, record_id")
    st.dataframe(q_df, width="stretch", hide_index=True)
