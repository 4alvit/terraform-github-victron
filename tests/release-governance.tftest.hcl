variables {
  existing_webhook_url    = "https://example.invalid/webhook"
  existing_webhook_secret = "test-fixture-not-a-live-secret-32-bytes"
}

# Every run is a plan against a mocked provider in a disposable standalone copy.
mock_provider "github" {
  override_during = plan
  mock_data "github_repository" {
    defaults = {
      visibility = "public"
      archived   = false
    }
  }
  mock_data "github_user" {
    defaults = {
      id = "272257197"
    }
  }
}

override_resource {
  target = github_repository_pages.docs_portal

  override_during = plan
  values = {
    public = true
  }
}

run "empty_defaults_do_not_manage_repositories" {
  command = plan
  assert {
    condition = (
      length(github_repository_ruleset.release_quality_gate) == 0 &&
      length(github_repository_ruleset.immutable_release_tags) == 0 &&
      length(github_repository_environment.release_standard) == 0 &&
      length(github_actions_variable.release_publication_enabled) == 0
    )
    error_message = "Empty defaults must not create release governance resources."
  }
}

run "documentation_portal_requires_ci_without_release_channels" {
  command = plan

  variables {
    release_gate_repositories = ["docs-portal"]
  }

  assert {
    condition = (
      length(github_repository_ruleset.release_quality_gate) == 1 &&
      github_repository_ruleset.release_quality_gate["docs-portal"].repository == "docs-portal" &&
      one(one(github_repository_ruleset.release_quality_gate["docs-portal"].rules).required_status_checks).strict_required_status_checks_policy &&
      !one(one(github_repository_ruleset.release_quality_gate["docs-portal"].rules).required_status_checks).do_not_enforce_on_create &&
      one(one(one(github_repository_ruleset.release_quality_gate["docs-portal"].rules).required_status_checks).required_check).context == "CI gate" &&
      one(one(one(github_repository_ruleset.release_quality_gate["docs-portal"].rules).required_status_checks).required_check).integration_id == 15368
    )
    error_message = "The portal must require the strict GitHub Actions CI gate, not an unbound check name."
  }

  assert {
    condition = (
      length(local.release_protected_channel_repositories) == 0 &&
      length(github_repository_ruleset.immutable_release_tags) == 0 &&
      length(github_repository_environment.release_standard) == 0 &&
      length(github_repository_environment_deployment_policy.release_standard) == 0 &&
      length(github_actions_variable.release_publication_enabled) == 0
    )
    error_message = "Requiring portal CI must not enable release channels, version tags, release environments, or publication variables."
  }
}

run "public_protections_keep_publication_disabled" {
  command = plan
  variables {
    release_gate_repositories    = ["app", "checks-only"]
    release_channel_repositories = ["app"]
  }
  assert {
    condition = (
      length(github_repository_ruleset.release_quality_gate) == 2 &&
      length(github_repository_ruleset.immutable_release_tags) == 1 &&
      length(github_repository_environment.release_standard) == 1 &&
      github_actions_variable.release_publication_enabled["app"].value == "false"
    )
    error_message = "Adding protections must not enable publication or create environments for validation-only repositories."
  }
  assert {
    condition = alltrue([
      for gate in github_repository_ruleset.release_quality_gate : (
        (
          length([for actor in gate.bypass_actors : actor if actor.actor_type == local.owner_emergency_merge_actor.actor_type]) == 1 &&
          alltrue([
            for actor in gate.bypass_actors :
            coalesce(actor.actor_id, 0) == coalesce(local.owner_emergency_merge_actor.actor_id, 0) && actor.bypass_mode == "always"
            if actor.actor_type == local.owner_emergency_merge_actor.actor_type
          ]) &&
          length([for actor in gate.bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]) == 1
        ) &&
        one([for actor in gate.bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]).actor_id == 5 &&
        one([for actor in gate.bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]).actor_type == "RepositoryRole" &&
        one([for actor in gate.bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]).bypass_mode == "pull_request" &&
        gate.target == "branch" &&
        gate.enforcement == "active" &&
        one(one(gate.rules).required_status_checks).strict_required_status_checks_policy == true &&
        one(one(gate.rules).required_status_checks).do_not_enforce_on_create == false &&
        one(one(one(gate.rules).required_status_checks).required_check).context == "CI gate"
      )
    ])
    error_message = "Branch gates must retain strict CI, permanent owner bypass, and the existing administrator PR-only exception."
  }
  assert {
    condition     = length(github_repository_ruleset.immutable_release_tags["app"].bypass_actors) == 0
    error_message = "Administrator branch-merge policy must not permit immutable release tag rewrites."
  }
  assert {
    condition = (
      length(github_repository_environment.release_standard["app/release"].reviewers) == 0 &&
      github_repository_environment.release_standard["app/release"].prevent_self_review == false &&
      github_repository_environment.release_standard["app/release"].can_admins_bypass == true &&
      github_repository_environment_deployment_policy.release_standard["app/release"].branch_pattern == "main"
    )
    error_message = "Release environments must not declare required reviewers; keep administrator bypass and the default-branch-only policy."
  }
}

