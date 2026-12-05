{% set object_name = database_name ~ env_suffix ~ '.SECURITY.SEC_TEST' -%}
-- ============================================================================
-- Test secret SEC_TEST
-- Test object used to validate the DevOps pipeline (GitHub Actions + DCM) for DCM secrets
-- Value: env_secret TEST_SECRET (manifest), supplied by the CI from the GitHub environment
-- secret TEST_SECRET (environment DCM_CENTRALIZED)
-- ⚠️ Never write a literal SECRET_STRING: the rendered definition is stored as plain text
--    on the DCM project stage
-- ============================================================================
DEFINE SECRET {{ object_name }}
TYPE = GENERIC_STRING
SECRET_STRING = {{ _snow.env_secret("TEST_SECRET") }}
COMMENT = 'Test secret for the DevOps pipeline : {{ _snow.env_secret("TEST_SECRET") }}';
