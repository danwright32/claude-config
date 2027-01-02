#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$HERE/lib/settings-file.sh"
for helper in hang-wait fifo-gate wall-yardstick; do
  [ -f "$HERE/lib/$helper.sh" ] && continue
  echo "FAIL: $(basename "$0"): lib/$helper.sh is missing, so this suite cannot bound or time what it waits for. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
done
. "$HERE/lib/hang-wait.sh"
. "$HERE/lib/fifo-gate.sh"
. "$HERE/lib/wall-yardstick.sh"

HOOK="$HERE/slack-message-gate.sh"
LIB="$HERE/lib/slack-messages.py"
CHECKER="$HERE/../skills/slack-alerts/check_alert.py"
SETTINGS="$(hook_settings_file "$HERE/..")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
REAL_HOME="${HOME:-}"
export HOME="$WORK/home" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$WORK/bin"
printf '[user]\n\tname = Fixture\n\temail = fixture@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n' > "$GIT_CONFIG_GLOBAL"
REAL_PYTHON="$(command -v python3)"
printf '#!/bin/sh\n: > "%s/python-started"\nexec "%s" "$@"\n' "$WORK" "$REAL_PYTHON" > "$WORK/bin/python3"
chmod +x "$WORK/bin/python3"
LOG="$WORK/log"
ADDRESS="$(printf 'https://hooks.%s.com/services/T0/B0/x' slack)"
METHOD="$(printf 'chat.%sMessage' post)"

pass=0
fail=0
check() {
  if [ "$2" = ok ]; then
    pass=$((pass + 1))
    echo "ok: $1"
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}
is() {
  if [ "$3" = "$2" ]; then check "$1" ok; else check "$1" "wanted $2, got $3"; fi
}

tree() {
  local t="$WORK/$1"
  mkdir -p "$t/hooks"
  cp "$HOOK" "$t/hooks/slack-message-gate.sh" 2> /dev/null
  ln -s "$HERE/lib" "$t/hooks/lib"
  ln -s "$HERE/slack_drafts_only_gate.py" "$t/hooks/slack_drafts_only_gate.py"
  ln -s "$HERE/../skills" "$t/skills"
  cat > "$t/hooks/slack-print-fence.sh" <<FENCE
#!/bin/bash
[ "\$1" = prove ] && exit 0
[ "\$TMPDIR" = "\$2" ] && [ -d "\$2" ] && printf 'given\n' > "$t/folder-given"
shift 2
printf '%s\n' "\$*" >> "$t/wrapped"
exec "\$@"
FENCE
  chmod +x "$t/hooks/slack-print-fence.sh"
}

run() {
  rm -f "$WORK/python-started"
  OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" bash "$WORK/$1/hooks/slack-message-gate.sh" < "$2" 2> "$WORK/err")"
  RC=$?
}
quiet() {
  if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then check "$1: the call goes ahead and nothing is said" ok; else check "$1: the call goes ahead and nothing is said" "rc=$RC out=$OUT"; fi
}
lines() {
  if [ -f "$LOG/log.jsonl" ]; then wc -l < "$LOG/log.jsonl" | tr -d ' '; else echo 0; fi
}
got() {
  tail -n 1 "$LOG/log.jsonl" 2> /dev/null | jq -r "$1" 2> /dev/null
}
seen() {
  if [ -f "$LOG/edits-seen" ]; then wc -c < "$LOG/edits-seen" | tr -d ' '; else echo 0; fi
}

edit_json() {
  jq -c -n --arg f "$1" --arg n "$2" --arg t "$3" --arg a "${4:-}" --arg at "${5:-}" '
    {session_id: "sess-1", hook_event_name: "PreToolUse", cwd: "/", transcript_path: $t, tool_name: "Edit",
     tool_input: {file_path: $f, old_string: "a", new_string: $n}}
    + (if $a == "" then {} else {agent_id: $a} end)
    + (if $at == "" then {} else {agent_transcript_path: $at} end)' > "$WORK/in.json"
}
bash_json() {
  jq -c -n --arg c "$1" --arg cmd "$2" --arg t "$WORK/none.jsonl" '
    {session_id: "sess-1", hook_event_name: "PreToolUse", cwd: $c, transcript_path: $t, tool_name: "Bash",
     tool_input: {command: $cmd}}' > "$WORK/in.json"
}
commit() {
  bash_json "$1" "${2:-git commit -q -m words}"
  run "${3:-plain}" "$WORK/in.json"
}

cat > "$WORK/transcript.py" <<'PY'
import json
import sys

how, out = sys.argv[1], sys.argv[2]
rows = [{"type": "user", "message": {"role": "user", "content": "reword the heartbeat alert"}}]
use = {"type": "assistant", "message": {"role": "assistant", "content": [
    {"type": "tool_use", "id": "toolu_1", "name": "Skill", "input": {"skill": "slack-alerts"}}]}}
result = {"type": "user", "message": {"role": "user", "content": [
    {"type": "tool_result", "tool_use_id": "toolu_1", "content": "Launching skill: slack-alerts"}]}}
if how == "tool":
    rows += [use, result]
elif how == "unanswered":
    rows += [use]
elif how == "refused":
    result["message"]["content"][0]["is_error"] = True
    rows += [use, result]
elif how == "typed":
    rows += [{"type": "user", "message": {"role": "user", "content": "<command-name>/slack-alerts</command-name>"}}]
elif how == "read":
    use["message"]["content"][0].update(name="Read", input={"file_path": "/fixture-home/.claude/skills/slack-alerts/SKILL.md"})
    result["message"]["content"][0]["content"] = "the standard"
    rows += [use, result]
elif how == "other":
    use["message"]["content"][0]["input"] = {"skill": "no-ai-tells"}
    result["message"]["content"][0]["content"] = "Launching skill: no-ai-tells, not slack-alerts"
    rows += [use, result]
with open(out, "w") as f:
    for row in rows:
        f.write(json.dumps(row) + "\n")
PY
transcript() {
  "$REAL_PYTHON" "$WORK/transcript.py" "$1" "$WORK/t-$1.jsonl"
  printf '%s\n' "$WORK/t-$1.jsonl"
}

GOOD=$'*Pull request 641 has a check stuck on pending*\nA CI re-run finished without reporting its result.\n<https://example.com/pulls/641|View pull request>'
GOOD2=$'*Pull request 641 has a check that failed*\nA CI re-run finished and one check did not pass.\n<https://example.com/pulls/641|View pull request>'
BAD='the queue is backed up again, somebody take a look'
BAD2='the queue is badly backed up again, somebody take a look'
msg() {
  jq -c -n --arg k "$1" --arg kind "$2" --argjson u "$3" --arg t "$4" '{key: $k, kind: $kind, urgent: $u, payload: {text: $t}}'
}
marked() {
  jq -c '. + {waiting: true}'
}
set_of() {
  printf '%s\n' "$@" | jq -s '{messages: .}'
}
repo() {
  R="$WORK/$1"
  mkdir -p "$R/.claude" "$R/alerts"
  git init -q "$R"
  jq -n '{print: ["cat", "alerts/words.json"], files: ["alerts/words.json", "alerts/heartbeat.py"], conversionIssue: 41}' > "$R/.claude/slack-messages.json"
  set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
  set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
  printf 'beat = 1\n' > "$R/alerts/heartbeat.py"
  printf 'notes = 1\n' > "$R/other.py"
  git -C "$R" add .
  git -C "$R" commit -q -m first
}
plain_repo() {
  P="$WORK/$1"
  mkdir -p "$P/src"
  git init -q "$P"
  printf 'value = 1\n' > "$P/src/app.py"
  git -C "$P" add .
  git -C "$P" commit -q -m first
}

tree plain

echo "the fixture's words are what the cases take them for"
out="$(printf '%s' "$GOOD" | "$REAL_PYTHON" "$CHECKER" --kind alert 2>&1)"
is "the first passing message passes the checker" 0 "$?"
out="$(printf '%s' "$GOOD2" | "$REAL_PYTHON" "$CHECKER" --kind alert 2>&1)"
is "the second passing message passes the checker" 0 "$?"
out="$(printf '%s' "$BAD" | "$REAL_PYTHON" "$CHECKER" --kind alert 2>&1)"
is "the failing message fails the checker" 1 "$?"

echo "an ordinary command and an ordinary edit start no Python"
plain_repo ordinary
bash_json "$P" "ls -la"
run plain "$WORK/in.json"
quiet "an ordinary command"
is "an ordinary command starts no Python" absent "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
is "an ordinary command leaves no line in the log" 0 "$(lines)"
before="$(seen)"
edit_json "$P/src/app.py" "value = 2" "$WORK/none.jsonl"
run plain "$WORK/in.json"
quiet "an ordinary edit"
is "an ordinary edit starts no Python" absent "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
is "an ordinary edit leaves no line in the log" 0 "$(lines)"
is "an ordinary edit is counted as one edit seen" "$((before + 1))" "$(seen)"
edit_json "$P/src/app.py" "the team channel in Slack is where we talk" "$WORK/none.jsonl"
run plain "$WORK/in.json"
quiet "an edit that names Slack and no posting address"
is "an edit that names Slack and no posting address is read by the guard" started "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
is "an edit that names Slack and no posting address leaves no line" 0 "$(lines)"
bash_json "$P" "gh api https://api.github.com/repos/o/r/commits --jq length"
run plain "$WORK/in.json"
quiet "a command with git and commit only inside other words"
is "a command with git and commit only inside other words starts no Python" absent "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
bash_json "$P" "git log --oneline --grep commit"
run plain "$WORK/in.json"
quiet "a command that names git and the word commit and commits nothing"
is "a command that names git and the word commit is read by the guard" started "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
is "a command that names git and the word commit and commits nothing leaves no line" 0 "$(lines)"
plain_repo slack-notes
edit_json "$P/src/app.py" "value = 2" "$WORK/none.jsonl"
run plain "$WORK/in.json"
quiet "an ordinary edit in a folder whose name says slack"
is "an ordinary edit in a folder whose name says slack starts no Python" absent "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
edit_json "$P/src/app.py" "the team channel in Slack is where we talk" "$WORK/none.jsonl"
run plain "$WORK/in.json"
is "an edit in that folder whose new text says Slack is read by the guard" started "$([ -e "$WORK/python-started" ] && echo started || echo absent)"
is "none of those edits left a line" 0 "$(lines)"
P="$WORK/ordinary"

echo "an edit is judged only on whether the skill was loaded"
repo harbor
edit_json "$R/alerts/heartbeat.py" "beat = 2" "$(transcript other)"
run plain "$WORK/in.json"
quiet "a listed file edited with the skill not loaded"
is "a listed file edited with the skill not loaded is recorded as an edit" edit "$(got .event)"
is "it would have been held" true "$(got .hold)"
is "the reason is the skill" skill-not-loaded "$(got '.reasons | join(",")')"
is "the record says the file was listed" listed "$(got .why)"
is "the record names the repository by its folder" harbor "$(got .repo)"
is "the record says refusing is off" false "$(got .refuses)"
for how in tool typed read; do
  edit_json "$R/alerts/heartbeat.py" "beat = 2" "$(transcript "$how")"
  run plain "$WORK/in.json"
  quiet "a listed file edited after the skill was loaded ($how)"
  is "the skill loaded ($how) is recorded as loaded that way" "$how" "$(got .skill)"
  is "the skill loaded ($how) holds nothing" false "$(got .hold)"
