#!/usr/bin/env bash
# =============================================================================
# check_pr_mergeable.sh: fail with a clear message when a pull request conflicts
# with its base branch.
# A conflicting PR has no merge commit (refs/pull/<n>/merge): the plan workflows
# could not check it out ("couldn't find remote ref refs/pull/<n>/merge").
#
# Usage: GH_TOKEN=... check_pr_mergeable.sh <pr_number>
# GitHub computes the mergeability asynchronously (UNKNOWN right after a push):
# waits up to 60 seconds for the answer, then lets the workflow go on.
# =============================================================================
set -euo pipefail

PR_NUMBER="${1:?usage: check_pr_mergeable.sh <pr_number>}"

for attempt in $(seq 1 12); do
  PR_JSON=$(gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json mergeable,baseRefName,headRefName)
  STATE=$(jq -r .mergeable <<< "$PR_JSON")
  [ "$STATE" != "UNKNOWN" ] && break
  echo "Mergeability of PR #${PR_NUMBER} not computed yet: waiting..."
  sleep 5
done

BASE=$(jq -r .baseRefName <<< "$PR_JSON")
HEAD=$(jq -r .headRefName <<< "$PR_JSON")

case "$STATE" in
  MERGEABLE)
    echo "PR #${PR_NUMBER} (${HEAD} -> ${BASE}): no conflict."
    ;;
  CONFLICTING)
    if [ "$BASE" = "main" ]; then
      HOW="hotfix: recreate the branch from an up-to-date origin/main (Git: Fetch, then Create Branch From origin/main), or merge origin/main into it and resolve the conflict"
    else
      HOW="click Update branch / Resolve conflicts in the PR, or merge origin/${BASE} into the branch locally and resolve the conflict"
    fi
    echo "::error::PR #${PR_NUMBER} (${HEAD} -> ${BASE}) conflicts with ${BASE}: nothing can be planned. Fix: ${HOW}. The plan restarts on the next push."
    {
      echo "### ❌ PR #${PR_NUMBER} conflicts with \`${BASE}\`"
      echo "- No plan: a conflicting PR has no merge result to plan."
      echo "- Fix: ${HOW}."
    } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    exit 1
    ;;
  *)
    echo "::warning::Mergeability of PR #${PR_NUMBER} still unknown after 60 seconds: going on."
    ;;
esac
