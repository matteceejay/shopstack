variable "project" {
  description = "Repo name prefix, e.g. shopstack -> shopstack/catalog"
  type        = string
}

variable "repositories" {
  description = "Service names that get a repository"
  type        = list(string)
}

variable "force_delete" {
  description = "Allow terraform destroy to delete repos that still hold images (true for the lab)"
  type        = bool
  default     = false
}

variable "keep_last_images" {
  description = "How many images (including signatures) to keep per repository"
  type        = number
  default     = 50
}

variable "tags" {
  type    = map(string)
  default = {}
}

resource "aws_ecr_repository" "this" {
  for_each = toset(var.repositories)

  name         = "${var.project}/${each.key}"
  force_delete = var.force_delete

  # Release tags can never be overwritten (what was scanned and signed is what runs).
  # Exception: cosign signature/attestation tags (sha256-...) must be updatable.
  image_tag_mutability = "IMMUTABLE_WITH_EXCLUSION"

  image_tag_mutability_exclusion_filter {
    filter      = "sha256-*"
    filter_type = "WILDCARD"
  }

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = var.tags
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after 7 days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 7
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the last ${var.keep_last_images} images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = var.keep_last_images
        }
        action = { type = "expire" }
      },
    ]
  })
}

output "repository_urls" {
  description = "Map of service name -> repository URL"
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "repository_arns" {
  value = [for r in aws_ecr_repository.this : r.arn]
}

output "registry" {
  description = "Registry host, e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com"
  value       = split("/", values(aws_ecr_repository.this)[0].repository_url)[0]
}
