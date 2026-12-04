#!/usr/bin/env bash
# =============================================================================
# check_manifest_account.sh: refuse a DCM manifest that targets another
# Snowflake account than the repository variable SNOWFLAKE_ACCOUNT.
# Run before any plan / deploy of unreviewed content (PR plans, DEV): the OIDC
# token must never be sent to another Snowflake account (it could be replayed).
#
# Usage: EXPECTED_ACCOUNT=<account> check_manifest_account.sh <manifest.yml>
# Always run the version of the trusted branch (never the PR version).
# =============================================================================
set -euo pipefail

MANIFEST="${1:?usage: check_manifest_account.sh <manifest.yml>}"

if [ -z "${EXPECTED_ACCOUNT:-}" ]; then
  echo "::error::Repository variable SNOWFLAKE_ACCOUNT is not set."
  exit 1
fi

ACCOUNTS="$(yq -r '.targets[].account_identifier' "$MANIFEST" | sort -u)"
if [ "$ACCOUNTS" != "$EXPECTED_ACCOUNT" ]; then
  echo "::error::$MANIFEST must target the account $EXPECTED_ACCOUNT only (found: $(echo $ACCOUNTS))."
  exit 1
fi
echo "Account checked: $EXPECTED_ACCOUNT ($MANIFEST)"
