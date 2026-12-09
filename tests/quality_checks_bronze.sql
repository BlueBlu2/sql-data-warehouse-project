/* ============================================================================
   tests/quality_checks_bronze.sql
   Bronze layer checks (raw data exactly as it landed from the source systems)
   ----------------------------------------------------------------------------
   Purpose: confirm the data landed intact and that the load itself has no
            problems (empty tables, duplicate keys, NULL keys, fully
            duplicated rows).
   Important note:
            The "ugly" values that silver.load_silver repairs (date = 0,
            unknown gender, negative price, birthdate in the future) are NOT
            counted here as FAIL. They are source-data problems handled by the
            Silver layer, and they show up as counts in the profile section at
            the end of this file, for information only.
            Any FAIL in this file = a problem in the load itself.
   How to run: standalone, or through tests/run_tests.sql
   ============================================================================ */

SET NOCOUNT ON;
GO

/* Results table shared by the three files (session-level temp table) */
IF OBJECT_ID('tempdb..#test_results') IS NULL
BEGIN
    CREATE TABLE #test_results (
        check_group VARCHAR(10)   NOT NULL,   -- Bronze / Silver / Gold
        check_id    VARCHAR(20)   NOT NULL,   -- check code
        check_name  NVARCHAR(200) NOT NULL,   -- check name as it appears in the output
        failed_rows INT           NOT NULL,   -- failing rows (expected 0)
        status      VARCHAR(4)    NOT NULL    -- PASS / FAIL
    );
END;
GO

/* Clear old Bronze results so the file can be run more than once */
DELETE FROM #test_results WHERE check_group = 'Bronze';
GO

