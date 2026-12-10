terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }

  # Partial config: bucket + region are passed with -backend-config at init time
  # (see Makefile / workflows). use_lockfile = native S3 state locking (TF >= 1.10).
  backend "s3" {
    key          = "aws-cicd-pipeline-demo/staging/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = var.project
      Environment = "staging"
      ManagedBy   = "terraform"
      Repository  = "Hung-00/aws-cicd-pipeline-demo"
    }
  }
}

module "service" {
  source = "../../modules/service"

  project     = var.project
  environment = "staging"
  app_version = var.app_version
  source_dir  = "${path.root}/../../../app/src"

  lambda_memory_mb            = var.lambda_memory_mb
  lambda_reserved_concurrency = var.lambda_reserved_concurrency
  log_retention_days          = var.log_retention_days
  api_throttle_rate_limit     = var.api_throttle_rate_limit
  api_throttle_burst_limit    = var.api_throttle_burst_limit
  dynamodb_pitr_enabled       = var.dynamodb_pitr_enabled
  latency_p95_threshold_ms    = var.latency_p95_threshold_ms
  alarm_email                 = var.alarm_email
}
