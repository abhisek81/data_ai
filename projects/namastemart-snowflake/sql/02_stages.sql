-- =========================================================
-- Chapter 2: Stages & file formats — land the files, look before you load
-- =========================================================
USE ROLE DE_ROLE;
USE WAREHOUSE NAMASTE_WH;
USE SCHEMA NAMASTEMART.RAW;

-- 1. File formats: how to read our CSV and JSON files
CREATE OR REPLACE FILE FORMAT CSV_FF
  TYPE = CSV
  SKIP_HEADER = 1
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  NULL_IF = ('', 'NULL')
  EMPTY_FIELD_AS_NULL = TRUE;

CREATE OR REPLACE FILE FORMAT JSON_FF
  TYPE = JSON;

-- 2. An internal stage: the landing zone for source files
CREATE OR REPLACE STAGE LANDING
  DIRECTORY = (ENABLE = TRUE)
  COMMENT = 'Daily drops from the NamasteMart source systems';

-- (upload the day 1 files into @LANDING with Snowsight: + Files)

-- 3. What landed?
LIST @LANDING;

-- 4. Query a file directly, before loading anything
SELECT $1, $2, $3, $4, $5, $6, $7
FROM @LANDING/orders_20261101.csv (FILE_FORMAT => 'CSV_FF')
LIMIT 10;

-- 5. File metadata: which file and which line every row came from
SELECT METADATA$FILENAME AS file_name,
       METADATA$FILE_ROW_NUMBER AS line_no,
       $1 AS order_id, $3 AS order_ts, $4 AS status
FROM @LANDING (FILE_FORMAT => 'CSV_FF', PATTERN => '.*orders_.*[.]csv')
LIMIT 10;

-- 6. Profile a file before loading: rows per status
SELECT $4 AS status, COUNT(*) AS row_count
FROM @LANDING/orders_20261101.csv (FILE_FORMAT => 'CSV_FF')
GROUP BY $4
ORDER BY row_count DESC;

-- 7. JSON files too: every line becomes one VARIANT value
SELECT $1
FROM @LANDING/events_20261101.json (FILE_FORMAT => 'JSON_FF')
LIMIT 5;
