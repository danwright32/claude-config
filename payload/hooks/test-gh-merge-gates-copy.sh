#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no stand in gh. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$HOOK_DIR/lib/gh-merge-gates-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/gh-merge-gates-harness.sh is missing, so there is no stand in gh and no guard to run a merge through. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_tests_through "$HOOK_DIR/bin/gh" "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/lib/settings-file.sh" "$HOOK_DIR/lib/gh-stdin-words.txt" "$HOOK_DIR/lib/merge-selector.py" "$HOOK_DIR/work_names_publish_gate.py" "$HOOK_DIR/block-red-merge.sh" "$HOOK_DIR/check-work-names-merge.sh" "$HOOK_DIR/pr-review-gate.sh" "$HOOK_DIR/require-changelog-tag.sh" "$HOOK_DIR/require-verification-run.sh"
gmg_world
gmg_doc_files
gmg_copy_aliases

echo "gh-merge-gates: what the guard does with each answer a gate can give (#4485)"

TREE="$WORK/tree"; T_HOOKS="$TREE/hooks"
mkdir -p "$T_HOOKS/bin"
cp "$HOOK_DIR/bin/gh" "$T_HOOKS/bin/gh"
cp -RL "$HOOK_DIR/lib" "$T_HOOKS/lib"
cat > "$T_HOOKS/work_names_publish_gate.py" <<'PY'
import os, sys
real = sys.argv[sys.argv.index("--gh") + 1]
os.execv(real, [real] + sys.argv[sys.argv.index("--") + 1:])
PY
ASKED="$TREE/asked"; mkdir -p "$ASKED"
stand_gate() {
  cat > "$T_HOOKS/$1" <<EOF
#!/usr/bin/env bash
# A stand in merge gate. It is listed as one because its file names mt_runs_merge.
cat >> "$ASKED/$1"
$2
EOF
}
DENY='{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"the stand in gate says no"}}'
stand_gate allows.sh 'exit 0'
stand_gate allows-too.sh 'exit 0'
stand_gate denies.sh "printf '%s\n' '$DENY'; exit 0"
stand_gate exits-two.sh 'echo "the stand in gate refuses on stderr" >&2; exit 2'
stand_gate asks.sh "printf '%s\n' '$DENY' | sed 's/\"deny\"/\"ask\"/'; exit 0"
stand_gate denies-noisily.sh "echo 'a warning beside the answer' >&2; printf '%s\n' '$DENY'; exit 0"
stand_gate allows-and-says.sh "printf '%s\n' '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"additionalContext\":\"the stand in gate wants this read\"}}'; exit 0"
stand_gate merges.sh 'gh pr merge 8 --squash 2>&1 | grep -q "a gate only reads" && exit 0; echo "the merge a gate ran was not refused" >&2; exit 2'
printf '#!/usr/bin/env bash\ncat >> "%s/not-a-gate.sh"\necho "a hook that is no merge gate was asked" >&2\nexit 2\n' "$ASKED" > "$T_HOOKS/not-a-gate.sh"

