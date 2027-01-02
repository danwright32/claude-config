#!/usr/bin/env bash
# Tests for the night's sleep report (claude-config#835): lib/sleep-report.py, which writes the
# report and the notes it is built from, and sleep_note in lib/sleep.sh, the one writer every phase
# hands its notes to.
#
# No report is written under a Downloads folder (#4613: Dan never reads it; the session that ends the
# night reads it for him). Every record here names its report in a Downloads folder of this suite's
# own, as /sleep did before #4613, and each report must land in the night's reports folder beside the
# notes, leaving that folder empty. HOME is pointed at the suite's folder too, and the real Downloads
# is searched at the end for any file newer than the suite's start that carries the stamp every
# record here writes into its report, to prove nothing reached it (L2, L322, L375). pmset and gh are
# stand-ins on PATH that log every call, so a stand-in that was never reached is seen (L143).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/sleep.sh"
PY="$DIR/lib/sleep-report.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check_eq(){ if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '${3:0:400}')"; fi; }
has(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (wanted '$2' in: ${3:0:1500})"; fi; }
lacks(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (did not want '$2' in: ${3:0:1500})"; fi; }

# The session this suite runs in must never stamp its own claude.ai link on the suite's notes (#1159):
# a case that wants one sets it.
unset CLAUDE_CODE_BRIDGE_SESSION_ID CLAUDE_CODE_SESSION_ID

if ! . "$LIB"; then
  echo "FAIL: $LIB could not be sourced"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# The real Downloads, which nothing here may write into. It has other writers: Dan, and his own
# sleep mode, which renders the night's real report there on every note, so it is busiest while
# overnight sessions run this suite. Counting it before and after blamed this suite for theirs (a
# real report deleted mid run read as "expected 1, got 0", #1054, L375). So this suite's writes are
# identified positively instead: every record it makes carries STAMP, which the report prints in its
# header, and only a file there that is newer than the moment this suite began AND carries STAMP is
# one this suite put there.
REAL_DOWNLOADS="$HOME/Downloads"
STAMP="sleep-report-suite-$(basename "$WORK")"
: > "$WORK/began"

# Stand-ins on PATH. Each logs its argv; what it answers is set by files in $WORK/fake.
FAKE="$WORK/fake"; BIN="$WORK/bin"; mkdir -p "$FAKE" "$BIN"
cat > "$BIN/pmset" <<'SH'
#!/bin/bash
echo "pmset $*" >> "$FAKE_DIR/calls"
[ -f "$FAKE_DIR/pmset.fail" ] && { echo "pmset: no power source" >&2; exit 1; }
cat "$FAKE_DIR/pmset.out"
SH
cat > "$BIN/gh" <<'SH'
#!/bin/bash
printf 'gh' >> "$FAKE_DIR/calls"; printf ' [%s]' "$@" >> "$FAKE_DIR/calls"; echo >> "$FAKE_DIR/calls"
# gh api <endpoint> reads gh-api-<the endpoint, each / ? = & as _>, and is not found when that file is absent.
if [ "$1" = api ]; then
  f="$FAKE_DIR/gh-api-$(printf '%s' "$2" | tr '/?=&' '____')"
  [ -f "$f.fail" ] && { cat "$f.fail" >&2; exit 1; }
  [ -f "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  cat "$f"; exit 0
fi
repo=""; kind="$1"
# gh pr view N reads gh-pr-view-<repo>-N, and is not found when that file is absent.
[ "$2" = view ] && kind="$1-view" && num="$3"
while [ $# -gt 0 ]; do [ "$1" = "-R" ] && repo="$2"; shift; done
f="$FAKE_DIR/gh-$kind-${repo//\//_}${num:+-$num}"
[ -f "$f.fail" ] && { cat "$f.fail" >&2; exit 1; }
if [ -n "${num:-}" ] && [ ! -f "$f" ]; then echo "no pull requests found" >&2; exit 1; fi
[ -f "$f" ] && cat "$f" || echo '[]'
SH
chmod +x "$BIN/pmset" "$BIN/gh"
export FAKE_DIR="$FAKE"
export PATH="$BIN:$PATH"
echo "Now drawing from 'AC Power'" > "$FAKE/pmset.out"

SINCE=1791430920000   # 11:42 PM ET on Wed Oct 7 2026
WOKE=1791457500000    # 7:05 AM ET on Thu Oct 8
SLEEPDIR="$WORK/hm/.claude/state/sleep"
DL="$WORK/hm/Downloads"
mkdir -p "$SLEEPDIR/ended"
record(){   # $1 = generation, $2 = workers as a JSON list, $3 = where (current or an ended file)
  # The folder carries STAMP, so every report rendered from this record names this run.
  printf '{"v":1,"generation":"%s","since":%s,"until":%s,"night":"2026-10-07","bootTime":1759800000,"report":"%s/Sleep report %s.md","startedBy":{"sessionId":"aaaa1111","cwd":"/r/repo/%s"},"workers":%s,"placeBefore":"home"}' \
    "$1" "$SINCE" "$((SINCE + 86400000))" "$DL" "$1" "$STAMP" "$2" > "$3"
}
# Where a report lands (#4613): the night's reports folder beside the notes, under the name recorded.
report_of(){ cat "$SLEEPDIR/reports/$1/Sleep report $1.md" 2>/dev/null; }
# The whole night's report, every session's notes in one, which the morning reads for Dan (#4613).
night_of(){ cat "$SLEEPDIR/notes/$1.report.md" 2>/dev/null; }
section_rows(){   # $1 = the report, $2 = a section's title: its rows, without the dash
  printf '%s\n' "$1" | sed -n "/^## $2\$/,/^## /p" | sed -n 's/^- //p'
}
notes_of(){ cat "$SLEEPDIR/notes/$1.jsonl" 2>/dev/null; }
py(){ HOME="$WORK/hm" SLEEP_REPORT_NOW_MS="${NOW:-$SINCE}" python3 "$PY" "$@"; }

# ---- /sleep writes the report at once, with its header (L10) ----
record g1 '["aaaa1111","bbbb2222"]' "$SLEEPDIR/current.json"
out="$(py start --record "$SLEEPDIR/current.json" --by aaaa1111 2>&1)"; rc=$?
check_eq "start succeeds" 0 "$rc"
r="$(report_of g1)"
has "the report exists from /sleep, titled by its night" "# Sleep report, night of Wed Oct 7" "$r"
has "the header gives the start in ET and the folder" "Started 11:42 PM ET on Wed Oct 7 in /r/repo" "$r"
has "the header gives the power state" "on AC power" "$r"
has "the header names the workers" "Overnight workers: 2 sessions (aaaa1111, bbbb2222)" "$r"
has "before wake it says it is not final" "Still asleep as of 11:42 PM ET on Wed Oct 7" "$r"
has "pmset was asked" "pmset -g batt" "$(cat "$FAKE/calls")"
check_eq "the start note is one JSON line naming the power" "start|on AC power|g1|$SINCE" \
  "$(notes_of g1 | python3 -c 'import json,sys; [print("%s|%s|%s|%s" % (j["kind"], j["power"], j["generation"], j["at"])) for j in map(json.loads, sys.stdin)]')"
check_eq "no temp file is left beside the report" "Sleep report g1.md" "$(ls -A "$SLEEPDIR/reports/g1")"
has "the whole night's report is written beside the notes from the first render (#4613)" "# Sleep report, night of Wed Oct 7" "$(night_of g1)"

echo "Now drawing from 'Battery Power'
 -InternalBattery-0 (id=1)	41%; discharging; 3:10 remaining present: true" > "$FAKE/pmset.out"
record g2 '[]' "$SLEEPDIR/ended/g2.json"
py start --record "$SLEEPDIR/ended/g2.json" --by aaaa1111 >/dev/null 2>&1
r="$(report_of g2)"
has "on battery is said with the charge" "on battery (41%)" "$r"
has "no worker is said as such" "No session was enrolled to work overnight." "$r"
touch "$FAKE/pmset.fail"
record g3 '[]' "$SLEEPDIR/ended/g3.json"
py start --record "$SLEEPDIR/ended/g3.json" --by aaaa1111 >/dev/null 2>&1
has "a power read that fails is said, never guessed" "power unknown (pmset: no power source)" "$(report_of g3)"
rm -f "$FAKE/pmset.fail"

# A report that cannot be written at /sleep is a failure, said (the report must exist).
printf '{"v":1,"generation":"g4","since":%s,"until":%s,"night":"2026-10-07","bootTime":1,"report":"%s/sleep-report.md","startedBy":{"sessionId":"a","cwd":"/r"},"workers":[],"placeBefore":"home"}' "$SINCE" "$((SINCE + 1))" "$DL" > "$SLEEPDIR/ended/g4.json"
mkdir -p "$SLEEPDIR/reports"; : > "$SLEEPDIR/reports/g4"
out="$(py start --record "$SLEEPDIR/ended/g4.json" --by a 2>&1)"; rc=$?
check_eq "a report that cannot be written fails start" 1 "$rc"
has "and says why" "the report could not be written" "$out"

# A record missing what the report needs is refused by name.
echo '{"v":1}' > "$WORK/thin.json"
out="$(py render --record "$WORK/thin.json" 2>&1)"; rc=$?
check_eq "a record with no generation is refused" 2 "$rc"
has "naming what is missing" "generation" "$out"

# ---- sleep_note: the one writer, append only, then the report again ----
CUR="$SLEEPDIR/current.json"
record g5 '["aaaa1111"]' "$CUR"
NOW_ASLEEP=$((SINCE + 1000))
note(){ HOME="$WORK/hm" SLEEP_REPORT_NOW_MS="${NOW:-$NOW_ASLEEP}" sleep_note "$1" "$CUR" "$NOW_ASLEEP" 1759800000; }
out="$(note '{"kind":"question","by":"aaaa1111","repo":"o/r","issue":12,"text":"Should the cache be per account?","options":["Yes, one cache per account","No, one cache for all"],"recommended":"Yes, one cache per account","reason":"Accounts never share data."}' 2>&1)"; rc=$?
check_eq "a note while asleep is written" 0 "$rc"
has "the report is rendered after the note" "Should the cache be per account?" "$(report_of g5)"
has "a question sits under its heading with its issue" "o/r#12" "$(report_of g5)"
note '{"kind":"lesson","by":"aaaa1111","text":"Read the schema first."}' >/dev/null 2>&1
check_eq "notes append, never replace" 2 "$(notes_of g5 | wc -l | tr -d ' ')"
check_eq "the writer stamps version, time and generation" "1|$NOW_ASLEEP|g5" \
  "$(notes_of g5 | tail -1 | python3 -c 'import json,sys; j=json.load(sys.stdin); print("%s|%s|%s" % (j["v"], j["at"], j["generation"]))')"

# The writer stamps the claude.ai link of the session writing the note, so what that session's
# subagents merge, whose bodies carry the same link, is credited to it at wake (#1159). Only an id of
# a link's shape is stamped.
link_of_last(){ notes_of g5 | tail -1 | python3 -c 'import json,sys; print(json.load(sys.stdin).get("link"))'; }
CLAUDE_CODE_BRIDGE_SESSION_ID=session_01Writer note '{"kind":"finding","by":"aaaa1111","text":"stamped"}' >/dev/null 2>&1
check_eq "the writing session's link is stamped on its note" "session_01Writer" "$(link_of_last)"
CLAUDE_CODE_BRIDGE_SESSION_ID='session_01x; rm -rf /' note '{"kind":"finding","by":"aaaa1111","text":"odd id"}' >/dev/null 2>&1
check_eq "an id not of a link's shape is never stamped" "None" "$(link_of_last)"
note '{"kind":"finding","by":"aaaa1111","text":"no session"}' >/dev/null 2>&1
check_eq "outside a session nothing is stamped" "None" "$(link_of_last)"

# The writer stamps `by`, the local id of the session writing the note, when the caller gave none,
# as it stamps the link (#1167): on 2026-10-12 every finding, question and issue note the overnight
# session wrote lacked one, so the report said "a session that did not say" and could not count that
# worker as heard from. Only an id of a local id's shape is stamped, and a `by` the caller gave is
# never replaced.
by_of_last(){ notes_of g5 | tail -1 | python3 -c 'import json,sys; print(json.load(sys.stdin).get("by"))'; }
U0="cccc0000-0000-4000-8000-00000000c0de"
CLAUDE_CODE_SESSION_ID=$U0 note '{"kind":"finding","text":"no by given"}' >/dev/null 2>&1
check_eq "the writing session's id is stamped as by when the caller gave none" "$U0" "$(by_of_last)"
CLAUDE_CODE_SESSION_ID=$U0 note '{"kind":"finding","by":"aaaa1111","text":"by given"}' >/dev/null 2>&1
check_eq "a by the caller gave is never replaced" "aaaa1111" "$(by_of_last)"
CLAUDE_CODE_SESSION_ID='cccc0000; rm -rf /' note '{"kind":"finding","text":"odd local id"}' >/dev/null 2>&1
check_eq "an id not of a local id's shape is never stamped as by" "None" "$(by_of_last)"
note '{"kind":"finding","text":"no session id"}' >/dev/null 2>&1
check_eq "outside a session no by is stamped" "None" "$(by_of_last)"
check_eq "and the note is written all the same" "no session id" "$(notes_of g5 | tail -1 | python3 -c 'import json,sys; print(json.load(sys.stdin).get("text"))')"

# Twenty writers at once: every line lands whole (append mode, one write per note).
# Each writer is this suite's own child, kept and reaped by name straight after the loop, and safe to
# keep (L1035, #2040): nothing is printed between their start and that wait.
writers=""
for i in $(seq 1 20); do
  note "{\"kind\":\"finding\",\"by\":\"w$i\",\"text\":\"finding $i\"}" >/dev/null 2>&1 &
  writers="$writers $!"
done
wait $writers
check_eq "twenty notes at once all land" 29 "$(notes_of g5 | wc -l | tr -d ' ')"
check_eq "and every line is whole JSON" 29 "$(notes_of g5 | python3 -c 'import json,sys; print(sum(1 for l in sys.stdin if json.loads(l)))')"
r="$(report_of g5)"
missing=""; for i in $(seq 1 20); do [[ "$r" == *"finding $i"$'\n'* || "$r" == *"finding $i" ]] || missing="$missing $i"; done
check_eq "the report after them carries every finding (#909)" "" "$missing"
# #1279: a before bed question left unasked or unanswered says why, so the morning names it.
note '{"kind":"question","by":"aaaa1111","repo":"o/r","issue":14,"text":"Keep the old flag?","why":"not asked: the 10 minutes for bedtime questions ran out"}' >/dev/null 2>&1
has "#1279 a question left before bed says why" "o/r#14: Keep the old flag? (left before bed: not asked: the 10 minutes for bedtime questions ran out)" "$(report_of g5)"

# #3056: the report lists what the morning is handed. On 2026-11-15 a note that said itself it
# asked nothing, noted once by repository and once by folder, was put to Dan as two questions, and a
# real question noted the same two ways was put twice. The pickers stopped that (#3018); the report
# still listed every row. A note that asks nothing is left out of the report, as Dan chose on
# 2026-11-16 over listing it under a heading of its own.
FYI3056='Build order for tonight: the schema change lands before the importer. This is not a question, nothing to answer.'
note '{"kind":"question","by":"aaaa1111","repo":"o/r","text":"'"$FYI3056"'"}' >/dev/null 2>&1
note '{"kind":"question","by":"aaaa1111","cwd":"/r/repo","questions":["'"$FYI3056"'"]}' >/dev/null 2>&1
note '{"kind":"question","by":"aaaa1111","repo":"o/r","issue":41,"text":"Apply the migration in PR #52?","options":["Apply it","Leave it"],"recommended":"Apply it","reason":"It is reviewed and green."}' >/dev/null 2>&1
note '{"kind":"question","by":"aaaa1111","cwd":"/r/repo","questions":["Apply the  migration in PR #52?"]}' >/dev/null 2>&1
note '{"kind":"question","by":"aaaa1111","cwd":"/r/repo","questions":["Merge #5 now? No decision needed on the rename."]}' >/dev/null 2>&1
r5="$(report_of g5)"
asks5="$(section_rows "$r5" "Questions for you")"
check_eq "#3056 a question noted by repository and by folder is listed once" 1 "$(printf '%s\n' "$asks5" | grep -c -F 'Apply the migration in PR #52?')"
has "#3056 with the repository and issue the first noting gave" "o/r#41: Apply the migration in PR #52?" "$asks5"
lacks "#3056 a note that says it asks nothing is not a question" "Build order for tonight" "$asks5"
lacks "#3056 a note that asks nothing is left out of the report entirely (Dan, 2026-11-16)" "Build order for tonight" "$r5"
has "#3056 a question beside a part that asks nothing about something else is still asked" "/r/repo: Merge #5 now? No decision needed on the rename." "$asks5"
note '{"kind":"question","by":"aaaa1111","cwd":"/r/repo","questions":[" "],"text":"Rename the queue?"}' >/dev/null 2>&1
note '{"kind":"question","by":"aaaa1111","cwd":"/r/other","questions":[]}' >/dev/null 2>&1
asks5="$(section_rows "$(report_of g5)" "Questions for you")"
has "#3056 review: a list with no words falls back to the note's text" "/r/repo: Rename the queue?" "$asks5"
has "#3056 review: a question with no words at all is still listed (L215)" "/r/other: (noted with no words)" "$asks5"

# #3056: the report and the morning pickers decide which notes are questions by one rule, held to one
# set of cases both suites run (L83, L342). The mod's suite runs them against notAQuestion and
# distinctQuestions; this runs the same cases against the report's own. Everything after each `=` is JSON.
# #4734: the writer's check of a bedtime question is held to the before bed picker's the same way.
# #5177: and so is what an Open questions line is (a decision, a statement, a question or None),
# which the picker reads before it asks and the filing gate before it files.
QFIX="$DIR/../mods/scope-modes/tests/night-question-fixtures.ts"
qfix_json(){ sed -n "/^export const $1 = /,/^]/p" "$QFIX" | sed "1s/^export const $1 = //"; }
qfix_out="$(python3 -B -c '
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("sleep_report", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
nq, dq, bq, ol = json.loads(sys.argv[2]), json.loads(sys.argv[3]), json.loads(sys.argv[4]), json.loads(sys.argv[5])
print("cases %d" % (len(nq) + len(dq) + len(bq) + len(ol)))
print("line cases %d" % len(ol))
for f in nq:
    got = m.not_a_question(f["text"], f.get("options"))
    if got != f["notAQuestion"]:
        print("MISMATCH not_a_question: %s (expected %s, got %s)" % (f["name"], f["notAQuestion"], got))
for f in dq:
    got = m.distinct_questions(f["questions"])
    if got != f["distinct"]:
        print("MISMATCH distinct_questions: %s (expected %s, got %s)" % (f["name"], json.dumps(f["distinct"]), json.dumps(got)))
for f in bq:
    got = m.bedtime_question_faults(f["note"])
    if got != f["faults"]:
        print("MISMATCH bedtime_question_faults: %s (expected %s, got %s)" % (f["name"], json.dumps(f["faults"]), json.dumps(got)))
for f in ol:
    got = m.open_line_kind(f["words"], f.get("item"))
    if got != f["kind"]:
        print("MISMATCH open_line_kind: %s (expected %s, got %s)" % (f["name"], f["kind"], got))
' "$PY" "$(qfix_json NOT_A_QUESTION_FIXTURES)" "$(qfix_json DISTINCT_FIXTURES)" "$(qfix_json BEDTIME_QUESTION_FIXTURES)" "$(qfix_json OPEN_LINE_FIXTURES)" 2>&1)"
check_eq "#3056 the shared question cases read as JSON, every one" "cases $(grep -c '"name": ' "$QFIX")" "$(printf '%s\n' "$qfix_out" | grep '^cases ')"
check_eq "#5177 the shared Open questions line cases are among them, every one" "line cases $(sed -n '/^export const OPEN_LINE_FIXTURES = /,/^]/p' "$QFIX" | grep -c '"name": ')" "$(printf '%s\n' "$qfix_out" | grep '^line cases ')"
# Counted on its own: a set read as empty gives 0 on both sides of the row above, which then passes.
line_cases="$(printf '%s\n' "$qfix_out" | sed -n 's/^line cases //p')"
if [[ "$line_cases" =~ ^[0-9]+$ && "$line_cases" -gt 0 ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #5177 the shared Open questions line cases are not an empty set (read ${line_cases:-none})"; fi
check_eq "#3056 the report decides every shared question case as the pickers do" "" "$(printf '%s\n' "$qfix_out" | grep -v -E '^(line )?cases ')"

# Two renders out of order, made to happen every time (#909): the first note's render reads the
# notes and is then held before it replaces the report; a second note lands and renders. The held
# render must never put back a report that is missing the second note. Each wait is on a marker
# the render drops, with a deadline, never a fixed sleep.
PAUSE="$WORK/pause"; MARKS="$WORK/marks"; mkdir -p "$PAUSE" "$MARKS"
# Each wait below polls every 0.05 s (a setting, not a measurement) with the one hang ceiling (its old ceiling was a setting a loaded Mac
# can reach, #1679). Each condition is written out at the call: one handed through a function of this
# suite is a condition the Slack drafts gate cannot read (#2538).
SLEEP_REPORT_PAUSE="$PAUSE" SLEEP_REPORT_MARKS="$MARKS" note '{"kind":"finding","by":"a","text":"held render A"}' >/dev/null 2>&1 &
held=$!
hang_wait 'ls "$MARKS"/paused.* >/dev/null 2>&1' 0.05 || { fail=$((fail + 1)); echo "FAIL: the held render never reached its pause"; }
SLEEP_REPORT_MARKS="$MARKS" note '{"kind":"finding","by":"b","text":"late note B"}' >/dev/null 2>&1 &
late=$!
# The late note either finishes its render, or waits for the held one's: either way it has acted.
hang_wait '! kill -0 "$late" 2>/dev/null || ls "$MARKS"/waiting.* >/dev/null 2>&1' 0.05 || { fail=$((fail + 1)); echo "FAIL: the late note neither rendered nor waited"; }
touch "$PAUSE/go"
wait "$held" "$late"
has "a render held after reading never replaces a newer one (#909)" "late note B" "$(report_of g5)"
has "and the held note is there too" "held render A" "$(report_of g5)"

# A note whose render gives up is still in the report: the render holding the lock looks again
# once it has written, and renders again while the notes have grown since it read them (#909).
rm -f "$PAUSE/go" "$MARKS"/paused.* "$MARKS"/waiting.*
SLEEP_REPORT_PAUSE="$PAUSE" SLEEP_REPORT_MARKS="$MARKS" note '{"kind":"finding","by":"a","text":"held render C"}' >/dev/null 2>&1 &
held=$!
hang_wait 'ls "$MARKS"/paused.* >/dev/null 2>&1' 0.05 || { fail=$((fail + 1)); echo "FAIL: the held render never reached its pause"; }
out="$(SLEEP_REPORT_LOCK_S=1 note '{"kind":"finding","by":"b","text":"gave up note D"}' 2>&1)"
has "the note behind the held render gave up its own render" "so this one gave up" "$out"
touch "$PAUSE/go"
wait "$held"
has "and the held render, looking again, put it in the report" "gave up note D" "$(report_of g5)"

# A render that cannot take its turn within the deadline gives up and says so; its note is written.
LOCKF="$SLEEPDIR/notes/g5.render.lock"
python3 -c 'import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
time.sleep(60)' "$LOCKF" "$MARKS/holder" &
holder=$!
hang_wait '[ -e "$MARKS/holder" ]' 0.05 || { fail=$((fail + 1)); echo "FAIL: the stand in holder never took the lock"; }
before="$(notes_of g5 | wc -l | tr -d ' ')"
out="$(SLEEP_REPORT_LOCK_S=1 note '{"kind":"finding","by":"c","text":"behind a held lock"}' 2>&1)"; rc=$?
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
check_eq "a note whose render cannot take its turn is still written" 0 "$rc"
check_eq "and its line is there" "$((before + 1))" "$(notes_of g5 | wc -l | tr -d ' ')"
has "and the render that gave up says so" "held it for 1 seconds, so this one gave up" "$out"

# A lock that cannot even be opened is a refusal said in words, never a traceback.
rm -f "$LOCKF"; mkdir "$LOCKF"
out="$(py render --record "$CUR" 2>&1)"; rc=$?
rmdir "$LOCKF"
check_eq "a render whose lock cannot be opened fails" 1 "$rc"
has "and says why" "the report's render lock could not be opened" "$out"
lacks "never as a traceback" "Traceback" "$out"

# A garbled bound setting never costs a note: it falls back to its default.
out="$(SLEEP_REPORT_GH_TOTAL_S=abc note '{"kind":"finding","by":"aaaa1111","text":"garbled bound"}' 2>&1)"; rc=$?
check_eq "a note is written whatever the GitHub bound setting says" 0 "$rc"
has "and landed" "garbled bound" "$(notes_of g5)"

# Refusals write nothing.
before="$(notes_of g5 | wc -l | tr -d ' ')"
out="$(note 'not json' 2>&1)"; rc=$?
check_eq "a note that is not JSON is refused" 1 "$rc"
has "and says so" "not JSON" "$out"
out="$(note '{"text":"no kind"}' 2>&1)"; rc=$?
check_eq "a note with no kind is refused" 1 "$rc"
out="$(note '{"kind":"Bad Kind!"}' 2>&1)"; rc=$?
check_eq "a kind that is not a plain word is refused" 1 "$rc"
out="$(note '{"kind":"done","pr":"12","repo":"o/r"}' 2>&1)"; rc=$?
check_eq "a PR that is not a number is refused at the writer" 1 "$rc"
has "naming the field" "the note's pr must be a number" "$out"
out="$(note '{"kind":"done","issue":3,"repo":["o","r"]}' 2>&1)"; rc=$?
check_eq "a repo that is not text is refused at the writer" 1 "$rc"
# #2011: a done note is what credits a merge or a close at wake, checked against GitHub by its repo
# and number, so one naming no repository GitHub can be asked about, or neither a PR nor an issue,
# is refused while the session can still write it whole, rather than shown unchecked in the morning.
out="$(note '{"kind":"done","pr":12,"text":"merged"}' 2>&1)"; rc=$?
check_eq "#2011 a done note naming no repo is refused" 1 "$rc"
has "#2011 naming the fields it needs" "a done note must name repo as owner/name and the pr or issue it finished" "$out"
out="$(note '{"kind":"done","repo":"o/r","text":"merged"}' 2>&1)"; rc=$?
check_eq "#2011 a done note naming neither a PR nor an issue is refused" 1 "$rc"
has "#2011 and says a step that finished neither is progress" "kind progress" "$out"
out="$(note '{"kind":"done","repo":"just-a-name","pr":12,"text":"merged"}' 2>&1)"; rc=$?
check_eq "#2011 a done note whose repo is not owner/name is refused" 1 "$rc"
# #1771: a question about an issue is asked before bed in a dialog, so it carries the answers Dan
# picks from. Fewer than two (none, one, blanks, or one answer twice) is refused at the writer.
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?"}' 2>&1)"; rc=$?
check_eq "#1771 a question about an issue with no options is refused" 1 "$rc"
has "#1771 naming what it needs" "at least two answers Dan can pick" "$out"
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?","options":["Short"," ","Short"]}' 2>&1)"; rc=$?
check_eq "#1771 one answer, a blank and the same answer again is refused" 1 "$rc"
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?","options":"Short or Long"}' 2>&1)"; rc=$?
check_eq "#1771 options that are not a list are refused" 1 "$rc"
# #4734: a bedtime question is a question Dan can answer, with answers that each say what picking it
# does, and the one the session thinks best marked with why. Each refusal names every field to fix,
# so the session can write it again in one go.
GOOD4734='"options":["Keep the short copy","Use the long copy"],"recommended":"Keep the short copy","reason":"It fits on one line."'
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?","options":["Keep the short copy","Use the long copy"]}' 2>&1)"; rc=$?
check_eq "#4734 a question with answers and no recommendation is refused" 1 "$rc"
has "#4734 naming the recommended answer and its reason as what it needs" "recommended must name the answer you think best, with reason as one line of why" "$out"
has "#4734 and the preference it may give in place of one" "preference as true" "$out"
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"The copy is ready for your sign off.",'"$GOOD4734"'}' 2>&1)"; rc=$?
check_eq "#4734 a status line noted as a question is refused" 1 "$rc"
has "#4734 saying a question mark must end it or one of its sentences" "with a question mark ending it or one of its sentences" "$out"
has "#4734 and where information for Dan goes instead" "kind finding" "$out"
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"How many agents may run?","options":["5","4"],"recommended":"4","reason":"It is the rule."}' 2>&1)"; rc=$?
check_eq "#4734 bare answers that say nothing of what happens are refused" 1 "$rc"
has "#4734 naming the answers that say nothing" 'each answer must say what happens if Dan picks it, and "5", "4" do not' "$out"
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?","options":["Keep the short copy","Use the long copy"],"recommended":"The medium copy"}' 2>&1)"; rc=$?
check_eq "#4734 a recommended answer not among the answers, with no reason, is refused" 1 "$rc"
has "#4734 naming the answer it named" 'recommended must be one of the options word for word, got "The medium copy"' "$out"
has "#4734 and the missing reason in the same refusal" "reason must say in one line why the recommended answer is best" "$out"
out="$(note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?","options":["Keep the short copy","Use the long copy"],"recommended":"Keep the short copy","reason":"It fits.","preference":true}' 2>&1)"; rc=$?
check_eq "#4734 a recommendation and a preference both are refused" 1 "$rc"
has "#4734 saying to give one" "give one or the other" "$out"
check_eq "no refused note was written" "$before" "$(notes_of g5 | wc -l | tr -d ' ')"
# What may still go without: a question naming no issue (a refused question, #841, and a repository
# closed for the night, #843), which no dialog asks; and one the before bed round left, which says
# why and carries whatever choices the question had (an older note had none).
note '{"kind":"question","cwd":"/r","questions":["Merge PR #31?"]}' >/dev/null 2>&1; rc=$?
check_eq "#1771 a question naming no issue needs no options" 0 "$rc"
note '{"kind":"question","repo":"o/r","issue":14,"text":"Which copy?","why":"you skipped it"}' >/dev/null 2>&1; rc=$?
check_eq "#1771 a question the before bed round left, with why, needs no options" 0 "$rc"
note '{"kind":"question","repo":"o/r","issue":12,"text":"Which copy?",'"$GOOD4734"'}' >/dev/null 2>&1; rc=$?
check_eq "#4734 a question with two answers, the one recommended and why, is written" 0 "$rc"
check_eq "#4734 the note keeps its recommended answer and reason for the picker" "Keep the short copy|It fits on one line." \
  "$(notes_of g5 | tail -1 | python3 -c 'import json,sys; j=json.load(sys.stdin); print("%s|%s" % (j["recommended"], j["reason"]))')"
note '{"kind":"question","repo":"o/r","issue":12,"text":"Which color should the band be?","options":["A deep blue band","A dark gray band"],"preference":true}' >/dev/null 2>&1; rc=$?
check_eq "#4734 a choice that is only Dan's preference, saying so in place of a recommendation, is written" 0 "$rc"
note '{"kind":"question","repo":"o/r","issue":12,"text":"Key by folder, by branch, or by both? A branch can move between folders.",'"$GOOD4734"'}' >/dev/null 2>&1; rc=$?
check_eq "#4734 a question with its context after the question mark is written" 0 "$rc"
before="$(notes_of g5 | wc -l | tr -d ' ')"
out="$(HOME="$WORK/hm" sleep_note '{"kind":"finding","text":"late"}' "$CUR" "$((SINCE + 86400000))" 1759800000 2>&1)"; rc=$?
check_eq "a note when the Mac is not asleep is refused" 1 "$rc"
has "naming the state the record is in" "expired" "$out"
check_eq "and wrote nothing" "$before" "$(notes_of g5 | wc -l | tr -d ' ')"

# A report that cannot be rendered never loses the note: written, said, and exit 0 so nobody retries it.
mv "$SLEEPDIR/reports/g5" "$WORK/g5-aside"; : > "$SLEEPDIR/reports/g5"
out="$(note '{"kind":"finding","by":"aaaa1111","text":"kept"}' 2>&1)"; rc=$?
check_eq "a note whose report cannot be rendered still succeeds" 0 "$rc"
has "and the render failure is said" "the note was written, but the report could not be rendered" "$out"
has "the note is there" "kept" "$(notes_of g5)"
rm -f "$SLEEPDIR/reports/g5"; mv "$WORK/g5-aside" "$SLEEPDIR/reports/g5"

# ---- the report at wake: done from GitHub, cross checked against notes (L78) ----
record g6 '["aaaa1111","bbbb2222","cccc3333","dddd4444"]' "$SLEEPDIR/ended/g6.json"
N="$SLEEPDIR/notes/g6.jsonl"
mkdir -p "$SLEEPDIR/notes"
{
  echo '{"v":1,"kind":"start","at":'"$SINCE"',"by":"aaaa1111","power":"on AC power","generation":"g6"}'
  echo '{"v":1,"kind":"claim","at":1791442800000,"by":"aaaa1111","repo":"o/r","issue":12,"generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443000000,"by":"aaaa1111","repo":"o/r","issue":12,"pr":34,"text":"Cache split by account","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443100000,"by":"aaaa1111","repo":"o/r","issue":13,"pr":36,"text":"Said done but not merged","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443150000,"by":"aaaa1111","repo":"o/r","pr":38,"text":"Merged but the search lags","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443160000,"by":"aaaa1111","repo":"o/r","pr":39,"text":"Cannot be confirmed","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443170000,"by":"bbbb2222","repo":"o/r","pr":39,"text":"Noted twice","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443180000,"by":"aaaa1111","repo":"o/q","pr":5,"text":"Half read","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443182000,"by":"aaaa1111","repo":"o/r","pr":"--web","text":"A flag for a number","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443183000,"by":"aaaa1111","repo":"o/q","text":"Paired on a review","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443184000,"by":"aaaa1111","repo":"o/r","pr":[1,2],"issue":{"n":3},"text":"Odd shapes","generation":"g6"}'
  echo '{"v":1,"kind":"question","at":1791443185000,"by":"aaaa1111","cwd":"/r/repo","questions":["Merge PR #31, the wording change?","Keep the old flag?"],"generation":"g6"}'
  echo '{"v":1,"kind":"save","at":1791443186000,"by":"aaaa1111","files":["~/.claude/CLAUDE.md"],"rule":"Always ask first.","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443190000,"by":"aaaa1111","text":"Tidied the scratch notes","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791443195000,"by":"aaaa1111","repo":"o/r","text":"Answered a review","generation":"g6"}'
  echo '{"v":1,"kind":"claim","at":1791443200000,"by":"bbbb2222","repo":"o/r","issue":20,"generation":"g6"}'
  echo '{"v":1,"kind":"claim","at":1791443300000,"by":"bbbb2222","repo":"o/r","issue":21,"generation":"g6"}'
  echo '{"v":1,"kind":"parked","at":1791443400000,"by":"bbbb2222","repo":"o/r","issue":21,"branch":"fix-21","text":"Two hours with no fix","generation":"g6"}'
  echo '{"v":1,"kind":"heartbeat","at":1791455100000,"by":"aaaa1111","usage":{"costUsd":1.25,"rateLimits":[{"kind":"five_hour","percentUsed":100},{"kind":"seven_day","percentUsed":61}]},"generation":"g6"}'
  echo '{"v":1,"kind":"heartbeat","at":1791456900000,"by":"bbbb2222","usage":{"costUsd":2.25},"generation":"g6"}'
  echo '{"v":1,"kind":"heartbeat","at":1791443000000,"by":"dddd4444","generation":"g6"}'
  echo '{"v":1,"kind":"stopped","at":1791443500000,"by":"dddd4444","text":"queue empty","generation":"g6"}'
  echo '{"v":1,"kind":"wait","at":1791444000000,"by":"aaaa1111","minutes":5,"error":"rate_limit","generation":"g6"}'
  echo '{"v":1,"kind":"wait","at":1791444300000,"by":"aaaa1111","minutes":10,"error":"server_error","generation":"g6"}'
  echo '{"v":1,"kind":"wait","at":1791444600000,"by":"aaaa1111","minutes":20.0,"error":"rate_limit","generation":"g6"}'
  echo '{"v":1,"kind":"issue","at":1791444400000,"by":"aaaa1111","repo":"o/r","title":"Cache misses on cold start","priority":"p2","labels":["perf"],"milestone":"Ungrouped","text":"Seen while fixing 12","generation":"g6"}'
  echo '{"v":1,"kind":"mystery","at":1791444500000,"by":"aaaa1111","text":"a kind nobody renders yet","generation":"g6"}'
  echo 'this line is broken'
  echo '{"v":1,"kind":"claim","at":1791444600000,"by":"aaaa1111","repo":"o/s","issue":3,"generation":"g6"}'
  echo '{"v":1,"kind":"failed","at":1791444700000,"by":"aaaa1111","repo":"o/s","issue":3,"text":"Classifier refused the push","generation":"g6"}'
  # The driver's circuit breaker ended o/r#22 as failed while a subagent finished it; once a
  # merged pull request closed it, the queue let the holder's done land over that end (#1119).
  echo '{"v":1,"kind":"claim","at":1791444800000,"by":"aaaa1111","repo":"o/r","issue":22,"generation":"g6"}'
  echo '{"v":1,"kind":"failed","at":1791444900000,"by":"aaaa1111","repo":"o/r","issue":22,"text":"circuit breaker: 22 minutes of active time with no new commit, merge, claim or note","driver":true,"generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791445000000,"by":"aaaa1111","repo":"o/r","issue":22,"text":"closed by merged PR #40 after it was ended failed","replaces":"failed","pr":40,"generation":"g6"}'
  # A plain done after another session's failure is no replacement GitHub confirmed: the failure stands.
  echo '{"v":1,"kind":"failed","at":1791445100000,"by":"bbbb2222","repo":"o/r","issue":23,"text":"tests would not build","generation":"g6"}'
  echo '{"v":1,"kind":"done","at":1791445200000,"by":"aaaa1111","repo":"o/r","issue":23,"text":"finished it later","generation":"g6"}'
  # Noted done overnight, but merged only after wake (#1167).
  echo '{"v":1,"kind":"done","at":1791445300000,"by":"aaaa1111","repo":"o/r","pr":42,"text":"Merged in the morning","generation":"g6"}'
  # Noted done overnight, but merged before sleep began, while the merge was under way (#2766).
  echo '{"v":1,"kind":"done","at":1791445400000,"by":"aaaa1111","repo":"o/r","pr":43,"text":"Merged as sleep began","generation":"g6"}'
  echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"eeee5555","generation":"g6"}'
} > "$N"
echo '[{"number":34,"title":"Split cache","url":"https://github.com/o/r/pull/34","mergedAt":"2026-10-08T07:05:00Z"},{"number":35,"title":"Nobody noted","url":"https://github.com/o/r/pull/35","mergedAt":"2026-10-08T08:00:00Z"},{"number":30,"title":"Before sleep","url":"https://github.com/o/r/pull/30","mergedAt":"2026-10-07T20:00:00Z"},{"number":41,"title":"After wake","url":"https://github.com/o/r/pull/41","mergedAt":"2026-10-08T12:32:00Z"}]' > "$FAKE/gh-pr-o_r"
echo '[{"number":12,"title":"Cache per account","url":"https://github.com/o/r/issues/12","closedAt":"2026-10-08T07:06:00Z","stateReason":"COMPLETED"},{"number":22,"title":"Finished by a subagent","url":"https://github.com/o/r/issues/22","closedAt":"2026-10-08T07:10:00Z","stateReason":"COMPLETED"},{"number":24,"title":"Closed in the daytime","url":"https://github.com/o/r/issues/24","closedAt":"2026-10-08T13:00:00Z","stateReason":"COMPLETED"}]' > "$FAKE/gh-issue-o_r"
echo '{"number":36,"title":"Not merged","mergedAt":null}' > "$FAKE/gh-pr-view-o_r-36"
echo '{"number":38,"title":"Lagging search","mergedAt":"2026-10-08T07:30:00Z"}' > "$FAKE/gh-pr-view-o_r-38"
echo 'HTTP 502: Bad Gateway' > "$FAKE/gh-pr-view-o_r-39.fail"
echo '{"number":42,"title":"Morning merge","mergedAt":"2026-10-08T12:40:00Z"}' > "$FAKE/gh-pr-view-o_r-42"
echo '{"number":43,"title":"Under way at bedtime","mergedAt":"2026-10-08T03:30:00Z"}' > "$FAKE/gh-pr-view-o_r-43"
echo '[{"number":5,"title":"Half","url":"u","mergedAt":"2026-10-08T03:40:00.123-04:00"}]' > "$FAKE/gh-pr-o_q"
echo 'HTTP 500' > "$FAKE/gh-issue-o_q.fail"
echo 'HTTP 502: Bad Gateway' > "$FAKE/gh-pr-o_s.fail"
echo 'HTTP 503: Service Unavailable' > "$FAKE/gh-issue-o_s.fail"
: > "$FAKE/calls"
out="$(NOW=$WOKE py render --record "$SLEEPDIR/ended/g6.json" --final 2>&1)"; rc=$?
check_eq "the final render succeeds though one repo could not be read" 0 "$rc"
r="$(report_of g6)"
has "it says when sleep ended" "Woke at 7:05 AM ET on Thu Oct 8" "$r"
lacks "and no longer says still asleep" "Still asleep" "$r"
has "a merged PR a note named is done" "o/r PR #34 Split cache" "$r"
has "a closed issue is done" "o/r issue #12 Cache per account" "$r"
lacks "a PR merged before sleep is not done tonight" "PR #30" "$r"
has "a PR merged with no note is flagged" "o/r PR #35 merged with no session accounting for it" "$r"
has "a note saying done that GitHub does not show merged at all is flagged" "o/r PR #36 was noted done, but GitHub does not show it merged." "$r"
# #2766: on 2026-11-11 two pull requests merged 46 and 32 minutes before sleep began were put to Dan
# as not merged. A noted done is checked for merged at any time, and listed only when it is not.
has "a PR noted done that merged before sleep began is said under Done (#2766)" "o/r PR #43 was noted done and merged 11:30 PM ET, before sleep began" "$(section_rows "$r" 'Done')"
lacks "and is never put to Dan as not merged (#2766)" "PR #43 was noted done, but" "$r"
lacks "no flag says since sleep began any more (#2766)" "since sleep began" "$r"
has "the missed run of the overnight check is said when it left no record (#2766)" "The overnight check left no record that it ran, so what was done on GitHub overnight was not read." "$(section_rows "$r" 'Needs a look')"
has "only after reading that PR by its number" "[pr] [view] [36] [-R] [o/r]" "$(cat "$FAKE/calls")"
has "a noted PR the search missed but its own read shows merged is done, not accused (L1014)" "o/r PR #38 Lagging search, merged 3:30 AM ET (found by its number" "$r"
lacks "and is not flagged" "PR #38 was noted done" "$r"
has "a noted PR GitHub cannot confirm says so, never accuses" "o/r PR #39 was noted done, and GitHub could not confirm it: HTTP 502: Bad Gateway" "$r"
check_eq "one PR noted twice is read by its number once" 1 "$(grep -c '\[pr\] \[view\] \[39\]' "$FAKE/calls")"
check_eq "and flagged once" 1 "$(printf '%s\n' "$r" | grep -c 'PR #39 was noted done')"
has "with only the issue list failing, the PR list still checks a PR note" "o/q PR #5 Half, merged 3:40 AM ET" "$r"
lacks "and the PR is not repeated as unchecked" "PR #5: Half read (as noted, unchecked)" "$r"
has "the failed issue list is said, naming the read that failed (#926)" "Issues could not be read from GitHub for o/q: HTTP 500." "$r"
has "a done note naming no repo is kept, said as unchecked" "a repo not named: Tidied the scratch notes (as noted, unchecked: it names no repo GitHub can be asked about)" "$r"
has "a done note naming no PR or issue is kept, said as unchecked" "o/r: Answered a review (as noted, unchecked: it names no PR or issue)" "$r"
has "a repo whose two reads failed for different reasons is one line giving each reason (#926)" "PRs and issues could not be read from GitHub for o/s (PRs: HTTP 502: Bad Gateway; issues: HTTP 503: Service Unavailable)." "$r"
check_eq "and is said once, never once per read (#926)" 1 "$(printf '%s\n' "$r" | grep -c 'could not be read from GitHub for o/s')"
calls="$(cat "$FAKE/calls")"
has "gh is asked for merged PRs with an explicit limit" "[pr] [list] [-R] [o/r] [--state] [merged]" "$calls"
has "with the limit" "[--limit] [200]" "$calls"
has "searching from the moment sleep began to the woke note's time (#1167)" "[merged:2026-10-08T03:42:00Z..2026-10-08T11:05:00Z]" "$calls"
has "and closed issues the same way" "[closed:2026-10-08T03:42:00Z..2026-10-08T11:05:00Z]" "$calls"
# Rendered after wake, the night's report never takes the daytime's work as its own (#1167): on
# 2026-10-12 a render at 3 PM ET listed PR #1127, merged 8:32 AM ET after wake, under Done. The
# stand in answers past the search, so the script's own predicate is what is tested (L1014).
lacks "a PR merged after wake is not the night's" "PR #41" "$r"
lacks "nor an issue closed after wake" "issue #24" "$r"
has "a PR noted done but merged only after wake is said as such, under Done (#2766)" "o/r PR #42 was noted done and merged 8:40 AM ET, after the night ended at 7:05 AM ET" "$(section_rows "$r" 'Done')"
lacks "and is never listed as done overnight" "PR #42 Morning merge" "$r"
lacks "nor put to Dan, since it merged (#2766)" "PR #42 was noted done, but" "$r"
check_eq "GitHub is asked about exactly the repos the notes name, no other" "o/q o/r o/s" \
  "$(printf '%s\n' "$calls" | grep '\[list\]' | sed -n 's/.*\[-R\] \[\([^]]*\)\].*/\1/p' | sort -u | tr '\n' ' ' | sed 's/ $//')"
# Heartbeats and claims (L13, L98).
has "a worker silent past 30 minutes ended unexpectedly" "Session aaaa1111 ended unexpectedly: last heard 6:25 AM ET, 40 minutes before the end" "$r"
lacks "a worker heard 10 minutes before is fine" "Session bbbb2222 ended" "$r"
has "a worker that never wrote a note is flagged" "Session cccc3333 ended unexpectedly: it never wrote a note" "$r"
lacks "a worker that said it stopped is fine" "Session dddd4444 ended" "$r"
has "a claim with no done, parked or failed note ended unexpectedly" "o/r#20, claimed by bbbb2222 at 3:06 AM ET, ended unexpectedly" "$r"
lacks "a parked claim is not flagged" "o/r#21, claimed" "$r"
lacks "a failed claim is not flagged" "o/s#3, claimed" "$r"
has "parked work is listed with its branch" "Parked o/r#21 (branch fix-21): Two hours with no fix" "$r"
has "failed work is listed" "Failed o/s#3: Classifier refused the push" "$r"
has "an issue the breaker ended as failed and a merged PR then closed is done (#1119)" "o/r issue #22 Finished by a subagent" "$r"
lacks "and is never also listed as failed" "Failed o/r#22" "$r"
lacks "nor as ended unexpectedly" "o/r#22, claimed" "$r"
has "a failure a plain done followed, not the queue's confirmed replacement, is still listed (lessons review of 162acef)" "Failed o/r#23: tests would not build" "$r"
has "a proposed issue is listed" "Cache misses on cold start" "$r"
has "a proposed issue carries its priority, labels and milestone, for the session that files it (#837, #5715)" "o/r: Cache misses on cold start (p2, perf, milestone Ungrouped). Seen while fixing 12" "$r"
has "a PR that is not a number is flagged" 'o/r PR "--web" was noted done, but that is not a PR number, so GitHub was not asked' "$r"
lacks "and never reaches gh" "[--web]" "$(cat "$FAKE/calls")"
has "a PR held as a list in an old note is flagged, never breaking the report" 'o/r PR "[1, 2]" was noted done, but that is not a PR number' "$r"
check_eq "a done note naming neither, in a repo whose issue list failed, is listed once" 1 "$(printf '%s\n' "$r" | grep -c 'Paired on a review')"
has "a refused question scope modes noted is listed with its folder (#841)" "/r/repo: Merge PR #31, the wording change?" "$r"
has "every question in it, not only the first" "/r/repo: Keep the old flag?" "$r"
has "a save held for Dan is listed (#841)" "Always ask first., to ~/.claude/CLAUDE.md" "$r"
has "each wait is noted" "Waited 5 minutes from 3:20 AM ET (rate_limit)" "$r"
has "every wait, not only the first" "Waited 10 minutes from 3:25 AM ET (server_error)" "$r"
has "a whole number of minutes written as a float reads as a whole number" "Waited 20 minutes from 3:30 AM ET (rate_limit)" "$r"
has "paid usage is summed over each session's latest reading" 'Paid usage: $3.50' "$r"
has "the 5 hour limit passed is said" "5 hour limit: reached 100% (aaaa1111 at 6:25 AM ET)" "$r"
has "a kind no section knows is still shown" "a kind nobody renders yet" "$r"
has "a line that cannot be read is counted, never dropped" "1 line of the notes could not be read" "$r"

# ---- what the report says needs Dan, beside the notes for the morning (#1665) ----
# On 2026-10-24 the report's Needs a look and Parked and failed never reached the waking session,
# which is handed only the notes. So every render writes those two sections' rows beside the notes,
# from the same build that wrote the report, each Parked and failed row with the session, repository
# and folder it came from, so the morning hands each one to the session it belongs to.
needs_rows(){   # $1 = the needs file: one line per row, section|by|repo|text
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); [print("%s|%s|%s|%s" % (r["section"], r.get("by") or "", r.get("repo") or "", r["text"])) for r in d["rows"]]' "$1" 2>&1
}
NEEDS="$SLEEPDIR/notes/g6.needs.json"
check_eq "the final render writes what needs Dan beside the notes, marked final" "True" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["final"])' "$NEEDS" 2>&1)"
check_eq "every Needs a look row of the report is there, in its order" "$(section_rows "$r" 'Needs a look')" \
  "$(needs_rows "$NEEDS" | sed -n 's/^look|[^|]*|[^|]*|//p')"
check_eq "every Parked and failed row of the report is there, in its order" "$(section_rows "$r" 'Parked and failed')" \
  "$(needs_rows "$NEEDS" | sed -n 's/^parked|[^|]*|[^|]*|//p')"
has "a parked row carries the session and repository that parked it" "parked|bbbb2222|o/r|Parked o/r#21 (branch fix-21): Two hours with no fix" "$(needs_rows "$NEEDS")"
has "a failed row too" "parked|aaaa1111|o/s|Failed o/s#3: Classifier refused the push" "$(needs_rows "$NEEDS")"
lacks "a failure the queue replaced with a done is not handed over either (#1119)" "Failed o/r#22" "$(needs_rows "$NEEDS")"
check_eq "every row says which repository it is about, or that it is about none (#4931)" "0 rows leave it out" \
  "$(python3 -c 'import json,sys; print("%d rows leave it out" % sum("repo" not in r for r in json.load(open(sys.argv[1]))["rows"]))' "$NEEDS" 2>&1)"
has "a pull request no session accounts for carries its repository (#4931)" "look||o/r|o/r PR #35 merged with no session accounting for it" "$(needs_rows "$NEEDS")"
has "so does one GitHub does not show merged (#4931)" "look||o/r|o/r PR #36 was noted done, but" "$(needs_rows "$NEEDS")"
has "a repository GitHub could not be read for is carried too (#4931)" "look||o/s|PRs and issues could not be read from GitHub for o/s" "$(needs_rows "$NEEDS")"
has "a claim that ended unexpectedly carries its repository and the session that held it (#4931)" "look|bbbb2222|o/r|o/r#20, claimed by bbbb2222" "$(needs_rows "$NEEDS")"
has "a row about the whole Mac carries no repository (#4931)" "look|||The overnight check left no record that it ran" "$(needs_rows "$NEEDS")"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g6.json" >/dev/null 2>&1
check_eq "a render before the end writes it too, marked not final" "False" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["final"])' "$NEEDS" 2>&1)"
has "with the parked rows the morning of a session that did not end the night reads" "parked|bbbb2222|o/r|Parked o/r#21" "$(needs_rows "$NEEDS")"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g6.json" --final >/dev/null 2>&1
r="$(report_of g6)"

