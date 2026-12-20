# GitHub OIDC roles for all repositories except tf-github (managed in bootstrap)

# Data source for tf-github role managed in bootstrap
data "aws_iam_role" "tf_github_role" {
  name = "github-actions-tf-github"
}

# Same for its read-only plan counterpart, also created in bootstrap to avoid a
# circular dependency (a plan role created here would only exist after an apply).
data "aws_iam_role" "tf_github_plan_role" {
  name = "github-actions-tf-github-plan"
}

# Providers per account
#
# The role assumed cross-account differs by trigger: applies use the admin role,
# pull request plans use the read-only plan role. The default is the admin role,
# so anything that does not set this variable keeps working unchanged; the shared
# plan workflow passes the plan role via TF_VAR_subaccount_role_name.
#
# The value is not a secret (these names are public Terraform) and needs no
# validation for safety: a pull request author may set it to anything, but the
# plan role's IAM policy only permits assuming github-actions-tf-github-plan.
# Verified with simulate-principal-policy: the admin role and AdminRole both
# return implicitDeny. Authorisation is IAM's job, not this variable's.
variable "subaccount_role_path" {
  description = "IAM path of the cross-account role: /external/ for the OIDC roles, / for the generic ReadOnlyRole used by the drift check"
  type        = string
  default     = "/external/"
}

variable "subaccount_role_name" {
  description = "Cross-account role to assume: the admin role for applies, the read-only plan role for PR plans"
  type        = string
  default     = "github-actions-tf-github"
}

provider "aws" {
  alias  = "account_844347863910"
  region = "eu-west-1"

  assume_role {
    role_arn = "arn:aws:iam::844347863910:role${var.subaccount_role_path}${var.subaccount_role_name}"
  }
}

provider "aws" {
  alias  = "account_520519513359"
  region = "eu-west-1"

  assume_role {
    role_arn = "arn:aws:iam::520519513359:role${var.subaccount_role_path}${var.subaccount_role_name}"
  }
}

provider "aws" {
  alias  = "account_397379012163"
  region = "eu-west-1"

  assume_role {
    role_arn = "arn:aws:iam::397379012163:role${var.subaccount_role_path}${var.subaccount_role_name}"
  }
}

provider "aws" {
  alias  = "account_805751386945"
  region = "eu-west-1"

  assume_role {
    role_arn = "arn:aws:iam::805751386945:role${var.subaccount_role_path}${var.subaccount_role_name}"
  }
}

provider "aws" {
  alias  = "account_103975473091"
  region = "eu-west-1"

  assume_role {
    role_arn = "arn:aws:iam::103975473091:role${var.subaccount_role_path}${var.subaccount_role_name}"
  }
}

# Derive OIDC role lists from repositories.yaml
locals {
  github_org      = "melvyndekort"
  github_owner_id = tonumber(data.github_user.melvyn.id)

  # repo name => numeric repo_id, across all repo types
  repo_ids = merge(
    { for k, m in module.repo : k => tonumber(m.repo_id) },
    { for k, r in github_repository.custom_repos : k => tonumber(r.repo_id) },
  )

  oidc_repos_by_account = {
    for account_id in distinct([
      for name, config in local.repositories_config.repositories :
      config.aws_account if can(config.aws_account)
    ]) :
    account_id => {
      for name, config in local.repositories_config.repositories :
      name => local.repo_ids[name] if try(config.aws_account, null) == account_id
    }
  }

  # Opt-in subset: repos that additionally get a read-only PR plan role.
  # A repo appears here only with `aws_plan_role: true` in its
  # repos/<name>.yaml, so every other repo's plan stays unchanged.
  aws_plan_role_repos_by_account = {
    for account_id, repos in local.oidc_repos_by_account :
    account_id => {
      for name, repo_id in repos :
      name => repo_id
      if try(local.repositories_config.repositories[name].aws_plan_role, false)
    }
  }

  # The reusable workflows allowed to assume any PR plan role. Pinned to a tag
  # in the shared workflow repo; bumping the tag is a deliberate change here.
  aws_plan_role_job_workflow_refs = [
    "melvyndekort/gha-workflows/.github/workflows/terraform-pr-plan.yml@*",
  ]

  # KMS key that `data.aws_kms_secrets` decrypts at plan time. Same account as
  # every repo that uses it, so an identity-policy grant suffices (the key policy
  # already delegates to the account root).
  generic_kms_key_arn = data.terraform_remote_state.tf_aws.outputs.generic_kms_key_arn

  # Opt-in subset of aws_plan_role_repos: repos whose plan must also decrypt
  # secrets. ReadOnlyAccess covers kms:Describe*/Get*/List* but NOT kms:Decrypt.
  aws_plan_role_kms_key_arns_by_account = {
    for account_id, repos in local.aws_plan_role_repos_by_account :
    account_id => {
      for name, repo_id in repos :
      name => local.generic_kms_key_arn
      if try(local.repositories_config.repositories[name].aws_plan_kms_target, null) != null
    }
  }

  # The `target` encryption-context value each opted-in repo may decrypt, from
  # `aws_plan_kms_target` in its repos/<name>.yaml. It must equal the `target`
  # in the repo's own secrets.tf (not always the repo name: minecraft-server
  # uses `tf-minecraft`). Without this condition a plan role could decrypt any
  # other repo's ciphertext on the same key.
  aws_plan_role_kms_targets_by_account = {
    for account_id, repos in local.aws_plan_role_repos_by_account :
    account_id => {
      for name, repo_id in repos :
      name => local.repositories_config.repositories[name].aws_plan_kms_target
      if try(local.repositories_config.repositories[name].aws_plan_kms_target, null) != null
    }
  }
}

# One module instance per account

