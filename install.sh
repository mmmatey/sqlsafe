#!/usr/bin/env bash
# Install sqlsafe system-wide.
#   sudo ./install.sh [--prefix /opt/sqlsafe] [--bin-dir /usr/local/bin] [--config-dir /etc/sqlsafe]
#   sudo ./install.sh --uninstall
set -euo pipefail

PREFIX=/opt/sqlsafe
BIN_DIR=/usr/local/bin
CONFIG_DIR=/etc/sqlsafe
UNINSTALL=0
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

while [ $# -gt 0 ]; do
  case $1 in
    --prefix) PREFIX=$2; shift 2 ;;
    --bin-dir) BIN_DIR=$2; shift 2 ;;
    --config-dir) CONFIG_DIR=$2; shift 2 ;;
    --uninstall) UNINSTALL=1; shift ;;
    -h | --help) sed -n '2,5p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

if [ $UNINSTALL = 1 ]; then
  rm -f "$BIN_DIR/sqlsafe"
  rm -rf "$PREFIX"
  echo "Removed $PREFIX and $BIN_DIR/sqlsafe."
  echo "Kept $CONFIG_DIR, backups and /etc/cron.d/sqlsafe-* (remove them manually if wanted)."
  exit 0
fi

if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "sqlsafe needs bash >= 4" >&2
  exit 1
fi

echo "Installing sqlsafe $(cat "$SRC/VERSION") to $PREFIX"
mkdir -p "$PREFIX" "$BIN_DIR"
rm -rf "${PREFIX:?}/bin" "${PREFIX:?}/lib"
cp -R "$SRC/bin" "$SRC/lib" "$PREFIX/"
cp "$SRC/VERSION" "$SRC/.env.example" "$SRC/README.md" "$SRC/LICENSE" "$PREFIX/"
[ -d "$SRC/docs" ] && cp -R "$SRC/docs" "$PREFIX/"
[ -d "$SRC/examples" ] && cp -R "$SRC/examples" "$PREFIX/"
chmod 755 "$PREFIX/bin/sqlsafe"
ln -sf "$PREFIX/bin/sqlsafe" "$BIN_DIR/sqlsafe"

mkdir -p "$CONFIG_DIR"
chmod 700 "$CONFIG_DIR"
if [ ! -f "$CONFIG_DIR/sqlsafe.env" ]; then
  (umask 077 && cp "$SRC/.env.example" "$CONFIG_DIR/sqlsafe.env")
  echo "Created $CONFIG_DIR/sqlsafe.env from the example - edit it now."
else
  echo "Kept existing $CONFIG_DIR/sqlsafe.env"
fi

cat <<EOF

Done. Next steps:
  1. Edit the config:        \$EDITOR $CONFIG_DIR/sqlsafe.env
  2. Check everything:       sqlsafe check
  3. Test notifications:     sqlsafe notify-test
  4. Run a first backup:     sqlsafe run
  5. Schedule it:            sqlsafe cron install
EOF
