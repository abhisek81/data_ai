-- =========================================================
-- Chapter 3: Load RAW (bronze) with COPY INTO
-- =========================================================
USE ROLE DE_ROLE;
USE WAREHOUSE NAMASTE_WH;
USE SCHEMA NAMASTEMART.RAW;

-- 1. Raw tables mirror the files exactly
CREATE OR REPLACE TABLE CUSTOMERS (
  customer_id NUMBER, first_name STRING, last_name STRING, email STRING, phone STRING,
  city STRING, state STRING, signup_date DATE, updated_at TIMESTAMP_NTZ);

CREATE OR REPLACE TABLE PRODUCTS (
  product_id NUMBER, product_name STRING, category STRING, brand STRING,
  unit_price NUMBER(10,2), updated_at TIMESTAMP_NTZ);

CREATE OR REPLACE TABLE ORDERS (
  order_id NUMBER, customer_id NUMBER, order_ts TIMESTAMP_NTZ, status STRING,
  payment_method STRING, shipping_city STRING, updated_at TIMESTAMP_NTZ);

CREATE OR REPLACE TABLE ORDER_ITEMS (
  order_item_id NUMBER, order_id NUMBER, product_id NUMBER, quantity NUMBER,
  unit_price NUMBER(10,2), discount_pct NUMBER);

CREATE OR REPLACE TABLE EVENTS (v VARIANT);

-- 2. Load customers and products
COPY INTO CUSTOMERS FROM @LANDING PATTERN = '.*customers_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');
COPY INTO PRODUCTS  FROM @LANDING PATTERN = '.*products_.*[.]csv'  FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');

-- 3. Orders: the default is to stop on the first bad row
COPY INTO ORDERS FROM @LANDING PATTERN = '.*orders_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF');

-- 4. Keep the good rows, skip the bad ones
COPY INTO ORDERS FROM @LANDING PATTERN = '.*orders_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF')
  ON_ERROR = CONTINUE;

-- 5. Which rows were rejected, and why?
SELECT * FROM TABLE(VALIDATE(ORDERS, JOB_ID => '_last'));

-- 6. Run it again: nothing happens, Snowflake remembers loaded files
COPY INTO ORDERS FROM @LANDING PATTERN = '.*orders_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF')
  ON_ERROR = CONTINUE;

-- 7. Order items and the JSON events
COPY INTO ORDER_ITEMS FROM @LANDING PATTERN = '.*order_items_.*[.]csv' FILE_FORMAT = (FORMAT_NAME = 'CSV_FF')
  ON_ERROR = CONTINUE;
COPY INTO EVENTS FROM @LANDING PATTERN = '.*events_.*[.]json' FILE_FORMAT = (FORMAT_NAME = 'JSON_FF');

-- 8. Load audit: every file, rows loaded, errors
SELECT file_name, table_name, status, row_count, row_parsed, error_count, first_error_message
FROM TABLE(INFORMATION_SCHEMA.COPY_HISTORY(TABLE_NAME => 'ORDERS', START_TIME => DATEADD(HOUR, -1, CURRENT_TIMESTAMP())));

-- 9. Row counts per raw table
SELECT 'CUSTOMERS' AS table_name, COUNT(*) AS row_count FROM CUSTOMERS UNION ALL
SELECT 'PRODUCTS', COUNT(*) FROM PRODUCTS UNION ALL
SELECT 'ORDERS', COUNT(*) FROM ORDERS UNION ALL
SELECT 'ORDER_ITEMS', COUNT(*) FROM ORDER_ITEMS UNION ALL
SELECT 'EVENTS', COUNT(*) FROM EVENTS;
