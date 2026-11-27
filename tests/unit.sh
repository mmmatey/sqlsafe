#!/usr/bin/env bash
# Unit tests - no database or network needed. Requires Linux (GNU coreutils) and bash >= 4.
# Usage: bash tests/unit.sh [name-filter]

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/helpers.sh
. "$ROOT/tests/helpers.sh"
# shellcheck source=lib/sqlsafe.sh
. "$ROOT/lib/sqlsafe.sh"

# ---------------------------------------------------------------- fakes
use_fake_engine() {
  sqlsafe_db_fake_dump() {
    local i
    printf -- '-- fake dump of %s\n' "$1"
    for i in $(seq 1 50); do printf 'INSERT INTO t VALUES (%d);\n' "$i"; done
  }
  sqlsafe_db_fake_list() { printf 'alpha\nbeta\nsys\n'; }
  sqlsafe_db_fake_default_excludes() { printf 'sys'; }
  SQLSAFE_DB_ENGINE=fake
}
use_capture_notifier() {
  sqlsafe_notify_capture_send() {
    printf '%s\n' "$2" >>"$T_TMP/notified"
    printf '%s' "$3" >"$T_TMP/body"
  }
  SQLSAFE_NOTIFY=capture
}
use_broken_storage() {
  sqlsafe_storage_broken_upload() {
    sqlsafe_error "broken: remote said no"
    return 1
  }
}
stub_curl() {
  curl() {
    local a url="" n=""
    for a in "$@"; do
      case $a in https://*) url=$a ;; esac
    done
    if [[ " $* " == *" @- "* ]]; then n=$(wc -c); fi
    printf '%s | bytes=%s\n' "$*" "$n" >>"$T_TMP/curl_calls"
    case $url in
      *oauth2/token)
        if [ -n "${STUB_OAUTH_FAIL:-}" ]; then printf '{"error": "invalid_grant"}'; else printf '{"access_token": "tok123", "token_type": "bearer"}'; fi
        ;;
      *upload_session/start) printf '{"session_id": "sess1"}\n200' ;;
      *files/upload) printf '{"name": "x"}\n%s' "${STUB_UPLOAD_CODE:-200}" ;;
      *) printf '{}\n200' ;;
    esac
  }
}

# ---------------------------------------------------------------- config
test_env_parsing() {
  fresh_config
  cat >"$T_TMP/t.env" <<'EOF'
# comment
  SQLSAFE_A=plain
SQLSAFE_B="double quoted # not a comment"
SQLSAFE_C='single $NOT_EXPANDED'
export SQLSAFE_D=exported
SQLSAFE_E=value   # inline comment
SQLSAFE_F=pa#ss
SQLSAFE_G=
1BAD=x
SQLSAFE_H="esc \"q\""
SQLSAFE_I=from_file
EOF
  SQLSAFE_I=from_env
  sqlsafe_load_env "$T_TMP/t.env"
  assert_eq "$SQLSAFE_A" plain "plain value"
  assert_eq "$SQLSAFE_B" "double quoted # not a comment" "double quotes"
  # shellcheck disable=SC2016
  assert_eq "$SQLSAFE_C" 'single $NOT_EXPANDED' "single quotes are literal"
  assert_eq "$SQLSAFE_D" exported "export prefix"
  assert_eq "$SQLSAFE_E" value "inline comment stripped"
  assert_eq "$SQLSAFE_F" 'pa#ss' "hash inside value kept"
  assert_eq "${SQLSAFE_G-unset}" "" "empty value"
  assert_eq "$SQLSAFE_H" 'esc "q"' "escaped quotes"
  assert_eq "$SQLSAFE_I" from_env "environment wins over file"
  assert_contains "$(cat "$T_TMP/sqlsafe.log")" "invalid key '1BAD'" "invalid key warned"
}

test_env_override() {
  fresh_config
  echo 'SQLSAFE_I=from_file' >"$T_TMP/t.env"
  SQLSAFE_I=from_env
  SQLSAFE_ENV_OVERRIDE=1 sqlsafe_load_env "$T_TMP/t.env"
  assert_eq "$SQLSAFE_I" from_file
}