done
for how in unanswered refused; do
  edit_json "$R/alerts/heartbeat.py" "beat = 2" "$(transcript "$how")"
  run plain "$WORK/in.json"
  is "a skill call that is $how is not a loaded skill" true "$(got .hold)"
done
edit_json "$R/alerts/heartbeat.py" "beat = 2" "$WORK/absent.jsonl"
run plain "$WORK/in.json"
quiet "a listed file edited with no transcript to read"
is "a transcript that cannot be read is recorded as that" transcript-unreadable "$(got .outcome)"
is "a transcript that cannot be read holds nothing" false "$(got .hold)"
before="$(lines)"
edit_json "$R/other.py" "notes = 2" "$(transcript other)"
run plain "$WORK/in.json"
is "a file the declaration does not list leaves no line" "$before" "$(lines)"

"$REAL_PYTHON" "$WORK/transcript.py" tool "$WORK/t-parent.jsonl"
"$REAL_PYTHON" "$WORK/transcript.py" other "$WORK/t-agent.jsonl"
edit_json "$R/alerts/heartbeat.py" "beat = 2" "$WORK/t-parent.jsonl" agent7 "$WORK/t-agent.jsonl"
run plain "$WORK/in.json"
is "an agent is judged by its own transcript, not the session's" true "$(got .hold)"
is "an agent's record names the agent" agent7 "$(got .agent)"
mkdir -p "$WORK/t-parent/subagents"
"$REAL_PYTHON" "$WORK/transcript.py" tool "$WORK/t-parent/subagents/agent-agent8.jsonl"
"$REAL_PYTHON" "$WORK/transcript.py" other "$WORK/t-parent.jsonl"
edit_json "$R/alerts/heartbeat.py" "beat = 2" "$WORK/t-parent.jsonl" agent8
run plain "$WORK/in.json"
is "an agent's transcript is found beside the session's when the call names none" tool "$(got .skill)"

echo "a file that names a Slack posting address is judged in any repository"
plain_repo undeclared
edit_json "$P/src/app.py" "post(\"$ADDRESS\", body)" "$(transcript other)"
run plain "$WORK/in.json"
quiet "an edit that writes a posting address"
is "an edit that writes a posting address is recorded as a sender" sender "$(got .why)"
is "an edit that writes a posting address would have been held" true "$(got .hold)"
printf 'client.%s(channel=c, text=t)\nvalue = 1\n' "$METHOD" > "$P/src/sender.py"
edit_json "$P/src/sender.py" "value = 2" "$(transcript tool)"
run plain "$WORK/in.json"
is "an edit to a file that already names a posting method is a sender's" sender "$(got .why)"
is "with the skill loaded it holds nothing" false "$(got .hold)"
before="$(lines)"
mkdir -p "$P/tests"
edit_json "$P/tests/test_sender.py" "assert url == \"$ADDRESS\"" "$(transcript other)"
run plain "$WORK/in.json"
is "a test file that names a posting address leaves no line" "$before" "$(lines)"
edit_json "$P/NOTES.md" "post to $ADDRESS" "$(transcript other)"
run plain "$WORK/in.json"
is "a document that names a posting address leaves no line" "$before" "$(lines)"

echo "the log holds no words of a message, no path and no command"
if grep -q -e 'beat = 2' -e 'heartbeat.py' -e 'services/T0' -e "$WORK" "$LOG/log.jsonl" 2> /dev/null; then
  check "an edit's record holds neither the file's path nor the text written" "$(grep -c -e 'beat = 2' -e 'heartbeat.py' -e 'services/T0' -e "$WORK" "$LOG/log.jsonl") lines hold one"
elif [ -s "$LOG/log.jsonl" ]; then
  check "an edit's record holds neither the file's path nor the text written" ok
else
  check "an edit's record holds neither the file's path nor the text written" "the log is empty, so nothing was measured"
fi

echo "a commit in a repository that declares nothing"
plain_repo quietrepo
printf 'value = 2\n' > "$P/src/app.py"
commit "$P"
quiet "a commit with nothing about Slack"
is "a commit with nothing about Slack is recorded as a commit" commit "$(got .event)"
is "it is recorded as nothing to check" nothing-to-check "$(got .outcome)"
is "it holds nothing" false "$(got .hold)"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/sender.py"
commit "$P"
quiet "a commit that adds a sender with no declaration"
is "a commit that adds a sender with no declaration would have been held" true "$(got .hold)"
is "the reason is the missing declaration" sender-added-no-declaration "$(got '.reasons | join(",")')"
git -C "$P" add .
git -C "$P" commit -q -m sender
printf 'client.%s(channel=c, text=t)\nvalue = 3\n' "$METHOD" > "$P/src/sender.py"
commit "$P" "git -C $P commit -q -a -m again" plain
is "a commit that changes a file already naming a sender holds nothing" false "$(got .hold)"
is "it is recorded as a sender changed with no declaration" sender-changed-no-declaration "$(got .outcome)"
before="$(lines)"
bash_json "$P" "git log --grep commit && echo commit"
run plain "$WORK/in.json"
quiet "a command that only names the word commit"
is "a command that only names the word commit leaves no line" "$before" "$(lines)"
bash_json "$P" 'git -C "$WHERE" commit -q -m x'
run plain "$WORK/in.json"
quiet "a commit in a folder the command does not say"
is "a commit in a folder the command does not say is recorded as that" folder-untold "$(got .outcome)"
is "a commit in a folder the command does not say holds nothing" false "$(got .hold)"

echo "a sender that was only moved is not one that was added"
plain_repo moving
mkdir -p "$P/tests"
printf 'client.%s(channel=c, text=t)\none = 1\ntwo = 2\nthree = 3\nfour = 4\nfive = 5\n' "$METHOD" > "$P/src/sender.py"
printf 'client.%s(channel=c, text=t)\nassert six == 6\nassert seven == 7\nassert eight == 8\n' "$METHOD" > "$P/tests/test_sender.py"
git -C "$P" add .
git -C "$P" commit -q -m sender
git -C "$P" mv src/sender.py src/notify.py
printf 'client.%s(channel=c, text=t)\none = 1\ntwo = 2\nthree = 3\nfour = 4\nfive = 6\n' "$METHOD" > "$P/src/notify.py"
commit "$P"
quiet "a commit that moves a sender"
is "a sender git sees as moved, with a line changed on the way, is one that changed and holds nothing" "sender-changed-no-declaration false" "$(got '.outcome + " " + (.hold | tostring)')"
git -C "$P" mv tests/test_sender.py src/harbor.py
commit "$P"
is "a test that names a posting method, moved to where it is no longer a test, is a sender added" "sender-added-no-declaration true" "$(got '.outcome + " " + (.hold | tostring)')"
git -C "$P" mv src/harbor.py tests/test_sender.py
printf 'client.%s(channel=d, text=u)\nother = "pier"\n' "$METHOD" > "$P/src/pier.py"
git -C "$P" add src/pier.py
commit "$P"
is "a sender added beside a moved one is still added" "sender-added-no-declaration true" "$(got '.outcome + " " + (.hold | tostring)')"

echo "a commit in a repository that declares its messages"
R="$WORK/harbor"
rm -f "$WORK/plain/wrapped"
printf 'notes = 2\n' > "$R/other.py"
commit "$R"
quiet "a commit that changes no listed file"
is "a commit that changes no listed file is recorded as that" no-listed-file-changed "$(got .outcome)"
is "a commit that changes no listed file prints nothing" absent "$([ -e "$WORK/plain/wrapped" ] && echo printed || echo absent)"
git -C "$R" checkout -q -- other.py

set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R" "cd $R && git commit -q -a -m words"
quiet "a commit whose changed message passes"
is "the print ran behind the fence" "cat alerts/words.json" "$(tail -n 1 "$WORK/plain/wrapped" 2> /dev/null)"
is "the print was given the fenced folder as its temp folder" given "$(cat "$WORK/plain/folder-given" 2> /dev/null)"
is "a changed message that passes holds nothing" false "$(got .hold)"
is "the changed message is named by its key with its outcome" "heartbeat-missed passes" "$(got '.messages | map(.key + " " + .outcome) | join(",")')"
is "a waiting message whose words did not change is not judged" 1 "$(got '.messages | length')"
last_two="$(tail -n 2 "$LOG/log.jsonl" 2> /dev/null)"
is "the commit's record is tied to the start it wrote" "began $(got .id)" "$(jq -r '.event + " " + .id' 2> /dev/null <<< "${last_two%%$'\n'*}")"
is "the id that ties them is 16 characters" 16 "$(got '.id | length')"

set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
quiet "a commit whose changed message fails"
is "a changed message that fails would have been held" true "$(got .hold)"
is "the reason is the checker" fails-checker "$(got '.reasons | join(",")')"
is "the rules it fails are named" yes "$(got '.messages[0].rules | if (index("first-line-bold") != null and index("link-missing") != null) then "yes" else tostring end')"
if [ ! -s "$LOG/log.jsonl" ]; then
  check "a commit's record holds no words of a message" "the log is empty, so nothing was measured"
elif grep -q -e 'backed up' -e 'somebody' -e 'Pull request' "$LOG/log.jsonl"; then
  check "a commit's record holds no words of a message" "the log holds words of a fixture message"
else
  check "a commit's record holds no words of a message" ok
fi

set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD2")" > "$R/alerts/words.json"
commit "$R"
is "a waiting message that changes and still fails would have been held" true "$(got .hold)"
is "its reason says it was waiting" waiting-still-fails "$(got '.reasons | join(",")')"
is "its record names the conversion issue" 41 "$(got '.messages[0].issue')"
set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$GOOD2")" > "$R/alerts/words.json"
commit "$R"
is "a waiting message that now passes and keeps its mark would have been held" waiting-mark-kept "$(got '.reasons | join(",")')"
set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$GOOD2")" > "$R/.claude/slack-messages.printed.json"
commit "$R"
is "a waiting message that now passes and lost its mark holds nothing" false "$(got .hold)"

git -C "$R" checkout -q -- .
set_of "$(msg heartbeat-missed alert false "$BAD" | marked)" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "a waiting mark put on a message the last commit did not hold as waiting would have been held" true "$(got '.reasons | index("waiting-mark-added") != null')"

git -C "$R" checkout -q -- .
set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD")" "$(msg disk-full alert false "$BAD2")" > "$R/alerts/words.json"
commit "$R"
is "a new message that fails would have been held" "disk-full fails-checker true" "$(got '.messages | map(.key + " " + .outcome + " " + (.new | tostring)) | join(",")')"

git -C "$R" checkout -q -- .
jq '.print = ["cat", "words.json"] | .files = ["alerts/heartbeat.py"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
git -C "$R" mv alerts/words.json words.json
git -C "$R" commit -q -a -m "words kept in a file the list does not hold"
set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD")" > "$R/words.json"
set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
commit "$R"
is "words that changed with no listed file in the commit would have been held" words-changed-no-listed-file "$(got '.reasons | join(",")')"

