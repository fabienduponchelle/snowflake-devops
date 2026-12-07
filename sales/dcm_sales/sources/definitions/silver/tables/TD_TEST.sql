{% set object_name = database_name ~ env_suffix ~ '.SILVER.TD_TEST' -%}
-- ============================================================================
-- Silver test table TD_TEST
-- Test table used to validate the DevOps pipeline (GitHub Actions + DCM)
-- ============================================================================
DEFINE TABLE {{ object_name }} (
    TEST VARCHAR(2) COMMENT 'Test column',
    TEST_2 VARCHAR(2) COMMENT 'Test column number 2 for the hotfix H1 step 10'
)
COMMENT = 'Test table for the DevOps pipeline';