/* ----------------------------------------------------------------------------
   BRZ-01: all six source tables have data
   If a table is empty, every other check on it is meaningless
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-01', N'All six source tables have data (none empty)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
          SELECT 'bronze.crm_cust_info'     AS table_name, COUNT_BIG(*) AS row_count FROM bronze.crm_cust_info
    UNION ALL SELECT 'bronze.crm_prd_info',      COUNT_BIG(*) FROM bronze.crm_prd_info
    UNION ALL SELECT 'bronze.crm_sales_details', COUNT_BIG(*) FROM bronze.crm_sales_details
    UNION ALL SELECT 'bronze.erp_cust_az12',     COUNT_BIG(*) FROM bronze.erp_cust_az12
    UNION ALL SELECT 'bronze.erp_loc_a101',      COUNT_BIG(*) FROM bronze.erp_loc_a101
    UNION ALL SELECT 'bronze.erp_px_cat_g1v2',   COUNT_BIG(*) FROM bronze.erp_px_cat_g1v2
) AS t
WHERE t.row_count = 0;
GO

/* ----------------------------------------------------------------------------
   BRZ-02: NULL or empty customer keys (cst_key)
   The loader filters the empty cst_id only, not cst_key
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-02', N'crm_cust_info: no NULL or empty cst_key', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.crm_cust_info
WHERE cst_key IS NULL OR LTRIM(RTRIM(cst_key)) = '';
GO

/* ----------------------------------------------------------------------------
   BRZ-03: the same cst_key used by more than one different customer
   Duplicates inside the same cst_id (a duplicated customer row) are not
   counted here, because the Silver dedup rule removes those anyway
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-03', N'crm_cust_info: cst_key not shared by different customers', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT cst_key
    FROM bronze.crm_cust_info
    WHERE cst_key IS NOT NULL
    GROUP BY cst_key
    HAVING COUNT(DISTINCT cst_id) > 1
) AS d;
GO

/* ----------------------------------------------------------------------------
   BRZ-04: the same customer with the same creation date duplicated
   This is the gap in his dedup rule: ROW_NUMBER ordered by cst_create_date
   cannot pick a winner when both dates are equal
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-04', N'crm_cust_info: no duplicate (cst_id + cst_create_date) that makes dedup non-deterministic', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT cst_id, cst_create_date
    FROM bronze.crm_cust_info
    WHERE cst_id IS NOT NULL
    GROUP BY cst_id, cst_create_date
    HAVING COUNT(*) > 1
) AS d;
GO

/* ----------------------------------------------------------------------------
   BRZ-05: NULL product keys in the source
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-05', N'crm_prd_info: no NULL or empty prd_id / prd_key / prd_nm', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.crm_prd_info
WHERE prd_id IS NULL
   OR prd_key IS NULL OR LTRIM(RTRIM(prd_key)) = ''
   OR prd_nm  IS NULL OR LTRIM(RTRIM(prd_nm))  = '';
GO

/* ----------------------------------------------------------------------------
   BRZ-06: the same product with the same start date duplicated
   A product takes more than one row (versions), so unique = (prd_key + prd_start_dt)
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-06', N'crm_prd_info: no duplicate (prd_key + prd_start_dt)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT prd_key, prd_start_dt
    FROM bronze.crm_prd_info
    GROUP BY prd_key, prd_start_dt
    HAVING COUNT(*) > 1
) AS d;
GO

/* ----------------------------------------------------------------------------
   BRZ-07: NULL sales keys
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-07', N'crm_sales_details: no NULL or empty sls_ord_num / sls_prd_key / sls_cust_id', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.crm_sales_details
WHERE sls_ord_num IS NULL OR LTRIM(RTRIM(sls_ord_num)) = ''
   OR sls_prd_key IS NULL OR LTRIM(RTRIM(sls_prd_key)) = ''
   OR sls_cust_id IS NULL;
GO

/* ----------------------------------------------------------------------------
   BRZ-08: fully duplicated sales rows (the same file loaded twice)
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-08', N'crm_sales_details: no fully duplicated rows', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT sls_ord_num, sls_prd_key, sls_cust_id,
           sls_order_dt, sls_ship_dt, sls_due_dt,
           sls_sales, sls_quantity, sls_price
    FROM bronze.crm_sales_details
    GROUP BY sls_ord_num, sls_prd_key, sls_cust_id,
             sls_order_dt, sls_ship_dt, sls_due_dt,
             sls_sales, sls_quantity, sls_price
    HAVING COUNT(*) > 1
) AS d;
GO

/* ----------------------------------------------------------------------------
   BRZ-09: sales dates stored as integers but outside a plausible range
   The loader only repairs (<= 0) or (length <> 8). Any 8-digit number
   outside 1995-2030 becomes a wrong date in Silver with nobody noticing
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-09', N'crm_sales_details: 8-digit date integers inside the 1995-2030 range', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.crm_sales_details
WHERE (LEN(sls_order_dt) = 8 AND (sls_order_dt < 19950101 OR sls_order_dt > 20300101))
   OR (LEN(sls_ship_dt)  = 8 AND (sls_ship_dt  < 19950101 OR sls_ship_dt  > 20300101))
   OR (LEN(sls_due_dt)   = 8 AND (sls_due_dt   < 19950101 OR sls_due_dt   > 20300101));
GO

/* ----------------------------------------------------------------------------
   BRZ-10 / BRZ-11: customer keys in the ERP demographics table (cid)
   ---------------------------------------------------------------------------- */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-10', N'erp_cust_az12: no NULL or empty cid', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.erp_cust_az12
WHERE cid IS NULL OR LTRIM(RTRIM(cid)) = '';
GO

INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-11', N'erp_cust_az12: no duplicate cid', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT cid
    FROM bronze.erp_cust_az12
    WHERE cid IS NOT NULL
    GROUP BY cid
    HAVING COUNT(*) > 1
) AS d;
GO

INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-12', N'erp_loc_a101: no NULL or empty cid', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.erp_loc_a101
WHERE cid IS NULL OR LTRIM(RTRIM(cid)) = '';
GO

INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-13', N'erp_loc_a101: no duplicate cid', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT cid
    FROM bronze.erp_loc_a101
    WHERE cid IS NOT NULL
    GROUP BY cid
    HAVING COUNT(*) > 1
) AS d;
GO

INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-14', N'erp_px_cat_g1v2: no NULL or empty id', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM bronze.erp_px_cat_g1v2
WHERE id IS NULL OR LTRIM(RTRIM(id)) = '';
GO

INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Bronze', 'BRZ-15', N'erp_px_cat_g1v2: no duplicate id', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT id
    FROM bronze.erp_px_cat_g1v2
    WHERE id IS NOT NULL
    GROUP BY id
    HAVING COUNT(*) > 1
) AS d;
GO

