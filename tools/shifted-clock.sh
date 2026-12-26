#!/usr/bin/env bash
# shifted-clock.sh: run the suites with the clock moved, and say which suites are tied to the real
# date (claude-config#4987). The nightly .github/workflows/shifted-clock.yml deals every suite into
# parts as the pull request checks do and runs them with the clock a year ahead on one night and a
# day behind on the next, so a test that only passes while the real date stays near a date it pinned
# fails within two nights of merging, not on the day the date moves off it (#4985).
#
#   shifted-clock.sh direction <epoch second> [choice]
#                                     which way tonight's run moves the clock, as name=, faketime=
#                                     and seconds= lines: a year ahead on an even day since the epoch
#                                     and a day behind on an odd one, unless the choice ("a year
#                                     ahead" or "a day behind") names one; empty or "by the date"
#                                     goes by the date
#   shifted-clock.sh deal <file>      run-all-tests.sh's own deal (HOOK_TESTS_DEAL=auto, sized by
#                                     HOOK_TESTS_DEAL_PART_SECONDS, at most HOOK_TESTS_DEAL_MAX_PARTS)
#                                     into <file>, then count=, parts= and copies=[1] lines for the
#                                     matrix
#   shifted-clock.sh named <file> <copies> <suite>...
#                                     the same deal, with the named suites alone in part 1 and the
#                                     rest in part 2, then count=2, parts=[1] and copies= lines for
#                                     1 to 5 copies of part 1; a by-hand run of chosen suites
#   shifted-clock.sh left <folder>    once a part ends: the process table, the machine's pressure,
#                                     and every runner's work folder still under
#                                     SHIFTED_CLOCK_WORK_ROOT (default TMPDIR) copied into <folder>,
#                                     saying which could not be copied
#   shifted-clock.sh build <folder>   build the pinned libfaketime and the statx stand in into
#                                     <folder> and print their paths on stdout as LD_PRELOAD takes
#                                     them (stand in first, colon between), nothing else
#   shifted-clock.sh place <libraries> <folder>
#                                     copy the libraries build printed into <folder> and print the
#                                     new list; the workflow puts them under /usr/lib, where the
#                                     programs AppArmor confines may load them
#   shifted-clock.sh run              the probe, then the suites at the shift (a dealt part when
#                                     HOOK_TESTS_PART is set), then each failed suite again at the
#                                     real clock; needs CLOCK_SHIFT (libfaketime's FAKETIME, as +365d
#                                     or -1d), CLOCK_SHIFT_SECONDS (the same shift in seconds) and
#                                     FAKETIME_LIB (the libraries build printed). A suite stopped at its
#                                     time limit is named as stopped and not run again
#   shifted-clock.sh probe            the probe alone, with the same three settings: exit 0 when the
#                                     shift reached every core clock and the preload loaded into each
#                                     confined program it starts
#   shifted-clock.sh suites <path>... the probe, then each suite named (from the repository's root)
#                                     on its own at the shift, each that did not pass judged as run
#                                     judges a part's; the pull request job's check of chosen suites
#   shifted-clock.sh read            what each clock reads, `<class> <name> <value> <expected>` a
#                                     line, run inside the shift with CLOCK_SHIFT_SECONDS set
#   shifted-clock.sh judge            those lines on stdin, judged; exit 0 when every core clock moved
#
# Why the library is built, not installed: Ubuntu's package (0.9.10) shifts `date` but not the
# file times python, find and perl read, so a file written a moment ago reads as a year old and a
# suite fails on the harness, not on a date.
# 0.9.14 shifts every stat entry point glibc has, and with FAKE_UTIME=1 a time set with touch -d
# reads back as set. node's file times (libuv calls statx through a raw system call) are reached
# through the statx stand in build puts first, which makes node fall back to stat. What is still not
# reached is a known gap the probe measures and names: bash's own EPOCHSECONDS and printf %(%s)T,
# which read the real clock for a bash process's first seconds and the shifted one after, as the
# probe reads on every run (run-all-tests.sh times suites on /proc/uptime for it), and a process's
# start time as ps prints it, which procps works out from /proc.
#
# The monotonic clock is left real (FAKETIME_DONT_FAKE_MONOTONIC=1): timeouts, sleeps and the suites'
# own deadlines measure durations, and a year added to them changes nothing a test means.
#
# Exit codes: 0 when every suite passed at the shift; 1 when any suite failed, the probe found a
# clock not shifted, the build failed, or a deal put no suite in a part or more parts than it may
# start; 2 for bad arguments. deal exits with the runner's own status when the runner's deal fails.
# Seams, for tools/test-shifted-clock.sh: SHIFTED_CLOCK_ROOT (the repository), SHIFTED_CLOCK_RUNNER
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
# The most failed suites one part runs again at the real clock. Past it the rest are named as not
# run again, so a harness fault failing a whole part cannot hold the job to its timeout.
MAX_RERUNS=5
# What a summary line says in place of a suite's path when none was found for it.
NO_PATH="no tracked file"
# Programs AppArmor confines on the runner image, one a line, each started as the suites start them.
# A confined program may map libraries only from the system's own folders, so a preload anywhere
# else is refused in it: the program runs on the real clock, and the loader's refusal lands in the
# output of whatever started it, where a suite reading that output reads the refusal. place puts
# the libraries where they load, and the probe starts each of these to see that they did.
CONFINED_PROGRAMS='hostname -s
locale'

