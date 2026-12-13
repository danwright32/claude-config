#!/usr/bin/env bash
# Tests for lib/sleep.sh (claude-config#840): the shell's reader of the machine wide sleep record
# must answer exactly what the scope modes mod's readSleep answers, on the one committed fixture set
# both are held to (mods/scope-modes/tests/sleep-fixtures.ts, L26). The mod's own suite holds
# readSleep to the same states, so a reader that drifts fails here or there.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# This suite is ABOUT where the sleep record is found, through HOME, so it sets aside the record
# the test runner, and arming the deadline, hand every other suite through CLAUDE_SLEEP_RECORD
# (lib/sleep.sh). After arming, which would otherwise hand it one again (claude-config#1729).
unset CLAUDE_SLEEP_RECORD

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/sleep.sh"
FIXTURES="$DIR/../mods/scope-modes/tests/sleep-fixtures.ts"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check_eq(){ if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '${3:0:300}')" | sed '2,$s/^/  /'; fi; }

if ! . "$LIB"; then
  echo "FAIL: $LIB could not be sourced"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# The fixtures, read from the same file the mod's test imports: everything after the `=` is JSON.
# Each case becomes a line: its name, the record file (absent for no record), now, this boot's start,
# this boot's session (`none` for either when it could not be read), state.
cases="$WORK/cases.tsv"
if ! sed -n '/^export const SLEEP_FIXTURES = /,$p' "$FIXTURES" | sed '1s/^export const SLEEP_FIXTURES = //' |
  python3 -c '
import json, os, sys
work = sys.argv[1]
for i, f in enumerate(json.load(sys.stdin)):
    path = os.path.join(work, "rec%d.json" % i)
    if f["text"] is not None:
        with open(path, "w") as fh:
            fh.write(f["text"])
    boot = "none" if f["boot"] is None else str(f["boot"])
    session = "none" if f.get("session") is None else f["session"]
    print("\t".join([f["name"], path, str(f["now"]), boot, session, f["state"]]))
' "$WORK" > "$cases"; then
  echo "FAIL: the fixture set in $FIXTURES could not be read as JSON"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$((fail + 1))"
  exit 1
fi
n="$(wc -l < "$cases" | tr -d ' ')"
check_eq "the fixture set is not empty" "yes" "$([ "$n" -ge 10 ] && echo yes || echo "no, $n")"

while IFS=$'\t' read -r name path now boot session want; do
  check_eq "fixture: $name" "$want" "$(sleep_state "$path" "$now" "$boot" "$session")"
  if [ "$want" = asleep ]; then
    sleep_active "$path" "$now" "$boot" "$session"; check_eq "sleep_active says yes: $name" 0 "$?"
  else
    sleep_active "$path" "$now" "$boot" "$session"; check_eq "sleep_active says no: $name" 1 "$?"
  fi
done < "$cases"

# This boot as sysctl prints it, read by the shell exactly as the mod's bootOf reads it, on the same
# committed cases (BOOT_FIXTURES, before SLEEP_FIXTURES in the same file).
boots="$WORK/boots.tsv"
if ! sed -n '/^export const BOOT_FIXTURES = /,/^]/p' "$FIXTURES" | sed '1s/^export const BOOT_FIXTURES = //' |
  python3 -c '
import json, sys
for f in json.load(sys.stdin):
    print("\t".join([f["name"], json.dumps(f["text"]), "" if f["boot"] is None else str(f["boot"])]))
' > "$boots" || [ ! -s "$boots" ]; then
  check_eq "the boot fixtures in $FIXTURES read as JSON" yes no
else
  while IFS=$'\t' read -r name text want; do
    check_eq "boot fixture: $name" "$want" "$(sleep_boot_of "$(python3 -c 'import json,sys; sys.stdout.write(json.loads(sys.argv[1]))' "$text")")"
  done < "$boots"
fi

