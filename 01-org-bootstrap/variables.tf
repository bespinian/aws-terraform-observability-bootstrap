variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "workload_accounts" {
  description = <<-EOT
    Workload accounts as domain -> workload -> environment -> root user email.

    One AWS account is created per environment entry, named
    {domain}-{workload}-{environment} and placed in the OU 'workloads/{environment}'.

    Every address must be unique across AWS and able to receive mail.

    Example:
    {
      coffeeshop = {
        order   = { dev = "order-dev@example.com" }
        barista = { dev = "barista-dev@example.com" }
      }
    }
  EOT
  type        = map(map(map(string)))

  validation {
    condition = alltrue(flatten([
      for workloads in values(var.workload_accounts) : [
        for environments in values(workloads) : [
          for environment in keys(environments) :
          contains(["dev", "staging", "prod"], environment)
        ]
      ]
    ]))
    error_message = "Environments must be one of: dev, staging, prod."
  }

  validation {
    condition = alltrue(flatten([
      for workloads in values(var.workload_accounts) : [
        for environments in values(workloads) : [
          for email in values(environments) :
          can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", email))
        ]
      ]
    ]))
    error_message = "Every environment value in workload_accounts must be an email address."
  }
}

variable "observability_email" {
  description = "Root user email of the observability account. Must be unique across AWS and able to receive mail."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.observability_email))
    error_message = "observability_email must be an email address."
  }
}

variable "archive_ou_id" {
  description = "ID of an existing 'archive' OU created outside of Terraform. If set and archive_accounts=true, accounts are moved there before destroy."
  type        = string

  validation {
    condition     = can(regex("^ou-[a-z0-9]{4,32}-[a-z0-9]{8,32}$", var.archive_ou_id))
    error_message = "archive_ou_id must be the ID of your archive OU, for example ou-abcd-xyz12345."
  }
}

variable "archive_accounts" {
  description = "If true, move all managed accounts into the archive OU before teardown."
  type        = bool
  default     = false
}