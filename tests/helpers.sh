# shellcheck shell=bash
# Minimal test framework: test_* functions, each run in a subshell with its own temp dir.

T_PASS=0
T_FAIL=0
T_FAILED=()
T_ERR=0

_t_fail() {
  T_ERR=1
  printf '    %s\n' "$@"
}
assert_eq() {
  [ "$1" = "$2" ] || _t_fail "${3:-assert_eq}" "expected: [$2]" "actual:   [$1]"
}
assert_contains() {
  [[ $1 == *"$2"* ]] || _t_fail "${3:-assert_contains}" "expected to contain: [$2]" "actual: [${1:0:600}]"
}
assert_not_contains() {
  [[ $1 != *"$2"* ]] || _t_fail "${3:-assert_not_contains}" "must not contain: [$2]" "actual: [${1:0:600}]"
}
assert_file() { [ -f "$1" ] || _t_fail "${2:-assert_file}" "missing file: $1"; }
assert_no_file() { [ ! -e "$1" ] || _t_fail "${2:-assert_no_file}" "file should not exist: $1"; }
assert_ok() { [ "$1" -eq 0 ] || _t_fail "${2:-assert_ok}" "expected exit 0, got $1"; }
assert_fail() { [ "$1" -ne 0 ] || _t_fail "${2:-assert_fail}" "expected non-zero exit"; }

# Reset all sqlsafe configuration to a clean, quiet test setup in $T_TMP.
fresh_config() {
  local v
  for v in $(compgen -v | grep '^SQLSAFE_[A-Z]'); do
    case $v in SQLSAFE_LIB_* | SQLSAFE_HOME | SQLSAFE_VERSION) continue ;; esac
    unset "$v"
  done
  SQLSAFE_QUIET=1
  SQLSAFE_NAME=testhost
  SQLSAFE_LOG_FILE="$T_TMP/sqlsafe.log"
  SQLSAFE_BACKUP_DIR="$T_TMP/backups"
  SQLSAFE_LOCK_FILE="$T_TMP/lock"
  SQLSAFE_MIN_SIZE_BYTES=10
  SQLSAFE_STORAGE=dir
  SQLSAFE_DIR_PATH="$T_TMP/remote"
}

run_tests() {
  local t out rc filter=${1:-}
  for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
    [ -n "$filter" ] && [[ $t != *"$filter"* ]] && continue
    out=$(
      T_TMP=$(mktemp -d)
      T_ERR=0
      cd "$T_TMP" || exit 1
      "$t"
      rc=$T_ERR
      rm -rf "$T_TMP"
      exit $rc
    )
    rc=$?
    if [ $rc -eq 0 ]; then
      T_PASS=$((T_PASS + 1))
      printf '  \033[32m✔\033[0m %s\n' "$t"
    else
      T_FAIL=$((T_FAIL + 1))
      T_FAILED+=("$t")
      printf '  \033[31m✘\033[0m %s\n%s\n' "$t" "$out"
    fi
  done
  printf '\n%d passed, %d failed\n' "$T_PASS" "$T_FAIL"
  [ "$T_FAIL" -eq 0 ]
}
