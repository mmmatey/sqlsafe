# shellcheck shell=bash
# Notification dispatch and message formatting.
# Drivers implement: sqlsafe_notify_<name>_send STATUS SUBJECT BODY   (STATUS: ok|failed|test)

# sqlsafe_build_subject STATUS
sqlsafe_build_subject() {
  local reason
  case $1 in
    ok)
      printf '🟢 Backup OK – %s – %s (%s)' "$SQLSAFE_NAME" "$SQLSAFE_RESULT_LABEL" \
        "$(sqlsafe_human_size "$SQLSAFE_RESULT_SIZE")"
      ;;
    failed)
      reason=${SQLSAFE_RESULT_ERRORS[0]:-unknown error}
      [ ${#reason} -le 80 ] || reason="${reason:0:77}..."
      printf '🔴 Backup FAILED – %s – %s: %s' "$SQLSAFE_NAME" "$SQLSAFE_RESULT_LABEL" "$reason"
      ;;
    *)
      printf '🧪 sqlsafe test notification – %s' "$SQLSAFE_NAME"
      ;;
  esac
}

# sqlsafe_build_body STATUS
sqlsafe_build_body() {
  local f e
  case $1 in
    ok) printf '🟢 Backup finished successfully.\n\n' ;;
    failed) printf '🔴 The backup FAILED. Please check the server.\n\n' ;;
    *) printf '🧪 This is a test notification from sqlsafe. If you can read it, notifications work.\n\n' ;;
  esac
  printf 'Name:     %s\n' "$SQLSAFE_NAME"
  printf 'Folder:   %s\n' "${SQLSAFE_RESULT_FOLDER:--}"
  printf 'Database: %s (%s, mode %s)\n' "$SQLSAFE_DB_ENGINE" "$SQLSAFE_DB_DATABASES" "$SQLSAFE_DUMP_MODE"
  printf 'Storage:  %s\n' "$SQLSAFE_STORAGE"
  printf 'Disk:     %s\n' "$(sqlsafe_disk_free "$SQLSAFE_BACKUP_DIR")"
  if [ ${#SQLSAFE_RESULT_FILES[@]} -gt 0 ]; then
    printf '\nFiles:\n'
    for f in "${SQLSAFE_RESULT_FILES[@]}"; do
      printf '  %-40s %s\n' "${f##*/}" "$(sqlsafe_human_size "$(sqlsafe_file_size "$f")")"
    done
  fi
  if [ ${#SQLSAFE_RESULT_ERRORS[@]} -gt 0 ]; then
    printf '\nErrors:\n'
    for e in "${SQLSAFE_RESULT_ERRORS[@]}"; do
      printf '  - %s\n' "$e"
    done
  fi
  if [ -n "$SQLSAFE_RUN_LOG" ]; then
    printf '\n--- log of this run ---\n%s' "$SQLSAFE_RUN_LOG"
  fi
}

# sqlsafe_notify STATUS - send to every notifier in SQLSAFE_NOTIFY (ignores SQLSAFE_NOTIFY_ON)
sqlsafe_notify() {
  local status=$1 n subject body rc=0
  [ -n "$SQLSAFE_NOTIFY" ] || return 0
  subject=$(sqlsafe_build_subject "$status")
  body=$(sqlsafe_build_body "$status")
  for n in $SQLSAFE_NOTIFY; do
    if ! sqlsafe__has_fn "sqlsafe_notify_${n}_send"; then
      sqlsafe_warn "unknown notifier: $n"
      rc=1
    elif "sqlsafe_notify_${n}_send" "$status" "$subject" "$body"; then
      sqlsafe_info "[$n] notification sent: $subject"
    else
      sqlsafe_warn "[$n] notification FAILED: $subject"
      rc=1
    fi
  done
  return $rc
}

# Respect SQLSAFE_NOTIFY_ON for the result of a run.
sqlsafe_notify_result() {
  case $SQLSAFE_NOTIFY_ON in
    never) return 0 ;;
    failure) [ "$SQLSAFE_RESULT_STATUS" = ok ] && return 0 ;;
  esac
  sqlsafe_notify "$SQLSAFE_RESULT_STATUS" || true
}
