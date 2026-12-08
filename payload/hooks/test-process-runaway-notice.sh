#!/usr/bin/env bash
# process-runaway-notice.sh (claude-config#4036): the session notice that reads the resident process
# counter's warning file. Said once per session while a runaway stands; said once more, in a session
# that heard it begin, when it ends; an episode a session never heard is said once on this Mac after
# it ends, saying whether the table filled; an unreadable warning is said as a fault; no file is
# silence. The counter's files are planted here, never produced by running it.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$HERE/process-runaway-notice.sh"
. "$HERE/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/process-notice.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
COUNT="$WORK/process-count"; TOLD="$WORK/told"
mkdir -p "$COUNT" "$TOLD"
NOW=1796277600   # 2026-12-03 01:00:00 ET
say(){   # $1 = session id ("" for none)
  local payload='{"hook_event_name":"UserPromptSubmit"}'
  [ -n "$1" ] && payload="{\"session_id\":\"$1\",\"hook_event_name\":\"UserPromptSubmit\"}"
  printf '%s' "$payload" | env CLAUDE_PROCESS_COUNT_DIR="$COUNT" CLAUDE_PROCESS_NOTICE_STATE_DIR="$TOLD" \
    CLAUDE_PROCESS_NOTICE_NOW="$NOW" bash "$HOOK" 2>/dev/null
}
warning(){   # $1 = episode start, $2 = why
  printf 'episode\t%s\nwhy\t%s\ntotal\t9788\t10666\t300\nline\t9701\tgit\tmerge\t0a1b2c3d4e\t1796276700\t20000\nnotified\tposted\t-\n' "$1" "$2" > "$COUNT/warning"
}

# ==== 1. nothing on record: silence ====
out="$(say s1)"; rc=$?
check "no files: exits 0" test "$rc" -eq 0
check "no files: says nothing" test -z "$out"
rmdir "$COUNT"
out="$(say s1)"
check "no counter folder at all: says nothing" test -z "$out"
mkdir -p "$COUNT"

# ==== 2. a standing warning is said once per session ====
warning 1796276700 line
out="$(say s1)"
check "warning: it is said" has "$out" "9701"
check "warning: it names the program and first word" has "$out" "git merge"
check "warning: it names the line id" has "$out" "0a1b2c3d4e"
check "warning: it names the oldest start time in ET" has "$out" "12:45 AM ET"
check "warning: it names the oldest copy's process number" has "$out" "20000"
check "warning: it names the total against the limit" has "$out" "9788 of its limit of 10666"
check "warning: it says nothing was stopped" has "$out" "Nothing was stopped"
check "warning: it gives the ps line to see the whole command" has "$out" "ps -o pid,ppid,lstart,command -p 20000"
check "warning: it says the Mac notification was posted" has "$out" "notification was posted"
check "warning: it is a systemMessage Dan sees" has "$out" '"systemMessage"'
out="$(say s1)"
check "warning: the second prompt in the same session says nothing" test -z "$out"
out="$(say s2)"
check "warning: another session hears it" has "$out" "9701"

# ==== 3. its end is said once in the session that heard it ====
rm -f "$COUNT/warning"
printf '1796276700\t1796277300\t9701\tgit\tmerge\t0a1b2c3d4e\t10660\t10666\tyes\n' > "$COUNT/history"
out="$(say s1)"
check "ended: the session that heard it is told it ended" has "$out" "has ended"
check "ended: with its peak" has "$out" "9701"
check "ended: and that the table filled" has "$out" "filled"
out="$(say s1)"
check "ended: said only once" test -z "$out"

# ==== 4. an episode a session never heard is said once on this Mac ====
out="$(say s3)"
check "missed episode: a session that never heard it is told what happened" has "$out" "9701"
check "missed episode: including that the table filled" has "$out" "filled"
out="$(say s4)"
check "missed episode: said once on this Mac, not in every session" test -z "$out"
printf '1795600000\t1795600300\t400\tgit\tmerge\t0a1b2c3d4e\t500\t10666\tno\n' > "$COUNT/history"
out="$(say s5)"
check "an episode that ended more than a week ago is not said" test -z "$out"

# ==== 5. a total that passed half the limit ====
rm -f "$COUNT/history"
printf 'episode\t1796277000\nwhy\ttotal\ntotal\t5400\t10666\t300\nline\t22\tnode\t-\tfeedbeef01\t1796270000\t31000\nnotified\tno-notifier\t-\n' > "$COUNT/warning"
out="$(say s6)"
check "total: it says the user passed half its limit" has "$out" "half"
check "total: it names the total" has "$out" "5400"
check "total: a missing notifier is said, not hidden" has "$out" "no Mac notification"

# ==== 6. a warning that cannot be read is a fault, said once per session ====
printf 'garbage\n' > "$COUNT/warning"
out="$(say s7)"
check "unreadable: said as a fault" has "$out" "could not be read"
out="$(say s7)"
check "unreadable: said once in this session" test -z "$out"

# ==== 7. a payload with no session still says a standing warning ====
warning 1796277000 line
out="$(say "")"
check "no session: the warning is still said" has "$out" "9701"

# ==== 8. a byte that is not UTF-8 before the session id does not hide it ====
odd_locale=""
if . "$HERE/lib/test_bad_byte_locale.sh"; then odd_locale="$(bad_byte_locale)"
else fail=$((fail + 1)); echo "FAIL: lib/test_bad_byte_locale.sh is missing, so the rows of a payload that is not UTF-8 have no locale to run under"; fi
odd_payload="$(printf '{"prompt":"a\377b","session_id":"s9","hook_event_name":"UserPromptSubmit"}')"
if [ -z "$odd_locale" ]; then :
elif LC_ALL="$odd_locale" bash -c '[[ $1 =~ \"session_id\" ]]' _ "$odd_payload"; then
  echo "SUITE-PART-UNMEASURED: under $odd_locale bash's =~ reads past a byte that is not UTF-8 here, so whether the hook finds the session id after one is not measured"
else
  warning 1796277000 line
  out="$(printf '%s' "$odd_payload" | env LC_ALL="$odd_locale" CLAUDE_PROCESS_COUNT_DIR="$COUNT" CLAUDE_PROCESS_NOTICE_STATE_DIR="$TOLD" \
    CLAUDE_PROCESS_NOTICE_NOW="$NOW" bash "$HOOK" 2>/dev/null)"
  check "a byte that is not UTF-8 before the session id: the warning is said" has "$out" "9701"
  out="$(say s9)"
  check "a byte that is not UTF-8 before the session id: it was told to that session, so its next prompt says nothing" test -z "$out"
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
