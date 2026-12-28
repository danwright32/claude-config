#!/usr/bin/env bash
# Tests for durable-lesson-check.sh (PostToolUse Bash hook).
# Run: ./test-durable-lesson-check.sh   Exits nonzero on any failure.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/durable-lesson-check.sh"
PASS=0
FAIL=0

payload() { printf '{"tool_input":{"command":%s}}' "$(printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"; }

run_hook() {
  # $1 payload json, $2 TMPDIR to use, remaining args are extra env VAR=val pairs
  local p="$1" tmp="$2"; shift 2
  printf '%s' "$p" | env -u CLAUDE_DETACHED_RUN TMPDIR="$tmp" CLAUDE_PROJECT_DIR="/fake/project" "$@" "$HOOK" 2>/dev/null
}

check() {
  # $1 description, $2 expected (fires|silent), $3 actual output
  local desc="$1" expected="$2" out="$3"
  local got="silent"
  printf '%s' "$out" | grep -q '"decision":"block"' && got="fires"
  if [ "$got" = "$expected" ]; then
    PASS=$((PASS+1)); echo "PASS: $desc"
  else
    FAIL=$((FAIL+1)); echo "FAIL: $desc (expected $expected, got $got)"
  fi
}

if [ ! -x "$HOOK" ]; then
  echo "FAIL: hook not found or not executable at $HOOK"
  exit 1
fi

# 1. Fires on a plain gh issue create command.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create --title "Bug in scout" --body "text"')" "$T")
check "fires on plain gh issue create" fires "$out"

# 2. Fires when the create is a later segment of a chain.
T=$(mktemp -d)
out=$(run_hook "$(payload 'git add -A && gh issue create -t "t" -b "b"')" "$T")
check "fires on chained segment" fires "$out"

# 2b. gh takes the subcommand's flags in front of it, and rtk, env or sudo can stand in front of gh
# (claude-config#1188): each is the same create.
for c in 'gh -R o/x issue create -t "t" -b "b"' 'gh issue -R o/x create -t "t" -b "b"' \
         'gh --repo=o/x issue create -t "t"' 'rtk gh issue create -t "t"' 'env GH_TOKEN=x gh issue create -t "t"' \
         'sudo gh issue --repo o/x create -t "t"'; do
  T=$(mktemp -d)
  out=$(run_hook "$(payload "$c")" "$T")
  check "#1188 fires on: $c" fires "$out"
done
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh -R o/x issue create --help')" "$T")
check "#1188 silent on --help behind a flag in front" silent "$out"

# 3. Silent when the command merely mentions gh issue create in a payload.
T=$(mktemp -d)
out=$(run_hook "$(payload 'echo "run gh issue create later"')" "$T")
check "silent on payload mention" silent "$out"

# 4. Silent on gh issue list or other gh issue subcommands.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue list --state all')" "$T")
check "silent on gh issue list" silent "$out"

# 5. Silent when CLAUDE_DETACHED_RUN is set.
T=$(mktemp -d)
out=$(printf '%s' "$(payload 'gh issue create -t x')" | env TMPDIR="$T" CLAUDE_PROJECT_DIR="/fake/project" CLAUDE_DETACHED_RUN=1 "$HOOK" 2>/dev/null)
check "silent on detached run" silent "$out"

# 6. Silent with the documented SKIP_LESSON_CHECK=1 inline override.
T=$(mktemp -d)
out=$(run_hook "$(payload 'SKIP_LESSON_CHECK=1 gh issue create -t x')" "$T")
check "silent on SKIP_LESSON_CHECK=1" silent "$out"

# 7. Cooldown: a second create in the same window is silent (batch evaluates once).
T=$(mktemp -d)
out1=$(run_hook "$(payload 'gh issue create -t first')" "$T")
out2=$(run_hook "$(payload 'gh issue create -t second')" "$T")
check "first create in window fires" fires "$out1"
check "second create in window is silent" silent "$out2"

