"""End-to-end orchestrator for the PulseFlow SaaS Revenue & Churn Data Warehouse.

Usage:
    python scripts/run_pipeline.py
    python scripts/run_pipeline.py --regenerate-data --fail-on-dq-error
"""

from __future__ import annotations

import argparse
import sys
import time
from pathlib import Path

import duckdb
import pandas as pd

ROOT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT_DIR / "scripts"))

from generate_raw_data import RAW_DIR, generate_dataset  # noqa: E402

DB_PATH = ROOT_DIR / "warehouse.duckdb"
SQL_DIR = ROOT_DIR / "sql"
OUTPUT_DIR = ROOT_DIR / "outputs"
ANALYTICS_OUT_DIR = OUTPUT_DIR / "analytics"


def run_sql_file(con: duckdb.DuckDBPyConnection, path: Path) -> None:
    sql_text = path.read_text(encoding="utf-8")
    con.execute(sql_text)


def main() -> int:
    parser = argparse.ArgumentParser(description="Run PulseFlow Medallion DWH pipeline")
    parser.add_argument(
        "--regenerate-data",
        action="store_true",
        help="Force regeneration of raw CSV files before loading Bronze.",
    )
    parser.add_argument(
        "--fail-on-dq-error",
        action="store_true",
        help="Exit non-zero if any CRITICAL data quality check fails.",
    )
    args = parser.parse_args()

    t0 = time.perf_counter()
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    ANALYTICS_OUT_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Ensure raw CSV files exist
    expected_raw = RAW_DIR / "crm_accounts.csv"
    if args.regenerate_data or not expected_raw.exists():
        print("\n=== STEP 1: Generating Raw Multi-Source SaaS Data ===")
        generate_dataset()
    else:
        print("\n=== STEP 1: Using Existing Raw Data (pass --regenerate-data to rebuild) ===")

    # 2. Rebuild DuckDB warehouse layers
    if DB_PATH.exists():
        DB_PATH.unlink()

    con = duckdb.connect(str(DB_PATH))
    try:
        # Execute relative paths cleanly from repo root
        import os

        os.chdir(ROOT_DIR)

        print("\n=== STEP 2: Building Medallion Layers (Bronze -> Silver -> Gold) ===")
        for label, sql_path in [
            ("Bronze", SQL_DIR / "01_bronze" / "load_bronze.sql"),
            ("Silver", SQL_DIR / "02_silver" / "build_silver.sql"),
            ("Gold", SQL_DIR / "03_gold" / "build_gold.sql"),
        ]:
            run_sql_file(con, sql_path)
            print(f"[OK] {label:<6} built from {sql_path.relative_to(ROOT_DIR)}")

        # Print table row counts across layers
        print("\n--- Layer Row Counts ---")
        tables = con.execute(
            """
            SELECT table_schema, table_name
            FROM information_schema.tables
            WHERE table_schema IN ('bronze', 'silver', 'gold')
            ORDER BY
                CASE table_schema WHEN 'bronze' THEN 1 WHEN 'silver' THEN 2 ELSE 3 END,
                table_name
            """
        ).fetchall()
        for schema, table in tables:
            cnt = con.execute(f"SELECT COUNT(*) FROM {schema}.{table}").fetchone()[0]
            print(f"  {schema}.{table:<32} {cnt:>8,} rows")

        # 3. Run automated Data Quality checks
        print("\n=== STEP 3: Running Automated Data Quality Checks ===")
        dq_sql = (SQL_DIR / "04_quality" / "data_quality_checks.sql").read_text(encoding="utf-8")
        dq_df = con.execute(dq_sql).df()
        dq_path = OUTPUT_DIR / "dq_report.csv"
        dq_df.to_csv(dq_path, index=False)

        critical_failures = dq_df[(dq_df["severity"] == "CRITICAL") & (dq_df["status"] != "PASS")]
        for _, row in dq_df.iterrows():
            print(
                f"  [{row['status']:<4}] ({row['severity']:<8}) {row['check_name']:<38} "
                f"count={row['failed_count']}"
            )
        print(f"[OK] Saved DQ scorecard -> {dq_path.relative_to(ROOT_DIR)}")

        # 4. Run Advanced SQL Analytics queries and export CSV snapshots
        print("\n=== STEP 4: Running Advanced SQL Analytics Queries ===")
        for sql_file in sorted((SQL_DIR / "05_analytics").glob("*.sql")):
            df = con.execute(sql_file.read_text(encoding="utf-8")).df()
            out_csv = ANALYTICS_OUT_DIR / f"{sql_file.stem}.csv"
            df.to_csv(out_csv, index=False)
            print(f"  [OK] {sql_file.stem:<42} {len(df):>6,} rows -> {out_csv.relative_to(ROOT_DIR)}")

        # 5. Headline executive snapshot
        mrr_df = pd.read_csv(ANALYTICS_OUT_DIR / "01_executive_kpis_mrr_waterfall.csv")
        latest = mrr_df.iloc[-1]
        prev = mrr_df.iloc[-2]
        q_df = con.execute(
            "SELECT rejection_reason, COUNT(*) AS rows FROM silver.quarantine_records GROUP BY 1 ORDER BY 2 DESC"
        ).df()

        print("\n=== EXECUTIVE SNAPSHOT (LATEST MONTH) ===")
        print(f"  Month            : {latest['revenue_month']}")
        print(f"  Active Customers : {int(latest['active_customers']):,}")
        print(f"  Ending MRR       : ${latest['ending_mrr_usd']:,.2f} (MoM: {latest['mom_mrr_growth_pct']:+.2f}%)")
        print(f"  Run-Rate ARR     : ${latest['arr_usd']:,.2f}")
        print(f"  ARPU             : ${latest['arpu_usd']:,.2f}")
        print(f"  NRR / GRR (prev) : {prev['nrr_pct']:.2f}% / {prev['grr_pct']:.2f}%")
        print(f"  Quarantined Rows : {int(q_df['rows'].sum())} ({dict(zip(q_df['rejection_reason'], q_df['rows']))})")

        elapsed = time.perf_counter() - t0
        print(f"\n[DONE] Pipeline finished in {elapsed:.2f}s -> {DB_PATH.name}")

        if args.fail_on_dq_error and len(critical_failures) > 0:
            print(f"[ERROR] {len(critical_failures)} CRITICAL data quality checks failed!", file=sys.stderr)
            return 1
        return 0
    finally:
        con.close()


if __name__ == "__main__":
    raise SystemExit(main())