run "explicit_public_application_can_be_enabled" {
  command = plan
  variables {
    release_gate_repositories                = ["app"]
    release_channel_repositories             = ["app"]
    release_publication_enabled_repositories = ["app"]
  }
  assert {
    condition     = github_actions_variable.release_publication_enabled["app"].value == "true"
    error_message = "An explicitly enabled public application must receive the activation variable."
  }
}

run "private_repositories_receive_no_resources" {
  command = plan
  variables {
    release_gate_repositories    = ["private-app"]
    release_channel_repositories = ["private-app"]
  }
  override_data {
    target = data.github_repository.release_standard["private-app"]
    values = {
      visibility = "private"
    }
  }
  assert {
    condition = (
      length(github_repository_ruleset.release_quality_gate) == 0 &&
      length(github_repository_ruleset.immutable_release_tags) == 0 &&
      length(github_repository_environment.release_standard) == 0 &&
      length(github_actions_variable.release_publication_enabled) == 0
    )
    error_message = "Private repositories must not receive variables or protection changes."
  }
}

run "private_publication_is_rejected" {
  command = plan
  variables {
    release_channel_repositories             = ["private-app"]
    release_publication_enabled_repositories = ["private-app"]
  }
  override_data {
    target = data.github_repository.release_standard["private-app"]
    values = {
      visibility = "private"
    }
  }
  expect_failures = [data.github_repository.release_standard["private-app"]]
}

run "publication_requires_channel_membership" {
  command = plan
  variables {
    release_publication_enabled_repositories = ["not-a-release-app"]
  }
  expect_failures = [var.release_publication_enabled_repositories]
}

run "archived_repository_keeps_existing_gate" {
  command = plan
  variables {
    release_gate_repositories = ["archived-app"]
  }
  override_data {
    target = data.github_repository.release_standard["archived-app"]
    values = {
      visibility = "public"
      archived   = true
    }
  }
  assert {
    condition = (
      length(github_repository_ruleset.release_quality_gate) == 1 &&
      length(github_repository_ruleset.release_quality_gate["archived-app"].bypass_actors) == 0
    )
    error_message = "Do not change bypass permissions or remove existing CI gates on archived repositories."
  }
}

run "required_checks_are_bound_to_source_apps" {
  command = plan
  variables {
    release_gate_repositories = ["app"]
    release_external_checks = {
      app = { "CodeQL" = 57789, "SonarCloud Code Analysis" = 12526 }
    }
  }
  assert {
    condition = tomap({
      for check in one(one(github_repository_ruleset.release_quality_gate["app"].rules).required_status_checks).required_check :
      check.context => tonumber(check.integration_id)
    }) == tomap({ "CI gate" = 15368, "CodeQL" = 57789, "SonarCloud Code Analysis" = 12526 })
    error_message = "Native auto-merge must preserve every required external check and its source GitHub App."
  }
}

run "reusable_pins_are_immutable_and_public_only" {
  command = plan
  variables {
    workflow_pin_repositories = ["toolkit", "private-toolkit"]
  }
  override_data {
    target = data.github_repository.release_standard["private-toolkit"]
    values = { visibility = "private" }
  }
  assert {
    condition = (
      toset(keys(github_repository_ruleset.reusable_workflow_pins)) == toset(["toolkit"]) &&
      one(github_repository_ruleset.reusable_workflow_pins["toolkit"].rules).deletion &&
      one(github_repository_ruleset.reusable_workflow_pins["toolkit"].rules).update &&
      length(github_repository_ruleset.reusable_workflow_pins["toolkit"].bypass_actors) == 0 &&
      toset(one(one(github_repository_ruleset.reusable_workflow_pins["toolkit"].conditions).ref_name).include) == toset(["refs/tags/workflow-pins/*"])
    )
    error_message = "Protect immutable reusable workflow tags without enabling paid private repository rules."
  }
}

run "token_defaults_preserve_actions_approval" {
  command = plan
  variables {
    read_token_repositories = ["app"]
  }
  assert {
    condition = (
      length(github_workflow_repository_permissions.ci_defaults) == 1 &&
      github_workflow_repository_permissions.ci_defaults["app"].default_workflow_permissions == "read" &&
      github_workflow_repository_permissions.ci_defaults["app"].can_approve_pull_request_reviews
    )
    error_message = "Read-only defaults must preserve official Dependabot approval through Actions."
  }
}

