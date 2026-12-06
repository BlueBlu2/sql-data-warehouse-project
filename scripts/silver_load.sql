
/*
================================================================================
    Project:        Data Warehouse
    Script Name:    silver_load.sql

    Description:
        Creates a stored procedure responsible for loading transformed and
        cleansed data from the Bronze layer into the Silver layer.

        The procedure performs the following operations:
            1. Truncates existing data from Silver tables.
            2. Extracts source data from corresponding Bronze tables.
            3. Cleans and standardizes customer information.
            4. Removes duplicate customer records.
            5. Transforms and standardizes product information.
            6. Validates and corrects sales transaction data.
            7. Standardizes ERP customer and location information.
            8. Logs loading progress for each table.
            9. Measures individual table loading durations.
           10. Measures total Silver layer loading duration.
           11. Handles runtime errors using TRY...CATCH.
           12. Displays detailed SQL Server error information.

    Database:       DataWarehouse
    Layer:          Silver
    Schema:         silver

    Stored Procedure:
                    silver.load_silver

    Source Layer:
                    Bronze

    Source Schemas:
                    bronze

    Tables Loaded:
        CRM:
            - crm_cust_info
            - crm_prd_info
            - crm_sales_details

        ERP:
            - erp_loc_a101
            - erp_cust_az12
            - erp_px_cat_g1v2

    Loading Strategy:
                    Full Load (Truncate and Reload)

    Transformation Types:
                    Data Cleaning
                    Deduplication
                    Data Standardization
                    Data Validation
                    Data Type Conversion
                    Data Derivation
                    Data Reconciliation
                    NULL Handling

    Logging:
                    PRINT statements
                    GETDATE()
                    DATEDIFF()

    Error Handling:
                    TRY...CATCH
                    ERROR_MESSAGE()
                    ERROR_NUMBER()
                    ERROR_STATE()
                    THROW

    Execution:
                    EXEC silver.load_silver;

    WARNING:
        Every execution removes all existing records from the six Silver
        tables before loading transformed data from the Bronze layer.

    Requirements:
        - Bronze source tables must already exist and contain data.
        - Silver target tables must already exist.
        - Required database permissions must be available.

================================================================================
*/


