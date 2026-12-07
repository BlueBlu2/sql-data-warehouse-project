
/*
================================================================================
    Project:        Data Warehouse
    Script Name:    gold_ddl.sql

    Description:
        Creates analytical views in the Gold layer using the Star Schema
        dimensional modeling approach.

        The Gold layer represents the business-ready presentation layer
        of the data warehouse.

        It combines cleansed and standardized data from the Silver layer
        into dimension and fact views optimized for analytical queries,
        reporting, and Business Intelligence (BI).

    Database:       DataWarehouse
    Layer:          Gold
    Schema:         gold

    Data Modeling:
                    Star Schema

    Objects Created:

        DIMENSION VIEWS:
            1. gold.dim_customers
            2. gold.dim_products

        FACT VIEW:
            1. gold.fact_sales

    Source Layer:
                    Silver

    Source Schemas:
                    silver

    Data Modeling Concepts:

        1. Dimension Tables:
           Provide descriptive business context for analytical facts.

        2. Fact Table:
           Contains measurable business events and references to dimensions.

        3. Surrogate Keys:
           Generate artificial keys to uniquely identify dimension records.

        4. Business Keys:
           Preserve identifiers originating from source systems.

        5. Dimension Enrichment:
           Combine related Silver tables to provide additional descriptive
           attributes.

        6. Fact-Dimension Relationships:
           Connect sales transactions with customer and product dimensions.

    Business Rules:

        Customer Dimension:
            - CRM is the primary source for customer gender.
            - ERP is used as a fallback source for gender.
            - Customer location and demographic information are integrated.

        Product Dimension:
            - Combines CRM product information with ERP product categories.
            - Includes only currently active product records.
            - Historical product versions are excluded.

        Sales Fact:
            - Combines sales transactions with customer and product keys.
            - Preserves sales measures such as amount, quantity, and price.
            - Uses dimension surrogate keys to establish relationships.

    Execution:
        Execute this script to create or refresh the Gold layer views.

    WARNING:
        Existing views with the same names are dropped before recreation.

================================================================================
*/


/*
================================================================================
    SECTION 1: CREATE CUSTOMER DIMENSION
    View: gold.dim_customers

    Description:
        Creates the customer dimension by integrating customer information
        from CRM and ERP Silver tables.

    Source Tables:
        1. silver.crm_cust_info
        2. silver.erp_cust_az12
        3. silver.erp_loc_a101

    Transformation Types:

        1. Surrogate Key Generation:
           Uses ROW_NUMBER() to generate a sequential customer key.

        2. Column Renaming:
           Maps source column names to business-friendly attribute names.

        3. Data Integration:
           Combines customer information with ERP demographic and location
           information using LEFT JOIN.

        4. Source Prioritization:
           Uses CRM as the primary source for gender.
           Uses ERP as a fallback when CRM gender is unavailable or 'n/a'.

        5. NULL Handling:
           Uses COALESCE() to replace missing ERP gender values with 'n/a'.

    Join Relationships:

        CRM Customer -> ERP Customer Demographics
            ci.cst_key = ca.cid

        CRM Customer -> ERP Customer Location
            ci.cst_key = la.cid

    Dimension Key:
        customer_key

    Business Key:
        customer_id

================================================================================
*/

-- =============================================================================
-- Create Dimension: gold.dim_customers
-- =============================================================================

-- Check whether the customer dimension view already exists.
-- If it exists, drop it before recreating the view.
IF OBJECT_ID('gold.dim_customers', 'V') IS NOT NULL
    DROP VIEW gold.dim_customers;
GO

