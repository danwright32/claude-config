#!/usr/bin/env bash
# Tests for feature-issue-review.sh and the instruction it now points at.
#
# The 8,000 character instruction used to live inside this hook as a JSON heredoc.
# It moved to review/issue-review.md (claude-config#243) because a Stop hook's
# `reason` is printed to Dan verbatim, so everything addressed to Claude was landing
# on his screen. The rules did not change; where they live did.
#
# What has to be checked did not change either. The instruction is the ONLY carrier
# of a set of rules that were each got wrong in practice, and a silent drop brings
# the original problem straight back, so each is asserted individually. The JSON
# parse check moved with them: the hook still holds one hand written JSON payload,
# the fallback it emits when the pointer cannot be built, and an unescaped quote
# there makes Claude Code drop the hook with nothing in the transcript to say so.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/feature-issue-review.sh"
INSTRUCTION="$DIR/review/issue-review.md"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-issue-review.XXXXXX")" || exit 2
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
WORK="$(cd "$WORK" && pwd)"
trap 'rm -rf "$WORK"' EXIT
# The temp directory this suite was STARTED with, kept so the end of the file can prove that
# nothing the hook writes landed there (claude-config#1019).
REAL_TMPDIR="${TMPDIR:-/tmp}"
# Every file the hook under test writes (the findings, each session's stamp, the cooldown and muted
# stamps) goes under $TMPDIR, and this suite left them all in the real one, one set per throwaway
# project per run (claude-config#1019). Pointed at this run's own directory, the way
# test-subagent-issue-harvest.sh already does, so the hook still computes the names it computes in
# production and the trap above reclaims the lot (L2).
export TMPDIR="$WORK/tmp"
mkdir -p "$TMPDIR"

# Pinned to a throwaway spool, so this suite is structurally unable to write into
# the real one (L2). A sibling suite did exactly that 120 times before it was noticed.
export CLAUDE_ISSUE_SPOOL_DIR="$WORK/spool"
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR"

# The area check's weekly line (claude-config#1511) reads a log of its own. Pointed at a throwaway
# folder whose weekly stamp is fresh, so every review below that is not about the line sees no line
# and touches nothing real; the cases near the end point each review at a folder of their own.
export CLAUDE_AREA_CHECK_DIR="$WORK/area"
mkdir -p "$CLAUDE_AREA_CHECK_DIR"
printf '%s' "$(( $(date +%s) * 1000 ))" > "$CLAUDE_AREA_CHECK_DIR/weekly-line.stamp"

pass=0
fail=0
check() { # check <description> <ok|why-not>
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

# --- the instruction file has to exist, or the review points at nothing ---
[ -f "$INSTRUCTION" ] \
  && check "the instruction file exists" ok \
  || check "the instruction file exists" "nothing at $INSTRUCTION"

instruction="$(cat "$INSTRUCTION" 2>/dev/null)"

# --- the rules the instruction is the only carrier of ---
# Each of these exists because it was got wrong in practice.
needs=(
  "MILESTONE AND PRIORITY"          # both axes required on every issue
  "priority-p0"                     # the scale is spelled out, not assumed
  "priority-p2"
  "priority-p4"
  "[priority, categories, milestone]"
  "Ungrouped"                       # the catch-all is still offered
  "milestone-candidates.sh"         # the backlog is READ before a milestone is chosen
  "READ THE TITLES"                 # the score ranks the shortlist, the reader decides (#265)
  "DUPLICATE-RISK"                  # an idea that already exists is not filed again
  "CLOSE-MATCH"                     # and one whose title shares nothing still has to be read
  "CHECK THOSE BEFORE FILING"       # which only works if the lines are actually read
  "2 OR MORE issues would go into it at once"  # the bar for opening a new milestone
  "--create-approved"
  "--for-issues <n>"                # and the cluster size is stated, because the script now enforces it
  "gh issue edit"                   # and the siblings actually get moved
  "plan-council"                    # planning a feature still belongs there
  "ensure-priority-labels.sh"       # how to make the labels exist
  "severity:*"                      # the retired scale is named as retired
  "NAMING.md"                       # points at the shared rule
  "FILE THEM YOURSELF, no picker"
  "Decided for you"
  "Already filed, or already turned down"
  "that failed to file, or waits on me"
  "Exit 6: file nothing, keep it (5)"
  "issue-spool.sh note . \"<it>\" \"<you>\" \"\" kept"
  "claude-suggested"                # the forbidden attribution label
  "EVERY area label that genuinely applies"  # labels are many per issue, not one
  "STARTING POINT, not a closed set"         # the vocabulary is guidance, not a cage
  "gh label list"                            # read the repo's own labels first
  "data-integrity"                           # the area vocabulary is actually listed
  "ISSUE REVIEW"                             # the banner it has to open with
  "SECOND PASS"                              # the reflection folds in here
  "TO FILE THESE"                            # the clear command the render wrote (#287)
  "Run that line, verbatim"                  # and it is run as it stands, not reconstructed
  "do NOT drop any of its arguments"         # its last one is the stamp of what was read (#381)
  "THESE cannot be filed from this review"   # a render with no stamp has nothing to run (#381)
  "harvested after the review was rendered"  # and a clear that left late arrivals needs nothing (#381)
)
# --- and the wording it must NOT carry any more ---------------------------
# The rule that ad hoc filing may never open a milestone was REVERSED on 2026-09-02,
# after Dan opened his list and found Ungrouped holding 98 issues in this repo, 157
# in bidspoke and 102 in new-agent-onboarding, with obvious clusters inside them. The
# assertion that used to guard the old rule is deleted rather than adjusted: its whole
# content was the decision being reversed, so keeping it in any form would leave a
# test defending the behaviour that was removed (L252).
#
# These two are the wording that CAUSED the pile-up. The ban itself, and the sentence
# that primed every idea toward the holding pen before it had even been looked at.
#
# The third is the clear command as a FIXED line (claude-config#287). It passed no session
# transcript, so it keyed on the git common dir while the render that produced the findings keyed
# on the transcript's directory, and the two agreed only when those roots coincided. The render now
# writes the command it means, so any fixed form here is a second derivation of the same key and
# the exact failure over again (L70, L285). Matched on the whole invocation rather than on the
# words, so the prose explaining why it is gone does not answer for it (L135).
forbidden=(
  "NEVER create a new milestone"
  "Most of these ideas are standalone fixes"
  "there is no third option"
  "issue-spool.sh clear \"\$PWD\""
)
for gone in "${forbidden[@]}"; do
  if [[ "$instruction" != *"$gone"* ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: the instruction should no longer carry '$gone'"
  fi
done

for want in "${needs[@]}"; do
  if [[ "$instruction" == *"$want"* ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: the instruction should still carry '$want'"
  fi
done

# --- the instruction must obey the writing rule it enforces ---
# It tells Claude never to use dashes as punctuation, and it once used 17 em dashes
# doing so. A rule contradicted by the prose around it loses to the demonstration
# (L270). The characters are BUILT rather than written, because a file holding one
# literally is what the pre push style hook blocks, and it cannot tell a line banning
# the character from a line using it.
emdash="$(printf '\xe2\x80\x94')"
endash="$(printf '\xe2\x80\x93')"
if [[ "$instruction" != *"$emdash"* && "$instruction" != *"$endash"* ]]; then
  pass=$((pass + 1))
else
  fail=$((fail + 1))
  echo "FAIL: the instruction contains an em or en dash, which the style rule forbids"
fi

# --- the hook's fallback payload has to be valid JSON ---
# It is the one hand written JSON left in the hook. An unescaped quote there is
# invisible: Claude Code drops the hook and the review simply stops happening.
IFS= read -r -d '' result_prog <<'PY' || true
import json, re, sys

src = open(sys.argv[1]).read()
blocks = re.findall(r"cat <<'JSON'\n(.*?)\nJSON", src, re.S)
if not blocks:
    print("no JSON heredoc found, so the fallback payload is missing")
    sys.exit(0)
for block in blocks:
    try:
        payload = json.loads(block)
    except Exception as exc:
        print("JSON does not parse: %s" % exc)
        sys.exit(0)
    if payload.get("decision") != "block":
        print("decision should be 'block', got %r" % payload.get("decision"))
        sys.exit(0)
    if not (payload.get("reason") or "").strip():
        print("reason is empty")
        sys.exit(0)
print("ok")
PY
result="$(python3 -c "$result_prog" "$HOOK" </dev/null)"
check "the hook's fallback payload is valid JSON with a block decision and a reason" "$result"

# ---------------------------------------------------------------------------
# The spool wiring: what the review does with findings that are waiting.
# ---------------------------------------------------------------------------
TRANSCRIPT="$WORK/transcript.jsonl"
{
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"do the thing"}}'
  printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Edit","id":"t1","input":{}}]}}'
  printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}'
} > "$TRANSCRIPT"

# Every project a review ran for, so the end of the file can look for their files. A FILE, because
# run_review is called inside $(...), and a subshell's additions to an array never reach this one.
REVIEWED="$WORK/reviewed-projects.list"; : > "$REVIEWED"
run_review() { # run_review <project dir>
  printf '%s\n' "$1" >> "$REVIEWED"
  printf '{"transcript_path":"%s","stop_hook_active":false}' "$TRANSCRIPT" | \
    CLAUDE_PROJECT_DIR="$1" bash "$HOOK"
}
# The findings file a review's reason points at.
named_in() {
  printf '%s' "$1" | python3 -c '
import re, sys
m = re.search(r"waiting in (\S+?)\. They", sys.stdin.read())
print(m.group(1) if m else "")
'
}
# The command on the line after TO FILE THESE in a findings file, exactly as written, or nothing when
# there is no such file. Checked first, because awk handed an empty name reads stdin (claude-config#1121).
clear_line_of() {
  [ -n "$1" ] && [ -f "$1" ] || return 1
  awk 'f { sub(/^  /, ""); print; exit } /^TO FILE THESE/ { f = 1 }' "$1" 2>/dev/null
}
# The first <n> lines of a file, for a failure message, or a sentence saying there is no such file.
first_lines() { # first_lines <n> <file>
  if [ -n "$2" ] && [ -f "$2" ]; then awk -v n="$1" 'NR <= n' "$2" 2>/dev/null; else printf 'no file at [%s]' "$2"; fi
}
# Whether a review named a findings file that exists, failing the named case when it did not, so a
# review that printed nothing reads as that case failing rather than as an empty answer to the next
# question (claude-config#1121).
named_file_ok() { # named_file_ok <case> <path>
  [ -n "$2" ] && [ -f "$2" ] && return 0
  check "$1" "the review named no findings file it wrote (named [$2]), so there was nothing to read"
  return 1
}
# Whether <text> holds <needle>, and whether it holds <line> as a whole line. Matched in the shell
# rather than through `producer | grep -q`, which leaves on its first match and kills the producer, so
# under pipefail a match can report as a failure (test-pipefail-shortcircuit.sh).
holds() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
has_line() { case "
$1
" in *"
$2
"*) return 0 ;; esac; return 1; }
# Handed no file, a reader must read nothing (claude-config#1121). awk takes an empty name as no
# name at all and reads stdin instead, so when a review printed nothing and named no findings file,
# this suite run alone from a terminal sat waiting on the keyboard. Fed text on stdin here, so a
# reader that falls back to stdin is caught by what it prints rather than by a hang.
_stdin_read="$(printf 'TO FILE THESE\n  read from stdin\n' | clear_line_of "")"
[ -z "$_stdin_read" ] \
  && check "#1121 the clear line reader handed no file reads nothing" ok \
  || check "#1121 the clear line reader handed no file reads nothing" "it read [$_stdin_read] from stdin"
_stdin_read="$(printf 'read from stdin\n' | first_lines 2 "")"
case "$_stdin_read" in
  *"read from stdin"*) check "#1121 the first lines reader handed no file reads nothing, and says so" "it read [$_stdin_read] from stdin" ;;
  *"no file at []"*) check "#1121 the first lines reader handed no file reads nothing, and says so" ok ;;
  *) check "#1121 the first lines reader handed no file reads nothing, and says so" "it printed [$_stdin_read]" ;;
esac
reason_of() {
  printf '%s' "$1" | python3 -c '
import json, sys
raw = sys.stdin.read()
if not raw.strip():
    print("NO PAYLOAD AT ALL")
    sys.exit(0)
try:
    print(json.loads(raw).get("reason") or "")
except Exception as exc:
    print("PAYLOAD DOES NOT PARSE: %s" % exc)
'
}

# An EMPTY spool must not produce a findings pointer. A reason that always names a
# file leaves Claude opening a stale one, and a stale findings file reads exactly
# like findings that are still waiting.
EMPTY_PROJ="$(mktemp -d "$WORK/empty.XXXXXX")"
reason="$(reason_of "$(run_review "$EMPTY_PROJ")")"
[[ "$reason" != *"SUBAGENT FINDINGS"* ]] \
  && check "an empty spool produces no findings pointer" ok \
  || check "an empty spool produces no findings pointer" "[$reason]"

# A spool holding a finding must produce a pointer at a file that HOLDS that
# finding. Checked by reading the file the reason names, not by trusting that one
# was written: a pointer at an empty or missing file is the failure worth catching.
FIND_PROJ="$(mktemp -d "$WORK/withfindings.XXXXXX")"
MARKER="the widget cache is never invalidated on rename"
bash "$DIR/lib/issue-spool.sh" note "$FIND_PROJ" "$MARKER" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
reason="$(reason_of "$(run_review "$FIND_PROJ")")"

[[ "$reason" == *"SUBAGENT FINDINGS"* ]] \
  && check "a pending finding produces a findings pointer" ok \
  || check "a pending finding produces a findings pointer" "[$reason]"

[[ "$reason" == *"1 finding"* ]] \
  && check "the pointer counts the one pending finding" ok \
  || check "the pointer counts the one pending finding" "[$reason]"

named="$(printf '%s' "$reason" | python3 -c '
import re, sys
m = re.search(r"waiting in (\S+?)\. They", sys.stdin.read())
print(m.group(1) if m else "")
')"
[ -s "$named" ] \
  && check "the findings file the pointer names exists and is not empty" ok \
  || check "the findings file the pointer names exists and is not empty" "nothing at [$named]"

grep -qF "$MARKER" "$named" 2>/dev/null \
  && check "the findings file holds the finding that was spooled" ok \
  || check "the findings file holds the finding that was spooled" "[$named] does not contain it"

bash "$DIR/lib/issue-spool.sh" has-findings "$FIND_PROJ" "$TRANSCRIPT" >/dev/null 2>&1 \
  && check "the finding is still pending after the review carried it" ok \
  || check "the finding is still pending after the review carried it" "the spool no longer holds it"

# ---------------------------------------------------------------------------
# Two sessions in one project each get a findings file of their own (claude-config#4690).
# ---------------------------------------------------------------------------
# Both transcripts sit in one folder, as two sessions of one project do, so both reviews read one
# spool key. The two reviews run at the same time.
TS_PROJ="$(mktemp -d "$WORK/twosessions.XXXXXX")"
TS_DIR="$WORK/twosessions-transcripts"; mkdir -p "$TS_DIR"
TS_A="$TS_DIR/session-aaaa.jsonl"; TS_B="$TS_DIR/session-bbbb.jsonl"
cp "$TRANSCRIPT" "$TS_A"; cp "$TRANSCRIPT" "$TS_B"
bash "$DIR/lib/issue-spool.sh" note "$TS_PROJ" "session a saw the retry loop never backs off" "test-suite" "$TS_A" >/dev/null 2>&1
bash "$DIR/lib/issue-spool.sh" note "$TS_PROJ" "session b saw the export drops its last row" "test-suite" "$TS_B" >/dev/null 2>&1
run_review_as() { # run_review_as <project dir> <transcript>
  printf '%s\n' "$1" >> "$REVIEWED"
  printf '{"transcript_path":"%s","stop_hook_active":false}' "$2" | CLAUDE_PROJECT_DIR="$1" bash "$HOOK"
}
run_review_as "$TS_PROJ" "$TS_A" > "$WORK/ts-a.out" 2>/dev/null &
ts_pid_a=$!
run_review_as "$TS_PROJ" "$TS_B" > "$WORK/ts-b.out" 2>/dev/null &
ts_pid_b=$!
wait "$ts_pid_a" "$ts_pid_b"
ts_file_a="$(named_in "$(reason_of "$(cat "$WORK/ts-a.out")")")"
ts_file_b="$(named_in "$(reason_of "$(cat "$WORK/ts-b.out")")")"
if named_file_ok "#4690 two sessions rendering at once in one project are each named a findings file" "$ts_file_a" \
  && named_file_ok "#4690 two sessions rendering at once in one project are each named a findings file" "$ts_file_b"; then
  [ "$ts_file_a" != "$ts_file_b" ] \
    && check "#4690 two sessions rendering at once in one project are named different findings files" ok \
    || check "#4690 two sessions rendering at once in one project are named different findings files" "both were named [$ts_file_a]"
  ts_clear_a="$(clear_line_of "$ts_file_a")"; ts_clear_b="$(clear_line_of "$ts_file_b")"
  { holds "$ts_clear_a" "$TS_A" && ! holds "$ts_clear_a" "$TS_B"; } \
    && check "#4690 the first session's findings file ends with a clear line for its own transcript only" ok \
    || check "#4690 the first session's findings file ends with a clear line for its own transcript only" "line=[$ts_clear_a]"
  { holds "$ts_clear_b" "$TS_B" && ! holds "$ts_clear_b" "$TS_A"; } \
    && check "#4690 the second session's findings file ends with a clear line for its own transcript only" ok \
    || check "#4690 the second session's findings file ends with a clear line for its own transcript only" "line=[$ts_clear_b]"
  case "$ts_file_a" in
    *".session-aaaa.txt") check "#4690 a findings file is named for its session" ok ;;
    *) check "#4690 a findings file is named for its session" "named [$ts_file_a]" ;;
  esac
