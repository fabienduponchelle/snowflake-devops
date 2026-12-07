{% set object_name = 'DB_TEST' ~ env_suffix -%}
-- ============================================================================
-- Test database DB_TEST
-- Test object used to validate the DevOps pipeline (GitHub Actions + DCM) for the platform project
-- One per target: DB_TEST_DEV, DB_TEST_STAGING, DB_TEST_PROD, DB_TEST (CENTRALIZED)
-- ============================================================================
DEFINE DATABASE {{ object_name }}
COMMENT = 'Test database for the DevOps pipeline.';

-- -----------------------------------------------------------------------
-- Environment variable INIT (same pattern as the real platform project, tags.sql)
-- -----------------------------------------------------------------------
-- Skipped when INIT = TRUE (first deployment), created by the next normal deployment
{%- if _snow.env_var("INIT") != 'TRUE' %}

DEFINE SCHEMA {{ object_name }}.INIT_TEST
COMMENT = 'Test schema skipped when INIT = TRUE';
{%- endif %}
