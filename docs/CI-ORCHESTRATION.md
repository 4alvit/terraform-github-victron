# CI orchestration

Quality gate owns pull request and merge queue validation. The release pipeline
owns default branch and nightly checks for applications; validation-only projects
run those events through Quality gate. Callable validators do not launch duplicate
runs. Superseded PR runs are cancelled, and validation jobs have explicit timeouts.

The required CI configuration contracts check CodeQL pin compatibility, validation
triggers, timeouts, and complete gate dependencies. Dependency Review, where present,
blocks the same gate for pull requests and reports other events as not applicable.
Renovate groups CodeQL actions and the related toolkit pins into one reviewed CI update.

Auto-merge verifies strict branch protection for CI gate, requests native GitHub
auto-merge, and exits. GitHub waits for CI, external checks and required reviews.
External check contexts retain their required status and are bound to their source GitHub App. Removing automerge
or converting a PR to draft disables an existing request. The metadata-only workflow
runs from the trusted base without executing PR code. BOT_PAT remains the merger token;
The retained legacy Dependabot approval route uses GITHUB_TOKEN; ordinary reviewed
PR approval uses the bot's BOT_PAT. New dependency PRs come from Renovate and follow
the existing CI and approval policy.

Actions policies that allow `pull_request_target` have no Terraform resource, so
`scripts/check_actions_policies.py` compares every workflow `on` block with the live
repository policies during validation. It fails when a `pull_request_target` workflow has
no covering policy, when a policy does not allow an event the workflow declares, and when a
policy path no longer names a `pull_request_target` workflow. The live comparison reads the
`ACTIONS_POLICY_TOKEN` secret, which needs repository administration read; without that
secret the step is skipped with a warning and the offline drift tests still run in
`scripts/ci.sh`.

## Where validation runs

This repository picks its runner with variables rather than with a ladder:
`CI_RUNNER_MODE` decides whether a self-hosted provider is used at all, and
`CI_RUNNER_LABELS` names the label set every job of the quality gate then asks
for. The estate's order is fixed — GitHub-hosted, then run.cloud, then
Blacksmith, and only if all three cannot start a job the private runner in k3s —
and a repository on the last rung is saying so here, not only in its settings.

Since 2026-12-15 every job runs on `["self-hosted","jit-ci-terraform-github-victron"]`,
served by the jit runner broker (`4alvit/k3s-self-healing`,
`deployments/16-jit-runner-broker`). The broker creates one runner per queued job
and removes it when the job ends, so nothing idles between runs and a job is only
ever taken by a runner created for it. Before the change the repository was on
GitHub-hosted.

Rollback is `CI_RUNNER_MODE=github` with `CI_RUNNER_LABELS` unset: GitHub-hosted
needs no runner provisioned behind it. Any other label set requires a listener
that is actually running — a label that names no runner leaves every job of the
gate queued instead of failing, which reads as a broken workflow rather than a
missing runner.