fi

# The review's cooldown belongs to the session it interrupts: another session's review in
# the same project must not use it up. Its own transcript folder, so no finding is pending to make a
# review speak through the cooldown.
CD_PROJ="$(mktemp -d "$WORK/twocooldowns.XXXXXX")"
CD_DIR="$WORK/twocooldowns-transcripts"; mkdir -p "$CD_DIR"
CD_A="$CD_DIR/session-cccc.jsonl"; CD_B="$CD_DIR/session-dddd.jsonl"
cp "$TRANSCRIPT" "$CD_A"; cp "$TRANSCRIPT" "$CD_B"
cd_reason_a1="$(reason_of "$(run_review_as "$CD_PROJ" "$CD_A")")"
cd_reason_b="$(reason_of "$(run_review_as "$CD_PROJ" "$CD_B")")"
cd_reason_a2="$(reason_of "$(run_review_as "$CD_PROJ" "$CD_A")")"
holds "$cd_reason_a1" "END OF TURN ISSUE REVIEW" \
  && check "#4690 a session's first review in a project speaks" ok \
  || check "#4690 a session's first review in a project speaks" "[$cd_reason_a1]"
holds "$cd_reason_b" "END OF TURN ISSUE REVIEW" \
  && check "#4690 a second session's review is not silenced by the first session's cooldown" ok \
  || check "#4690 a second session's review is not silenced by the first session's cooldown" "[$cd_reason_b]"
[ "$cd_reason_a2" = "NO PAYLOAD AT ALL" ] \
  && check "#4690 a session's own cooldown still holds its next review back" ok \
  || check "#4690 a session's own cooldown still holds its next review back" "[$cd_reason_a2]"

# ---------------------------------------------------------------------------
# A finding an open issue already covers arrives WITH the issue number (claude-config#256).
# ---------------------------------------------------------------------------
# On 2026-09-01 eight read only agents audited every open issue in one repo. The harvest spooled
# their observations, another session's review offered them as fresh findings, and four were filed:
# each a twin of the issue the agent had been READING, closed as a duplicate within the hour. The
# harvest cannot know a problem is already tracked; the review can look.
MATCH_PROJ="$(mktemp -d "$WORK/matching.XXXXXX")"
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Answers the one question the matcher asks, and records that it was asked.
printf '%s\n' "$*" >> "$GH_CALLS"
cat "$GH_ISSUES"
STUB
chmod +x "$WORK/bin/gh"
export GH_CALLS="$WORK/gh-calls.log"; : > "$GH_CALLS"
export GH_ISSUES="$WORK/issues.json"
cat > "$GH_ISSUES" <<'JSON'
[{"number": 412, "title": "The widget cache is never invalidated in widget/cache.py",
  "body": "widget/cache.py keeps a stale entry after a rename."},
 {"number": 998, "title": "Something else entirely",
  "body": "About other/thing.py and nothing to do with the above."}]
JSON
bash "$DIR/lib/issue-spool.sh" note "$MATCH_PROJ" \
  "widget/cache.py keeps a stale cache entry when a widget is renamed" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
reason="$(PATH="$WORK/bin:$PATH" reason_of "$(PATH="$WORK/bin:$PATH" run_review "$MATCH_PROJ")")"
named="$(printf '%s' "$reason" | python3 -c '
import re, sys
m = re.search(r"waiting in (\S+?)\. They", sys.stdin.read())
print(m.group(1) if m else "")
')"
# The stub really was asked, or everything below is satisfied by a matcher that never ran (L100).
grep -q "issue list" "$GH_CALLS" 2>/dev/null \
  && check "#256 the review asks for the open issues" ok \
  || check "#256 the review asks for the open issues" "gh was never called: $(cat "$GH_CALLS" 2>/dev/null)"
grep -q "already #412" "$named" 2>/dev/null \
  && check "#256 a finding an open issue already covers carries that issue's number" ok \
  || check "#256 a finding an open issue already covers carries that issue's number" "file=$(first_lines 3 "$named")"
grep -q "already #998" "$named" 2>/dev/null \
  && check "#256 and an unrelated open issue is not attached to it" "it named #998 as well" \
  || check "#256 and an unrelated open issue is not attached to it" ok

# A finding naming a file NO open issue mentions gets nothing, or the annotation says nothing and
# would talk somebody out of filing a real finding (L159).
NOMATCH_PROJ="$(mktemp -d "$WORK/nomatch.XXXXXX")"
bash "$DIR/lib/issue-spool.sh" note "$NOMATCH_PROJ" \
  "unrelated/module.py drops its error on the floor" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
reason_nm="$(PATH="$WORK/bin:$PATH" reason_of "$(PATH="$WORK/bin:$PATH" run_review "$NOMATCH_PROJ")")"
named_nm="$(printf '%s' "$reason_nm" | python3 -c '
import re, sys
m = re.search(r"waiting in (\S+?)\. They", sys.stdin.read())
print(m.group(1) if m else "")
')"
# Asked of the LINE, not of the file. Every note here shares one transcript, so they share one
# spool key and one pending list: a file-wide grep is answered by the annotated finding above and
# says nothing about this one (L135, and it did exactly that).
_nm_line="$(grep 'unrelated/module.py' "$named_nm" 2>/dev/null || true)"
case "$_nm_line" in
  "") check "#256 a finding no open issue covers is left alone" "the finding is not in the file at all" ;;
  *"already #"*) check "#256 a finding no open issue covers is left alone" "it was annotated: $_nm_line" ;;
  *) check "#256 a finding no open issue covers is left alone" ok ;;
esac

# And it FAILS OPEN. This is a convenience on a review, and losing it must never cost the review.
FAILOPEN_PROJ="$(mktemp -d "$WORK/failopen.XXXXXX")"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh: not logged in" >&2
exit 1
STUB
chmod +x "$WORK/bin/gh"
FAILMARK="widget/cache.py still drops the rename"
bash "$DIR/lib/issue-spool.sh" note "$FAILOPEN_PROJ" "$FAILMARK" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
reason_fo="$(PATH="$WORK/bin:$PATH" reason_of "$(PATH="$WORK/bin:$PATH" run_review "$FAILOPEN_PROJ")")"
named_fo="$(printf '%s' "$reason_fo" | python3 -c '
import re, sys
m = re.search(r"waiting in (\S+?)\. They", sys.stdin.read())
print(m.group(1) if m else "")
')"
grep -qF "$FAILMARK" "$named_fo" 2>/dev/null \
  && check "#256 a gh that refuses leaves the findings going out unannotated" ok \
  || check "#256 a gh that refuses leaves the findings going out unannotated" "file=[$named_fo] $(first_lines 2 "$named_fo")"
# And SAYS it could not look. Failing open is right; failing open in silence makes an unannotated
# list indistinguishable from a list with no duplicates in it (L10, L11).
grep -q "OPEN ISSUES NOT READ" "$named_fo" 2>/dev/null \
  && check "#256 and says the open issues could not be read" ok \
  || check "#256 and says the open issues could not be read" "file=[$named_fo]"
# The control: a run that COULD read them says nothing of the kind.
grep -q "OPEN ISSUES NOT READ" "$named" 2>/dev/null \
  && check "#256 and a run that read them says nothing about it" "it claimed it could not read them" \
  || check "#256 and a run that read them says nothing about it" ok

# The matcher on its own, by name. Driving it only through the review would leave its own refusals
# untested, and the coverage ratchet is right that a file no suite names is a file nobody checks.
MATCHER="$DIR/lib/match-open-issues.py"
matcher_out() { # matcher_out <findings text>   -> the annotated text
  printf '%s\n' "$1" | PATH="$WORK/bin:$PATH" python3 "$MATCHER" "$WORK" 2>/dev/null
}
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
cat "$GH_ISSUES"
STUB
chmod +x "$WORK/bin/gh"
mo="$(matcher_out 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename')"
case "$mo" in
  *"already #412"*) check "#256 the matcher on its own attaches the issue that names the same file" ok ;;
  *) check "#256 the matcher on its own attaches the issue that names the same file" "out=$mo" ;;
esac
# The WHOLE annotated line, byte for byte. Orchestrate's intake reads open pull requests through the
# same matcher (claude-config#3555); this review must go on getting exactly the line it always got,
# issues only, never a pull request and never the intake's wording.
[ "$mo" = 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename  [already #412: The widget cache is never invalidated in widget/cache.py]' ] \
  && check "#3555 the review's annotated line keeps its exact shape" ok \
  || check "#3555 the review's annotated line keeps its exact shape" "out=$mo"
# And the review asks gh for issues only: a stand in that fails every pull request read leaves it
# unchanged, which a review that had started reading pull requests could not survive.
mkdir -p "$WORK/bin-nopr"
cat > "$WORK/bin-nopr/gh" <<'STUB'
#!/usr/bin/env bash
[ "$1" = pr ] && { echo "pull requests must not be read here" >&2; exit 1; }
cat "$GH_ISSUES"
STUB
chmod +x "$WORK/bin-nopr/gh"
mo_nopr="$(printf '%s\n' 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename' \
  | PATH="$WORK/bin-nopr:$PATH" python3 "$MATCHER" "$WORK" 2>/dev/null)"
[ "$mo_nopr" = "$mo" ] \
  && check "#3555 the review reads issues only, never pull requests" ok \
  || check "#3555 the review reads issues only, never pull requests" "out=$mo_nopr"
# A finding naming NO file is left alone whatever words it shares. Title words alone produced false
# siblings twice in the milestone helper, always claiming a cluster that was not there (#265).
mo_nofile="$(matcher_out 'FINDING (a, b): the widget cache is never invalidated on rename')"
case "$mo_nofile" in
  *"already #"*) check "#256 a finding naming no file is never matched on words alone" "out=$mo_nofile" ;;
  *) check "#256 a finding naming no file is never matched on words alone" ok ;;
esac
# A shared file and no shared word is two findings that mention one file, not one subject.
mo_pathonly="$(matcher_out 'FINDING (a, b): widget/cache.py should log its eviction reason')"
case "$mo_pathonly" in
  *"already #412"*) check "#256 a shared path with no shared subject word is not a match" "out=$mo_pathonly" ;;
  *) check "#256 a shared path with no shared subject word is not a match" ok ;;
esac
# The PROJECT DIRECTORY IS NOT ALWAYS THE CHECKOUT (claude-config#344). In PET the workspace root
# is one level above the repo, so `gh issue list` run there refused with "not a git repository" and
# the matcher fell back to its honest OPEN ISSUES NOT READ line. Failing open was right, but the
# effect was that the duplicate check had never once run in that project: every review there judged
# duplicates with no sight of the backlog, which is the condition #265 was written about, and the
# notice reads as a footnote rather than as "this whole review was blind".
#
# This gh REFUSES outside a checkout, the way the real one does, so a matcher that did not resolve
# the repo cannot pass. It gets its own bin directory rather than overwriting the stub above, which
# the cases before this one still depend on.
mkdir -p "$WORK/bin-pet"
cat > "$WORK/bin-pet/gh" <<'STUB'
#!/usr/bin/env bash
if [ ! -e .git ]; then
  echo "fatal: not a git repository (or any of the parent directories): .git" >&2
  exit 1
fi
cat "$GH_ISSUES"
STUB
chmod +x "$WORK/bin-pet/gh"
PET_ROOT="$(mktemp -d "$WORK/pet.XXXXXX")"
mkdir -p "$PET_ROOT/pet/.git"
mo_pet="$(printf '%s\n' 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename' \
  | PATH="$WORK/bin-pet:$PATH" python3 "$MATCHER" "$PET_ROOT" 2>/dev/null)"
case "$mo_pet" in
  *"already #412"*) check "#344 a project whose checkout is one level down is still matched" ok ;;
  *) check "#344 a project whose checkout is one level down is still matched" "out=$mo_pet" ;;
esac
case "$mo_pet" in
  *"OPEN ISSUES NOT READ"*) check "#344 and it does not report itself blind" "out=$mo_pet" ;;
  *) check "#344 and it does not report itself blind" ok ;;
esac
# TWO checkouts under one project directory: it must not pick one (claude-config#346). Reading
# another repository's open issues would put THAT repository's issue numbers beside these findings,
# and a wrong "already #N" is the one outcome this whole matcher is built to avoid, because it
# would talk somebody out of filing a real finding.
AMBIG_ROOT="$(mktemp -d "$WORK/ambig.XXXXXX")"
mkdir -p "$AMBIG_ROOT/alpha/.git" "$AMBIG_ROOT/beta/.git"
mo_ambig="$(printf '%s\n' 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename' \
  | PATH="$WORK/bin-pet:$PATH" python3 "$MATCHER" "$AMBIG_ROOT" 2>/dev/null)"
case "$mo_ambig" in
  *"already #"*) check "#346 a project directory holding two checkouts is never matched" "out=$mo_ambig" ;;
  *) check "#346 a project directory holding two checkouts is never matched" ok ;;
esac
# And it says WHY, naming the ambiguity rather than reporting gh's complaint about a directory
# that is not a repository, which is true and is a different fault with a different remedy (L11).
case "$mo_ambig" in
  *"more than one checkout"*) check "#346 and says which fault stopped it looking" ok ;;
  *) check "#346 and says which fault stopped it looking" "out=$mo_ambig" ;;
esac
# The same two children under a project that IS a checkout, as a git WORKTREE, where `.git` is a
# file (claude-config#402). The helper's rule is that the directory itself wins whatever its children
# look like, and it tests for `.git` with `-e`. The matcher re-checked with a DIRECTORY test, so a
# worktree read as no checkout at all and was refused as ambiguous, the two halves of one rule
# disagreeing about the case agents work in by default (L263).
WTP_ROOT="$(mktemp -d "$WORK/worktree.XXXXXX")"
mkdir -p "$WTP_ROOT/alpha/.git" "$WTP_ROOT/beta/.git"
printf 'gitdir: /somewhere/else/.git/worktrees/x\n' > "$WTP_ROOT/.git"
mo_wtp="$(printf '%s\n' 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename' \
  | PATH="$WORK/bin-pet:$PATH" python3 "$MATCHER" "$WTP_ROOT" 2>/dev/null)"
case "$mo_wtp" in
  *"already #412"*) check "#402 a project that is itself a worktree is matched, not refused as ambiguous" ok ;;
  *) check "#402 a project that is itself a worktree is matched, not refused as ambiguous" "out=$mo_wtp" ;;
esac

# The control. Resolving must find a checkout, never invent one: a directory with no repo anywhere
# still fails open and still SAYS so, or the case above would be satisfied by a matcher that had
# simply stopped reporting when it could not look (L11, L159).
BARE_ROOT="$(mktemp -d "$WORK/bare.XXXXXX")"
mo_bare="$(printf '%s\n' 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename' \
  | PATH="$WORK/bin-pet:$PATH" python3 "$MATCHER" "$BARE_ROOT" 2>/dev/null)"
case "$mo_bare" in
  *"OPEN ISSUES NOT READ"*) check "#344 a directory with no checkout anywhere still says it could not look" ok ;;
  *) check "#344 a directory with no checkout anywhere still says it could not look" "out=$mo_bare" ;;
esac

# Text with no findings in it comes back untouched, so the matcher can never eat a report.
mo_plain="$(matcher_out 'HARVEST FAILED: one agent could not be read')"
case "$mo_plain" in
  *"HARVEST FAILED: one agent could not be read"*) check "#256 text holding no finding is passed through" ok ;;
  *) check "#256 text holding no finding is passed through" "out=$mo_plain" ;;
esac

# ---------------------------------------------------------------------------
# A project folder with a curly apostrophe in its name (claude-config#1020).
# ---------------------------------------------------------------------------
# The work MacBook keeps its projects under `Documents - Dan<U+2019>s MacBook Pro`. The clear line was
# written with printf %q, which under the bash macOS ships (3.2) renders that apostrophe as one raw
# byte followed by octal escapes: a reader sees a replacement character, and a line retyped from
# what was shown names a different directory and so reads different keys. The character is BUILT,
# so this file holds no byte a reader could mistake for a plain apostrophe.
CURLY="$(printf '\xe2\x80\x99')"
APOS_PROJ="$WORK/Documents - Dan${CURLY}s MacBook Pro/proj"
mkdir -p "$APOS_PROJ"
APOS_MARK="r1020 a finding from the folder with a curly apostrophe"
bash "$DIR/lib/issue-spool.sh" note "$APOS_PROJ" "$APOS_MARK" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
apos_file="$(named_in "$(reason_of "$(run_review "$APOS_PROJ")")")"
named_file_ok "#1020 the review for a project under a curly apostrophe writes a findings file" "$apos_file"
apos_line="$(clear_line_of "$apos_file")"
[ -n "$apos_line" ] \
  && check "#1020 the review writes a clear line for a project under a curly apostrophe" ok \
  || check "#1020 the review writes a clear line for a project under a curly apostrophe" "file=[$apos_file]"
case "$apos_line" in
  *"$APOS_PROJ"*) check "#1020 the line carries the project path exactly as it is spelled" ok ;;
  *) check "#1020 the line carries the project path exactly as it is spelled" "line=$apos_line" ;;
esac
case "$apos_line" in
  *"\$'"*|*\\[0-7][0-7][0-7]*) check "#1020 and holds no octal escapes" "line=$apos_line" ;;
  *) check "#1020 and holds no octal escapes" ok ;;
