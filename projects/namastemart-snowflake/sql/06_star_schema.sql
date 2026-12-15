-- =========================================================
-- Chapter 6: Star schema (gold) in MARTS
-- =========================================================
USE SCHEMA NAMASTEMART.MARTS;

-- 1. A date dimension from nothing: GENERATOR + ROW_NUMBER
CREATE OR REPLACE TABLE DIM_DATE AS
SELECT TO_NUMBER(TO_CHAR(d, 'YYYYMMDD')) AS date_key,
       d AS full_date, YEAR(d) AS year, QUARTER(d) AS quarter,
       MONTH(d) AS month, MONTHNAME(d) AS month_name,
       DAYNAME(d) AS day_name, DAYOFWEEKISO(d) IN (6, 7) AS is_weekend
FROM (SELECT DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, '2025-01-01'::DATE) AS d
      FROM TABLE(GENERATOR(ROWCOUNT => 731)));

SELECT * FROM DIM_DATE WHERE full_date BETWEEN '2026-11-01' AND '2026-11-07';

-- 2. Product dimension
CREATE OR REPLACE TABLE DIM_PRODUCT AS
SELECT product_id, product_name, category, brand, unit_price AS list_price
FROM CLEAN.PRODUCTS;

-- 3. Fact table: one row per order line
CREATE OR REPLACE TABLE FACT_SALES AS
SELECT i.order_item_id, i.order_id,
       TO_NUMBER(TO_CHAR(o.order_date, 'YYYYMMDD')) AS date_key,
       o.customer_id, i.product_id, o.order_ts, o.status, o.payment_method,
       i.quantity, i.unit_price, i.discount_pct, i.line_amount
FROM CLEAN.ORDER_ITEMS i
JOIN CLEAN.ORDERS o ON o.order_id = i.order_id;

SELECT * FROM FACT_SALES LIMIT 10;

SELECT COUNT(*) AS fact_rows, COUNT(DISTINCT order_id) AS orders, SUM(line_amount) AS gross_revenue
FROM FACT_SALES;

-- 4. A star query: revenue per category
SELECT p.category, d.day_name,
       COUNT(DISTINCT f.order_id) AS orders,
       SUM(f.quantity) AS units,
       SUM(f.line_amount) AS revenue
FROM FACT_SALES f
JOIN DIM_PRODUCT p ON p.product_id = f.product_id
JOIN DIM_DATE d ON d.date_key = f.date_key
WHERE f.status <> 'CANCELLED'
GROUP BY p.category, d.day_name
ORDER BY revenue DESC;
