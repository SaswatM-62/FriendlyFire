# The test players: testplayers.json in a private S3 bucket. It maps each tester's
# sign-in email to their Riot ID (the mock RSO's list) and is also the Gateway's invite
# list. Uploading a new version runs a Lambda that tells the VM, through SSM, to copy it
# (infra/aws/deploy/sync-testplayers.sh); the Gateway and the mock RSO re-read it within
# about 10 seconds, without a deploy or a restart.
#
#   aws s3 cp testplayers.json s3://<config_bucket>/testplayers.json

resource "aws_s3_bucket" "config" {
  bucket = "${local.name}-config-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_public_access_block" "config" {
  bucket                  = aws_s3_bucket.config.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "config" {
  bucket = aws_s3_bucket.config.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Every upload is kept for 90 days, so a bad list can be put back.
resource "aws_s3_bucket_versioning" "config" {
  bucket = aws_s3_bucket.config.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "config" {
  bucket = aws_s3_bucket.config.id
  rule {
    id     = "old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
  depends_on = [aws_s3_bucket_versioning.config]
}

# The Lambda: S3 event in, one SSM command to this VM out.

data "archive_file" "testplayers_lambda" {
  type        = "zip"
  source_file = "${path.module}/lambda/sync_testplayers.py"
  output_path = "${path.module}/.terraform/sync_testplayers.zip"
}

resource "aws_cloudwatch_log_group" "testplayers_lambda" {
  name              = "/aws/lambda/${local.name}-testplayers"
  retention_in_days = 14
}

data "aws_iam_policy_document" "testplayers_lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "testplayers_lambda" {
  name               = "${local.name}-testplayers-lambda"
  assume_role_policy = data.aws_iam_policy_document.testplayers_lambda_assume.json
}

data "aws_iam_policy_document" "testplayers_lambda" {
  statement {
    sid       = "WriteItsLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.testplayers_lambda.arn}:*"]
  }
  statement {
    sid     = "RunTheCopyOnTheVm"
    actions = ["ssm:SendCommand"]
    resources = [
      aws_instance.vm.arn,
      "arn:aws:ssm:${var.region}::document/AWS-RunShellScript",
    ]
  }
}

resource "aws_iam_role_policy" "testplayers_lambda" {
  name   = "send-the-copy-command"
  role   = aws_iam_role.testplayers_lambda.id
  policy = data.aws_iam_policy_document.testplayers_lambda.json
}

resource "aws_lambda_function" "testplayers" {
  function_name    = "${local.name}-testplayers"
  description      = "Copies a new testplayers.json from S3 to the VM (infra/aws/terraform/environment/testplayers.tf)"
  role             = aws_iam_role.testplayers_lambda.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "sync_testplayers.handler"
  filename         = data.archive_file.testplayers_lambda.output_path
  source_code_hash = data.archive_file.testplayers_lambda.output_base64sha256
  memory_size      = 128
  timeout          = 30

  environment {
    variables = {
      ENVIRONMENT = var.environment
      INSTANCE_ID = aws_instance.vm.id
    }
  }

  depends_on = [aws_cloudwatch_log_group.testplayers_lambda, aws_iam_role_policy.testplayers_lambda]
}

resource "aws_lambda_permission" "testplayers_from_s3" {
  statement_id   = "AllowConfigBucket"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.testplayers.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.config.arn
  source_account = data.aws_caller_identity.current.account_id
}

resource "aws_s3_bucket_notification" "config" {
  bucket = aws_s3_bucket.config.id
  lambda_function {
    lambda_function_arn = aws_lambda_function.testplayers.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "testplayers.json"
  }
  depends_on = [aws_lambda_permission.testplayers_from_s3]
}