echo "a print that fails is recorded as that, never as a failing message"
repo broken
before="$(lines)"
jq '.print = ["sh", "-c", "exit 3"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
commit "$R"
quiet "a commit whose print fails"
is "a print that fails is recorded as that" "print-failed exit-3" "$(got '.outcome + " " + .detail')"
is "a print that fails names no message" 0 "$(got '.messages | length')"
is "a print that fails would have been held for the print" print-failed "$(got '.reasons | join(",")')"
jq '.print = ["sh", "-c", "echo not json"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
commit "$R"
is "a print that is not the messages is recorded as unreadable" print-unreadable "$(got .outcome)"
jq '.print = ["sh", "-c", "sleep 30"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
bash_json "$R" "git commit -q -m words"
wall_begin endless-print
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" SLACK_MESSAGE_GATE_PRINT_SECONDS=1 bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
if wall_within 10 30; then check "a print that does not end is stopped at its limit" ok; else check "a print that does not end is stopped at its limit" "$WALL_SAID"; fi
quiet "a commit whose print does not end"
is "a print that does not end is recorded as timed out" print-timed-out "$(got .outcome)"
printf '{"print": "cat words"}\n' > "$R/.claude/slack-messages.json"
commit "$R"
is "a declaration that cannot be read is recorded as that" declaration-unreadable "$(got .outcome)"
after="$(lines)"
if [ "$after" -le "$before" ]; then
  check "none of the failed prints was recorded as a failing message" "no record was written, so nothing was measured"
else
  case "$(tail -n "$((after - before))" "$LOG/log.jsonl")" in
    *fails-checker*) check "none of the failed prints was recorded as a failing message" "a record says fails-checker" ;;
    *'"outcome": "print-failed"'*) check "none of the failed prints was recorded as a failing message" ok ;;
    *) check "none of the failed prints was recorded as a failing message" "the records read hold no failed print, so nothing was measured" ;;
  esac
fi

tree refusing
cat > "$WORK/refusing/hooks/slack-print-fence.sh" <<FENCE
#!/bin/bash
[ "\$1" = prove ] && exit 70
: > "$WORK/refusing/ran"
shift 2
exec "\$@"
FENCE
repo walled
printf 'beat = 2\n' > "$R/alerts/heartbeat.py"
commit "$R" "git commit -q -m words" refusing
quiet "a commit whose fence cannot be shown to hold"
is "a fence that cannot be shown to hold is the guard's own fault, and holds nothing" "fence-failed fence-70 false" "$(got '.outcome + " " + .detail + " " + (.hold | tostring)')"
is "with no fence shown to hold, the print command is not run" absent "$([ -e "$WORK/refusing/ran" ] && echo ran || echo absent)"
rm "$WORK/refusing/hooks/slack-print-fence.sh"
commit "$R" "git commit -q -m words" refusing
quiet "a commit with no fence beside the hook"
is "a fence that is not there is the guard's own fault, and holds nothing" "fence-failed no-fence false" "$(got '.outcome + " " + .detail + " " + (.hold | tostring)')"

tree unskilled
rm "$WORK/unskilled/skills"
mkdir "$WORK/unskilled/skills"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R" "git commit -q -m words" unskilled
quiet "a commit with no checker to run"
is "a checker that is not there is recorded as that, not as a failing message" "heartbeat-missed checker-not-run" "$(got '.messages | map(.key + " " + .outcome) | join(",")')"

echo "a message is judged as Slack shows it"
repo blocks
jq -c -n --arg t "$GOOD" --arg b "$BAD" '{key: "heartbeat-missed", kind: "alert", urgent: false,
  payload: {text: $t, blocks: [{type: "section", text: {type: "mrkdwn", text: $b}}]}}' > "$WORK/blocks.json"
set_of "$(cat "$WORK/blocks.json")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "a message whose text passes and whose blocks fail would have been held" "heartbeat-missed fails-checker" "$(got '.messages | map(.key + " " + .outcome) | join(",")')"

echo "the first commit of a printed file"
mkdir -p "$WORK/fresh/.claude" "$WORK/fresh/alerts"
git init -q "$WORK/fresh"
printf 'x = 1\n' > "$WORK/fresh/readme.py"
git -C "$WORK/fresh" add .
git -C "$WORK/fresh" commit -q -m first
jq -n '{print: ["cat", "alerts/words.json"], files: ["alerts/words.json"], conversionIssue: 41}' > "$WORK/fresh/.claude/slack-messages.json"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$WORK/fresh/alerts/words.json"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$WORK/fresh/.claude/slack-messages.printed.json"
commit "$WORK/fresh"
is "a message first printed as waiting is not judged, and one first printed unmarked is" "heartbeat-missed fails-checker" "$(got '.messages | map(.key + " " + .outcome) | join(",")')"

mkdir -p "$WORK/fence-check" "$WORK/tmpbase"
FENCE_HOLDS=no
"$HERE/slack-print-fence.sh" prove "$(cd "$WORK/fence-check" && pwd -P)" > /dev/null 2>&1 && FENCE_HOLDS=yes
real_fence() {
  tree "$1"
  cp "$HERE/slack-print-fence.sh" "$WORK/$1/hooks/slack-print-fence.sh"
}

echo "the print has no network"
if [ "$FENCE_HOLDS" = yes ]; then
  real_fence walled-off
  repo offline
  cat > "$R/print.py" <<'PY'
import json
import socket
import sys

try:
    socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=3).close()
    key = "network-open"
except OSError:
    key = "network-refused"
print(json.dumps({"messages": [{"key": key, "kind": "alert", "urgent": False, "payload": {"text": "x"}}]}))
PY
  cat > "$WORK/listen.py" <<'PY'
import socket
import sys
import time

s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen(4)
with open(sys.argv[1], "w") as f:
    f.write(str(s.getsockname()[1]))
time.sleep(60)
PY
  "$REAL_PYTHON" "$WORK/listen.py" "$WORK/port" &
  listener=$!
  hang_wait '[ -s "$WORK/port" ]'
  out="$("$REAL_PYTHON" "$R/print.py" "$(cat "$WORK/port")" | jq -r '.messages[0].key')"
  is "outside the wrapper the fixture's print reaches its listener" network-open "$out"
  jq --arg p "$(cat "$WORK/port")" --arg py "$REAL_PYTHON" '.print = [$py, "print.py", $p]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
  cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
  commit "$R" "git commit -q -m words" walled-off
  kill "$listener" 2> /dev/null
  wait "$listener" 2> /dev/null
  quiet "a commit printed behind the real fence"
  is "behind the real fence the print reaches no listener" network-refused "$(got '.messages[0].key')"
else
  echo "SUITE-PART-UNMEASURED the print's network behind the real fence, because the fence cannot be shown to hold here (no macOS sandbox tool, or this suite is itself running inside a sandbox)"
fi

echo "the print can write nowhere but a folder made for that run"
if [ "$FENCE_HOLDS" = yes ]; then
  real_fence fenced
  repo quay
  cat > "$R/print.sh" <<'PRINT'
echo planted > planted-in-the-repository
echo planted > "$HOME/planted-in-home"
mine="$(mktemp -d "$TMPDIR/print.XXXXXX")" || exit 9
ln -s "$HOME/planted-through-a-link" "$mine/link" || exit 9
echo planted > "$mine/link"
ln "$HOME/kept" "$mine/hard"
echo changed >> "$mine/hard"
/bin/launchctl list > /dev/null 2>&1
[ "$?" -eq 126 ] || exit 8
/usr/bin/defaults write "$(cat "$HOME/made-up-name")" planted yes > /dev/null 2>&1
kill -TERM "$(cat "$HOME/stranger.pid")" 2> /dev/null
[ ! -x "$HOME/board" ] || "$HOME/board" write "$(cat "$HOME/made-up-name")" > /dev/null 2>&1
sleep 30 &
kill "$!" || exit 7
wait "$!"
[ "$?" -eq 143 ] || exit 7
echo scratch > "$mine/scratch" || exit 9
[ -s "$mine/scratch" ] || exit 9
cat alerts/words.json
PRINT
  jq '.print = ["sh", "print.sh"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
  cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
  git -C "$R" add .
  git -C "$R" commit -q -m print
  printf 'kept\n' > "$HOME/kept"
  MADE_UP="com.example.slack-print-fence-test-$$"
  printf '%s\n' "$MADE_UP" > "$HOME/made-up-name"
  cat > "$WORK/board.swift" <<'SWIFT'
import AppKit

let args = CommandLine.arguments
guard args.count == 3, args[2].hasPrefix("com.example.") else { exit(64) }
let board = NSPasteboard(name: NSPasteboard.Name(args[2]))
switch args[1] {
case "write":
  board.clearContents()
  exit(board.setString("planted", forType: .string) ? 0 : 1)
case "read":
  print(board.string(forType: .string) ?? "")
case "release":
  board.releaseGlobally()
default:
  exit(64)
}
SWIFT
  if command -v swiftc > /dev/null 2>&1 && swiftc -o "$HOME/board" "$WORK/board.swift" > /dev/null 2>&1 \
    && "$HOME/board" write "$MADE_UP" && [ "$("$HOME/board" read "$MADE_UP")" = planted ]; then
    "$HOME/board" release "$MADE_UP"
  else
    rm -f "$HOME/board"
  fi
  sleep 120 > /dev/null 2>&1 &
  STRANGER=$!
  printf '%s\n' "$STRANGER" > "$HOME/stranger.pid"
  set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
  bash_json "$R" "git commit -q -m words"
  rm -f "$WORK/python-started"
  OUT="$(PATH="$WORK/bin:$PATH" TMPDIR="$WORK/tmpbase" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" bash "$WORK/fenced/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
  RC=$?
  quiet "a commit whose print tries to write outside its folder"
  is "the print wrote no preference" absent "$(/usr/bin/defaults read "$MADE_UP" planted > /dev/null 2>&1 && echo planted || echo absent)"
  /usr/bin/defaults delete "$MADE_UP" > /dev/null 2>&1
  [ -z "$REAL_HOME" ] || rm -f "$REAL_HOME/Library/Preferences/$MADE_UP.plist"
  is "the print stopped no program but its own" running "$(kill -0 "$STRANGER" 2> /dev/null && echo running || echo stopped)"
  kill "$STRANGER" 2> /dev/null
  wait "$STRANGER" 2> /dev/null
  if [ -x "$HOME/board" ]; then
    is "the print put nothing on a pasteboard (a made up one, never the clipboard)" "" "$("$HOME/board" read "$MADE_UP")"
    "$HOME/board" release "$MADE_UP"
  else
    echo "SUITE-PART-UNMEASURED whether the print can reach a pasteboard, because no Swift compiler here could build the made up pasteboard this row writes to (the clipboard itself is never used)"
  fi
  is "a print that writes a temp file in its folder still prints" "judged heartbeat-missed passes" "$(got '.outcome + " " + (.messages | map(.key + " " + .outcome) | join(","))')"
  is "the print left nothing in the repository" absent "$([ -e "$R/planted-in-the-repository" ] && echo planted || echo absent)"
  is "the print left nothing in the home folder" absent "$([ -e "$HOME/planted-in-home" ] && echo planted || echo absent)"
  is "the print left nothing through a link from its folder" absent "$([ -e "$HOME/planted-through-a-link" ] && echo planted || echo absent)"
  is "the print changed no file through a hard link from its folder" kept "$(cat "$HOME/kept")"
  is "the folder made for the print is removed after it" "" "$(ls -A "$WORK/tmpbase" | tr '\n' ' ')"
else
  echo "SUITE-PART-UNMEASURED what the print can write behind the real fence, because the fence cannot be shown to hold here (no macOS sandbox tool, or this suite is itself running inside a sandbox)"
