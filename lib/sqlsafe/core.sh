# shellcheck shell=bash
# Core helpers: logging, time, temp files, small utilities.

SQLSAFE_RUN_LOG=""
SQLSAFE__LAST_ERROR=""
SQLSAFE__TMPFILES=()

# date wrapper; SQLSAFE_NOW=<epoch> freezes time (used by tests)
sqlsafe__date() {
  if [ -n "${SQLSAFE_NOW:-}" ]; then
    date -d "@$SQLSAFE_NOW" "$@"
  else
    date "$@"
  fi
}

# sqlsafe_log LEVEL MESSAGE...
# Writes to the run log (kept in memory for notifications), the log file and stderr.
sqlsafe_log() {
  local level=$1 line
  shift
  line="$(sqlsafe__date '+%F %T') [$level] $*"
  SQLSAFE_RUN_LOG+="$line"$'\n'
  if [ -n "${SQLSAFE_LOG_FILE:-}" ]; then
    printf '%s\n' "$line" 2>/dev/null >>"$SQLSAFE_LOG_FILE" || true
  fi
  if [ "${SQLSAFE_QUIET:-0}" != 1 ]; then
    printf '%s\n' "$line" >&2
  fi
}
sqlsafe_info() { sqlsafe_log INFO "$@"; }
sqlsafe_warn() { sqlsafe_log WARN "$@"; }
sqlsafe_error() {
  SQLSAFE__LAST_ERROR="$*"
  sqlsafe_log ERROR "$@"
}

sqlsafe_human_size() {
  numfmt --to=iec "$1" 2>/dev/null || printf '%sB' "$1"
}

sqlsafe_file_size() {
  stat -c %s "$1" 2>/dev/null || wc -c <"$1" | tr -d ' '
}

# Escape a string for use inside a JSON string literal.
sqlsafe_json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  printf '%s' "$s"
}

# Quote a string for a POSIX shell (used for remote ssh commands).
sqlsafe_shell_quote() {
  local s=${1//\'/\'\\\'\'}
  printf "'%s'" "$s"
}

# Quote a value for a curl config file (-K).
sqlsafe__curl_quote() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '"%s"' "$s"
}

sqlsafe_require_cmd() {
  local c missing=()
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || missing+=("$c")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    sqlsafe_error "missing required command(s): ${missing[*]}"
    return 1
  fi
}

sqlsafe__has_fn() { declare -F "$1" >/dev/null 2>&1; }

# sqlsafe__driver_var DRIVER KEY -> value of SQLSAFE_<DRIVER>_<KEY>
sqlsafe__driver_var() {
  local v="SQLSAFE_${1^^}_$2"
  printf '%s' "${!v:-}"
}

# sqlsafe__mktemp VARNAME - create a private temp file, removed by sqlsafe_cleanup
sqlsafe__mktemp() {
  local __sqlsafe_tmp
  __sqlsafe_tmp=$(mktemp "${TMPDIR:-/tmp}/sqlsafe.XXXXXX") || {
    sqlsafe_error "cannot create temp file"
    return 1
  }
  chmod 600 "$__sqlsafe_tmp"
  SQLSAFE__TMPFILES+=("$__sqlsafe_tmp")
  printf -v "$1" '%s' "$__sqlsafe_tmp"
}

sqlsafe_cleanup() {
  if [ ${#SQLSAFE__TMPFILES[@]} -gt 0 ]; then
    rm -f "${SQLSAFE__TMPFILES[@]}"
  fi
  SQLSAFE__TMPFILES=()
}

# Split "body\nHTTPCODE" (curl -w '\n%{http_code}') into SQLSAFE__HTTP_BODY / SQLSAFE__HTTP_CODE
sqlsafe__http_parse() {
  SQLSAFE__HTTP_CODE=${1##*$'\n'}
  if [[ $1 == *$'\n'* ]]; then
    SQLSAFE__HTTP_BODY=${1%$'\n'*}
  else
    SQLSAFE__HTTP_BODY=""
  fi
}

sqlsafe__is_uint() { [[ ${1:-} =~ ^[0-9]+$ ]]; }

sqlsafe_disk_free() {
  df -h "$1" 2>/dev/null | awk 'NR==2 {print $4 " free of " $2}'
}
