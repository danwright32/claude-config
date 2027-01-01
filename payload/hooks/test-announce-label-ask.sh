#!/usr/bin/env bash
# announce-label-ask.sh: a session's ordinary command to put the changelog/announce label on a pull
# request is refused while the post it would sit on is one the merge would refuse, and asks Dan
# nothing (claude-config#6204, replacing the approval of claude-config#3666). The record of the
# wording each announcement merged on is not a session's to write.
#
# The hook is a wrapper around announce_label_gate.py, which holds the rule, the commands it reads and
# its messages, so every case here drives that file through the wrapper, as Claude Code does.
#
# Every case runs the REAL hook with a fake gh first on PATH, in a repository of its own with a
# GitHub remote, and with the record in a folder of the suite's own (ANNOUNCE_APPROVALS_DIR), never
# this Mac's real one. Every repository here is invented.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
# The cases that take his answer about announcing a feature wait for the picker check's verdict,
# never on how fast a loaded machine starts node, as test-db-write-ask.sh says (claude-config#5043).
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export DB_APPLY_PICKER_CHECK_SECONDS="$HANG_S"
HOOK="$DIR/announce-label-ask.sh"
ENTRY="$DIR/lib/changelog-entry.js"
LABEL="changelog/announce"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (${2:0:700})"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no announce-label-ask.sh beside this suite at $DIR, so nothing refuses the announce label on a post the merge would refuse"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$DIR/lib/announce-approval-fixture.sh" 2>/dev/null && declare -F aaf_talk >/dev/null || {
  echo "FAIL: lib/announce-approval-fixture.sh is missing beside this suite, so no session could be built"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
REAL_STORE="${CLAUDE_HOME:-$HOME/.claude}/state/announce-approvals"
# This Mac's real record as it stood before any case ran, and what a line of this suite's names: a
# path under its temporary folder, or one of its two repositories. The last check holds the suite
# to it: aaf_record_untouched, in lib/announce-approval-fixture.sh, which says what that check can
# and cannot see, and whose own cases are in test-announce-approval.sh (#3669).
OWN_MARKS=("path:$WORK" "repo:acme/" "repo:other/repo")
real_before="$(aaf_record_mark "$REAL_STORE")"
# Named as the real one is, so a shell command naming the record names it here too.
STORE="$WORK/state/announce-approvals"
REPO="$WORK/repo"
mkdir -p "$REPO" "$WORK/bin"
( cd "$REPO" && git init -q && git remote add origin "https://github.com/acme/widget.git" )
POST='@here
**Handing a call back**

You can now hand a call back to the queue.

- Press Hand back
- Pick a reason'
BODY="Why.

## Changelog
Agents can now hand a call back to the queue.

## Announcement
$POST

## Testing
ran it"
printf '%s\n' "$BODY" > "$REPO/body.md"
# What GitHub holds for pull request 7, which the fake gh answers with: FAKE_BODY names the file.
printf '%s\n' "$BODY" > "$WORK/github-body.md"
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"auth status"*) printf 'Logged in to github.com account someone (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    [ -z "${FAKE_SLOW:-}" ] || sleep "$FAKE_SLOW"
    [ -n "${FAKE_BODY:-}" ] || { printf 'no pull requests found\n' >&2; exit 1; }
    python3 -c 'import json, sys; print(json.dumps({"number": 7, "url": "https://github.com/acme/widget/pull/7", "body": open(sys.argv[1]).read()}))' "$FAKE_BODY" ;;
  *) printf 'the fake gh was asked something this suite never answers: %s\n' "$*" >&2; exit 1 ;;
esac
SH
chmod +x "$WORK/bin/gh"

hash_text() { printf '%s' "$1" | node "$ENTRY" announcement-hash | python3 -c 'import json, sys; print(json.load(sys.stdin)["hash"])'; }
H="$(hash_text "$POST")"
forget() { rm -rf "$STORE"; }
# call <tool> <tool input json> [cwd]: the hook's answer, as "<decision> rc=<exit>|<reason>|<notice>".
# TALK names a session transcript to carry (session s1, or the one SESSION names); AGENT=1 makes the
# call a subagent's.
call() {
  local body rc
  body="$(python3 -c 'import json, os, sys
d = {"hook_event_name": "PreToolUse", "tool_name": sys.argv[1], "tool_input": json.loads(sys.argv[2]), "cwd": sys.argv[3],
     "session_id": os.environ.get("SESSION") or "s1",
     "transcript_path": os.environ.get("TALK") or (sys.argv[3] + "/no-transcript.jsonl")}
if os.environ.get("AGENT") == "1":
    d["agent_id"] = "a9bba4c0ffee"
print(json.dumps(d))' "$1" "$2" "${3:-$REPO}" \
    | ( cd "${3:-$REPO}" && PATH="$WORK/bin:$PATH" FAKE_BODY="${FAKE_BODY-$WORK/github-body.md}" ANNOUNCE_APPROVALS_DIR="$STORE" bash "$HOOK" 2>"$WORK/stderr" ))"; rc=$?
  printf '%s' "$body" | python3 -c '
import json, sys
t = sys.stdin.read().strip()
try:
    d = json.loads(t) if t else {}
except Exception:
    print("badjson rc=" + sys.argv[1] + "|" + t[:300] + "|", end=""); sys.exit()
h = d.get("hookSpecificOutput") or {}
print(h.get("permissionDecision", "none") + " rc=" + sys.argv[1] + "|" + h.get("permissionDecisionReason", "") + "|" + d.get("systemMessage", ""), end="")' "$rc"
}
# run <command> [cwd]: the hook's answer before that Bash call runs.
run() { call Bash "$(python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1")" "${2:-}"; }
refused() { [[ "$1" == "deny rc=0|"* ]]; }
passed() { [[ "$1" == "none rc=0||" ]]; }
unmergeable() { refused "$1" && [[ "$1" == *"no \`## Announcement\` block"* && "$1" != *"AskUserQuestion"* && "$1" != *"Approve the wording"* ]]; }
no_record() { [ ! -e "$STORE/record.jsonl" ]; }

echo "the label goes on with no approval of Dan's, and never on a post the merge would refuse (#6204)"

