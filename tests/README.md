================================================================================
 tests/ - data quality checks for the Data Warehouse project
================================================================================

FILES
-----
  quality_checks_bronze.sql   Bronze layer checks (raw data)              15 checks
  quality_checks_silver.sql   Silver layer checks (after cleansing)       31 checks
  quality_checks_gold.sql     Gold layer checks (the star schema)         17 checks
  run_tests.sql               runs all three in order and returns one summary
  README.txt                  this file

All checks are read-only (SELECT). There is no INSERT, UPDATE or DELETE against
the project tables, and every re-run gives the same result.


HOW TO RUN
----------
Option 1 (everything, one summary):

  In SSMS:
    1. Open tests/run_tests.sql
    2. From the Query menu choose SQLCMD Mode (it must be enabled, because the
       file uses the :r command to run the three check files)
    3. F5

  From the command line (inside the tests folder):
    sqlcmd -S . -d DataWarehouse -i run_tests.sql

  If you get an error that a file was not found, replace the line
  ":r quality_checks_bronze.sql" with the full path to the file.

Option 2 (one layer at a time):
  Open any of the three files and run it on its own. Each file is independent,
  returns its own result table, and creates the results temp table itself if it
  does not exist.

Option 3 (without SQLCMD Mode):
  Run the three files in order in the same query window (Bronze, then Silver,
  then Gold), then run the last block of run_tests.sql (from the SELECT that
  starts with COUNT(*) AS total_checks to the end of that block).


OUTPUT SHAPE
------------
Every check returns one row:

  check_id     check code (BRZ-01 / SLV-14 / GLD-10 ...)
  check_name   what the check verifies, in plain English
  failed_rows  number of rows that failed the check. Expected value is always 0
  status       PASS or FAIL

  Note: in the aggregate checks (the duplicate checks, for example), failed_rows
  is the number of duplicated keys found, not the number of rows. Either way
  the number must be 0.

At the end of run_tests.sql:
  total_checks / passed_checks / failed_checks / failed_check_names
  The last column holds the names of all failed checks in one cell.


WHAT THE CHECKS COVER
---------------------
Bronze (15 checks) - did the data land intact?
  BRZ-01  all six source tables have data
  BRZ-02  crm_cust_info: no NULL or empty cst_key
  BRZ-03  crm_cust_info: cst_key not shared by different customers
  BRZ-04  crm_cust_info: no duplicate (cst_id + cst_create_date)
  BRZ-05  crm_prd_info: no NULL or empty prd_id / prd_key / prd_nm
  BRZ-06  crm_prd_info: no duplicate (prd_key + prd_start_dt)
  BRZ-07  crm_sales_details: no NULL or empty keys
  BRZ-08  crm_sales_details: no fully duplicated rows
  BRZ-09  crm_sales_details: 8-digit date integers inside 1995-2030
  BRZ-10  erp_cust_az12: no NULL or empty cid
  BRZ-11  erp_cust_az12: no duplicate cid
  BRZ-12  erp_loc_a101: no NULL or empty cid
  BRZ-13  erp_loc_a101: no duplicate cid
  BRZ-14  erp_px_cat_g1v2: no NULL or empty id
  BRZ-15  erp_px_cat_g1v2: no duplicate id
  + a profile section (information only, not counted): the number of ugly
    source values that silver.load_silver repairs.

Silver (31 checks) - are the cleansing rules actually applied?
  Customers (SLV-01 to SLV-07): empty cst_id filtered out, deduplicated, no
    customer lost, names trimmed, gender and marital status within the accepted
    values, cst_key present and not duplicated.
  Products (SLV-08 to SLV-14): cat_id and prd_key derived correctly from the
    original key, no empty keys, prd_line within the accepted values, prd_cost
    not NULL and not negative, prd_end_dt not before prd_start_dt, validity
    dates chained with no gaps, and exactly one current version per product.
  Sales (SLV-15 to SLV-21): date columns are DATE, inside a plausible range,
    ship and due dates not before the order, sls_sales = sls_quantity *
    ABS(sls_price), price and revenue positive, no row lost from Bronze.
  ERP (SLV-22 to SLV-27): NAS prefix removed, gender standardised, birthdate
    not in the future, hyphens removed from cid, country standardised, product
    category columns trimmed.
  Orphan keys (SLV-28 to SLV-31): sales find their customer and product, and
    ERP finds its customer in CRM.