. "$HOOK_DIR/lib/settings-file.sh"
T_SETTINGS="$TREE/$(basename "$(hook_settings_file "$HOOK_DIR/..")")"
tree_gates() {
  rm -f "$ASKED"/*
  : > "$CALLS"; rm -f "$STDIN_SEEN"
  printf '%s\n' "$@" | jq -R . | jq -s '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[.[] | {type:"command",command:("__CLAUDE_HOME__/hooks/" + .)}]},{matcher:"Write",hooks:[{type:"command",command:"__CLAUDE_HOME__/hooks/exits-two.sh"}]}]}}' > "$T_SETTINGS"
}
T_GUARDED="$T_HOOKS/bin:$WORK/real:$PATH"
copy() {
  local out rc
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$T_GUARDED" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
copy_bare() {
  (cd "$FEAT" && env -i HOME="$WORK/home" PATH="$T_GUARDED" "$@" >/dev/null 2>&1)
}
asked() { [ -s "$ASKED/$1" ]; }

tree_gates allows.sh not-a-gate.sh allows-too.sh
out="$(FAKE_MERGE_RC=7 copy gh pr merge 7 --squash --subject "it's two words")"
if called "pr merge 7 --squash --subject it's two words"; then pass; else fail "an allowed merge did not reach gh with its arguments: $out [$(cat "$CALLS")]"; fi
if holds "$out" "exit=7"; then pass; else fail "an allowed merge did not come back with gh's own exit code 7: $out"; fi
if holds "$out" "the stand in gh merged"; then pass; else fail "an allowed merge did not come back with gh's own output: $out"; fi
if asked allows.sh && asked allows-too.sh; then pass; else fail "an allowed merge was not put to every merge gate listed: $(ls "$ASKED")"; fi
if asked not-a-gate.sh; then fail "a hook whose file asks the reader nothing was asked as a merge gate"; else pass; fi
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null)"
case "$seen" in *"gh pr merge 7 --squash --subject 'it'\\''s two words'") pass ;; *) fail "the gate was not handed the merge as a typed command: [$seen]" ;; esac
if [ "$(jq -r '.cwd' "$ASKED/allows.sh" 2>/dev/null)" = "$FEAT" ] && [ "$(jq -r '.tool_name' "$ASKED/allows.sh" 2>/dev/null)" = Bash ]; then pass
else fail "the gate's payload does not name Bash and the folder the merge runs in: $(cat "$ASKED/allows.sh")"; fi

tree_gates allows.sh
out="$(printf 'a body on standard input' | copy gh pr merge 7 --squash --body-file -)"
if [ "$(cat "$STDIN_SEEN" 2>/dev/null)" = "a body on standard input" ]; then pass; else fail "an allowed merge's standard input did not reach gh: [$(cat "$STDIN_SEEN" 2>/dev/null)] $out"; fi

stop_row() {
  local what="$1" word="$2" out; shift 2
  tree_gates "$@"
  out="$(copy gh pr merge 7 --squash)"
  if holds "$out" "exit=0"; then fail "$what: the merge was not refused: $out"; return; fi
  if called "pr merge"; then fail "$what: the merge reached gh: $(cat "$CALLS")"; return; fi
  if holds "$out" "$word"; then pass; else fail "$what: the refusal does not say [$word]: $out"; fi
}
stop_row "a gate that denies" "the stand in gate says no" allows.sh denies.sh
stop_row "a gate that denies, named" "denies.sh" allows.sh denies.sh
stop_row "a gate that exits 2" "the stand in gate refuses on stderr" exits-two.sh allows.sh
stop_row "a gate that asks, with nobody to ask" "the stand in gate says no" asks.sh
stop_row "a gate that denies beside other output" "the stand in gate says no" denies-noisily.sh
stop_row "no merge gate listed" "found no merge gate to ask" not-a-gate.sh
tree_gates allows.sh
rm -f "$T_SETTINGS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "found no merge gate to ask"; then pass; else fail "no settings file beside the hooks: the merge was not refused for it: $out"; fi

tree_gates merges.sh
out="$(copy gh pr merge 7 --squash)"
if called "pr merge 8"; then fail "a merge a gate ran itself reached gh: $(cat "$CALLS")"; else pass; fi
if called "pr merge 7 --squash" && holds "$out" "exit=0"; then pass; else fail "the gate that ran a merge was told it was refused and allowed the call, and the call did not run: $out"; fi

tree_gates allows-and-says.sh
out="$(copy gh pr merge 7 --squash)"
if called "pr merge 7 --squash" && holds "$out" "the stand in gate wants this read"; then pass; else fail "what an allowing gate wanted read was not said, or the merge did not run: $out"; fi

spent="$(sed -n 's/^BUDGET_SPENT="\(.*\)"$/\1/p' "$HOOK_DIR/check-work-names-merge.sh")"; spent="${spent//\$READ_DEADLINE/15}"
if holds "$spent" "seconds was spent"; then pass; else fail "control: check-work-names-merge.sh no longer says in BUDGET_SPENT that its read budget was spent, so the rows below ask about a sentence no gate writes: [$spent]"; fi
jq -nc --arg r "Refusing to merge PR #7: $spent." '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' > "$TREE/spent.json"
stand_gate out-of-time-once.sh "[ -e '$TREE/once.done' ] && exit 0; : > '$TREE/once.done'; cat '$TREE/spent.json'; exit 0"
stand_gate out-of-time.sh "cat '$TREE/spent.json'; exit 0"
asks() { grep -o '"hook_event_name"' "$ASKED/$1" 2>/dev/null | wc -l | tr -d ' '; }
mkdir -p "$TREE/sleepbin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s/slept"\n' "$TREE" > "$TREE/sleepbin/sleep"
chmod +x "$TREE/sleepbin/sleep"
copy_waits() {
  local out rc
  rm -f "$TREE/slept" "$TREE/once.done"
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$T_HOOKS/bin:$TREE/sleepbin:$WORK/real:$PATH" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}

tree_gates allows.sh out-of-time-once.sh
out="$(copy_waits gh pr merge 7 --squash)"
if called "pr merge 7 --squash" && holds "$out" "exit=0"; then pass; else fail "a gate that ran out of time once and then allowed: the merge did not run: $out"; fi
if [ "$(asks out-of-time-once.sh)" = 2 ]; then pass; else fail "a gate that ran out of time once was asked $(asks out-of-time-once.sh) times, not 2"; fi
if holds "$out" "ran out of its own time"; then pass; else fail "asking a gate again was not said: $out"; fi
if [ "$(cat "$TREE/slept" 2>/dev/null)" = 30 ]; then pass; else fail "the wait before asking again was not one of 30 seconds: [$(cat "$TREE/slept" 2>/dev/null)]"; fi

tree_gates out-of-time.sh
out="$(copy_waits gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge"; then pass; else fail "a gate that never has the time: the merge was not refused: $out"; fi
if [ "$(asks out-of-time.sh)" = 4 ]; then pass; else fail "a gate that never has the time was asked $(asks out-of-time.sh) times, not 4"; fi
if holds "$out" "on each of 4 asks" && holds "$out" "seconds was spent"; then pass; else fail "the refusal does not say how many asks the gate had, or what it said: $out"; fi

tree_gates out-of-time.sh
out="$(MG_GATE_TIMEOUT_TRIES=2 MG_GATE_TIMEOUT_RETRY_SECONDS=7 copy_waits gh pr merge 7 --squash)"
if [ "$(asks out-of-time.sh)" = 2 ] && [ "$(cat "$TREE/slept" 2>/dev/null)" = 7 ]; then pass; else fail "with 2 tries 7 seconds apart set, the gate was asked $(asks out-of-time.sh) times and the waits were [$(cat "$TREE/slept" 2>/dev/null)]"; fi

tree_gates denies.sh
out="$(copy_waits gh pr merge 7 --squash)"
if [ "$(asks denies.sh)" = 1 ] && [ ! -e "$TREE/slept" ]; then pass; else fail "a gate that decided no was asked $(asks denies.sh) times, or waited on: $out"; fi

stand_gate records-env.sh "env > \"$TREE/gate-env\"; exit 0"
tree_gates allows.sh records-env.sh
rm -f "$TREE/gate-env"
copy_bare ALLOW_RED_MERGE=1 SKIP_PR_REVIEW=1 MWR_DELETE_BRANCH=1 PR_REVIEW_READ='a key' GH_REPO=acme/widget UNRELATED=1 gh pr merge 7 --squash
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null)"
case "$seen" in *" gh pr merge 7 --squash") pass ;; *) fail "the words from the environment do not stand in front of the merge: [$seen]" ;; esac
for word in "PR_REVIEW_READ='a key' " "GH_REPO=acme/widget "; do
  if holds "$seen" "$word"; then pass; else fail "the gate was not handed [$word] from the environment: [$seen]"; fi
done
for word in ALLOW_RED_MERGE SKIP_PR_REVIEW MWR_DELETE_BRANCH; do
  if holds "$seen" "$word"; then fail "the word $word in the environment was written into the command a gate reads: [$seen]"; else pass; fi
done
for word in ALLOW_RED_MERGE SKIP_PR_REVIEW; do
  if grep -q -e "^$word=" "$TREE/gate-env" 2>/dev/null; then fail "the override word $word was left in the environment a gate runs in"; else pass; fi
done
if grep -q -e "^UNRELATED=1" "$TREE/gate-env" 2>/dev/null && grep -q -e "^MG_ASKING=1" "$TREE/gate-env" 2>/dev/null; then pass
else fail "control: the gate's environment was not recorded, or lost a variable that is no override, so the rows above read a file that says nothing: [$(tr '\n' ' ' < "$TREE/gate-env" 2>/dev/null)]"; fi
if called "pr merge 7 --squash"; then pass; else fail "a merge every gate allowed did not reach gh because an override word was in the environment: [$(cat "$CALLS")]"; fi
if holds "$seen" "UNRELATED"; then fail "a variable no gate reads was written into the command: [$seen]"; else pass; fi
copy_bare gh pr merge 7 --squash
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null | tail -1)"
if [ "$seen" = "gh pr merge 7 --squash" ]; then pass; else fail "control: with none of those words in the environment the command is not the bare merge: [$seen]"; fi

copy_bare_out() { (cd "$FEAT" && env -i HOME="$WORK/home" PATH="$T_GUARDED" "$@" 2>&1); }
tree_gates denies.sh
out="$(copy_bare_out PR_REVIEW_READ=held-back-value ALLOW_RED_MERGE=1 gh pr merge 7 --squash)"
if holds "$out" "the stand in gate says no" && holds "$out" "PR_REVIEW_READ" && holds "$out" "gh pr merge 7 --squash"; then pass
else fail "the refusal does not say how the call was read, with the names of the words taken from the environment: $out"; fi
if holds "$out" "held-back-value"; then fail "the refusal prints what a variable from the environment holds: $out"; else pass; fi
seen="$(jq -r '.tool_input.command' "$ASKED/denies.sh" 2>/dev/null)"
if holds "$seen" "PR_REVIEW_READ=held-back-value "; then pass; else fail "control: the gate itself was not handed the variable's value, so the row above is about a value nothing carried: [$seen]"; fi

tree_gates exits-two.sh
out="$(copy gh pr view 7 --json mergeable)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable"; then pass; else fail "a read naming the word merge did not reach gh: $out"; fi
if asked exits-two.sh; then fail "a read naming the word merge was put to a merge gate"; else pass; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "gh run list did not reach gh: $out"; fi

tree_gates exits-two.sh
out="$(copy gh api graphql -F query=@look.graphql)"
if holds "$out" "exit=0" && called "api graphql -F query=@look.graphql"; then pass; else fail "a document file that only reads did not reach gh: $out"; fi
out="$(copy gh api graphql --input look.json)"
if holds "$out" "exit=0" && called "api graphql --input look.json"; then pass; else fail "a request body file that only reads did not reach gh: $out"; fi
if asked exits-two.sh; then fail "a document that only reads was put to a merge gate"; else pass; fi
printf '{"query": "query { viewer { login } }"}\n\000\001 and bytes no text holds, with no newline at the end' > "$TREE/sent"
if [ "$(wc -c < "$TREE/sent" | tr -d ' ')" -ge 60 ]; then pass; else fail "control: the bytes to send on standard input were not written: $(wc -c < "$TREE/sent")"; fi
printf '{"query":\t"query { viewer { login } }",\r\n "variables": {"note": "caf\303\251 \342\234\223"}}  ' > "$TREE/sent.json"
if python3 -c 'import json, sys; json.loads(open(sys.argv[1], "rb").read().decode("utf-8"))' "$TREE/sent.json" 2>/dev/null && [ "$(tail -c 1 "$TREE/sent.json")" = " " ]; then pass; else fail "control: the request body to send on standard input is not JSON ending in a space, so the rows below send something else"; fi
for form in "--input -" "-F query=@-"; do
  sent="$TREE/sent"
  [ "$form" = "--input -" ] && sent="$TREE/sent.json"
  tree_gates exits-two.sh
  # shellcheck disable=SC2086 # the form is two words by design
  out="$(copy gh api graphql $form < "$sent")"
  if holds "$out" "exit=0" && called "api graphql $form"; then pass; else fail "standard input that only reads ($form) did not reach gh: $out"; fi
  if cmp -s "$sent" "$STDIN_SEEN"; then pass; else fail "standard input ($form) did not reach gh byte for byte as it was sent: $(wc -c < "$STDIN_SEEN" 2>/dev/null) bytes of $(wc -c < "$sent")"; fi
  if asked exits-two.sh; then fail "standard input that only reads ($form) was put to a merge gate"; else pass; fi
done
tree_gates denies.sh
out="$(copy gh api graphql --input - < "$TREE/sent")"
if ! holds "$out" "exit=0" && ! called "api graphql --input -" && asked denies.sh; then pass; else fail "a request body on standard input that is not JSON was not put to the gates, or reached gh: $out"; fi
mkdir -p "$TREE/tmp"
tree_gates allows.sh
out="$(TMPDIR="$TREE/tmp" copy gh api graphql --input - < "$FEAT/body.json")"
if holds "$out" "exit=0" && called "api graphql --input -"; then pass; else fail "a merge on standard input that every gate allowed did not reach gh as it was made: $out [$(cat "$CALLS")]"; fi
if cmp -s "$FEAT/body.json" "$STDIN_SEEN"; then pass; else fail "a merge on standard input that every gate allowed did not reach gh with the bytes it was sent"; fi
seen="$(jq -r '.tool_input.command' "$ASKED/allows.sh" 2>/dev/null)"
case "$seen" in
  "gh api graphql --input $TREE/tmp/"*) pass ;;
  *) fail "the gate was not handed the call with a file in the place of standard input: [$seen]" ;;
esac
if [ -z "$(ls -A "$TREE/tmp")" ]; then pass; else fail "the file the guard kept standard input in was left behind: $(ls -A "$TREE/tmp")"; fi
tree_gates denies.sh
out="$(TMPDIR="$TREE/tmp" copy gh api graphql --input - < "$FEAT/body.json")"
if ! holds "$out" "exit=0" && ! called "api graphql --input -" && [ -z "$(ls -A "$TREE/tmp")" ]; then pass; else fail "a merge on standard input that a gate refused reached gh, or left the kept file behind: $out [$(ls -A "$TREE/tmp")]"; fi
tree_gates allows.sh
out="$(TMPDIR="$TREE/no-such-folder" copy gh api graphql --input - < "$FEAT/look.json")"
if ! holds "$out" "exit=0" && ! called "api graphql --input -"; then pass; else fail "standard input the guard could not keep: the call was not refused: $out"; fi
if holds "$out" "could not keep" && holds "$out" "standard input"; then pass; else fail "standard input the guard could not keep: the refusal does not say so: $out"; fi
tree_gates exits-two.sh
out="$(copy gh pr view 7 --json mergeable --template - < /dev/null)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable --template -"; then pass; else fail "control: a read with a - among its words did not reach gh: $out"; fi
for form in "--input -" "-F body=@-"; do
  tree_gates exits-two.sh
  # shellcheck disable=SC2086 # the form is two words by design
  out="$(TMPDIR="$TREE/no-such-folder" copy gh api 'repos/{owner}/{repo}/issues/7/comments' $form < "$FEAT/look.json")"
  if ! holds "$out" "was not sent to GitHub" && called "api repos/{owner}/{repo}/issues/7/comments $form" && ! asked exits-two.sh; then pass
  else fail "a call that sends standard input ($form) to a path in the checkout's repository had it kept, or was put to a gate, or did not reach gh: $out [$(cat "$CALLS")]"; fi
done
tree_gates allows.sh
out="$(TMPDIR="$TREE/no-such-folder" copy gh api '{repo}' --input - < "$FEAT/look.json")"
if ! holds "$out" "exit=0" && ! called "api {repo}" && holds "$out" "could not keep"; then pass; else fail "standard input sent to an address that is a placeholder, where the guard could not keep it: the call was not refused for it: $out"; fi
cp "$T_HOOKS/work_names_publish_gate.py" "$T_HOOKS/work_names_publish_gate.py.kept"
cat > "$T_HOOKS/work_names_publish_gate.py" <<PY
import os, sys
if "--alias" in sys.argv:
    os.execv(sys.executable, [sys.executable, "$HOOK_DIR/work_names_publish_gate.py"] + sys.argv[1:])
real = sys.argv[sys.argv.index("--gh") + 1]
os.execv(real, [real] + sys.argv[sys.argv.index("--") + 1:])
PY
for a in cmt cmtf; do
  tree_gates exits-two.sh
  out="$(TMPDIR="$TREE/no-such-folder" copy sh -c "gh $a < look.json")"
  if ! holds "$out" "was not sent to GitHub" && called "$a" && ! asked exits-two.sh; then pass
  else fail "an alias that sends standard input to a path in the checkout's repository ($a) was refused, or was put to a gate, or did not reach gh: $out [$(cat "$CALLS")]"; fi
done
tree_gates allows.sh
out="$(copy sh -c 'gh byrepo < look.json')"
if ! holds "$out" "exit=0" && ! called "byrepo" && holds "$out" "the gh alias byrepo" && holds "$out" "standard input"; then pass
else fail "an alias that sends standard input to an address that is a placeholder was not refused beside the stand in judge: $out [$(cat "$CALLS")]"; fi
mv "$T_HOOKS/work_names_publish_gate.py.kept" "$T_HOOKS/work_names_publish_gate.py"

tree_gates allows.sh
mv "$T_HOOKS/lib/merge-target.sh" "$T_HOOKS/lib/merge-target.sh.gone"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with the reader gone a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "with the reader gone gh run list did not reach gh: $out"; fi
out="$(copy gh pr view 7 --json mergeable)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable"; then pass; else fail "a read naming the word merge needed the reader, which is gone: $out"; fi
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if ! holds "$out" "exit=0" && holds "$out" "could not load"; then pass; else fail "with the reader gone a gh api call naming the word merge was not refused as unread: $out"; fi
mv "$T_HOOKS/lib/merge-target.sh.gone" "$T_HOOKS/lib/merge-target.sh"
stdin_list_refused() {
  local form
  for form in "--input -" "--input=-" "-F query=@-"; do
    : > "$CALLS"
    out="$(copy sh -c "gh api graphql $form < look.json")"
    if ! holds "$out" "exit=0" && ! called "api graphql" && holds "$out" "was not sent to GitHub" && holds "$out" "lib/gh-stdin-words.txt"; then pass
    else fail "with $1, a call that may send GraphQL standard input ($form) was not refused for the list: $out [$(cat "$CALLS")]"; fi
  done
  : > "$CALLS"
  out="$(copy sh -c 'gh api graphql -F query=@look.graphql')"
  if holds "$out" "exit=0" && called "api graphql -F query=@look.graphql"; then pass
  else fail "with $1, a call with no word that could tell gh to read standard input did not reach gh: $out"; fi
}
: > "$CALLS"
out="$(copy sh -c 'gh api graphql --input=- < look.json')"
if holds "$out" "exit=0" && called "api graphql --input=-"; then pass; else fail "control: with the list of standard input spellings in place, a document on standard input that only reads did not reach gh: $out"; fi
mv "$T_HOOKS/lib/gh-stdin-words.txt" "$T_HOOKS/lib/gh-stdin-words.txt.gone"
stdin_list_refused "the list of standard input spellings gone"
printf '# no spelling\n\n' > "$T_HOOKS/lib/gh-stdin-words.txt"
stdin_list_refused "a list of standard input spellings that holds none"
printf '%s\n' '-' '--input=-' '*=@-' '--input' > "$T_HOOKS/lib/gh-stdin-words.txt"
stdin_list_refused "a list holding a spelling that does not end in a dash"
mv "$T_HOOKS/lib/gh-stdin-words.txt.gone" "$T_HOOKS/lib/gh-stdin-words.txt"
mv "$T_HOOKS/lib/merge-gates.sh" "$T_HOOKS/lib/merge-gates.sh.gone"
: > "$CALLS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "with lib/merge-gates.sh gone gh run list did not reach gh: $out"; fi
for form in "-F query=@look.graphql" "--input look.json" "--input -"; do
  : > "$CALLS"
  # shellcheck disable=SC2086 # the form is two words by design
  out="$(copy gh api graphql $form < /dev/null)"
  if ! holds "$out" "exit=0" && ! called "api graphql" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a GraphQL document from a file or standard input ($form) was not refused for it: $out"; fi
done
for addr in /graphql GRAPHQL Graphql %67raphql '{branch}' :branch '{repo}' :repo '{owner}' :owner; do
  for form in "-F query=@look.graphql" "--input -"; do
    : > "$CALLS"
    # shellcheck disable=SC2086 # the form is two words by design
    out="$(copy gh api "$addr" $form < /dev/null)"
    if ! holds "$out" "exit=0" && ! called "api $addr" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a document from a file or standard input ($form) sent to [$addr] was not refused for it: $out"; fi
  done
done
: > "$CALLS"
out="$(copy gh api 'repos/{owner}/{repo}/issues/7/comments' < /dev/null)"
if ! holds "$out" "could not load" && called "api repos/{owner}/{repo}/issues/7/comments"; then pass; else fail "with lib/merge-gates.sh gone a read of a path in the checkout's repository was refused as one that may be a merge: $out"; fi
WRITE_FORMS=("-X PUT repos/acme/widget/issues/7/labels" "-XDELETE repos/acme/widget/git/refs/heads/topic"
  "-X=PATCH repos/acme/widget/pulls/7" "--method POST repos/acme/widget/issues" "--method=PUT repos/acme/widget/issues/7/lock"
  "-iX PUT repos/acme/widget/issues/7/lock" "-iXPUT repos/acme/widget/issues/7/lock"
  "repos/acme/widget/issues/7/comments -f body=hello" "repos/acme/widget/issues/7/comments -fbody=hello"
  "repos/acme/widget/issues/7/comments -F body=hello" "repos/acme/widget/issues/7/comments --raw-field body=hello"
  "repos/acme/widget/issues/7/comments --field body=hello" "-if body=hello repos/acme/widget/issues/7/comments"
  "-iF body=hello repos/acme/widget/issues/7/comments" "repos/acme/widget/issues/7/comments --input look.json"
  "repos/acme/widget/issues/7/comments --input=look.json" "repos/{owner}/{repo}/issues/7/comments --input -"
  "repos/{owner}/{repo}/issues/7/comments -F body=@look.json" "graphql -f query={viewer{login}}")
READ_FORMS=("repos/acme/widget/pulls/7" "repos/acme/widget/pulls/7 --jq .title" "--paginate repos/acme/widget/pulls")
HELPER_SHOWS="$(sed -n -e 's/.*\${out:0:\([0-9][0-9]*\)}.*/\1/p' -e 's/.*\${del:0:\([0-9][0-9]*\)}.*/\1/p' "$HOOK_DIR/lib/merge-when-ready.sh" | sort -n | head -n 1)"
case "$HELPER_SHOWS" in
  ''|*[!0-9]*) fail "control: lib/merge-when-ready.sh no longer cuts a refused call's answer to a length this suite can read, so nothing shows the remedy is inside what it shows: [$HELPER_SHOWS]"; HELPER_SHOWS=0 ;;
  *) pass ;;
