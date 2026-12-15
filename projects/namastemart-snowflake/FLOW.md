# Namaste Mart pipeline: high-level flow

Source files land in a Snowflake stage, get copied as-is into **RAW** (bronze), are deduplicated and typed in **CLEAN** (silver), and are modelled as a star schema in **MARTS** (gold) for reporting. After the first full build, Streams load only what is new, and a Task DAG runs the whole thing every day.

```mermaid
flowchart LR
    SRC["Source files<br/>customers, products, orders,<br/>order_items (CSV)<br/>events (JSON)"]

    subgraph RAW["RAW (bronze)"]
        STG["@LANDING stage<br/>+ CSV_FF / JSON_FF"]
        RT["CUSTOMERS, PRODUCTS,<br/>ORDERS, ORDER_ITEMS,<br/>EVENTS (VARIANT)"]
        STR["Streams<br/>(new rows only)"]
    end

    subgraph CLEAN["CLEAN (silver)"]
        CT["ORDERS, ORDER_ITEMS (+ line_amount),<br/>CUSTOMERS (+ full_name), PRODUCTS"]
        CE["EVENTS, EVENT_ITEMS<br/>(JSON flattened)"]
    end

    subgraph MARTS["MARTS (gold)"]
        DD["DIM_DATE"]
        DP["DIM_PRODUCT (SCD1)"]
        DC["DIM_CUSTOMER (SCD2)"]
        FS["FACT_SALES<br/>(one row per order line)"]
        DT["Dynamic table<br/>DT_DAILY_CATEGORY_SALES"]
        DQ["DQ_CHECKS view<br/>+ email masking"]
    end

    BI["Reports<br/>revenue, categories,<br/>top customers, conversion"]

    SRC -->|upload| STG
    STG -->|COPY INTO| RT
    RT --> STR
    RT -->|"first load: dedup (QUALIFY)"| CT
    RT -->|"FLATTEN, TRY_TO_NUMBER"| CE
    STR -->|"daily: MERGE / INSERT"| CT
    STR --> CE
    CT --> DP
    CT -->|"MERGE with hash_diff"| DC
    CT -->|"join orders + items"| FS
    DD --- FS
    DP --- FS
    DC --- FS
    CT --> DT
    FS --> DQ
    FS --> BI
    DT --> BI
    CE --> BI
```

## Step by step

| # | Script | Layer | What it does |
|---|---|---|---|
| 1 | `01_setup.sql` | Setup | Creates `DE_ROLE`, an extra-small warehouse with a 10-credit monthly cap, the `NAMASTEMART` database and the `RAW`, `CLEAN` and `MARTS` schemas. |
| 2 | `02_stages.sql` | Stage | Creates the CSV and JSON file formats and the internal stage `@LANDING`. You upload the day 1 files here, then preview them with plain `SELECT`s before loading. |
| 3 | `03_load_raw.sql` | Stage → RAW | Creates raw tables that mirror the files exactly (events go into one `VARIANT` column). Runs `COPY INTO` with `ON_ERROR = CONTINUE`, shows the rejected rows with `VALIDATE`, and shows that re-running `COPY` skips files already loaded. |
| 4 | `04_semi_structured.sql` | RAW → CLEAN | Parses the JSON events into `CLEAN.EVENTS` and flattens each event's items array into `CLEAN.EVENT_ITEMS`. `TRY_TO_NUMBER` turns a bad quantity into NULL instead of failing the load. |
| 5 | `05_clean.sql` | RAW → CLEAN | Keeps the latest version of each order, customer and product (`QUALIFY ROW_NUMBER()`), computes `line_amount` after discount, and adds `full_name` and `email_domain`. |
| 6 | `06_star_schema.sql` | CLEAN → MARTS | Generates `DIM_DATE`, builds `DIM_PRODUCT`, and builds `FACT_SALES` by joining order items to orders. |
| 7 | `07_scd2.sql` | CLEAN → MARTS | Builds `DIM_CUSTOMER` as SCD Type 2: a `hash_diff` detects a change, then a `MERGE` closes the old row and inserts a new one. Demo: customer 1007 moves from Delhi to Bengaluru. |
| 8 | `08_incremental.sql` | RAW → CLEAN → MARTS | Adds append-only Streams on the raw tables. Day 2 files are loaded, and only the new rows are merged into CLEAN. Then it refreshes the dimensions (SCD2 customers, SCD1 product prices) and rebuilds `FACT_SALES`. |
| 9 | `09_tasks.sql` | Orchestration | Automates step 8 as a Task DAG that runs daily at 6 AM IST (see below). Day 3 files are loaded through it. |
| 10 | `10_dynamic_tables.sql` | CLEAN → MARTS | `DT_DAILY_CATEGORY_SALES` (and `DT_EVENT_ITEMS`) refresh on their own within a 1-hour lag, with no streams or tasks. Demo: a late cancellation flows through after a refresh. |
| 11 | `11_quality_security.sql` | Governance | A `DQ_CHECKS` view counts rule failures (orphans, duplicates, bad emails, fact out of sync). Adds an analyst role and an email masking policy on `DIM_CUSTOMER`. |
| 12 | `12_serve.sql` | Consumption | Business queries: daily revenue and day-over-day change, category share, top customers, payment cancellation rate, website conversion, repeat customers. |

## Daily automation (Task DAG, script 09)

```mermaid
flowchart LR
    A["T_LOAD_RAW<br/>COPY new files<br/>(6 AM IST)"] --> B["T_CLEAN_SALES<br/>orders, items, events<br/>from streams"]
    A --> C["T_CLEAN_MASTER<br/>customers, products<br/>from streams"]
    C --> D["T_DIMENSIONS<br/>DIM_CUSTOMER (SCD2)<br/>DIM_PRODUCT (SCD1)"]
    B --> E["T_FACT_SALES<br/>rebuild fact"]
    D --> E
```

Sales and master data are cleaned in parallel. The fact table waits for both branches, so it never joins to dimensions that haven't been updated yet.