module "oidc_roles_075673041815" {
  source                          = "./oidc_role"
  github_org                      = local.github_org
  github_owner_id                 = local.github_owner_id
  repos                           = local.oidc_repos_by_account["075673041815"]
  aws_plan_role_repos             = local.aws_plan_role_repos_by_account["075673041815"]
  aws_plan_role_job_workflow_refs = local.aws_plan_role_job_workflow_refs
  aws_plan_role_kms_key_arns      = local.aws_plan_role_kms_key_arns_by_account["075673041815"]
  aws_plan_role_kms_targets       = local.aws_plan_role_kms_targets_by_account["075673041815"]
}

module "oidc_roles_844347863910" {
  source                          = "./oidc_role"
  github_org                      = local.github_org
  github_owner_id                 = local.github_owner_id
  repos                           = local.oidc_repos_by_account["844347863910"]
  aws_plan_role_repos             = local.aws_plan_role_repos_by_account["844347863910"]
  aws_plan_role_job_workflow_refs = local.aws_plan_role_job_workflow_refs
  aws_plan_role_kms_key_arns      = local.aws_plan_role_kms_key_arns_by_account["844347863910"]
  aws_plan_role_kms_targets       = local.aws_plan_role_kms_targets_by_account["844347863910"]

  providers = {
    aws = aws.account_844347863910
  }
}

module "oidc_roles_520519513359" {
  source                          = "./oidc_role"
  github_org                      = local.github_org
  github_owner_id                 = local.github_owner_id
  repos                           = local.oidc_repos_by_account["520519513359"]
  aws_plan_role_repos             = local.aws_plan_role_repos_by_account["520519513359"]
  aws_plan_role_job_workflow_refs = local.aws_plan_role_job_workflow_refs
  aws_plan_role_kms_key_arns      = local.aws_plan_role_kms_key_arns_by_account["520519513359"]
  aws_plan_role_kms_targets       = local.aws_plan_role_kms_targets_by_account["520519513359"]

  providers = {
    aws = aws.account_520519513359
  }
}

# aws-idc-pim has no repos assigned yet, so every by-account map lookup
# below falls back to {} via try().
module "oidc_roles_397379012163" {
  source                          = "./oidc_role"
  github_org                      = local.github_org
  github_owner_id                 = local.github_owner_id
  repos                           = try(local.oidc_repos_by_account["397379012163"], {})
  aws_plan_role_repos             = try(local.aws_plan_role_repos_by_account["397379012163"], {})
  aws_plan_role_job_workflow_refs = local.aws_plan_role_job_workflow_refs
  aws_plan_role_kms_key_arns      = try(local.aws_plan_role_kms_key_arns_by_account["397379012163"], {})
  aws_plan_role_kms_targets       = try(local.aws_plan_role_kms_targets_by_account["397379012163"], {})

  providers = {
    aws = aws.account_397379012163
  }
}

module "oidc_roles_805751386945" {
  source                          = "./oidc_role"
  github_org                      = local.github_org
  github_owner_id                 = local.github_owner_id
  repos                           = local.oidc_repos_by_account["805751386945"]
  aws_plan_role_repos             = local.aws_plan_role_repos_by_account["805751386945"]
  aws_plan_role_job_workflow_refs = local.aws_plan_role_job_workflow_refs
  aws_plan_role_kms_key_arns      = local.aws_plan_role_kms_key_arns_by_account["805751386945"]
  aws_plan_role_kms_targets       = local.aws_plan_role_kms_targets_by_account["805751386945"]

  providers = {
    aws = aws.account_805751386945
  }
}

module "oidc_roles_103975473091" {
  source                          = "./oidc_role"
  github_org                      = local.github_org
  github_owner_id                 = local.github_owner_id
  repos                           = local.oidc_repos_by_account["103975473091"]
  aws_plan_role_repos             = local.aws_plan_role_repos_by_account["103975473091"]
  aws_plan_role_job_workflow_refs = local.aws_plan_role_job_workflow_refs
  aws_plan_role_kms_key_arns      = local.aws_plan_role_kms_key_arns_by_account["103975473091"]
  aws_plan_role_kms_targets       = local.aws_plan_role_kms_targets_by_account["103975473091"]

  providers = {
    aws = aws.account_103975473091
  }
}

locals {
  all_role_arns = merge(
    module.oidc_roles_075673041815.role_arns,
    module.oidc_roles_844347863910.role_arns,
    module.oidc_roles_520519513359.role_arns,
    module.oidc_roles_397379012163.role_arns,
    module.oidc_roles_805751386945.role_arns,
    module.oidc_roles_103975473091.role_arns,
    {
      "tf-github" = data.aws_iam_role.tf_github_role.arn
    }
  )

  # Note on the "github_actions_plan_role_arns" output name below: this is a
  # deliberately-kept exception to the aws_plan_role naming convention used
  # everywhere else in this file -- it pairs with the sibling
  # "github_actions_role_arns" output using the same github_actions_* prefix,
  # which is its own small, internally-consistent naming scheme for this
  # module's two public outputs. See README.md#naming.
  all_aws_plan_role_arns = merge(
    module.oidc_roles_075673041815.aws_plan_role_arns,
    module.oidc_roles_844347863910.aws_plan_role_arns,
    module.oidc_roles_520519513359.aws_plan_role_arns,
    module.oidc_roles_397379012163.aws_plan_role_arns,
    module.oidc_roles_805751386945.aws_plan_role_arns,
    module.oidc_roles_103975473091.aws_plan_role_arns,
    {
      "tf-github" = data.aws_iam_role.tf_github_plan_role.arn
    }
  )
}

output "github_actions_role_arns" {
  value = local.all_role_arns
}

output "github_actions_plan_role_arns" {
  value = local.all_aws_plan_role_arns
}
