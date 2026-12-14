output "account_id" {
  value = local.account_id
}

output "state_bucket" {
  description = "S3 bucket for all Terraform state in this project"
  value       = aws_s3_bucket.tfstate.bucket
}

output "github_oidc_provider_arn" {
  value = local.github_oidc_arn
}

output "ci_image_role_arn" {
  description = "Put this in GitHub repo variable AWS_CI_IMAGE_ROLE_ARN"
  value       = aws_iam_role.ci_image.arn
}
