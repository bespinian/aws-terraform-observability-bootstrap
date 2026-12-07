variable "environment" {
  description = "Deployment environment (dev, staging, prod)"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be one of: dev, staging, prod"
  }
}

variable "service_name" {
  description = "Name of the service"
  type        = string
  default     = "coffeeshop-barista"
}

variable "lambda_memory_size" {
  description = "Lambda function memory size in MB"
  type        = number
  default     = 256
}

variable "lambda_timeout" {
  description = "Lambda function timeout in seconds"
  type        = number
  default     = 30
}

variable "enable_xray_tracing" {
  description = "Enable AWS X-Ray tracing"
  type        = bool
  default     = true
}

# Orders queue from coffeeshop-order service
variable "orders_queue_url" {
  description = "URL of the orders SQS queue (from coffeeshop-order)"
  type        = string
}

variable "orders_queue_arn" {
  description = "ARN of the orders SQS queue (from coffeeshop-order)"
  type        = string
}