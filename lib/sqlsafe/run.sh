# shellcheck shell=bash
# Backup orchestration: dump -> upload to every storage -> retention -> notify.
#
# After sqlsafe_run these variables describe the result (useful for SDK users):
#   SQLSAFE_RESULT_STATUS   ok | failed
#   SQLSAFE_RESULT_FOLDER   e.g. 27.11.2026_1
#   SQLSAFE_RESULT_LABEL    e.g. "27.11.2026 morning"
#   SQLSAFE_RESULT_FILES    array of local backup files
#   SQLSAFE_RESULT_SIZE     total bytes
#   SQLSAFE_RESULT_ERRORS   array of error messages

sqlsafe__reset_result() {
  SQLSAFE_RUN_LOG=""
  SQLSAFE__LAST_ERROR=""
  SQLSAFE__DBX_TOKEN=""
  SQLSAFE_RESULT_STATUS=ok
  SQLSAFE_RESULT_FOLDER=""
  SQLSAFE_RESULT_LABEL=""
  SQLSAFE_RESULT_FILES=()
  SQLSAFE_RESULT_SIZE=0
  SQLSAFE_RESULT_ERRORS=()
}

# record a failure that has not been logged yet
sqlsafe__fail() {
  SQLSAFE_RESULT_STATUS=failed
  SQLSAFE_RESULT_ERRORS+=("$*")
  sqlsafe_error "$*"
}
# record a failure whose details were already logged by a lower layer
sqlsafe__fail_logged() {
  SQLSAFE_RESULT_STATUS=failed
  SQLSAFE_RESULT_ERRORS+=("$1${SQLSAFE__LAST_ERROR:+: $SQLSAFE__LAST_ERROR}")
}

# sqlsafe__hook NAME [ARG] - run function sqlsafe_hook_NAME and/or command SQLSAFE_HOOK_<NAME>
sqlsafe__hook() {
  local name=$1 arg=${2:-} fn="sqlsafe_hook_$1" var="SQLSAFE_HOOK_${1^^}"
  if sqlsafe__has_fn "$fn"; then
    "$fn" "$arg" || return 1
  fi
  if [ -n "${!var:-}" ]; then
    SQLSAFE_HOOK_ARG="$arg" \
      SQLSAFE_RESULT_STATUS="$SQLSAFE_RESULT_STATUS" \
      SQLSAFE_RESULT_FOLDER="$SQLSAFE_RESULT_FOLDER" \
      SQLSAFE_BACKUP_DIR="$SQLSAFE_BACKUP_DIR" \
      SQLSAFE_NAME="$SQLSAFE_NAME" \
      bash -c "${!var}" || return 1
  fi
}

sqlsafe_db_prepare() {
  if sqlsafe__has_fn "sqlsafe_db_${SQLSAFE_DB_ENGINE}_prepare"; then
    "sqlsafe_db_${SQLSAFE_DB_ENGINE}_prepare"
  fi
}

# Print "TARGET<TAB>FILENAME" lines for the configured databases.
sqlsafe_targets() {
  local engine=$SQLSAFE_DB_ENGINE list db x skip excludes
  if [ "$SQLSAFE_DUMP_MODE" = single ]; then
    if [ "$SQLSAFE_DB_DATABASES" = all ]; then
      printf '__ALL__\tall_databases\n'
    else
      printf '__ALL__\tdatabases\n'
    fi
    return 0
  fi
  excludes=$SQLSAFE_DB_EXCLUDE
  if [ "$SQLSAFE_DB_DATABASES" = all ]; then
    list=$("sqlsafe_db_${engine}_list") || return 1
    if sqlsafe__has_fn "sqlsafe_db_${engine}_default_excludes"; then
      excludes+=" $("sqlsafe_db_${engine}_default_excludes")"
    fi
  else
    list=$SQLSAFE_DB_DATABASES
  fi
  for db in $list; do
    skip=0
    for x in $excludes; do
      [ "$db" = "$x" ] && skip=1
    done
    [ $skip = 1 ] && continue
    printf '%s\t%s\n' "$db" "${db//[^A-Za-z0-9._-]/_}"
  done
}

sqlsafe_prune_local() {
  local days=$SQLSAFE_KEEP_DAYS
  [ "$days" -gt 0 ] 2>/dev/null || return 0
  find "$SQLSAFE_BACKUP_DIR" -mindepth 2 -type f -name '*.sql*' -mtime +"$days" -delete 2>/dev/null
  find "$SQLSAFE_BACKUP_DIR" -mindepth 1 -type d -empty -delete 2>/dev/null
  return 0
}