run "audited_public_ci_preserves_existing_policy_by_default" {
  command = plan
  variables {
    release_gate_repositories = [".github", "inverter-control"]
  }
  assert {
    condition = (
      (
        length([for actor in github_repository_ruleset.release_quality_gate[".github"].bypass_actors : actor if actor.actor_type == local.owner_emergency_merge_actor.actor_type]) == 1 &&
        alltrue([
          for actor in github_repository_ruleset.release_quality_gate[".github"].bypass_actors :
          coalesce(actor.actor_id, 0) == coalesce(local.owner_emergency_merge_actor.actor_id, 0) && actor.bypass_mode == "always"
          if actor.actor_type == local.owner_emergency_merge_actor.actor_type
        ]) &&
        length([for actor in github_repository_ruleset.release_quality_gate[".github"].bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]) == 1
      ) &&
      (
        length([for actor in github_repository_ruleset.release_quality_gate["inverter-control"].bypass_actors : actor if actor.actor_type == local.owner_emergency_merge_actor.actor_type]) == 1 &&
        alltrue([
          for actor in github_repository_ruleset.release_quality_gate["inverter-control"].bypass_actors :
          coalesce(actor.actor_id, 0) == coalesce(local.owner_emergency_merge_actor.actor_id, 0) && actor.bypass_mode == "always"
          if actor.actor_type == local.owner_emergency_merge_actor.actor_type
        ]) &&
        length([for actor in github_repository_ruleset.release_quality_gate["inverter-control"].bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]) == 0
      )
    )
    error_message = "Inventory membership must preserve existing bypasses without adding a bypass where none exists."
  }
}

run "explicitly_enforced_public_ci_has_owner_exception" {
  command = plan
  variables {
    release_gate_repositories                = [".github"]
    public_security_enforcement_repositories = [".github"]
  }
  assert {
    condition = (
      length([for actor in github_repository_ruleset.release_quality_gate[".github"].bypass_actors : actor if actor.actor_type == local.owner_emergency_merge_actor.actor_type]) == 1 &&
      alltrue([
        for actor in github_repository_ruleset.release_quality_gate[".github"].bypass_actors :
        coalesce(actor.actor_id, 0) == coalesce(local.owner_emergency_merge_actor.actor_id, 0) && actor.bypass_mode == "always"
        if actor.actor_type == local.owner_emergency_merge_actor.actor_type
      ]) &&
      length([for actor in github_repository_ruleset.release_quality_gate[".github"].bypass_actors : actor if actor.actor_type != local.owner_emergency_merge_actor.actor_type]) == 0
    )
    error_message = "Audited public CI allows only the explicit owner exception."
  }
}


run "website_requires_review_without_changing_existing_gate_or_bypass" {
  command = plan
  variables {
    release_gate_repositories = ["victron-venus.github.io", "app"]
  }
  assert {
    condition = (
      one(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).pull_request).required_approving_review_count == 1 &&
      one(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).pull_request).dismiss_stale_reviews_on_push &&
      one(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).pull_request).require_last_push_approval &&
      one(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).pull_request).required_review_thread_resolution &&
      one(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).required_status_checks).strict_required_status_checks_policy &&
      { for check in one(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).required_status_checks).required_check : check.context => check.integration_id } == { "CI gate" = 15368 } &&
      github_repository_ruleset.release_quality_gate["victron-venus.github.io"].bypass_actors == github_repository_ruleset.release_quality_gate["app"].bypass_actors &&
      length(one(github_repository_ruleset.release_quality_gate["app"].rules).pull_request) == 0
    )
    error_message = "Only the website gains one current review; its strict CI and existing owner/administrator exceptions must remain unchanged."
  }
}

run "website_private_is_excluded" {
  command = plan
  variables {
    release_gate_repositories = ["victron-venus.github.io"]
  }
  override_data {
    target = data.github_repository.release_standard["victron-venus.github.io"]
    values = {
      visibility = "private"
      archived   = false
    }
  }
  assert {
    condition     = !contains(keys(github_repository_ruleset.release_quality_gate), "victron-venus.github.io")
    error_message = "Private website metadata must not receive public release policy."
  }
}

run "website_archived_does_not_gain_review" {
  command = plan
  variables {
    release_gate_repositories = ["victron-venus.github.io"]
  }
  override_data {
    target = data.github_repository.release_standard["victron-venus.github.io"]
    values = {
      visibility = "public"
      archived   = true
    }
  }
  assert {
    condition     = length(one(github_repository_ruleset.release_quality_gate["victron-venus.github.io"].rules).pull_request) == 0
    error_message = "Archived website policy must not gain new review enforcement."
  }
}