-- Create the customer dimension view.
CREATE VIEW gold.dim_customers AS
SELECT

    -- Generate a sequential surrogate key for each customer.
    -- This key is used to establish relationships with the fact table.
    ROW_NUMBER() OVER (ORDER BY cst_id) AS customer_key,

    -- Preserve the original CRM customer identifier as the business key.
    ci.cst_id AS customer_id,

    -- Preserve the customer number originating from the CRM system.
    ci.cst_key AS customer_number,

    -- Customer descriptive attributes.
    ci.cst_firstname AS first_name,
    ci.cst_lastname AS last_name,

    -- Retrieve the customer's country from the ERP location table.
    la.cntry AS country,

    -- Retrieve the customer's marital status from CRM.
    ci.cst_marital_status AS marital_status,

    -- Apply source prioritization for customer gender.
    -- CRM is the primary source.
    -- If CRM contains 'n/a', use the ERP gender value instead.
    CASE
        WHEN ci.cst_gndr != 'n/a'
            THEN ci.cst_gndr

        -- COALESCE returns the first non-NULL expression.
        -- If ERP gender is NULL, return 'n/a'.
        ELSE COALESCE(ca.gen, 'n/a')

    END AS gender,

    -- Retrieve the customer's birth date from ERP demographics.
    ca.bdate AS birthdate,

    -- Preserve the original customer creation date from CRM.
    ci.cst_create_date AS create_date

FROM silver.crm_cust_info ci

-- Integrate additional customer demographic information from ERP.
-- LEFT JOIN preserves CRM customers even when no ERP match exists.
LEFT JOIN silver.erp_cust_az12 ca
    ON ci.cst_key = ca.cid

-- Integrate customer location information from ERP.
-- LEFT JOIN preserves CRM customers even when no location match exists.
LEFT JOIN silver.erp_loc_a101 la
    ON ci.cst_key = la.cid;
GO



/*
================================================================================
    SECTION 2: CREATE PRODUCT DIMENSION
    View: gold.dim_products

    Description:
        Creates the product dimension by integrating product information
        from CRM with product category information from ERP.

    Source Tables:
        1. silver.crm_prd_info
        2. silver.erp_px_cat_g1v2

    Transformation Types:

        1. Surrogate Key Generation:
           Uses ROW_NUMBER() to generate a sequential product key.

        2. Data Integration:
           Combines CRM product information with ERP category information
           using LEFT JOIN.

        3. Column Renaming:
           Maps source column names to business-friendly attribute names.

        4. Historical Data Filtering:
           Includes only product records where prd_end_dt IS NULL.

           These records represent the latest/current product versions
           according to the validity-date logic established in Silver.

    Join Relationship:

        CRM Products -> ERP Product Categories
            pn.cat_id = pc.id

    Dimension Key:
        product_key

    Business Key:
        product_id / product_number

================================================================================
*/

-- =============================================================================
-- Create Dimension: gold.dim_products
-- =============================================================================

-- Check whether the product dimension view already exists.
-- If it exists, drop it before recreating the view.
IF OBJECT_ID('gold.dim_products', 'V') IS NOT NULL
    DROP VIEW gold.dim_products;
GO

-- Create the product dimension view.
CREATE VIEW gold.dim_products AS
SELECT

    -- Generate a sequential surrogate key for each product.
    -- Ordering by product start date and product key provides
    -- a deterministic ordering when the combination is unique.
    ROW_NUMBER() OVER (
        ORDER BY pn.prd_start_dt, pn.prd_key
    ) AS product_key,

    -- Preserve the original product identifier from CRM.
    pn.prd_id AS product_id,

    -- Preserve the product business key.
    pn.prd_key AS product_number,

    -- Product descriptive attributes.
    pn.prd_nm AS product_name,

    -- Product category information.
    pn.cat_id AS category_id,

    -- Retrieve the product category from ERP.
    pc.cat AS category,

    -- Retrieve the product subcategory from ERP.
    pc.subcat AS subcategory,

    -- Retrieve the product maintenance information from ERP.
    pc.maintenance AS maintenance,

    -- Preserve the product cost from CRM.
    pn.prd_cost AS cost,

    -- Preserve the standardized product line.
    pn.prd_line AS product_line,

    -- Preserve the product start date.
    pn.prd_start_dt AS start_date

FROM silver.crm_prd_info pn

