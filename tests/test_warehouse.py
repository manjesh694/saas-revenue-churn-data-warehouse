"""End-to-end automated tests for the PulseFlow SaaS Medallion Data Warehouse."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import duckdb
import pandas as pd
from streamlit.testing.v1 import AppTest

ROOT_DIR = Path(__file__).resolve().parent.parent


def _ensure_warehouse() -> Path:
    db_path = ROOT_DIR / "warehouse.duckdb"
    if not db_path.exists():
        res = subprocess.run(
            [sys.executable, "scripts/run_pipeline.py", "--fail-on-dq-error"],
            cwd=ROOT_DIR,
            capture_output=True,
            text=True,
            check=False,
        )
        assert res.returncode == 0, res.stderr or res.stdout
    return db_path


def test_medallion_layers_and_gold_counts() -> None:
    db_path = _ensure_warehouse()
    with duckdb.connect(str(db_path), read_only=True) as con:
        cust_cnt = con.execute("SELECT COUNT(*) FROM gold.dim_customer").fetchone()[0]
        scd2_cnt = con.execute("SELECT COUNT(*) FROM gold.dim_customer_plan_scd2").fetchone()[0]
        mrr_cnt = con.execute("SELECT COUNT(*) FROM gold.fact_monthly_mrr").fetchone()[0]
        quarantine_cnt = con.execute("SELECT COUNT(*) FROM silver.quarantine_records").fetchone()[0]

    assert cust_cnt == 1200
    assert scd2_cnt == 1608
    assert mrr_cnt == 9210
    assert quarantine_cnt == 5


def test_all_critical_dq_checks_pass() -> None:
    _ensure_warehouse()
    dq_df = pd.read_csv(ROOT_DIR / "outputs" / "dq_report.csv")
    critical = dq_df[dq_df["severity"] == "CRITICAL"]
    assert len(critical) == 11
    assert (critical["status"] == "PASS").all()
    assert (critical["failed_count"] == 0).all()


def test_analytics_marts_generated() -> None:
    _ensure_warehouse()
    analytics_dir = ROOT_DIR / "outputs" / "analytics"
    expected_files = [
        "01_executive_kpis_mrr_waterfall.csv",
        "02_cohort_retention.csv",
        "03_churn_risk_and_usage_signals.csv",
        "04_payment_failure_recovery.csv",
        "05_customer_ltv_and_rfm.csv",
        "06_plan_and_channel_unit_economics.csv",
    ]
    for fname in expected_files:
        fpath = analytics_dir / fname
        assert fpath.exists(), f"Missing analytics output: {fname}"
        assert len(pd.read_csv(fpath)) > 0


def test_streamlit_dashboard_renders_cleanly() -> None:
    _ensure_warehouse()
    at = AppTest.from_file(str(ROOT_DIR / "dashboard" / "app.py"), default_timeout=20)
    at.run()
    assert not at.exception
    assert len(at.metric) > 0