esac
writes_refused() {
  local form out
  for form in "-X PATCH repos/acme/widget/pulls/7 -f base=main" "-X DELETE repos/acme/widget/git/refs/heads/topic"; do
    # shellcheck disable=SC2086 # the form is the call's words by design
    out="$(copy gh api $form < /dev/null)"
    if holds "${out:0:$HELPER_SHOWS}" "Reinstall the hooks"; then pass
    else fail "#4650 $1 the merge helper's own write ($form) is refused in words whose first $HELPER_SHOWS characters, all the helper shows, do not say to reinstall the hooks: ${out:0:$HELPER_SHOWS}"; fi
  done
  for form in "${WRITE_FORMS[@]}"; do
    : > "$CALLS"
    # shellcheck disable=SC2086 # the form is the call's words by design
    out="$(copy gh api $form < /dev/null)"
    if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && holds "$out" "could not load" && holds "$out" "can write"; then pass
    else fail "#4650 $1 a gh api call that can write and names no merge ($form) was not refused as one nothing read: $out [$(cat "$CALLS")]"; fi
  done
  for form in "${READ_FORMS[@]}"; do
    : > "$CALLS"
    # shellcheck disable=SC2086 # the form is the call's words by design
    out="$(copy gh api $form < /dev/null)"
    if ! holds "$out" "could not load" && called "api $form"; then pass
    else fail "#4650 control: $1 a gh api call that only reads ($form) was refused, or did not reach gh: $out"; fi
  done
}
. "$HOOK_DIR/lib/merge-first-words.sh"
for form in "${WRITE_FORMS[@]}"; do
  if mfw_api_may_write "gh api $form"; then pass; else fail "#4650 control: mfw_api_may_write does not say [gh api $form] can write, so the guard's last resort is held to a form the filter itself drops"; fi
