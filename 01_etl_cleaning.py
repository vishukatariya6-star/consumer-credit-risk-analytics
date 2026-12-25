import io
import os
from pathlib import Path
from urllib.parse import quote_plus
import numpy as np
import pandas as pd
import psycopg2
from sqlalchemy import create_engine

# ================= CONFIGURATION =================
PG_USER = "postgres"
PG_PASS_RAW = os.getenv("PG_PASSWORD", "")  # set PG_PASSWORD before running
PG_HOST = "localhost"
PG_PORT = "5432"  # <-- Change to "5433" only if pgAdmin uses 5433
PG_DB = "credit_risk_db"
# =================================================

# --- 0. Test PostgreSQL connection first (fails fast if password/DB is wrong) ---
print("0/4 Testing PostgreSQL connection...")
try:
    test_conn = psycopg2.connect(
        host=PG_HOST,
        port=PG_PORT,
        dbname=PG_DB,
        user=PG_USER,
        password=PG_PASS_RAW,
    )
    test_conn.close()
    print(f"    Connected to '{PG_DB}' on {PG_HOST}:{PG_PORT}!\n")
except Exception as e:
    raise SystemExit(
        f"\nPostgreSQL connection failed: {e}\n"
        "Check: (1) Password in PG_PASS_RAW, (2) 'credit_risk_db' exists in pgAdmin 4, (3) Port is 5432."
    )

# Locate the 'data' folder automatically
BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = (
    BASE_DIR / "data" if (BASE_DIR / "data").exists() else BASE_DIR.parent / "data"
)

for fname in ["application_train.csv", "bureau.csv", "previous_application.csv"]:
    if not (DATA_DIR / fname).exists():
        raise FileNotFoundError(f"Missing {fname} in {DATA_DIR}")

# --- 1. Clean application_train.csv ---
print("1/4 Cleaning application_train.csv...")
app_cols = [
    "SK_ID_CURR",
    "TARGET",
    "NAME_CONTRACT_TYPE",
    "CODE_GENDER",
    "FLAG_OWN_CAR",
    "FLAG_OWN_REALTY",
    "CNT_CHILDREN",
    "AMT_INCOME_TOTAL",
    "AMT_CREDIT",
    "AMT_ANNUITY",
    "AMT_GOODS_PRICE",
    "NAME_INCOME_TYPE",
    "NAME_EDUCATION_TYPE",
    "NAME_FAMILY_STATUS",
    "NAME_HOUSING_TYPE",
    "DAYS_BIRTH",
    "DAYS_EMPLOYED",
    "OCCUPATION_TYPE",
    "EXT_SOURCE_2",
]
apps = pd.read_csv(DATA_DIR / "application_train.csv", usecols=app_cols)
apps.columns = apps.columns.str.lower()

# Fix anomalies & convert negative days to positive years
apps = apps[apps["code_gender"] != "XNA"].copy()
apps["age_years"] = (-apps["days_birth"] / 365.25).round(1)
apps["days_employed"] = apps["days_employed"].replace(365243, np.nan)
apps["employment_years"] = (-apps["days_employed"] / 365.25).round(1)

# Impute missing values
apps["occupation_type"] = apps["occupation_type"].fillna("Not Specified")
apps["amt_annuity"] = apps["amt_annuity"].fillna(
    apps.groupby("name_contract_type")["amt_annuity"].transform("median")
)
apps["amt_goods_price"] = apps["amt_goods_price"].fillna(apps["amt_credit"])
apps["ext_source_2"] = apps["ext_source_2"].fillna(apps["ext_source_2"].median())

# Banking risk ratios & segments
safe_income = apps["amt_income_total"].replace(0, np.nan)
apps["dti_ratio"] = (
    (apps["amt_annuity"] / safe_income).replace([np.inf, -np.inf], np.nan).round(4)
)
apps["credit_to_income_ratio"] = (
    (apps["amt_credit"] / safe_income).replace([np.inf, -np.inf], np.nan).round(2)
)

apps["age_band"] = (
    pd.cut(
        apps["age_years"],
        bins=[0, 30, 40, 50, 60, 100],
        labels=["20-30", "31-40", "41-50", "51-60", "60+"],
    )
    .astype(object)
    .fillna("Unknown")
)