say(){ echo "shifted-clock: $*" >&2; }

# The settings that belong to a run of run-all-tests.sh alone, which the real clock rerun takes out
# as the runner does before any suite starts.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-isolation.sh" || {
  say "payload/hooks/lib/suite-isolation.sh could not be loaded, so a suite run again would carry this run's own settings"
  exit 1
}

not_started_in(){
  local name; name="$(printf '%s' "$1" | sed 's/[.[\*^$]/\\&/g')"; shift
  grep -qE "^STOPPED BY THE RUN: $name was not started" "$@" 2>/dev/null
}
stop_line_in(){
  local name; name="$(printf '%s' "$1" | sed 's/[.[\*^$]/\\&/g')"; shift
  grep -qE "^(FAIL|STOPPED, UNMEASURED): $name ran past its own wall clock of [0-9]+s and was stopped|^STOPPED BY THE RUN: $name was still running|^test suite: TIMED OUT:|^FAIL: test suite: this run took [0-9]+s of wall clock .*grown into its own deadline" "$@" 2>/dev/null
}

whole(){ [[ "$1" =~ ^-?[0-9]+$ ]]; }

label(){   # label <seconds> -> how far the clock was moved, in words
  case "$1" in
    31536000) echo "a year ahead" ;;
    -86400) echo "a day behind" ;;
    -*) echo "${1#-} seconds behind" ;;
    *) echo "$1 seconds ahead" ;;
  esac
}

direction(){   # direction <epoch second> [choice]
  local now="${1:-}" choice="${2:-}"
  [[ "$now" =~ ^[0-9]+$ ]] || { say "direction needs the time as an epoch second, and got '$now'"; return 2; }
  case "$choice" in
    ''|'by the date')
      if [ $(( now / 86400 % 2 )) -eq 0 ]; then choice='a year ahead'; else choice='a day behind'; fi ;;
    'a year ahead'|'a day behind') ;;
    *) say "direction is by the date, a year ahead or a day behind, and got '$choice'"; return 2 ;;
  esac
  if [ "$choice" = 'a year ahead' ]; then
    printf 'name=a year ahead\nfaketime=+365d\nseconds=31536000\n'
  else
    printf 'name=a day behind\nfaketime=-1d\nseconds=-86400\n'
  fi
}