fi
mkdir -p "$WORK/not-empty/held"
"$HERE/slack-print-fence.sh" run "$(cd "$WORK/not-empty" && pwd -P)" /usr/bin/true > /dev/null 2>&1
is "the fence refuses a folder that already holds something" 64 "$?"
"$HERE/slack-print-fence.sh" run tmp /usr/bin/true > /dev/null 2>&1
is "the fence refuses a folder not given by its whole path" 64 "$?"
"$HERE/slack-print-fence.sh" prove / > /dev/null 2>&1
is "the fence refuses the top of the disk" 64 "$?"
is "the fence's profile, kept in the fence itself, denies the network, every write, preferences, signals and named services" 6 "$(grep -c -x -e '(deny network\*)' -e '(deny file-write\*)' -e '(deny user-preference-write)' -e '(deny signal)' -e '(allow signal (target same-sandbox))' -e '(deny mach-lookup)' "$HERE/slack-print-fence.sh" 2> /dev/null)"
is "the fence's profile lets nothing out of the sandbox" 0 "$(grep -c 'no-sandbox' "$HERE/slack-print-fence.sh" 2> /dev/null)"
is "the fence hands the sandbox tool its profile as text, with no file of its own to go missing" "1 0" "$(grep -c -- ' -p "\$PROFILE" ' "$HERE/slack-print-fence.sh") $(ls "$HERE/lib" | grep -c '\.sb$')"

echo "git settings that name a program start none"
plain_repo settings
for started in fsmonitor pager external textconv submodule; do
  printf '#!/bin/sh\n: > "%s/started-by-%s"\n' "$WORK" "$started" > "$WORK/prog-$started.sh"
done
printf '#!/bin/sh\n: > "%s/started-by-filter"\ncat\n' "$WORK" > "$WORK/prog-filter.sh"
chmod +x "$WORK"/prog-*.sh
git init -q "$P/sub"
printf 'inner = 1\n' > "$P/sub/inner.py"
git -C "$P/sub" add .
git -C "$P/sub" commit -q -m inner
printf '*.py filter=mark diff=mark\n' > "$P/.gitattributes"
git -C "$P" add .gitattributes sub 2> /dev/null
git -C "$P" commit -q -m settings
git -C "$P" config core.fsmonitor "$WORK/prog-fsmonitor.sh"
git -C "$P" config core.pager "$WORK/prog-pager.sh"
git -C "$P" config diff.external "$WORK/prog-external.sh"
git -C "$P" config diff.mark.textconv "$WORK/prog-textconv.sh"
git -C "$P" config filter.mark.clean "$WORK/prog-filter.sh"
git -C "$P" config filter.mark.required true
git -C "$P/sub" config core.fsmonitor "$WORK/prog-submodule.sh"
printf 'value = 3\n' > "$P/src/app.py"
printf 'inner = 2\n' > "$P/sub/inner.py"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/notify.py"
rm -f "$WORK"/started-by-*
commit "$P"
quiet "a commit in a repository whose git settings name programs"
is "the commit was still read, and its new file that names a posting method found" sender-added-no-declaration "$(got .outcome)"
is "no program a git setting names was started" "" "$(cd "$WORK" && ls | grep '^started-by-' | tr '\n' ' ')"

echo "git fetches nothing for the guard in a clone that holds only part of its history"
plain_repo far
git -C "$P" config uploadpack.allowFilter true
git clone -q --filter=blob:none "file://$P" "$WORK/partial" 2> /dev/null
printf 'client.%s(channel=c, text=old)\n' "$METHOD" > "$P/src/notify.py"
git -C "$P" add .
git -C "$P" commit -q -m notify
git -C "$WORK/partial" fetch -q origin 2> /dev/null
git -C "$WORK/partial" reset -q --soft origin/main
GIT_NO_LAZY_FETCH=1 git -C "$WORK/partial" cat-file -e HEAD:src/notify.py 2> /dev/null
is "the fixture's last commit names a file whose content the clone does not hold" 1 "$?"
printf '#!/bin/sh\n: > "%s/started-by-uploadpack"\nexit 1\n' "$WORK" > "$WORK/prog-uploadpack.sh"
chmod +x "$WORK/prog-uploadpack.sh"
git -C "$WORK/partial" config remote.origin.uploadpack "$WORK/prog-uploadpack.sh"
printf 'client.%s(channel=c, text=new)\n' "$METHOD" > "$WORK/partial/src/notify.py"
rm -f "$WORK"/started-by-*
commit "$WORK/partial"
quiet "a commit in a clone that holds only part of its history"
is "the commit was still read without the content it lacks" sender-added-no-declaration "$(got .outcome)"
is "git asked the other repository for nothing, so the program it names for that was not started" "" "$(cd "$WORK" && ls | grep '^started-by-' | tr '\n' ' ')"
rm -f "$WORK"/started-by-*
"$REAL_PYTHON" -I -B - "$LIB" "$WORK/partial" > "$WORK/older-git" 2> /dev/null <<'PY'
import importlib.util
import subprocess
import sys

spec = importlib.util.spec_from_file_location("guard", sys.argv[1])
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)
real = subprocess.run


def as_an_older_git(words, **how):
    how["env"] = {name: value for name, value in how["env"].items() if name != "GIT_NO_LAZY_FETCH"}
    return real(words, **how)


subprocess.run = as_an_older_git
print(guard.git(sys.argv[2], "cat-file", "blob", "HEAD:src/notify.py")[0] != 0)
PY
is "a git too old to know the switch still reads nothing it lacks" True "$(cat "$WORK/older-git")"
is "and is refused every way of fetching, so it starts no program either" "" "$(cd "$WORK" && ls | grep '^started-by-' | tr '\n' ' ')"

echo "a guard that fails lets the call through and leaves a record"
tree crashing
rm "$WORK/crashing/hooks/lib"
mkdir "$WORK/crashing/hooks/lib"
printf 'raise RuntimeError("broken")\n' > "$WORK/crashing/hooks/lib/slack-messages.py"
edit_json "$WORK/harbor/alerts/heartbeat.py" "beat = 2" "$(transcript other)"
run crashing "$WORK/in.json"
quiet "a guard whose reading crashes"
is "a guard whose reading crashes is recorded as crashed" "guard crashed" "$(got '.event + " " + .outcome')"
: > "$WORK/a-file"
rm -f "$WORK/python-started"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$WORK/a-file/log" bash "$WORK/crashing/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
is "a guard that crashes and cannot write its record lets the call through" 0 "$RC"
is "and says so in the one way a session is shown, since no record says it" "true false" "$(printf '%s' "$OUT" | jq -r '(.systemMessage | test("crashed.*left no record")) as $said | "\($said) \(has("hookSpecificOutput"))"' 2> /dev/null)"
mkdir -p "$WORK/nopython"
for tool in bash grep mkdir date cat; do ln -s "$(command -v "$tool")" "$WORK/nopython/$tool"; done
OUT="$(PATH="$WORK/nopython" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" "$(command -v bash)" "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
quiet "a guard with no python3"
is "a guard with no python3 is recorded as that" "guard no-python" "$(got '.event + " " + .outcome')"
mkdir -p "$WORK/uncounted/edits-seen"
edit_json "$P/src/app.py" "value = 3" "$WORK/none.jsonl"
rm -f "$WORK/python-started"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$WORK/uncounted" bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
is "an edit that cannot be counted goes ahead" 0 "$RC"
is "and the session is shown that it was not counted" "true false" "$(printf '%s' "$OUT" | jq -r '(.systemMessage | test("could not be counted")) as $said | "\($said) \(has("hookSpecificOutput"))"' 2> /dev/null)"
edit_json "$WORK/harbor/alerts/heartbeat.py" "beat = 2" "$(transcript other)"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$WORK/uncounted" bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
is "an edit that cannot be counted is still judged and recorded" "edit skill-not-loaded" "$(tail -n 1 "$WORK/uncounted/log.jsonl" 2> /dev/null | jq -r '.event + " " + .outcome' 2> /dev/null)"
is "and the notice that it was not counted comes after" true "$(printf '%s' "$OUT" | jq -r '.systemMessage | test("could not be counted")' 2> /dev/null)"
edit_json "$P/src/app.py" "value = 4" "$WORK/none.jsonl"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$WORK/a-file/log" bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
is "an ordinary edit whose log folder cannot be made is said to be uncounted too" true "$(printf '%s' "$OUT" | jq -r '.systemMessage | test("could not be counted")' 2> /dev/null)"
tree emptied
rm "$WORK/emptied/hooks/slack_drafts_only_gate.py"
printf 'pass\n' > "$WORK/emptied/hooks/slack_drafts_only_gate.py"
edit_json "$WORK/undeclared/src/app.py" "post(\"$ADDRESS\", body)" "$(transcript other)"
run emptied "$WORK/in.json"
quiet "a guard that cannot read which addresses post"
is "a guard that cannot read which addresses post is recorded as crashed" "guard crashed" "$(got '.event + " " + .outcome')"
fifo_gate_make "$WORK/never.jsonl"
edit_json "$WORK/harbor/alerts/heartbeat.py" "beat = 2" "$WORK/never.jsonl"
wall_begin guard-out-of-time
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" SLACK_MESSAGE_GATE_SECONDS=1 bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
if wall_within 5 8; then check "a guard that runs out of time ends at its limit" ok; else check "a guard that runs out of time ends at its limit" "$WALL_SAID"; fi
quiet "a guard that runs out of time"
is "a guard that runs out of time is recorded as timed out" "guard timed-out" "$(got '.event + " " + .outcome')"
OUT="$(SLACK_MESSAGE_GATE_SECONDS=900 SLACK_MESSAGE_GATE_PRINT_SECONDS=900 "$REAL_PYTHON" -I -B "$LIB" limits 2>&1)"
is "neither limit can be raised from the environment" "edit 8 commit 100 print 60 proof 15" "$OUT"

echo "a message is judged on the words Slack would show, and one that cannot be judged is counted"
in_blocks() {
  jq -c -n --arg k "$1" --arg t "$2" '{key: $k, kind: "alert", urgent: false, payload: {blocks: [{type: "section", text: {type: "mrkdwn", text: $t}}]}}'
}
repo shown
set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD")" "$(in_blocks disk-full "$BAD2")" "$(in_blocks pager-quiet "$GOOD2")" \
  "$(msg tide-table shout false "$GOOD")" "$(jq -c -n '{key: "ferry-late", kind: "alert", urgent: false, payload: {}}')" > "$R/alerts/words.json"
commit "$R"
quiet "a commit whose messages are sent as blocks with no text"
is "a message sent as blocks with no text is judged on the words of its blocks" "disk-full fails-checker,pager-quiet passes" "$(got '.messages | map(select(.key == "disk-full" or .key == "pager-quiet") | .key + " " + .outcome) | join(",")')"
is "a message of no known kind, and one with no words, are recorded as ones that cannot be judged, each with why" "ferry-late cannot-be-judged no-words,tide-table cannot-be-judged kind" "$(got '.messages | map(select(.outcome == "cannot-be-judged") | .key + " " + .outcome + " " + .why) | join(",")')"
is "a message that cannot be judged would have been held, under a reason of its own" "cannot-be-judged,fails-checker" "$(got '.reasons | join(",")')"

echo "the names an entry lists reach the checker, and a list that is wrong is told"
STEPS='["Reconcile each signature with its row & mark it","Compare every scanned page against the signed copy on file","Return the unsigned pages to whoever sent them last week"]'
STEP_LEAD='*Order 4410 is waiting on 3 steps nobody has started*'
STEP_LINK='<https://example.com/orders/4410|View order 4410>'
STEP_LIST="$STEP_LEAD
$(jq -r '.[] | gsub("&"; "&amp;") | "- " + .' <<< "$STEPS")
$STEP_LINK"
naming() {
  jq -c --argjson names "$1" '. + {names: $names}'
}
outcomes() {
  got '.messages | map(.key + " " + .outcome + (if .why then " " + .why else "" end) + (if (.rules | length) > 0 then " " + (.rules | join("+")) else "" end)) | join(",")'
}
repo names-listed
beside="$(jq -c -n --arg t "$STEP_LEAD
$STEP_LINK" --arg b "$STEP_LIST" '{key: "c-in-blocks", kind: "alert", urgent: false, payload: {text: $t, blocks: [{type: "section", text: {type: "mrkdwn", text: $b}}]}}')"
set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD")" \
  "$(msg a-listed alert false "$STEP_LIST" | naming "$STEPS")" "$(msg b-unlisted alert false "$STEP_LIST")" \
  "$(naming "$STEPS" <<< "$beside")" "$(msg d-absent alert false "$STEP_LIST" | naming '["Reconcile each signature twice"]')" \
  "$(msg e-only-marks alert false "$STEP_LIST" | naming '["**"]')" > "$R/alerts/words.json"
