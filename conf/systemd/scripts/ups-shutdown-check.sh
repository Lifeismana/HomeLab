#!/usr/bin/bash
set -eu

get_status() {
  { exec 3<>/dev/tcp/127.0.0.1/3493; } 2>/dev/null || return 1
  printf 'GET VAR eaton ups.status\nLOGOUT\n' >&3 2>/dev/null || {
    exec 3>&-
    return 1
  }
  local line=""
  read -r -t 5 line <&3 || {
    exec 3>&-
    return 1
  }
  exec 3>&-
  line="${line%$'\r'}"
  case "$line" in
    'VAR eaton ups.status "'*'"')
      line="${line#VAR eaton ups.status \"}"
      printf '%s\n' "${line%\"}"
      return 0
      ;;
  esac
  return 1
}

is_critical() {
  local s=" $1 "
  case "$s" in
    *" FSD "*) return 0 ;;
    *" OB "*)
      case "$s" in
        *" LB "*) return 0 ;;
      esac
      ;;
  esac
  return 1
}

while true; do
  if /usr/bin/systemctl is-active --quiet nut-upsd.service; then
    if status="$(get_status)" && is_critical "$status"; then
      sleep 5
      if status="$(get_status)" && is_critical "$status"; then
        echo "<2>Critical UPS status ($status); powering off host"
        exec /usr/bin/systemctl poweroff
      fi
    fi
  fi
  sleep 30
done
