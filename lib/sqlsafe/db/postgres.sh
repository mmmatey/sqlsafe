# shellcheck shell=bash
# Database driver: PostgreSQL
#
# Uses SQLSAFE_DB_HOST / _PORT / _USER / _PASSWORD (password goes to a private
# temporary PGPASSFILE, never the command line). Without them the libpq defaults
# apply (PG* environment variables, ~/.pgpass, peer auth, e.g. `sudo -u postgres`).
# SQLSAFE_DB_SOCKET may point to the socket directory.

SQLSAFE__PG_ENV=()

sqlsafe_db_postgres_validate() {
  sqlsafe_require_cmd pg_dump pg_dumpall psql
}

sqlsafe__pgpass_escape() {
  local v=$1
  v=${v//\\/\\\\}
  v=${v//:/\\:}
  printf '%s' "$v"
}

sqlsafe_db_postgres_prepare() {
  local f host=${SQLSAFE_DB_SOCKET:-${SQLSAFE_DB_HOST:-}}
  SQLSAFE__PG_ENV=()
  [ -n "$host" ] && SQLSAFE__PG_ENV+=("PGHOST=$host")
  [ -n "${SQLSAFE_DB_PORT:-}" ] && SQLSAFE__PG_ENV+=("PGPORT=$SQLSAFE_DB_PORT")
  [ -n "${SQLSAFE_DB_USER:-}" ] && SQLSAFE__PG_ENV+=("PGUSER=$SQLSAFE_DB_USER")
  if [ -n "${SQLSAFE_DB_PASSWORD:-}" ]; then
    sqlsafe__mktemp f || return 1
    printf '*:*:*:%s:%s\n' \
      "$(sqlsafe__pgpass_escape "${SQLSAFE_DB_USER:-*}")" \
      "$(sqlsafe__pgpass_escape "$SQLSAFE_DB_PASSWORD")" >"$f"
    SQLSAFE__PG_ENV+=("PGPASSFILE=$f")
  fi
  return 0
}

sqlsafe__pg() { env "${SQLSAFE__PG_ENV[@]}" "$@"; }

sqlsafe__pg_maintenance_db() { printf '%s' "${SQLSAFE_DB_MAINTENANCE_DB:-postgres}"; }

sqlsafe_db_postgres_list() {
  sqlsafe__pg psql -X -At -d "$(sqlsafe__pg_maintenance_db)" \
    -c 'SELECT datname FROM pg_database WHERE datallowconn AND NOT datistemplate ORDER BY 1'
}

sqlsafe_db_postgres_check() {
  sqlsafe__pg psql -X -At -d "$(sqlsafe__pg_maintenance_db)" -c 'SHOW server_version'
}

# sqlsafe_db_postgres_dump TARGET  (database name, or __ALL__)
# __ALL__ with SQLSAFE_DB_DATABASES=all uses pg_dumpall (includes roles).
sqlsafe_db_postgres_dump() {
  local target=$1 opts db
  read -r -a opts <<<"${SQLSAFE_DB_DUMP_OPTS-}"
  if [ "$target" != __ALL__ ]; then
    sqlsafe__pg pg_dump --create "${opts[@]}" "$target"
  elif [ "$SQLSAFE_DB_DATABASES" = all ]; then
    sqlsafe__pg pg_dumpall "${opts[@]}"
  else
    for db in $SQLSAFE_DB_DATABASES; do
      sqlsafe__pg pg_dump --create "${opts[@]}" "$db" || return 1
    done
  fi
}

# Restore plain SQL from stdin
sqlsafe_db_postgres_restore() {
  sqlsafe__pg psql -X -q -v ON_ERROR_STOP="${SQLSAFE_RESTORE_STOP_ON_ERROR:-0}" -d "$(sqlsafe__pg_maintenance_db)"
}
