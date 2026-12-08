{% set object_name = database_name ~ env_suffix ~ '.SILVER.TD_TEST' -%}
-- ============================================================================
-- Silver test table TD_TEST
-- Test table used to validate the DevOps pipeline (GitHub Actions + DCM)
-- ============================================================================
DEFINE TABLE {{ object_name }} (
    TEST VARCHAR(10) COMMENT 'Test column / hotfix test',
    SNOW VARCHAR(10) COMMENT 'From Snowflake'
)
COMMENT = 'Test table for the DevOps pipeline';
