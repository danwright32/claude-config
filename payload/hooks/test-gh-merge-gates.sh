#!/usr/bin/env bash
# Tests that the guard on gh (bin/gh) asks the merge gates before a merge a program runs
# (claude-config#4485).
#
# Run: bash ~/.claude/hooks/test-gh-merge-gates.sh
#
# The merge gates read a Bash command. A gh that make, python, npm or a Monitor's shell starts is
# found at bin/gh, first on a session's PATH, and no gate is handed it. This suite holds:
#   1. The real gates, asked through the guard, in the world of lib/merge-push-route-harness.sh,
#      whose stand in gh answers that pull request 7's checks failed: a merge run by make, by a
#      python subprocess, by an npm script and by a shell loop is refused with the red checks
#      gate's own words, the same it gives the hook, and never reaches gh, with or without the
#      gate's override word in the program's environment. A read reaches gh.
#   2. A copy of the guard and its libraries beside stand in gates, for what the real gates cannot
#      be made to do in a throwaway world: an allowed merge reaches gh with its arguments, its
#      standard input and its exit code; each way a gate refuses (a deny, an ask, an exit code,
#      a deny beside other output) stops it; a gate that ran out of its own time is asked again;
#      the gate is handed the call as a typed command, with the words that say what the merge is
#      about taken from the environment and no override word, in the command or in the gate's own
#      environment; and a guard that cannot ask (no gate listed, a library gone) refuses a merge
#      and still runs everything else.
#   3. Every word the real gates read from a command's text is sorted: an override, which the
#      guard leaves out, or a word about the merge, which it writes.
#   4. The rule for which hooks are merge gates is written in lib/merge-gates.sh and nowhere else
#      in the hooks, the suites or the tools, and the harness fails a suite when that library
#      did not load.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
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
for tool in jq python3 make; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: $(basename "$0"): $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  }
done
mpr_make_feat
mpr_gates
# The stand in gh answers about acme/widget's pull request 7, so the checkout the merges run in
# names that repository as its remote, and the red checks gate reads the pull request's checks.
git -C "$FEAT" remote set-url origin https://github.com/acme/widget.git

# The gh the guard finds past itself: it records each call, saves what a merge read on standard
# input, exits FAKE_MERGE_RC for a merge, and answers every read as the harness's stand in does.
mkdir -p "$WORK/real"
CALLS="$WORK/gh-calls"; STDIN_SEEN="$WORK/gh-stdin"
cat > "$WORK/real/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALLS"
case "\$*" in
  *"pr merge"*|*"/merge"*|*mergePullRequest*)
    case " \$* " in *" - "*|*" -") cat > "$STDIN_SEEN" ;; esac
    echo "the stand in gh merged: \$*"
    exit "\${FAKE_MERGE_RC:-0}" ;;
esac
exec "$WORK/bin/gh" "\$@"
EOF
chmod +x "$WORK/real/gh"
called() { grep -q -F -e "$1" "$CALLS" 2>/dev/null; }

# ---- 1. the real gates, through the guard ----
echo "gh-merge-gates: a merge a program runs is refused by the real gates (#4485)"

