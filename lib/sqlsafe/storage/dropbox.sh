# shellcheck shell=bash
# Storage driver: dropbox - Dropbox HTTP API via curl
#   SQLSAFE_DROPBOX_APP_KEY / _APP_SECRET / _REFRESH_TOKEN   permanent auth (recommended,
#                                                            get it with `sqlsafe dropbox-auth`)
#   SQLSAFE_DROPBOX_ACCESS_TOKEN    short-lived token (expires after ~4h, testing only)
#   SQLSAFE_DROPBOX_ROOT            folder in Dropbox (default /backups)
#   SQLSAFE_DROPBOX_RETENTION_DAYS  delete backup folders older than N days (needs python3)
#   SQLSAFE_DROPBOX_CHUNK_MB        chunk size for large uploads (default 100, max 150)
#   SQLSAFE_DROPBOX_SIMPLE_LIMIT_MB files above this use an upload session (default 150)
# Tokens and secrets are passed to curl via a config file descriptor, never via argv.

SQLSAFE__DBX_TOKEN=""
SQLSAFE__DBX_API=https://api.dropboxapi.com/2
SQLSAFE__DBX_CONTENT=https://content.dropboxapi.com/2
SQLSAFE__DBX_OAUTH=https://api.dropbox.com/oauth2/token

sqlsafe_storage_dropbox_validate() {
  local rc=0
  sqlsafe_require_cmd curl || rc=1
  if [ -z "${SQLSAFE_DROPBOX_REFRESH_TOKEN:-}" ] && [ -z "${SQLSAFE_DROPBOX_ACCESS_TOKEN:-}" ]; then
    sqlsafe_error "storage 'dropbox' needs SQLSAFE_DROPBOX_REFRESH_TOKEN (+APP_KEY/APP_SECRET) or SQLSAFE_DROPBOX_ACCESS_TOKEN"
    rc=1
  fi
  if [ -n "${SQLSAFE_DROPBOX_REFRESH_TOKEN:-}" ] &&
    { [ -z "${SQLSAFE_DROPBOX_APP_KEY:-}" ] || [ -z "${SQLSAFE_DROPBOX_APP_SECRET:-}" ]; }; then
    sqlsafe_error "SQLSAFE_DROPBOX_REFRESH_TOKEN needs SQLSAFE_DROPBOX_APP_KEY and SQLSAFE_DROPBOX_APP_SECRET"
    rc=1
  fi
  case $SQLSAFE_DROPBOX_ROOT in
    /?*) ;;
    *) sqlsafe_error "SQLSAFE_DROPBOX_ROOT must start with / and not be the Dropbox root"; rc=1 ;;
  esac
  if ! sqlsafe__is_uint "$SQLSAFE_DROPBOX_CHUNK_MB" ||
    [ "$SQLSAFE_DROPBOX_CHUNK_MB" -lt 1 ] || [ "$SQLSAFE_DROPBOX_CHUNK_MB" -gt 150 ]; then
    sqlsafe_error "SQLSAFE_DROPBOX_CHUNK_MB must be 1-150"
    rc=1
  fi
  if [ -n "${SQLSAFE_DROPBOX_ACCESS_TOKEN:-}" ] && [ -z "${SQLSAFE_DROPBOX_REFRESH_TOKEN:-}" ]; then
    sqlsafe_warn "dropbox: using a short-lived access token - it expires within hours; run 'sqlsafe dropbox-auth'"
  fi
  return $rc
}

# Obtain an access token (cached for the current run in SQLSAFE__DBX_TOKEN).
sqlsafe__dropbox_token() {
  local resp tok
  [ -n "$SQLSAFE__DBX_TOKEN" ] && return 0
  if [ -n "${SQLSAFE_DROPBOX_REFRESH_TOKEN:-}" ]; then
    resp=$(curl -sS --max-time 60 "$SQLSAFE__DBX_OAUTH" -K <(
      printf 'user = %s\n' "$(sqlsafe__curl_quote "$SQLSAFE_DROPBOX_APP_KEY:$SQLSAFE_DROPBOX_APP_SECRET")"
      printf 'data = %s\n' "$(sqlsafe__curl_quote "grant_type=refresh_token&refresh_token=$SQLSAFE_DROPBOX_REFRESH_TOKEN")"
    ) 2>&1)
    tok=$(printf '%s' "$resp" | sed -n 's/.*"access_token": *"\([^"]*\)".*/\1/p')
    if [ -z "$tok" ]; then
      sqlsafe_error "dropbox: could not refresh access token: $(printf '%s' "$resp" | head -c 200)"
      return 1
    fi
  else
    tok=${SQLSAFE_DROPBOX_ACCESS_TOKEN:-}
  fi
  SQLSAFE__DBX_TOKEN=$tok
}

