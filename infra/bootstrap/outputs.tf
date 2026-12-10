output "aws_account_id" {
  value = local.account_id
}

output "tf_state_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "deploy_role_arns" {
  value = { for env, role in aws_iam_role.deploy : env => role.arn }
}

output "github_setup_commands" {
  description = "Copy-paste these to configure the GitHub repo (requires gh CLI)."
  value       = <<-EOT
    gh variable set AWS_ACCOUNT_ID  --body ${local.account_id} --repo ${local.repo}
    gh variable set AWS_REGION      --body ${var.aws_region} --repo ${local.repo}
    gh variable set TF_STATE_BUCKET --body ${aws_s3_bucket.tfstate.bucket} --repo ${local.repo}
  EOT
}