deal(){   # deal <file>
  local out="${1:-}" rc count cap="${HOOK_TESTS_DEAL_MAX_PARTS:-}"
  [ -n "$out" ] || { say "usage: shifted-clock.sh deal <file>"; return 2; }
  local runner="${SHIFTED_CLOCK_RUNNER:-$ROOT/payload/hooks/run-all-tests.sh}"
  (cd "$ROOT" && HOOK_TESTS_DEAL=auto bash "$runner") > "$out"
  rc=$?
  [ "$rc" -eq 0 ] || { say "the runner's deal exited $rc, so no part is started"; return "$rc"; }
  # The number of parts is the deal's own, the highest part it dealt a suite to.
  count="$(awk -F'\t' 'NF >= 2 && $1 + 0 > n { n = $1 + 0 } END { print n + 0 }' "$out")"
  if [ "$count" -lt 1 ]; then
    say "the deal put no suite in any part, so there is nothing for a part to run"
    return 1
  fi
  if [[ "$cap" =~ ^[0-9]+$ ]] && [ "$count" -gt "$cap" ]; then
    say "the deal made $count parts, more than the $cap this run may start"
    return 1
  fi
  echo "count=$count"
  # paste, not seq -s, which ends the list with a comma on BSD.
  echo "parts=[$(seq 1 "$count" | paste -sd, -)]"
  echo "copies=[1]"
}

left(){   # left <folder>
  local dest="${1:-}" root="${SHIFTED_CLOCK_WORK_ROOT:-${TMPDIR:-/tmp}}" w f n=0 whole=0 table lost
  [ -n "$dest" ] || { say "usage: shifted-clock.sh left <folder>"; return 2; }
  mkdir -p "$dest" || return 1
  table="$(ps -eo pid,ppid,pgid,stat,etimes,wchan:32,args 2>/dev/null || ps -axo pid,ppid,pgid,stat,etime,command 2>/dev/null)"
  printf '%s\n' "$table" > "$dest/processes.txt"
  {
    for f in /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io /proc/loadavg; do
      [ -r "$f" ] && { echo "== $f"; cat "$f"; }
    done
    command -v free > /dev/null && { echo "== free -m"; free -m; }
    echo "== df -h $root"; df -h "$root" 2>/dev/null
  } > "$dest/machine.txt" 2>&1
  for w in "$root"/claude-sync-work.runner.*; do
    [ -d "$w" ] || continue
    n=$((n + 1))
    lost=""
    if mkdir -p "$dest/run-$n"; then
      for f in "$w"/*.out "$w"/*.watch "$w"/*.lane "$w"/*.rc "$w"/*.stopped "$w"/backstop.*; do
        [ -f "$f" ] || continue
        cp "$f" "$dest/run-$n/" 2>/dev/null || lost="$lost ${f##*/}"
      done
    else
      lost=" all of it"
    fi
    if [ -n "$lost" ]; then
      echo "shifted-clock: of the runner work folder $w, these could not be copied into $dest/run-$n:$lost"
    else
      whole=$((whole + 1))
    fi
  done
  echo "shifted-clock: what was still running when the part ended, $(grep -c . "$dest/processes.txt") process line(s), and $whole of $n run(s) whose suites' output was kept whole in $dest:"
  head -n 200 "$dest/processes.txt"
}

named(){   # named <file> <copies> <suite>...
  local out="${1:-}" copies="${2:-}" all rc s missing=""
  [ -n "$out" ] && [ "$#" -ge 3 ] || { say "usage: shifted-clock.sh named <file> <copies, 1 to 5> <suite>..."; return 2; }
  [[ "$copies" =~ ^[1-5]$ ]] || { say "named runs 1 to 5 copies of the named suites, not '$copies'"; return 2; }
  shift 2
  all="$(mktemp "${TMPDIR:-/tmp}/shifted-clock-named.XXXXXXXX")" || return 1
  deal "$all" > /dev/null
  rc=$?
  [ "$rc" -eq 0 ] || { rm -f "$all"; return "$rc"; }
  for s in "$@"; do
    awk -F'\t' -v s="$s" '$2 == s { f = 1 } END { exit !f }' "$all" || missing="$missing $s"
  done
  if [ -n "$missing" ]; then
    for s in $missing; do say "$s is not a suite this tree's deal holds, so no part is started"; done
    rm -f "$all"
    return 1
  fi
  awk -F'\t' -v list="$*" 'BEGIN { n = split(list, w, " "); for (i = 1; i <= n; i++) want[w[i]] = 1 } NF >= 2 { $1 = ($2 in want) ? 1 : 2; print }' OFS='\t' "$all" > "$out"
  rm -f "$all"
  echo "count=2"
  echo "parts=[1]"
  echo "copies=[$(seq 1 "$copies" | paste -sd, -)]"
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
  # node (libuv) reads a file's times through statx by a raw system call, which no preload can
  # reach, so node read a file written a moment ago as a year old against its own shifted Date.now,
  # and a lock or a record looked stale on no real date. This stand in, put first, answers that one
  # call as absent: libuv then falls back to stat, which libfaketime shifts, and a time set through
  # utimes reads back as set (measured on Ubuntu 26.04 with node 22, claude-config#4987).
  if [ ! -f "$dir/no-statx.so" ]; then
    printf '%s\n' "$NO_STATX_C" > "$dir/no-statx.c" \
      && cc -shared -fPIC -O2 -Wall -Wextra -Werror -o "$dir/no-statx.so" "$dir/no-statx.c" -ldl >&2 \
      || { say "the statx stand in did not build, so node's file times would stay on the real clock"; return 1; }
  fi
  printf '%s\n' "$dir/no-statx.so:$dir/src/libfaketime.so.1"
}

