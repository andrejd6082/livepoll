#!/usr/bin/env bash
# app VM (192.168.56.11): Redis (the vote queue) and the worker under systemd.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "==> [app] install Redis and Python"
apt-get install -y -q redis-server python3-venv

echo "==> [app] Redis listens on the private network"
# Only reachable from the host-only network 192.168.56.0/24; the NAT interface is not reachable from outside.
sed -i -E 's/^bind .*/bind 0.0.0.0/; s/^protected-mode .*/protected-mode no/' /etc/redis/redis.conf
systemctl enable redis-server
systemctl restart redis-server

echo "==> [app] worker code and virtualenv"
rsync -a --delete --exclude __pycache__ --exclude Dockerfile --exclude .dockerignore \
  /livepoll/worker/ /opt/livepoll/worker/
[ -x /opt/livepoll/venvs/worker/bin/python ] || python3 -m venv /opt/livepoll/venvs/worker
/opt/livepoll/venvs/worker/bin/pip install -q --upgrade pip
/opt/livepoll/venvs/worker/bin/pip install -q -r /opt/livepoll/worker/requirements.txt
chown -R livepoll:livepoll /opt/livepoll

echo "==> [app] systemd unit: worker"
cat > /etc/systemd/system/worker.service <<'EOF'
[Unit]
Description=LivePoll worker (Redis -> PostgreSQL)
After=network-online.target redis-server.service
Wants=network-online.target

[Service]
User=livepoll
WorkingDirectory=/opt/livepoll/worker
EnvironmentFile=/etc/livepoll/livepoll.env
Environment=PYTHONUNBUFFERED=1
ExecStart=/opt/livepoll/venvs/worker/bin/python worker.py
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable worker
systemctl restart worker

sleep 3
systemctl is-active --quiet redis-server && systemctl is-active --quiet worker
echo "==> [app] ready: Redis on 192.168.56.11:6379, worker running (journalctl -u worker -f)"