esac
printf '%s' "$apos_line" | python3 -c 'import sys; sys.stdin.buffer.read().decode("utf-8")' 2>/dev/null \
  && check "#1020 and is valid UTF-8, so nobody is shown a replacement character" ok \
  || check "#1020 and is valid UTF-8, so nobody is shown a replacement character" "line=$apos_line"
# And it still WORKS when run as it stands, which is the one use the line has.
apos_said="$(eval "$apos_line" 2>&1)"
holds "$(bash "$DIR/lib/issue-spool.sh" archive "$APOS_PROJ" "$TRANSCRIPT" 2>/dev/null)" "$APOS_MARK" \
  && check "#1020 and run verbatim it files the finding" ok \
  || check "#1020 and run verbatim it files the finding" "said=${apos_said:0:400}"

# A plain ASCII apostrophe is the one character single quoting has to escape.
SQ_PROJ="$WORK/Dan's proj"
mkdir -p "$SQ_PROJ"
SQ_MARK="r1020 a finding from a folder with a plain apostrophe"
bash "$DIR/lib/issue-spool.sh" note "$SQ_PROJ" "$SQ_MARK" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
sq_file="$(named_in "$(reason_of "$(run_review "$SQ_PROJ")")")"
named_file_ok "#1020 the review for a folder with a plain apostrophe writes a findings file" "$sq_file"
sq_line="$(clear_line_of "$sq_file")"
sq_said="$(eval "$sq_line" 2>&1)"
holds "$(bash "$DIR/lib/issue-spool.sh" archive "$SQ_PROJ" "$TRANSCRIPT" 2>/dev/null)" "$SQ_MARK" \
  && check "#1020 a folder with a plain apostrophe still gets a line that runs" ok \
  || check "#1020 a folder with a plain apostrophe still gets a line that runs" "line=$sq_line said=${sq_said:0:300}"

# ---------------------------------------------------------------------------
# The clear line files only the findings the review showed (#4323).
# ---------------------------------------------------------------------------
# A review that can carry only part of the spool used to hand the reader a clear line that filed the
# rest too, unread. Driven through the hook and its own line, run as it stands, with 150 findings and
# a budget that shows some of them; one more arrives between the review and the clear.
CAP_PROJ="$(mktemp -d "$WORK/capped.XXXXXX")"
CAP_PAD="$(printf 'q%.0s' $(seq 1 120))"
bash "$DIR/lib/issue-spool.sh" note "$CAP_PROJ" "r4323 capped finding 0, $CAP_PAD" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
python3 - "$(bash "$DIR/lib/issue-spool.sh" path "$CAP_PROJ" "$TRANSCRIPT" 2>/dev/null)" "r4323 capped finding %d, $CAP_PAD" <<'PY_CAP'
import json, sys
path, tmpl = sys.argv[1], sys.argv[2]
lines = [ln for ln in open(path) if ln.strip()]
template = json.loads(lines[-1])
with open(path, "a") as fh:
    for i in range(1, 150):
        rec = dict(template)
        rec["findings"] = [tmpl % i]
        fh.write(json.dumps(rec) + "\n")
PY_CAP
cap_file="$(named_in "$(reason_of "$(CLAUDE_ISSUE_SPOOL_FINDING_BUDGET=20000 run_review "$CAP_PROJ")")")"
if named_file_ok "#4323 a capped review writes a findings file" "$cap_file"; then
  cap_shown="$(grep -c '^FINDING' "$cap_file" || true)"
  [ "$cap_shown" -gt 0 ] && [ "$cap_shown" -lt 150 ] \
    && check "#4323 the capped review shows some of the 150 and not all" ok \
    || check "#4323 the capped review shows some of the 150 and not all" "shown=$cap_shown"
  bash "$DIR/lib/issue-spool.sh" note "$CAP_PROJ" "r4323 arrived while the review was filing" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
  cap_line="$(clear_line_of "$cap_file")"
  cap_said="$(eval "$cap_line" 2>&1)"
  cap_raw="$(bash "$DIR/lib/issue-spool.sh" raw "$CAP_PROJ" "$TRANSCRIPT" 2>/dev/null)"
  cap_left="$(grep -c 'r4323 capped finding' <<< "$cap_raw" || true)"
  [ "$cap_left" = "$(( 150 - cap_shown ))" ] \
    && check "#4323 the review's clear line leaves pending the $(( 150 - cap_shown )) it did not show" ok \
    || check "#4323 the review's clear line leaves pending the $(( 150 - cap_shown )) it did not show" "pending=$cap_left said=${cap_said:0:500}"
  holds "$cap_raw" "arrived while the review was filing" \
    && check "#4323 and a finding that arrived while the review was filing survives it" ok \
    || check "#4323 and a finding that arrived while the review was filing survives it" "said=${cap_said:0:400}"
fi

# A record written before records carried their project key is attributed by its `cwd`, which the
# writer stores as JSON, so the curly apostrophe is on disk as a six character JSON escape (backslash,
# u, then its code point in hex), never as the character itself. Pulled out
# with sed, that escape was never decoded, the path hashed as written, and the file belonged to no
# project. The fixture is written by the same json.dumps the writers use, with no project key, and
# under a key the project's own directory does not produce, which is the shape such a record has.
KW_DIR="$WORK/Documents - Dan${CURLY}s MacBook Pro/keyed"
mkdir -p "$KW_DIR"
KW_KEY="0123456789ab"
python3 -c '
import json, sys
print(json.dumps({"ts": "2026-10-09T00:00:00Z", "status": "found", "agent": "tester",
                  "cwd": sys.argv[1], "findings": ["r1020 a record keyed only by its cwd"]}))
' "$KW_DIR" > "$CLAUDE_ISSUE_SPOOL_DIR/$KW_KEY.jsonl"
# Escaped, not raw: the character is absent from the bytes and the record still decodes to the path.
kw_raw="$(cat "$CLAUDE_ISSUE_SPOOL_DIR/$KW_KEY.jsonl")"
case "$kw_raw" in *"$CURLY"*) false ;; *) true ;; esac \
  && python3 -c 'import json, sys; sys.exit(json.loads(sys.argv[1])["cwd"] != sys.argv[2])' "$kw_raw" "$KW_DIR" \
  && check "#1020 the fixture holds the apostrophe as a JSON escape, as the writers store it" ok \
  || check "#1020 the fixture holds the apostrophe as a JSON escape, as the writers store it" "$(cat "$CLAUDE_ISSUE_SPOOL_DIR/$KW_KEY.jsonl")"
has_line "$(bash "$DIR/lib/issue-spool.sh" read-keys "$KW_DIR" 2>/dev/null)" "$KW_KEY" \
  && check "#1020 a record's escaped cwd is decoded, so the project reads that record's key" ok \
  || check "#1020 a record's escaped cwd is decoded, so the project reads that record's key" "keys=$(bash "$DIR/lib/issue-spool.sh" read-keys "$KW_DIR" 2>&1 | tr '\n' ' ')"
# A line cut off part way (a crash mid write) does not parse, and still names the directory it came
# from: its cwd is read by pattern and decoded the same way.
KW_CUT="0123456789ac"
python3 -c '
import sys
line = open(sys.argv[1]).read()
sys.stdout.write(line[: line.index(", \"findings\"")] + ", \"findi")
' "$CLAUDE_ISSUE_SPOOL_DIR/$KW_KEY.jsonl" > "$CLAUDE_ISSUE_SPOOL_DIR/$KW_CUT.jsonl"
python3 -c 'import json, sys; json.loads(open(sys.argv[1]).read())' "$CLAUDE_ISSUE_SPOOL_DIR/$KW_CUT.jsonl" 2>/dev/null \
  && check "#1020 the cut off fixture really does not parse" "it parsed" \
  || check "#1020 the cut off fixture really does not parse" ok
has_line "$(bash "$DIR/lib/issue-spool.sh" read-keys "$KW_DIR" 2>/dev/null)" "$KW_CUT" \
  && check "#1020 a damaged line's escaped cwd is decoded too" ok \
  || check "#1020 a damaged line's escaped cwd is decoded too" "keys=$(bash "$DIR/lib/issue-spool.sh" read-keys "$KW_DIR" 2>&1 | tr '\n' ' ') line=$(cat "$CLAUDE_ISSUE_SPOOL_DIR/$KW_CUT.jsonl")"
rm -f "$CLAUDE_ISSUE_SPOOL_DIR/$KW_CUT.jsonl"
# The control: a different folder beside it does not claim that key (L159).
mkdir -p "$WORK/Documents - Dan${CURLY}s MacBook Pro/other"
has_line "$(bash "$DIR/lib/issue-spool.sh" read-keys "$WORK/Documents - Dan${CURLY}s MacBook Pro/other" 2>/dev/null)" "$KW_KEY" \
  && check "#1020 and another folder does not read it" "it claimed $KW_KEY" \
  || check "#1020 and another folder does not read it" ok
rm -f "$CLAUDE_ISSUE_SPOOL_DIR/$KW_KEY.jsonl"

# ---------------------------------------------------------------------------
# A record already stamped with a project costs no folder lookup (claude-config#4357).
# ---------------------------------------------------------------------------
# Working out which spool files a project reads resolved the folder of every record in every file
# not stamped with this project, through git and shasum, records stamped with ANOTHER project
# included, and on a large spool that alone ran the review past its time limit. The stamp is made
# from the same folder by the same key function when the
# record is written, so it already answers the question. A stand-in for git on PATH counts the
# lookups; it calls no git and ends by itself.
SK="$WORK/sk4357"
SK_PROJ="$SK/project"
SK_BIN="$SK/bin"
SK_LOG="$SK/git-calls.log"
SK_SPOOL="$SK/spool"
mkdir -p "$SK_PROJ" "$SK_BIN" "$SK/other"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexit 128\n' "$SK_LOG" > "$SK_BIN/git"
chmod +x "$SK_BIN/git"
sk_reset() { rm -rf "$SK_SPOOL" "$SK_LOG"; mkdir -p "$SK_SPOOL"; : > "$SK_LOG"; }
sk_keys() { PATH="$SK_BIN:$PATH" CLAUDE_ISSUE_SPOOL_DIR="$SK_SPOOL" bash "$DIR/lib/issue-spool.sh" read-keys "$SK_PROJ" 2>/dev/null; }
# sk_record <spool key> <cwd> <project stamp or - for none>: one record appended, as the writers dump it.
sk_record() {
  python3 -c '
import json, sys
rec = {"ts": "2026-12-05T00:00:00Z", "status": "found", "agent": "tester", "cwd": sys.argv[2],
       "findings": ["r4357 a finding"], "session": "s4357"}
if sys.argv[3] != "-":
    rec["project"] = sys.argv[3]
print(json.dumps(rec))
' "$1" "$2" "$3" >> "$SK_SPOOL/$1.jsonl"
}
SK_MINE="$(PATH="$SK_BIN:$PATH" bash "$DIR/lib/issue-spool.sh" key "$SK_PROJ" 2>/dev/null)"

sk_reset
for sk_i in $(seq 1 50); do
  mkdir -p "$SK/stamped/d$sk_i"
  sk_record "$(printf '5c%010x' "$sk_i")" "$SK/stamped/d$sk_i" "$(printf '0be%09x' "$sk_i")"
done
sk_found="$(sk_keys)"
sk_lookups="$(grep -c "$SK/stamped/" "$SK_LOG" 2>/dev/null)"
[ "${sk_lookups:-x}" = 0 ] \
  && check "read-keys resolves no folder for records stamped with another project" ok \
  || check "read-keys resolves no folder for records stamped with another project" "expected 0 git lookups of the 50 stamped records' folders, got ${sk_lookups:-none}"
[ "$(printf '%s\n' "$sk_found" | grep -c '^5c00000000')" != 0 ] \
  && check "#4357 and offers none of another project's stamped files" "keys=$(printf '%s' "$sk_found" | tr '\n' ' ')" \
  || check "#4357 and offers none of another project's stamped files" ok

# A record with no stamp (written before #294) is resolved and offered exactly as before.
sk_reset
sk_record 5d0000000001 "$SK_PROJ" -
has_line "$(sk_keys)" 5d0000000001 \
  && check "#4357 an unstamped record from this project is still offered" ok \
  || check "#4357 an unstamped record from this project is still offered" "keys=$(sk_keys | tr '\n' ' ')"
# The control: an unstamped record from another folder is resolved and not offered.
sk_reset
sk_record 5d0000000002 "$SK/other" -
sk_found="$(sk_keys)"
has_line "$sk_found" 5d0000000002 \
  && check "#4357 an unstamped record from another folder is not offered" "keys=$(printf '%s' "$sk_found" | tr '\n' ' ')" \
  || check "#4357 an unstamped record from another folder is not offered" ok
holds "$(cat "$SK_LOG")" "$SK/other" \
  && check "#4357 an unstamped record's folder is still looked up" ok \
  || check "#4357 an unstamped record's folder is still looked up" "git calls: $(tr '\n' ' ' < "$SK_LOG")"

# A record stamped with THIS project is offered, even once the folder it names has gone.
sk_reset
sk_record 5d0000000003 "$SK/gone-worktree" "$SK_MINE"
[ ${#SK_MINE} -eq 12 ] && has_line "$(sk_keys)" 5d0000000003 \
  && check "#4357 a record stamped with this project is still offered" ok \
  || check "#4357 a record stamped with this project is still offered" "mine=$SK_MINE keys=$(sk_keys | tr '\n' ' ')"

# A stamp that is not a key never hides a record: it is judged as unstamped.
sk_reset
sk_record 5d0000000004 "$SK_PROJ" "not-a-key"
sk_record 5d0000000005 "$SK_PROJ" ""
sk_found="$(sk_keys)"
has_line "$sk_found" 5d0000000004 && has_line "$sk_found" 5d0000000005 \
  && check "#4357 a record whose stamp is not a key is judged as unstamped" ok \
  || check "#4357 a record whose stamp is not a key is judged as unstamped" "keys=$(printf '%s' "$sk_found" | tr '\n' ' ')"

# A file mixing another project's stamped record with an unstamped one from here is still offered.
sk_reset
sk_record 5d0000000006 "$SK/stamped/d1" 0be000000001
sk_record 5d0000000006 "$SK_PROJ" -
has_line "$(sk_keys)" 5d0000000006 \
  && check "#4357 an unstamped record from here behind a stamped one is still offered" ok \
  || check "#4357 an unstamped record from here behind a stamped one is still offered" "keys=$(sk_keys | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# The review's per session bookkeeping is removed once it is spent (claude-config#1019).
# ---------------------------------------------------------------------------
# Every render that shows findings writes a stamp named per SESSION, and a clear that cannot rewrite
# the spool writes a seen ledger beside it. Nothing removed either, so one Slate project held 26
# stamps on 2026-10-09. Both are spent once the ownership window has passed: a mark in a ledger stops
# counting the moment its record is old enough for anybody to claim, which is that window, and a
# stamp that old names a render that has been superseded. Ages are SET with touch, never waited for.
SW="${TMPDIR:-/tmp}"; SW="${SW%/}"
sw_old_manifest="$SW/claude-issue-findings-aaaaaaaaaaaa.oldsession.manifest"
sw_old_seen="$SW/claude-issue-findings-aaaaaaaaaaaa.oldsession.seen"
sw_old_txt="$SW/claude-issue-findings-aaaaaaaaaaaa.oldsession.txt"
# The findings file was named per project before #4690, and one left from then is swept the same way.
sw_project_txt="$SW/claude-issue-findings-aaaaaaaaaaaa.txt"
sw_recent_seen="$SW/claude-issue-findings-bbbbbbbbbbbb.recentsession.seen"
sw_unrelated="$SW/claude-unrelated-file.manifest"
sw_dir="$SW/claude-issue-findings-cccccccccccc.adirectory.manifest"
for f in "$sw_old_manifest" "$sw_old_seen" "$sw_old_txt" "$sw_project_txt" "$sw_recent_seen" "$sw_unrelated"; do
  printf 'x\n' > "$f"
done
mkdir -p "$sw_dir"
touch -t 202001010000 "$sw_old_manifest" "$sw_old_seen" "$sw_old_txt" "$sw_project_txt" "$sw_unrelated" "$sw_dir"
# One day old: inside the default seven day window, so it must survive (the window is a window, not
# "anything older than now").
python3 -c 'import os, sys, time; t = time.time() - 86400; os.utime(sys.argv[1], (t, t))' "$sw_recent_seen"
SW_PROJ="$(mktemp -d "$WORK/sweep.XXXXXX")"
bash "$DIR/lib/issue-spool.sh" note "$SW_PROJ" "r1019 a finding whose review sweeps" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
sw_file="$(named_in "$(reason_of "$(run_review "$SW_PROJ")")")"
named_file_ok "#1019 the review that sweeps writes a findings file" "$sw_file"
sw_gone=0
for f in "$sw_old_manifest" "$sw_old_seen" "$sw_old_txt" "$sw_project_txt"; do [ -e "$f" ] || sw_gone=$((sw_gone + 1)); done
[ "$sw_gone" -eq 4 ] \
  && check "#1019 a render removes stamps, ledgers and findings files older than the window" ok \
  || check "#1019 a render removes stamps, ledgers and findings files older than the window" "$sw_gone of 4 removed"
[ -e "$sw_recent_seen" ] \
  && check "#1019 and keeps a ledger still inside the window" ok \
  || check "#1019 and keeps a ledger still inside the window" "it was removed"
[ -e "$sw_unrelated" ] \
  && check "#1019 and leaves a file that is not the review's alone" ok \
  || check "#1019 and leaves a file that is not the review's alone" "it was removed"
[ -d "$sw_dir" ] \
  && check "#1019 and removes nothing that is not a plain file" ok \
  || check "#1019 and removes nothing that is not a plain file" "the directory was removed"
sw_stamp="$(clear_line_of "$sw_file" | awk '{print $NF}')"
[ -n "$sw_stamp" ] && [ -f "$sw_stamp" ] \
  && check "#1019 and keeps the stamp it has just written" ok \
  || check "#1019 and keeps the stamp it has just written" "stamp=[$sw_stamp]"
grep -q "removed 4 " "$sw_file" 2>/dev/null \
  && check "#1019 and says how many it removed" ok \
  || check "#1019 and says how many it removed" "file=$(tail -3 "$sw_file" 2>/dev/null)"
# Said ABOVE the clear line: review/issue-review.md tells the reader the file ends with it.
[ -n "$sw_stamp" ] && [ -f "$sw_file" ] && [ "$(awk 'NF { last = $0 } END { sub(/^  /, "", last); print last }' "$sw_file")" = "$(clear_line_of "$sw_file")" ] \
  && check "#1019 and the findings file still ends with the clear line" ok \
  || check "#1019 and the findings file still ends with the clear line" "file ends: $(tail -2 "$sw_file" 2>/dev/null)"
rm -rf "$sw_recent_seen" "$sw_unrelated" "$sw_dir"

# A file the sweep cannot remove is NAMED, with the reason, and the sweep fails; a sweep that removed
# nothing and said nothing would read exactly like one with nothing to remove (L98, L11).
SWF="$WORK/sweep-fail"; mkdir -p "$SWF"
printf 'x\n' > "$SWF/claude-issue-findings-dddddddddddd.s.manifest"
touch -t 202001010000 "$SWF/claude-issue-findings-dddddddddddd.s.manifest"
chmod a-w "$SWF"
if ( : > "$SWF/.probe" ) 2>/dev/null; then
  rm -f "$SWF/.probe"; chmod u+w "$SWF"
  echo "SUITE-PART-UNMEASURED #1019 a directory the sweep cannot write cannot be made here (chmod does not restrict this user)"
else
  swf_said="$(bash "$DIR/lib/issue-spool.sh" sweep-stamps "$SWF" "claude-issue-findings-" 2>&1)"
  swf_rc=$?
  chmod u+w "$SWF"
  [ "$swf_rc" -ne 0 ] \
    && check "#1019 a sweep that cannot remove a spent file fails" ok \
    || check "#1019 a sweep that cannot remove a spent file fails" "exit 0, said=${swf_said:0:300}"
  case "$swf_said" in
    *"could not remove 1 "*"dddddddddddd.s.manifest"*) check "#1019 and names the file it could not remove" ok ;;
    *) check "#1019 and names the file it could not remove" "said=${swf_said:0:300}" ;;
  esac
  [ -f "$SWF/claude-issue-findings-dddddddddddd.s.manifest" ] \
    && check "#1019 and the file is still there" ok \
    || check "#1019 and the file is still there" "it is gone"
