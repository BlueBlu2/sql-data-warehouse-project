/* ============================================================================
   tests/quality_checks_silver.sql
   Silver layer checks (data after cleansing and standardisation)
   ----------------------------------------------------------------------------
   Every check here is tied to a rule that actually exists in silver.load_silver.
   A check fails when a Silver row does not match the rule, or when a row that
   the loader should have repaired or filtered out was left as it is.
   Any FAIL here = a defect in the pipeline (or in the rule itself), not a
   source-data problem.
   ============================================================================ */

SET NOCOUNT ON;
GO

IF OBJECT_ID('tempdb..#test_results') IS NULL
BEGIN
    CREATE TABLE #test_results (
        check_group VARCHAR(10)   NOT NULL,
        check_id    VARCHAR(20)   NOT NULL,
        check_name  NVARCHAR(200) NOT NULL,
        failed_rows INT           NOT NULL,
        status      VARCHAR(4)    NOT NULL
    );
END;
GO

DELETE FROM #test_results WHERE check_group = 'Silver';
GO

/* ============================================================================
   Part 1: silver.crm_cust_info
   Rules: filter out the empty cst_id, deduplicate on (cst_id) keeping the
   newest cst_create_date, TRIM the names, standardise marital status and gender
   ============================================================================ */

/* SLV-01: no customer without cst_id (the loader filters them out) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-01', N'crm_cust_info: no NULL cst_id (the loader filters it out)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_cust_info
WHERE cst_id IS NULL;
GO

/* SLV-02: cst_id is unique - this is the output of the dedup rule */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-02', N'crm_cust_info: cst_id unique after deduplication', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT cst_id
    FROM silver.crm_cust_info
    GROUP BY cst_id
    HAVING COUNT(*) > 1
) AS d;
GO

/* SLV-03: no lost rows - Silver customer count = distinct cst_id in Bronze */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-03', N'crm_cust_info: row count matches distinct cst_id in Bronze', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT
        (SELECT COUNT(*) FROM silver.crm_cust_info) AS silver_rows,
        (SELECT COUNT(DISTINCT cst_id) FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL) AS expected_rows
) AS x
WHERE x.silver_rows <> x.expected_rows;
GO

/* SLV-04: names are trimmed (no leading or trailing spaces) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-04', N'crm_cust_info: first and last name trimmed (no extra spaces)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_cust_info
WHERE cst_firstname <> LTRIM(RTRIM(cst_firstname))
   OR cst_lastname  <> LTRIM(RTRIM(cst_lastname));
GO

/* SLV-05: gender limited to Male / Female / n/a */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-05', N'crm_cust_info: gender only Male / Female / n/a', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_cust_info
WHERE cst_gndr IS NULL
   OR cst_gndr NOT IN ('Male', 'Female', 'n/a');
GO

/* SLV-06: marital status limited to Single / Married / n/a */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-06', N'crm_cust_info: marital status only Single / Married / n/a', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_cust_info
WHERE cst_marital_status IS NULL
   OR cst_marital_status NOT IN ('Single', 'Married', 'n/a');
GO

/* SLV-07: customer key cst_key is present and not duplicated */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-07', N'crm_cust_info: cst_key present and not duplicated', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    /* NULL key */
    SELECT cst_key
    FROM silver.crm_cust_info
    WHERE cst_key IS NULL

    UNION ALL

    /* duplicated key */
    SELECT cst_key
    FROM silver.crm_cust_info
    WHERE cst_key IS NOT NULL
    GROUP BY cst_key
    HAVING COUNT(*) > 1
) AS d;
GO

/* ============================================================================
   Part 2: silver.crm_prd_info
   Rules: cat_id = first 5 characters of prd_key with - replaced by _,
   prd_key = from the 7th character on, ISNULL on cost, standardised prd_line,
   prd_end_dt = the next version's start date minus 1
   ============================================================================ */

/* SLV-08: cat_id and prd_key derived exactly as in the loader rule */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-08', N'crm_prd_info: cat_id and prd_key derived correctly from the original prd_key (prefix stripped)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_prd_info AS s
WHERE NOT EXISTS (
    SELECT 1
    FROM bronze.crm_prd_info AS b
    WHERE b.prd_id = s.prd_id
      AND SUBSTRING(b.prd_key, 7, LEN(b.prd_key))        = s.prd_key
      AND REPLACE(SUBSTRING(b.prd_key, 1, 5), '-', '_')  = s.cat_id
);
GO

