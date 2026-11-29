#!/bin/bash
# First boot of the VM (cloud-init, as root). A Terraform template: it fills in
# $${data_volume_id}, and $${...} becomes a plain shell expansion.
# shellcheck disable=SC2034,SC2154
# Installs Docker and the AWS CLI, adds swap, and mounts the data disk at
# /srv/friendlyfire. Deploys come later through SSM (infra/aws/deploy/deploy.sh).
set -euxo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y docker.io docker-compose-v2 python3 curl
snap install aws-cli --classic

# Docker: rotate container logs, start at boot.
cat > /etc/docker/daemon.json <<'JSON'
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }
JSON
systemctl enable --now docker
systemctl restart docker

# 2 GB of swap: the stack is sized for the 2 GB t4g.small, with a little room to spare.
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
swapon -a
echo 'vm.swappiness=10' > /etc/sysctl.d/90-friendlyfire.conf
sysctl --system

# The data disk: wait for the attachment, format it the first time only, mount it.
volume="${data_volume_id}"
device="/dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_$${volume//-/}"
for _ in $(seq 1 60); do
  [ -e "$device" ] && break
  sleep 5
done
if ! blkid "$device"; then
  mkfs.ext4 -L ffdata "$device"
fi
mkdir -p /srv/friendlyfire
if ! grep -q 'LABEL=ffdata' /etc/fstab; then
  echo 'LABEL=ffdata /srv/friendlyfire ext4 defaults,nofail 0 2' >> /etc/fstab
fi
mount -a
mkdir -p /srv/friendlyfire/postgres /srv/friendlyfire/caddy/data /srv/friendlyfire/caddy/config /opt/friendlyfire