EDIT="gh pr edit 7 --add-label $LABEL"
printf 'Why.\n\n## Changelog\nA sentence.\n' > "$WORK/no-block.md"
printf '%s\n' "${BODY/Pick a reason/Pick any reason}" > "$WORK/edited-body.md"
r="$(run "$EDIT")"
check "#6204 the label goes on a pull request carrying its post, with no approval of Dan's on the record" "$(passed "$r" && no_record && echo ok || echo "$r")"
r="$(FAKE_BODY="$WORK/edited-body.md" run "$EDIT")"
check "#6204 and on wording edited since, which nobody is asked about" "$(passed "$r" && no_record && echo ok || echo "$r")"
r="$(FAKE_BODY="$WORK/no-block.md" run "$EDIT")"
check "the label on a description with no Announcement block is refused, saying so, and asks Dan nothing" "$(unmergeable "$r" && echo ok || echo "$r")"
check "it is a refusal, never a question a permission prompt could answer" "$([[ "$r" != ask* ]] && echo ok || echo "$r")"
# GitHub gives no answer: the wording it would leave cannot be read.
r="$(FAKE_BODY="" run "$EDIT")"
check "the label where the description cannot be read from GitHub is refused, saying so" "$(refused "$r" && [[ "$r" == *"could not be read from GitHub"* && "$r" == *"--body-file"* ]] && echo ok || echo "$r")"
check "#6204 and it says what could not be told, with no word of an approval" "$([[ "$r" == *"whether the merge would take it could not be told"* && "$r" != *"approv"* ]] && echo ok || echo "$r")"
mkdir -p "$WORK/no-origin"
r="$(run "gh api --method POST /repos/{owner}/{repo}/issues/7/labels -f labels[]=$LABEL" "$WORK/no-origin")"
check "#6204 the label through the API where the repository cannot be told is refused, with no word of an approval" "$(refused "$r" && [[ "$r" == *"so the pull request it labels could not be read"* && "$r" == *"repos/owner/name/issues/"* && "$r" != *"approv"* ]] && echo ok || echo "$r")"
# A GitHub that does not answer is refused in the hook's own words at its own bound (shortened here
# so no case waits on a clock), and the gh left running does not hold the hook open.
wall_begin label-ask-slow-github
r="$(FAKE_SLOW=30 ANNOUNCE_LABEL_GITHUB_SECONDS=1 run "$EDIT")"
wall_within 4 30; label_ask_rc=$?
check "a GitHub that does not answer is refused at the hook's own bound, saying so" "$(refused "$r" && [[ "$r" == *"did not answer in 1 seconds"* && "$r" == *"--body-file"* ]] && echo ok || echo "$r")"
check "and the hook does not wait on the gh it left behind" "$([ "$label_ask_rc" = 0 ] && echo ok || echo "$WALL_SAID")"

# Every ordinary spelling of the same thing is read: refused over a description with no post, and
# let through over one that carries it.
for cmd in "gh pr edit 7 --add-label=$LABEL" "gh pr edit 7 --add-label bug,$LABEL" "gh pr edit 7 --add-label Changelog/Announce" \
           "gh pr edit --add-label $LABEL" "gh pr edit https://github.com/acme/widget/pull/7 --add-label $LABEL" \
           "gh pr edit 7 -R acme/widget --add-label $LABEL" "gh issue edit 7 --add-label $LABEL" \
           "cd $REPO && gh pr edit 7 --add-label $LABEL" "bash -c 'gh pr edit 7 --add-label $LABEL'" \
           "gh api repos/acme/widget/issues/7/labels -f 'labels[]=$LABEL'" "gh api --method POST /repos/{owner}/{repo}/issues/7/labels -f labels[]=$LABEL" \
           "gh api repos/acme/widget/issues/7/labels --input - <<< '{\"labels\": [\"$LABEL\"]}'"; do
  r="$(FAKE_BODY="$WORK/no-block.md" run "$cmd")"
  check "refused over a description with no post: $cmd" "$(unmergeable "$r" && echo ok || echo "$r")"
  r="$(run "$cmd")"
  check "#6204 still possible with no approval, over a description carrying its post: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done
# A pair of braces both shells expand makes the label's name in a command that holds it nowhere
# (claude-config#5178): they run the first of these as gh pr edit 7 --add-label=changelog/announce
# --add-label=changelog/a.
BRACED="gh pr edit 7 --add-label=changelog/a{nnounce,}"
r="$(FAKE_BODY="$WORK/no-block.md" run "$BRACED")"
check "#5178 the label's name made by a pair of braces is refused over a description with no post" "$(unmergeable "$r" && echo ok || echo "$r")"
r="$(run "$BRACED")"
check "#5178 and still possible over a description carrying its post" "$(passed "$r" && echo ok || echo "$r")"
r="$(FAKE_BODY="$WORK/no-block.md" run "gh pr edit 7 --add-label=changelog/announce --add-label=changelog/a")"
check "#5178 control: the command that pair makes, typed plain, is refused" "$(unmergeable "$r" && echo ok || echo "$r")"
r="$(FAKE_BODY="$WORK/no-block.md" run "gh pr edit 7 --add-label=bug{,fix}")"
check "#5178 control: a pair that makes other labels passes" "$(passed "$r" && echo ok || echo "$r")"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_HOOK="$HOOK"
for bp_how in gone cut; do
  hooks_without "$WORK/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORK/bp-$bp_how"
  HOOK="$WORK/bp-$bp_how/announce-label-ask.sh"
  r="$(FAKE_BODY="$WORK/no-block.md" run "$BRACED")"
  check "#5178 the label's name made by a pair of braces is refused over a description with no post, with lib/brace-pair.sh $bp_how" "$(unmergeable "$r" && echo ok || echo "$r")"
  r="$(FAKE_BODY="$WORK/no-block.md" run "gh pr edit 7 --add-label=bug{,fix}")"
  check "#5178 control: a pair that makes other labels passes, with lib/brace-pair.sh $bp_how" "$(passed "$r" && echo ok || echo "$r")"
done
HOOK="$KEPT_HOOK"

