#!/usr/bin/env bash
# =============================================================================
# dcm_clone.sh: steps of the PROD -> STAGING / DEV data clone
# (workflow .github/workflows/dcm_clone_prod_data.yml, one job per identity).
#
# Usage: dcm_clone.sh <step> [argument]
#   freeze            suspend the started root / standalone tasks and the active dynamic
#                     tables of the target databases, wait for running task executions;
#                     prints (stdout) the JSON state needed by "resume"
#   clone             clone each schema of the scope at CLONE_TS, give it to its deployer
#   platform          POC: DCM DEPLOY of the real platform project from the Snowflake Git
#                     repository (restores the schema-level GRANT INHERITED of the clones)
#   ownership         give the cloned child objects to their target owners
#   deploy-real <p>   POC: DCM DEPLOY of the real project <p> from the Snowflake Git repository
#   job-state         copy the PROD job states (TD_JOB_STATE) at CLONE_TS, renamed for the target
#   resume            resume what "freeze" suspended (FREEZE_STATE)
#
# Environment
#   TARGET_ENV       DEV | STAGING (PROD is refused)
#   SF_ROLE          role of the step (deploy-real: FR_DEPLOYER_<PROJECT>_<ENV>, computed)
#   SF_WAREHOUSE     warehouse (WH_RUNTIME_<ENV>)
#   SCOPE_FILE       .github/clone_scope.yml
#   CLONE_TS         clone point in time 'YYYY-MM-DD HH24:MI:SS +00:00' (clone, job-state)
#   FREEZE_STATE     JSON printed by "freeze" (resume)
#   DEPLOYMENT_ALIAS DCM deployment alias (platform, deploy-real)
#   GIT_REPOSITORY / GIT_BRANCH / GIT_ROOT  POC: Snowflake Git repository holding the real projects
#   INIT             DCM env_var INIT of the platform project (default FALSE)
#
# The Snowflake connection comes from the OIDC setup of the job (snow sql -x): the GitHub
# OIDC token exported by snowflakedb/snowflake-actions@v3 (SNOWFLAKE_TOKEN), refreshed when it expires.
# stdout is reserved for JSON outputs, logs go to stderr.
# =============================================================================
set -euo pipefail

STEP="${1:?usage: dcm_clone.sh <step> [argument]}"
case "${TARGET_ENV:-}" in
  DEV|STAGING) ;;
  *) echo "::error::TARGET_ENV must be DEV or STAGING (got '${TARGET_ENV:-}'): PROD is never a clone target." >&2; exit 1 ;;
esac
SUFFIX="_${TARGET_ENV}"
SCOPE_JSON="$(yq -o=json '.' "${SCOPE_FILE:-.github/clone_scope.yml}")"

log() { echo "$*" >&2; }

# -----------------------------------------------------------------------------
# OIDC token refresh
# snowflakedb/snowflake-actions@v3 (use-oidc) exports one GitHub OIDC token in SNOWFLAKE_TOKEN,
# and every "snow sql -x" opens a new session with it. A GitHub OIDC token lives about
# 5 minutes, while a step can wait much longer (running deployments / task executions):
# before each call, a token expiring within 60 s is replaced by a new one, requested
# with the same audience from the token endpoint of the job (valid for the whole job).
# -----------------------------------------------------------------------------
jwt_claim() {  # jwt_claim <token> <claim>
  local payload
  payload=$(cut -d. -f2 <<< "$1" | tr '_-' '/+')
  while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="${payload}="; done
  base64 -d <<< "$payload" 2>/dev/null | jq -r --arg c "$2" '.[$c] | if type == "array" then .[0] else . end'
}
refresh_token() {
  [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -n "${SNOWFLAKE_TOKEN:-}" ] || return 0   # outside GitHub Actions
  local exp audience
  exp=$(jwt_claim "$SNOWFLAKE_TOKEN" exp)
  if [ $(( exp - $(date +%s) )) -lt 60 ]; then
    audience=$(jwt_claim "$SNOWFLAKE_TOKEN" aud)
    SNOWFLAKE_TOKEN=$(curl -sSf -H "Authorization: bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN}" \
                        "${ACTIONS_ID_TOKEN_REQUEST_URL}&audience=$(jq -rn --arg a "$audience" '$a|@uri')" | jq -r .value)
    export SNOWFLAKE_TOKEN
    echo "::add-mask::${SNOWFLAKE_TOKEN}"
    log "OIDC token refreshed"
  fi
}
sql() {
  refresh_token
  snow sql -x --role "$SF_ROLE" --warehouse "$SF_WAREHOUSE" --format json -q "$1"
}
scope_rows() { jq -c '.schemas[]' <<< "$SCOPE_JSON"; }
scope_databases() { jq -r '[.schemas[].database] | unique | .[]' <<< "$SCOPE_JSON"; }