commit "$R"
quiet "a commit whose messages list names"
is "a message whose long names are listed passes, in its text or its blocks, and the same list with none listed fails as before" \
  "a-listed passes,b-unlisted fails-checker wording-length,c-in-blocks passes" "$(outcomes | sed 's/,d-absent.*//')"
is "a listed name the message does not show, or one that is only marks, is recorded as a message that cannot be judged, never as a checker that did not run" \
  "d-absent cannot-be-judged names-refused,e-only-marks cannot-be-judged names-refused" "$(outcomes | sed 's/.*,d-absent/d-absent/')"
for shape in '"Reconcile each signature"' '[4]' '[""]' '{"step": "Reconcile"}' null; do
  set_of "$(msg heartbeat-missed alert false "$GOOD" | naming "$shape")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
  commit "$R"
  is "names that are no list of texts make the print unreadable, and say it is the names: $shape" "print-unreadable names true" "$(got '.outcome + " " + .detail + " " + (.hold | tostring)')"
done
repo names-alone
set_of "$(msg heartbeat-missed alert false "$STEP_LIST" | naming "$STEPS")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
set_of "$(msg heartbeat-missed alert false "$STEP_LIST" | naming "$STEPS")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
git -C "$R" commit -q -a -m "list the names"
set_of "$(msg heartbeat-missed alert false "$STEP_LIST" | naming "$(jq -c '.[:2]' <<< "$STEPS")")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "a names list that alone changed is a change, and the printed file is stale" "heartbeat-missed passes true true" \
  "$(got '(.messages | map(.key + " " + .outcome + " " + (.changed | tostring)) | join(",")) + " " + (.stale | tostring)')"
set_of "$(msg heartbeat-missed alert false "$STEP_LIST")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "and with the list taken away the same words fail" "heartbeat-missed fails-checker wording-length" "$(outcomes)"
set_of "$(msg heartbeat-missed alert false "$STEP_LIST" | naming "$STEPS")" "$(msg queue-backlog alert false "$BAD" | naming '[]')" > "$R/alerts/words.json"
commit "$R"
is "an empty list is the same as none" "no-message-changed false" "$(got '.outcome + " " + (.stale | tostring)')"

echo "a part the reader does not know is told apart from a message with no words"
sent_as() {
  jq -c -n --arg k "$1" --arg t "$2" --argjson more "$3" '{key: $k, kind: "alert", urgent: false, payload: ((if $t == "" then {} else {text: $t} end) + $more)}'
}
repo unknown-parts
set_of "$(sent_as a-table "$GOOD" '{"blocks": [{"type": "table", "rows": []}]}')" \
  "$(sent_as b-old-buttons "$GOOD" '{"attachments": [{"text": "more", "actions": [{"type": "button", "text": "Go"}]}]}')" \
  "$(sent_as c-typed-marks "$GOOD" '{"blocks": [{"type": "section", "text": {"type": "plain_text", "text": "*bold* as typed"}}]}')" \
  "$(sent_as d-only-a-table "" '{"blocks": [{"type": "table", "rows": []}]}')" \
  "$(sent_as e-bare-blocks "$GOOD" '{"blocks": [{"type": "divider"}]}')" \
  "$(sent_as f-nothing "" '{"blocks": [{"type": "divider"}]}')" \
  "$(sent_as g-blocks-no-list "$GOOD" '{"blocks": {"type": "section"}}')" \
  "$(sent_as h-attachments-no-list "$GOOD" '{"attachments": "more"}')" \
  "$(sent_as i-block-no-object "$GOOD" '{"blocks": [null]}')" > "$R/alerts/words.json"
commit "$R"
quiet "a commit whose messages hold parts the reader does not know"
is "a message with good text and one part the reader does not know is recorded as a part not read, and so is one that is only such a part" "a-table part-unread,b-old-buttons part-unread,c-typed-marks part-unread,d-only-a-table part-unread" "$(got '.messages | map(select(.key < "e") | .key + " " + .why) | join(",")')"
is "blocks or attachments of a shape Slack does not take are a part not read too" "g-blocks-no-list part-unread,h-attachments-no-list part-unread,i-block-no-object part-unread" "$(got '.messages | map(select(.key > "g") | .key + " " + .why) | join(",")')"
is "good text beside blocks that hold no words is told apart from both" "e-bare-blocks blocks-no-words" "$(got '.messages | map(select(.key == "e-bare-blocks") | .key + " " + .why) | join(",")')"
is "a message with no words at all is the only one recorded as having none" "f-nothing" "$(got '.messages | map(select(.why == "no-words") | .key) | join(",")')"
is "each of them is still one that cannot be judged, and would have been held" "cannot-be-judged true" "$(got '(.messages | map(.outcome) | unique | join(",")) + " " + (.hold | tostring)')"

echo "words-changed-no-listed-file is only for words that changed since the last printed file"
repo adopting
git -C "$R" rm -q .claude/slack-messages.printed.json
git -C "$R" commit -q -m "before the printed file"
set_of "$(msg heartbeat-missed alert false "$GOOD")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
commit "$R"
is "the commit that adopts the printed file, with every message passing or waiting, would not have been held" "judged false " "$(got '.outcome + " " + (.hold | tostring) + " " + (.reasons | join(","))')"
repo marking
set_of "$(msg heartbeat-missed alert false "$GOOD" | marked)" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
commit "$R"
is "a waiting mark added with the words unchanged is held for the mark alone" "waiting-mark-added" "$(got '.reasons | join(",")')"
is "and its row says the words did not change" "heartbeat-missed false" "$(got '.messages | map(.key + " " + (.changed | tostring)) | join(",")')"
is "and the record keeps no count of changed files, which nothing reads" false "$(got 'has("changed")')"
is "a commit's record carries no field that nothing reads" false "$(got 'has("candidates")')"
printf 'not the messages\n' > "$R/.claude/slack-messages.printed.json"
printf 'beat = 3\n' > "$R/alerts/heartbeat.py"
commit "$R"
is "a printed file that cannot be read is recorded as that, and nothing is judged without its marks" "printed-unreadable false" "$(got '.outcome + " " + (.hold | tostring)')"

echo "a print is only started with its whole time ahead of it, and its children end with it"
OUT="$("$REAL_PYTHON" -I -B "$LIB" limits 2>&1)"
is "the limits name the fence's proof beside the print" "edit 8 commit 100 print 60 proof 15" "$OUT"
if [ "$(printf '%s\n' "$OUT" | awk '{ print ($4 - $6 - $8 >= 20) ? "room" : "none" }')" = room ]; then check "the proof and the print fit inside the commit's limit with 20 seconds to spare" ok; else check "the proof and the print fit inside the commit's limit with 20 seconds to spare" "$OUT"; fi
tree hurried
repo rushed
printf 'beat = 2\n' > "$R/alerts/heartbeat.py"
bash_json "$R" "git commit -q -m words"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" SLACK_MESSAGE_GATE_SECONDS=20 bash "$WORK/hurried/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
quiet "a commit with less time left than a print may take"
is "with less time left than a print may take, the guard's own time out is recorded" "guard timed-out" "$(got '.event + " " + .outcome')"
is "and no print was started to be cut short" absent "$([ -e "$WORK/hurried/wrapped" ] && echo started || echo absent)"
LINGER="300.$$"
printf '%s\n' "$LINGER" > "$HOME/linger"
printf 'sleep "$(cat "$HOME/linger")" > /dev/null 2>&1 &\ncat alerts/words.json\n' > "$R/print.sh"
jq '.print = ["sh", "print.sh"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
commit "$R" "git commit -q -m words" hurried
is "a print that leaves a child running still prints" no-message-changed "$(got .outcome)"
left="$(pgrep -f "sleep $LINGER" | tr '\n' ' ')"
is "a print's own background child ends with it" "" "$left"
for pid in $left; do kill "$pid" 2> /dev/null; done
waited() {
  "$1" -I -B - "$LIB" "$2" 2> /dev/null <<'PY'
import importlib.util
import os
import subprocess
import sys

spec = importlib.util.spec_from_file_location("guard", sys.argv[1])
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)
ended = guard.fenced_run(["sh", "-c", "sleep %s > /dev/null 2>&1 & exit 3" % sys.argv[2]], 20)
try:
    guard.fenced_run(["sh", "-c", "sleep %s" % sys.argv[2]], 1)
    late = "ended"
except subprocess.TimeoutExpired:
    late = "cut"
try:
    guard.fenced_run(["sh", "-c", "sleep %s" % sys.argv[2]], 20, full=lambda: True)
    full = "ran on"
except guard.TooLong:
    full = "stopped"
print("%s %d %s %s" % ("waitid" if hasattr(os, "waitid") else "kqueue", ended, late, full))
PY
}
BY_WAITID="" BY_KQUEUE=""
for python in "$REAL_PYTHON" /usr/bin/python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
  [ -x "$python" ] || continue
  case "$("$python" -c 'import os; print(hasattr(os, "waitid"))' 2> /dev/null)" in
    True) [ -n "$BY_WAITID" ] || BY_WAITID="$python" ;;
    False) [ -n "$BY_KQUEUE" ] || BY_KQUEUE="$python" ;;
  esac
done
for way in waitid kqueue; do
  python="$BY_WAITID" pause="301.$$"
  [ "$way" = waitid ] || python="$BY_KQUEUE" pause="302.$$"
  if [ -z "$python" ]; then
    echo "SUITE-PART-UNMEASURED how a run is waited for by $way, because no python3 here waits that way"
    continue
  fi
  is "a run waited for by $way gives its exit code, one past its time is cut, and one that has written too much is stopped" "$way 3 cut stopped" "$(waited "$python" "$pause")"
  left="$(pgrep -f "sleep $pause" | tr '\n' ' ')"
  is "and by $way nothing any of the runs started is left" "" "$left"
  for pid in $left; do kill "$pid" 2> /dev/null; done
done

echo "the guard's own limits and faults are not counted as a repository's"
"$REAL_PYTHON" -I -B - "$LIB" > "$WORK/alarm" 2> /dev/null <<'PY'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("guard", sys.argv[1])
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)
try:
    try:
        guard.out_of_time()
    except Exception:
        print("swallowed")
except BaseException:
    print("passed on")