done
writes_refused "with lib/merge-gates.sh gone"
SPELLED="$WORK/spelled"; mkdir -p "$SPELLED"
SPELLED_ROWS=(); SPELLED_WHAT=()
while IFS=$'\t' read -r api by what c; do
  case "$api" in
    file) printf '%s' "$what" > "$SPELLED/$by" ;;
    rest|graphql) SPELLED_ROWS+=("$c"); SPELLED_WHAT+=("$api, $what") ;;
  esac
done < "$HOOK_DIR/lib/merge-spellings.tsv"
if [ "${#SPELLED_ROWS[@]}" -ge 40 ] && [ -s "$SPELLED/body.json" ] && [ -s "$SPELLED/land.graphql" ]; then pass
else fail "#4650 control: the shared table read as ${#SPELLED_ROWS[@]} rows from $HOOK_DIR/lib/merge-spellings.tsv, or its files were not written"; fi
spelled() {
  local out rc
  out="$(cd "$SPELLED" && HOME="$WORK/home" PATH="$T_GUARDED" bash -c "$1" 2>&1 < /dev/null)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
spelled_refused() {
  local k=0 out
  while [ "$k" -lt "${#SPELLED_ROWS[@]}" ]; do
    : > "$CALLS"
    out="$(spelled "${SPELLED_ROWS[$k]}")"
    if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && holds "$out" "could not load"; then pass
    else fail "#4650 $1 a spelling GitHub serves (${SPELLED_WHAT[$k]}) was not refused as one nothing read: ${SPELLED_ROWS[$k]}: $out [$(cat "$CALLS")]"; fi
    k=$((k + 1))
  done
}
spelled_refused "with lib/merge-gates.sh gone"
MERGE_ADDRS=(repos/acme/widget/pulls/7/MERGE repos/acme/widget/pulls/7/%6Derge 'repos/acme/widget/pulls/7/{repo}' repos/acme/widget/pulls/7/:branch)
for addr in "${MERGE_ADDRS[@]}"; do
  : > "$CALLS"
  out="$(copy gh api -X PUT "$addr")"
  if ! holds "$out" "exit=0" && ! called "api -X PUT" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a PUT of [$addr], which may be a merge endpoint, was not refused for it: $out"; fi
done
mv "$T_HOOKS/lib/merge-first-words.sh" "$T_HOOKS/lib/merge-first-words.sh.gone"
for addr in "${MERGE_ADDRS[@]}"; do
  : > "$CALLS"
  out="$(copy gh api -X PUT "$addr")"
  if ! holds "$out" "exit=0" && ! called "api -X PUT" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh and lib/merge-first-words.sh gone a PUT of [$addr], which may be a merge endpoint, was not refused as unread: $out"; fi
done
writes_refused "with lib/merge-gates.sh and lib/merge-first-words.sh gone"
spelled_refused "with lib/merge-gates.sh and lib/merge-first-words.sh gone"
: > "$CALLS"
out="$(copy gh api 'repos/{owner}/{repo}/issues/7/comments' --input - < /dev/null)"
if ! holds "$out" "exit=0" && ! called "api repos" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh and lib/merge-first-words.sh gone, a call naming a placeholder and standard input was not refused as unread: $out"; fi
: > "$CALLS"
out="$(copy gh api '{repo}' --input - < /dev/null)"
if ! holds "$out" "exit=0" && ! called "api {repo}" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh and lib/merge-first-words.sh gone, standard input sent to an address that is a placeholder was not refused as unread: $out"; fi
mv "$T_HOOKS/lib/merge-first-words.sh.gone" "$T_HOOKS/lib/merge-first-words.sh"
mv "$T_HOOKS/lib/merge-gates.sh.gone" "$T_HOOKS/lib/merge-gates.sh"
mv "$T_HOOKS/lib/merge-first-words.sh" "$T_HOOKS/lib/merge-first-words.sh.kept"
printf '%s\n' 'mfw_may_merge() { case "$1" in *merge*|*Merge*|*enqueuePullRequest*|*push*|*graphql*) return 0 ;; esac; return 1; }' > "$T_HOOKS/lib/merge-first-words.sh"
for addr in graphql /graphql GRAPHQL %67raphql; do
  : > "$CALLS"
  out="$(copy gh api "$addr" --input - < /dev/null)"
  if ! holds "$out" "exit=0" && ! called "api $addr" && holds "$out" "could not load"; then pass; else fail "with a lib/merge-first-words.sh that cannot name a GraphQL address, a request body on standard input sent to [$addr] was not refused for it: $out"; fi
done
: > "$CALLS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with a lib/merge-first-words.sh that cannot name a GraphQL address, a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: with a lib/merge-first-words.sh that cannot name a GraphQL address, gh run list did not reach gh: $out"; fi
printf '%s\n' 'mfw_names_graphql() { case "$1" in *[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*|*%[0-9A-Fa-f][0-9A-Fa-f]*) return 0 ;; esac; return 1; }' >> "$T_HOOKS/lib/merge-first-words.sh"
for addr in repos/acme/widget/pulls/7/MERGE repos/acme/widget/pulls/7/%6Derge 'repos/acme/widget/pulls/7/{repo}'; do
  : > "$CALLS"
  out="$(copy gh api -X PUT "$addr")"
  if ! holds "$out" "exit=0" && ! called "api -X PUT" && holds "$out" "could not load"; then pass; else fail "with a lib/merge-first-words.sh that cannot name a merge endpoint in another spelling, a PUT of [$addr] was not refused for it: $out"; fi
done
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: with a lib/merge-first-words.sh that cannot name a merge endpoint in another spelling, gh run list did not reach gh: $out"; fi
printf '%s\n' 'mfw_names_merge_endpoint() { case "$1" in *api*[Mm][Ee][Rr][Gg][Ee]*) return 0 ;; esac; return 1; }' >> "$T_HOOKS/lib/merge-first-words.sh"
writes_refused "with a lib/merge-first-words.sh that cannot say which calls can write,"
mv "$T_HOOKS/lib/merge-first-words.sh.kept" "$T_HOOKS/lib/merge-first-words.sh"

mv "$T_HOOKS/lib/merge-selector.py" "$T_HOOKS/lib/merge-selector.py.kept"
printf 'import sys\nsys.exit(3)\n' > "$T_HOOKS/lib/merge-selector.py"
tree_gates denies.sh
: > "$CALLS"
out="$(copy gh api -X PUT repos/acme/widget/pulls/7/merge)"
if ! holds "$out" "exit=0" && ! called "pulls/7/merge" && asked denies.sh; then pass; else fail "with a reader that stops, a merge through the REST endpoint was not put to the gates, or reached gh: $out [$(cat "$CALLS")]"; fi
tree_gates denies.sh
: > "$CALLS"
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if ! holds "$out" "exit=0" && asked denies.sh; then pass; else fail "with a reader that stops, a gh api call that names the word merge was run unread: $out"; fi
k=0
while [ "$k" -lt "${#SPELLED_ROWS[@]}" ]; do
  tree_gates denies.sh
  out="$(spelled "${SPELLED_ROWS[$k]}")"
  if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && asked denies.sh; then pass
  else fail "#4650 with a reader that stops, a spelling GitHub serves (${SPELLED_WHAT[$k]}) was not put to the gates, or reached gh: ${SPELLED_ROWS[$k]}: $out [$(cat "$CALLS")]"; fi
  k=$((k + 1))
done
tree_gates denies.sh
out="$(spelled 'gh api repos/acme/widget/pulls/7')"
if holds "$out" "exit=0" && ! asked denies.sh && called "api repos/acme/widget/pulls/7"; then pass
else fail "#4650 control: with a reader that stops, a read through gh api, which no filter sends on, was put to a gate or did not reach gh, so the rows above show nothing about the filter: $out"; fi
mv "$T_HOOKS/lib/merge-selector.py.kept" "$T_HOOKS/lib/merge-selector.py"
tree_gates exits-two.sh
: > "$CALLS"
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if holds "$out" "exit=0" && ! asked exits-two.sh; then pass; else fail "control: with the reader back, a gh api call that names the word merge and merges nothing did not run, or was put to a gate: $out"; fi
k=0
while [ "$k" -lt "${#SPELLED_ROWS[@]}" ]; do
  tree_gates denies.sh
  out="$(spelled "${SPELLED_ROWS[$k]}")"
  if ! holds "$out" "exit=0" && [ ! -s "$CALLS" ] && asked denies.sh; then pass
  else fail "#4650 with the reader that ships, a spelling GitHub serves (${SPELLED_WHAT[$k]}) was not put to the gates as a merge, or reached gh: ${SPELLED_ROWS[$k]}: $out [$(cat "$CALLS")]"; fi
  k=$((k + 1))
done
tree_gates denies.sh
out="$(spelled 'gh api -X DELETE repos/acme/widget/git/refs/heads/topic')"
if holds "$out" "exit=0" && ! asked denies.sh && called "api -X DELETE repos/acme/widget/git/refs/heads/topic"; then pass
else fail "#4650 control: with the reader that ships, a gh api write that merges nothing was put to a gate or did not reach gh, so the rows above show nothing about what the reader names a merge: $out"; fi

own="$(bash -c '. "$1" && printf "%s" "$MG_GH_OWN"' _ "$HOOK_DIR/lib/merge-gates.sh" 2>&1)"
builtin_words="$(sed -n '/^BUILTIN = frozenset("""/,/""".split())/p' "$HOOK_DIR/work_names_publish_gate.py" | sed -e 's/^BUILTIN = frozenset("""//' -e 's/""".split()).*$//' | tr '\n' ' ')"
if [ "$(printf '%s\n' $builtin_words | grep -c .)" -ge 30 ] && holds " $builtin_words " " pr " && holds " $builtin_words " " api "; then pass
else fail "control: the alias reader's list of gh's own commands was not read, so the rows below compare with nothing: [$builtin_words]"; fi
n_own=0
for w in $own; do
  n_own=$((n_own + 1))
  if holds " $builtin_words " " $w "; then pass; else fail "the guard lists [$w] as one of gh's own commands, and the alias reader (BUILTIN in work_names_publish_gate.py) does not, so an alias of that name would never be read"; fi
done
if [ "$n_own" -ge 30 ]; then pass; else fail "control: the guard's list of gh's own commands holds $n_own words, so the rows above held few of them: [$own]"; fi
for w in pr issue api repo run release; do
  if holds " $own " " $w "; then pass; else fail "the guard's list of gh's own commands lacks [$w], so every such call would start the alias reader"; fi
done

echo "gh-merge-gates: every word a real gate reads from a command's text is written there (#4485)"

listed="$merge_gates"
if holds "$listed" "block-red-merge.sh" && holds "$listed" "pr-review-gate.sh" && holds "$listed" "require-changelog-tag.sh"; then pass
else fail "control: the list of merge gates, lib/merge-gates.sh's, lacks the red checks, review or changelog gate: [$listed]"; fi
words="$( { printf '%s\n' "$listed" | sed "s#^#$HOOK_DIR/#"; printf '%s\n' "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh"; } \
  | while IFS= read -r f; do [ -f "$f" ] && grep -o -E '\*[A-Z][A-Z0-9_]+=' "$f"; done | tr -d '*=' | sort -u; echo PR_REVIEW_READ )"