# 7a. The window belongs to the session that filed (claude-config#4690): another session filing in
# the same project inside it still gets its own check, and the first session's window still holds.
session_payload() { # session_payload <session id> <command>
  printf '{"session_id":"%s","tool_input":{"command":%s}}' "$1" "$(printf '%s' "$2" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"
}
T=$(mktemp -d)
out1=$(run_hook "$(session_payload sess-one 'gh issue create -t first')" "$T")
out2=$(run_hook "$(session_payload sess-two 'gh issue create -t second')" "$T")
out3=$(run_hook "$(session_payload sess-one 'gh issue create -t third')" "$T")
check "#4690 one session's create in a project fires" fires "$out1"
check "#4690 another session's create in the same project inside that window still fires" fires "$out2"
check "#4690 the first session's next create inside its own window is silent" silent "$out3"

# 7b. A help invocation creates nothing, so there is no issue to draw a lesson from.
# This fired twice on 2026-07-29 for `gh issue create --help`.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create --help')" "$T")
check "silent on --help" silent "$out"
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -h')" "$T")
check "silent on -h" silent "$out"

# 7c. The override belongs to the command it prefixes, not to the whole call. Reading
# it across every segment lets a real create go unexamined.
T=$(mktemp -d)
out=$(run_hook "$(payload 'SKIP_LESSON_CHECK=1 gh issue create -t skipped && gh issue create -t "real one" -b b')" "$T")
check "override on one segment does not cover a later create" fires "$out"
T=$(mktemp -d)
out=$(run_hook "$(payload 'SKIP_LESSON_CHECK=1 gh issue create -t skipped
gh issue create -t "real one" -b b')" "$T")
check "override on line 1 does not cover a create on line 2" fires "$out"

# 7d. A create on a later LINE of a multi-line command is still a create.
T=$(mktemp -d)
out=$(run_hook "$(payload 'echo preparing
gh issue create -t "on line two" -b b')" "$T")
check "fires on a create on a later line" fires "$out"

# 8. Fails quiet (exit 0, no output) on malformed payload.
T=$(mktemp -d)
out=$(printf 'not json at all' | env TMPDIR="$T" CLAUDE_PROJECT_DIR="/fake/project" "$HOOK" 2>/dev/null); rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then
  PASS=$((PASS+1)); echo "PASS: malformed payload fails quiet"
else
  FAIL=$((FAIL+1)); echo "FAIL: malformed payload (rc=$rc, out=${out:0:60})"
fi

# 9. The fired instruction names the lessons file and requires approval before editing it.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -t x -b y')" "$T")
if printf '%s' "$out" | grep -q 'LESSONS.md' && printf '%s' "$out" | grep -qi 'approval'; then
  PASS=$((PASS+1)); echo "PASS: instruction references LESSONS.md and approval"
else
  FAIL=$((FAIL+1)); echo "FAIL: instruction missing LESSONS.md or approval requirement"
fi

# THE SHORT FORM. A lesson's rule sentence runs long because it carries the condition that makes
# it apply, and the lessons index renders one line per lesson, the line a session loads for a lesson in the core,
# where the platform warns past 150,000 characters (L429). About three quarters of the existing
# rules are too long for the cap, so a lesson written without a short form is the normal case, not
# the edge one. This instruction is the only thing that puts one there at the moment of writing;
# the send refuses to publish an over-cap lessons file, which is the guard behind it, because a
# rule that lives only in a prompt is a hope (L27).
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -t x -b y')" "$T")
case "$out" in *'SHORT:'*) _has_short=1 ;; *) _has_short=0 ;; esac
if [ "$_has_short" = 1 ]; then
  PASS=$((PASS+1)); echo "PASS: instruction asks for a SHORT form on a rule too long for the index"
