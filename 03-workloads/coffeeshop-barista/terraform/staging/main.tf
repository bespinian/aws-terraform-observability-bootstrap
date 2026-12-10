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
      workload    = "coffeeshop-barista"
    }
  }
}

# Get orders queue info from coffeeshop-order outputs
# Run: cd ../../../coffeeshop-order/terraform/staging && terraform output
variable "orders_queue_arn" {
  description = "ARN of the orders SQS queue (from coffeeshop-order)"
  type        = string
}

module "barista" {
  source = "../"

  environment      = "staging"
  orders_queue_arn = var.orders_queue_arn
}

output "tf_state_bucket_name" {
  description = "S3 bucket name for Terraform state"
  value       = module.barista.tf_state_bucket_name
}

output "lambda_function_name" {
  description = "Name of the Lambda function"
  value       = module.barista.lambda_function_name
}

output "test_commands" {
  description = "Commands to test the deployment"
  value       = module.barista.test_commands
}