fi

# ---------------------------------------------------------------------------
# Seen ledgers are KEPT beside the spool, past the temp cleaner (#1019 follow-up).
# ---------------------------------------------------------------------------
# keep-ledgers copies, never moves: a clear may be appending to the temp ledger at that moment, and a
# mark it adds afterwards is copied next time, where a move would have lost it.
SPOOL_LIB="$DIR/lib/issue-spool.sh"
KL_TMP="$WORK/keep-tmp"; mkdir -p "$KL_TMP"
kl_stamp="$KL_TMP/claude-issue-findings-eeeeeeeeeeee.sess-k.manifest"
kl_temp="$(bash "$SPOOL_LIB" seen-ledger "$kl_stamp")"
kl_kept="$(bash "$SPOOL_LIB" kept-ledger "$kl_stamp")"
case "$kl_kept" in
  "$CLAUDE_ISSUE_SPOOL_DIR/seen/"*) check "#1019 the kept ledger lives under the spool's own root" ok ;;
  *) check "#1019 the kept ledger lives under the spool's own root" "kept=$kl_kept" ;;
esac
printf 'issue-spool seen v1\nsess-k aaaa1111\nsess-k bbbb2222\n' > "$kl_temp"
kl_said="$(bash "$SPOOL_LIB" keep-ledgers "$KL_TMP" "claude-issue-findings-" 2>&1)"; kl_rc=$?
[ "$kl_rc" -eq 0 ] && [ -z "$kl_said" ] \
  && check "#1019 keeping a ledger succeeds quietly" ok \
  || check "#1019 keeping a ledger succeeds quietly" "exit $kl_rc said=${kl_said:0:300}"
[ "$(grep -c 'sess-k' "$kl_kept" 2>/dev/null)" = 2 ] && [ -f "$kl_temp" ] \
  && check "#1019 the kept copy holds both marks and the temp ledger is left in place" ok \
  || check "#1019 the kept copy holds both marks and the temp ledger is left in place" "kept=$(cat "$kl_kept" 2>/dev/null) temp present=$([ -f "$kl_temp" ] && echo yes || echo no)"
# A mark added later is copied in, and one already held is not copied twice.
printf 'sess-k cccc3333\n' >> "$kl_temp"
bash "$SPOOL_LIB" keep-ledgers "$KL_TMP" "claude-issue-findings-" >/dev/null 2>&1
bash "$SPOOL_LIB" keep-ledgers "$KL_TMP" "claude-issue-findings-" >/dev/null 2>&1
[ "$(grep -c 'sess-k' "$kl_kept" 2>/dev/null)" = 3 ] \
  && check "#1019 a later mark is kept, and none twice" ok \
  || check "#1019 a later mark is kept, and none twice" "kept=$(cat "$kl_kept" 2>/dev/null)"
# That the render reads the kept copy once the temp one is gone is driven end to end through the real
# hook in test-subagent-issue-harvest.sh, beside the #1011 case that writes the ledger.
rm -f "$kl_temp"
# A kept ledger past the window is swept like the rest.
touch -t 202001010000 "$kl_kept"
kl_sweep="$(bash "$SPOOL_LIB" sweep-stamps "$KL_TMP" "claude-issue-findings-" 2>&1)"
[ ! -e "$kl_kept" ] && holds "$kl_sweep" "$CLAUDE_ISSUE_SPOOL_DIR/seen" \
  && check "#1019 a kept ledger past the window is swept, and the sweep names where" ok \
  || check "#1019 a kept ledger past the window is swept, and the sweep names where" "said=${kl_sweep:0:300}"
# A ledger that cannot be kept is NAMED and the command fails; its marks are still read from the temp
# copy, so nothing reappears, but the clock on it is the temp cleaner's and that has to be said.
printf 'issue-spool seen v1\nsess-k dddd4444\n' > "$kl_temp"
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR/seen"; chmod a-w "$CLAUDE_ISSUE_SPOOL_DIR/seen"
if ( : > "$CLAUDE_ISSUE_SPOOL_DIR/seen/.probe" ) 2>/dev/null; then
  rm -f "$CLAUDE_ISSUE_SPOOL_DIR/seen/.probe"; chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR/seen"
  echo "SUITE-PART-UNMEASURED #1019 an unwritable kept ledger directory cannot be made here (chmod does not restrict this user)"
else
  kl_fail="$(bash "$SPOOL_LIB" keep-ledgers "$KL_TMP" "claude-issue-findings-" 2>&1)"; kl_frc=$?
  chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR/seen"
  [ "$kl_frc" -ne 0 ] && holds "$kl_fail" "could not keep 1 " && holds "$kl_fail" "$(basename "$kl_temp")" \
    && check "#1019 a ledger that cannot be kept is named and the command fails" ok \
    || check "#1019 a ledger that cannot be kept is named and the command fails" "exit $kl_frc said=${kl_fail:0:300}"
fi
rm -rf "$KL_TMP" "$CLAUDE_ISSUE_SPOOL_DIR/seen"

# A kept ledger directory the sweep cannot look in is said, and what the temp directory's pass removed
# is still reported: the first version exited at the listing failure, after removing files, saying
# nothing about them.
SU_TMP="$WORK/sweep-unlisted"; mkdir -p "$SU_TMP" "$CLAUDE_ISSUE_SPOOL_DIR/seen"
printf 'x\n' > "$SU_TMP/claude-issue-findings-ffffffffffff.s.manifest"
touch -t 202001010000 "$SU_TMP/claude-issue-findings-ffffffffffff.s.manifest"
chmod a-r "$CLAUDE_ISSUE_SPOOL_DIR/seen"
if ls "$CLAUDE_ISSUE_SPOOL_DIR/seen" >/dev/null 2>&1; then
  chmod u+r "$CLAUDE_ISSUE_SPOOL_DIR/seen"
  echo "SUITE-PART-UNMEASURED #1019 an unlistable kept ledger directory cannot be made here (chmod does not restrict this user)"
else
  su_said="$(bash "$SPOOL_LIB" sweep-stamps "$SU_TMP" "claude-issue-findings-" 2>&1)"; su_rc=$?
  chmod u+r "$CLAUDE_ISSUE_SPOOL_DIR/seen"
  [ "$su_rc" -ne 0 ] && holds "$su_said" "could not look in" && holds "$su_said" "removed 1 " \
    && [ ! -e "$SU_TMP/claude-issue-findings-ffffffffffff.s.manifest" ] \
    && check "#1019 a sweep that cannot look in one place still reports what it removed in the other" ok \
    || check "#1019 a sweep that cannot look in one place still reports what it removed in the other" "exit $su_rc said=${su_said:0:300}"
fi
rm -rf "$SU_TMP" "$CLAUDE_ISSUE_SPOOL_DIR/seen"

# And a ledger the review could not keep is said in the REASON, whether or not there are findings,
# since a review with none writes no findings file.
KR_PROJ="$(mktemp -d "$WORK/keepreason.XXXXXX")"
printf 'issue-spool seen v1\nsess-r 9999aaaa\n' > "${TMPDIR%/}/claude-issue-findings-0000000000aa.sess-r.seen"
mkdir -p "$CLAUDE_ISSUE_SPOOL_DIR/seen"; chmod a-w "$CLAUDE_ISSUE_SPOOL_DIR/seen"
if ( : > "$CLAUDE_ISSUE_SPOOL_DIR/seen/.probe" ) 2>/dev/null; then
  rm -f "$CLAUDE_ISSUE_SPOOL_DIR/seen/.probe"; chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR/seen"
  echo "SUITE-PART-UNMEASURED #1019 an unwritable kept ledger directory cannot be made here (chmod does not restrict this user)"
else
  kr_reason="$(reason_of "$(run_review "$KR_PROJ")")"
  chmod u+w "$CLAUDE_ISSUE_SPOOL_DIR/seen"
  holds "$kr_reason" "could not keep 1 " \
    && check "#1019 a ledger the review could not keep is said in its reason" ok \
    || check "#1019 a ledger the review could not keep is said in its reason" "reason=${kr_reason:0:300}"
fi
rm -rf "${TMPDIR%/}/claude-issue-findings-0000000000aa.sess-r.seen" "$CLAUDE_ISSUE_SPOOL_DIR/seen"

RF_LIB="$DIR/lib/issue-spool.sh"
RF_HEAD="THE FINDINGS STORE COULD NOT BE READ IN FULL"
RF_LIST="the list of findings"
RF_ANY="whether any finding is waiting"
RF_WEEKLY="the weekly held back count"
RF_HELD='"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","error":"the named agent transcript does not exist"'
rf_new() {
  local case_name="$1"
  RF_SPOOL="$WORK/rf-$case_name-spool"; mkdir -p "$RF_SPOOL"
  RF_PROJ="$(mktemp -d "$WORK/rf-$case_name.XXXXXX")"
  RF_FILE="$(rf_lib path "$RF_PROJ" "$TRANSCRIPT")"
  RF_WEEK="$(rf_lib muted-stamp "$RF_PROJ")"
  RF_COOLDOWN="${TMPDIR%/}/claude-feature-issue-review-$(printf '%s' "$RF_PROJ" | shasum | cut -c1-12).$(basename "$TRANSCRIPT" .jsonl)"
}
rf_lib() { CLAUDE_ISSUE_SPOOL_DIR="$RF_SPOOL" bash "$RF_LIB" "$@"; }
rf_review() { reason_of "$(CLAUDE_ISSUE_SPOOL_DIR="$RF_SPOOL" run_review "$RF_PROJ")"; }
rf_cooldown_over() {
  printf '1' > "$RF_COOLDOWN.stamp"
  [ ! -f "$RF_COOLDOWN.read-failed" ] || printf '1' > "$RF_COOLDOWN.read-failed"
}
rf_lacks() {
  local row="$1" reason="$2" text="$3"
  case "$reason" in
    "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "$row" "the review itself did not go out: ${reason:0:200}"; return 0 ;;
  esac
  if holds "$reason" "$text"; then check "$row" "reason=${reason:0:600}"; else check "$row" ok; fi
}
rf_says() {
  local row="$1" reason="$2" text="$3"
  if holds "$reason" "$text"; then check "$row" ok; else check "$row" "reason=${reason:0:600}"; fi
}

rf_new empty
rf_rc=0; rf_lib pending "$RF_PROJ" "$TRANSCRIPT" >/dev/null 2>&1 || rf_rc=$?
rf_rc2=0; rf_lib has-findings "$RF_PROJ" "$TRANSCRIPT" >/dev/null 2>&1 || rf_rc2=$?
[ "$rf_rc" -eq 5 ] && [ "$rf_rc2" -eq 5 ] \
  && check "#4948 a list and a check that find nothing say so with exit 5, which no failure gives" ok \
  || check "#4948 a list and a check that find nothing say so with exit 5, which no failure gives" "pending=$rf_rc has-findings=$rf_rc2"
rf_lacks "#4948 three reads that work and find nothing say nothing" "$(rf_review)" "$RF_HEAD"
[ -f "$RF_WEEK" ] \
  && check "#4948 and the weekly count that found nothing starts its week" ok \
  || check "#4948 and the weekly count that found nothing starts its week" "no stamp at $RF_WEEK"

rf_new works
rf_lib note "$RF_PROJ" "rf a finding the store can give" tester "$TRANSCRIPT" >/dev/null 2>&1
rf_lib append "$RF_PROJ" "{$RF_HELD,\"count\":6}" "$TRANSCRIPT" >/dev/null 2>&1
rf_r="$(rf_review)"
rf_lacks "#4948 three reads that work and find something say nothing of a failure" "$rf_r" "$RF_HEAD"
rf_says "#4948 and their weekly count goes out as before" "$rf_r" "6 agent harvest"

rf_new unopenable
RF_MARK="rf the finding in a store file nobody can open"
rf_lib note "$RF_PROJ" "$RF_MARK" tester "$TRANSCRIPT" >/dev/null 2>&1
rf_before="$(shasum < "$RF_FILE")"
chmod 000 "$RF_FILE"
if ( : < "$RF_FILE" ) 2>/dev/null; then
  chmod 600 "$RF_FILE"
  echo "SUITE-PART-UNMEASURED #4948 a store file that cannot be opened cannot be made here (chmod does not restrict this user)"
else
  rf_rc=0; rf_err="$(rf_lib pending "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
  rf_rc2=0; rf_lib has-findings "$RF_PROJ" "$TRANSCRIPT" >/dev/null 2>&1 || rf_rc2=$?
  rf_rc3=0; rf_lib muted-summary "$RF_PROJ" "$TRANSCRIPT" >/dev/null 2>&1 || rf_rc3=$?
  [ "$rf_rc" -eq 6 ] && [ "$rf_rc2" -eq 6 ] && [ "$rf_rc3" -eq 6 ] && holds "$rf_err" "could not read ${RF_FILE##*/}: " \
    && check "#4948 each reader gives exit 6 for a store file it could not open, and names it" ok \
    || check "#4948 each reader gives exit 6 for a store file it could not open, and names it" "pending=$rf_rc has-findings=$rf_rc2 muted-summary=$rf_rc3 said=${rf_err:0:300}"

  rf_r="$(rf_review)"
  rf_says "#4948 a store file that cannot be opened is said in the review" "$rf_r" "$RF_HEAD"
  rf_says "#4948 the list of findings that failed is named, with its exit and the library's words" "$rf_r" "$RF_LIST (exit 6: could not read ${RF_FILE##*/}: "
  rf_says "#4948 the check for waiting findings that failed is named" "$rf_r" "$RF_ANY (exit 6: "
  rf_says "#4948 the weekly count that failed is named" "$rf_r" "$RF_WEEKLY (exit 6: "
  rf_lacks "#4948 the line does not print the store's path" "$rf_r" "$RF_SPOOL"
  [ -f "$RF_WEEK" ] \
    && check "#4948 a weekly count that could not open the store does not start the week" "stamp=$(cat "$RF_WEEK")" \
    || check "#4948 a weekly count that could not open the store does not start the week" ok
  rf_r="$(rf_review)"
  [ "$rf_r" = "NO PAYLOAD AT ALL" ] \
    && check "#4948 reads that fail do not make the review speak inside its cooldown" ok \
    || check "#4948 reads that fail do not make the review speak inside its cooldown" "reason=${rf_r:0:400}"
  rf_cooldown_over
  rf_says "#4948 reads that go on failing are said again once the cooldown is over" "$(rf_review)" "$RF_HEAD"
  chmod 600 "$RF_FILE"
  [ "$(shasum < "$RF_FILE")" = "$rf_before" ] && [ -z "$(find "$RF_SPOOL" -name '*.filed.jsonl')" ] \
    && check "#4948 reads that failed file, clear and mark nothing" ok \
    || check "#4948 reads that failed file, clear and mark nothing" "files=$(find "$RF_SPOOL" -type f | tr '\n' ' ')"
  rf_r="$(rf_review)"
  rf_lacks "#4948 the first review that can read the store again says no failure" "$rf_r" "$RF_HEAD"
  rf_file="$(named_in "$rf_r")"
  grep -qF "$RF_MARK" "$rf_file" 2>/dev/null \
    && check "#4948 and shows the finding that was waiting" ok \
    || check "#4948 and shows the finding that was waiting" "file=[$rf_file] reason=${rf_r:0:300}"
