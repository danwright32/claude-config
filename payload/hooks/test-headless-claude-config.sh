#!/usr/bin/env bash
# Tests for the guard that every headless `claude -p` launch decides what config it loads
# (claude-config#538).
#
# A headless run started by a hook inherits the whole global CLAUDE.md and all twelve lessons index
# files unless something says otherwise, and nothing in the call shows it. Measured 2026-09-23: the
# findings harvester took 64,868 input tokens with them and 29,663 without, on every harvest, and
# answered a question about lesson L1001 by quoting it. So each launch either switches the config
# off (CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 on the launch itself) or says why it keeps it or already
# excludes it, with a `# claude-mds-ok: <reason>` comment directly above the statement.
#
# And each launch chooses its prompt cache lifetime (claude-config#1601): on a subscription the
# default writes the prompt to the one hour cache at twice the input price, and in the week to
# 2026-10-23 headless runs wrote 113.4M tokens there and almost never read them back (#1573). So a
# launch carries DISABLE_PROMPT_CACHING=1 or CLAUDE_CODE_PROMPT_CACHE_TTL=<lifetime>, or a
# `# prompt-cache-ok: <reason>` comment saying why the default is right.
#
# And each launch names its tools (claude-config#4114): with none named a headless run has Claude
# Code's default set, a shell included, and the lessons review ran a project's own script while it
# reviewed. So a launch carries --tools with no tool at all or only Read, Grep and Glob, and there
# is no comment that excuses one.
#
# Driven against fixtures FIRST, so every outcome is produced rather than merely reachable (L151),
# then against the real tree, because a scan proven only over files this suite wrote says nothing
# about the one anybody runs (L52).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/lib/headless-claude-config.py"
# The installed copy of these hooks has no repository above it, and this suite is about the
# repository (see test-scan-subshell-globals.sh for what walking $HOME instead cost).
# The checkout is found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663),
# which prints nothing for an installed copy or a copy inside some other repository.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -z "$REPO" ]; then
  echo "test-headless-claude-config: $DIR/.. is not the payload of a claude-config checkout, so there was nothing here to scan." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository above it, and $DIR/.. is not the payload of one"
  echo "passed: 0, failed: 0"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
says() { case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "did not say '$3': $2" ;; esac; }
silent_on() { case "$2" in *"$3"*) check "$1" "named '$3': $2" ;; *) check "$1" ok ;; esac; }

