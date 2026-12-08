# GitHub Actions -> AWS with short-lived OIDC tokens. No long-lived access keys anywhere.

resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  thumbprint_list = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

locals {
  github_oidc_arn = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn

  # GitHub's immutable subject includes numeric owner/repo IDs, so a deleted and
  # re-created repo with the same name can never assume this role.
  use_immutable_subject = var.github_owner_id != "" && var.github_repo_id != ""

  github_main_subject = local.use_immutable_subject ? "repo:${var.github_owner}@${var.github_owner_id}/${var.github_repo}@${var.github_repo_id}:ref:refs/heads/main" : "repo:${var.github_owner}/${var.github_repo}:ref:refs/heads/main"
}

# Trust policy: ONLY the main branch of this repo can assume the image-push role.
# Pull requests build and scan but cannot push to ECR.
data "aws_iam_policy_document" "ci_image_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [local.github_main_subject]
    }
  }
}

resource "aws_iam_role" "ci_image" {
  name                 = "${var.project}-github-ci-image"
  description          = "GitHub Actions (main branch) pushes and signs images in ${var.project}/* ECR repos"
  assume_role_policy   = data.aws_iam_policy_document.ci_image_trust.json
  max_session_duration = 3600
}

# Least privilege: push/pull only to repos under the project prefix
data "aws_iam_policy_document" "ci_image_permissions" {
  statement {
    sid       = "EcrAuthToken"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "EcrPushPullProjectRepos"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = ["arn:aws:ecr:${var.region}:${local.account_id}:repository/${var.project}/*"]
  }
}

resource "aws_iam_role_policy" "ci_image" {
  name   = "${var.project}-ecr-push"
  role   = aws_iam_role.ci_image.id
  policy = data.aws_iam_policy_document.ci_image_permissions.json
}
