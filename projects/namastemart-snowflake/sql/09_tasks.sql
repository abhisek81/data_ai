-- =========================================================
-- Chapter 9: Automate the pipeline with a Task DAG
-- =========================================================
USE SCHEMA NAMASTEMART.RAW;

-- 1. Root task: every morning at 6 AM IST, load whatever files have landed
CREATE OR REPLACE TASK T_LOAD_RAW
  WAREHOUSE = NAMASTE_WH
  SCHEDULE = 'USING CRON 0 6 * * * Asia/Kolkata'
AS
EXECUTE IMMEDIATE $$
BEGIN
  COPY INTO CUSTOMERS FROM @LANDING PATTERN = '.*customers_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');
  COPY INTO PRODUCTS FROM @LANDING PATTERN = '.*products_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');
  COPY INTO ORDERS FROM @LANDING PATTERN = '.*orders_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF') ON_ERROR = CONTINUE;
  COPY INTO ORDER_ITEMS FROM @LANDING PATTERN = '.*order_items_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF') ON_ERROR = CONTINUE;
  COPY INTO EVENTS FROM @LANDING PATTERN = '.*events_.*[.]json' FILE_FORMAT = (FORMAT_NAME = 'JSON_FF');
END;
$$;

-- 2. Two CLEAN tasks run in parallel after the load
CREATE OR REPLACE TASK T_CLEAN_SALES
  WAREHOUSE = NAMASTE_WH
  AFTER T_LOAD_RAW
AS
EXECUTE IMMEDIATE $$
BEGIN
  MERGE INTO CLEAN.ORDERS t
  USING (SELECT order_id, customer_id, order_ts, order_ts::DATE AS order_date, status, payment_method, shipping_city, updated_at
         FROM ORDERS_STREAM
         QUALIFY ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY updated_at DESC) = 1) s
  ON t.order_id = s.order_id
  WHEN MATCHED AND s.updated_at > t.updated_at THEN UPDATE SET status = s.status, updated_at = s.updated_at
  WHEN NOT MATCHED THEN INSERT (order_id, customer_id, order_ts, order_date, status, payment_method, shipping_city, updated_at)
    VALUES (s.order_id, s.customer_id, s.order_ts, s.order_date, s.status, s.payment_method, s.shipping_city, s.updated_at);
  INSERT INTO CLEAN.ORDER_ITEMS
  SELECT order_item_id, order_id, product_id, quantity, unit_price, discount_pct,
         ROUND(quantity * unit_price * (1 - discount_pct / 100), 2)
  FROM ORDER_ITEMS_STREAM;
  INSERT INTO CLEAN.EVENTS
  SELECT v:event_id::STRING, v:event_ts::TIMESTAMP_NTZ, v:event_type::STRING, v:session_id::STRING, v:page::STRING,
         v:user.customer_id::NUMBER, v:user.device.type::STRING, v:user.device.os::STRING, v:order_id::NUMBER
  FROM EVENTS_STREAM;
END;
$$;

CREATE OR REPLACE TASK T_CLEAN_MASTER
  WAREHOUSE = NAMASTE_WH
  AFTER T_LOAD_RAW
AS
EXECUTE IMMEDIATE $$
BEGIN
  MERGE INTO CLEAN.CUSTOMERS t
  USING (SELECT customer_id, first_name, last_name, first_name || ' ' || last_name AS full_name,
                LOWER(email) AS email, SPLIT_PART(email, '@', 2) AS email_domain, phone, city, state, signup_date, updated_at
         FROM CUSTOMERS_STREAM
         QUALIFY ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY updated_at DESC) = 1) s
  ON t.customer_id = s.customer_id
  WHEN MATCHED AND s.updated_at > t.updated_at THEN UPDATE SET email = s.email, email_domain = s.email_domain,
    phone = s.phone, city = s.city, state = s.state, updated_at = s.updated_at
  WHEN NOT MATCHED THEN INSERT VALUES (s.customer_id, s.first_name, s.last_name, s.full_name, s.email, s.email_domain,
    s.phone, s.city, s.state, s.signup_date, s.updated_at);
  MERGE INTO CLEAN.PRODUCTS t
  USING PRODUCTS_STREAM s
  ON t.product_id = s.product_id
  WHEN MATCHED AND s.updated_at > t.updated_at THEN UPDATE SET unit_price = s.unit_price, updated_at = s.updated_at
  WHEN NOT MATCHED THEN INSERT VALUES (s.product_id, s.product_name, s.category, s.brand, s.unit_price, s.updated_at);