/* SLV-09: no NULL product keys */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-09', N'crm_prd_info: no NULL or empty prd_id / prd_key / cat_id / prd_nm / prd_start_dt', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_prd_info
WHERE prd_id IS NULL
   OR prd_key IS NULL OR LTRIM(RTRIM(prd_key)) = ''
   OR cat_id  IS NULL OR LTRIM(RTRIM(cat_id))  = ''
   OR prd_nm  IS NULL
   OR prd_start_dt IS NULL;
GO

/* SLV-10: product line is one of the accepted values */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-10', N'crm_prd_info: prd_line only accepted values (Mountain/Road/Other Sales/Touring/n-a)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_prd_info
WHERE prd_line IS NULL
   OR prd_line NOT IN ('Mountain', 'Road', 'Other Sales', 'Touring', 'n/a');
GO

/* SLV-11: cost is not NULL and not negative (ISNULL(prd_cost, 0)) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-11', N'crm_prd_info: prd_cost not NULL and not negative', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_prd_info
WHERE prd_cost IS NULL OR prd_cost < 0;
GO

/* SLV-12: end date is not before the start date */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-12', N'crm_prd_info: prd_end_dt not before prd_start_dt', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_prd_info
WHERE prd_end_dt IS NOT NULL
  AND prd_end_dt < prd_start_dt;
GO

/* SLV-13: validity dates form a chain with no gaps and no overlap
   Each version must end exactly one day before the next one starts (LEAD - 1) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-13', N'crm_prd_info: validity dates chained (version end = next start - 1)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT prd_key,
           prd_start_dt,
           LAG(prd_end_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt) AS prev_end_dt
    FROM silver.crm_prd_info
) AS v
WHERE v.prev_end_dt IS NOT NULL
  AND v.prev_end_dt <> DATEADD(DAY, -1, v.prd_start_dt);
GO

/* SLV-14: every product has exactly one current version (prd_end_dt IS NULL)
   More than one = duplicated rows in gold.dim_products and inflated revenue in
   gold.fact_sales; zero = the product disappears from the dimension */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-14', N'crm_prd_info: every prd_key has exactly one current version', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT prd_key,
           SUM(CASE WHEN prd_end_dt IS NULL THEN 1 ELSE 0 END) AS open_versions
    FROM silver.crm_prd_info
    GROUP BY prd_key
) AS v
WHERE v.open_versions <> 1;
GO

/* ============================================================================
   Part 3: silver.crm_sales_details
   Rules: dates converted from INT to DATE (bad rows become NULL),
   sls_sales = sls_quantity * ABS(sls_price), price must be positive
   ============================================================================ */

/* SLV-15: the date columns really are DATE, not INT */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-15', N'crm_sales_details: sls_order_dt / sls_ship_dt / sls_due_dt are DATE columns', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM sys.columns AS c
WHERE c.object_id = OBJECT_ID('silver.crm_sales_details')
  AND c.name IN ('sls_order_dt', 'sls_ship_dt', 'sls_due_dt')
  AND c.system_type_id <> TYPE_ID('date');
GO

/* SLV-16: parsed dates fall inside a plausible range
   Note: the due date can legitimately be in the future (an invoice not yet
   paid), so the upper bound is checked on order and ship dates only, while
   the lower bound is checked on all three */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-16', N'crm_sales_details: order and ship dates inside 1995 up to today', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details
WHERE (sls_order_dt IS NOT NULL AND (sls_order_dt < '1995-01-01' OR sls_order_dt > CAST(GETDATE() AS DATE)))
   OR (sls_ship_dt  IS NOT NULL AND (sls_ship_dt  < '1995-01-01' OR sls_ship_dt  > CAST(GETDATE() AS DATE)))
   OR (sls_due_dt   IS NOT NULL AND sls_due_dt < '1995-01-01');
GO

/* SLV-17: date sequence is logical (ship and due dates not before the order) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-17', N'crm_sales_details: ship and due dates not before the order date', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details
WHERE (sls_order_dt IS NOT NULL AND sls_ship_dt IS NOT NULL AND sls_order_dt > sls_ship_dt)
   OR (sls_order_dt IS NOT NULL AND sls_due_dt  IS NOT NULL AND sls_order_dt > sls_due_dt);
GO

/* SLV-18: revenue = quantity * absolute price (the core repair rule)
   Note: where the source price was NULL or negative, the loader derives the
   price with integer division (INT / INT) and loses the fraction, so the row
   can show up here. That is not bad data, it is a limit of the repair rule
   itself. Read tests/README.txt before treating it as a bug. */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-18', N'crm_sales_details: sls_sales = sls_quantity * ABS(sls_price)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details
