-- =========================================================
-- Chapter 11: Data quality checks and data masking
-- =========================================================
USE SCHEMA NAMASTEMART.MARTS;

-- 1. Every check returns the number of rows that break a rule
CREATE OR REPLACE VIEW DQ_CHECKS AS
SELECT 'orders without customer' AS check_name, COUNT(*) AS failed_rows
FROM CLEAN.ORDERS o LEFT JOIN CLEAN.CUSTOMERS c ON c.customer_id = o.customer_id
WHERE c.customer_id IS NULL
UNION ALL
SELECT 'orders without items', COUNT(*)
FROM CLEAN.ORDERS o
WHERE NOT EXISTS (SELECT 1 FROM CLEAN.ORDER_ITEMS i WHERE i.order_id = o.order_id)
UNION ALL
SELECT 'items without order', COUNT(*)
FROM CLEAN.ORDER_ITEMS i LEFT JOIN CLEAN.ORDERS o ON o.order_id = i.order_id
WHERE o.order_id IS NULL
UNION ALL
SELECT 'items without product', COUNT(*)
FROM CLEAN.ORDER_ITEMS i LEFT JOIN CLEAN.PRODUCTS p ON p.product_id = i.product_id
WHERE p.product_id IS NULL
UNION ALL
SELECT 'duplicate order ids', COUNT(*) - COUNT(DISTINCT order_id) FROM CLEAN.ORDERS
UNION ALL
SELECT 'zero or negative amounts', COUNT(*) FROM CLEAN.ORDER_ITEMS WHERE line_amount <= 0
UNION ALL
SELECT 'orders in the future', COUNT(*) FROM CLEAN.ORDERS WHERE order_ts > CURRENT_TIMESTAMP()
UNION ALL
SELECT 'invalid emails', COUNT(*) FROM CLEAN.CUSTOMERS
WHERE NOT RLIKE(email, '^[^@ ]+@[^@ ]+[.][a-z]+$')
UNION ALL
SELECT 'more than one current version', COUNT(*)
FROM (SELECT customer_id FROM DIM_CUSTOMER WHERE is_current GROUP BY customer_id HAVING COUNT(*) > 1)
UNION ALL
SELECT 'fact status out of sync', COUNT(*)
FROM FACT_SALES f JOIN CLEAN.ORDERS o ON o.order_id = f.order_id
WHERE f.status <> o.status;

SELECT * FROM DQ_CHECKS;

-- 2. Only the failures
SELECT * FROM DQ_CHECKS WHERE failed_rows > 0;

SELECT f.order_id, f.order_item_id, f.status AS fact_status, o.status AS clean_status
FROM FACT_SALES f
JOIN CLEAN.ORDERS o ON o.order_id = f.order_id
WHERE f.status <> o.status;

-- 3. Fix: rebuild the fact table, then check again
CREATE OR REPLACE TABLE FACT_SALES AS
SELECT i.order_item_id, i.order_id,
       TO_NUMBER(TO_CHAR(o.order_date, 'YYYYMMDD')) AS date_key,
       o.customer_id, i.product_id, o.order_ts, o.status, o.payment_method,
       i.quantity, i.unit_price, i.discount_pct, i.line_amount
FROM CLEAN.ORDER_ITEMS i
JOIN CLEAN.ORDERS o ON o.order_id = i.order_id;

SELECT * FROM DQ_CHECKS WHERE failed_rows > 0;

-- 4. An analyst role that can read the marts
USE ROLE ACCOUNTADMIN;
CREATE ROLE IF NOT EXISTS ANALYST_ROLE;
SET me = CURRENT_USER();
GRANT ROLE ANALYST_ROLE TO USER IDENTIFIER($me);
GRANT USAGE ON WAREHOUSE NAMASTE_WH TO ROLE ANALYST_ROLE;
GRANT USAGE ON DATABASE NAMASTEMART TO ROLE ANALYST_ROLE;
GRANT USAGE ON SCHEMA NAMASTEMART.MARTS TO ROLE ANALYST_ROLE;
GRANT SELECT ON ALL TABLES IN SCHEMA NAMASTEMART.MARTS TO ROLE ANALYST_ROLE;

-- 5. Let the pipeline role create and apply masking policies
GRANT CREATE MASKING POLICY ON SCHEMA NAMASTEMART.MARTS TO ROLE DE_ROLE;
GRANT APPLY MASKING POLICY ON ACCOUNT TO ROLE DE_ROLE;

-- 6. Mask emails for everyone except the data engineers
USE ROLE DE_ROLE;

CREATE OR REPLACE MASKING POLICY EMAIL_MASK AS (val STRING) RETURNS STRING ->
  CASE WHEN CURRENT_ROLE() IN ('DE_ROLE', 'ACCOUNTADMIN') THEN val
       ELSE REGEXP_REPLACE(val, '^[^@]+', '*****')
  END;

ALTER TABLE DIM_CUSTOMER MODIFY COLUMN email SET MASKING POLICY EMAIL_MASK;

SELECT customer_id, full_name, email, city
FROM DIM_CUSTOMER WHERE is_current ORDER BY customer_id LIMIT 5;

-- 7. Same query as the analyst
USE ROLE ANALYST_ROLE;

SELECT customer_id, full_name, email, city
FROM DIM_CUSTOMER WHERE is_current ORDER BY customer_id LIMIT 5;

USE ROLE DE_ROLE;
