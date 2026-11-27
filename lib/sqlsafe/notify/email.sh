# shellcheck shell=bash
# Notifier: email via SMTP (curl, no mail server needed)
#   SQLSAFE_SMTP_URL        smtps://smtp.gmail.com:465  or  smtp://smtp.example.com:587
#   SQLSAFE_SMTP_USER       SMTP login (optional for open relays)
#   SQLSAFE_SMTP_PASSWORD   SMTP password / app password
#   SQLSAFE_SMTP_TLS        required (default) | try | none
#   SQLSAFE_MAIL_FROM       sender address (default: SQLSAFE_SMTP_USER)
#   SQLSAFE_MAIL_FROM_NAME  sender display name (default: sqlsafe)
#   SQLSAFE_MAIL_TO         recipient(s), comma separated

sqlsafe_notify_email_validate() {
  local rc=0
  sqlsafe_require_cmd curl base64 || rc=1
  [ -n "${SQLSAFE_SMTP_URL:-}" ] || { sqlsafe_error "notifier 'email' needs SQLSAFE_SMTP_URL"; rc=1; }
  [ -n "${SQLSAFE_MAIL_TO:-}" ] || { sqlsafe_error "notifier 'email' needs SQLSAFE_MAIL_TO"; rc=1; }
  [ -n "${SQLSAFE_MAIL_FROM:-}" ] || { sqlsafe_error "notifier 'email' needs SQLSAFE_MAIL_FROM or SQLSAFE_SMTP_USER"; rc=1; }
  case $SQLSAFE_SMTP_TLS in
    required | try | none) ;;
    *) sqlsafe_error "SQLSAFE_SMTP_TLS must be required, try or none"; rc=1 ;;
  esac
  return $rc
}

# RFC 2047 encoded-word, so UTF-8 subjects (emoji) display correctly
sqlsafe__mime_header() {
  printf '=?UTF-8?B?%s?=' "$(printf '%s' "$1" | base64 | tr -d '\n')"
}

# sqlsafe_notify_email_send STATUS SUBJECT BODY
sqlsafe_notify_email_send() {
  local subject=$2 body=$3 r rcpts=() to_list=() tls=() err
  for r in ${SQLSAFE_MAIL_TO//,/ }; do
    rcpts+=(--mail-rcpt "$r")
    to_list+=("$r")
  done
  case $SQLSAFE_SMTP_TLS in
    required) tls=(--ssl-reqd) ;;
    try) tls=(--ssl) ;;
  esac

  local msg
  msg=$(
    printf 'From: %s <%s>\n' "$(sqlsafe__mime_header "$SQLSAFE_MAIL_FROM_NAME")" "$SQLSAFE_MAIL_FROM"
    printf 'To: %s\n' "$(IFS=,; printf '%s' "${to_list[*]}" | sed 's/,/, /g')"
    printf 'Subject: %s\n' "$(sqlsafe__mime_header "$subject")"
    printf 'Date: %s\n' "$(date -R)"
    printf 'Message-ID: <%s.%s.%s@%s>\n' "$(date +%s)" "$$" "$RANDOM" "sqlsafe.${SQLSAFE_NAME//[^A-Za-z0-9.-]/-}"
    printf 'MIME-Version: 1.0\n'
    printf 'Content-Type: text/plain; charset=UTF-8\n'
    printf 'Content-Transfer-Encoding: 8bit\n'
    printf 'X-Mailer: sqlsafe %s\n\n' "$SQLSAFE_VERSION"
    printf '%s\n' "$body"
  )

  if [ -n "${SQLSAFE_SMTP_USER:-}" ]; then
    err=$(printf '%s' "$msg" | curl -sS --max-time 60 --crlf "${tls[@]}" --url "$SQLSAFE_SMTP_URL" \
      -K <(printf 'user = %s\n' "$(sqlsafe__curl_quote "$SQLSAFE_SMTP_USER:${SQLSAFE_SMTP_PASSWORD:-}")") \
      --mail-from "$SQLSAFE_MAIL_FROM" "${rcpts[@]}" --upload-file - 2>&1)
  else
    err=$(printf '%s' "$msg" | curl -sS --max-time 60 --crlf "${tls[@]}" --url "$SQLSAFE_SMTP_URL" \
      --mail-from "$SQLSAFE_MAIL_FROM" "${rcpts[@]}" --upload-file - 2>&1)
  fi
  local rc=$?
  [ $rc -eq 0 ] || sqlsafe_warn "email: curl exit $rc: $(printf '%s' "$err" | head -c 200)"
  return $rc
}