WHERE sls_sales IS NULL
   OR sls_sales <= 0
   OR sls_sales <> sls_quantity * ABS(sls_price);
GO

/* SLV-19: no NULL, zero or negative price */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-19', N'crm_sales_details: sls_price positive and not NULL', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details
WHERE sls_price IS NULL OR sls_price <= 0;
GO

/* SLV-20: no NULL or negative revenue */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-20', N'crm_sales_details: sls_sales positive and not NULL', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details
WHERE sls_sales IS NULL OR sls_sales <= 0;
GO

/* SLV-21: no lost sales rows - same row count as Bronze */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-21', N'crm_sales_details: row count matches Bronze (no row lost)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT
        (SELECT COUNT(*) FROM silver.crm_sales_details) AS silver_rows,
        (SELECT COUNT(*) FROM bronze.crm_sales_details) AS bronze_rows
) AS x
WHERE x.silver_rows <> x.bronze_rows;
GO

/* ============================================================================
   Part 4: ERP tables
   ============================================================================ */

/* SLV-22: cid in erp_cust_az12 with the NAS prefix removed */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-22', N'erp_cust_az12: cid without the NAS prefix', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_cust_az12
WHERE cid LIKE 'NAS%';
GO

/* SLV-23: gender only Male / Female / n/a */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-23', N'erp_cust_az12: gen only Male / Female / n/a', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_cust_az12
WHERE gen IS NULL OR gen NOT IN ('Male', 'Female', 'n/a');
GO

/* SLV-24: no birthdate in the future and none before 1927 */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-24', N'erp_cust_az12: bdate not in the future and not before 1927', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_cust_az12
WHERE bdate > GETDATE() OR bdate < '1927-01-01';
GO

/* SLV-25: cid in erp_loc_a101 with hyphens removed */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-25', N'erp_loc_a101: cid without hyphens', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_loc_a101
WHERE cid LIKE '%-%';
GO

/* SLV-26: country standardised (US/USA/DE expanded), trimmed and not empty */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-26', N'erp_loc_a101: cntry standardised, trimmed and not empty (no US/USA/DE)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_loc_a101
WHERE cntry IS NULL
   OR cntry <> LTRIM(RTRIM(cntry))
   OR cntry = ''
   OR UPPER(LTRIM(RTRIM(cntry))) IN ('US', 'USA', 'DE');
GO

/* SLV-27: product category data trimmed (the loader copies it as-is, no TRIM) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-27', N'erp_px_cat_g1v2: cat / subcat / maintenance trimmed and not empty', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_px_cat_g1v2
WHERE id IS NULL
   OR cat   IS NULL OR cat   <> LTRIM(RTRIM(cat))
   OR subcat IS NULL OR subcat <> LTRIM(RTRIM(subcat))
   OR maintenance IS NULL OR maintenance <> LTRIM(RTRIM(maintenance));
GO

/* ============================================================================
   Part 5: orphan keys between CRM and ERP
   Any key here means a gold.fact_sales row without a dimension, or a customer
   in a dimension without country/gender
   ============================================================================ */

/* SLV-28: every customer in sales exists in crm_cust_info */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-28', N'Sales: every sls_cust_id exists in crm_cust_info (no orphan)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details AS s
WHERE NOT EXISTS (
    SELECT 1 FROM silver.crm_cust_info AS c WHERE c.cst_id = s.sls_cust_id
);
GO

/* SLV-29: every product in sales exists in crm_prd_info */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-29', N'Sales: every sls_prd_key exists in crm_prd_info (no orphan)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details AS s
WHERE NOT EXISTS (
    SELECT 1 FROM silver.crm_prd_info AS p WHERE p.prd_key = s.sls_prd_key
);
GO

/* SLV-30: every customer in the ERP demographics table exists in CRM */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-30', N'erp_cust_az12: every cid exists in crm_cust_info (no orphan)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_cust_az12 AS e
WHERE NOT EXISTS (
    SELECT 1 FROM silver.crm_cust_info AS c WHERE c.cst_key = e.cid
);
GO

