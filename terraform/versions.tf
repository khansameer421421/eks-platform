terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36"
    }
  }

  # Remote state with native S3 locking (no DynamoDB table needed on TF >= 1.10).
  # Create the bucket once with scripts/bootstrap-state.sh, then run:
  #   terraform init -backend-config=backend.hcl
  backend "s3" {}
}