apps["income_tier"] = (
    pd.qcut(
        apps["amt_income_total"], q=4, labels=["Low", "Lower-Mid", "Upper-Mid", "High"]
    )
    .astype(object)
    .fillna("Unknown")
)

apps["dti_band"] = (
    pd.cut(
        apps["dti_ratio"],
        bins=[-1, 0.15, 0.25, 0.35, 1000],
        labels=["Low (<15%)", "Moderate (15-25%)", "High (25-35%)", "Very High (>35%)"],
    )
    .astype(object)
    .fillna("Unknown")
)

apps.drop(columns=["days_birth", "days_employed"], inplace=True)
print(
    f"    -> Applications ready: {len(apps):,} rows | Default Rate: {apps['target'].mean()*100:.2f}%"
)

valid_ids = set(apps["sk_id_curr"])

# --- 2. Clean bureau.csv ---
print("2/4 Cleaning bureau.csv...")
bureau_cols = [
    "SK_ID_CURR",
    "SK_ID_BUREAU",
    "CREDIT_ACTIVE",
    "DAYS_CREDIT",
    "CREDIT_DAY_OVERDUE",
    "AMT_CREDIT_SUM",
    "AMT_CREDIT_SUM_DEBT",
    "AMT_CREDIT_SUM_OVERDUE",
    "CREDIT_TYPE",
]
bureau = pd.read_csv(DATA_DIR / "bureau.csv", usecols=bureau_cols)
bureau.columns = bureau.columns.str.lower()
bureau = bureau[bureau["sk_id_curr"].isin(valid_ids)].copy()
for col in ["amt_credit_sum", "amt_credit_sum_debt", "amt_credit_sum_overdue"]:
    bureau[col] = bureau[col].fillna(0)
print(f"    -> Bureau ready: {len(bureau):,} rows")

# --- 3. Clean previous_application.csv ---
print("3/4 Cleaning previous_application.csv...")
prev_cols = [
    "SK_ID_PREV",
    "SK_ID_CURR",
    "NAME_CONTRACT_TYPE",
    "AMT_APPLICATION",
    "AMT_CREDIT",
    "NAME_CONTRACT_STATUS",
    "DAYS_DECISION",
    "CODE_REJECT_REASON",
    "NAME_CLIENT_TYPE",
]
prev = pd.read_csv(DATA_DIR / "previous_application.csv", usecols=prev_cols)
prev.columns = prev.columns.str.lower()
prev = prev[prev["sk_id_curr"].isin(valid_ids)].copy()
prev["amt_credit"] = prev["amt_credit"].fillna(0)
print(f"    -> Previous applications ready: {len(prev):,} rows\n")

# --- 4. Bulk-Load All 3 Tables into PostgreSQL ---
print("4/4 Loading tables into PostgreSQL...")
engine = create_engine(
    f"postgresql+psycopg2://{PG_USER}:{quote_plus(PG_PASS_RAW)}@{PG_HOST}:{PG_PORT}/{PG_DB}"
)


def fast_load_to_postgres(df, table_name):
    # Create empty table with matching columns & types
    with engine.begin() as conn:
        df.head(0).to_sql(table_name, conn, if_exists="replace", index=False)

    # Stream rows via psycopg2 COPY
    buffer = io.StringIO()
    df.to_csv(buffer, index=False, header=False, na_rep="")
    buffer.seek(0)

    conn = psycopg2.connect(
        host=PG_HOST,
        port=PG_PORT,
        dbname=PG_DB,
        user=PG_USER,
        password=PG_PASS_RAW,
    )
    try:
        with conn.cursor() as cur:
            cur.copy_expert(
                f"COPY {table_name} FROM STDIN WITH (FORMAT csv, NULL '')", buffer
            )
        conn.commit()
        print(f"    SUCCESS: Loaded {len(df):,} rows into '{table_name}'")
    finally:
        conn.close()


# Drop old tables (and dependent views) so the script can be re-run
with engine.begin() as conn:
    for t in ["bureau", "previous_applications", "applications"]:
        conn.exec_driver_sql(f"DROP TABLE IF EXISTS {t} CASCADE")

fast_load_to_postgres(apps, "applications")
fast_load_to_postgres(bureau, "bureau")
fast_load_to_postgres(prev, "previous_applications")

print("\nALL DONE! Now run the SQL files in sql/.")
