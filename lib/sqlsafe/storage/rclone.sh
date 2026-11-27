# shellcheck shell=bash
# Storage driver: rclone - any rclone remote (S3, B2, Google Drive, OneDrive, SFTP, ...)
#   SQLSAFE_RCLONE_REMOTE          e.g. "b2:my-bucket/db-backups"
#   SQLSAFE_RCLONE_CONFIG          rclone.conf path (optional)
#   SQLSAFE_RCLONE_OPTS            extra rclone flags (optional)
#   SQLSAFE_RCLONE_RETENTION_DAYS  delete remote backups older than N days (optional)

sqlsafe_storage_rclone_validate() {
  local rc=0
  sqlsafe_require_cmd rclone || rc=1
  [ -n "${SQLSAFE_RCLONE_REMOTE:-}" ] || { sqlsafe_error "storage 'rclone' needs SQLSAFE_RCLONE_REMOTE"; rc=1; }
  return $rc
}

sqlsafe__rclone() {
  local cmd=(rclone) extra
  [ -n "${SQLSAFE_RCLONE_CONFIG:-}" ] && cmd+=(--config "$SQLSAFE_RCLONE_CONFIG")
  read -r -a extra <<<"${SQLSAFE_RCLONE_OPTS:-}"
  "${cmd[@]}" "${extra[@]}" "$@"
}

sqlsafe_storage_rclone_check() {
  if ! { sqlsafe__rclone mkdir "$SQLSAFE_RCLONE_REMOTE" &&
    sqlsafe__rclone lsf --max-depth 1 "$SQLSAFE_RCLONE_REMOTE" >/dev/null; }; then
    sqlsafe_error "rclone: cannot access $SQLSAFE_RCLONE_REMOTE"
    return 1
  fi
}

sqlsafe_storage_rclone_upload() {
  local err
  if ! err=$(sqlsafe__rclone copyto "$1" "${SQLSAFE_RCLONE_REMOTE%/}/$2" 2>&1); then
    sqlsafe_error "rclone: upload failed: $(printf '%s' "$err" | tail -c 300)"
    return 1
  fi
}

sqlsafe_storage_rclone_prune() {
  sqlsafe__rclone delete --min-age "${1}d" --include '*.sql*' "$SQLSAFE_RCLONE_REMOTE" &&
    sqlsafe__rclone rmdirs --leave-root "$SQLSAFE_RCLONE_REMOTE"
}