word_count="$(printf '%s\n' "$words" | grep -c .)"
if [ "$word_count" -ge 9 ] && holds "$words" "ALLOW_RED_MERGE" && holds "$words" "SKIP_PR_REVIEW"; then pass
else fail "control: only $word_count words were read from the gates' sources, or the known ones are missing: [$words]"; fi
overrides=0
for name in $words; do
  text="$(env -i PATH="$PATH" "$name=1" bash -c '. "$1" && mg_gh_text pr merge 7 && printf "%s|%s" "$MG_TEXT" "$MG_IGNORED"' _ "$HOOK_DIR/lib/merge-gates.sh" 2>&1)"
  case "$name" in
    ALLOW_*|SKIP_*)
      overrides=$((overrides + 1))
      if [ "$text" = "gh pr merge 7|$name" ]; then pass; else fail "$name is an override word a gate reads from a command's text, and the guard did not leave it out and name it as left out: [$text]"; fi ;;
    PR_REVIEW_READ|GIT_DIR|GIT_WORK_TREE)
      if [ "$text" = "$name=1 gh pr merge 7|" ]; then pass; else fail "a gate reads $name= from a command's text, and the guard does not write it there from the environment: [$text]"; fi ;;
    *) fail "a gate reads $name= from a command's text, and this suite does not say whether it is an override the guard leaves out or a word it writes: [$text]" ;;
  esac
