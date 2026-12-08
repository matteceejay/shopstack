variable "project" {
  description = "Project name used for naming and tagging"
  type        = string
  default     = "shopstack"
}

variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Owner tag value"
  type        = string
}

variable "alert_email" {
  description = "Email that receives budget alerts"
  type        = string
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget in USD"
  type        = number
  default     = 100
}

variable "daily_budget_usd" {
  description = "Daily cost budget in USD - catches a cluster left running"
  type        = number
  default     = 12
}

variable "github_owner" {
  description = "GitHub user or org that owns the repo"
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name"
  type        = string
  default     = "shopstack"
}

variable "github_owner_id" {
  description = "Numeric GitHub owner ID, for the immutable OIDC subject (gh api repos/OWNER/REPO --jq .owner.id)"
  type        = string
  default     = ""
}

variable "github_repo_id" {
  description = "Numeric GitHub repo ID, for the immutable OIDC subject (gh api repos/OWNER/REPO --jq .id)"
  type        = string
  default     = ""
}

variable "create_github_oidc_provider" {
  description = "Set to false if the account already has the GitHub OIDC provider"
  type        = bool
  default     = true
}
