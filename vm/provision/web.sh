#!/usr/bin/env bash
# web VM (192.168.56.10): vote (Flask + gunicorn, port 8080) and result (Node.js 20, port 8081) under systemd.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "==> [web] install Python and Node.js 20"
apt-get install -y -q python3-venv
if ! node --version 2>/dev/null | grep -q '^v20\.'; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y -q nodejs
fi

echo "==> [web] vote: code and virtualenv"
rsync -a --delete --exclude __pycache__ --exclude Dockerfile --exclude .dockerignore \
  /livepoll/vote/ /opt/livepoll/vote/
[ -x /opt/livepoll/venvs/vote/bin/python ] || python3 -m venv /opt/livepoll/venvs/vote
/opt/livepoll/venvs/vote/bin/pip install -q --upgrade pip
/opt/livepoll/venvs/vote/bin/pip install -q -r /opt/livepoll/vote/requirements.txt

echo "==> [web] result: code and npm packages"
rsync -a --delete --exclude node_modules --exclude Dockerfile --exclude .dockerignore \
  /livepoll/result/ /opt/livepoll/result/
(cd /opt/livepoll/result && npm install --omit=dev --no-audit --no-fund --loglevel=error)
chown -R livepoll:livepoll /opt/livepoll

echo "==> [web] systemd units: vote, result"
cat > /etc/systemd/system/vote.service <<'EOF'
[Unit]
Description=LivePoll vote (Flask + gunicorn on :8080)
After=network-online.target
Wants=network-online.target

[Service]
User=livepoll
WorkingDirectory=/opt/livepoll/vote
EnvironmentFile=/etc/livepoll/livepoll.env
ExecStart=/opt/livepoll/venvs/vote/bin/gunicorn app:app -b 0.0.0.0:8080 --workers 2 --access-logfile -
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/result.service <<'EOF'
[Unit]
Description=LivePoll result (Node.js + Socket.IO on :8081)
After=network-online.target
Wants=network-online.target

[Service]
User=livepoll
WorkingDirectory=/opt/livepoll/result
EnvironmentFile=/etc/livepoll/livepoll.env
Environment=PORT=8081 NODE_ENV=production
ExecStart=/usr/bin/node server.js
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable vote result
systemctl restart vote result

echo "==> [web] health checks"
for i in $(seq 1 30); do
  if curl -fsS localhost:8080/healthz >/dev/null && curl -fsS localhost:8081/healthz >/dev/null; then
    echo "==> [web] ready:"
    echo "      Vote:    http://192.168.56.10:8080"
    echo "      Results: http://192.168.56.10:8081"
    exit 0
  fi
  sleep 2
done
echo "Health check failed - see: vagrant ssh web -c 'journalctl -u vote -u result -n 50'" >&2
exit 1
