variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "environments" {
  description = ""
  type        = list(string)
  default     = ["dev", "staging", "prod"]
}

variable "account_emails" {
  description = <<-EOT
    Root user email per account name: one entry for "observability" and one
    for each <domain>-<workload>-<environment> account.

    Every address must be unique across AWS and able to receive mail.
  EOT
  type        = map(string)

  validation {
    condition = alltrue([
      for email in values(var.account_emails) :
      can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", email))
    ])
    error_message = "Every value in account_emails must be an email address."
  }

  validation {
    condition     = length(distinct(values(var.account_emails))) == length(var.account_emails)
    error_message = "Two accounts share an email address; AWS requires a unique one per account."
  }
}

variable "domains" {
  description = <<-EOT
    Map of Business Domains and their specific Workloads.

    A distinct AWS Account will be created for every combination of:
    Domain × Workload × Environment (dev, staging, prod).

    These accounts are automatically placed into the corresponding Environment OU
    (e.g., 'workloads/dev', 'workloads/prod').

    Naming Convention: {domain}-{workload}-{environment}

    Example:
    {
      "coffeeshop": {
        "workloads": ["order", "barista"]
      }
    }
  EOT
  type = map(object({
    workloads = list(string)
  }))
}

variable "archive_ou_id" {
  description = "ID of an existing 'archive' OU created outside of Terraform. If set and archive_accounts=true, accounts are moved there before destroy."
  type        = string
}

variable "archive_accounts" {
  description = "If true, move all managed accounts into the archive OU before teardown."
  type        = bool
  default     = false
}