/* ============================================================================
   Bronze check results
   ============================================================================ */
SELECT check_id, check_name, failed_rows, status
FROM #test_results
WHERE check_group = 'Bronze'
ORDER BY check_id;
GO

/* ============================================================================
   Profile section (information only, not counted as PASS/FAIL)
   A profile of the source-data problems that silver.load_silver repairs.
   These numbers are expected to be greater than zero, and they are not a
   pipeline defect.
   ============================================================================ */
SELECT
    (SELECT COUNT(*) FROM bronze.crm_cust_info
      WHERE cst_id IS NULL)                                        AS cust_id_null,
    (SELECT COUNT(*) FROM bronze.crm_cust_info
      WHERE cst_firstname <> LTRIM(RTRIM(cst_firstname))
         OR cst_lastname  <> LTRIM(RTRIM(cst_lastname)))            AS cust_names_untrimmed,
    (SELECT COUNT(*) FROM bronze.crm_cust_info
      WHERE UPPER(LTRIM(RTRIM(cst_gndr))) NOT IN ('M','F','MALE','FEMALE')) AS cust_gender_unknown,
    (SELECT COUNT(*) FROM bronze.crm_cust_info
      WHERE UPPER(LTRIM(RTRIM(cst_marital_status))) NOT IN ('S','M'))      AS cust_marital_unknown,
    (SELECT COUNT(*) FROM bronze.crm_prd_info
      WHERE prd_nm <> LTRIM(RTRIM(prd_nm)))                        AS product_names_untrimmed,
    (SELECT COUNT(*) FROM bronze.crm_prd_info
      WHERE prd_cost IS NULL OR prd_cost < 0)                      AS product_cost_null_or_negative,
    (SELECT COUNT(*) FROM bronze.crm_prd_info
      WHERE UPPER(LTRIM(RTRIM(prd_line))) NOT IN ('M','R','S','T')) AS product_line_unknown,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE sls_order_dt <= 0 OR LEN(sls_order_dt) <> 8)           AS sales_order_dt_invalid,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE sls_ship_dt <= 0 OR LEN(sls_ship_dt) <> 8)             AS sales_ship_dt_invalid,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE sls_due_dt <= 0 OR LEN(sls_due_dt) <> 8)               AS sales_due_dt_invalid,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE sls_sales IS NULL OR sls_sales <= 0
         OR sls_sales <> sls_quantity * ABS(sls_price))            AS sales_amount_not_reconciled,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE sls_price IS NULL OR sls_price <= 0)                   AS sales_price_null_or_negative,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE sls_quantity IS NULL OR sls_quantity <= 0)             AS sales_quantity_not_positive,
    (SELECT COUNT(*) FROM bronze.crm_sales_details
      WHERE LEN(sls_order_dt) = 8 AND LEN(sls_ship_dt) = 8
        AND sls_order_dt > sls_ship_dt)                            AS sales_order_after_ship,
    (SELECT COUNT(*) FROM bronze.erp_cust_az12
      WHERE bdate > GETDATE())                                     AS erp_birthdate_in_future,
    (SELECT COUNT(*) FROM bronze.erp_cust_az12
      WHERE bdate < '1927-01-01')                                  AS erp_birthdate_too_old,
    (SELECT COUNT(*) FROM bronze.erp_cust_az12
      WHERE cid LIKE 'NAS%')                                       AS erp_cid_with_nas_prefix,
    (SELECT COUNT(*) FROM bronze.erp_loc_a101
      WHERE cid LIKE '%-%')                                        AS erp_cid_with_hyphen,
    (SELECT COUNT(*) FROM bronze.erp_loc_a101
      WHERE cntry IS NULL OR LTRIM(RTRIM(cntry)) = '')             AS erp_country_missing,
    (SELECT COUNT(*) FROM bronze.erp_px_cat_g1v2
      WHERE cat <> LTRIM(RTRIM(cat))
         OR subcat <> LTRIM(RTRIM(subcat))
         OR maintenance <> LTRIM(RTRIM(maintenance)))              AS erp_cat_untrimmed;
GO
