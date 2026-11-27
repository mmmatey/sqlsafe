# shellcheck shell=bash
# Notifier: webhook (Slack, Discord, Microsoft Teams, ntfy, or any JSON endpoint)
#   SQLSAFE_WEBHOOK_URL      endpoint URL
#   SQLSAFE_WEBHOOK_FORMAT   json (default) | slack | discord | teams

sqlsafe_notify_webhook_validate() {
  local rc=0
  sqlsafe_require_cmd curl || rc=1
  [ -n "${SQLSAFE_WEBHOOK_URL:-}" ] || { sqlsafe_error "notifier 'webhook' needs SQLSAFE_WEBHOOK_URL"; rc=1; }
  case $SQLSAFE_WEBHOOK_FORMAT in
    json | slack | discord | teams) ;;
    *) sqlsafe_error "SQLSAFE_WEBHOOK_FORMAT must be json, slack, discord or teams"; rc=1 ;;
  esac
  return $rc
}

# sqlsafe_webhook_payload STATUS SUBJECT BODY
sqlsafe_webhook_payload() {
  local status=$1 subject=$2 body=$3 text
  case $SQLSAFE_WEBHOOK_FORMAT in
    slack | teams)
      text="*$subject*"$'\n```\n'"${body:0:3000}"$'\n```'
      printf '{"text":"%s"}' "$(sqlsafe_json_escape "$text")"
      ;;
    discord)
      text="**$subject**"$'\n```\n'"${body:0:1700}"$'\n```'
      printf '{"content":"%s"}' "$(sqlsafe_json_escape "$text")"
      ;;
    *)
      printf '{"status":"%s","name":"%s","folder":"%s","label":"%s","size_bytes":%s,"subject":"%s","body":"%s"}' \
        "$status" "$(sqlsafe_json_escape "$SQLSAFE_NAME")" \
        "$(sqlsafe_json_escape "${SQLSAFE_RESULT_FOLDER:-}")" \
        "$(sqlsafe_json_escape "${SQLSAFE_RESULT_LABEL:-}")" \
        "${SQLSAFE_RESULT_SIZE:-0}" \
        "$(sqlsafe_json_escape "$subject")" "$(sqlsafe_json_escape "$body")"
      ;;
  esac
}

sqlsafe_notify_webhook_send() {
  local err
  if ! err=$(sqlsafe_webhook_payload "$1" "$2" "$3" |
    curl -sS -f --max-time 30 -H 'Content-Type: application/json' --data-binary @- "$SQLSAFE_WEBHOOK_URL" 2>&1); then
    sqlsafe_warn "webhook: $(printf '%s' "$err" | head -c 200)"
    return 1
  fi
}
