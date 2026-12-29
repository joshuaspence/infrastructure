variable "github_actions_organization_secrets" {
  description = "Values of the `spence-com-au` organization's Actions secrets, keyed by secret name."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for value in values(var.github_actions_organization_secrets) : value != ""])
    error_message = "An empty value would overwrite the secret on GitHub."
  }
}

variable "github_actions_repository_secrets" {
  description = "Values of Actions secrets in `spence-com-au` repositories, keyed by repository name and then secret name."
  type        = map(map(string))
  default     = {}

  validation {
    condition     = alltrue(flatten([for secrets in values(var.github_actions_repository_secrets) : [for value in values(secrets) : value != ""]]))
    error_message = "An empty value would overwrite the secret on GitHub."
  }
}

variable "github_actions_repository_variables" {
  description = "Values of Actions variables in `spence-com-au` repositories, keyed by repository name and then variable name."
  type        = map(map(string))
  default     = {}
}

data "github_organization" "main" {
  name = "spence-com-au"

  # Members' email addresses would need the `read:user` scope, which the token does not have.
  summary_only = true
}

resource "github_organization_settings" "main" {
  name          = "spence.com.au"
  blog          = "https://spence.com.au"
  billing_email = googleworkspace_user.main["josh"].primary_email
  location      = "Australia"

  has_organization_projects                = false
  has_repository_projects                  = false
  members_can_create_internal_repositories = false
}

resource "github_actions_organization_workflow_permissions" "main" {
  organization_slug            = data.github_organization.main.login
  default_workflow_permissions = "read"

  # `spence-com-au/claude-code-action` approves pull requests with `github.token`.
  can_approve_pull_request_reviews = true
}

# `homelab/playbooks/github-runner.yaml` registers runners into this group by name.
resource "github_actions_runner_group" "homelab" {
  name       = "Homelab"
  visibility = "all"
}

data "github_app" "pogo_utils_bot" {
  slug = "pogo-utils-bot"
}

resource "github_app_installation_repositories" "pogo_utils_bot" {
  # TODO: Look this up with `data.github_organization_app_installations` again once
  # [integrations/terraform-provider-github#3742](https://github.com/integrations/terraform-provider-github/issues/3742)
  # is fixed. The organization's installations API returns a `null` entry that crashes the provider.
  installation_id       = 174127955
  selected_repositories = ["pogo-utils"]
}

data "github_app" "repo_file_sync" {
  slug = "repo-file-sync-bot"
}

data "github_app" "uploads_sh" {
  slug = "uploads-sh"
}

data "github_repository" "organization_meta" {
  full_name = "${data.github_organization.main.login}/.github"
}

resource "github_organization_ruleset" "block_force_pushes" {
  name        = "Block force pushes"
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }

    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    non_fast_forward = true
  }
}

resource "github_organization_ruleset" "common_workflows" {
  name        = "Common workflows"
  target      = "branch"
  enforcement = "active"

  # Repository role 5 is the built-in admin role.
  bypass_actors {
    actor_id    = 5
    actor_type  = "RepositoryRole"
    bypass_mode = "pull_request"
  }

  dynamic "bypass_actors" {
    for_each = toset([data.github_app.pogo_utils_bot, data.github_app.repo_file_sync])

    content {
      actor_id    = bypass_actors.value.id
      actor_type  = "Integration"
      bypass_mode = "always"
    }
  }

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }

    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    required_workflows {
      do_not_enforce_on_create = true

      dynamic "required_workflow" {
        for_each = ["actionlint", "claude-review", "dependabot"]

        content {
          repository_id = data.github_repository.organization_meta.repo_id
          path          = ".github/workflows/${required_workflow.value}.yaml"
          ref           = "refs/heads/${data.github_repository.organization_meta.default_branch}"
        }
      }
    }

    required_status_checks {
      do_not_enforce_on_create = true

      required_check {
        context        = "Check for visuals"
        integration_id = data.github_app.uploads_sh.id
      }
    }
  }
}

resource "github_organization_ruleset" "require_linear_history" {
  name        = "Require linear history"
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }

    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    required_linear_history = true
  }
}

