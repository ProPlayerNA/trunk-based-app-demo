#!/usr/bin/env bash
# One-time (idempotent) repo settings. Usage: scripts/setup-repo.sh owner/name
set -euo pipefail
repo="${1:?usage: scripts/setup-repo.sh owner/name}"

# Squash-only, PR title becomes the commit subject, branches auto-delete after merge.
gh api -X PATCH "repos/$repo" \
  -F allow_squash_merge=true -F allow_merge_commit=false -F allow_rebase_merge=false \
  -F delete_branch_on_merge=true -F allow_auto_merge=true \
  -f squash_merge_commit_title=PR_TITLE -f squash_merge_commit_message=PR_BODY >/dev/null

# Protect main (deploy/* branches are written by CI and stay unprotected).
id=$(gh api "repos/$repo/rulesets" -q '.[] | select(.name=="protect-trunk") | .id')
if [ -n "$id" ]; then
  gh api -X PUT "repos/$repo/rulesets/$id" --input .github/rulesets/main.json >/dev/null
else
  gh api -X POST "repos/$repo/rulesets" --input .github/rulesets/main.json >/dev/null
fi

# Workflow tokens read-only by default; Actions may open PRs (release-please without an app).
gh api -X PUT "repos/$repo/actions/permissions/workflow" \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true >/dev/null

# Security: secret scanning + push protection, vulnerability alerts (Renovate reads them).
gh api -X PATCH "repos/$repo" --input - >/dev/null <<'JSON'
{"security_and_analysis": {"secret_scanning": {"status": "enabled"}, "secret_scanning_push_protection": {"status": "enabled"}}}
JSON
gh api -X PUT "repos/$repo/vulnerability-alerts" >/dev/null
gh api -X DELETE "repos/$repo/automated-security-fixes" >/dev/null   # Renovate opens the security PRs

# dev: any branch may deploy (that's how a feature branch borrows dev). No approval.
gh api -X PUT "repos/$repo/environments/dev" --input - >/dev/null <<'JSON'
{"reviewers": [], "deployment_branch_policy": null}
JSON

# prod: only main, and a person must approve each deploy.
me=$(gh api user -q .id)
gh api -X PUT "repos/$repo/environments/prod" --input - >/dev/null <<JSON
{"prevent_self_review": false, "reviewers": [{"type": "User", "id": $me}],
 "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
gh api "repos/$repo/environments/prod/deployment-branch-policies" -q '.branch_policies[].name' | grep -qx main ||
  gh api -X POST "repos/$repo/environments/prod/deployment-branch-policies" -f name=main -f type=branch >/dev/null

echo "configured $repo"