# place <libraries> <folder>: copies each library build printed into <folder> and prints the new
# list, in the same order. The workflow places them under /usr/lib, the folders AppArmor's base rules
# let every confined program map (its abstractions/base), so the preload loads into those programs
# too; it runs this under sudo for that. Every entry is checked before any is copied.
place(){
  local list="${1:-}" dest="${2:-}" one rest names="" out=""
  [ -n "$list" ] && [ -n "$dest" ] || { say "usage: shifted-clock.sh place <libraries, as build printed them> <folder>"; return 2; }
  rest="$list:"
  while [ -n "$rest" ]; do
    one="${rest%%:*}"; rest="${rest#*:}"
    [ -f "$one" ] || { say "place needs each library to be a file, and '$one' is not a file"; return 2; }
    case ":$names:" in *":${one##*/}:"*) say "place was given two libraries named ${one##*/}, which would land on one file"; return 2 ;; esac
    names="$names:${one##*/}"
  done
  mkdir -p "$dest" || { say "could not make $dest"; return 1; }
  rest="$list:"
  while [ -n "$rest" ]; do
    one="${rest%%:*}"; rest="${rest#*:}"
    cp "$one" "$dest/${one##*/}" && chmod 0644 "$dest/${one##*/}" || { say "could not copy $one into $dest"; return 1; }
    out="${out:+$out:}$dest/${one##*/}"
  done
  printf '%s\n' "$out"
}

# The statx stand in's source: every other system call goes on to the real syscall.
NO_STATX_C='#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdarg.h>
#include <sys/syscall.h>

long syscall(long number, ...) {
  static long (*real_syscall)(long, ...);
  va_list ap;
  long a[6];
  int i;
  va_start(ap, number);
  for (i = 0; i < 6; i++) a[i] = va_arg(ap, long);
  va_end(ap);
#ifdef SYS_statx
  if (number == SYS_statx) { errno = ENOSYS; return -1; }
#endif
  if (!real_syscall) real_syscall = (long (*)(long, ...))dlsym(RTLD_NEXT, "syscall");
  if (!real_syscall) { errno = ENOSYS; return -1; }
  return real_syscall(number, a[0], a[1], a[2], a[3], a[4], a[5]);
}'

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
  # Within the tolerance on both sides: bounded below alone, an unmoved file time passes a day behind.
  if [ -n "$(find "$d" -maxdepth 1 -name new -newermt "@$((exp - TOLERANCE))" ! -newermt "@$((exp + TOLERANCE))" 2>/dev/null)" ]; then
    emit core file-time-find "$exp" "$exp"
  else
    emit core file-time-find "$real" "$exp"
  fi
  touch -d "@$set" "$d/set" 2>/dev/null
  emit core file-time-set "$(python3 -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$d/set" 2>/dev/null)" "$set"
  emit core node-file-time "$(node -e 'console.log(Math.floor(require("fs").statSync(process.argv[1]).mtimeMs / 1000))' "$d/new" 2>/dev/null)" "$exp"
  emit gap bash-epochseconds "${EPOCHSECONDS:-unread}" "$exp"
  # shellcheck source=../payload/hooks/lib/os-clock.sh
  emit gap ps-lstart "$(. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/os-clock.sh" 2>/dev/null \
    && os_clock_lstart "$(LC_ALL=C bash -c 'ps -o lstart= -p "$$"' 2>/dev/null)")" "$exp"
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