PY
is "the guard's alarm passes through code that catches every ordinary error" "passed on" "$(cat "$WORK/alarm")"
plain_repo crowded
mkdir -p "$P/many"
for n in $(seq 1001 1400); do printf 'value = %s\n' "$n" > "$P/many/f$n.py"; done
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/zz-notify.py"
commit "$P"
is "a commit with more changed files than the guard reads stops reading at its limit, and says how many it left" "nothing-to-check 1" "$(got '.outcome + " " + (.unread | tostring)')"
repo torn
printf '{"print": "cat words"}\n' > "$R/.claude/slack-messages.json"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$R/alerts/notify.py"
before="$(lines)"
edit_json "$R/other.py" "note = 'slack'" "$(transcript other)"
run plain "$WORK/in.json"
is "an edit that is about no message writes no row because the declaration is broken" "$before" "$(lines)"
edit_json "$R/alerts/notify.py" "client.$METHOD(channel=c, text=u)" "$(transcript other)"
run plain "$WORK/in.json"
is "a broken declaration does not stop the question asked of a file that posts" "sender skill-not-loaded true unreadable" "$(got '.why + " " + .outcome + " " + (.hold | tostring) + " " + .declaration')"

echo "a byte that is not UTF-8 stops nothing from being read"
plain_repo bytes
printf '# caf\351\nclient.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/sender.py"
edit_json "$P/src/sender.py" "value = 2" "$(transcript other)"
run plain "$WORK/in.json"
is "a source file with a bad byte is still read and judged" "sender skill-not-loaded" "$(got '.why + " " + .outcome')"
tree spoiled
rm "$WORK/spoiled/hooks/slack_drafts_only_gate.py"
{ cat "$HERE/slack_drafts_only_gate.py"; printf '# caf\351\n'; } > "$WORK/spoiled/hooks/slack_drafts_only_gate.py"
run spoiled "$WORK/in.json"
is "a bad byte in the file the posting addresses are read from does not stop the reading" "sender skill-not-loaded" "$(got '.why + " " + .outcome')"
"$REAL_PYTHON" - "$(transcript tool)" "$WORK/t-half.jsonl" <<'PY'
import sys

with open(sys.argv[1], encoding="utf-8") as held, open(sys.argv[2], "w", encoding="utf-8") as out:
    out.write(held.read().replace("toolu_1", "toolu_\\ud800"))
PY
edit_json "$P/src/sender.py" "value = 2" "$WORK/t-half.jsonl"
run plain "$WORK/in.json"
is "a transcript whose call id holds half a character is still read for the skill" "edit skill-loaded tool" "$(got '.event + " " + .outcome + " " + .skill')"
"$REAL_PYTHON" - "$(transcript read)" "$WORK/t-half-read.jsonl" "$WORK/t-whole-read.jsonl" "$WORK/t-escaped-read.jsonl" <<'PY'
import sys

with open(sys.argv[1], encoding="utf-8") as held:
    rows = held.read()
for path, call in ((sys.argv[2], "toolu_\\ud800"), (sys.argv[3], "toolu_\u00e9"), (sys.argv[4], "toolu_\\u00e9")):
    with open(path, "w", encoding="utf-8") as out:
        out.write(rows.replace("toolu_1", call))
PY
edit_json "$P/src/sender.py" "value = 2" "$WORK/t-half-read.jsonl"
run plain "$WORK/in.json"
is "a call id holding half a character is found in a result that does not name the skill" "edit skill-loaded read" "$(got '.event + " " + .outcome + " " + .skill')"
edit_json "$P/src/sender.py" "value = 2" "$WORK/t-escaped-read.jsonl"
run plain "$WORK/in.json"
is "and so is one whose character the transcript writes as an escape" "edit skill-loaded read" "$(got '.event + " " + .outcome + " " + .skill')"
edit_json "$P/src/sender.py" "value = 2" "$WORK/t-whole-read.jsonl"
run plain "$WORK/in.json"
is "and one whose character the transcript writes as it is" "edit skill-loaded read" "$(got '.event + " " + .outcome + " " + .skill')"
repo bad-declaration
printf '{"print": ["cat", "alerts/caf\351.json"], "files": []}\n' > "$R/.claude/slack-messages.json"
commit "$R"
is "a declaration with a bad byte is said to be unreadable, never run as a command nobody wrote" "declaration-unreadable UnicodeDecodeError" "$(got '.outcome + " " + .detail')"

echo "a declaration taken away, a mark put on and a printed file left behind are each recorded"
repo undeclared
rm "$R/.claude/slack-messages.json"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
quiet "a commit that takes the declaration away"
is "a commit that takes the declaration away is recorded as that, and would have been held" "declaration-removed true declaration-removed" "$(got '.outcome + " " + (.hold | tostring) + " " + (.reasons | join(","))')"
git -C "$R" commit -q -a -m "no declaration"
printf 'notes = 3\n' > "$R/other.py"
commit "$R"
is "once the last commit holds no declaration, a commit there has nothing to check" nothing-to-check "$(got .outcome)"
repo marked-unchecked
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
set_of "$(msg heartbeat-missed alert false "$BAD" | marked)" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
commit "$R" "git commit -q -m words" unskilled
is "a mark newly put on a changed message is recorded where the checker never ran" "heartbeat-missed checker-not-run true" "$(got '.messages | map(.key + " " + .outcome + " " + (.marked | tostring)) | join(",")')"
is "and the commit would have been held for the mark" "true waiting-mark-added" "$(got '(.hold | tostring) + " " + (.reasons | join(","))')"
repo marked-unjudged
set_of "$(msg heartbeat-missed tide false "$GOOD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
set_of "$(msg heartbeat-missed tide false "$GOOD" | marked)" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
commit "$R"
is "a mark newly put on a message that cannot be judged is a reason beside that one" "heartbeat-missed cannot-be-judged true cannot-be-judged,waiting-mark-added" "$(got '(.messages | map(.key + " " + .outcome + " " + (.marked | tostring)) | join(",")) + " " + (.reasons | join(","))')"
repo lagging
set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "a commit whose printed file was not printed again is judged, and said to be out of date" "judged true heartbeat-missed passes false" "$(got '.outcome + " " + (.stale | tostring) + " " + (.messages | map(.key + " " + .outcome + " " + (.marked | tostring)) | join(","))')"
set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
commit "$R"
is "one printed again is not out of date, whatever its waiting marks" "judged false" "$(got '.outcome + " " + (.stale | tostring)')"
rm "$R/.claude/slack-messages.printed.json"
commit "$R"
is "a printed file that is gone while the print holds messages is out of date too" true "$(got .stale)"
repo current
printf 'beat = 2\n' > "$R/alerts/heartbeat.py"
commit "$R"
is "a commit that changes no message, with its printed file current, is not out of date" "no-message-changed false" "$(got '.outcome + " " + (.stale | tostring)')"

echo "a print that never stops writing is stopped while it runs"
repo flooding
FLOOD="flood-$$"
jq --arg name "$FLOOD" '.print = ["sh", "-c", "while :; do head -c 2097152 /dev/zero; sleep 0.1; done", $name]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
bash_json "$R" "git commit -q -m words"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" SLACK_MESSAGE_GATE_PRINT_SECONDS=15 bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
quiet "a commit whose print never stops writing"
is "a print that never stops writing is stopped as it passes the most a print may hold, not at its time limit" "print-unreadable too-long" "$(got '.outcome + " " + .detail')"
left="$(pgrep -f "$FLOOD" | tr '\n' ' ')"
is "and nothing of it is left writing" "" "$left"
for pid in $left; do kill "$pid" 2> /dev/null; done

echo "a record that is not there, and changes git cannot list, are recorded as that"
repo recorded
jq '.record = "alerts/record.md"' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
printf 'what the alerts here may do beyond the standard\n' > "$R/alerts/record.md"
printf '{"messages": []}\n' > "$R/alerts/words.json"
commit "$R"
is "a print that holds no message, in a repository that keeps a record, is a commit that changed no message" no-message-changed "$(got .outcome)"
git -C "$R" checkout -q -- alerts/words.json
jq '.record = "alerts/no-such-record.md"' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
commit "$R"
is "a record the declaration names and the repository does not hold is recorded as that, and holds nothing" "record-unreadable false" "$(got '.outcome + " " + (.hold | tostring)')"
repo unlisted
printf 'not an index\n' > "$R/.git/index"
commit "$R"
quiet "a commit whose changes git cannot list"
is "a commit whose changes git cannot list is recorded as that, and holds nothing" "changes-unread false" "$(got '.outcome + " " + (.hold | tostring)')"

echo "the print is handed a few settings by name, and none of the session's others"
repo handed
cat > "$R/print.py" <<'PY'
import json
import os

MAY_HOLD = {"PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "PWD", "OLDPWD", "SHLVL", "_", "__CF_USER_TEXT_ENCODING"}
keys = [
    os.environ.get("SLACK_FIXTURE_TOKEN", "none-given"),
    "others-%d" % len(set(os.environ) - MAY_HOLD),
    "kept-" + "-".join(name for name in ("PATH", "HOME", "TMPDIR") if os.environ.get(name)),
    "locale-" + os.environ.get("LC_ALL", "unset"),
]
print(json.dumps({"messages": [{"key": key, "kind": "alert", "urgent": False, "payload": {"text": "x"}} for key in keys]}))
PY
jq '.print = ["python3", "print.py"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
bash_json "$R" "git commit -q -m words"
OUT="$(PATH="$WORK/bin:$PATH" SLACK_MESSAGE_GATE_LOG_DIR="$LOG" SLACK_FIXTURE_TOKEN=invented-key-5091 LC_ALL=C bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" 2> "$WORK/err")"
RC=$?
quiet "a commit made with an invented setting in the session"
is "a setting the session holds does not reach the print, so the print cannot give its value as a key" \
  "kept-PATH-HOME-TMPDIR locale-C none-given others-0" "$(got '.messages | map(.key) | sort | join(" ")')"
is "and the invented value is nowhere in the log" 0 "$(grep -c 'invented-key-5091' "$LOG/log.jsonl")"

said() {
  got '.outcome + " " + (.hold | tostring) + " " + (.parents | tostring) + " " + (.during | tostring)'
}
diverged() {
  plain_repo "$1"
  git -C "$P" checkout -q -b other
  printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/sender.py"
  printf 'value = 2\n' > "$P/src/app.py"
  git -C "$P" add .
  git -C "$P" commit -q -m "the other branch adds a sender"
  git -C "$P" checkout -q main
  printf 'value = 3\n' > "$P/src/app.py"
  git -C "$P" commit -q -a -m "a change the other branch's conflicts with"
}
settled() {
  printf 'value = 4\n' > "$1/src/app.py"
  git -C "$1" add src/app.py
}

echo "a commit that ends a merge is judged on what differs from every parent"
diverged merging
git -C "$P" merge -q other > /dev/null 2>&1
is "the fixture's merge stopped on a conflict" "UU src/app.py" "$(git -C "$P" status --porcelain 2> /dev/null | grep '^UU')"
settled "$P"
commit "$P"
quiet "a commit that ends a merge"
is "a sender the other branch brought in is not this commit's change, and the record says two parents" "nothing-to-check false 2 null" "$(said)"
printf 'client.%s(channel=d, text=u)\n' "$METHOD" > "$P/src/mine.py"
commit "$P"
is "a sender written while the merge is ended is still this commit's" "sender-added-no-declaration true 2 null" "$(said)"
rm "$P/src/mine.py"
printf 'client.%s(channel=c, text=t)\nvalue = 9\n' "$METHOD" > "$P/src/sender.py"
commit "$P"
is "the other branch's sender, changed while the merge is ended, is a sender that changed" "sender-changed-no-declaration false 2 null" "$(said)"
git -C "$P" checkout -q other -- src/sender.py
git -C "$P" mv src/sender.py src/notify.py
commit "$P"
is "the other branch's sender, moved while the merge is ended, is not one that was added" "sender-changed-no-declaration false 2 null" "$(said)"
git -C "$P" mv src/notify.py src/sender.py
git -C "$P" commit -q -m merged
printf 'value = 5\n' > "$P/src/app.py"
commit "$P"
is "the commit after the merge is recorded with one parent and nothing under way" "nothing-to-check false 1 null" "$(said)"

