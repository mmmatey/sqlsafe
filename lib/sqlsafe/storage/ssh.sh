# shellcheck shell=bash
# Storage driver: ssh - copy backups to another server over SSH (no rsync/scp needed)
#   SQLSAFE_SSH_HOST, SQLSAFE_SSH_USER, SQLSAFE_SSH_PORT (22)
#   SQLSAFE_SSH_PATH            absolute directory on the remote server
#   SQLSAFE_SSH_KEY             private key file (key-based auth is required)
#   SQLSAFE_SSH_OPTS            extra ssh options (default: -o StrictHostKeyChecking=accept-new)
#   SQLSAFE_SSH_RETENTION_DAYS  delete remote backups older than N days (optional)

sqlsafe_storage_ssh_validate() {
  local rc=0
  sqlsafe_require_cmd ssh || rc=1
  [ -n "${SQLSAFE_SSH_HOST:-}" ] || { sqlsafe_error "storage 'ssh' needs SQLSAFE_SSH_HOST"; rc=1; }
  case ${SQLSAFE_SSH_PATH:-} in
    '' | /) sqlsafe_error "storage 'ssh' needs SQLSAFE_SSH_PATH (absolute, not '/')"; rc=1 ;;
    /*) ;;
    *) sqlsafe_error "SQLSAFE_SSH_PATH must be an absolute path"; rc=1 ;;
  esac
  if [ -n "${SQLSAFE_SSH_KEY:-}" ] && [ ! -r "$SQLSAFE_SSH_KEY" ]; then
    sqlsafe_error "SQLSAFE_SSH_KEY not readable: $SQLSAFE_SSH_KEY"
    rc=1
  fi
  return $rc
}

# sqlsafe__ssh REMOTE_COMMAND
sqlsafe__ssh() {
  local cmd=(ssh -o BatchMode=yes -o ConnectTimeout=20 -p "$SQLSAFE_SSH_PORT") extra
  [ -n "${SQLSAFE_SSH_KEY:-}" ] && cmd+=(-i "$SQLSAFE_SSH_KEY")
  read -r -a extra <<<"${SQLSAFE_SSH_OPTS:-}"
  cmd+=("${extra[@]}" "${SQLSAFE_SSH_USER:+$SQLSAFE_SSH_USER@}$SQLSAFE_SSH_HOST" "$1")
  "${cmd[@]}"
}

sqlsafe_storage_ssh_check() {
  local p
  p=$(sqlsafe_shell_quote "$SQLSAFE_SSH_PATH")
  sqlsafe__ssh "mkdir -p $p && test -w $p" || {
    sqlsafe_error "ssh: cannot write to $SQLSAFE_SSH_HOST:$SQLSAFE_SSH_PATH"
    return 1
  }
}

sqlsafe_storage_ssh_upload() {
  local src=$1 dst="$SQLSAFE_SSH_PATH/$2" qd qf
  qd=$(sqlsafe_shell_quote "$(dirname "$dst")")
  qf=$(sqlsafe_shell_quote "$dst")
  if ! sqlsafe__ssh "mkdir -p $qd && cat > $qf.part && mv -f $qf.part $qf" <"$src"; then
    sqlsafe_error "ssh: upload to $SQLSAFE_SSH_HOST:$dst failed"
    return 1
  fi
}

sqlsafe_storage_ssh_prune() {
  local p
  p=$(sqlsafe_shell_quote "$SQLSAFE_SSH_PATH")
  sqlsafe__ssh "find $p -mindepth 2 -type f -name '*.sql*' -mtime +$1 -delete && find $p -mindepth 1 -type d -empty -delete"
}
