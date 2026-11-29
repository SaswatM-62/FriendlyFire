output "public_ip" {
  description = "Point app., api. and rso.<domain> here (A records at your DNS provider)."
  value       = aws_eip.vm.public_ip
}

output "dns_records" {
  description = "The A records to create."
  value       = { for host in ["app", "api", "rso"] : "${host}.${var.domain}" => aws_eip.vm.public_ip }
}

output "instance_id" {
  description = "The VM: GitHub variable AWS_INSTANCE_ID; `aws ssm start-session --target <id>` for a shell."
  value       = aws_instance.vm.id
}

output "deploy_user" {
  description = "The deploy workflow's IAM user: make its access key with the CLI and save it as GitHub secrets (infra/aws/README.md)."
  value       = aws_iam_user.deploy.name
}

output "image_prefix" {
  description = "ECR repositories: <registry>/<image_prefix>/<service>."
  value       = local.name
}

output "parameter_path" {
  description = "Where deploy.sh reads settings and secrets: <path>/env/<NAME>."
  value       = local.parameter_path
}

output "backup_bucket" {
  description = "The nightly database dumps: s3://<backup_bucket>/postgres/<date>.dump"
  value       = aws_s3_bucket.backups.bucket
}

output "config_bucket" {
  description = "Upload the test players here: aws s3 cp testplayers.json s3://<config_bucket>/testplayers.json"
  value       = aws_s3_bucket.config.bucket
}
