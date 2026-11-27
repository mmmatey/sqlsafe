# shellcheck shell=bash
# Storage driver: dir - copy backups to another directory (NAS mount, second disk, ...)
#   SQLSAFE_DIR_PATH            absolute target directory
#   SQLSAFE_DIR_RETENTION_DAYS  delete backups older than N days (optional)

sqlsafe_storage_dir_validate() {
  case ${SQLSAFE_DIR_PATH:-} in
    '') sqlsafe_error "storage 'dir' needs SQLSAFE_DIR_PATH"; return 1 ;;
    /) sqlsafe_error "SQLSAFE_DIR_PATH must not be '/'"; return 1 ;;
    /*) return 0 ;;
    *) sqlsafe_error "SQLSAFE_DIR_PATH must be an absolute path"; return 1 ;;
  esac
}

sqlsafe_storage_dir_check() {
  if ! { mkdir -p "$SQLSAFE_DIR_PATH" && [ -w "$SQLSAFE_DIR_PATH" ]; }; then
    sqlsafe_error "dir: $SQLSAFE_DIR_PATH is not writable"
    return 1
  fi
}

# sqlsafe_storage_dir_upload LOCAL_FILE RELATIVE_PATH
sqlsafe_storage_dir_upload() {
  local src=$1 dst="$SQLSAFE_DIR_PATH/$2"
  if ! { mkdir -p "$(dirname "$dst")" && cp -f "$src" "$dst.part" && mv -f "$dst.part" "$dst"; }; then
    rm -f "$dst.part"
    sqlsafe_error "dir: copy to $dst failed"
    return 1
  fi
}

sqlsafe_storage_dir_prune() {
  find "$SQLSAFE_DIR_PATH" -mindepth 2 -type f -name '*.sql*' -mtime +"$1" -delete &&
    find "$SQLSAFE_DIR_PATH" -mindepth 1 -type d -empty -delete
}