# More results than the limit asked for is said, never read as all of them (L24).
python3 -c 'import json; print(json.dumps([{"number":i,"title":"t","url":"u","mergedAt":"2026-10-08T07:00:00Z"} for i in range(1000,1200)]))' > "$FAKE/gh-pr-o_r"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g6.json" --final >/dev/null 2>&1
has "a full page of results is said as cut" "GitHub returned 200 merged PRs for o/r, the most asked for" "$(report_of g6)"

# An item whose time GitHub gave unreadably is said, never dropped (L215).
echo '[{"number":34,"title":"Split cache","url":"u","mergedAt":"2026-10-08T07:05:00Z"},{"number":37,"title":"Odd","url":"u","mergedAt":null}]' > "$FAKE/gh-pr-o_r"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g6.json" --final >/dev/null 2>&1
has "a PR with no readable merge time is flagged" "o/r PR #37 came back from GitHub with no merge time that could be read (null)" "$(report_of g6)"

# Paid usage takes each session's latest reading by its time, not by where it sits in the file (L751).
record g9 '[]' "$SLEEPDIR/ended/g9.json"
{
  echo '{"v":1,"kind":"heartbeat","at":1791456900000,"by":"aaaa1111","usage":{"costUsd":4.00},"generation":"g9"}'
  echo '{"v":1,"kind":"heartbeat","at":1791455100000,"by":"aaaa1111","usage":{"costUsd":1.00},"generation":"g9"}'
} > "$SLEEPDIR/notes/g9.jsonl"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g9.json" >/dev/null 2>&1
has "a reading written later but taken earlier never wins" 'Paid usage: $4.00' "$(report_of g9)"

