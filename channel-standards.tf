# Channel tags for the stable CI entry point.
#
# A consumer pins the toolkit's `entry.yml` at one commit SHA and executes the revision a
# channel tag names. The tag therefore decides which shared CI code runs in every consumer.
# What protects it today is exactly this, and nothing else:
#
#   * the ruleset below (it still carries its original name, "Channel tags move only by a
#     reviewed promotion", although no review happens) refuses create, update, delete and
#     history rewrite of `refs/tags/channel/*` for every actor except its bypass identity;
#   * the `channel-release` environment holds no reviewer, administrators cannot bypass it,
#     and its branch policy admits only the default branch, so it gates the promotion
#     workflow without adding an approval step;
#   * `.github/workflows/channel-promote.yml` in the toolkit refuses to run when either
#     control is missing, and refuses a revision that is not on `main`, a preview version on
#     `stable`, a commit whose check runs or commit statuses are not all successful, and a
#     manifest that disagrees with `SOURCE_VERSION`.
#
# There is no approval step: any actor who may dispatch that workflow can promote a commit
# that passes those checks. Bypass is the organization admin role today because the
# promotion token is the owner's, so an organization admin can also move the tag directly;
# narrow it to the release app by setting `channel_release_bypass` to that integration.

variable "channel_publication_repositories" {
  description = "Public repositories whose channel tags move only through the promotion workflow"
  type        = set(string)
  default     = ["venus-os-ci-toolkit"]
}

variable "channel_release_bypass" {
  description = "Actor allowed to move channel tags past the ruleset; the release identity"
  type = object({
    actor_id    = optional(number)
    actor_type  = optional(string, "OrganizationAdmin")
    bypass_mode = optional(string, "always")
  })
  default = {}
}

locals {
  channel_publication_repositories = setintersection(
    var.channel_publication_repositories,
    local.release_public_repositories,
  )
  channel_release_bypass_actor = {
    actor_id    = lookup(var.channel_release_bypass, "actor_id", null)
    actor_type  = lookup(var.channel_release_bypass, "actor_type", "OrganizationAdmin")
    bypass_mode = lookup(var.channel_release_bypass, "bypass_mode", "always")
  }
}

resource "github_repository_ruleset" "channel_tags" {
  for_each    = local.channel_publication_repositories
  name        = "Channel tags move only by a reviewed promotion"
  repository  = each.value
  target      = "tag"
  enforcement = "active"

  bypass_actors {
    actor_id    = local.channel_release_bypass_actor.actor_id
    actor_type  = local.channel_release_bypass_actor.actor_type
    bypass_mode = local.channel_release_bypass_actor.bypass_mode
  }

  conditions {
    ref_name {
      include = ["refs/tags/channel/*"]
      exclude = []
    }
  }

  rules {
    creation         = true
    deletion         = true
    update           = true
    non_fast_forward = true
  }
}

resource "github_repository_environment" "channel_release" {
  for_each    = local.channel_publication_repositories
  repository  = each.value
  environment = "channel-release"

  # No reviewer: a promotion needs no human approval. Administrators cannot bypass the
  # environment's own rules either, so its branch policy still decides which ref deploys.
  can_admins_bypass = false

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

resource "github_repository_environment_deployment_policy" "channel_release" {
  for_each       = local.channel_publication_repositories
  repository     = each.value
  environment    = github_repository_environment.channel_release[each.key].environment
  branch_pattern = lookup(var.release_default_branches, each.value, "main")
}
