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
check "warning: it names the total against the limit" has "$out" "9788 processes, more than half of its limit of 10666"
check "warning: the total and its limit are said once" test "$(python3 -c 'import json, sys; print(json.load(sys.stdin)["systemMessage"].count("limit of 10666"))' <<< "$out")" = 1
check "warning: it says what happens at the limit" has "$out" "At the limit no new process can start, and every hook stops."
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

printf 'episode\t1796277000\nwhy\ttotal\ntotal\t5400\t10666\t300\nnotified\tposted\t-\n' > "$COUNT/warning"
out="$(say s10)"
check "a warning with no command line and no row saying why: said as a fault" has "$out" "could not be read"
check "a warning with no command line and no row saying why: no blank command is named" lacks "$out" "line id"
printf 'episode\t1796277000\nwhy\ttotal\ntotal\t5400\t10666\t300\nunread\t5400\nnotified\tposted\t-\n' > "$COUNT/warning"
out="$(say s11)"
check "a warning in which every process was unread: the total is said" has "$out" "5400 processes, more than half of its limit of 10666"
check "a warning in which every process was unread: no blank command is named" lacks "$out" "line id"
printf 'episode\t1796277000\nwhy\ttotal\ntotal\t5400\t10666\t300\nunread\t0\nline\t22\tnode\t-\tfeedbeef01\t1796270000\t31000\nnotified\tposted\t-\n' > "$COUNT/warning"
out="$(say s12)"
check "a total with nothing unread: the top command is named" has "$out" "22 (node, line id feedbeef01)"
check "a total with nothing unread: it does not speak of unread processes" lacks "$out" "could not be read"
eased(){
  printf 'episode\t1796277000\nwhy\tline\ntotal\t900\t10666\t300\nunread\t0\npeak\t%s\tgit\tmerge\t0a1b2c3d4e\t%s\t2000\nline\t%s\tgit\tmerge\t0a1b2c3d4e\t1796276700\t20000\nnotified\tposted\t-\n' "$1" "$2" "$2" > "$COUNT/warning"
}
eased 1500 299
out="$(say s13)"
check "a command that eased to 299: its peak and its count now are both said" has "$out" "one command line (git merge, line id 0a1b2c3d4e) reached 1500 live copies, past the warning threshold of 300, and has 299 now"
check "a command that eased to 299: it is not said to be past the threshold" lacks "$out" "299 live copies"
check "a command under half the limit: the total against the limit is still said" has "$out" "Your user has 900 of its limit of 10666 processes; at the limit no new process can start"
check "a command that eased to 299: the ps line is still given" has "$out" "ps -o pid,ppid,lstart,command -p 20000"
eased 1500 300
out="$(say s14)"
check "a command at 300: said as past the threshold now" has "$out" "300 live copies of one command line (git merge, line id 0a1b2c3d4e), past the warning threshold of 300"
printf 'episode\t1796277000\nwhy\tline\ntotal\t900\t10666\t300\nline\t160\tgit\tmerge\t0a1b2c3d4e\t1796276700\t20000\nnotified\tposted\t-\n' > "$COUNT/warning"
out="$(say s15)"
check "a count that eased, in a file from the older counter with no peak: 160 is not said to be past the threshold" has "$out" "a command line passed the warning threshold of 300 earlier, and the most copies of one is 160 now"

