variable "project" {
  description = "Project name, used as a prefix for every resource."
  type        = string
}

variable "environment" {
  description = "Deployment environment (dev, staging, prod)."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of dev, staging, prod."
  }
}

variable "app_version" {
  description = "Version label injected into the Lambda (usually the git SHA)."
  type        = string
  default     = "local"
}

variable "source_dir" {
  description = "Path to the Lambda source code directory."
  type        = string
}

variable "lambda_memory_mb" {
  type    = number
  default = 128
}

variable "lambda_timeout_s" {
  type    = number
  default = 10
}

variable "lambda_reserved_concurrency" {
  description = "Hard cap on concurrent executions (cost guard). -1 = unreserved."
  type        = number
  default     = -1
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "api_throttle_rate_limit" {
  description = "Steady-state requests per second allowed by API Gateway (cost/abuse guard)."
  type        = number
  default     = 10
}

variable "api_throttle_burst_limit" {
  type    = number
  default = 20
}

variable "dynamodb_pitr_enabled" {
  description = "Enable point-in-time recovery on the table (recommended for prod)."
  type        = bool
  default     = false
}

variable "alarm_email" {
  description = "Optional e-mail subscribed to the alarm SNS topic. Empty = no subscription."
  type        = string
  default     = ""
}

variable "latency_p95_threshold_ms" {
  type    = number
  default = 1000
}