else
  FAIL=$((FAIL+1)); echo "FAIL: instruction says nothing about a SHORT form, so a new lesson arrives over the index cap and the send holds the whole lessons file back"
fi

# AND THE NUMBER IN IT IS THE REAL ONE. The instruction quotes the cap so a writer knows roughly
# what length to aim at, which makes it a SECOND copy of a number that already lives in
# test-rule-file-budget.sh. A document kept in step by a check on one token leaves the sentence
# beside it unverified, and the passing check makes that sentence MORE trusted rather than less
# (L210), so the quoted figure is compared against the cap itself.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -t x -b y')" "$T")
budget="$(dirname "${BASH_SOURCE[0]}")/test-rule-file-budget.sh"
realcap="$(awk -F= '/^ENTRY_CAP=[0-9]+$/ { print $2; exit }' "$budget" 2>/dev/null)"
if [ -z "$realcap" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read ENTRY_CAP from $budget, so the figure quoted in the instruction was compared against nothing"
elif case "$out" in *"$realcap characters today"*) true ;; *) false ;; esac; then
  PASS=$((PASS+1)); echo "PASS: the cap quoted in the instruction is the one the budget suite enforces ($realcap)"
else
  FAIL=$((FAIL+1)); echo "FAIL: the instruction quotes a different cap than the $realcap the budget suite enforces, so a lesson written to it is refused by the send"
fi

# WHERE IT APPLIES. Every new lesson becomes a sweep issue in every digest repo, so Dan is told at
# the picker which of those projects Claude judges it likely to bite, read from the live digest
# lists rather than a list written here (L41). Information only: the fan out still files everywhere.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -t x -b y')" "$T")
case "$out" in *'repo-digest'*'repos.json'*'repos-weekly.json'*) _has_lists=1 ;; *) _has_lists=0 ;; esac
case "$out" in *'Likely applies to'*) _has_applies=1 ;; *) _has_applies=0 ;; esac
if [ "$_has_lists" = 1 ] && [ "$_has_applies" = 1 ]; then
  PASS=$((PASS+1)); echo "PASS: instruction asks for the projects the lesson likely applies to, from the digest lists"
else
  FAIL=$((FAIL+1)); echo "FAIL: instruction does not ask which digest projects the lesson likely applies to (lists=$_has_lists applies=$_has_applies)"
fi

# THE PICKER CARRIES WHAT ASK BEFORE SAVING READS (#867). Dan's answer to add the lesson approves
# the write that adds it, so he is not asked For good about it a second time. Ask before saving
# recognises the picker by its metadata source and the rule it carries, and reads back its own add
# answer, so the instruction must name all three exactly as the mod defines them, read from the mod
# rather than copied here (L41).
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -t x -b y')" "$T")
rules="$(dirname "${BASH_SOURCE[0]}")/../mods/ask-before-saving/hooks/rules.ts"
src="$(sed -n "s/^export const LESSON_SOURCE = '\(.*\)'$/\1/p" "$rules" 2>/dev/null)"
add="$(sed -n "s/^export const LESSON_ADD = '\(.*\)'$/\1/p" "$rules" 2>/dev/null)"
reason="$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["reason"])' 2>/dev/null)"
if [ -z "$src" ] || [ -z "$add" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read LESSON_SOURCE and LESSON_ADD from $rules, so the picker's wording was compared against nothing"
else
  missing=""
  case "$reason" in *"\"source\": \"$src\""*) ;; *) missing="$missing source:$src" ;; esac
  case "$reason" in *'"rule": '*) ;; *) missing="$missing rule" ;; esac
  case "$reason" in *"$add"*) ;; *) missing="$missing answer:$add" ;; esac
  if [ -z "$missing" ]; then
    PASS=$((PASS+1)); echo "PASS: the picker instruction carries the source, rule and answer ask before saving reads"
  else
    FAIL=$((FAIL+1)); echo "FAIL: the picker instruction lacks what ask before saving reads (${missing# }), so Dan is asked For good a second time"
  fi
