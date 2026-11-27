# shellcheck shell=bash
# Backup folder naming.
#
# SQLSAFE_FOLDER_FORMAT tokens:
#   {date}      date formatted with SQLSAFE_DATE_FORMAT (default %d.%m.%Y)
#   {slot}      1-based slot of the day, from SQLSAFE_SLOT_HOURS (default "12": before noon = 1, after = 2)
#   {time}      HH-MM
#   {datetime}  YYYYMMDD-HHMMSS
#   {host}      SQLSAFE_NAME

# sqlsafe_slot [HOUR] - slot number for an hour (default: now)
sqlsafe_slot() {
  local hour=${1:-$(sqlsafe__date +%H)} b n=1
  hour=$((10#$hour))
  for b in $SQLSAFE_SLOT_HOURS; do
    [ "$hour" -ge "$((10#$b))" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}

# sqlsafe_slot_name SLOT - human name from SQLSAFE_SLOT_NAMES, or "slot N"
sqlsafe_slot_name() {
  local want=$1 i=1 name
  for name in $SQLSAFE_SLOT_NAMES; do
    if [ "$i" = "$want" ]; then
      printf '%s' "$name"
      return
    fi
    i=$((i + 1))
  done
  printf 'slot %s' "$want"
}

sqlsafe_folder_name() {
  local f=$SQLSAFE_FOLDER_FORMAT
  local t_date='{date}' t_slot='{slot}' t_time='{time}' t_dt='{datetime}' t_host='{host}'
  f=${f//"$t_date"/$(sqlsafe__date +"$SQLSAFE_DATE_FORMAT")}
  f=${f//"$t_slot"/$(sqlsafe_slot "$(sqlsafe__date +%H)")}
  f=${f//"$t_time"/$(sqlsafe__date +%H-%M)}
  f=${f//"$t_dt"/$(sqlsafe__date +%Y%m%d-%H%M%S)}
  f=${f//"$t_host"/${SQLSAFE_NAME//\//_}}
  printf '%s' "$f"
}

# Label used in notifications, e.g. "27.11.2026 morning"
sqlsafe_run_label() {
  printf '%s %s' "$(sqlsafe__date +"$SQLSAFE_DATE_FORMAT")" "$(sqlsafe_slot_name "$(sqlsafe_slot "$(sqlsafe__date +%H)")")"
}
