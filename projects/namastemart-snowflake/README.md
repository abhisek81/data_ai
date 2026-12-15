# Namaste Mart: End-to-End Data Engineering Project in Snowflake

Scripts are in [sql/](sql/). For a diagram of how data moves from stage to RAW, CLEAN and MARTS, see [FLOW.md](FLOW.md).

```text
Run the scripts in order, one chapter at a time, in a Snowsight worksheet.
You need a Snowflake account (a free trial works) and the data files
(namastemart_data_files.zip: day1, day2, day3).

When to upload the data files to the stage @NAMASTEMART.RAW.LANDING
(Snowsight > Data > Databases > NAMASTEMART > RAW > Stages > LANDING > + Files):
  * day1 files: after you create the stage in 02_stages.sql
  * day2 files: in chapter 8, before "Day 2 files have landed"
  * day3 files: in chapter 9, before "Day 3 files have landed"

Some steps change data on purpose to demonstrate a feature:
  * 07_scd2.sql moves customer 1007 from Delhi to Bengaluru
  * 10_dynamic_tables.sql cancels order 502984
Run them as written so later results match the video.

Credits: the warehouse is extra-small and auto-suspends after 60 seconds.
09_tasks.sql and 10_dynamic_tables.sql end by suspending the task graph and
the dynamic tables, so nothing keeps running after you finish.
```
