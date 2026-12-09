/* ============================================================================
   tests/quality_checks_gold.sql
   Gold layer checks (star schema: gold.dim_customers / gold.dim_products /
   gold.fact_sales)
   ----------------------------------------------------------------------------
   Purpose: confirm the star schema is sound:
      1. Surrogate keys are unique and never NULL.
      2. Every fact_sales row finds exactly one row in each dimension
         (no fan-out).
      3. No orphan keys in either direction.
      4. Revenue in Gold matches revenue in Silver (no row duplicated or lost).
   Any FAIL here means the reports built on these views will show wrong numbers.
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

DELETE FROM #test_results WHERE check_group = 'Gold';
GO

/* ============================================================================
   Part 1: gold.dim_customers
   ============================================================================ */

/* GLD-01: surrogate key is unique */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-01', N'dim_customers: customer_key unique', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT customer_key
    FROM gold.dim_customers
    GROUP BY customer_key
    HAVING COUNT(*) > 1
) AS d;
GO

/* GLD-02: surrogate key is not NULL */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-02', N'dim_customers: customer_key not NULL', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.dim_customers
WHERE customer_key IS NULL;
GO

/* GLD-03: exactly one row per customer (natural key unique) - a duplicate here
   multiplies fact_sales rows on the JOIN */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-03', N'dim_customers: customer_id unique (one row per customer)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT customer_id
    FROM gold.dim_customers
    GROUP BY customer_id
    HAVING COUNT(*) > 1
) AS d;
GO

/* GLD-04: dimension row count = customer count in Silver */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-04', N'dim_customers: row count matches Silver customers (no customer lost)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT
        (SELECT COUNT(*) FROM gold.dim_customers)     AS dim_rows,
        (SELECT COUNT(*) FROM silver.crm_cust_info)   AS silver_rows
) AS x
WHERE x.dim_rows <> x.silver_rows;
GO

/* GLD-05: gender is never NULL in the dimension */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-05', N'dim_customers: gender not NULL (CRM, then ERP, then n/a)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.dim_customers
WHERE gender IS NULL;
GO

/* ============================================================================
   Part 2: gold.dim_products
   ============================================================================ */

/* GLD-06: surrogate key is unique */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-06', N'dim_products: product_key unique', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT product_key
    FROM gold.dim_products
    GROUP BY product_key
    HAVING COUNT(*) > 1
) AS d;
GO

/* GLD-07: surrogate key is not NULL */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-07', N'dim_products: product_key not NULL', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.dim_products
WHERE product_key IS NULL;
GO

/* GLD-08: product number (natural key) is unique - a duplicate multiplies
   fact_sales rows */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-08', N'dim_products: product_number unique (no two current versions of the same product)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT product_number
    FROM gold.dim_products
    GROUP BY product_number
    HAVING COUNT(*) > 1
) AS d;
GO

/* GLD-09: the view exposes current versions only (prd_end_dt IS NULL) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-09', N'dim_products: contains current versions only (no old versions)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT
        (SELECT COUNT(*) FROM gold.dim_products) AS dim_rows,
        (SELECT COUNT(*) FROM silver.crm_prd_info WHERE prd_end_dt IS NULL) AS current_rows
) AS x
WHERE x.dim_rows <> x.current_rows;
GO

/* ============================================================================
   Part 3: gold.fact_sales
   ============================================================================ */

/* GLD-10: fact row count = sales row count in Silver
   Any increase = fan-out from the dimensions, any decrease = a lost row */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-10', N'fact_sales: row count matches silver.crm_sales_details (no fan-out)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT
        (SELECT COUNT(*) FROM gold.fact_sales)            AS fact_rows,
        (SELECT COUNT(*) FROM silver.crm_sales_details)   AS silver_rows
) AS x
WHERE x.fact_rows <> x.silver_rows;
GO

/* GLD-11: no duplicated fact rows (same order, same product, same customer) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-11', N'fact_sales: no duplicated rows (same order_number + product_key + customer_key)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT order_number, product_key, customer_key, order_date,
           sales_amount, quantity, price
    FROM gold.fact_sales
    GROUP BY order_number, product_key, customer_key, order_date,
             sales_amount, quantity, price
    HAVING COUNT(*) > 1
) AS d;
GO

/* GLD-12: every fact row has a product_key (so it matched dim_products) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-12', N'fact_sales: no row without product_key (every product sale has a dimension row)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.fact_sales
WHERE product_key IS NULL;
GO

/* GLD-13: every fact row has a customer_key */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-13', N'fact_sales: no row without customer_key (every customer has a dimension row)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.fact_sales
WHERE customer_key IS NULL;
GO

