#!/usr/bin/env bash
# shifted-clock.sh: run every suite with the clock moved, and say which suites are tied to the real
# date (claude-config#4987). The nightly .github/workflows/shifted-clock.yml runs it twice, a year
# ahead and a day behind, so a test that only passes while the real date stays near a date it pinned
# fails on the night it merges, not on the day the date moves off it (#4985).
#
#   shifted-clock.sh build <folder>   build the pinned libfaketime into <folder> and print the path
#                                     of its preload library on stdout, nothing else
#   shifted-clock.sh run              the probe, then every suite at the shift, then each failed
#                                     suite again at the real clock; needs CLOCK_SHIFT (libfaketime's
#                                     FAKETIME, as +365d or -1d), CLOCK_SHIFT_SECONDS (the same shift
#                                     in seconds) and FAKETIME_LIB (the library build printed)
#   shifted-clock.sh read             what each clock reads, `<class> <name> <value> <expected>` a
#                                     line, run inside the shift with CLOCK_SHIFT_SECONDS set
#   shifted-clock.sh judge            those lines on stdin, judged; exit 0 when every core clock moved
#
# Why the library is built, not installed: Ubuntu's package (0.9.10) shifts `date` but not the
# file times python, find and perl read, so a file written a moment ago read as a year old and
# hundreds of suites failed on the harness, not on a date (measured in a Linux VM, 2026-12-11).
# 0.9.14 shifts every stat entry point glibc has, and with FAKE_UTIME=1 a time set with touch -d
# reads back as set. What it still cannot reach is a known gap the probe measures and names: node's
# fs.stat (libuv calls the kernel directly) and bash's own EPOCHSECONDS and printf %(%s)T.
#
# The monotonic clock is left real (FAKETIME_DONT_FAKE_MONOTONIC=1): timeouts, sleeps and the suites'
# own deadlines measure durations, and a year added to them changes nothing a test means.
#
# Exit codes: 0 every suite passed at the shift; 1 a suite failed, the probe found a clock not
# shifted, or the build failed; 2 bad arguments.
# Seams, for tests/test-shifted-clock.sh: SHIFTED_CLOCK_ROOT (the repository), SHIFTED_CLOCK_RUNNER
# (in place of run-all-tests.sh), SHIFTED_CLOCK_READER (a script printing the readings).
set -uo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/$(basename "${BASH_SOURCE[0]:-$0}")"
ROOT="${SHIFTED_CLOCK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)}"

# v0.9.14, by commit, so what is built cannot change under the tag.
LIBFAKETIME_REPO="https://github.com/wolfcw/libfaketime"
LIBFAKETIME_COMMIT="c88b79b4e9cc1c94294037b4677b69185861c2a1"
# How far a reading may sit from where the shift puts it: the readings are taken one after another,
# each starting an interpreter, and a busy runner can take seconds over each.
TOLERANCE=120
# The most failed suites run again at the real clock. Past it the rest are named as not run again,
# so a harness fault failing hundreds cannot hold the job to its timeout.
MAX_RERUNS=25

say(){ echo "shifted-clock: $*" >&2; }

whole(){ [[ "$1" =~ ^-?[0-9]+$ ]]; }

label(){   # label <seconds> -> how far the clock was moved, in words
  case "$1" in
    31536000) echo "a year ahead" ;;
    -86400) echo "a day behind" ;;
    -*) echo "${1#-} seconds behind" ;;
    *) echo "$1 seconds ahead" ;;
  esac
}

build(){
  local dir="${1:-}"
  [ -n "$dir" ] || { say "usage: shifted-clock.sh build <folder>"; return 2; }
  if [ ! -f "$dir/src/libfaketime.so.1" ]; then
    mkdir -p "$dir" || return 1
    git -C "$dir" init -q && git -C "$dir" fetch -q --depth 1 "$LIBFAKETIME_REPO" "$LIBFAKETIME_COMMIT" \
      && git -C "$dir" checkout -q FETCH_HEAD || { say "could not fetch libfaketime at $LIBFAKETIME_COMMIT"; return 1; }
    make -C "$dir/src" all >&2 || { say "libfaketime at $LIBFAKETIME_COMMIT did not build"; return 1; }
  fi
  [ -f "$dir/src/libfaketime.so.1" ] || { say "the build left no $dir/src/libfaketime.so.1"; return 1; }
  printf '%s\n' "$dir/src/libfaketime.so.1"
}

