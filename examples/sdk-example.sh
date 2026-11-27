#!/usr/bin/env bash
# Example: use sqlsafe as a library from your own script.
# Backs up only the "shop" database before a deployment and aborts the deploy if it fails.
set -uo pipefail

# shellcheck source=../lib/sqlsafe.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/sqlsafe.sh"

sqlsafe_init "${1:-/etc/sqlsafe/sqlsafe.env}" || exit 1
SQLSAFE_DB_DATABASES=shop
SQLSAFE_DUMP_MODE=per-db
SQLSAFE_FOLDER_FORMAT='pre-deploy/{datetime}'
SQLSAFE_NOTIFY_ON=failure

if ! sqlsafe_run; then
  echo "pre-deploy backup failed, aborting deploy:" >&2
  printf '  %s\n' "${SQLSAFE_RESULT_ERRORS[@]}" >&2
  exit 1
fi
echo "backup ok: ${SQLSAFE_RESULT_FILES[*]} - deploying..."