test_defaults_and_normalisation() {
  fresh_config
  SQLSAFE_DB_ENGINE=MariaDB
  SQLSAFE_DB_DATABASES="a,b c"
  SQLSAFE_STORAGE="dir,dropbox"
  sqlsafe_apply_defaults
  assert_eq "$SQLSAFE_DB_ENGINE" mysql "mariadb alias"
  assert_eq "$SQLSAFE_DB_DATABASES" "a b c" "comma list"
  assert_eq "$SQLSAFE_STORAGE" "dir dropbox"
  assert_eq "$SQLSAFE_FOLDER_FORMAT" '{date}_{slot}'
  assert_eq "$SQLSAFE_SLOT_HOURS" 12
  assert_eq "$SQLSAFE_NOTIFY_ON" failure
}

test_find_env_precedence() {
  fresh_config
  echo 'SQLSAFE_X=1' >"$T_TMP/explicit.env"
  echo 'SQLSAFE_X=2' >"$T_TMP/.env"
  assert_eq "$(sqlsafe_find_env "$T_TMP/explicit.env")" "$T_TMP/explicit.env" "explicit file"
  assert_eq "$(sqlsafe_find_env)" "./.env" "./.env fallback"
  local rc=0
  sqlsafe_find_env "$T_TMP/missing.env" >/dev/null || rc=$?
  assert_fail $rc "missing explicit file is an error"
}

test_init_warns_on_open_permissions() {
  fresh_config
  echo 'SQLSAFE_NAME=x' >"$T_TMP/open.env"
  chmod 644 "$T_TMP/open.env"
  sqlsafe_init "$T_TMP/open.env"
  assert_contains "$(cat "$T_TMP/sqlsafe.log")" "chmod 600"
}

test_validate_rejects_bad_config() {
  fresh_config
  use_fake_engine
  SQLSAFE_STORAGE="dir nope"
  SQLSAFE_BACKUP_DIR=/
  SQLSAFE_DUMP_MODE=sometimes
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_validate || rc=$?
  assert_fail $rc
  local log
  log=$(cat "$T_TMP/sqlsafe.log")
  assert_contains "$log" "unknown storage driver: 'nope'"
  assert_contains "$log" "SQLSAFE_BACKUP_DIR must not be '/'"
  assert_contains "$log" "SQLSAFE_DUMP_MODE must be"
}

test_validate_accepts_good_config() {
  fresh_config
  use_fake_engine
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_validate || rc=$?
  assert_ok $rc "$(cat "$T_TMP/sqlsafe.log" 2>/dev/null)"
}

test_validate_gpg_without_agent() {
  fresh_config
  use_fake_engine
  SQLSAFE_ENCRYPT=gpg
  SQLSAFE_GPG_PASSPHRASE_FILE=/etc/hostname
  sqlsafe_apply_defaults
  gpg() { echo "gpg (GnuPG) 2.4.4"; }
  command -v gpg-agent >/dev/null 2>&1 && return 0  # host has an agent: nothing to test
  local rc=0
  sqlsafe_validate || rc=$?
  assert_fail $rc
  assert_contains "$(cat "$T_TMP/sqlsafe.log")" "needs gpg-agent"
}

test_print_config_masks_secrets() {
  fresh_config
  SQLSAFE_DB_PASSWORD=supersecretvalue
  SQLSAFE_DROPBOX_APP_SECRET=abc
  sqlsafe_apply_defaults
  local out
  out=$(sqlsafe_print_config)
  assert_not_contains "$out" supersecret
  assert_contains "$out" "SQLSAFE_DB_PASSWORD=****alue"
  assert_contains "$out" "SQLSAFE_DROPBOX_APP_SECRET=****"
  assert_contains "$out" "SQLSAFE_NAME=testhost"
}