echo "the wording a create or an edit would leave is read from the command"
CREATE="gh pr create --title T --label $LABEL"
cp "$WORK/no-block.md" "$REPO/bad.md"
for cmd in "$CREATE --body-file body.md" "$CREATE --body-file $REPO/body.md" "$CREATE -F body.md" "gh pr new -t T -l $LABEL -F body.md" \
           "gh pr create -t T -dl $LABEL -F body.md" \
           "gh pr edit 7 --add-label $LABEL --body-file body.md"; do
  r="$(run "${cmd//body.md/bad.md}")"
  check "refused over a file with no post, whatever GitHub holds: $cmd" "$(unmergeable "$r" && echo ok || echo "$r")"
  r="$(FAKE_BODY="$WORK/no-block.md" run "$cmd")"
  check "#6204 still possible with no approval, read from the file and not from GitHub: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done
# The description in single quotes, its lines as they are: a shell reads no \n inside any quotes.
r="$(run "$CREATE --body '$BODY'")"
check "#6204 still possible: a description given with --body carrying its post, with no approval" "$(passed "$r" && echo ok || echo "$r")"
r="$(run "$CREATE --body 'Why we did it.'")"
check "a description given with --body that carries no post is refused" "$(unmergeable "$r" && echo ok || echo "$r")"
# A form the wording cannot be read from is refused with the form to use, whatever the wording.
for cmd in "$CREATE --fill" "$CREATE" "$CREATE --body-file -" "cat body.md | $CREATE -F -" "$CREATE --template bug.md" \
           "printf 'x' > body.md && $CREATE --body-file body.md" "$CREATE --body-file \$BODY_FILE_NOBODY_SET" \
           "gh pr edit 7 8 --add-label $LABEL"; do
  r="$(run "$cmd")"
  check "a form the wording cannot be read from is refused with the form to use: $cmd" "$(refused "$r" && [[ "$r" == *"--body-file <file>"* || "$r" == *"one pull request"* ]] && echo ok || echo "$r")"
done
# An edit whose own description cannot be read (empty, or opening with a dash, which reads as a flag)
# is never judged by what GitHub holds now, since the command replaces that.
for cmd in "gh pr edit 7 --add-label $LABEL --body-file=" \
           "gh pr edit 7 --add-label $LABEL --body ''" "gh pr edit 7 --add-label $LABEL --body '- one
## Announcement
other wording'" "gh pr edit 7 --add-label $LABEL -b ''" "gh pr edit 7 --add-label $LABEL --body-file ''"; do
  r="$(run "$cmd")"
  check "an edit whose own description cannot be read is refused, whatever GitHub holds: ${cmd:0:60}" "$(refused "$r" && [[ "$r" == *"--body-file <file>"* && "$r" != *"has no \`## Announcement\`"* ]] && echo ok || echo "$r")"
done
# An empty description glued to its flag (--body=, -b=) IS read: the command would leave an empty
# description, so the refusal says what is true of it, that it leaves no Announcement block, and the
# wording GitHub holds now does not carry it through.
for cmd in "gh pr edit 7 --add-label $LABEL --body=" "gh pr edit 7 --add-label $LABEL -b="; do
  r="$(run "$cmd")"
  check "an edit that empties the description is refused, saying it leaves no Announcement block, whatever GitHub holds: $cmd" "$(refused "$r" && [[ "$r" == *"the description it would leave has no \`## Announcement\` block"* ]] && echo ok || echo "$r")"
done
# The label added after another write in the same call: what GitHub holds now is not what it would sit on.
for cmd in "gh pr edit 7 --body-file body.md && gh pr edit 7 --add-label $LABEL" "gh api -X PATCH repos/acme/widget/pulls/7 -f body=x; gh pr edit 7 --add-label $LABEL" \
           "gh pr edit 7 --add-label $LABEL && gh issue edit 7 --body other"; do
  r="$(run "$cmd")"
  check "the label added beside another GitHub write in one call is refused, saying to give it a command of its own: $cmd" "$(refused "$r" && [[ "$r" == *"a command of its own"* ]] && echo ok || echo "$r")"
done
# Each command putting the label on is judged by reads of its own, so one call holds one of them:
# the hook's time is then bounded whatever the call holds.
for cmd in "$CREATE --body-file body.md && gh pr create --title U --label $LABEL --body-file body.md" \
           "$CREATE --body-file body.md; gh pr edit 7 --add-label $LABEL --body-file body.md" \
           "gh api repos/acme/widget/issues/7/labels -f 'labels[]=$LABEL' && gh api repos/acme/widget/issues/8/labels -f 'labels[]=$LABEL'"; do
  r="$(run "$cmd")"
  check "a call putting the label on in more than one command is refused, saying one per command: ${cmd:0:70}" "$(refused "$r" && [[ "$r" == *"in more than one command"* && "$r" == *"gh pr edit <number> --add-label $LABEL"* ]] && echo ok || echo "$r")"
done
r="$(run "gh pr view 7 --json labels && gh pr edit 7 --add-label $LABEL")"
check "still possible: the label added after a command that only reads" "$(passed "$r" && echo ok || echo "$r")"
mkdir -p "$WORK/norepo"; cp "$REPO/body.md" "$WORK/norepo/body.md"
r="$(run "$CREATE --body-file body.md" "$WORK/norepo")"
check "#6204 a create in a folder whose repository cannot be told goes through: no approval is looked up for it" "$(passed "$r" && echo ok || echo "$r")"
check "#6204 none of these calls wrote the record" "$(no_record && echo ok || cat "$STORE/record.jsonl")"

echo "the label never goes on wording the merge would refuse (#3846)"
# The rules for what a post may hold are the merge gate's, and this hook asks the gate's own judge:
# the label is refused with the gate's code and words, and Dan is asked nothing (#6204).
SHARED_LINE='@here Calls can now be handed back to the queue.

- Press Hand back
- Pick a reason'
# body_with <wording>: a description carrying that wording as its Announcement block.
body_with() { printf 'Why.\n\n## Changelog\nAgents can now hand a call back to the queue.\n\n## Announcement\n%s\n\n## Testing\nran it\n' "$1"; }
# gate_says <file> <field>: the merge gate's judge on a wording file, asked directly.
gate_says() { node "$ENTRY" announcement-refusal "$1" | python3 -c 'import json, sys; print(json.load(sys.stdin)[sys.argv[1]], end="")' "$2"; }
printf '%s\n' "$SHARED_LINE" > "$WORK/sharedline.txt"
body_with "$SHARED_LINE" > "$WORK/sharedline-body.md"
WORDS="$(gate_says "$WORK/sharedline.txt" reason)"
check "the merge gate's judge refuses wording whose first line is the mention followed by a sentence, which the cases below depend on" "$([ "$(gate_says "$WORK/sharedline.txt" code)" = ANNOUNCEMENT_NO_OPENER ] && [[ "$WORDS" == *"on a line of its own"* ]] && echo ok || echo "$(gate_says "$WORK/sharedline.txt" code): $WORDS")"
r="$(FAKE_BODY="$WORK/sharedline-body.md" run "$EDIT")"
check "#3846 wording whose first line is the mention followed by a sentence gets no label" "$(refused "$r" && echo ok || echo "$r")"
check "#3846 the refusal holds the merge gate's code and its own words about the opener, whole" "$([ -n "$WORDS" ] && [[ "$r" == *"ANNOUNCEMENT_NO_OPENER"*"$WORDS"* ]] && echo ok || echo "$r")"
check "#6204 and it asks Dan nothing: it says to put the wording right" "$([[ "$r" != *"AskUserQuestion"* && "$r" != *"Approve the wording"* && "$r" == *"Put the wording right"* ]] && echo ok || echo "$r")"
mkdir -p "$STORE"; printf '{"kind": "approved", "repo": "acme/widget", "hash": "%s"}\n' "$(hash_text "$SHARED_LINE")" >> "$STORE/record.jsonl"
r="$(FAKE_BODY="$WORK/sharedline-body.md" run "$EDIT")"
check "#3846 an approval of such wording the record already held puts no label on, in the gate's own words" "$(refused "$r" && [[ "$r" == *"ANNOUNCEMENT_NO_OPENER"*"$WORDS"* ]] && echo ok || echo "$r")"
forget
# The same for a description the command gives itself, and for a rule of the markdown nobody measured.
CODE_SPAN='@here
Run `the thing` now.'
printf '%s\n' "$CODE_SPAN" > "$WORK/codespan.txt"
body_with "$CODE_SPAN" > "$REPO/codespan-body.md"
WORDS="$(gate_says "$WORK/codespan.txt" reason)"
r="$(run "gh pr create --title T --label $LABEL --body-file codespan-body.md")"
check "#3846 wording holding markdown nobody measured gets no label, in the gate's own words" "$(refused "$r" && [ -n "$WORDS" ] && [[ "$r" == *"ANNOUNCEMENT_MARKDOWN"*"$WORDS"* && "$WORDS" == *"never measured to arrive in Slack: code (a backtick)"* ]] && echo ok || echo "$r")"
# Still possible: the same post with the mention alone on its first line.
OWN_LINE='@here
Calls can now be handed back to the queue.

- Press Hand back
- Pick a reason'
body_with "$OWN_LINE" > "$WORK/ownline-body.md"
r="$(FAKE_BODY="$WORK/ownline-body.md" run "$EDIT")"
check "#3846 #6204 still possible: the same post with the mention alone on its first line lets the label on, with no approval" "$(passed "$r" && no_record && echo ok || echo "$r")"
# An answer of the judge that cannot be read lets no label on (L98): a node in front of the real one
# that answers that one command as a broken or older lib/changelog-entry.js would.
NOVERDICT="$WORK/node-without-the-verdict"; mkdir -p "$NOVERDICT"
REAL_NODE="$(command -v node)"
cat > "$NOVERDICT/node" <<'SH'
#!/usr/bin/env bash
case " $* " in
  *" announcement-refusal "*)
    cat >/dev/null
    case "${FAKE_VERDICT:-}" in
      usage) echo "Usage: changelog-entry.js required-labels <owner/name>" >&2; exit 2 ;;
      empty) printf '{}\n'; exit 0 ;;
      refuses-and-exits-0) printf '{"refused": true, "code": "ANNOUNCEMENT_NO_OPENER", "reason": "words"}\n'; exit 0 ;;
      *) echo "the fake node was given no FAKE_VERDICT" >&2; exit 9 ;;
    esac ;;
  *) exec "$REAL_NODE" "$@" ;;
esac
SH
chmod +x "$NOVERDICT/node"
for verdict in usage empty refuses-and-exits-0; do
  r="$(FAKE_VERDICT="$verdict" REAL_NODE="$REAL_NODE" PATH="$NOVERDICT:$PATH" run "$EDIT")"
  check "#3846 an answer of the judge that cannot be read ($verdict) lets no label on, and says so" "$(refused "$r" && [[ "$r" == *"did not say whether the merge would refuse"* ]] && echo ok || echo "$r")"
done
r="$(run "$EDIT")"
check "#3846 and the same command goes through once the judge answers, so it was the unread answer that refused it" "$(passed "$r" && echo ok || echo "$r")"

echo "his answer in a picker about the wording is read by nothing (#6204)"
noted() { ANNOUNCE_APPROVALS_DIR="$STORE" bash "$DIR/announce-answer-note.sh" 2>&1; }
# on_record <kind> <picker> [needle]: whether the record holds a line of that kind for that picker,
# holding the needle. Read into a variable and matched there, never piped into a quiet grep.
on_record() {
  local line
  line="$(grep "\"kind\": \"$1\"" "$STORE/record.jsonl" 2>/dev/null | grep "\"picker\": \"$2\"")"
  [[ -n "$line" && "$line" == *"${3:-}"* ]]
}
F="$(aaf_shown "$WORK/wording" "$WORK/talk.jsonl" "$POST")"
aaf_talk "$WORK/talk.jsonl" ask acme/widget "$F"
r="$(TALK="$WORK/talk.jsonl" run "$EDIT")"
check "#6204 the label goes on in a session holding his Approve of the wording, and this hook writes no approval to the record" "$(passed "$r" && no_record && echo ok || echo "$r $(cat "$STORE/record.jsonl" 2>&1)")"
forget

echo "no approval is counted against a pull request (#6204, replacing \"One approval, one pull request\")"
mkdir -p "$STORE"
printf '{"kind": "approved", "repo": "acme/widget", "hash": "%s"}\n{"kind": "used", "repo": "acme/widget", "hash": "%s", "pr": 7, "claim": true, "closes": null}\n' "$H" "$H" >> "$STORE/record.jsonl"
record_before="$(cat "$STORE/record.jsonl")"
for cmd in "$CREATE --body-file body.md" "gh pr edit 8 --add-label $LABEL --body-file body.md" "gh pr edit some-branch --add-label $LABEL --body-file body.md"; do
  r="$(run "$cmd")"
  check "#6204 the label goes on another pull request carrying wording an earlier one used: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done
check "the label hook writes nothing to the record" "$([ "$(cat "$STORE/record.jsonl")" = "$record_before" ] && echo ok || cat "$STORE/record.jsonl")"
forget


echo "commands that put the label on no pull request"
for cmd in "gh pr edit 7 --remove-label $LABEL" "gh pr view 7 --json labels | grep $LABEL" "gh pr list --label $LABEL" \
           "git commit -m 'explain $LABEL'" "grep -rn $LABEL payload/" "gh pr edit 7 --body 'relabel to $LABEL later'" \
           "gh label edit $LABEL --color ff0000" "gh api repos/acme/widget/labels/$LABEL" \
           "gh api -X DELETE repos/acme/widget/issues/7/labels/$LABEL" "gh pr edit 7 --add-label changelog/visible --remove-label $LABEL" \
           "gh pr create --help | grep $LABEL" "echo 'gh pr edit 7 --add-label $LABEL'"; do
  r="$(run "$cmd")"
  check "not refused, since it puts the label on nothing: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done

echo "the label itself"
# Making the label in a repository puts it on no pull request, so there is no wording to read and
# nothing to judge: it always goes through (Dan, 2026-11-25: "Always allow it"). The merge gate
# still judges the post an announcement merges on.
for cmd in "gh label create $LABEL --color 82D0FF" "gh label create $LABEL -R acme/widget" "gh api repos/acme/widget/labels -f name=$LABEL -f color=82D0FF" \
           "gh label clone acme/other --repo acme/widget # brings $LABEL" "gh api repos/acme/widget/labels --input - <<< '{\"name\": \"$LABEL\"}'" \
           "gh label create $LABEL && gh label create changelog/visible"; do
  r="$(run "$cmd")"
  check "making the label is asked nothing: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done
# Renaming another label onto it puts it on every pull request carrying that one, with no wording
# read for any of them, so it is refused whatever the wording. So is a write this hook cannot place.
for cmd in "gh label edit changelog/visible --name $LABEL" "gh api -X PATCH repos/acme/widget/labels/changelog/visible -f new_name=$LABEL" \
           "gh api -X PATCH repos/acme/widget/issues/7 -f 'labels[]=$LABEL'" \
           "gh api graphql -f query='mutation { addLabelsToLabelable(input: {labelableId: \"PR_x\", labelIds: [\"$LABEL\"]}) { clientMutationId } }'"; do
  r="$(run "$cmd")"
  check "refused with the form to use, whatever the wording: $cmd" "$(refused "$r" && [[ "$r" == *"gh pr edit <number> --add-label $LABEL"* ]] && echo ok || echo "$r")"
done
forget

echo "a command this hook cannot read"
r="$(run "gh pr edit 7 --add-label $LABEL --title 'unclosed")"
check "a command it cannot read that names the label and a gh write is refused" "$(refused "$r" && [[ "$r" == *"could not read this command"* ]] && echo ok || echo "$r")"
r="$(run "echo 'unclosed $LABEL")"
check "a command it cannot read that runs no gh write passes" "$(passed "$r" && echo ok || echo "$r")"
# Making the label is asked nothing, so a command it cannot read that only makes it passes too,
# and one that may rename another label onto it is still refused.
for cmd in "gh label create $LABEL --description 'unclosed" "gh label clone acme/other --repo acme/widget # $LABEL 'unclosed"; do
  r="$(run "$cmd")"
  check "a command it cannot read that only makes the label passes: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done
r="$(run "gh label edit bug --name $LABEL --description 'unclosed")"
check "a command it cannot read that may rename a label onto it is refused" "$(refused "$r" && [[ "$r" == *"could not read this command"* ]] && echo ok || echo "$r")"
# A payload that is not a call: refused when it names the label, naming the payload, and passed otherwise.
cut_payload() { printf '%s' "$1" | ( cd "$REPO" && PATH="$WORK/bin:$PATH" ANNOUNCE_APPROVALS_DIR="$STORE" bash "$HOOK" 2>&1 ); printf ' rc=%s' "$?"; }
r="$(cut_payload '{"tool_name": "Bash", "tool_input": {"command": "gh pr edit 7 --add-label changelog/announce"}')"
check "a payload it cannot parse that names the label is refused, naming the payload" "$([[ "$r" == *"payload"*" rc=2" ]] && echo ok || echo "$r")"
# GitHub reads a label's name in any letter case, so the words of such a payload are read so too.
r="$(cut_payload '{"tool_name": "Bash", "tool_input": {"command": "gh pr edit 7 --add-label CHANGELOG/ANNOUNCE"}')"
check "a payload it cannot parse that names the label in capitals is refused, naming the payload" "$([[ "$r" == *"payload"*" rc=2" ]] && echo ok || echo "$r")"
check "and that refusal names the label as a person writes it, never as the pattern that matched it" "$([[ "$r" == *"rc=2" && "$r" != *"[Cc]"* && "$r" != *"[Aa]"* ]] && echo ok || echo "$r")"
r="$(cut_payload '{"tool_name": "Bash", "tool_input": {"command": "gh pr edit 7 --add-label changelog\/announce"}')"
check "a payload it cannot parse that names the label with the slash JSON escaped is refused, naming the payload" "$([[ "$r" == *"payload"*" rc=2" ]] && echo ok || echo "$r")"
r="$(cut_payload '{"tool_name": "Write", "tool_input": {"file_path": "/tmp/x/state/announce-approvals/record.jsonl"')"
check "a payload it cannot parse that names the record is refused, naming the payload" "$([[ "$r" == *"payload"*" rc=2" ]] && echo ok || echo "$r")"
r="$(cut_payload '{"tool_name": "Write", "tool_input": {"file_path": "/tmp/x/STATE/Announce-Approvals/record.jsonl"')"
check "a payload it cannot parse that names the record in other capitals is refused, naming the payload" "$([[ "$r" == *"payload"*" rc=2" ]] && echo ok || echo "$r")"
r="$(cut_payload '{"tool_name": "Bash", "tool_input": {"command": "ls -la"}')"
check "a payload it cannot parse that names nothing it judges passes" "$([[ "$r" == " rc=0" ]] && echo ok || echo "$r")"

# The wrapper with its rule file gone: a gate that did not run is not one that found nothing (L98).
mkdir -p "$WORK/broken"
cp "$HOOK" "$WORK/broken/announce-label-ask.sh"
ln -s "$DIR/lib" "$WORK/broken/lib"
broken() { python3 -c 'import json, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2], "session_id": "s1"}))' "$1" "$REPO" \
  | ( cd "$REPO" && PATH="$WORK/bin:$PATH" ANNOUNCE_APPROVALS_DIR="$STORE" bash "$WORK/broken/announce-label-ask.sh" 2>&1 ); printf ' rc=%s' "$?"; }
r="$(broken "$EDIT")"
check "with its rule file gone, a command naming the label is refused, saying the gate did not run" "$([[ "$r" == *"announce-label-ask.sh failed"*"could not be checked"*" rc=2" ]] && echo ok || echo "$r")"
r="$(broken "ls -la")"
check "and a command naming neither the label nor the record still passes" "$([[ "$r" == " rc=0" ]] && echo ok || echo "$r")"
# The first test knows the library that writes the record by its file name (claude-config#3703): a
# command running it names neither the label nor the record's folder, and left at the first test.
r="$(broken "python3 $DIR/lib/announce-approval.py used --repo acme/widget --hash $H --pr 7")"
check "R2 with its rule file gone, a command running the library that writes the record is judged, so refused" "$([[ "$r" == *"announce-label-ask.sh failed"*"could not be checked"*" rc=2" ]] && echo ok || echo "$r")"
r="$(cut_payload '{"tool_name": "Bash", "tool_input": {"command": "python3 lib/Announce-Approval.py used --repo acme/widget"}')"
check "R2 a payload it cannot parse that names the library is refused, naming the payload" "$([[ "$r" == *"payload"*" rc=2" ]] && echo ok || echo "$r")"

# The hook's first test matches in any letter case, and that setting is the test's alone: a library
# it loads afterwards must find the shell matching as it always does. The stand in library here
# writes down what it found and then fails to load, which the hook refuses by name.
mkdir -p "$WORK/leak/lib"
cp "$HOOK" "$WORK/leak/announce-label-ask.sh"
printf 'shopt -q nocasematch && printf on > "$LEAK_SEEN"\nprintf loaded >> "$LEAK_SEEN.ran"\nreturn 1\n' > "$WORK/leak/lib/push-scope.sh"
r="$(printf '%s' '{"tool_name": "Bash", "tool_input": {"command": "gh pr edit 7 --add-label Changelog/Announce"}}' | LEAK_SEEN="$WORK/leak/seen" bash "$WORK/leak/announce-label-ask.sh" 2>&1; printf ' rc=%s' "$?")"
check "a library that will not load is refused by name" "$([[ "$r" == *"could not load"*"push-scope.sh"*" rc=2" ]] && [ -e "$WORK/leak/seen.ran" ] && echo ok || echo "$r")"
check "the first test's match in any letter case is not left on for the libraries the hook loads" "$([ ! -e "$WORK/leak/seen" ] && echo ok || echo "nocasematch was still on when lib/push-scope.sh was loaded")"

echo "the record of announcements is not a session's to write"
mkdir -p "$STORE"; printf '' > "$STORE/record.jsonl"
for tool in Write Edit MultiEdit; do
  r="$(call "$tool" "$(python3 -c 'import json, sys; print(json.dumps({"file_path": sys.argv[1], "content": "x", "old_string": "a", "new_string": "b", "edits": []}))' "$STORE/record.jsonl")")"
  check "R2 a $tool of the record is refused" "$(refused "$r" && [[ "$r" == *"only a hook adds to it"* && "$r" != *"AskUserQuestion"* ]] && echo ok || echo "$r")"
done
r="$(call Write "$(python3 -c 'import json, sys; print(json.dumps({"file_path": sys.argv[1], "content": "x"}))' "$STORE/another.jsonl")")"
check "R2 a Write of a new file under the record's folder is refused" "$(refused "$r" && echo ok || echo "$r")"
# A Mac's disk reads a path in any letter case, so the record's folder spelled in other capitals is
# the same folder there. The guard compares without case on every disk: on one that does tell the
# two apart it refuses a folder that is not the record, which costs a rename and risks nothing.
other_case="$(dirname "$(dirname "$STORE")")/$(basename "$(dirname "$STORE")" | tr '[:lower:]' '[:upper:]')/$(basename "$STORE" | tr '[:lower:]' '[:upper:]')/record.jsonl"
for tool in Write Edit; do
  r="$(call "$tool" "$(python3 -c 'import json, sys; print(json.dumps({"file_path": sys.argv[1], "content": "x", "old_string": "a", "new_string": "b"}))' "$other_case")")"
  check "R2 a $tool of the record named in other capitals is refused" "$([ "$other_case" != "$STORE/record.jsonl" ] && refused "$r" && [[ "$r" == *"only a hook adds to it"* && "$r" != *"AskUserQuestion"* ]] && echo ok || echo "$other_case: $r")"
done
r="$(call Write "$(python3 -c 'import json, sys; print(json.dumps({"file_path": sys.argv[1], "content": "the record is at state/announce-approvals"}))' "$WORK/notes.md")")"
check "a Write elsewhere that only mentions the record passes" "$(passed "$r" && echo ok || echo "$r")"
for cmd in "printf '{\"kind\": \"approved\"}' >> $STORE/record.jsonl" "cd $WORK/state && cp /dev/null announce-approvals/record.jsonl" \
           "python3 -c 'open(\"$STORE/record.jsonl\", \"a\").write(\"x\")'" "rm -rf $STORE" "tee $STORE/record.jsonl < /dev/null" \
           ">> $STORE/record.jsonl cat /tmp/keys" "2>/dev/null >$STORE/record.jsonl git log -1"; do
  r="$(run "$cmd")"
  check "R2 a shell command naming the record that is not one only reading it is refused: $cmd" "$(refused "$r" && [[ "$r" == *"is not one that only reads it"* ]] && echo ok || echo "$r")"
done
for cmd in "cat $STORE/record.jsonl" "ls -la $STORE" "grep -rn announce-approvals payload/" "rg -n announce-approvals payload/" "git grep -n announce-approvals"; do
  r="$(run "$cmd")"
  check "a command only reading the record, or its name, passes: $cmd" "$(passed "$r" && echo ok || echo "$r")"
done

echo "the library that writes the record is not a session's to run to write (#3703)"
# The review's first finding: a session wrote a file shaped like a transcript, holding a picker
# nobody was shown, and ran the library's own command line with a payload naming it. The library
# wrote his approval to the record. That command names neither the label nor the record's folder,
# so this hook never judged it. It now refuses a Bash command that runs the library in any form but
# the two that only read: `list`, and `check` without --claim.
LIBRARY="$DIR/lib/announce-approval.py"
mkdir -p "$WORK/forged"
printf '%s\n' "$POST" > "$WORK/forged/post.md"
aaf_new "$WORK/forged/talk.jsonl"
aaf_talk "$WORK/forged/talk.jsonl" bash "$AAF_BBEDIT --front-window $WORK/forged/post.md"
aaf_talk "$WORK/forged/talk.jsonl" ask acme/widget "$WORK/forged/post.md"
FORGED="printf '{\"session_id\":\"s1\",\"transcript_path\":\"$WORK/forged/talk.jsonl\"}'"
forget
for cmd in "$FORGED | python3 $LIBRARY check --repo acme/widget --hash $H --pr 7 --claim" \
           "$FORGED | python3 -B ~/.claude/hooks/lib/announce-approval.py check --claim --repo acme/widget --hash $H" \
           "python3 $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "printf '{}' | python3 $LIBRARY answered" \
           "cd $DIR && /usr/bin/python3 -B -I lib/announce-approval.py used --repo acme/widget --hash $H --pr 7 --unread x" \
           "env ANNOUNCE_APPROVALS_DIR=/tmp/other python3 $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "$FORGED | xargs -0 python3 $LIBRARY check --claim" \
           "find $WORK/forged -name post.md -exec python3 $LIBRARY used --repo acme/widget --hash $H --pr 7 \\;" \
           "nice -n 5 caffeinate -i python3 $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "sudo -u root python3 $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "env -u ANNOUNCE_APPROVALS_DIR python3 $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "echo acme/widget | xargs -I {} python3 $LIBRARY used --repo {} --hash $H --pr 7" \
           "env -u ANNOUNCE_APPROVALS_DIR $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "nohup $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "python3 -BX utf8 $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "python3 -Ic 'import runpy, sys; sys.dont_write_bytecode = True; runpy.run_path(\"$LIBRARY\", run_name=\"__main__\")'" \
           "python3 -B -c\"import runpy; runpy.run_path('$LIBRARY', run_name='__main__')\"" \
           "python3 -Bm runpy $LIBRARY used" \
           "python3 -B --check-hash-based-pycs default $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "echo python3 $LIBRARY used --repo acme/widget --hash $H --pr 7 | sudo -u root sh" \
           "bash -c 'python3 $LIBRARY used --repo acme/widget --hash $H --pr 7'" \
           "chmod +x $LIBRARY && $LIBRARY used --repo acme/widget --hash $H --pr 7" \
           "python3 $LIBRARY \"\$VERB\" --repo acme/widget --hash $H" \
           "python3 $LIBRARY" \
           "python3 -B -c 'import runpy, sys; sys.argv = [\"x\", \"used\"]; runpy.run_path(\"$LIBRARY\", run_name=\"__main__\")'" \
           "python3 -m runpy $LIBRARY used"; do
  r="$(run "$cmd")"
  check "R2 a command that runs the library to write, or in a form that cannot be told from one, is refused: ${cmd:0:150}" "$(refused "$r" && [[ "$r" == *"runs lib/announce-approval.py"* ]] && echo ok || echo "$r")"
done
check "R2 and none of them wrote the record" "$([ ! -e "$STORE/record.jsonl" ] && echo ok || cat "$STORE/record.jsonl")"
r="$(run "$FORGED | python3 $LIBRARY check --repo acme/widget --hash $H --pr 7 --claim")"
check "the refusal says only a hook writes there and the form that reads, and asks Dan nothing" "$([[ "$r" == *"only a hook writes there"*"announce-approval.py list"* && "$r" != *"AskUserQuestion"* ]] && echo ok || echo "$r")"
SCOPED_LIST='`python3 ~/.claude/hooks/lib/announce-approval.py list --repo <owner/name> --pr <number>`'
names_scoped_list() { refused "$1" && [[ "$1" == *"$SCOPED_LIST"* && "$1" != *'announce-approval.py list`'* ]]; }
check "#4760 the refusal of a command running the library names the listing for one pull request, never the whole record's" "$(names_scoped_list "$r" && echo ok || echo "$r")"
r="$(call Write "$(python3 -c 'import json, sys; print(json.dumps({"file_path": sys.argv[1], "content": "x"}))' "$STORE/record.jsonl")")"
check "#4760 the refusal of a Write of the record names it too" "$(names_scoped_list "$r" && echo ok || echo "$r")"
r="$(run "rm -rf $STORE")"
check "#4760 and so does the refusal of a shell command naming the record" "$(names_scoped_list "$r" && echo ok || echo "$r")"
r="$(run "python3 - <<'PY'
import importlib.util
spec = importlib.util.spec_from_file_location('a', '$LIBRARY')
PY")"
check "R2 a program on standard input that names the library is refused, saying where it is named" "$(refused "$r" && [[ "$r" == *"a heredoc body"* ]] && echo ok || echo "$r")"
# Still possible: the two forms that only read, and every command that names the file without
# running it.
for cmd in "python3 ~/.claude/hooks/lib/announce-approval.py list" \
           "python3 ~/.claude/hooks/lib/announce-approval.py list --repo acme/widget --pr 7" \
           "python3 -B $LIBRARY check --repo acme/widget --hash $H" \
           "sudo -u root python3 -BX utf8 $LIBRARY list" \
           "python3 -Bm py_compile $LIBRARY" \
           "python3 $LIBRARY check --repo acme/widget --hash $H --pr 7 | python3 -m json.tool" \
           "git add payload/hooks/lib/announce-approval.py" \
           "git diff HEAD -- payload/hooks/lib/announce-approval.py" \
           "grep -n 'def check' $LIBRARY" \
           "grep -n python3 $LIBRARY" \
           "rg -n python3 payload/hooks/lib/announce-approval.py payload/hooks/require-changelog-tag.sh" \
           "wc -l $LIBRARY && sed -n 1,20p $LIBRARY" \
           "python3 -m py_compile $LIBRARY" \
           "bash $DIR/test-announce-approval.sh" \
           "gh issue comment 12 --body 'lib/announce-approval.py check no longer writes'" \
           "cp $LIBRARY $WORK/copy.py"; do
  r="$(run "$cmd")"
  check "still possible: a command that reads through the library, or names its file without running it, passes: ${cmd:0:110}" "$(passed "$r" && echo ok || echo "$r")"
done

echo "an ordinary call costs nothing and says nothing"
r="$(run "ls -la")"
check "a command naming neither the label nor the record passes" "$(passed "$r" && echo ok || echo "$r")"
r="$(call Write "$(python3 -c 'import json, sys; print(json.dumps({"file_path": sys.argv[1], "content": "x"}))' "$WORK/plain.md")")"
check "a Write naming neither passes" "$(passed "$r" && echo ok || echo "$r")"

echo "his answer about announcing a feature is read into the record before the milestone helper runs (#3669)"
# The helper reads the record only, so the hook that sees the call running it reads his picker in.
HELPER_CALL="bash ~/.claude/skills/milestone/create-milestone.sh acme/widget /tmp/plan.json"
decided_lines() { local n; n="$(grep -c '"kind": "decided"' "$STORE/record.jsonl" 2>/dev/null)"; printf '%s' "${n:-0}"; }
forget
D="$WORK/deciding.jsonl"; aaf_new "$D"
aaf_talk "$D" decide acme/widget "Hand back"
r="$(TALK="$D" run "ls -la")"
check "a call that does not run the helper reads nothing in" "$(passed "$r" && [ "$(decided_lines)" = 0 ] && echo ok || echo "$r $(decided_lines) lines")"
r="$(TALK="$D" AGENT=1 run "$HELPER_CALL")"
check "a subagent's call running the helper passes and writes nothing" "$(passed "$r" && [ "$(decided_lines)" = 0 ] && echo ok || echo "$r $(decided_lines) lines")"
r="$(TALK="$D" run "$HELPER_CALL")"
check "a call running the helper passes, with nothing said" "$(passed "$r" && echo ok || echo "$r")"
check "and his answer in this session's picker is on the record before it runs" "$([ "$(decided_lines)" = 1 ] && grep -q '"answer": "yes"' "$STORE/record.jsonl" && echo ok || cat "$STORE/record.jsonl" 2>/dev/null)"
r="$(TALK="$D" run "$HELPER_CALL")"
check "run again, it writes no second line" "$(passed "$r" && [ "$(decided_lines)" = 1 ] && echo ok || echo "$r $(decided_lines) lines")"
# What stands between his answer and the record is said beside the call, which still runs.
aaf_talk "$D" decide acme/widget "Hand over" "Not announcing" prefilled
r="$(TALK="$D" run "$HELPER_CALL")"
check "a picker that was never put to him is said beside the call, to Dan and the session" "$([[ "$r" == "none rc=0||"*"Hand over"*"already filled in"* ]] && echo ok || echo "$r")"
# His answer in ANOTHER session, in a picker the real hook noted by its ids alone (#3789: the
# transcript did not hold its line yet and the hook's copy carried no metadata). The call running
# the helper is session s2's, which holds no picker, so the note is all that leads to his answer.
forget
E="$WORK/deciding-elsewhere.jsonl"; aaf_new "$E"
# Session s2's own transcript, which holds no picker at all.
S2="$WORK/deciding-s2.jsonl"; aaf_new "$S2"
said="$(AAF_PAYLOAD_FORM=nometadata aaf_talk "$E" decide-payload toolu_decelse1 acme/widget "Hand back" "Not announcing" | noted)"
check "#3669 the hook that notes a picker says nothing after a discovery picker, and notes it" "$([ -z "$said" ] && on_record answered toolu_decelse1 && echo ok || echo "$said $(cat "$STORE/record.jsonl" 2>&1)")"
r="$(TALK="$S2" SESSION=s2 run "$HELPER_CALL")"
check "R9 #3669 a note of a discovery picker the transcript does not hold reads no answer in, and is not settled" "$(passed "$r" && [ "$(decided_lines)" = 0 ] && ! on_record settled toolu_decelse1 && echo ok || echo "$r $(cat "$STORE/record.jsonl" 2>&1)")"
aaf_talk "$E" decide-late toolu_decelse1 acme/widget "Hand back"
aaf_talk "$E" decide-answer toolu_decelse1 acme/widget "Hand back" "Not announcing"
r="$(TALK="$S2" SESSION=s2 AGENT=1 run "$HELPER_CALL")"
check "#3669 a subagent's call running the helper writes nothing of that picker" "$(passed "$r" && [ "$(decided_lines)" = 0 ] && echo ok || echo "$r $(decided_lines) lines")"
r="$(TALK="$S2" SESSION=s2 run "$HELPER_CALL")"
check "R9 still possible #3669: his Not announcing in another session, in a picker noted by its ids alone, is on the record before the helper runs" "$(passed "$r" && on_record decided toolu_decelse1 '"answer": "no"' && [ "$(decided_lines)" = 1 ] && echo ok || echo "$r $(cat "$STORE/record.jsonl" 2>&1)")"
# A picker about the wording noted in that same session, as sessions made before claude-config#6204,
# is none of this job's: the call that runs the helper gives it no line, and neither does the label
# command, which reads no picker.
forget
F2="$(aaf_shown "$WORK/both-kinds" "$WORK/both-kinds.jsonl" "$POST")"
AAF_PAYLOAD_FORM=nometadata aaf_talk "$WORK/both-kinds.jsonl" payload toolu_bothapprove acme/widget "$F2" | noted >/dev/null
aaf_talk "$WORK/both-kinds.jsonl" late toolu_bothapprove acme/widget "$F2"
aaf_talk "$WORK/both-kinds.jsonl" answer toolu_bothapprove acme/widget "$F2"
r="$(TALK="$S2" SESSION=s2 run "$HELPER_CALL")"
check "#3669 a call running the helper gives a noted approval picker no line: it is neither settled nor approved there" "$(passed "$r" && ! on_record settled toolu_bothapprove && ! on_record approved toolu_bothapprove && echo ok || echo "$r $(cat "$STORE/record.jsonl" 2>&1)")"
r="$(SESSION=s2 run "$EDIT")"
check "#6204 and the label command then goes through and writes no approval for that picker" "$(passed "$r" && ! on_record approved toolu_bothapprove && echo ok || echo "$r $(cat "$STORE/record.jsonl" 2>&1)")"
# One job per call: a call that also names the label is judged for the label alone, inside the time
# the hook is registered with, and reads no answer in.
forget
r="$(TALK="$D" run "$HELPER_CALL; echo $LABEL")"
check "a call running the helper that also names the label reads nothing in" "$([ "$(decided_lines)" = 0 ] && echo ok || echo "$r $(decided_lines) lines")"
r="$(broken "$HELPER_CALL")"
check "with its rule file gone, a call running the helper is refused, saying the hook did not run" "$([[ "$r" == *"announce-label-ask.sh failed"*" rc=2" ]] && echo ok || echo "$r")"

echo "his answer about a finished milestone is read into the record before the dev update runs (#3805)"
GATHER_CALL="node ~/.claude/skills/pennie-dev-update/gather.js gather --out /tmp/gathered.json"
COMMIT_CALL="$HOME/.claude/hooks/no-network-run.sh node $HOME/.claude/skills/pennie-dev-update/gather.js commit-state --gathered /tmp/gathered.json --draft /tmp/post.md --repo acme/widget"
for call_run in "$GATHER_CALL" "$COMMIT_CALL"; do
  forget
  G="$WORK/dev-update.jsonl"; aaf_new "$G"
  aaf_talk "$G" decide acme/widget "Hand back" "Not announcing" "" "" 28
  r="$(TALK="$G" AGENT=1 run "$call_run")"
  check "#3805 a subagent's call writes nothing: ${call_run##*gather.js }" "$(passed "$r" && [ "$(decided_lines)" = 0 ] && echo ok || echo "$r $(decided_lines) lines")"
  r="$(TALK="$G" run "$call_run")"
  check "#3805 his Not announcing in this session is on the record before the dev update reads it: ${call_run##*gather.js }" "$(passed "$r" && [ "$(decided_lines)" = 1 ] && grep -q '"answer": "no"' "$STORE/record.jsonl" && echo ok || echo "$r $(cat "$STORE/record.jsonl" 2>&1)")"
done
forget
r="$(TALK="$G" run "node /tmp/other/gather.js gather")"
check "#3805 another script of that file name reads nothing in" "$(passed "$r" && [ "$(decided_lines)" = 0 ] && echo ok || echo "$r $(decided_lines) lines")"
r="$(broken "$GATHER_CALL")"
check "#3805 with its rule file gone, the dev update's call is refused, saying the hook did not run" "$([[ "$r" == *"announce-label-ask.sh failed"*" rc=2" ]] && echo ok || echo "$r")"

echo "the record is this suite's own"
check "no case wrote to this Mac's real record" "$(aaf_record_untouched "$REAL_STORE" "$real_before" "${OWN_MARKS[@]}")"

echo "  $pass passed, $fail failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