/*
================================================================================
    PROCEDURE: silver.load_silver

    Description:
        Extracts data from the Bronze layer, applies data cleaning and
        transformation operations, and loads the resulting data into
        the Silver layer.

    Main Components:
        1. Variable Declaration
        2. TRY Block
        3. CRM Data Transformation and Loading
        4. ERP Data Transformation and Loading
        5. Batch Execution Summary
        6. CATCH Block

================================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_silver
AS
BEGIN

    /*
    ============================================================================
        STEP 1: DECLARE EXECUTION TIME VARIABLES
    ============================================================================
    */

    -- Stores the start and end time of each individual table load.
    DECLARE @start_time DATETIME,
            @end_time DATETIME,

            -- Stores the start and end time of the entire loading batch.
            @batch_start_time DATETIME,
            @batch_end_time DATETIME;


    /*
    ============================================================================
        STEP 2: BEGIN ERROR HANDLING
    ============================================================================
    */

    -- TRY block contains the entire Silver loading process.
    -- If a runtime error occurs, execution moves to the CATCH block.
    BEGIN TRY

        -- Display the beginning of the Silver loading process.
        PRINT '=========================================';
        PRINT 'Loading Silver Layer';
        PRINT '=========================================';


        /*
        ========================================================================
            SECTION 1: LOAD CRM SOURCE DATA
            Source System: Customer Relationship Management (CRM)
            Source Layer: Bronze
        ========================================================================
        */

        PRINT '-----------------------------------------';
        PRINT 'Loading CRM Tables';
        PRINT '-----------------------------------------';


        -- Record the starting time of the entire Silver loading batch.
        SET @batch_start_time = GETDATE();


        /*
        ------------------------------------------------------------------------
            TABLE 1: silver.crm_cust_info

            Source Table:
                bronze.crm_cust_info

            Description:
                Loads cleansed and standardized customer master information.

            Transformations:
                1. Deduplication:
                   Uses ROW_NUMBER() to identify duplicate customer records
                   and retain the most recently created record for each
                   customer ID.

                2. NULL Filtering:
                   Excludes records where the customer ID is NULL.

                3. Whitespace Trimming:
                   Removes leading and trailing spaces from customer names.

                4. Data Standardization:
                   Converts marital status codes into descriptive values:
                       S -> Single
                       M -> Married

                5. Gender Standardization:
                   Converts gender codes into descriptive values:
                       F -> Female
                       M -> Male

                6. Default Value Handling:
                   Assigns 'n/a' to unrecognized marital status and gender
                   values.

            Deduplication Rule:
                PARTITION BY cst_id
                ORDER BY cst_create_date DESC
        ------------------------------------------------------------------------
        */

        -- Display the table truncation operation.
        PRINT '>> Truncating Table: crm_cust_info';

        -- Record the start time of the current table loading operation.
        SET @start_time = GETDATE();

        -- Remove all existing customer records before reloading.
        TRUNCATE TABLE silver.crm_cust_info;

        -- Display the data insertion operation.
        PRINT '>> Inserting Data Into: crm_cust_info';

        -- Insert transformed customer information into the Silver table.
        INSERT INTO silver.crm_cust_info (
            cst_id,
            cst_key,
            cst_firstname,
            cst_lastname,
            cst_marital_status,
            cst_gndr,
            cst_create_date
        )
        SELECT
            cst_id,
            cst_key,

            -- Remove leading and trailing whitespace from customer names.
            TRIM(cst_firstname) AS cst_firstname,
            TRIM(cst_lastname) AS cst_lastname,

            -- Standardize marital status codes into descriptive values.
            CASE
                WHEN UPPER(TRIM(cst_marital_status)) = 'S' THEN 'Single'
                WHEN UPPER(TRIM(cst_marital_status)) = 'M' THEN 'Married'
                ELSE 'n/a'
            END AS cst_marital_status,

            -- Standardize gender codes into descriptive values.
            CASE
                WHEN UPPER(TRIM(cst_gndr)) = 'F' THEN 'Female'
                WHEN UPPER(TRIM(cst_gndr)) = 'M' THEN 'Male'
                ELSE 'n/a'
            END AS cst_gndr,

            cst_create_date

        FROM (
            SELECT
                *,

                -- Assign a ranking to customer records.
                -- Records are partitioned by customer ID and ordered
                -- by creation date in descending order.
                -- The most recent record receives ROW_NUMBER() = 1.
                ROW_NUMBER() OVER (
                    PARTITION BY cst_id
                    ORDER BY cst_create_date DESC
                ) AS flag_last

            FROM bronze.crm_cust_info

            -- Exclude records without a customer ID.
            WHERE cst_id IS NOT NULL

        ) t

        -- Retain only the most recent record for each customer.
        WHERE flag_last = 1;


        -- Record the end time of the current table loading operation.
        SET @end_time = GETDATE();

        -- Calculate and display the duration of the customer table load.
        PRINT '>> Load Duration: '
            + CAST(DATEDIFF(MILLISECOND, @start_time, @end_time) AS NVARCHAR)
            + ' millisecond'
            + CHAR(10) + CHAR(10) + CHAR(10);


        /*
        ------------------------------------------------------------------------
            TABLE 2: silver.crm_prd_info

            Source Table:
                bronze.crm_prd_info

            Description:
                Loads transformed and standardized product master information.

            Transformations:
                1. Category ID Extraction:
                   Extracts the first five characters of the product key,
                   replacing '-' with '_'.

                2. Product Key Transformation:
                   Extracts the product key starting from the seventh
                   character, removing the category prefix.

                3. NULL Handling:
                   Replaces NULL product costs with zero using ISNULL().

                4. Data Standardization:
                   Converts product line codes into descriptive values:
                       M -> Mountain
                       R -> Road
                       S -> Other Sales
                       T -> Touring

                5. Data Type Conversion:
                   Converts product start dates into DATE.

                6. Validity Date Derivation:
                   Uses LEAD() to retrieve the next product start date
                   within the same product key partition.
                   Subtracts one day to calculate the current product
                   validity end date.

            Window Function:
                LEAD(prd_start_dt)
                PARTITION BY prd_key
                ORDER BY prd_start_dt
        ------------------------------------------------------------------------
        */

        -- Display the table truncation operation.
        PRINT '>> Truncating Table: crm_prd_info';

        -- Record the start time of the current table loading operation.
        SET @start_time = GETDATE();

        -- Remove all existing product records before reloading.
        TRUNCATE TABLE silver.crm_prd_info;

        -- Display the data insertion operation.
        PRINT '>> Inserting Data Into: crm_prd_info';

        -- Insert transformed product information into the Silver table.
        INSERT INTO silver.crm_prd_info (
            prd_id,
            cat_id,
            prd_key,
            prd_nm,
            prd_cost,
            prd_line,
            prd_start_dt,
            prd_end_dt
        )
        SELECT

            -- Preserve the original product identifier.
            prd_id,

            -- Extract the category ID from the product key.
            -- Replace the hyphen separator with an underscore.
            REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_') AS cat_id,

            -- Extract the product-specific key, excluding the category prefix.
            SUBSTRING(prd_key, 7, LEN(prd_key)) AS prd_key,

            -- Preserve the product name.
            prd_nm,

            -- Replace NULL product costs with zero.
            ISNULL(prd_cost, 0) AS prd_cost,

            -- Convert product line codes into descriptive values.
            CASE
                WHEN UPPER(TRIM(prd_line)) = 'M' THEN 'Mountain'
                WHEN UPPER(TRIM(prd_line)) = 'R' THEN 'Road'
                WHEN UPPER(TRIM(prd_line)) = 'S' THEN 'Other Sales'
                WHEN UPPER(TRIM(prd_line)) = 'T' THEN 'Touring'
                ELSE 'n/a'
            END AS prd_line,

            -- Convert product start date into the DATE data type.
            CAST(prd_start_dt AS DATE) AS prd_start_dt,

            -- Derive the product validity end date.
            -- LEAD() retrieves the next start date for the same product key.
            -- Subtracting one day determines the previous validity period's
            -- final date.
            CAST(
                LEAD(prd_start_dt) OVER (
                    PARTITION BY prd_key
                    ORDER BY prd_start_dt
                ) - 1 AS DATE
            ) AS prd_end_dt

        FROM bronze.crm_prd_info;


        -- Record the end time of the current table loading operation.
        SET @end_time = GETDATE();

        -- Calculate and display the duration of the product table load.
        PRINT '>> Load Duration: '
            + CAST(DATEDIFF(MILLISECOND, @start_time, @end_time) AS NVARCHAR)
            + ' millisecond'
            + CHAR(10) + CHAR(10) + CHAR(10);


        /*
        ------------------------------------------------------------------------
            TABLE 3: silver.crm_sales_details

            Source Table:
                bronze.crm_sales_details

            Description:
                Loads validated and corrected sales transaction details.

            Transformations:
                1. Date Validation:
                   Checks whether sales dates are positive and contain
                   exactly eight digits.

                2. Data Type Conversion:
                   Converts valid integer date values into DATE.

                3. Invalid Date Handling:
                   Replaces invalid date values with NULL.

                4. Sales Amount Reconciliation:
                   Checks whether the recorded sales amount is valid
                   and consistent with:
                       Quantity * ABS(Price)

                   Recalculates the sales amount when it is NULL,
                   non-positive, or inconsistent.

                5. Price Correction:
                   Recalculates invalid or non-positive prices using:
                       Sales / Quantity

                6. Division by Zero Protection:
                   Uses NULLIF() to prevent division by zero.

            Business Rules:
                Sales = Quantity * ABS(Price)
                Price = Sales / Quantity (when price is invalid)
        ------------------------------------------------------------------------
        */

        -- Display the table truncation operation.
        PRINT '>> Truncating Table: crm_sales_details';

        -- Record the start time of the current table loading operation.
        SET @start_time = GETDATE();

        -- Remove all existing sales records before reloading.
        TRUNCATE TABLE silver.crm_sales_details;

        -- Display the data insertion operation.
        PRINT '>> Inserting Data Into: crm_sales_details';

        -- Insert validated and corrected sales data into the Silver table.
        INSERT INTO silver.crm_sales_details (
            sls_ord_num,
            sls_prd_key,
            sls_cust_id,
            sls_order_dt,
            sls_ship_dt,
            sls_due_dt,
            sls_sales,
            sls_quantity,
            sls_price
        )
        SELECT

            -- Preserve the original sales order number.
            sls_ord_num,

            -- Preserve the product business key.
            sls_prd_key,

            -- Preserve the customer identifier.
            sls_cust_id,

            -- Validate and convert the order date.
            CASE
                WHEN sls_order_dt <= 0 OR LEN(sls_order_dt) != 8 THEN NULL
                ELSE CAST(CAST(sls_order_dt AS VARCHAR) AS DATE)
            END AS sls_order_dt,

            -- Validate and convert the shipping date.
            CASE
                WHEN sls_ship_dt <= 0 OR LEN(sls_ship_dt) != 8 THEN NULL
                ELSE CAST(CAST(sls_ship_dt AS VARCHAR) AS DATE)
            END AS sls_ship_dt,

            -- Validate and convert the due date.
            CASE
                WHEN sls_due_dt <= 0 OR LEN(sls_due_dt) != 8 THEN NULL
                ELSE CAST(CAST(sls_due_dt AS VARCHAR) AS DATE)
            END AS sls_due_dt,

            -- Validate the sales amount against quantity and unit price.
            -- Recalculate sales when the original value is invalid,
            -- non-positive, or inconsistent with the calculated amount.
            CASE
                WHEN sls_sales IS NULL
                    OR sls_sales <= 0
                    OR sls_sales != sls_quantity * ABS(sls_price)
                THEN sls_quantity * ABS(sls_price)
                ELSE sls_sales
            END AS sls_sales,

            -- Preserve the original sales quantity.
            sls_quantity,

            -- Validate the unit selling price.
            -- Recalculate the price when it is NULL or non-positive.
            -- NULLIF() prevents division by zero when quantity is zero.
            CASE
                WHEN sls_price IS NULL OR sls_price <= 0
                THEN sls_sales / NULLIF(sls_quantity, 0)
                ELSE sls_price
            END AS sls_price

        FROM bronze.crm_sales_details;


        -- Record the end time of the current table loading operation.
        SET @end_time = GETDATE();

        -- Calculate and display the duration of the sales table load.
        PRINT '>> Load Duration: '
            + CAST(DATEDIFF(MILLISECOND, @start_time, @end_time) AS NVARCHAR)
            + ' millisecond'
            + CHAR(10) + CHAR(10) + CHAR(10);


        /*
        ========================================================================
            SECTION 2: LOAD ERP SOURCE DATA
            Source System: Enterprise Resource Planning (ERP)
            Source Layer: Bronze
        ========================================================================
        */

        PRINT '-----------------------------------------';
        PRINT 'Loading ERP Tables';
        PRINT '-----------------------------------------';


        /*
        ------------------------------------------------------------------------
            TABLE 4: silver.erp_loc_a101

            Source Table:
                bronze.erp_loc_a101

            Description:
                Loads standardized customer location information.

            Transformations:
                1. Customer ID Standardization:
                   Removes hyphens from customer identifiers.

                2. Country Standardization:
                   Maps country codes into descriptive country names:
                       US / USA -> United States
                       DE      -> Germany

                3. Whitespace Trimming:
                   Removes leading and trailing spaces from country values.

                4. NULL and Empty Value Handling:
                   Replaces NULL or empty country values with 'n/a'.

                5. Default Value Handling:
                   Preserves other country values after trimming.
        ------------------------------------------------------------------------
        */

        -- Display the table truncation operation.
        PRINT '>> Truncating Table: erp_loc_a101';

        -- Record the start time of the current table loading operation.
        SET @start_time = GETDATE();

        -- Remove all existing customer location records before reloading.
        TRUNCATE TABLE silver.erp_loc_a101;

        -- Display the data insertion operation.
        PRINT '>> Inserting Data Into: erp_loc_a101';

        -- Insert standardized customer location information.
        INSERT INTO silver.erp_loc_a101 (
            cid,
            cntry
        )
        SELECT

            -- Remove hyphens from customer identifiers.
            REPLACE(cid, '-', '') AS cid,

            -- Standardize country codes and handle missing values.
            CASE
                WHEN TRIM(UPPER(cntry)) IN ('US', 'USA')
                    THEN 'United States'

                WHEN TRIM(UPPER(cntry)) = 'DE'
                    THEN 'Germany'

                WHEN TRIM(cntry) = '' OR cntry IS NULL
                    THEN 'n/a'

                -- Preserve other country values after trimming whitespace.
                ELSE TRIM(cntry)

            END AS cntry

        FROM bronze.erp_loc_a101;


        -- Record the end time of the current table loading operation.
        SET @end_time = GETDATE();

        -- Calculate and display the duration of the location table load.
        PRINT '>> Load Duration: '
            + CAST(DATEDIFF(MILLISECOND, @start_time, @end_time) AS NVARCHAR)
            + ' millisecond'
            + CHAR(10) + CHAR(10) + CHAR(10);


        /*
        ------------------------------------------------------------------------
            TABLE 5: silver.erp_cust_az12

            Source Table:
                bronze.erp_cust_az12

            Description:
                Loads standardized customer demographic information.

            Transformations:
                1. Customer ID Standardization:
                   Removes the 'NAS' prefix from customer identifiers
                   when present at the beginning of the value.

                2. Birth Date Validation:
                   Checks whether the birth date is in the future.
                   Replaces future birth dates with NULL.

                3. Gender Standardization:
                   Converts gender variations into descriptive values:
                       M / MALE   -> Male
                       F / FEMALE -> Female

                4. Default Value Handling:
                   Assigns 'n/a' to unrecognized gender values.
        ------------------------------------------------------------------------
        */

        -- Display the table truncation operation.
        PRINT '>> Truncating Table: erp_cust_az12';

        -- Record the start time of the current table loading operation.
        SET @start_time = GETDATE();

        -- Remove all existing customer demographic records before reloading.
        TRUNCATE TABLE silver.erp_cust_az12;

        -- Display the data insertion operation.
        PRINT '>> Inserting Data Into: erp_cust_az12';

        -- Insert standardized customer demographic information.
        INSERT INTO silver.erp_cust_az12 (
            cid,
            bdate,
            gen
        )
        SELECT

            -- Remove the NAS prefix from customer identifiers when present.
            CASE
                WHEN cid LIKE 'NAS%'
                    THEN SUBSTRING(cid, 4, LEN(cid))
                ELSE cid
            END AS cid,

            -- Validate birth dates and reject future dates.
            CASE
                WHEN bdate > GETDATE()
                    THEN NULL
                ELSE bdate
            END AS bdate,

            -- Standardize gender values.
            CASE
                WHEN UPPER(TRIM(gen)) IN ('M', 'MALE')
                    THEN 'Male'

                WHEN UPPER(TRIM(gen)) IN ('F', 'FEMALE')
                    THEN 'Female'

                ELSE 'n/a'
            END AS gen

        FROM bronze.erp_cust_az12;


        -- Record the end time of the current table loading operation.
        SET @end_time = GETDATE();

        -- Calculate and display the duration of the demographics table load.
        PRINT '>> Load Duration: '
            + CAST(DATEDIFF(MILLISECOND, @start_time, @end_time) AS NVARCHAR)
            + ' millisecond'
            + CHAR(10) + CHAR(10) + CHAR(10);


        /*
        ------------------------------------------------------------------------
            TABLE 6: silver.erp_px_cat_g1v2

            Source Table:
                bronze.erp_px_cat_g1v2

            Description:
                Loads product category and maintenance information
                from the ERP source system.

            Transformations:
                No additional transformations are currently applied.

                The source columns are transferred directly from Bronze
                into Silver:
                    - id
                    - cat
                    - subcat
                    - maintenance

            Transformation Type:
                Direct Data Transfer
        ------------------------------------------------------------------------
        */

        -- Display the table truncation operation.
        PRINT '>> Truncating Table: erp_px_cat_g1v2';

        -- Record the start time of the current table loading operation.
        SET @start_time = GETDATE();

        -- Remove all existing product category records before reloading.
        TRUNCATE TABLE silver.erp_px_cat_g1v2;

        -- Display the data insertion operation.
        PRINT '>> Inserting Data Into: erp_px_cat_g1v2';

        -- Transfer product category data from Bronze into Silver.
        INSERT INTO silver.erp_px_cat_g1v2 (
            id,
            cat,
            subcat,
            maintenance
        )
        SELECT
            id,
            cat,
            subcat,
            maintenance
        FROM bronze.erp_px_cat_g1v2;


        -- Record the end time of the current table loading operation.
        SET @end_time = GETDATE();

        -- Calculate and display the duration of the product category table load.
        PRINT '>> Load Duration: '
            + CAST(DATEDIFF(MILLISECOND, @start_time, @end_time) AS NVARCHAR)
            + ' millisecond'
            + CHAR(10) + CHAR(10) + CHAR(10);


        /*
        ========================================================================
            STEP 3: CALCULATE TOTAL BATCH EXECUTION DURATION
        ========================================================================
        */

        -- Record the ending time of the entire Silver loading batch.
        SET @batch_end_time = GETDATE();

        -- Display the completion message.
        PRINT '=========================================';
        PRINT 'Loading Silver Layer is Completed ';

        -- Calculate and display the total execution duration.
        PRINT '    - Total Load Duration: '
            + CAST(
                DATEDIFF(
                    MILLISECOND,
                    @batch_start_time,
                    @batch_end_time
                ) AS NVARCHAR
            )
            + ' millisecond' + CHAR(10);

        PRINT '=========================================';


    END TRY


    /*
    ============================================================================
        STEP 4: ERROR HANDLING
    ============================================================================
    */

    BEGIN CATCH

        -- Display an error notification.
        PRINT '=========================================';
        PRINT 'ERROR OCCURRED DURING LOADING SILVER LAYER';

        -- Retrieve and display the SQL Server error message.
        PRINT 'ERROR MESSAGE: ' + ERROR_MESSAGE();

        -- Retrieve and display the SQL Server error number.
        PRINT 'ERROR NUMBER: ' + CAST(ERROR_NUMBER() AS NVARCHAR);

        -- Retrieve and display the SQL Server error state.
        PRINT 'ERROR STATE: ' + CAST(ERROR_STATE() AS NVARCHAR);

        PRINT '=========================================';

        -- Rethrow the original error so that the calling application
        -- or execution environment can detect the procedure failure.
        THROW;

    END CATCH

END;
GO


/*
================================================================================
    END OF SCRIPT
    Stored Procedure: silver.load_silver

    Execution Example:
        EXEC silver.load_silver;

    Expected Result:
        - All six Silver tables are truncated and reloaded.
        - Source data is extracted from the Bronze layer.
        - Data cleaning and standardization transformations are applied.
        - Duplicate customer records are removed according to the
          defined customer ID and creation date ranking.
        - Product and sales information is validated and transformed.
        - Loading progress is displayed for CRM and ERP tables.
        - Individual table loading durations are calculated.
        - Total batch execution duration is calculated.
        - Runtime errors are captured and propagated to the caller.

================================================================================
*/