fi

rf_new weekly
rf_lib note "$RF_PROJ" "rf a finding beside a bad count" tester "$TRANSCRIPT" >/dev/null 2>&1
rf_lib append "$RF_PROJ" "{$RF_HELD,\"count\":\"many\"}" "$TRANSCRIPT" >/dev/null 2>&1
rf_r="$(rf_review)"
rf_says "#4948 a weekly count that crashed on a record is said, with its exit code" "$rf_r" "$RF_WEEKLY (exit 1)"
rf_lacks "#4948 and the list of findings that worked is not named" "$rf_r" "$RF_LIST"
rf_lacks "#4948 and the check for waiting findings that worked is not named" "$rf_r" "$RF_ANY"
[ -f "$RF_WEEK" ] \
  && check "#4948 a weekly count that crashed does not start the week" "stamp=$(cat "$RF_WEEK")" \
  || check "#4948 a weekly count that crashed does not start the week" ok
rf_lacks "#4948 a review that a finding makes speak every turn says the failure once a cooldown" "$(rf_review)" "$RF_HEAD"
rf_cooldown_over
rf_says "#4948 and says it again after the cooldown" "$(rf_review)" "$RF_WEEKLY (exit 1)"
printf '%s\n' "{$RF_HELD,\"count\":6}" > "$RF_FILE"
rf_cooldown_over
rf_r="$(rf_review)"
rf_says "#4948 the weekly count is tried again and sent once the record can be counted" "$rf_r" "6 agent harvest"
rf_lacks "#4948 and no failure is said beside it" "$rf_r" "$RF_HEAD"

rf_new unwritable
rf_lib append "$RF_PROJ" "{$RF_HELD,\"count\":\"many\"}" "$TRANSCRIPT" >/dev/null 2>&1
mkdir "$RF_COOLDOWN.stamp"
rf_says "#4948 a review whose cooldown stamp cannot be written still goes out, and says what it could not read" "$(rf_review)" "$RF_WEEKLY (exit 1)"
rmdir "$RF_COOLDOWN.stamp"

rf_new undelivered
rf_lib append "$RF_PROJ" "{$RF_HELD,\"count\":\"many\"}" "$TRANSCRIPT" >/dev/null 2>&1
RF_LOST_BIN="$WORK/rf-lost-bin"; mkdir -p "$RF_LOST_BIN"
printf '#!/bin/bash\ncase "$1" in */review-reason.py) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v python3)" > "$RF_LOST_BIN/python3"
chmod +x "$RF_LOST_BIN/python3"
rf_r="$(PATH="$RF_LOST_BIN:$PATH" rf_review)"
rf_says "#4948 the stand in python3 makes the reason builder fail" "$rf_r" "could not be built, so find the file yourself"
printf '1' > "$RF_COOLDOWN.stamp"
rf_says "#4948 a failure no review has carried yet is said by the next one that goes out" "$(rf_review)" "$RF_WEEKLY (exit 1)"

rf_new list
printf '%s\n' '{"ts":"2026-08-29T09:00:00Z","status":"found","agent":"tester","findings":7}' > "$RF_FILE"
rf_r="$(rf_review)"
rf_says "#4948 a list of findings that crashed on a record is said, with its exit code" "$rf_r" "$RF_LIST (exit 1)"
rf_lacks "#4948 and the weekly count that worked is not named beside it" "$rf_r" "$RF_WEEKLY"
rf_r="$(rf_review)"
[ "$rf_r" = "NO PAYLOAD AT ALL" ] \
  && check "#4948 findings the list cannot show do not make the review speak at every turn" ok \
  || check "#4948 findings the list cannot show do not make the review speak at every turn" "reason=${rf_r:0:400}"

rf_new any
mkdir -p "$WORK/rf-bin"
RF_PYTHON="$(command -v python3)"; export RF_PYTHON
printf '#!/usr/bin/env bash\nif [ -n "${CLAUDE_SPOOL_SEEN_PY:-}" ] && [ -z "${CLAUDE_SPOOL_MUTED:-}" ]; then echo "rf a word of a finding" >&2; exit 9; fi\nexec "$RF_PYTHON" "$@"\n' > "$WORK/rf-bin/python3"
chmod +x "$WORK/rf-bin/python3"
rf_lib note "$RF_PROJ" "rf a finding nobody could be asked about" tester "$TRANSCRIPT" >/dev/null 2>&1
rf_r="$(PATH="$WORK/rf-bin:$PATH" rf_review)"
rf_says "#4948 a check for waiting findings that failed alone is said, with its exit code" "$rf_r" "$RF_ANY (exit 9)"
rf_lacks "#4948 and neither of the two that worked is named: the list" "$rf_r" "$RF_LIST"
rf_lacks "#4948 and neither of the two that worked is named: the weekly count" "$rf_r" "$RF_WEEKLY"
rf_lacks "#4948 words the library did not write are never repeated" "$rf_r" "rf a word of a finding"

rf_new partial
RF_OTHER="$(rf_lib path "$RF_PROJ")"
rf_lib note "$RF_PROJ" "rf a finding in the file that opens" tester "$TRANSCRIPT" >/dev/null 2>&1
rf_lib append "$RF_PROJ" '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"tester","error":"rf the harvest model exited 1"}' "$TRANSCRIPT" >/dev/null 2>&1
rf_lib append "$RF_PROJ" "{$RF_HELD,\"count\":6}" "$TRANSCRIPT" >/dev/null 2>&1
rf_before="$(shasum < "$RF_FILE")"
mkdir "$RF_OTHER"
if [ "$RF_OTHER" = "$RF_FILE" ] || [ ! -s "$RF_OTHER" ]; then
  check "#4948 the project reads a second store file, which cannot be read" "first=[$RF_FILE] second=[$RF_OTHER]"
fi
rf_r="$(rf_review)"
rf_file="$(named_in "$rf_r")"
grep -qF "rf a finding in the file that opens" "$rf_file" 2>/dev/null \
  && check "#4948 findings in the files that open are shown when another cannot be read" ok \
  || check "#4948 findings in the files that open are shown when another cannot be read" "file=[$rf_file] reason=${rf_r:0:400}"
rf_says "#4948 and the list says it is not whole" "$rf_r" "$RF_LIST (exit 6: could not read ${RF_OTHER##*/}: "
rf_lacks "#4948 a check that found one waiting did its work, so it is not named" "$rf_r" "$RF_ANY"
rf_says "#4948 a weekly count that missed a file is said" "$rf_r" "$RF_WEEKLY (exit 6: "
rf_lacks "#4948 and is not sent short" "$rf_r" "6 agent harvest"
[ ! -f "$RF_WEEK" ] && [ "$(shasum < "$RF_FILE")" = "$rf_before" ] \
  && check "#4948 a review with a read short of the whole store files nothing and starts no week" ok \
  || check "#4948 a review with a read short of the whole store files nothing and starts no week" "stamp=$(cat "$RF_WEEK" 2>/dev/null) left=$(cut -c1-300 "$RF_FILE")"

rf_new third
RF_THIRD_KEY=0000000000cc
RF_THIRD="$RF_SPOOL/$RF_THIRD_KEY.jsonl"
RF_THIRD_SAYS="could not open $RF_THIRD_KEY.jsonl, which may hold records of this project"
RF_MINE="$(rf_lib key "$RF_PROJ")"
printf '%s\n' "{\"ts\":\"2026-12-30T00:00:00Z\",\"status\":\"found\",\"agent\":\"x\",\"project\":\"$RF_MINE\",\"cwd\":\"$RF_PROJ\",\"findings\":[\"rf a finding under a third key\"]}" > "$RF_THIRD"
has_line "$(rf_lib read-keys "$RF_PROJ" "$TRANSCRIPT" 2>/dev/null)" "$RF_THIRD_KEY" \
  && check "#4948 the store file under a third key is this project's while it opens" ok \
  || check "#4948 the store file under a third key is this project's while it opens" "keys=$(rf_lib read-keys "$RF_PROJ" "$TRANSCRIPT" 2>&1 | tr '\n' ' ')"
rf_before="$(shasum < "$RF_THIRD")"
chmod 000 "$RF_THIRD"
if ( : < "$RF_THIRD" ) 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED #4948 a store file under a third key that cannot be opened cannot be made here (chmod does not restrict this user)"
else
  rf_keys="$(rf_lib read-keys "$RF_PROJ" "$TRANSCRIPT" 2>/dev/null)"
  for rf_read in pending has-findings muted-summary; do
    rf_rc=0; rf_err="$(rf_lib "$rf_read" "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
    [ "$rf_rc" -eq 6 ] && holds "$rf_err" "$RF_THIRD_SAYS" \
      && check "#4948 $rf_read gives exit 6 for a file under a third key it could not open, and names it" ok \
      || check "#4948 $rf_read gives exit 6 for a file under a third key it could not open, and names it" "exit $rf_rc said=${rf_err:0:400}"
    rf_rc=0; rf_err="$(CLAUDE_ISSUE_SPOOL_READ_KEYS="$rf_keys" rf_lib "$rf_read" "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
    [ "$rf_rc" -eq 6 ] && holds "$rf_err" "$RF_THIRD_SAYS" \
      && check "#4948 $rf_read does the same when handed the keys already worked out" ok \
      || check "#4948 $rf_read does the same when handed the keys already worked out" "exit $rf_rc keys=[$rf_keys] said=${rf_err:0:400}"
  done
  rf_r="$(rf_review)"
  for rf_read in "$RF_LIST" "$RF_ANY" "$RF_WEEKLY"; do
    rf_says "#4948 a review that could not open a file under a third key says so of $rf_read" "$rf_r" "$rf_read (exit 6: $RF_THIRD_SAYS"
  done
  [ -f "$RF_WEEK" ] \
    && check "#4948 and its weekly count does not start the week" "stamp=$(cat "$RF_WEEK")" \
    || check "#4948 and its weekly count does not start the week" ok
  rf_r="$(rf_review)"
  [ "$rf_r" = "NO PAYLOAD AT ALL" ] \
    && check "#4948 and it does not speak again inside the cooldown" ok \
    || check "#4948 and it does not speak again inside the cooldown" "reason=${rf_r:0:400}"
  rf_lib note "$RF_PROJ" "rf a finding of its own" tester "$TRANSCRIPT" >/dev/null 2>&1
  rf_r="$(rf_review)"
  rf_lacks "#4948 nor does a review its own finding brings forward say it twice in a cooldown" "$rf_r" "$RF_HEAD"
  rf_file="$(named_in "$rf_r")"
  grep -qF "rf a finding of its own" "$rf_file" 2>/dev/null \
    && check "#4948 and that review shows its own finding" ok \
    || check "#4948 and that review shows its own finding" "file=[$rf_file] reason=${rf_r:0:300}"
  for rf_read in clear file-errors file-muted; do rf_lib "$rf_read" "$RF_PROJ" "$TRANSCRIPT" >/dev/null 2>&1; done
  chmod 600 "$RF_THIRD"
  [ "$(shasum < "$RF_THIRD")" = "$rf_before" ] \
    && check "#4948 and nothing that files touched the file it could not open" ok \
    || check "#4948 and nothing that files touched the file it could not open" "left=$(cut -c1-300 "$RF_THIRD" 2>/dev/null)"
  rf_rc=0; rf_out="$(CLAUDE_ISSUE_SPOOL_READ_KEYS="$rf_keys" rf_lib pending "$RF_PROJ" "$TRANSCRIPT" 2>/dev/null)" || rf_rc=$?
  [ "$rf_rc" -eq 6 ] && ! holds "$rf_out" "under a third key" \
    && check "#4948 a file that opens again after the keys were worked out is not read as this project's" ok \
    || check "#4948 a file that opens again after the keys were worked out is not read as this project's" "exit $rf_rc out=${rf_out:0:300}"
  rf_cooldown_over
  rf_r="$(rf_review)"
  grep -qF "rf a finding under a third key" "$(named_in "$rf_r")" 2>/dev/null \
    && check "#4948 and its finding is shown by the next review" ok \
    || check "#4948 and its finding is shown by the next review" "reason=${rf_r:0:400}"
fi

rf_new clear
RF_CLEAR="$RF_SPOOL/0000000000cd.jsonl"
RF_CLEAR_LAST="issue-spool: ${RF_CLEAR##*/} was not looked at, because it could not be opened"
rf_clear_ends() {
  local row="$1" said="$2" last="${2##*$'\n'}" untrue
  for untrue in "nothing was pending" "did not reach" "without retyping" "most likely filed it already" "no command run here"; do
    holds "$said" "$untrue" && { check "$row" "it says [$untrue]: ${said:0:600}"; return 0; }
  done
  case "$last" in "$3"*) check "$row" ok ;; *) check "$row" "last line=${last:0:400} all=${said:0:600}" ;; esac
}
printf '%s\n' "{\"ts\":\"2026-12-30T00:00:00Z\",\"status\":\"found\",\"agent\":\"x\",\"project\":\"$(rf_lib key "$RF_PROJ")\",\"cwd\":\"$RF_PROJ\",\"findings\":[\"rf a finding the clear cannot open\"]}" > "$RF_CLEAR"
rf_stamp="$WORK/rf-clear.stamp"
rf_lib pending "$RF_PROJ" "$TRANSCRIPT" "$rf_stamp" >/dev/null 2>&1 || true
has_line "$(cut -d' ' -f1 "$rf_stamp" 2>/dev/null)" "0000000000cd" \
  && check "#4948 the stamp a clear is given holds a record of the file it will not open" ok \
  || check "#4948 the stamp a clear is given holds a record of the file it will not open" "stamp=$(cat "$rf_stamp" 2>&1)"