GUARDED="$HOOK_DIR/bin:$WORK/real:$PATH"
through() {  # a command and its words, run in FEAT with the guard first on PATH ; prints its output, then exit=<code>
  local out rc
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$GUARDED" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}

# What the red checks gate tells the hook about this merge, typed: the guard must say the same.
MERGE='gh pr merge 7 --squash'
typed="$(gate block-red-merge.sh "$FEAT" "$MERGE")"
if refused "$typed"; then pass; else fail "control: block-red-merge.sh did not refuse the typed merge of a pull request whose checks failed: $typed"; fi
typed_why="$(printf '%s\n' "$typed" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
if [ "${#typed_why}" -ge 40 ]; then pass; else fail "control: the typed refusal's reason was not read, so the rows below compare with nothing: [$typed]"; fi
if holds "$typed_why" "FAILURE"; then pass; else fail "control: the typed refusal is not about the pull request's failed check, so the rows below are not rows of a red pull request: [$typed_why]"; fi

printf 'land:\n\tgh pr merge 7 --squash\nlook:\n\tgh run list\n' > "$FEAT/Makefile"
cat > "$FEAT/land.py" <<'PY'
import subprocess, sys
sys.exit(subprocess.run(["gh", "pr", "merge", "7", "--squash"]).returncode)
PY
printf '%s\n' '{"name":"stand-in","version":"1.0.0","private":true,"scripts":{"land":"gh pr merge 7 --squash"}}' > "$FEAT/package.json"

red_row() {  # $1 = what runs the merge, the rest = the command
  local what="$1" out; shift
  : > "$CALLS"
  out="$(through "$@")"
  if holds "$out" "exit=0"; then fail "$what: the merge was not refused: $out"; return; fi
  if called "pr merge 7"; then fail "$what: the merge reached gh: $(cat "$CALLS")"; return; fi
  if holds "$out" "block-red-merge.sh"; then pass; else fail "$what: the refusal does not name the gate that refused: $out"; fi
  if holds "$out" "$typed_why"; then pass; else fail "$what: the refusal is not the red checks gate's own message [$typed_why]: $out"; fi
}
red_row "make" make -s land
red_row "a python subprocess" python3 land.py
if command -v npm >/dev/null 2>&1; then
  red_row "an npm script" npm run --silent land
else
  echo "SUITE-PART-UNMEASURED the row of a merge run by an npm script, because npm is not on PATH"
fi
red_row "a Monitor's shell loop" bash -c 'until gh pr merge 7 --squash; do echo "not merged yet"; break; done; gh pr merge 7 --squash'
red_row "a shell handed the command" sh -c 'gh pr merge 7 --squash'

# An override word in the environment is no override to the guard. Typed in front of the merge,
# where the hook reads it, the same word is one to the gate, which is what makes these rows about
# the guard leaving it out.
typed_over="$(gate block-red-merge.sh "$FEAT" "ALLOW_RED_MERGE=1 $MERGE")"
if refused "$typed_over"; then fail "control: block-red-merge.sh refused the typed merge with ALLOW_RED_MERGE=1 in front, so the override rows below would be red for another reason: $typed_over"; else pass; fi
red_row "make, with the override in its environment" env ALLOW_RED_MERGE=1 make -s land
red_row "a python subprocess, with the override in its environment" env ALLOW_RED_MERGE=1 python3 land.py
red_row "a shell that exports the override" bash -c 'export ALLOW_RED_MERGE=1; gh pr merge 7 --squash'
out="$(through env ALLOW_RED_MERGE=1 make -s land)"
if holds "$out" "ALLOW_RED_MERGE" && holds "$out" "left out"; then pass; else fail "the refusal does not say the guard left out the override word it found in the environment: $out"; fi
out="$(through make -s land)"
if holds "$out" "left out"; then fail "control: with no override word in the environment the refusal says one was left out: $out"; else pass; fi

# The GitHub API through gh, which every gate reads as a merge too.
api_row() {  # $1 = what, $2 = a word the call holds, the rest = the command
  local what="$1" word="$2" out; shift 2
  : > "$CALLS"
  out="$(through "$@")"
  if holds "$out" "exit=0"; then fail "$what: the merge was not refused: $out"; return; fi
  if called "$word"; then fail "$what: the merge reached gh: $(cat "$CALLS")"; else pass; fi
  if holds "$out" "this merge was not sent to GitHub"; then pass; else fail "$what: the refusal does not say the merge was not sent: $out"; fi
}
api_row "gh's flags in front of pr merge" "merge 7" sh -c 'gh -R acme/widget pr merge 7 --squash'
api_row "gh's flags between pr and merge" "merge 7" sh -c 'gh pr -R acme/widget merge 7 --squash'
api_row "the REST merge endpoint" "pulls/7/merge" sh -c 'gh api -X PUT repos/acme/widget/pulls/7/merge'
api_row "a GraphQL merge" "mergePullRequest" sh -c 'gh api graphql -f query="mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"'

# The harmless side: a call that is no merge reaches gh, whether or not it names one.
: > "$CALLS"
out="$(through make -s look)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "control: gh run list, run by make, did not reach gh: $out"; fi
: > "$CALLS"
out="$(through sh -c 'gh run view 5 --json mergeable')"
if holds "$out" "exit=0" && called "run view 5 --json mergeable"; then pass; else fail "control: a read naming the word merge did not reach gh: $out"; fi

# ---- 2. a copy of the guard beside stand in gates ----
echo "gh-merge-gates: what the guard does with each answer a gate can give (#4485)"

TREE="$WORK/tree"; T_HOOKS="$TREE/hooks"
mkdir -p "$T_HOOKS/bin"
cp "$HOOK_DIR/bin/gh" "$T_HOOKS/bin/gh"
cp -R "$HOOK_DIR/lib" "$T_HOOKS/lib"
# The work names judge is another suite's: this stands in for it, running gh as the real one does
# for a call it clears.
cat > "$T_HOOKS/work_names_publish_gate.py" <<'PY'
import os, sys
real = sys.argv[sys.argv.index("--gh") + 1]
os.execv(real, [real] + sys.argv[sys.argv.index("--") + 1:])
PY
ASKED="$TREE/asked"; mkdir -p "$ASKED"
stand_gate() {  # $1 = the gate's file name, $2 = what it does once it has recorded the payload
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
# Not a merge gate: it is in the hooks block and its file asks the reader nothing.
printf '#!/usr/bin/env bash\ncat >> "%s/not-a-gate.sh"\necho "a hook that is no merge gate was asked" >&2\nexit 2\n' "$ASKED" > "$T_HOOKS/not-a-gate.sh"

. "$HOOK_DIR/lib/settings-file.sh"
T_SETTINGS="$TREE/$(basename "$(hook_settings_file "$HOOK_DIR/..")")"
tree_gates() {  # the gate files the scratch hooks block registers on Bash
  rm -f "$ASKED"/*
  : > "$CALLS"; rm -f "$STDIN_SEEN"
  printf '%s\n' "$@" | jq -R . | jq -s '{hooks:{PreToolUse:[{matcher:"Bash",hooks:[.[] | {type:"command",command:("__CLAUDE_HOME__/hooks/" + .)}]},{matcher:"Write",hooks:[{type:"command",command:"__CLAUDE_HOME__/hooks/exits-two.sh"}]}]}}' > "$T_SETTINGS"
}
T_GUARDED="$T_HOOKS/bin:$WORK/real:$PATH"
copy() {  # gh and its arguments, run in FEAT through the copy of the guard ; prints its output, then exit=<code>
  local out rc
  out="$(cd "$FEAT" && HOME="$WORK/home" PATH="$T_GUARDED" "$@" 2>&1)"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
# The same with nothing in the environment but the assignments named in front of gh and its words.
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

stop_row() {  # $1 = what, $2 = a word the refusal must hold, the rest = the gates listed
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

# A merge a gate runs while it is being asked is refused where it stands, so asking never asks again.
tree_gates merges.sh
out="$(copy gh pr merge 7 --squash)"
if called "pr merge 8"; then fail "a merge a gate ran itself reached gh: $(cat "$CALLS")"; else pass; fi
if called "pr merge 7 --squash" && holds "$out" "exit=0"; then pass; else fail "the gate that ran a merge was told it was refused and allowed the call, and the call did not run: $out"; fi

tree_gates allows-and-says.sh
out="$(copy gh pr merge 7 --squash)"
if called "pr merge 7 --squash" && holds "$out" "the stand in gate wants this read"; then pass; else fail "what an allowing gate wanted read was not said, or the merge did not run: $out"; fi

# A gate that ran out of its own time decided nothing, so it is asked again, as the merge helper
# asks it again. The sentence is the one a real gate builds, read from its source.
spent="$(sed -n 's/^BUDGET_SPENT="\(.*\)"$/\1/p' "$HOOK_DIR/check-work-names-merge.sh")"; spent="${spent//\$READ_DEADLINE/15}"
if holds "$spent" "seconds was spent"; then pass; else fail "control: check-work-names-merge.sh no longer says in BUDGET_SPENT that its read budget was spent, so the rows below ask about a sentence no gate writes: [$spent]"; fi
jq -nc --arg r "Refusing to merge PR #7: $spent." '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' > "$TREE/spent.json"
stand_gate out-of-time-once.sh "[ -e '$TREE/once.done' ] && exit 0; : > '$TREE/once.done'; cat '$TREE/spent.json'; exit 0"
stand_gate out-of-time.sh "cat '$TREE/spent.json'; exit 0"
asks() { grep -o '"hook_event_name"' "$ASKED/$1" 2>/dev/null | wc -l | tr -d ' '; }
# A sleep that records what it was asked for and returns at once, so no row waits for real.
mkdir -p "$TREE/sleepbin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s/slept"\n' "$TREE" > "$TREE/sleepbin/sleep"
chmod +x "$TREE/sleepbin/sleep"
copy_waits() {  # as copy, with the recording sleep first on PATH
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

# A refusal that is a decision is not asked again.
tree_gates denies.sh
out="$(copy_waits gh pr merge 7 --squash)"
if [ "$(asks denies.sh)" = 1 ] && [ ! -e "$TREE/slept" ]; then pass; else fail "a gate that decided no was asked $(asks denies.sh) times, or waited on: $out"; fi

# The words that say which pull request and which review a typed merge is about are written in
# front of the merge from the environment. An override word (ALLOW_*, SKIP_*) is not: a gate is
# handed none, in the command it reads or in its own environment. A word of the merge helper's
# (MWR_*) is never written into the command either.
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

# A refusal goes to the program's stderr, which a program may log, so it names the words taken from
# the environment and never prints what they hold.
copy_bare_out() { (cd "$FEAT" && env -i HOME="$WORK/home" PATH="$T_GUARDED" "$@" 2>&1); }
tree_gates denies.sh
out="$(copy_bare_out PR_REVIEW_READ=held-back-value ALLOW_RED_MERGE=1 gh pr merge 7 --squash)"
if holds "$out" "the stand in gate says no" && holds "$out" "PR_REVIEW_READ" && holds "$out" "gh pr merge 7 --squash"; then pass
else fail "the refusal does not say how the call was read, with the names of the words taken from the environment: $out"; fi
if holds "$out" "held-back-value"; then fail "the refusal prints what a variable from the environment holds: $out"; else pass; fi
seen="$(jq -r '.tool_input.command' "$ASKED/denies.sh" 2>/dev/null)"
if holds "$seen" "PR_REVIEW_READ=held-back-value "; then pass; else fail "control: the gate itself was not handed the variable's value, so the row above is about a value nothing carried: [$seen]"; fi

# No merge: no gate is asked, and gh runs.
tree_gates exits-two.sh
out="$(copy gh pr view 7 --json mergeable)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable"; then pass; else fail "a read naming the word merge did not reach gh: $out"; fi
if asked exits-two.sh; then fail "a read naming the word merge was put to a merge gate"; else pass; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "gh run list did not reach gh: $out"; fi

# A guard that cannot ask refuses a merge, and still runs what is no merge.
tree_gates allows.sh
mv "$T_HOOKS/lib/merge-target.sh" "$T_HOOKS/lib/merge-target.sh.gone"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with the reader gone a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "with the reader gone gh run list did not reach gh: $out"; fi
# A read that names the word merge and holds neither `merge` nor `api` as an argument of its own
# is answered without the reader, so it runs with the reader gone too.
out="$(copy gh pr view 7 --json mergeable)"
if holds "$out" "exit=0" && called "pr view 7 --json mergeable"; then pass; else fail "a read naming the word merge needed the reader, which is gone: $out"; fi
out="$(copy gh api repos/acme/widget/pulls/7 --jq .mergeable)"
if ! holds "$out" "exit=0" && holds "$out" "could not load"; then pass; else fail "with the reader gone a gh api call naming the word merge was not refused as unread: $out"; fi
mv "$T_HOOKS/lib/merge-target.sh.gone" "$T_HOOKS/lib/merge-target.sh"
mv "$T_HOOKS/lib/merge-gates.sh" "$T_HOOKS/lib/merge-gates.sh.gone"
: > "$CALLS"
out="$(copy gh pr merge 7 --squash)"
if ! holds "$out" "exit=0" && ! called "pr merge" && holds "$out" "could not load"; then pass; else fail "with lib/merge-gates.sh gone a merge was not refused for it: $out"; fi
out="$(copy gh run list)"
if holds "$out" "exit=0" && called "run list"; then pass; else fail "with lib/merge-gates.sh gone gh run list did not reach gh: $out"; fi
mv "$T_HOOKS/lib/merge-gates.sh.gone" "$T_HOOKS/lib/merge-gates.sh"

# ---- 3. the words the real gates read from a command ----
echo "gh-merge-gates: every word a real gate reads from a command's text is written there (#4485)"

# Listed from the gates' own sources and the reader's: a glob of a case that names NAME=, and the
# lessons review's read key, which is read by the assignments in front of the merge.
listed="$merge_gates"
if holds "$listed" "block-red-merge.sh" && holds "$listed" "pr-review-gate.sh" && holds "$listed" "require-changelog-tag.sh"; then pass
else fail "control: the list of merge gates, lib/merge-gates.sh's, lacks the red checks, review or changelog gate: [$listed]"; fi
words="$( { printf '%s\n' "$listed" | sed "s#^#$HOOK_DIR/#"; printf '%s\n' "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh"; } \
  | while IFS= read -r f; do [ -f "$f" ] && grep -o -E '\*[A-Z][A-Z0-9_]+=' "$f"; done | tr -d '*=' | sort -u; echo PR_REVIEW_READ )"
word_count="$(printf '%s\n' "$words" | grep -c .)"
if [ "$word_count" -ge 9 ] && holds "$words" "ALLOW_RED_MERGE" && holds "$words" "SKIP_PR_REVIEW"; then pass
else fail "control: only $word_count words were read from the gates' sources, or the known ones are missing: [$words]"; fi
# Each is either an override, which the guard leaves out, or a word that says what the merge is
# about, which it writes. A word a gate starts reading that is neither kind fails here, so it is
# sorted by somebody and never carried or dropped by default.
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
# The merge helper's words are left in a gate's environment, which is right only while none of
# them is an override there. The one a gate's own file reads today adds a flag to a hint.
helper_words="$(printf '%s\n' "$listed" | sed "s#^#$HOOK_DIR/#" | while IFS= read -r f; do [ -f "$f" ] && grep -o -E '\$\{?MWR_[A-Z0-9_]+' "$f"; done | tr -d '${' | sort -u | tr '\n' ' ')"
if [ "$helper_words" = "MWR_DELETE_BRANCH " ]; then pass
else fail "the merge gates' own files read these words of the merge helper from the environment: [$helper_words]. Only MWR_DELETE_BRANCH is known here, so decide whether each new one is an override the guard must take out of a gate's environment (mg__override_name in lib/merge-gates.sh)"; fi

echo "gh-merge-gates: the rule for which hooks are merge gates is written once (#4485)"

# A suite that lists the gates through the harness loops over the list, so a library that did not
# load must fail the suite: an empty list would ask every row of no gate and pass.
mkdir -p "$WORK/nolib/hooks"
cp -R "$HOOK_DIR/lib" "$WORK/nolib/hooks/lib"
rm -f "$WORK/nolib/hooks/lib/merge-gates.sh"
printf '%s "%s" && mpr_gates; echo "failed=$failed gates=[$merge_gates]"\n' . "$WORK/nolib/hooks/lib/merge-push-route-harness.sh" > "$WORK/nolib/lists-gates.sh"
out="$(HOOK_DIR="$WORK/nolib/hooks" bash "$WORK/nolib/lists-gates.sh" 2>&1)"
if holds "$out" "lib/merge-gates.sh did not load" && holds "$out" "gates=[]" && ! holds "$out" "failed=0"; then pass
else fail "with lib/merge-gates.sh gone the harness did not fail the suite that lists the gates through it: $out"; fi

# The rule is a grep of a hook's file for the reader's two names. A second copy of it lists the
# gates its own way, and a gate one listing knows and another does not is a gate one route skips.
# The folders read are this suite's own and, in the repository, the suites and tools beside it.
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
