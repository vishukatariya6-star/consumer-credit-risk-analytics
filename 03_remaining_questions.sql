-- Run after 02_risk_analysis_views.sql (run once after each ETL load)

-- Keys and indexes
ALTER TABLE applications ADD PRIMARY KEY (sk_id_curr);
ALTER TABLE bureau ADD PRIMARY KEY (sk_id_bureau);
ALTER TABLE previous_applications ADD PRIMARY KEY (sk_id_prev);
ALTER TABLE bureau ADD FOREIGN KEY (sk_id_curr) REFERENCES applications (sk_id_curr);
ALTER TABLE previous_applications ADD FOREIGN KEY (sk_id_curr) REFERENCES applications (sk_id_curr);
CREATE INDEX ON bureau (sk_id_curr);
CREATE INDEX ON previous_applications (sk_id_curr);
CREATE INDEX ON applications (target);

-- Loan type risk
SELECT name_contract_type, COUNT(*) AS loans,
       ROUND(AVG(target) * 100, 2) AS default_rate_pct,
       ROUND((SUM(amt_credit * target) / 1e6)::NUMERIC, 2) AS defaulted_exposure_m
FROM applications GROUP BY 1 ORDER BY 3 DESC;

-- Age and gender
SELECT age_band, code_gender, COUNT(*) AS loans,
       ROUND(AVG(target) * 100, 2) AS default_rate_pct
FROM applications GROUP BY 1, 2 ORDER BY 1, 2;

-- 5 riskiest and 5 safest occupations (1,000+ applications)
WITH occ AS (
    SELECT occupation_type, COUNT(*) AS loans,
           ROUND(AVG(target) * 100, 2) AS default_rate_pct
    FROM applications
    WHERE occupation_type <> 'Not Specified'
    GROUP BY 1 HAVING COUNT(*) >= 1000
), ranked AS (
    SELECT *, ROW_NUMBER() OVER (ORDER BY default_rate_pct DESC) AS risky,
              ROW_NUMBER() OVER (ORDER BY default_rate_pct) AS safe
    FROM occ
)
SELECT occupation_type, loans, default_rate_pct
FROM ranked WHERE risky <= 5 OR safe <= 5 ORDER BY default_rate_pct DESC;

-- External score buckets (missing scores were filled with the median)
SELECT CASE WHEN ext_source_2 < 0.30 THEN '1: <0.30'
            WHEN ext_source_2 < 0.50 THEN '2: 0.30-0.50'
            WHEN ext_source_2 < 0.70 THEN '3: 0.50-0.70'
            ELSE '4: 0.70+' END AS score_bucket,
       COUNT(*) AS loans, ROUND(AVG(target) * 100, 2) AS default_rate_pct
FROM applications GROUP BY 1 ORDER BY 1;

-- Active external loans
SELECT CASE WHEN active_bureau_loans = 0 THEN '1: 0'
            WHEN active_bureau_loans <= 2 THEN '2: 1-2'
            WHEN active_bureau_loans <= 5 THEN '3: 3-5'
            ELSE '4: 6+' END AS active_loans,
       COUNT(*) AS loans, ROUND(AVG(target) * 100, 2) AS default_rate_pct
FROM vw_credit_risk_master GROUP BY 1 ORDER BY 1;

-- Reject reasons: frequency and current default rate
WITH r AS (
    SELECT sk_id_curr, code_reject_reason, COUNT(*) AS refusals
    FROM previous_applications
    WHERE name_contract_status = 'Refused' AND code_reject_reason <> 'XAP'
    GROUP BY 1, 2
)
SELECT r.code_reject_reason, SUM(r.refusals) AS refused_applications,
       COUNT(*) AS customers, ROUND(AVG(a.target) * 100, 2) AS default_rate_pct
FROM r JOIN applications a USING (sk_id_curr)
GROUP BY 1 ORDER BY 2 DESC;
