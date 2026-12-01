#!/usr/bin/env bash
# Runs on every VM first: host names, monitoring tools, the livepoll user and its config file.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "==> [common] host names"
sed -i '/# livepoll$/d' /etc/hosts
cat >> /etc/hosts <<'EOF'
192.168.56.10 web # livepoll
192.168.56.11 app # livepoll
192.168.56.12 db # livepoll
EOF

echo "==> [common] time zone (cron backups run at 02:00 local time)"
timedatectl set-timezone Europe/Skopje

echo "==> [common] packages: process monitoring tools"
apt-get update -q
apt-get install -y -q htop sysstat rsync curl ca-certificates cron

echo "==> [common] livepoll system user and config"
id livepoll >/dev/null 2>&1 || useradd --system --home-dir /opt/livepoll --shell /usr/sbin/nologin livepoll
install -d -o livepoll -g livepoll /opt/livepoll /opt/livepoll/venvs
install -d -m 755 /etc/livepoll
cat > /etc/livepoll/livepoll.env <<EOF
# Read by the systemd units (EnvironmentFile=). Written by vm/provision/common.sh.
OPTION_A=${OPTION_A}
OPTION_B=${OPTION_B}
REDIS_HOST=app
DB_HOST=db
POSTGRES_USER=${POSTGRES_USER}
POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
POSTGRES_DB=${POSTGRES_DB}
EOF
chown root:livepoll /etc/livepoll/livepoll.env
chmod 640 /etc/livepoll/livepoll.env
