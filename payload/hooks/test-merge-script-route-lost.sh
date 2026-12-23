#!/usr/bin/env bash

# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-script-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-script-route-harness.sh is missing, so there is no throwaway repository and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

msr_ship_world
msr_home_world
msr_nopy_world
msr_quiet_world
. "$HOOK_DIR/lib/merge-script-route-gates-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-script-route-gates-harness.sh is missing, so there are no merge gates to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "merge-script-route: a payload no gate can read as a call (#3772)"

# A payload the gate cannot read as a call is judged by its words, and the words of a script run or
# a push count as a merge's do: the merge such a command makes is named nowhere in it.
raw_gate() {  # $1 = the gate's file, $2 = the payload as sent ; prints its output, then a line with its exit code
  local out rc
  out="$(printf '%s' "$2" | (cd "$REPO" && HOME="$WORK/userhome" PATH="$WORK/bin:$PATH" bash "$HOOK_DIR/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
unread() { holds "$1" "exit=2" && holds "$1" "could not read its hook payload" && holds "$1" "$2"; }
silent_pass=$'\nexit=0'
# The question itself, asked of text the first filter never sends a whole gate: no gate row can
# show that text naming none of the three passes here.
if mt_unparsed_named 'this is not json: ls -la' '*merge*'; then fail "control: text naming no merge, push or script run was taken for one that does: $MT_UNPARSED_WHY"; else pass; fi
if mt_unparsed_named 'this is not json: bash ./ship.sh' '*merge*' && holds "$MT_UNPARSED_WHY" "script file"; then pass; else fail "text naming a shell was not taken for one that may run a script file: $MT_UNPARSED_WHY"; fi
if mt_unparsed_named 'this is not json: git push' '*merge*' && holds "$MT_UNPARSED_WHY" "names push"; then pass; else fail "text naming a push was not taken for one: $MT_UNPARSED_WHY"; fi
out="$( ( mt_unparsed_refuse 'this is not json: ls -la' demo-gate.sh - "a merge" '*merge*' ) 2>&1; printf '\nexit=%s\n' "$?")"
if [ "$out" = "$silent_pass" ]; then pass; else fail "control: a payload naming no merge, push or script run was not passed in silence by the refusal itself: $out"; fi
out="$( ( mt_unparsed_refuse 'this is not json: bash ./ship.sh' demo-gate.sh SKIP_DEMO "a merge" '*merge*' ) 2>&1; printf '\nexit=%s\n' "$?")"
if unread "$out" "script file" && holds "$out" "SKIP_DEMO=1 <the same command>"; then pass; else fail "the refusal of a payload that may run a script file did not name the gate's override: $out"; fi
# The reader sources lib/script-run-words.sh itself for a caller that has not, so the file arrives
# with it. With the file gone nothing says which text may run a script file, and text naming nothing
# is taken for text that may, in words naming the file. The copy is driven by a script beside it,
# run as a process of its own, so no path made at run time is sourced from here.
NOSRW="$WORK/nosrw"
if python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$NOSRW" merge-target.sh >/dev/null 2>&1 \
  && [ -f "$NOSRW/script-run-words.sh" ]; then pass
else fail "control: installing lib/merge-target.sh did not bring lib/script-run-words.sh, which the reader sources"; fi
printf '%s\n' '. "${BASH_SOURCE[0]%/*}/merge-target.sh"' \
  'mt_unparsed_named "$1" "*merge*"; printf "rc=%s why=%s\n" "$?" "$MT_UNPARSED_WHY"' > "$NOSRW/drive-nosrw.sh"
out="$(bash "$NOSRW/drive-nosrw.sh" 'this is not json: ls -la' 2>&1)"
if [ "$out" = "rc=1 why=" ]; then pass; else fail "control: a lone copy of the reader with every file it sources took text naming no merge, push or script run for one that does: $out"; fi
rm -f "$NOSRW/script-run-words.sh"
out="$(bash "$NOSRW/drive-nosrw.sh" 'this is not json: ls -la' 2>&1)"
if holds "$out" "rc=0" && holds "$out" "$NOSRW/script-run-words.sh" && holds "$out" "did not load"; then pass
else fail "with lib/script-run-words.sh missing beside a lone copy of the reader, text naming nothing was not taken for text that may run a script file, naming the file: $out"; fi

while IFS= read -r h; do
  [ -n "$h" ] || continue
  out="$(raw_gate "$h" 'this is not json: bash ./ship.sh')"
  if unread "$out" "script file"; then pass; else fail "$h did not refuse a payload that is not JSON and names a shell as one it could not read: $out"; fi
  out="$(raw_gate "$h" '{"tool_name":"Bash","tool_input":{"command":"./ship.sh"')"
  if unread "$out" "script file"; then pass; else fail "$h did not refuse a cut short payload that runs a script by its path as one it could not read: $out"; fi
  out="$(raw_gate "$h" '{"tool_name":"Bash","tool_input":{"command":["bash","./ship.sh"]}}')"
  if unread "$out" "script file"; then pass; else fail "$h did not refuse a command sent as a list of words that names a shell as one it could not read: $out"; fi
  out="$(raw_gate "$h" 'this is not json: git push origin HEAD:main')"
  if unread "$out" "names push"; then pass; else fail "$h did not refuse a payload that is not JSON and names a push as one it could not read: $out"; fi
  out="$(raw_gate "$h" 'this is not json: gh pr merge 7')"
  if unread "$out" "names merge"; then pass; else fail "control: $h did not refuse a payload that is not JSON and names a merge as one it could not read: $out"; fi
  out="$(raw_gate "$h" 'this is not json: ls -la')"
  if [ "$out" = "$silent_pass" ]; then pass; else fail "control: $h did not pass a payload that is not JSON and names no merge, push or script run in silence: $out"; fi
  out="$(raw_gate "$h" '{"tool_name":"Bash","tool_input":{"command":["ls","-la"]}}')"
  if [ "$out" = "$silent_pass" ]; then pass; else fail "control: $h did not pass a command sent as a list of words that names no merge, push or script run in silence: $out"; fi
done <<< "$merge_gates"
# The gate's override is read off the same words, so the refusal is never a dead end. It says its
# override was used, of a payload it would have refused unread, and names the rules left unchecked
# (claude-config#4867).
out="$(raw_gate block-red-merge.sh 'this is not json: ALLOW_RED_MERGE=1 bash ./ship.sh')"
if holds "$out" "exit=0" && holds "$out" "ALLOW_RED_MERGE=1 let this command through" && holds "$out" "merge-line/"; then pass; else fail "block-red-merge.sh did not say its override let through a payload it could not read that names a shell: $out"; fi
out="$(raw_gate block-red-merge.sh 'this is not json: ALLOW_RED_MERGE=1 ls -la')"
if [ "$out" = "$silent_pass" ]; then pass; else fail "control: block-red-merge.sh did not pass in silence a payload it could not read that holds its override and names no merge, push or script run: $out"; fi
# The changelog gate says its override was used, of a payload it would have refused unread.
out="$(raw_gate require-changelog-tag.sh 'this is not json: ALLOW_UNTAGGED_MERGE=1 bash ./ship.sh')"
if holds "$out" "exit=0" && holds "$out" "ALLOW_UNTAGGED_MERGE=1 let this command through"; then pass; else fail "require-changelog-tag.sh did not say its override let through a payload it could not read that names a shell: $out"; fi
out="$(raw_gate require-changelog-tag.sh 'this is not json: ALLOW_UNTAGGED_MERGE=1 ls -la')"
if [ "$out" = "$silent_pass" ]; then pass; else fail "control: require-changelog-tag.sh did not pass in silence a payload it could not read that holds its override and names no merge, push or script run: $out"; fi


echo "merge-script-route: every merge gate with a library of the first filter missing (#3772)"

# A gate that cannot load the first filter, or the library beneath it, refuses a command naming a
# merge with exit 2 and names the file, and still reads every other command in full. Each gate runs
# from a copy of the hooks with one library taken away, in a folder whose name holds neither
# library's name, so a message names the file only by saying it.
lost_gate() {  # $1 = the copy's folder, $2 = the gate's file, $3 = command, $4 = a PATH to run under, or nothing, $5 = the tool, Bash when not given
  local out rc
  out="$(printf '{"tool_name":%s,"tool_input":{"command":%s},"cwd":%s}' "$(json "${5:-Bash}")" "$(json "$3")" "$(json "$REPO")" \
    | (cd "$REPO" && HOME="$WORK/userhome" PATH="${4:-$WORK/bin:$PATH}" bash "$1/$2" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
names_filter() { holds "$1" "exit=2" && holds "$1" "lib/merge-first-words.sh"; }
lost_n=0
for lost in merge-first-words.sh script-run-words.sh; do
  lost_n=$((lost_n + 1))
  T="$WORK/lost$lost_n"
  mkdir -p "$T"
  cp -RL "$HOOK_DIR/lib" "$T/lib"
  rm -f "$T/lib/$lost"
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    cp "$HOOK_DIR/$h" "$T/$h"
    out="$(lost_gate "$T" "$h" 'gh pr merge 7 --squash')"
    if names_filter "$out"; then pass; else fail "$h with lib/$lost missing did not refuse a merge with exit 2, naming lib/merge-first-words.sh: $out"; fi
    out="$(lost_gate "$T" "$h" 'ls -la')"
    if [ "$out" = "$silent_pass" ]; then pass; else fail "$h with lib/$lost missing did not pass a command that names no merge in silence: $out"; fi
    out="$(lost_gate "$T" "$h" 'bash ./ship.sh')"
    if as_merge "$out"; then pass; else fail "$h with lib/$lost missing let through a command that runs a merging script: $out"; fi
    out="$(lost_gate "$T" "$h" 'bash ./plain.sh')"
    if refused "$out"; then fail "control: $h with lib/$lost missing refused a script that merges nothing: $out"; else pass; fi
    # With python3 and jq missing as well, a command naming no merge leaves as the filter would
    # have had it leave, and a merge is still refused for the library.
    out="$(lost_gate "$T" "$h" 'ls -la' "$NOPY")"
    if [ "$out" = "$silent_pass" ]; then pass; else fail "$h with lib/$lost, python3 and jq missing did not pass a command that names no merge in silence: $out"; fi
    out="$(lost_gate "$T" "$h" 'gh pr merge 7 --squash' "$NOPY")"
    if names_filter "$out"; then pass; else fail "$h with lib/$lost, python3 and jq missing did not refuse a merge with exit 2, naming lib/merge-first-words.sh: $out"; fi
  done <<< "$merge_gates"
  # The lessons review's gate also judges a command naming its records, before it asks about a merge.
  out="$(lost_gate "$T" pr-review-gate.sh 'cat x/helper-key')"
  if names_filter "$out"; then pass; else fail "pr-review-gate.sh with lib/$lost missing did not refuse a command naming a record with exit 2, naming lib/merge-first-words.sh: $out"; fi
done

echo "merge-script-route: every merge gate with nothing to cut a command into words (#3772)"

# With lib/shell-words.py gone the reader loads and cuts nothing, so each gate judges the script a
# command runs by its words. The file is still found behind a shell's options.
T="$WORK/nowords"
mkdir -p "$T"
cp -RL "$HOOK_DIR/lib" "$T/lib"
rm -f "$T/lib/shell-words.py"
# Refused as a script judged by its words, or for the library a gate reads the merge's folder
# with: either way by a gate that had nothing to cut the command with.
by_words() {
  refused "$1" && { holds "$1" "nothing here could read its commands" || holds "$1" "lib/shell-words.py is missing" || holds "$1" "dev update registry"; }
}
words_n=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  cp "$HOOK_DIR/$h" "$T/$h"
  out="$(lost_gate "$T" "$h" 'bash ./ship.sh')"
  if by_words "$out"; then pass; else fail "control: $h with lib/shell-words.py missing let through a command that runs a merging script: $out"; fi
  out="$(lost_gate "$T" "$h" 'bash -o errexit ./ship.sh')"
  if by_words "$out"; then pass; else fail "$h with lib/shell-words.py missing let through a merging script run behind an option that takes a value: $out"; fi
  if holds "$out" "nothing here could read its commands"; then words_n=$((words_n + 1)); fi
  out="$(lost_gate "$T" "$h" 'bash +x ./ship.sh')"
  if by_words "$out"; then pass; else fail "$h with lib/shell-words.py missing let through a merging script run behind a flag written with a plus: $out"; fi
  out="$(lost_gate "$T" "$h" 'bash -o errexit ./quiet.sh')"
  if refused "$out"; then fail "control: $h with lib/shell-words.py missing refused a script that merges nothing, run behind an option that takes a value: $out"; else pass; fi
done <<< "$merge_gates"
if [ "$words_n" -ge 2 ]; then pass; else fail "control: fewer than two gates said the script behind an option was judged by its words, so the rows above are not about that reading: $words_n"; fi

echo "merge-script-route: every merge gate with a library of the reader missing (#3772)"

# The reader does not load without some of the libraries it loads in turn, and a gate that cannot
# load it refuses a merge naming the file that stopped the load, so the refusal is true whichever
# file is gone. Which libraries those are is found here, by taking each one the installer brings
# with the reader away in turn, so a library the reader comes to need is asked of every gate
# without a list anybody has to keep.
python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$WORK/readerset" merge-target.sh >/dev/null 2>&1 \
  || fail "lib/install-hook-libs.py could not install the reader with every library it loads"
gone_n=0
stops=""
for f in "$WORK/readerset"/*.sh; do
  [ -f "$f" ] || continue
  lost="${f##*/}"
  gone_n=$((gone_n + 1))
  T="$WORK/gone$gone_n"
  mkdir -p "$T"
  cp -RL "$HOOK_DIR/lib" "$T/lib"
  rm -f "$T/lib/$lost"
  # The copy is loaded by a script beside it, run as a process of its own, so no path made at run
  # time is sourced from here.
  printf '%s\n' '. "${BASH_SOURCE[0]%/*}/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null' > "$T/lib/drive-load.sh"
  if bash "$T/lib/drive-load.sh"; then continue; fi
  stops="$stops $lost"
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    cp "$HOOK_DIR/$h" "$T/$h"
    out="$(lost_gate "$T" "$h" 'gh pr merge 7 --squash')"
    if holds "$out" "exit=2" && holds "$out" "lib/$lost"; then pass
    else fail "$h with lib/$lost missing, which stops the reader loading, did not refuse a merge with exit 2 naming lib/$lost: $out"; fi
  done <<< "$merge_gates"
  # Outside that list, the hooks below load the reader and say so when it does not load: the
  # Monitor's gate refuses, and the review started after a push, which can stop nothing, says it
  # did not run.
  cp "$HOOK_DIR/monitor-action-gate.sh" "$T/monitor-action-gate.sh"
  out="$(lost_gate "$T" monitor-action-gate.sh 'gh pr merge 7 --squash' "" Monitor)"
  if holds "$out" "exit=2" && holds "$out" "lib/merge-target.sh did not load" && holds "$out" "lib/$lost"; then pass
  else fail "monitor-action-gate.sh with lib/$lost missing, which stops the reader loading, did not refuse a Monitor's merge with exit 2 naming lib/$lost: $out"; fi
  cp "$HOOK_DIR/ai-review-on-push.sh" "$T/ai-review-on-push.sh"
  out="$(lost_gate "$T" ai-review-on-push.sh 'git push origin main')"
  if holds "$out" "exit=0" && holds "$out" "LESSONS REVIEW ON PUSH DID NOT RUN" && holds "$out" "could not load lib/merge-target.sh" && holds "$out" "lib/$lost"; then pass
  else fail "ai-review-on-push.sh with lib/$lost missing, which stops the reader loading, did not say after a push that it did not run, naming lib/$lost: $out"; fi
done
# The control: the search above found the libraries it is known to find, so a search that found
# none did not pass every gate by asking nothing.
if holds "$stops " " merge-target.sh " && holds "$stops " " push-scope.sh "; then pass
else fail "control: taking each library away in turn did not find that the reader stops loading without itself and without lib/push-scope.sh; it found:$stops"; fi


script_route_result
