-- =====================================================================
-- CONSUMER CREDIT RISK & LOAN DEFAULT ANALYTICS - POSTGRESQL VIEWS
-- =====================================================================

-- 1. MASTER VIEW: Customer-Level 360 Risk Profile (Power BI ka main table)
CREATE OR REPLACE VIEW vw_credit_risk_master AS
WITH bureau_agg AS (
    SELECT
        sk_id_curr,
        COUNT(*) AS total_bureau_loans,
        COUNT(*) FILTER (WHERE credit_active = 'Active') AS active_bureau_loans,
        SUM(amt_credit_sum_debt) AS total_bureau_debt,
        SUM(amt_credit_sum_overdue) AS total_bureau_overdue,
        MAX(credit_day_overdue) AS max_days_overdue,
        CASE
            WHEN SUM(amt_credit_sum_overdue) > 0 OR MAX(credit_day_overdue) > 0 THEN 'Has Overdue History'
            ELSE 'Clean Bureau History'
        END AS bureau_risk_flag
    FROM bureau
    GROUP BY sk_id_curr
),
prev_agg AS (
    SELECT
        sk_id_curr,
        COUNT(*) AS total_prev_apps,
        COUNT(*) FILTER (WHERE name_contract_status = 'Approved') AS prev_approved_cnt,
        COUNT(*) FILTER (WHERE name_contract_status = 'Refused') AS prev_refused_cnt,
        ROUND(
            (COUNT(*) FILTER (WHERE name_contract_status = 'Refused')::NUMERIC
            / NULLIF(COUNT(*), 0)) * 100, 2
        ) AS prev_refusal_rate_pct
    FROM previous_applications
    GROUP BY sk_id_curr
)
SELECT
    a.sk_id_curr,
    a.target,
    a.name_contract_type,
    a.code_gender,
    a.name_income_type,
    a.name_education_type,
    a.name_family_status,
    a.name_housing_type,
    a.occupation_type,
    a.age_years,
    a.age_band,
    a.employment_years,
    a.amt_income_total,
    a.income_tier,
    a.amt_credit,
    a.amt_annuity,
    a.dti_ratio,
    a.dti_band,
    a.credit_to_income_ratio,
    a.ext_source_2,
    COALESCE(b.total_bureau_loans, 0) AS total_bureau_loans,
    COALESCE(b.active_bureau_loans, 0) AS active_bureau_loans,
    COALESCE(b.total_bureau_debt, 0) AS total_bureau_debt,
    COALESCE(b.total_bureau_overdue, 0) AS total_bureau_overdue,
    COALESCE(b.bureau_risk_flag, 'No Bureau History') AS bureau_risk_flag,
    COALESCE(p.total_prev_apps, 0) AS total_prev_apps,
    COALESCE(p.prev_approved_cnt, 0) AS prev_approved_cnt,
    COALESCE(p.prev_refused_cnt, 0) AS prev_refused_cnt,
    COALESCE(p.prev_refusal_rate_pct, 0) AS prev_refusal_rate_pct,
    CASE
        WHEN COALESCE(p.prev_refused_cnt, 0) = 0 THEN '0 Refusals'
        WHEN p.prev_refused_cnt = 1 THEN '1 Refusal'
        ELSE '2+ Refusals'
    END AS prior_refusal_bucket,
    CASE
        WHEN COALESCE(p.prev_refused_cnt, 0) >= 2
          OR COALESCE(b.total_bureau_overdue, 0) > 0
          OR a.ext_source_2 < 0.30 THEN 'High Risk'
        WHEN a.dti_ratio > 0.25
          OR COALESCE(p.prev_refused_cnt, 0) = 1
          OR a.ext_source_2 < 0.50 THEN 'Medium Risk'
        ELSE 'Low Risk'
    END AS underwriting_risk_tier
FROM applications a
LEFT JOIN bureau_agg b ON a.sk_id_curr = b.sk_id_curr
LEFT JOIN prev_agg   p ON a.sk_id_curr = p.sk_id_curr;

-- 2. Q1: Overall Portfolio Health & Capital at Risk
CREATE OR REPLACE VIEW vw_q1_portfolio_summary AS
SELECT
    COUNT(*) AS total_loans,
    SUM(target) AS total_defaults,
    ROUND((AVG(target) * 100)::NUMERIC, 2) AS default_rate_pct,
    ROUND((SUM(amt_credit) / 1e9)::NUMERIC, 2) AS total_credit_billions,
    ROUND((SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) / 1e9)::NUMERIC, 2) AS defaulted_exposure_billions,
    ROUND(
        (SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) / NULLIF(SUM(amt_credit), 0) * 100)::NUMERIC, 2
    ) AS capital_at_risk_pct
FROM vw_credit_risk_master;