[ -f "$SCAN" ] || { echo "FAIL: no scan at $SCAN"; echo "passed: 0, failed: 1"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/headless-claude.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"' EXIT

RC=0; OUT=""
run() { OUT="$(python3 "$SCAN" "$FIX" 2>&1)"; RC=$?; }
fresh() { rm -rf "$FIX"/*; }

echo "headless claude config: what it must catch"

# The incident: the harvester's launch, as it stood, with nothing said about config.
fresh
cat > "$FIX/harvest.sh" <<'EOF'
out=$(printf '%s' "$PROMPT" \
  | CLAUDE_DETACHED_RUN=1 with_deadline 60 claude -p --model haiku)
EOF
run
check "an unmarked shell launch fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC")"
says "and names the file and line" "$OUT" "harvest.sh:2"

# The long option is the same launch.
fresh
printf 'claude --print --model haiku < prompt.txt\n' > "$FIX/long.sh"
run
check "a --print launch is a launch too" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC")"

# Python builds its argv as a list, where the words sit apart in quotes.
fresh
cat > "$FIX/review.py" <<'EOF'
import subprocess
cmd = ["env", "-u", "CLAUDECODE", "claude", "-p", prompt, "--model", model]
subprocess.run(cmd)
EOF
run
check "an unmarked python argv launch fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC")"
says "and names it" "$OUT" "review.py:2"

# A marker whose reason is only punctuation is not a reason (L675).
fresh
cat > "$FIX/empty-reason.sh" <<'EOF'
# claude-mds-ok: -
claude -p --model haiku < prompt.txt
EOF
run
check "a marker with no worded reason does not count" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC")"

# A marker above a DIFFERENT statement does not carry down past code to this one.
fresh
cat > "$FIX/far.sh" <<'EOF'
# claude-mds-ok: this one is measured
first=$(DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < a.txt)
second=$(DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < b.txt)
EOF
run
check "a marker covers only the statement directly beneath it" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC")"
says "and the uncovered one is named" "$OUT" "far.sh:3"
silent_on "and the covered one is not" "$OUT" "far.sh:2"

echo "headless claude config: what it must leave alone"

# Switched off on the launch itself.
fresh
cat > "$FIX/off.sh" <<'EOF'
out=$(printf '%s' "$PROMPT" \
  | CLAUDE_DETACHED_RUN=1 CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 with_deadline 60 claude -p --model haiku --tools "" --setting-sources user)
EOF
cat > "$FIX/off.py" <<'EOF'
cmd = ["env", "-u", "CLAUDECODE", "CLAUDE_CODE_PROMPT_CACHE_TTL=5m", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", ""]
EOF
run
check "a launch that switches the config off passes" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"

# Marked, with the marker above a statement that continues over several lines, and with another
# comment line between the marker and the code.
fresh
cat > "$FIX/marked.sh" <<'EOF'
if true; then
  # claude-mds-ok: --setting-sources "" keeps the config out, measured.
  # A second comment line explaining something else.
  # prompt-cache-ok: one request per run, and this caller measured the default as cheapest.
  envelope="$(printf '%s' "$x" | ( cd "$J" && \
    claude -p --model sonnet --output-format json \
      --tools "" --setting-sources "" ) )"
fi
EOF
run
check "a marked multi line launch passes" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"

# Talking ABOUT the command is not running it: shell comments, and prose in a python docstring.
fresh
cat > "$FIX/talk.sh" <<'EOF'
# Detached-run guard: a headless `claude -p` launched by an app has nobody to reflect TO.
echo done  # after which claude -p runs elsewhere
EOF
cat > "$FIX/talk.py" <<'EOF'
"""It runs EXACTLY `env -u CLAUDECODE claude -p <prompt> --model <model>` with the diff on stdin."""
EOF
# One real, switched off launch beside them, so a clean exit means they were not counted rather
# than that nothing was found at all.
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < p.txt\n' > "$FIX/real.sh"
run
check "a comment or docstring naming the command is not a launch" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and only the real launch was counted" "$OUT" "checked 1 headless"

# A test suite's stubs are not launches, and this suite's own fixtures above are exactly that.
fresh
printf 'claude -p --model haiku < prompt.txt\n' > "$FIX/test-something.sh"
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < p.txt\n' > "$FIX/real.sh"
run
check "a test suite is not scanned" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and its stub was not counted" "$OUT" "checked 1 headless"

# Finding NO launches at all is its own answer, never a pass: a scan that stopped matching would
# otherwise report the tree clean forever (L98).
fresh
printf 'echo hello\n' > "$FIX/nothing.sh"
run
check "a tree with no launches at all is refused, not passed" "$([ "$RC" -eq 3 ] && echo ok || echo "exit $RC")"
says "and says it found none" "$OUT" "no headless"

# A script that cannot be READ could hold a launch, so it is a refusal, never a silent skip (L11).
# Extensionless, because such a file is only recognised by opening it to read its first line.
fresh
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < p.txt\n' > "$FIX/real.sh"
printf '#!/usr/bin/env bash\nclaude -p < p.txt\n' > "$FIX/sealed"; chmod 000 "$FIX/sealed"
run
chmod 600 "$FIX/sealed"
check "an unreadable script is refused, not skipped" "$([ "$RC" -eq 2 ] && echo ok || echo "exit $RC: $OUT")"
says "and it is named" "$OUT" "sealed"

echo "headless claude prompt cache lifetime: what it must catch"

CONFIG_MSG="loads the whole global CLAUDE.md"
CACHE_MSG="default prompt cache lifetime"

# The config decided and the cache lifetime not: the shape every launch had before #1573.
fresh
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 claude -p --model haiku < p.txt\n' > "$FIX/cache-unset.sh"
run
check "a shell launch that never chooses its cache lifetime fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "and names the file and line" "$OUT" "cache-unset.sh:1"
says "and says it is the cache lifetime that is missing" "$OUT" "$CACHE_MSG"
silent_on "and does not blame the config it did decide (L11)" "$OUT" "$CONFIG_MSG"

fresh
cat > "$FIX/cache-unset.py" <<'EOF'
cmd = ["env", "-u", "CLAUDECODE", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p", prompt]
EOF
run
check "a python launch that never chooses its cache lifetime fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "and names it" "$OUT" "cache-unset.py:1"

# Each marker answers its own question only.
fresh
cat > "$FIX/crossed.sh" <<'EOF'
# claude-mds-ok: --setting-sources "" keeps the config out.
DISABLE_PROMPT_CACHING=1 claude -p --setting-sources "" --tools "" < a.txt
# prompt-cache-ok: one request per run, so the lifetime never matters.
CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 claude -p --setting-sources user --tools "" < b.txt
# prompt-cache-ok: one request per run, so the lifetime never matters.
claude -p --setting-sources user --tools "" < c.txt
EOF
run
check "a cache marker does not decide the config" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "and the launch deciding neither is named for the config" "$OUT" "crossed.sh:6: this headless claude launch loads"
silent_on "but not for the cache it did decide" "$OUT" "crossed.sh:6: this headless claude launch takes"
silent_on "and the two that decide both are not named" "$OUT" "crossed.sh:2"
silent_on "either of them" "$OUT" "crossed.sh:4"

# Values that look like a choice and are not one.
fresh
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=0 claude -p < p.txt\n' > "$FIX/zero.sh"
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_PROMPT_CACHE_TTL= claude -p < p.txt\n' > "$FIX/empty.sh"
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 XDISABLE_PROMPT_CACHING=1 claude -p < p.txt\n' > "$FIX/longer.sh"
cat > "$FIX/dash.sh" <<'EOF'
# prompt-cache-ok: -
CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 claude -p < p.txt
EOF
# An item AFTER "claude", "-p" is an argument to claude, not its environment.
cat > "$FIX/after.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p",
       "CLAUDE_CODE_PROMPT_CACHE_TTL=5m"]
EOF
# The same, on the launch line itself, in both languages.
cat > "$FIX/sameline.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p", "CLAUDE_CODE_PROMPT_CACHE_TTL=5m"]
EOF
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 claude -p DISABLE_PROMPT_CACHING=1 < p.txt\n' > "$FIX/sameline.sh"
run
check "a choice that chooses nothing fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "DISABLE_PROMPT_CACHING=0 leaves caching on" "$OUT" "zero.sh:1"
says "an empty lifetime names none" "$OUT" "empty.sh:1"
says "a longer variable name is a different variable" "$OUT" "longer.sh:1"
says "a marker with no worded reason does not count" "$OUT" "dash.sh:2"
says "a lifetime given as claude's argument is not its environment" "$OUT" "after.py:1"
says "nor when it sits on the launch line in python" "$OUT" "sameline.py:1"
says "nor in shell" "$OUT" "sameline.sh:1"

echo "headless claude prompt cache lifetime: what it must leave alone"

fresh
# Off, on the launch.
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < p.txt\n' > "$FIX/off.sh"
# A lifetime exported in the subshell on an earlier continued line of the same statement, the shape
# of the push judge (lib/push-changes.sh), and one given by a variable.
cat > "$FIX/subshell.sh" <<'EOF'
# claude-mds-ok: --setting-sources "" keeps the global config out.
envelope="$(printf '%s' "$4" | ( export CLAUDE_CODE_PROMPT_CACHE_TTL=5m; cd "$jtmp" && \
  claude -p --model "$1" --output-format json --tools "" \
    --strict-mcp-config --setting-sources "" ) 2>/dev/null )"
CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 CLAUDE_CODE_PROMPT_CACHE_TTL="$ttl" claude -p --setting-sources user --tools "" < p.txt
EOF
# A python argv whose lifetime sits on the line before the launch words, the shape of the PR
# lessons reviewer (lib/ai-review-run.py), inside a function, under a marker-free comment.
cat > "$FIX/multiline.py" <<'EOF'
def review(prompt):
    # Five minutes: reviews start close together.
    cmd = ["env", "-u", "CLAUDECODE", "CLAUDE_CODE_PROMPT_CACHE_TTL=5m",
           "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p", prompt,
           "--model", "sonnet", "--tools", "Read,Grep,Glob", "--setting-sources", "user"]
    return cmd
EOF
# The default kept on purpose, with its reason.
cat > "$FIX/kept.py" <<'EOF'
# prompt-cache-ok: runs back to back for over an hour, so the one hour lifetime is read back.
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", ""]
EOF
run
check "every way of choosing the lifetime passes" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and all five launches were counted" "$OUT" "checked 5 headless"

echo "headless claude prompt cache lifetime: planted in the real launches"

# The scan is proven on the real launch sites as they stand, then on the same files with their
# lifetime removed, so it is seen to fail on the shapes it will actually meet (L147, L48). A planting
# that changed nothing would prove nothing (L100), so each is compared with its original first.
plant() {
  local src="$1" name="$2" find="$3"
  cp "$src" "$FIX/$name"
  python3 - "$FIX/$name" "$find" <<'PY'
import sys
path, find = sys.argv[1], sys.argv[2]
text = open(path, encoding="utf-8").read()
open(path, "w", encoding="utf-8").write(text.replace(find, ""))
PY
}
for spec in \
  "payload/hooks/subagent-issue-harvest.sh|harvest.sh| DISABLE_PROMPT_CACHING=1" \
  "payload/hooks/lib/push-changes.sh|push-changes.sh|export CLAUDE_CODE_PROMPT_CACHE_TTL=5m; " \
  "payload/hooks/lib/ai-review-run.py|ai-review-run.py|\"CLAUDE_CODE_PROMPT_CACHE_TTL=5m\","; do
  IFS='|' read -r rel name find <<<"$spec"
  fresh
  cp "$REPO/$rel" "$FIX/$name"
  run
  check "the real $name passes as it stands" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
  fresh
  plant "$REPO/$rel" "$name" "$find"
  if cmp -s "$REPO/$rel" "$FIX/$name"; then
    check "the lifetime could be removed from the real $name" "'$find' was not in it, so nothing was planted"
    continue
  fi
  run
  check "the real $name with its lifetime removed fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
  says "and it is named" "$OUT" "$name:"
  says "for its cache lifetime" "$OUT" "$CACHE_MSG"
  silent_on "and not its config" "$OUT" "$CONFIG_MSG"
done

echo "headless claude launches found by what runs, not one spelling (claude-config#1681)"

# A launch through a variable program name, its -p in an argument array: claude-sync's /model check.
fresh
cat > "$FIX/model-check.sh" <<'EOF'
find_bin(){ command -v claude 2>/dev/null; }
report(){
  local bin args
  bin="$(find_bin)"
  args=(-p --bare --no-session-persistence)
  out="$(cd / && run_bounded 30 env -u ANTHROPIC_MODEL "$bin" "${args[@]}" 2>/dev/null)" || rc=$?
}
EOF
run
check "a launch through a variable program name with -p in an array fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "and names the line that runs it" "$OUT" "model-check.sh:6"
# The program found through a function whose name says what it finds, and -p written out.
fresh
cat > "$FIX/by-function.sh" <<'EOF'
bin="$(sync_claude_bin)"
"$bin" --model haiku -p < prompt.txt
EOF
run
check "a variable set by a function finding claude is a launch" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "and it is named" "$OUT" "by-function.sh:2"
# Options before -p, and claude by its path, are the same launch.
fresh
printf 'claude --model haiku -p < prompt.txt\n' > "$FIX/later-p.sh"
printf '"$HOME/.local/bin/claude" -p < prompt.txt\n' > "$FIX/by-path.sh"
cat > "$FIX/continued.sh" <<'EOF'
claude --model haiku \
  --print < prompt.txt
EOF
run
says "an option before -p does not hide the launch" "$OUT" "later-p.sh:1"
says "nor claude run by its path" "$OUT" "by-path.sh:1"
says "nor --print on a continued line" "$OUT" "continued.sh:1"
# The same launches deciding both pass, so the find is not a blanket failure.
fresh
cat > "$FIX/model-check.sh" <<'EOF'
report(){
  local bin args
  bin="$(command -v claude)"
  args=(-p --bare --tools "" --setting-sources user)
  # prompt-cache-ok: nothing is cached, since /model is answered locally and sends no request.
  out="$(env CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 "$bin" "${args[@]}")"
}
EOF
run
check "a variable launch that decides both passes" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and was counted" "$OUT" "checked 1 headless"
# A program variable never run with -p is not a launch, nor is -p given to another program.
fresh
cat > "$FIX/version.sh" <<'EOF'
bin="$(command -v claude)"
"$bin" --version
mkdir -p "$HOME/.claude/state"
cp -p "$bin" /tmp/x
EOF
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --setting-sources user --tools "" < p.txt\n' > "$FIX/real.sh"
run
check "claude asked its version, and -p to mkdir or cp, are no launch" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and only the real launch was counted" "$OUT" "checked 1 headless"

# Python: an argv is a list the parser builds, so a docstring quoting the two words side by side is
# prose, and a list holding claude then -p anywhere after it is a launch, whatever sits between.
fresh
cat > "$FIX/quoted.py" <<'EOF'
"""Runs ["claude", "-p", prompt] with the config off."""
def run(prompt):
    """The argv is "claude", "-p", then the prompt."""
    note = 'built as "claude", "-p"'
    return ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", ""]
EOF
run
check "python text quoting the two words is not a launch" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and only the real argv was counted" "$OUT" "checked 1 headless"
fresh
cat > "$FIX/spread.py" <<'EOF'
cmd = ["claude", "--model", model, "-p", prompt]
EOF
cat > "$FIX/variable.py" <<'EOF'
cmd = [claude_bin, "--print", prompt]
EOF
run
says "a python argv with options before -p is a launch" "$OUT" "spread.py:1"
says "and one whose program is a variable naming claude" "$OUT" "variable.py:1"

echo "headless claude tools: what it must catch (claude-config#4114)"

TOOLS_MSG="can run the scripts of whatever project it is started in"
MORE_MSG="names a tool beyond the three that only read"
UNREAD_MSG="in a value this scan cannot read"

# The incident: the lessons review's launch as it stood, its config and cache lifetime decided and
# no tools named, and a shell launch the same way.
fresh
cat > "$FIX/review.py" <<'EOF'
cmd = ["env", "-u", "CLAUDECODE", "CLAUDE_CODE_PROMPT_CACHE_TTL=5m", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1",
       "claude", "-p", prompt, "--model", model, "--disallowedTools", "ReportFindings"]
EOF
printf 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --model haiku < p.txt\n' > "$FIX/judge.sh"
run
check "a launch that names no tools fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "the python launch is named" "$OUT" "review.py:2"
says "and the shell one" "$OUT" "judge.sh:1"
says "for what it can run" "$OUT" "$TOOLS_MSG"
says "and both are counted" "$OUT" "2 that can use a tool beyond Read, Grep and Glob"
silent_on "and not for the config they decided (L11)" "$OUT" "$CONFIG_MSG"
silent_on "nor the cache lifetime" "$OUT" "$CACHE_MSG"

# Tools that run or write, named every way a launch can name them.
fresh
D='CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1'
printf '%s claude -p --setting-sources user --tools "Bash,Read" < p.txt\n' "$D" > "$FIX/shell.sh"
printf '%s claude -p --setting-sources user --tools default < p.txt\n' "$D" > "$FIX/default.sh"
printf '%s claude -p --setting-sources user --tools Read Write --model haiku < p.txt\n' "$D" > "$FIX/spaced.sh"
printf '%s claude -p --setting-sources user --tools=Edit < p.txt\n' "$D" > "$FIX/equals.sh"
printf '%s claude -p --setting-sources user --tools "" --model haiku --tools Bash < p.txt\n' "$D" > "$FIX/twice.sh"
cat > "$FIX/named.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", "Read,Monitor"]
EOF
cat > "$FIX/spaced.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", "Read", "Task", "--model", model]
EOF
cat > "$FIX/array.sh" <<'EOF'
bin="$(command -v claude)"
args=(-p --bare --tools "Bash")
# prompt-cache-ok: nothing is cached, since /model is answered locally and sends no request.
out="$(env CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 "$bin" "${args[@]}")"
EOF
run
check "a launch naming a tool that runs or writes fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a shell among the named tools" "$OUT" "shell.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "the default set by its name" "$OUT" "default.sh:1: this headless claude launch $MORE_MSG (default)"
says "a second word after --tools is a tool too" "$OUT" "spaced.sh:1: this headless claude launch $MORE_MSG (Write)"
says "a value joined with an equals sign" "$OUT" "equals.sh:1: this headless claude launch $MORE_MSG (Edit)"
says "a second --tools that names more" "$OUT" "twice.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "a python argv" "$OUT" "named.py:1: this headless claude launch $MORE_MSG (Monitor)"
says "a python argv with a second tool as its own item" "$OUT" "spaced.py:1: this headless claude launch $MORE_MSG (Task)"
says "and tools named in the array the launch expands" "$OUT" "array.sh:4: this headless claude launch $MORE_MSG (Bash)"
says "all eight are counted" "$OUT" "8 that can use a tool beyond Read, Grep and Glob"

# A decision the scan cannot read is not a decision, and neither is anything that is not --tools.
fresh
printf '%s claude -p --setting-sources user --tools "$TOOLS" < p.txt\n' "$D" > "$FIX/variable.sh"
printf '%s claude -p --setting-sources user --tools < p.txt\n' "$D" > "$FIX/valueless.sh"
printf '%s claude -p --allowedTools "Read" --disallowedTools Bash < p.txt\n' "$D" > "$FIX/allowed.sh"
printf 'printf "%%s" "--tools Read" | %s claude -p < p.txt\n' "$D" > "$FIX/before.sh"
cat > "$FIX/variable.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", tools]
EOF
cat > "$FIX/before.py" <<'EOF'
cmd = ["echo", "--tools", "", "env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", prompt]
EOF
run
check "a launch whose tools cannot be read fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a shell variable is not read" "$OUT" "variable.sh:1: this headless claude launch names its tools $UNREAD_MSG"
says "nor --tools with nothing after it" "$OUT" "valueless.sh:1: this headless claude launch names its tools $UNREAD_MSG"
says "nor a python name" "$OUT" "variable.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "allowing or denying one tool does not name the set" "$OUT" "allowed.sh:1"
says "nor does --tools given to an earlier command" "$OUT" "before.sh:1"
says "or sitting before claude in a python argv" "$OUT" "before.py:1"
says "all six are counted" "$OUT" "6 that can use a tool beyond Read, Grep and Glob"

# A Python file that will not parse is read a line at a time, and each fault keeps its own message.
fresh
PYD='"env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt'
printf 'def broken(:\ncmd = [%s, "--tools", "Bash,Read", "--model", model]\n' "$PYD" > "$FIX/broken-shell.py"
printf 'def broken(:\ncmd = [%s, "--tools", tools]\n' "$PYD" > "$FIX/broken-variable.py"
printf 'def broken(:\ncmd = [%s, "--model", model]\n' "$PYD" > "$FIX/broken-bare.py"
run
check "a launch in a python file that will not parse fails for its tools" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a shell among its named tools" "$OUT" "broken-shell.py:2: this headless claude launch $MORE_MSG (Bash)"
says "a name in place of the tools" "$OUT" "broken-variable.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "and no tools named" "$OUT" "broken-bare.py:2: this headless claude launch names no tools"

# --tools takes a list, so every item up to the next option is one of its tools. An item the scan
# cannot read can name the shell, wherever among them it sits: after a tool it could read as much as
# in place of one.
fresh
printf 'cmd = [%s, "--tools", "Read", tools]\n' "$PYD" > "$FIX/after-name.py"
printf 'cmd = [%s, "--tools", "Read", more_tools()]\n' "$PYD" > "$FIX/after-call.py"
printf 'cmd = [%s, "--tools", "Read", *extra]\n' "$PYD" > "$FIX/after-star.py"
printf 'cmd = [%s, "--tools", "Read", f"{extra}"]\n' "$PYD" > "$FIX/after-fstring.py"
printf 'cmd = [%s, "--tools", "Read", tools, "--model", model]\n' "$PYD" > "$FIX/after-then-option.py"
printf 'cmd = [%s, "--tools", "", extra]\n' "$PYD" > "$FIX/after-none.py"
printf 'cmd = [%s, "--tools=Read", tools]\n' "$PYD" > "$FIX/after-equals.py"
printf 'cmd = [%s, "--tools=Read", "Bash"]\n' "$PYD" > "$FIX/equals-more.py"
printf 'cmd = [%s, "--tools", "Read", "--model", model, f"--tools={extra}"]\n' "$PYD" > "$FIX/built-option.py"
printf 'cmd = [%s, "--tools", "Read", "--model", model, "--tools=" + extra]\n' "$PYD" > "$FIX/joined-option.py"
run
check "a python launch with an item the scan cannot read after a tool it can fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a name after a readable tool" "$OUT" "after-name.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "a call after one" "$OUT" "after-call.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "a starred item after one" "$OUT" "after-star.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "an f-string after one" "$OUT" "after-fstring.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "a name after one, with an option after the name" "$OUT" "after-then-option.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "a name after no tool at all" "$OUT" "after-none.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "a name after --tools=" "$OUT" "after-equals.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "a tool named after --tools= is a tool too" "$OUT" "equals-more.py:1: this headless claude launch $MORE_MSG (Bash)"
says "a second --tools built into an f-string" "$OUT" "built-option.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "and one joined to a name" "$OUT" "joined-option.py:1: this headless claude launch names its tools $UNREAD_MSG"
says "all ten are counted" "$OUT" "10 that can use a tool beyond Read, Grep and Glob"

# The same through a file that will not parse, which is read a line at a time: there the scan also
# cannot read past the end of the line, so a list still open at it is one it cannot read.
fresh
printf 'def broken(:\ncmd = [%s, "--tools", "Read", tools]\n' "$PYD" > "$FIX/broken-after-name.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read", more_tools()]\n' "$PYD" > "$FIX/broken-after-call.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read", *extra]\n' "$PYD" > "$FIX/broken-after-star.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read", f"{extra}"]\n' "$PYD" > "$FIX/broken-after-fstring.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read" + extra]\n' "$PYD" > "$FIX/broken-after-plus.py"
printf 'def broken(:\ncmd = [%s, "--tools", "", extra]\n' "$PYD" > "$FIX/broken-after-none.py"
printf 'def broken(:\ncmd = [%s, "--tools=Read", tools]\n' "$PYD" > "$FIX/broken-after-equals.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read", "--model", model, f"--tools={extra}"]\n' "$PYD" > "$FIX/broken-built-option.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read",\n       tools]\n' "$PYD" > "$FIX/broken-runs-on.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read", "--model", model,\n       "--tools", "Bash"]\n' "$PYD" > "$FIX/broken-second-line.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read",  # the rest (below)\n       tools]\n' "$PYD" > "$FIX/broken-comment.py"
cat > "$FIX/broken-escape.py" <<'EOF'
def broken(:
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", "Read", "--model", "a\"]",
       "--tools", "Bash"]
EOF
run
check "the same launches in a python file that will not parse fail the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a name after a readable tool, unparsed" "$OUT" "broken-after-name.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a call after one, unparsed" "$OUT" "broken-after-call.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a starred item after one, unparsed" "$OUT" "broken-after-star.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "an f-string after one, unparsed" "$OUT" "broken-after-fstring.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a tool joined to a name, unparsed" "$OUT" "broken-after-plus.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a name after no tool at all, unparsed" "$OUT" "broken-after-none.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a name after --tools=, unparsed" "$OUT" "broken-after-equals.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a second --tools built into an f-string, unparsed" "$OUT" "broken-built-option.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a list whose tools run on to the next line" "$OUT" "broken-runs-on.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "a list still open at the end of the line, which a later line can add --tools to" "$OUT" "broken-second-line.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "and one a comment's bracket only seems to close" "$OUT" "broken-comment.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "or a bracket inside a string with an escaped quote in it" "$OUT" "broken-escape.py:2: this headless claude launch names its tools $UNREAD_MSG"
says "all twelve are counted" "$OUT" "12 that can use a tool beyond Read, Grep and Glob"

# And in shell, where a word after a readable one is lost three ways: a command substitution in
# backquotes, which ends the command for the scan; a word after a redirection, which is still an
# argument; and a word after an array the command expands, which follows the array's last one.
fresh
printf '%s claude -p --setting-sources user --tools Read `cat tools` < p.txt\n' "$D" > "$FIX/backquote.sh"
printf '%s claude -p --setting-sources user --tools Read 2>/dev/null Bash\n' "$D" > "$FIX/redirected.sh"
printf '%s claude -p --setting-sources user --tools Read < p.txt Bash\n' "$D" > "$FIX/redirected-apart.sh"
printf '%s claude -p --setting-sources user --tools Read 2>&1 Bash\n' "$D" > "$FIX/redirected-both.sh"
printf '%s claude -p --setting-sources user --tools Read &>/dev/null Bash\n' "$D" > "$FIX/redirected-all.sh"
printf '%s claude -p --setting-sources user --tools Read <<<"$in" Bash\n' "$D" > "$FIX/here-string.sh"
printf '%s claude -p --setting-sources user --tools Read 2>/dev/null $extra\n' "$D" > "$FIX/redirected-variable.sh"
printf '%s claude -p --setting-sources user --tools Read <(echo Bash)\n' "$D" > "$FIX/process.sh"
printf 'args=(-p --tools Read)\n%s claude "${args[@]}" Bash\n' "$D" > "$FIX/array-word.sh"
printf 'args=(-p --tools Read)\n%s claude "${args[@]}" "$prompt"\n' "$D" > "$FIX/array-variable.sh"
printf 'args=(-p --tools Read)\n[ -n "$m" ] && args+=(--model "$m")\nargs+=(Bash)\n%s claude "${args[@]}"\n' "$D" > "$FIX/array-parts.sh"
printf 'more=()\n[ -n "$m" ] && more+=(--model "$m")\nmore+=(Bash)\n%s claude -p --setting-sources user --tools Read "${more[@]}"\n' "$D" > "$FIX/array-after.sh"
run
check "a shell launch with a word the scan cannot read after a tool it can fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a command substitution in backquotes after a tool" "$OUT" "backquote.sh:1: this headless claude launch names its tools $UNREAD_MSG"
says "a tool named after a redirection" "$OUT" "redirected.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "after one written apart from its file" "$OUT" "redirected-apart.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "after one that joins two streams" "$OUT" "redirected-both.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "after one that sends both streams" "$OUT" "redirected-all.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "after a here string" "$OUT" "here-string.sh:1: this headless claude launch $MORE_MSG (Bash)"
says "a variable after a redirection" "$OUT" "redirected-variable.sh:1: this headless claude launch names its tools $UNREAD_MSG"
says "a process substitution after a tool" "$OUT" "process.sh:1: this headless claude launch names its tools $UNREAD_MSG"
says "a tool named after the array that ends in --tools" "$OUT" "array-word.sh:2: this headless claude launch $MORE_MSG (Bash)"
says "a variable after that array" "$OUT" "array-variable.sh:2: this headless claude launch names its tools $UNREAD_MSG"
says "an array filled in parts, whose --tools a later part can add to" "$OUT" "array-parts.sh:4: this headless claude launch names its tools $UNREAD_MSG"
says "and one filled in parts that follows a tool" "$OUT" "array-after.sh:4: this headless claude launch names its tools $UNREAD_MSG"
says "all twelve are counted" "$OUT" "12 that can use a tool beyond Read, Grep and Glob"

echo "headless claude tools: what it must leave alone"

# No tool at all, or only the three that read, named every way.
fresh
printf '%s claude -p --setting-sources user --tools "" < p.txt\n' "$D" > "$FIX/none.sh"
printf "%s claude -p --setting-sources user --tools '' --model haiku < p.txt\n" "$D" > "$FIX/single.sh"
printf '%s claude -p --setting-sources user --tools "Read,Grep,Glob" --disallowedTools ReportFindings < p.txt\n' "$D" > "$FIX/read.sh"
printf '%s claude -p --setting-sources user --tools Read Grep --model haiku < p.txt\n' "$D" > "$FIX/spaced.sh"
printf '%s claude -p --setting-sources user --tools=Glob < p.txt\n' "$D" > "$FIX/equals.sh"
cat > "$FIX/continued.sh" <<'EOF'
out=$(CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 DISABLE_PROMPT_CACHING=1 claude -p --model haiku \
        --tools "" --setting-sources user --disable-slash-commands --strict-mcp-config --settings '{"disableAllHooks":true}')
EOF
cat > "$FIX/none.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", "--setting-sources", "user", prompt, "--tools", ""]
EOF
cat > "$FIX/read.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", prompt,
       *(["--model", model] if model else []),
       "--tools", "Read,Grep,Glob",
       "--setting-sources", "user",
       "--disallowedTools", "ReportFindings"]
EOF
cat > "$FIX/array.sh" <<'EOF'
bin="$(command -v claude)"
args=(-p --bare --tools "" --setting-sources user --no-session-persistence)
args+=(--output-format stream-json --verbose /model)
# prompt-cache-ok: nothing is cached, since /model is answered locally and sends no request.
out="$(env CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 "$bin" "${args[@]}")"
EOF
run
check "a launch with no tools, or only the three that read, passes" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and all nine launches were counted" "$OUT" "checked 9 headless"
says "none of them for its tools" "$OUT" "0 that can use a tool beyond Read, Grep and Glob"

fresh
printf 'def broken(:\ncmd = [%s, "--tools", ""]\n' "$PYD" > "$FIX/broken-none.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read,Grep,Glob", "--disallowedTools", "ReportFindings"]\n' "$PYD" > "$FIX/broken-read.py"
printf "def broken(:\ncmd = ['env', 'CLAUDE_CODE_DISABLE_CLAUDE_MDS=1', 'DISABLE_PROMPT_CACHING=1', 'claude', '-p', prompt, '--tools=Glob', '--setting-sources=user']\n" > "$FIX/broken-equals.py"
run
check "a launch in a python file that will not parse passes with no tools, or only the three that read" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and all three launches were counted" "$OUT" "checked 3 headless"

# What the scan cannot read counts against a launch only among its tools: past the next option it
# is some other option's value, and a redirection or an array written out in one place hides nothing.
fresh
printf 'cmd = [%s, "--tools", "Read", "--model", model]\n' "$PYD" > "$FIX/then-option.py"
printf 'cmd = [%s, "--tools", "", "--model", model, extra]\n' "$PYD" > "$FIX/none-then-option.py"
printf 'cmd = [%s, "--tools=Read", "--model", model]\n' "$PYD" > "$FIX/equals-then-option.py"
printf 'cmd = [%s, *more, "--tools", "Read,Grep"]\n' "$PYD" > "$FIX/star-before.py"
printf 'def broken(:\ncmd = [%s, "--tools", "Read", "--model", model]\n' "$PYD" > "$FIX/broken-then-option.py"
printf 'def broken(:\ncmd = (%s, "--tools", "Read")\n' "$PYD" > "$FIX/broken-tuple.py"
printf 'def broken(:\nrun([%s, "--tools", "Read", "--model", pick(model)], check=True)  # one line (as it must be)\n' "$PYD" > "$FIX/broken-call.py"
printf '%s claude -p --setting-sources user --tools Read 2>/dev/null\n' "$D" > "$FIX/redirected.sh"
printf '%s claude -p --setting-sources user --tools Read,Grep 2>&1 | tee log\n' "$D" > "$FIX/redirected-both.sh"
printf '%s claude -p --setting-sources user --tools Read < p.txt > out.txt 2>> "$log"\n' "$D" > "$FIX/redirected-thrice.sh"
printf '%s claude -p --setting-sources user --tools Read <<<"$in" --model "$m"\n' "$D" > "$FIX/here-string.sh"
printf 'out=`%s claude -p --setting-sources user --tools ""`\n' "$D" > "$FIX/in-backquotes.sh"
printf 'out="$(%s claude -p --setting-sources user --tools Read 2>/dev/null)"\n' "$D" > "$FIX/in-substitution.sh"
printf '%s claude -p --setting-sources user --tools Read --model `cat model` < p.txt\n' "$D" > "$FIX/backquote-later.sh"
printf 'args=(-p --setting-sources user --tools "")\n%s claude "${args[@]}" < p.txt 2>&1\n' "$D" > "$FIX/array-last.sh"
printf 'more=(--model "$m")\n%s claude -p --setting-sources user --tools Read "${more[@]}" < p.txt\n' "$D" > "$FIX/array-after.sh"
printf 'args=(-p --tools Read --setting-sources user --verbose)\n[ -n "$m" ] && args+=(--model "$m")\nargs+=("$prompt")\n%s claude "${args[@]}"\n' "$D" > "$FIX/array-parts.sh"
run
check "a launch whose tools are all read passes, whatever follows the next option or a redirection" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and all seventeen launches were counted" "$OUT" "checked 17 headless"
says "none of them for its tools" "$OUT" "0 that can use a tool beyond Read, Grep and Glob"

echo "headless claude settings: what it must catch (claude-config#4114)"

SOURCES_MSG="loads the settings of whatever project it is started in"
SOURCES_UNREAD_MSG="names its setting sources in a value this scan cannot read"
SOURCES_PROJECT_MSG="loads project or local settings"
T='--tools ""'

# A launch that says nothing about its setting sources loads the project's own .claude/settings.json
# and settings.local.json, which can name a program Claude Code runs itself (an apiKeyHelper ran
# from a project's settings in a headless launch, measured on 2.1.336, 2026-12-04).
fresh
printf '%s claude -p %s < p.txt\n' "$D" "$T" > "$FIX/none.sh"
cat > "$FIX/none.py" <<'EOF'
cmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", prompt, "--model", model, "--tools", ""]
EOF
printf 'def broken(:\ncmd = ["env", "CLAUDE_CODE_DISABLE_CLAUDE_MDS=1", "DISABLE_PROMPT_CACHING=1", "claude", "-p", prompt, "--model", model, "--tools", ""]\n' > "$FIX/broken-none.py"
run
check "a launch that does not say which settings it loads fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a shell launch" "$OUT" "none.sh:1: this headless claude launch $SOURCES_MSG"
says "a python argv" "$OUT" "none.py:1: this headless claude launch $SOURCES_MSG"
says "a launch in a python file that will not parse" "$OUT" "broken-none.py:2: this headless claude launch $SOURCES_MSG"
says "all three are counted" "$OUT" "3 that load a project's settings"
silent_on "and none for its tools" "$OUT" "$TOOLS_MSG"

# Naming the project or local source, every way the option can be written.
fresh
printf '%s claude -p %s --setting-sources project < p.txt\n' "$D" "$T" > "$FIX/project.sh"
printf '%s claude -p %s --setting-sources local < p.txt\n' "$D" "$T" > "$FIX/local.sh"
printf '%s claude -p %s --setting-sources user,project < p.txt\n' "$D" "$T" > "$FIX/user-project.sh"
printf '%s claude -p %s --setting-sources=local < p.txt\n' "$D" "$T" > "$FIX/equals.sh"
printf "%s claude -p %s --setting-sources 'user,local' < p.txt\n" "$D" "$T" > "$FIX/quoted.sh"
printf '%s claude -p %s --setting-sources user --model haiku --setting-sources project < p.txt\n' "$D" "$T" > "$FIX/twice.sh"
printf 'args=(-p --tools "" --setting-sources local)\n%s claude "${args[@]}"\n' "$D" > "$FIX/array.sh"
printf 'cmd = [%s, "--tools", "", "--setting-sources", "user,local"]\n' "$PYD" > "$FIX/list.py"
printf 'cmd = [%s, "--tools", "", "--setting-sources=project"]\n' "$PYD" > "$FIX/equals.py"
printf 'def broken(:\ncmd = [%s, "--tools", "", "--setting-sources", "local"]\n' "$PYD" > "$FIX/broken-local.py"
run
check "a launch that loads project or local settings fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "the project source" "$OUT" "project.sh:1: this headless claude launch $SOURCES_PROJECT_MSG (project)"
says "the local source" "$OUT" "local.sh:1: this headless claude launch $SOURCES_PROJECT_MSG (local)"
says "a project source beside the user one" "$OUT" "user-project.sh:1: this headless claude launch $SOURCES_PROJECT_MSG (project)"
says "a value joined with an equals sign" "$OUT" "equals.sh:1: this headless claude launch $SOURCES_PROJECT_MSG (local)"
says "a quoted value" "$OUT" "quoted.sh:1: this headless claude launch $SOURCES_PROJECT_MSG (local)"
says "a second --setting-sources that names more" "$OUT" "twice.sh:1: this headless claude launch $SOURCES_PROJECT_MSG (project)"
says "a source in the array the launch expands" "$OUT" "array.sh:2: this headless claude launch $SOURCES_PROJECT_MSG (local)"
says "a python argv" "$OUT" "list.py:1: this headless claude launch $SOURCES_PROJECT_MSG (local)"
says "a python argv joined with an equals sign" "$OUT" "equals.py:1: this headless claude launch $SOURCES_PROJECT_MSG (project)"
says "a python file that will not parse" "$OUT" "broken-local.py:2: this headless claude launch $SOURCES_PROJECT_MSG (local)"
says "all ten are counted" "$OUT" "10 that load a project's settings"
silent_on "and none for its tools" "$OUT" "$TOOLS_MSG"

# A value the scan cannot read is not a decision.
fresh
printf '%s claude -p %s --setting-sources "$S" < p.txt\n' "$D" "$T" > "$FIX/variable.sh"
printf '%s claude -p %s --setting-sources=$S < p.txt\n' "$D" "$T" > "$FIX/equals-variable.sh"
printf '%s claude -p %s --setting-sources < p.txt\n' "$D" "$T" > "$FIX/valueless.sh"
printf '%s claude -p %s --setting-sources --model haiku < p.txt\n' "$D" "$T" > "$FIX/option-next.sh"
printf 'cmd = [%s, "--tools", "", "--setting-sources", sources]\n' "$PYD" > "$FIX/variable.py"
printf 'cmd = [%s, "--tools", "", f"--setting-sources={sources}"]\n' "$PYD" > "$FIX/fstring.py"
printf 'cmd = [%s, "--tools", "", "--setting-sources"]\n' "$PYD" > "$FIX/last.py"
printf 'def broken(:\ncmd = [%s, "--tools", "", "--setting-sources",\n       "user"]\n' "$PYD" > "$FIX/broken-runs-on.py"
printf 'def broken(:\ncmd = [%s, "--tools", "", "--setting-sources", "user",\n       "--setting-sources", "project"]\n' "$PYD" > "$FIX/broken-second-line.py"
run
check "a launch whose setting sources cannot be read fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
says "a shell variable" "$OUT" "variable.sh:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "a shell variable after an equals sign" "$OUT" "equals-variable.sh:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "nothing after the option" "$OUT" "valueless.sh:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "another option after it" "$OUT" "option-next.sh:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "a python name" "$OUT" "variable.py:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "a python f-string" "$OUT" "fstring.py:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "the last item of a python argv" "$OUT" "last.py:1: this headless claude launch $SOURCES_UNREAD_MSG"
says "a value on the next line of a python file that will not parse" "$OUT" "broken-runs-on.py:2: this headless claude launch $SOURCES_UNREAD_MSG"
says "a list still open there, which a later line can add a source to" "$OUT" "broken-second-line.py:2: this headless claude launch $SOURCES_UNREAD_MSG"
says "all nine are counted" "$OUT" "9 that load a project's settings"

echo "headless claude settings: what it must leave alone"

# The user's own settings or none, in every form Claude Code 2.1.336 accepts (measured 2026-12-04:
# `user` and `=user` load the user settings and no project's; "" and `=` load none).
fresh
printf '%s claude -p %s --setting-sources user < p.txt\n' "$D" "$T" > "$FIX/user.sh"
printf '%s claude -p %s --setting-sources=user < p.txt\n' "$D" "$T" > "$FIX/equals.sh"
printf '%s claude -p %s --setting-sources "" < p.txt\n' "$D" "$T" > "$FIX/empty.sh"
printf "%s claude -p %s --setting-sources '' < p.txt\n" "$D" "$T" > "$FIX/single.sh"
printf '%s claude -p %s --setting-sources= < p.txt\n' "$D" "$T" > "$FIX/equals-empty.sh"
printf '%s claude -p %s --setting-sources "user" "$prompt"\n' "$D" "$T" > "$FIX/then-prompt.sh"
printf '%s claude -p %s --setting-sources 2>/dev/null user\n' "$D" "$T" > "$FIX/redirected.sh"
printf 'args=(-p --tools "" --setting-sources user)\n%s claude "${args[@]}" "$prompt"\n' "$D" > "$FIX/array.sh"
printf 'cmd = [%s, "--tools", "", "--setting-sources", "user"]\n' "$PYD" > "$FIX/user.py"
printf 'cmd = [%s, "--tools", "", "--setting-sources", ""]\n' "$PYD" > "$FIX/empty.py"
printf 'cmd = [%s, "--setting-sources=user", "--tools", ""]\n' "$PYD" > "$FIX/equals.py"
printf 'def broken(:\ncmd = [%s, "--tools", "", "--setting-sources", "user"]\n' "$PYD" > "$FIX/broken-user.py"
run
check "a launch that loads only the user's settings, or none, passes" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and all twelve launches were counted" "$OUT" "checked 12 headless"
says "none of them for its settings" "$OUT" "0 that load a project's settings"

echo "headless claude settings: planted in the real launches"

# Each real launch, as it stands and then with its --setting-sources taken out, so the scan is seen
# to fail on the shapes it will actually meet (L147, L48), each compared with its original first.
for spec in \
  "payload/hooks/subagent-issue-harvest.sh|harvest.sh| --setting-sources user|1" \
  "payload/hooks/lib/push-changes.sh|push-changes.sh| --setting-sources \"\"|2" \
  "payload/hooks/lib/ai-review-run.py|ai-review-run.py| \"--setting-sources\", \"user\",|2" \
  "tools/tag-lessons.py|tag-lessons.py| \"--setting-sources\", \"user\",|1" \
  "claude-sync|claude-sync| --setting-sources user|2"; do
  IFS='|' read -r rel name find n <<<"$spec"
  fresh
  cp "$REPO/$rel" "$FIX/$name"
  run
  check "the real $name passes as it stands" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
  fresh
  plant "$REPO/$rel" "$name" "$find"
  if cmp -s "$REPO/$rel" "$FIX/$name"; then
    check "the setting sources could be removed from the real $name" "'$find' was not in it, so nothing was planted"
    continue
  fi
  run
  check "the real $name with its setting sources removed fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
  says "and it is named" "$OUT" "$name:"
  says "for the settings it loads" "$OUT" "$SOURCES_MSG"
  says "at every launch that lost them" "$OUT" "$n that load a project's settings"
  silent_on "and not for its tools" "$OUT" "$TOOLS_MSG"
done

echo "headless claude tools: planted in the real launches"

# Each real launch that calls a model, as it stands and then with its --tools taken out, so the scan
# is seen to fail on the shapes it will actually meet (L147, L48), each compared with its original
# first so a planting that changed nothing is not read as a proof (L100).
for spec in \
  "payload/hooks/subagent-issue-harvest.sh|harvest.sh|--tools \"\" |1" \
  "payload/hooks/lib/push-changes.sh|push-changes.sh| --tools \"\"|2" \
  "payload/hooks/lib/ai-review-run.py|ai-review-run.py|\"--tools\", \"Read,Grep,Glob\",|1"; do
  IFS='|' read -r rel name find n <<<"$spec"
  fresh
  cp "$REPO/$rel" "$FIX/$name"
  run
  check "the real $name passes as it stands" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
  fresh
  plant "$REPO/$rel" "$name" "$find"
  if cmp -s "$REPO/$rel" "$FIX/$name"; then
    check "the tools could be removed from the real $name" "'$find' was not in it, so nothing was planted"
    continue
  fi
  run
  check "the real $name with its tools removed fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
  says "and it is named" "$OUT" "$name:"
  says "for what it can run" "$OUT" "$TOOLS_MSG"
  says "at every launch that lost them" "$OUT" "$n that can use a tool beyond Read, Grep and Glob"
  silent_on "and not for its config" "$OUT" "$CONFIG_MSG"
done

echo "headless claude config: the real tree"

OUT="$(python3 "$SCAN" "$REPO/payload" "$REPO/tools" "$REPO/claude-sync" 2>&1)"; RC=$?
check "every headless launch in this repository decides its config and its cache lifetime, names no tool that runs or writes, and loads no project's settings" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
# The seven known launches (the harvester, the judge twice, the PR review, the lesson tagger, and
# claude-sync's /model check twice, found since #1681) must be among what was checked, so a scan that
# silently stopped seeing one of them fails here rather than passing on the others (L63).
count="$(printf '%s' "$OUT" | sed -n 's/.*checked \([0-9][0-9]*\) headless.*/\1/p')"
check "and it saw at least the seven known launches" "$([ "${count:-0}" -ge 7 ] && echo ok || echo "saw ${count:-none}: $OUT")"

# claude-sync's /model check is found as it stands, through "$bin" and its args array, and with its
# cache markers taken out the scan names it (claude-config#1681), so the find is proven on the real
# shape and not only on a fixture written to match it (L48).
fresh
grep -v "# prompt-cache-ok: nothing is cached at any lifetime" "$REPO/claude-sync" > "$FIX/claude-sync"
if cmp -s "$REPO/claude-sync" "$FIX/claude-sync"; then
  check "claude-sync's /model check carries cache markers to remove" "none was removed, so nothing was planted"
else
  OUT="$(python3 "$SCAN" "$FIX/claude-sync" 2>&1)"; RC=$?
  check "claude-sync's /model check without its cache markers fails the scan" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
  says "and both of its launches are named for the cache" "$OUT" "2 without a decision about the prompt cache lifetime"
  silent_on "and neither for its config, which is switched off on the launch" "$OUT" "$CONFIG_MSG"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
