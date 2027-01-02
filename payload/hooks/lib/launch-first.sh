#!/usr/bin/env bash

QUICK_SUITE_SECONDS=15
FAILED_LATELY="${TIMINGS:+$TIMINGS/.failed-lately}"
FAILED_LATELY_DAYS=14
FAILED_LATELY_PER_SUITE=10
FAILED_OFTEN=2
FAILED_OFTEN_LONG_MAX=10
_failed_lately=""

launch_first_unread(){
  echo "run-all-tests: the record of the suites that failed lately, $FAILED_LATELY, could not be read, so this run launches every suite longest first." >&2
  return 1
}
launch_first_read(){
  local listed counts
  _failed_lately=""
  [ -n "$FAILED_LATELY" ] || return 0
  [ -e "$FAILED_LATELY" ] || [ -L "$FAILED_LATELY" ] || return 0
  [ -d "$FAILED_LATELY" ] && listed="$(ls "$FAILED_LATELY" 2>/dev/null)" || { launch_first_unread; return 1; }
  counts="$(printf '%s\n' "$listed" | awk -v now="$(run_now)" -v days="$FAILED_LATELY_DAYS" '
    /^[0-9]+\.[0-9]+\../ {
      at = $0; sub(/\..*/, "", at)
      if (at + 0 <= now - days * 86400 || at + 0 > now + 0) next
      sub(/^[0-9]+\.[0-9]+\./, ""); n[$0]++
    }
    END { for (k in n) printf "%s\t%d\n", k, n[k] }')" || { launch_first_unread; return 1; }
  _failed_lately=$'\n'"$counts"$'\n'
}

launch_first_counts(){
  local have sec size idx suite n
  while IFS=$'\t' read -r have sec size idx suite; do
    n=0
    suite_key_set "$suite"
    case "$_failed_lately" in
      *$'\n'"${_key:-/}"$'\t'*) n="${_failed_lately#*$'\n'"$_key"$'\t'}"; n="${n%%$'\n'*}" ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "$have" "$sec" "$size" "$idx" "$suite"
  done
}
launch_first_sort(){
  local rows sorted
  rows="$(cat)"
  sorted="$(printf '%s\n' "$rows" | launch_first_counts | awk -F'\t' -v OFS='\t' -v lanes="$1" -v quick="$QUICK_SUITE_SECONDS" -v often="$FAILED_OFTEN" -v most="$FAILED_OFTEN_LONG_MAX" '
    {
      fails[NR] = $1 + 0; sec[NR] = $3 + 0; row[NR] = $2 OFS $3 OFS $4 OFS $5 OFS $6; group[NR] = 4
      if ($2 != 1) next
      if (NR == 1 && lanes > 1) group[NR] = 0
      else if (sec[NR] <= quick) group[NR] = fails[NR] ? 1 : 3
      else if (fails[NR] >= often) long[NR] = 1
    }
    END {
      for (taken = 0; taken < most; taken++) {
        best = 0
        for (i = 1; i <= NR; i++)
          if ((i in long) && (!best || fails[i] > fails[best] || (fails[i] == fails[best] && sec[i] < sec[best]))) best = i
        if (!best) break
        group[best] = 2; delete long[best]
      }
      for (i = 1; i <= NR; i++) {
        early = group[i] >= 1 && group[i] <= 3
        print group[i], (early ? -fails[i] : 0), (early ? sec[i] : 0), i, row[i]
      }
    }' | sort -t "$(printf '\t')" -k1,1n -k2,2n -k3,3n -k4,4n | cut -f5-)"
  if [ "$(printf '%s\n' "$rows" | LC_ALL=C sort)" != "$(printf '%s\n' "$sorted" | LC_ALL=C sort)" ]; then
    echo "run-all-tests: the quick suites could not be put first without losing one, so this run launches every suite longest first." >&2
    return 1
  fi
  printf '%s\n' "$sorted"
}

launch_first_record(){
  local suite now lost=0 drop
  [ -n "$FAILED_LATELY" ] || return 0
  now="$(run_now)"
  for suite in "$@"; do
    suite_key_set "$suite"
    [ -n "$_key" ] || continue
    { mkdir -p "$FAILED_LATELY" && : > "$FAILED_LATELY/$now.$$.$_key"; } 2>/dev/null || lost=$((lost + 1))
  done
  [ "$lost" -eq 0 ] || echo "run-all-tests: $lost suite failure(s) could not be recorded in $FAILED_LATELY, so the next run will not start those suites early for them." >&2
  [ -d "$FAILED_LATELY" ] || return 0
  ls "$FAILED_LATELY" 2>/dev/null | sort -t . -k1,1nr | awk -v now="$now" -v days="$FAILED_LATELY_DAYS" -v most="$FAILED_LATELY_PER_SUITE" '
    /^[0-9]+\.[0-9]+\../ {
      at = $0; sub(/\..*/, "", at)
      key = $0; sub(/^[0-9]+\.[0-9]+\./, "", key)
      if (at + 0 <= now - days * 86400 || ++n[key] > most) print
    }' | while IFS= read -r drop; do rm -f "$FAILED_LATELY/$drop" 2>/dev/null; done
  return 0
}
