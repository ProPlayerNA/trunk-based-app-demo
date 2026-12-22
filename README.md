# trunk-based-app-demo

A small web application delivered with **trunk-based development** to two Kubernetes clusters
(dev and prod) through **ArgoCD**. Companion to
[trunk-based-python-demo](https://github.com/ProPlayerNA/trunk-based-python-demo), which covers
libraries.

```
PR (ci-ok green) ──squash──► main ──► build image :<sha> ──► deploy/dev branch ──► ArgoCD dev
                                                    │
                                 release-please updates the release PR (no deploy)
                                                    │
merge the release PR ──► same steps, then tag vX.Y.Z ──► approve ──► deploy/prod ──► ArgoCD prod
```

## The rules

- **One image per commit, built once.** Tagged with the full git SHA and deployed by digest, so
  overwriting a tag changes nothing. Dev and prod run the same bytes; only the config differs.
- **Every merge to main goes to dev.** Nothing to click.
- **Prod gets releases only.** Merging the release PR creates the tag, then the `deploy-prod` job
  waits for a reviewer in the `prod` GitHub Environment. Many small fixes can land on main (and
  dev) before you cut a release.
- **CI never talks to a cluster.** It writes the desired state to a git branch
  (`deploy/dev`, `deploy/prod`) and each cluster's ArgoCD pulls it. No cluster credentials in
  GitHub, and the clusters can sit behind a firewall (or on a laptop).

## Who or what can change prod

ArgoCD deploys whatever is on `deploy/prod`, so the question is who can write that branch.

| Who or what | Can it change prod? | What decides |
|---|---|---|
| Merged release PR + approval | **Yes, the only normal way** | `deploy-prod` gets the deploy key only after the `prod` approval |
| Re-run of an older release's `deploy-prod` (rollback) | Yes, with a new approval | same job, same gate |
| Merge to main that isn't a release | No | `deploy-prod` is skipped |
| `workflow_dispatch`, any branch | No | `release` and `deploy-prod` run on pushes to main only; the `prod` and `release` environments accept only main |
| Any other workflow or a direct push to `deploy/prod` | No | ruleset `protect-deploy-prod`: only the deploy key |
| Hand-made, moved or deleted `v*` tag | No, and refused | ruleset `protect-release-tags`: only the release App |
| Overwritten image tag in GHCR | No | `deploy/prod` pins the digest |
| Repository owner or cluster admin | **Yes, by changing the setup** | an owner can edit rulesets, environments and keys; a cluster admin can edit ArgoCD |

No ruleset lists a person as a bypass actor, and admins can't skip the `prod` approval. On a
personal repo nobody can stop the owner from editing those settings first. In an organization, put
the rulesets at organization level and require a second person: `prevent_self_review` on `prod` and
one approving review on `main`. This demo has one maintainer, so the same person merges and approves.

`ci-ok` comes from the pull request's own copy of `ci.yml`, so a PR can weaken its own checks. The
review is what catches that.

## Which version is running?

The app shows it on its home page and at `/version`:

```json
{"version": "0.2.0", "environment": "prod", "git_sha": "1a2b3c4..."}
```

- `git_sha` is baked into the image at build time (`--build-arg GIT_SHA`), so the image always
  knows where it came from.
- `version` and `environment` come from the deployment (a ConfigMap written to the deploy
  branch). The image is built before release-please decides the version number, so the version
  can't be baked in without rebuilding, and rebuilding for prod would break "build once".

| Environment | `version` looks like | URL (claude-cluster) |
|---|---|---|
| dev, after a merge | `main-1a2b3c4` | http://tbd-app-dev.localhost:8080 |
| dev, borrowed by a branch | `feat-login-1a2b3c4` | http://tbd-app-dev.localhost:8080 |
| prod | `0.2.0` | http://tbd-app-prod.localhost:8080 |

Other places that answer the same question: the `deploy/prod` branch history (one commit per
deploy), the `prod` environment's deployment history on GitHub (who approved, when), and
`kubectl get deploy tbd-app -o jsonpath='{..image}'`.

## Trying a branch on dev before opening a PR

**Actions → deliver → Run workflow → pick your branch.** The workflow builds that branch's image
and points dev at it. The release and prod jobs are skipped for anything but a push to main.

Dev is shared, so the next merge to main takes it back. That's fine for a small team. When people
start fighting over dev, give each PR its own preview environment instead (an ArgoCD
ApplicationSet with the Pull Request generator, one namespace per PR, deleted when the PR closes).

## Releasing

1. Merge PRs to main as usual. Each one reaches dev within a few minutes (ArgoCD polls every 3
   minutes by default).
2. release-please keeps one open PR, `chore(main): release X.Y.Z`, listing what will ship.
3. When you're ready, merge it. The same workflow tags `vX.Y.Z` and then asks for approval in the
   `prod` environment. Approve it from the run page.
4. ArgoCD in prod picks up the `deploy/prod` commit.

A GitHub App opens the release PR and creates the tag, so CI runs on it like on any other PR.

If another PR merges right after the release PR and its run creates the release first, the
`release` job fails instead of shipping that newer image. Prod stays as it was; cut a new release.

## Rolling back

- **Prod, fast:** open the `deliver` run of the release you want back (Actions → deliver → the
  `chore(main): release X.Y.Z` run), re-run its **deploy-prod** job, and approve. It redeploys that
  release's exact image. Roll forward the same way from the newer release's run. GitHub allows
  re-runs for 30 days.
- **Prod, always:** revert the bad commit on main and release a patch. Do this after a fast
  rollback too, otherwise the next release ships the bad commit again.
- **Dev:** merge the fix or revert; the next merge redeploys.

## Repository layout

```
app/server.py              the web app (standard library only)
tests/                     unit tests (python -m unittest)
Dockerfile                 image; GIT_SHA build arg
deploy/base/               Deployment, Service, HTTPRoute, version ConfigMap
deploy/overlays/{dev,prod} per-environment gateway, hostname, APP_ENV
scripts/promote.sh         writes deploy/ + pinned image + version to deploy/<env>
scripts/setup-repo.sh      rulesets, merge settings, dev/release/prod environments
.github/workflows/ci.yml       PR checks, rolled up into ci-ok
.github/workflows/deliver.yml  build → dev → release-please → prod
```

## ArgoCD side

Each cluster runs one ArgoCD Application that watches its branch of this repo:

| Environment | Branch | Namespace |
|---|---|---|
| dev | `deploy/dev` | `tbd-app-dev` |
| prod | `deploy/prod` | `tbd-app-prod` |

For this demo both Applications run in one cluster (claude-cluster's dev cluster), one namespace
per environment. With separate clusters or accounts, each cluster runs only its own Application
and the overlays change only the gateway and hostname. In claude-cluster they live in
`argocd/apps/overlays/dev/tbd-app.yaml`, in their own AppProject so the platform's project stays
limited to the platform repo.

## Mapping to ECS on AWS

The same design works with ECS, with two changes: `deploy-dev` and `deploy-prod` call
`aws-actions/amazon-ecs-deploy-task-definition` instead of `promote.sh`, and each job assumes an
IAM role in its own AWS account through GitHub OIDC, with the trust policy limited to
`repo:<org>/<repo>:environment:dev` or `:environment:prod`.

## Setup

```bash
scripts/setup-repo.sh ProPlayerNA/trunk-based-app-demo
```

Then create the two credentials by hand. Keep them in their environments, not as repository secrets:
a repository secret can be read by a workflow on any branch.

| Credential | Where | Used for |
|---|---|---|
| Deploy key with write access | `prod` environment secret `PROD_DEPLOY_KEY` | pushing `deploy/prod` |
| GitHub App (Contents, Issues, Pull requests: read and write), installed on this repo only | `release` environment variable `RELEASE_APP_CLIENT_ID` and secret `RELEASE_APP_PRIVATE_KEY`; its App ID goes in `.github/rulesets/release-tags.json` | release PR and `v*` tags |

`protect-deploy-prod` lets through every deploy key with write access, so keep it the only one.