fi

# ONE PROVENANCE WORDING (#867). The mod accepts an approved entry only with its provenance shaped as
# (repo#issue, YYYY-MM-DD), so every mention of provenance in the instruction carries that shape; a
# second wording without the date reads as permission to leave it out.
loose="$(printf '%s' "$reason" | grep -o 'provenance[^.]*' | grep -v 'repo#issue, YYYY-MM-DD' | grep 'repo#issue')"
if [ -z "$loose" ]; then
  PASS=$((PASS+1)); echo "PASS: every provenance in the instruction carries the shape the mod accepts"
else
  FAIL=$((FAIL+1)); echo "FAIL: the instruction names a provenance without the date the mod requires: $loose"
fi

# AND THE MOD HOLDS AN APPROVED SHORT LINE TO THE SAME CAP (#867). Ask before saving lets an approved
# lesson's SHORT line through only within the index cap, so its MAX_SHORT is that cap, compared here
# rather than trusted as a copy (L41).
maxshort="$(sed -n 's/^export const MAX_SHORT = \([0-9][0-9]*\)$/\1/p' "$rules" 2>/dev/null)"
if [ -n "$realcap" ] && [ "$maxshort" = "$realcap" ]; then
  PASS=$((PASS+1)); echo "PASS: ask before saving holds an approved SHORT line to the budget suite's cap ($realcap)"
else
  FAIL=$((FAIL+1)); echo "FAIL: ask before saving's MAX_SHORT (${maxshort:-unread}) is not the budget suite's ENTRY_CAP (${realcap:-unread}), so an approved lesson can pass the mod and be refused by the send"
fi

# THE RUNGS BEFORE A WRITTEN LESSON (claude-config#3245). A correction is cheapest where a miss
# cannot happen at all, so before proposing prose the check asks, in order, whether the code can be
# shaped so the mistake cannot be written, whether a static check can catch it, and whether running
# the thing shows it. The proposal states the rung it reached and why the ones above do not fit, and
# the entry carries the line the lessons file accepts for it: CHECK: or NO CHECK:.
T=$(mktemp -d)
out=$(run_hook "$(payload 'gh issue create -t x -b y')" "$T")
reason="$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["reason"])' 2>/dev/null)"
rung_missing=""
case "$reason" in *'shape the code'*) ;; *) rung_missing="$rung_missing code" ;; esac
case "$reason" in *'static check'*) ;; *) rung_missing="$rung_missing static" ;; esac
case "$reason" in *'verification'*) ;; *) rung_missing="$rung_missing verification" ;; esac
case "$reason" in *'which rung'*'why the rungs above it do not fit'*) ;; *) rung_missing="$rung_missing statement" ;; esac
case "$reason" in *'CHECK: <path> (full)'*'NO CHECK: <why'*) ;; *) rung_missing="$rung_missing lines" ;; esac
if [ -z "$rung_missing" ]; then
  PASS=$((PASS+1)); echo "PASS: the proposal asks the three rungs, states its rung, and names the check line's two shapes"
else
  FAIL=$((FAIL+1)); echo "FAIL: the proposal instruction lacks:$rung_missing (claude-config#3245)"
fi
# The code rung comes before the static rung, and that before verification, because the order IS
# the rule: the cheapest place a miss cannot happen is asked first.
_c="${reason%%shape the code*}"; _s="${reason%%static check*}"; _v="${reason%%verification*}"
if [ "${#_c}" -lt "${#_s}" ] && [ "${#_s}" -lt "${#_v}" ]; then
  PASS=$((PASS+1)); echo "PASS: the rungs are asked cheapest first"
else
  FAIL=$((FAIL+1)); echo "FAIL: the rungs are not asked in the order code, static check, verification"
fi