# Every clock a suite reads, each with where the shift should put it. The real time is read by a
# date the preload is taken off, never by the clocks being judged (L345).
read_clocks(){
  local shift_s="${CLOCK_SHIFT_SECONDS:-}" real exp d set=1800000000
  whole "$shift_s" || { say "read needs CLOCK_SHIFT_SECONDS, a whole number of seconds"; return 2; }
  real="$(env -u LD_PRELOAD -u FAKETIME date +%s)"
  exp=$((real + shift_s))
  d="$(mktemp -d "${TMPDIR:-/tmp}/shifted-clock-read.XXXXXXXX")" || return 1
  emit(){ printf '%s %s %s %s\n' "$1" "$2" "${3:-unread}" "$4"; }
  emit core date "$(date +%s)" "$exp"
  emit core python "$(python3 -c 'import time; print(int(time.time()))' 2>/dev/null)" "$exp"
  emit core python-datetime "$(python3 -c 'import datetime; print(int(datetime.datetime.now().timestamp()))' 2>/dev/null)" "$exp"
  emit core node "$(node -e 'console.log(Math.floor(Date.now() / 1000))' 2>/dev/null)" "$exp"
  emit core perl "$(perl -e 'print time' 2>/dev/null)" "$exp"
  emit core jq "$(jq -n 'now | floor' 2>/dev/null)" "$exp"
  git -C "$d" init -q 2>/dev/null && git -C "$d" -c user.name=probe -c user.email=probe@example.invalid commit -q --allow-empty -m probe 2>/dev/null
  emit core git-commit "$(git -C "$d" log -1 --format=%ct 2>/dev/null)" "$exp"
  : > "$d/new"
  emit core file-time-stat "$(stat -c %Y "$d/new" 2>/dev/null)" "$exp"
  emit core file-time-python "$(python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$d/new" 2>/dev/null)" "$exp"
  emit core file-time-perl "$(perl -e 'print((stat($ARGV[0]))[9])' "$d/new" 2>/dev/null)" "$exp"
  if [ -n "$(find "$d" -maxdepth 1 -name new -newermt "@$((exp - TOLERANCE))" 2>/dev/null)" ]; then
    emit core file-time-find "$exp" "$exp"
  else
    emit core file-time-find "$real" "$exp"
  fi
  touch -d "@$set" "$d/set" 2>/dev/null
  emit core file-time-set "$(python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$d/set" 2>/dev/null)" "$set"
  emit gap node-file-time "$(node -e 'console.log(Math.floor(require("fs").statSync(process.argv[1]).mtimeMs / 1000))' "$d/new" 2>/dev/null)" "$exp"
  emit gap bash-epochseconds "${EPOCHSECONDS:-unread}" "$exp"
  rm -rf "$d"
}