# -----------------------------------------------------------------------------
# DCM DEPLOY of a real project from the Snowflake Git repository (POC only).
# The real projects live in the private repository snowflake-learning, mirrored in
# Snowflake by the Git repository GIT_REPOSITORY (PAT stored in Snowflake): GitHub
# never sees their code.
# REAL LIFE (one repository holding every DCM project): no Git repository object,
# the job checks the branch of the environment out and deploys it with the
# Snowflake action, e.g. (see dcm_clone_prod_data.yml):
#   uses: snowflakedb/snowflake-actions/dcm/deploy@v3
#   with: { target: DCM_<ENV>, project-path: <project>/dcm_<project>/ }
# -----------------------------------------------------------------------------
deploy_from_git() {
  local dcm_project="$1" source_dir="$2" env_json="${3:-}"
  local path="@${GIT_REPOSITORY}/branches/${GIT_BRANCH}/${GIT_ROOT}/${source_dir}"
  log "Fetching ${GIT_REPOSITORY}"
  sql "ALTER GIT REPOSITORY ${GIT_REPOSITORY} FETCH" > /dev/null
  log "DCM DEPLOY ${dcm_project} (configuration ${TARGET_ENV}) from ${path}"
  if [ -n "$env_json" ]; then
    # ENVIRONMENT only accepts a bind variable: Snowflake Scripting block
    sql "EXECUTE IMMEDIATE \$\$
DECLARE
    env_json VARCHAR DEFAULT '${env_json}';
    rs RESULTSET;
BEGIN
    rs := (EXECUTE DCM PROJECT ${dcm_project}
        DEPLOY AS \"${DEPLOYMENT_ALIAS}\"
        USING CONFIGURATION ${TARGET_ENV}
        ENVIRONMENT (:env_json)
        FROM '${path}');
    RETURN TABLE(rs);
END;
\$\$" > /dev/null
  else
    sql "EXECUTE DCM PROJECT ${dcm_project}
    DEPLOY AS \"${DEPLOYMENT_ALIAS}\"
    USING CONFIGURATION ${TARGET_ENV}
    FROM '${path}'" > /dev/null
  fi
  log "Deployed: ${dcm_project}"
}