END;
$$;

-- 3. Dimensions wait for the master data
CREATE OR REPLACE TASK T_DIMENSIONS
  WAREHOUSE = NAMASTE_WH
  AFTER T_CLEAN_MASTER
AS
EXECUTE IMMEDIATE $$
BEGIN
  MERGE INTO MARTS.DIM_CUSTOMER d
  USING (SELECT s.customer_id AS merge_key, s.* FROM MARTS.STG_CUSTOMER s
         UNION ALL
         SELECT NULL AS merge_key, s.* FROM MARTS.STG_CUSTOMER s
         JOIN MARTS.DIM_CUSTOMER d ON d.customer_id = s.customer_id AND d.is_current AND d.hash_diff <> s.hash_diff) s
  ON d.customer_id = s.merge_key AND d.is_current
  WHEN MATCHED AND d.hash_diff <> s.hash_diff THEN UPDATE SET valid_to = s.updated_at, is_current = FALSE
  WHEN NOT MATCHED THEN INSERT (customer_id, full_name, email, city, state, hash_diff, valid_from, valid_to, is_current)
    VALUES (s.customer_id, s.full_name, s.email, s.city, s.state, s.hash_diff, s.updated_at, '9999-12-31', TRUE);
  MERGE INTO MARTS.DIM_PRODUCT d
  USING CLEAN.PRODUCTS p
  ON d.product_id = p.product_id
  WHEN MATCHED AND d.list_price <> p.unit_price THEN UPDATE SET list_price = p.unit_price
  WHEN NOT MATCHED THEN INSERT VALUES (p.product_id, p.product_name, p.category, p.brand, p.unit_price);
END;
$$;

-- 4. The fact table waits for BOTH branches
CREATE OR REPLACE TASK T_FACT_SALES
  WAREHOUSE = NAMASTE_WH
  AFTER T_CLEAN_SALES, T_DIMENSIONS
AS
CREATE OR REPLACE TABLE MARTS.FACT_SALES AS
SELECT i.order_item_id, i.order_id, TO_NUMBER(TO_CHAR(o.order_date, 'YYYYMMDD')) AS date_key,
       o.customer_id, i.product_id, o.order_ts, o.status, o.payment_method,
       i.quantity, i.unit_price, i.discount_pct, i.line_amount
FROM CLEAN.ORDER_ITEMS i
JOIN CLEAN.ORDERS o ON o.order_id = i.order_id;

-- 5. Tasks are created suspended
SHOW TASKS ->> SELECT "name", "state", "schedule", "predecessors" FROM $1;

-- 6. Resume the whole graph
SELECT SYSTEM$TASK_DEPENDENTS_ENABLE('T_LOAD_RAW');

-- 7. Day 3 files have landed
LIST @LANDING;

-- 8. Run the graph now instead of waiting for 6 AM
EXECUTE TASK T_LOAD_RAW;

-- 9. Watch it run (shown in India time for this session)
ALTER SESSION SET TIMEZONE = 'Asia/Kolkata';

SELECT name, state, scheduled_time, completed_time,
       DATEDIFF(MILLISECOND, query_start_time, completed_time) / 1000 AS seconds
FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY(SCHEDULED_TIME_RANGE_START => DATEADD(HOUR, -1, CURRENT_TIMESTAMP())))
WHERE database_name = 'NAMASTEMART'
ORDER BY scheduled_time, name;

-- 10. Three days in the fact table
SELECT d.full_date, COUNT(DISTINCT f.order_id) AS orders, SUM(f.line_amount) AS revenue
FROM MARTS.FACT_SALES f
JOIN MARTS.DIM_DATE d ON d.date_key = f.date_key
WHERE f.status <> 'CANCELLED'
GROUP BY d.full_date
ORDER BY d.full_date;

SELECT status, COUNT(*) AS orders
FROM CLEAN.ORDERS
GROUP BY status
ORDER BY orders DESC;

-- 11. Pause the schedule (resume it when you go live)
ALTER TASK T_LOAD_RAW SUSPEND;