-- 3. Q2: Default Risk by Income Tier & DTI Band
CREATE OR REPLACE VIEW vw_q2_income_dti_risk AS
SELECT
    income_tier,
    dti_band,
    COUNT(*) AS total_loans,
    SUM(target) AS defaults,
    ROUND((AVG(target) * 100)::NUMERIC, 2) AS default_rate_pct,
    ROUND((SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) / 1e6)::NUMERIC, 2) AS defaulted_exposure_millions
FROM vw_credit_risk_master
GROUP BY income_tier, dti_band
ORDER BY default_rate_pct DESC;

-- 4. Q3: External Credit Bureau Overdue Impact
CREATE OR REPLACE VIEW vw_q3_bureau_overdue_impact AS
SELECT
    bureau_risk_flag,
    COUNT(*) AS total_loans,
    SUM(target) AS defaults,
    ROUND((AVG(target) * 100)::NUMERIC, 2) AS default_rate_pct,
    ROUND((AVG(total_bureau_debt))::NUMERIC, 0) AS avg_external_debt,
    ROUND((SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) / 1e6)::NUMERIC, 2) AS defaulted_exposure_millions
FROM vw_credit_risk_master
GROUP BY bureau_risk_flag
ORDER BY default_rate_pct DESC;

-- 5. Q4: Prior Loan Refusal Impact
CREATE OR REPLACE VIEW vw_q4_prior_refusal_impact AS
SELECT
    prior_refusal_bucket,
    COUNT(*) AS total_loans,
    SUM(target) AS defaults,
    ROUND((AVG(target) * 100)::NUMERIC, 2) AS default_rate_pct,
    ROUND((SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) / 1e6)::NUMERIC, 2) AS defaulted_exposure_millions
FROM vw_credit_risk_master
GROUP BY prior_refusal_bucket
ORDER BY default_rate_pct DESC;

-- 6. Q5: Top Riskiest Segments (Window Function + Risk Index)
CREATE OR REPLACE VIEW vw_q5_top_risk_segments AS
WITH portfolio_avg AS (
    SELECT AVG(target) AS base_default_rate FROM vw_credit_risk_master
),
segment_stats AS (
    SELECT
        name_income_type,
        name_education_type,
        name_contract_type,
        COUNT(*) AS total_loans,
        SUM(target) AS defaults,
        AVG(target) AS seg_default_rate,
        SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) AS defaulted_exposure
    FROM vw_credit_risk_master
    GROUP BY name_income_type, name_education_type, name_contract_type
    HAVING COUNT(*) >= 500
)
SELECT
    DENSE_RANK() OVER (ORDER BY s.seg_default_rate DESC) AS risk_rank,
    s.name_income_type,
    s.name_education_type,
    s.name_contract_type,
    s.total_loans,
    s.defaults,
    ROUND((s.seg_default_rate * 100)::NUMERIC, 2) AS default_rate_pct,
    ROUND((s.seg_default_rate / NULLIF(p.base_default_rate, 0))::NUMERIC, 2) AS risk_index_vs_avg,
    ROUND((s.defaulted_exposure / 1e6)::NUMERIC, 2) AS defaulted_exposure_millions
FROM segment_stats s
CROSS JOIN portfolio_avg p
ORDER BY risk_rank;

-- 7. Q6: Underwriting Policy Simulation (Risk Tiers)
CREATE OR REPLACE VIEW vw_q6_policy_simulation AS
WITH totals AS (
    SELECT
        COUNT(*) AS all_loans,
        SUM(target) AS all_defaults,
        SUM(amt_credit) AS all_credit,
        SUM(CASE WHEN target = 1 THEN amt_credit ELSE 0 END) AS all_defaulted_credit
    FROM vw_credit_risk_master
)
SELECT
    m.underwriting_risk_tier,
    COUNT(*) AS loans_in_tier,
    ROUND((COUNT(*)::NUMERIC / t.all_loans * 100), 2) AS pct_of_portfolio_loans,
    SUM(m.target) AS defaults_in_tier,
    ROUND((AVG(m.target) * 100)::NUMERIC, 2) AS tier_default_rate_pct,
    ROUND((SUM(m.target)::NUMERIC / t.all_defaults * 100), 2) AS pct_of_all_defaults_captured,
    ROUND((SUM(CASE WHEN m.target = 1 THEN m.amt_credit ELSE 0 END) / 1e6)::NUMERIC, 2) AS defaulted_exposure_millions,
    ROUND(
        (SUM(CASE WHEN m.target = 1 THEN m.amt_credit ELSE 0 END) / NULLIF(t.all_defaulted_credit, 0) * 100)::NUMERIC, 2
    ) AS pct_of_defaulted_capital_captured
FROM vw_credit_risk_master m
CROSS JOIN totals t
GROUP BY m.underwriting_risk_tier, t.all_loans, t.all_defaults, t.all_defaulted_credit
ORDER BY tier_default_rate_pct DESC;

SELECT * FROM vw_q1_portfolio_summary;


SELECT * FROM vw_q6_policy_simulation;