rf_before="$(shasum < "$RF_CLEAR")"
chmod 000 "$RF_CLEAR"
if ( : < "$RF_CLEAR" ) 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED #4948 a clear that meets a store file it cannot open cannot be made here (chmod does not restrict this user)"
else
  rf_out="$(rf_lib clear "$RF_PROJ" "$TRANSCRIPT" 2>&1)" || true
  rf_clear_ends "#4948 a clear that could not open a file never says nothing was pending, and ends by naming it" "$rf_out" "$RF_CLEAR_LAST"
  rf_out="$(rf_lib clear "$RF_PROJ" "$TRANSCRIPT" "$rf_stamp" 2>&1)" || true
  rf_clear_ends "#4948 a clear given a stamp for a file it could not open blames the file, not the folder it was given" "$rf_out" "$RF_CLEAR_LAST"
  printf '{"ts":"%s","status":"found","agent":"x","session":"rf-another-session","findings":["rf a finding of another session"]}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$RF_FILE"
  rf_out="$(rf_lib clear "$RF_PROJ" "$TRANSCRIPT" 2>&1)" || true
  rf_clear_ends "#4948 and with only other sessions' records in the files it could open it claims nothing of the one it could not" "$rf_out" "$RF_CLEAR_LAST"
  rf_rc=0; rf_out="$(rf_lib raw "$RF_PROJ" "$TRANSCRIPT" 2>/dev/null)" || rf_rc=$?
  [ "$rf_rc" -eq 6 ] && holds "$rf_out" "rf a finding of another session" \
    && check "#4948 raw prints what it could read and exits 6 for a file it could not" ok \
    || check "#4948 raw prints what it could read and exits 6 for a file it could not" "exit $rf_rc out=${rf_out:0:300}"
  chmod 600 "$RF_CLEAR"
  [ "$(shasum < "$RF_CLEAR")" = "$rf_before" ] \
    && check "#4948 and no clear touched the file it could not open" ok \
    || check "#4948 and no clear touched the file it could not open" "left=$(cut -c1-300 "$RF_CLEAR" 2>/dev/null)"
  rm -f "$RF_CLEAR"
  rf_own="$(cat "$RF_FILE")"
  for rf_read in "clear $TRANSCRIPT" "clear" "file-errors $TRANSCRIPT" "file-muted $TRANSCRIPT"; do
    printf '%s\n' "$rf_own" > "$RF_FILE"; chmod 000 "$RF_FILE"
    rf_rc=0
    case "$rf_read" in
      clear) rf_target="$(rf_lib path "$RF_PROJ")"; [ "$rf_target" = "$RF_FILE" ] || mv "$RF_FILE" "$rf_target"
             rf_out="$(rf_lib clear "$RF_PROJ" 2>&1)" || rf_rc=$? ;;
      *) rf_target="$RF_FILE"; rf_out="$(rf_lib "${rf_read%% *}" "$RF_PROJ" "${rf_read#* }" 2>&1)" || rf_rc=$? ;;
    esac
    chmod 600 "$rf_target" 2>/dev/null
    rf_row="#4948 ${rf_read%% *} leaves the project's own file where it is when it cannot open it"
    [ "$rf_read" != clear ] || rf_row="$rf_row, with no session to go by"
    [ "$rf_rc" -ne 0 ] && [ "$(cat "$rf_target" 2>/dev/null)" = "$rf_own" ] && holds "$rf_out" "${rf_target##*/}" \
      && ! holds "$rf_out" "nothing was pending" \
      && check "$rf_row, and says so" ok \
      || check "$rf_row, and says so" "exit $rf_rc left=$(ls "$RF_SPOOL" | tr '\n' ' ') said=${rf_out:0:500}"
    rm -f "$RF_SPOOL"/*.jsonl* 2>/dev/null
  done
fi

rf_new folder
rf_lib note "$RF_PROJ" "rf a finding in a closed folder" tester "$TRANSCRIPT" >/dev/null 2>&1
chmod 400 "$RF_SPOOL"
if [ -e "$RF_FILE" ]; then
  echo "SUITE-PART-UNMEASURED #4948 a store folder whose files cannot be reached cannot be made here (chmod does not restrict this user)"
else
  for rf_read in pending has-findings muted-summary; do
    rf_rc=0; rf_err="$(rf_lib "$rf_read" "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
    [ "$rf_rc" -ne 0 ] && [ "$rf_rc" -ne 5 ] && holds "$rf_err" "could not open the files in $RF_SPOOL" \
      && check "#4948 $rf_read does not answer nothing for a store folder whose files it cannot reach" ok \
      || check "#4948 $rf_read does not answer nothing for a store folder whose files it cannot reach" "exit $rf_rc said=${rf_err:0:400}"
  done
fi
chmod 700 "$RF_SPOOL"

rf_new copy
printf '{"ts":"2026-12-30T00:00:00Z","status":"found","agent":"x","findings":["rf a long finding %060000d"]}\n' 7 > "$RF_FILE"
RF_COPY_SAYS="could not write a temporary copy of the store in ${TMPDIR%/}: "
rf_small_files() { ( trap '' XFSZ; ulimit -f 40; "$@" ); }
for rf_read in pending has-findings muted-summary; do
  rf_rc=0; rf_err="$(rf_small_files rf_lib "$rf_read" "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
  [ "$rf_rc" -eq 7 ] && holds "$rf_err" "$RF_COPY_SAYS" && ! holds "$rf_err" "could not read" \
    && check "#4948 $rf_read that cannot write its temporary copy gives exit 7 and names the temp folder" ok \
    || check "#4948 $rf_read that cannot write its temporary copy gives exit 7 and names the temp folder" "exit $rf_rc said=${rf_err:0:400}"
done
rf_rc=0; rf_err="$(TMPDIR="$WORK/rf-no-such-folder" rf_lib pending "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
[ "$rf_rc" -eq 7 ] && holds "$rf_err" "could not write a temporary copy of the store in $WORK/rf-no-such-folder: " \
  && check "#4948 a temp folder no file can be made in is said the same way" ok \
  || check "#4948 a temp folder no file can be made in is said the same way" "exit $rf_rc said=${rf_err:0:400}"
rf_no_room() { ( trap '' XFSZ; ulimit -f 0; "$@" ); }
for rf_read in pending has-findings muted-summary; do
  rf_rc=0; rf_err="$(rf_no_room rf_lib "$rf_read" "$RF_PROJ" "$TRANSCRIPT" 2>&1 >/dev/null)" || rf_rc=$?
  [ "$rf_rc" -eq 7 ] && holds "$rf_err" "${RF_COPY_SAYS%: }" \
    && check "#4948 $rf_read on a disk with no room at all gives exit 7 and names the temp folder" ok \
    || check "#4948 $rf_read on a disk with no room at all gives exit 7 and names the temp folder" "exit $rf_rc said=${rf_err:0:400}"
done
printf '%s\n' "$RF_PROJ" >> "$REVIEWED"
rf_r="$(reason_of "$(printf '{"transcript_path":"%s","stop_hook_active":false}' "$TRANSCRIPT" \
  | CLAUDE_ISSUE_SPOOL_DIR="$RF_SPOOL" CLAUDE_PROJECT_DIR="$RF_PROJ" rf_no_room bash "$HOOK")")"
rf_says "#4948 the review on a disk with no room at all still goes out whole, and says which read failed" "$rf_r" "$RF_LIST (exit 7)"
rf_r="$(rf_small_files rf_review)"
rf_says "#4948 the review says a copy that could not be written as that" "$rf_r" "$RF_LIST (exit 7: $RF_COPY_SAYS"
rf_lacks "#4948 and never as a store file it could not read" "$rf_r" "could not read ${RF_FILE##*/}"
rf_left="$(find "$TMPDIR" -name 'claude-spool-read.*' 2>/dev/null)"
[ -z "$rf_left" ] \
  && check "#4948 and no part of a copy is left behind" ok \
  || check "#4948 and no part of a copy is left behind" "$rf_left"

rf_new home
RF_HOME="$WORK/rf-somebody"; RF_SPOOL="$RF_HOME/.claude-issue-spool"; mkdir -p "$RF_SPOOL"
rf_lib note "$RF_PROJ" "rf a finding in a store that cannot be listed" tester "$TRANSCRIPT" >/dev/null 2>&1
chmod 000 "$RF_SPOOL"
if ( ls "$RF_SPOOL" ) >/dev/null 2>&1; then
  chmod 700 "$RF_SPOOL"
  echo "SUITE-PART-UNMEASURED #4948 a store that cannot be listed cannot be made here (chmod does not restrict this user)"
else
  rf_r="$(HOME="$RF_HOME" rf_review)"
  chmod 700 "$RF_SPOOL"
  for rf_read in "$RF_LIST" "$RF_ANY" "$RF_WEEKLY"; do
    rf_says "#4948 a store that cannot be listed fails $rf_read, said with the home folder left out" "$rf_r" "$rf_read (exit 1: could not list ~/.claude-issue-spool "
  done
fi

rf_new nokey
rf_bin="$WORK/rf-noshasum"; mkdir -p "$rf_bin"
printf '#!/usr/bin/env bash\nexit 3\n' > "$rf_bin/shasum"; chmod +x "$rf_bin/shasum"
rf_r="$(PATH="$rf_bin:$PATH" rf_review)"
rf_says "#4948 a store with no key is said in its own words" "$rf_r" "no spool key could be made"
rf_lacks "#4948 and is not said a second time as three failed reads" "$rf_r" "$RF_HEAD"

rf_left="$(find "$TMPDIR" -name 'claude-issue-stamp.*' 2>/dev/null)"
[ -z "$rf_left" ] \
  && check "#4948 the reviews above leave no temporary file of their reads behind" ok \
  || check "#4948 the reviews above leave no temporary file of their reads behind" "$rf_left"

# ---------------------------------------------------------------------------
# The area check's weekly line and its escalations (claude-config#1511).
# ---------------------------------------------------------------------------
# The review runs lib/area-check-review.mjs once its cooldown has passed. Each case gets a folder of
# its own, holding a fixture log, and a fixed clock through CLAUDE_AREA_CHECK_NOW; the real
# ~/.claude-area-check is never read. A second review of one project needs its cooldown stamp gone.
AC_T="$(python3 -c 'import datetime; print(int(datetime.datetime(2026, 11, 5, 12, tzinfo=datetime.timezone.utc).timestamp() * 1000))')"
AC_DAY=86400000
ac_cooldown_gone() { # ac_cooldown_gone <project dir>: the cooldown of the session run_review plays
  rm -f "${TMPDIR%/}/claude-feature-issue-review-$(printf '%s' "$1" | shasum | cut -c1-12).$(basename "$TRANSCRIPT" .jsonl).stamp"
}
ac_log() { # ac_log <area dir>: one session loaded, and one file five sessions proceeded past
  {
    printf '%s\n' '{"v":1,"kind":"loaded","at":"2026-11-04T12:00:00.000Z","session":"s1","cwd":"/w/app","rule":3,"n":1}'
    printf '%s\n' '{"v":2,"kind":"judged","at":"2026-11-04T12:00:00.000Z","session":"s1","agent":null,"repo":"dan/app","path":"src/a.ts","decision":"held","issues":{"state":"read","count":2},"matches":[],"why":"x","n":2}'
    for s in a b c d e; do
      printf '{"v":3,"kind":"decided","at":"2026-11-04T12:00:00.000Z","session":"%s","agent":null,"repo":"dan/app","branch":"b","mergeBase":null,"path":"src/a.ts","call":"c%s","decision":"proceed","reason":"r"}\n' "$s" "$s"
    done
  } > "$1/log.jsonl"
}
AC_HEAD="Area check, this Mac, last 7 days:"

# Due: no stamp yet, so the line goes out with the log's counts, and the week restarts from the
# runner's clock only because the reason carrying it was delivered.
AC_DUE="$WORK/area-due"; mkdir -p "$AC_DUE"; ac_log "$AC_DUE"
AC_PROJ="$(mktemp -d "$WORK/areaweekly.XXXXXX")"
ac_r1="$(reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_DUE" CLAUDE_AREA_CHECK_NOW="$AC_T" run_review "$AC_PROJ")")"
holds "$ac_r1" "$AC_HEAD loaded in 1 session" \
  && check "#1511 a review with the weekly line due carries it, with the log's counts" ok \
  || check "#1511 a review with the weekly line due carries it, with the log's counts" "reason=${ac_r1:0:400}"
[ "$(cat "$AC_DUE/weekly-line.stamp" 2>/dev/null)" = "$AC_T" ] \
  && check "#1511 the delivered line restarts the week from the runner's clock" ok \
  || check "#1511 the delivered line restarts the week from the runner's clock" "stamp=[$(cat "$AC_DUE/weekly-line.stamp" 2>/dev/null)] want [$AC_T]"

# Within the week: the next review says nothing of it.
ac_cooldown_gone "$AC_PROJ"
ac_r2="$(reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_DUE" CLAUDE_AREA_CHECK_NOW="$(( AC_T + AC_DAY ))" run_review "$AC_PROJ")")"
case "$ac_r2" in
  "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "#1511 a review a day later leaves the weekly line out" "the review itself did not go out: ${ac_r2:0:200}" ;;
  *"$AC_HEAD"*) check "#1511 a review a day later leaves the weekly line out" "reason=${ac_r2:0:400}" ;;
  *) check "#1511 a review a day later leaves the weekly line out" ok ;;
esac

# After the week: back again.
ac_cooldown_gone "$AC_PROJ"
ac_r3="$(reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_DUE" CLAUDE_AREA_CHECK_NOW="$(( AC_T + 8 * AC_DAY ))" run_review "$AC_PROJ")")"
holds "$ac_r3" "$AC_HEAD" \
  && check "#1511 a review eight days later carries the weekly line again" ok \
  || check "#1511 a review eight days later carries the weekly line again" "reason=${ac_r3:0:400}"

# A runner that cannot run is said, once a week, never at every review. An invalid clock makes the
# real runner exit 2, which is the failure the review has to report.
AC_FAIL="$WORK/area-fail"; mkdir -p "$AC_FAIL"
AC_FPROJ="$(mktemp -d "$WORK/areafail.XXXXXX")"
ac_f1="$(reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_FAIL" CLAUDE_AREA_CHECK_NOW=soon run_review "$AC_FPROJ")")"
holds "$ac_f1" "The area check's weekly line could not be built (its runner exited 2" \
  && check "#1511 a runner that fails is said in the review, with its exit code" ok \
  || check "#1511 a runner that fails is said in the review, with its exit code" "reason=${ac_f1:0:400}"
holds "$ac_f1" "$AC_HEAD" \
  && check "#1511 and no counts stand in for the line it could not build" "reason=${ac_f1:0:400}" \
  || check "#1511 and no counts stand in for the line it could not build" ok
ac_cooldown_gone "$AC_FPROJ"
ac_f2="$(reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_FAIL" CLAUDE_AREA_CHECK_NOW=soon run_review "$AC_FPROJ")")"
case "$ac_f2" in
  "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "#1511 the failure is not said again within the week" "the review itself did not go out: ${ac_f2:0:200}" ;;
  *"could not be built"*) check "#1511 the failure is not said again within the week" "reason=${ac_f2:0:400}" ;;
  *) check "#1511 the failure is not said again within the week" ok ;;
esac
touch -t 202001010000 "$AC_FAIL/weekly-line.stamp" 2>/dev/null
ac_cooldown_gone "$AC_FPROJ"
ac_f3="$(reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_FAIL" CLAUDE_AREA_CHECK_NOW=soon run_review "$AC_FPROJ")")"
holds "$ac_f3" "could not be built" \
  && check "#1511 and is said again once the week has passed" ok \
  || check "#1511 and is said again once the week has passed" "reason=${ac_f3:0:400}"

# An escalation the runner spools shows in this same review, because the runner runs before the
# spool is read. The project is a repository on GitHub; the line is not due, so only the note shows.
AC_ESC="$WORK/area-esc"; mkdir -p "$AC_ESC"; ac_log "$AC_ESC"; printf '%s' "$AC_T" > "$AC_ESC/weekly-line.stamp"
AC_EPROJ="$(mktemp -d "$WORK/areaesc.XXXXXX")"
git init -q "$AC_EPROJ" 2>/dev/null && git -C "$AC_EPROJ" remote add origin https://github.com/dan/app.git 2>/dev/null
ac_e1="$(PATH="$WORK/bin:$PATH" reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_ESC" CLAUDE_AREA_CHECK_NOW="$AC_T" PATH="$WORK/bin:$PATH" run_review "$AC_EPROJ")")"
ac_named="$(named_in "$ac_e1")"
if named_file_ok "#1511 a file sessions keep proceeding past is named in the same review" "$ac_named"; then
  grep -qF "The area check held first writes to src/a.ts" "$ac_named" 2>/dev/null \
    && check "#1511 a file sessions keep proceeding past is named in the same review" ok \
    || check "#1511 a file sessions keep proceeding past is named in the same review" "file=$(first_lines 4 "$ac_named")"
fi
holds "$ac_e1" "$AC_HEAD" \
  && check "#1511 and the line, not yet due, stays out of it" "reason=${ac_e1:0:400}" \
  || check "#1511 and the line, not yet due, stays out of it" ok

# What the runner could not do is said in the review: a log it cannot read, with the line not due.
AC_SAID="$WORK/area-said"; mkdir -p "$AC_SAID"; ac_log "$AC_SAID"; printf '%s' "$AC_T" > "$AC_SAID/weekly-line.stamp"
chmod 000 "$AC_SAID/log.jsonl"
if cat "$AC_SAID/log.jsonl" >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED #1511 an unreadable area check log cannot be made here (chmod does not restrict this user)"
else
  # The note above makes that review urgent, which skips the cooldown, but the runner waits for it.
  ac_cooldown_gone "$AC_EPROJ"
  ac_s1="$(PATH="$WORK/bin:$PATH" reason_of "$(CLAUDE_AREA_CHECK_DIR="$AC_SAID" CLAUDE_AREA_CHECK_NOW="$AC_T" PATH="$WORK/bin:$PATH" run_review "$AC_EPROJ")")"
  holds "$ac_s1" "could not look for files sessions keep proceeding past" \
    && check "#1511 a log the runner could not read is said in the review" ok \
    || check "#1511 a log the runner could not read is said in the review" "reason=${ac_s1:0:400}"
fi
chmod 600 "$AC_SAID/log.jsonl"

# A suite that names no folder never reaches the real log: with the spool pointed elsewhere and
# CLAUDE_AREA_CHECK_DIR unset, nothing runs and nothing is written under HOME.
AC_HOME="$WORK/area-home"; mkdir -p "$AC_HOME"
AC_UPROJ="$(mktemp -d "$WORK/areaunset.XXXXXX")"
ac_u1="$(reason_of "$(unset CLAUDE_AREA_CHECK_DIR; HOME="$AC_HOME" CLAUDE_AREA_CHECK_NOW="$AC_T" run_review "$AC_UPROJ")")"
case "$ac_u1" in
  "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "#1511 with no area check folder named, a suite's review runs nothing" "the review itself did not go out: ${ac_u1:0:200}" ;;
  *"$AC_HEAD"*|*"could not be built"*) check "#1511 with no area check folder named, a suite's review runs nothing" "reason=${ac_u1:0:400}" ;;
  *) [ ! -e "$AC_HOME/.claude-area-check" ] \
       && check "#1511 with no area check folder named, a suite's review runs nothing" ok \
       || check "#1511 with no area check folder named, a suite's review runs nothing" "it wrote $(ls -A "$AC_HOME/.claude-area-check" 2>/dev/null | tr '\n' ' ')" ;;
esac

# #3022: a relative CLAUDE_AREA_CHECK_DIR is refused, as the mod refuses it (#2906, prline.ts
# areaFolder): never resolved against the folder the review runs in, never read, never written. The
# fixture puts a log where resolving it would find one, so reading it there would show the line.
AC_RPROJ="$(mktemp -d "$WORK/arearel.XXXXXX")"
mkdir -p "$AC_RPROJ/area-rel"; ac_log "$AC_RPROJ/area-rel"
ac_rel="$(cd "$AC_RPROJ" && reason_of "$(CLAUDE_AREA_CHECK_DIR=area-rel CLAUDE_AREA_CHECK_NOW="$AC_T" run_review "$AC_RPROJ")")"
holds "$ac_rel" "CLAUDE_AREA_CHECK_DIR names area-rel, which is not an absolute path" \
  && check "#3022 a relative area check folder is refused, saying why" ok \
  || check "#3022 a relative area check folder is refused, saying why" "reason=${ac_rel:0:400}"
holds "$ac_rel" "$AC_HEAD" \
  && check "#3022 and the log it would name is never read" "reason=${ac_rel:0:400}" \
  || check "#3022 and the log it would name is never read" ok
