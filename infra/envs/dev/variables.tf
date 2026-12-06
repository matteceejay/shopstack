variable "project" {
  type    = string
  default = "shopstack"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "owner" {
  description = "Owner tag value"
  type        = string
}

variable "vpc_cidr" {
  type    = string
  default = "10.40.0.0/16"
}

variable "kubernetes_version" {
  description = "Latest EKS standard-support version"
  type        = string
  default     = "1.37"
}

variable "cluster_endpoint_public_cidrs" {
  description = "Who can reach the Kubernetes API from the internet. Use your IP as x.x.x.x/32."
  type        = list(string)
}

variable "admin_principal_arns" {
  description = "Extra IAM roles/users that get cluster-admin"
  type        = list(string)
  default     = []
}

variable "system_node_instance_types" {
  type    = list(string)
  default = ["t4g.medium"]
}

variable "services" {
  description = "Services that get an ECR repository"
  type        = list(string)
  default     = ["storefront", "catalog", "cart", "checkout", "payment", "order-worker"]
}

variable "app_namespace" {
  description = "Kubernetes namespace for the ShopStack services"
  type        = string
  default     = "shop"
}

variable "ecr_force_delete" {
  description = "Let terraform destroy remove repos that still contain images (lab convenience)"
  type        = bool
  default     = true
}

variable "enable_interface_endpoints" {
  description = "Interface VPC endpoints for ECR/SQS/STS/Logs (adds ~$3.60/day across 3 AZs)"
  type        = bool
  default     = false
}
