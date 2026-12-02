{% set object_name = database_name ~ env_suffix ~ '.SILVER.TD_DROP' -%}
DEFINE TABLE {{ object_name }} (
    TEST VARCHAR(1) COMMENT 'Test column'
    {{- audit_columns() }}
)
COMMENT = 'Test drop';