done
if [ "$overrides" -ge 6 ]; then pass; else fail "control: only $overrides override words were found among the words the gates read, so the rows above held few of them: [$words]"; fi
helper_words="$(printf '%s\n' "$listed" | sed "s#^#$HOOK_DIR/#" | while IFS= read -r f; do [ -f "$f" ] && grep -o -E '\$\{?MWR_[A-Z0-9_]+' "$f"; done | tr -d '${' | sort -u | tr '\n' ' ')"
if [ "$helper_words" = "MWR_DELETE_BRANCH MWR_LINE_DIR " ]; then pass
else fail "the merge gates' own files read these words of the merge helper from the environment: [$helper_words]. Only MWR_DELETE_BRANCH and MWR_LINE_DIR are known here, so decide whether each new one is an override the guard must take out of a gate's environment (mg__override_name in lib/merge-gates.sh)"; fi

echo "gh-merge-gates: the rule for which hooks are merge gates is written once (#4485)"

mkdir -p "$WORK/nolib/hooks"
cp -RL "$HOOK_DIR/lib" "$WORK/nolib/hooks/lib"
rm -f "$WORK/nolib/hooks/lib/merge-gates.sh"
printf '%s "%s" && mpr_gates; echo "failed=$failed gates=[$merge_gates]"\n' . "$WORK/nolib/hooks/lib/merge-push-route-harness.sh" > "$WORK/nolib/lists-gates.sh"
out="$(HOOK_DIR="$WORK/nolib/hooks" bash "$WORK/nolib/lists-gates.sh" 2>&1)"
if holds "$out" "lib/merge-gates.sh did not load" && holds "$out" "gates=[]" && ! holds "$out" "failed=0"; then pass
else fail "with lib/merge-gates.sh gone the harness did not fail the suite that lists the gates through it: $out"; fi