# summary <line>: to the log, to the job's summary page when there is one, and to SHIFTED_CLOCK_REPORT
# when set, the file the night's report job reads (tools/report-shifted-clock.sh).
summary(){
  printf '%s\n' "$1"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '%s\n' "$1" >> "$GITHUB_STEP_SUMMARY"
  if [ -n "${SHIFTED_CLOCK_REPORT:-}" ]; then
    mkdir -p "$(dirname "$SHIFTED_CLOCK_REPORT")" && printf '%s\n' "$1" >> "$SHIFTED_CLOCK_REPORT"
  fi
}

# shift_setup <command>: reads CLOCK_SHIFT, CLOCK_SHIFT_SECONDS and FAKETIME_LIB into WORDS (the shift
# in words), SHIFTED (env with the preload, to put before a command) and REAL_CLOCK (env with it
# taken off), or says what is missing and returns 2.
shift_setup(){
  local what="$1" shift="${CLOCK_SHIFT:-}" shift_s="${CLOCK_SHIFT_SECONDS:-}" lib="${FAKETIME_LIB:-}"
  [ -n "$shift" ] || { say "$what needs CLOCK_SHIFT, the shift in libfaketime's words (+365d, -1d)"; return 2; }
  whole "$shift_s" || { say "$what needs CLOCK_SHIFT_SECONDS, the same shift as a whole number of seconds, and got '$shift_s'"; return 2; }
  # One or more libraries, as LD_PRELOAD takes them and as build prints them, each a file.
  local one rest="$lib:"
  [ -n "$lib" ] || { say "$what needs FAKETIME_LIB, the preload libraries build printed, and it is empty"; return 2; }
  while [ -n "$rest" ]; do
    one="${rest%%:*}"; rest="${rest#*:}"
    [ -f "$one" ] || { say "$what needs FAKETIME_LIB, the preload libraries build printed, and '$one' is not a file"; return 2; }
  done
  WORDS="$(label "$shift_s")"
  SHIFTED=(env LD_PRELOAD="$lib" FAKETIME="$shift" FAKETIME_DONT_FAKE_MONOTONIC=1 FAKE_UTIME=1 CLOCK_SHIFT_SECONDS="$shift_s")
  # At the real clock a suite runs under its own wall limit, not the one raised for the slower
  # shifted run, and without the settings that were the run's own. It is told the shift is none,
  # since a suite holding a time no shift moves to the real clock subtracts the shift it is told.
  # The run's own are taken out by suite_isolation_unset_run_own, in the rerun's subshell.
  REAL_CLOCK=(env -u LD_PRELOAD -u FAKETIME -u FAKETIME_DONT_FAKE_MONOTONIC -u FAKE_UTIME -u SUITE_WALL_TIMEOUT -u SUITE_WALL_SCALE CLOCK_SHIFT_SECONDS=0)
  # The real clock with the same preload loaded (libfaketime moving it by nothing), and the wall
  # limit the run raised for the preload's slowdown: what a suite fails on here is the preload's,
  # since only the clock differs from the shifted run.
  PRELOAD_REAL=(env LD_PRELOAD="$lib" FAKETIME=+0 FAKETIME_DONT_FAKE_MONOTONIC=1 FAKE_UTIME=1 CLOCK_SHIFT_SECONDS=0)
}