case "$STEP" in

  # ---------------------------------------------------------------------------
  freeze)
    TASKS='[]'; DTS='[]'
    for db in $(scope_databases); do
      tdb="${db}${SUFFIX}"
      # Root tasks of task graphs + standalone tasks = tasks without predecessor
      roots=$(sql "SHOW TASKS IN DATABASE ${tdb}" | jq -c '[.[]
        | select(.state == "started")
        | select((.predecessors | if type == "string" then (try fromjson catch []) else (. // []) end | length) == 0)]')
      for t in $(jq -r '.[] | "\"\(.database_name)\".\"\(.schema_name)\".\"\(.name)\""' <<< "$roots"); do
        log "Suspend task ${t}"
        sql "ALTER TASK ${t} SUSPEND" > /dev/null
        TASKS=$(jq -c --arg t "$t" '. + [$t]' <<< "$TASKS")
      done
      dts=$(sql "SHOW DYNAMIC TABLES IN DATABASE ${tdb}" | jq -c '[.[] | select(.scheduling_state == "ACTIVE")]')
      for d in $(jq -r '.[] | "\"\(.database_name)\".\"\(.schema_name)\".\"\(.name)\""' <<< "$dts"); do
        log "Suspend dynamic table ${d}"
        sql "ALTER DYNAMIC TABLE ${d} SUSPEND" > /dev/null
        DTS=$(jq -c --arg d "$d" '. + [$d]' <<< "$DTS")
      done
    done
    # A suspended root does not stop a run in progress: wait for it (max 30 minutes)
    for db in $(scope_databases); do
      tdb="${db}${SUFFIX}"
      waited=0
      while true; do
        running=$(sql "SELECT COUNT(*) AS n FROM TABLE(${tdb}.INFORMATION_SCHEMA.TASK_HISTORY(RESULT_LIMIT => 1000)) WHERE state = 'EXECUTING'" | jq -r '.[0].N // .[0].n')
        [ "$running" -eq 0 ] && break
        if [ "$waited" -ge 1800 ]; then
          log "::error::${running} task execution(s) still running in ${tdb} after 30 minutes."
          exit 1
        fi
        log "${running} task execution(s) running in ${tdb}: waiting..."
        sleep 30; waited=$((waited + 30))
      done
    done
    jq -c -n --argjson t "$TASKS" --argjson d "$DTS" '{tasks: $t, dynamic_tables: $d}'
    ;;

  # ---------------------------------------------------------------------------
  clone)
    : "${CLONE_TS:?CLONE_TS is required}"
    for row in $(scope_rows); do
      db=$(jq -r .database <<< "$row"); schema=$(jq -r .schema <<< "$row"); deployer=$(jq -r .deployer <<< "$row")
      src="${db}_PROD.${schema}"; tgt="${db}${SUFFIX}.${schema}"
      log "Clone ${src} -> ${tgt} at ${CLONE_TS}"
      # IGNORE HYBRID TABLES: a schema holding hybrid tables cannot be cloned (error); they are
      # skipped, then recreated EMPTY by the DCM deployment of the DATA job (no PROD data).
      sql "CREATE OR REPLACE SCHEMA ${tgt} CLONE ${src}
           AT (TIMESTAMP => TO_TIMESTAMP_TZ('${CLONE_TS}', 'YYYY-MM-DD HH24:MI:SS TZH:TZM'))
           IGNORE HYBRID TABLES" > /dev/null
      # The clone role owns the new schema: give it back to the target deployer
      sql "GRANT OWNERSHIP ON SCHEMA ${tgt} TO ROLE ${deployer}${SUFFIX} COPY CURRENT GRANTS" > /dev/null
    done
    ;;

  # ---------------------------------------------------------------------------
  platform)
    # POC: the real platform project is in the private repository (Snowflake Git repository).
    # REAL LIFE: DCM deploy of platform/dcm_platform from the checkout (see the workflow).
    deploy_from_git "DB_DEVOPS.DEPLOYMENT.DCM_PLATFORM${SUFFIX}" "platform/dcm_platform" \
      "{\"INIT\": \"${INIT:-FALSE}\"}"
    ;;

  # ---------------------------------------------------------------------------
  ownership)
    # A clone keeps the PROD owners on the child objects: give them to the target owners.
    # Object types of the cloned data schemas, as allowed by the platform schema access roles
    # (macro schema_access_roles, sections Bronze RAW_<SRC> / SILVER / GOLD):
    #   RAW_<SRC>: tables, external tables, iceberg tables
    #   SILVER:    tables (incl. hybrid), iceberg tables, dynamic tables, views, materialized
    #              views, sequences, types (+ variables, see below)
    #   GOLD:      tables (incl. hybrid), iceberg tables, dynamic tables, interactive tables,
    #              views, materialized views, semantic views
    # Owners (conventions): dynamic tables -> runtime owner; every other type -> deployer.
    # The transfer needs the object to be visible to the target deployer: the GRANT INHERITED
    # restored by the platform deployment give that visibility for each type listed here.
    # Not handled: variables (no GRANT INHERITED, hence not visible to the deployer).
    # A type absent from a schema changes nothing. Types marked "check" have a bulk ownership
    # transfer not validated yet: a failure only warns.
    DEPLOYER_TYPES=("TABLES" "EXTERNAL TABLES" "ICEBERG TABLES" "VIEWS" "MATERIALIZED VIEWS" "SEQUENCES"
                    "INTERACTIVE TABLES" "SEMANTIC VIEWS" "TYPES")
    RUNTIME_TYPES=("DYNAMIC TABLES")
    CHECK_TYPES=" INTERACTIVE_TABLES SEMANTIC_VIEWS TYPES "
    grant_all() {
      local type="$1" tgt="$2" role="$3"
      if sql "GRANT OWNERSHIP ON ALL ${type} IN SCHEMA ${tgt} TO ROLE ${role} COPY CURRENT GRANTS" > /dev/null; then
        log "  ${type} -> ${role}"
      elif [[ "$CHECK_TYPES" == *" ${type// /_} "* ]]; then
        log "::warning::Ownership transfer of ${type} in ${tgt} failed (bulk transfer not validated for this type): check the owners of these objects."
      else
        log "::error::Ownership transfer of ${type} in ${tgt} failed."
        exit 1
      fi
    }
    for row in $(scope_rows); do
      db=$(jq -r .database <<< "$row"); schema=$(jq -r .schema <<< "$row")
      deployer="$(jq -r .deployer <<< "$row")${SUFFIX}"; runtime="$(jq -r .runtime_owner <<< "$row")${SUFFIX}"
      tgt="${db}${SUFFIX}.${schema}"
      log "Ownership in ${tgt}"
      for type in "${DEPLOYER_TYPES[@]}"; do grant_all "$type" "$tgt" "$deployer"; done
      for type in "${RUNTIME_TYPES[@]}"; do grant_all "$type" "$tgt" "$runtime"; done
    done
    ;;

  # ---------------------------------------------------------------------------
  deploy-real)
    project="${2:?usage: dcm_clone.sh deploy-real <project>}"
    SF_ROLE="FR_DEPLOYER_${project^^}${SUFFIX}"   # owner of the real DCM project
    # POC only: real project from the Snowflake Git repository (see deploy_from_git)
    deploy_from_git "DB_DEVOPS.DEPLOYMENT.DCM_${project^^}${SUFFIX}" "${project}/dcm_${project}"
    ;;

  # ---------------------------------------------------------------------------
  job-state)
    : "${CLONE_TS:?CLONE_TS is required}"
    # The watermarks of the cloned databases must match the cloned data: copy the PROD
    # states AT CLONE_TS (same point in time as the clones), renamed _PROD -> _<ENV>, through
    # PRC_SET_JOB_STATE (only write path); delete the target states with no PROD equivalent
    # (next run = full load, idempotent MERGE).
    batch="CLONE_FROM_PROD_$(date -u +%Y%m%d_%H%M%S)"
    common_env="db_common${SUFFIX,,}"
    for db in $(scope_databases); do
      log "Job states of ${db}"
      result=$(sql "EXECUTE IMMEDIATE \$\$
DECLARE
    v_ts TIMESTAMP_TZ DEFAULT TO_TIMESTAMP_TZ('${CLONE_TS}', 'YYYY-MM-DD HH24:MI:SS TZH:TZM');
    v_source_db VARCHAR DEFAULT '${db}_PROD';
    v_target_db VARCHAR DEFAULT '${db}${SUFFIX}';
    v_batch VARCHAR DEFAULT '${batch}';
    v_target_job_name VARCHAR;
    v_state_key VARCHAR;
    v_state_value VARIANT;
    v_deleted INTEGER DEFAULT 0;
    v_copied INTEGER DEFAULT 0;
    rs_states RESULTSET;
BEGIN
    DELETE FROM ${common_env}.parameters.td_job_state t
    WHERE STARTSWITH(t.job_name, :v_target_db || '.')
    AND NOT EXISTS (
        SELECT 1
        FROM db_common_prod.parameters.td_job_state AT (TIMESTAMP => :v_ts) s
        WHERE s.job_name = :v_source_db || SUBSTR(t.job_name, LENGTH(:v_target_db) + 1)
        AND s.state_key = t.state_key
    );
    v_deleted := SQLROWCOUNT;

    rs_states := (
        SELECT
        s.job_name,
        s.state_key,
        s.state_value
        FROM db_common_prod.parameters.td_job_state AT (TIMESTAMP => :v_ts) s
        WHERE STARTSWITH(s.job_name, :v_source_db || '.')
    );
    FOR r IN rs_states DO
        v_target_job_name := v_target_db || SUBSTR(r.job_name, LENGTH(v_source_db) + 1);
        v_state_key := r.state_key;
        v_state_value := r.state_value;
        CALL ${common_env}.utility.prc_set_job_state(:v_target_job_name, :v_state_key, :v_state_value, :v_batch);
        v_copied := v_copied + 1;
    END FOR;

    RETURN OBJECT_CONSTRUCT('deleted', v_deleted, 'copied', v_copied, 'batch', v_batch);
END;
\$\$")
      log "  $(jq -c '.[0] | to_entries[0].value' <<< "$result" 2>/dev/null || echo "$result")"
    done
    ;;

  # ---------------------------------------------------------------------------
  resume)
    : "${FREEZE_STATE:?FREEZE_STATE is required}"
    # Dynamic tables first, then the tasks (a task graph refreshes its dynamic tables).
    # Only what "freeze" suspended: objects suspended on purpose stay suspended.
    for d in $(jq -r '.dynamic_tables[]' <<< "$FREEZE_STATE"); do
      log "Resume dynamic table ${d}"
      sql "ALTER DYNAMIC TABLE IF EXISTS ${d} RESUME" > /dev/null
    done
    for t in $(jq -r '.tasks[]' <<< "$FREEZE_STATE"); do
      log "Resume task ${t}"
      sql "ALTER TASK IF EXISTS ${t} RESUME" > /dev/null
    done
    # Report the dynamic tables still suspended (e.g. new in PROD, suspended by the clone)
    for db in $(scope_databases); do
      left=$(sql "SHOW DYNAMIC TABLES IN DATABASE ${db}${SUFFIX}" | jq -r '.[] | select(.scheduling_state != "ACTIVE") | "\(.database_name).\(.schema_name).\(.name)"')
      for d in $left; do log "::warning::Dynamic table ${d} is still suspended (not active before the clone): resume it if needed."; done
    done
    ;;

  *)
    echo "::error::Unknown step '${STEP}'." >&2
    exit 2
    ;;
esac