listing_rule='grep.*mt_(runs_merge|is_pr_merge).*mt_(runs_merge|is_pr_merge)'
scan_in=("$HOOK_DIR")
scan_root="$(bash "$HOOK_DIR/lib/checkout-root.sh" "$HOOK_DIR/.." 2>/dev/null || true)"
if [ -n "$scan_root" ]; then
  for d in "$scan_root/tests" "$scan_root/tools"; do [ -d "$d" ] && scan_in+=("$d"); done
else
  echo "SUITE-PART-UNMEASURED the suites and tools beside the payload, scanned for a second copy of the merge gate rule, because $HOOK_DIR/.. is not the payload of a claude-config checkout"
fi
writers="$(grep -r -I -n -E "$listing_rule" "${scan_in[@]}" 2>/dev/null | grep -v -E '^[^:]*:[0-9]+:[[:space:]]*#' | cut -d: -f1 | sort -u)"
if holds "$writers" "$HOOK_DIR/lib/merge-gates.sh"; then pass
else fail "control: the scan for the rule did not find it in lib/merge-gates.sh, where it is written, so it would find no copy either: [$writers]"; fi
copies="$(printf '%s\n' "$writers" | grep -v -x -F "$HOOK_DIR/lib/merge-gates.sh")"
if [ -z "$copies" ]; then pass
else fail "the rule for which hooks are merge gates is written again outside lib/merge-gates.sh. List the gates with mg_gate_files from that file instead: $(printf '%s' "$copies" | tr '\n' ' ')"; fi


mpr_harness_result
