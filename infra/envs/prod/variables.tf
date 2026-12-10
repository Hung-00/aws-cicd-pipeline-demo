variable "aws_region" {
  type    = string
  default = "ap-southeast-1"
}

variable "project" {
  type    = string
  default = "cicd-demo"
}

variable "app_version" {
  description = "Set by CI to the git SHA."
  type        = string
  default     = "local"
}

variable "alarm_email" {
  description = "Set by CI from the ALARM_EMAIL repo variable (optional)."
  type        = string
  default     = ""
}

variable "lambda_memory_mb" { type = number }
variable "lambda_reserved_concurrency" { type = number }
variable "log_retention_days" { type = number }
variable "api_throttle_rate_limit" { type = number }
variable "api_throttle_burst_limit" { type = number }
variable "dynamodb_pitr_enabled" { type = bool }
variable "latency_p95_threshold_ms" { type = number }
