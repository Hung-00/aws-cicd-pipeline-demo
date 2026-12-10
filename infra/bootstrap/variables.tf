variable "aws_region" {
  type    = string
  default = "ap-southeast-1"
}

variable "project" {
  type    = string
  default = "cicd-demo"
}

variable "github_owner" {
  type    = string
  default = "Hung-00"
}

variable "github_repo" {
  type    = string
  default = "aws-cicd-pipeline-demo"
}

variable "environments" {
  type    = list(string)
  default = ["dev", "staging", "prod"]
}

variable "budget_email" {
  description = "If set, creates an AWS Budget that e-mails you when forecast spend passes 80%."
  type        = string
  default     = ""
}

variable "monthly_budget_usd" {
  type    = number
  default = 5
}
