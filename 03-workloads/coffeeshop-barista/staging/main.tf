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

module "barista_lambda" {
  source = "../../modules/serverless-app"

  function_name = "coffeeshop-barista-staging"
  workload      = "coffeeshop-barista"
}

output "tf_state_bucket_name" {
  description = "The name of the S3 bucket created to store Terraform state. Set it as the bucket in backend_override.tf."
  value       = module.barista_lambda.tf_state_bucket_name
}