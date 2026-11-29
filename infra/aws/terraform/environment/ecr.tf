# One image repository per service, per environment: friendlyfire-<environment>/<service>.
# Tags are commit SHAs; the last 15 builds are kept (enough to roll back).

resource "aws_ecr_repository" "service" {
  for_each             = toset(local.services)
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "MUTABLE"
  # Deleting the environment deletes its images too.
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "service" {
  for_each   = aws_ecr_repository.service
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 15 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 15
      }
      action = { type = "expire" }
    }]
  })
}