/* SLV-31: every customer in the ERP location table exists in CRM */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Silver', 'SLV-31', N'erp_loc_a101: every cid exists in crm_cust_info (no orphan)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.erp_loc_a101 AS e
WHERE NOT EXISTS (
    SELECT 1 FROM silver.crm_cust_info AS c WHERE c.cst_key = e.cid
);
GO

/* ============================================================================
   Silver check results
   ============================================================================ */
SELECT check_id, check_name, failed_rows, status
FROM #test_results
WHERE check_group = 'Silver'
ORDER BY check_id;
GO

/* ============================================================================
   Profile section (information only, not counted as PASS/FAIL)
   ============================================================================ */
SELECT
    /* dates repaired to NULL because they were 0 or not 8 digits */
    (SELECT COUNT(*) FROM silver.crm_sales_details WHERE sls_order_dt IS NULL) AS order_dt_repaired_to_null,
    (SELECT COUNT(*) FROM silver.crm_sales_details WHERE sls_ship_dt  IS NULL) AS ship_dt_repaired_to_null,
    (SELECT COUNT(*) FROM silver.crm_sales_details WHERE sls_due_dt   IS NULL) AS due_dt_repaired_to_null,
    /* quantity not positive: the loader does not repair it, and it makes the
       derived price NULL */
    (SELECT COUNT(*) FROM silver.crm_sales_details
      WHERE sls_quantity IS NULL OR sls_quantity <= 0)                        AS quantity_not_positive,
    /* rows that fail the revenue equation because of integer division after the
       price repair */
    (SELECT COUNT(*) FROM silver.crm_sales_details AS s
      WHERE s.sls_sales <> s.sls_quantity * ABS(s.sls_price)
        AND EXISTS (SELECT 1 FROM bronze.crm_sales_details AS b
                     WHERE b.sls_ord_num = s.sls_ord_num
                       AND b.sls_prd_key = s.sls_prd_key
                       AND b.sls_cust_id = s.sls_cust_id
                       AND (b.sls_price IS NULL OR b.sls_price <= 0)))        AS reconciled_fail_from_price_repair,
    /* products with a category that does not exist in erp_px_cat_g1v2 (the
       loader keeps them and dim_products LEFT JOINs them) */
    (SELECT COUNT(DISTINCT p.cat_id) FROM silver.crm_prd_info AS p
      WHERE NOT EXISTS (SELECT 1 FROM silver.erp_px_cat_g1v2 AS c WHERE c.id = p.cat_id)) AS product_categories_without_erp_match,
    /* CRM customers with no ERP row (they end up with country/gender = n/a) */
    (SELECT COUNT(*) FROM silver.crm_cust_info AS c
      WHERE NOT EXISTS (SELECT 1 FROM silver.erp_loc_a101 AS l WHERE l.cid = c.cst_key))      AS customers_without_erp_location,
    (SELECT COUNT(*) FROM silver.crm_cust_info AS c
      WHERE NOT EXISTS (SELECT 1 FROM silver.erp_cust_az12 AS d WHERE d.cid = c.cst_key))     AS customers_without_erp_demographics,
    /* birthdate was in the future in the source and was repaired to NULL */
    (SELECT COUNT(*) FROM silver.erp_cust_az12 WHERE bdate IS NULL)            AS birthdate_null_or_repaired;
GO

/* ============================================================================
   Optional section - rules that are not in his scripts, for review only
   Uncomment them if you want to turn them into real checks.
   ----------------------------------------------------------------------------
   -- (1) Product names trimmed: the loader copies prd_nm as-is
   -- SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_nm <> LTRIM(RTRIM(prd_nm));
   --
   -- (2) A customer with more than one creation date in Bronze: is keeping the
   --     newest one really correct?
   -- SELECT COUNT(*) FROM (SELECT cst_id FROM bronze.crm_cust_info
   --     GROUP BY cst_id HAVING COUNT(*) > 1) d;
   --
   -- (3) Gender conflict between CRM and ERP (CRM is the primary source, so a
   --     conflict means the priority rule is hiding information)
   -- SELECT COUNT(*) FROM silver.crm_cust_info c
   --     JOIN silver.erp_cust_az12 e ON e.cid = c.cst_key
   --     WHERE c.cst_gndr <> 'n/a' AND e.gen <> 'n/a' AND c.cst_gndr <> e.gen;
   --
   -- (4) sls_price and sls_sales are INT, so any division loses the fraction.
   --     The right fix: DECIMAL(10,2) on both columns.
   ============================================================================ */
