-- =========================================================
-- Chapter 8: Incremental loads with Streams
-- =========================================================
USE SCHEMA NAMASTEMART.RAW;

-- 1. A stream records every new row that lands in its table
CREATE OR REPLACE STREAM ORDERS_STREAM ON TABLE ORDERS APPEND_ONLY = TRUE;
CREATE OR REPLACE STREAM ORDER_ITEMS_STREAM ON TABLE ORDER_ITEMS APPEND_ONLY = TRUE;
CREATE OR REPLACE STREAM CUSTOMERS_STREAM ON TABLE CUSTOMERS APPEND_ONLY = TRUE;
CREATE OR REPLACE STREAM PRODUCTS_STREAM ON TABLE PRODUCTS APPEND_ONLY = TRUE;
CREATE OR REPLACE STREAM EVENTS_STREAM ON TABLE EVENTS APPEND_ONLY = TRUE;

SELECT SYSTEM$STREAM_HAS_DATA('ORDERS_STREAM') AS has_data;
SELECT COUNT(*) AS rows_in_stream FROM ORDERS_STREAM;

-- 2. Day 2 files have landed
LIST @LANDING;

-- 3. The same COPY commands: only the new files are loaded
COPY INTO CUSTOMERS FROM @LANDING PATTERN = '.*customers_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');
COPY INTO PRODUCTS FROM @LANDING PATTERN = '.*products_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');
COPY INTO ORDERS FROM @LANDING PATTERN = '.*orders_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF')
  ON_ERROR = CONTINUE;
COPY INTO ORDER_ITEMS FROM @LANDING PATTERN = '.*order_items_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF')
  ON_ERROR = CONTINUE;
COPY INTO EVENTS FROM @LANDING PATTERN = '.*events_.*[.]json' FILE_FORMAT = (FORMAT_NAME = 'JSON_FF');

-- 4. What is waiting in the streams?
SELECT 'ORDERS_STREAM' AS stream_name, COUNT(*) AS new_rows FROM ORDERS_STREAM UNION ALL
SELECT 'ORDER_ITEMS_STREAM', COUNT(*) FROM ORDER_ITEMS_STREAM UNION ALL
SELECT 'CUSTOMERS_STREAM', COUNT(*) FROM CUSTOMERS_STREAM UNION ALL
SELECT 'PRODUCTS_STREAM', COUNT(*) FROM PRODUCTS_STREAM UNION ALL
SELECT 'EVENTS_STREAM', COUNT(*) FROM EVENTS_STREAM;

SELECT order_id, status, updated_at, METADATA$ACTION, METADATA$ISUPDATE
FROM ORDERS_STREAM
LIMIT 10;

SELECT status, COUNT(*) AS rows_in_stream
FROM ORDERS_STREAM
GROUP BY status
ORDER BY rows_in_stream DESC;

-- 5. MERGE the stream into CLEAN: new orders are inserted, status changes are updated
MERGE INTO NAMASTEMART.CLEAN.ORDERS t
USING (
  SELECT order_id, customer_id, order_ts, order_ts::DATE AS order_date,
         status, payment_method, shipping_city, updated_at
  FROM ORDERS_STREAM
  QUALIFY ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1
) s
ON t.order_id = s.order_id
WHEN MATCHED AND s.updated_at > t.updated_at THEN
  UPDATE SET status = s.status, updated_at = s.updated_at
WHEN NOT MATCHED THEN
  INSERT (order_id, customer_id, order_ts, order_date, status, payment_method, shipping_city, updated_at)
  VALUES (s.order_id, s.customer_id, s.order_ts, s.order_date, s.status, s.payment_method, s.shipping_city, s.updated_at);

-- 6. Reading a stream inside DML moves it forward: it is empty again
SELECT COUNT(*) AS rows_in_stream FROM ORDERS_STREAM;

-- 7. The other streams
MERGE INTO NAMASTEMART.CLEAN.CUSTOMERS t
USING (
  SELECT customer_id, first_name, last_name, first_name || ' ' || last_name AS full_name,
         LOWER(email) AS email, SPLIT_PART(email, '@', 2) AS email_domain,
         phone, city, state, signup_date, updated_at
  FROM CUSTOMERS_STREAM
  QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1
) s
ON t.customer_id = s.customer_id
WHEN MATCHED AND s.updated_at > t.updated_at THEN
  UPDATE SET email = s.email, email_domain = s.email_domain, phone = s.phone,
             city = s.city, state = s.state, updated_at = s.updated_at