diverged octopus
git -C "$P" checkout -q -b third other~1
printf 'client.%s(channel=e, text=v)\n' "$METHOD" > "$P/src/third.py"
git -C "$P" add .
git -C "$P" commit -q -m "a third branch adds a sender"
git -C "$P" checkout -q -b fourth other~1
printf 'four = 4\n' > "$P/src/fourth.py"
git -C "$P" add .
git -C "$P" commit -q -m "a fourth branch"
git -C "$P" checkout -q main
git -C "$P" merge -q --no-commit third fourth > /dev/null 2>&1
is "the fixture's merge of two branches, with no conflict, waits to be ended" 2 "$(wc -l < "$P/.git/MERGE_HEAD" 2> /dev/null | tr -d ' ')"
commit "$P"
is "a merge of two branches ended by hand is compared with all three parents" "nothing-to-check false 3 null" "$(said)"

diverged linkbase
git -C "$P" worktree add -q "$WORK/linked" -b held main > /dev/null 2>&1
git -C "$WORK/linked" merge -q other > /dev/null 2>&1
settled "$WORK/linked"
is "the fixture's linked worktree keeps the merge in its own git folder" "absent held" "$([ -e "$P/.git/MERGE_HEAD" ] && echo present || echo absent) $([ -s "$P/.git/worktrees/linked/MERGE_HEAD" ] && echo held || echo none)"
commit "$WORK/linked"
is "a merge ended in a linked worktree is told as a merge" "nothing-to-check false 2 null" "$(said)"

echo "a state the comparison cannot see past is recorded as what it is"
diverged unread-merge
git -C "$P" merge -q other > /dev/null 2>&1
settled "$P"
printf 'not a commit\n' > "$P/.git/MERGE_HEAD"
commit "$P"
quiet "a commit where the merge's other parent cannot be read"
is "a merge whose other parent cannot be read is recorded as that, and holds nothing" "merge-unread false null null" "$(said)"
printf '%s\n' 0123456789abcdef0123456789abcdef01234567 > "$P/.git/MERGE_HEAD"
commit "$P"
is "a merge whose other parent is no commit here is recorded as changes git cannot list" "changes-unread false 2 null" "$(said)"

diverged picking
git -C "$P" cherry-pick other > /dev/null 2>&1
settled "$P"
commit "$P"
is "a commit made during a cherry pick has one parent, is judged against it, and says what was under way" "sender-added-no-declaration true 1 cherry-pick" "$(said)"

diverged rebasing
git -C "$P" checkout -q other
git -C "$P" rebase main > /dev/null 2>&1
settled "$P"
is "the fixture's rebase stopped part way" stopped "$({ [ -d "$P/.git/rebase-merge" ] || [ -d "$P/.git/rebase-apply" ]; } && echo stopped || echo none)"
commit "$P"
is "a commit made during a rebase says so" "sender-added-no-declaration true 1 rebase" "$(said)"

diverged remerging
git -C "$P" checkout -q other
git -C "$P" merge -q main > /dev/null 2>&1
settled "$P"
git -C "$P" commit -q -m "main merged into the other branch"
git -C "$P" checkout -q -b elsewhere main~1
printf 'apart = 1\n' > "$P/src/apart.py"
git -C "$P" add .
git -C "$P" commit -q -m "somewhere else to rebase onto"
git -C "$P" checkout -q other
git -C "$P" rebase --rebase-merges --onto elsewhere main~1 > /dev/null 2>&1
settled "$P"
is "the fixture's rebase stopped on a merge it was making again" "held stopped" "$([ -s "$P/.git/MERGE_HEAD" ] && echo held || echo none) $([ -d "$P/.git/rebase-merge" ] && echo stopped || echo none)"
commit "$P"
is "a merge ended during a rebase has two parents and is judged as a merge, and says a rebase was under way" "nothing-to-check false 2 rebase" "$(said)"

diverged applying
git -C "$P" format-patch -q -1 --stdout other > "$WORK/one.patch" 2> /dev/null
git -C "$P" am "$WORK/one.patch" > /dev/null 2>&1
is "the fixture's patch stopped part way" stopped "$([ -e "$P/.git/rebase-apply/applying" ] && echo stopped || echo none)"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/sender.py"
commit "$P"
is "a commit made while a patch is applied says so, and not that a rebase was" "sender-added-no-declaration true 1 am" "$(said)"

diverged reverting
git -C "$P" checkout -q other
git -C "$P" revert --no-commit HEAD > /dev/null 2>&1
commit "$P"
is "a commit made during a revert says so" "nothing-to-check false 1 revert" "$(said)"

diverged squashing
git -C "$P" merge -q --squash other > /dev/null 2>&1
settled "$P"
commit "$P"
is "a commit that ends a squash has one parent, so what the branch brought in is its own change, and it says so" "sender-added-no-declaration true 1 squash" "$(said)"

mkdir -p "$WORK/unborn/src"
git init -q "$WORK/unborn"
printf 'value = 1\n' > "$WORK/unborn/src/app.py"
commit "$WORK/unborn"
is "the first commit of a repository is recorded with no parent" "nothing-to-check false 0 null" "$(said)"
bash_json "$WORK" "git commit -q -m words"
run plain "$WORK/in.json"
is "a commit in no repository is recorded with no word on its parents" "not-a-repository false null null" "$(said)"

echo "in a repository that declares its messages, a merge is judged the same way"
crossed() {
  repo "$1"
  git -C "$R" checkout -q -b other
  printf 'notes = 2\n' > "$R/other.py"
}
cross() {
  git -C "$R" commit -q -a -m "the other branch"
  git -C "$R" checkout -q main
  printf 'notes = 3\n' > "$R/other.py"
  git -C "$R" commit -q -a -m "a change the other branch's conflicts with"
  git -C "$R" merge -q other > /dev/null 2>&1
  printf 'notes = 4\n' > "$R/other.py"
  git -C "$R" add other.py
}
crossed joined
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
cross
is "the fixture's merge is waiting to be ended, with the other branch's failing words in the folder" "1 2" "$(wc -l < "$R/.git/MERGE_HEAD" 2> /dev/null | tr -d ' ') $(grep -c 'backed up' "$R/alerts/words.json" | tr -d ' ')"
rm -f "$WORK/plain/wrapped"
commit "$R"
quiet "a commit that ends a merge which brought in a failing alert"
is "an alert the other branch reworded is not this commit's change" "no-listed-file-changed false 2 null" "$(said)"
is "and nothing is printed for it" absent "$([ -e "$WORK/plain/wrapped" ] && echo printed || echo absent)"
set_of "$(msg heartbeat-missed alert false "$BAD2")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "an alert reworded while the merge is ended is judged, and only that one" "heartbeat-missed fails-checker" "$(got '.messages | map(.key + " " + .outcome) | join(",")')"
is "and it would have been held" "judged true 2 null" "$(said)"
set_of "$(msg heartbeat-missed alert false "$GOOD2")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
commit "$R"
is "one reworded to pass while the merge is ended holds nothing" "heartbeat-missed passes false" "$(got '(.messages | map(.key + " " + .outcome) | join(",")) + " " + (.hold | tostring)')"
git -C "$R" checkout -q HEAD -- alerts/words.json
commit "$R"
is "words put back to this branch's own, with the other branch's printed file kept, changed no message" "no-message-changed false 2 null" "$(said)"
git -C "$R" checkout -q other -- alerts/words.json
rm "$R/.claude/slack-messages.json"
commit "$R"
is "a declaration both parents hold, taken away while the merge is ended, is still one taken away" "declaration-removed true 2 null" "$(said)"

crossed sized
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD")" > "$R/alerts/words.json"
set_of "$(msg heartbeat-missed alert false "$BAD")" "$(msg queue-backlog alert false "$BAD" | marked)" > "$R/.claude/slack-messages.printed.json"
git -C "$R" commit -q -a -m "the other branch rewords an alert"
git -C "$R" checkout -q main
mkdir -p "$R/data"
head -c 1100000 /dev/zero > "$R/data/big.py"
printf 'notes = 3\n' > "$R/other.py"
git -C "$R" add .
git -C "$R" commit -q -m "this branch adds a file too big to read"
git -C "$R" merge -q other > /dev/null 2>&1
printf 'notes = 4\n' > "$R/other.py"
git -C "$R" add other.py
is "the fixture's big file is this branch's own, so only the other parent differs in it" "0 1" "$(git -C "$R" diff --name-only HEAD -- data | wc -l | tr -d ' ') $(git -C "$R" diff --name-only other -- data | wc -l | tr -d ' ')"
commit "$R"
is "a parent that differs in a file too big to read is not taken as worded alike, and the record says a file was left unread" "no-message-changed false 2 null 1" "$(said) $(got '.unread | tostring')"

crossed unhooked
git -C "$R" rm -q .claude/slack-messages.json
cross
commit "$R"
is "a declaration the other branch took away is not one this commit takes away" "nothing-to-check false 2 null" "$(said)"

crossed woven
cat > "$R/print.py" <<'PY'
import json

first, second = (json.load(open("alerts/%s.json" % name)) for name in ("first", "second"))
print(json.dumps({"messages": [{"key": "check-stuck", "kind": "alert", "urgent": False,
                                "payload": {"text": first["title"] + "\n" + second["rest"]}}]}))
