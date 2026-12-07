{% set object_name = database_name ~ env_suffix ~ '.OBSERVABILITY.VD_TEST' -%}
-- ============================================================================
-- Observability test view VD_TEST
-- Test object used to validate the DevOps pipeline (GitHub Actions + DCM) for the governance project
-- ============================================================================
DEFINE VIEW {{ object_name }} (
    TEST COMMENT 'Test column'
)
COMMENT = 'Test view for the DevOps pipeline.'
AS
SELECT 'OK' AS test;