WHEN NOT MATCHED THEN
  INSERT VALUES (s.customer_id, s.first_name, s.last_name, s.full_name, s.email, s.email_domain,
                 s.phone, s.city, s.state, s.signup_date, s.updated_at);

MERGE INTO NAMASTEMART.CLEAN.PRODUCTS t
USING PRODUCTS_STREAM s
ON t.product_id = s.product_id
WHEN MATCHED AND s.updated_at > t.updated_at THEN
  UPDATE SET unit_price = s.unit_price, updated_at = s.updated_at
WHEN NOT MATCHED THEN
  INSERT VALUES (s.product_id, s.product_name, s.category, s.brand, s.unit_price, s.updated_at);

INSERT INTO NAMASTEMART.CLEAN.ORDER_ITEMS
SELECT order_item_id, order_id, product_id, quantity, unit_price, discount_pct,
       ROUND(quantity * unit_price * (1 - discount_pct / 100), 2)
FROM ORDER_ITEMS_STREAM;

INSERT INTO NAMASTEMART.CLEAN.EVENTS
SELECT v:event_id::STRING, v:event_ts::TIMESTAMP_NTZ, v:event_type::STRING, v:session_id::STRING,
       v:page::STRING, v:user.customer_id::NUMBER, v:user.device.type::STRING,
       v:user.device.os::STRING, v:order_id::NUMBER
FROM EVENTS_STREAM;

SELECT status, COUNT(*) AS orders
FROM NAMASTEMART.CLEAN.ORDERS
GROUP BY status
ORDER BY orders DESC;

-- 8. Marts: the same SCD2 MERGE now sees real changes
USE SCHEMA NAMASTEMART.MARTS;

MERGE INTO DIM_CUSTOMER d
USING (
  SELECT s.customer_id AS merge_key, s.* FROM STG_CUSTOMER s
  UNION ALL
  SELECT NULL AS merge_key, s.* FROM STG_CUSTOMER s
  JOIN DIM_CUSTOMER d ON d.customer_id = s.customer_id AND d.is_current AND d.hash_diff <> s.hash_diff
) s
ON d.customer_id = s.merge_key AND d.is_current
WHEN MATCHED AND d.hash_diff <> s.hash_diff THEN
  UPDATE SET valid_to = s.updated_at, is_current = FALSE
WHEN NOT MATCHED THEN
  INSERT (customer_id, full_name, email, city, state, hash_diff, valid_from, valid_to, is_current)
  VALUES (s.customer_id, s.full_name, s.email, s.city, s.state, s.hash_diff, s.updated_at, '9999-12-31', TRUE);

SELECT customer_key, customer_id, full_name, city, valid_from, valid_to, is_current
FROM DIM_CUSTOMER
WHERE customer_id IN (SELECT customer_id FROM DIM_CUSTOMER GROUP BY customer_id HAVING COUNT(*) > 1)
ORDER BY customer_id, valid_from
LIMIT 10;

-- 9. Products are SCD Type 1: just overwrite the price
MERGE INTO DIM_PRODUCT d
USING CLEAN.PRODUCTS p
ON d.product_id = p.product_id
WHEN MATCHED AND d.list_price <> p.unit_price THEN
  UPDATE SET list_price = p.unit_price
WHEN NOT MATCHED THEN
  INSERT VALUES (p.product_id, p.product_name, p.category, p.brand, p.unit_price);

-- 10. Rebuild the fact table and check both days
CREATE OR REPLACE TABLE FACT_SALES AS
SELECT i.order_item_id, i.order_id,
       TO_NUMBER(TO_CHAR(o.order_date, 'YYYYMMDD')) AS date_key,
       o.customer_id, i.product_id, o.order_ts, o.status, o.payment_method,
       i.quantity, i.unit_price, i.discount_pct, i.line_amount
FROM CLEAN.ORDER_ITEMS i
JOIN CLEAN.ORDERS o ON o.order_id = i.order_id;

SELECT d.full_date, COUNT(DISTINCT f.order_id) AS orders, SUM(f.line_amount) AS revenue
FROM FACT_SALES f
JOIN DIM_DATE d ON d.date_key = f.date_key
WHERE f.status <> 'CANCELLED'
GROUP BY d.full_date
ORDER BY d.full_date;
