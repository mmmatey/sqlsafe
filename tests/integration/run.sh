#!/usr/bin/env bash
# Integration tests against real MariaDB + PostgreSQL, a local sshd, rclone, gpg and a webhook receiver.
# Designed to run inside the `runner` container of tests/docker-compose.yml (`make test-docker`).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SQLSAFE="$ROOT/bin/sqlsafe"
W=$(mktemp -d)
MYSQL_HOST=${MYSQL_HOST:-mariadb}
MYSQL_PW=${MYSQL_ROOT_PASSWORD:-rootpw}
PG_HOST=${PG_HOST:-postgres}
PG_PW=${PG_PASSWORD:-pgpw}
PASS=0
FAIL=0

ok() { PASS=$((PASS + 1)); printf '  \033[32m✔\033[0m %s\n' "$*"; }
ko() { FAIL=$((FAIL + 1)); printf '  \033[31m✘\033[0m %s\n' "$*"; }
check() { local d=$1; shift; if "$@"; then ok "$d"; else ko "$d"; fi; }
my() { mariadb -h "$MYSQL_HOST" -uroot -p"$MYSQL_PW" "$@"; }
pg() { PGPASSWORD=$PG_PW psql -X -q -h "$PG_HOST" -U postgres "$@"; }
have() { command -v "$1" >/dev/null 2>&1; }
skip() { printf '  \033[33m-\033[0m skipped: %s\n' "$*"; }
HAVE_PG=0; have psql && HAVE_PG=1
HAVE_WEBHOOK=0; have python3 && have curl && HAVE_WEBHOOK=1
HAVE_SSHD=0; [ -x /usr/sbin/sshd ] && have ssh && have ssh-keygen && HAVE_SSHD=1
HAVE_RCLONE=0; have rclone && HAVE_RCLONE=1
HAVE_GPG=0; have gpg && have gpg-agent && HAVE_GPG=1

cleanup() {
  [ -n "${WEBHOOK_PID:-}" ] && kill "$WEBHOOK_PID" 2>/dev/null
  rm -rf "$W"
}
trap cleanup EXIT

echo "== waiting for databases"
for _ in $(seq 1 60); do
  my -e 'SELECT 1' >/dev/null 2>&1 && { [ $HAVE_PG = 0 ] || pg -c 'SELECT 1' >/dev/null 2>&1; } && break
  sleep 1
done
my -e 'SELECT 1' >/dev/null || { echo "MariaDB not reachable"; exit 1; }
if [ $HAVE_PG = 1 ]; then pg -c 'SELECT 1' >/dev/null || { echo "PostgreSQL not reachable"; exit 1; }; fi

echo "== seeding"
my -e "DROP DATABASE IF EXISTS itest_a; DROP DATABASE IF EXISTS itest_b;
       CREATE DATABASE itest_a; CREATE DATABASE itest_b;
       CREATE TABLE itest_a.t (id INT PRIMARY KEY, name VARCHAR(20));
       INSERT INTO itest_a.t VALUES (1,'one'),(2,'two'),(3,'three');
       CREATE TABLE itest_b.u (id INT); INSERT INTO itest_b.u VALUES (7);"
if [ $HAVE_PG = 1 ]; then
  pg -c "DROP DATABASE IF EXISTS pgtest" -c "CREATE DATABASE pgtest"
  pg -d pgtest -c "CREATE TABLE items (id int, label text); INSERT INTO items VALUES (1,'a'),(2,'b');"
fi

if [ $HAVE_WEBHOOK = 1 ]; then
  echo "== webhook receiver"
  python3 "$ROOT/tests/integration/webhook_server.py" "$W/webhook.jsonl" 18099 &
  WEBHOOK_PID=$!
fi

mkdir -p "$W/sshremote"
if [ $HAVE_SSHD = 1 ]; then
  echo "== local sshd (key auth to localhost)"
  mkdir -p /run/sshd /root/.ssh
  ssh-keygen -q -t ed25519 -N '' -f "$W/id_ed25519"
  cat "$W/id_ed25519.pub" >>/root/.ssh/authorized_keys
  chmod 700 /root/.ssh && chmod 600 /root/.ssh/authorized_keys
  [ -f /etc/ssh/ssh_host_ed25519_key ] || ssh-keygen -A >/dev/null
  /usr/sbin/sshd -p 2222 -o PasswordAuthentication=no
fi

printf 'integration-passphrase\n' >"$W/backup.pass"
chmod 600 "$W/backup.pass"

