# shellcheck shell=bash
# Configuration: .env loading (without executing it), defaults, validation.

# sqlsafe_load_env FILE
# Reads KEY=VALUE lines. Supports comments, `export KEY=...`, "double" and 'single'
# quotes and inline " # comments" on unquoted values. Nothing is executed or expanded.
# Variables that already exist in the environment win, unless SQLSAFE_ENV_OVERRIDE=1.
sqlsafe_load_env() {
  local file=$1 line key val n=0
  local re_key='^[A-Za-z_][A-Za-z0-9_]*$'
  local re_dq='^"(.*)"[[:space:]]*(#.*)?$'
  local re_sq="^'(.*)'[[:space:]]*(#.*)?\$"

  if [ ! -r "$file" ]; then
    sqlsafe_error "config file not readable: $file"
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    case $line in '' | '#'*) continue ;; esac
    line=${line#export }
    if [[ $line != *=* ]]; then
      sqlsafe_warn "$file:$n: ignoring line without '='"
      continue
    fi
    key=${line%%=*}
    val=${line#*=}
    key=${key%"${key##*[![:space:]]}"}
    if ! [[ $key =~ $re_key ]]; then
      sqlsafe_warn "$file:$n: ignoring invalid key '$key'"
      continue
    fi
    val=${val#"${val%%[![:space:]]*}"}
    if [[ $val =~ $re_dq ]]; then
      val=${BASH_REMATCH[1]}
      val=${val//\\\"/\"}
      val=${val//\\\\/\\}
    elif [[ $val =~ $re_sq ]]; then
      val=${BASH_REMATCH[1]}
    else
      val=${val%%[[:space:]]#*}
      val=${val%"${val##*[![:space:]]}"}
    fi
    if [ -n "${!key+x}" ] && [ "${SQLSAFE_ENV_OVERRIDE:-0}" != 1 ]; then
      continue
    fi
    printf -v "$key" '%s' "$val"
  done <"$file"
  SQLSAFE_ENV_FILE=$file
}

# Set VAR to DEFAULT when it is unset or empty.
sqlsafe__default() { [ -n "${!1:-}" ] || printf -v "$1" '%s' "$2"; }

sqlsafe_apply_defaults() {
  local h
  h=$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo localhost)
  sqlsafe__default SQLSAFE_NAME "$h"
  sqlsafe__default SQLSAFE_TZ ""
  sqlsafe__default SQLSAFE_BACKUP_DIR /var/backups/sqlsafe
  sqlsafe__default SQLSAFE_KEEP_DAYS 7
  sqlsafe__default SQLSAFE_LOG_FILE /var/log/sqlsafe.log
  sqlsafe__default SQLSAFE_LOCK_FILE "${XDG_RUNTIME_DIR:-/tmp}/sqlsafe-${SQLSAFE_NAME//[^A-Za-z0-9_-]/_}.lock"
  sqlsafe__default SQLSAFE_MIN_SIZE_BYTES 100

  sqlsafe__default SQLSAFE_FOLDER_FORMAT '{date}_{slot}'
  sqlsafe__default SQLSAFE_DATE_FORMAT '%d.%m.%Y'
  [ -n "${SQLSAFE_SLOT_HOURS+x}" ] || SQLSAFE_SLOT_HOURS=12
  sqlsafe__default SQLSAFE_SLOT_NAMES 'morning evening'

  sqlsafe__default SQLSAFE_DB_ENGINE mysql
  sqlsafe__default SQLSAFE_DB_DATABASES all
  sqlsafe__default SQLSAFE_DUMP_MODE single

  sqlsafe__default SQLSAFE_COMPRESS gzip
  sqlsafe__default SQLSAFE_COMPRESS_LEVEL 6
  sqlsafe__default SQLSAFE_ENCRYPT none

  sqlsafe__default SQLSAFE_STORAGE dir
  sqlsafe__default SQLSAFE_DROPBOX_ROOT /backups
  sqlsafe__default SQLSAFE_DROPBOX_CHUNK_MB 100
  sqlsafe__default SQLSAFE_DROPBOX_SIMPLE_LIMIT_MB 150
  sqlsafe__default SQLSAFE_DROPBOX_TIMEOUT 900
  sqlsafe__default SQLSAFE_SSH_PORT 22
  [ -n "${SQLSAFE_SSH_OPTS+x}" ] || SQLSAFE_SSH_OPTS='-o StrictHostKeyChecking=accept-new'

  sqlsafe__default SQLSAFE_NOTIFY_ON failure
  sqlsafe__default SQLSAFE_SMTP_TLS required
  sqlsafe__default SQLSAFE_MAIL_FROM "${SQLSAFE_SMTP_USER:-}"
  sqlsafe__default SQLSAFE_MAIL_FROM_NAME sqlsafe
  sqlsafe__default SQLSAFE_WEBHOOK_FORMAT json

  sqlsafe__default SQLSAFE_SCHEDULE '0 4,23 * * *'
  sqlsafe__default SQLSAFE_CRON_USER root

  # normalisation: lists may use commas or spaces, engine aliases
  SQLSAFE_DB_DATABASES=${SQLSAFE_DB_DATABASES//,/ }
  SQLSAFE_DB_EXCLUDE=${SQLSAFE_DB_EXCLUDE:-}
  SQLSAFE_DB_EXCLUDE=${SQLSAFE_DB_EXCLUDE//,/ }
  SQLSAFE_STORAGE=${SQLSAFE_STORAGE//,/ }
  SQLSAFE_NOTIFY=${SQLSAFE_NOTIFY:-}
  SQLSAFE_NOTIFY=${SQLSAFE_NOTIFY//,/ }
  case ${SQLSAFE_DB_ENGINE,,} in
    mariadb | mysql) SQLSAFE_DB_ENGINE=mysql ;;
    postgresql | postgres | pg | pgsql) SQLSAFE_DB_ENGINE=postgres ;;
    *) SQLSAFE_DB_ENGINE=${SQLSAFE_DB_ENGINE,,} ;;
  esac
}

# Source every *.sh in SQLSAFE_PLUGIN_DIR (custom storage / notify / db drivers, hooks).
sqlsafe_load_plugins() {
  local f
  [ -n "${SQLSAFE_PLUGIN_DIR:-}" ] || return 0
  if [ ! -d "$SQLSAFE_PLUGIN_DIR" ]; then
    sqlsafe_warn "SQLSAFE_PLUGIN_DIR does not exist: $SQLSAFE_PLUGIN_DIR"
    return 0
  fi
  for f in "$SQLSAFE_PLUGIN_DIR"/*.sh; do
    [ -r "$f" ] || continue
    # shellcheck source=/dev/null
    . "$f"
  done
}

# Locate the config file: explicit arg > $SQLSAFE_ENV > ./.env > /etc/sqlsafe/sqlsafe.env
sqlsafe_find_env() {
  local c
  for c in "${1:-}" "${SQLSAFE_ENV:-}" ./.env /etc/sqlsafe/sqlsafe.env; do
    [ -n "$c" ] || continue
    if [ -f "$c" ]; then
      printf '%s' "$c"
      return 0
    fi
    if [ "$c" = "${1:-}" ] || [ "$c" = "${SQLSAFE_ENV:-}" ]; then
      sqlsafe_error "config file not found: $c"
      return 1
    fi
  done
  return 1
}

# sqlsafe_init [ENV_FILE] - load config, apply defaults, load plugins.
sqlsafe_init() {
  local file mode
  if file=$(sqlsafe_find_env "${1:-}"); then
    case $file in /*) ;; *) file="$(cd "$(dirname "$file")" && pwd)/$(basename "$file")" ;; esac
    sqlsafe_load_env "$file" || return 1
    mode=$(stat -c %a "$file" 2>/dev/null || echo "")
    if [ -n "$mode" ] && [ "${mode: -2}" != "00" ]; then
      sqlsafe_warn "$file is readable by other users (mode $mode); run: chmod 600 $file"
    fi
  elif [ -n "${1:-}" ] || [ -n "${SQLSAFE_ENV:-}" ]; then
    return 1
  fi
  sqlsafe_apply_defaults
  sqlsafe_load_plugins
}

# Validate configuration. Logs every problem, returns 1 if any.
sqlsafe_validate() {
  local rc=0 s n
  local engine=$SQLSAFE_DB_ENGINE

  if ! sqlsafe__has_fn "sqlsafe_db_${engine}_dump"; then
    sqlsafe_error "unsupported SQLSAFE_DB_ENGINE: '$engine' (built-in: mysql, postgres)"
    rc=1
  elif sqlsafe__has_fn "sqlsafe_db_${engine}_validate"; then
    "sqlsafe_db_${engine}_validate" || rc=1
  fi

  case $SQLSAFE_DUMP_MODE in
    single | per-db) ;;
    *) sqlsafe_error "SQLSAFE_DUMP_MODE must be 'single' or 'per-db' (got '$SQLSAFE_DUMP_MODE')"; rc=1 ;;
  esac

  case $SQLSAFE_COMPRESS in
    gzip) sqlsafe_require_cmd gzip || rc=1 ;;
    zstd) sqlsafe_require_cmd zstd || rc=1 ;;
    none) ;;
    *) sqlsafe_error "SQLSAFE_COMPRESS must be gzip, zstd or none"; rc=1 ;;
  esac

  case $SQLSAFE_ENCRYPT in
    none) ;;
    gpg)
      if sqlsafe_require_cmd gpg; then
        sqlsafe__gpg_usable || rc=1
      else
        rc=1
      fi
      if [ -z "${SQLSAFE_GPG_RECIPIENT:-}" ] && [ ! -r "${SQLSAFE_GPG_PASSPHRASE_FILE:-}" ]; then
        sqlsafe_error "SQLSAFE_ENCRYPT=gpg needs SQLSAFE_GPG_RECIPIENT or a readable SQLSAFE_GPG_PASSPHRASE_FILE"
        rc=1
      fi
      ;;
    *) sqlsafe_error "SQLSAFE_ENCRYPT must be none or gpg"; rc=1 ;;
  esac

  case $SQLSAFE_BACKUP_DIR in
    / | '') sqlsafe_error "SQLSAFE_BACKUP_DIR must not be '/' or empty"; rc=1 ;;
    /*) ;;
    *) sqlsafe_error "SQLSAFE_BACKUP_DIR must be an absolute path"; rc=1 ;;
  esac

  sqlsafe__is_uint "$SQLSAFE_KEEP_DAYS" || { sqlsafe_error "SQLSAFE_KEEP_DAYS must be a number"; rc=1; }
  sqlsafe__is_uint "$SQLSAFE_MIN_SIZE_BYTES" || { sqlsafe_error "SQLSAFE_MIN_SIZE_BYTES must be a number"; rc=1; }
  for n in $SQLSAFE_SLOT_HOURS; do
    sqlsafe__is_uint "$n" || { sqlsafe_error "SQLSAFE_SLOT_HOURS must contain hours (0-23)"; rc=1; }
  done

  if [ -z "$SQLSAFE_STORAGE" ]; then
    sqlsafe_error "SQLSAFE_STORAGE is empty (use e.g. dir, dropbox, ssh, rclone)"
    rc=1
  fi
  for s in $SQLSAFE_STORAGE; do
    if ! [[ $s =~ ^[a-z0-9_]+$ ]] || ! sqlsafe__has_fn "sqlsafe_storage_${s}_upload"; then
      sqlsafe_error "unknown storage driver: '$s'"
      rc=1
      continue
    fi
    if sqlsafe__has_fn "sqlsafe_storage_${s}_validate"; then
      "sqlsafe_storage_${s}_validate" || rc=1
    fi
    n=$(sqlsafe__driver_var "$s" RETENTION_DAYS)
    if [ -n "$n" ] && ! sqlsafe__is_uint "$n"; then
      sqlsafe_error "SQLSAFE_${s^^}_RETENTION_DAYS must be a number"
      rc=1
    fi
  done

  for n in $SQLSAFE_NOTIFY; do
    if ! [[ $n =~ ^[a-z0-9_]+$ ]] || ! sqlsafe__has_fn "sqlsafe_notify_${n}_send"; then
      sqlsafe_error "unknown notifier: '$n'"
      rc=1
      continue
    fi
    if sqlsafe__has_fn "sqlsafe_notify_${n}_validate"; then
      "sqlsafe_notify_${n}_validate" || rc=1
    fi
  done
  case $SQLSAFE_NOTIFY_ON in
    always | failure | never) ;;
    *) sqlsafe_error "SQLSAFE_NOTIFY_ON must be always, failure or never"; rc=1 ;;
  esac
  return $rc
}

# Print the effective configuration, secrets masked.
sqlsafe_print_config() {
  local v val
  while IFS= read -r v; do
    case $v in
      SQLSAFE_RESULT_* | SQLSAFE_LIB_* | SQLSAFE_HOME | SQLSAFE_VERSION | SQLSAFE_RUN_LOG | SQLSAFE_BIN) continue ;;
    esac
    val=${!v}
    if [[ $v =~ (PASSWORD|SECRET|TOKEN) ]] && [ -n "$val" ]; then
      if [ ${#val} -ge 12 ]; then val="****${val: -4}"; else val="****"; fi
    fi
    printf '%s=%s\n' "$v" "$val"
  done < <(compgen -v | grep '^SQLSAFE_[A-Z]' | sort)
}

# sqlsafe_env_set FILE KEY VALUE - add or replace KEY in a dotenv file (keeps permissions).
sqlsafe_env_set() {
  local file=$1 key=$2 val=$3 tmp q
  q=${val//\\/\\\\}
  q=${q//\"/\\\"}
  tmp=$(mktemp) || return 1
  # the line goes through ENVIRON: awk -v would interpret backslash escapes
  SQLSAFE__ENV_LINE="$key=\"$q\"" awk -v k="$key" '
    BEGIN { done = 0; line = ENVIRON["SQLSAFE__ENV_LINE"] }
    $0 ~ "^[[:space:]]*(export[[:space:]]+)?" k "[[:space:]]*=" { if (!done) print line; done = 1; next }
    { print }
    END { if (!done) print line }
  ' "$file" >"$tmp" && cat "$tmp" >"$file"
  local rc=$?
  rm -f "$tmp"
  return $rc
}
