variable "cluster_name" {
  description = "EKS cluster name"
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes minor version, e.g. 1.37"
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for the control plane ENIs and nodes"
  type        = list(string)
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public Kubernetes API endpoint (set to your IP /32)"
  type        = list(string)
}

variable "admin_principal_arns" {
  description = "Extra IAM role/user ARNs that get cluster-admin through EKS access entries"
  type        = list(string)
  default     = []
}

variable "system_node_instance_types" {
  description = "Instance types for the system node group (Graviton by default)"
  type        = list(string)
  default     = ["t4g.medium"]
}

variable "system_node_ami_type" {
  description = "AMI type for the system node group"
  type        = string
  default     = "AL2023_ARM_64_STANDARD"
}

variable "system_node_min_size" {
  type    = number
  default = 2
}

variable "system_node_desired_size" {
  type    = number
  default = 2
}

variable "system_node_max_size" {
  type    = number
  default = 3
}

variable "system_node_disk_gb" {
  type    = number
  default = 30
}

variable "log_retention_days" {
  description = "Retention for control plane logs"
  type        = number
  default     = 7
}

variable "tags" {
  type    = map(string)
  default = {}
}