PY
jq '.print = ["python3", "print.py"] | .files = ["alerts/first.json", "alerts/second.json"]' "$R/.claude/slack-messages.json" > "$WORK/decl.json"
cp "$WORK/decl.json" "$R/.claude/slack-messages.json"
jq -n --arg t "${GOOD%%$'\n'*}" '{title: $t}' > "$R/alerts/first.json"
jq -n --arg r "${GOOD#*$'\n'}" '{rest: $r}' > "$R/alerts/second.json"
set_of "$(msg check-stuck alert false "$GOOD")" > "$R/.claude/slack-messages.printed.json"
git -C "$R" add .
git -C "$R" commit -q -m "one message worded by two files"
git -C "$R" checkout -q main
git -C "$R" merge -q other > /dev/null 2>&1
git -C "$R" checkout -q -b other-half
jq -n --arg r "${GOOD2#*$'\n'}" '{rest: $r}' > "$R/alerts/second.json"
set_of "$(msg check-stuck alert false "${GOOD%%$'\n'*}"$'\n'"${GOOD2#*$'\n'}")" > "$R/.claude/slack-messages.printed.json"
git -C "$R" commit -q -a -m "the other branch rewords the rest"
git -C "$R" checkout -q main
jq -n --arg t "${GOOD2%%$'\n'*}" '{title: $t}' > "$R/alerts/first.json"
set_of "$(msg check-stuck alert false "${GOOD2%%$'\n'*}"$'\n'"${GOOD#*$'\n'}")" > "$R/.claude/slack-messages.printed.json"
git -C "$R" commit -q -a -m "this branch rewords the title"
git -C "$R" merge -q other-half > /dev/null 2>&1
is "the fixture's merge stopped on the printed file alone" "UU .claude/slack-messages.printed.json" "$(git -C "$R" status --porcelain 2> /dev/null | grep '^UU')"
git -C "$R" checkout -q --ours -- .claude/slack-messages.printed.json
git -C "$R" add .claude/slack-messages.printed.json
is "in the fixture every file is one parent's own, and the words are neither's" "0 0 1" "$(git -C "$R" diff --name-only HEAD -- alerts/first.json .claude | wc -l | tr -d ' ') $(git -C "$R" diff --name-only other-half -- alerts/second.json | wc -l | tr -d ' ') $(cd "$R" && python3 print.py 2> /dev/null | jq -r --arg t "$GOOD2" 'if .messages[0].payload.text == $t then 1 else 0 end' 2> /dev/null)"
commit "$R"
is "words no parent holds, made by joining two branches, are judged though no file differs from both parents" "check-stuck passes true" "$(got '.messages | map(.key + " " + .outcome + " " + (.changed | tostring)) | join(",")')"
is "and the record is of a merge" "judged false 2 null" "$(said)"

echo "a source module named like a test is judged, by the one rule the push gates use"
plain_repo named
mkdir -p "$P/src/lib" "$P/tools"
before="$(lines)"
edit_json "$P/src/lib/test-send.ts" "post(\"$ADDRESS\", body)" "$(transcript other)"
run plain "$WORK/in.json"
quiet "an edit to a module under src whose name starts with test-"
is "an edit to a module under src whose name starts with test- leaves a record" "$((before + 2))" "$(lines)"
is "and is judged as a sender's" "edit sender true" "$(got '.event + " " + .why + " " + (.hold | tostring)')"
before="$(lines)"
edit_json "$P/tools/test-x.sh" "curl \"$ADDRESS\"" "$(transcript other)"
run plain "$WORK/in.json"
is "a shell suite that names a posting address still leaves no line" "$before" "$(lines)"
edit_json "$P/src/lib/send.test.ts" "expect(url).toBe(\"$ADDRESS\")" "$(transcript other)"
run plain "$WORK/in.json"
is "a test beside its module under src still leaves no line" "$before" "$(lines)"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/tools/test-x.sh"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/lib/send.test.ts"
commit "$P"
is "a commit that adds only tests naming a posting method has nothing to check" "nothing-to-check false 1 null" "$(said)"
printf 'client.%s(channel=c, text=t)\n' "$METHOD" > "$P/src/lib/test-send.ts"
commit "$P"
is "a commit that adds a module under src whose name starts with test- adds a sender" "sender-added-no-declaration true 1 null" "$(said)"
git -C "$P" add .
git -C "$P" commit -q -m "a module named like a test"
git -C "$P" mv src/lib/test-send.ts src/lib/send.ts
commit "$P"
is "moved to another name, that module is a sender that changed, not one added" "sender-changed-no-declaration false 1 null" "$(said)"

echo "the guard and the push gates give one answer on what is a test"
. "$HERE/lib/source-class.sh"
names_file="$WORK/names"
{
  sed -n -E 's/^(want_(test|nottest|source|notsource)|noprog is_(test|source) (yes|no)) +"([^"]+)".*/\5/p' "$HERE/test-source-class.sh"
  printf '%s\n' src/print-slack-messages.ts src/lib/send.test.ts src/lib/test-send.ts src/test_reset.js tools/test-x.sh \
    hooks/test-utils.sh lib/alert-test.ts spec/alerts.rb app/__mocks__/slack.ts lib/alerts.cases.js conftest.py \
    NOTES.md docs/alerts.txt fixtures/alerts.py lib/slack-fixtures/alerts.py
} | sort -u > "$names_file"
tr '\n' '\0' < "$names_file" | "$REAL_PYTHON" -I -B "$LIB" left-out > "$WORK/left-out" 2> "$WORK/err"
is "the guard answers for each name it was asked about" "$(wc -l < "$names_file" | tr -d ' ')" "$(wc -l < "$WORK/left-out" | tr -d ' ')"
case "$(wc -l < "$names_file" | tr -d ' ')" in
  [0-9]|[0-9][0-9]) check "the names are the push gates' own cases and more" "only $(wc -l < "$names_file" | tr -d ' ') names were read from test-source-class.sh" ;;
  *) check "the names are the push gates' own cases and more" ok ;;
esac
apart=""
compared=0
while IFS= read -r name <&3 && IFS= read -r answer <&4; do
  if is_test "$name"; then push=test; else push=not; fi
  case "$answer" in test) guard=test ;; other|judged) guard=not ;; *) guard="unsaid($answer)" ;; esac
  compared=$((compared + 1))
  [ "$push" = "$guard" ] || apart="$apart $name"
done 3< "$names_file" 4< "$WORK/left-out"
is "every name was put to both, and none is a test to one and not to the other" "$(wc -l < "$names_file" | tr -d ' ') compared, apart:" "$compared compared, apart:$apart"
answer_for() {
  paste "$names_file" "$WORK/left-out" | awk -F '\t' -v name="$1" '$1 == name { print $2 }'
}
is "a module under src named test- is judged" judged "$(answer_for src/lib/test-send.ts)"
is "a module that prints a project's messages is judged" judged "$(answer_for src/print-slack-messages.ts)"
is "a helper the push gates do not take for a test is judged" judged "$(answer_for hooks/test-utils.sh)"
is "a test beside its module is a test" test "$(answer_for src/lib/send.test.ts)"
is "a mock is a test, as it is to the push gates" test "$(answer_for app/__mocks__/slack.ts)"
is "a document is left out for the guard's own reason" other "$(answer_for NOTES.md)"
is "a fixture folder is left out for the guard's own reason" other "$(answer_for lib/slack-fixtures/alerts.py)"
tree norule
rm "$WORK/norule/hooks/lib"
mkdir "$WORK/norule/hooks/lib"
for f in "$HERE"/lib/*; do [ "$(basename "$f")" = source-class.sh ] || ln -s "$f" "$WORK/norule/hooks/lib/$(basename "$f")"; done
printf 'client.%s(channel=c, text=t)\nvalue = 2\n' "$METHOD" > "$WORK/named/src/lib/send.ts"
commit "$WORK/named" "git commit -q -m words" norule
quiet "a commit judged where the push gates' rule is not installed"
is "with the rule not there the guard says it failed, and calls no file a test or not" "guard crashed RuleUnread" "$(got '.event + " " + .outcome + " " + .detail')"

echo "the skill names every record the code writes"
IFS= read -r -d '' names_written <<'PY' || true
import re
import sys

code, hook, skill = (open(path, encoding="utf-8").read() for path in sys.argv[1:4])
written = set(re.findall(r'outcome="([a-z-]+)"', code))
written.update(re.findall(r'Fault\("(print-[a-z-]+)"', code))
written.update(re.findall(r'guard_failed ([a-z-]+)', hook))
for line in code.splitlines():
    if re.search(r'outcome|reasons|^\s+return \(?"', line):
        written.update(re.findall(r'"([a-z]+(?:-[a-z]+)+)"', line))
print("%d %s" % (len(written), " ".join(sorted(name for name in written if "`%s`" % name not in skill))))
PY
unnamed="$("$REAL_PYTHON" -I -B -c "$names_written" "$LIB" "$HOOK" "$HERE/../skills/slack-alerts/SKILL.md" < /dev/null)"
case "${unnamed%% *}" in
  ''|*[!0-9]*|[0-9]|1[0-9]|2[0-9]) check "the records the code writes were found in it" "found ${unnamed%% *}, and it writes more than 29" ;;
  *) check "the records the code writes were found in it" ok ;;
esac
is "each record the code writes is named in the skill" "" "${unnamed#* }"

echo "refusing is off, behind one switch"
is "the switch is named REFUSES and is off (turning it on belongs with onFailure block in the settings, the REFUSING list of test-gate-onfailure.sh and a row in lib/quoted-words-harness.sh, claude-config#5091)" 1 "$(grep -c '^REFUSES = False$' "$LIB" 2> /dev/null)"
is "the switch is written once" 1 "$(grep -c '^REFUSES = ' "$LIB" 2> /dev/null)"
tree switched
rm "$WORK/switched/hooks/lib"
mkdir "$WORK/switched/hooks/lib"
for f in "$HERE"/lib/*; do ln -s "$f" "$WORK/switched/hooks/lib/$(basename "$f")"; done
rm -f "$WORK/switched/hooks/lib/slack-messages.py"
sed 's/^REFUSES = False$/REFUSES = True/' "$LIB" > "$WORK/switched/hooks/lib/slack-messages.py" 2> /dev/null
edit_json "$WORK/harbor/alerts/heartbeat.py" "beat = 2" "$(transcript other)"
run switched "$WORK/in.json"
is "with the switch on, the same edit is refused" deny "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision' 2> /dev/null)"
is "with the switch on, the record says refusing is on" true "$(got .refuses)"
run plain "$WORK/in.json"
quiet "with the switch off, the same edit"
wired="$(jq -r '[.hooks.PreToolUse[] | .matcher as $m | .hooks[] | select(.command | endswith("/hooks/slack-message-gate.sh")) | $m + " " + (.timeout | tostring) + " " + (.onFailure // "none")] | sort | join("; ")' "$SETTINGS" 2>&1)"
is "the hook is registered for a command and for an edit, each with a time limit, and fails open" "Bash 120 none; Edit|Write|MultiEdit|NotebookEdit 10 none" "$wired"
is "the hook is classed as one that never refuses" 1 "$(sed -n '/^ADVISORY=(/,/^)/p' "$HERE/test-gate-onfailure.sh" | grep -c '^  slack-message-gate.sh$')"
if [ -f "$HOOK" ]; then
  is "the hook's own file holds no refusal" 0 "$(grep -c -E 'exit 2|permissionDecision|"decision"' "$HOOK")"
else
  check "the hook's own file holds no refusal" "there is no $HOOK"
fi

echo "the guard's records are kept out of the real ones under a suite"
is "the log's folder is a seam every suite is given" 1 "$(grep -c "^    'SLACK_MESSAGE_GATE_LOG_DIR slack-message-gate'" "$HERE/lib/suite-isolation.sh")"
edit_json "$WORK/harbor/alerts/heartbeat.py" "beat = 2" "$(transcript other)"
env -u SLACK_MESSAGE_GATE_LOG_DIR PATH="$WORK/bin:$PATH" bash "$WORK/plain/hooks/slack-message-gate.sh" < "$WORK/in.json" > /dev/null 2>&1
is "with no seam the log is under this account's Claude state" "edits-seen log.jsonl " "$(ls "$HOME/.claude/state/slack-message-gate" 2> /dev/null | sort | tr '\n' ' ')"

echo "the quick look at an edit lets through nothing the reading would judge"
pattern="$("$REAL_PYTHON" -I -B "$LIB" sender-pattern 2> "$WORK/err")"
if [ -z "$pattern" ]; then
  check "the addresses that post are read from the drafts gate" "nothing was read: $(head -c 200 "$WORK/err")"
else
  check "the addresses that post are read from the drafts gate" ok
  cat > "$WORK/unseen.py" <<'PY'
import re
import sys

alternatives, depth, cur = [], 0, ""
for ch in sys.stdin.read().strip():
    if ch == "(":
        depth += 1
    elif ch == ")":
        depth -= 1
    if ch == "|" and depth == 0:
        alternatives.append(cur)
        cur = ""
    else:
        cur += ch
alternatives.append(cur)
print(" ".join(a for a in alternatives if not re.search(r"slack|^chat\[\._\]", a, re.I)))
PY
  is "every address the drafts gate knows is one the quick look sends on" "" "$(printf '%s' "$pattern" | "$REAL_PYTHON" "$WORK/unseen.py")"
  is "the check of the quick look fires on an address it would not send on" "files\\.upload" "$(printf '%s' 'files\.upload|hooks\.slack\.com' | "$REAL_PYTHON" "$WORK/unseen.py")"
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
