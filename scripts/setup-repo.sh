#!/usr/bin/env bash
# One-time (idempotent) repo settings. Usage: scripts/setup-repo.sh owner/name
set -euo pipefail
repo="${1:?usage: scripts/setup-repo.sh owner/name}"

# Squash-only, PR title becomes the commit subject, branches auto-delete after merge.
gh api -X PATCH "repos/$repo" \
  -F allow_squash_merge=true -F allow_merge_commit=false -F allow_rebase_merge=false \
  -F delete_branch_on_merge=true -F allow_auto_merge=true \
  -f squash_merge_commit_title=PR_TITLE -f squash_merge_commit_message=PR_BODY >/dev/null

# main: PR + ci-ok. deploy/prod: only the deploy key. v* tags: only the release App
# (actor_id in release-tags.json is that App's ID). deploy/dev stays open: any branch may borrow dev.
for file in .github/rulesets/*.json; do
  name=$(jq -r .name "$file")
  id=$(gh api "repos/$repo/rulesets" -q ".[] | select(.name==\"$name\") | .id")
  if [ -n "$id" ]; then
    gh api -X PUT "repos/$repo/rulesets/$id" --input "$file" >/dev/null
  else
    gh api -X POST "repos/$repo/rulesets" --input "$file" >/dev/null
  fi
done

# Workflow tokens read-only by default, and Actions can't open or approve PRs (the release App does).
gh api -X PUT "repos/$repo/actions/permissions/workflow" \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false >/dev/null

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

# release and prod hold the keys that write v* tags and deploy/prod: only main may use them, and
# prod also needs a person to approve each deploy, admins included.
me=$(gh api user -q .id)
only_main='"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}'
gh api -X PUT "repos/$repo/environments/release" --input - >/dev/null <<<"{\"reviewers\": [], \"can_admins_bypass\": false, $only_main}"
gh api -X PUT "repos/$repo/environments/prod" --input - >/dev/null <<JSON
{"prevent_self_review": false, "reviewers": [{"type": "User", "id": $me}], "can_admins_bypass": false, $only_main}
JSON
for env in release prod; do
  gh api "repos/$repo/environments/$env/deployment-branch-policies" -q '.branch_policies[].name' | grep -qx main ||
    gh api -X POST "repos/$repo/environments/$env/deployment-branch-policies" -f name=main -f type=branch >/dev/null
  # can_admins_bypass is missing from GitHub's API docs, so check that it took.
  [ "$(gh api "repos/$repo/environments/$env" -q .can_admins_bypass)" = false ] ||
    echo "WARNING: in Settings > Environments > $env, untick 'Allow administrators to bypass'" >&2
done

echo "configured $repo"
