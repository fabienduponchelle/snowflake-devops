#!/usr/bin/env bash
# =============================================================================
# dcm_matrix.sh: deployment matrix of the DCM projects (single source of truth
# for the project list, the deployment order and the GitHub environment used).
#
# Usage: dcm_matrix.sh [--root <dir>] <scope> [project ...]
#   --root   folder holding the projects (default: current folder). PR workflows
#            run THIS script from the base branch and point --root to the PR
#            checkout: the PR content is read as data, never executed.
#   scope:
#     dev             DCM_DEV of the standard projects (generated dev branch)
#     dev-privileged  DCM_DEV of the privileged projects (deployed from develop only)
#     staging         DCM_STAGING of every project
#     prod            DCM_PROD + centralized targets of every project
#     all             every target of every project (connection test)
#   project: project names to keep (none = every project; unknown names ignored)
#
# Output (stdout): JSON array, in deployment order, e.g.
#   [{"project":"platform","path":"platform/dcm_platform/","target":"DCM_PROD",
#     "environment":"DCM_PLATFORM_PROD","privileged":true}, ...]
#
# Rules
# - A project is a folder <name>/dcm_<name>/ holding a manifest.yml, at the root.
# - Order: DEPLOY_ORDER, then the other projects alphabetically. Inside a
#   project: DCM_DEV, DCM_STAGING, DCM_PROD, then the centralized targets.
# - GitHub environment (= OIDC identity = Snowflake service user):
#     centralized target (not DCM_DEV / DCM_STAGING / DCM_PROD) -> DCM_CENTRALIZED
#     privileged project, target DCM_<ENV>                     -> DCM_PLATFORM_<ENV>
#     standard project                                         -> the target name
# - Privileged projects (deployers with account-level privileges) are never
#   deployed from the generated dev branch (unreviewed code).
# =============================================================================
set -euo pipefail

# Dependencies first
DEPLOY_ORDER="platform governance common bronze master_data sales"
# Projects deployed from reviewed branches only, with dedicated identities
PRIVILEGED="platform governance"
ENV_TARGETS="DCM_DEV DCM_STAGING DCM_PROD"

ROOT="."
if [ "${1:-}" = "--root" ]; then ROOT="$2"; shift 2; fi
SCOPE="${1:?usage: dcm_matrix.sh [--root <dir>] <scope> [project ...]}"; shift
REQUESTED=" $* "

is_in() { [[ " $2 " == *" $1 "* ]]; }

# Every project of the repository
ALL=()
for manifest in "$ROOT"/*/dcm_*/manifest.yml; do
  [ -f "$manifest" ] || continue
  dir="${manifest%/manifest.yml}"            # <root>/<name>/dcm_<name>
  name="$(basename "$(dirname "$dir")")"
  if [ "$(basename "$dir")" = "dcm_${name}" ]; then ALL+=("$name"); fi
done

# Deployment order
ORDERED=()
for p in $DEPLOY_ORDER; do
  if is_in "$p" "${ALL[*]:-}"; then ORDERED+=("$p"); fi
done
for p in $(printf '%s\n' "${ALL[@]:-}" | sort); do
  if [ -n "$p" ] && ! is_in "$p" "${ORDERED[*]:-}"; then ORDERED+=("$p"); fi
done

ITEMS=()
for p in "${ORDERED[@]:-}"; do
  [ -n "$p" ] || continue
  if [ "$REQUESTED" != "  " ] && ! is_in "$p" "$REQUESTED"; then continue; fi
  manifest="$ROOT/$p/dcm_$p/manifest.yml"
  targets="$(yq -r '.targets | keys | .[]' "$manifest")"

  # Environment targets first, then the centralized ones
  SORTED=()
  for t in $ENV_TARGETS; do
    if grep -qx "$t" <<< "$targets"; then SORTED+=("$t"); fi
  done
  for t in $(sort <<< "$targets"); do
    if ! is_in "$t" "$ENV_TARGETS"; then SORTED+=("$t"); fi
  done

  privileged=false
  if is_in "$p" "$PRIVILEGED"; then privileged=true; fi

  for t in "${SORTED[@]:-}"; do
    [ -n "$t" ] || continue
    case "$SCOPE" in
      dev)            [ "$t" = "DCM_DEV" ] && [ "$privileged" = false ] || continue ;;
      dev-privileged) [ "$t" = "DCM_DEV" ] && [ "$privileged" = true ] || continue ;;
      staging)        [ "$t" = "DCM_STAGING" ] || continue ;;
      prod)           { [ "$t" = "DCM_PROD" ] || ! is_in "$t" "$ENV_TARGETS"; } || continue ;;
      all)            ;;
      *) echo "dcm_matrix.sh: unknown scope '$SCOPE'" >&2; exit 2 ;;
    esac

    if ! is_in "$t" "$ENV_TARGETS"; then
      environment="DCM_CENTRALIZED"
    elif [ "$privileged" = true ]; then
      environment="DCM_PLATFORM_${t#DCM_}"
    else
      environment="$t"
    fi

    ITEMS+=("$(jq -cn --arg project "$p" --arg path "$p/dcm_$p/" --arg target "$t" \
                --arg environment "$environment" --argjson privileged "$privileged" \
                '{project: $project, path: $path, target: $target, environment: $environment, privileged: $privileged}')")
  done
done

if [ ${#ITEMS[@]} -eq 0 ]; then
  echo '[]'
else
  printf '%s\n' "${ITEMS[@]}" | jq -s -c .
fi
