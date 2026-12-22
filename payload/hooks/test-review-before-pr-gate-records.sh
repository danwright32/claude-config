#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh, sections 4 to 4d: a record the gate cannot read refuses in
# its own words; which record is the session's, told from the payload; a gh pr create that opens
# nothing; the ledger each refusal leaves a line in; and the gate's own time (claude-config#4358,
# #4585, #4715).
#
# A fake claude and a fake gh stand in for the real ones, and every transcript is one this suite
# writes in the shapes measured from real session records (the measurement is in the gate's
# header), so nothing here reaches the network, Dan's reviews or a real session's record.
#
# The gate's checks are spread over six suites, each a run of its sections in their order, so that
# none is a long pole held against run-all-tests.sh's cost ceiling (L315, claude-config#3575,
# #5630). Each section keeps its number, so "section N" in a comment names the section of that
# number in whichever suite holds it. The world they run the gate in (the fake claude and gh, the
# clock and sleep, the repository, the transcripts, the counters, fire and reset_state) is
# lib/review-before-pr-gate-harness.sh, the one place every one of them takes it from.
#
# A receive runs a suite when it names a file the receive changed, so each of the six names the
# gate and what it and that world read: hooks/review-before-pr-gate.sh,
# hooks/lib/ai-review-common.sh, hooks/lib/brace-pair.sh, hooks/lib/drafts_until_turn.py,
# hooks/lib/gate-budget.sh, hooks/lib/hook-notice.sh, hooks/lib/merge-target.sh,
# hooks/lib/merge-when-ready.sh, hooks/lib/pr-opening-check.sh, hooks/lib/pr-opening.sh,
# hooks/lib/pr-review.sh, hooks/lib/review-agents.py, hooks/lib/session_record.py,
# hooks/lib/shell-words.py, hooks/lib/hang-wait.sh, hooks/lib/fifo-gate.sh,
# hooks/lib/fake-claude-stream.py, hooks/lib/review-runners-done.sh, hooks/pr-review-push-gate.sh
# and .claude/drafts-until-turn.json. These names are what the suite picker reads, so they stay
# here as written.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || { echo "FAIL: lib/review-before-pr-gate-harness.sh could not be read, so this suite has no world to run the gate in"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

# ===========================================================================================
# 4. A record the gate cannot read refuses in its own words, never as one of the two cases.
# ===========================================================================================
reset_state; clean_review; new_tx
fire "$REPO" "$CREATE" "$WORKDIR/no-such/$SID.jsonl"
check_eq "R5 a transcript that is not there refuses the opening" "2" "$rc"
check "R5 in its own words" "RECORD NOT READ: the session's transcript" "$err"
check_not "R5 not as a review still running" "STILL RUNNING" "$err"
check_not "R5 and not as unread findings" "FINDINGS UNREAD" "$err"

fire "$REPO" "$CREATE" -
check_eq "R5 a payload naming no transcript refuses the opening" "2" "$rc"
check "R5 saying so" "RECORD NOT READ: the hook payload names no transcript" "$err"

# A payload with an empty folder, or none, is not judged in the folder this hook's own process
# stands in, which is what every lookup would fall back to. Asked from a folder that is no
# checkout, so nothing of this repository is read where the refusal is not there.
running_review
pushd "$WORKDIR" >/dev/null || exit 1
fire "" "$CREATE"
check_eq "F8 a payload with an empty folder refuses the opening" "2" "$rc"
check "F8 as a record not read, saying which" "RECORD NOT READ: the hook payload names no folder" "$err"
check "F8 with the next step" "run the command again as it is" "$err"
PAYLOAD_NO_CWD=1 fire "$REPO" "$CREATE"
check_eq "F8 a payload with no folder at all refuses the opening" "2" "$rc"
check "F8 in the same words" "RECORD NOT READ: the hook payload names no folder" "$err"
PAYLOAD_NO_CWD=1 fire "$REPO" "git status"
check_eq "F8 a command that opens nothing passes with no folder" "0" "$rc"
popd >/dev/null || exit 1

new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R5 a declared review whose launch is in a shape the gate does not know refuses" "2" "$rc"
check "R5 saying which" "RECORD NOT READ: the launch of the review agent \"Review of the sync fix\"" "$err"

new_tx; tx raw "$TX" - '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","input":{"prompt":"REVIEWS BRANCH: feat/sync'
fire "$REPO" "$CREATE"
check_eq "R5 a transcript line naming a review that cannot be parsed refuses" "2" "$rc"
check "R5 saying a line could not be read" "RECORD NOT READ: the session's transcript" "$err"

new_tx
fire "$ELSEWHERE" "gh pr create --repo acme/other --head feat/sync --title T --body B"
check_eq "R5 an opening in a repository with no checkout on this Mac is refused" "2" "$rc"
check "R5 saying which branch could not be read" "RECORD NOT READ: no checkout of acme/other" "$err"

fire "$REPO" "gh pr create --head feat/never-made --title T --body B"
check_eq "R5 an opening for a branch this checkout does not hold is refused" "2" "$rc"
check "R5 saying so" "RECORD NOT READ: the branch feat/never-made" "$err"
# gh takes a short flag's value joined to it, after an = or not, and behind switches in one word;
# each spelling names the branch, never leaving it to the folder's.
for spelled in "-Hfeat/never-made" "-H=feat/never-made" "-dHfeat/never-made" "-dH feat/never-made"; do
  fire "$REPO" "gh pr create $spelled --title T --body B"
  check "R5 a branch named as $spelled is the branch judged" "RECORD NOT READ: the branch feat/never-made" "$err"
done
fire "$ELSEWHERE" "gh pr create -Racme/other --head feat/sync --title T --body B"
check "R5 a repository named as -Racme/other is the repository judged" "RECORD NOT READ: no checkout of acme/other" "$err"
# The word after a flag that takes a value is that flag's, whatever it looks like.
fire "$REPO" "gh pr create --head feat/never-made --title T --body --head"
check "R5 a --head that is the value of --body leaves the branch named before it" "RECORD NOT READ: the branch feat/never-made" "$err"
fire "$REPO" "gh pr create --head feat/never-made --title -Hfeat/sync --body B"
check "R5 a -H word that is the value of --title leaves the branch named before it" "RECORD NOT READ: the branch feat/never-made" "$err"

fire "$REPO" "gh pr create --head feat/sync --fill && gh pr create --head parked --fill"
check_eq "R5 two openings in one command are refused" "2" "$rc"
check "R5 asking for one per command" "one pull request per command" "$err"

# The lessons review's own files gone: the checker cannot answer, and the gate says that.
MISSING="$WORKDIR/hooks-missing"; mkdir -p "$MISSING/lib"
cp "$GATE" "$MISSING/"; cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null
rm -f "$MISSING/lib/pr-review.sh"
new_tx
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/pr-review.sh missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/pr-review.sh is missing" "$(cat "$ERR")"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$MISSING/lib" pr-review.sh >/dev/null || bad "lib/install-hook-libs.py could not put lib/pr-review.sh back"; rm -f "$MISSING/lib/review-agents.py"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/review-agents.py missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/review-agents.py is missing" "$(cat "$ERR")"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$MISSING/lib" review-agents.py >/dev/null || bad "lib/install-hook-libs.py could not put lib/review-agents.py back"; rm -f "$MISSING/lib/session_record.py"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/session_record.py missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/session_record.py is missing" "$(cat "$ERR")"
check "R5 as a record not read" "RECORD NOT READ" "$(cat "$ERR")"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$MISSING/lib" session_record.py >/dev/null || bad "lib/install-hook-libs.py could not put lib/session_record.py back"; rm -f "$MISSING/lib/pr-opening.sh"
payload_of "$REPO" "$CREATE" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "R5 with lib/pr-opening.sh missing the opening is refused" "2" "$rc"
check "R5 naming the file" "lib/pr-opening.sh is missing" "$(cat "$ERR")"
# F1. With a library missing only what could be an opening is refused, judged by the command's own
# text: the record's path, the folder and the call's description decide nothing, so the command
# that repairs the install is never refused, whatever is said about it.
case "$(payload_of "$REPO" "echo hello")" in
  *gh*pr*) ok ;;
  *) bad "F1 the fixture's payload does not hold gh before pr outside its command, so it is not the shape a real payload has" ;;
