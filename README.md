# SQL Data Warehouse Project

Building a modern data warehouse with SQL Server, including ETL processes, data modeling, and analytics.

The project takes six raw CSV extracts from two source systems (CRM and ERP), cleans them, and
models them into a star schema that an analyst or a BI tool can query directly.

- **Database:** `DataWarehouse`
- **Schemas:** `bronze`, `silver`, `gold`
- **Loading strategy:** full load (truncate and reload) in every layer
- **Engine:** Microsoft SQL Server

---

## Table of contents

- [Architecture](#architecture)
- [Repository structure](#repository-structure)
- [Bronze layer](#bronze-layer)
- [Silver layer](#silver-layer)
- [Gold layer](#gold-layer)
- [Data model](#data-model)
- [Prerequisites](#prerequisites)
- [How to run](#how-to-run)
- [Verification queries](#verification-queries)
- [Design notes and known limitations](#design-notes-and-known-limitations)
- [Roadmap](#roadmap)
- [License](#license)

---

## Architecture

The warehouse follows the medallion pattern: raw data lands first, gets cleaned, then gets shaped for
analysis. Each layer reads only from the layer before it, so a problem can be traced in one direction.

![End-to-end data flow](docs/data_flow.png)

| Layer | Schema | What it holds | Built by |
|---|---|---|---|
| Bronze | `bronze` | Exact copies of the source files, no changes | `scripts/bronze_ddl.sql`, `scripts/bronze_load.sql` |
| Silver | `silver` | The same data after cleaning, standardizing and validating | `scripts/silver_ddl.sql`, `scripts/silver_load.sql` |
| Gold | `gold` | Two dimension views and one fact view (star schema) | `scripts/ddl_gold.sql` |

Two source systems are needed because neither one has the full picture. The CRM holds customers,
products and sales, but it has no birthdate, no country, and no product category. The ERP holds
those three, keyed by the same customer and product numbers in a slightly different format. The
merge happens in the Gold dimension views.

| System | File | Bronze table | Contents |
|---|---|---|---|
| CRM | `cust_info.csv` | `bronze.crm_cust_info` | Customer names, marital status, gender, create date |
| CRM | `prd_info.csv` | `bronze.crm_prd_info` | Product name, cost, product line, validity dates |
| CRM | `sales_details.csv` | `bronze.crm_sales_details` | Order lines: product, customer, three dates, amount, quantity, price |
| ERP | `LOC_A101.csv` | `bronze.erp_loc_a101` | Customer country |
| ERP | `CUST_AZ12.csv` | `bronze.erp_cust_az12` | Customer birthdate and gender |
| ERP | `PX_CAT_G1V2.csv` | `bronze.erp_px_cat_g1v2` | Product category, subcategory, maintenance |

---

## Repository structure

```
sql-data-warehouse-project/
├── LICENSE
├── README.md
├── datasets/                  # source CSV files (empty in the repo)
│   └── placeholder
├── docs/
│   └── placeholder
├── scripts/
│   ├── init_database.sql      # creates the database and the three schemas
│   ├── bronze_ddl.sql         # six raw tables
│   ├── bronze_load.sql        # procedure: bronze.load_bronze
│   ├── silver_ddl.sql         # six cleaned tables
│   ├── silver_load.sql        # procedure: silver.load_silver
│   ├── ddl_gold.sql           # three views: two dimensions, one fact
│   └── placeholder
└── tests/
    └── placeholder
```

The `datasets`, `docs` and `tests` folders currently hold only a `placeholder` file.

---

## Bronze layer

`scripts/init_database.sql` runs in `master`, drops `DataWarehouse` if it exists (switching it to
`SINGLE_USER WITH ROLLBACK IMMEDIATE` first), recreates it, and creates the `bronze`, `silver` and
`gold` schemas.

`scripts/bronze_ddl.sql` creates six tables, one per source file. They are deliberately loose:

- no `PRIMARY KEY`, no `FOREIGN KEY`, no `NOT NULL` — Bronze is not responsible for data quality,
  and a constraint here would fail the whole load because of one bad row;
- every text column is `NVARCHAR(50)`;
- the three sales dates are `INT` because they arrive as numbers such as `20101229`;
- every script drops the table first if it exists, so it can be re-run at any time.

| Table | Columns |
|---|---|
| `bronze.crm_cust_info` | `cst_id INT`, `cst_key NVARCHAR(50)`, `cst_firstname NVARCHAR(50)`, `cst_lastname NVARCHAR(50)`, `cst_marital_status NVARCHAR(50)`, `cst_gndr NVARCHAR(50)`, `cst_create_date DATE` |
| `bronze.crm_prd_info` | `prd_id INT`, `prd_key NVARCHAR(50)`, `prd_nm NVARCHAR(50)`, `prd_cost INT`, `prd_line NVARCHAR(50)`, `prd_start_dt DATETIME`, `prd_end_dt DATETIME` |
| `bronze.crm_sales_details` | `sls_ord_num NVARCHAR(50)`, `sls_prd_key NVARCHAR(50)`, `sls_cust_id INT`, `sls_order_dt INT`, `sls_ship_dt INT`, `sls_due_dt INT`, `sls_sales INT`, `sls_quantity INT`, `sls_price INT` |
| `bronze.erp_loc_a101` | `cid NVARCHAR(50)`, `cntry NVARCHAR(50)` |
| `bronze.erp_cust_az12` | `cid NVARCHAR(50)`, `bdate DATE`, `gen NVARCHAR(50)` |
| `bronze.erp_px_cat_g1v2` | `id NVARCHAR(50)`, `cat NVARCHAR(50)`, `subcat NVARCHAR(50)`, `maintenance NVARCHAR(50)` |

`scripts/bronze_load.sql` creates the procedure `bronze.load_bronze`, which:

1. records the batch start time in `@batch_start_time`;
2. for each of the six tables: `TRUNCATE TABLE`, then `BULK INSERT` from its CSV file with
   `FIRSTROW = 2` (skip the header), `FIELDTERMINATOR = ','` and `TABLOCK`;
3. measures each table load with `GETDATE()` and `DATEDIFF(MILLISECOND, ...)` and prints it;
4. prints the total batch duration;
5. wraps everything in `TRY ... CATCH`: the `CATCH` block prints the error message, number and state,
   then rethrows with `THROW` so the caller knows the load failed.

```sql
BULK INSERT bronze.crm_cust_info
FROM 'D:\Work\code\SQL\sql-data-warehouse-project\...\datasets\source_crm\cust_info.csv'
WITH (
    FIRSTROW = 2,
    FIELDTERMINATOR = ',',
    TABLOCK
);
```

> **Before running:** the six file paths are hard-coded inside the procedure. Replace them with the
> location of the CSV files on your machine. The path must be readable by the SQL Server service
> account, not by your Windows user.

---

## Silver layer

`scripts/silver_ddl.sql` creates the same six tables with the same names, plus:

- `dwh_create_date DATETIME2 DEFAULT GETDATE()` on all six tables — when the row was written to the
  warehouse. The load procedure does not list this column in its `INSERT`, so the default fills it;
- `cat_id` in `silver.crm_prd_info`, extracted from `prd_key`, which is the key that joins to the ERP
  category table;
- correct data types: sales dates are `DATE` instead of `INT`, product validity dates are `DATE`
  instead of `DATETIME`.

`scripts/silver_load.sql` creates `silver.load_silver`, which truncates each table and reloads it from
its Bronze counterpart with `INSERT ... SELECT`. All the transformation lives in the `SELECT`:

### `silver.crm_cust_info`

| Rule | Detail |
|---|---|
| Deduplicate | `ROW_NUMBER() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC)`, keep `flag_last = 1` |
| Drop rows without a customer id | `WHERE cst_id IS NOT NULL` |
| Trim names | `TRIM(cst_firstname)`, `TRIM(cst_lastname)` |
| Marital status | `S` becomes `Single`, `M` becomes `Married`, anything else `'n/a'` |
| Gender | `F` becomes `Female`, `M` becomes `Male`, anything else `'n/a'` |

```sql
SELECT cst_id, cst_key, TRIM(cst_firstname) AS cst_firstname, ...
FROM (
    SELECT *, ROW_NUMBER() OVER (
        PARTITION BY cst_id ORDER BY cst_create_date DESC
    ) AS flag_last
    FROM bronze.crm_cust_info
    WHERE cst_id IS NOT NULL
) t
WHERE flag_last = 1;
```

### `silver.crm_prd_info`

| Rule | Detail |
|---|---|
| Category key | `cat_id = REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_')` — first five characters, hyphen to underscore |
| Product number | `prd_key = SUBSTRING(prd_key, 7, LEN(prd_key))` — everything from the seventh character |
| Missing cost | `ISNULL(prd_cost, 0)` |
| Product line | `M` Mountain, `R` Road, `S` Other Sales, `T` Touring, anything else `'n/a'` |
| Validity end date | `LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt) - 1`, cast to `DATE` |

The last record per `prd_key` keeps a `NULL` `prd_end_dt`; that is how the Gold dimension finds the
current version of each product.

### `silver.crm_sales_details`

| Rule | Detail |
|---|---|
| Date validation | `CASE WHEN sls_order_dt <= 0 OR LEN(sls_order_dt) != 8 THEN NULL ELSE CAST(CAST(sls_order_dt AS VARCHAR) AS DATE) END`, same for ship and due date |
| Amount reconciliation | if `sls_sales` is `NULL`, `<= 0`, or not equal to `sls_quantity * ABS(sls_price)`, recalculate it as `sls_quantity * ABS(sls_price)` |
| Price correction | if `sls_price` is `NULL` or `<= 0`, recalculate it as `sls_sales / NULLIF(sls_quantity, 0)` |

The business rule behind it: `Sales = Quantity * ABS(Price)`. `ABS` is there because a negative price
in the source is a data entry mistake, not a discount. `NULLIF` prevents a division by zero.

### `silver.erp_loc_a101`

`REPLACE(cid, '-', '')` on the customer id; `US` and `USA` become `United States`; `DE` becomes
`Germany`; empty or `NULL` becomes `'n/a'`; everything else is trimmed.

### `silver.erp_cust_az12`

The `NAS` prefix is stripped from `cid` (`SUBSTRING(cid, 4, LEN(cid))` when `cid LIKE 'NAS%'`); a
birthdate in the future becomes `NULL`; `M`/`MALE` become `Male`, `F`/`FEMALE` become `Female`,
anything else `'n/a'`.

### `silver.erp_px_cat_g1v2`

Direct copy of `id`, `cat`, `subcat`, `maintenance`. No transformation is needed for this file.

---

## Gold layer

`scripts/ddl_gold.sql` creates three views. They are views, not tables: no duplicate storage, no extra
load step, and the analysis is never behind Silver.

| View | Grain | Key |
|---|---|---|
| `gold.dim_customers` | one row per customer | `customer_key` (surrogate), `customer_id` (natural) |
| `gold.dim_products` | one row per current product | `product_key` (surrogate), `product_number` (natural) |
| `gold.fact_sales` | one row per order line (order + product) | `order_number` + the two dimension keys |

### `gold.dim_customers`

Sources: `silver.crm_cust_info` (the driver) `LEFT JOIN` `silver.erp_cust_az12` on `cst_key = cid`,
and `LEFT JOIN` `silver.erp_loc_a101` on `cst_key = cid`.

| Column | Source |
|---|---|
| `customer_key` | `ROW_NUMBER() OVER (ORDER BY cst_id)` |
| `customer_id` | `crm.cst_id` |
| `customer_number` | `crm.cst_key` |
| `first_name`, `last_name` | `crm`, already trimmed in Silver |
| `country` | `erp_loc_a101.cntry` |
| `marital_status` | `crm.cst_marital_status` |
| `gender` | CRM first, ERP as fallback: `CASE WHEN ci.cst_gndr != 'n/a' THEN ci.cst_gndr ELSE COALESCE(ca.gen, 'n/a') END` |
| `birthdate` | `erp_cust_az12.bdate` |
| `create_date` | `crm.cst_create_date` |

### `gold.dim_products`

Sources: `silver.crm_prd_info` `LEFT JOIN` `silver.erp_px_cat_g1v2` on `cat_id = id`, filtered with
`WHERE prd_end_dt IS NULL` so only the current version of each product is in the dimension.

| Column | Source |
|---|---|
| `product_key` | `ROW_NUMBER() OVER (ORDER BY prd_start_dt, prd_key)` |
| `product_id` | `crm.prd_id` |
| `product_number` | `crm.prd_key` |
| `product_name` | `crm.prd_nm` |
| `category_id` | `crm.cat_id` |
| `category`, `subcategory`, `maintenance` | `erp_px_cat_g1v2` |
| `cost` | `crm.prd_cost` |
| `product_line` | `crm.prd_line` |
| `start_date` | `crm.prd_start_dt` |

### `gold.fact_sales`

Sources: `silver.crm_sales_details` `LEFT JOIN` `gold.dim_products` on
`sls_prd_key = product_number`, and `LEFT JOIN` `gold.dim_customers` on `sls_cust_id = customer_id`.

| Column | Source |
|---|---|
| `order_number` | `crm.sls_ord_num` (degenerate dimension) |
| `product_key` | `dim_products.product_key` |
| `customer_key` | `dim_customers.customer_key` |
| `order_date`, `shipping_date`, `due_date` | `crm` |
| `sales_amount`, `quantity`, `price` | `crm` |

---

## Data model

![Star schema](docs/star_schema.png)

- **Grain.** One row in `fact_sales` is one order line: an order plus a product. An order with three
  products produces three rows with the same `order_number` and `customer_key` and three different
  product keys. Counting orders therefore needs `COUNT(DISTINCT order_number)`, never `COUNT(*)`.
- **Surrogate keys.** `customer_key` and `product_key` are generated with `ROW_NUMBER()`. They cannot
  come from an `IDENTITY` column because Gold objects are views and a view has no storage to hold one.
  The natural keys (`customer_id`, `product_number`) stay in the dimensions so rows can always be
  traced back to the source.
- **Degenerate dimension.** `order_number` describes the order but has no attributes of its own, so it
  stays in the fact table instead of getting a dimension table.
- **Measures.** `sales_amount` and `quantity` are additive: they can be summed across any dimension.
  `price` is not additive — averaging or taking min/max is the only thing that makes sense, or
  `SUM(sales_amount) / SUM(quantity)`.
- **Why `price` is in the fact but `cost` is in the dimension.** `price` describes the event: what the
  customer actually paid at that moment, and it must stay frozen even if the price changes later.
  `cost` describes the product, so it belongs to the dimension.

---

## Prerequisites

- SQL Server 2019 or later (Express is enough) and SSMS or `sqlcmd`.
- Permissions: `CREATE DATABASE`, `BULK INSERT` (member of `bulkadmin` or `sysadmin`), and read access
  to the folder that holds the CSV files.
- The six CSV files, in `datasets\source_crm` and `datasets\source_erp`.

---

## How to run

Run the scripts in this order. Each one assumes the previous one finished.

1. **Create the environment**

   ```sql
   -- scripts/init_database.sql, run in master
   ```

   This drops `DataWarehouse` if it exists and recreates it with the three schemas. Do not run it on a
   server that holds other databases.

2. **Create the Bronze tables** — run `scripts/bronze_ddl.sql`.

3. **Point the load at your files** — open `scripts/bronze_load.sql` and replace the six hard-coded
   paths (`D:\Work\code\SQL\...`) with the location of the CSV files on your machine.

4. **Load Bronze** — run `scripts/bronze_load.sql` to create the procedure, then:

   ```sql
   EXEC bronze.load_bronze;
   ```

   You should see `Loading Bronze Layer is Completed` and the duration of each table.

5. **Create the Silver tables** — run `scripts/silver_ddl.sql`.

6. **Load Silver** — run `scripts/silver_load.sql`, then:

   ```sql
   EXEC silver.load_silver;
   ```

7. **Build Gold** — run `scripts/ddl_gold.sql` to create the three views.

8. **Check the result**

   ```sql
   SELECT TOP (10) * FROM gold.fact_sales;
   ```

Three ordering mistakes to avoid:

- `silver_load.sql` before `bronze_load.sql`: the Bronze tables are empty, so Silver loads empty
  without raising an error.
- `ddl_gold.sql` before Silver: the views are created, but the first `SELECT` fails with
  *Invalid object name*.
- Editing a script and forgetting to run it again: `EXEC` runs the stored version of the procedure,
  not the file on disk.

---

## Verification queries

Row counts per layer:

```sql
SELECT 'bronze' AS layer, COUNT(*) AS customers FROM bronze.crm_cust_info
UNION ALL
SELECT 'silver', COUNT(*) FROM silver.crm_cust_info
UNION ALL
SELECT 'gold',   COUNT(*) FROM gold.dim_customers;
```

No duplicates left in Silver:

```sql
SELECT cst_id, COUNT(*) AS dupes
FROM silver.crm_cust_info
GROUP BY cst_id
HAVING COUNT(*) > 1;
```

Sales dates that could not be converted:

```sql
SELECT COUNT(*) AS bad_order_dates
FROM silver.crm_sales_details
WHERE sls_order_dt IS NULL;
```

Amounts and prices that do not reconcile:

```sql
SELECT COUNT(*) AS mismatched_rows
FROM silver.crm_sales_details
WHERE sls_sales != sls_quantity * ABS(sls_price);
```

Fact rows without a dimension match:

```sql
SELECT
    COUNT(*) AS rows_total,
    SUM(CASE WHEN product_key  IS NULL THEN 1 ELSE 0 END) AS missing_product,
    SUM(CASE WHEN customer_key IS NULL THEN 1 ELSE 0 END) AS missing_customer
FROM gold.fact_sales;
```

Order lines versus orders:

```sql
SELECT
    COUNT(*)                     AS order_lines,
    COUNT(DISTINCT order_number) AS orders
FROM gold.fact_sales;
```

A first report:

```sql
SELECT
    p.category,
    SUM(f.sales_amount) AS total_sales,
    SUM(f.quantity)     AS total_quantity
FROM gold.fact_sales f
JOIN gold.dim_products p ON f.product_key = p.product_key
GROUP BY p.category
ORDER BY total_sales DESC;
```

---

## Design notes and known limitations

- **Full load only.** Every run truncates and reloads. There is no delta load, no watermark column and
  no change detection.
- **Hard-coded file paths.** The six `BULK INSERT` paths live inside `bronze.load_bronze`, so the
  script is not portable between machines.
- **No transaction around the Silver loads.** The six `TRUNCATE` + `INSERT` pairs run one after
  another. If the fourth table fails, the first three hold the new data, the fourth is empty and the
  last two still hold the previous run's data. The `CATCH` block reports the error and rethrows, but
  the data stays in that mixed state.
- **`CAST` rather than `TRY_CAST` on the sales dates.** The guard checks for values `<= 0` or longer
  than eight digits, but an eight-digit value that is not a real date (for example `20261345`) passes
  the guard and makes `CAST` throw, which stops the whole load.
- **Price correction uses the original amount.** When the price is missing or non-positive it is
  recalculated from `sls_sales` as stored, not from the corrected amount.
- **`LEFT JOIN` in `fact_sales`.** A sale with no matching product or customer keeps its row and gets
  a `NULL` key, so the fact table has no guaranteed referential integrity.
- **No date dimension.** The three dates stay as raw columns in the fact table; any month, quarter or
  year grouping is computed at query time.
- **Only the current product version is in the dimension.** `prd_end_dt` exists in Silver, but the
  Gold dimension filters on it, so product history is not modelled as SCD Type 2.
- **Surrogate keys are not stable.** Because they come from `ROW_NUMBER()` over a view, a key can
  change between runs. The natural key is the only stable identifier; do not store `customer_key`
  outside the warehouse.
- **`docs` and `tests` are empty.** Both folders hold a `placeholder` file only.

---

## Roadmap

Two improvements are planned for `scripts/silver_load.sql`. Neither is implemented in the current
scripts.

1. **Wrap the six Silver loads in a transaction**, so a failure leaves the layer untouched instead of
   half-loaded: `SET XACT_ABORT ON`, `BEGIN TRANSACTION` before the first `TRUNCATE`, `COMMIT` after
   the last `INSERT`, and `IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION` in the `CATCH` block.

2. **Use `TRY_CAST` for the three sales dates** instead of `CAST`, so an eight-digit value that is not
   a valid date becomes `NULL` instead of stopping the load:

   ```sql
   CASE
       WHEN sls_order_dt IS NULL THEN NULL
       ELSE TRY_CAST(CAST(sls_order_dt AS VARCHAR(8)) AS DATE)
   END AS sls_order_dt
   ```

   The `CAST(... AS VARCHAR(8))` step is required: `TRY_CAST` from `INT` to `DATE` always returns
   `NULL` because there is no direct conversion between the two types.

---

## License

MIT. See [LICENSE](LICENSE).
