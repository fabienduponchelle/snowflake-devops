#!/usr/bin/env bash
# =============================================================================
# export_env_secrets.sh: export to the next steps ($GITHUB_ENV) the DCM
# env_secrets declared in a manifest, from the secrets of the GitHub
# environment of the job (same name). The Snowflake CLI (3.24+) reads them
# from the shell and DCM masks them in plans, deployments and logs.
#
# Usage: SECRETS_JSON='${{ toJSON(secrets) }}' export_env_secrets.sh <manifest.yml>
# Always run the version of the trusted branch (never the PR version).
#
# Guards
# - A secret name declared under env_vars is refused: env_vars are NOT masked,
#   the value would appear in clear text in the plan (e.g. a PR comment).
# - github_token is never exported.
# - Values are never printed (GitHub masks them anyway).
# =============================================================================
set -euo pipefail

MANIFEST="${1:?usage: export_env_secrets.sh <manifest.yml>}"
SECRETS_JSON="${SECRETS_JSON:-{\}}"

AVAILABLE="$(jq -r 'keys[] | select(. != "github_token")' <<< "$SECRETS_JSON")"
DECLARED_SECRETS="$(yq -r '(.templating.env_secrets // []) | .[] | keys | .[]' "$MANIFEST")"
DECLARED_VARS="$(yq -r '(.templating.env_vars // []) | .[] | keys | .[]' "$MANIFEST")"

# A GitHub secret must never be rendered as a (non masked) env_var
for name in $DECLARED_VARS; do
  if grep -qx "$name" <<< "$AVAILABLE"; then
    echo "::error::$MANIFEST declares '$name' under env_vars, but '$name' is a secret: declare it under env_secrets (env_vars are not masked)."
    exit 1
  fi
done

for name in $DECLARED_SECRETS; do
  if [ "$name" = "github_token" ]; then continue; fi
  if ! grep -qx "$name" <<< "$AVAILABLE"; then
    echo "::warning::env_secret '$name' declared in $MANIFEST has no GitHub secret in this environment: the plan fails if a definition uses it."
    continue
  fi
  delimiter="EOF_$(openssl rand -hex 16)"
  {
    echo "${name}<<${delimiter}"
    jq -r --arg k "$name" '.[$k]' <<< "$SECRETS_JSON"
    echo "${delimiter}"
  } >> "$GITHUB_ENV"
  echo "env_secret exported: $name"
done
