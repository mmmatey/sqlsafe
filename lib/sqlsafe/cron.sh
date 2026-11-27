# shellcheck shell=bash
# Scheduling via /etc/cron.d

sqlsafe_cron_file() {
  printf '/etc/cron.d/sqlsafe-%s' "${SQLSAFE_NAME//[^A-Za-z0-9_-]/_}"
}

# sqlsafe_cron_render BIN ENV_FILE - print the cron.d file content
sqlsafe_cron_render() {
  local bin=$1 env=$2
  printf '# Managed by sqlsafe %s. Regenerate with: sqlsafe --env %s cron install\n' "$SQLSAFE_VERSION" "$env"
  printf 'SHELL=/bin/bash\n'
  printf 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n'
  if [ -n "${SQLSAFE_TZ:-}" ]; then
    printf '# CRON_TZ is honoured by cronie (RHEL/CentOS/Alma/Rocky/Fedora); Debian cron uses the system time zone\n'
    printf 'CRON_TZ=%s\n' "$SQLSAFE_TZ"
  fi
  printf '%s %s SQLSAFE_QUIET=1 %q --env %q run >/dev/null 2>&1\n' \
    "$SQLSAFE_SCHEDULE" "$SQLSAFE_CRON_USER" "$bin" "$env"
}

sqlsafe_cron_install() {
  local bin=$1 env=$2 file
  file=$(sqlsafe_cron_file)
  if [ ! -d /etc/cron.d ]; then
    sqlsafe_error "/etc/cron.d not found - is cron installed?"
    return 1
  fi
  if ! sqlsafe_cron_render "$bin" "$env" >"$file"; then
    sqlsafe_error "cannot write $file (run as root)"
    return 1
  fi
  chmod 644 "$file"
  sqlsafe_info "installed $file ($SQLSAFE_SCHEDULE${SQLSAFE_TZ:+ $SQLSAFE_TZ})"
}

sqlsafe_cron_remove() {
  local file
  file=$(sqlsafe_cron_file)
  if [ -f "$file" ]; then
    rm -f "$file" && sqlsafe_info "removed $file"
  else
    sqlsafe_info "no cron file at $file"
  fi
}