# A render that fails in any way after the note is written still exits 0, so the note is not written twice.
printf '{"v":1,"generation":"g10","since":%s,"until":1,"night":"2026-10-07","bootTime":1,"report":"%s/Sleep report g10.md","startedBy":"not a record","workers":[],"placeBefore":"home"}' "$SINCE" "$DL" > "$SLEEPDIR/ended/g10.json"
out="$(py note --record "$SLEEPDIR/ended/g10.json" --line '{"kind":"finding","by":"aaaa1111","text":"render crashes"}' 2>&1)"; rc=$?
check_eq "a note whose render crashes still succeeds" 0 "$rc"
has "and the crash is said" "the note was written, but the report could not be rendered: AttributeError" "$out"
has "the note is there" "render crashes" "$(cat "$SLEEPDIR/notes/g10.jsonl")"
# A time no clock gives is refused before it is written, so it cannot break every later render.
out="$(py note --record "$SLEEPDIR/ended/g9.json" --line '{"kind":"wait","by":"aaaa1111","at":1e300,"minutes":5}' 2>&1)"; rc=$?
check_eq "a note with an impossible time is refused" 1 "$rc"
has "naming it" "the note's at must be ms since the epoch" "$out"

# Sourced from zsh, where BASH_SOURCE is empty, sleep_note uses the installed script, never one in
# the caller's folder.
if command -v zsh >/dev/null 2>&1; then
  # The installed lib/ always carries the helpers it imports beside it (claude-config#2096).
  python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORK/hm/.claude/hooks/lib" sleep-report.py
  check_eq "the install put sleep-report.py and its imports in the home" 0 "$?"
  printf 'import sys\nopen(sys.argv[0] + ".ran", "w").write("decoy")\n' > "$WORK/sleep-report.py"
  out="$(cd "$WORK" && HOME="$WORK/hm" SLEEP_REPORT_NOW_MS=$NOW_ASLEEP zsh -c '. "$1"; sleep_note "{\"kind\":\"finding\",\"by\":\"z\",\"text\":\"from zsh\"}" "$2" "$3" 1759800000' _ "$LIB" "$CUR" "$NOW_ASLEEP" 2>&1)"; rc=$?
  check_eq "sleep_note from zsh writes" 0 "$rc"
  has "and the note landed" "from zsh" "$(notes_of g5)"
  check_eq "a sleep-report.py in the caller's folder was never run" no "$([ -e "$WORK/sleep-report.py.ran" ] && echo yes || echo no)"
else
  echo "SUITE-PART-UNMEASURED no zsh here, so sleep_note sourced from zsh is not exercised"
fi

# GitHub's reads together are bounded: past the bound each repo left is said as not read, never as nothing done.
: > "$FAKE/calls"
NOW=$WOKE SLEEP_REPORT_GH_TOTAL_S=0 py render --record "$SLEEPDIR/ended/g6.json" --final >/dev/null 2>&1
r="$(report_of g6)"
has "a repo past the bound is said as not read, naming both reads (#926)" "PRs and issues could not be read from GitHub for o/r: the report ran out of its 0 seconds for GitHub before reaching it." "$r"
check_eq "in one line per repository, never one per read (#926)" 1 "$(printf '%s\n' "$r" | grep -c 'could not be read from GitHub for o/r')"
check_eq "and gh was not asked at all" "" "$(cat "$FAKE/calls")"

# ---- what a session's subagents merged and closed is credited to it (#1159) ----
# On 2026-10-12 the one overnight session's subagents merged 11 PRs and closed 21 issues, and every
# one was listed as "with no session noting it". A merge is the session's when its branch is that
# session's claim (sleep/N), when it closes an issue that session claimed, or when its body carries
# the session link of a session that wrote a note tonight; an issue is when a PR so credited, or one
# a note names, closed it. Only what no session can account for is listed.
U1="aaaa1111-0000-4000-8000-000000000001"
record g11 '["'"$U1"'"]' "$SLEEPDIR/ended/g11.json"
{
  echo '{"v":1,"kind":"start","at":'"$SINCE"',"by":"'"$U1"'","power":"on AC power","link":"session_01Night","generation":"g11"}'
  echo '{"v":1,"kind":"claim","at":1791442800000,"by":"'"$U1"'","repo":"o/r","issue":50,"link":"session_01Night","generation":"g11"}'
  echo '{"v":1,"kind":"claim","at":1791442900000,"by":"'"$U1"'","repo":"o/r","issue":51,"generation":"g11"}'
  echo '{"v":1,"kind":"done","at":1791443000000,"by":"'"$U1"'","repo":"o/r","issue":51,"pr":66,"text":"noted by the session","generation":"g11"}'
  echo '{"v":1,"kind":"done","at":1791443100000,"by":"'"$U1"'","repo":"o/r","issue":50,"text":"claimed and done","generation":"g11"}'
  echo '{"v":1,"kind":"finding","at":1791443200000,"link":"session_01Lone","text":"a session that gave no by","generation":"g11"}'
  echo '{"v":1,"kind":"stopped","at":1791457000000,"by":"'"$U1"'","text":"queue empty","generation":"g11"}'
  echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"'"$U1"'","generation":"g11"}'
} > "$SLEEPDIR/notes/g11.jsonl"
# One merged PR as gh pr list gives it: number, title, minute past 3:00 AM ET, branch, body, the issues it closes.
pr(){ printf '{"number":%s,"title":"%s","url":"u","mergedAt":"2026-10-08T07:%s:00Z","headRefName":"%s","body":"%s","closingIssuesReferences":%s}' "$@"; }
ref(){ printf '{"number":%s,"repository":{"name":"%s","owner":{"login":"%s"}}}' "$1" "${2#*/}" "${2%%/*}"; }
{
  printf '['
  pr 60 "By a subagent" 10 "fix/60-thing" 'Plain words.\n\nhttps://claude.ai/code/session_01Night\n' '[]'; printf ,
  pr 61 "On the claim branch" 11 "sleep/50" 'No link here.' '[]'; printf ,
  pr 62 "Local session line" 12 "fix/62" "Claude-Session: local $U1" '[]'; printf ,
  pr 63 "Closes a claimed issue" 13 "fix/50-more" 'Closes #50' "[$(ref 50 o/r)]"; printf ,
  pr 64 "Another session" 14 "fix/64" 'https://claude.ai/code/session_01Stranger' '[]'; printf ,
  pr 65 "Nobody at all" 15 "fix/65" 'Nothing.' '[]'; printf ,
  pr 66 "Noted" 16 "fix/66" 'Nothing.' '[]'; printf ,
  pr 67 "Branch of no claim" 17 "sleep/99" 'Nothing.' '[]'; printf ,
  pr 68 "From a session known by its link" 18 "fix/68" 'https://claude.ai/code/session_01Lone' '[]'
  printf ']'
} > "$FAKE/gh-pr-o_r"
iss(){ printf '{"number":%s,"title":"%s","url":"u","closedAt":"2026-10-08T07:%s:00Z","stateReason":"COMPLETED","closedByPullRequestsReferences":%s}' "$@"; }
{
  printf '['
  iss 50 "The claimed issue" 19 "[$(ref 63 o/r)]"; printf ,
  iss 70 "Closed by the subagent PR" 20 "[$(ref 60 o/r)]"; printf ,
  iss 71 "Closed by the unaccounted PR" 21 "[$(ref 65 o/r)]"; printf ,
  iss 72 "Closed by hand" 22 '[]'; printf ,
  iss 73 "Closed by a PR from before sleep" 23 "[$(ref 9 o/r)]"; printf ,
  iss 74 "Closed by the noted PR" 24 "[$(ref 66 o/r)]"; printf ,
  iss 75 "Closed from another repository" 25 "[$(ref 4 o/other)]"
  printf ']'
} > "$FAKE/gh-issue-o_r"
: > "$FAKE/calls"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g11.json" --final >/dev/null 2>&1
r="$(report_of g11)"
look="$(printf '%s\n' "$r" | sed -n '/^## Needs a look/,/^## /p')"
has "a subagent's PR is credited to the session by the link in its body" "o/r PR #60 By a subagent, merged 3:10 AM ET, under session aaaa1111 (the session link in its body)" "$r"
has "a PR on a claim's branch is credited to the claiming session" "o/r PR #61 On the claim branch, merged 3:11 AM ET, under session aaaa1111 (its branch sleep/50, that session's claim)" "$r"
has "a PR naming by its local id a session that wrote a note is credited to it" "o/r PR #62 Local session line, merged 3:12 AM ET, under session aaaa1111 (the session line in its body)" "$r"
has "a PR closing an issue a session claimed is credited to it" "o/r PR #63 Closes a claimed issue, merged 3:13 AM ET, under session aaaa1111 (it closes o/r#50, which that session claimed)" "$r"
has "a PR naming a session that wrote nothing tonight is still listed, saying which" "o/r PR #64 merged with no session accounting for it (its body names session_01Stranger, which wrote no note tonight)." "$look"
has "a PR nothing ties to a session is listed" "o/r PR #65 merged with no session accounting for it." "$look"
has "a claim branch of an issue nobody claimed credits nobody" "o/r PR #67 merged with no session accounting for it." "$look"
has "a session known only by the link on its notes is named by that link" "o/r PR #68 From a session known by its link, merged 3:18 AM ET, under session_01Lone (the session link in its body)" "$r"
has "a noted PR is done as before" "o/r PR #66 Noted, merged 3:16 AM ET" "$r"
lacks "with no session named on it" "PR #66 Noted, merged 3:16 AM ET, under" "$r"
has "an issue's done line says which PR closed it" "o/r issue #70 Closed by the subagent PR, closed 3:20 AM ET by PR #60" "$r"
has "an issue the unaccounted PR closed is listed, by that PR" "o/r issue #71 closed with no session accounting for it (by PR #65)." "$look"
has "an issue closed by hand is listed" "o/r issue #72 closed with no session accounting for it." "$look"
has "an issue a PR from before sleep closed is listed" "o/r issue #73 closed with no session accounting for it (by PR #9)." "$look"
has "an issue closed from another repository names it" "o/r issue #75 closed with no session accounting for it (by o/other PR #4)." "$look"
check_eq "exactly what no session accounts for is listed, nothing else" "64 65 67 71 72 73 75" \
  "$(printf '%s\n' "$look" | grep -E 'with no session' | sed -E 's/.* (PR|issue) #([0-9]+) (merged|closed) with no session.*/\2/' | tr '\n' ' ' | sed 's/ $//')"
