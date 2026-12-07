# Least privilege per workload. checkout can only SEND to the orders queue;
# order-worker can only RECEIVE/DELETE. Neither can touch anything else.

data "aws_iam_policy_document" "checkout" {
  statement {
    sid       = "PublishOrders"
    actions   = ["sqs:SendMessage", "sqs:GetQueueUrl"]
    resources = [module.orders_queue.queue_arn]
  }
}

module "checkout_role" {
  source = "../../modules/pod-identity-role"

  name            = "${local.name}-checkout"
  cluster_name    = module.eks.cluster_name
  namespace       = var.app_namespace
  service_account = "checkout"
  policy_json     = data.aws_iam_policy_document.checkout.json
  tags            = local.tags
}

data "aws_iam_policy_document" "order_worker" {
  statement {
    sid = "ConsumeOrders"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:ChangeMessageVisibility",
      "sqs:GetQueueUrl",
      "sqs:GetQueueAttributes",
    ]
    resources = [module.orders_queue.queue_arn]
  }
}

module "order_worker_role" {
  source = "../../modules/pod-identity-role"

  name            = "${local.name}-order-worker"
  cluster_name    = module.eks.cluster_name
  namespace       = var.app_namespace
  service_account = "order-worker"
  policy_json     = data.aws_iam_policy_document.order_worker.json
  tags            = local.tags
}

# AWS Load Balancer Controller (installed by Argo CD in Phase 4).
# Policy file is the official one from the controller's release, pinned in Git.
module "aws_load_balancer_controller_role" {
  source = "../../modules/pod-identity-role"

  name            = "${local.name}-aws-lb-controller"
  cluster_name    = module.eks.cluster_name
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller"
  policy_json     = file("${path.module}/policies/aws-load-balancer-controller-iam-policy.json")
  tags            = local.tags
}


# Kyverno admission controller: read-only ECR access to fetch image signatures,
# SBOM attestations and manifests when verifying images at admission (Phase 3).
data "aws_iam_policy_document" "kyverno" {
  statement {
    sid       = "EcrAuthToken"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "ReadImagesSignaturesAttestations"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer",
      "ecr:ListImages",
    ]
    resources = module.ecr.repository_arns
  }
}

module "kyverno_role" {
  source = "../../modules/pod-identity-role"

  name            = "${local.name}-kyverno"
  cluster_name    = module.eks.cluster_name
  namespace       = "kyverno"
  service_account = "kyverno-admission-controller"
  policy_json     = data.aws_iam_policy_document.kyverno.json
  tags            = local.tags
}