/* GLD-14: surrogate keys in the fact exist in the dimensions (no orphans) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-14', N'fact_sales: every product_key / customer_key exists in the dimensions', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.fact_sales AS f
WHERE (f.product_key IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM gold.dim_products AS p WHERE p.product_key = f.product_key))
   OR (f.customer_key IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM gold.dim_customers AS c WHERE c.customer_key = f.customer_key));
GO

/* GLD-15: the product key in sales finds a current version (a product whose
   versions are all closed disappears from the dimension and leaves an orphan
   fact row) */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-15', N'fact_sales: every sls_prd_key has a current version in dim_products', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM silver.crm_sales_details AS s
WHERE NOT EXISTS (
    SELECT 1 FROM gold.dim_products AS p WHERE p.product_number = s.sls_prd_key
);
GO

/* GLD-16: revenue, quantity and row count in Gold match Silver */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-16', N'fact_sales: revenue and quantity match Silver (no row duplicated)', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM (
    SELECT
        (SELECT ISNULL(SUM(CAST(sales_amount AS BIGINT)), 0) FROM gold.fact_sales)               AS gold_revenue,
        (SELECT ISNULL(SUM(CAST(sls_sales    AS BIGINT)), 0) FROM silver.crm_sales_details)      AS silver_revenue,
        (SELECT ISNULL(SUM(CAST(quantity     AS BIGINT)), 0) FROM gold.fact_sales)               AS gold_quantity,
        (SELECT ISNULL(SUM(CAST(sls_quantity AS BIGINT)), 0) FROM silver.crm_sales_details)      AS silver_quantity,
        (SELECT COUNT(*) FROM gold.fact_sales WHERE sales_amount IS NULL)                        AS gold_null_revenue
) AS x
WHERE x.gold_revenue  <> x.silver_revenue
   OR x.gold_quantity <> x.silver_quantity
   OR x.gold_null_revenue > 0;
GO

/* GLD-17: the order date in the fact is never in the future */
INSERT INTO #test_results (check_group, check_id, check_name, failed_rows, status)
SELECT 'Gold', 'GLD-17', N'fact_sales: no order date in the future', COUNT(*),
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END
FROM gold.fact_sales
WHERE order_date > CAST(GETDATE() AS DATE);
GO

/* ============================================================================
   Gold check results
   ============================================================================ */
SELECT check_id, check_name, failed_rows, status
FROM #test_results
WHERE check_group = 'Gold'
ORDER BY check_id;
GO

/* ============================================================================
   Profile section (information only, not counted as PASS/FAIL)
   ============================================================================ */
SELECT
    /* customers and products with no sales: normal, but useful to know */
    (SELECT COUNT(*) FROM gold.dim_customers AS c
      WHERE NOT EXISTS (SELECT 1 FROM gold.fact_sales AS f WHERE f.customer_key = c.customer_key)) AS customers_without_sales,
    (SELECT COUNT(*) FROM gold.dim_products AS p
      WHERE NOT EXISTS (SELECT 1 FROM gold.fact_sales AS f WHERE f.product_key = p.product_key))   AS products_without_sales,
    /* customers with no country in the dimension (the LEFT JOIN found no row in
       erp_loc_a101) */
    (SELECT COUNT(*) FROM gold.dim_customers WHERE country IS NULL)                                 AS customers_without_country,
    (SELECT COUNT(*) FROM gold.dim_customers WHERE birthdate IS NULL)                               AS customers_without_birthdate,
    /* date range in the fact */
    (SELECT MIN(order_date) FROM gold.fact_sales)                                                   AS first_order_date,
    (SELECT MAX(order_date) FROM gold.fact_sales)                                                   AS last_order_date,
    (SELECT COUNT(*) FROM gold.fact_sales)                                                          AS fact_rows,
    (SELECT ISNULL(SUM(CAST(sales_amount AS BIGINT)), 0) FROM gold.fact_sales)                      AS total_revenue;
GO

/* ============================================================================
   Optional section - rules not applied in the views, for review only
   ----------------------------------------------------------------------------
   -- (1) The fact uses LEFT JOIN, so any row without a dimension enters with
   --     NULL instead of stopping the load. To prevent that, use INNER JOIN or
   --     reject the row.
   -- SELECT COUNT(*) FROM gold.fact_sales WHERE product_key IS NULL OR customer_key IS NULL;
   --
   -- (2) The dimensions have no date dimension and no date key, so standard
   --     time-based analysis is not possible on this star schema.
   --
   -- (3) The fact has no composite primary key (order_number + product_key) and
   --     no unique constraint, so any reload can duplicate rows.
   ============================================================================ */
