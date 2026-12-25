-- Builds and checks the whole project. From the repository root:
--   createdb customer_churn
--   psql -d customer_churn -f run_all.sql
\set ON_ERROR_STOP on
\pset pager off
\i sql/01_schema.sql
\i sql/02_load_and_clean.sql
\i sql/03_views.sql
\i sql/04_analysis.sql
\i tests/checks.sql
