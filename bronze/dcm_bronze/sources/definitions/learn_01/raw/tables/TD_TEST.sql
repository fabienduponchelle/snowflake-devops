{% set object_name = database_name ~ env_suffix ~ '.RAW_LEARN_01.TD_TEST' -%}
-- ============================================================================
-- Bronze test table TD_TEST (data source LEARN_01)
-- Test table used to validate the DevOps pipeline (GitHub Actions + DCM)
-- ============================================================================
DEFINE TABLE {{ object_name }} (
    TEST VARCHAR(2) COMMENT 'Test column'
    {{- audit_columns() }}
)
COMMENT = 'Test table for the DevOps pipeline';