calls="$(cat "$FAKE/calls")"
has "the merged PRs are asked for with their branch, body and the issues they close" "headRefName,body,closingIssuesReferences" "$calls"
has "the closed issues are asked for with the PRs that closed them" "closedByPullRequestsReferences" "$calls"

# ---- a goal naming no issue: what its session merges is credited from the note the rules ask for (#2011) ----
# On 2026-10-31 one session worked a goal naming no issue, merged 8 PRs closing 9 issues, and noted
# each step as kind progress, text only, as the overnight rules then asked; the report credits a merge
# only from a done note naming its repo and PR, so all 17 were listed as unaccounted. The done note
# here is the overnight rules' own example (scope-modes' driver.ts), written through the writer as
# a session would, so the rules and the report are held to one contract (L271).
U3="cccc3333-0000-4000-8000-000000000003"
DRIVER="$DIR/../mods/scope-modes/hooks/driver.ts"
# The rules are a single quoted string in the source, so their quotes are escaped there.
src="$(sed "s/\\\\'/'/g" "$DRIVER")"; example=""
done_re="sleep_note '(\\{\"kind\":\"done\"[^']*\\})'"
[[ "$src" =~ $done_re ]] && example="${BASH_REMATCH[1]}"
has "the overnight rules show the done note a goal naming no issue writes for a merge" '"kind":"done"' "$example"
line="${example//owner\/name/o/n}"; line="${line//<its number>/80}"; line="${line//<what it did>/Merged the parser}"
record g15 '["'"$U3"'"]' "$SLEEPDIR/ended/g15.json"
CLAUDE_CODE_SESSION_ID=$U3 NOW=1791442000000 py note --record "$SLEEPDIR/ended/g15.json" --line '{"kind":"heartbeat","repo":"o/n"}' >/dev/null 2>&1
CLAUDE_CODE_SESSION_ID=$U3 NOW=1791443000000 py note --record "$SLEEPDIR/ended/g15.json" --line '{"kind":"progress","text":"Wrote the parser"}' >/dev/null 2>&1
if [ -n "$example" ]; then
  CLAUDE_CODE_SESSION_ID=$U3 NOW=1791444000000 py note --record "$SLEEPDIR/ended/g15.json" --line "$line" >/dev/null 2>&1; rc=$?
  check_eq "the rules' done note is accepted by the writer" 0 "$rc"
fi
CLAUDE_CODE_SESSION_ID=$U3 NOW=1791457000000 py note --record "$SLEEPDIR/ended/g15.json" --line '{"kind":"stopped","text":"goal met"}' >/dev/null 2>&1
echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"'"$U3"'","generation":"g15"}' >> "$SLEEPDIR/notes/g15.jsonl"
{
  printf '['
  pr 80 "The parser" 20 "fix-parser" 'Nothing.' "[$(ref 90 o/n)]"; printf ,
  pr 81 "Nobody noted" 21 "fix-other" 'Nothing.' "[$(ref 91 o/n)]"
  printf ']'
} > "$FAKE/gh-pr-o_n"
{
  printf '['
  iss 90 "Parser issue" 22 "[$(ref 80 o/n)]"; printf ,
  iss 91 "Other issue" 23 "[$(ref 81 o/n)]"
  printf ']'
} > "$FAKE/gh-issue-o_n"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g15.json" --final >/dev/null 2>&1
r="$(report_of g15)"
look="$(printf '%s\n' "$r" | sed -n '/^## Needs a look/,/^## /p')"
has "#2011 the merge the session noted is done" "o/n PR #80 The parser, merged 3:20 AM ET" "$r"
lacks "#2011 and is never listed as unaccounted" "o/n PR #80 merged with no session accounting for it" "$look"
lacks "#2011 nor is the issue it closed" "o/n issue #90 closed with no session accounting for it" "$look"
has "#2011 a merge no session noted is still listed" "o/n PR #81 merged with no session accounting for it." "$look"
has "#2011 and so is the issue it closed" "o/n issue #91 closed with no session accounting for it (by PR #81)." "$look"

# ---- a worker whose notes named nobody is heard from all the same (#1167) ----
# The overnight session's own notes carry its id though the caller gave none, so the report counts
# the worker as heard from rather than saying it never wrote a note.
U2="bbbb2222-0000-4000-8000-000000000002"
record g12 '["'"$U2"'"]' "$SLEEPDIR/ended/g12.json"
CLAUDE_CODE_SESSION_ID=$U2 NOW=1791443000000 py note --record "$SLEEPDIR/ended/g12.json" --line '{"kind":"finding","repo":"o/t","text":"seen at 3:03"}' >/dev/null 2>&1
CLAUDE_CODE_SESSION_ID=$U2 NOW=1791457000000 py note --record "$SLEEPDIR/ended/g12.json" --line '{"kind":"stopped","text":"queue empty"}' >/dev/null 2>&1
echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"eeee5555","generation":"g12"}' >> "$SLEEPDIR/notes/g12.jsonl"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g12.json" --final >/dev/null 2>&1
r="$(report_of g12)"
has "a worker whose notes gave no by is heard from, by the id the writer stamped" "bbbb2222: last heard 6:56 AM ET" "$r"
lacks "and is never said to have written nothing" "Session bbbb2222 ended unexpectedly" "$r"

# ---- a final render with no woke or limit note (#1167) ----
# Wake writes its note and then renders; when the note could not be written the render still runs,
# and reads the night up to its own moment, never past the record's until (noon ET the day after,
# when the night ends by itself), so a render long after cannot take the day's work as the night's.
record g13 '[]' "$SLEEPDIR/ended/g13.json"
echo '{"v":1,"kind":"done","at":1791443000000,"by":"aaaa1111","repo":"o/u","pr":7,"text":"merged overnight","generation":"g13"}' > "$SLEEPDIR/notes/g13.jsonl"
echo '[{"number":7,"title":"Overnight","url":"u","mergedAt":"2026-10-08T07:00:00Z"},{"number":8,"title":"Past the bound","url":"u","mergedAt":"2026-10-09T04:00:00Z"}]' > "$FAKE/gh-pr-o_u"
: > "$FAKE/calls"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g13.json" --final >/dev/null 2>&1
r="$(report_of g13)"
has "with no end note the search ends at the render's own moment" "[merged:2026-10-08T03:42:00Z..2026-10-08T11:05:00Z]" "$(cat "$FAKE/calls")"
has "and the header says the night was read up to then, with no end note" "No woke or limit note was written, so the night is read up to 7:05 AM ET on Thu Oct 8." "$r"
lacks "never as still asleep, waiting on a wake that has been" "Still asleep" "$r"
has "what merged within it is done" "o/u PR #7 Overnight" "$r"
: > "$FAKE/calls"
NOW=$((SINCE + 86400000 + 4 * 3600000)) py render --record "$SLEEPDIR/ended/g13.json" --final >/dev/null 2>&1
r="$(report_of g13)"
has "rendered past the record's until, the search ends at the until" "[merged:2026-10-08T03:42:00Z..2026-10-09T03:42:00Z]" "$(cat "$FAKE/calls")"
lacks "and what merged after it is not the night's" "PR #8" "$r"
has "the header names that bound" "the night is read up to 11:42 PM ET on Thu Oct 8." "$r"

# ---- paid usage with nothing to read, and the healthy night ----
record g7 '["aaaa1111"]' "$SLEEPDIR/ended/g7.json"
{
  echo '{"v":1,"kind":"heartbeat","at":1791456900000,"by":"aaaa1111","generation":"g7"}'
  echo '{"v":1,"kind":"stopped","at":1791457000000,"by":"aaaa1111","text":"done","generation":"g7"}'
  # The overnight check's one line, written every time it runs (#2766): what it read and left out.
  echo '{"v":1,"kind":"checked","at":1791457100000,"by":"aaaa1111","text":"The overnight check read 3 repositories on GitHub; left out as healthy: 27 scheduled runs passed, 4 scheduled runs skipped.","generation":"g7"}'
  echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"aaaa1111","generation":"g7"}'
} > "$SLEEPDIR/notes/g7.jsonl"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g7.json" --final >/dev/null 2>&1
r="$(report_of g7)"
has "no reading at all is not measurable, said only then" "Paid usage: not measurable, since no session reported a cost reading" "$r"
has "a night with nothing wrong says so" "Nothing needs a look." "$r"
check_eq "and hands the morning no row, never the words that say so as one (#1665)" "" "$(needs_rows "$SLEEPDIR/notes/g7.needs.json")"
look="$(printf '%s\n' "$r" | sed -n '/^## Needs a look/,/^## /p')"
has "a healthy night still says what the overnight check read and left out (#2766)" "The overnight check read 3 repositories on GitHub; left out as healthy: 27 scheduled runs passed, 4 scheduled runs skipped." "$look"
lacks "and never as a row (#2766)" "- The overnight check read" "$r"
lacks "a night whose check left its line is not said to have missed it (#2766)" "left no record that it ran" "$r"
lacks "and the line is never left for Other notes (#2766)" "## Other notes" "$r"
has "and a night with nothing done says so" "Nothing was merged or closed in a repo worked tonight." "$r"

# An ended record (by limit) says so in the header.
record g8 '[]' "$SLEEPDIR/ended/g8.json"
echo '{"v":1,"kind":"limit","at":1791475200000,"by":"aaaa1111","reason":"it was past noon ET","generation":"g8"}' > "$SLEEPDIR/notes/g8.jsonl"
NOW=1791475200000 py render --record "$SLEEPDIR/ended/g8.json" --final >/dev/null 2>&1
has "a sleep that ended by itself says when and why" "Ended by itself at 12:00 PM ET on Thu Oct 8: it was past noon ET." "$(report_of g8)"
# The overnight check (#834): what GitHub and the disk show happened overnight, and what it could
# not read, lead the report under Needs a look, never under Other notes.
echo '{"v":1,"kind":"outward","at":1791475100000,"by":"aaaa1111","text":"Issue created overnight: o/r#9 \"Filed\"","generation":"g8"}' >> "$SLEEPDIR/notes/g8.jsonl"
echo '{"v":1,"kind":"unmeasured","at":1791475100000,"by":"aaaa1111","text":"deploy runs in o/r were not checked (gh run list: HTTP 502)","generation":"g8"}' >> "$SLEEPDIR/notes/g8.jsonl"
NOW=1791475200000 py render --record "$SLEEPDIR/ended/g8.json" --final >/dev/null 2>&1
r="$(report_of g8)"
look="$(printf '%s\n' "$r" | sed -n '/^## Needs a look/,/^## /p')"
has "an overnight check hit is under Needs a look" "Done overnight, check it: Issue created overnight: o/r#9" "$look"
has "a read it could not make is under Needs a look too" "Not checked overnight: deploy runs in o/r were not checked" "$look"
lacks "neither is left for Other notes" "## Other notes" "$r"
lacks "a check that wrote what it found is not said to have missed its run (#2766)" "left no record that it ran" "$r"

# ---- the issues held only by a lapsed claim (claude-config#4598) ----
# The nightly job (claude-sync lapsed-claims) keeps the list in ~/.claude/state/lapsed-claims, and
# the final render reads that file, asking GitHub nothing: one row per issue, then one row when a
# read failed, and nothing at all when the list is empty or not there.
LC="$WORK/hm/.claude/state/lapsed-claims"; mkdir -p "$LC"
printf 'o/deploys\t4036\tsleep/4036\t%s\ta sentence.\no/r\t4280\tfix/4280-two-days\t%s\tanother.\nnot a row\no/r\tx\tb\t1\ts\n' \
  "$(( WOKE / 1000 - 26 * 3600 ))" "$(( WOKE / 1000 - 3 * 86400 ))" > "$LC/list.tsv"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g7.json" --final >/dev/null 2>&1
