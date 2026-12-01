# Medical Claim Fraud & Risk Monitoring in SQL

[![Open In Colab](https://colab.research.google.com/assets/colab-badge.svg)](https://colab.research.google.com/github/aldo02032004/sql-claim-fraud-risk/blob/main/sql_claim_fraud_risk.ipynb)
![SQLite](https://img.shields.io/badge/SQL-SQLite-003B57)
![Python](https://img.shields.io/badge/python-3.10%2B-blue)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

An employee medical claim program can leak money through duplicate claims, fake inpatient stays, inflated amounts and claims from people who already resigned. This project answers three questions with SQL only: **how much claim value looks suspicious, which fraud pattern costs the most, and is the leakage within tolerance?**

It runs on a synthetic SQLite database (400 employees, 3,520 claims, 119,000 attendance rows) and doubles as a **SQL tutorial**. The notebook follows the investigation as a funnel, from the whole raw dataset down to a short list of prioritised claims, and teaches each SQL technique at the moment the analysis needs it (`SELECT`, then aggregation, joins, window functions).

![From all claims to prioritised claims](images/01_penyaringan_klaim.png)

## Key findings

Synthetic data, January to October 2026.

- **161 of 3,520 claims (4.6%) are flagged, worth Rp389.5 million or 11.2% of total claim value.** Monthly leakage was above the 5% green limit in 8 of 10 months, red in 5, peaking near 28% in July.
- **Value is concentrated.** Fake inpatient claims (R2) are 25 claims but Rp207.8 million, 53% of flagged value. With extreme amounts (R3) they reach 83%.
- **Alert score is not exposure.** The *High* level contains only R6 (18 claims, Rp7.1 million); the *Medium* level holds 75 claims worth Rp335.2 million. Sorting the review queue by score alone puts small claims first.
- **The high-frequency rule (R4) catches 29 of 54 planted claims**, because it only fires from the 6th claim in 30 days.

![Monthly leakage](images/02_kebocoran_bulanan.png)

![Flagged value per rule](images/03_nilai_per_aturan.png)

### Recommendations

1. Cross-check inpatient claims against attendance **before** payment (R2, largest exposure).
2. Manually review claims above mean + 3 standard deviations per claim type (R3).
3. Rank the review queue by score **and** amount, not score alone.
4. Sync resignation data (HRIS) with daily claims (R6, cheap to fix).
5. Cap claim frequency per employee and provider; test a threshold below 6 (R4).

## SQL techniques used

| Area | Techniques |
|---|---|
| Basics | `SELECT`, `WHERE`, `ORDER BY`, `LIMIT` |
| Aggregation | `COUNT`, `SUM`, `AVG`, `GROUP BY`, `CASE WHEN`, date and text functions |
| Combining tables | `JOIN`, `LEFT JOIN`, subqueries, CTEs, `UNION ALL`, views |
| Window functions | `ROW_NUMBER`, `RANK`, `LAG`, rolling `RANGE` windows |

## Detection rules

| Rule | What it looks for | Weight |
|---|---|---|
| R1 | Duplicate claim | 40 |
| R2 | Inpatient claim while the employee was at work | 50 |
| R3 | Amount above mean + 3 standard deviations | 30 |
| R4 | 6 or more claims in 30 days | 25 |
| R5 | Amount at 95-100% of the approval limit | 20 |
| R6 | Claim after the employee resigned | 60 |

Weighted hits give an alert score (Low, Medium, High), which feeds the monthly leakage key risk indicator (KRI) and a likelihood x impact risk register.

![Risk matrix](images/04_matriks_risiko.png)

Full definitions, scoring scales and limitations are in [docs/METHODOLOGY.md](docs/METHODOLOGY.md).

## Repository

```
sql_claim_fraud_risk.ipynb   SQL basics, rules R1-R3 walked through, alert score, KRI, risk register
sql/01_schema.sql            tables, indexes, parameter data
sql/02_rules_views.sql       six rules, alert score, key risk indicator and risk register as views
scripts/build_db.py          builds claims.db with synthetic data (seed 42)
docs/METHODOLOGY.md          data dictionary, rules, scoring, limitations
images/                      charts used above
```

The notebook stages, in order: (1) get to know the data, (2) overall picture and data quality, (3) join the tables, (4) window functions and the six rules (R1, R2, R3 are shown step by step; R4-R6 are in `sql/02_rules_views.sql`), (5) alert score and prioritisation, (6) leakage indicator and risk register, (7) conclusions.


## Run it

**Colab:** click the badge, then **Run all**. The first cell clones this repo and builds the database.

**Locally:**

```bash
pip install -r requirements.txt jupyter
jupyter notebook sql_claim_fraud_risk.ipynb
```

Or only the database: `python scripts/build_db.py`, then open `claims.db` in any SQLite client.

## Limitations

The data is synthetic and the anomalies are planted, so the rules finding them shows they work as designed, not how they would perform on real claims. Thresholds and weights are illustrative, and flags are leads for review, not proof of fraud. See [docs/METHODOLOGY.md](docs/METHODOLOGY.md).
