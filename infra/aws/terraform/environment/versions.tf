# One FriendlyFire environment on AWS: dev (the test site, deployed from dev/main) now,
# prod (from prod/main) later. Each has its own state file in the bootstrap bucket:
#
#   terraform init -backend-config=bucket=<state_bucket> -backend-config=region=<region> \
#     -backend-config=key=<environment>/terraform.tfstate
#   terraform apply -var-file=<environment>.tfvars
#
# See infra/aws/README.md.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    # Zips the test players Lambda (testplayers.tf).
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }

  # bucket, region and key come from -backend-config (above); S3's own lock file stops
  # two applies running at once.
  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = "friendlyfire"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  name = "friendlyfire-${var.environment}"
  # The services with an image in ECR (each built from its Dockerfile's prod stage).
  services = [
    "gateway-service",
    "account-service",
    "room-service",
    "quiz-engine-service",
    "scoring-service",
    "match-data-service",
    "mock-rso-service",
    "frontend",
  ]
  parameter_path    = "/friendlyfire/${var.environment}"
  availability_zone = var.availability_zone != "" ? var.availability_zone : "${var.region}a"
}
