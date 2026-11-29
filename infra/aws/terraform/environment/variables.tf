variable "environment" {
  description = "dev (the test site, from dev/main) or prod (from prod/main). Names every resource."
  type        = string
  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "region" {
  description = "Your AWS project's region (AWS Settings > Project > Overview > Additional info; or `aws configure list` after `aws login`). A project account can't run EC2, Lambda or ECR in any other region."
  type        = string
}

variable "availability_zone" {
  description = "The one zone the VM and its data volume live in. Empty: the region's first zone (<region>a)."
  type        = string
  default     = ""
}

variable "domain" {
  description = "The domain the site is served under: app.<domain>, api.<domain> and rso.<domain> must point at the Elastic IP (DNS is outside AWS)."
  type        = string
}

variable "instance_type" {
  description = "The VM. ARM (Graviton): the images are built for arm64."
  type        = string
  default     = "t4g.small"
}

variable "data_volume_gb" {
  description = "Size of the separate data disk (Postgres, Caddy's certificates), snapshotted daily."
  type        = number
  default     = 20
}

variable "snapshot_days" {
  description = "How many daily snapshots of the data disk to keep."
  type        = number
  default     = 7
}
