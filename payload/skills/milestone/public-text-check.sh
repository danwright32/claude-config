#!/usr/bin/env bash

case "${BASH_SOURCE[0]}" in */*) PTC_HERE="${BASH_SOURCE[0]%/*}" ;; *) PTC_HERE=. ;; esac
PTC_GATE="$(cd "$PTC_HERE" && pwd)/../../hooks/work_names_publish_gate.py"
PTC_NAMED_EXIT=13
PTC_UNCHECKED_EXIT=14
PTC_PART_LINE='^[^:]+:[0-9]+: .+$'

ptc_text() {
  printf '%s\0%s\0' "$1" "$2"
}

ptc_digest() {
  printf '%s\0' "$@" | python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())'
}

ptc_judge() {
  local repo="$1" texts="$2" err out rc line
  ptc_parts=""
  ptc_why=""
  if ! err="$(mktemp)"; then
    ptc_why="mktemp made no file to hold what the check said"
    return "$PTC_UNCHECKED_EXIT"
  fi
  out="$(python3 -B "$PTC_GATE" --plan-text "$repo" <"$texts" 2>"$err")"
  rc=$?
  ptc_why="$(tr '\n' ' ' <"$err" | cut -c1-600)"
  rm -f "$err"
  if [[ "$rc" -eq 0 ]]; then
    case "$out" in
      PLAN-TEXT-NOT-JUDGED|"PLAN-TEXT-CLEAN "*) return 0 ;;
    esac
    ptc_why="$PTC_GATE exited 0 without saying the text was checked${ptc_why:+: $ptc_why}"
    return "$PTC_UNCHECKED_EXIT"
  fi
  if [[ "$rc" -eq 1 && -n "$out" ]]; then
    while IFS= read -r line; do
      if [[ ! "$line" =~ $PTC_PART_LINE ]]; then
        ptc_why="$PTC_GATE exited 1 and its answer is not a list of parts${ptc_why:+: $ptc_why}"
        return "$PTC_UNCHECKED_EXIT"
      fi
    done <<<"$out"
    ptc_parts="$out"
    return "$PTC_NAMED_EXIT"
  fi
  [[ -n "$ptc_why" ]] || ptc_why="$PTC_GATE exited $rc and said nothing"
  return "$PTC_UNCHECKED_EXIT"
}

ptc_say() {
  local repo="$1" verdict="$2" line rest
  if [[ "$verdict" -eq "$PTC_NAMED_EXIT" ]]; then
    echo "WORK-NAME-IN-PUBLIC-TEXT text written to $repo is judged as public text, and this text names a work organization or repository. Each place is listed without the name:" >&2
    while IFS= read -r line; do
      rest="${line#*:}"
      echo "  ${line%%:*}, line ${rest%%:*}: ${rest#*: }" >&2
    done <<<"$ptc_parts"
    echo "Reword each one without the name (say \"a work repository\"), then run this again." >&2
    return 0
  fi
  echo "WORK-NAME-CHECK-DID-NOT-RUN whether this text names a work organization or repository could not be checked, so nothing is written to $repo. No name was found, because none was looked for." >&2
  echo "What stopped the check: ${ptc_why%"${ptc_why##*[![:space:]]}"}" >&2
  echo "Run this again once that is put right. A check that did not run is not one that found nothing." >&2
}

ptc_check() {
  local verdict
  ptc_judge "$1" "$2"
  verdict=$?
  [[ "$verdict" -eq 0 ]] && return 0
  ptc_say "$1" "$verdict"
  return "$verdict"
}
