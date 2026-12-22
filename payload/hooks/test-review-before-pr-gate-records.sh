#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/review-before-pr-gate-harness.sh is missing, so there are no fixtures to run the gate in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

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

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
