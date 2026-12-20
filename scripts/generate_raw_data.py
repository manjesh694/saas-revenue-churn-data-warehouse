"""Generate realistic, intentionally messy B2B SaaS source data for PulseFlow Cloud.

Produces 7 raw CSV extracts under data/raw/ simulating 3 upstream systems:
  1. CRM (accounts, plan history)
  2. Billing (subscriptions, invoices, payments)
  3. Product & Support (monthly usage telemetry, support tickets)

Intentional raw data defects are injected so the Silver layer demonstrates
real-world deduplication, standardization, type parsing, and quarantine logic.
"""

from __future__ import annotations

import os
from datetime import date, datetime, timedelta
from pathlib import Path

import numpy as np
import pandas as pd

SEED = 42
START_MONTH = date(2025, 1, 1)
NUM_MONTHS = 24
NUM_ACCOUNTS = 1200

ROOT_DIR = Path(__file__).resolve().parent.parent
RAW_DIR = ROOT_DIR / "data" / "raw"

PLANS = {
    "PLN-STR": {"name": "Starter", "tier": 1, "mrr": 49.0, "seat_limit": 5},
    "PLN-GRW": {"name": "Growth", "tier": 2, "mrr": 199.0, "seat_limit": 20},
    "PLN-BUS": {"name": "Business", "tier": 3, "mrr": 599.0, "seat_limit": 75},
    "PLN-ENT": {"name": "Enterprise", "tier": 4, "mrr": 1499.0, "seat_limit": 300},
}

PLAN_IDS = list(PLANS.keys())

COMPANY_PREFIXES = [
    "Apex", "Bright", "Cloud", "Data", "Edge", "Flow", "Grid", "Helix",
    "Ion", "Jet", "Kinetix", "Lumina", "Metric", "Nova", "Orbit", "Pulse",
    "Quantum", "Relay", "Scale", "Tempo", "Unity", "Vector", "Wave", "Zenith",
]
COMPANY_SUFFIXES = [
    "Labs", "Systems", "Tech", "Analytics", "Cloud", "Digital", "Works",
    "Software", "Networks", "AI", "Solutions", "Group", "Corp", "HQ",
]

SEGMENTS = ["SMB", "Mid-Market", "Enterprise"]
SEGMENT_PROBS = [0.58, 0.30, 0.12]

REGIONS = ["NA", "EMEA", "APAC", "LATAM"]
REGION_PROBS = [0.46, 0.28, 0.18, 0.08]

INDUSTRIES = ["FinTech", "E-Commerce", "HealthTech", "Logistics", "DevTools", "EdTech", "Media"]
INDUSTRY_PROBS = [0.18, 0.20, 0.12, 0.11, 0.19, 0.10, 0.10]

CHANNELS = ["Organic Search", "Paid Search", "Product-Led Viral", "Partner Referral", "Outbound Sales"]
CHANNEL_PROBS = [0.27, 0.22, 0.20, 0.15, 0.16]

FAILURE_REASONS = ["insufficient_funds", "card_expired", "bank_declined", "network_timeout"]
FAILURE_PROBS = [0.36, 0.28, 0.24, 0.12]

TICKET_CATEGORIES = ["Billing", "Integration", "Performance", "Bug", "Onboarding", "Feature Request"]


def add_months(d: date, months: int) -> date:
    y = d.year + (d.month - 1 + months) // 12
    m = (d.month - 1 + months) % 12 + 1
    return date(y, m, 1)


def end_of_month(d: date) -> date:
    return add_months(d, 1) - timedelta(days=1)


def format_messy_date(d: date, rng: np.random.Generator) -> str:
    """Inject realistic mixed date formats into raw source extracts."""
    r = rng.random()
    if r < 0.84:
        return d.strftime("%Y-%m-%d")
    elif r < 0.92:
        return d.strftime("%m/%d/%Y")
    else:
        return d.strftime("%d-%m-%Y")


