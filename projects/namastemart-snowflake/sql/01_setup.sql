-- =========================================================
-- Chapter 1: Setup — role, warehouse, cost guardrail, database, layers
-- =========================================================
USE ROLE ACCOUNTADMIN;

-- 1. A dedicated role for the pipeline (never build as ACCOUNTADMIN)
CREATE ROLE IF NOT EXISTS DE_ROLE;
GRANT ROLE DE_ROLE TO ROLE SYSADMIN;
SET my_user = CURRENT_USER();
GRANT ROLE DE_ROLE TO USER IDENTIFIER($my_user);

-- 2. Compute: an extra-small warehouse that sleeps after 60 seconds
CREATE WAREHOUSE IF NOT EXISTS NAMASTE_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;

-- 3. Cost guardrail: suspend the warehouse after 10 credits a month
CREATE OR REPLACE RESOURCE MONITOR NAMASTE_RM
  WITH CREDIT_QUOTA = 10
  FREQUENCY = MONTHLY
  START_TIMESTAMP = IMMEDIATELY
  TRIGGERS ON 80 PERCENT DO NOTIFY
           ON 100 PERCENT DO SUSPEND;
ALTER WAREHOUSE NAMASTE_WH SET RESOURCE_MONITOR = NAMASTE_RM;

-- 4. Privileges for the pipeline role
GRANT USAGE, OPERATE ON WAREHOUSE NAMASTE_WH TO ROLE DE_ROLE;
GRANT CREATE DATABASE ON ACCOUNT TO ROLE DE_ROLE;
GRANT EXECUTE TASK ON ACCOUNT TO ROLE DE_ROLE;

-- 5. Switch to the pipeline role and build the layers
USE ROLE DE_ROLE;
USE WAREHOUSE NAMASTE_WH;
CREATE DATABASE IF NOT EXISTS NAMASTEMART;
CREATE SCHEMA IF NOT EXISTS NAMASTEMART.RAW;     -- bronze: data exactly as it arrived
CREATE SCHEMA IF NOT EXISTS NAMASTEMART.CLEAN;   -- silver: deduplicated, typed, validated
CREATE SCHEMA IF NOT EXISTS NAMASTEMART.MARTS;   -- gold: star schema for analytics

SHOW SCHEMAS IN DATABASE NAMASTEMART;