r="$(report_of g7)"
look="$(section_rows "$r" 'Needs a look')"
has "#4598 an issue held only by a lapsed claim is a row, naming the issue, branch and how long" "Held only by a lapsed claim: o/deploys#4036, branch sleep/4036, lapsed 26 hours ago." "$look"
has "#4598 one lapsed for days says days" "Held only by a lapsed claim: o/r#4280, branch fix/4280-two-days, lapsed 3 days ago." "$look"
check_eq "#4598 one row per issue, a line that is not a row skipped" 2 "$(printf '%s\n' "$look" | grep -c '^Held only by a lapsed claim: ')"
lacks "#4598 a list read whole says nothing of a failed read" "not fully listed" "$r"
has "#4598 the rows reach the morning with the rest of Needs a look" "look||o/deploys|Held only by a lapsed claim: o/deploys#4036" "$(needs_rows "$SLEEPDIR/notes/g7.needs.json")"
printf 'o/x: CANNOT READ: the search failed: HTTP 502\n' > "$LC/failed"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g7.json" --final >/dev/null 2>&1
r="$(report_of g7)"
look="$(section_rows "$r" 'Needs a look')"
has "#4598 a failed read is one row saying the list could not be read" "Lapsed claims not fully listed: the nightly list could not be read (o/x: CANNOT READ: the search failed: HTTP 502), so an issue held only by a lapsed claim may be missing." "$look"
check_eq "#4598 the rows that were read come first, then the failed read" "Held only by a lapsed claim|Held only by a lapsed claim|Lapsed claims not fully listed" \
  "$(printf '%s\n' "$look" | grep -E '^(Held only by a lapsed claim|Lapsed claims not fully listed): ' | sed 's/: .*//' | tr '\n' '|' | sed 's/|$//')"
: > "$LC/list.tsv"; rm -f "$LC/failed"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g7.json" --final >/dev/null 2>&1
r="$(report_of g7)"
lacks "#4598 an empty list says nothing" "lapsed claim" "$r"
has "#4598 and the night still reads as nothing to look at" "Nothing needs a look." "$r"
rm -rf "$LC"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g7.json" --final >/dev/null 2>&1
r="$(report_of g7)"
lacks "#4598 no list at all says nothing here (claude-sync stuck says a job that has not run)" "lapsed claim" "$r"
# A list or a marker that is there and cannot be read is said, never read as empty or absent: a
# folder in each one's place cannot be opened as a file by anyone, root included.
mkdir -p "$LC/list.tsv" "$LC/failed"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g7.json" --final >/dev/null 2>&1
r="$(report_of g7)"
look="$(section_rows "$r" 'Needs a look')"
has "#4598 a list that is there and cannot be read is a row saying so" "Lapsed claims not listed: the nightly list is there but could not be read (Is a directory)" "$look"
has "#4598 a failure marker that is there and cannot be read is a row saying so" "Lapsed claims not fully listed: the nightly list could not be read (its failure marker is there but could not be read: Is a directory)" "$look"
lacks "#4598 and the night does not read as nothing to look at" "Nothing needs a look." "$r"
rm -rf "$LC"

# ---- each worker's goal (#1242) ----
# Sleep mode works only a goal Dan set, kept per worker in the record's goals. A worker left without
# one does no work, so the report says so once, in its header, and never calls its silence a session
# that ended unexpectedly. A goal that names no issue is worked as a task whose steps the session
# notes as progress, listed in a section of their own.
record g14 '["aaaa1111","bbbb2222","cccc3333"]' "$SLEEPDIR/ended/g14.json"
python3 -c 'import json, sys; p = sys.argv[1]; d = json.load(open(p)); d["goals"] = {"aaaa1111": "Close #12", "bbbb2222": "Tidy the parser"}; json.dump(d, open(p, "w"))' "$SLEEPDIR/ended/g14.json"
{
  echo '{"v":1,"kind":"start","at":'"$SINCE"',"by":"aaaa1111","power":"on AC power","generation":"g14"}'
  echo '{"v":1,"kind":"heartbeat","at":1791455100000,"by":"aaaa1111","generation":"g14"}'
  echo '{"v":1,"kind":"progress","at":1791455200000,"by":"bbbb2222","text":"Split the parser into two files","generation":"g14"}'
  echo '{"v":1,"kind":"stopped","at":1791455300000,"by":"bbbb2222","text":"the parser is tidy","generation":"g14"}'
  echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"eeee5555","generation":"g14"}'
} > "$SLEEPDIR/notes/g14.jsonl"
NOW=$WOKE py render --record "$SLEEPDIR/ended/g14.json" --final >/dev/null 2>&1
r="$(report_of g14)"
has "a worker with no goal is said, once, in the header" "No goal was set for 1 session (cccc3333), so it did no work tonight." "$r"
check_eq "and only once" 1 "$(printf '%s\n' "$r" | grep -c 'cccc3333), so it did no work')"
lacks "and its silence is never read as ending unexpectedly" "Session cccc3333 ended unexpectedly" "$r"
has "a worker with a goal is still judged by its silence" "Session aaaa1111 ended unexpectedly" "$r"
has "each worker's goal is in its row" 'aaaa1111: goal "Close #12", last heard' "$r"
has "the goal of the other too" 'bbbb2222: goal "Tidy the parser", last heard' "$r"
has "a step toward a goal is listed under its own heading" "## Progress toward goals" "$r"
has "with the session that noted it" "bbbb2222: Split the parser into two files" "$r"
lacks "never under Other notes" "progress from bbbb2222" "$r"
# A record from before goals were kept says nothing about goals at all.
lacks "an older record without goals names no worker as without one" "No goal was set" "$(report_of g6)"

# ---- one report per session with news (#1287) ----
# Dan, 2026-10-17: "One file per session. Even if multiple sessions are working on the same project."
# A record written since #1287 says so (reportsPerSession); each session with news names its own file
# in reports/<generation>/<session>.path, and the render writes each, its own notes with the sections
# that belong to the whole Mac (the overnight check, limits and usage, sessions gone quiet) repeated.
# The names recorded here are in a Downloads folder, as a session named them before #4613; each
# report is written in the night's reports folder under that name, and the Downloads folder stays empty.
DL2="$WORK/hm/per-session/Downloads"; mkdir -p "$DL2"
R20="$SLEEPDIR/reports/g20"
per_record(){   # $1 = generation, $2 = workers, $3 = where
  printf '{"v":1,"generation":"%s","since":%s,"until":%s,"night":"2026-10-07","bootTime":1759800000,"report":"%s/unused %s.md","reportsPerSession":true,"startedBy":{"sessionId":"aaaa1111","cwd":"/r/repo/%s"},"workers":%s,"placeBefore":"home"}' \
    "$1" "$SINCE" "$((SINCE + 86400000))" "$DL2" "$1" "$STAMP" "$2" > "$3"
}
per_record g20 '["aaaa1111","bbbb2222","cccc3333"]' "$SLEEPDIR/ended/g20.json"
mkdir -p "$SLEEPDIR/reports/g20"
printf '%s' "$DL2/2026-10-07 Bidspoke Fix the parser sleep report.md" > "$SLEEPDIR/reports/g20/aaaa1111.path"
printf '%s' "$DL2/2026-10-07 Slate bbbb2222 sleep report.md" > "$SLEEPDIR/reports/g20/bbbb2222.path"
{
  echo '{"v":1,"kind":"question","at":1791431000000,"by":"aaaa1111","repo":"acme/bidspoke","issue":4,"text":"Round totals up or down?","generation":"g20"}'
  echo '{"v":1,"kind":"issue","at":1791431100000,"by":"bbbb2222","repo":"acme/slate","title":"Tidy the slate list","generation":"g20"}'
  echo '{"v":1,"kind":"outward","at":1791431200000,"by":"aaaa1111","text":"an issue was created in acme/slate","generation":"g20"}'
  echo '{"v":1,"kind":"wait","at":1791431300000,"by":"bbbb2222","minutes":5,"error":"rate_limit","generation":"g20"}'
  echo '{"v":1,"kind":"usage","at":1791431350000,"by":"eeee5555","usage":{"rateLimits":[]},"generation":"g20"}'
  echo '{"v":1,"kind":"question","at":1791431400000,"by":"ffff6666","cwd":"/w/slate","questions":["Rename the list?"],"generation":"g20"}'
  echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"aaaa1111","generation":"g20"}'
} > "$SLEEPDIR/notes/g20.jsonl"
out="$(NOW=$WOKE py render --record "$SLEEPDIR/ended/g20.json" --final 2>&1)"; rc=$?
check_eq "a per session render succeeds" 0 "$rc"
ra="$(cat "$R20/2026-10-07 Bidspoke Fix the parser sleep report.md" 2>/dev/null)"
rb="$(cat "$R20/2026-10-07 Slate bbbb2222 sleep report.md" 2>/dev/null)"
has "each session's report says whose it is" "This report covers session aaaa1111" "$ra"
has "and the other's says its own" "This report covers session bbbb2222" "$rb"
has "a session's own question is in its report" "Round totals up or down?" "$ra"
lacks "and not in another session's" "Round totals up or down?" "$rb"
has "a session's own proposal is in its report" "Tidy the slate list" "$rb"
lacks "and not in another session's" "Tidy the slate list" "$ra"
has "the overnight check is repeated in every report" "Done overnight, check it: an issue was created in acme/slate" "$rb"
has "and in the session that noted it" "Done overnight, check it: an issue was created in acme/slate" "$ra"
has "the limits and waits are repeated in every report" "## Limits and usage" "$ra"
has "a session gone quiet is said in every report, read from every note" "Session cccc3333 ended unexpectedly: it never wrote a note." "$ra"
lacks "a session that wrote notes is never called quiet in another's report" "Session bbbb2222 ended unexpectedly: it never wrote a note" "$ra"
# A session with news that never named its own report (a worker that wrote nothing, a session that
# noted a question and closed) still gets one, named by its id and the project its notes give, its
# name recorded so the session itself keeps it; one with only the whole Mac's kinds has no news.
check_eq "every session with news gets a file, one with none gets none, and the record's old single report is not written" \
  "2026-10-07 Bidspoke Fix the parser sleep report.md|2026-10-07 Slate bbbb2222 sleep report.md|2026-10-07 cccc3333 sleep report.md|2026-10-07 slate ffff6666 sleep report.md" \
  "$(ls "$R20" | grep '\.md$' | LC_ALL=C sort | tr '\n' '|' | sed 's/|$//')"
check_eq "a name recorded in a Downloads folder writes nothing there (#4613)" "" "$(ls -A "$DL2")"
check_eq "the name given is recorded for that session, in the night's reports folder (#4613)" "$R20/2026-10-07 slate ffff6666 sleep report.md" "$(cat "$SLEEPDIR/reports/g20/ffff6666.path" 2>/dev/null)"
check_eq "and none for the session with no news" "" "$(cat "$SLEEPDIR/reports/g20/eeee5555.path" 2>/dev/null)"
# What needs Dan is the whole night's, written once beside the notes, never once per report (#1665).
check_eq "a per session night writes what needs Dan once, from every note" \
  "look|||Done overnight, check it: an issue was created in acme/slate|look|bbbb2222|acme/slate|Session bbbb2222 ended unexpectedly: last heard 11:48 PM ET, 7h 17m before the end, and it never said it stopped.|look|cccc3333||Session cccc3333 ended unexpectedly: it never wrote a note." \
  "$(needs_rows "$SLEEPDIR/notes/g20.needs.json" | tr '\n' '|' | sed 's/|$//')"
has "the named one holds its own question" "Rename the list?" "$(cat "$R20/2026-10-07 slate ffff6666 sleep report.md" 2>/dev/null)"
# The whole night's report holds every session's notes, so the morning reads one file (#4613).
nr="$(night_of g20)"
has "the whole night's report holds one session's question" "Round totals up or down?" "$nr"
has "and another's proposal" "Tidy the slate list" "$nr"
lacks "and covers no one session" "This report covers session" "$nr"
# A name already on the disk from an earlier sleep the same night is never written over: (2).
per_record g23 '["gggg7777"]' "$SLEEPDIR/ended/g23.json"
mkdir -p "$SLEEPDIR/reports/g23"; : > "$SLEEPDIR/reports/g23/2026-10-07 gggg7777 sleep report.md"
py render --record "$SLEEPDIR/ended/g23.json" --final >/dev/null 2>&1
check_eq "a name already on the disk gets (2), the file there untouched" "|$SLEEPDIR/reports/g23/2026-10-07 gggg7777 sleep report (2).md" \
  "$(cat "$SLEEPDIR/reports/g23/2026-10-07 gggg7777 sleep report.md")|$(cat "$SLEEPDIR/reports/g23/gggg7777.path" 2>/dev/null)"
# Before the night ends a session gets two minutes to name its own report by its title: a fresh note
# names nothing yet, and a worker with no note is named only at the end (lessons review).
per_record g24 '["hhhh8888"]' "$SLEEPDIR/ended/g24.json"
echo '{"v":1,"kind":"question","at":'"$SINCE"',"by":"iiii9999","cwd":"/w/slate","questions":["Keep it?"],"generation":"g24"}' > "$SLEEPDIR/notes/g24.jsonl"
NOW=$((SINCE + 60000)) py render --record "$SLEEPDIR/ended/g24.json" >/dev/null 2>&1
check_eq "within its two minutes, and for a worker with no note, no name is given for them" "" "$(ls "$SLEEPDIR/reports/g24" 2>/dev/null | tr '\n' ' ')"
NOW=$((SINCE + 120000)) py render --record "$SLEEPDIR/ended/g24.json" >/dev/null 2>&1
check_eq "past its two minutes the session that noted is named; the worker with no note still waits for the end" "iiii9999.path " "$(ls "$SLEEPDIR/reports/g24" 2>/dev/null | grep '\.path$' | tr '\n' ' ')"
# A night where no session has named a report yet writes nothing, and says so rather than failing.
per_record g21 '[]' "$SLEEPDIR/ended/g21.json"
out="$(py render --record "$SLEEPDIR/ended/g21.json" 2>&1)"; rc=$?
check_eq "a per session night with no report named yet renders nothing, successfully" 0 "$rc"
has "and says no session has a report yet" "no session has a report for this night yet" "$out"
# A path file that cannot be read is said, never read as a session with no news (L215).
per_record g22 '["aaaa1111"]' "$SLEEPDIR/ended/g22.json"
mkdir -p "$SLEEPDIR/reports/g22/aaaa1111.path"
out="$(py render --record "$SLEEPDIR/ended/g22.json" 2>&1)"; rc=$?
check_eq "a report path that cannot be read fails the render" 1 "$rc"
has "naming the session" "aaaa1111" "$out"

# ---- refusals with no verdict, folded into one counted line (#3158) ----
# On the night of 16 Nov 2026 the report listed 340 rows of "Classifier unavailable", every one later
# done, and the few that needed Dan would have been buried among them. The scope modes mod's refusal
# note (classic.PermissionDenied in mods/scope-modes/hooks/register.ts) carries the reason as given,
# noVerdict when auto mode's check gave none, the call's toolUseId, what it was and read when it only
# reads; a redone note names the refusals a later identical call that ran made good. These lines are
# shaped as that writer writes them.
fold_at(){ echo $((SINCE + 60000 * $1)); }
nv(){   # $1 = minute, $2 = tool use id, $3 = tool, $4 = what, $5 = ',"read":true' or ''
  printf '{"v":1,"kind":"failed","at":%s,"by":"aaaa1111","cwd":"/r/repo","tool":"%s","text":"the auto mode classifier refused %s: Classifier unavailable","reason":"Classifier unavailable","noVerdict":true,"toolUseId":"%s","what":"%s"%s,"generation":"%s"}\n' \
    "$(fold_at "$1")" "$3" "$3" "$2" "$4" "$5" "$G"
}
G=g31
record g31 '["aaaa1111"]' "$SLEEPDIR/ended/g31.json"
{
  nv 1 t1 Bash 'git status' ',"read":true'
  nv 2 t2 Bash 'git log -5' ',"read":true'
  nv 3 t3 Bash 'ls /r/repo' ',"read":true'
  nv 4 t4 Bash 'mkdir -p /r/repo/out' ''
  printf '{"v":1,"kind":"failed","at":%s,"by":"aaaa1111","cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: [Git Destructive]","reason":"[Git Destructive]","toolUseId":"t5","what":"git reset --hard","generation":"g31"}\n' "$(fold_at 5)"
  printf '{"v":1,"kind":"failed","at":%s,"by":"aaaa1111","cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: [Git Destructive]","reason":"[Git Destructive]","toolUseId":"t5b","what":"git reset --hard","generation":"g31"}\n' "$(fold_at 5)"
  printf '{"v":1,"kind":"failed","at":%s,"by":"aaaa1111","cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: [Git Destructive]","reason":"[Git Destructive]","toolUseId":"t5c","what":"git reset --hard","generation":"g31"}\n' "$(fold_at 5)"
  nv 6 t6 Bash 'cat a.txt' ',"read":true'
  nv 7 t7 Bash 'git diff' ',"read":true'
  nv 8 t8 Bash 'grep -n x a.txt' ',"read":true'
  nv 9 t9 Bash 'git add a.txt' ''
  nv 10 t10 Bash 'git commit -F msg.txt' ''
  printf '{"v":1,"kind":"redone","at":%s,"by":"aaaa1111","tool":"Bash","redoes":["t4"],"text":"Bash ran after its refusal: mkdir -p /r/repo/out","generation":"g31"}\n' "$(fold_at 11)"
  printf '{"v":1,"kind":"redone","at":%s,"by":"aaaa1111","tool":"Bash","redoes":["t9"],"text":"Bash ran after its refusal: git add a.txt","generation":"g31"}\n' "$(fold_at 12)"
  nv 13 t13 Write '/r/repo/notes.txt' ''
} > "$SLEEPDIR/notes/g31.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g31.json" >/dev/null 2>&1
r="$(report_of g31)"
pf="$(section_rows "$r" 'Parked and failed')"
has "refusals with no verdict sharing one reason are one line: the reason, the count, the window and the kinds of call (#3158)" \
  "10 calls were refused because auto mode's safety check gave no verdict (Classifier unavailable), from 11:43 PM ET to 11:55 PM ET, while no claimed issue was being worked: 9 commands and 1 file write. 6 only read and 2 were sent again unchanged and ran; the other 2 are listed next." "$pf"
has "a refused commit never sent again, by a session that finished nothing after it, is listed on its own, with what it was (#3158, #3223)" \
  "Refused with no verdict at 11:52 PM ET and not sent again unchanged, and its session finished no work after it: Bash: git commit -F msg.txt" "$pf"
has "and so is a refused file write (#3158, #3223)" \
  "Refused with no verdict at 11:55 PM ET and not sent again unchanged, and its session finished no work after it: Write: /r/repo/notes.txt" "$pf"
check_eq "a real refusal by the check is listed on its own, however many share its reason, naming the command (#3158, #3210)" 3 \
  "$(printf '%s\n' "$pf" | grep -c -x -F "Refused by auto mode's safety check at 11:47 PM ET ([Git Destructive]), the issue it was for not recorded (its session held no claim then): Bash: git reset --hard")"
check_eq "the section is the folded line, the two not done and the three real refusals, nothing else (#3158)" 6 "$(printf '%s\n' "$pf" | grep -c .)"
lacks "a read is never listed on its own (#3158)" "git status" "$pf"
lacks "a call sent again unchanged that ran is never listed on its own (#3158)" "git add a.txt" "$pf"
lacks "a redone note is shown nowhere else (#3158)" "redone from" "$r"
check_eq "the morning is handed the same rows, folded the same way (#3158)" "$pf" \
  "$(needs_rows "$SLEEPDIR/notes/g31.needs.json" | sed -n 's/^parked|[^|]*|[^|]*|//p')"