# AND THE PICKER CARRIES THE CHECK LINE AS ASK BEFORE SAVING READS IT (claude-config#3245; Dan,
# 2026-11-19: "Yes, cover the check line"). His one answer to add the lesson covers the check line
# only when the picker's metadata carries it under the mod's own key and the question shows it to him
# on a line of its own, so the instruction must say both, the key read from the mod (L41). Without
# them the entry's check line is asked about a second time.
checkkey="$(sed -n "s/^export const LESSON_CHECK_KEY = '\(.*\)'$/\1/p" "$rules" 2>/dev/null)"
if [ -z "$checkkey" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read LESSON_CHECK_KEY from $rules, so the picker's check line metadata was compared against nothing"
else
  ck_missing=""
  case "$reason" in *"\"$checkkey\": \"<the check line, word for word>\""*) ;; *) ck_missing="$ck_missing metadata:$checkkey" ;; esac
  case "$reason" in *'on a line of its own'*) ;; *) ck_missing="$ck_missing own-line" ;; esac
  case "$reason" in *'its check line as approved and its SHORT line'*) ;; *) ck_missing="$ck_missing entry-order" ;; esac
  if [ -z "$ck_missing" ]; then
    PASS=$((PASS+1)); echo "PASS: the picker instruction carries the check line as ask before saving reads it"
  else
    FAIL=$((FAIL+1)); echo "FAIL: the picker instruction lacks what ask before saving reads for the check line (${ck_missing# }), so Dan is asked For good about it a second time"
  fi
fi

# AND THE SESSION IS TOLD THE LINE'S LIMITS AND ITS ONE PLACE, AS ASK BEFORE SAVING HOLDS THEM
# (security review of claude-config#3245). His answer covers a check line only when it is plain
# ASCII within the mod's cap, and only in one place in the entry, so a session told neither writes a
# line the picker refuses or puts an approved one where it is asked about again. The cap is read from
# the mod (L41), and the place is held in the mod's own words to Claude as well as in this hook's,
# so the instruction, the approval's telling and the approval name one position.
maxcheck="$(sed -n 's/^export const MAX_CHECK = \([0-9][0-9]*\)$/\1/p' "$rules" 2>/dev/null)"
register="$(dirname "${BASH_SOURCE[0]}")/../mods/ask-before-saving/hooks/register.ts"
if [ -z "$maxcheck" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read MAX_CHECK from $rules, so the check line's limits in the instruction were compared against nothing"
else
  lim_missing=""
  case "$reason" in *'on one line of plain ASCII'*) ;; *) lim_missing="$lim_missing ascii" ;; esac
  case "$reason" in *"at most $maxcheck characters"*) ;; *) lim_missing="$lim_missing cap:$maxcheck" ;; esac
  case "$reason" in *'the check line just before the SHORT line, or last when the entry needs no SHORT line'*) ;; *) lim_missing="$lim_missing place" ;; esac
  grep -Fq 'just before the SHORT line (last, when the entry has none)' "$register" 2>/dev/null || lim_missing="$lim_missing place-as-the-mod-tells-it"
  if [ -z "$lim_missing" ]; then
    PASS=$((PASS+1)); echo "PASS: the instruction gives the check line's limits (plain ASCII, $maxcheck characters) and its one place, as ask before saving holds them"
  else
    FAIL=$((FAIL+1)); echo "FAIL: the instruction and ask before saving disagree about the check line (${lim_missing# }), so a session writes a line the picker refuses or puts it where it is asked about again"
  fi
fi

