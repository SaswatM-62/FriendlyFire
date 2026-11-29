#!/usr/bin/env bash
# Backs up FriendlyFire's database to the environment's S3 backups bucket, or restores it.
#
#   bash /opt/friendlyfire/postgres-backup.sh <environment> backup
#   bash /opt/friendlyfire/postgres-backup.sh <environment> list
#   bash /opt/friendlyfire/postgres-backup.sh <environment> restore <name>|latest
#
# backup:  pg_dump (custom format, compressed) inside the postgres container, checked with
#          pg_restore --list, then uploaded as postgres/<UTC date and time>.dump. Run every
#          night by the friendlyfire-postgres-backup timer that deploy.sh installs. The
#          bucket keeps each dump for backup_days (Terraform, backups.tf).
# list:    the dumps in the bucket, oldest first.
# restore: downloads one dump, stops the services that use the database, replaces the
#          database's contents with the dump (in one transaction: all or nothing), and
#          starts everything again. Rooms in progress end, as with a deploy.
#
# Run as root on the VM (Session Manager: sudo bash ...).
set -euo pipefail
export PATH="${PATH}:/snap/bin"

environment=${1:?usage: postgres-backup.sh <environment> backup|list|restore <name>|latest}
action=${2:?usage: postgres-backup.sh <environment> backup|list|restore <name>|latest}
dir=/opt/friendlyfire
work=/srv/friendlyfire/backup-work
# The services that read or write Postgres; stopped during a restore.
db_clients=(gateway-service account-service room-service scoring-service match-data-service quiz-engine-service)

log() { echo "[postgres-backup $(date -u +%H:%M:%S)] $*"; }

token=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
region=$(curl -fsS -H "X-aws-ec2-metadata-token: ${token}" http://169.254.169.254/latest/meta-data/placement/region)
export AWS_DEFAULT_REGION=${region}
account=$(aws sts get-caller-identity --query Account --output text)
bucket="friendlyfire-${environment}-backups-${account}"

cd "${dir}"
mkdir -p "${work}"
chmod 700 "${work}"
exec 7> "${dir}/.postgres-backup.lock"
flock 7

case "${action}" in
  backup)
    name="$(date -u +%Y-%m-%dT%H%MZ).dump"
    file="${work}/${name}"
    trap 'rm -f "${file}"' EXIT
    log "dumping the database"
    docker compose exec -T postgres pg_dump -U friendlyfire -d friendlyfire --format=custom > "${file}"
    # A dump that pg_restore can't read is worse than none: check it before uploading.
    docker compose exec -T postgres pg_restore --list < "${file}" > /dev/null
    size=$(du -h "${file}" | cut -f1)
    aws s3 cp --only-show-errors "${file}" "s3://${bucket}/postgres/${name}"
    log "uploaded postgres/${name} (${size}) to ${bucket}"
    ;;

  list)
    aws s3 ls "s3://${bucket}/postgres/"
    ;;

  restore)
    wanted=${3:?usage: postgres-backup.sh <environment> restore <name>|latest}
    if [ "${wanted}" = latest ]; then
      wanted=$(aws s3 ls "s3://${bucket}/postgres/" | awk '{print $4}' | grep '\.dump$' | sort | tail -n 1)
      [ -n "${wanted}" ] || { log "no dumps in ${bucket}"; exit 1; }
    fi
    file="${work}/restore-${wanted}"
    trap 'rm -f "${file}"' EXIT
    log "downloading postgres/${wanted}"
    aws s3 cp --only-show-errors "s3://${bucket}/postgres/${wanted}" "${file}"
    docker compose exec -T postgres pg_restore --list < "${file}" > /dev/null
    log "stopping the services that use the database"
    docker compose stop "${db_clients[@]}"
    log "restoring ${wanted}"
    if ! docker compose exec -T postgres pg_restore -U friendlyfire -d friendlyfire \
      --clean --if-exists --single-transaction --no-owner < "${file}"; then
      log "the restore failed and was rolled back: the database is as it was. Starting the services again."
      docker compose up -d
      exit 1
    fi
    docker compose up -d
    log "restored ${wanted}; the services are starting"
    ;;

  *)
    echo "unknown action: ${action} (backup, list or restore)" >&2
    exit 2
    ;;
esac