has "the folded row carries the one session it came from (#3158)" "parked|aaaa1111||10 calls were refused" "$(needs_rows "$SLEEPDIR/notes/g31.needs.json")"

# A night with one or two such refusals folds nothing (#3158): each is its own row, naming its command (#3210).
G=g32
record g32 '["aaaa1111"]' "$SLEEPDIR/ended/g32.json"
{
  nv 1 u1 Bash 'git status' ',"read":true'
  nv 2 u2 Bash 'git commit -F msg.txt' ''
} > "$SLEEPDIR/notes/g32.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g32.json" >/dev/null 2>&1
pf="$(section_rows "$(report_of g32)" 'Parked and failed')"
check_eq "two refusals with no verdict are two rows, each listed on its own naming its command (#3158, #3210)" 2 \
  "$(printf '%s\n' "$pf" | grep -c -E "^Refused by auto mode's safety check at 11:4[34] PM ET \(Classifier unavailable\), the issue it was for not recorded \(its session held no claim then\): Bash: git (status|commit -F msg.txt)$")"
check_eq "and nothing else (#3158)" 2 "$(printf '%s\n' "$pf" | grep -c .)"

# A note written before the mod recorded the reason (no noVerdict) is never folded, however many (#3158).
G=g33
record g33 '["aaaa1111"]' "$SLEEPDIR/ended/g33.json"
for m in 1 2 3 4; do
  printf '{"v":1,"kind":"failed","at":%s,"by":"aaaa1111","cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: Classifier unavailable","generation":"g33"}\n' "$(fold_at "$m")"
done > "$SLEEPDIR/notes/g33.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g33.json" >/dev/null 2>&1
check_eq "older refusal notes, with nothing to say whether each was done, are each still listed, the reason read from their text and the command said not recorded (#3158, #3210)" 4 \
  "$(section_rows "$(report_of g33)" 'Parked and failed' | grep -c -E "^Refused by auto mode's safety check at 11:4[3-6] PM ET \(Classifier unavailable\), the issue it was for not recorded \(its session held no claim then\): Bash: what it was not recorded$")"

# ---- an outage is one entry naming the work it fell on; a refusal is listed only when it stopped work (#3223) ----
# On the night of 17 Nov 2026 one overnight session's report listed 157 "Classifier unavailable"
# refusals one by one, and each stretch of work carried on once the check answered again. The notes
# below are shaped as the real ones are: a refusal as the scope modes mod writes it (as nv above), and
# claim, done, parked and progress notes as sleep-queue.sh and sleep_note write them (repo, an int
# issue, by). Repositories and commands are invented. Three sessions: aaaa1111 works one issue at a
# time; bbbb2222 holds two at once, as an orchestrator does; cccc3333 claims nothing and notes progress.
nvs(){   # $1 = session, $2 = minute, $3 = tool use id, $4 = tool, $5 = what, $6 = reason, $7 = extra fields
  printf '{"v":1,"kind":"failed","at":%s,"by":"%s","cwd":"/r/repo","tool":"%s","text":"the auto mode classifier refused %s: %s","reason":"%s","noVerdict":true,"toolUseId":"%s","what":"%s"%s,"generation":"%s"}\n' \
    "$(fold_at "$2")" "$1" "$4" "$4" "$6" "$6" "$3" "$5" "$7" "$G"
}
work(){   # $1 = kind, $2 = session, $3 = minute, $4 = issue, $5 = extra fields
  printf '{"v":1,"kind":"%s","at":%s,"by":"%s","repo":"o/r","issue":%s%s,"generation":"%s"}\n' "$1" "$(fold_at "$3")" "$2" "$4" "$5" "$G"
}
CU='Classifier unavailable'
G=g34
record g34 '["aaaa1111","bbbb2222","cccc3333"]' "$SLEEPDIR/ended/g34.json"
{
  work claim aaaa1111 0 11 ',"attempts":1'
  work claim bbbb2222 0 13 ',"attempts":1'
  work claim bbbb2222 0 14 ',"attempts":1'
  nvs aaaa1111 1 v1 Bash 'git status' "$CU" ',"read":true'
  nvs aaaa1111 2 v2 Bash 'git commit -F msg.txt' "$CU" ''
  nvs aaaa1111 3 v3 Write '/r/repo/a.txt' "$CU" ''
  nvs bbbb2222 3 v13 Bash 'git add b.txt' "$CU" ''
  nvs aaaa1111 4 v4 Bash 'mkdir -p /r/repo/out' "$CU" ''
  nvs cccc3333 4 v20 Bash 'npm test' "$CU" ''
  printf '{"v":1,"kind":"redone","at":%s,"by":"aaaa1111","tool":"Bash","redoes":["v4"],"text":"Bash ran after its refusal: mkdir -p /r/repo/out","generation":"g34"}\n' "$(fold_at 5)"
  work done aaaa1111 6 11 ',"pr":21,"text":"merged"'
  work done bbbb2222 6 13 ',"pr":23,"text":"merged"'
  work claim aaaa1111 7 12 ',"attempts":1'
  nvs aaaa1111 8 v8 Bash 'git push origin fix/12' "$CU" ''
  nvs aaaa1111 9 v9 Bash 'gh pr create --fill' 'Auto mode classifier gave no verdict for this command' ''
  work parked aaaa1111 10 12 ',"text":"the push was refused"'
  work parked bbbb2222 10 14 ',"text":"two attempts"'
  printf '{"v":1,"kind":"progress","at":%s,"by":"cccc3333","text":"the suite passes","generation":"g34"}\n' "$(fold_at 11)"
} > "$SLEEPDIR/notes/g34.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g34.json" >/dev/null 2>&1
r="$(report_of g34)"
pf="$(section_rows "$r" 'Parked and failed')"
has "an outage is one entry: when it began and ended in ET, how many calls it refused, and the issues being worked (#3223)" \
  "7 calls were refused because auto mode's safety check gave no verdict (Classifier unavailable), from 11:43 PM ET to 11:50 PM ET, while o/r#11, #13, #14 and #12 were being worked: 6 commands and 1 file write. 1 only read, 1 was sent again unchanged and ran and 3 were followed by the work they were part of being finished; the other 2 are listed next." "$pf"
lacks "a refused commit is not listed when the issue its session held was finished after it (#3223)" "git commit -F msg.txt" "$pf"
lacks "nor a refused write (#3223)" "/r/repo/a.txt" "$pf"
lacks "nor a refusal by a session holding no claim that noted progress after it (#3223)" "npm test" "$pf"
has "a refusal whose issue was parked after it stopped work, so it is listed on its own (#3223)" \
  "Refused with no verdict at 11:50 PM ET and not sent again unchanged, while o/r#12 was being worked and not finished after it: Bash: git push origin fix/12" "$pf"
has "a refusal by a session holding two issues, one of them not finished after it, is listed on its own (#3223)" \
  "Refused with no verdict at 11:45 PM ET and not sent again unchanged, while o/r#13 and #14 were being worked, not all finished after it: Bash: git add b.txt" "$pf"
check_eq "an ordinary single refusal that stopped work is still its own row, naming its command and the issue its session held (#3223, #3210)" 1 \
  "$(printf '%s\n' "$pf" | grep -c -x -F "Refused by auto mode's safety check at 11:51 PM ET (Auto mode classifier gave no verdict for this command), while o/r#12 was being worked: Bash: gh pr create --fill")"
check_eq "the section is the outage, the two that stopped work, the single refusal and the two parks, nothing else (#3223)" 6 "$(printf '%s\n' "$pf" | grep -c .)"
check_eq "the morning is handed the same rows (#3223)" "$pf" \
  "$(needs_rows "$SLEEPDIR/notes/g34.needs.json" | sed -n 's/^parked|[^|]*|[^|]*|//p')"

# A refusal note naming no session held nothing anybody can name (#3280). Matched by its missing
# session, it was given every claim another note with no session had made, so its row could say an
# issue no session it belonged to was working on. The writer always stamps a session, so these
# notes are hand made: a claim of o/r#41 and one of the three refusals carry no "by".
G=g37
record g37 '["aaaa1111"]' "$SLEEPDIR/ended/g37.json"
{
  printf '{"v":1,"kind":"claim","at":%s,"repo":"o/r","issue":41,"attempts":1,"generation":"g37"}\n' "$(fold_at 0)"
  work claim aaaa1111 0 42 ',"attempts":1'
  nvs aaaa1111 1 w1 Bash 'git add c.txt' "$CU" ''
  nvs aaaa1111 2 w2 Bash 'git add d.txt' "$CU" ''
  printf '{"v":1,"kind":"failed","at":%s,"cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: %s","reason":"%s","noVerdict":true,"toolUseId":"w3","what":"git add e.txt","generation":"g37"}\n' "$(fold_at 3)" "$CU" "$CU"
  work parked aaaa1111 10 42 ',"text":"two attempts"'
} > "$SLEEPDIR/notes/g37.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g37.json" >/dev/null 2>&1
pf="$(section_rows "$(report_of g37)" 'Parked and failed')"
has "control: the refusal naming no session is in the report (#3280)" "git add e.txt" "$pf"
lacks "a refusal naming no session is never said to have held another unnamed note's claim (#3280)" "o/r#41" "$pf"
has "and its session is said not recorded, never said to have finished no work, which nothing measured (#3280, #3210)" \
  "and not sent again unchanged, by a session not recorded, so whether its work went on is not known: Bash: git add e.txt" "$pf"

# ---- every listed refusal names its command and the work it fell on; nothing is dropped by the fold (#3210) ----
# On 2026-11-18 a wake message listed 45 rows reading "Failed a repo not named: the auto mode
# classifier refused Bash: Classifier unavailable": no command, no issue, and a repository the
# refusal note never records (the scope modes mod's refusalNote writes tool, reason, what, by and
# cwd, never repo or issue). A refusal listed on its own now names its time, its reason, the call
# and the issues its session held, and says "not recorded" for each of those the record lacks.
# dddd4444 holds o/r#51; eeee5555 claims nothing and notes progress; one refusal names no session.
G=g38
record g38 '["dddd4444","eeee5555"]' "$SLEEPDIR/ended/g38.json"
NV='Auto mode classifier gave no verdict for this command'
{
  work claim dddd4444 0 51 ',"attempts":1'
  printf '{"v":1,"kind":"failed","at":%s,"by":"dddd4444","cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: [Git Destructive]","reason":"[Git Destructive]","toolUseId":"x1","what":"git reset --hard origin/main","generation":"g38"}\n' "$(fold_at 1)"
  printf '{"v":1,"kind":"failed","at":%s,"by":"eeee5555","cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: [Data Exfiltration]","reason":"[Data Exfiltration]","toolUseId":"x2","what":"","generation":"g38"}\n' "$(fold_at 2)"
  nvs dddd4444 3 x3 Bash 'git push origin fix/51' "$NV" ''
  nvs eeee5555 4 x4 Bash 'npm test' "$NV" ''
  nvs dddd4444 5 x5 Bash 'git status' "$CU" ',"read":true'
  nvs dddd4444 6 x6 Bash 'git diff' "$CU" ',"read":true'
  nvs dddd4444 7 x7 Bash 'git add f.txt' "$CU" ''
  printf '{"v":1,"kind":"redone","at":%s,"by":"dddd4444","tool":"Bash","redoes":["x7"],"text":"Bash ran after its refusal: git add f.txt","generation":"g38"}\n' "$(fold_at 8)"
  nvs eeee5555 9 x9 Bash 'mkdir out' "$CU" ''
  nvs dddd4444 10 x10 Bash 'git commit -F m.txt' "$CU" ''
  printf '{"v":1,"kind":"failed","at":%s,"cwd":"/r/repo","tool":"Bash","text":"the auto mode classifier refused Bash: %s","reason":"%s","noVerdict":true,"toolUseId":"x11","what":"git add g.txt","generation":"g38"}\n' "$(fold_at 11)" "$CU" "$CU"
  nvs dddd4444 12 x12 Write '' "$CU" ''
  work parked dddd4444 15 51 ',"text":"two attempts"'
  printf '{"v":1,"kind":"progress","at":%s,"by":"eeee5555","text":"the suite passes","generation":"g38"}\n' "$(fold_at 20)"
} > "$SLEEPDIR/notes/g38.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g38.json" >/dev/null 2>&1
pf="$(section_rows "$(report_of g38)" 'Parked and failed')"
has "a refusal with a verdict names its time, reason, command and the issue its session held (#3210)" \
  "Refused by auto mode's safety check at 11:43 PM ET ([Git Destructive]), while o/r#51 was being worked: Bash: git reset --hard origin/main" "$pf"
has "a refusal whose command and issue the record lacks says each is not recorded (#3210)" \
  "Refused by auto mode's safety check at 11:44 PM ET ([Data Exfiltration]), the issue it was for not recorded (its session held no claim then): Bash: what it was not recorded" "$pf"
has "a refusal with no verdict in a group too small to fold names its command and issue (#3210)" \
  "Refused by auto mode's safety check at 11:45 PM ET ($NV), while o/r#51 was being worked: Bash: git push origin fix/51" "$pf"
has "a refusal inside a fold whose call the record lacks says so (#3210)" \
  "Refused with no verdict at 11:54 PM ET and not sent again unchanged, while o/r#51 was being worked and not finished after it: Write: what it was not recorded" "$pf"
lacks "no refusal row says a repository is not named: a refusal note never records one (#3210)" "a repo not named" "$pf"
lacks "no refusal row is the classifier's bare text (#3210)" "the auto mode classifier refused" "$pf"
lacks "no line claims no work was dropped, which no note measures (#3210)" "no work was dropped" "$pf"
# The sum: the folded line's count plus every refusal listed outside a fold is every refusal in the
# record, and the folded line's parts plus the refusals listed under it are its count.
total="$(grep -c '"kind":"failed"' "$SLEEPDIR/notes/g38.jsonl")"
fline="$(printf '%s\n' "$pf" | grep -E '^[0-9]+ calls were refused because')"
fn="$(printf '%s\n' "$fline" | sed -n -E 's/^([0-9]+) calls were refused.*/\1/p')"
part(){ local v; v="$(printf '%s\n' "$fline" | sed -n -E "s/.*[^0-9]([0-9]+) $1.*/\\1/p")"; echo "${v:-0}"; }
alone="$(printf '%s\n' "$pf" | grep -c "^Refused by auto mode's safety check at ")"
under="$(printf '%s\n' "$pf" | grep -c '^Refused with no verdict at ')"
check_eq "control: the record holds eleven refusals (#3210)" 11 "$total"
check_eq "the folded line's count plus the refusals listed outside it is every refusal in the record (#3210)" "$total" "$(( ${fn:-0} + alone ))"
check_eq "the folded line's parts plus the refusals listed under it are its count (#3210)" "${fn:-none}" \
  "$(( $(part 'only read') + $(part '(was|were) sent again') + $(part '(was|were) followed by') + under ))"
check_eq "the morning is handed the same rows (#3210)" "$pf" \
  "$(needs_rows "$SLEEPDIR/notes/g38.needs.json" | sed -n 's/^parked|[^|]*|[^|]*|//p')"

# ---- a park on the clock does not outlast a done note (#3276) ----
# On the night of 2026-11-18 one session held up to five claims at once and noted each finished
# issue with sleep_note done, never ending its claim, so the overnight driver's watchdog parked
# seven finished, merged issues for passing their 2 hours (the clock ran on after each done note)
# and the morning put each to Dan as a picker. How an issue ended is decided from its notes as one
# record: a done note by the session that held it stands over the driver's own end, before it or
# after it; a park with no done stands, with its minutes; and how many finished issues took longer
# than their 2 hours, claim to done, is said in one line. Shaped as that night's notes were.
G=g35
WHY(){ printf ',"text":"%s minutes of active work on it, past the 2 hours an issue gets","driver":true' "$1"; }
record g35 '["aaaa1111","bbbb2222"]' "$SLEEPDIR/ended/g35.json"
{
  work claim aaaa1111 0 31 ',"attempts":1'
  work claim aaaa1111 30 32 ',"attempts":1'
  work claim aaaa1111 40 33 ',"attempts":1'
  work claim aaaa1111 50 34 ',"attempts":1'
  work claim aaaa1111 60 36 ',"attempts":1'
  work done aaaa1111 98 32 ',"pr":62,"text":"merged inside its time"'
  work done aaaa1111 179 31 ',"pr":61,"text":"merged after its time ran out"'
  work done bbbb2222 200 36 ',"pr":66,"text":"finished by another session"'
  work parked aaaa1111 230 34 "$(WHY 180)"
  work parked aaaa1111 231 33 "$(WHY 191)"
  work parked aaaa1111 232 36 "$(WHY 172)"
  work parked aaaa1111 250 32 "$(WHY 220)"
  work parked aaaa1111 269 31 "$(WHY 269)"
  work done aaaa1111 340 33 ',"pr":63,"text":"merged after the watchdog parked it"'
} > "$SLEEPDIR/notes/g35.jsonl"
NOW=$(fold_at 400) py render --record "$SLEEPDIR/ended/g35.json" >/dev/null 2>&1
r="$(report_of g35)"
pf="$(section_rows "$r" 'Parked and failed')"
lacks "an issue noted done before the watchdog parked it is not parked (#3276)" "o/r#31" "$pf"
lacks "nor one finished well inside its time whose claim was never ended (#3276)" "o/r#32" "$pf"
lacks "nor one noted done after the watchdog parked it, with no replaces (#3276)" "o/r#33" "$pf"
has "an issue that ran past its time and was not finished is still parked, with its minutes (#3276)" \
  "Parked o/r#34: 180 minutes of active work on it, past the 2 hours an issue gets" "$pf"
has "a done by another session is no record of this claim's end, so its park stands (#3276)" \
  "Parked o/r#36: 172 minutes of active work on it, past the 2 hours an issue gets" "$pf"
check_eq "the section is those two parks and nothing else (#3276)" 2 "$(printf '%s\n' "$pf" | grep -c .)"
check_eq "the morning is handed the same two rows and no finished issue (#3276)" "$pf" \
  "$(needs_rows "$SLEEPDIR/notes/g35.needs.json" | sed -n 's/^parked|[^|]*|[^|]*|//p')"
has "how many finished issues took longer than their time is said in one line, by claim to done (#3276)" \
  "2 issues took longer than the 2 hours an issue gets, from claim to done, and were still finished: o/r#31 and #33." "$r"
lacks "and none of it is handed to the morning as a row (#3276)" "took longer than" "$(needs_rows "$SLEEPDIR/notes/g35.needs.json")"
# The report's 2 hours are the driver's own (driver.ts LIMITS.stuckMs, a limit the code sets, not
# measured), so the two cannot drift apart.
check_eq "the driver's limit is read (#3276)" 2 "$(sed -n 's/^ *stuckMs: \([0-9]*\) \* 60 \* MIN,.*/\1/p' "$DIR/../mods/scope-modes/hooks/driver.ts")"
check_eq "the report's limit is the driver's (#3276)" \
  "$(sed -n 's/^ *stuckMs: \([0-9]*\) \* 60 \* MIN,.*/\1/p' "$DIR/../mods/scope-modes/hooks/driver.ts")" \
  "$(sed -n 's/^STUCK_HOURS = \([0-9]*\).*/\1/p' "$PY")"

