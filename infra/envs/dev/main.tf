locals {
  name         = "${var.project}-${var.environment}" # shopstack-dev
  cluster_name = local.name

  tags = {
    Project     = var.project
    Environment = var.environment
  }
}

module "vpc" {
  source = "../../modules/vpc"

  name                       = local.name
  cidr                       = var.vpc_cidr
  az_count                   = 3
  cluster_name               = local.cluster_name
  single_nat_gateway         = true # lab: one NAT; production: one per AZ
  enable_interface_endpoints = var.enable_interface_endpoints
  enable_flow_logs           = true
  tags                       = local.tags
}

module "eks" {
  source = "../../modules/eks"

  cluster_name                 = local.cluster_name
  kubernetes_version           = var.kubernetes_version
  private_subnet_ids           = module.vpc.private_subnet_ids
  endpoint_public_access_cidrs = var.cluster_endpoint_public_cidrs
  admin_principal_arns         = var.admin_principal_arns
  system_node_instance_types   = var.system_node_instance_types
  tags                         = local.tags
}

module "ecr" {
  source = "../../modules/ecr"

  project      = var.project
  repositories = var.services
  force_delete = var.ecr_force_delete
  tags         = local.tags
}

module "orders_queue" {
  source = "../../modules/sqs-queue"

  name                       = "${local.name}-orders"
  visibility_timeout_seconds = 30
  receive_wait_time_seconds  = 10
  max_receive_count          = 5
  tags                       = local.tags
}