# sqlsafe__dropbox_post URL CURL_ARGS...  -> prints "body\nhttp_code"
sqlsafe__dropbox_post() {
  local url=$1
  shift
  curl -sS --max-time "$SQLSAFE_DROPBOX_TIMEOUT" -w '\n%{http_code}' -X POST "$url" \
    -K <(printf 'header = %s\n' "$(sqlsafe__curl_quote "Authorization: Bearer $SQLSAFE__DBX_TOKEN")") \
    "$@" 2>&1
}

sqlsafe__dropbox_path() {
  local p="${SQLSAFE_DROPBOX_ROOT%/}/$1"
  while [[ $p == *//* ]]; do p=${p//\/\//\/}; done
  printf '%s' "$p"
}

sqlsafe__dropbox_commit() {
  printf '{"path":"%s","mode":"overwrite","autorename":false,"mute":true}' "$(sqlsafe_json_escape "$1")"
}

sqlsafe__dropbox_expect_200() {
  sqlsafe__http_parse "$1"
  if [ "$SQLSAFE__HTTP_CODE" != 200 ]; then
    sqlsafe_error "dropbox: $2 failed (HTTP $SQLSAFE__HTTP_CODE): $(printf '%s' "$SQLSAFE__HTTP_BODY" | head -c 300)"
    return 1
  fi
}

sqlsafe_storage_dropbox_check() {
  local resp
  sqlsafe__dropbox_token || return 1
  resp=$(sqlsafe__dropbox_post "$SQLSAFE__DBX_API/check/user" \
    -H 'Content-Type: application/json' --data '{"query":"sqlsafe"}')
  sqlsafe__dropbox_expect_200 "$resp" "auth check"
}

# sqlsafe_storage_dropbox_upload LOCAL_FILE RELATIVE_PATH
sqlsafe_storage_dropbox_upload() {
  local src=$1 path size chunk limit resp sid offset
  sqlsafe__dropbox_token || return 1
  path=$(sqlsafe__dropbox_path "$2")
  size=$(sqlsafe_file_size "$src")
  chunk=$((SQLSAFE_DROPBOX_CHUNK_MB * 1024 * 1024))
  limit=$((SQLSAFE_DROPBOX_SIMPLE_LIMIT_MB * 1024 * 1024))

  if [ "$size" -le "$limit" ]; then
    resp=$(sqlsafe__dropbox_post "$SQLSAFE__DBX_CONTENT/files/upload" \
      -H "Dropbox-API-Arg: $(sqlsafe__dropbox_commit "$path")" \
      -H 'Content-Type: application/octet-stream' \
      --data-binary @"$src")
    sqlsafe__dropbox_expect_200 "$resp" "upload of $path"
    return
  fi

  # upload session for large files: start (first chunk) -> append... -> finish (last chunk)
  resp=$(dd if="$src" bs=1M count="$SQLSAFE_DROPBOX_CHUNK_MB" status=none |
    sqlsafe__dropbox_post "$SQLSAFE__DBX_CONTENT/files/upload_session/start" \
      -H 'Dropbox-API-Arg: {"close":false}' \
      -H 'Content-Type: application/octet-stream' --data-binary @-)
  sqlsafe__dropbox_expect_200 "$resp" "upload session start" || return 1
  sid=$(printf '%s' "$SQLSAFE__HTTP_BODY" | sed -n 's/.*"session_id": *"\([^"]*\)".*/\1/p')
  [ -n "$sid" ] || { sqlsafe_error "dropbox: no session_id in response"; return 1; }
  offset=$chunk

  while [ $((size - offset)) -gt "$chunk" ]; do
    resp=$(dd if="$src" bs=1M skip=$((offset / 1048576)) count="$SQLSAFE_DROPBOX_CHUNK_MB" status=none |
      sqlsafe__dropbox_post "$SQLSAFE__DBX_CONTENT/files/upload_session/append_v2" \
        -H "Dropbox-API-Arg: {\"cursor\":{\"session_id\":\"$sid\",\"offset\":$offset},\"close\":false}" \
        -H 'Content-Type: application/octet-stream' --data-binary @-)
    sqlsafe__dropbox_expect_200 "$resp" "upload append at offset $offset" || return 1
    offset=$((offset + chunk))
  done

  resp=$(dd if="$src" bs=1M skip=$((offset / 1048576)) status=none |
    sqlsafe__dropbox_post "$SQLSAFE__DBX_CONTENT/files/upload_session/finish" \
      -H "Dropbox-API-Arg: {\"cursor\":{\"session_id\":\"$sid\",\"offset\":$offset},\"commit\":$(sqlsafe__dropbox_commit "$path")}" \
      -H 'Content-Type: application/octet-stream' --data-binary @-)
  sqlsafe__dropbox_expect_200 "$resp" "upload session finish for $path"
}

# Delete backup folders under SQLSAFE_DROPBOX_ROOT whose newest file is older than N days.
# Only folders that contain nothing but *.sql* files are touched.
sqlsafe_storage_dropbox_prune() {
  local days=$1 line out rc
  if ! command -v python3 >/dev/null 2>&1; then
    sqlsafe_warn "dropbox: retention needs python3, skipping"
    return 0
  fi
  sqlsafe__dropbox_token || return 1
  sqlsafe__mktemp out || return 1
  SQLSAFE_DBX_TOKEN=$SQLSAFE__DBX_TOKEN python3 -I - "$SQLSAFE_DROPBOX_ROOT" "$days" >"$out" 2>&1 <<'PY'
import datetime, json, os, sys, urllib.error, urllib.request

root, days = sys.argv[1].rstrip("/"), int(sys.argv[2])
token = os.environ["SQLSAFE_DBX_TOKEN"]

def api(endpoint, payload):
    req = urllib.request.Request(
        "https://api.dropboxapi.com/2/" + endpoint,
        data=json.dumps(payload).encode(),
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)

def listing(path, recursive):
    try:
        res = api("files/list_folder", {"path": path, "recursive": recursive})
    except urllib.error.HTTPError as e:
        if e.code == 409:  # path not found
            return []
        raise
    entries = res["entries"]
    while res.get("has_more"):
        res = api("files/list_folder/continue", {"cursor": res["cursor"]})
        entries += res["entries"]
    return entries

cutoff = datetime.datetime.utcnow() - datetime.timedelta(days=days)
deleted = 0
for entry in listing(root, False):
    if entry[".tag"] != "folder":
        continue
    files = [f for f in listing(entry["path_lower"], True) if f[".tag"] == "file"]
    if not files or not all(".sql" in f["name"] for f in files):
        continue
    newest = max(datetime.datetime.strptime(f["server_modified"], "%Y-%m-%dT%H:%M:%SZ") for f in files)
    if newest < cutoff:
        api("files/delete_v2", {"path": entry["path_lower"]})
        print("deleted " + entry["path_display"])
        deleted += 1
print("retention: removed %d folder(s) older than %d days" % (deleted, days))
PY
  rc=$?
  while IFS= read -r line; do sqlsafe_info "[dropbox] $line"; done <"$out"
  return $rc
}

# --- OAuth helpers (used by `sqlsafe dropbox-auth`) ---

sqlsafe_dropbox_authorize_url() {
  printf 'https://www.dropbox.com/oauth2/authorize?client_id=%s&response_type=code&token_access_type=offline' \
    "$SQLSAFE_DROPBOX_APP_KEY"
}

# sqlsafe_dropbox_exchange_code CODE - prints the refresh token
sqlsafe_dropbox_exchange_code() {
  local resp rt
  resp=$(curl -sS --max-time 60 "$SQLSAFE__DBX_OAUTH" -K <(
    printf 'user = %s\n' "$(sqlsafe__curl_quote "$SQLSAFE_DROPBOX_APP_KEY:$SQLSAFE_DROPBOX_APP_SECRET")"
    printf 'data = %s\n' "$(sqlsafe__curl_quote "grant_type=authorization_code&code=$1")"
  ) 2>&1)
  rt=$(printf '%s' "$resp" | sed -n 's/.*"refresh_token": *"\([^"]*\)".*/\1/p')
  if [ -z "$rt" ]; then
    sqlsafe_error "dropbox: code exchange failed: $(printf '%s' "$resp" | sed 's/"access_token": *"[^"]*"/"access_token":"***"/' | head -c 300)"
    return 1
  fi
  printf '%s' "$rt"
}
