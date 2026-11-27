# shellcheck shell=bash
# Dump pipeline: dump | compress | encrypt > file, and the reverse for restores.

sqlsafe_artifact_ext() {
  local e=.sql
  case $SQLSAFE_COMPRESS in
    gzip) e+=.gz ;;
    zstd) e+=.zst ;;
  esac
  [ "$SQLSAFE_ENCRYPT" = gpg ] && e+=.gpg
  printf '%s' "$e"
}

sqlsafe__compress() {
  case $SQLSAFE_COMPRESS in
    gzip) gzip -c "-$SQLSAFE_COMPRESS_LEVEL" ;;
    zstd) zstd -q -c -T0 "-$SQLSAFE_COMPRESS_LEVEL" ;;
    *) cat ;;
  esac
}

# gpg >= 2.1 does all crypto through gpg-agent; minimal installs sometimes lack it
sqlsafe__gpg_usable() {
  local v
  v=$(gpg --version 2>/dev/null | awk 'NR==1 {print $NF}')
  case $v in
    1.* | 2.0.*) return 0 ;;
  esac
  if ! command -v gpg-agent >/dev/null 2>&1 && [ ! -x /usr/bin/gpg-agent ]; then
    sqlsafe_error "SQLSAFE_ENCRYPT=gpg: gpg $v needs gpg-agent, which is not installed (install the gpg-agent / gnupg2 package)"
    return 1
  fi
}

# gpg >= 2.1 needs loopback pinentry for --passphrase-file
sqlsafe__gpg_pass_args() {
  local v
  v=$(gpg --version 2>/dev/null | awk 'NR==1 {print $NF}')
  case $v in
    1.* | 2.0.*) printf '%s\n' --passphrase-file "$SQLSAFE_GPG_PASSPHRASE_FILE" ;;
    *) printf '%s\n' --pinentry-mode loopback --passphrase-file "$SQLSAFE_GPG_PASSPHRASE_FILE" ;;
  esac
}

sqlsafe__encrypt() {
  local pass_args=()
  case $SQLSAFE_ENCRYPT in
    gpg)
      if [ -n "${SQLSAFE_GPG_RECIPIENT:-}" ]; then
        gpg --batch --yes --quiet --trust-model always --encrypt \
          --recipient "$SQLSAFE_GPG_RECIPIENT" --output -
      else
        mapfile -t pass_args < <(sqlsafe__gpg_pass_args)
        gpg --batch --yes --quiet "${pass_args[@]}" --symmetric --cipher-algo AES256 --output -
      fi
      ;;
    *) cat ;;
  esac
}

# sqlsafe_decode_stream FILE - write the plain SQL of a backup file to stdout
sqlsafe_decode_stream() {
  local f=$1 inner=${1%.gpg} pass_args=()
  if [[ $f == *.gpg ]] && [ -n "${SQLSAFE_GPG_PASSPHRASE_FILE:-}" ]; then
    mapfile -t pass_args < <(sqlsafe__gpg_pass_args)
  fi
  (
    set -o pipefail
    if [[ $f == *.gpg ]]; then
      gpg --batch --quiet "${pass_args[@]}" --decrypt "$f"
    else
      cat "$f"
    fi | case $inner in
      *.gz) gzip -dc ;;
      *.zst) zstd -dc -q ;;
      *) cat ;;
    esac
  )
}

# sqlsafe_dump_artifact TARGET OUTFILE
# TARGET is a database name, or __ALL__ for a single dump of SQLSAFE_DB_DATABASES.
sqlsafe_dump_artifact() {
  local target=$1 out=$2 part="$2.part" errf rc size
  sqlsafe__mktemp errf || return 1
  (
    set -o pipefail
    umask 077
    "sqlsafe_db_${SQLSAFE_DB_ENGINE}_dump" "$target" 2>"$errf" | sqlsafe__compress | sqlsafe__encrypt >"$part"
  )
  rc=$?
  if [ $rc -ne 0 ]; then
    rm -f "$part"
    sqlsafe_error "dump of '${target/__ALL__/all}' failed (exit $rc): $(tail -c 400 "$errf" | tr '\n' ' ')"
    return 1
  fi
  if [ -s "$errf" ]; then
    sqlsafe_warn "dump stderr: $(tail -c 300 "$errf" | tr '\n' ' ')"
  fi
  size=$(sqlsafe_file_size "$part")
  if [ "$size" -lt "$SQLSAFE_MIN_SIZE_BYTES" ]; then
    rm -f "$part"
    sqlsafe_error "dump of '${target/__ALL__/all}' is suspiciously small ($size bytes < SQLSAFE_MIN_SIZE_BYTES)"
    return 1
  fi
  mv -f "$part" "$out"
  sqlsafe_info "dump ok: $out ($(sqlsafe_human_size "$size"))"
}