test_env_set_updates_and_appends() {
  fresh_config
  printf 'A=1\nSQLSAFE_X=old\n' >"$T_TMP/e.env"
  chmod 600 "$T_TMP/e.env"
  sqlsafe_env_set "$T_TMP/e.env" SQLSAFE_X 'new"val'
  sqlsafe_env_set "$T_TMP/e.env" SQLSAFE_Y added
  assert_eq "$(cat "$T_TMP/e.env")" $'A=1\nSQLSAFE_X="new\\"val"\nSQLSAFE_Y="added"'
  assert_eq "$(stat -c %a "$T_TMP/e.env")" 600 "permissions kept"
  unset SQLSAFE_X
  sqlsafe_load_env "$T_TMP/e.env"
  assert_eq "$SQLSAFE_X" 'new"val' "round trip"
}

# ---------------------------------------------------------------- naming
test_slots() {
  fresh_config
  sqlsafe_apply_defaults
  assert_eq "$(sqlsafe_slot 03)" 1
  assert_eq "$(sqlsafe_slot 11)" 1
  assert_eq "$(sqlsafe_slot 12)" 2
  assert_eq "$(sqlsafe_slot 23)" 2
  SQLSAFE_SLOT_HOURS="6 18"
  assert_eq "$(sqlsafe_slot 05)" 1
  assert_eq "$(sqlsafe_slot 06)" 2
  assert_eq "$(sqlsafe_slot 18)" 3
  SQLSAFE_SLOT_HOURS=""
  assert_eq "$(sqlsafe_slot 23)" 1 "no slots configured"
}

test_folder_name_and_label() {
  fresh_config
  sqlsafe_apply_defaults
  export TZ=UTC
  SQLSAFE_NOW=$(date -d '2026-11-27 04:00:00' +%s)
  assert_eq "$(sqlsafe_folder_name)" "27.11.2026_1"
  assert_eq "$(sqlsafe_run_label)" "27.11.2026 morning"
  SQLSAFE_NOW=$(date -d '2026-11-27 23:00:00' +%s)
  assert_eq "$(sqlsafe_folder_name)" "27.11.2026_2"
  assert_eq "$(sqlsafe_run_label)" "27.11.2026 evening"
  SQLSAFE_FOLDER_FORMAT='{host}/{datetime}'
  assert_eq "$(sqlsafe_folder_name)" "testhost/20261127-230000"
  SQLSAFE_SLOT_HOURS="8 16" SQLSAFE_SLOT_NAMES="night day"
  assert_eq "$(sqlsafe_slot_name 3)" "slot 3" "unnamed slot"
}

# ---------------------------------------------------------------- helpers
test_json_escape() {
  assert_eq "$(sqlsafe_json_escape $'a"b\\c\nd\te')" 'a\"b\\c\nd\te'
}

test_shell_quote() {
  assert_eq "$(sqlsafe_shell_quote "it's /a b")" "'it'\\''s /a b'"
}

test_artifact_ext() {
  fresh_config
  sqlsafe_apply_defaults
  assert_eq "$(sqlsafe_artifact_ext)" .sql.gz
  SQLSAFE_COMPRESS=zstd SQLSAFE_ENCRYPT=gpg
  assert_eq "$(sqlsafe_artifact_ext)" .sql.zst.gpg
  SQLSAFE_COMPRESS=none SQLSAFE_ENCRYPT=none
  assert_eq "$(sqlsafe_artifact_ext)" .sql
}

test_targets_per_db_with_excludes() {
  fresh_config
  use_fake_engine
  SQLSAFE_DUMP_MODE=per-db
  SQLSAFE_DB_EXCLUDE=beta
  sqlsafe_apply_defaults
  assert_eq "$(sqlsafe_targets)" $'alpha\talpha' "default + configured excludes"
  SQLSAFE_DB_DATABASES="one two/x"
  SQLSAFE_DB_EXCLUDE=""
  assert_eq "$(sqlsafe_targets)" $'one\tone\ntwo/x\ttwo_x' "explicit list, sanitized file name"
  SQLSAFE_DUMP_MODE=single
  assert_eq "$(sqlsafe_targets)" $'__ALL__\tdatabases'
}

