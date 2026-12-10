variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "workloads_ou_id" {
  description = "Workloads OU ID - obtained from 01-org-bootstrap outputs"
  type        = string
}
variable "trace_indexing_percentage" {
  description = "Percentage of spans that Transaction Search indexes as X-Ray trace summaries. 1 percent is included in the span ingestion price; a tutorial with a handful of orders can afford 100."
  type        = number
  default     = 100

  validation {
    condition     = var.trace_indexing_percentage >= 0 && var.trace_indexing_percentage <= 100
    error_message = "trace_indexing_percentage must be between 0 and 100."
  }
}
