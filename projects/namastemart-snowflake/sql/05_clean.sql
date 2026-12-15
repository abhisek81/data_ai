-- =========================================================
-- Chapter 5: CLEAN (silver) layer
-- =========================================================
USE SCHEMA NAMASTEMART.CLEAN;

-- 1. Does raw have duplicates?
SELECT COUNT(*) AS total_rows, COUNT(DISTINCT order_id) AS unique_orders
FROM RAW.ORDERS;

-- 2. Look at the duplicated orders
SELECT *
FROM RAW.ORDERS
QUALIFY COUNT(*) OVER (PARTITION BY order_id) > 1
ORDER BY order_id
LIMIT 6;

-- 3. QUALIFY: keep only the latest version of each order
CREATE OR REPLACE TABLE ORDERS AS
SELECT order_id, customer_id, order_ts, order_ts::DATE AS order_date,
       status, payment_method, shipping_city, updated_at
FROM RAW.ORDERS
QUALIFY ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1;

-- 4. Order items, with the line amount after discount
CREATE OR REPLACE TABLE ORDER_ITEMS AS
SELECT order_item_id, order_id, product_id, quantity, unit_price, discount_pct,
       ROUND(quantity * unit_price * (1 - discount_pct / 100), 2) AS line_amount
FROM RAW.ORDER_ITEMS
QUALIFY ROW_NUMBER() OVER (PARTITION BY order_item_id ORDER BY order_item_id) = 1;

SELECT * FROM ORDER_ITEMS LIMIT 10;

-- 5. Customers, with a full name and email domain
CREATE OR REPLACE TABLE CUSTOMERS AS
SELECT customer_id, first_name, last_name,
       first_name || ' ' || last_name AS full_name,
       LOWER(email) AS email, SPLIT_PART(email, '@', 2) AS email_domain,
       phone, city, state, signup_date, updated_at
FROM RAW.CUSTOMERS
QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1;

SELECT * FROM CUSTOMERS LIMIT 10;

-- 6. Products
CREATE OR REPLACE TABLE PRODUCTS AS
SELECT product_id, product_name, category, brand, unit_price, updated_at
FROM RAW.PRODUCTS
QUALIFY ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY updated_at DESC) = 1;

-- 7. Raw vs clean
SELECT 'ORDERS' AS table_name, (SELECT COUNT(*) FROM RAW.ORDERS) AS raw_rows, (SELECT COUNT(*) FROM ORDERS) AS clean_rows UNION ALL
SELECT 'ORDER_ITEMS', (SELECT COUNT(*) FROM RAW.ORDER_ITEMS), (SELECT COUNT(*) FROM ORDER_ITEMS) UNION ALL
SELECT 'CUSTOMERS', (SELECT COUNT(*) FROM RAW.CUSTOMERS), (SELECT COUNT(*) FROM CUSTOMERS) UNION ALL
SELECT 'PRODUCTS', (SELECT COUNT(*) FROM RAW.PRODUCTS), (SELECT COUNT(*) FROM PRODUCTS);