# ---------------------------------------------------------------- run
test_run_success_dir_storage() {
  fresh_config
  use_fake_engine
  use_capture_notifier
  SQLSAFE_NOTIFY_ON=always
  SQLSAFE_TZ=UTC
  SQLSAFE_NOW=$(TZ=UTC date -d '2026-11-27 04:00:00' +%s)
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_run || rc=$?
  assert_ok $rc "$(cat "$T_TMP/sqlsafe.log" 2>/dev/null)"
  assert_eq "$SQLSAFE_RESULT_STATUS" ok
  assert_eq "$SQLSAFE_RESULT_FOLDER" 27.11.2026_1
  assert_file "$T_TMP/backups/27.11.2026_1/all_databases.sql.gz"
  assert_file "$T_TMP/remote/27.11.2026_1/all_databases.sql.gz"
  assert_contains "$(gzip -dc "$T_TMP/remote/27.11.2026_1/all_databases.sql.gz")" "fake dump of __ALL__"
  assert_contains "$(cat "$T_TMP/notified")" "🟢 Backup OK – testhost – 27.11.2026 morning"
  assert_contains "$(cat "$T_TMP/body")" "all_databases.sql.gz"
  assert_contains "$(cat "$T_TMP/body")" "upload ok"
  assert_no_file "$T_TMP/backups/27.11.2026_1/all_databases.sql.gz.part"
}

test_run_per_db() {
  fresh_config
  use_fake_engine
  SQLSAFE_DUMP_MODE=per-db
  SQLSAFE_COMPRESS=none
  sqlsafe_apply_defaults
  sqlsafe_run
  assert_eq "${#SQLSAFE_RESULT_FILES[@]}" 2 "alpha + beta, sys excluded"
  assert_file "$T_TMP/remote/$SQLSAFE_RESULT_FOLDER/alpha.sql"
  assert_file "$T_TMP/remote/$SQLSAFE_RESULT_FOLDER/beta.sql"
  assert_no_file "$T_TMP/remote/$SQLSAFE_RESULT_FOLDER/sys.sql"
}

test_run_storage_failure_reports_red() {
  fresh_config
  use_fake_engine
  use_capture_notifier
  use_broken_storage
  SQLSAFE_STORAGE="broken dir"
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_run || rc=$?
  assert_fail $rc
  assert_eq "$SQLSAFE_RESULT_STATUS" failed
  assert_file "$T_TMP/remote/$SQLSAFE_RESULT_FOLDER/all_databases.sql.gz" "other storages still used"
  assert_contains "$(cat "$T_TMP/notified")" "🔴 Backup FAILED – testhost"
  assert_contains "$(cat "$T_TMP/notified")" "[broken] upload failed: broken: remote said no"
}

test_run_dump_failure() {
  fresh_config
  use_fake_engine
  use_capture_notifier
  sqlsafe_db_fake_dump() {
    echo "Access denied for user" >&2
    return 2
  }
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_run || rc=$?
  assert_fail $rc
  assert_contains "$(cat "$T_TMP/notified")" "dump of 'all' failed (exit 2): Access denied"
  assert_no_file "$T_TMP/remote/$SQLSAFE_RESULT_FOLDER/all_databases.sql.gz"
}

test_run_too_small_dump_fails() {
  fresh_config
  use_fake_engine
  sqlsafe_db_fake_dump() { printf 'x'; }
  SQLSAFE_COMPRESS=none
  SQLSAFE_MIN_SIZE_BYTES=100
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_run || rc=$?
  assert_fail $rc
  assert_contains "${SQLSAFE_RESULT_ERRORS[0]}" "suspiciously small"
}

test_notify_on_failure_only() {
  fresh_config
  use_fake_engine
  use_capture_notifier
  SQLSAFE_NOTIFY_ON=failure
  sqlsafe_apply_defaults
  sqlsafe_run
  assert_no_file "$T_TMP/notified" "no mail on success"
}