# This boot's session as sysctl prints it, read by the shell as the mod's bootSessionOf reads it, on
# the same committed cases (SESSION_FIXTURES).
sessions="$WORK/sessions.tsv"
if ! sed -n '/^export const SESSION_FIXTURES = /,/^]/p' "$FIXTURES" | sed '1s/^export const SESSION_FIXTURES = //' |
  python3 -c '
import json, sys
for f in json.load(sys.stdin):
    print("\t".join([f["name"], json.dumps(f["text"]), "" if f["session"] is None else f["session"]]))
' > "$sessions" || [ ! -s "$sessions" ]; then
  check_eq "the session fixtures in $FIXTURES read as JSON" yes no
else
  while IFS=$'\t' read -r name text want; do
    check_eq "session fixture: $name" "$want" "$(sleep_boot_session_of "$(python3 -c 'import json,sys; sys.stdout.write(json.loads(sys.argv[1]))' "$text")")"
  done < "$sessions"
fi

# ONE SESSION OUT OF THE NIGHT (claude-config#4437). /wake-here leaves a mark for its session beside
# the record, awake/<night>/<session>.json, and a caller that names its session then reads
# awake-here in place of asleep. The mod's readingFor is held to the same cases (AWAKE_FIXTURES,
# tests/sleep.test.ts), so the two cannot disagree about who left. Each case gets a sleep folder of
# its own: the record, the marks as the fixture spells them on disk, and the asking session in a
# file (absent when the case names none), since a session may be empty or hold a space.
awake="$WORK/awake.tsv"
if ! sed -n '/^export const AWAKE_FIXTURES = /,/^]/p' "$FIXTURES" | sed '1s/^export const AWAKE_FIXTURES = //' |
  python3 -c '
import json, os, sys
work = sys.argv[1]
for i, f in enumerate(json.load(sys.stdin)):
    d = os.path.join(work, "aw%d" % i)
    os.makedirs(d)
    if f["text"] is not None:
        with open(os.path.join(d, "current.json"), "w") as fh:
            fh.write(f["text"])
    for m in f["marks"]:
        p = os.path.join(d, "awake", m)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as fh:
            fh.write("{}")
    if f["session"] is not None:
        with open(os.path.join(d, "session"), "w") as fh:
            fh.write(f["session"])
        with open(os.path.join(d, "payload"), "w") as fh:
            json.dump({"session_id": f["session"], "hook_event_name": "Stop", "tool_input": {"session_id": "s-in-a-tool-call"}}, fh)
    print("\t".join([f["name"], d, str(f["now"]), "none" if f["boot"] is None else str(f["boot"]), f["state"]]))
' "$WORK" > "$awake" || [ ! -s "$awake" ]; then
  check_eq "the awake fixtures in $FIXTURES read as JSON" yes no
