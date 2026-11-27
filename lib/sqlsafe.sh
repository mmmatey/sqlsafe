# shellcheck shell=bash
# sqlsafe - SQL database backup toolkit
#
# Library entry point. Source this file to use sqlsafe as an SDK:
#
#   source /opt/sqlsafe/lib/sqlsafe.sh
#   sqlsafe_init /etc/sqlsafe/sqlsafe.env
#   sqlsafe_run && echo "backup ok"
#
# See docs/sdk.md for the full API.

if [ -z "${BASH_VERSION:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "sqlsafe requires bash >= 4" >&2
  # shellcheck disable=SC2317
  return 1 2>/dev/null || exit 1
fi

[ -n "${SQLSAFE_LIB_LOADED:-}" ] && return 0
SQLSAFE_LIB_LOADED=1

SQLSAFE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SQLSAFE_HOME="$(cd "$SQLSAFE_LIB_DIR/.." && pwd)"
SQLSAFE_VERSION="$(cat "$SQLSAFE_HOME/VERSION" 2>/dev/null || echo 0.0.0)"

for _sqlsafe_f in \
  "$SQLSAFE_LIB_DIR"/sqlsafe/*.sh \
  "$SQLSAFE_LIB_DIR"/sqlsafe/db/*.sh \
  "$SQLSAFE_LIB_DIR"/sqlsafe/storage/*.sh \
  "$SQLSAFE_LIB_DIR"/sqlsafe/notify/*.sh; do
  # shellcheck source=/dev/null
  . "$_sqlsafe_f"
done
unset _sqlsafe_f