# preload_loads: starts each confined program (SHIFTED_CLOCK_CONFINED in place of CONFINED_PROGRAMS,
# for the tests) under SHIFTED and reads what it says on stderr; 1, naming the program and quoting the
# loader, when the loader refused the preload in one, and 1 when one is not on this machine or none
# is named, since then nothing was checked.
preload_loads(){
  local list="${SHIFTED_CLOCK_CONFINED-$CONFINED_PROGRAMS}" cmd err line said bad=0 checked=0
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    if ! command -v "${cmd%% *}" > /dev/null 2>&1; then
      echo "NOT LOADED: '$cmd' is not on this machine, so whether the preload loads into the programs AppArmor confines was not checked"
      bad=1; continue
    fi
    checked=$((checked + 1))
    err="$("${SHIFTED[@]}" bash -c "$cmd" 2>&1 > /dev/null)"
    said=""
    while IFS= read -r line; do
      case "$line" in *"cannot be preloaded"*) said="$line"; break ;; esac
    done <<< "$err"
    if [ -n "$said" ]; then
      echo "NOT LOADED: the loader refused the preload in '$cmd': $said A program it is refused in runs on the real clock and prints that line into the output of whatever started it, which no real date does. Put the libraries under /usr/lib with shifted-clock.sh place."
      bad=1
    else
      echo "loaded: the preload went into '$cmd', a program AppArmor may confine"
    fi
  done <<< "$list"
  if [ "$checked" -eq 0 ] && [ "$bad" -eq 0 ]; then
    echo "NOT LOADED: no confined program was named, so whether the preload loads into them was not checked"
    bad=1
  fi
  [ "$bad" -eq 0 ]
}

# probe_shift: reads every clock under SHIFTED and judges the readings; 1, saying so on the summary,
# when the shift did not reach one the suites stand on.
probe_shift(){
  local readings verdict loaded rc=0
  if [ -n "${SHIFTED_CLOCK_READER:-}" ]; then
    readings="$("${SHIFTED[@]}" bash "$SHIFTED_CLOCK_READER")"
  else
    readings="$("${SHIFTED[@]}" bash "$SELF" read)"
  fi
  verdict="$(printf '%s\n' "$readings" | judge)" || rc=1
  loaded="$(preload_loads)" || rc=1
  verdict="$verdict"$'\n'"$loaded"
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$verdict"
    summary "The shift did not reach every clock the suites read, so no suite was run: a pass would have measured nothing."
    summary ""
    summary "$(printf '%s\n' "$verdict" | sed 's/^/- /')"
    say "the shift did not reach every clock the suites read"
    return 1
  fi
  printf '%s\n' "$verdict"
  # The known gaps on the summary too; grep finds none when every gap closed, which is no failure.
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '%s\n' "$verdict" | grep '^not shifted' | sed 's/^/- /' >> "$GITHUB_STEP_SUMMARY"
  return 0
}

judge_failed(){
  local name="$1" path="$2" stopped="$3" n="$4" out_rc
  if [ "$stopped" -eq 1 ]; then
    summary "- $name (${path:-$NO_PATH}): stopped at its time limit with the clock $WORDS, so it timed out rather than failed. The log above says where it stopped; it was not run again, since a pass at the real clock says nothing about a limit."
    return 0
  fi
  if [ "$stopped" -eq 2 ]; then
    summary "- $name (${path:-$NO_PATH}): not run, because the run's backstop had fired before it started, so this run says nothing about it with the clock $WORDS."
    return 0
  fi
  if [ "$stopped" -eq 3 ]; then
    summary "- $name ($path): failed with the clock $WORDS, and was not run again at the real clock, since the run's backstop had fired, so the job's limit was near"
    return 0
  fi
  if [ "$n" -gt "$MAX_RERUNS" ]; then
    summary "- $name ($path): failed with the clock $WORDS, and was not run again, past the first $MAX_RERUNS"
    return 0
  fi
  # First at the real clock under the same preload, so a pass there names the date and nothing else;
  # a suite that fails there too is run without the preload, which says whether the preload (its
  # cost, or a program it changes) is what it fails on, or whether it fails on any clock.
  (cd "$ROOT" && suite_isolation_unset_run_own && "${PRELOAD_REAL[@]}" bash "$path") > /dev/null 2>&1
  out_rc=$?
  if [ "$out_rc" -eq 0 ]; then
    summary "- $name ($path): fails with the clock $WORDS and passes at the real clock, so it is tied to the date"
    return 0
  fi
  (cd "$ROOT" && suite_isolation_unset_run_own && "${REAL_CLOCK[@]}" bash "$path") > /dev/null 2>&1
  out_rc=$?
  if [ "$out_rc" -eq 0 ]; then
    summary "- $name ($path): fails with the clock $WORDS and with the preload at the real clock too, and passes without the preload, so the preload, not the date, is what it fails on"
  else
    summary "- $name ($path): fails at the real clock too, so this run says nothing about its clock (it exited $out_rc)"
  fi
}

