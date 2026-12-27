#!/usr/bin/env bash

case "${BASH_SOURCE[0]}" in */*) PTC_HERE="${BASH_SOURCE[0]%/*}" ;; *) PTC_HERE=. ;; esac
PTC_GATE="$(cd "$PTC_HERE" && pwd)/../../hooks/work_names_publish_gate.py"
PTC_NAMED_EXIT=13
PTC_UNCHECKED_EXIT=14
PTC_PART_LINE='^[^:]+:[0-9]+: .+$'
PTC_CLEAN_COUNT='^PLAN-TEXT-CLEAN ([0-9]+)$'
ptc_file=""
ptc_meant=0
ptc_lost=""

ptc_open() {
  ptc_meant=0
  ptc_lost=""
  if ! ptc_file="$(mktemp)"; then
    ptc_file=""
    ptc_lost="mktemp made no file to hand the text to the check"
    return 1
  fi
}

ptc_close() {
  [[ -n "$ptc_file" ]] && rm -f "$ptc_file"
  ptc_file=""
}

ptc_unread() {
  [[ -n "$ptc_lost" ]] || ptc_lost="$1 could not be read, so it was never handed to the check"
}

ptc_text() {
  ptc_meant=$((ptc_meant + 1))
  [[ -z "$ptc_lost" ]] || return 1
  if [[ -z "$ptc_file" ]]; then
    ptc_lost="there is no file to hand $1 to the check in"
    return 1
  fi
  if ! printf '%s\0%s\0' "$1" "$2" >>"$ptc_file"; then
    ptc_lost="$1 could not be written to the file the check reads"
    return 1
  fi
}

ptc_digest() {
  printf '%s\0' "$@" | python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())'
}

ptc_judge() {
  local repo="$1" err out rc line
  ptc_parts=""
  ptc_why=""
  if [[ -n "$ptc_lost" ]]; then
    ptc_why="$ptc_lost"
    return "$PTC_UNCHECKED_EXIT"
  fi
  if [[ -z "$ptc_file" || "$ptc_meant" -lt 1 ]]; then
    ptc_why="no text was handed to the check"
    return "$PTC_UNCHECKED_EXIT"
  fi
  if ! err="$(mktemp)"; then
    ptc_why="mktemp made no file to hold what the check said"
    return "$PTC_UNCHECKED_EXIT"
  fi
  out="$(python3 -B "$PTC_GATE" --plan-text "$repo" <"$ptc_file" 2>"$err")"
  rc=$?
  ptc_why="$(tr '\n' ' ' <"$err" | cut -c1-600)"
  rm -f "$err"
  if [[ "$rc" -eq 0 ]]; then
    [[ "$out" == PLAN-TEXT-NOT-JUDGED ]] && return 0
    if [[ "$out" =~ $PTC_CLEAN_COUNT ]]; then
      [[ "${BASH_REMATCH[1]}" -eq "$ptc_meant" ]] && return 0
      ptc_why="the check judged ${BASH_REMATCH[1]} of the $ptc_meant texts handed to it, so the file it reads was cut short"
      return "$PTC_UNCHECKED_EXIT"
    fi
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
  ptc_judge "$1"
  verdict=$?
  [[ "$verdict" -eq 0 ]] && return 0
  ptc_say "$1" "$verdict"
  return "$verdict"
}
