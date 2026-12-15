-- =========================================================
-- Chapter 10: Dynamic Tables
-- =========================================================
USE SCHEMA NAMASTEMART.MARTS;

-- 1. Declare the result, give a target lag: Snowflake keeps it fresh
CREATE OR REPLACE DYNAMIC TABLE DT_DAILY_CATEGORY_SALES
  TARGET_LAG = '1 hour'
  WAREHOUSE = NAMASTE_WH
AS
SELECT o.order_date, p.category,
       COUNT(*) AS order_lines, SUM(i.quantity) AS units, SUM(i.line_amount) AS revenue
FROM CLEAN.ORDERS o
JOIN CLEAN.ORDER_ITEMS i ON i.order_id = o.order_id
JOIN CLEAN.PRODUCTS p ON p.product_id = i.product_id
WHERE o.status <> 'CANCELLED'
GROUP BY o.order_date, p.category;

-- 2. Event items straight from the raw JSON, no stream or task needed
CREATE OR REPLACE DYNAMIC TABLE NAMASTEMART.CLEAN.DT_EVENT_ITEMS
  TARGET_LAG = '1 hour'
  WAREHOUSE = NAMASTE_WH
AS
SELECT e.v:event_id::STRING AS event_id,
       e.v:event_ts::TIMESTAMP_NTZ AS event_ts,
       e.v:event_type::STRING AS event_type,
       i.value:product_id::NUMBER AS product_id,
       TRY_TO_NUMBER(i.value:qty::STRING) AS qty
FROM RAW.EVENTS e,
     LATERAL FLATTEN(INPUT => e.v:items) i;

SHOW DYNAMIC TABLES IN DATABASE NAMASTEMART
  ->> SELECT "name", "schema_name", "target_lag", "refresh_mode", "scheduling_state", "rows" FROM $1;

SELECT * FROM DT_DAILY_CATEGORY_SALES ORDER BY order_date, revenue DESC LIMIT 10;

-- 3. Ask for incremental refresh explicitly
CREATE OR REPLACE DYNAMIC TABLE DT_DAILY_CATEGORY_SALES
  TARGET_LAG = '1 hour'
  WAREHOUSE = NAMASTE_WH
  REFRESH_MODE = INCREMENTAL
AS
SELECT o.order_date, p.category,
       COUNT(*) AS order_lines, SUM(i.quantity) AS units, SUM(i.line_amount) AS revenue
FROM CLEAN.ORDERS o
JOIN CLEAN.ORDER_ITEMS i ON i.order_id = o.order_id
JOIN CLEAN.PRODUCTS p ON p.product_id = i.product_id
WHERE o.status <> 'CANCELLED'
GROUP BY o.order_date, p.category;

-- 4. A late cancellation: the biggest Electronics order of 3rd November
SELECT o.order_id, o.order_date, o.status, p.category, i.line_amount
FROM CLEAN.ORDERS o
JOIN CLEAN.ORDER_ITEMS i ON i.order_id = o.order_id
JOIN CLEAN.PRODUCTS p ON p.product_id = i.product_id
WHERE o.order_date = '2026-11-03' AND p.category = 'Electronics' AND o.status = 'PLACED'
ORDER BY i.line_amount DESC
LIMIT 3;

SELECT * FROM DT_DAILY_CATEGORY_SALES WHERE order_date = '2026-11-03' AND category = 'Electronics';

UPDATE CLEAN.ORDERS
SET status = 'CANCELLED', updated_at = '2026-11-03 23:15:00'
WHERE order_id = 502984;

-- 5. Refresh now (normally it happens on its own within the target lag)
ALTER DYNAMIC TABLE DT_DAILY_CATEGORY_SALES REFRESH;

SELECT * FROM DT_DAILY_CATEGORY_SALES WHERE order_date = '2026-11-03' AND category = 'Electronics';

SELECT name, state, refresh_action, refresh_trigger, data_timestamp
FROM TABLE(INFORMATION_SCHEMA.DYNAMIC_TABLE_REFRESH_HISTORY(NAME => 'NAMASTEMART.MARTS.DT_DAILY_CATEGORY_SALES'))
ORDER BY data_timestamp;

-- 6. Pause them when you don't need them (saves credits)
ALTER DYNAMIC TABLE DT_DAILY_CATEGORY_SALES SUSPEND;
ALTER DYNAMIC TABLE NAMASTEMART.CLEAN.DT_EVENT_ITEMS SUSPEND;