base_env() {
  cat <<EOF
SQLSAFE_NAME=itest
SQLSAFE_TZ=UTC
SQLSAFE_LOG_FILE=$W/sqlsafe.log
SQLSAFE_LOCK_FILE=$W/lock
EOF
  if [ $HAVE_WEBHOOK = 1 ]; then
    cat <<EOF
SQLSAFE_NOTIFY=webhook
SQLSAFE_NOTIFY_ON=always
SQLSAFE_WEBHOOK_URL=http://127.0.0.1:18099/hook
SQLSAFE_WEBHOOK_FORMAT=json
EOF
  fi
}
webhook_has() {
  if [ $HAVE_WEBHOOK = 1 ]; then check "$1" grep -q "$2" "$W/webhook.jsonl"; else skip "$1 (no python3/curl)"; fi
}
write_env() { (umask 077 && cat >"$W/$1"); }

# --------------------------------------------------------------------------- MySQL single + dir
echo "== mysql: single dump, gzip, dir storage"
{ base_env; cat <<EOF
SQLSAFE_DB_ENGINE=mariadb
SQLSAFE_DB_HOST=$MYSQL_HOST
SQLSAFE_DB_USER=root
SQLSAFE_DB_PASSWORD="$MYSQL_PW"
SQLSAFE_BACKUP_DIR=$W/b1
SQLSAFE_STORAGE=dir
SQLSAFE_DIR_PATH=$W/remote1
EOF
} | write_env mysql1.env

check "sqlsafe check passes" "$SQLSAFE" -q --env "$W/mysql1.env" check >/dev/null
check "backup run succeeds" "$SQLSAFE" -q --env "$W/mysql1.env" run
F1=$(find "$W/remote1" -name all_databases.sql.gz | head -1)
check "file uploaded to dir storage" test -n "$F1"
check "gzip is valid" gzip -t "$F1"
# shellcheck disable=SC2016  # literal backticks in the SQL
check "dump contains itest_a" grep -q 'CREATE DATABASE /\*!32312 IF NOT EXISTS\*/ `itest_a`' <(gzip -dc "$F1")
webhook_has "webhook got status ok" '"status":"ok"'
check "password not leaked to log" bash -c "! grep -q '$MYSQL_PW' '$W/sqlsafe.log'"

# --------------------------------------------------------------------------- MySQL per-db + zstd + gpg + ssh, restore
echo "== mysql: per-db, zstd, gpg, ssh storage, restore"
if [ $HAVE_SSHD = 1 ]; then
  STORAGE_CFG="SQLSAFE_STORAGE=ssh
SQLSAFE_SSH_HOST=127.0.0.1
SQLSAFE_SSH_PORT=2222
SQLSAFE_SSH_USER=root
SQLSAFE_SSH_KEY=$W/id_ed25519
SQLSAFE_SSH_PATH=$W/sshremote
SQLSAFE_SSH_RETENTION_DAYS=30"
else
  skip "ssh storage (no sshd) - using dir storage for this block"
  STORAGE_CFG="SQLSAFE_STORAGE=dir
SQLSAFE_DIR_PATH=$W/sshremote"
fi
if [ $HAVE_GPG = 1 ]; then
  CRYPT_CFG="SQLSAFE_ENCRYPT=gpg
SQLSAFE_GPG_PASSPHRASE_FILE=$W/backup.pass"; EXT=.sql.zst.gpg
else
  skip "gpg encryption (gpg-agent missing) - testing without encryption"
  CRYPT_CFG="SQLSAFE_ENCRYPT=none"; EXT=.sql.zst
fi
{ base_env; cat <<EOF
SQLSAFE_DB_ENGINE=mysql
SQLSAFE_DB_HOST=$MYSQL_HOST
SQLSAFE_DB_USER=root
SQLSAFE_DB_PASSWORD="$MYSQL_PW"
SQLSAFE_DUMP_MODE=per-db
SQLSAFE_DB_EXCLUDE=mysql
SQLSAFE_COMPRESS=zstd
$CRYPT_CFG
SQLSAFE_BACKUP_DIR=$W/b2
$STORAGE_CFG
EOF
} | write_env mysql2.env

check "storage check" "$SQLSAFE" -q --env "$W/mysql2.env" check >/dev/null
check "per-db run succeeds" "$SQLSAFE" -q --env "$W/mysql2.env" run
F2=$(find "$W/sshremote" -name "itest_a$EXT" | head -1)
check "per-db file uploaded" test -n "$F2"
check "itest_b file exists" test -n "$(find "$W/sshremote" -name "itest_b$EXT")"
check "excluded db 'mysql' skipped" test -z "$(find "$W/sshremote" -name 'mysql.sql*')"
check "system schema skipped" test -z "$(find "$W/sshremote" -name 'information_schema*')"
if [ $HAVE_GPG = 1 ]; then
  check "file is really encrypted" bash -c "[ -s '$F2' ] && ! zstd -dc -q '$F2' >/dev/null 2>&1"