else
  check_eq "the awake fixture set is not empty" "yes" "$([ "$(wc -l < "$awake" | tr -d ' ')" -ge 10 ] && echo yes || echo no)"
  while IFS=$'\t' read -r name d now boot want; do
    if [ -f "$d/session" ]; then
      who="$(cat "$d/session")"
      check_eq "awake fixture: $name" "$want" "$(sleep_state --session "$who" "$d/current.json" "$now" "$boot" none)"
      sleep_active --session "$who" "$d/current.json" "$now" "$boot" none; rc=$?
      if [ "$want" = asleep ]; then check_eq "sleep_active says yes for that session: $name" 0 "$rc"; else check_eq "sleep_active says no for that session: $name" 1 "$rc"; fi
      # The same session named by the hook payload it arrived in, as every hook holds it.
      check_eq "awake fixture, from the hook payload: $name" "$want" "$(sleep_state --payload "$(cat "$d/payload")" "$d/current.json" "$now" "$boot" none)"
    else
      check_eq "awake fixture: $name" "$want" "$(sleep_state "$d/current.json" "$now" "$boot" none)"
    fi
  done < "$awake"
  # The first case: the Mac asleep, s1 out of the night. Every other way of asking is tried on it.
  IFS=$'\t' read -r _ left left_now left_boot _ < "$awake"
  rec="$left/current.json"
  check_eq "#4437 the session that left reads awake-here" "awake-here" "$(sleep_state --session s1 "$rec" "$left_now" "$left_boot" none)"
  check_eq "#4437 and the same call naming no session still reads the Mac as asleep" "asleep" "$(sleep_state "$rec" "$left_now" "$left_boot" none)"
  check_eq "#4437 awake-here has no why" "" "$(sleep_why --session s1 "$rec" "$left_now" "$left_boot" none)"
  sleep_active --session s1 "$rec" "$left_now" "$left_boot" none; check_eq "#4437 sleep_active says no to the session that left" 1 "$?"
  sleep_active --session s2 "$rec" "$left_now" "$left_boot" none; check_eq "#4437 and yes to a session that did not" 0 "$?"
  sleep_active "$rec" "$left_now" "$left_boot" none; check_eq "#4437 and yes to a caller naming no session" 0 "$?"
  # Only the payload's own session_id counts: one inside a tool call's input is the call's words.
  check_eq "#4437 a session_id inside a tool call's input wakes nobody" "asleep" \
    "$(sleep_state --payload '{"hook_event_name":"PreToolUse","tool_input":{"session_id":"s1"}}' "$rec" "$left_now" "$left_boot" none)"
  check_eq "#4437 a payload whose session_id is not text names no session" "asleep" "$(sleep_state --payload '{"session_id":12}' "$rec" "$left_now" "$left_boot" none)"
  check_eq "#4437 a payload that is not JSON names no session" "asleep" "$(sleep_state --payload 'session_id s1' "$rec" "$left_now" "$left_boot" none)"
  check_eq "#4437 an empty payload names no session" "asleep" "$(sleep_state --payload '' "$rec" "$left_now" "$left_boot" none)"
  check_eq "#4437 a flag with nothing after it names no session" "none" "$(CLAUDE_SLEEP_RECORD="$WORK/no-such-record.json" sleep_state --session)"
  # With no jq the payload cannot be read, so the Mac's own answer stands: quiet, never awake on a guess.
  nojq="$WORK/nojq"; mkdir -p "$nojq"
  for t in bash sed sysctl date cat python3; do p="$(command -v "$t" 2>/dev/null)" && ln -s "$p" "$nojq/$t"; done
  if PATH="$nojq" command -v jq >/dev/null 2>&1; then
    echo "FAIL: the bare PATH still reaches jq, so the no jq case proves nothing"; fail=$((fail + 1))
  else
    check_eq "#4437 with no jq a payload names no session, and the Mac's own reading stands" "asleep" \
      "$(PATH="$nojq" bash -c '. "$1"; sleep_state --payload "$2" "$3" "$4" "$5" none' _ "$LIB" '{"session_id":"s1"}' "$rec" "$left_now" "$left_boot")"
    check_eq "#4437 and a session named outright needs no jq" "awake-here" \
      "$(PATH="$nojq" bash -c '. "$1"; sleep_state --session s1 "$2" "$3" "$4" none' _ "$LIB" "$rec" "$left_now" "$left_boot")"
  fi
  # Where the record is by default, the marks are beside it: under HOME, and beside a record the
  # runner names, so a suite's own record never reads a mark left for the real one.
  mkdir -p "$WORK/home4437/.claude/state/sleep/awake/g1"
  printf '{"v":1,"generation":"g1","until":%s000,"bootTime":1}' "$(( $(date +%s) + 3600 ))" > "$WORK/home4437/.claude/state/sleep/current.json"
  printf '{}' > "$WORK/home4437/.claude/state/sleep/awake/g1/s1.json"
  check_eq "#4437 the record under HOME, and the mark beside it" "awake-here" "$(HOME="$WORK/home4437" sleep_state --session s1 "" "" none none)"
  check_eq "#4437 the same HOME asked by another session" "asleep" "$(HOME="$WORK/home4437" sleep_state --session s2 "" "" none none)"
  mkdir -p "$WORK/runner4437"
  cp "$WORK/home4437/.claude/state/sleep/current.json" "$WORK/runner4437/current.json"
  check_eq "#4437 a record the runner names reads no mark left beside the real one" "asleep" \
    "$(HOME="$WORK/home4437" CLAUDE_SLEEP_RECORD="$WORK/runner4437/current.json" sleep_state --session s1 "" "" none none)"
