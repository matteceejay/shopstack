output "region" {
  value = var.region
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_version" {
  value = module.eks.cluster_version
}

output "configure_kubectl" {
  description = "Run this to point kubectl at the cluster"
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name} --alias ${module.eks.cluster_name}"
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnet_ids" {
  value = module.vpc.private_subnet_ids
}

output "nat_public_ips" {
  value = module.vpc.nat_public_ips
}

output "cluster_security_group_id" {
  value = module.eks.cluster_security_group_id
}

output "node_role_name" {
  value = module.eks.node_role_name
}

output "ecr_registry" {
  value = module.ecr.registry
}

output "ecr_repository_urls" {
  value = module.ecr.repository_urls
}

output "orders_queue_url" {
  value = module.orders_queue.queue_url
}

output "orders_dlq_url" {
  value = module.orders_queue.dlq_url
}

output "pod_identity_roles" {
  value = {
    checkout                     = module.checkout_role.role_arn
    order_worker                 = module.order_worker_role.role_arn
    aws_load_balancer_controller = module.aws_load_balancer_controller_role.role_arn
    kyverno                      = module.kyverno_role.role_arn
  }
}