else
  check "zstd file is valid" bash -c "[ -s '$F2' ] && zstd -t -q '$F2'"
fi

my -e "DROP DATABASE itest_a"
check "restore succeeds" "$SQLSAFE" -q --env "$W/mysql2.env" restore "$F2" --yes
check "restored rows match" test "$(my -N -e 'SELECT COUNT(*) FROM itest_a.t')" = 3

# --------------------------------------------------------------------------- PostgreSQL + rclone
echo "== postgres: single (pg_dumpall) + rclone, per-db restore"
if [ $HAVE_PG = 0 ] || [ $HAVE_RCLONE = 0 ]; then
  skip "postgres + rclone block (psql or rclone missing)"
else
{ base_env; cat <<EOF
SQLSAFE_DB_ENGINE=postgresql
SQLSAFE_DB_HOST=$PG_HOST
SQLSAFE_DB_USER=postgres
SQLSAFE_DB_PASSWORD="$PG_PW"
SQLSAFE_BACKUP_DIR=$W/b3
SQLSAFE_STORAGE=rclone
SQLSAFE_RCLONE_REMOTE=:local:$W/rclone
EOF
} | write_env pg1.env
check "postgres check" "$SQLSAFE" -q --env "$W/pg1.env" check >/dev/null
check "postgres pg_dumpall run" "$SQLSAFE" -q --env "$W/pg1.env" run
F3=$(find "$W/rclone" -name all_databases.sql.gz | head -1)
check "uploaded via rclone" test -n "$F3"
check "pg_dumpall contains pgtest" grep -q 'CREATE DATABASE pgtest' <(gzip -dc "$F3")

{ base_env; cat <<EOF
SQLSAFE_DB_ENGINE=postgres
SQLSAFE_DB_HOST=$PG_HOST
SQLSAFE_DB_USER=postgres
SQLSAFE_DB_PASSWORD="$PG_PW"
SQLSAFE_DB_DATABASES=pgtest
SQLSAFE_DUMP_MODE=per-db
SQLSAFE_BACKUP_DIR=$W/b4
SQLSAFE_STORAGE=dir
SQLSAFE_DIR_PATH=$W/remote4
EOF
} | write_env pg2.env
check "postgres per-db run" "$SQLSAFE" -q --env "$W/pg2.env" run
F4=$(find "$W/remote4" -name pgtest.sql.gz | head -1)
pg -c "DROP DATABASE pgtest"
check "postgres restore" "$SQLSAFE" -q --env "$W/pg2.env" restore "$F4" --yes
check "postgres rows match" test "$(PGPASSWORD=$PG_PW psql -X -At -h "$PG_HOST" -U postgres -d pgtest -c 'SELECT count(*) FROM items')" = 2
fi

# --------------------------------------------------------------------------- failure path
echo "== failure: wrong password -> red notification, non-zero exit"
: >"$W/webhook.jsonl"
: >"$W/sqlsafe.log"
sed 's/^SQLSAFE_DB_PASSWORD=.*/SQLSAFE_DB_PASSWORD=wrong/' "$W/mysql1.env" | write_env bad.env
"$SQLSAFE" -q --env "$W/bad.env" run
check "exit code is non-zero" test $? -ne 0
check "failure logged with the reason" grep -q "backup FAILED: dump failed: dump of .all. failed" "$W/sqlsafe.log"
webhook_has "webhook got status failed" '"status":"failed"'
webhook_has "reason is in the subject" 'Backup FAILED'

# --------------------------------------------------------------------------- cron + install
echo "== cron + install"
mkdir -p /etc/cron.d
check "cron install" "$SQLSAFE" -q --env "$W/mysql1.env" cron install
check "cron file has schedule and TZ" grep -q 'CRON_TZ=UTC' /etc/cron.d/sqlsafe-itest
check "cron remove" "$SQLSAFE" -q --env "$W/mysql1.env" cron remove
check "install.sh" bash "$ROOT/install.sh" --prefix "$W/opt" --bin-dir "$W/bin" --config-dir "$W/etc" >/dev/null
check "installed binary works" test "$("$W/bin/sqlsafe" version)" = "sqlsafe $(cat "$ROOT/VERSION")"
check "installed config is private" test "$(stat -c %a "$W/etc/sqlsafe.env")" = 600

printf '\nintegration: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