resource "github_organization_ruleset" "require_pull_request" {
  name        = "Require pull request"
  target      = "branch"
  enforcement = "active"

  # Repository role 5 is the built-in admin role.
  bypass_actors {
    actor_id    = 5
    actor_type  = "RepositoryRole"
    bypass_mode = "pull_request"
  }

  dynamic "bypass_actors" {
    for_each = toset([data.github_app.pogo_utils_bot, data.github_app.repo_file_sync])

    content {
      actor_id    = bypass_actors.value.id
      actor_type  = "Integration"
      bypass_mode = "always"
    }
  }

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }

    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    pull_request {
      allowed_merge_methods           = ["squash"]
      dismiss_stale_reviews_on_push   = true
      required_approving_review_count = 1
    }
  }
}

resource "github_organization_ruleset" "restrict_deletions" {
  name        = "Restrict deletions"
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }

    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    deletion = true
  }
}

resource "github_actions_organization_secret" "secret" {
  secret_name = each.key
  visibility  = "all"
  value       = each.value

  for_each = var.github_actions_organization_secrets
}

locals {
  # Keyed `<repository>:<secret>`, which is also the provider's import ID.
  github_actions_repository_secrets = merge([
    for repository, secrets in var.github_actions_repository_secrets : {
      for name, value in secrets : "${repository}:${name}" => {
        repository = repository
        name       = name
        value      = value
      }
    }
  ]...)

  # Keyed `<repository>:<secret>`, which is also the provider's import ID.
  github_actions_repository_variables = merge([
    for repository, variables in var.github_actions_repository_variables : {
      for name, value in variables : "${repository}:${name}" => {
        repository    = repository
        variable_name = name
        value         = value
      }
    }
  ]...)
}

resource "github_actions_secret" "secret" {
  repository  = each.value.repository
  secret_name = each.value.name
  value       = each.value.value

  for_each = local.github_actions_repository_secrets
}

resource "github_actions_variable" "variable" {
  repository    = each.value.repository
  variable_name = each.value.variable_name
  value         = each.value.value

  for_each = local.github_actions_repository_variables
}

locals {
  # Repositories whose GitHub Pages site has its own domain, keyed by that domain.
  github_pages = {
    "pogo-utils.com" = "pogo-utils"
    "spence.com.au"  = "${data.github_organization.main.login}.github.io"
  }
}

resource "github_repository_pages" "main" {
  repository     = each.value
  build_type     = "workflow"
  cname          = aws_route53_zone.main[each.key].name
  https_enforced = true

  for_each = local.github_pages

  # GitHub requests a certificate as the domain is set, which needs the domain to resolve there already.
  depends_on = [
    aws_route53_record.github_pages_apex_ipv4,
    aws_route53_record.github_pages_apex_ipv6,
    aws_route53_record.github_pages_www,
  ]
}

resource "aws_route53_record" "github_pages_apex_ipv4" {
  zone_id = aws_route53_zone.main[each.key].zone_id
  name    = ""
  type    = "A"
  ttl     = 60 * 60

  records = [
    "185.199.108.153",
    "185.199.109.153",
    "185.199.110.153",
    "185.199.111.153",
  ]

  for_each = local.github_pages
}

resource "aws_route53_record" "github_pages_apex_ipv6" {
  zone_id = aws_route53_zone.main[each.key].zone_id
  name    = ""
  type    = "AAAA"
  ttl     = 60 * 60

  records = [
    "2606:50c0:8000::153",
    "2606:50c0:8001::153",
    "2606:50c0:8002::153",
    "2606:50c0:8003::153",
  ]

  for_each = local.github_pages
}

resource "aws_route53_record" "github_pages_www" {
  zone_id  = aws_route53_zone.main[each.key].zone_id
  name     = "www"
  type     = "CNAME"
  ttl      = 60 * 60
  records  = ["${data.github_organization.main.login}.github.io"]
  for_each = local.github_pages
}

moved {
  from = github_repository_pages.main
  to   = github_repository_pages.main["spence.com.au"]
}

moved {
  from = aws_route53_record.github_pages_apex_ipv4
  to   = aws_route53_record.github_pages_apex_ipv4["spence.com.au"]
}

moved {
  from = aws_route53_record.github_pages_apex_ipv6
  to   = aws_route53_record.github_pages_apex_ipv6["spence.com.au"]
}

moved {
  from = aws_route53_record.github_pages_www
  to   = aws_route53_record.github_pages_www["spence.com.au"]
}