esac
for lib in pr-opening.sh merge-target.sh shell-words.py; do
  cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null; rm -f "$MISSING/lib/$lib"
  for c in "echo hello" "ls -la" "$HOME_SHAPE/claude-config-sync/claude-sync pull" $'git status \\\n  --short'; do
    PAYLOAD_DESC="Reinstall the hooks so the gh pr gate reads again" payload_of "$REPO" "$c" \
      | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
    check_eq "F1 with lib/$lib missing, a command that opens nothing passes on a payload of the real shape: $c" "0" "$rc"
  done
  for c in "$CREATE" $'cd /tmp\ngh pr create --fill' $'gh \\\n  pr create --fill' 'gh pr new --fill' 'GH pr create --fill'; do
    payload_of "$REPO" "$c" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
    check_eq "F1 with lib/$lib missing, what could be an opening is still refused: $c" "2" "$rc"
  done
  # N7. It cannot tell what the command is there, so the refusal is of the command: gh pr view
  # opens nothing and is refused too, and is never told that an opening was refused.
  payload_of "$REPO" "gh pr view 7" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "N7 with lib/$lib missing, a gh pr command that opens nothing is refused too" "2" "$rc"
  check "N7 as this command, which it could not read" "Refusing this command, which names gh and then pr: RECORD NOT READ" "$(cat "$ERR")"
  check_not "N7 and never as an opening" "Refusing to open the pull request" "$(cat "$ERR")"
  check "N7 with lib/$lib missing, the refusal names the reinstall" "claude-sync pull" "$(cat "$ERR")"
  # A pair of braces can make gh and pr, and nothing here can write the pair out, so a command
  # holding one gets the answer a gh pr command gets, said of what it holds (claude-config#5178).
  payload_of "$REPO" "ls src/{a,b}" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "#5178 with lib/$lib missing, a command holding a pair of braces is refused as a gh pr command is" "2" "$rc"
  check "#5178 as this command, saying what it holds" "Refusing this command, which holds a pair of braces or a word cut by a quote or a backslash that can make gh and pr: RECORD NOT READ" "$(cat "$ERR")"
  check_not "#5178 and never as one naming them" "which names gh and then pr" "$(cat "$ERR")"
  # A word cut by quoting makes gh and pr too (claude-config#5179), and gets the same answer.
  payload_of "$REPO" 'g\h p"r" create --fill' | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "#5179 with lib/$lib missing, a command whose words quoting cuts is refused as a gh pr command is" "2" "$rc"
  check "#5179 as this command, saying what it may hold" "or a word cut by a quote or a backslash that can make gh and pr: RECORD NOT READ" "$(cat "$ERR")"
  payload_of "$REPO" "echo {a b}" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "#5178 control: with lib/$lib missing, a command whose braces are no pair passes" "0" "$rc"
done
# The shared reading's own word file missing, with a review agent running: without that file the
# shared reading takes any gh pr command for an opening, so each is refused as this command,
# naming the file, and none is told that an opening of the folder's branch was refused.
cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null; rm -f "$MISSING/lib/shell-words.py"
running_review
calls_before="$(calls)"
for c in 'gh pr view 7' 'gh pr checks 5 --watch' 'gh pr merge 5 --squash' 'gh pr list' 'echo gh pr' "$CREATE"; do
  calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$c"
  payload_of "$REPO" "$c" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "with lib/shell-words.py missing and a reviewer running, a gh pr command is refused: $c" "2" "$rc"
  check "as this command, naming the file: $c" "Refusing this command, which names gh and then pr: RECORD NOT READ: lib/shell-words.py is missing" "$(cat "$ERR")"
  check_not "never as an opening of the folder's branch: $c" "Refusing to open the pull request" "$(cat "$ERR")"
  check_not "nor told to run gh pr create again: $c" "run this gh pr create again" "$(cat "$ERR")"
done
for c in 'gh issue list' 'git status' "$HOME_SHAPE/claude-config-sync/claude-sync pull"; do
  calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$c"
  payload_of "$REPO" "$c" | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "with lib/shell-words.py missing and a reviewer running, a command naming no gh pr passes: $c" "0" "$rc"