[ ! -e "$AC_RPROJ/area-rel/weekly-line.stamp" ] && [ ! -e "$AC_RPROJ/area-rel/rotated" ] \
  && check "#3022 and nothing is written there" ok \
  || check "#3022 and nothing is written there" "it wrote $(ls -A "$AC_RPROJ/area-rel" 2>/dev/null | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# The bigger is better guard's weekly line (claude-config#4184).
# ---------------------------------------------------------------------------
# The review asks lib/bigger-is-better-weekly.sh for the line as it builds its reason, and tells it
# the line was sent only once that reason went out. Each case names a records folder of its own in
# CLAUDE_BIGGER_IS_BETTER_DIR, holding invented lines, with a fixed clock; the real
# ~/.claude-bigger-is-better is never read. What the line says is proved by
# tests/test-bigger-is-better-review.sh; these cases prove the review carries it and starts its week.
BB_T="$AC_T"
BB_HEAD="Bigger is better guard, the last 7 days on this Mac:"
bb_folder() { # bb_folder <dir> [error]: one session start the day before the clock, and one error of the mod's own when asked
  mkdir -p "$1"
  printf '%s\n' '{"v":1,"kind":"loaded","at":"2026-11-04T12:00:00.000Z","session":"s1","headless":false,"cwd":"/w/app"}' > "$1/events.jsonl"
  if [ "${2:-}" = error ]; then
    printf '%s\n' '{"v":1,"kind":"error","at":"2026-11-04T13:00:00.000Z","session":"s1","headless":false,"doing":"write its loaded line","error":"No space left on device"}' > "$1/errors.jsonl"
  fi
}
bb_review() { # bb_review <records dir> <clock> <project dir>
  reason_of "$(CLAUDE_BIGGER_IS_BETTER_DIR="$1" CLAUDE_BIGGER_IS_BETTER_NOW="$2" run_review "$3")"
}

# Something needs Dan: the line goes out with the review, and its week starts from the clock only
# because the reason carrying it was delivered.
BB_DUE="$WORK/bb-due"; bb_folder "$BB_DUE" error
BB_PROJ="$(mktemp -d "$WORK/bbweekly.XXXXXX")"
bb_r1="$(bb_review "$BB_DUE" "$BB_T" "$BB_PROJ")"
holds "$bb_r1" "$BB_HEAD 1 error of its own" \
  && check "#4184 a review carries the bigger is better guard's weekly line when something needs Dan" ok \
  || check "#4184 a review carries the bigger is better guard's weekly line when something needs Dan" "reason=${bb_r1:0:400}"
[ "$(cat "$BB_DUE/weekly-line.stamp" 2>/dev/null)" = "$BB_T" ] \
  && check "#4184 the delivered line starts its week from the clock" ok \
  || check "#4184 the delivered line starts its week from the clock" "stamp=[$(cat "$BB_DUE/weekly-line.stamp" 2>/dev/null)] want [$BB_T]"

# Within the week the next review says nothing of it, and after the week it is back.
ac_cooldown_gone "$BB_PROJ"
bb_r2="$(bb_review "$BB_DUE" "$(( BB_T + AC_DAY ))" "$BB_PROJ")"
case "$bb_r2" in
  "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "#4184 a review a day later leaves the line out" "the review itself did not go out: ${bb_r2:0:200}" ;;
  *"Bigger is better guard"*) check "#4184 a review a day later leaves the line out" "reason=${bb_r2:0:400}" ;;
  *) check "#4184 a review a day later leaves the line out" ok ;;
esac
ac_cooldown_gone "$BB_PROJ"
bb_r3="$(bb_review "$BB_DUE" "$(( BB_T + 8 * AC_DAY ))" "$BB_PROJ")"
holds "$bb_r3" "Bigger is better guard, the last 8 days on this Mac: the mod has recorded no session start in 8 days" \
  && check "#4184 a review eight days later carries a line again, counted since the last one" ok \
  || check "#4184 a review eight days later carries a line again, counted since the last one" "reason=${bb_r3:0:400}"

# A clean week: the review goes out with no line, and no week is started.
BB_CLEAN="$WORK/bb-clean"; bb_folder "$BB_CLEAN"
BB_CPROJ="$(mktemp -d "$WORK/bbclean.XXXXXX")"
bb_c1="$(bb_review "$BB_CLEAN" "$BB_T" "$BB_CPROJ")"
case "$bb_c1" in
  "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "#4184 a clean week adds nothing to the review" "the review itself did not go out: ${bb_c1:0:200}" ;;
  *"igger is better guard"*) check "#4184 a clean week adds nothing to the review" "reason=${bb_c1:0:400}" ;;
  *) [ ! -e "$BB_CLEAN/weekly-line.stamp" ] \
       && check "#4184 a clean week adds nothing to the review" ok \
       || check "#4184 a clean week adds nothing to the review" "it started a week: $(cat "$BB_CLEAN/weekly-line.stamp" 2>/dev/null)" ;;
esac

# No record of a session start: the review says the mod never started.
BB_NEVER="$WORK/bb-never"; mkdir -p "$BB_NEVER"
BB_NPROJ="$(mktemp -d "$WORK/bbnever.XXXXXX")"
bb_n1="$(bb_review "$BB_NEVER" "$BB_T" "$BB_NPROJ")"
holds "$bb_n1" "$BB_HEAD the mod never started here" \
  && check "#4184 with no record of a session start the review says the mod never started" ok \
  || check "#4184 with no record of a session start the review says the mod never started" "reason=${bb_n1:0:400}"

# A review whose reason could not be built did not carry the line, so it starts no week. The stand in
# python3 fails only the reason builder and hands every other call to the real one.
BB_LOST="$WORK/bb-lost"; bb_folder "$BB_LOST" error
BB_LPROJ="$(mktemp -d "$WORK/bblost.XXXXXX")"
BB_BIN="$WORK/bb-bin"; mkdir -p "$BB_BIN"
BB_PY="$(command -v python3)"
printf '#!/bin/bash\ncase "$1" in */review-reason.py) exit 1 ;; esac\nexec "%s" "$@"\n' "$BB_PY" > "$BB_BIN/python3"
chmod +x "$BB_BIN/python3"
bb_l1="$(reason_of "$(PATH="$BB_BIN:$PATH" CLAUDE_BIGGER_IS_BETTER_DIR="$BB_LOST" CLAUDE_BIGGER_IS_BETTER_NOW="$BB_T" run_review "$BB_LPROJ")")"
if holds "$bb_l1" "could not be built, so find the file yourself"; then
  holds "$bb_l1" "igger is better guard" \
    && check "#4184 a review whose reason could not be built carries no line and starts no week" "the fallback carried it: ${bb_l1:0:400}" \
    || { [ ! -e "$BB_LOST/weekly-line.stamp" ] \
           && check "#4184 a review whose reason could not be built carries no line and starts no week" ok \
           || check "#4184 a review whose reason could not be built carries no line and starts no week" "it started a week: $(cat "$BB_LOST/weekly-line.stamp" 2>/dev/null)"; }
else
  check "#4184 a review whose reason could not be built carries no line and starts no week" "the stand in python3 did not make the reason builder fail: ${bb_l1:0:300}"
fi
ac_cooldown_gone "$BB_LPROJ"
bb_l2="$(bb_review "$BB_LOST" "$(( BB_T + AC_DAY ))" "$BB_LPROJ")"
holds "$bb_l2" "$BB_HEAD 1 error of its own" \
  && check "#4184 and the next review that goes out still carries it" ok \
  || check "#4184 and the next review that goes out still carries it" "reason=${bb_l2:0:400}"

# A suite that names no folder never reaches the real records: with the spool pointed elsewhere and
# CLAUDE_BIGGER_IS_BETTER_DIR unset, nothing is said and nothing is written under HOME.
BB_HOME="$WORK/bb-home"; mkdir -p "$BB_HOME"
BB_UPROJ="$(mktemp -d "$WORK/bbunset.XXXXXX")"
bb_u1="$(reason_of "$(unset CLAUDE_BIGGER_IS_BETTER_DIR; HOME="$BB_HOME" CLAUDE_BIGGER_IS_BETTER_NOW="$BB_T" run_review "$BB_UPROJ")")"
case "$bb_u1" in
  "NO PAYLOAD AT ALL"|"PAYLOAD DOES NOT PARSE"*) check "#4184 with no records folder named, a suite's review says nothing of the guard" "the review itself did not go out: ${bb_u1:0:200}" ;;
  *"igger is better guard"*) check "#4184 with no records folder named, a suite's review says nothing of the guard" "reason=${bb_u1:0:400}" ;;
  *) [ ! -e "$BB_HOME/.claude-bigger-is-better" ] \
       && check "#4184 with no records folder named, a suite's review says nothing of the guard" ok \
       || check "#4184 with no records folder named, a suite's review says nothing of the guard" "it wrote $(ls -A "$BB_HOME/.claude-bigger-is-better" 2>/dev/null | tr '\n' ' ')" ;;
esac

# --- the hook stays quiet when nothing happened ---
# It fires on Stop, so a chat-only turn must not trigger a review. An absent
# transcript is the cheapest stand-in for "nothing to review".
out="$(printf '{"transcript_path":"/nonexistent/path.jsonl"}' | bash "$HOOK" 2>/dev/null)"
if [[ -z "$out" ]]; then
  pass=$((pass + 1))
else
  fail=$((fail + 1))
  echo "FAIL: a missing transcript should produce no output, got: $out"
fi

# ---------------------------------------------------------------------------
# A review that runs out of time says so at the next prompt, and its steps are timed (#4357).
# ---------------------------------------------------------------------------
# Claude Code stops waiting for this hook at its limit and shows nothing, so a turn end that started
# no review looks like one with nothing to file. The hook keeps a file while it runs
# (lib/review-timeout-marker.sh) and removes it when it ends inside its limit; one still there is a
# run that was stopped, which sync-stuck-notice.sh says at the next prompt.
. "$DIR/lib/hang-wait.sh"
. "$DIR/lib/review-timeout-marker.sh"
REAL_PY="$(command -v python3)"
# A python3 that stalls when it is asked to run the script STALL_ON names: one process, which writes
# its pid, sleeps STALL_SECONDS (bounded, so it ends by itself), then runs the real script.
mkdir -p "$WORK/stall-bin"
cat > "$WORK/stall.py" <<'PY'
import os, runpy, sys, time
target = os.environ.get("STALL_ON") or "\0"
if len(sys.argv) > 1 and sys.argv[1].endswith(target):
    with open(os.environ["STALL_PIDFILE"], "w") as fh:
        fh.write(str(os.getpid()))
    time.sleep(min(float(os.environ.get("STALL_SECONDS") or 1), 120))
if len(sys.argv) < 2 or sys.argv[1].startswith("-"):
    os.execv(os.environ["REAL_PY"], [os.environ["REAL_PY"]] + sys.argv[1:])
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
PY
printf '#!/usr/bin/env bash\nexec "$REAL_PY" "%s" "$@"\n' "$WORK/stall.py" > "$WORK/stall-bin/python3"
chmod +x "$WORK/stall-bin/python3"
export REAL_PY
timed_review() { # timed_review <project dir> <session id>: a review whose payload names its session
  printf '%s\n' "$1" >> "$REVIEWED"
  printf '{"session_id":"%s","transcript_path":"%s","stop_hook_active":false}' "$2" "$TRANSCRIPT" | \
    CLAUDE_PROJECT_DIR="$1" bash "$HOOK"
}
TIMING_LOG="${TMPDIR%/}/claude-issue-review-timing.log"

# A run that finishes inside its limit leaves no file for the next prompt, and logs its steps.
T_PROJ="$(mktemp -d "$WORK/timing.XXXXXX")"
rtm_path "s4357done"
rm -f "$TIMING_LOG"
timed_review "$T_PROJ" s4357done >/dev/null 2>&1
[ ! -e "$RTM_FILE" ] \
  && check "#4357 a review that finishes in time leaves nothing for the next prompt" ok \
  || check "#4357 a review that finishes in time leaves nothing for the next prompt" "left $(tr '\n' ' ' < "$RTM_FILE")"
t_line="$(grep 'session=s4357done' "$TIMING_LOG" 2>/dev/null | tail -n 1)"
for t_step in payload turn_worked spool_keys pending has_findings muted reason; do
  holds "$t_line" " $t_step=" \
    && check "#4357 the timing line names the $t_step step" ok \
    || check "#4357 the timing line names the $t_step step" "line=[$t_line]"
done
holds "$t_line" " end=blocked" \
  && check "#4357 the timing line says the review spoke" ok \
  || check "#4357 the timing line says the review spoke" "line=[$t_line]"

# A run stopped by SIGKILL in a step that stalls leaves the file, naming the step.
T_PIDFILE="$WORK/stall.pid"
t_stalled() { # t_stalled <session> <signal>: start a stalled review, stop it with <signal> in the stall
  local bg hook_pid
  rm -f "$T_PIDFILE"
  rtm_path "$1"
  rm -f "$RTM_FILE"
  PATH="$WORK/stall-bin:$PATH" STALL_ON=turn-worked.py STALL_SECONDS=60 STALL_PIDFILE="$T_PIDFILE" \
    timed_review "$T_PROJ" "$1" >/dev/null 2>&1 &
  bg=$!
  hang_wait '[ -s "$T_PIDFILE" ]'
  # The hook's own pid, as it wrote it into the file it keeps: $! is the subshell running the pipe.
  hook_pid="$(sed -n 's/^pid=//p' "$RTM_FILE" 2>/dev/null)"
  [ -n "$hook_pid" ] && kill "-$2" "$hook_pid" 2>/dev/null
  # bash defers a trap until the step it is waiting on ends, so the stall is ended too, by its pid.
  kill -KILL "$(cat "$T_PIDFILE" 2>/dev/null)" 2>/dev/null
  wait "$bg" 2>/dev/null
}
t_stalled s4357kill KILL
rtm_path s4357kill
t_left="$(cat "$RTM_FILE" 2>/dev/null)"
has_line "$t_left" "step=turn_worked" \
  && check "#4357 a review killed at its limit leaves a file naming the step it was in" ok \
  || check "#4357 a review killed at its limit leaves a file naming the step it was in" "file=[$t_left]"
rtm_take s4357kill "$(( $(date +%s) + 60 ))"
holds "$RTM_SAID" "still in its turn_worked step" \
  && check "#4357 and the next prompt's sentence names that step" ok \
  || check "#4357 and the next prompt's sentence names that step" "said=[$RTM_SAID]"
[ ! -e "$RTM_FILE" ] \
  && check "#4357 and taking it removes it, so it is said once" ok \
  || check "#4357 and taking it removes it, so it is said once" "still there"

t_stalled s4357term TERM
rtm_path s4357term
t_left="$(cat "$RTM_FILE" 2>/dev/null)"
has_line "$t_left" "state=killed" && has_line "$t_left" "step=turn_worked" \
  && check "#4357 a review stopped by SIGTERM leaves a file saying it was stopped, and where" ok \
  || check "#4357 a review stopped by SIGTERM leaves a file saying it was stopped, and where" "file=[$t_left]"

# A run that ends, but after its limit, also leaves it: its answer came too late to be used.
rtm_path s4357late
rm -f "$RTM_FILE"
PATH="$WORK/stall-bin:$PATH" STALL_ON=turn-worked.py STALL_SECONDS=2 STALL_PIDFILE="$WORK/stall.late.pid" \
  CLAUDE_ISSUE_REVIEW_LIMIT=1 timed_review "$T_PROJ" s4357late >/dev/null 2>&1
t_left="$(cat "$RTM_FILE" 2>/dev/null)"
has_line "$t_left" "state=late" \
  && check "#4357 a review that ends past its limit leaves a file saying so" ok \
  || check "#4357 a review that ends past its limit leaves a file saying so" "file=[$t_left]"
rm -f "$RTM_FILE"

# The limit the marker judges by is the one Claude Code is given.
. "$DIR/lib/settings-file.sh"
t_reg="$(python3 - "$(hook_settings_file "$DIR/..")" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for group in d.get("hooks", {}).get("Stop", []):
    for h in group.get("hooks", []):
        if h.get("command", "").endswith("/feature-issue-review.sh"):
            print(h.get("timeout"))
PY
)"
( unset CLAUDE_ISSUE_REVIEW_LIMIT; . "$DIR/lib/review-timeout-marker.sh"; [ "$t_reg" = "$RTM_LIMIT_SECONDS" ] ) \
  && check "#4357 the marker's limit is the limit settings.hooks.json registers" ok \
  || check "#4357 the marker's limit is the limit settings.hooks.json registers" "registered [$t_reg], marker judges by [$RTM_LIMIT_SECONDS]"

# The spool's keys are worked out once a run, not once for each of the reads that need them, since
# each record's folder is keyed through git and that cost grows with the folders records come from.
K_PROJ="$(mktemp -d "$WORK/keysonce.XXXXXX")"
mkdir -p "$WORK/git-count-bin"
REAL_GIT="$(command -v git)"
export REAL_GIT GIT_COUNT="$WORK/git-count.log"
printf '#!/usr/bin/env bash\nprintf "x\\n" >> "$GIT_COUNT"\nexec "$REAL_GIT" "$@"\n' > "$WORK/git-count-bin/git"
chmod +x "$WORK/git-count-bin/git"
k_n=10
for k_i in 1 2 3 4 5 6 7 8 9 10; do
  k_dir="$(mktemp -d "$WORK/elsewhere.XXXXXX")"
  printf '{"status":"found","findings":["a finding from folder %s"],"cwd":"%s","ts":"2026-12-03T00:00:00Z","agent":"x"}\n' "$k_i" "$k_dir" \
    >> "$CLAUDE_ISSUE_SPOOL_DIR/0000000000aa.jsonl"
