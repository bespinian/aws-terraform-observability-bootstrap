# ======================================================================================================================
# Run from the Management/Root Account
# ======================================================================================================================

locals {
  # Flatten domain -> workload -> environment -> email into a single map
  # Key format: "coffeeshop-order-dev", "coffeeshop-barista-prod", etc.
  workload_accounts = merge(flatten([
    for domain, workloads in var.workload_accounts : [
      for workload, environments in workloads : {
        for environment, email in environments :
        "${domain}-${workload}-${environment}" => {
          domain      = domain
          workload    = workload
          environment = environment
          email       = email
        }
      }
    ]
  ])...)

  # Environments that at least one workload is deployed to; each gets an OU
  environments = toset([for account in values(local.workload_accounts) : account.environment])

  account_emails = concat([for account in values(local.workload_accounts) : account.email], [var.observability_email])

  workload_account_parent_ids = {
    for k, v in local.workload_accounts :
    k => (
      var.archive_accounts
      ? var.archive_ou_id
      : aws_organizations_organizational_unit.envs[v.environment].id
    )
  }

  observability_parent_id = (
    var.archive_accounts
    ? var.archive_ou_id
    : aws_organizations_organizational_unit.shared_services.id
  )
}

data "aws_caller_identity" "current" {}

data "aws_organizations_organization" "main" {}

# ======================================================================================================================
# S3 Org Terraform State
# ======================================================================================================================

resource "aws_s3_bucket" "org_state" {
  bucket = "org-state-${data.aws_caller_identity.current.account_id}"
  # Enables bucket deletion without manually emptying it first.
  # Required for fully automated teardown of Terraform state infrastructure.
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "enabled" {
  bucket = aws_s3_bucket.org_state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "default" {
  bucket = aws_s3_bucket.org_state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ======================================================================================================================
# Root-level Organizational Units
# ======================================================================================================================

resource "aws_organizations_organizational_unit" "workloads" {
  name      = "workloads"
  parent_id = data.aws_organizations_organization.main.roots[0].id
}

resource "aws_organizations_organizational_unit" "shared_services" {
  name      = "shared-services"
  parent_id = data.aws_organizations_organization.main.roots[0].id
}

# ======================================================================================================================
# Workloads Sub-OUs (Environment-based)
# ======================================================================================================================

resource "aws_organizations_organizational_unit" "envs" {
  for_each = local.environments

  name      = each.key
  parent_id = aws_organizations_organizational_unit.workloads.id
}

# ======================================================================================================================
# DELEGATED ADMINISTRATOR
# This configuration delegates CloudFormation StackSets administration to the observability account,
# allowing it to deploy StackSets across the organization without needing management/root account credentials.
# ======================================================================================================================

resource "aws_organizations_delegated_administrator" "stacksets" {
  account_id        = aws_organizations_account.observability.id
  service_principal = "member.org.stacksets.cloudformation.amazonaws.com"
}

# ======================================================================================================================
# SCP
# ======================================================================================================================
data "aws_iam_policy_document" "protect_non_workloads" {
  # Block Service-Managed StackSets (the automation role) from running outside the Workloads OU.
  statement {
    sid       = "DenyStackSetExecOutsideWorkloads"
    effect    = "Deny"
    actions   = ["cloudformation:*"]
    resources = ["*"]

    # Target the auto-generated StackSet roles
    condition {
      test     = "StringLike"
      variable = "aws:PrincipalArn"
      values   = ["arn:aws:iam::*:role/stacksets-exec-*"]
    }

    # Exception: Allow if the account is in the Workloads OU path
    condition {
      test     = "ForAnyValue:StringNotLike"
      variable = "aws:PrincipalOrgPaths"
      values = [
        "${data.aws_organizations_organization.main.id}/${data.aws_organizations_organization.main.roots[0].id}/${aws_organizations_organizational_unit.workloads.id}/*"
      ]
    }
  }
}

resource "aws_organizations_policy" "protect_non_workloads" {
  name        = "BlockObservabilityAndStackSetsOutsideWorkloads"
  description = "Denies CloudFormation actions by StackSets execution roles outside the Workloads OU"
  type        = "SERVICE_CONTROL_POLICY"

  content = data.aws_iam_policy_document.protect_non_workloads.json
}

resource "aws_organizations_policy_attachment" "root_scp_attach" {
  policy_id = aws_organizations_policy.protect_non_workloads.id
  target_id = data.aws_organizations_organization.main.roots[0].id
}

# ======================================================================================================================
# Accounts
# ======================================================================================================================
resource "aws_organizations_account" "workload_accounts" {
  for_each = local.workload_accounts

  name      = each.key
  email     = each.value.email
  parent_id = local.workload_account_parent_ids[each.key]

  close_on_deletion = true

  tags = {
    domain       = each.value.domain
    workload     = each.value.workload
    environment  = each.value.environment
    account-type = "workload"
    lifecycle    = var.archive_accounts ? "archived" : "active"
  }
}

resource "aws_organizations_account" "observability" {
  name      = "observability"
  email     = var.observability_email
  parent_id = local.observability_parent_id

  close_on_deletion = true

  lifecycle {
    precondition {
      condition     = length(distinct(local.account_emails)) == length(local.account_emails)
      error_message = "Two accounts share an email address; AWS requires a unique one per account."
    }
  }

  tags = {
    domain       = "observability"
    account-type = "shared"
    environment  = "prod"
    lifecycle    = var.archive_accounts ? "archived" : "active"
  }
}