sqlsafe__run_steps() {
  local engine=$SQLSAFE_DB_ENGINE dir targets target name file s days size rel

  SQLSAFE_RESULT_FOLDER=$(sqlsafe_folder_name)
  SQLSAFE_RESULT_LABEL=$(sqlsafe_run_label)
  dir="$SQLSAFE_BACKUP_DIR/$SQLSAFE_RESULT_FOLDER"
  if ! (umask 077 && mkdir -p "$dir"); then
    sqlsafe__fail "cannot create $dir"
    return
  fi
  chmod 700 "$SQLSAFE_BACKUP_DIR" 2>/dev/null

  if ! sqlsafe__hook pre_run; then
    sqlsafe__fail "pre_run hook failed"
    return
  fi
  if ! sqlsafe_db_prepare; then
    sqlsafe__fail_logged "database setup failed"
    return
  fi
  if ! targets=$(sqlsafe_targets); then
    sqlsafe__fail_logged "could not list databases"
    return
  fi
  if [ -z "$targets" ]; then
    sqlsafe__fail "no databases to back up"
    return
  fi

  # 1) dump
  while IFS=$'\t' read -r target name; do
    file="$dir/$name$(sqlsafe_artifact_ext)"
    if sqlsafe_dump_artifact "$target" "$file"; then
      SQLSAFE_RESULT_FILES+=("$file")
      size=$(sqlsafe_file_size "$file")
      SQLSAFE_RESULT_SIZE=$((SQLSAFE_RESULT_SIZE + size))
      sqlsafe__hook post_dump "$file" || sqlsafe_warn "post_dump hook failed for $file"
    else
      sqlsafe__fail_logged "dump failed"
    fi
  done <<<"$targets"
  [ ${#SQLSAFE_RESULT_FILES[@]} -gt 0 ] || return

  # 2) upload to each storage (a failing storage does not stop the others)
  for s in $SQLSAFE_STORAGE; do
    for file in "${SQLSAFE_RESULT_FILES[@]}"; do
      rel="$SQLSAFE_RESULT_FOLDER/${file##*/}"
      if "sqlsafe_storage_${s}_upload" "$file" "$rel"; then
        sqlsafe_info "[$s] upload ok: $rel"
      else
        sqlsafe__fail_logged "[$s] upload failed"
      fi
    done
    days=$(sqlsafe__driver_var "$s" RETENTION_DAYS)
    if [ -n "$days" ] && [ "$days" -gt 0 ] && sqlsafe__has_fn "sqlsafe_storage_${s}_prune"; then
      "sqlsafe_storage_${s}_prune" "$days" || sqlsafe_warn "[$s] retention cleanup failed"
    fi
  done

  # 3) local retention
  sqlsafe_prune_local
}

# sqlsafe_run - perform one backup. Returns 0 on success, 1 on failure.
sqlsafe_run() {
  local saved_opts lockfd="" saved_tz=${TZ-__unset__}
  saved_opts=$(set +o | grep -E 'pipefail$')
  set -o pipefail
  sqlsafe__reset_result
  [ -n "${SQLSAFE_TZ:-}" ] && export TZ=$SQLSAFE_TZ

  sqlsafe_info "=== sqlsafe $SQLSAFE_VERSION backup start: $SQLSAFE_NAME ($SQLSAFE_DB_ENGINE -> $SQLSAFE_STORAGE) ==="
  if ! sqlsafe_validate; then
    sqlsafe__fail_logged "invalid configuration"
  elif ! mkdir -p "$SQLSAFE_BACKUP_DIR" 2>/dev/null; then
    sqlsafe__fail "cannot create SQLSAFE_BACKUP_DIR $SQLSAFE_BACKUP_DIR"
  else
    if command -v flock >/dev/null 2>&1; then
      exec {lockfd}>>"$SQLSAFE_LOCK_FILE" || lockfd=""
      if [ -n "$lockfd" ] && ! flock -n "$lockfd"; then
        sqlsafe__fail "another backup is running (lock: $SQLSAFE_LOCK_FILE)"
        exec {lockfd}>&-
        lockfd=""
        SQLSAFE__LOCKED_OUT=1
      fi
    fi
    if [ -z "${SQLSAFE__LOCKED_OUT:-}" ]; then
      sqlsafe__run_steps
    fi
    unset SQLSAFE__LOCKED_OUT
  fi

  if [ "$SQLSAFE_RESULT_STATUS" = ok ]; then
    sqlsafe_info "=== backup done: $SQLSAFE_RESULT_FOLDER ($(sqlsafe_human_size "$SQLSAFE_RESULT_SIZE")) ==="
  else
    sqlsafe_error "=== backup FAILED: ${SQLSAFE_RESULT_ERRORS[0]:-unknown error} ==="
  fi
  sqlsafe__hook post_run || sqlsafe_warn "post_run hook failed"
  sqlsafe_notify_result
  [ -n "$lockfd" ] && exec {lockfd}>&-
  sqlsafe_cleanup

  if [ "$saved_tz" = __unset__ ]; then unset TZ; else export TZ=$saved_tz; fi
  eval "$saved_opts"
  [ "$SQLSAFE_RESULT_STATUS" = ok ]
}