# AND THE PICKER CARRIES THE SHORT LINE AS ASK BEFORE SAVING READS IT (claude-config#3320). The SHORT
# line is what the lessons index carries into every session, and it was the one part of a lesson Dan
# never read: the picker did not show it, and an entry went through under his answer with a SHORT
# line that said something else. The mod now refuses a lesson picker whose rule is too long for the
# index line and brings no SHORT line, and holds the entry to the line he read. So the instruction
# must have the session write the short form BEFORE it asks, state it on a line of its own, and carry
# it under the mod's own key within the mod's own cap, each read from the mod (L41), and the mod's
# telling to Claude and this hook's must name the same line. Without them the picker refuses the
# lesson, or the entry's SHORT line is asked about a second time.
shortkey="$(sed -n "s/^export const LESSON_SHORT_KEY = '\(.*\)'$/\1/p" "$rules" 2>/dev/null)"
shortprefix="$(sed -n "s/^export const MAX_SHORT_TEXT = MAX_SHORT - '\(.*\)'\.length$/\1/p" "$rules" 2>/dev/null)"
if [ -z "$shortkey" ] || [ -z "$shortprefix" ] || [ -z "$maxshort" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read LESSON_SHORT_KEY (${shortkey:-unread}), MAX_SHORT_TEXT's prefix (${shortprefix:-unread}) or MAX_SHORT (${maxshort:-unread}) from $rules, so the SHORT line's wording in the instruction was compared against nothing"
else
  shorttext=$(( maxshort - ${#shortprefix} ))
  sh_missing=""
  case "$reason" in *"\"$shortkey\": \"<the SHORT line, word for word>\""*) ;; *) sh_missing="$sh_missing metadata:$shortkey" ;; esac
  case "$reason" in *'then the SHORT line word for word on a line of its own'*) ;; *) sh_missing="$sh_missing own-line" ;; esac
  case "$reason" in *"its text after 'SHORT: ' at most $shorttext characters"*) ;; *) sh_missing="$sh_missing cap:$shorttext" ;; esac
  case "$reason" in *"unless the rule you wrote is at most $shorttext characters"*) ;; *) sh_missing="$sh_missing needed-when:$shorttext" ;; esac
  case "$reason" in *'its check line as approved and its SHORT line as approved'*) ;; *) sh_missing="$sh_missing entry" ;; esac
  case "$reason" in *'a SHORT line added where he was shown none'*) ;; *) sh_missing="$sh_missing added-afterwards" ;; esac
  # Written before he is asked: the short form's sentence stands before the one that appends the entry.
  _w="${reason%%WRITE THE SHORT FORM BEFORE YOU ASK*}"; _a="${reason%%Only on Dan?s approval append it*}"
  { [ "${#_w}" -lt "${#reason}" ] && [ "${#_a}" -lt "${#reason}" ] && [ "${#_w}" -lt "${#_a}" ]; } || sh_missing="$sh_missing written-before-asking"
  { grep -Fq 'its SHORT line ${exactly}, ' "$register" && grep -Fq "'exactly as he read it'" "$register"; } 2>/dev/null || sh_missing="$sh_missing line-as-the-mod-tells-it"
  if [ -z "$sh_missing" ]; then
    PASS=$((PASS+1)); echo "PASS: the picker instruction carries the SHORT line as ask before saving reads it (key $shortkey, $shorttext characters, written before asking)"
  else
    FAIL=$((FAIL+1)); echo "FAIL: the picker instruction lacks what ask before saving reads for the SHORT line (${sh_missing# }), so the picker refuses the lesson or Dan is asked about its SHORT line a second time"
  fi
fi