fi

# The real defaults: the record under $HOME, now from the clock and this boot from sysctl. The boot
# the record is written with is read here by the mod's rule (bootOf's pattern, in python), never by
# the shell's own reader, so a shell that misreads sysctl cannot agree with itself (L70).
mkdir -p "$WORK/home/.claude/state/sleep"
check_eq "no record under HOME is none" none "$(HOME="$WORK/home" sleep_state)"
real_boot="$(sysctl -n kern.boottime 2>/dev/null | python3 -c 'import re, sys; m = re.search(r"\bsec\s*=\s*(\d+)", sys.stdin.read()); print(m.group(1) if m else "")')"
if [ -n "$real_boot" ]; then
  printf '{"v":1,"until":%s000,"bootTime":%s}' "$(( $(date +%s) + 3600 ))" "$real_boot" > "$WORK/home/.claude/state/sleep/current.json"
  check_eq "a record of this boot, ending in an hour, is asleep with every default read live" asleep "$(HOME="$WORK/home" sleep_state)"
  # The same asleep record, read from inside a suite run DIRECTLY, with no runner to hand it a record
  # of its own (claude-config#1729). Three suites that drive sleep aware hooks failed that way while
  # the Mac was in sleep mode: the hooks went quiet because Dan was asleep. Arming the suite's
  # deadline hands it what the runner hands every suite, a record that does not exist.
  check_eq "#1729 a suite run directly is not silenced by the Mac being asleep" none \
    "$(env -u CLAUDE_SLEEP_RECORD HOME="$WORK/home" SUITE_WALL_TIMEOUT=0 bash -c '. "$1"; suite_deadline_arm; . "$2"; sleep_state' _ "$DIR/lib/suite-deadline.sh" "$LIB")"
  check_eq "#1729 and a record the runner names still wins over it" asleep \
    "$(env HOME="$WORK/elsewhere" CLAUDE_SLEEP_RECORD="$WORK/home/.claude/state/sleep/current.json" SUITE_WALL_TIMEOUT=0 bash -c '. "$1"; suite_deadline_arm; . "$2"; sleep_state' _ "$DIR/lib/suite-deadline.sh" "$LIB")"
  printf '{"v":1,"until":%s000,"bootTime":%s}' "$(( $(date +%s) - 1 ))" "$real_boot" > "$WORK/home/.claude/state/sleep/current.json"
  check_eq "one that ended a second ago is expired" expired "$(HOME="$WORK/home" sleep_state)"
else
  echo "SUITE-PART-UNMEASURED this machine has no sysctl kern.boottime, so the live boot read is not exercised here"
fi
# The night of 2026-10-08, read live: the record's bootTime 2 seconds off what sysctl now says, as a
# clock correction left it, with this boot's own session, must still be asleep; the same start with
# another boot's session must not. The session is read here by plain python, never by the shell's
# sleep_boot_session_of (L70).
real_session="$(sysctl -n kern.bootsessionuuid 2>/dev/null | python3 -c 'import sys; print(sys.stdin.readline().strip().upper())')"
if [ -n "$real_boot" ] && [ -n "$real_session" ]; then
  printf '{"v":1,"until":%s000,"bootTime":%s,"bootSession":"%s"}' "$(( $(date +%s) + 3600 ))" "$(( real_boot + 2 ))" "$real_session" > "$WORK/home/.claude/state/sleep/current.json"
  check_eq "this boot's session with a start moved 2 seconds, every default read live, is asleep" asleep "$(HOME="$WORK/home" sleep_state)"
  printf '{"v":1,"until":%s000,"bootTime":%s,"bootSession":"00000000-0000-0000-0000-000000000000"}' "$(( $(date +%s) + 3600 ))" "$real_boot" > "$WORK/home/.claude/state/sleep/current.json"
  check_eq "another boot's session with this start, read live, is another boot" other-boot "$(HOME="$WORK/home" sleep_state)"
