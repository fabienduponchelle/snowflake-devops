{% set object_name = database_name ~ env_suffix ~ '.PARAMETERS.TD_TEST' -%}
-- ============================================================================
-- Parameters test table TD_TEST
-- Test table used to validate the DevOps pipeline (GitHub Actions + DCM)
-- ============================================================================
DEFINE TABLE {{ object_name }} (
    TEST VARCHAR(2) COMMENT 'Test column'
    {{- audit_columns() }}
)
COMMENT = 'Test table for the DevOps pipeline';