Gold (17 checks) - is the star schema sound?
  GLD-01 to GLD-05  dim_customers: surrogate key unique and not NULL, one row
                    per customer, row count matches Silver, gender not NULL.
  GLD-06 to GLD-09  dim_products: surrogate key unique and not NULL, product
                    number unique, and the view exposes current versions only.
  GLD-10 to GLD-17  fact_sales: row count matches Silver (no fan-out), no
                    duplicated rows, no NULL dimension key, no orphan keys in
                    either direction, revenue and quantity match Silver, and no
                    date in the future.


HOW TO READ A FAILURE
---------------------
The first question is always: is the problem in the code or in the data?

  A failure in Bronze
    = a problem in the raw load itself.
      empty table          -> the source file did not arrive, or BULK INSERT failed.
      duplicated key       -> the same file was loaded twice, or the source has
                              duplicates.
      fully duplicated row -> a duplicate load (most likely).
    The ugly values (date = 0, odd gender, negative price) do not show up here
    as failures, because they genuinely exist in the source and the Silver layer
    is what handles them.

  A failure in Silver
    = a pipeline defect: a loader rule is not doing what it should.
      Example: SLV-05 fails -> a gender value in Silver is outside
      Male/Female/n/a, meaning the CASE WHEN did not catch it or a value was not
      trimmed.
      Example: SLV-14 fails -> a product has more than one current version, and
      that will cause fan-out in gold.fact_sales (GLD-10 will fail as well).

  A failure in Gold
    = the star schema is broken, and the reports will show wrong numbers.
      GLD-10 + GLD-16 together -> fan-out: a fact row was duplicated because of
                                  a duplicate in a dimension. Check SLV-14 and
                                  GLD-08.
      GLD-12 / GLD-13          -> a fact row found no dimension row, which means
                                  an orphan key (see SLV-28 and SLV-29).
      GLD-16 on its own        -> the numbers changed while the row count did
                                  not: look at type conversion, or at a row that
                                  was modified wrongly.

EXPECTED CASES (know these before you call a check a bug)
--------------------------------------------------------
1. SLV-18 (revenue = quantity * price)
   If it fails on a small number of rows, the cause is usually that sls_price in
   the source was NULL or negative. The loader derives the price with integer
   division (INT / INT), so for example 100 / 3 = 33 and therefore 3 * 33 = 99,
   not 100. That is a limit of the repair rule itself (both columns are INT), not
   bad data. The profile section at the end of quality_checks_silver.sql tells
   you exactly how many rows failed for this reason
   (reconciled_fail_from_price_repair). The right fix: make sls_price and
   sls_sales DECIMAL(10,2).

2. BRZ-04 (duplicate cst_id + cst_create_date)
   If it fails, a customer is duplicated with exactly the same creation date.
   The dedup ordered by cst_create_date DESC will pick one of the two rows at
   random, and the result can change between runs. The fix: add a column to the
   ROW_NUMBER ordering that breaks the tie.

3. SLV-27 (product category columns trimmed)
   The loader copies cat / subcat / maintenance from Bronze to Silver with no
   TRIM and no NULL handling. If it fails, that is a defect in the loader (one
   missing line), not a source-data problem.

4. SLV-17 (ship or due date before the order date)
   The loader does not repair this sequence, so if it fails the row arrived
   wrong from the source and reached Gold as it is.

5. Customers and products with no sales, and customers with no country or
   birthdate: these are not failures, they appear in the profile section at the
   end of quality_checks_gold.sql.

6. SLV-16 (date range)
   The upper bound is checked on the order and ship dates only, because the due
   date can legitimately be in the future.


OPTIONAL SECTION
----------------
The end of each file has an optional, commented-out section (it does not run).
It holds rules worth adding that are not in his current scripts - trimming
product names, the gender conflict between CRM and ERP, and converting sales
prices to DECIMAL. Uncomment them if you want to enable them.


REQUIREMENTS
------------
  - The DataWarehouse database exists, with the schemas bronze, silver, gold.
  - The six bronze tables are loaded (bronze.load_bronze or BULK INSERT).
  - The six silver tables are loaded with EXEC silver.load_silver.
  - The three gold views exist (gold_ddl.sql).
  - SQL Server 2017 or later (the checks use STRING_AGG and TRIM).
  - Read permission on the tables and views, and write permission on tempdb only.