done
: > "$GIT_COUNT"
PATH="$WORK/git-count-bin:$PATH" timed_review "$K_PROJ" s4357keys >/dev/null 2>&1
k_calls="$(grep -c . "$GIT_COUNT" 2>/dev/null || true)"
[ "${k_calls:-0}" -ge "$k_n" ] && [ "${k_calls:-0}" -lt $(( 2 * k_n )) ] \
  && check "#4357 a review keys each record's folder once, not once per read" ok \
  || check "#4357 a review keys each record's folder once, not once per read" "git ran ${k_calls:-0} times for $k_n folders"
rm -f "$CLAUDE_ISSUE_SPOOL_DIR/0000000000aa.jsonl"

# And the keys worked out once still reach every file the project's records sit in: a finding written
# from the project's folder under another key, as an agent's record is, is in the review's findings.
O_PROJ="$(mktemp -d "$WORK/otherkey.XXXXXX")"
O_MARK="a finding written from this project under another key"
printf '{"status":"found","findings":["%s"],"cwd":"%s","ts":"2026-12-03T00:00:00Z","agent":"x"}\n' "$O_MARK" "$O_PROJ" \
  > "$CLAUDE_ISSUE_SPOOL_DIR/0000000000bb.jsonl"
o_file="$(named_in "$(reason_of "$(timed_review "$O_PROJ" s4357other 2>/dev/null)")")"
grep -qF "$O_MARK" "$o_file" 2>/dev/null \
  && check "#4357 a review still shows a finding the project wrote under another key" ok \
  || check "#4357 a review still shows a finding the project wrote under another key" "file=[$o_file]"
rm -f "$CLAUDE_ISSUE_SPOOL_DIR/0000000000bb.jsonl"

# The exit trap never changes how the hook ends: a timing log too big to keep, whose trim cannot move
# its file into place, leaves the review's answer and the hook's exit status as they were.
L_PROJ="$(mktemp -d "$WORK/trim.XXXXXX")"
mkdir -p "$WORK/no-mv-bin"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/no-mv-bin/mv"
chmod +x "$WORK/no-mv-bin/mv"
python3 -c 'import sys; open(sys.argv[1], "w").write(("y" * 99 + "\n") * 6000)' "$TIMING_LOG"
l_out="$(PATH="$WORK/no-mv-bin:$PATH" timed_review "$L_PROJ" s4357trim 2>/dev/null)"; l_rc=$?
[ "$l_rc" -eq 0 ] && holds "$(reason_of "$l_out")" "END OF TURN ISSUE REVIEW" \
  && check "#4357 a timing log trim that cannot move its file leaves the hook's exit and answer as they were" ok \
  || check "#4357 a timing log trim that cannot move its file leaves the hook's exit and answer as they were" "exit=$l_rc out=${l_out:0:200}"
rm -f "$TIMING_LOG"

# The open issue lookup never takes more than the time the review has left. A limit no longer than the
# reserve leaves no time at all, so the review must start without asking gh, and nothing here waits.
D_PROJ="$(mktemp -d "$WORK/deadline.XXXXXX")"
bash "$DIR/lib/issue-spool.sh" note "$D_PROJ" "widget/cache.py keeps a stale entry after a rename" "test-suite" "$TRANSCRIPT" >/dev/null 2>&1
mkdir -p "$WORK/slow-gh-bin"
printf '#!/usr/bin/env bash\nprintf "asked\\n" >> "$SLOW_GH_ASKED"\nexec sleep 60\n' > "$WORK/slow-gh-bin/gh"
chmod +x "$WORK/slow-gh-bin/gh"
export SLOW_GH_ASKED="$WORK/slow-gh-asked.log"
: > "$SLOW_GH_ASKED"
d_slow="$(PATH="$WORK/slow-gh-bin:$PATH" CLAUDE_ISSUE_REVIEW_LIMIT=4 timed_review "$D_PROJ" s4357slow 2>/dev/null)"
[ ! -s "$SLOW_GH_ASKED" ] \
  && check "#4357 a review with no time left does not wait on gh for open issues" ok \
  || check "#4357 a review with no time left does not wait on gh for open issues" "gh was asked $(grep -c . "$SLOW_GH_ASKED") time(s)"
holds "$(reason_of "$d_slow")" "END OF TURN ISSUE REVIEW" \
  && check "#4357 and the review still starts" ok \
  || check "#4357 and the review still starts" "out=${d_slow:0:300}"
d_file="$(named_in "$(reason_of "$d_slow")")"
grep -q "OPEN ISSUES NOT READ.*ran out of time" "$d_file" 2>/dev/null \
  && check "#4357 and its findings say the open issues were not read, and why" ok \
  || check "#4357 and its findings say the open issues were not read, and why" "file=[$d_file]"
# The lookup on its own stops at the deadline it is handed, not at its own per call wait, and says so.
# The deadline is two seconds away, so this row takes about that long.
d_mo="$(printf '%s\n' 'FINDING (a, b): widget/cache.py keeps a stale entry after a rename' \
  | PATH="$WORK/slow-gh-bin:$PATH" CLAUDE_ISSUE_MATCH_DEADLINE=$(( $(date +%s) + 2 )) python3 "$DIR/lib/match-open-issues.py" "$D_PROJ" 2>/dev/null)"
holds "$d_mo" "the review ran out of time before gh could answer" \
  && check "#4357 the open issue lookup stops at the deadline it is handed, and says so" ok \
  || check "#4357 the open issue lookup stops at the deadline it is handed, and says so" "out=${d_mo:0:300}"

hs_review() {
  local proj="$1" sid="$2"
  shift 2
  printf '%s\n' "$proj" >> "$REVIEWED"
  printf '{"session_id":"%s","transcript_path":"%s","stop_hook_active":false}' "$sid" "$TRANSCRIPT" | \
    env -u CLAUDE_SUITE_RUN_ID -u CLAUDE_DETACHED_RUN -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_CHILD_SESSION \
      CLAUDE_PROJECT_DIR="$proj" "$@" bash "$HOOK"
}
hs_snap() { ( cd "$1" && find . | LC_ALL=C sort && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum 2>/dev/null ); }
. "$DIR/lib/hook-notice.sh"

HS_TEMP="$(mktemp -d "$TMPDIR/hs-headless.XXXXXX")"
bash "$RF_LIB" note "$HS_TEMP" "hs6159 a note waiting in a temp folder" "hs" "$TRANSCRIPT" >/dev/null 2>&1
hs_reason="$(reason_of "$(hs_review "$HS_TEMP" hs-headless CLAUDE_CODE_ENTRYPOINT=sdk-cli CLAUDE_CODE_CHILD_SESSION=1 2>/dev/null)")"
hs_file="$(named_in "$hs_reason")"
[ -n "$hs_file" ] && grep -q "hs6159 a note waiting in a temp folder" "$hs_file" 2>/dev/null \
  && check "#6159 a headless session in a temp folder, started from inside another, with no mark still gets its review" ok \
  || check "#6159 a headless session in a temp folder, started from inside another, with no mark still gets its review" "reason=${hs_reason:0:300}"

HS_MARKED="$(mktemp -d "$WORK/hs-marked.XXXXXX")"
HS_SPOOL="$WORK/hs-marked-spool"; mkdir -p "$HS_SPOOL"
CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" bash "$RF_LIB" note "$HS_MARKED" "hs6159 a note a marked session may not settle" "hs" "$TRANSCRIPT" >/dev/null 2>&1
hs_before="$(hs_snap "$HS_SPOOL")"
hs_one="$(hs_review "$HS_MARKED" hs-marked-1 CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" CLAUDE_DETACHED_RUN=1 CLAUDE_CODE_ENTRYPOINT=cli 2>/dev/null)"; hs_rc=$?
hs_why="$(hook_notice_verdict "$hs_one" 'CLAUDE_DETACHED_RUN.*reviews are off.*still pending')"
[ "$hs_rc" -eq 0 ] && [ -z "$hs_why" ] \
  && check "#6159 a marked session at a prompt is told that its reviews are off" ok \
  || check "#6159 a marked session at a prompt is told that its reviews are off" "rc=$hs_rc ${hs_why:-} out=${hs_one:0:300}"
holds "$hs_one" '"decision"' \
  && check "#6159 and that line asks for no review" "out=${hs_one:0:300}" \
  || check "#6159 and that line asks for no review" ok
hs_two="$(hs_review "$HS_MARKED" hs-marked-1 CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" CLAUDE_DETACHED_RUN=1 CLAUDE_CODE_ENTRYPOINT=cli 2>/dev/null)"; hs_rc=$?
[ "$hs_rc" -eq 0 ] && [ -n "$hs_one" ] && [ -z "$hs_two" ] \
  && check "#6159 it is told once: the session's second turn end says nothing" ok \
  || check "#6159 it is told once: the session's second turn end says nothing" "rc=$hs_rc first=${hs_one:0:120} second=${hs_two:0:300}"
hs_other="$(hs_review "$HS_MARKED" hs-marked-2 CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" CLAUDE_DETACHED_RUN=1 CLAUDE_CODE_ENTRYPOINT=cli 2>/dev/null)"
[ -z "$(hook_notice_verdict "$hs_other" 'CLAUDE_DETACHED_RUN')" ] \
  && check "#6159 another marked session at a prompt is told in its turn" ok \
  || check "#6159 another marked session at a prompt is told in its turn" "out=${hs_other:0:300}"
hs_job="$(hs_review "$HS_MARKED" hs-marked-job CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" CLAUDE_DETACHED_RUN=1 CLAUDE_CODE_ENTRYPOINT=sdk-cli 2>&1)"; hs_rc=$?
hs_bare="$(hs_review "$HS_MARKED" hs-marked-bare CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" CLAUDE_DETACHED_RUN=1 2>&1)"
[ "$hs_rc" -eq 0 ] && [ -z "$hs_job$hs_bare" ] \
  && check "#6159 a marked headless job is told nothing, since nobody reads it" ok \
  || check "#6159 a marked headless job is told nothing, since nobody reads it" "rc=$hs_rc sdk-cli=${hs_job:0:200} no entrypoint=${hs_bare:0:200}"
[ "$hs_before" = "$(hs_snap "$HS_SPOOL")" ] \
  && check "#6159 a marked session's turn ends leave the spool as it was" ok \
  || check "#6159 a marked session's turn ends leave the spool as it was" "$(diff <(printf '%s\n' "$hs_before") <(hs_snap "$HS_SPOOL") | head -6)"
mkdir -p "$WORK/hs-no-room"; chmod 500 "$WORK/hs-no-room"
hs_unkept="$(TMPDIR="$WORK/hs-no-room" hs_review "$HS_MARKED" hs-marked-3 CLAUDE_ISSUE_SPOOL_DIR="$HS_SPOOL" CLAUDE_DETACHED_RUN=1 CLAUDE_CODE_ENTRYPOINT=cli 2>/dev/null)"
chmod 700 "$WORK/hs-no-room"
[ -z "$(hook_notice_verdict "$hs_unkept" 'could not be recorded.*every turn')" ] \
  && check "#6159 where the line cannot be recorded as said, it says that it will repeat" ok \
  || check "#6159 where the line cannot be recorded as said, it says that it will repeat" "out=${hs_unkept:0:400}"

HS_HOME="$WORK/hs-home"; mkdir -p "$HS_HOME"
HS_PROJ="$(mktemp -d "$WORK/hs-suite.XXXXXX")"
HS_REAL="$HS_HOME/.claude-issue-spool"
hs_real() { env -u CLAUDE_SUITE_RUN_ID -u CLAUDE_DETACHED_RUN HOME="$HS_HOME" CLAUDE_ISSUE_SPOOL_DIR="" bash "$RF_LIB" "$@"; }
hs_real note "$HS_PROJ" "hs6159 a note in the spool a suite takes for the real one" "hs" "$TRANSCRIPT" >/dev/null 2>&1
HS_FILE="$(hs_real path "$HS_PROJ" "$TRANSCRIPT")"
printf '{%s,"cwd":"%s"}\n' "$RF_HELD" "$HS_PROJ" >> "$HS_FILE"
printf '{"ts":"2026-08-29T09:00:00Z","status":"error","agent":"subagent","error":"hs6159 a fault of its own kind","cwd":"%s"}\n' "$HS_PROJ" >> "$HS_FILE"
HS_COOLDOWN="${TMPDIR%/}/claude-feature-issue-review-$(printf '%s' "$HS_PROJ" | shasum | cut -c1-12).$(basename "$TRANSCRIPT" .jsonl).stamp"
HS_LEDGER="${TMPDIR%/}/claude-issue-findings-hs6159.seen"
printf 'issue-spool seen v1\n%s\n' "hs-live 0123456789ab" > "$HS_LEDGER"
mkdir -p "$HS_REAL/seen"
printf 'issue-spool seen v1\n%s\n' "hs-spent ba9876543210" > "$HS_REAL/seen/claude-issue-findings-hs6159-old.seen"
touch -t 202601010000 "$HS_REAL/seen/claude-issue-findings-hs6159-old.seen"
hs_before="$(hs_snap "$HS_REAL")"
hs_first="$(reason_of "$(hs_review "$HS_PROJ" hs-suite HOME="$HS_HOME" CLAUDE_ISSUE_SPOOL_DIR="" CLAUDE_SUITE_RUN_ID=suite-x 2>/dev/null)")"
hs_after="$(hs_snap "$HS_REAL")"
rm -f "$HS_LEDGER"
hs_refusal="$(grep -s "refusing to" "$(named_in "$hs_first")")"
[ -z "$hs_refusal" ] && ! holds "$hs_first" "refusing to" \
  && check "#6159 and neither the review nor the file it names repeats the refusal of the seen marks it may not keep or sweep" ok \
  || check "#6159 and neither the review nor the file it names repeats the refusal of the seen marks it may not keep or sweep" "reason=${hs_first:0:400} file=${hs_refusal:0:300}"
holds "$hs_first" "HARVEST UNREADABLE" && [ -n "$(named_in "$hs_first")" ] \
  && check "#6159 under a suite, a review of the real spool still shows what is waiting" ok \
  || check "#6159 under a suite, a review of the real spool still shows what is waiting" "reason=${hs_first:0:400}"
[ "$hs_before" = "$hs_after" ] \
  && check "#6159 and it files nothing there: the spool, the filed copies and the count's stamp are as they were" ok \
  || check "#6159 and it files nothing there: the spool, the filed copies and the count's stamp are as they were" "$(diff <(printf '%s\n' "$hs_before") <(printf '%s\n' "$hs_after") | head -6)"
printf '1' > "$HS_COOLDOWN"
hs_second="$(reason_of "$(hs_review "$HS_PROJ" hs-suite HOME="$HS_HOME" CLAUDE_ISSUE_SPOOL_DIR="" CLAUDE_SUITE_RUN_ID=suite-x 2>/dev/null)")"
hs_again="$(named_in "$hs_second")"
holds "$hs_second" "HARVEST UNREADABLE" && [ -n "$hs_again" ] && grep -q "hs6159 a fault of its own kind" "$hs_again" 2>/dev/null \
  && check "#6159 so the next review shows the same failures and the same count again, none read as filed" ok \
  || check "#6159 so the next review shows the same failures and the same count again, none read as filed" "reason=${hs_second:0:400} file=$(first_lines 8 "$hs_again")"
hs_lib_rc="$(grep -E '^ISSUE_SPOOL_HANDS_OFF_RC=[0-9]+$' "$RF_LIB" | cut -d= -f2)"
hs_hook_rc="$(grep -E '^SPOOL_HANDS_OFF_RC=[0-9]+$' "$HOOK" | cut -d= -f2)"
[ -n "$hs_lib_rc" ] && [ "$hs_lib_rc" = "$hs_hook_rc" ] \
  && check "#6159 the review reads a refused settle by the number the spool gives it" ok \
  || check "#6159 the review reads a refused settle by the number the spool gives it" "the spool gives [$hs_lib_rc], the review reads [$hs_hook_rc]"

# --- the hook is syntactically valid shell ---
if bash -n "$HOOK" 2>/dev/null; then
  pass=$((pass + 1))
else
  fail=$((fail + 1))
  echo "FAIL: the hook is not valid bash"
fi

# --- and nothing the hook wrote landed in the temp directory this suite was started with ---
# Every review above writes a findings file, a stamp and a cooldown stamp under $TMPDIR. Before
# claude-config#1019 this suite did not point TMPDIR at its own directory, so each run left them in
# the real one (52 stamps from throwaway projects on the personal MacBook on 2026-10-09). Asked of
# the files themselves, by each reviewed project's hash, rather than of the export (L322).
leaked="$(python3 - "$REAL_TMPDIR" "$REVIEWED" <<'PY'
import hashlib, os, sys
real = sys.argv[1]
with open(sys.argv[2], encoding="utf-8", errors="surrogateescape") as fh:
    projects = [ln.rstrip("\n") for ln in fh if ln.strip()]
hashes = {hashlib.sha1(p.encode("utf-8", "surrogateescape")).hexdigest()[:12] for p in projects}
try:
    names = os.listdir(real)
except OSError:
    names = []
print(" ".join(sorted(n for n in names if n.startswith("claude-") and any(h in n for h in hashes))))
PY
)"
reviews_run="$(grep -c . "$REVIEWED" 2>/dev/null || true)"
[ "${reviews_run:-0}" -gt 0 ] && [ -z "$leaked" ] \
  && check "#1019 the suite leaves nothing in the temp directory it was started with" ok \
  || check "#1019 the suite leaves nothing in the temp directory it was started with" "reviews=${reviews_run:-0} leaked: ${leaked:0:400}"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