test_subject_truncates_reason() {
  fresh_config
  sqlsafe_apply_defaults
  SQLSAFE_RESULT_LABEL="27.11.2026 evening"
  SQLSAFE_RESULT_ERRORS=("$(printf 'e%.0s' {1..200})")
  local s
  s=$(sqlsafe_build_subject failed)
  assert_contains "$s" "🔴 Backup FAILED – testhost – 27.11.2026 evening: eee"
  assert_contains "$s" "..."
  [ ${#s} -lt 140 ] || _t_fail "subject too long: ${#s}"
}

test_local_retention() {
  fresh_config
  use_fake_engine
  SQLSAFE_KEEP_DAYS=7
  sqlsafe_apply_defaults
  mkdir -p "$T_TMP/backups/01.01.2020_1" "$T_TMP/backups/keep"
  touch -d '10 days ago' "$T_TMP/backups/01.01.2020_1/all_databases.sql.gz"
  touch "$T_TMP/backups/keep/new.sql.gz"
  echo notes >"$T_TMP/backups/keep/notes.txt"
  sqlsafe_prune_local
  assert_no_file "$T_TMP/backups/01.01.2020_1" "old folder removed"
  assert_file "$T_TMP/backups/keep/new.sql.gz"
  assert_file "$T_TMP/backups/keep/notes.txt" "non-backup files untouched"
}

test_dir_storage_retention() {
  fresh_config
  use_fake_engine
  SQLSAFE_DIR_RETENTION_DAYS=3
  sqlsafe_apply_defaults
  mkdir -p "$T_TMP/remote/old"
  touch -d '5 days ago' "$T_TMP/remote/old/all_databases.sql.gz"
  sqlsafe_run
  assert_no_file "$T_TMP/remote/old"
  assert_file "$T_TMP/remote/$SQLSAFE_RESULT_FOLDER/all_databases.sql.gz"
}

test_hooks() {
  fresh_config
  use_fake_engine
  SQLSAFE_HOOK_POST_RUN="echo \"\$SQLSAFE_RESULT_STATUS \$SQLSAFE_RESULT_FOLDER\" > $T_TMP/hook_out"
  sqlsafe_hook_post_dump() { echo "$1" >"$T_TMP/dumped"; }
  sqlsafe_apply_defaults
  sqlsafe_run
  assert_eq "$(cat "$T_TMP/hook_out")" "ok $SQLSAFE_RESULT_FOLDER" "command hook"
  assert_contains "$(cat "$T_TMP/dumped")" "all_databases.sql.gz" "function hook"
}

test_pre_run_hook_failure_aborts() {
  fresh_config
  use_fake_engine
  SQLSAFE_HOOK_PRE_RUN="exit 3"
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_run || rc=$?
  assert_fail $rc
  assert_eq "${#SQLSAFE_RESULT_FILES[@]}" 0
}

test_lock_prevents_parallel_runs() {
  fresh_config
  use_fake_engine
  sqlsafe_apply_defaults
  flock "$SQLSAFE_LOCK_FILE" sleep 3 &
  local pid=$! rc=0
  sleep 0.5
  sqlsafe_run || rc=$?
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  assert_fail $rc
  assert_contains "${SQLSAFE_RESULT_ERRORS[0]}" "another backup is running"
}

test_run_restores_shell_state() {
  fresh_config
  use_fake_engine
  sqlsafe_apply_defaults
  SQLSAFE_TZ=Asia/Tokyo
  unset TZ
  set +o pipefail
  sqlsafe_run
  assert_eq "${TZ-unset}" unset "TZ restored"
  assert_eq "$(set +o | grep -c 'set +o pipefail')" 1 "pipefail restored"
}

# ---------------------------------------------------------------- drivers
test_mysql_credentials_file() {
  fresh_config
  SQLSAFE_DB_USER=root
  SQLSAFE_DB_PASSWORD='p"a\ss'
  SQLSAFE_DB_HOST=db.local
  sqlsafe_apply_defaults
  sqlsafe_db_mysql_prepare
  assert_eq "$(cat "$SQLSAFE__MYSQL_CNF")" $'[client]\nuser="root"\npassword="p\\"a\\\\ss"\nhost=db.local'
  assert_eq "$(stat -c %a "$SQLSAFE__MYSQL_CNF")" 600
  local f=$SQLSAFE__MYSQL_CNF
  sqlsafe_cleanup
  assert_no_file "$f" "temp file removed"
}

test_mysql_dump_arguments() {
  fresh_config
  sqlsafe_apply_defaults
  mysqldump() { printf '%s\n' "$*"; }
  SQLSAFE__MYSQL_CNF=/tmp/x.cnf
  assert_eq "$(sqlsafe_db_mysql_dump __ALL__)" "--defaults-extra-file=/tmp/x.cnf --single-transaction --routines --triggers --events --all-databases"
  SQLSAFE_DB_DATABASES="a b"
  SQLSAFE_DB_DUMP_OPTS="--single-transaction"
  assert_eq "$(sqlsafe_db_mysql_dump __ALL__)" "--defaults-extra-file=/tmp/x.cnf --single-transaction --databases a b"
  assert_eq "$(sqlsafe_db_mysql_dump shop)" "--defaults-extra-file=/tmp/x.cnf --single-transaction --databases shop"
}

test_postgres_pgpass() {
  fresh_config
  SQLSAFE_DB_ENGINE=postgres
  SQLSAFE_DB_USER=app
  SQLSAFE_DB_PASSWORD='pa:ss\x'
  SQLSAFE_DB_HOST=pg.local
  sqlsafe_apply_defaults
  sqlsafe_db_postgres_prepare
  assert_contains "${SQLSAFE__PG_ENV[*]}" "PGHOST=pg.local"
  assert_contains "${SQLSAFE__PG_ENV[*]}" "PGUSER=app"
  local f
  f=$(printf '%s\n' "${SQLSAFE__PG_ENV[@]}" | sed -n 's/^PGPASSFILE=//p')
  assert_eq "$(cat "$f")" '*:*:*:app:pa\:ss\\x'
}

test_dropbox_simple_upload() {
  fresh_config
  stub_curl
  SQLSAFE_STORAGE=dropbox
  SQLSAFE_DROPBOX_ACCESS_TOKEN=tok
  sqlsafe_apply_defaults
  head -c 2048 /dev/urandom >"$T_TMP/f.sql.gz"
  local rc=0
  sqlsafe_storage_dropbox_upload "$T_TMP/f.sql.gz" "27.11.2026_1/f.sql.gz" || rc=$?
  assert_ok $rc
  local calls
  calls=$(cat "$T_TMP/curl_calls")
  assert_contains "$calls" "https://content.dropboxapi.com/2/files/upload "
  assert_contains "$calls" '"path":"/backups/27.11.2026_1/f.sql.gz","mode":"overwrite"'
  assert_not_contains "$calls" "tok" "token never on the command line"
}

test_dropbox_upload_http_error() {
  fresh_config
  stub_curl
  SQLSAFE_DROPBOX_ACCESS_TOKEN=tok
  STUB_UPLOAD_CODE=401
  sqlsafe_apply_defaults
  echo data >"$T_TMP/f.sql.gz"
  local rc=0
  sqlsafe_storage_dropbox_upload "$T_TMP/f.sql.gz" "x/f.sql.gz" || rc=$?
  assert_fail $rc
  assert_contains "$SQLSAFE__LAST_ERROR" "HTTP 401"
}

test_dropbox_session_upload() {
  fresh_config
  stub_curl
  SQLSAFE_DROPBOX_ACCESS_TOKEN=tok
  SQLSAFE_DROPBOX_CHUNK_MB=1
  SQLSAFE_DROPBOX_SIMPLE_LIMIT_MB=1
  sqlsafe_apply_defaults
  head -c $((2 * 1048576 + 500000)) /dev/urandom >"$T_TMP/big.sql.gz"
  local rc=0
  sqlsafe_storage_dropbox_upload "$T_TMP/big.sql.gz" "d/big.sql.gz" || rc=$?
  assert_ok $rc "$(cat "$T_TMP/sqlsafe.log" 2>/dev/null)"
  local calls
  calls=$(cat "$T_TMP/curl_calls")
  assert_eq "$(grep -c upload_session "$T_TMP/curl_calls")" 3 "start + append + finish"
  assert_contains "$(grep upload_session/start "$T_TMP/curl_calls")" "bytes=1048576"
  assert_contains "$(grep append_v2 "$T_TMP/curl_calls")" '"offset":1048576'
  assert_contains "$(grep append_v2 "$T_TMP/curl_calls")" "bytes=1048576"
  assert_contains "$(grep finish "$T_TMP/curl_calls")" '"offset":2097152'
  assert_contains "$(grep finish "$T_TMP/curl_calls")" "bytes=500000"
  assert_contains "$(grep finish "$T_TMP/curl_calls")" '"commit":{"path":"/backups/d/big.sql.gz"'
}

test_dropbox_refresh_token() {
  fresh_config
  stub_curl
  SQLSAFE_DROPBOX_APP_KEY=k SQLSAFE_DROPBOX_APP_SECRET=s SQLSAFE_DROPBOX_REFRESH_TOKEN=r
  sqlsafe_apply_defaults
  sqlsafe__dropbox_token
  assert_eq "$SQLSAFE__DBX_TOKEN" tok123
  SQLSAFE__DBX_TOKEN=""
  STUB_OAUTH_FAIL=1
  local rc=0
  sqlsafe__dropbox_token || rc=$?
  assert_fail $rc
  assert_contains "$SQLSAFE__LAST_ERROR" "invalid_grant"
}

test_dropbox_validate() {
  fresh_config
  SQLSAFE_STORAGE=dropbox
  SQLSAFE_DROPBOX_REFRESH_TOKEN=r
  SQLSAFE_DROPBOX_ROOT=/
  sqlsafe_apply_defaults
  local rc=0
  sqlsafe_storage_dropbox_validate || rc=$?
  assert_fail $rc
  assert_contains "$(cat "$T_TMP/sqlsafe.log")" "needs SQLSAFE_DROPBOX_APP_KEY"
  assert_contains "$(cat "$T_TMP/sqlsafe.log")" "SQLSAFE_DROPBOX_ROOT must start with /"
}

test_webhook_payloads() {
  fresh_config
  sqlsafe_apply_defaults
  SQLSAFE_RESULT_FOLDER=f SQLSAFE_RESULT_SIZE=42
  SQLSAFE_WEBHOOK_FORMAT=json
  assert_contains "$(sqlsafe_webhook_payload ok 'S "1"' $'b\nody')" '"status":"ok","name":"testhost","folder":"f","label":"","size_bytes":42,"subject":"S \"1\"","body":"b\nody"'
  SQLSAFE_WEBHOOK_FORMAT=slack
  # shellcheck disable=SC2016  # literal backticks (Slack code block)
  assert_contains "$(sqlsafe_webhook_payload ok S B)" '{"text":"*S*\n```\nB\n```"}'
  SQLSAFE_WEBHOOK_FORMAT=discord
  assert_contains "$(sqlsafe_webhook_payload ok S B)" '{"content":"**S**'
}

test_email_message() {
  fresh_config
  SQLSAFE_SMTP_URL=smtps://smtp.example.com:465
  SQLSAFE_SMTP_USER=u@example.com
  SQLSAFE_SMTP_PASSWORD=secret
  SQLSAFE_MAIL_TO="a@example.com, b@example.com"
  sqlsafe_apply_defaults
  curl() {
    printf '%s\n' "$*" >"$T_TMP/args"
    cat >"$T_TMP/msg"
  }
  sqlsafe_notify_email_send ok "🟢 Backup OK" "body text"
  local msg args
  msg=$(cat "$T_TMP/msg")
  args=$(cat "$T_TMP/args")
  assert_contains "$msg" "Subject: =?UTF-8?B?$(printf '%s' '🟢 Backup OK' | base64 | tr -d '\n')?="
  assert_contains "$msg" "To: a@example.com, b@example.com"
  assert_contains "$msg" "From: =?UTF-8?B?$(printf sqlsafe | base64)?= <u@example.com>"
  assert_contains "$msg" "body text"
  assert_contains "$args" "--mail-rcpt a@example.com --mail-rcpt b@example.com"
  assert_contains "$args" "--ssl-reqd"
  assert_not_contains "$args" "secret" "password never on the command line"
}

test_cron_render() {
  fresh_config
  SQLSAFE_TZ=Europe/Ljubljana
  sqlsafe_apply_defaults
  local out
  out=$(sqlsafe_cron_render /opt/sqlsafe/bin/sqlsafe /etc/sqlsafe/sqlsafe.env)
  assert_contains "$out" "CRON_TZ=Europe/Ljubljana"
  assert_contains "$out" "0 4,23 * * * root SQLSAFE_QUIET=1 /opt/sqlsafe/bin/sqlsafe --env /etc/sqlsafe/sqlsafe.env run"
  assert_eq "$(sqlsafe_cron_file)" /etc/cron.d/sqlsafe-testhost
}

# ---------------------------------------------------------------- CLI
test_cli_version_and_help() {
  assert_eq "$("$ROOT/bin/sqlsafe" version)" "sqlsafe $(cat "$ROOT/VERSION")"
  assert_contains "$("$ROOT/bin/sqlsafe" help)" "dropbox-auth"
  local rc=0
  "$ROOT/bin/sqlsafe" frobnicate >/dev/null 2>&1 || rc=$?
  assert_fail $rc "unknown command"
}

test_cli_config_from_env_file() {
  cat >"$T_TMP/c.env" <<EOF
SQLSAFE_NAME=cli-test
SQLSAFE_DB_PASSWORD=verysecretpw
SQLSAFE_LOG_FILE=$T_TMP/cli.log
EOF
  chmod 600 "$T_TMP/c.env"
  local out
  out=$(env -i PATH="$PATH" bash "$ROOT/bin/sqlsafe" -q --env "$T_TMP/c.env" config)
  assert_contains "$out" "SQLSAFE_NAME=cli-test"
  assert_contains "$out" "SQLSAFE_ENV_FILE=$T_TMP/c.env"
  assert_not_contains "$out" verysecretpw
}

test_cli_run_with_plugin() {
  mkdir -p "$T_TMP/plugins"
  cat >"$T_TMP/plugins/fake.sh" <<'EOF'
sqlsafe_db_fake_dump() { printf -- '-- plugin dump %s\n' "$1"; seq 1 100; }
EOF
  cat >"$T_TMP/c.env" <<EOF
SQLSAFE_NAME=cli
SQLSAFE_PLUGIN_DIR=$T_TMP/plugins
SQLSAFE_DB_ENGINE=fake
SQLSAFE_BACKUP_DIR=$T_TMP/b
SQLSAFE_LOG_FILE=$T_TMP/cli.log
SQLSAFE_LOCK_FILE=$T_TMP/lock
SQLSAFE_STORAGE=dir
SQLSAFE_DIR_PATH=$T_TMP/r
EOF
  chmod 600 "$T_TMP/c.env"
  local rc=0
  env -i PATH="$PATH" bash "$ROOT/bin/sqlsafe" -q --env "$T_TMP/c.env" run || rc=$?
  assert_ok $rc "$(cat "$T_TMP/cli.log")"
  assert_contains "$(find "$T_TMP/r" -name 'all_databases.sql.gz')" all_databases.sql.gz
  assert_contains "$(env -i PATH="$PATH" bash "$ROOT/bin/sqlsafe" -q --env "$T_TMP/c.env" list)" all_databases.sql.gz
}

echo "sqlsafe unit tests (bash $BASH_VERSION)"
run_tests "${1:-}"
