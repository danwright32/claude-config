#!/usr/bin/env bash

os_clock__whole(){ case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; return 0; }

os_clock_now(){
  local boot="" up="" idle="" line proc="${OS_CLOCK_PROC:-/proc}"
  if [ -n "${OS_CLOCK_NOW+set}" ]; then
    os_clock__whole "${OS_CLOCK_NOW%%.*}" || return 1
    printf '%s\n' "${OS_CLOCK_NOW%%.*}"
    return 0
  fi
  if [ -r "$proc/uptime" ] && [ -r "$proc/stat" ]; then
    while read -r line; do
      case "$line" in "btime "*) boot="${line#btime }"; break ;; esac
    done < "$proc/stat" 2>/dev/null
    read -r up idle < "$proc/uptime" 2>/dev/null
    up="${up%%.*}"
    os_clock__whole "$boot" || return 1
    os_clock__whole "$up" || return 1
    printf '%s\n' "$(( boot + up ))"
    return 0
  fi
  line="$(date +%s 2>/dev/null)"
  os_clock__whole "$line" || return 1
  printf '%s\n' "$line"
}

os_clock_ahead(){
  local wall="${1:-}" system gap proc="${OS_CLOCK_PROC:-/proc}"
  if [ -n "${OS_CLOCK_NOW+set}" ]; then
    [ -n "$wall" ] || wall="$(date +%s 2>/dev/null)"
  elif [ -r "$proc/uptime" ] && [ -r "$proc/stat" ]; then
    wall="$(date +%s 2>/dev/null)"
  else
    printf '0\n'
    return 0
  fi
  system="$(os_clock_now)" || return 1
  os_clock__whole "$wall" || return 1
  gap=$(( wall - system ))
  [ "${gap#-}" -ge 2 ] || gap=0
  printf '%s\n' "$gap"
}

os_clock_on_wall(){
  local ahead
  os_clock__whole "${1:-}" || return 1
  ahead="$(os_clock_ahead "${2:-}")" || return 1
  printf '%s\n' "$(( $1 + ahead ))"
}

os_clock_lstart(){
  local words text epoch
  [[ "${1:-}" == *[![:space:]]* ]] || return 1
  read -r -a words <<< "$1"
  text="${words[*]}"
  epoch="$(LC_ALL=C date -j -f '%a %b %d %T %Y' "$text" +%s 2>/dev/null || LC_ALL=C date -d "$text" +%s 2>/dev/null)"
  os_clock__whole "$epoch" || return 1
  printf '%s\n' "$epoch"
}

os_clock_awake_since(){
  local since
  since="$({ sysctl -n kern.waketime kern.boottime 2>/dev/null || true; } \
    | sed -n 's/^[^0-9]*sec *= *\([0-9][0-9]*\).*/\1/p' | sort -n | awk 'END { if (NR) print }')"
  [ -n "$since" ] || return 0
  os_clock_on_wall "$since" "${1:-}"
}