-- Integrate product category information from ERP.
-- LEFT JOIN preserves CRM products even when no category match exists.
LEFT JOIN silver.erp_px_cat_g1v2 pc
    ON pn.cat_id = pc.id

-- Include only current product records.
-- Historical product versions are excluded.
WHERE pn.prd_end_dt IS NULL;
GO



/*
================================================================================
    SECTION 3: CREATE SALES FACT
    View: gold.fact_sales

    Description:
        Creates the central fact view of the Star Schema.

        Combines sales transaction data from CRM with customer and product
        surrogate keys from the Gold dimension views.

    Source Objects:
        1. silver.crm_sales_details
        2. gold.dim_products
        3. gold.dim_customers

    Transformation Types:

        1. Dimension Key Lookup:
           Retrieves product_key by matching the sales product business key
           with the product dimension product number.

        2. Dimension Key Lookup:
           Retrieves customer_key by matching the sales customer identifier
           with the customer dimension customer ID.

        3. Fact-Dimension Integration:
           Combines transactional data with descriptive dimension keys
           using LEFT JOIN.

        4. Column Renaming:
           Maps source transaction columns to business-friendly names.

        5. Measure Preservation:
           Exposes sales amount, quantity, and price as fact measures.

    Join Relationships:

        Sales -> Product Dimension
            sd.sls_prd_key = pr.product_number

        Sales -> Customer Dimension
            sd.sls_cust_id = cu.customer_id

    Fact Measures:
        - sales_amount
        - quantity
        - price

    Dimension References:
        - product_key
        - customer_key

    Transaction Identifier:
        order_number

================================================================================
*/

-- =============================================================================
-- Create Fact Table: gold.fact_sales
-- =============================================================================

-- Check whether the sales fact view already exists.
-- If it exists, drop it before recreating the view.
IF OBJECT_ID('gold.fact_sales', 'V') IS NOT NULL
    DROP VIEW gold.fact_sales;
GO

-- Create the sales fact view.
CREATE VIEW gold.fact_sales AS
SELECT

    -- Preserve the sales transaction identifier.
    sd.sls_ord_num AS order_number,

    -- Retrieve the product surrogate key from the product dimension.
    -- This establishes the relationship between sales and products.
    pr.product_key AS product_key,

    -- Retrieve the customer surrogate key from the customer dimension.
    -- This establishes the relationship between sales and customers.
    cu.customer_key AS customer_key,

    -- Transaction date attributes.
    sd.sls_order_dt AS order_date,
    sd.sls_ship_dt AS shipping_date,
    sd.sls_due_dt AS due_date,

    -- Sales measures used for analytical calculations.
    sd.sls_sales AS sales_amount,
    sd.sls_quantity AS quantity,
    sd.sls_price AS price

FROM silver.crm_sales_details sd

-- Connect each sales transaction to its corresponding product dimension.
-- Match the CRM product business key with the Gold product number.
LEFT JOIN gold.dim_products pr
    ON sd.sls_prd_key = pr.product_number

-- Connect each sales transaction to its corresponding customer dimension.
-- Match the CRM customer identifier with the Gold customer ID.
LEFT JOIN gold.dim_customers cu
    ON sd.sls_cust_id = cu.customer_id;
GO



/*
================================================================================
    END OF SCRIPT

    Gold Layer Objects:

        DIMENSIONS:
            1. gold.dim_customers
            2. gold.dim_products

        FACT:
            1. gold.fact_sales

    Data Modeling:
        Star Schema

    Source:
        Silver Layer

    Usage Examples:

        -- Retrieve customer dimension data.
        SELECT * FROM gold.dim_customers;

        -- Retrieve product dimension data.
        SELECT * FROM gold.dim_products;

        -- Retrieve sales fact data.
        SELECT * FROM gold.fact_sales;

    Analytical Usage:
        These views can be consumed by BI tools and analytical applications
        to perform customer, product, and sales analysis.

================================================================================
*/
