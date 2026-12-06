variable "name" {
  description = "Name prefix for VPC resources"
  type        = string
}

variable "cidr" {
  description = "VPC CIDR block"
  type        = string
}

variable "az_count" {
  description = "Number of availability zones to use"
  type        = number
  default     = 3
}

variable "cluster_name" {
  description = "EKS cluster name, used for subnet discovery tags"
  type        = string
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway (cheap, lab) instead of one per AZ (HA, production)"
  type        = bool
  default     = true
}

variable "enable_interface_endpoints" {
  description = "Create interface VPC endpoints (about $0.01/hour per AZ each). Off in the lab, on in production."
  type        = bool
  default     = false
}

variable "interface_endpoint_services" {
  description = "AWS services that get interface endpoints when enabled"
  type        = list(string)
  default     = ["ecr.api", "ecr.dkr", "sqs", "sts", "logs"]
}

variable "enable_flow_logs" {
  description = "Send VPC flow logs to CloudWatch (network audit trail, PCI DSS req. 10)"
  type        = bool
  default     = true
}

variable "flow_log_retention_days" {
  description = "Flow log retention in days"
  type        = number
  default     = 7
}

variable "tags" {
  description = "Extra tags"
  type        = map(string)
  default     = {}
}