probe(){
  shift_setup probe || return $?
  summary "### The clocks the suites read, with the clock $WORDS (FAKETIME=$CLOCK_SHIFT)"
  summary ""
  probe_shift
}

# suites <path>...: the suites named, each run on its own at the shift after the probe, and each that
# did not pass judged as run judges a part's. For a check of chosen suites, as the pull request job
# runs the ones the issue named; a part runs its share through run.
suites(){
  shift_setup suites || return $?
  [ "$#" -gt 0 ] || { say "suites needs the path of at least one suite, from the repository's root"; return 2; }
  local path
  for path in "$@"; do
    [ -f "$ROOT/$path" ] || { say "suites was named $path, which is not a file under $ROOT, so no suite is run"; return 2; }
  done
  summary "### Named suites with the clock $WORDS (FAKETIME=$CLOCK_SHIFT)"
  summary ""
  probe_shift || return 1
  local out rc failed=0 n=0 stopped
  out="$(mktemp "${TMPDIR:-/tmp}/shifted-clock-suite.XXXXXXXX")" || return 1
  for path in "$@"; do
    (cd "$ROOT" && "${SHIFTED[@]}" bash "$path") > "$out" 2>&1
    rc=$?
    cat "$out"
    if [ "$rc" -eq 0 ]; then
      summary "- $path: passed with the clock $WORDS"
      continue
    fi
    failed=$((failed + 1))
    if stop_line_in "$(basename "$path")" "$out"; then stopped=1; else stopped=0; n=$((n + 1)); fi
    judge_failed "$(basename "$path")" "$path" "$stopped" "$n"
  done
  rm -f "$out"
  if [ "$failed" -eq 0 ]; then
    summary ""
    summary "Each named suite passed with the clock $WORDS."
    return 0
  fi
  return 1
}

