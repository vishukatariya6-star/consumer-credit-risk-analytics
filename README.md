 
# Consumer Credit Risk & Loan Default Analytics
 
An end-to-end credit risk analytics project built with **Python, PostgreSQL (SQL), and Power BI (DAX)** to evaluate default drivers, quantify capital exposure, and validate underwriting tier performance across **308K consumer loan applications**.
 
## Executive KPI Snapshot
 
| Metric | Portfolio Value |
| :--- | :--- |
| **Total Loans Analyzed** | `308K` |
| **Total Defaults** | `25K` |
| **Overall Default Rate** | `8.07%` |
| **Defaulted Credit Exposure** | `13.85B` |
| **Capital at Risk** | `7.52%` |
 
## Dashboard Previews
 
### Page 1: Portfolio Overview
![Portfolio Overview](images/page1_portfolio_overview.png)
 
### Page 2: Underwriting Policy & High-Risk Segments
![Underwriting Policy & High-Risk Segments](images/page2_underwriting_drivers.png)
 
## Key Insights
1. **Underwriting Tiers Separate Risk Nearly 3x:** Default rates jump from **Low Risk (`4.50%`)** → **Medium Risk (`7.09%`)** → **High Risk (`12.93%`)** across balanced loan volumes (~100K per tier).
2. **Credit Bureau & Prior Refusals:** Borrowers with **2+ prior refusals** default at **`11.61%`** (vs. **`6.98%`** for 0 refusals), and borrowers with **Overdue Bureau History** default at **>15%** (more than double clean bureau history).
3. **Age & Income-DTI Patterns:** Default risk declines steadily from **`11.43%`** (Age 20–30) to **`4.94%`** (Age 60+). Low-income borrowers in the **25–35% DTI** band reach **`9.61%`**.
4. **Segment Risk Ranking (22 Segments):**
   * **Highest Rate (#1):** `Working` | `Lower secondary` | `Cash loans` — **`14.84%`** (**1.84x** avg)
   * **Highest Volume Exposure (#2):** `Working` | `Secondary / secondary special` | `Cash loans` — **`10.84%`** across **`106,773` loans** (**1.34x** avg)
   * **Safest Segment (#22):** `State servant` | `Higher education` | `Revolving loans` — **`2.15%`** (**0.27x** avg)
 
## Repository Structure
* `01_etl_cleaning.py` — Python ETL script for data cleaning and loading into PostgreSQL.
* `sql/` — PostgreSQL scripts building the `vw_` views (`02`), then keys, indexes and the remaining business questions (`03`).
* `credit_risk_dashboard.pbix` — Interactive 2-page Power BI dashboard with DAX measures.
* `images/` — Exported dashboard previews.
* `project_questions.txt` — Business problem statements addressed in the analysis.
 
## Strategic Recommendations
* Tighten automated approval thresholds for **High Risk** tier borrowers (`12.93%`), applicants with **2+ prior refusals** (`11.61%`), and accounts with **overdue bureau history** (>15%).
* Introduce risk-based pricing and tighter DTI caps for the high-volume `Working + Secondary Education + Cash Loans` segment (`106K+` loans) to materially reduce capital at risk.
 
## Dataset
[Home Credit Default Risk (Kaggle)](https://www.kaggle.com/c/home-credit-default-risk). Put `application_train.csv`, `bureau.csv` and `previous_application.csv` in a `data/` folder. The data is not included in this repository.
 
## How to Run
1. `pip install -r requirements.txt`
2. Create a PostgreSQL database named `credit_risk_db`.
3. Set your password: `set PG_PASSWORD=yourpassword` (Windows CMD) or `export PG_PASSWORD=yourpassword`
4. `python 01_etl_cleaning.py`
5. Run `sql/02_risk_analysis_views.sql`, then `sql/03_remaining_questions.sql`.
 
## Limitations
* `TARGET = 1` means the client had payment difficulties, used here as "default".
* Risk tier rules were chosen by hand and checked on the same data, not on a separate test set.
* Very high DTI does not show the highest default rate, so DTI alone is a weak predictor.
 