# ---- issues filed overnight are said once, under Done, never put to Dan (#3273) ----
# On 2026-11-19 the morning put #3270, filed overnight with every required field, to Dan as a picker,
# and he did not want to check every issue filed overnight. The wake check now writes such an issue
# as a `filed` note, which the report says in one line under Done, with the numbers; one that needs
# him (a field missing, a repository not worked, a twin, a read not made) is still an outward row.
G=g36
record g36 '["aaaa1111"]' "$SLEEPDIR/ended/g36.json"
{
  work claim aaaa1111 0 31 ',"attempts":1'
  work done aaaa1111 30 31 ',"pr":61,"text":"merged"'
  printf '{"v":1,"kind":"filed","at":%s,"by":"aaaa1111","repo":"o/r","issue":70,"text":"Time the new suite","generation":"g36"}\n' "$(fold_at 40)"
  printf '{"v":1,"kind":"filed","at":%s,"by":"aaaa1111","repo":"o/r","issue":71,"text":"Another follow up","generation":"g36"}\n' "$(fold_at 40)"
  printf '{"v":1,"kind":"outward","at":%s,"by":"aaaa1111","text":"Issue created overnight: o/q#5 \\"Elsewhere\\" (in a repository no session worked tonight)","generation":"g36"}\n' "$(fold_at 40)"
} > "$SLEEPDIR/notes/g36.jsonl"
NOW=$(fold_at 60) py render --record "$SLEEPDIR/ended/g36.json" >/dev/null 2>&1
r="$(report_of g36)"
has "the issues filed overnight are one line under Done, with their numbers (#3273)" \
  "2 issues were filed overnight: o/r#70 and #71." "$(printf '%s\n' "$r" | sed -n '/^## Done$/,/^## /p')"
look="$(section_rows "$r" 'Needs a look')"
lacks "and none of them is a Needs a look row (#3273)" "o/r#70" "$look"
has "one that needs Dan is still a row (#3273)" "Done overnight, check it: Issue created overnight: o/q#5 \"Elsewhere\" (in a repository no session worked tonight)" "$look"
lacks "nor is handed to the morning (#3273)" "o/r#70" "$(needs_rows "$SLEEPDIR/notes/g36.needs.json")"
lacks "a filed note is a kind the report knows, never Other notes (#3273)" "## Other notes" "$r"
# The wake check judges a filed issue by the issue field gate's own rules, so the two cannot drift.
WC="$DIR/../mods/scope-modes/hooks/wakecheck.ts"; GATE="$DIR/issue_field_gate.py"
# Each read is pinned first, so two reads that both found nothing cannot pass as agreeing.
check_eq "the gate's priority level is read (#3273)" '^priority-p[0-4]$' "$(sed -n 's/^LEVEL = re.compile(r"\(.*\)", re.IGNORECASE)$/\1/p' "$GATE")"
check_eq "the gate's Open questions heading is read (#3273)" '^[ \t]*#{1,6}[ \t]*Open questions[ \t]*\r?$' "$(sed -n 's/^HEADING_LINE = re.compile(r"(?im)\(.*\)")$/\1/p' "$GATE")"
check_eq "the wake check's priority level is the gate's (#3273)" \
  "$(sed -n 's/^LEVEL = re.compile(r"\(.*\)", re.IGNORECASE)$/\1/p' "$GATE")" "$(sed -n 's|^const LEVEL = /\(.*\)/i$|\1|p' "$WC")"
check_eq "the wake check's Open questions heading is the gate's (#3273)" \
  "$(sed -n 's/^HEADING_LINE = re.compile(r"(?im)\(.*\)")$/\1/p' "$GATE")" "$(sed -n 's|^const OPEN_QUESTIONS = /\(.*\)/im$|\1|p' "$WC")"
rows_written="$(grep -c -E 'row\((hits|lessonHits|deployHits),|(hits|lessonHits|deployHits)\.push\(' "$WC")"
check_eq "the wake check's rows are read from its source (#3273)" 5 "$rows_written"
check_eq "every row the wake check writes leads with a kind it decided on (#3273)" "$rows_written" \
  "$(grep -c -E 'row\((hits|lessonHits|deployHits), [A-Za-z.]+, `\$\{ROW_KINDS[.[]' "$WC")"

# ---- a folded row every refusal of which was finished is marked settled for the morning (#4561) ----
# The morning tells Dan a row a fact settled in one line and never asks it. The fold already says
# when every refusal in it only read, ran when sent again or was followed by its work being
# finished: that is such a fact, so the row carries it. A fold with a refusal still undone does not.
G=g50
record g50 '["aaaa1111"]' "$SLEEPDIR/ended/g50.json"
{
  nv 1 s1 Bash 'git status' ',"read":true'
  nv 2 s2 Bash 'git log -5' ',"read":true'
  nv 3 s3 Bash 'git add a.txt' ''
  printf '{"v":1,"kind":"redone","at":%s,"by":"aaaa1111","tool":"Bash","redoes":["s3"],"text":"Bash ran after its refusal: git add a.txt","generation":"g50"}\n' "$(fold_at 4)"
} > "$SLEEPDIR/notes/g50.jsonl"
NOW=$(fold_at 30) py render --record "$SLEEPDIR/ended/g50.json" >/dev/null 2>&1
settled_of(){   # $1 = the needs file: one line per row, the fact that settled it (or none), then its first words
  python3 -c 'import json,sys; [print("%s|%s" % (r.get("settled") or "none", r["text"][:24])) for r in json.load(open(sys.argv[1]))["rows"] if r["section"] == "parked"]' "$1" 2>&1
}
check_eq "a fold with nothing left undone is handed to the morning as settled, with the fact (#4561)" \
  "every one only read, was sent again unchanged and ran, or was followed by its work being finished|3 calls were refused bec" \
  "$(settled_of "$SLEEPDIR/notes/g50.needs.json")"
has "and the report still lists it (#4561)" "3 calls were refused because auto mode's safety check gave no verdict" "$(section_rows "$(report_of g50)" 'Parked and failed')"
check_eq "a fold with refusals still undone is not settled, nor is any row listed after it (#4561)" "" \
  "$(settled_of "$SLEEPDIR/notes/g31.needs.json" | grep -v '^none|')"
check_eq "the control: that night's fold is among the rows read (#4561)" 1 "$(settled_of "$SLEEPDIR/notes/g31.needs.json" | grep -c '^none|10 calls were refused')"

# ---- how many pickers the morning before asked (#4561) ----
S0=$SINCE
PICKERS="$SLEEPDIR/morning-pickers"
mkdir -p "$PICKERS"
night_after(){   # $1 = generation, $2 = days after the suite's night it began: an ended, quiet night
  SINCE=$((S0 + 86400000 * $2))
  record "$1" '["aaaa1111"]' "$SLEEPDIR/ended/$1.json"
  printf '{"v":1,"kind":"checked","at":%s,"by":"aaaa1111","text":"The overnight check read 1 repository on GitHub.","generation":"%s"}\n{"v":1,"kind":"woke","at":%s,"by":"aaaa1111","generation":"%s"}\n' \
    "$((SINCE + 60000))" "$1" "$((SINCE + 120000))" "$1" > "$SLEEPDIR/notes/$1.jsonl"
  NOW=$((SINCE + 180000)) py render --record "$SLEEPDIR/ended/$1.json" --final >/dev/null 2>&1
  SINCE=$S0
}
# One count a session and night, since each session writes only its own file. $1 = the night, $2 = the day, $3 = the session, $4 = how many.
asked(){
  mkdir -p "$PICKERS/$1"
  printf '{"at":%s,"by":"%s","asked":%s}\n' "$((S0 + 86400000 * $2 + 36000000))" "$3" "$4" >> "$PICKERS/$1/$3.jsonl"
}
asked g60 1 aaaa1111 7; asked g60 1 aaaa1111 1; asked g60 1 bbbb2222 1
night_after g60 1
night_after g61 2
r="$(report_of g61)"
has "the report says how many pickers the morning before asked, and the most by one session (#4561)" \
  "The morning before this night asked 9 pickers across 2 sessions, 8 at most in one session." "$r"
has "a morning of eight pickers in a session, each of one question, is a sentence, never a row handed to the morning (#5123)" "Nothing needs a look." "$r"
check_eq "and hands the morning no row (#4561)" "" "$(needs_rows "$SLEEPDIR/notes/g61.needs.json")"
lacks "the night that morning followed says nothing of its own morning, which had not happened (#4561)" "The morning before this night" "$(report_of g60)"
# Night g62 follows a morning shaped like 2026-12-06: one session asked 35.
asked g61 2 aaaa1111 33; asked g61 2 aaaa1111 2; asked g61 2 bbbb2222 1
night_after g62 3
r="$(report_of g62)"
has "a morning where one session asked more than eight is a Needs a look row, with the count (#5123)" \
  "The morning before this night asked 35 pickers in one session (aaaa1111), over the 8 a morning should take, and 36 across 2 sessions." "$(section_rows "$r" 'Needs a look')"
has "and the row is handed to the morning (#4561)" "look|||The morning before this night asked 35 pickers in one session" "$(needs_rows "$SLEEPDIR/notes/g62.needs.json")"
lacks "the morning two nights back is never said again (#4561)" "asked 9 pickers" "$r"
# Night g63 follows a morning that kept no count: nothing is said, and the count from two mornings back is not said in its place.
night_after g63 4
lacks "a morning that kept no count is not reported, nor is an older one in its place (#4561)" "The morning before this night" "$(report_of g63)"
# A count that cannot be read is said, never read as a morning that asked nothing.
asked g63 4 bbbb2222 1; asked g63 4 aaaa1111 1; echo 'not json' >> "$PICKERS/g63/aaaa1111.jsonl"
night_after g64 5
has "a count with a line that cannot be read is a Needs a look row saying so (#4561)" \
  "How many pickers the morning before this night asked could not be read (line 2 of the count aaaa1111 kept is not a count)." "$(section_rows "$(report_of g64)" 'Needs a look')"
lacks "and no number is made of the lines that could be read (#4561)" "The morning before this night asked" "$(report_of g64)"
# A count that is not text is said the same way, and the night's report is still written.
mkdir -p "$PICKERS/g64"
printf '\377\376{"at":1,"by":"aaaa1111","asked":1}\n' > "$PICKERS/g64/aaaa1111.jsonl"
night_after g65 6
has "a count that is not text is a Needs a look row, and the report is still written (#4561)" \
  "How many pickers the morning before this night asked could not be read (the count aaaa1111 kept is not text)." "$(section_rows "$(report_of g65)" 'Needs a look')"
has "and the rest of that night's report is there (#4561)" "# Sleep report, night of" "$(report_of g65)"
# A night's record that cannot be read may be the night before, so no older night's morning is said
# in its place. The record's modified time stands for when its night ended, set here as the suite's
# nights are: by the clock the suite hands the script.
modified(){ python3 -c 'import os, sys; t = int(sys.argv[2]) / 1000; os.utime(sys.argv[1], (t, t))' "$1" "$2"; }   # $1 = a file, $2 = its modified time in ms
printf '{"at":1,"by":"aaaa1111","asked":1}\n' > "$PICKERS/g64/aaaa1111.jsonl"
echo 'not json' > "$SLEEPDIR/ended/g65.json"
modified "$SLEEPDIR/ended/g65.json" "$((S0 + 86400000 * 6 + 180000))"
night_after g66 7
has "a night's record that cannot be read, and may be the night before, is a Needs a look row saying so (#4561)" \
  "How many pickers the morning before this night asked could not be read (the record of a night that may be the one before it, g65.json, could not be read)." "$(section_rows "$(report_of g66)" 'Needs a look')"
lacks "and the morning of an older night is not said in its place (#4561)" "The morning before this night asked" "$(report_of g66)"
# Once a later night is on record the unreadable one is older than the night before, and is passed over.
asked g66 7 aaaa1111 2
night_after g67 8
has "a record that cannot be read and ended before the night before began is passed over (#4561)" \
  "The morning before this night asked 2 pickers across 1 session, 2 at most in one session." "$(report_of g67)"

quiet_night(){   # $1 = generation, $2 = the five hour limit's highest percent, $3 = whether a second worker went quiet (yes or no), $4 = "save" for a lasting save refused overnight
  local sd="$WORK/$1/.claude/state/sleep" workers='["aaaa1111"]'
  [ "$3" = yes ] && workers='["aaaa1111","bbbb2222"]'
  mkdir -p "$sd/ended" "$sd/notes"
  printf '{"v":1,"generation":"%s","since":%s,"until":%s,"night":"2026-10-07","bootTime":1759800000,"report":"%s/%s.md","reportsPerSession":true,"startedBy":{"sessionId":"aaaa1111","cwd":"/r/repo/%s"},"workers":%s,"placeBefore":"home"}' \
    "$1" "$SINCE" "$((SINCE + 86400000))" "$DL" "$1" "$STAMP" "$workers" > "$sd/ended/$1.json"
  {
    echo '{"v":1,"kind":"heartbeat","at":'"$((SINCE + 600000))"',"by":"aaaa1111","usage":{"rateLimits":[{"kind":"five_hour","percentUsed":'"$2"'},{"kind":"seven_day","percentUsed":20}]},"generation":"'"$1"'"}'
    [ "${4:-}" = save ] && echo '{"v":1,"kind":"save","at":'"$((SINCE + 650000))"',"by":"aaaa1111","files":["~/.claude/CLAUDE.md"],"rule":"Always ask first.","generation":"'"$1"'"}'
    echo '{"v":1,"kind":"stopped","at":'"$((SINCE + 700000))"',"by":"aaaa1111","text":"queue empty","generation":"'"$1"'"}'
    echo '{"v":1,"kind":"checked","at":'"$WOKE"',"by":"aaaa1111","text":"The overnight check read 0 repositories and left nothing out.","generation":"'"$1"'"}'
    echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"aaaa1111","generation":"'"$1"'"}'
  } > "$sd/notes/$1.jsonl"
  out="$(NOW=$WOKE HOME="$WORK/hm" SLEEP_REPORT_NOW_MS=$WOKE python3 "$PY" render --record "$sd/ended/$1.json" --final 2>&1)" || echo "FAIL: the final render of $1 failed: $out"
}
quiet_night g70 100 yes
check_eq "a night with a session gone quiet and a limit reached hands both to the morning as rows, and nothing else (#4613)" \
  "look|bbbb2222||Session bbbb2222 ended unexpectedly: it never wrote a note.|look|||Limit reached overnight: 5 hour limit at 100% (aaaa1111 at 11:52 PM ET)." \
  "$(needs_rows "$WORK/g70/.claude/state/sleep/notes/g70.needs.json" | tr '\n' '|' | sed 's/|$//')"
has "and the whole night's report lists the limit under Needs a look too" "- Limit reached overnight: 5 hour limit at 100%" \
  "$(cat "$WORK/g70/.claude/state/sleep/notes/g70.report.md" 2>/dev/null)"
quiet_night g71 40 no
check_eq "a night with neither hands over no row (#4613)" "" "$(needs_rows "$WORK/g71/.claude/state/sleep/notes/g71.needs.json")"
has "a limit not reached is still said under Limits and usage, as its highest" "5 hour limit: highest 40%" \
  "$(cat "$WORK/g71/.claude/state/sleep/notes/g71.report.md" 2>/dev/null)"
quiet_night g72 40 no save
check_eq "a save refused overnight is handed to the morning as a row of its own (#4613)" \
  "look|aaaa1111||Save waiting for you: Always ask first., to ~/.claude/CLAUDE.md (aaaa1111 at 11:52 PM ET)." \
  "$(needs_rows "$WORK/g72/.claude/state/sleep/notes/g72.needs.json" | tr '\n' '|' | sed 's/|$//')"

quiet_night g73 40 no
{
  echo '{"v":1,"kind":"outward","at":'"$((WOKE - 1000))"',"by":"aaaa1111","about":"o/planner","text":"Scheduled run overnight: o/planner nightly, failed","generation":"g73"}'
  echo '{"v":1,"kind":"unmeasured","at":'"$((WOKE - 1000))"',"by":"aaaa1111","about":"o/planner","text":"milestones in o/planner were not checked","generation":"g73"}'
  echo '{"v":1,"kind":"unmeasured","at":'"$((WOKE - 1000))"',"by":"aaaa1111","text":"GitHub was not checked at all","generation":"g73"}'
  echo '{"v":1,"kind":"claim","at":'"$((SINCE + 660000))"',"by":"cccc3333","repo":"o/planner","issue":5,"generation":"g73"}'
  echo '{"v":1,"kind":"released","at":'"$((SINCE + 670000))"',"by":"cccc3333","repo":"o/planner","issue":5,"text":"out of time","generation":"g73"}'
  echo '{"v":1,"kind":"save","at":'"$((SINCE + 680000))"',"by":"cccc3333","files":["rules.md"],"rule":"Name the file.","generation":"g73"}'
} >> "$WORK/g73/.claude/state/sleep/notes/g73.jsonl"
NOW=$WOKE HOME="$WORK/hm" SLEEP_REPORT_NOW_MS=$WOKE python3 "$PY" render --record "$WORK/g73/.claude/state/sleep/ended/g73.json" --final >/dev/null 2>&1
G73="$(needs_rows "$WORK/g73/.claude/state/sleep/notes/g73.needs.json")"
has "a failed scheduled run carries the repository the overnight check noted (#4931)" "look||o/planner|Done overnight, check it: Scheduled run overnight: o/planner nightly, failed" "$G73"
has "so does what the check could not read there (#4931)" "look||o/planner|Not checked overnight: milestones in o/planner were not checked" "$G73"
has "and what it could not read anywhere carries none (#4931)" "look|||Not checked overnight: GitHub was not checked at all" "$G73"
has "a claim given back carries its repository (#4931)" "look|cccc3333|o/planner|o/planner#5 was given back by cccc3333" "$G73"
has "a save carries the one repository its session worked in (#4931)" "look|cccc3333|o/planner|Save waiting for you: Name the file." "$G73"

quiet_night g5968 40 no
MADE_UP="SAMPLEVALUE-123"
{
  echo '{"v":1,"kind":"claim","at":'"$((SINCE + 610000))"',"by":"aaaa1111","repo":"o/planner","issue":7,"generation":"g5968"}'
  echo '{"v":1,"kind":"confirmation","at":'"$((SINCE + 620000))"',"by":"aaaa1111","cwd":"/r/repo","service":"claude.ai Supabase","tools":["execute_sql"],"message":"Confirm DROP '"$MADE_UP"'","statement":"drop function a(); -- '"$MADE_UP"'","text":"'"$MADE_UP"'","generation":"g5968"}'
  echo '{"v":1,"kind":"confirmation","at":'"$((SINCE + 680000))"',"by":"aaaa1111","service":"claude.ai Supabase","tools":["execute_sql","apply_migration"],"generation":"g5968"}'
  echo '{"v":1,"kind":"confirmation","at":'"$((SINCE + 740000))"',"by":"cccc3333","service":"claude.ai  Supabase","tools":[],"generation":"g5968"}'
  echo '{"v":1,"kind":"confirmation","at":'"$((SINCE + 800000))"',"by":"cccc3333","service":7,"tools":"execute_sql '"$MADE_UP"'","generation":"g5968"}'
} >> "$WORK/g5968/.claude/state/sleep/notes/g5968.jsonl"
NOW=$WOKE HOME="$WORK/hm" SLEEP_REPORT_NOW_MS=$WOKE python3 "$PY" render --record "$WORK/g5968/.claude/state/sleep/ended/g5968.json" --final >/dev/null 2>&1
G5968="$(needs_rows "$WORK/g5968/.claude/state/sleep/notes/g5968.needs.json")"
G5968_WRITTEN="$(cat "$WORK/g5968/.claude/state/sleep/notes/g5968.needs.json" "$WORK/g5968/.claude/state/sleep/notes/g5968.report.md" "$WORK/g5968/.claude/state/sleep/reports/g5968/"* 2>/dev/null)"
has "a confirmation a connected service asked for overnight is handed to the morning with the service, the tool, the time, the session and the issue it held (#5968)" \
  "look|aaaa1111|o/planner|claude.ai Supabase asked for its own confirmation of execute_sql at 11:52 PM ET, and sleep mode declined it. Nothing ran (session aaaa1111, while o/planner#7 was being worked)." "$G5968"
