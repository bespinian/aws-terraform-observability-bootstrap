terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.28"
    }
  }

  # State is local until you add an S3 backend: see backend_override.tf.example.
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      managed-by  = "terraform"
      environment = "staging"
      workload    = "coffeeshop-order"
    }
  }
}

variable "barista_account_id" {
  description = "Account ID of coffeeshop-barista-staging, which consumes the orders queue"
  type        = string
}

module "order" {
  source = "../"

  environment          = "staging"
  consumer_account_ids = [var.barista_account_id]
}

output "tf_state_bucket_name" {
  description = "S3 bucket name for Terraform state"
  value       = module.order.tf_state_bucket_name
}

output "lambda_function_name" {
  description = "Name of the Lambda function"
  value       = module.order.lambda_function_name
}

# Queue outputs (for barista service)
output "orders_queue_url" {
  description = "Pass this to coffeeshop-barista"
  value       = module.order.orders_queue_url
}

output "orders_queue_arn" {
  description = "Pass this to coffeeshop-barista"
  value       = module.order.orders_queue_arn
}

output "test_commands" {
  description = "Commands to test the deployment"
  value       = module.order.test_commands
}