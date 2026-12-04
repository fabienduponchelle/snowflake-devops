-- ============================================================================
-- Add audit columns
-- ============================================================================
-- Generates the DW_* technical (audit) columns to append at the end of a DEFINE TABLE statement.
--
-- PARAMETERS
-- - sections : list of optional sections to add on top of the base section, which is always added.
--   Allowed values: 'run', 'source', 'file', 'hash', 'scd2', 'soft_delete'.
--   Any other value makes the PLAN fail.
--
-- USAGE
-- Call the macro right after the last business column (no comma after it, the macro adds the commas).
-- Column order is fixed by the macro (base, run, source, file, hash, scd2, soft_delete). Whatever the order of the sections passed as parameter.
--
-- ----------------------------------------------------------------------------
-- SECTION base (always added)
-- ----------------------------------------------------------------------------
-- Minimal audit trail required on every table: when and by whom the row was inserted and last modified.
--
-- - DW_INSERTED_AT : DEFAULT SYSDATE() (UTC). Do not set it explicitly in INSERT / COPY INTO / MERGE WHEN NOT MATCHED. Never updated afterwards.
-- - DW_INSERTED_BY : CURRENT_USER() on insert. Never updated afterwards.
-- - DW_UPDATED_AT : SYSDATE() (UTC) on insert AND on every UPDATE / MERGE WHEN MATCHED, so that it always holds the last change (incremental reads).
-- - DW_UPDATED_BY : CURRENT_USER(), same rule as DW_UPDATED_AT.
--
-- ----------------------------------------------------------------------------
-- SECTION run
-- ----------------------------------------------------------------------------
-- Fine-grained execution traceability: links a row to the pipeline, job, role that wrote it. Used for debugging, RBAC audit and targeted reprocessing. Mostly useful in BRONZE and SILVER.
--
-- - DW_BATCH : pipeline run identifier, same value for every row loaded by the same run. In a task graph: SYSTEM$TASK_RUNTIME_INFO('CURRENT_TASK_GRAPH_RUN_GROUP_ID'). With an external orchestrator: run id passed as a procedure parameter.
-- - DW_JOB : name of the process that wrote the row. In a task:SYSTEM$TASK_RUNTIME_INFO('CURRENT_TASK_NAME'). In a procedure: its fully qualified name as a constant.
-- - DW_ROLE : CURRENT_ROLE() on write.
--
-- ----------------------------------------------------------------------------
-- SECTION source
-- ----------------------------------------------------------------------------
-- Source-side information: measure data freshness (lag between the source and the warehouse), drive incremental loads (watermark).
--
-- - DW_EXTRACTED_AT : extraction timestamp provided by the source or the ingestion tool, converted to UTC. For COPY INTO without such information: CONVERT_TIMEZONE('UTC', METADATA$START_SCAN_TIME)::TIMESTAMP_NTZ.
-- - DW_SOURCE_UPDATED_AT : last modification timestamp of the record in the source (e.g. LAST_MODIFIED column), converted to UTC with CONVERT_TIMEZONE('<source tz>', 'UTC', <col>).
--
-- ----------------------------------------------------------------------------
-- SECTION file
-- ----------------------------------------------------------------------------
-- File lineage for tables loaded with COPY INTO or Snowpipe: trace any row back to its file and line, reload or purge per file. Mostly BRONZE.
--
-- - DW_SOURCE_FILE : METADATA$FILENAME in the COPY INTO transformation, or INCLUDE_METADATA = (DW_SOURCE_FILE = METADATA$FILENAME) with MATCH_BY_COLUMN_NAME.
-- - DW_SOURCE_FILE_ROW : METADATA$FILE_ROW_NUMBER.
-- - DW_SOURCE_FILE_MODIFIED_AT : METADATA$FILE_LAST_MODIFIED.
--
-- ----------------------------------------------------------------------------
-- SECTION hash
-- ----------------------------------------------------------------------------
-- Change detection and keys: the hash key gives a single fixed-size join key (Data Vault style), the hashdiff lets MERGE / SCD logic compare one column instead of every attribute. Mostly SILVER.
--
-- - DW_HASH_KEY : MD5_BINARY of the business key columns, normalized: MD5_BINARY(CONCAT_WS('||', COALESCE(UPPER(TRIM(<k1>)), '#NULL#'), ...)).
-- - DW_HASH_DIFF : MD5_BINARY of the descriptive attributes, always in the same column order: MD5_BINARY(CONCAT_WS('||', COALESCE(TO_VARCHAR(<a1>), '#NULL#'), COALESCE(TO_VARCHAR(<a2>), '#NULL#'), ...)). The '||' separator and the '#NULL#' sentinel avoid collisions ('A','BC' vs 'AB','C'; NULL vs '').
--
-- ----------------------------------------------------------------------------
-- SECTION scd2
-- ----------------------------------------------------------------------------
-- Slowly Changing Dimension type 2: keeps every version of a record with its validity period, for point-in-time queries. SILVER / GOLD dimensions.
--
-- - DW_VALID_FROM : business effective timestamp of the version if known, otherwise the load timestamp (SYSDATE()).
-- - DW_VALID_TO : DEFAULT '9999-12-31' for the current version. When a new version arrives, set it to the DW_VALID_FROM of the new version (exclusive upper bound).
-- - DW_IS_CURRENT : DEFAULT TRUE. Set to FALSE when the version is closed.
--
-- ----------------------------------------------------------------------------
-- SECTION soft_delete
-- ----------------------------------------------------------------------------
-- Logical deletion: records deleted in the source are flagged instead of being physically removed, to keep the audit trail and propagate deletions downstream.
--
-- - DW_IS_DELETED : DEFAULT FALSE. Set to TRUE when the record disappears from a full extract, or on a delete event (CDC, or stream with METADATA$ACTION = 'DELETE' AND METADATA$ISUPDATE = FALSE).
-- - DW_DELETED_AT : SYSDATE() when the row is flagged as deleted (or the deletion timestamp provided by the source, in UTC).
-- ============================================================================
{%- macro audit_columns(sections=[]) -%}

    {%- set section_order = ['base', 'run', 'source', 'file', 'hash', 'scd2', 'soft_delete'] -%}

    {%- set section_labels = {
        'base': 'AUDIT - BASE',
        'run': 'AUDIT - RUN',
        'source': 'AUDIT - SOURCE',
        'file': 'AUDIT - FILE',
        'hash': 'AUDIT - HASH',
        'scd2': 'AUDIT - SCD2',
        'soft_delete': 'AUDIT - SOFT DELETE'
    } -%}

    {%- set catalog = {
        'base': [
            {'name': 'DW_INSERTED_AT', 'type': 'TIMESTAMP_NTZ(9)', 'default': 'SYSDATE()', 'comment': 'Row insertion timestamp (UTC)'},
            {'name': 'DW_INSERTED_BY', 'type': 'VARCHAR(255)', 'default': none, 'comment': 'User or service account that inserted the row'},
            {'name': 'DW_UPDATED_AT', 'type': 'TIMESTAMP_NTZ(9)', 'default': none, 'comment': 'Last modification timestamp (UTC)'},
            {'name': 'DW_UPDATED_BY', 'type': 'VARCHAR(255)', 'default': none, 'comment': 'User or service account of the last modification'}
        ],
        'run': [
            {'name': 'DW_BATCH', 'type': 'VARCHAR(255)', 'default': none, 'comment': 'Pipeline run identifier'},
            {'name': 'DW_JOB', 'type': 'VARCHAR(255)', 'default': none, 'comment': 'Task, procedure or job that wrote the row'},
            {'name': 'DW_ROLE', 'type': 'VARCHAR(255)', 'default': none, 'comment': 'Snowflake role used to write the row'}
        ],
        'source': [
            {'name': 'DW_EXTRACTED_AT', 'type': 'TIMESTAMP_NTZ(9)', 'default': none, 'comment': 'Extraction timestamp from the source (UTC)'},
            {'name': 'DW_SOURCE_UPDATED_AT', 'type': 'TIMESTAMP_NTZ(9)', 'default': none, 'comment': 'Last modification timestamp in the source (UTC), incremental watermark'}
        ],
        'file': [
            {'name': 'DW_SOURCE_FILE', 'type': 'VARCHAR(1024)', 'default': none, 'comment': 'Source file name (METADATA$FILENAME)'},
            {'name': 'DW_SOURCE_FILE_ROW', 'type': 'NUMBER(38,0)', 'default': none, 'comment': 'Row number in the source file (METADATA$FILE_ROW_NUMBER)'},
            {'name': 'DW_SOURCE_FILE_MODIFIED_AT', 'type': 'TIMESTAMP_NTZ(9)', 'default': none, 'comment': 'Source file last modification timestamp (METADATA$FILE_LAST_MODIFIED)'}
        ],
        'hash': [
            {'name': 'DW_HASH_KEY', 'type': 'BINARY(16)', 'default': none, 'comment': 'MD5 binary hash of the business key'},
            {'name': 'DW_HASH_DIFF', 'type': 'BINARY(16)', 'default': none, 'comment': 'MD5 binary hash of the descriptive attributes'}
        ],
        'scd2': [
            {'name': 'DW_VALID_FROM', 'type': 'TIMESTAMP_NTZ(9)', 'default': none, 'comment': 'Version validity start (UTC)'},
            {'name': 'DW_VALID_TO', 'type': 'TIMESTAMP_NTZ(9)', 'default': "'9999-12-31 00:00:00'::TIMESTAMP_NTZ(9)", 'comment': 'Version validity end (UTC), exclusive'},
            {'name': 'DW_IS_CURRENT', 'type': 'BOOLEAN', 'default': 'TRUE', 'comment': 'TRUE for the current version'}
        ],
        'soft_delete': [
            {'name': 'DW_IS_DELETED', 'type': 'BOOLEAN', 'default': 'FALSE', 'comment': 'TRUE if the row is logically deleted'},
            {'name': 'DW_DELETED_AT', 'type': 'TIMESTAMP_NTZ(9)', 'default': none, 'comment': 'Logical deletion timestamp (UTC)'}
        ]
    } -%}

    {%- set selected = ['base'] + sections -%}

    {#- "Unknown section: emit an invalid identifier so that the PLAN fails explicitly" -#}
    {%- for s in sections -%}
        {%- if s not in section_order -%}
            {{- '\n, AUDIT_COLUMNS_ERROR_UNKNOWN_SECTION_' ~ s -}}
        {%- endif -%}
    {%- endfor -%}

    {#- "Columns, section by section, in the fixed order" -#}
    {%- for section in section_order -%}
        {%- if section in selected -%}
            {{- '\n/* ---- ' ~ section_labels[section] ~ ' ---- */' -}}
            {%- for col in catalog[section] -%}
                {%- set default_clause = (' DEFAULT ' ~ col.default) if col.default is not none else '' -%}
                {{- '\n, ' ~ col.name ~ ' ' ~ col.type ~ default_clause ~ " COMMENT '" ~ col.comment ~ "'" -}}
            {%- endfor -%}
        {%- endif -%}
    {%- endfor -%}

{%- endmacro -%}
