#!/usr/bin/env bash
# Deploys one build of FriendlyFire on the VM. Run as root by the "Deploy to AWS" workflow
# through SSM Run Command (no SSH). The workflow sends this folder (compose.yaml, the
# Caddyfile, this script, sync-testplayers.sh, postgres-backup.sh) and the Postgres init
# script, at the commit being deployed, inside the command itself and unpacks them in /opt/friendlyfire/release: the VM never
# needs access to GitHub, so the repository can be private.
#
#   bash /opt/friendlyfire/release/deploy.sh <environment> <commit>
#
# 1. Copies the stack files into /opt/friendlyfire.
# 2. Writes .env from SSM Parameter Store (/friendlyfire/<environment>/env/*).
# 3. Copies the test players from the S3 config bucket (sync-testplayers.sh) and installs
#    the unit that copies them again at boot.
# 4. Installs the nightly database backup (postgres-backup.sh, a systemd timer).
# 5. Pulls the images tagged <commit> from ECR and restarts what changed.
# 6. Waits until the Gateway answers, then removes images older than a week.
set -euo pipefail
export PATH="${PATH}:/snap/bin"

environment=${1:?usage: deploy.sh <environment> <commit>}
commit=${2:?usage: deploy.sh <environment> <commit>}

dir=/opt/friendlyfire
release=$(cd "$(dirname "$0")" && pwd)
params=/friendlyfire/${environment}

token=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
region=$(curl -fsS -H "X-aws-ec2-metadata-token: ${token}" http://169.254.169.254/latest/meta-data/placement/region)
account=$(aws sts get-caller-identity --query Account --output text)
registry=${account}.dkr.ecr.${region}.amazonaws.com
export AWS_DEFAULT_REGION=${region}

log() { echo "[deploy $(date -u +%H:%M:%S)] $*"; }

# Postgres and Caddy keep their data on the data disk. If it isn't mounted, starting the
# stack would quietly put a new, empty database on the system disk instead.
if ! mountpoint -q /srv/friendlyfire; then
  log "the data disk isn't mounted at /srv/friendlyfire: see infra/aws/README.md, \"A lost data disk\""
  exit 1
fi

mkdir -p "${dir}/postgres-init"
cd "${dir}"
# One deploy at a time.
exec 8> "${dir}/.deploy.lock"
flock 8

log "stack files from ${commit}"
cp "${release}/compose.yaml" "${release}/Caddyfile" "${release}/sync-testplayers.sh" "${release}/postgres-backup.sh" .
cp "${release}/postgres-init/01-schemas.sh" postgres-init/

umask 077
log "writing .env from ${params}/env"
aws ssm get-parameters-by-path --path "${params}/env/" --recursive --with-decryption --output json \
  | python3 -c '
import json, re, sys
# Values that must look a certain way, checked here so a placeholder left in fails now,
# with its name, instead of as a container that keeps restarting.
shapes = {
    "ACME_EMAIL": (r"[^@\s]+@[^@\s]+\.[^@\s]+", "an email address"),
    "DOMAIN": (r"[a-z0-9-]+(\.[a-z0-9-]+)+", "a bare domain such as example.com (no https://, no app.)"),
}
lines = []
for p in json.load(sys.stdin)["Parameters"]:
    name, value = p["Name"].rsplit("/", 1)[1], p["Value"]
    if "\x27" in value or "\n" in value or "\r" in value:
        sys.exit(f"{name}: values cannot contain a single quote, a newline or a carriage return")
    if name in shapes and not re.fullmatch(shapes[name][0], value):
        sys.exit(f"{name} in SSM Parameter Store must be {shapes[name][1]}; fix it with put-parameter --overwrite")
    lines.append(f"{name}=\x27{value}\x27")
print("\n".join(sorted(lines)))
' > .env.new
{
  echo "REGISTRY=${registry}"
  echo "IMAGE_PREFIX=friendlyfire-${environment}"
  echo "IMAGE_TAG=${commit}"
} >> .env.new
mv .env.new .env
umask 022

# The test players (the mock RSO's list and the Gateway's invite list) come from the S3
# config bucket. A new upload is copied by the testplayers Lambda without a deploy; the
# copy here and the boot unit cover an upload while the VM was off.
log "test players from S3"
bash "${dir}/sync-testplayers.sh" "${environment}"
unit=/etc/systemd/system/friendlyfire-testplayers.service
cat > "${unit}.new" <<UNIT
[Unit]
Description=Copy FriendlyFire's test players from S3 (infra/aws/deploy/sync-testplayers.sh)
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin
ExecStart=/bin/bash ${dir}/sync-testplayers.sh ${environment}
Restart=on-failure
RestartSec=30

[Install]
WantedBy=multi-user.target
UNIT
if ! cmp -s "${unit}.new" "${unit}"; then
  mv "${unit}.new" "${unit}"
  systemctl daemon-reload
  systemctl enable friendlyfire-testplayers.service
else
  rm -f "${unit}.new"
fi

# Nightly database dump to the S3 backups bucket. Persistent: a night missed while the
# VM was off runs at the next boot.
install_unit() {
  local path=$1 content=$2
  printf '%s\n' "${content}" > "${path}.new"
  if cmp -s "${path}.new" "${path}"; then
    rm -f "${path}.new"
    return 1
  fi
  mv "${path}.new" "${path}"
}
backup_changed=0
install_unit /etc/systemd/system/friendlyfire-postgres-backup.service "[Unit]
Description=Back up FriendlyFire's database to S3 (infra/aws/deploy/postgres-backup.sh)
After=docker.service

[Service]
Type=oneshot
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin
ExecStart=/bin/bash ${dir}/postgres-backup.sh ${environment} backup" && backup_changed=1
install_unit /etc/systemd/system/friendlyfire-postgres-backup.timer "[Unit]
Description=Nightly FriendlyFire database backup

[Timer]
OnCalendar=*-*-* 08:00:00 UTC
Persistent=true
RandomizedDelaySec=10m

[Install]
WantedBy=timers.target" && backup_changed=1
if [ "${backup_changed}" -eq 1 ]; then
  systemctl daemon-reload
  systemctl enable --now friendlyfire-postgres-backup.timer
fi

log "pulling images ${registry}/friendlyfire-${environment}/*:${commit}"
aws ecr get-login-password | docker login --username AWS --password-stdin "${registry}" > /dev/null
docker compose pull --quiet

log "starting"
docker compose up -d --remove-orphans

log "waiting for the Gateway"
for _ in $(seq 1 60); do
  if docker compose exec -T caddy wget -qO- http://gateway-service:8080/api/health 2> /dev/null | grep -q UP; then
    restarting=$(docker compose ps --status restarting --quiet | wc -l)
    if [ "${restarting}" -eq 0 ]; then
      docker compose ps --format 'table {{.Service}}\t{{.Status}}'
      log "up: ${commit}"
      docker image prune --all --force --filter "until=168h" > /dev/null
      exit 0
    fi
  fi
  sleep 5
done

docker compose ps --format 'table {{.Service}}\t{{.Status}}'
docker compose logs --tail 40
log "the Gateway didn't come up within 5 minutes"
exit 1
