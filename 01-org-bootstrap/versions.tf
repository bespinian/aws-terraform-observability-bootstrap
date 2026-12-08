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
  region = var.region

  default_tags {
    tags = {
      managed-by  = "terraform"
      environment = "management"
    }
  }
}