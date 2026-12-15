-- =========================================================
-- Chapter 7: SCD Type 2 customer dimension with MERGE
-- =========================================================
USE SCHEMA NAMASTEMART.MARTS;

-- 1. The dimension keeps history: valid_from, valid_to, is_current
CREATE OR REPLACE TABLE DIM_CUSTOMER (
  customer_key NUMBER AUTOINCREMENT START 1 INCREMENT 1 ORDER,
  customer_id NUMBER, full_name STRING, email STRING, city STRING, state STRING,
  hash_diff NUMBER, valid_from TIMESTAMP_NTZ, valid_to TIMESTAMP_NTZ, is_current BOOLEAN);

-- 2. Source view: the columns we track, plus one hash to compare them
CREATE OR REPLACE VIEW STG_CUSTOMER AS
SELECT customer_id, full_name, email, city, state,
       HASH(full_name, email, city, state) AS hash_diff, updated_at
FROM CLEAN.CUSTOMERS;

-- 3. The SCD2 MERGE: expire the old version, insert the new one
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

SELECT * FROM DIM_CUSTOMER ORDER BY customer_key LIMIT 5;

-- 4. Meera moves from Delhi to Bengaluru
UPDATE CLEAN.CUSTOMERS
SET city = 'Bengaluru', state = 'Karnataka', updated_at = '2026-11-01 14:00:00'
WHERE customer_id = 1007;

-- 5. Run the same MERGE again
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
FROM DIM_CUSTOMER WHERE customer_id = 1007 ORDER BY valid_from;

-- 6. Run it once more: nothing changed, so nothing happens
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

-- 7. Point-in-time join: the city at the time of each order
SELECT f.order_id, f.order_ts, c.city AS city_at_order_time, SUM(f.line_amount) AS order_amount
FROM FACT_SALES f
JOIN DIM_CUSTOMER c
  ON c.customer_id = f.customer_id
 AND f.order_ts >= c.valid_from AND f.order_ts < c.valid_to
WHERE f.customer_id = 1007
GROUP BY f.order_id, f.order_ts, c.city
ORDER BY f.order_ts;
