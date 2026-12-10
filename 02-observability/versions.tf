terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source = "hashicorp/aws"
      # 6.46 added the Transaction Search resources
      version = ">= 6.46"
    }
  }

  # State is local until you add an S3 backend: see backend_override.tf.example.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      managed-by  = "terraform"
      environment = "prod"
    }
  }
}