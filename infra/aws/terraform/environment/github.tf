# The deploy workflow (.github/workflows/deploy-aws.yml) signs in to AWS as this IAM
# user, with an access key saved as secrets in the repository's GitHub environment of the
# same name (dev, prod). It can only push this environment's images and run its deploy.
#
# Why a key and not GitHub's OIDC token: AWS projects (accounts from the new AWS sign-up)
# deny iam:*Provider*, so no OIDC provider can be created. Terraform never sees the key:
# it's made with the CLI (infra/aws/README.md, "GitHub"), so it isn't in the state file.

resource "aws_iam_user" "deploy" {
  name = "${local.name}-deploy"
}

data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "SignInToEcr"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "PushImages"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [for r in aws_ecr_repository.service : r.arn]
  }
  statement {
    sid     = "RunTheDeployScriptOnTheVm"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_instance.vm.arn,
      "arn:aws:ssm:${var.region}::document/AWS-RunShellScript",
    ]
  }
  statement {
    sid       = "FollowTheDeploy"
    actions   = ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
    resources = ["*"]
  }
}

resource "aws_iam_user_policy" "deploy" {
  name   = "deploy"
  user   = aws_iam_user.deploy.name
  policy = data.aws_iam_policy_document.deploy.json
}