# AND THE SESSION IS TOLD THE SHAPE AND THE PLACE THE MOD TAKES THE ENTRY IN (independent review of
# claude-config#3320). The review found four ways an approved lesson reached the index as something
# Dan had not read, and the mod now refuses each: an entry with no SHORT line whose bold is not the
# whole rule (the index renders the bold); an entry put inside another entry (it takes that entry's
# SHORT line); a line that fits the cap in characters and not in bytes (the send refuses it); and
# any Edit or Write of an entry under a For good, which no longer covers one. A session that is not
# told these writes an entry the mod refuses, so the instruction must say each, and the words the
# mod itself tells Claude after the answer, and in its refusal, must say the same (L270: one telling
# that breaks the rule outweighs the other). Each phrase is looked for in the mod's source as well,
# so the check fails when either side stops saying it.
rv_missing=""
case "$reason" in *"set the whole rule in bold and nothing else, '- **L<number>. <the rule>**'"*) ;; *) rv_missing="$rv_missing hook:whole-rule-in-bold" ;; esac
case "$reason" in *'Add it whole at an entry boundary, never inside another entry'*) ;; *) rv_missing="$rv_missing hook:entry-boundary" ;; esac
case "$reason" in *"with another entry's first line, a section heading or the end of the file as the next line that is not blank"*) ;; *) rv_missing="$rv_missing hook:what-follows" ;; esac
case "$reason" in *'Length is counted as the index counts it, in bytes'*) ;; *) rv_missing="$rv_missing hook:bytes" ;; esac
case "$reason" in *'one set in bold, in a list or in a quote included'*) ;; *) rv_missing="$rv_missing hook:drawn-short-lines" ;; esac
case "$reason" in *'any other Edit or Write that adds or changes an entry in that file is refused, with no For good offered, and sent back to this picker'*) ;; *) rv_missing="$rv_missing hook:picker-only" ;; esac
# Nothing in the instruction still says the old route exists.
case "$reason" in *'is asked about again'*|*'not asked For good about any of them a second time'*) rv_missing="$rv_missing hook:still-says-asked-again" ;; esac
grep -Fq 'set the whole rule in bold and nothing else, "- **L<number>. <the rule>**"' "$register" 2>/dev/null || rv_missing="$rv_missing mod:whole-rule-in-bold"
grep -Fq 'Put it at an entry boundary, never inside another entry' "$register" 2>/dev/null || rv_missing="$rv_missing mod:entry-boundary"
grep -Fq 'export const wholeRuleInBold' "$rules" 2>/dev/null || rv_missing="$rv_missing mod:wholeRuleInBold"
grep -Fq 'export const boundaryFault' "$rules" 2>/dev/null || rv_missing="$rv_missing mod:boundaryFault"
grep -Fq 'export const indexLength' "$rules" 2>/dev/null || rv_missing="$rv_missing mod:indexLength"
grep -Fq 'export const readsAsShort' "$rules" 2>/dev/null || rv_missing="$rv_missing mod:readsAsShort"
grep -Fq 'so he approves it only in the lesson picker' "$rules" 2>/dev/null || rv_missing="$rv_missing mod:picker-only"
if [ -z "$rv_missing" ]; then
  PASS=$((PASS+1)); echo "PASS: the picker instruction names the entry's shape and place as ask before saving takes them (whole rule in bold, entry boundary, bytes, drawn SHORT lines, this picker only)"
else
  FAIL=$((FAIL+1)); echo "FAIL: the picker instruction and ask before saving disagree about the entry (${rv_missing# }), so a session writes an entry the mod refuses, or is told a route that no longer exists"
fi

