# Customer Churn and Retention (PostgreSQL)

**Business question:** When do customers leave, why, and which ones are worth paying to keep?

I analyzed 8,000 subscription customers over two years in SQL to find when and why they cancel, flag the ones likely to leave next, and test whether a discount would pay for itself.

> The company and data are fictional. [A script](data/generate_data.py) generates the exports and plants the patterns. The findings show the method, not results from a real employer.

**Short version:** [two-page PDF summary](Malcolm_Riley_Churn_Work_Sample.pdf)

## Key findings

| Finding | Evidence |
|---|---|
| **The first 3 months are the danger zone** | 18.5% of customers leave by month 3. Monthly churn then drops from about 6.5% to under 4%, until annual renewals at month 12. |
| **Skipping setup goes with double the early churn** | 34.1% of monthly customers who skip setup leave within 3 months, against 16.2% of those who finish it. |
| **Failed payments cost the most revenue** | They cause 23.1% of cancellations but 32.5% of lost monthly revenue, more than any other reason. |
| **Risky customers can be spotted early** | The high-risk group is 5% of customers and 27% of upcoming churn. Of that group, 46.2% left within 60 days. |
| **A discount for everyone would lose money** | It only makes sense for high-risk customers, where it must save about 30% of those leaving to break even. |

## Recommendations

1. **Fix failed payments first.** Retry cards more than once and ask customers to update them. These customers didn't choose to leave.
2. **Get new customers through setup in the first two weeks.** The data shows a link, not proof, so test it with a pilot group.
3. **Test the discount on the 197 high-risk customers only,** with a control group. Leave out customers whose card failed.
4. **Don't discount the low-risk group.** The offer would cost more than twice what it could possibly return.

## Selected SQL

**A retention curve that treats new customers fairly.** Each month counts only customers who signed up long enough ago to have completed it. Multiplying the monthly rates gives the share who stay.

```sql
WITH risk_set AS (
    SELECT m.month_no,
           COUNT(*)                                           AS at_risk,
           COUNT(*) FILTER (WHERE l.churn_month = m.month_no) AS left_this_month
    FROM months m
    JOIN customer_life l ON l.months_observed >= m.month_no
                        AND (l.churn_month IS NULL OR l.churn_month >= m.month_no)
    GROUP BY m.month_no
)
SELECT month_no,
       ROUND((100 * EXP(SUM(LN(1 - left_this_month::numeric / at_risk))
              OVER (ORDER BY month_no)))::numeric, 1) AS still_customers_pct
FROM risk_set;
```

**A risk score tested against the past.** `risk_as_of(date)` scores customers using only what was known that day. I scored four past dates and checked who left in the next 60 days.

| Risk group | Share of customers | Left within 60 days | Share of all churn |
|---|---:|---:|---:|
| High | 5.0% | 46.2% | 26.9% |
| Medium | 9.1% | 18.2% | 19.4% |
| Low | 86.0% | 5.3% | 53.7% |

The score doesn't catch everyone. Just over half of the customers who left were rated low risk.

**Query tuning.** One index on customer and event date cut the full build from 72 seconds to 3. Timings vary by machine.

## Repository guide

| File | Purpose |
|---|---|
| [docs/requirements.md](docs/requirements.md) | Stakeholders, metric definitions, and user stories |
| [sql/01_schema.sql](sql/01_schema.sql) | Tables, keys, constraints, and indexes |
| [sql/02_load_and_clean.sql](sql/02_load_and_clean.sql) | Loads the exports and removes repeated events |
| [sql/03_views.sql](sql/03_views.sql) | Plan periods, monthly revenue, customer lifetimes, and the risk score |
| [sql/04_analysis.sql](sql/04_analysis.sql) | Ten business questions |
| [tests/checks.sql](tests/checks.sql) | Seven checks, including one that proves the score never uses future data |
| [results/analysis_output.txt](results/analysis_output.txt) | Full output |

**SQL used:** window functions (`LEAD`, `LAG`, `RANK`, running totals), survival analysis, cohort pivots with `FILTER`, `FULL JOIN`, `LATERAL` joins, `GENERATE_SERIES`, table functions, materialized views, and indexing.

## Run it

Requires PostgreSQL 13 or later. From the repository root:

```bash
createdb customer_churn
psql -d customer_churn -f run_all.sql
```

It ends with `ALL CHECKS PASSED`. To regenerate the data, run `python3 data/generate_data.py`.

## Assumptions and limits

- Results are as of December 31, 2025.
- The retention curve measures time to a customer's first cancellation. Some customers later return.
- The discount is 20% off for 3 months. The math assumes a saved customer stays 6 more months at an 80% margin. Both settings are in `report_params` and can be changed.
- I chose the risk score's points by judgment. A real team should tune them on its own data.
