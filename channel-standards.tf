# Channel tags for the stable CI entry point.
#
# A consumer pins the toolkit's `entry.yml` at one commit SHA and executes the revision a
# channel tag names. The tag is therefore the thing that decides which shared CI code runs
# in every consumer, and it must move only through a reviewed promotion:
#
#   * the ruleset below refuses create, update, delete and history rewrite of
#     `refs/tags/channel/*` for everyone except the release identity;
#   * the `channel-release` environment holds a required reviewer for the promotion
#     workflow, and administrators cannot bypass it;
#   * `.github/workflows/channel-promote.yml` in the toolkit refuses to run when either
#     control is missing, so a channel cannot be created where it could not be protected.
#
# Bypass is the organization admin role today because the promotion token is the owner's.
# Narrow it to the release app by setting `channel_release_bypass` to that integration.

variable "channel_publication_repositories" {
  description = "Public repositories whose channel tags may be moved only by a reviewed promotion"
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

data "github_user" "channel_reviewer" {
  count    = length(local.channel_publication_repositories) > 0 ? 1 : 0
  username = var.release_reviewer_login
}

resource "github_repository_environment" "channel_release" {
  for_each    = local.channel_publication_repositories
  repository  = each.value
  environment = "channel-release"

  # Single-maintainer workflow: the owner may request and approve a promotion.
  prevent_self_review = false
  # Unlike the release environment, this one has no administrator bypass: moving the
  # shared CI payload is exactly the action that must always be reviewed.
  can_admins_bypass = false

  reviewers {
    users = [tonumber(data.github_user.channel_reviewer[0].id)]
  }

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
