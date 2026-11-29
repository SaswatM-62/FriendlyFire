# Database backups: every night the VM dumps Postgres (pg_dump, custom format) and uploads
# the file to this private bucket (infra/aws/deploy/postgres-backup.sh, run by a systemd
# timer that deploy.sh installs). Each dump is kept var.backup_days days.
# Restoring: infra/aws/README.md, "Backups and restoring the database".
#
# The data disk itself (vm.tf) keeps Postgres across VM rebuilds; these dumps cover a
# broken database, a bad migration or a lost disk, and can be loaded locally too.

resource "aws_s3_bucket" "backups" {
  bucket = "${local.name}-backups-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_public_access_block" "backups" {
  bucket                  = aws_s3_bucket.backups.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backups" {
  bucket = aws_s3_bucket.backups.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Each night's dump has its own name (postgres/<date>.dump), so nothing is overwritten;
# versioning still keeps a deleted or replaced dump for a day.
resource "aws_s3_bucket_versioning" "backups" {
  bucket = aws_s3_bucket.backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket = aws_s3_bucket.backups.id
  rule {
    id     = "keep-${var.backup_days}-days"
    status = "Enabled"
    filter {}
    expiration {
      days = var.backup_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
  depends_on = [aws_s3_bucket_versioning.backups]
}
