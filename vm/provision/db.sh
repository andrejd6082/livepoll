#!/usr/bin/env bash
# db VM (192.168.56.12): PostgreSQL 16, reachable from the private network,
# plus a nightly pg_dump with cron and a restore script.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "==> [db] install PostgreSQL"
apt-get install -y -q postgresql
PG_VER=$(ls /etc/postgresql | sort -V | tail -n 1)
PG_CONF=/etc/postgresql/${PG_VER}/main

echo "==> [db] listen on the private network (192.168.56.0/24 only)"
cat > "${PG_CONF}/conf.d/livepoll.conf" <<'EOF'
listen_addresses = '*'
EOF
HBA_LINE="host all all 192.168.56.0/24 scram-sha-256"
grep -qxF "${HBA_LINE}" "${PG_CONF}/pg_hba.conf" || echo "${HBA_LINE}" >> "${PG_CONF}/pg_hba.conf"
systemctl enable postgresql
systemctl restart postgresql

echo "==> [db] role '${POSTGRES_USER}' and database '${POSTGRES_DB}'"
sudo -u postgres psql -q -v ON_ERROR_STOP=1 \
  -v user="${POSTGRES_USER}" -v pw="${POSTGRES_PASSWORD}" -v db="${POSTGRES_DB}" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN', :'user')
 WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'user') \gexec
ALTER ROLE :"user" WITH LOGIN PASSWORD :'pw';
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'user')
 WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db') \gexec
SQL

echo "==> [db] backup: pg_dump every night at 02:00, keep the last 7 (same policy as k8s/50-backup.yaml)"
install -d -o postgres -g postgres -m 750 /var/backups/livepoll

cat > /usr/local/bin/livepoll-backup <<'EOF'
#!/usr/bin/env bash
# Dump the LivePoll database to /var/backups/livepoll. Run as root or postgres.
set -euo pipefail
DB=__DB__
DIR=/var/backups/livepoll
FILE="${DIR}/votes-$(date +%Y%m%d-%H%M%S).sql"
if [ "$(id -un)" != postgres ]; then exec sudo -u postgres "$0" "$@"; fi
pg_dump --clean --if-exists "${DB}" > "${FILE}"
echo "Saved ${FILE} ($(wc -c < "${FILE}") bytes)"
ls -1t "${DIR}"/votes-*.sql | tail -n +8 | xargs -r rm --
EOF

cat > /usr/local/bin/livepoll-restore <<'EOF'
#!/usr/bin/env bash
# Restore a dump made by livepoll-backup:  sudo livepoll-restore [file]   (default: newest backup)
set -euo pipefail
DB=__DB__
FILE="${1:-$(ls -1t /var/backups/livepoll/votes-*.sql | head -n 1)}"
[ -f "${FILE}" ] || { echo "No such backup: ${FILE}" >&2; exit 1; }
echo "Restoring ${FILE} into ${DB}"
sudo -u postgres psql -q -v ON_ERROR_STOP=1 -d "${DB}" < "${FILE}"
echo "Done. Votes now: $(sudo -u postgres psql -tA -d "${DB}" -c 'SELECT count(*) FROM votes')"
EOF

cat > /usr/local/bin/livepoll-backup-test <<'EOF'
#!/usr/bin/env bash
# Prove the backup works: back up, delete every vote, restore, compare counts.
set -euo pipefail
DB=__DB__
count() { sudo -u postgres psql -tA -d "${DB}" -c 'SELECT count(*) FROM votes'; }
BEFORE=$(count);                          echo "1. votes before:        ${BEFORE}"
/usr/local/bin/livepoll-backup
sudo -u postgres psql -q -d "${DB}" -c 'DELETE FROM votes'
echo "2. after DELETE:        $(count)"
/usr/local/bin/livepoll-restore > /dev/null
AFTER=$(count);                           echo "3. after restore:       ${AFTER}"
[ "${BEFORE}" = "${AFTER}" ] && echo "RESTORE OK" || { echo "RESTORE FAILED" >&2; exit 1; }
EOF

sed -i "s/__DB__/${POSTGRES_DB}/" /usr/local/bin/livepoll-backup /usr/local/bin/livepoll-restore /usr/local/bin/livepoll-backup-test
chmod 755 /usr/local/bin/livepoll-backup /usr/local/bin/livepoll-restore /usr/local/bin/livepoll-backup-test

cat > /etc/cron.d/livepoll-backup <<'EOF'
# Nightly LivePoll backup. Output goes to the journal:  journalctl -t livepoll-backup
0 2 * * * postgres /usr/local/bin/livepoll-backup 2>&1 | logger -t livepoll-backup
EOF
chmod 644 /etc/cron.d/livepoll-backup
systemctl enable --now cron

echo "==> [db] ready: PostgreSQL ${PG_VER} on 192.168.56.12:5432"
