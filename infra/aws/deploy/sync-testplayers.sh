#!/usr/bin/env bash
# Copies the environment's test players (testplayers.json in its S3 config bucket) to
# /opt/friendlyfire/config on the VM. The Gateway (its invite list) and the mock RSO (who
# can link which Riot ID) re-read that file within about 10 seconds: nothing restarts.
#
#   bash /opt/friendlyfire/sync-testplayers.sh <environment>
#
# Run as root by:
# - the environment's testplayers Lambda, through SSM, each time a new file is uploaded
# - deploy.sh, on every deploy
# - the friendlyfire-testplayers systemd unit, at every boot (an upload while the VM was
#   off is picked up then)
#
# A file that isn't a JSON list of players is refused, and the current one stays.
set -euo pipefail
export PATH="${PATH}:/snap/bin"

environment=${1:?usage: sync-testplayers.sh <environment>}
config=/opt/friendlyfire/config
target=${config}/testplayers.json

log() { echo "[testplayers $(date -u +%H:%M:%S)] $*"; }

mkdir -p "${config}"
chmod 755 "${config}"
# One copy at a time (an upload during a deploy).
exec 9> /opt/friendlyfire/.testplayers.lock
flock 9

token=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
region=$(curl -fsS -H "X-aws-ec2-metadata-token: ${token}" http://169.254.169.254/latest/meta-data/placement/region)
export AWS_DEFAULT_REGION=${region}
account=$(aws sts get-caller-identity --query Account --output text)
source="s3://friendlyfire-${environment}-config-${account}/testplayers.json"

new=$(mktemp "${config}/.testplayers.XXXXXX")
trap 'rm -f "${new}"' EXIT
if ! aws s3 cp --only-show-errors "${source}" "${new}"; then
  log "can't copy ${source}: upload it first (infra/aws/README.md, step 5: Test players)"
  exit 1
fi

count=$(python3 - "${new}" <<'PY'
import json, sys
try:
    with open(sys.argv[1]) as f:
        players = json.load(f)
except ValueError as e:
    sys.exit(f"not valid JSON: {e}")
if not isinstance(players, list) or not players or not all(isinstance(p, dict) for p in players):
    sys.exit("expected a non-empty JSON list of players")
print(len(players))
PY
) || {
  log "refused the new file; keeping the current one"
  exit 1
}

if cmp -s "${new}" "${target}"; then
  log "unchanged (${count} players)"
  exit 0
fi
# The services run as non-root users and must read it. mv in the same folder is atomic:
# readers see the old file or the new one, never half of it.
chmod 644 "${new}"
mv "${new}" "${target}"
log "updated: ${count} players; the Gateway and the mock RSO pick it up within about 10 seconds"