else
  echo "SUITE-PART-UNMEASURED this machine has no sysctl kern.bootsessionuuid, so the live session read is not exercised here"
fi

# With no python3 the record cannot be read, which is said by name and reads as awake (L490).
nopy="$WORK/nopy"; mkdir -p "$nopy"
# No dirname: sleep.sh finds its own folder with builtins alone now (claude-config#1098), which the
# #1098 checks below prove under a PATH holding nothing at all. Only python3 is what this case is
# about.
for t in bash sed sysctl date cat; do p="$(command -v "$t" 2>/dev/null)" && ln -s "$p" "$nopy/$t"; done
if PATH="$nopy" command -v python3 >/dev/null 2>&1; then
  echo "FAIL: the bare PATH still reaches python3, so the no python3 case proves nothing"; fail=$((fail + 1))
else
  printf '{"v":1,"until":9999999999999,"bootTime":1}' > "$WORK/p.json"
  out="$(PATH="$nopy" bash -c '. "$1"; sleep_state "$2" 1 1; sleep_why "$2" 1 1' _ "$LIB" "$WORK/p.json")"
  check_eq "no python3 reads as unreadable, naming python3" "unreadable
python3 is not installed, so the sleep record cannot be read" "$out"
fi

# Why a record reads as it does, for the caller that reports it.
printf '{"v":1,' > "$WORK/bad.json"
check_eq "a broken record says why, asked in a subshell as every caller asks" "the sleep record is not JSON" "$(sleep_why "$WORK/bad.json" 1 1)"
check_eq "an asleep record has no why" "" "$(sleep_why "$WORK/rec0.json" 1791360000000 1759800000)"

# WHERE THE RECORD IS, WHEN NO CALLER NAMES ONE, CAN BE MOVED (2026-10-13). Every sleep aware hook
# asks with no path, so its suite read Dan's real record: the first suite run on a night of sleep
# mode found him asleep, the hooks went quiet, and those suites failed (121 checks of the merge quiz
# alone) while CI, with no record, passed. The runner now hands every suite a record of its own
# through CLAUDE_SLEEP_RECORD; a path given as an argument still wins over it.
check_eq "CLAUDE_SLEEP_RECORD names the record a caller with no path reads" "asleep" \
  "$(CLAUDE_SLEEP_RECORD="$WORK/rec0.json" sleep_state "" 1791360000000 1759800000)"
check_eq "and one naming no record reads as none, whatever the real record says" "none" \
  "$(CLAUDE_SLEEP_RECORD="$WORK/no-such-record.json" sleep_state "" 1791360000000 1759800000)"
check_eq "and a path given as an argument still wins over it" "asleep" \
  "$(CLAUDE_SLEEP_RECORD="$WORK/no-such-record.json" sleep_state "$WORK/rec0.json" 1791360000000 1759800000)"

# THE LIBRARY FINDS ITS OWN FOLDER WITH NO EXTERNAL COMMAND (claude-config#1098). It used dirname,
# so under a PATH holding nothing `cd ""` left it in the CALLER's folder and sleep_note ran
# whichever sleep-report.py sat there, or the installed one, rather than the copy beside it,
# without saying so. Asked from a folder that is not the library's, by an absolute and by a
# relative path, with bash named by its own path so nothing at all is looked up.
own_abs="$(cd "$WORK" && PATH=/nonexistent "$BASH" -c '. "$1" 2>/dev/null; printf "%s" "$_SLEEP_LIB_DIR"' _ "$LIB")"
check_eq "#1098 sourced by its full path under an empty PATH, it knows its own folder" "$DIR/lib" "$own_abs"
own_rel="$(cd "$DIR" && PATH=/nonexistent "$BASH" -c '. lib/sleep.sh 2>/dev/null; printf "%s" "$_SLEEP_LIB_DIR"')"
check_eq "#1098 and sourced by a relative path too" "$DIR/lib" "$own_rel"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