judge(){
  local class name value expected cores=0 bad=0 off
  while read -r class name value expected; do
    [ -n "${class:-}" ] || continue
    if ! whole "${value:-}" || ! whole "${expected:-}"; then
      echo "NOT SHIFTED: $name read '${value:-}', which is not a time"
      [ "$class" = core ] && { bad=$((bad + 1)); cores=$((cores + 1)); }
      continue
    fi
    off=$((value - expected)); off=${off#-}
    if [ "$class" = core ]; then
      cores=$((cores + 1))
      if [ "$off" -le "$TOLERANCE" ]; then
        echo "shifted: $name read $value"
      else
        echo "NOT SHIFTED: $name read $value, the shift puts it at $expected"
        bad=$((bad + 1))
      fi
    elif [ "$off" -le "$TOLERANCE" ]; then
      echo "shifted: $name read $value, so this known gap is closed"
    else
      echo "not shifted, a known gap: $name read $value, the shift puts it at $expected. A suite comparing it with a shifted clock can fail here and not on any real date."
    fi
  done
  if [ "$cores" -eq 0 ]; then
    echo "no clock was read, so nothing says the shift took"
    return 1
  fi
  [ "$bad" -eq 0 ]
}

summary(){   # summary <line>: to the job's summary page when there is one, and to the log
  printf '%s\n' "$1"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '%s\n' "$1" >> "$GITHUB_STEP_SUMMARY"
}

run(){
  local shift="${CLOCK_SHIFT:-}" shift_s="${CLOCK_SHIFT_SECONDS:-}" lib="${FAKETIME_LIB:-}"
  [ -n "$shift" ] || { say "run needs CLOCK_SHIFT, the shift in libfaketime's words (+365d, -1d)"; return 2; }
  whole "$shift_s" || { say "run needs CLOCK_SHIFT_SECONDS, the same shift as a whole number of seconds, and got '$shift_s'"; return 2; }
  [ -f "$lib" ] || { say "run needs FAKETIME_LIB, the preload library build printed, and '$lib' is not a file"; return 2; }
  local words; words="$(label "$shift_s")"
  local shifted=(env LD_PRELOAD="$lib" FAKETIME="$shift" FAKETIME_DONT_FAKE_MONOTONIC=1 FAKE_UTIME=1 CLOCK_SHIFT_SECONDS="$shift_s")
  # The job's start was read on the real clock; the runner counts its deadline from it on the
  # shifted one, so it is moved by the same shift.
  if whole "${HOOK_TESTS_JOB_STARTED:-}"; then
    shifted+=(HOOK_TESTS_JOB_STARTED="$((HOOK_TESTS_JOB_STARTED + shift_s))")
  fi
  local real_clock=(env -u LD_PRELOAD -u FAKETIME -u FAKETIME_DONT_FAKE_MONOTONIC -u FAKE_UTIME)

  summary "### Suites with the clock $words (FAKETIME=$shift)"
  summary ""
  local readings verdict
  if [ -n "${SHIFTED_CLOCK_READER:-}" ]; then
    readings="$("${shifted[@]}" bash "$SHIFTED_CLOCK_READER")"
  else
    readings="$("${shifted[@]}" bash "$SELF" read)"
  fi
  if ! verdict="$(printf '%s\n' "$readings" | judge)"; then
    summary "The shift did not reach every clock the suites read, so no suite was run: a pass would have measured nothing."
    summary ""
    summary "$(printf '%s\n' "$verdict" | sed 's/^/- /')"
    say "the shift did not reach every clock the suites read"
    return 1
  fi
  printf '%s\n' "$verdict"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '%s\n' "$verdict" | grep '^not shifted' | sed 's/^/- /' >> "$GITHUB_STEP_SUMMARY"

  local log; log="$(mktemp "${TMPDIR:-/tmp}/shifted-clock-run.XXXXXXXX")" || return 1
  local runner="${SHIFTED_CLOCK_RUNNER:-$ROOT/payload/hooks/run-all-tests.sh}" rc
  (cd "$ROOT" && "${shifted[@]}" bash "$runner") 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -eq 0 ]; then
    summary "Every suite passed with the clock $words."
    rm -f "$log"
    return 0
  fi

  local names
  names="$(sed -n -e 's/^[0-9][0-9]* of [0-9][0-9]* SUITES FAILED://p' -e 's/^and [0-9][0-9]* SUITE(S) WERE UNMEASURED://p' \
    -e 's/^NO SUITE FAILED, but [0-9][0-9]* of [0-9][0-9]* SUITES WERE UNMEASURED://p' "$log" | tr ' ' '\n' | grep . | sort -u)"
  rm -f "$log"
  if [ -z "$names" ]; then
    summary "The suites exited $rc and named no failed suite, so which ones failed with the clock $words is not known. The log above says where the run stopped."
    return 1
  fi

  summary "Each suite that failed with the clock $words, run again at the real clock:"
  summary ""
  local name path n=0 out_rc
  local tracked; tracked="$(git -C "$ROOT" ls-files 2>/dev/null)"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    local paths; paths="$(printf '%s\n' "$tracked" | grep -E "(^|/)${name//./\\.}\$")"
    if [ -z "$paths" ]; then
      summary "- $name: failed with the clock $words, and no tracked file has that name, so it was not run again"
      continue
    fi
    while IFS= read -r path; do
      n=$((n + 1))
      if [ "$n" -gt "$MAX_RERUNS" ]; then
        summary "- $name ($path): failed with the clock $words, and was not run again, past the first $MAX_RERUNS"
        continue
      fi
      (cd "$ROOT" && "${real_clock[@]}" bash "$path") > /dev/null 2>&1
      out_rc=$?
      if [ "$out_rc" -eq 0 ]; then
        summary "- $name ($path): fails with the clock $words and passes at the real clock, so it is tied to the date"
      else
        summary "- $name ($path): fails at the real clock too, so this run says nothing about its clock (it exited $out_rc)"
      fi
    done <<< "$paths"
  done <<< "$names"
  return 1
}

case "${1:-}" in
  build) shift; build "$@" ;;
  read) read_clocks ;;
  judge) judge ;;
  run) run ;;
  *) say "usage: shifted-clock.sh build <folder> | run | read | judge"; exit 2 ;;
esac
