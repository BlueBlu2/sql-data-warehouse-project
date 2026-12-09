/* ============================================================================
   tests/run_tests.sql
   Test runner: runs the Bronze checks, then Silver, then Gold, in order, and
   returns one result set with the summary:
   total checks, passed, failed, and the names of the failures.
   ----------------------------------------------------------------------------
   Important: this file uses the sqlcmd command (:r) to run the three files.
        In SSMS: Query > SQLCMD Mode (it must be enabled).
        From the command line:  sqlcmd -S . -d DataWarehouse -i run_tests.sql
   ----------------------------------------------------------------------------
   Safe to run more than once: every check clears its own old results before
   writing, and nothing is written to the data tables (reads only).
   ============================================================================ */

SET NOCOUNT ON;
GO

/* Start from a clean slate every run */
IF OBJECT_ID('tempdb..#test_results') IS NOT NULL
    DROP TABLE #test_results;
GO

CREATE TABLE #test_results (
    check_group VARCHAR(10)   NOT NULL,   -- Bronze / Silver / Gold
    check_id    VARCHAR(20)   NOT NULL,   -- check code
    check_name  NVARCHAR(200) NOT NULL,   -- check name as it appears in the output
    failed_rows INT           NOT NULL,   -- failing rows (expected 0)
    status      VARCHAR(4)    NOT NULL    -- PASS / FAIL
);
GO

/* --- 1) Bronze layer ----------------------------------------------------- */
:r D:\Work\code\SQL\test\quality_checks_bronze.sql

/* --- 2) Silver layer ----------------------------------------------------- */
:r D:\Work\code\SQL\test\quality_checks_silver.sql

/* --- 3) Gold layer ------------------------------------------------------- */
:r D:\Work\code\SQL\test\quality_checks_gold.sql

GO

/* ============================================================================
   Failed checks in detail (if any)
   ============================================================================ */
SELECT check_group, check_id, check_name, failed_rows, status
FROM #test_results
WHERE status = 'FAIL'
ORDER BY check_group DESC, check_id;
GO

/* ============================================================================
   Final summary - one result set
   ============================================================================ */
SELECT
    COUNT(*)                                                        AS total_checks,
    SUM(CASE WHEN status = 'PASS' THEN 1 ELSE 0 END)                AS passed_checks,
    SUM(CASE WHEN status = 'FAIL' THEN 1 ELSE 0 END)                AS failed_checks,
    ISNULL(
        STRING_AGG(CASE WHEN status = 'FAIL'
                        THEN CONCAT(check_id, N' - ', check_name)
                   END, N' | '),
        N'No failures'
    )                                                               AS failed_check_names
FROM #test_results;
GO

/* Clean up after ourselves */
IF OBJECT_ID('tempdb..#test_results') IS NOT NULL
    DROP TABLE #test_results;
GO
