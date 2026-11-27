# shellcheck shell=bash
# Database driver: MySQL / MariaDB
#
# Credentials, in order of preference:
#   SQLSAFE_DB_DEFAULTS_FILE   an existing my.cnf-style file ([client] user=... password=...)
#   SQLSAFE_DB_USER / _PASSWORD / _HOST / _PORT / _SOCKET   written to a private temp file
#   (none)                     client defaults, e.g. ~/.my.cnf or unix-socket auth
# Passwords are never put on the command line.

SQLSAFE__MYSQL_CNF=""

sqlsafe__mysql_find() {
  local b
  for b in "$@"; do
    if command -v "$b" >/dev/null 2>&1; then
      printf '%s' "$b"
      return 0
    fi
  done
  return 1
}
sqlsafe__mysql_dump_bin() {
  local c
  read -r -a c <<<"${SQLSAFE_DB_DUMP_BIN:-mysqldump mariadb-dump}"
  sqlsafe__mysql_find "${c[@]}"
}
sqlsafe__mysql_client_bin() {
  local c
  read -r -a c <<<"${SQLSAFE_DB_CLIENT_BIN:-mysql mariadb}"
  sqlsafe__mysql_find "${c[@]}"
}

sqlsafe__mysql_cnf_value() {
  local v=$1
  v=${v//\\/\\\\}
  v=${v//\"/\\\"}
  printf '"%s"' "$v"
}

sqlsafe_db_mysql_validate() {
  local rc=0
  sqlsafe__mysql_dump_bin >/dev/null || { sqlsafe_error "mysqldump / mariadb-dump not found"; rc=1; }
  sqlsafe__mysql_client_bin >/dev/null || { sqlsafe_error "mysql / mariadb client not found"; rc=1; }
  if [ -n "${SQLSAFE_DB_DEFAULTS_FILE:-}" ] && [ ! -r "$SQLSAFE_DB_DEFAULTS_FILE" ]; then
    sqlsafe_error "SQLSAFE_DB_DEFAULTS_FILE not readable: $SQLSAFE_DB_DEFAULTS_FILE"
    rc=1
  fi
  return $rc
}

sqlsafe_db_mysql_prepare() {
  local f
  SQLSAFE__MYSQL_CNF=""
  if [ -n "${SQLSAFE_DB_DEFAULTS_FILE:-}" ]; then
    SQLSAFE__MYSQL_CNF=$SQLSAFE_DB_DEFAULTS_FILE
    return 0
  fi
  if [ -z "${SQLSAFE_DB_USER:-}${SQLSAFE_DB_PASSWORD:-}${SQLSAFE_DB_HOST:-}${SQLSAFE_DB_PORT:-}${SQLSAFE_DB_SOCKET:-}" ]; then
    return 0
  fi
  sqlsafe__mktemp f || return 1
  {
    printf '[client]\n'
    [ -n "${SQLSAFE_DB_USER:-}" ] && printf 'user=%s\n' "$(sqlsafe__mysql_cnf_value "$SQLSAFE_DB_USER")"
    [ -n "${SQLSAFE_DB_PASSWORD:-}" ] && printf 'password=%s\n' "$(sqlsafe__mysql_cnf_value "$SQLSAFE_DB_PASSWORD")"
    [ -n "${SQLSAFE_DB_HOST:-}" ] && printf 'host=%s\n' "$SQLSAFE_DB_HOST"
    [ -n "${SQLSAFE_DB_PORT:-}" ] && printf 'port=%s\n' "$SQLSAFE_DB_PORT"
    [ -n "${SQLSAFE_DB_SOCKET:-}" ] && printf 'socket=%s\n' "$SQLSAFE_DB_SOCKET"
  } >"$f"
  SQLSAFE__MYSQL_CNF=$f
}

# sqlsafe__mysql BIN ARGS... - run a client binary with the credentials file
sqlsafe__mysql() {
  local bin=$1
  shift
  if [ -n "$SQLSAFE__MYSQL_CNF" ]; then
    "$bin" --defaults-extra-file="$SQLSAFE__MYSQL_CNF" "$@"
  else
    "$bin" "$@"
  fi
}

sqlsafe_db_mysql_default_excludes() { printf 'information_schema performance_schema sys'; }

sqlsafe_db_mysql_list() {
  local bin
  bin=$(sqlsafe__mysql_client_bin) || return 1
  sqlsafe__mysql "$bin" -N -B -e 'SHOW DATABASES'
}

sqlsafe_db_mysql_check() {
  local bin
  bin=$(sqlsafe__mysql_client_bin) || return 1
  sqlsafe__mysql "$bin" -N -B -e 'SELECT VERSION()'
}

# sqlsafe_db_mysql_dump TARGET  (database name, or __ALL__)
sqlsafe_db_mysql_dump() {
  local target=$1 bin opts_str opts dbs
  bin=$(sqlsafe__mysql_dump_bin) || return 1
  opts_str=${SQLSAFE_DB_DUMP_OPTS---single-transaction --routines --triggers --events}
  read -r -a opts <<<"$opts_str"
  if [ "$target" != __ALL__ ]; then
    sqlsafe__mysql "$bin" "${opts[@]}" --databases "$target"
  elif [ "$SQLSAFE_DB_DATABASES" = all ]; then
    sqlsafe__mysql "$bin" "${opts[@]}" --all-databases
  else
    read -r -a dbs <<<"$SQLSAFE_DB_DATABASES"
    sqlsafe__mysql "$bin" "${opts[@]}" --databases "${dbs[@]}"
  fi
}

# Restore plain SQL from stdin
sqlsafe_db_mysql_restore() {
  local bin
  bin=$(sqlsafe__mysql_client_bin) || return 1
  sqlsafe__mysql "$bin"
}
