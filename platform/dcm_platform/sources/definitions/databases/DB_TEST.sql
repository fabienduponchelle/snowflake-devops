{% set object_name = 'DB_TEST' ~ env_suffix -%}
-- ============================================================================
-- Test database DB_TEST
-- Test object used to validate the DevOps pipeline (GitHub Actions + DCM) for the platform project
-- One per target: DB_TEST_DEV, DB_TEST_STAGING, DB_TEST_PROD, DB_TEST (CENTRALIZED)
-- ============================================================================
DEFINE DATABASE {{ object_name }}
COMMENT = 'Test database for the DevOps pipeline';
