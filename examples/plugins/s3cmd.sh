# shellcheck shell=bash
# Example sqlsafe plugin: storage driver "s3cmd" (uses the s3cmd CLI).
# Copy to your SQLSAFE_PLUGIN_DIR and set:
#   SQLSAFE_STORAGE=s3cmd
#   SQLSAFE_S3CMD_BUCKET=s3://my-bucket/db-backups
#   SQLSAFE_S3CMD_RETENTION_DAYS=30   (optional)

sqlsafe_storage_s3cmd_validate() {
  sqlsafe_require_cmd s3cmd || return 1
  [ -n "${SQLSAFE_S3CMD_BUCKET:-}" ] || { sqlsafe_error "storage 's3cmd' needs SQLSAFE_S3CMD_BUCKET"; return 1; }
}

sqlsafe_storage_s3cmd_check() {
  s3cmd ls "$SQLSAFE_S3CMD_BUCKET/" >/dev/null 2>&1 || { sqlsafe_error "s3cmd: cannot list $SQLSAFE_S3CMD_BUCKET"; return 1; }
}

sqlsafe_storage_s3cmd_upload() {
  local err
  err=$(s3cmd put --quiet "$1" "${SQLSAFE_S3CMD_BUCKET%/}/$2" 2>&1) || {
    sqlsafe_error "s3cmd: $(printf '%s' "$err" | tail -c 200)"
    return 1
  }
}

sqlsafe_storage_s3cmd_prune() {
  local cutoff
  cutoff=$(date -d "$1 days ago" +%s)
  s3cmd ls --recursive "$SQLSAFE_S3CMD_BUCKET/" | while read -r day time _ url; do
    [ "$(date -d "$day $time" +%s)" -lt "$cutoff" ] && [[ $url == *.sql* ]] && s3cmd del --quiet "$url"
  done
  return 0
}