has "with two calls open to the service both are named, and it says it is not known which (#5968)" \
  "look|aaaa1111|o/planner|claude.ai Supabase asked for its own confirmation at 11:53 PM ET while 2 calls to it were open (execute_sql and apply_migration), and sleep mode declined it. Which call it was for is not known, and that one did not run (session aaaa1111, while o/planner#7 was being worked)." "$G5968"
has "with no call open the service is named alone, by a session that held no issue (#5968)" \
  "look|cccc3333||claude.ai Supabase asked for its own confirmation at 11:54 PM ET, and sleep mode declined it. No open call to it was found, so the call it was for is not known, and nothing ran (session cccc3333)." "$G5968"
has "a note whose service is no text and whose tools are no list names neither (#5968)" \
  "look|cccc3333||A connected service asked for its own confirmation at 11:55 PM ET, and sleep mode declined it. No open call to it was found, so the call it was for is not known, and nothing ran (session cccc3333)." "$G5968"
has "the whole night's report lists it under Needs a look (#5968)" "- claude.ai Supabase asked for its own confirmation of execute_sql at 11:52 PM ET" "$G5968_WRITTEN"
lacks "nothing the service or the statement said is written to the rows or to any report, whatever field of the note held it (#5968)" "$MADE_UP" "$G5968_WRITTEN"
lacks "and a confirmation is no unknown kind of note, whose fields would be printed whole (#5968)" "confirmation from" "$G5968_WRITTEN"
has "the made up value was in the notes the report was built from (#5968)" "$MADE_UP" "$(cat "$WORK/g5968/.claude/state/sleep/notes/g5968.jsonl")"

# ---- the report leads with the night's merges that deploy, and how each deploy ended (#4920) ----
# Sleep mode keeps one folder a night of the merges it let through where a merge deploys
# (mods/scope-modes/hooks/deploynight.ts). The rows are that file's nightReport, asked through
# lib/sleep-deploys.mjs: at wake each deploy still open is read from GitHub, before wake nothing is.
# The pull requests and checks here are invented, in the shapes GitHub's
# REST API gives.
DN_SHA5=5555555555555555555555555555555555555555; DN_SHA6=6666666666666666666666666666666666666666; DN_SHA9=9999999999999999999999999999999999999999
deploy_night(){   # $1 = generation: an ended, quiet night with a sleep folder of its own, not yet rendered
  local sd="$WORK/$1/.claude/state/sleep"
  mkdir -p "$sd/ended" "$sd/notes"
  printf '{"v":1,"generation":"%s","since":%s,"until":%s,"night":"2026-10-07","bootTime":1759800000,"report":"%s/%s.md","reportsPerSession":true,"startedBy":{"sessionId":"aaaa1111","cwd":"/r/repo/%s"},"workers":["aaaa1111"],"placeBefore":"home"}' \
    "$1" "$SINCE" "$((SINCE + 86400000))" "$DL" "$1" "$STAMP" > "$sd/ended/$1.json"
  {
    echo '{"v":1,"kind":"stopped","at":'"$((SINCE + 700000))"',"by":"aaaa1111","text":"queue empty","generation":"'"$1"'"}'
    echo '{"v":1,"kind":"checked","at":'"$((SINCE + 800000))"',"by":"aaaa1111","text":"The overnight check read 1 repository on GitHub; left out as healthy: 2 scheduled runs passed.","generation":"'"$1"'"}'
    echo '{"v":1,"kind":"woke","at":'"$WOKE"',"by":"aaaa1111","generation":"'"$1"'"}'
  } > "$sd/notes/$1.jsonl"
}
deploy_let(){   # $1 = generation, $2 = pull request, $3 = minutes after sleep began: a merge of acme/widget let through
  mkdir -p "$WORK/$1/.claude/state/sleep/deploys/$1"
  printf '{"v":1,"repo":"acme/widget","pr":%s,"at":%s,"session":"aaaa1111","checks":["Deploy app"]}' "$2" "$((SINCE + 60000 * $3))" > "$WORK/$1/.claude/state/sleep/deploys/$1/acme@widget@$2.entry.json"
}
deploy_gh(){   # $1 = pull request, $2 = its merge commit, $3 = how its deploy check ended (nothing: still running)
  printf '{"number":%s,"merged":true,"merge_commit_sha":"%s","body":""}' "$1" "$2" > "$FAKE/gh-api-repos_acme_widget_pulls_$1"
  if [ -n "${3:-}" ]; then printf '{"total_count":1,"check_runs":[{"id":1,"name":"Deploy app","status":"completed","conclusion":"%s","check_suite":{"id":61}}]}' "$3"
  else printf '{"total_count":1,"check_runs":[{"id":1,"name":"Deploy app","status":"in_progress","conclusion":null,"check_suite":{"id":61}}]}'; fi > "$FAKE/gh-api-repos_acme_widget_commits_$2_check-runs_check_name_Deploy%20app_per_page_100"
}
deploy_run(){   # $1 = how the check Build ended in the workflow run a skipped Deploy app sits in
  printf '{"total_count":2,"check_runs":[{"id":1,"name":"Deploy app","status":"completed","conclusion":"skipped"},{"id":2,"name":"Build","status":"completed","conclusion":"%s"}]}' "$1" > "$FAKE/gh-api-repos_acme_widget_check-suites_61_check-runs_per_page_100"
}
deploy_render(){   # $1 = generation, $2 = --final or nothing: the whole night's report
  HOME="$WORK/hm" SLEEP_REPORT_NOW_MS=$WOKE python3 "$PY" render --record "$WORK/$1/.claude/state/sleep/ended/$1.json" ${2:+"$2"} >/dev/null 2>&1
  cat "$WORK/$1/.claude/state/sleep/notes/$1.report.md" 2>/dev/null
}
deploy_needs(){ needs_rows "$WORK/$1/.claude/state/sleep/notes/$1.needs.json" | tr '\n' '|' | sed 's/|$//'; }
deploy_api_calls(){ grep -c '^gh \[api\]' "$FAKE/calls"; }

# A night with a failed deploy, a merge held after it and one let past it as a fix, a live deploy,
# and a merge GitHub shows unmerged.
deploy_night g80
deploy_let g80 5 60; deploy_let g80 6 30; deploy_let g80 8 90; deploy_let g80 9 100
deploy_gh 5 "$DN_SHA5" failure; deploy_gh 6 "$DN_SHA6" success; deploy_gh 9 "$DN_SHA9" success
printf '{"number":8,"merged":false,"merge_commit_sha":null,"body":""}' > "$FAKE/gh-api-repos_acme_widget_pulls_8"
printf '{"v":1,"repo":"acme/widget","pr":7,"at":%s,"session":"aaaa1111","past":5}' "$((SINCE + 7200000))" > "$WORK/g80/.claude/state/sleep/deploys/g80/acme@widget@7.held-5.json"
printf '{"v":1,"repo":"acme/widget","pr":9,"at":%s,"session":"aaaa1111","past":5,"how":"fix"}' "$((SINCE + 6000000))" > "$WORK/g80/.claude/state/sleep/deploys/g80/acme@widget@9.past-5.json"
DN_FAILED="acme/widget: the deploy of PR #5, let through at 12:42 AM ET on Thu Oct 8, failed (its check Deploy app is failure on its merge commit ${DN_SHA5:0:12}). Held after it: PR #7. Let past it: PR #9 as a fix."
r="$(deploy_render g80 --final)"
check_eq "the night's deploys lead the report, before what needs a look (#4920)" "## Overnight deploys|## Needs a look" "$(printf '%s\n' "$r" | grep '^## ' | sed -n '1,2p' | tr '\n' '|' | sed 's/|$//')"
check_eq "each merge that deploys is a row saying how its deploy ended, the failed one first with what was held after it and let past it (#4920)" \
  "$DN_FAILED|acme/widget: the deploy of PR #6, let through at 12:12 AM ET on Thu Oct 8, is live (its check Deploy app passed on its merge commit ${DN_SHA6:0:12}).|acme/widget: the deploy of PR #9, let through at 1:22 AM ET on Thu Oct 8, is live (its check Deploy app passed on its merge commit ${DN_SHA9:0:12}). It was let past the deploy of PR #5 as a fix.|acme/widget: PR #8 was let through at 1:12 AM ET on Thu Oct 8 and GitHub shows it unmerged, so it deployed nothing." \
  "$(section_rows "$r" "Overnight deploys" | tr '\n' '|' | sed 's/|$//')"
check_eq "a failed overnight deploy is the one row handed to the morning, and a live or unmerged one is none (#4920)" "look||acme/widget|$DN_FAILED" "$(deploy_needs g80)"
has "and the page does not then say nothing needs a look (#4920)" "Nothing else needs a look." "$r"
lacks "nor say it the way a clean night does (#4920)" "Nothing needs a look." "$r"

deploy_night g84; deploy_let g84 5 60; deploy_gh 5 "$DN_SHA5" failure
echo '{"v":1,"kind":"save","at":'"$((SINCE + 900000))"',"by":"aaaa1111","files":["~/.claude/CLAUDE.md"],"rule":"Always ask first.","generation":"g84"}' >> "$WORK/g84/.claude/state/sleep/notes/g84.jsonl"
r="$(deploy_render g84 --final)"
check_eq "a failed overnight deploy is handed to the morning ahead of the other rows (#4920)" "2 look||acme/widget|acme/widget: the deploy of PR #5, let through at 12:42 AM ET on Thu Oct 8, failed (its check Deploy app is failure on its merge commit ${DN_SHA5:0:12})." \
  "$(needs_rows "$WORK/g84/.claude/state/sleep/notes/g84.needs.json" | wc -l | tr -d ' ') $(needs_rows "$WORK/g84/.claude/state/sleep/notes/g84.needs.json" | sed -n '1p')"

deploy_night g81; deploy_let g81 5 60; before="$(deploy_api_calls)"
r="$(deploy_render g81)"
check_eq "before wake a merge that deploys is said as let through, its deploy read at wake (#4920)" \
  "acme/widget: PR #5 was let through at 12:42 AM ET on Thu Oct 8; how its deploy ended is read from GitHub at wake." "$(section_rows "$r" "Overnight deploys")"
check_eq "and GitHub is asked nothing for it before wake (#4920)" "$before" "$(deploy_api_calls)"
check_eq "and a deploy not yet read is no row handed to the morning (#4920)" "" "$(deploy_needs g81)"

deploy_gh 5 "$DN_SHA5"
r="$(deploy_render g81 --final)"
DN_RUNNING="acme/widget: the deploy of PR #5, let through at 12:42 AM ET on Thu Oct 8, is unconfirmed (its check Deploy app is in_progress on its merge commit ${DN_SHA5:0:12})."
check_eq "a deploy still running at wake is said as unconfirmed (#4920)" "$DN_RUNNING" "$(section_rows "$r" "Overnight deploys")"
check_eq "and is a row handed to the morning (#4920)" "look||acme/widget|$DN_RUNNING" "$(deploy_needs g81)"

# A night with no such merge has no such section, is never said as one that could not be read, and
# hands the morning no row. Nor does a night whose every deploy is live.
deploy_night g82
r="$(deploy_render g82 --final)"
lacks "a night with no merge that deploys has no deploys section (#4920)" "Overnight deploys" "$r"
has "and says nothing needs a look (#4920)" "Nothing needs a look." "$r"
check_eq "and hands the morning no row (#4920)" "" "$(deploy_needs g82)"
deploy_night g85; deploy_let g85 6 30; deploy_gh 6 "$DN_SHA6" success
r="$(deploy_render g85 --final)"
check_eq "a night whose every deploy is live says each one (#4920)" "acme/widget: the deploy of PR #6, let through at 12:12 AM ET on Thu Oct 8, is live (its check Deploy app passed on its merge commit ${DN_SHA6:0:12})." "$(section_rows "$r" "Overnight deploys")"
check_eq "and hands the morning no row, saying nothing needs a look (#4920)" "|1" "$(deploy_needs g85)|$(printf '%s\n' "$r" | grep -c '^Nothing needs a look\.$')"

deploy_night g86; deploy_let g86 6 30; deploy_gh 6 "$DN_SHA6" skipped; deploy_run failure
r="$(deploy_render g86 --final)"
DN_SKIPPED="acme/widget: the deploy of PR #6, let through at 12:12 AM ET on Thu Oct 8, did not run (its check Deploy app was skipped on its merge commit ${DN_SHA6:0:12}, in a run where the check Build failed), which is read as a failed deploy."
check_eq "a deploy whose listed check was skipped beside a failed check is said as one that did not run (#4920)" "$DN_SKIPPED" "$(section_rows "$r" "Overnight deploys")"
check_eq "and is a row handed to the morning (#4920)" "look||acme/widget|$DN_SKIPPED" "$(deploy_needs g86)"

deploy_night g87; deploy_let g87 6 30; deploy_gh 6 "$DN_SHA6" skipped; deploy_run success
r="$(deploy_render g87 --final)"
check_eq "a merge whose every listed check was skipped where no check failed is said as one that did not deploy (#4920)" \
  "acme/widget: PR #6, let through at 12:12 AM ET on Thu Oct 8, merged and did not deploy (its check Deploy app was skipped on its merge commit ${DN_SHA6:0:12} in a run where no check failed)." "$(section_rows "$r" "Overnight deploys")"
check_eq "and hands the morning no row, saying nothing needs a look (#4920)" "|1" "$(deploy_needs g87)|$(printf '%s\n' "$r" | grep -c '^Nothing needs a look\.$')"

deploy_night g83; deploy_let g83 5 60; printf 'not a record' > "$WORK/g83/.claude/state/sleep/deploys/g83/acme@widget@6.entry.json"
printf '{"v":1,"repo":"acme/gadget","pr":9,"at":%s,"session":"aaaa1111","checks":["Deploy app"]}' "$((SINCE + 60000 * 30))" > "$WORK/g83/.claude/state/sleep/deploys/g83/acme@gadget@9.entry.json"
printf '{"number":9,"merged":true,"merge_commit_sha":"%s","body":""}' "$DN_SHA9" > "$FAKE/gh-api-repos_acme_gadget_pulls_9"
printf '{"total_count":1,"check_runs":[{"id":1,"name":"Deploy app","status":"completed","conclusion":"success","check_suite":{"id":62}}]}' > "$FAKE/gh-api-repos_acme_gadget_commits_${DN_SHA9}_check-runs_check_name_Deploy%20app_per_page_100"
r="$(deploy_render g83 --final)"
DN_UNREAD="The record of tonight's deploys in acme/widget could not be read (acme@widget@6.entry.json is not JSON), so which merges deployed there overnight and how each ended is not known."
DN_BESIDE="acme/gadget: the deploy of PR #9, let through at 12:12 AM ET on Thu Oct 8, is live (its check Deploy app passed on its merge commit ${DN_SHA9:0:12})."
check_eq "one repository's record of the night's deploys that cannot be read is said where the deploys would be, and another repository's deploy is still reported (#4920)" "$(printf '%s\n%s' "$DN_UNREAD" "$DN_BESIDE")" "$(section_rows "$r" "Overnight deploys")"
check_eq "and is a row handed to the morning (#4920)" "look||acme/widget|$DN_UNREAD" "$(deploy_needs g83)"

# Nor is a reading that could not be run: node missing or too old to run the mod's files.
mkdir -p "$WORK/no-node"; printf '#!/bin/bash\necho "TypeError [ERR_UNKNOWN_FILE_EXTENSION]: Unknown file extension .ts" >&2\nexit 1\n' > "$WORK/no-node/node"; chmod +x "$WORK/no-node/node"
r="$(PATH="$WORK/no-node:$PATH" deploy_render g81 --final)"
DN_NORUN="The record of tonight's deploys could not be read (node exited 1: TypeError [ERR_UNKNOWN_FILE_EXTENSION]: Unknown file extension .ts), so which merges deployed overnight and how each ended is not known."
check_eq "a reading of the night's deploys that could not be run is said, with why (#4920)" "$DN_NORUN" "$(section_rows "$r" "Overnight deploys")"
check_eq "and is a row handed to the morning (#4920)" "look|||$DN_NORUN" "$(deploy_needs g81)"

# ---- where the writes landed ----
# The stamp is proved present in what this suite wrote before its absence from the real Downloads is
# read as evidence (L375): a stamp that had stopped reaching the report would pass the check below.
check_eq "every report this suite wrote carries its stamp" 30 "$(grep -l -F -- "$STAMP" "$SLEEPDIR"/reports/*/'Sleep report '*.md 2>/dev/null | wc -l | tr -d ' ')"
leaked="$(find "$REAL_DOWNLOADS" -maxdepth 1 -type f -newer "$WORK/began" -size -1024k -exec grep -l -F -- "$STAMP" {} + 2>/dev/null)"
check_eq "the real Downloads gained nothing this suite wrote" "" "$leaked"
# Every record here names its report in the suite's own Downloads, as /sleep did before #4613.
check_eq "a render writes nothing under the Downloads folder the suite gives it (#4613)" "" "$(find "$DL" "$DL2" -type f 2>/dev/null)"
# Named "Sleep report <night>.md" (Dan, decision 4), a space in the name, so listed one a line.
check_eq "every report landed in its night's reports folder (#4613)" "g1/Sleep report g1.md|g11/Sleep report g11.md|g12/Sleep report g12.md|g13/Sleep report g13.md|g14/Sleep report g14.md|g15/Sleep report g15.md|g2/Sleep report g2.md|g3/Sleep report g3.md|g31/Sleep report g31.md|g32/Sleep report g32.md|g33/Sleep report g33.md|g34/Sleep report g34.md|g35/Sleep report g35.md|g36/Sleep report g36.md|g37/Sleep report g37.md|g38/Sleep report g38.md|g5/Sleep report g5.md|g50/Sleep report g50.md|g6/Sleep report g6.md|g60/Sleep report g60.md|g61/Sleep report g61.md|g62/Sleep report g62.md|g63/Sleep report g63.md|g64/Sleep report g64.md|g65/Sleep report g65.md|g66/Sleep report g66.md|g67/Sleep report g67.md|g7/Sleep report g7.md|g8/Sleep report g8.md|g9/Sleep report g9.md" \
  "$(cd "$SLEEPDIR/reports" && ls -d */'Sleep report '*.md 2>/dev/null | LC_ALL=C sort | tr '\n' '|' | sed 's/|$//')"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