run(){
  shift_setup run || return $?
  local shift_s="$CLOCK_SHIFT_SECONDS"
  # The job's start was read on the real clock; the runner counts its deadline from it on the
  # shifted one, so it is moved by the same shift.
  if whole "${HOOK_TESTS_JOB_STARTED:-}"; then
    SHIFTED+=(HOOK_TESTS_JOB_STARTED="$((HOOK_TESTS_JOB_STARTED + shift_s))")
  fi
  # Each suite's output is kept where it ends, so a suite stopped at its time limit can be told from
  # one that failed a check.
  local results="${HOOK_TESTS_RESULTS:-}"
  if [ -z "$results" ]; then
    results="$(mktemp -d "${TMPDIR:-/tmp}/shifted-clock-results.XXXXXXXX")" || return 1
    # shellcheck disable=SC2064
    trap "rm -rf '$results'" EXIT
  fi
  SHIFTED+=(HOOK_TESTS_RESULTS="$results")
  local words="$WORDS"

  summary "### Suites with the clock $words (FAKETIME=$CLOCK_SHIFT)"
  summary ""
  probe_shift || return 1

  local log; log="$(mktemp "${TMPDIR:-/tmp}/shifted-clock-run.XXXXXXXX")" || return 1
  local runner="${SHIFTED_CLOCK_RUNNER:-$ROOT/payload/hooks/run-all-tests.sh}" rc
  (cd "$ROOT" && "${SHIFTED[@]}" bash "$runner") 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -eq 0 ]; then
    summary "Every suite passed with the clock $words."
    rm -f "$log"
    return 0
  fi

  local names over
  names="$(sed -n -e 's/^[0-9][0-9]* of [0-9][0-9]* SUITES FAILED://p' -e 's/^and [0-9][0-9]* SUITE(S) WERE UNMEASURED://p' \
    -e 's/^NO SUITE FAILED, but [0-9][0-9]* of [0-9][0-9]* SUITES WERE UNMEASURED://p' "$log" | tr ' ' '\n' | grep . | sort -u)"
  # The suites the runner's cost ceiling named, each on a line of its own under its heading.
  over="$(awk '/^SUITES TOO SLOW FOR THE WALL LIMIT/ { s = 1; next } s && /^  .* took [0-9]+s, over the [0-9]+s ceiling/ { sub(/^  /, ""); print; next } s { s = 0 }' "$log")"
  rm -f "$log"
  if [ -z "$names" ]; then
    summary "The suites exited $rc and named no failed suite, so which ones failed with the clock $words is not known. The log above says where the run stopped."
    return 1
  fi

  local name path n=0 outs out stopped paths fired=0
  [ ! -e "$results/run-work/backstop.fired" ] || fired=3
  if [ "$fired" -eq 0 ]; then
    summary "Each suite that failed or was stopped with the clock $words, and each that failed run again at the real clock:"
  else
    summary "Each suite that failed or was stopped with the clock $words; none was run again at the real clock, since the run's backstop had fired:"
  fi
  summary ""
  # A listing that fails is said to be one: read as empty, every failed suite would be named as
  # having no file, which is a different fault.
  local tracked unlisted=0; tracked="$(git -C "$ROOT" ls-files 2>/dev/null)" || unlisted=1
  [ "$unlisted" -eq 0 ] || NO_PATH="the files of $ROOT could not be listed"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    # The runner's own entry for its cost ceiling, which names suites rather than being one.
    if [ "$name" = suite-cost-ceiling ]; then
      if [ -n "$over" ]; then
        while IFS= read -r line; do summary "- the cost ceiling: $line"; done <<< "$over"
      else
        summary "- the cost ceiling: failed, and the log names no suite over it"
      fi
      continue
    fi
    # Where the runner kept this suite's output, under its path with every / written as %2F.
    outs="$(find "$results" -maxdepth 1 -type f \( -name "$name.out" -o -name "*%2F$name.out" \) 2>/dev/null)"
    stopped=0
    while IFS= read -r out; do
      [ -n "$out" ] || continue
      if stop_line_in "$name" "$out"; then stopped=1; break; fi
      if not_started_in "$name" "$out"; then stopped=2; break; fi
    done <<< "$outs"
    paths="$(printf '%s\n' "$tracked" | grep -E "(^|/)${name//./\\.}\$")"
    if [ "$stopped" -ne 0 ]; then
      while IFS= read -r path; do
        judge_failed "$name" "$path" "$stopped" 0
      done <<< "${paths:-}"
      continue
    fi
    if [ -z "$paths" ] && [ "$unlisted" -eq 1 ]; then
      summary "- $name: failed with the clock $words, and the files of $ROOT could not be listed, so which file it is is not known and it was not run again"
      continue
    fi
    if [ -z "$paths" ]; then
      summary "- $name: failed with the clock $words, and no tracked file has that name, so it was not run again"
      continue
    fi
    while IFS= read -r path; do
      n=$((n + 1))
      judge_failed "$name" "$path" "$fired" "$n"
    done <<< "$paths"
  done <<< "$names"
  return 1
}

case "${1:-}" in
  direction) shift; direction "$@" ;;
  deal) shift; deal "$@" ;;
  named) shift; named "$@" ;;
  left) shift; left "$@" ;;
  build) shift; build "$@" ;;
  place) shift; place "$@" ;;
  read) read_clocks ;;
  judge) judge ;;
  run) run ;;
  probe) probe ;;
  suites) shift; suites "$@" ;;
  *) say "usage: shifted-clock.sh direction <epoch second> [choice] | deal <file> | named <file> <copies> <suite>... | left <folder> | build <folder> | place <libraries> <folder> | run | probe | suites <path>... | read | judge"; exit 2 ;;
esac