done
check_eq "and no lessons review was started for any of them" "$calls_before" "$(calls)"
cp "$DIR"/lib/*.py "$MISSING/lib/"
# A payload no reader takes as a call, which names gh and then pr: refused in the shared reader's
# words, naming the word it found as that word is written, and with a next step.
printf 'not a hook payload: gh pr create --fill' | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "a payload that is not a call and names gh then pr is refused" "2" "$rc"
check "in the shared reader's words" "could not read its hook payload as a call" "$(cat "$ERR")"
check "naming gh as the word it found" "the payload names gh, so whether this command is an opening of a pull request could not be checked" "$(cat "$ERR")"
check_not "never as two words run together" "ghpr" "$(cat "$ERR")"
check "and saying what to do next" "What to do next: run the command again as it is." "$(cat "$ERR")"
printf 'not a hook payload: GH pr create --fill' | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "the same with gh in capitals" "2" "$rc"
check "naming the word as it was written" "the payload names GH, so" "$(cat "$ERR")"
printf 'not a hook payload: echo hello' | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "a payload that is not a call and names no gh passes" "0" "$rc"
# N7. A branch written as something the shell expands is read as written, so the next step is to
# write its name out, never a fetch of the unexpanded word.
new_tx
# shellcheck disable=SC2016  # the command is text here, expanded by nothing
fire "$REPO" 'gh pr create --head "$(git branch --show-current)" --title T --body B'
check_eq "N7 an opening naming its branch by a command substitution is refused" "2" "$rc"
check "N7 as a record not read, saying to write the name out" "Write the branch's name out after --head" "$err"
check_not "N7 and naming no fetch of the unexpanded word" "fetch origin" "$err"
cp "$DIR"/lib/*.sh "$MISSING/lib/"

# F1. The early leave itself: a library that says it was loaded stands in for the real ones.
SENT="$WORKDIR/hooks-sentinel"; mkdir -p "$SENT/lib"; cp "$GATE" "$SENT/"
printf ': > "%s"\nreturn 1\n' "$WORKDIR/loaded" > "$SENT/lib/merge-target.sh"
case "/$WORKDIR/" in
  *[!A-Za-z0-9_]gh[!A-Za-z0-9_]*)
    # This run's own scratch folder has a folder named gh in its path, which no payload of a real
    # session holds, so the early leave cannot be measured from it.
    echo "SUITE-PART-UNMEASURED F1 the early leave: unmeasured because this run's scratch folder $WORKDIR holds gh as a word of its own" ;;
  *)
    for c in "echo hello" "ls -la" "git push origin feat/sync" "$HOME_SHAPE/claude-config-sync/claude-sync pull"; do
      rm -f "$WORKDIR/loaded"
      payload_of "$REPO" "$c" | bash "$SENT/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
      check_eq "F1 on a payload of the real shape a command naming no gh passes: $c" "0" "$rc"
      [ ! -e "$WORKDIR/loaded" ] && ok || bad "F1 on a payload of the real shape the gate leaves before any library is loaded: $c"
    done ;;
esac
for c in "gh pr view 7" "$CREATE" $'cd /tmp\ngh pr create --fill' $'cd /tmp\n\tgh pr create --fill' 'cd /tmp;gh pr create --fill' \
         '(gh pr create --fill)' '/opt/homebrew/bin/gh pr create --fill' "'gh' pr create --fill" '\gh pr create --fill' \
         'GH_TOKEN=$(gh auth token -u someone) gh pr create --fill' \
         'GH pr create --fill' 'Gh pr create --fill' '/opt/homebrew/bin/gH pr create --fill'; do
  rm -f "$WORKDIR/loaded"
  payload_of "$REPO" "$c" | bash "$SENT/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
  [ -e "$WORKDIR/loaded" ] && ok || bad "F1 a command naming gh as a word and then pr is not let go at the first filter: $c"
done

# N4. The first filter reads a payload once, however large. The size is set so that a filter
# whose cost grows with the square of it (measured 2026-12-04: 20 s at 1.4 MB, so over 1,000 s here) cannot
# end inside the hang ceiling on any Mac, while one pass takes seconds: the ceiling is the only
# clock, and only a hang reaches it.
python3 - "$WORKDIR/big.json" "$TX" "$REPO" <<'PY'
import json, sys
filler = "echo gh is a word here and nothing else at all " * 240000
json.dump({"session_id": "s1", "transcript_path": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "PreToolUse",
           "tool_name": "Bash", "tool_input": {"command": filler}, "tool_use_id": "toolu_big"}, open(sys.argv[1], "w"))
PY
case "$(head -c 400 "$WORKDIR/big.json")" in
  *projects*) ok ;;
  *) bad "N4 the large payload does not hold pr before its command, as a real payload does in its record's path" ;;
esac
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
bash "$GATE" < "$WORKDIR/big.json" > "$OUT" 2> "$ERR" &
bigpid=$!
hang_wait '! kill -0 "$bigpid" 2>/dev/null'; big_ended=$?
[ "$big_ended" -eq 0 ] || kill -9 "$bigpid" 2>/dev/null
wait "$bigpid" 2>/dev/null; rc=$?
check_eq "N4 a payload of 11 MB naming gh 240,000 times and pr never after it is answered inside the hang ceiling" "0" "$big_ended"
check_eq "N4 and passes, since it opens nothing" "0" "$rc"
check_eq "N4 in silence" "" "$(cat "$OUT" "$ERR")"
# N4. The same with a library missing, where the command is cut out of the payload in bash: a
# command of 1.4 MB that names no gh, under a description that names gh and pr. Cutting it out by
# removing a prefix took 7.4 s at 56 KB on 2026-12-04 and grew with the square (over an hour here).
python3 - "$WORKDIR/big.json" "$TX" "$REPO" <<'PY'
import json, sys
filler = "echo xx is a word here and nothing else at all " * 30000
json.dump({"session_id": "s1", "transcript_path": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "PreToolUse",
           "tool_name": "Bash", "tool_input": {"command": filler, "description": "List the folder before the gh pr step"},
           "tool_use_id": "toolu_big"}, open(sys.argv[1], "w"))
PY
cp "$DIR"/lib/*.sh "$MISSING/lib/"; rm -f "$MISSING/lib/pr-opening.sh"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
bash "$MISSING/review-before-pr-gate.sh" < "$WORKDIR/big.json" > "$OUT" 2> "$ERR" &
bigpid=$!
hang_wait '! kill -0 "$bigpid" 2>/dev/null'; big_ended=$?
[ "$big_ended" -eq 0 ] || kill -9 "$bigpid" 2>/dev/null
wait "$bigpid" 2>/dev/null; rc=$?
check_eq "N4 with a library missing, a command of 1.4 MB is cut out of its payload inside the hang ceiling" "0" "$big_ended"
check_eq "N4 and passes, since its own text names no gh" "0" "$rc"
cp "$DIR"/lib/*.sh "$MISSING/lib/"
rm -f "$WORKDIR/big.json"
# Past the first filter, the gate's own cut of the command out of the shared reading: a command of
# 1.4 MB written across a backslash and line break, which the first filter never answers, and no
# gh. Cut by removing a suffix, which bash 3.2 does in the square of the size, it took 36.7 s at
# 216 KB on 2026-12-04 (over 1,500 s here), so it cannot end inside the hang ceiling on any Mac,
# while one match takes seconds: the ceiling is the only clock, and only a hang reaches it.
python3 - "$WORKDIR/big.json" "$TX" "$REPO" <<'PY'
import json, sys
filler = "echo a b \\\n" + "x y z " * 233000
json.dump({"session_id": "s1", "transcript_path": sys.argv[2], "cwd": sys.argv[3], "hook_event_name": "PreToolUse",
           "tool_name": "Bash", "tool_input": {"command": filler}, "tool_use_id": "toolu_big"}, open(sys.argv[1], "w"))
PY
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
bash "$GATE" < "$WORKDIR/big.json" > "$OUT" 2> "$ERR" &
bigpid=$!
hang_wait '! kill -0 "$bigpid" 2>/dev/null'; big_ended=$?
[ "$big_ended" -eq 0 ] || kill -9 "$bigpid" 2>/dev/null
wait "$bigpid" 2>/dev/null; rc=$?
check_eq "the cut: a command of 1.4 MB written across a line break, which goes past the first filter, is answered inside the hang ceiling" "0" "$big_ended"
check_eq "the cut: and passes, since it names no gh" "0" "$rc"
check_eq "the cut: in silence" "" "$(cat "$OUT" "$ERR")"
rm -f "$WORKDIR/big.json"

# F1. Neither jq nor python3: the same, by the command's own text.
. "$DIR/lib/no-python-path.sh"
NOPY="$WORKDIR/nopy-bin"; npp_build_bin "$NOPY"
if npp_reaches_python3 "$NOPY" || PATH="$NOPY" "$NOPY/bash" -c 'command -v jq' >/dev/null 2>&1; then
  bad "F1 the bare path still reaches python3 or jq, so the case without them was not made"
else
  PAYLOAD_DESC="List the folder before the gh pr step" payload_of "$REPO" "ls -la" > "$WORKDIR/p.json"
  PATH="$NOPY" "$NOPY/bash" "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F1 with neither jq nor python3, a command that opens nothing passes on a payload of the real shape" "0" "$rc"
  payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
  PATH="$NOPY" "$NOPY/bash" "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F1 with neither jq nor python3, an opening is refused" "2" "$rc"
  check "F1 saying which tools are missing" "neither jq nor python3" "$(cat "$ERR")"
fi

# F6. git missing is said as git missing, never as a folder outside a repository.
NOGIT="$WORKDIR/nogit-bin"; npp_build_bin "$NOGIT" python3 jq; rm -f "$NOGIT/git"
if PATH="$NOGIT" "$NOGIT/bash" -c 'command -v git' >/dev/null 2>&1 || ! PATH="$NOGIT" "$NOGIT/bash" -c 'command -v python3' >/dev/null 2>&1; then
  bad "F6 the bare path still reaches git, or reaches no python3, so the case without git was not made"
else
  new_tx; tx bash "$TX" "$CALL" "$CREATE"
  payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
  PATH="$NOGIT" "$NOGIT/bash" "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F6 with git missing an opening is refused" "2" "$rc"
  check "F6 saying git is what is missing" "RECORD NOT READ: git is not on PATH" "$(cat "$ERR")"
  check_not "F6 and not that the folder is outside a repository" "not inside a git repository" "$(cat "$ERR")"
fi

# F6. The record the payload names must be the session's own: an empty file under the session's
# name holds no line of it, and is the wrong file, never a session with no review agents. (A
# record that is the session's and does not hold the call yet is section 4a's.)
new_tx
EMPTY="$WORKDIR/empty/$SID.jsonl"; mkdir -p "${EMPTY%/*}"; : > "$EMPTY"
NO_CALL_LINE=1 fire "$REPO" "$CREATE" "$EMPTY"
check_eq "F6 an empty record refuses the opening" "2" "$rc"
check "F6 as a record that holds no line of the session" "RECORD NOT READ: the transcript $EMPTY holds no line of the session $SID" "$err"
calln=$((calln + 1)); CALL="toolu_call$calln"
payload_of "$REPO" "$CREATE" "$TX" - | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F6 a payload carrying no tool use id refuses the opening" "2" "$rc"
check "F6 saying so" "RECORD NOT READ: the hook payload carries no tool_use_id" "$(cat "$ERR")"
# A call written to the record while the gate waits for it is found: the wait is the program below.
new_tx; calln=$((calln + 1)); CALL="toolu_call$calln"
: > "$WORKDIR/late.jsonl"; tx bash "$WORKDIR/late.jsonl" "$CALL" "$CREATE"
printf '#!/usr/bin/env bash\nprintf waited >> "%s"\ncat "%s" >> "%s"\n: > "%s"\n' "$WORKDIR/waits" "$WORKDIR/late.jsonl" "$TX" "$WORKDIR/late.jsonl" > "$FAKEBIN/late-writer"
chmod +x "$FAKEBIN/late-writer"
payload_of "$REPO" "$CREATE" | REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/late-writer" bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F6 a call written to the record while the gate waits for it is found" "0" "$rc"
check_eq "F6 after one wait" "waited" "$(cat "$WORKDIR/waits" 2>/dev/null)"
check_eq "F6 and nothing is said of a record that caught up" "" "$(cat "$OUT")$(cat "$ERR")"
# A subagent's call is in the agent's own record, beside the session's.
new_tx; calln=$((calln + 1)); CALL="toolu_call$calln"
mkdir -p "${TX%.jsonl}/subagents"
tx bash "${TX%.jsonl}/subagents/agent-a1b2c3.jsonl" "$CALL" "$CREATE"
PAYLOAD_AGENT=a1b2c3 payload_of "$REPO" "$CREATE" | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F6 a subagent's opening is found in the agent's own record" "0" "$rc"
check_eq "F6 in silence" "" "$(cat "$OUT")$(cat "$ERR")"
# An agent's record that is there and cannot be opened is said so, never as one without the call.
tx bash "${TX%.jsonl}/subagents/agent-shut4.jsonl" "$CALL" "$CREATE"
chmod 000 "${TX%.jsonl}/subagents/agent-shut4.jsonl"
if [ -r "${TX%.jsonl}/subagents/agent-shut4.jsonl" ]; then
  echo "SUITE-PART-UNMEASURED a file with no permissions is still readable here (run as root?), so an agent's record that cannot be opened was not tried"
else
  PAYLOAD_AGENT=shut4 payload_of "$REPO" "$CREATE" | bash "$GATE" > "$OUT" 2> "$ERR"; rc=$?
  check_eq "F6 a subagent whose own record cannot be opened is refused" "2" "$rc"
  check "F6 saying the record could not be opened" "could not be opened" "$(cat "$ERR")"
  check_not "F6 and not that it does not hold the call" "does not hold this call" "$(cat "$ERR")"
fi
chmod 600 "${TX%.jsonl}/subagents/agent-shut4.jsonl"
rm -rf "${TX%.jsonl}"

# ===========================================================================================
# 4a. Which record is the session's is told from the payload's transcript path and session id,
# never from the call being judged: Claude Code can write a call to the record after that call's
# hooks have ended, so a gate that needs the call there refuses every opening (claude-config#4585).
# ===========================================================================================
reset_state; clean_review; new_tx
late_fire(){ : > "$WORKDIR/waits-counted"; NO_CALL_LINE=1 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$@"; tx bash "$TX" "$CALL" "$2"; }
late_fire "$REPO" "$CREATE"
check_eq "T1 an opening whose call reaches the record only after the waits passes, with no review of the branch" "0" "$rc"
check "T1 saying the record did not hold the call yet" "had not written this call" "$out"
check "T1 and what that leaves unread" "A review agent started in the same message" "$out"
check_eq "T1 after the reader's own bounded waits for it" "wwww" "$(cat "$WORKDIR/waits-counted")"
check_eq "T1 and no line goes in the ledger of refusals" "0" "$(ledger_lines)"
# Only the session knows whether its message started a review agent, so what the record being
# behind leaves unread is handed to the session and is not a notice shown to Dan.
check "T1 handed to the session" '"additionalContext"' "$out"
check_not "T1 and not shown to Dan as a notice" '"systemMessage"' "$out"
check_eq "T1 with nothing on stderr" "" "$err"
# With something else said on the same pass, Dan is shown that alone and the session is handed both.
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx stopped "$TX" toolu_R1
late_fire "$REPO" "$CREATE"
check_eq "T1 an opening behind its record, after a review agent was stopped, passes" "0" "$rc"
shown="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("systemMessage", ""))' 2>/dev/null)"
handed="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("hookSpecificOutput", {}).get("additionalContext", ""))' 2>/dev/null)"
check "T1 Dan is shown the stopped agent" "was stopped before it reported" "$shown"
check_not "T1 and not the record being behind" "had not written this call" "$shown"
check "T1 the session is handed the stopped agent" "was stopped before it reported" "$handed"
check "T1 and the record being behind" "had not written this call" "$handed"
reset_state; clean_review; new_tx
# A call already in the record is passed in silence, with no wait.
: > "$WORKDIR/waits-counted"
REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
check_eq "T1 an opening whose call the record holds passes" "0" "$rc"
check_eq "T1 in silence" "" "$out$err"
check_eq "T1 with no wait" "" "$(cat "$WORKDIR/waits-counted")"

# The gate's refusals stand where the record does not hold the call: a review still running, and
# one whose report nobody has read.
running_review
late_fire "$REPO" "$CREATE"
check_eq "T2 an opening while a review agent runs is refused, whether or not the record holds the call" "2" "$rc"
check "T2 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check_not "T2 never as a record not read" "RECORD NOT READ" "$err"
unread_review
late_fire "$REPO" "$CREATE"
check_eq "T2 an opening with an unread report is refused, whether or not the record holds the call" "2" "$rc"
check "T2 as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "T2 never as a record not read" "RECORD NOT READ" "$err"
check_not "T2 nor as a record that has stopped, its newest line being a moment old" "reads as stopped" "$err"
check "T2 with the turn's end as what shows the report" "is shown when this turn ends. Read it when it is shown" "$err"

# A record Claude Code has stopped writing calls to is told from one that is only behind by the
# age of its newest line of the conversation, against the shared reader's margin. Only the words
# change: what is held is still refused, and what is not still passes (claude-config#4653).
MARGIN="$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import session_record; print(session_record.STALLED_AFTER)' "$DIR/lib" 2>/dev/null)"
case "$MARGIN" in ''|*[!0-9]*) bad "T6 lib/session_record.py names no margin past which a record has stopped"; MARGIN=1800 ;; esac
LAST_CALL="$(epoch_of 2026-12-03T19:20:00Z)"   # the moment tx bash stamps a call
LONG_AFTER=$((LAST_CALL + 7500))
[ "$MARGIN" -lt 7500 ] || bad "T6 the margin is past the two hours and five minutes these rows stand a record still for"
# Its last call is old and everything after it is what Claude Code writes that is no line of the
# conversation, two of those lines stamped hours later.
stopped_tx(){ new_tx; tx bash "$TX" toolu_old "ls"; tx tail "$TX" - "2026-12-03T23:00:00.000Z"; }
said_to(){ printf '%s' "$out" | python3 -c 'import json, sys; d = json.load(sys.stdin); print(d.get("systemMessage", "") if sys.argv[1] == "dan" else d.get("hookSpecificOutput", {}).get("additionalContext", ""))' "$1" 2>/dev/null; }
stopped_tx; refused_before="$(ledger_lines)"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record that has stopped passes as it did, with no review of the branch" "0" "$rc"
handed="$(said_to session)"; shown="$(said_to dan)"
check "T6 the session is told the record has stopped" "This session's record reads as stopped" "$handed"
check "T6 for how long" "for 2 hours 5 minutes" "$handed"
check "T6 since which line" "the newest is from 2:20 PM ET" "$handed"
check "T6 that this call is not in it" "this gh pr create is not in it either" "$handed"
check "T6 what was not read" "one started since is not in it" "$handed"
check "T6 claiming no more of a record that is behind than was measured" "A record that is only behind is behind by minutes at most." "$handed"
check "T6 and a new session as the remedy, where a later call says the same" "If a later call says the same, nothing this session does is being written to its record, and the remedy is a new session" "$handed"
check_not "T6 never as a call not written yet" "had not written this call" "$handed"
check "T6 Dan is shown it too, having a session to start" "This session's record reads as stopped" "$shown"
check "T6 with the remedy" "the remedy is a new session" "$shown"
check_eq "T6 and no line goes in the ledger of refusals" "$refused_before" "$(ledger_lines)"
stopped_tx
REVIEW_BEFORE_PR_NOW=$((LAST_CALL + MARGIN + 1)) late_fire "$REPO" "$CREATE"
check "T6 a newest line a second past the margin is a record that has stopped" "This session's record reads as stopped" "$(said_to session)"
stopped_tx
REVIEW_BEFORE_PR_NOW=$((LAST_CALL + MARGIN - 1)) late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record a second inside the margin passes" "0" "$rc"
check "T6 as a call not written yet" "had not written this call" "$(said_to session)"
check_not "T6 never as a record that has stopped" "reads as stopped" "$out$err"
check_eq "T6 with nothing shown to Dan" "" "$(said_to dan)"
# With no clock handed in the Mac's own is asked, and these records are stamped days before it.
stopped_tx
REVIEW_BEFORE_PR_NOW="" late_fire "$REPO" "$CREATE"
check "T6 with no clock handed in, the Mac's own says a record days old has stopped" "This session's record reads as stopped" "$(said_to session)"
stopped_tx
REVIEW_BEFORE_PR_NOW="soon" late_fire "$REPO" "$CREATE"
check "T6 and so it does where what is handed in is no number" "This session's record reads as stopped" "$(said_to session)"
# A number that is no moment (endless, or not a number at all) is no clock either: the opening
# passes as it would have, by the Mac's own.
for no_moment in inf -inf Infinity 1e400 nan; do
  stopped_tx
  REVIEW_BEFORE_PR_NOW="$no_moment" late_fire "$REPO" "$CREATE"
  check_eq "T6 a clock handed in as $no_moment still passes the opening" "0" "$rc"
  check "T6 and the Mac's own clock is asked in its place: $no_moment" "This session's record reads as stopped" "$(said_to session)"
  check_not "T6 never refused as a record not read: $no_moment" "RECORD NOT READ" "$err"
done
# A record that holds the call is up to date, however old its lines are.
stopped_tx
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" fire "$REPO" "$CREATE"
check_eq "T6 an opening whose call an old record holds passes" "0" "$rc"
check_eq "T6 in silence" "" "$out$err"
# A subagent's call is looked for in the agent's own record, so the age of the session's says
# nothing of it: the session's record stands still for as long as the agent works.
stopped_tx
PAYLOAD_AGENT=zz9 REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check "T6 a subagent's opening is told its call was not written yet" "had not written this call" "$out"
check_not "T6 never that the session's record has stopped" "reads as stopped" "$out$err"
# What is held stays refused under its own case, and the refusal says that nothing this session
# does will be read, where it named a wait or a stop that would have been.
running_review; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record that has stopped is refused while it holds a review agent as running" "2" "$rc"
check "T6 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "T6 saying the record has stopped" "This session's record reads as stopped" "$err"
check "T6 for how long" "for 2 hours 24 minutes" "$err"
check "T6 with the agent's report still to be read and acted on" "its report still reaches this session as a task notification, whatever the record holds, so read one that arrives and fix what it finds with new commits" "$err"
check "T6 then the opening once more" "Then run this gh pr create once more." "$err"
check "T6 and, where that is refused the same way, a new session, which is Dan's to open the pull request from" "If this refusal comes back saying the record still reads as stopped, nothing this session does is being read from it: report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never told to give the agent up" "do not wait" "$err"
check_not "T6 nor that the answer will be the same" "will be the same each time" "$err"
check_not "T6 nor a stop whose answer the record may never hold" "stop it with TaskStop naming" "$err"
check "T6 the agent's own line saying nothing this session calls ends the wait while the record reads so" "Nothing this session can call ends this wait while its record reads as stopped: its report and a TaskStop's answer are read from that record" "$err"
check_not "T6 never as a record not read" "RECORD NOT READ" "$err"
check_eq "T6 and the ledger holds it under its own case" "STILL RUNNING" "$(tail -1 "$LEDGER" 2>/dev/null | cut -f2)"
unread_review; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and is refused while it holds a report as unread" "2" "$rc"
check "T6 as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check "T6 saying the record has stopped" "This session's record reads as stopped" "$err"
check "T6 with the report still to be read and acted on" "read one that arrives and fix what it finds with new commits" "$err"
check "T6 and a new session where the opening is refused the same way again" "report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the turn's end as what shows a report this record may never hold" "is shown when this turn ends. Read it when it is shown" "$err"
check_not "T6 in the agent's own line either" "so end the turn" "$err"
check_eq "T6 under its own case in the ledger" "FINDINGS UNREAD" "$(tail -1 "$LEDGER" 2>/dev/null | cut -f2)"
# A refusal made of one agent's words alone (a launch in a shape the gate does not know, a brief
# naming no one branch) is still a record not read, and says the same of a record that reads as
# stopped, with nothing of the gate's after it to say it.
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
late_fire "$REPO" "$CREATE"
check_eq "T6 a launch in a shape the gate does not know refuses, from a record that is only behind" "2" "$rc"
check "T6 naming the wait for its report" "so whether it is still running cannot be told. Wait for its report, then run this gh pr create again." "$err"
check_not "T6 and no record that reads as stopped" "reads as stopped" "$err"
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and refuses the same from a record that reads as stopped" "2" "$rc"
check "T6 as a record not read" "RECORD NOT READ: the launch of the review agent" "$err"
check "T6 saying the record reads as stopped" "Nothing this session can call ends this wait while its record reads as stopped" "$err"
check "T6 and for how long" "Claude Code has written no line of the conversation to it for 2 hours " "$err"
check "T6 with the report still to be read and the opening run once more" "read one that arrives and fix what it finds with new commits, then run this gh pr create once more" "$err"
check "T6 and Dan's new session where it is refused again" "If this refusal comes back, report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the plain wait for its report" "Wait for its report, then run this gh pr create again" "$err"
vague_brief "REVIEWS BRANCH: <branch>"
late_fire "$REPO" "$CREATE"
check_eq "T6 a brief naming no one branch refuses, from a record that is only behind" "2" "$rc"
check "T6 naming the wait for its report" "it has not reported. Wait for its report, then run this gh pr create again." "$err"
check_not "T6 and no record that reads as stopped" "reads as stopped" "$err"
vague_brief "REVIEWS BRANCH: <branch>"; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and refuses the same from a record that reads as stopped" "2" "$rc"
check "T6 as a record not read" "RECORD NOT READ: the brief of the agent" "$err"
check "T6 saying the record reads as stopped" "it has not reported. Nothing this session can call ends this wait while its record reads as stopped" "$err"
check "T6 with the report still to be read and the opening run once more" "read one that arrives and fix what it finds with new commits, then run this gh pr create once more" "$err"
check "T6 and Dan's new session where it is refused again" "If this refusal comes back, report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the plain wait for its report" "Wait for its report, then run this gh pr create again" "$err"

# A pull request in a second repository, opened from a session whose own project is another
# checkout: the session's record sits under its own project's folder, and is read the same.
ORIGIN2="$WORKDIR/origin2.git"
git init -q --bare "$ORIGIN2"
REPO2="$WORKDIR/gadget"
git init -q "$REPO2"
G2(){ git -C "$REPO2" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G2 symbolic-ref HEAD refs/heads/main
printf 'x = 1\n' > "$REPO2/gadget.py"
G2 add gadget.py
G2 commit -q -m seed
G2 remote add origin https://github.com/acme/gadget.git
G2 config url."$ORIGIN2".insteadOf https://github.com/acme/gadget.git
G2 push -q -u origin main 2>/dev/null
git -C "$ORIGIN2" symbolic-ref HEAD refs/heads/main
G2 remote set-head origin main 2>/dev/null || true
G2 checkout -q -b feat/gadget
printf 'x = 2\n' > "$REPO2/gadget.py"
G2 commit -q -am "one"
HEAD2="$(G2 rev-parse HEAD)"
KEY2="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$REPO2'")"
FINAL2="$AI_REVIEW_STATE_DIR/$KEY2-pr-$HEAD2.txt"
FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" start --gate push --dir "$REPO2" --sha "$HEAD2" --branch feat/gadget >/dev/null 2>&1
hang_wait '[ -e "$FINAL2" ] || [ ! -e "$FINAL2.pending" ]'
[ -e "$FINAL2" ] || bad "T3 the second repository's clean review never finished"
case "$TX" in *"/projects/-Users-robin-knightley-Apps-widget/"*) ok ;; *) bad "T3 the record is not under the folder of the session's own project" ;; esac
new_tx
late_fire "$REPO2" "$CREATE"
check_eq "T3 an opening in a second repository passes with no review of its branch" "0" "$rc"
new_tx
late_fire "$REPO" "cd $REPO2 && $CREATE"
check_eq "T3 and so does one that goes to the second repository from the session's own checkout" "0" "$rc"
new_tx; review_of toolu_R1 feat/gadget; tx launched "$TX" toolu_R1
late_fire "$REPO2" "$CREATE"
check_eq "T3 an opening in a second repository is refused while a review of its branch runs" "2" "$rc"
check "T3 as still running" "STILL RUNNING: the review agent" "$err"
check "T3 naming the second repository's branch" "Refusing to open the pull request for feat/gadget" "$err"
new_tx; review_of toolu_R1 feat/sync; tx launched "$TX" toolu_R1
late_fire "$REPO2" "$CREATE"
check_eq "T3 and is not held for a review of another repository's branch" "0" "$rc"

# A record that cannot be told to be the session's is refused, whatever it holds.
OTHER_SID="7b3e9a10-2c4d-4e5f-8a6b-9c0d1e2f3a4b"
new_tx
PAYLOAD_SESSION="$OTHER_SID" fire "$REPO" "$CREATE"
check_eq "T4 a payload whose session id is not the one its record is named for is refused, though the record holds the call" "2" "$rc"
check "T4 as a record not read" "RECORD NOT READ: the hook payload names the transcript" "$err"
check "T4 naming the session the payload gives" "$OTHER_SID" "$err"
check_not "T4 never as a review still running" "STILL RUNNING" "$err"
new_tx
PAYLOAD_SESSION=- fire "$REPO" "$CREATE"
check_eq "T4 a payload carrying no session id is refused" "2" "$rc"
check "T4 saying so" "RECORD NOT READ: the hook payload carries no session_id" "$err"
# A file under the session's name, none of whose lines carries its id, is another session's record.
: > "$TX"; TX_SID="$OTHER_SID" tx bash "$TX" toolu_theirs "ls"
NO_CALL_LINE=1 fire "$REPO" "$CREATE"
check_eq "T4 a record none of whose lines carries the session's id is refused" "2" "$rc"
check "T4 saying no line carries it" "holds no line of the session $SID" "$err"
# A record named for another session that holds this session's lines is still not the one named.
WRONG="${TX%/*}/$OTHER_SID.jsonl"
cp "$TX" "$WRONG"; new_tx
fire "$REPO" "$CREATE" "$WRONG"
check_eq "T4 a transcript path named for another session is refused" "2" "$rc"
check "T4 as a record not read" "RECORD NOT READ: the hook payload names the transcript" "$err"
rm -f "$WRONG"

# A subagent's opening is judged from the session's record too, whether or not the agent's own
# record holds the call yet.
new_tx
PAYLOAD_AGENT=zz9 late_fire "$REPO" "$CREATE"
check_eq "T5 a subagent's opening whose call its own record does not hold yet passes, with no review of the branch" "0" "$rc"
check "T5 saying the record did not hold the call yet" "had not written this call" "$out"
running_review
PAYLOAD_AGENT=zz9 late_fire "$REPO" "$CREATE"
check_eq "T5 and is refused while a review agent runs" "2" "$rc"
check "T5 as still running" "STILL RUNNING: the review agent" "$err"

# ===========================================================================================
# 4b. F4. A gh pr create that opens nothing leaves before the reviews are asked.
# ===========================================================================================
reset_state; new_tx
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
# One review, held on the file, answers every opening down to N6, so it must stay running for as
# long as those rows take. Its deadline is twice the hang ceiling: the fake claude lets go at the
# ceiling first, so the review ends when the file goes and never on the clock (#4625).
suite_deadline="$PR_REVIEW_DEADLINE_SECONDS"
export PR_REVIEW_DEADLINE_SECONDS=$((HANG_S * 2))
for c in 'gh pr create --help' 'gh pr create -h' 'gh pr create --dry-run --fill' 'gh pr new --title T --body B --dry-run' \
         'gh pr create --title=T --help' 'gh pr create --draft --dry-run' 'gh pr create --help && echo done'; do
  fire "$REPO" "$c"
  check_eq "F4 a gh pr create that opens nothing passes: $c" "0" "$rc"
  check_eq "F4 in silence: $c" "" "$out$err"
done
check_eq "F4 and none of them starts a review" "0" "$(calls)"
check_eq "F4 nor writes a line to the ledger" "0" "$(ledger_lines)"
# The same words standing where gh reads them as another flag's value, or switched off, open one.
for c in 'gh pr create --title --help --body B' 'gh pr create --body --dry-run --title T' 'gh pr create --fill --dry-run=false' \
         'gh pr create --dry-run --dry-run=false --fill' 'gh pr create -t -h -b B' 'gh pr create --fill -- --help' \
         'gh pr create --help && gh pr create --fill'; do
  fire "$REPO" "$c"
  check_eq "F4 an opening is still judged: $c" "2" "$rc"
  check "F4 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
# N3. A word the shell expands before gh sees it can be a flag that takes the next word, or the
# switch written off again, so a call holding one is never read as only printing.
# shellcheck disable=SC2016  # the commands are text here, expanded by nothing
for c in 'X=--title; gh pr create --fill $X --dry-run' 'gh pr create --fill "$EXTRA" --help' \
         'gh pr create --fill `echo --title` --dry-run' 'gh pr create --dry-run --fill ${OFF:-}' 'gh pr create $(cat flags) -h'; do
  fire "$REPO" "$c"
  check_eq "N3 a call with a word the shell expands is judged as an opening: $c" "2" "$rc"
  check "N3 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
# N6. On the file system a Mac ships with, GH in any letter case runs gh, so it is read as gh.
for c in 'GH pr create --fill' 'Gh pr new --title T --body B' 'true; gH pr create --fill'; do
  fire "$REPO" "$c"
  check_eq "N6 gh written in another letter case is judged as the opening it is: $c" "2" "$rc"
  check "N6 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
fire "$REPO" 'GH pr create --help'
check_eq "N6 and one that only prints still passes" "0" "$rc"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review the F4 cases started never finished"
export PR_REVIEW_DEADLINE_SECONDS="$suite_deadline"

# ===========================================================================================
# 4c. F7. Each refusal leaves one line in a ledger, and a write that fails changes nothing.
# ===========================================================================================
reset_state; clean_review
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "F7 a held opening is refused" "2" "$rc"
check_eq "F7 and leaves one line in the ledger" "1" "$(ledger_lines)"
l_when=""; l_case=""; l_repo=""; l_branch=""; l_head=""; l_more=""
[ -f "$LEDGER" ] && { IFS=$'\t' read -r l_when l_case l_repo l_branch l_head l_more < "$LEDGER" || true; }
case "$l_when" in ''|*[!0-9]*) bad "F7 the line begins with the time in seconds (got '$l_when')" ;; *) ok ;; esac
check_eq "F7 then the case" "STILL RUNNING" "$l_case"
check_eq "F7 the repository by its name on GitHub, never a folder" "acme/widget" "$l_repo"
check_eq "F7 the branch" "feat/sync" "$l_branch"
check_eq "F7 the head" "$HEAD_SHA" "$l_head"
check_eq "F7 and nothing after it" "" "${l_more:-}"
check_not "F7 the ledger holds no path under the suite's folders" "$WORKDIR" "$(cat "$LEDGER")"
check_not "F7 and no word of the command" "Sync fix" "$(cat "$LEDGER")"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "F7 an opening that passes writes nothing" "1" "$(ledger_lines)"
fire "$ELSEWHERE" 'gh pr create --repo acme/widget --head feat/sync --title "GH Actions fix" --body B'
check_eq "N6 gh in capitals inside a title changes nothing about the branch read" "0" "$rc"
# N5. Only what resolved is written: a --head word that names no branch of the checkout, a path
# included, and a --repo word no checkout was found for, leave a dash.
fire "$REPO" "gh pr create --head feat/never-made --title T --body B"
check_eq "F7 a record not read is written with its own case" "RECORD NOT READ" "$(tail -n 1 "$LEDGER" | cut -f2)"
check_eq "N5 with the repository, which resolved" "acme/widget" "$(tail -n 1 "$LEDGER" | cut -f3)"
check_eq "N5 and a dash for the branch, since the word the command named resolved to none" "-" "$(tail -n 1 "$LEDGER" | cut -f4)"
fire "$REPO" "gh pr create --head $HOME_SHAPE/widget --title T --body B"
check_eq "N5 a --head word that is a path is refused" "2" "$rc"
check_eq "N5 and leaves a dash for the branch" "-" "$(tail -n 1 "$LEDGER" | cut -f4)"
check_not "N5 so the ledger holds no path under a home folder" "robin-knightley" "$(cat "$LEDGER")"
fire "$ELSEWHERE" "gh pr create --repo acme/never-cloned --head feat/sync --title T --body B"
check "N5 a repository with no checkout is refused" "RECORD NOT READ: no checkout of acme/never-cloned" "$err"
check_eq "N5 and leaves a dash for the repository, which resolved to nothing" "-" "$(tail -n 1 "$LEDGER" | cut -f3)"
# N5. A write that never returns (the ledger is a pipe nobody reads) is stopped at its bound: the
# refusal is the same and the gate ends. The bound is one second here and the wait for the gate
# is the hang ceiling, so load decides nothing. The pipe is unheld: a held one would take the line.
rm -f "$LEDGER" "$LEDGER.1"; fifo_gate_make --unheld "$LEDGER"
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$CREATE"
payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
REVIEW_BEFORE_PR_LEDGER_SECONDS=1 bash "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR" &
hungpid=$!
hang_wait '! kill -0 "$hungpid" 2>/dev/null'; hung_ended=$?
[ "$hung_ended" -eq 0 ] || kill -9 "$hungpid" 2>/dev/null
wait "$hungpid" 2>/dev/null; rc=$?
rm -f "$LEDGER"
check_eq "N5 with a ledger write that never returns the gate still ends" "0" "$hung_ended"
check_eq "N5 as the refusal it was" "2" "$rc"
check_eq "N5 in its own words" "Refusing to open the pull request for feat/sync: its review is not done." "$(head -n 1 "$ERR")"
check_eq "N5 with nothing else on stderr after the refusal's last line" "$WHY_LINE" "$(tail -n 1 "$ERR")"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
# Two cases in one refusal are one line naming both.
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the review never finished"
fire "$REPO" "$CREATE"
check_eq "F7 two cases in one refusal are one line" "1" "$(ledger_lines)"
check_eq "F7 naming both" "FINDINGS UNREAD,STILL RUNNING" "$(cut -f2 "$LEDGER")"
# The ledger rolls once at its size, keeping the lines before as one older file.
printf 'old\n' > "$LEDGER"
REVIEW_BEFORE_PR_LEDGER_BYTES=3 fire "$REPO" "$CREATE"
check_eq "F7 a ledger past its size is set aside as one older file" "old" "$(cat "$LEDGER.1" 2>/dev/null)"
check_eq "F7 and the new line starts the next" "1" "$(ledger_lines)"
# A ledger that cannot be written: the refusal is the same, with nothing added to it.
rm -rf "$LEDGER" "$LEDGER.1"; mkdir -p "$LEDGER"
fire "$REPO" "$CREATE"
check_eq "F7 with a ledger that cannot be written the opening is still refused" "2" "$rc"
check_eq "F7 in its own words first" "Refusing to open the pull request for feat/sync: its review is not done." "${err%%$'\n'*}"
check_not "F7 with nothing about the ledger added" "pr-opening-refusals" "$err"
check_not "F7 and no error of the write" "s a directory" "$err"
check_eq "F7 and nothing on stdout" "" "$out"
rmdir "$LEDGER" 2>/dev/null || true
# The library that names the state folder gone: no line can be written, and the refusal is the same.
cp "$DIR"/lib/*.sh "$DIR"/lib/*.py "$MISSING/lib/" 2>/dev/null; rm -f "$MISSING/lib/ai-review-common.sh"
payload_of "$REPO" "gh pr create --head feat/sync --fill && gh pr create --head parked --fill" \
  | bash "$MISSING/review-before-pr-gate.sh" > "$OUT" 2> "$ERR"; rc=$?
check_eq "F7 with the state folder's library missing a refusal is still a refusal" "2" "$rc"
check "F7 in its own words" "RECORD NOT READ: this command opens 2 pull requests" "$(cat "$ERR")"
check_not "F7 with no error of the write added" "No such file" "$(cat "$ERR")"

# ===========================================================================================
# 4d. B. The gate's own time (claude-config#4715). It ends its own run before the limit its
# registration gives it and says what it was reading, where Claude Code's limit says nothing of
# why. A step that does not come back is stood in for by the wait for the call, held until this
# suite lets it go, and the stop is asked for the moment that wait is holding
# (REVIEW_BEFORE_PR_STOP_WHEN), so no case here rests on how fast this Mac is (L290).
# ===========================================================================================
reset_state; clean_review; new_tx
cat > "$FAKEBIN/held-wait" <<EOS
#!/usr/bin/env bash
# Holds once, while the suite's file is there, up to twice the hang ceiling, so one that outlived
# the gate's stop is still there when the suite stops looking; says so if it gave up. Its process
# id is in the file that says it is holding, whole from the moment the file is there.
[ -e "$WORKDIR/wait-holding" ] && exit 0
echo \$\$ > "$WORKDIR/wait-holding.new"; mv "$WORKDIR/wait-holding.new" "$WORKDIR/wait-holding"
t0=\$SECONDS
while [ -e "$WORKDIR/wait-hold" ] && [ \$((SECONDS - t0)) -lt "\$((\${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done
[ -e "$WORKDIR/wait-hold" ] && : > "$WORKDIR/wait-gave-up"
exit 0
EOS
chmod +x "$FAKEBIN/held-wait"
: > "$WORKDIR/wait-hold"; rm -f "$WORKDIR/wait-holding" "$WORKDIR/wait-gave-up"
led_before="$(ledger_lines)"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/wait-holding" REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/held-wait" fire "$REPO" "$CREATE"
gave_up=no; [ -e "$WORKDIR/wait-gave-up" ] && gave_up=yes
# Looked for while its file still holds it: the step the stopped run was waiting on is ended with
# the run, never left behind, one more for each attempt.
held_step="$(cat "$WORKDIR/wait-holding" 2>/dev/null)"
if [ -n "$held_step" ] && hang_wait '! kill -0 "$held_step" 2>/dev/null'; then ok
else bad "B1 the step the stopped run was waiting on is ended with it (pid '${held_step:-none}' is still running)"; fi
rm -f "$WORKDIR/wait-hold"
check_eq "B1 a gate whose step does not come back answers by itself, and refuses" "2" "$rc"
check_eq "B1 while the step was still held, not once it had given up at the hang ceiling" "no" "$gave_up"
check "B1 as a record it could not read, in its own words" "RECORD NOT READ: review-before-pr-gate.sh stopped itself" "$err"
check "B1 naming what it was reading" "while it was reading the review agents this session declared for feat/sync" "$err"
[[ "$err" =~ stopped\ itself\ [0-9]+s\ after\ it\ started ]] && ok || bad "B1 and how long it had waited: ${err:0:600}"
check "B1 and the limit it stays inside" "the 60s Claude Code gives it" "$err"
check "B1 with the next step" "What to do next: run this gh pr create again as it is" "$err"
check_not "B1 never as a pull request held for a review" "its review is not done" "$err"
check_eq "B1 with nothing on standard output" "" "$out"
check_eq "B1 and one line more in the ledger of refusals" "$((led_before + 1))" "$(ledger_lines)"
l_when=""; l_case=""; l_repo=""; l_branch=""; l_head=""; l_more=""
[ -f "$LEDGER" ] && { IFS=$'\t' read -r l_when l_case l_repo l_branch l_head l_more <<< "$(tail -n 1 "$LEDGER")" || true; }
check_eq "B1 under the case of a record not read" "RECORD NOT READ" "$l_case"
check_eq "B1 with the repository the run had resolved" "acme/widget" "$l_repo"
check_eq "B1 and the branch" "feat/sync" "$l_branch"
check_eq "B1 and the head" "$HEAD_SHA" "$l_head"

# The reader's wait for the call gets only what is left of the time the gate gives its waits. With
# none left it is not waited for at all, and an opening the record does not hold is refused, saying
# what was not read and how long was waited. The time is ended by a setting read only under the
# hooks' test marker, so the case does not wait a real budget out.
reset_state; clean_review; new_tx
: > "$WORKDIR/waits-counted"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE --draft"
check_eq "B2 with its time for waits gone, an opening whose call the record does not hold is refused" "2" "$rc"
check "B2 naming what it could not read" "RECORD NOT READ: Claude Code had not written this call to the session's record" "$err"
check "B2 and how long it waited for it" "after 0.0s of the 1.5s" "$err"
check "B2 with the next step" "Run this gh pr create again as it is" "$err"
check_eq "B2 after no wait" "" "$(cat "$WORKDIR/waits-counted")"
: > "$WORKDIR/waits-counted"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE --draft"
check_eq "B2 an opening whose call the record holds passes all the same: only a wait is cut" "0" "$rc"
check_eq "B2 in silence" "" "$out$err"
# Outside the hooks' tests the setting is not read, so nothing in a session's environment ends the
# gate's time early.
: > "$WORKDIR/waits-counted"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING="" REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
tx bash "$TX" "$CALL" "$CREATE"
check_eq "B2 without the test marker the setting is not read, and the call is waited for in full" "wwww" "$(cat "$WORKDIR/waits-counted")"
check_eq "B2 and the opening passes as one behind its record" "0" "$rc"

# The numbers: what the gate gives its waits, its stop and the limit it says, held against the
# limit its registration gives it, so none can drift past the one Claude Code enforces.
gate_number(){ sed -n "s/^$1=\([0-9][0-9]*\)\$/\1/p" "$GATE"; }
B_LIMIT="$(gate_number GB_LIMIT)"; B_STOP="$(gate_number GB_STOP)"; B_BUDGET="$(gate_number GB_BUDGET)"
B_REG=""
# shellcheck source=/dev/null
. "$DIR/lib/settings-file.sh" 2>/dev/null && B_REG="$(hook_settings_file "$DIR/..")"
if command -v jq >/dev/null 2>&1 && [ -n "$B_REG" ]; then
  b_declared="$(jq -r '[.hooks[][].hooks[]? | select((.command // "") | endswith("/review-before-pr-gate.sh")) | (.timeout // "none") | tostring] | unique | join(" ")' "$B_REG" 2>/dev/null)"
  check_eq "B3 the limit the gate says is the one its registration gives it" "$b_declared" "$B_LIMIT"
else
  echo "SUITE-PART-UNMEASURED the gate's limit against its registration: jq is not on PATH, or no settings.hooks.json or settings.json is in $DIR/.. to read"
fi
case "$B_LIMIT:$B_STOP:$B_BUDGET" in
  *[!0-9:]*|:*|*::*|*:) bad "B3 the gate states its limit, its stop and the time it gives its waits as whole seconds (got '$B_LIMIT', '$B_STOP', '$B_BUDGET')" ;;
  *) [ "$B_BUDGET" -lt "$B_STOP" ] && [ "$B_STOP" -lt "$B_LIMIT" ] && ok \
       || bad "B3 the time for waits ($B_BUDGET) ends before the stop ($B_STOP), and the stop before the registered limit ($B_LIMIT)" ;;
esac

# The library that keeps the time, gone: an opening is refused naming it, never run unbounded.
NO_BUDGET="$WORKDIR/hooks-no-budget"; mkdir -p "$NO_BUDGET"
cp "$GATE" "$NO_BUDGET/"; cp -RL "$DIR/lib" "$NO_BUDGET/lib"; rm -f "$NO_BUDGET/lib/gate-budget.sh"
reset_state; new_tx
GATE_WHOLE="$GATE"; GATE="$NO_BUDGET/review-before-pr-gate.sh"
fire "$REPO" "$CREATE"
GATE="$GATE_WHOLE"
check_eq "B4 the gate with lib/gate-budget.sh gone refuses an opening" "2" "$rc"
check "B4 naming the library" "RECORD NOT READ: lib/gate-budget.sh is missing" "$err"
check_eq "B4 and starts no review it could not judge in time" "0" "$(calls)"

# B5. A run stopped while it writes the ledger line of a refusal it has already made: that refusal
# is the one answer, and the stop adds neither a second refusal nor a second ledger line. The
# ledger is a pipe nobody reads, so the write holds, and the stop is asked for the moment the
# bound on that write starts (the sleep it is timed by, stood in for on this one call's PATH).
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
rm -f "$LEDGER" "$LEDGER.1"; mkdir -p "$AI_REVIEW_STATE_DIR"; fifo_gate_make --unheld "$LEDGER"
calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$CREATE"
payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
B5_BIN="$WORKDIR/b5-bin"; mkdir -p "$B5_BIN"; rm -f "$WORKDIR/b5-napping"
cat > "$B5_BIN/sleep" <<EOS
#!/usr/bin/env bash
: > "$WORKDIR/b5-napping"
exec /bin/sleep "\$@"
EOS
chmod +x "$B5_BIN/sleep"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
PATH="$B5_BIN:$PATH" HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/b5-napping" bash "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR" &
b5pid=$!
hang_wait '! kill -0 "$b5pid" 2>/dev/null'; b5_ended=$?
[ "$b5_ended" -eq 0 ] || kill -9 "$b5pid" 2>/dev/null
wait "$b5pid" 2>/dev/null; rc=$?
# What is still held at the pipe is read out and counted: a reader opens it, and one empty line
# said from here once that reader is there closes it again when every writer left has written. The
# line goes in through an open that never waits (lib/fifo-gate.sh), tried until the reader is at the
# pipe or has already ended on what the writers left, and the reader is waited for with a limit.
cat "$LEDGER" > "$WORKDIR/b5-ledger" 2>/dev/null &
b5cat=$!
hang_wait '! kill -0 "$b5cat" 2>/dev/null || fifo_gate_say "$LEDGER" "B5 closing the ledger pipe" "" 2>/dev/null'
fifo_gate_reap "$b5cat" "B5 reading out what was left at the ledger pipe" || bad "B5 what was left at the ledger pipe was read out, and its reader ended"
rm -f "$LEDGER"
check_eq "B5 a gate stopped in the ledger write of its own refusal ends at the stop" "0" "$b5_ended"
check_eq "B5 as the refusal it was" "2" "$rc"
check_eq "B5 in the run's own words" "Refusing to open the pull request for feat/sync: its review is not done." "$(head -n 1 "$ERR")"
check_eq "B5 which is the only refusal said" "1" "$(grep -c "Refusing" "$ERR")"
check_not "B5 with no word of a record not read" "RECORD NOT READ" "$(cat "$ERR")"
check_not "B5 nor of a stop" "stopped itself" "$(cat "$ERR")"
check_eq "B5 and nothing after the refusal's last line" "$WHY_LINE" "$(tail -n 1 "$ERR")"
b5_lines="$(grep -c . "$WORKDIR/b5-ledger")"
[ "${b5_lines:-0}" -le 1 ] && ok || bad "B5 at most one ledger line for the one opening (the pipe held $b5_lines)"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