def messy_region(region: str, rng: np.random.Generator) -> str:
    variants = {
        "NA": ["NA", "na", " North America ", "U.S./NA", "N.A."],
        "EMEA": ["EMEA", "emea", " EMEA ", "Europe"],
        "APAC": ["APAC", "apac", "Asia-Pacific", " APAC "],
        "LATAM": ["LATAM", "latam", "Latin America", " LATAM"],
    }
    return region if rng.random() < 0.82 else str(rng.choice(variants[region]))


def messy_channel(channel: str, rng: np.random.Generator) -> str:
    if rng.random() < 0.86:
        return channel
    choice = rng.random()
    if choice < 0.35:
        return f"  {channel}  "
    elif choice < 0.70:
        return channel.lower()
    else:
        return channel.upper()


def generate_dataset() -> dict[str, int]:
    rng = np.random.default_rng(SEED)
    RAW_DIR.mkdir(parents=True, exist_ok=True)

    months = [add_months(START_MONTH, i) for i in range(NUM_MONTHS)]
    month_weights = np.linspace(0.65, 1.45, NUM_MONTHS)
    # Mild Q4/Q1 B2B buying boost
    for idx, m in enumerate(months):
        if m.month in (1, 10, 11):
            month_weights[idx] *= 1.18
    month_weights = month_weights / month_weights.sum()

    accounts: list[dict] = []
    plan_history: list[dict] = []
    subscriptions: list[dict] = []
    invoices: list[dict] = []
    payments: list[dict] = []
    usage_rows: list[dict] = []
    tickets: list[dict] = []

    inv_seq = 100001
    pay_seq = 200001
    tkt_seq = 500001
    ph_seq = 1

    # Risk multipliers drive believable unit economics
    channel_churn_mult = {
        "Organic Search": 0.82,
        "Paid Search": 1.38,
        "Product-Led Viral": 0.90,
        "Partner Referral": 0.72,
        "Outbound Sales": 0.95,
    }
    segment_base_churn = {"SMB": 0.068, "Mid-Market": 0.032, "Enterprise": 0.013}
    segment_upgrade_prob = {"SMB": 0.038, "Mid-Market": 0.048, "Enterprise": 0.030}

    for i in range(1, NUM_ACCOUNTS + 1):
        account_id = f"ACC-{i:05d}"
        company = f"{rng.choice(COMPANY_PREFIXES)}{rng.choice(COMPANY_SUFFIXES)} {i}"
        domain = company.lower().replace(" ", "") + ".example.com"
        email = f"billing@{domain}"

        segment = str(rng.choice(SEGMENTS, p=SEGMENT_PROBS))
        region = str(rng.choice(REGIONS, p=REGION_PROBS))
        industry = str(rng.choice(INDUSTRIES, p=INDUSTRY_PROBS))
        channel = str(rng.choice(CHANNELS, p=CHANNEL_PROBS))

        signup_month_idx = int(rng.choice(range(NUM_MONTHS), p=month_weights))
        signup_month = months[signup_month_idx]
        signup_day = int(rng.integers(1, min(28, end_of_month(signup_month).day) + 1))
        signup_date = date(signup_month.year, signup_month.month, signup_day)

        # Initial plan depends heavily on segment
        if segment == "SMB":
            plan_id = str(rng.choice(["PLN-STR", "PLN-GRW", "PLN-BUS"], p=[0.66, 0.29, 0.05]))
        elif segment == "Mid-Market":
            plan_id = str(rng.choice(["PLN-GRW", "PLN-BUS", "PLN-ENT"], p=[0.50, 0.40, 0.10]))
        else:
            plan_id = str(rng.choice(["PLN-BUS", "PLN-ENT"], p=[0.32, 0.68]))

        billing_cycle = "annual" if (
            (segment == "Enterprise" and rng.random() < 0.72)
            or (segment == "Mid-Market" and rng.random() < 0.40)
            or (segment == "SMB" and rng.random() < 0.18)
        ) else "monthly"

        sub_id = f"SUB-{i:05d}"
        seats = int(max(1, rng.integers(1, max(3, PLANS[plan_id]["seat_limit"] // 2 + 2))))
        discount_pct = float(rng.choice([0, 0, 0, 0.05, 0.10, 0.15, 0.20])) if segment != "SMB" else float(rng.choice([0, 0, 0, 0, 0.10]))

        # Simulate lifecycle month-by-month to identify exact churn month first (for leading indicators)
        lifecycle: list[dict] = []
        current_plan = plan_id
        current_seats = seats
        active = True
        churn_month: date | None = None
        churn_type: str | None = None

        monthly_churn_p = segment_base_churn[segment] * channel_churn_mult[channel]
        if billing_cycle == "annual":
            monthly_churn_p *= 0.62

        plan_start = signup_date
        for m_idx in range(signup_month_idx, NUM_MONTHS):
            m = months[m_idx]
            if not active:
                break

            # Plan upgrade / downgrade (skip very first month)
            if m_idx > signup_month_idx:
                tier_idx = PLAN_IDS.index(current_plan)
                up_p = segment_upgrade_prob[segment]
                down_p = 0.011
                r_plan = rng.random()
                new_plan = current_plan
                if r_plan < up_p and tier_idx < len(PLAN_IDS) - 1:
                    new_plan = PLAN_IDS[tier_idx + 1]
                    current_seats = int(current_seats + rng.integers(2, 10))
                elif r_plan < up_p + down_p and tier_idx > 0:
                    new_plan = PLAN_IDS[tier_idx - 1]
                    current_seats = int(max(1, current_seats - rng.integers(1, 5)))
                elif rng.random() < 0.08:
                    # Slight seat expansion on same plan
                    current_seats = int(min(PLANS[current_plan]["seat_limit"], current_seats + rng.integers(1, 4)))

                if new_plan != current_plan:
                    plan_history.append({
                        "history_id": f"PH-{ph_seq:06d}",
                        "account_id": account_id,
                        "plan_id": current_plan,
                        "effective_from": plan_start.strftime("%Y-%m-%d"),
                        "effective_to": (m - timedelta(days=1)).strftime("%Y-%m-%d"),
                        "change_reason": "upgrade" if PLAN_IDS.index(new_plan) > PLAN_IDS.index(current_plan) else "downgrade",
                    })
                    ph_seq += 1
                    current_plan = new_plan
                    plan_start = m

            base_mrr = PLANS[current_plan]["mrr"] * (1.0 - discount_pct)
            # Small seat add-on revenue for accounts above 60% of plan seat limit
            addon_seats = max(0, current_seats - int(PLANS[current_plan]["seat_limit"] * 0.6))
            mrr = round(base_mrr + addon_seats * 12.0, 2)

            # Decide invoice payment & involuntary churn
            inv_date = date(m.year, m.month, min(signup_day, 28))
            due_date = inv_date + timedelta(days=14 if segment != "Enterprise" else 30)
            invoice_id = f"INV-{inv_seq:06d}"
            inv_seq += 1

            pay_failed = rng.random() < (0.095 if segment == "SMB" else 0.045 if segment == "Mid-Market" else 0.018)
            recovered = False
            failure_reason = ""
            if pay_failed:
                failure_reason = str(rng.choice(FAILURE_REASONS, p=FAILURE_PROBS))
                recovered = rng.random() < (0.58 if failure_reason != "card_expired" else 0.68)

                # Failed attempt row
                payments.append({
                    "payment_id": f"PAY-{pay_seq:06d}",
                    "invoice_id": invoice_id,
                    "account_id": account_id,
                    "payment_date": format_messy_date(inv_date + timedelta(days=int(rng.integers(0, 3))), rng),
                    "amount_usd": mrr,
                    "payment_method": str(rng.choice(["credit_card", "ach", "wire"], p=[0.74, 0.20, 0.06])),
                    "status": "failed",
                    "attempt_number": 1,
                    "failure_reason": failure_reason,
                })
                pay_seq += 1

                if recovered:
                    retry_days = int(rng.integers(2, 13))
                    payments.append({
                        "payment_id": f"PAY-{pay_seq:06d}",
                        "invoice_id": invoice_id,
                        "account_id": account_id,
                        "payment_date": (inv_date + timedelta(days=retry_days)).strftime("%Y-%m-%d"),
                        "amount_usd": mrr,
                        "payment_method": str(rng.choice(["credit_card", "ach", "wire"], p=[0.72, 0.22, 0.06])),
                        "status": "succeeded",
                        "attempt_number": 2,
                        "failure_reason": "",
                    })
                    pay_seq += 1
            else:
                paid_days = int(rng.integers(0, 8))
                payments.append({
                    "payment_id": f"PAY-{pay_seq:06d}",
                    "invoice_id": invoice_id,
                    "account_id": account_id,
                    "payment_date": (inv_date + timedelta(days=paid_days)).strftime("%Y-%m-%d"),
                    "amount_usd": mrr,
                    "payment_method": str(rng.choice(["credit_card", "ach", "wire"], p=[0.66 if segment == "SMB" else 0.36, 0.28 if segment == "SMB" else 0.40, 0.06 if segment == "SMB" else 0.24])),
                    "status": "succeeded",
                    "attempt_number": 1,
                    "failure_reason": "",
                })
                pay_seq += 1

            inv_status = "paid" if (not pay_failed or recovered) else "past_due"
            if pay_failed and not recovered:
                inv_status = "uncollectible" if rng.random() < 0.72 else "past_due"

            invoices.append({
                "invoice_id": invoice_id,
                "subscription_id": sub_id,
                "account_id": account_id,
                "plan_id": current_plan,
                "invoice_month": m.strftime("%Y-%m-%d"),
                "invoice_date": format_messy_date(inv_date, rng),
                "due_date": due_date.strftime("%Y-%m-%d"),
                "amount_usd": mrr,
                "discount_pct": discount_pct,
                "status": inv_status,
                "source_system": "stripe_billing",
            })

            lifecycle.append({
                "month": m,
                "plan_id": current_plan,
                "seats": current_seats,
                "mrr": mrr,
                "inv_status": inv_status,
            })

            # Voluntary churn check (avoid month 0 immediate churn)
            if m_idx > signup_month_idx:
                if pay_failed and not recovered:
                    active = False
                    churn_month = m
                    churn_type = "involuntary"
                elif rng.random() < monthly_churn_p:
                    active = False
                    churn_month = m
                    churn_type = "voluntary"

        # Close final plan history record
        plan_history.append({
            "history_id": f"PH-{ph_seq:06d}",
            "account_id": account_id,
            "plan_id": current_plan,
            "effective_from": plan_start.strftime("%Y-%m-%d"),
            "effective_to": churn_month.strftime("%Y-%m-%d") if churn_month else "",
            "change_reason": "churned" if churn_month else "active",
        })
        ph_seq += 1

        # Build realistic product usage telemetry + support tickets with pre-churn drop signal
        total_active_months = len(lifecycle)
        for idx, lc in enumerate(lifecycle):
            m = lc["month"]
            months_until_churn = (total_active_months - 1 - idx) if churn_month else 99
            decay = 1.0
            if months_until_churn == 0:
                decay = float(rng.uniform(0.28, 0.52))
            elif months_until_churn == 1:
                decay = float(rng.uniform(0.45, 0.72))
            elif months_until_churn == 2:
                decay = float(rng.uniform(0.68, 0.88))

            seat_util = float(np.clip(rng.normal(0.72, 0.14) * decay, 0.08, 1.0))
            active_users = max(1, int(round(lc["seats"] * seat_util)))
            base_api = {"PLN-STR": 4500, "PLN-GRW": 28000, "PLN-BUS": 120000, "PLN-ENT": 480000}[lc["plan_id"]]
            api_calls = max(50, int(round(base_api * float(rng.uniform(0.65, 1.45)) * decay)))
            feature_adoption_score = round(float(np.clip(rng.normal(68, 16) * (0.55 + 0.45 * decay), 10, 100)), 1)

            usage_rows.append({
                "usage_id": f"USG-{account_id}-{m.strftime('%Y%m')}",
                "account_id": account_id,
                "usage_month": m.strftime("%Y-%m-%d"),
                "active_users": active_users,
                "provisioned_seats": lc["seats"],
                "api_calls": api_calls,
                "dashboards_viewed": max(0, int(round(active_users * float(rng.uniform(2.5, 14.0)) * decay))),
                "feature_adoption_score": feature_adoption_score,
            })

            # Support tickets spike before churn
            ticket_lam = 0.28 if segment == "SMB" else 0.55 if segment == "Mid-Market" else 0.95
            if months_until_churn <= 2:
                ticket_lam *= 2.8
            num_tickets = int(rng.poisson(ticket_lam))
            for _ in range(num_tickets):
                created = date(m.year, m.month, int(rng.integers(1, 28)))
                severity = str(rng.choice(["low", "medium", "high", "critical"], p=[0.32, 0.40, 0.20, 0.08] if months_until_churn > 2 else [0.14, 0.28, 0.36, 0.22]))
                res_hours = round(float(rng.exponential(18 if severity in ("low", "medium") else 34)), 1)
                csat = int(np.clip(round(rng.normal(4.3 if months_until_churn > 2 else 2.5, 0.85)), 1, 5))
                if rng.random() < 0.14:
                    csat_val = ""  # missing survey response
                else:
                    csat_val = str(csat)
                tickets.append({
                    "ticket_id": f"TKT-{tkt_seq:06d}",
                    "account_id": account_id,
                    "created_date": format_messy_date(created, rng),
                    "category": str(rng.choice(TICKET_CATEGORIES)),
                    "severity": severity,
                    "resolution_hours": res_hours,
                    "status": "resolved" if rng.random() < 0.91 else "open",
                    "csat_score": csat_val,
                })
                tkt_seq += 1

        final_mrr = lifecycle[-1]["mrr"]
        subscriptions.append({
            "subscription_id": sub_id,
            "account_id": account_id,
            "initial_plan_id": plan_id,
            "current_plan_id": current_plan,
            "billing_cycle": billing_cycle,
            "start_date": format_messy_date(signup_date, rng),
            "end_date": end_of_month(churn_month).strftime("%Y-%m-%d") if churn_month else "",
            "status": "churned" if churn_month else "active",
            "churn_type": churn_type or "",
            "current_mrr_usd": final_mrr,
            "discount_pct": discount_pct,
        })

        # Inject mild missingness into CRM attributes
        raw_email = "" if rng.random() < 0.04 else email
        raw_industry = str(rng.choice(["", "N/A", "null"])) if rng.random() < 0.035 else industry
        updated_at = datetime(
            (churn_month or date(2026, 12, 1)).year,
            (churn_month or date(2026, 12, 1)).month,
            int(rng.integers(1, 25)),
            int(rng.integers(0, 23)),
            int(rng.integers(0, 59)),
        )

        accounts.append({
            "account_id": account_id,
            "company_name": f" {company} " if rng.random() < 0.08 else company,
            "contact_email": raw_email,
            "segment": segment.lower() if rng.random() < 0.09 else segment,
            "region": messy_region(region, rng),
            "industry": raw_industry,
            "acquisition_channel": messy_channel(channel, rng),
            "signup_date": format_messy_date(signup_date, rng),
            "updated_at": updated_at.strftime("%Y-%m-%d %H:%M:%S"),
            "source_system": "salesforce_crm",
        })

    # ------------------------------------------------------------------
    # Inject intentional raw data defects for Silver cleaning & quarantine
    # ------------------------------------------------------------------
    # 1) Stale duplicate CRM account rows (must be deduplicated keeping latest updated_at)
    dup_indices = rng.choice(len(accounts), size=28, replace=False)
    for idx in dup_indices:
        stale = dict(accounts[int(idx)])
        stale["updated_at"] = "2024-12-15 08:30:00"
        stale["company_name"] = stale["company_name"].strip() + " (OLD)"
        accounts.append(stale)

    # 2) Duplicate payment webhook retries (same payment_id)
    dup_pay_indices = rng.choice(len(payments), size=35, replace=False)
    for idx in dup_pay_indices:
        payments.append(dict(payments[int(idx)]))

    # 3) Corrupt / QA test invoices (negative amounts, zero amounts, orphan account_id)
    corrupt_invoices = [
        {
            "invoice_id": "INV-999901",
            "subscription_id": "SUB-99999",
            "account_id": "ACC-99999",  # orphan FK
            "plan_id": "PLN-STR",
            "invoice_month": "2026-06-01",
            "invoice_date": "2026-06-05",
            "due_date": "2026-06-19",
            "amount_usd": 49.0,
            "discount_pct": 0.0,
            "status": "paid",
            "source_system": "qa_sandbox",
        },
        {
            "invoice_id": "INV-999902",
            "subscription_id": "SUB-00010",
            "account_id": "ACC-00010",
            "plan_id": "PLN-GRW",
            "invoice_month": "2026-07-01",
            "invoice_date": "2026-07-05",
            "due_date": "2026-07-19",
            "amount_usd": -199.0,  # invalid negative invoice
            "discount_pct": 0.0,
            "status": "paid",
            "source_system": "stripe_billing",
        },
        {
            "invoice_id": "INV-999903",
            "subscription_id": "SUB-00015",
            "account_id": "ACC-00015",
            "plan_id": "PLN-BUS",
            "invoice_month": "2026-08-01",
            "invoice_date": "bad-date",  # unparseable date
            "due_date": "2026-08-19",
            "amount_usd": 599.0,
            "discount_pct": 0.0,
            "status": "paid",
            "source_system": "stripe_billing",
        },
        {
            "invoice_id": "INV-999904",
            "subscription_id": "SUB-00022",
            "account_id": "ACC-00022",
            "plan_id": "PLN-STR",
            "invoice_month": "2026-09-01",
            "invoice_date": "2026-09-02",
            "due_date": "2026-09-16",
            "amount_usd": 0.0,  # invalid zero-dollar billing row
            "discount_pct": 0.0,
            "status": "void",
            "source_system": "qa_sandbox",
        },
    ]
    invoices.extend(corrupt_invoices)

    # 4) Orphan CRM test account (bad email & missing signup_date)
    accounts.append({
        "account_id": "ACC-TEST1",
        "company_name": "Internal QA Test Corp",
        "contact_email": "not-an-email",
        "segment": "SMB",
        "region": "NA",
        "industry": "DevTools",
        "acquisition_channel": "Organic Search",
        "signup_date": "not-a-date",
        "updated_at": "2026-03-01 12:00:00",
        "source_system": "qa_sandbox",
    })

    # Shuffle lightly to mimic unordered CDC extracts
    files = {
        "crm_accounts.csv": pd.DataFrame(accounts),
        "crm_plan_history.csv": pd.DataFrame(plan_history),
        "billing_subscriptions.csv": pd.DataFrame(subscriptions),
        "billing_invoices.csv": pd.DataFrame(invoices),
        "billing_payments.csv": pd.DataFrame(payments),
        "product_monthly_usage.csv": pd.DataFrame(usage_rows),
        "support_tickets.csv": pd.DataFrame(tickets),
    }

    counts: dict[str, int] = {}
    for fname, df in files.items():
        path = RAW_DIR / fname
        df.to_csv(path, index=False)
        counts[fname] = len(df)
        print(f"[RAW] Wrote {fname:<28} {len(df):>7,} rows")

    return counts


if __name__ == "__main__":
    os.environ.setdefault("PYTHONUTF8", "1")
    generate_dataset()