# AND THE SESSION IS TOLD WHAT THE PICKER REFUSES IN THE RULE AND THE QUESTION (security review of
# claude-config#3295: the instruction said nothing of those limits, so the first refusal was how a
# session learned them, and no test held the question's cap to it). The three numbers are read from
# the mod (L41), and each kind of refusal is named. Since claude-config#3321 they are mod-kit's, in
# the one check every guard's picker is held to (hooks/shown.ts), so they are read from there.
shown="$(dirname "${BASH_SOURCE[0]}")/../mods/mod-kit/hooks/shown.ts"
maxquestion="$(sed -n 's/^export const MAX_QUESTION = \([0-9][0-9]*\)$/\1/p' "$shown" 2>/dev/null)"
maxrows="$(sed -n 's/^export const MAX_QUESTION_ROWS = \([0-9][0-9]*\)$/\1/p' "$shown" 2>/dev/null)"
columns="$(sed -n 's/^export const QUESTION_COLUMNS = \([0-9][0-9]*\)$/\1/p' "$shown" 2>/dev/null)"
if [ -z "$maxquestion" ] || [ -z "$maxrows" ] || [ -z "$columns" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read MAX_QUESTION (${maxquestion:-unread}), MAX_QUESTION_ROWS (${maxrows:-unread}) or QUESTION_COLUMNS (${columns:-unread}) from $shown, so the question's limits in the instruction were compared against nothing"
else
  q_missing=""
  case "$reason" in *"at most $maxrows rows at $columns columns and $maxquestion UTF-16 code units"*) ;; *) q_missing="$q_missing size:$maxrows/$columns/$maxquestion" ;; esac
  case "$reason" in *'never two blank lines running'*) ;; *) q_missing="$q_missing blank-lines" ;; esac
  case "$reason" in *'no character he cannot see'*) ;; *) q_missing="$q_missing unseen" ;; esac
  case "$reason" in *'no markup outside backticks'*) ;; *) q_missing="$q_missing markup" ;; esac
  case "$reason" in *'write code inside backticks on one line'*) ;; *) q_missing="$q_missing backticks" ;; esac
  if [ -z "$q_missing" ]; then
    PASS=$((PASS+1)); echo "PASS: the instruction gives what the picker refuses in a rule and a question ($maxrows rows at $columns columns, $maxquestion code units, blank lines, unseen characters, markup), as ask before saving holds it"
  else
    FAIL=$((FAIL+1)); echo "FAIL: the instruction and ask before saving disagree about the rule and the question (${q_missing# }), so a session learns a limit only by being refused"
  fi
fi

# AND THE MORNING PICKERS ASK THE SAME WAY (claude-config#3245). Scope modes offers the lessons
# proposed overnight through this same picker and points at this hook's steps by NUMBER, so adding
# the rungs step moved the step it named. Held here from both sides: the steps it names are the ones
# this hook has, and its picker carries the check line under the mod's key.
wake="$(dirname "${BASH_SOURCE[0]}")/../mods/scope-modes/hooks/wake.ts"
wake_text="$(cat "$wake" 2>/dev/null)"
if [ -z "$wake_text" ]; then
  FAIL=$((FAIL+1)); echo "FAIL: could not read $wake, so the morning lesson picker's wording was compared against nothing"
else
  wk_missing=""
  case "$wake_text" in *'as steps 3 to 5 of ~/.claude/hooks/durable-lesson-check.sh describe'*) ;; *) wk_missing="$wk_missing steps-named" ;; esac
  case "$reason" in *'Step 3, dedupe'*'Step 4, ask the rungs'*'Step 5, propose'*) ;; *) wk_missing="$wk_missing steps-here" ;; esac
  case "$reason" in *'Step 6'*) wk_missing="$wk_missing a-sixth-step" ;; esac
  case "$wake_text" in *"\"${checkkey:-unread}\":\"<the check line, word for word>\""*) ;; *) wk_missing="$wk_missing metadata:${checkkey:-unread}" ;; esac
  # And the SHORT line under the mod's key (claude-config#3320), or the lesson picker refuses every
  # lesson offered in the morning whose rule is too long for the index line.
  case "$wake_text" in *"\"${shortkey:-unread}\":\"<the SHORT line, word for word>\""*) ;; *) wk_missing="$wk_missing metadata:${shortkey:-unread}" ;; esac
  if [ -z "$wk_missing" ]; then
    PASS=$((PASS+1)); echo "PASS: the morning lesson picker names this hook's dedupe, rungs and propose steps and carries the check line and the SHORT line"
  else
    FAIL=$((FAIL+1)); echo "FAIL: the morning lesson picker in scope-modes/hooks/wake.ts and this hook disagree (${wk_missing# }), so a lesson proposed overnight is offered with no check line, with no SHORT line or by a step that moved"
  fi
fi

echo "----"
echo "passed $PASS, failed $FAIL"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