peaks(){
  local why="$1" total="$2" unread="$3" peak="$4" peak_now="$5" peak_total="$6" row_count="$7" row_id="$8"
  printf 'episode\t1796277000\nwhy\t%s\ntotal\t%s\t10666\t300\nunread\t%s\npeak\t%s\tgit\tmerge\t0a1b2c3d4e\t%s\t%s\nline\t%s\tgit\tmerge\t%s\t1796276700\t20000\nnotified\tposted\t-\n' \
    "$why" "$total" "$unread" "$peak" "$peak_now" "$peak_total" "$row_count" "$row_id" > "$COUNT/warning"
}
CMD_REACHED="one command line (git merge, line id 0a1b2c3d4e) reached 1500 live copies, past the warning threshold of 300, and has 160 now"
TOTAL_REACHED="our user reached 6000 processes, more than half of its limit of 10666, and has 900 now"
peaks line 900 40 1500 160 2000 160 0a1b2c3d4e
out="$(say s16)"
check "an eased command beside 40 unread: its count is said to be of readable processes, with how many were not" has "$out" "$CMD_REACHED, counting only the processes that could be read: 40 could not be"
peaks line 900 0 1500 160 2000 160 0a1b2c3d4e
out="$(say s17)"
check "an eased command with nothing unread: nothing is said of unread processes" lacks "$out" "could be read"
check "an eased command whose total never reached half the limit: the total is not said to have" lacks "$out" "more than half"
peaks line+total 900 0 1500 160 6000 160 0a1b2c3d4e
out="$(say s18)"
check "a command and a total that both eased: the command's peak is said" has "$out" "$CMD_REACHED"
check "a command and a total that both eased: the total's peak is said" has "$out" "$TOTAL_REACHED"
peaks total 900 0 1500 160 6000 160 0a1b2c3d4e
out="$(say s19)"
check "the total was last over, after a command eased: the command's peak is said" has "$out" "$CMD_REACHED"
check "the total was last over, after a command eased: the total's peak is said" has "$out" "$TOTAL_REACHED"
peaks line 900 0 1500 160 6000 160 0a1b2c3d4e
out="$(say s20)"
check "the command was last over, after the total eased: the total's peak is said" has "$out" "$TOTAL_REACHED"
peaks total 900 0 22 22 6000 22 0a1b2c3d4e
out="$(say s21)"
check "only the total was ever over: the total's peak is said" has "$out" "$TOTAL_REACHED"
check "only the total was ever over: no command is said to have passed the threshold" lacks "$out" "threshold"
peaks line 2000 0 1500 400 2000 400 0a1b2c3d4e
out="$(say s22)"
check "a command still past the threshold after a higher peak: the peak is said" has "$out" "400 live copies of one command line (git merge, line id 0a1b2c3d4e), past the warning threshold of 300. It reached 1500 at its highest."
check "a command still past the threshold with nothing unread: nothing is said of unread processes" lacks "$out" "could be read"
peaks line 2000 1100 1500 400 2000 400 0a1b2c3d4e
out="$(say s24)"
check "a command still past the threshold after a higher peak, beside 1100 unread: its count is said to be of readable processes, with how many were not" has "$out" "It reached 1500 at its highest. The 400 counts only the processes that could be read: 1100 could not be."
peaks line 2000 0 1500 0 2000 400 feedbeef01
out="$(say s23)"
check "another command is past the threshold now: it is named" has "$out" "400 live copies of one command line (git merge, line id feedbeef01)"
check "another command is past the threshold now: the earlier one's peak is said" has "$out" "Another command line (git merge, line id 0a1b2c3d4e) reached 1500 live copies, and has 0 now."
past(){ printf 'line\t%s\tgit\tmerge\t%s\t1796276700\t20001\n' "$1" "$2" >> "$COUNT/warning"; }
peaks line 2000 0 1500 350 2000 400 feedbeef01
past 350 0a1b2c3d4e
out="$(say s25)"
check "two commands past the threshold, the second with the highest peak: the second is described" has "$out" "Another command line (git merge, line id 0a1b2c3d4e) reached 1500 live copies, and has 350 now."
check "two commands past the threshold, the second with the highest peak: it is not counted as a third" lacks "$out" "other line(s)"
past 320 cafecafe02
out="$(say s26)"
check "three commands past the threshold, one of them described: only the third is counted" has "$out" "1 other line(s) are past the threshold too."
peaks line 2000 0 1500 0 2000 400 feedbeef01
past 320 cafecafe02
out="$(say s27)"
check "the command with the highest peak is no longer past the threshold: the other one past it is still counted" has "$out" "1 other line(s) are past the threshold too."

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
