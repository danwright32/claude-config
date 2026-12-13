#!/usr/bin/env bash
# Tests for rtk-rewrite.sh, which rewrites a command before Claude Code runs it
# (claude-config#124).
#
# This is the hook with the least room for error in the whole set: whatever it emits is what
# actually EXECUTES. It had no test. The rewrite logic itself lives in the rtk binary and is not
# this repo's to check; what IS this repo's is the refusal, the pass through, and the JSON, and
# every one of those is checked here against a stubbed rtk so nothing depends on which version
# happens to be installed (L52 is the risk being accepted here, and it is accepted knowingly: the
# stub encodes the CONTRACT this hook relies on, and the contract is one line, "print the rewrite
# or exit 1").
#
# The refusal matters most. `rtk read` strips comment lines and renumbers what remains, so every
# line number taken from it is wrong AND plausible, which is worse than mangled output. Three
# planning passes cited wrong file:line pairs before anyone suspected the instrument
# (downbeat#254). The hook refuses by DESTINATION rather than by source command, and that
# distinction is what the checks below pin.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
H="$DIR/rtk-rewrite.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

command -v jq >/dev/null 2>&1 || { echo "test-rtk-rewrite: jq is not on PATH, so nothing was verified." >&2; exit 2; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.rtk.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-rtk-rewrite: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

BIN="$TMPROOT/bin"; mkdir -p "$BIN"
# A stub rtk whose whole behaviour is read from a file, so each scenario sets what the real binary
# would have said and nothing here depends on the version installed on this Mac.
cat > "$BIN/rtk" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version) cat "$RTK_STUB_DIR/version" 2>/dev/null || echo "rtk 0.31.0" ;;
  --help|help) cat "$RTK_STUB_DIR/help" 2>/dev/null || true ;;
  # rtk's effective config, as `rtk config` prints it. With no fixture it answers as an rtk with no
  # config file does: an empty excluded list (claude-config#3639).
  config)
    if [ -f "$RTK_STUB_DIR/config" ]; then cat "$RTK_STUB_DIR/config"
    else printf 'Config: /stub/config.toml\n\n(default config, file not created)\n\n[hooks]\nexclude_commands = []\n'; fi ;;
  rewrite)
    if [ -s "$RTK_STUB_DIR/rewrite" ]; then cat "$RTK_STUB_DIR/rewrite"; exit 0; fi
    exit 1 ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$BIN/rtk"
export RTK_STUB_DIR="$TMPROOT"
: > "$TMPROOT/rewrite"
# rtk's own subcommand list, which is where the set of test summarisers is derived from.
rtk_help_fixture() {
  cat > "$TMPROOT/help" <<'HELP'
Commands:
  git            Git commands with compact output
  test           Run tests and show only failures
  playwright     Playwright E2E tests with compact output
  pytest         Pytest test runner with compact output
  vitest         Vitest commands with compact output
  cargo          Cargo commands with compact output
  newrunner      Brand new test harness with compact output
  read           Read file with intelligent filtering
HELP
}
rtk_help_fixture

# The payload is written to a FILE and fed in with a redirect, never through a pipe. The hook
# exits before reading stdin in several of the cases below (no jq, no rtk, too old), and a python
# producer whose stdout closes underneath it fails to flush at exit and returns 120, which under
# `pipefail` becomes the exit code the check reads. The hook's own exit is what these are about.
payload() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1],"description":"d"}}))' "$1" > "$TMPROOT/payload.json"; }
hook() { # hook <command>  -> the hook's stdout, with the stub ahead of anything real on PATH
  payload "$1"
  PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null
}
rewritten_to() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(((d.get("hookSpecificOutput") or {}).get("updatedInput") or {}).get("command",""))' 2>/dev/null; }

# ---------------------------------------------------------------------------
# The ordinary rewrite, which is the thing the hook is for.
# ---------------------------------------------------------------------------
printf 'rtk git status\n' > "$TMPROOT/rewrite"
out="$(hook 'git status')"
printf '%s' "$out" | python3 -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null \
  && check "a rewrite comes back as valid JSON" ok \
  || check "a rewrite comes back as valid JSON" "out=$out"
[ "$(printf '%s' "$out" | rewritten_to)" = "rtk git status" ] \
  && check "and carries the rewritten command" ok \
  || check "and carries the rewritten command" "out=$out"
# It decides NOTHING about permission (claude-config#1455). It used to answer every rewrite with
# "allow", which approved the command itself, skipping the prompt or the auto mode classifier for
# anything rtk filters, `git push` included. Measured 2026-10-21 on Claude Code 2.1.304: with no
# decision the rewrite still applies, and the permission rules judge the REWRITTEN command.
hook_decision() { printf '%s' "$1" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("hookSpecificOutput" in d and "permissionDecision" in d["hookSpecificOutput"])' 2>/dev/null; }
[ "$(hook_decision "$out")" = False ] \
  && check "and decides nothing about permission, leaving it to Claude Code's rules" ok \
  || check "and decides nothing about permission, leaving it to Claude Code's rules" "out=$out"
grep -q '"hookEventName": *"PreToolUse"' <<< "$out" \
  && check "and still names its event, so the rewrite is read as a PreToolUse answer" ok \
  || check "and still names its event, so the rewrite is read as a PreToolUse answer" "out=$out"
printf 'rtk git push origin main\n' > "$TMPROOT/rewrite"
out1455="$(hook 'git push origin main')"
[ "$(printf '%s' "$out1455" | rewritten_to)" = "rtk git push origin main" ] && [ "$(hook_decision "$out1455")" = False ] \
  && check "#1455 a rewritten git push comes back rewritten and NOT approved" ok \
  || check "#1455 a rewritten git push comes back rewritten and NOT approved" "out=$out1455"
printf 'rtk git status\n' > "$TMPROOT/rewrite"
# The rest of the tool input has to survive: the hook replaces ONE field of it, and a rewrite that
# dropped the others would silently discard whatever else the caller set.
grep -q '"description"' <<< "$out" \
  && check "and keeps the rest of the tool input rather than replacing it" ok \
  || check "and keeps the rest of the tool input rather than replacing it" "out=$out"

# ---------------------------------------------------------------------------
# The refusal. Judged by DESTINATION, so it must hold whatever command produced it.
# ---------------------------------------------------------------------------
printf 'rtk read /repo/Thing.swift\n' > "$TMPROOT/rewrite"
for src in "cat /repo/Thing.swift" "head -50 /repo/Thing.swift" "tail -20 /repo/Thing.swift" "sed -n 1,5p /repo/Thing.swift"; do
  [ -z "$(hook "$src")" ] \
    && check "a rewrite into 'rtk read' is refused, whatever produced it: $src" ok \
    || check "a rewrite into 'rtk read' is refused, whatever produced it: $src" "it rewrote anyway"
done
# The control: with the destination changed and NOTHING else changed, the same source commands are
# rewritten. Without this, every refusal above is satisfied by a hook that rewrites nothing (L159).
printf 'rtk cat /repo/Thing.swift\n' > "$TMPROOT/rewrite"
[ -n "$(hook 'cat /repo/Thing.swift')" ] \
  && check "the control: the same command IS rewritten when the destination is not rtk read" ok \
  || check "the control: the same command IS rewritten when the destination is not rtk read" "it refused that too"

# ---------------------------------------------------------------------------
# Everything that must pass through untouched, saying nothing.
# ---------------------------------------------------------------------------
: > "$TMPROOT/rewrite"       # the stub now exits 1, which is rtk saying "no rewrite"
[ -z "$(hook 'git status')" ] \
  && check "no rewrite available means the command passes through silently" ok \
  || check "no rewrite available means the command passes through silently" "it said something"
printf 'git status\n' > "$TMPROOT/rewrite"
[ -z "$(hook 'git status')" ] \
  && check "a rewrite identical to the command passes through silently" ok \
  || check "a rewrite identical to the command passes through silently" "it emitted a no-op rewrite"
printf 'rtk git status\n' > "$TMPROOT/rewrite"
payload ''
[ -z "$(PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null)" ] \
  && check "a payload with an empty command passes through silently" ok \
  || check "a payload with an empty command passes through silently" "it rewrote nothing into something"
printf 'not json' > "$TMPROOT/payload.json"
[ -z "$(PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null)" ] \
  && check "a payload that does not parse passes through silently" ok \
  || check "a payload that does not parse passes through silently" "it emitted something"

# ---------------------------------------------------------------------------
# A subagent's call is left as typed (claude-config#3548). A rewritten call can be refused by auto
# mode's check with no verdict, and those refusals fall almost only on subagents. Who is calling is
# read as every subagent gate here reads it: the PRESENCE of agent_id in the payload, which only a
# subagent's carries, so an empty or null one is still a subagent (playwright-subagent-gate.sh).
# A session started with --agent carries agent_type on its main thread with no agent_id, and that
# is a main session. The shape is the one measured there on Claude Code 2.1.274.
# ---------------------------------------------------------------------------
# agent_payload <command> <agent_id JSON or -> [agent_type]: '-' leaves agent_id out altogether.
agent_payload() {
  python3 -c 'import json,sys
d={"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[1],"description":"d"}}
if sys.argv[2] != "-": d["agent_id"]=json.loads(sys.argv[2])
if len(sys.argv) > 3: d["agent_type"]=sys.argv[3]
print(json.dumps(d))' "$@" > "$TMPROOT/payload.json"
}
run_payload() { PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null; }
printf 'rtk git status\n' > "$TMPROOT/rewrite"
agent_payload 'git status' '"a3211051898ed98b1"' general-purpose
out3548="$(run_payload)"; code3548=$?
[ -z "$out3548" ] && [ "$code3548" -eq 0 ] \
  && check "#3548 a subagent's git status is left as typed, with nothing said and a clean exit" ok \
  || check "#3548 a subagent's git status is left as typed, with nothing said and a clean exit" "exit=$code3548 out=$out3548"
agent_payload 'git status' '-'
[ "$(run_payload | rewritten_to)" = "rtk git status" ] \
  && check "#3548 the control: the same payload with no agent_id is a main session's and is rewritten" ok \
  || check "#3548 the control: the same payload with no agent_id is a main session's and is rewritten" "got [$(run_payload)]"
agent_payload 'git status' '-' general-purpose
[ "$(run_payload | rewritten_to)" = "rtk git status" ] \
  && check "#3548 a main thread started with --agent (agent_type, no agent_id) is still rewritten" ok \
  || check "#3548 a main thread started with --agent (agent_type, no agent_id) is still rewritten" "got [$(run_payload)]"
agent_payload 'git status' '""' general-purpose
[ -z "$(run_payload)" ] \
  && check "#3548 an agent_id that is present but empty is still a subagent's call, left as typed" ok \
  || check "#3548 an agent_id that is present but empty is still a subagent's call, left as typed" "got [$(run_payload)]"
agent_payload 'git status' 'null'
[ -z "$(run_payload)" ] \
  && check "#3548 an agent_id that is present but null is still a subagent's call, left as typed" ok \
  || check "#3548 an agent_id that is present but null is still a subagent's call, left as typed" "got [$(run_payload)]"
# The field is read as a key of the payload, never as text in it: a main session's command that
# merely names agent_id is rewritten like any other.
printf 'rtk grep agent_id x.json\n' > "$TMPROOT/rewrite"
agent_payload 'grep "\"agent_id\"" x.json' '-'
[ "$(run_payload | rewritten_to)" = "rtk grep agent_id x.json" ] \
  && check "#3548 a main session's command that names agent_id in its text is still rewritten" ok \
  || check "#3548 a main session's command that names agent_id in its text is still rewritten" "got [$(run_payload)]"
# The text above reaches the payload with its quotes escaped, so only a key elsewhere puts a quoted
# "agent_id" in the raw payload: a reader matching the payload's text skips this one.
printf 'rtk git status\n' > "$TMPROOT/rewrite"
printf '%s\n' '{"tool_input":{"command":"git status","agent_id":"x"}}' > "$TMPROOT/payload.json"
[ "$(run_payload | rewritten_to)" = "rtk git status" ] \
  && check "#3548 a main session's payload with agent_id only inside tool_input is still rewritten" ok \
  || check "#3548 a main session's payload with agent_id only inside tool_input is still rewritten" "got [$(run_payload)]"
# Only the rewrite stops. Every warning the hook gives still reaches a subagent's caller: an rtk too
# old to rewrite, and a missing shared reader that leaves a gh or git log rewrite unjudged.
printf 'rtk 0.22.0\n' > "$TMPROOT/version"; printf 'rtk git status\n' > "$TMPROOT/rewrite"
agent_payload 'git status' '"a3211051898ed98b1"' general-purpose
out3548="$(run_payload)"
case "$out3548" in *'"systemMessage"'*'too old'*) check "#3548 a subagent's call still gets the warning that rtk is too old" ok ;;
  *) check "#3548 a subagent's call still gets the warning that rtk is too old" "it said: [$out3548]" ;; esac
printf 'rtk 0.31.0\n' > "$TMPROOT/version"
# Only lib/push-scope.sh is taken away: the reader of rtk's own list stays, so this measures the one
# missing library it names.
NOLIB3548="$TMPROOT/nolib3548"; mkdir -p "$NOLIB3548/lib"; cp "$H" "$NOLIB3548/rtk-rewrite.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOLIB3548/lib" rtk-excluded.sh >/dev/null 2>&1 \
  || check "#3548 the fixture installs lib/rtk-excluded.sh beside the hook" "lib/install-hook-libs.py failed"
printf 'rtk gh api repos/o/r\n' > "$TMPROOT/rewrite"
agent_payload 'gh api repos/o/r' '"a3211051898ed98b1"' general-purpose
out3548="$(PATH="$BIN:$PATH" bash "$NOLIB3548/rtk-rewrite.sh" < "$TMPROOT/payload.json" 2>/dev/null)"
case "$out3548" in *updatedInput*) check "#3548 with no shared reader a subagent's call still says rtk did not run, and rewrites nothing" "it rewrote: [$out3548]" ;;
  *'"systemMessage"'*"DID NOT RUN"*"lib/push-scope.sh"*) check "#3548 with no shared reader a subagent's call still says rtk did not run, and rewrites nothing" ok ;;
  *) check "#3548 with no shared reader a subagent's call still says rtk did not run, and rewrites nothing" "it said: [$out3548]" ;; esac
printf 'rtk git status\n' > "$TMPROOT/rewrite"

# #4827: without lib/rtk-excluded.sh the hook cannot read rtk's own list, so it rewrites nothing and
# says so, rather than letting a prefixed grep reach rtk grep as if the list were empty.
NOLIB4827="$TMPROOT/nolib4827"; mkdir -p "$NOLIB4827/lib"; cp "$H" "$NOLIB4827/rtk-rewrite.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOLIB4827/lib" hook-notice.sh push-scope.sh shell-words.py >/dev/null 2>&1 \
  || check "#4827 the fixture installs every library but lib/rtk-excluded.sh beside the hook" "lib/install-hook-libs.py failed"
printf 'Config: /stub/config.toml\n\n[hooks]\nexclude_commands = ["grep"]\n' > "$TMPROOT/config"
printf 'FOO=1 rtk grep x f\n' > "$TMPROOT/rewrite"
payload 'FOO=1 grep x f'
out4827="$(PATH="$BIN:$PATH" bash "$NOLIB4827/rtk-rewrite.sh" < "$TMPROOT/payload.json" 2>/dev/null)"
case "$out4827" in *updatedInput*) check "#4827 with no reader of rtk's list the hook rewrites nothing and says why" "it rewrote: [$out4827]" ;;
  *"DID NOT RUN"*"lib/rtk-excluded.sh"*) check "#4827 with no reader of rtk's list the hook rewrites nothing and says why" ok ;;
  *) check "#4827 with no reader of rtk's list the hook rewrites nothing and says why" "it said: [$out4827]" ;; esac
rm -f "$TMPROOT/config"
printf 'rtk git status\n' > "$TMPROOT/rewrite"

# ---------------------------------------------------------------------------
# A version of rtk too old to have `rewrite` at all. It must WARN and pass through, never rewrite
# and never fail the command: an unusable tool has to be visible, and the person's command still
# has to run (L11).
# ---------------------------------------------------------------------------
printf 'rtk 0.22.0\n' > "$TMPROOT/version"
printf 'rtk git status\n' > "$TMPROOT/rewrite"
payload 'git status'
# "Says so" means where the person sees it. Claude Code discards a PreToolUse hook's stderr on exit
# 0, so each warning is the systemMessage on stdout, and stdout holds nothing that rewrites the
# command (claude-config#1906).
. "$DIR/lib/hook-notice.sh"
warned_only() {   # warned_only <stdout> <ERE>: prints why it is not one warning and no rewrite
  local why; why="$(hook_notice_verdict "$1" "$2")"
  [ -n "$why" ] && { printf '%s' "$why"; return; }
  case "$1" in *updatedInput*|*permissionDecision*) printf 'it also rewrote or decided the command: %s' "$1" ;; esac
}
out_old="$(PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>"$TMPROOT/olderr")"; code_old=$?
why="$(warned_only "$out_old" 'too old')"
[ -z "$why" ] && [ "$code_old" -eq 0 ] \
  && check "an rtk too old to rewrite passes the command through, exits cleanly, and says so where the person sees it" ok \
  || check "an rtk too old to rewrite passes the command through, exits cleanly, and says so where the person sees it" "exit=$code_old $why"
printf 'rtk 0.31.0\n' > "$TMPROOT/version"

# jq absent: the hook's first guard. A PATH with nothing on it.
mkdir -p "$TMPROOT/nothing"
out_nojq="$(PATH="$TMPROOT/nothing" "$BASH" "$H" < "$TMPROOT/payload.json" 2>/dev/null)"; code_nojq=$?
why="$(warned_only "$out_nojq" 'jq is not installed')"
[ -z "$why" ] && [ "$code_nojq" -eq 0 ] \
  && check "with jq missing the command passes through and the person is told" ok \
  || check "with jq missing the command passes through and the person is told" "exit=$code_nojq $why"

# ---------------------------------------------------------------------------
# rtk absent altogether. PATH here holds neither the stub nor anything else, so this is the state
# of a machine where rtk was never installed.
# ---------------------------------------------------------------------------
# The system directories only. rtk installs into ~/.local/bin or a package manager's directory,
# never into /usr/bin, so this is a PATH that has every tool the hook needs and no rtk. Asserted
# rather than assumed, because a PATH that happened to still hold rtk would make the checks below
# pass while testing the ordinary case again.
SYSPATH="/usr/bin:/bin:/usr/sbin:/sbin"
PATH="$SYSPATH" command -v rtk >/dev/null 2>&1 \
  && check "the fixture PATH really has no rtk on it" "rtk is at $(PATH="$SYSPATH" command -v rtk)" \
  || check "the fixture PATH really has no rtk on it" ok
PATH="$SYSPATH" command -v jq >/dev/null 2>&1 \
  && check "and does have jq, so the hook gets past its first guard" ok \
  || check "and does have jq, so the hook gets past its first guard" "no jq on $SYSPATH"
payload 'git status'
out_none="$(PATH="$SYSPATH" bash "$H" < "$TMPROOT/payload.json" 2>"$TMPROOT/noneerr")"; code_none=$?
why="$(warned_only "$out_none" 'rtk is not installed')"
[ -z "$why" ] && [ "$code_none" -eq 0 ] \
  && check "with rtk not installed the command passes through, exits cleanly, and the person is told which tool is missing" ok \
  || check "with rtk not installed the command passes through, exits cleanly, and the person is told which tool is missing" "exit=$code_none $why"

# ---------------------------------------------------------------------------
# A TEST RUN is never rewritten into an rtk summariser (claude-config#259).
#
# Twice on 2026-09-01 a full Playwright run came back as exactly 18 bytes, `PASS (0) FAIL (3)`,
# and nothing else. Both commands EXITED 0 and the true results were 4356 and 4359 passed with
# nothing failed. Two properties compound: it invented three failures that did not exist, and it
# discarded the entire underlying output, so there was nothing left to cross-check against. The
# same parser failing the other way round reports PASS on a red suite, by the same mechanism, with
# no output left to contradict it.
#
# A summary that can disagree with the exit code, while being the only thing printed, is not a
# summary a reader can rely on, and a test verdict is the one output where being wrong is
# indistinguishable from being right. So test runs pass through unfiltered and everything else
# keeps saving tokens, which is the same shape as the `rtk read` refusal above: by DESTINATION,
# because whatever produced it is what corrupts the output.
refused_to_rewrite() { # refused_to_rewrite <destination>  -> "ok" when the hook passed through
  printf '%s\n' "$1" > "$TMPROOT/rewrite"
  local o; o="$(hook 'some command')"
  if [ -z "$o" ]; then echo ok; else echo "it rewrote to: $(printf '%s' "$o" | rewritten_to)"; fi
}
check "#259 a playwright run is not condensed into a verdict" \
  "$(refused_to_rewrite 'rtk playwright test --config playwright.node.config.js --reporter=dot')"
check "#259 nor a pytest run" "$(refused_to_rewrite 'rtk pytest -q')"
check "#259 nor a vitest run" "$(refused_to_rewrite 'rtk vitest run')"
check "#259 nor the generic test summariser" "$(refused_to_rewrite 'rtk test')"
# The test-ness of these lives in the ARGUMENT, not the subcommand: rtk's help calls `cargo` and
# `go` compact output for those tools generally, and only the `test` verb makes it a verdict.
check "#259 nor cargo test, where the verb is the argument" "$(refused_to_rewrite 'rtk cargo test')"
check "#259 nor go test" "$(refused_to_rewrite 'rtk go test ./...')"
# Derived, not listed: a summariser this hook has never heard of is refused because rtk's own help
# says it runs tests. A hand-written list checks only what it lists (L96).
check "#259 and a test summariser nobody hardcoded is refused too" "$(refused_to_rewrite 'rtk newrunner --all')"

# The controls, and they are the point: everything that is not a test verdict still saves tokens.
printf 'rtk git status\n' > "$TMPROOT/rewrite"
out_259a="$(hook 'git status')"
[ "$(printf '%s' "$out_259a" | rewritten_to)" = "rtk git status" ] \
  && check "#259 an ordinary command is still rewritten" ok \
  || check "#259 an ordinary command is still rewritten" "out=$out_259a"
printf 'rtk cargo build\n' > "$TMPROOT/rewrite"
out_259b="$(hook 'cargo build')"
[ "$(printf '%s' "$out_259b" | rewritten_to)" = "rtk cargo build" ] \
  && check "#259 and a cargo BUILD is not caught by the cargo test rule" ok \
  || check "#259 and a cargo BUILD is not caught by the cargo test rule" "out=$out_259b"

# Fail closed. If rtk stops answering with a subcommand list the derivation finds nothing, and a
# refusal that quietly stopped refusing would be the defect back with a green test beside it (L98).
: > "$TMPROOT/help"
check "#259 a floor destination is still refused when the derivation reads nothing" \
  "$(refused_to_rewrite 'rtk playwright test')"
rtk_help_fixture

# ---------------------------------------------------------------------------
# A FILE COMPARISON is never rewritten into `rtk diff` (claude-config#318).
#
# Two measurements against rtk 0.31.0 on 2026-09-05. `rtk diff` on two one line files that differ
# prints the difference and EXITS 0, where the real diff exits 1, so anything judging by the exit
# code reads "different" as "same" (L184: judge a command by its exit code, and here the exit code
# lies). And comparing a regenerated lessons index against the committed one, it printed
# "[ok] Files are identical" for two files that genuinely differ; cmp on the same pair reported
# "differ: char 44885, line 206", and a repeat of the same command a minute later reported the
# difference correctly. That half is intermittent, which is worse than always wrong: it was caught
# only because the line was read by hand afterwards.
#
# A comparison verdict has the same property as the test verdict above, that being wrong is
# indistinguishable from being right, and it is worse in one way: the two things a reader could
# cross-check against each other are the output and the exit code, and the exit code here carries
# no verdict at all. So file comparisons pass through unfiltered and everything else keeps saving
# tokens. Refused by DESTINATION, like the two refusals above.
#
# There is deliberately NO derivation from rtk's help for this one, unlike the test summarisers.
# The only thing a help line offers to match on is the word "diff" in a description, and the day
# `git`'s description mentions diffs that match refuses every git rewrite, which is the largest
# saving this hook exists for. The floor is the whole rule here, and what justifies it is the
# measured exit code rather than the name.
check "#318 a file comparison is not condensed into rtk diff" "$(refused_to_rewrite 'rtk diff a.txt b.txt')"
check "#318 nor one carrying flags through" "$(refused_to_rewrite 'rtk diff -u old/x.md new/x.md')"
check "#318 nor the bare subcommand" "$(refused_to_rewrite 'rtk diff')"

# And `rtk find`, measured the same way and found by the check rather than by a person
# (claude-config#319). `find ./no-such-dir` exits 1 and `rtk find ./no-such-dir` exits 0, so a
# search over a path that does not exist, a typo or something since moved, reads as a search that
# ran and found nothing (L100, L320). That is the same defect class as `rtk diff` above and it is
# refused for the same reason, but it is worth saying how it was found: check-rtk-exit-fidelity.sh
# compares both against the real tool, so the list below is no longer the only thing standing
# between a lying substitute and a session that believes it (L96).
check "#319 a find is not condensed into rtk find, whose exit code disagrees" \
  "$(refused_to_rewrite 'rtk find ./no-such-dir')"
check "#319 nor one with native find flags" \
  "$(refused_to_rewrite 'rtk find . -name Thing.swift -type f')"

# The control, and it is what keeps the refusal from over-reaching: `rtk git diff` is a DIFFERENT
# destination and was measured to preserve its exit code (a dirty tree gave 1 through both the real
# git and rtk), so it must still be rewritten. A refusal that swallowed it would take
# `git diff --quiet` with it, which is how a script asks whether anything changed at all.
printf 'rtk git diff --quiet\n' > "$TMPROOT/rewrite"
out_318="$(hook 'git diff --quiet')"
[ "$(printf '%s' "$out_318" | rewritten_to)" = "rtk git diff --quiet" ] \
  && check "#318 and rtk git diff, which does carry its exit code, is still rewritten" ok \
  || check "#318 and rtk git diff, which does carry its exit code, is still rewritten" "out=$out_318"

# ---------------------------------------------------------------------------
# A rewrite that changes WHICH PROGRAM RUNS is never made (claude-config#1408).
#
# On 2026-10-20 a background `cd "<checkout>" && npx wrangler kv key list --namespace-id <id>
# --remote --config ...` printed "npm error Missing script: wrangler" instead of running wrangler.
# rtk 0.31.0 rewrites any `npx <tool>` it has no dedicated filter for into `rtk npx <tool>`, and
# `rtk npx` runs that as `npm <tool> <args>` (its own -vvv says "Running: npm wrangler ..."), an
# npm SCRIPT lookup. Measured the same day: `npx probe --version` against a local bin exiting 3
# became `npm probe --version`, which printed npm's own version and EXITED 0, and `rtk npx next dev`
# ran `npx next build`. So the destination itself runs a different program; refused by DESTINATION
# like the others, since every tool rtk does filter (tsc, eslint, prisma, prettier, next build,
# vitest) is rewritten to its own subcommand and never reaches `rtk npx`.
#
# `rtk lint` has the same fault in one shape: its first argument names the LINTER when it is a bare
# word, so `eslint src` became `rtk lint src`, which ran `npx src`, a registry package called src.
# `rtk lint .`, `rtk lint src/` and `rtk lint --fix src` were measured to run eslint and keep it.
# ---------------------------------------------------------------------------
check "#1408 an npx tool rtk has no filter for is not routed to an npm script" \
  "$(refused_to_rewrite 'rtk npx wrangler kv key list --namespace-id abc --remote --config workers/build-trigger/wrangler.toml')"
check "#1408 nor in the issue's own shape, after an until loop and cd &&" \
  "$(refused_to_rewrite 'until test -f /tmp/ready; do sleep 1; done; cd "/some dir" && rtk npx wrangler kv key list --remote')"
check "#1408 nor with npx's own flags in front" "$(refused_to_rewrite 'rtk npx --yes wrangler --version')"
check "#1408 nor a next subcommand rtk npx turns into next build" "$(refused_to_rewrite 'rtk npx next dev')"
check "#1408 eslint on a bare directory name is not run as a package of that name" "$(refused_to_rewrite 'rtk lint src')"
check "#1408 nor after cd &&" "$(refused_to_rewrite 'cd /repo && rtk lint src')"
# The controls: the npx tools rtk DOES filter keep their rewrite, and so does eslint wherever its
# first argument cannot be read as a linter name (L159).
for keep1408 in 'rtk prettier --check .' 'rtk lint .' 'rtk lint src/' 'rtk lint --fix src' 'rtk lint' 'rtk npm run build'; do
  printf '%s\n' "$keep1408" > "$TMPROOT/rewrite"
  out1408="$(hook 'some command')"
  [ "$(printf '%s' "$out1408" | rewritten_to)" = "$keep1408" ] \
    && check "#1408 and $keep1408 is still rewritten" ok \
    || check "#1408 and $keep1408 is still rewritten" "out=$out1408"
done
# The same fault keyed on the SOURCE: a rewrite that drops the package RUNNER the command named.
# rtk 0.31.0 rewrites `pnpm tsc --noEmit` to `rtk tsc --noEmit`, which runs `npx tsc --noEmit`
# (its own -vvv says so), and `npx prisma ...` to `rtk prisma ...`, which runs a bare `prisma` from
# PATH. Which program and version runs is then rtk's choice, not the command's, and none of it is
# visible in the rewritten text. So every runner word in the command must survive into the rewrite.
runner_refused() { # runner_refused <source> <rewrite>  -> "ok" when the hook passed through
  printf '%s\n' "$2" > "$TMPROOT/rewrite"
  local o; o="$(hook "$1")"
  if [ -z "$o" ]; then echo ok; else echo "it rewrote to: $(printf '%s' "$o" | rewritten_to)"; fi
}
# These use destinations nothing else refuses, so only the runner rule can refuse them (L159);
# `rtk tsc` is refused on its own below, whatever the source.
check "#1408 pnpm prettier does not lose pnpm to rtk prettier" "$(runner_refused 'pnpm prettier --check .' 'rtk prettier --check .')"
check "#1408 nor npx prettier" "$(runner_refused 'npx prettier --check .' 'rtk prettier --check .')"
check "#1408 nor npx eslint" "$(runner_refused 'npx eslint src/' 'rtk lint src/')"
check "#1408 nor yarn" "$(runner_refused 'yarn prettier --write .' 'rtk prettier --write .')"
check "#1408 nor bunx" "$(runner_refused 'bunx prettier --check .' 'rtk prettier --check .')"
check "#1408 nor pnpm after cd &&" "$(runner_refused 'cd /repo && pnpm prettier --write .' 'cd /repo && rtk prettier --write .')"
# The controls: a rewrite that KEEPS the runner, or a command that named none, is still rewritten,
# and a runner word that is only an argument is carried through unchanged (L159).
for pair1408 in 'prettier --check .|rtk prettier --check .' 'npm run build|rtk npm run build' 'pnpm list|rtk pnpm list' 'echo npm && git status|echo npm && rtk git status'; do
  src1408="${pair1408%%|*}"; rw1408="${pair1408#*|}"
  printf '%s\n' "$rw1408" > "$TMPROOT/rewrite"
  out1408="$(hook "$src1408")"
  [ "$(printf '%s' "$out1408" | rewritten_to)" = "$rw1408" ] \
    && check "#1408 and [$src1408] is still rewritten to [$rw1408]" ok \
    || check "#1408 and [$src1408] is still rewritten to [$rw1408]" "out=$out1408"
done
# `rtk tsc` is refused whatever the source. It runs `npx tsc`, and where TypeScript is not a local
# dependency npx can fetch the unrelated registry package called tsc. Dan's decision on the
# finding, 2026-10-20: "Leave tsc unrewritten".
check "#1408 bare tsc is not rewritten to rtk tsc" "$(runner_refused 'tsc --noEmit' 'rtk tsc --noEmit')"
check "#1408 nor pnpm tsc" "$(runner_refused 'pnpm tsc --noEmit' 'rtk tsc --noEmit')"
check "#1408 nor tsc after cd &&" "$(runner_refused 'cd /repo && tsc -p tsconfig.json' 'cd /repo && rtk tsc -p tsconfig.json')"
# The issue said foreground and background differed. The hook reads only the command, so a payload
# asking for the background must get exactly the answer the same command gets in the foreground.
printf 'rtk npx wrangler --version\n' > "$TMPROOT/rewrite"
for bg1408 in true false; do
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"npx wrangler --version","description":"d","run_in_background":sys.argv[1]=="true"}}))' "$bg1408" > "$TMPROOT/payload.json"
  [ -z "$(PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null)" ] \
    && check "#1408 the npx refusal holds with run_in_background=$bg1408" ok \
    || check "#1408 the npx refusal holds with run_in_background=$bg1408" "it rewrote"
done

# ---------------------------------------------------------------------------
# A refused destination ANYWHERE in the command, not only at its start (claude-config#399).
#
# On 2026-09-17, with every refusal above already shipped and installed, a diff still went through
# rtk and printed "[ok] Files are identical" for two files cmp said differ at line 99. The command
# was `cd ~/claude-config-sync && git show ... > f; diff <(sed ...) ~/.claude/CLAUDE.md | head -20;
# git log ...`, and rtk rewrote it to `cd ... && rtk git show ...; rtk diff <(sed ...) ... | head
# -20; rtk git log ...`. The refusals read only the FIRST word of the rewritten command, which was
# `cd`, so none of them ever saw the `rtk diff` in the middle. Every refusal had the same blind
# spot, so every shape below is checked for each of them, not only for diff (L30).
# ---------------------------------------------------------------------------
check "#399 an rtk diff after cd && is refused" \
  "$(refused_to_rewrite 'cd /repo && rtk git show origin/main:f > f.md; rtk diff <(sed "s#a#b#g" f.md) g | cat; rtk git log --oneline -3')"
# The shape above holds a redirect and a pipe on rtk invocations, which the #1419 rule refuses on
# its own, so it no longer proves the DIFF refusal reaches past `cd &&`. The same command with
# both taken out, and its closing git log swapped for a git branch since #3469 refuses git log on
# its own, can be refused by nothing but the diff refusal (L159).
check "#399 and the same command with no pipe or redirect is still refused for its rtk diff" \
  "$(refused_to_rewrite 'cd /repo && rtk git show origin/main:f; rtk diff <(sed "s#a#b#g" f.md) g; rtk git branch -a')"
check "#399 an rtk diff after a semicolon is refused" "$(refused_to_rewrite 'rtk ls; rtk diff a b')"
check "#399 an rtk diff behind an environment assignment is refused" "$(refused_to_rewrite 'LC_ALL=C rtk diff a b')"
check "#399 an rtk diff inside a subshell is refused" "$(refused_to_rewrite '(cd /repo && rtk diff a b)')"
# Since #1419 any rtk invocation captured by $(...) is refused whatever its destination, so this one
# no longer isolates the diff refusal; the subshell check above is the one that proves the diff
# refusal sees a nested invocation, and this stays as the shape that must be refused either way.
check "#399 an rtk diff inside a command substitution is refused" "$(refused_to_rewrite 'echo "$(rtk diff a b)"')"
check "#399 an rtk diff after || is refused" "$(refused_to_rewrite 'false || rtk diff a b')"
check "#399 an rtk read after && is refused" "$(refused_to_rewrite 'cd /repo && rtk read Thing.swift')"
check "#399 an rtk find after && is refused" "$(refused_to_rewrite 'cd /repo && rtk find ./no-such-dir')"
check "#399 a test summariser after && is refused" "$(refused_to_rewrite 'cd /repo && rtk pytest -q')"
check "#399 a test verb after && is refused" "$(refused_to_rewrite 'cd /repo && rtk cargo test')"
check "#399 a derived test summariser after && is refused" "$(refused_to_rewrite 'cd /repo && rtk newrunner --all')"
check "#399 a refused destination after a newline is refused" "$(refused_to_rewrite "$(printf 'rtk git status\nrtk diff a b')")"

# The control: the same compound shapes with no refused destination in them are still rewritten,
# or every refusal above is satisfied by a hook that stopped rewriting compound commands (L159).
# The pipe here belongs to a command rtk did NOT rewrite: until #1419 it hung off the `rtk git log`,
# and an rtk invocation whose output feeds a pipe is now refused (see #1419 below), which is a
# different rule from the one this control exists for. And it is `rtk git branch` where it was
# `rtk git log`, which is refused for itself since #3469.
printf 'cd /repo && rtk git status; rtk git branch -a; echo done | cat\n' > "$TMPROOT/rewrite"
out_399="$(hook 'cd /repo && git status; git branch -a; echo done | cat')"
[ "$(printf '%s' "$out_399" | rewritten_to)" = "cd /repo && rtk git status; rtk git branch -a; echo done | cat" ] \
  && check "#399 a compound command with no refused destination is still rewritten" ok \
  || check "#399 a compound command with no refused destination is still rewritten" "out=$out_399"
# And a word merely CONTAINING rtk, or the text rtk diff inside a quoted argument that is not a
# command, does not make the scan refuse on a false match of the bare word.
printf 'rtk git commit -m artifact-diff\n' > "$TMPROOT/rewrite"
out_399b="$(hook 'git commit -m artifact-diff')"
[ -n "$out_399b" ] \
  && check "#399 a word that merely contains rtk is not read as an rtk invocation" ok \
  || check "#399 a word that merely contains rtk is not read as an rtk invocation" "it refused"

# ---------------------------------------------------------------------------
# An rtk invocation whose OUTPUT is read by another program is never rewritten (claude-config#1419).
#
# rtk's output is a summary for a person to read, and a pipe or a redirect hands it to a program
# instead. On 2026-10-20 `grep "|first|" nsf-sep.txt | awk ... | sort | head -60 | cut -f2` drew a
# 31 line "sample" built from rtk's header lines ("2 matches in 1F:", "[file] ... (2):", line
# number prefixes) with no error. Dan's decision on the issue, 2026-10-20: "Leave grep unrewritten
# when its output is piped or redirected." Measured against rtk 0.31.0 the same day, the defect is
# not grep's alone: `rtk git log | wc -l` counted 1 line where git gave 5, `rtk git diff > p`
# wrote a stat summary instead of a patch, and `rtk ls | cat` and `rtk git status | cat` both
# changed what the next command read. One predicate, so one rule for every destination (L30).
#
# Judged on the rewritten command, by where each rtk invocation's standard output GOES: a pipe
# (`|`, `|&`), a redirect of standard output (`>`, `>>`, `1>`, `&>`, `>&2`), or capture by the
# shell (`$(...)`, backticks, `<(...)`). A redirect of standard error alone changes nothing the
# next program reads, so it keeps the rewrite.
# ---------------------------------------------------------------------------
kept_as() { # kept_as <rewrite>  -> "ok" when the hook emitted exactly that rewrite
  printf '%s\n' "$1" > "$TMPROOT/rewrite"
  local o r; o="$(hook 'some command')"; r="$(printf '%s' "$o" | rewritten_to)"
  if [ "$r" = "$1" ]; then echo ok; else echo "expected the rewrite to be kept, got [${r:-nothing}]"; fi
}
# The issue's own reproduction, as rtk 0.31.0 rewrites it.
check "#1419 a grep piped into another command is not rewritten" "$(refused_to_rewrite 'rtk grep "|first|" f | cat')"
check "#1419 nor one redirected to a file" "$(refused_to_rewrite 'rtk grep x f > out')"
check "#1419 nor one appended to a file" "$(refused_to_rewrite 'rtk grep x f >> out')"
check "#1419 nor one whose stdout is named by number" "$(refused_to_rewrite 'rtk grep x f 1>out')"
check "#1419 nor one sending both streams to a file" "$(refused_to_rewrite 'rtk grep x f &>out')"
check "#1419 nor one sending stdout to stderr" "$(refused_to_rewrite 'rtk grep x f >&2')"
check "#1419 nor one with stderr merged and then piped" "$(refused_to_rewrite 'rtk grep x f 2>&1 | head')"
check "#1419 nor one piped with |&" "$(refused_to_rewrite 'rtk grep x f |& cat')"
check "#1419 nor one piped into tee" "$(refused_to_rewrite 'rtk grep x f | tee out')"
check "#1419 nor one with no space before the pipe" "$(refused_to_rewrite 'rtk grep x f|wc -l')"
check "#1419 nor one in a later stage whose output also feeds a pipe" "$(refused_to_rewrite 'cat f | rtk grep x | wc -l')"
check "#1419 nor one after cd &&" "$(refused_to_rewrite 'cd /repo && rtk grep x f | wc -l')"
check "#1419 nor the second of two commands" "$(refused_to_rewrite 'rtk grep x f; rtk grep y f | cat')"
check "#1419 nor one captured by \$(...)" "$(refused_to_rewrite 'echo $(rtk grep x f)')"
check "#1419 nor one captured into a variable" "$(refused_to_rewrite 'n=$(rtk grep -c x f)')"
check "#1419 nor one captured inside double quotes" "$(refused_to_rewrite 'echo "$(rtk grep x f)"')"
check "#1419 nor one captured by backticks" "$(refused_to_rewrite 'echo `rtk grep x f`')"
check "#1419 nor one read through process substitution" "$(refused_to_rewrite 'diff <(rtk grep x f) g')"
check "#1419 nor one inside a subshell that is piped" "$(refused_to_rewrite '(rtk grep x f) | cat')"
check "#1419 nor one inside a brace group that is redirected" "$(refused_to_rewrite '{ rtk grep x f; } > out')"
check "#1419 nor one inside a loop whose output is piped" "$(refused_to_rewrite 'for f in a b; do rtk grep x "$f"; done | cat')"
check "#1419 nor one inside a conditional that is redirected" "$(refused_to_rewrite 'if true; then rtk ls; fi > out')"
check "#1419 nor one in a case statement, whose patterns the scan does not parse" "$(refused_to_rewrite 'case x in a) rtk ls ;; esac')"
check "#1419 nor one captured inside an unquoted here document, which the shell expands" \
  "$(refused_to_rewrite "$(printf '%s\n' 'cat <<EOF' 'count: $(rtk grep -c x f)' 'EOF')")"
# The class: the same predicate over every other destination, each measured to change piped output.
check "#1419 the class: git status piped into wc" "$(refused_to_rewrite 'rtk git status | wc -l')"
check "#1419 the class: git diff saved as a patch" "$(refused_to_rewrite 'rtk git diff > out.patch')"
check "#1419 the class: ls piped" "$(refused_to_rewrite 'rtk ls -la | cat')"
check "#1419 the class: git status piped" "$(refused_to_rewrite 'rtk git status | cat')"
# Fail closed: a command the scan cannot balance is not rewritten, because a quote it lost track of
# could be hiding a pipe (L98).
check "#1419 a command with an unbalanced quote is not rewritten" "$(refused_to_rewrite "rtk grep 'x f | cat")"

# The controls. Output only a person reads keeps the rewrite, or every refusal above is satisfied
# by a hook that stopped rewriting grep altogether (L159).
check "#1419 a grep standing alone is still rewritten" "$(kept_as 'rtk grep x f')"
check "#1419 a pipe character inside double quotes is not a pipe" "$(kept_as 'rtk grep "a|b" f')"
check "#1419 nor inside single quotes" "$(kept_as "rtk grep 'a|b>c' f")"
check "#1419 nor escaped with a backslash" "$(kept_as 'rtk grep a\|b f')"
check "#1419 && after a grep is not a pipe" "$(kept_as 'rtk grep x f && echo ok')"
check "#1419 nor is ||" "$(kept_as 'rtk grep x f || true')"
check "#1419 a redirect of stderr alone keeps the rewrite" "$(kept_as 'rtk grep x f 2>/dev/null')"
check "#1419 and so does stderr to a file" "$(kept_as 'rtk grep x f 2>err')"
check "#1419 and stderr merged into stdout that is not piped" "$(kept_as 'rtk git status 2>&1')"
check "#1419 an input redirect keeps the rewrite" "$(kept_as 'rtk grep x f < in')"
check "#1419 the last stage of a pipe is read by the person, so keeps it" "$(kept_as 'cat f | rtk grep x')"
check "#1419 a pipe on a different command keeps it" "$(kept_as 'rtk grep x f; echo done | cat')"
check "#1419 a quoted \$(...) that is only text in single quotes keeps it" "$(kept_as "rtk grep '\$(x)' f")"
check "#1419 a shift inside arithmetic is not a here document that hides a later pipe" \
  "$(refused_to_rewrite "$(printf '%s\n' 'echo $((1<<2))' 'rtk grep x f | cat')")"
check "#1419 nor is a shift in a bare (( )) command" \
  "$(refused_to_rewrite "$(printf '%s\n' '(( x = 1<<2 ))' 'rtk grep x f | cat')")"
check "#1419 nor is a shift in arithmetic inside double quotes" \
  "$(refused_to_rewrite "$(printf '%s\n' 'echo "$((1<<2))"' 'rtk grep x f | cat')")"
check "#1419 an rtk invocation captured inside arithmetic is refused" \
  "$(refused_to_rewrite 'echo $(( $(rtk grep -c x f) + 1 ))')"
check "#1419 and inside a bare (( )) command" "$(refused_to_rewrite '(( n = $(rtk grep -c x f) ))')"
check "#1419 nested subshells opening with (( are not mistaken for arithmetic" \
  "$(refused_to_rewrite '((cd d && rtk grep x f) | cat)')"
check "#1419 arithmetic with no rtk in it keeps the rewrite beside it" "$(kept_as 'echo $((1<<2)); rtk grep x f')"
check "#1419 a loop whose output is not piped keeps it" "$(kept_as 'for f in a b; do rtk ls "$f"; done')"
check "#1419 a word like done as an argument is not read as closing anything" "$(kept_as 'rtk git commit -m done')"
check "#1419 a pipe character inside a format string keeps it" "$(kept_as 'rtk git show -s --format="%h|%s"')"
check "#1419 a comment holding a pipe keeps it" "$(kept_as 'rtk ls ~/x # a | b')"
check "#1419 a here document inside \$(...) inside quotes is not scanned as commands" \
  "$(kept_as "$(printf '%s\n' 'rtk git commit -m "$(cat <<'"'"'EOF'"'"'' "it's a | b > c" 'EOF' ')"')")"
check "#1419 a here document body is not scanned as commands" \
  "$(kept_as "$(printf '%s\n' "rtk git commit -F - <<'EOF'" "it's a | b > c" "EOF")")"

# ---------------------------------------------------------------------------
# Output a person reads DIRECTLY is never swapped for a summary that drops what they act on
# (claude-config#1428).
#
# Measured 2026-10-20 against rtk 0.31.0 with HOME emptied, each command run plain and through rtk
# and the bytes compared. `rtk curl` replaces a JSON body with its SHAPE: a 200 item array came back
# as `[{ number: int, ... }] (200)` and an issue body as `body: string[7210]`, every value gone and
# nothing left that parses, down to a 50 byte array; HTML and text bodies were cut to a tenth. rtk's
# own help calls it "auto-JSON detection and schema output". `rtk gh` outside `api` reformats: issue
# and pr views drop labels, milestone, assignees and reviewers (it asks gh for
# number,title,state,author,body,url and nothing else), the lists drop the labels column, priority
# included, and cut titles, run list drops branch and title, repo view drops the README, pr diff is
# no longer a patch, and pr status EXITS 1 on "Unknown JSON field" where gh exits 0. `rtk gh api`
# was byte for byte identical, a 6MB paginated array and a 4,219 character body included, and
# `gh ... --json` is not rewritten by rtk at all.
# ---------------------------------------------------------------------------
check "#1428 a curl is not replaced by rtk's JSON schema" "$(refused_to_rewrite 'rtk curl -s https://api.example.com/x.json')"
check "#1428 nor a curl after cd &&" "$(refused_to_rewrite 'cd /repo && rtk curl -s http://127.0.0.1:8000/a.json')"
check "#1428 an issue view is not reformatted without its labels and milestone" "$(refused_to_rewrite 'rtk gh issue view 1428')"
check "#1428 nor a pr view" "$(refused_to_rewrite 'rtk gh pr view 1432')"
check "#1428 nor an issue list, which drops the labels column" "$(refused_to_rewrite 'rtk gh issue list')"
check "#1428 nor a pr list" "$(refused_to_rewrite 'rtk gh pr list --state merged')"
check "#1428 nor a run list, which drops branch and title" "$(refused_to_rewrite 'rtk gh run list --limit 10')"
check "#1428 nor pr status, which exits 1 under rtk where gh exits 0" "$(refused_to_rewrite 'rtk gh pr status')"
check "#1428 nor a pr diff, which is no longer a patch" "$(refused_to_rewrite 'rtk gh pr diff 1432')"
check "#1428 nor repo view, which drops the README" "$(refused_to_rewrite 'rtk gh repo view o/r')"
check "#1428 nor an rtk gh shape nobody measured" "$(refused_to_rewrite 'rtk gh issue create --title t --body b')"
check "#1428 nor after cd &&" "$(refused_to_rewrite 'cd /repo && rtk gh issue list')"
# The controls: gh api was measured identical, so it keeps its rewrite and its place in the hook
# (L159). Its bytes are pinned against the real rtk in the end to end check below.
check "#1428 gh api keeps its rewrite" "$(kept_as 'rtk gh api repos/o/r/issues/1369')"
check "#1428 and with --paginate and --jq" "$(kept_as "rtk gh api --paginate repos/o/r/issues --jq '.[].title'")"
# Which gh subcommand runs is read by the one reading every gate shares (lib/push-scope.sh,
# claude-config#1188), never by word position: gh takes flags in front of its subcommand, so the
# third word is not always the subcommand. Each direction is held (L497).
check "#1428 gh api with a flag in front of it is still gh api and keeps its rewrite" "$(kept_as 'rtk gh -R o/x api repos/o/x')"
check "#1428 and an issue list with a flag in front of it is still refused" "$(refused_to_rewrite 'rtk gh --repo o/x issue list')"
check "#1428 and so is one with rtk's own flag in front of gh" "$(refused_to_rewrite 'rtk -v gh issue list')"
# Only what rtk runs is judged: a gh it left as written beside another rewrite costs that one nothing.
check "#1428 a plain gh beside an rtk rewrite keeps that rewrite" "$(kept_as 'gh pr list --json number && rtk git status')"
# An rtk gh run by another program is read as it is bare (claude-config#1478): the shared reader reads
# a shell's -c string, eval and the launchers.
check "#1478 an rtk gh issue list in bash -c is refused" "$(refused_to_rewrite "bash -c 'rtk gh issue list'")"
check "#1478 and in sh -c after a cd in the string" "$(refused_to_rewrite "sh -c 'cd /repo && rtk gh pr view 3'")"
check "#1478 and through eval" "$(refused_to_rewrite 'eval rtk gh pr view 3')"
check "#1478 and through nohup" "$(refused_to_rewrite 'nohup rtk gh run list &')"
check "#1478 and through timeout" "$(refused_to_rewrite 'timeout 30 rtk gh pr status')"
check "#1478 and through xargs" "$(refused_to_rewrite 'xargs rtk gh issue view')"
check "#1478 an rtk gh api in bash -c keeps its rewrite" "$(kept_as "bash -c 'rtk gh api repos/o/r/issues/1'")"
check "#1478 control: an rtk gh issue list only echoed keeps the rewrite beside it" "$(kept_as "echo \"bash -c 'rtk gh issue list'\" && rtk git status")"
# Fail closed: with the shared reader gone, nothing can tell gh api from the rest, so an rtk gh is
# not rewritten at all, while a rewrite with no gh in it still is (L42).
# Only lib/push-scope.sh is taken away; the reader of rtk's own list stays (#4827).
NOLIB="$TMPROOT/nolib"; mkdir -p "$NOLIB/lib"; cp "$H" "$NOLIB/rtk-rewrite.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOLIB/lib" rtk-excluded.sh >/dev/null 2>&1 \
  || check "#1428 the fixture installs lib/rtk-excluded.sh beside the hook" "lib/install-hook-libs.py failed"
printf 'rtk gh api repos/o/r\n' > "$TMPROOT/rewrite"; payload 'gh api repos/o/r'
out1428nl="$(PATH="$BIN:$PATH" bash "$NOLIB/rtk-rewrite.sh" < "$TMPROOT/payload.json" 2>/dev/null)"
[ -z "$(printf '%s' "$out1428nl" | rewritten_to)" ] \
  && check "#1428 with no shared reader to ask, an rtk gh is not rewritten" ok \
  || check "#1428 with no shared reader to ask, an rtk gh is not rewritten" "it rewrote to: $(printf '%s' "$out1428nl" | rewritten_to)"
# And it says so once, as a systemMessage, rather than passing the command on in silence
# (claude-config#1922).
case "$out1428nl" in *'"systemMessage"'*"DID NOT RUN"*"lib/push-scope.sh"*) check "#1922 with no shared reader, rtk says it did not run, naming the library" ok ;;
  *) check "#1922 with no shared reader, rtk says it did not run, naming the library" "it said: [$out1428nl]" ;; esac
printf 'rtk git status\n' > "$TMPROOT/rewrite"; payload 'git status'
out1428nl="$(PATH="$BIN:$PATH" bash "$NOLIB/rtk-rewrite.sh" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
[ "$out1428nl" = 'rtk git status' ] \
  && check "#1428 and a rewrite with no gh in it still goes through" ok \
  || check "#1428 and a rewrite with no gh in it still goes through" "got [$out1428nl]"

# Only a rewrite running gh as a word starts the shared reader (claude-config#1880). The test used
# to be a bare gh anywhere in the rewrite, and every path under a home folder like Dan's holds one
# in "wright", so an rtk ls or rtk git naming such a path started python3 to learn it was not gh.
# A python3 first on PATH records each start and then runs the real one.
PY1880="$TMPROOT/py1880"; mkdir -p "$PY1880"
printf '#!/bin/sh\necho started >>"%s"\nexec "%s" "$@"\n' "$TMPROOT/py1880-starts" "$(command -v python3)" > "$PY1880/python3"
chmod +x "$PY1880/python3"
FAKE_HOME1880="/Users""/dana-wright"   # assembled, so this file names no real home (check-home-paths.sh)
starts1880() { # starts1880 <rewrite> <command>  -> "<python3 starts> <rewritten command>"
  printf '%s\n' "$1" > "$TMPROOT/rewrite"; payload "$2"
  rm -f "$TMPROOT/py1880-starts"
  local got; got="$(PATH="$BIN:$PY1880:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
  local n=0; [ -f "$TMPROOT/py1880-starts" ] && n="$(wc -l < "$TMPROOT/py1880-starts" | tr -d ' ')"
  printf '%s %s' "$n" "$got"
}
r1880="$(starts1880 "rtk ls $FAKE_HOME1880/Apps" "ls $FAKE_HOME1880/Apps")"
[ "$r1880" = "0 rtk ls $FAKE_HOME1880/Apps" ] \
  && check "#1880 an rtk ls of a path holding gh inside a word starts no python3 and keeps its rewrite" ok \
  || check "#1880 an rtk ls of a path holding gh inside a word starts no python3 and keeps its rewrite" "got [$r1880]"
r1880="$(starts1880 "rtk git -C $FAKE_HOME1880/Apps/high-night status" "git -C $FAKE_HOME1880/Apps/high-night status")"
[ "${r1880%% *}" = 0 ] \
  && check "#1880 and so does an rtk git naming one, with gh inside other words too" ok \
  || check "#1880 and so does an rtk git naming one, with gh inside other words too" "got [$r1880]"
# Control: a real rtk gh still reaches the reader, and is still refused.
r1880="$(starts1880 "rtk gh pr view 3 --repo o/r" "gh pr view 3 --repo o/r")"
[ "${r1880%% *}" -ge 1 ] 2>/dev/null && [ "$r1880" = "${r1880%% *} " ] \
  && check "#1880 control: an rtk gh pr view still starts the reader and is not rewritten" ok \
  || check "#1880 control: an rtk gh pr view still starts the reader and is not rewritten" "got [$r1880]"
# gh after a newline, in a subshell, or by its full path is still a gh the reader must see.
r1880="$(starts1880 "cd $FAKE_HOME1880/Apps
rtk gh issue list" "cd $FAKE_HOME1880/Apps
gh issue list")"
[ "${r1880%% *}" -ge 1 ] 2>/dev/null && [ "$r1880" = "${r1880%% *} " ] \
  && check "#1880 an rtk gh on the line after a cd into such a path is still refused" ok \
  || check "#1880 an rtk gh on the line after a cd into such a path is still refused" "got [$r1880]"
r1880="$(starts1880 "(rtk gh run list)" "(gh run list)")"
[ "${r1880%% *}" -ge 1 ] 2>/dev/null && [ "$r1880" = "${r1880%% *} " ] \
  && check "#1880 and so is one in a subshell" ok \
  || check "#1880 and so is one in a subshell" "got [$r1880]"
# A byte that is not UTF-8 in front of gh must not make the match fail under a UTF-8 locale.
bad_byte_measured regex "#1880 an rtk gh past a byte that is not UTF-8" || true
printf 'echo \377; rtk gh pr status\n' > "$TMPROOT/rewrite"; payload 'echo x; gh pr status'
out1880="$(LC_ALL="$BAD_BYTE_LOCALE" PATH="$BIN:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null)"
[ -z "$out1880" ] \
  && check "#1880 a byte that is not UTF-8 before an rtk gh does not let it through" ok \
  || check "#1880 a byte that is not UTF-8 before an rtk gh does not let it through" "it rewrote: $out1880"

# ---------------------------------------------------------------------------
# The three destinations nobody had measured (claude-config#1443), each now measured plain against
# rtk 0.31.0 with HOME emptied, offline, against stub binaries first on PATH that record the
# arguments rtk hands them, and refused because each changes what the command does or what the
# reader sees.
#
# `rtk aws` ("force JSON, compress") appends `--output json` and replaces the JSON with its SHAPE,
# as `rtk curl` does: a 40 object s3api list-objects-v2 came back as `[{ ETag: string, Key: string,
# ... }] (40)`, 8,547 bytes to 176 with every key gone, and log events as `message: string`, the
# messages gone. sts get-caller-identity was condensed to one line without the UserId.
#
# `rtk wget` changes the DOWNLOAD itself. `wget URL -O saved.txt` was run as
# `wget -q -O - saved.txt URL`: the file the command asked for was never written, the body went to
# the terminal instead, and saved.txt was handed to wget as a second URL. `wget -O - URL` gained a
# stray `-` URL and a `- ok | 2 lines` header in front of the body.
#
# `rtk prisma` runs the same prisma (a bare one from PATH, the same one the command named; the
# runner rule refuses `npx prisma`, where it would not be) but rewrites what it prints:
# `prisma generate` lost the client version, the schema path and the update notice, and
# `prisma migrate status` moved every line, the unapplied migrations included, from stdout to
# stderr.
# ---------------------------------------------------------------------------
check "#1443 an aws call is not replaced by rtk's JSON schema" "$(refused_to_rewrite 'rtk aws s3api list-objects-v2 --bucket b')"
check "#1443 nor an aws call after cd &&" "$(refused_to_rewrite 'cd /repo && rtk aws sts get-caller-identity')"
check "#1443 a wget is not rewritten into one that skips the file it was asked to write" "$(refused_to_rewrite 'rtk wget https://example.invalid/f.txt -O saved.txt')"
check "#1443 nor a wget after a semicolon" "$(refused_to_rewrite 'true; rtk wget -O - https://example.invalid/f.txt')"
check "#1443 a prisma command is not condensed" "$(refused_to_rewrite 'rtk prisma generate')"
check "#1443 nor prisma migrate status after cd &&" "$(refused_to_rewrite 'cd /repo && rtk prisma migrate status')"
# The controls: neighbouring destinations rtk filters, and that nothing refuses, keep their rewrite,
# so the refusals above are not satisfied by a hook that has stopped rewriting (L159).
check "#1443 and rtk prettier is still rewritten" "$(kept_as 'rtk prettier --check .')"
check "#1443 and rtk git status is still rewritten" "$(kept_as 'cd /repo && rtk git status')"

# ---------------------------------------------------------------------------
# Never a rewrite INTO `rtk init` (claude-config#1468). It deletes this hook and its hash baseline,
# installs rtk's own hook with none of the refusals above, and adds @RTK.md to CLAUDE.md (measured
# in claude-config#1446). check-rtk-init.sh refuses a command that runs it as written; this holds
# that no rewrite can produce one, whatever rtk's rewrite rules say tomorrow.
# ---------------------------------------------------------------------------
check "#1468 a rewrite into rtk init is refused" "$(refused_to_rewrite 'rtk init -g --auto-patch')"
check "#1468 nor one after cd &&" "$(refused_to_rewrite 'cd /repo && rtk init')"
check "#1468 the control: rtk git init, git's own init, keeps its rewrite" "$(kept_as 'rtk git init')"

# ---------------------------------------------------------------------------
# Never a rewrite into `rtk git log` (claude-config#3469). rtk 0.31.0 runs every git log it filters
# with `--no-merges` added in front of the command's own arguments (unless they name `--merges`),
# and with `-10` or `-50` added when they set no count. Measured through a stub git that recorded
# its argv: `rtk git log -1 --format=%H` ran `git log --no-merges -1 --format=%H`. So a head check
# on a branch whose newest commit is a merge named an older commit with no error, and a range
# (`main..HEAD`) left out every merge and stopped at 50. That changes the ANSWER, not its length.
#
# Which git subcommand runs is read by the shared reader, as git reads it, never by word position:
# git takes options in front of its subcommand (`git -C <dir> log`, `git --no-pager log`).
# ---------------------------------------------------------------------------
check "#3469 a git log is not rewritten into rtk git log" "$(refused_to_rewrite 'rtk git log -1 --format=%H')"
check "#3469 nor one behind git -C, the head check's own shape" "$(refused_to_rewrite 'rtk git -C /repo/wt log -1 --format=%H')"
check "#3469 nor one behind a -C path holding a space" "$(refused_to_rewrite "rtk git -C '/repo/my wt' log --oneline -3")"
check "#3469 nor one behind --no-pager after cd &&" "$(refused_to_rewrite 'cd /repo && rtk git --no-pager log --oneline')"
check "#3469 nor one behind -c" "$(refused_to_rewrite 'rtk git -c core.pager=cat log -n 1')"
check "#3469 nor a range" "$(refused_to_rewrite 'rtk git log --format=%h main..HEAD')"
check "#3469 nor one after another git command" "$(refused_to_rewrite 'rtk git status; rtk git log -1')"
check "#3469 nor one with rtk's own flag in front of git" "$(refused_to_rewrite 'rtk -v git log -1 --format=%H')"
# The controls: other git subcommands keep their rewrite, the word log elsewhere changes nothing,
# and `git show -s`, which was measured to name the true head, is kept (L159).
check "#3469 rtk git status still keeps its rewrite" "$(kept_as 'rtk git status')"
check "#3469 and a git status in a folder named log" "$(kept_as 'rtk git -C /var/log/repo status')"
check "#3469 and git show -s --format=%H" "$(kept_as 'rtk git show -s --format=%H')"
check "#3469 and an rtk ls of a folder named log" "$(kept_as 'rtk ls log')"

# End to end against the REAL rtk: the issue's reproduction, a head check in a repository whose
# head is a merge commit, RUN through the real hook and compared with git rev-parse HEAD. HOME is
# emptied so no rtk config.toml takes part. The control first shows the real rtk's own rewrite of
# that command names a different commit, so a green means the hook kept git log away from rtk.
if ! command -v rtk >/dev/null 2>&1; then
  echo "note: rtk is not installed on this Mac, so the #3469 end to end check did not run. Everything above used stubs."
else
  FX3469="$TMPROOT/fx3469"; mkdir -p "$FX3469/home" "$FX3469/repo"
  g3469() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$FX3469/repo" \
    -c user.email=t@example.invalid -c user.name=t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
  g3469 init -q -b main && g3469 commit -q --allow-empty -m base && g3469 checkout -q -b side \
    && g3469 commit -q --allow-empty -m side && g3469 checkout -q main \
    && g3469 commit -q --allow-empty -m main2 && g3469 merge -q --no-ff side -m merge
  head3469="$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$FX3469/repo" rev-parse HEAD 2>/dev/null)"
  parents3469="$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$FX3469/repo" rev-list --parents -n 1 HEAD 2>/dev/null | wc -w | tr -d ' ')"
  if [ -z "$head3469" ] || [ "$parents3469" != 3 ]; then
    check "#3469 the fixture's head is a merge commit" "head [$head3469] has $parents3469 words of parents"
  else
    for cmd3469 in "git -C '$FX3469/repo' log -1 --format=%H" "git -C '$FX3469/repo' log -n 1 --pretty=%H" \
      "git -C '$FX3469/repo' log --max-count=1 --pretty=format:%H"; do
      ctl3469="$(HOME="$FX3469/home" rtk rewrite "$cmd3469" 2>/dev/null)"
      ctl3469_out="$(HOME="$FX3469/home" env -u GIT_DIR -u GIT_WORK_TREE bash -c "$ctl3469" 2>&1)"
      if [ -z "$ctl3469" ] || [ "$ctl3469_out" = "$head3469" ]; then
        echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer misreads the #3469 head (rewrite was [$ctl3469], it printed [$ctl3469_out]), so the check below proves less than it did."
      fi
      payload "$cmd3469"
      sub3469="$(HOME="$FX3469/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
      ran3469="${sub3469:-$cmd3469}"
      out3469="$(HOME="$FX3469/home" env -u GIT_DIR -u GIT_WORK_TREE bash -c "$ran3469" 2>&1)"
      [ "$out3469" = "$head3469" ] \
        && check "#3469 [$cmd3469] that actually runs names the merge commit git rev-parse HEAD names" ok \
        || check "#3469 [$cmd3469] that actually runs names the merge commit git rev-parse HEAD names" "ran [$ran3469], printed [$out3469], head is $head3469"
    done
    # A range: the merge is one of the two commits on main past its first parent.
    cmd3469="git -C '$FX3469/repo' log --format=%H HEAD^1..HEAD"
    payload "$cmd3469"
    sub3469="$(HOME="$FX3469/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
    out3469="$(HOME="$FX3469/home" env -u GIT_DIR -u GIT_WORK_TREE bash -c "${sub3469:-$cmd3469}" 2>&1 | awk 'NF' | wc -l | tr -d ' ')"
    [ "$out3469" = 2 ] \
      && check "#3469 a range that actually runs lists the merge commit too" ok \
      || check "#3469 a range that actually runs lists the merge commit too" "ran [${sub3469:-$cmd3469}], listed $out3469 commits, want 2"
    # The hook side control: git status in the same repository is still rewritten by the real rtk.
    payload "git -C '$FX3469/repo' status"
    sub3469="$(HOME="$FX3469/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
    [ "$sub3469" = "rtk git -C '$FX3469/repo' status" ] \
      && check "#3469 and git status there is still rewritten by the real rtk" ok \
      || check "#3469 and git status there is still rewritten by the real rtk" "got [$sub3469]"
  fi
fi

# ---------------------------------------------------------------------------
# End to end against the REAL rtk (claude-config#399). Everything above uses a stub, which proves
# the hook's logic and nothing about what actually runs. So this drives the exact shape that fooled
# a session through the real hook and the real rtk, RUNS whatever the hook lets through, and asserts
# the verdict: diff's exit code 1, and no claim that the files are identical.
#
# The fixture is two files differing only in whitespace. Measured against rtk 0.31.0 on 2026-09-17,
# deterministic across repeats: `rtk diff` printed "[ok] Files are identical" and exited 0 for a
# whitespace only difference, for a trailing space, for a single replaced line, and for the real
# case of one long markdown line cut in half, while cmp reported each pair different. The earlier
# report (#318) called the false "identical" intermittent; on these fixtures it is not.
#
# The control comes first: the fixture is shown to fool rtk directly, so a green below means the
# hook kept the comparison away from rtk and not that this rtk happens to get this pair right
# (L159). CI has no rtk, so there this says so and measures nothing, the same way
# test-check-rtk-exit-fidelity.sh does (L11).
# ---------------------------------------------------------------------------
if ! command -v rtk >/dev/null 2>&1; then
  echo "note: rtk is not installed on this Mac, so the #399 end to end comparison did not run. Everything above used stubs."
else
  FX399="$TMPROOT/fx399"; mkdir -p "$FX399"
  printf 'first line\nsecond  line with two spaces\nthird line\n' > "$FX399/a.md"
  printf 'first line\nsecond line with two spaces\nthird line\n' > "$FX399/b.md"
  if cmp -s "$FX399/a.md" "$FX399/b.md"; then
    check "#399 the fixture pair really differs" "cmp reads them as identical"
  else
    rtk_direct="$(cd "$FX399" && rtk diff a.md b.md 2>&1)"
    if ! grep -q 'Files are identical' <<< "$rtk_direct"; then
      echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer calls the #399 fixture identical, so the end to end check below proves less than it did. Output was: $rtk_direct"
    fi
    cmd399="cd '$FX399' && diff <(sed -n '1,\$p' a.md) b.md"
    payload "$cmd399"
    sub399="$(bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
    ran399="${sub399:-$cmd399}"
    out399="$(bash -c "$ran399" 2>&1)"; rc399=$?
    [ "$rc399" -eq 1 ] \
      && check "#399 the diff that actually runs keeps diff's exit code 1 for differing files" ok \
      || check "#399 the diff that actually runs keeps diff's exit code 1 for differing files" "ran [$ran399], exited $rc399: $out399"
    grep -q 'Files are identical' <<< "$out399" \
      && check "#399 and does not report the differing files as identical" "ran [$ran399]: $out399" \
      || check "#399 and does not report the differing files as identical" ok
  fi
fi

# ---------------------------------------------------------------------------
# #4827: where this suite reads the shared excluded list. Its one home is the repository's
# payload/rtk-exclude-commands.txt, and a pull never installs that file: it writes the list into
# rtk's own config. So run in a checkout the suite reads the file, and run installed it asks rtk,
# as the hook does, with the hook's own reading of what `rtk config` prints.
# ---------------------------------------------------------------------------
# rtk's list is read by lib/rtk-excluded.sh, the one reader the hook also loads, so the suite cannot
# read the list one way while the hook reads it another.
# shellcheck source=lib/rtk-excluded.sh
if . "$DIR/lib/rtk-excluded.sh" 2>/dev/null && type rtk_excluded_commands >/dev/null 2>&1; then
  check "#4827 the shared reader of rtk's list, lib/rtk-excluded.sh, loads" ok
else
  check "#4827 the shared reader of rtk's list, lib/rtk-excluded.sh, loads" "it is missing or defines no rtk_excluded_commands"
  rtk_excluded_commands() { return 0; }
fi
# shared_rtk_list <a checkout's payload folder, empty when installed> <rtk program>
#   The shared list, one name per line, exit 0. Exit 1 with the reason when a checkout's file cannot
#   be read or names no command, which is a failure. Exit 3 with the reason when, installed, this Mac has no list to read
#   (no rtk, or a config that lists nothing), which is unmeasured, never a pass or a fail.
shared_rtk_list() {
  local payload="$1" rtk_bin="$2" names
  if [ -n "$payload" ]; then
    # grep exits 1 when it selects nothing and 2 when it cannot read the file, so a list of only
    # comments and blank lines is told apart from one that is missing or unreadable.
    names="$(grep -vE '^[[:space:]]*(#|$)' "$payload/rtk-exclude-commands.txt" 2>&1)"
    case $? in
      0) ;;
      1) echo "the checkout's list, $payload/rtk-exclude-commands.txt, names no command: it holds only comments and blank lines"; return 1 ;;
      *) echo "the checkout's list, $payload/rtk-exclude-commands.txt, could not be read: $names"; return 1 ;;
    esac
    printf '%s\n' "$names"
    return 0
  fi
  if ! command -v "$rtk_bin" >/dev/null 2>&1; then
    echo "rtk is not installed on this Mac, so there is no rtk config to read the shared excluded list from"
    return 3
  fi
  names="$(rtk_excluded_commands "$rtk_bin" | tr -s ' ' '\n' | sed '/^$/d')"
  if [ -z "$names" ]; then
    echo "rtk's config on this Mac holds no [hooks] exclude_commands list, so no pull has written the shared list into it"
    return 3
  fi
  printf '%s\n' "$names"
}
FX4827="$TMPROOT/fx4827"; mkdir -p "$FX4827/payload" "$FX4827/empty-payload"
printf '# the shared list\ngrep\n\nrg\n' > "$FX4827/payload/rtk-exclude-commands.txt"
list4827="$(shared_rtk_list "$FX4827/payload" "$BIN/rtk")"; rc4827=$?
[ "$rc4827" -eq 0 ] && [ "$list4827" = "$(printf 'grep\nrg')" ] \
  && check "#4827 in a checkout the list is the repository's file, comments and blank lines left out" ok \
  || check "#4827 in a checkout the list is the repository's file, comments and blank lines left out" "exit $rc4827: [$list4827]"
list4827="$(shared_rtk_list "$FX4827/empty-payload" "$BIN/rtk")"; rc4827=$?
[ "$rc4827" -eq 1 ] && [[ "$list4827" == *"could not be read"* ]] \
  && check "#4827 a checkout missing the file is a failure, not an unmeasured part" ok \
  || check "#4827 a checkout missing the file is a failure, not an unmeasured part" "exit $rc4827: [$list4827]"
mkdir -p "$FX4827/comments-payload"
printf '# the shared list\n\n   \n# nothing listed\n' > "$FX4827/comments-payload/rtk-exclude-commands.txt"
list4827="$(shared_rtk_list "$FX4827/comments-payload" "$BIN/rtk")"; rc4827=$?
[ "$rc4827" -eq 1 ] && [[ "$list4827" == *"names no command"* ]] && [[ "$list4827" != *"could not be read"* ]] \
  && check "#4827 a checkout's list holding only comments and blank lines fails as empty, not as unreadable" ok \
  || check "#4827 a checkout's list holding only comments and blank lines fails as empty, not as unreadable" "exit $rc4827: [$list4827]"
# Installed: rtk's config as `rtk config` printed it on the work MacBook on 2026-12-10, after a pull.
printf 'Config: /stub/config.toml\n\n[hooks]\nexclude_commands = [\n    "grep",\n    "rg",\n    "egrep",\n    "fgrep",\n    "cat",\n    "head",\n    "tail",\n]\n\n[limits]\ngrep_max_results = 200\n' > "$TMPROOT/config"
list4827="$(shared_rtk_list "" "$BIN/rtk")"; rc4827=$?
[ "$rc4827" -eq 0 ] && [ "$list4827" = "$(printf 'grep\nrg\negrep\nfgrep\ncat\nhead\ntail')" ] \
  && check "#4827 installed, the list is read from rtk's own config" ok \
  || check "#4827 installed, the list is read from rtk's own config" "exit $rc4827: [$list4827]"
list4827="$(shared_rtk_list "" "$TMPROOT/no-such-rtk")"; rc4827=$?
[ "$rc4827" -eq 3 ] && [[ "$list4827" == *"rtk is not installed"* ]] \
  && check "#4827 installed with no rtk, the list is unmeasured and says why" ok \
  || check "#4827 installed with no rtk, the list is unmeasured and says why" "exit $rc4827: [$list4827]"
rm -f "$TMPROOT/config"
list4827="$(shared_rtk_list "" "$BIN/rtk")"; rc4827=$?
[ "$rc4827" -eq 3 ] && [[ "$list4827" == *"holds no [hooks] exclude_commands"* ]] \
  && check "#4827 installed with rtk's config holding no list, the list is unmeasured and says why" ok \
  || check "#4827 installed with rtk's config holding no list, the list is unmeasured and says why" "exit $rc4827: [$list4827]"
printf 'Config: /stub/config.toml\n\n[filters]\nexclude_commands = ["grep"]\n' > "$TMPROOT/config"
list4827="$(shared_rtk_list "" "$BIN/rtk")"; rc4827=$?
[ "$rc4827" -eq 3 ] \
  && check "#4827 and a list under another table is not rtk's list, as the hook reads it" ok \
  || check "#4827 and a list under another table is not rtk's list, as the hook reads it" "exit $rc4827: [$list4827]"
rm -f "$TMPROOT/config"

# ---------------------------------------------------------------------------
# #3639: a rewrite landing on an rtk subcommand that rtk's OWN excluded list names is refused.
#
# Every pull writes payload/rtk-exclude-commands.txt into rtk's config, yet rtk 0.31.0 still answers
# `rtk grep` when something stands in front of the grep. Measured 2026-11-25 on the personal MacBook,
# three argument sets each: `FOO=1 grep`, `VAR=1 OTHER=2 grep`, `env grep`, `env FOO=1 grep` and
# `sudo grep` all came back as the same prefix before `rtk grep`, and so did every one of them with
# rg. `rtk grep -h` is rtk's help, printed with exit 0 (3 runs), so the matches were lost with a
# success exit. The rewrites below are those measured, byte for byte.
# ---------------------------------------------------------------------------
# The shared list for this copy of the suite: the checkout's file, found by lib/checkout-root.sh,
# or, installed, rtk's own config (#4827 above).
LIST_REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
SHARED_LIST="$(shared_rtk_list "${LIST_REPO:+$LIST_REPO/payload}" rtk)"; shared_list_rc=$?
case "$shared_list_rc" in
  0) ;;
  3) echo "SUITE-PART-UNMEASURED the #3639 checks against the shared excluded list: $SHARED_LIST" ;;
  *) check "#4827 the shared excluded list can be read" "$SHARED_LIST" ;;
esac
installed_list_config() { # the config rtk prints once a pull has written the shared list into it
  { printf 'Config: /stub/config.toml\n\n[filters]\nignore_files = [\n    "*.lock",\n]\n\n[hooks]\nexclude_commands = [\n'
    printf '%s\n' "$SHARED_LIST" | sed 's/.*/    "&",/'
    printf ']\n\n[limits]\ngrep_max_results = 200\n'; } > "$TMPROOT/config"
}
if [ "$shared_list_rc" -eq 0 ]; then
  installed_list_config
  grep -q '"grep",' "$TMPROOT/config" \
    && check "#3639 the fixture config carries the shared list, grep included" ok \
    || check "#3639 the fixture config carries the shared list, grep included" "config was: $(cat "$TMPROOT/config")"
  check "#3639 an assignment in front of grep does not reach rtk grep" \
    "$(runner_refused 'FOO=1 grep -h result a.txt b.txt c.txt' 'FOO=1 rtk grep -h result a.txt b.txt c.txt')"
  check "#3639 nor two assignments" \
    "$(runner_refused 'VAR=1 OTHER=2 grep -n pattern src/file.sh' 'VAR=1 OTHER=2 rtk grep -n pattern src/file.sh')"
  check "#3639 nor env" "$(runner_refused 'env grep -h result a.txt b.txt c.txt' 'env rtk grep -h result a.txt b.txt c.txt')"
  check "#3639 nor env with an assignment" "$(runner_refused 'env FOO=1 grep -c x README.md' 'env FOO=1 rtk grep -c x README.md')"
  check "#3639 nor sudo" "$(runner_refused 'sudo grep -h result a.txt b.txt c.txt' 'sudo rtk grep -h result a.txt b.txt c.txt')"
  check "#3639 nor rg behind an assignment, which rtk also sends to rtk grep" \
    "$(runner_refused 'FOO=1 rg -n pattern src/file.sh' 'FOO=1 rtk grep -n pattern src/file.sh')"
  check "#3639 nor sudo rg" "$(runner_refused 'sudo rg -c x README.md' 'sudo rtk grep -c x README.md')"
  check "#3639 nor a prefixed grep after cd &&" "$(runner_refused 'cd /repo && FOO=1 grep x f' 'cd /repo && FOO=1 rtk grep x f')"
  check "#3639 nor after a rewritten git part" \
    "$(runner_refused 'git status; env grep x f' 'rtk git status; env rtk grep x f')"
  # cat, head and tail land on rtk read behind the same prefixes, refused there already.
  check "#3639 a prefixed cat lands on rtk read, refused" "$(runner_refused 'FOO=1 cat c.txt' 'FOO=1 rtk read c.txt')"
  check "#3639 and a prefixed tail" "$(runner_refused 'sudo tail README.md' 'sudo rtk read README.md')"
fi
# rtk can print the list on one line too.
printf 'Config: /stub/config.toml\n\n[hooks]\nexclude_commands = ["rg", "grep"]\n' > "$TMPROOT/config"
check "#3639 a list printed on one line is read too" \
  "$(runner_refused 'FOO=1 grep x f' 'FOO=1 rtk grep x f')"
# The controls (L159). The list, not the word grep, is what refuses: with the installed list a
# rewrite to any other subcommand keeps its saving, and grep as an ARGUMENT is not a subcommand.
if [ "$shared_list_rc" -eq 0 ]; then
  installed_list_config
  check "#3639 the control: with the list installed, git status keeps its rewrite" "$(kept_as 'rtk git status')"
  # Not `rtk git log --grep`: the hook refuses `rtk git log` for #3469, so that control failed before
  # this fix for a reason of its own (seen in the red run of e853170). `ls` is refused by nothing.
  check "#3639 nor does grep as an argument of another subcommand refuse" "$(kept_as 'rtk ls grep')"
  check "#3639 nor a prefixed command rtk was not told to leave alone" "$(kept_as 'FOO=1 rtk ls -la')"
fi
# With rtk's list empty, as on an rtk with no config file, rtk grep stays the rewrite rtk chose,
# Dan's #1419 decision for a grep standing alone. So the refusal follows the one list, and taking
# grep off it gives the rewrite back.
rm -f "$TMPROOT/config"
check "#3639 the control: with rtk's list empty, the same rewrite is kept" \
  "$(kept_as 'FOO=1 rtk grep -h result a.txt b.txt c.txt')"
printf 'Config: /stub/config.toml\n\n[filters]\nexclude_commands = ["grep"]\n\n[hooks]\nexclude_commands = []\n' > "$TMPROOT/config"
check "#3639 and the same name under another table does not count as rtk's list" \
  "$(kept_as 'FOO=1 rtk grep x f')"
rm -f "$TMPROOT/config"

# End to end against the REAL rtk: a config holding the shared list, the measured shapes, through
# the real hook. The control proves this rtk still produces the shape, or the green measures nothing.
if ! command -v rtk >/dev/null 2>&1; then
  echo "note: rtk is not installed on this Mac, so the #3639 end to end check did not run."
elif [ "$shared_list_rc" -ne 0 ]; then
  : # said above, as an unmeasured part or a failure
else
  FX3639="$TMPROOT/fx3639"; mkdir -p "$FX3639/home"
  printf 'result: 1\n' > "$FX3639/a.txt"; printf 'result: 2\n' > "$FX3639/b.txt"; printf 'other\n' > "$FX3639/c.txt"
  # Where rtk reads its config is asked of rtk itself, as the sync does (L620).
  cfg3639="$(HOME="$FX3639/home" rtk config 2>/dev/null | awk 'NR == 1 && sub(/^Config: /, "") { print }')"
  if [ -z "$cfg3639" ]; then
    check "#3639 rtk says where its config lives" "rtk config printed no Config: line"
  else
    mkdir -p "$(dirname "$cfg3639")"
    { printf '[hooks]\nexclude_commands = ['
      printf '%s\n' "$SHARED_LIST" | sed 's/.*/"&"/' | paste -s -d, -
      printf ']\n'; } > "$cfg3639"
    ctl3639="$(HOME="$FX3639/home" rtk rewrite 'grep -h result a.txt b.txt c.txt' 2>/dev/null)"
    [ -z "$ctl3639" ] \
      && check "#3639 the control: the real rtk leaves a bare grep alone under the shared list" ok \
      || check "#3639 the control: the real rtk leaves a bare grep alone under the shared list" "it rewrote to [$ctl3639]"
    for cmd3639 in 'FOO=1 grep -h result a.txt b.txt c.txt' 'VAR=1 OTHER=2 grep -h result a.txt b.txt c.txt' \
                   'env grep -h result a.txt b.txt c.txt' 'env FOO=1 rg -h result a.txt b.txt c.txt' \
                   'sudo grep -h result a.txt b.txt c.txt'; do
      shape3639="$(HOME="$FX3639/home" rtk rewrite "$cmd3639" 2>/dev/null)"
      case "$shape3639" in
        *"rtk grep"*) ;;
        *) echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer rewrites [$cmd3639] to rtk grep (got [$shape3639]), so its check below proves less than it did." ;;
      esac
      payload "$cmd3639"
      sub3639="$(HOME="$FX3639/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
      [ -z "$sub3639" ] \
        && check "#3639 the real hook runs [$cmd3639] as written" ok \
        || check "#3639 the real hook runs [$cmd3639] as written" "it rewrote to [$sub3639]"
    done
    # And what runs then hands back the matches with grep's own exit code. sudo is never run here.
    out3639="$(cd "$FX3639" && HOME="$FX3639/home" bash -c 'FOO=1 grep -h result a.txt b.txt c.txt' 2>&1)"; rc3639=$?
    [ "$rc3639" -eq 0 ] && [ "$out3639" = "$(printf 'result: 1\nresult: 2')" ] \
      && check "#3639 the prefixed grep, run as written, prints the matches" ok \
      || check "#3639 the prefixed grep, run as written, prints the matches" "exit $rc3639: $out3639"
  fi
fi

# ---------------------------------------------------------------------------
# End to end against the REAL rtk for #1419: the issue's reproduction, through the real hook and
# the real rtk, RUN, with the downstream command required to see the raw matching lines.
#
# HOME points at an empty throwaway directory, so rtk reads no config.toml. That matters: a Mac
# whose rtk config lists grep under [hooks] exclude_commands never rewrites grep at all, and there
# this check would pass while measuring nothing. The control below proves rtk under this HOME does
# rewrite the piped grep and does mangle its output, so a green means the hook stopped it (L159).
# ---------------------------------------------------------------------------
if ! command -v rtk >/dev/null 2>&1; then
  echo "note: rtk is not installed on this Mac, so the #1419 end to end check did not run. Everything above used stubs."
else
  FX1419="$TMPROOT/fx1419"; mkdir -p "$FX1419/home"
  printf 'a|first|x\nb|later|y\nc|first|z\n' > "$FX1419/f"
  want1419="$(printf 'a|first|x\nc|first|z')"
  cmd1419='grep "|first|" f | cat'
  ctl1419="$(HOME="$FX1419/home" rtk rewrite "$cmd1419" 2>/dev/null)"
  ctl1419_out="$(cd "$FX1419" && HOME="$FX1419/home" bash -c "$ctl1419" 2>&1)"
  if [ -z "$ctl1419" ] || [ "$ctl1419_out" = "$want1419" ]; then
    echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer rewrites or mangles the #1419 piped grep (rewrite was [$ctl1419]), so the end to end check below proves less than it did."
  fi
  payload "$cmd1419"
  sub1419="$(HOME="$FX1419/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
  ran1419="${sub1419:-$cmd1419}"
  out1419="$(cd "$FX1419" && HOME="$FX1419/home" bash -c "$ran1419" 2>&1)"
  [ "$out1419" = "$want1419" ] \
    && check "#1419 a piped grep that actually runs hands the next command the raw matching lines" ok \
    || check "#1419 a piped grep that actually runs hands the next command the raw matching lines" "ran [$ran1419]: $out1419"
  # The control on the hook side: the same grep standing alone IS rewritten by the real rtk through
  # the real hook, so the green above is not a hook that has stopped talking to rtk.
  payload 'grep "|first|" f'
  sub1419b="$(HOME="$FX1419/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
  [ "$sub1419b" = 'rtk grep "|first|" f' ] \
    && check "#1419 and the same grep standing alone is still rewritten by the real rtk" ok \
    || check "#1419 and the same grep standing alone is still rewritten by the real rtk" "got [$sub1419b]"
fi

# ---------------------------------------------------------------------------
# End to end against the REAL rtk for #1408: the issue's shape, through the real hook, RUN, against
# a local bin that FAILS with exit 3. The program named must be the one that runs, and its failure
# must reach the caller. `--version` is the argument because npm swallows it: through `rtk npx` it
# printed npm's version and exited 0, the failure reading as a success.
#
# Same empty HOME as #1419, so no rtk config.toml can exclude npx and leave this measuring nothing.
# npm is held offline with its cache and logs in the throwaway directory: nothing here may reach
# the registry or write outside it (L2).
# ---------------------------------------------------------------------------
if ! command -v rtk >/dev/null 2>&1 || ! command -v npx >/dev/null 2>&1; then
  echo "note: rtk or npx is not installed on this Mac, so the #1408 end to end check did not run."
else
  FX1408="$TMPROOT/fx1408"; mkdir -p "$FX1408/home" "$FX1408/node_modules/.bin"
  printf '{"name":"fx1408","version":"1.0.0"}\n' > "$FX1408/package.json"
  printf '#!/bin/sh\necho "probe1408 ran with: $*"\nexit 3\n' > "$FX1408/node_modules/.bin/probe1408"
  chmod +x "$FX1408/node_modules/.bin/probe1408"
  npm1408() { # npm1408 <command>  -> runs it in the fixture, offline, with HOME emptied
    ( cd "$FX1408" && HOME="$FX1408/home" NPM_CONFIG_OFFLINE=true NPM_CONFIG_UPDATE_NOTIFIER=false \
        NPM_CONFIG_CACHE="$FX1408/npm-cache" bash -c "$1" ) 2>&1
  }
  cmd1408="until test -d .; do sleep 1; done; cd '$FX1408' && npx probe1408 --version"
  # The control: under this HOME rtk really does make the bad rewrite, and running it really does
  # lose the program and its exit code, so a green below means the hook stopped it (L159).
  ctl1408="$(HOME="$FX1408/home" rtk rewrite "$cmd1408" 2>/dev/null)"
  ctl1408_out="$(npm1408 "$ctl1408")"; ctl1408_rc=$?
  if [ -z "$ctl1408" ] || grep -q 'probe1408 ran' <<< "$ctl1408_out"; then
    echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer routes the #1408 npx elsewhere (rewrite was [$ctl1408], exit $ctl1408_rc), so the end to end check below proves less than it did."
  fi
  payload "$cmd1408"
  sub1408="$(HOME="$FX1408/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
  ran1408="${sub1408:-$cmd1408}"
  out1408e="$(npm1408 "$ran1408")"; rc1408=$?
  grep -q 'probe1408 ran with: --version' <<< "$out1408e" \
    && check "#1408 the npx that actually runs is the program the command named" ok \
    || check "#1408 the npx that actually runs is the program the command named" "ran [$ran1408]: $out1408e"
  [ "$rc1408" -eq 3 ] \
    && check "#1408 and its failure keeps its own non zero exit code" ok \
    || check "#1408 and its failure keeps its own non zero exit code" "ran [$ran1408], exited $rc1408: $out1408e"
  # The runner rule and the tsc refusal against the real rtk: each source IS rewritten by it to the
  # destination named (the control), and the hook passes it through.
  for pair1408e in 'npx prettier --check .|rtk prettier --check .' 'tsc --noEmit|rtk tsc --noEmit' 'pnpm tsc --noEmit|rtk tsc --noEmit'; do
    src1408e="${pair1408e%%|*}"; want1408e="${pair1408e#*|}"
    ctl1408e="$(HOME="$FX1408/home" rtk rewrite "$src1408e" 2>/dev/null)"
    [ "$ctl1408e" = "$want1408e" ] \
      || echo "note: this rtk now rewrites [$src1408e] to [$ctl1408e], so its check below proves less than it did."
    payload "$src1408e"
    sub1408e="$(HOME="$FX1408/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
    [ -z "$sub1408e" ] \
      && check "#1408 the real rtk's rewrite of [$src1408e] is refused" ok \
      || check "#1408 the real rtk's rewrite of [$src1408e] is refused" "got [$sub1408e]"
  done
  # The hook side control: prettier named with no runner is still rewritten by the real rtk.
  payload 'prettier --check .'
  sub1408b="$(HOME="$FX1408/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to)"
  [ "$sub1408b" = 'rtk prettier --check .' ] \
    && check "#1408 and prettier with no runner is still rewritten by the real rtk" ok \
    || check "#1408 and prettier with no runner is still rewritten by the real rtk" "got [$sub1408b]"
fi

# ---------------------------------------------------------------------------
# End to end against the REAL rtk for #1428: JSON and issue fields read directly, through the real
# hook, RUN, with the bytes that reach the reader compared against the source.
#
# Offline by construction. curl reads a file:// URL, which rtk 0.31.0 rewrites and condenses exactly
# as it does an http one (measured), and gh is a stub first on PATH that prints a fixed response,
# so `rtk gh` runs its real filter over known bytes and nothing reaches GitHub. The array holds 200
# items and its first carries a body over 2,000 characters, the two sizes the issue asked about.
# Same empty HOME as #1419, so no rtk config.toml can exclude curl or gh and leave this measuring
# nothing.
# ---------------------------------------------------------------------------
if ! command -v rtk >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
  echo "note: rtk or curl is not installed on this Mac, so the #1428 end to end check did not run."
else
  FX1428="$TMPROOT/fx1428"; mkdir -p "$FX1428/home" "$FX1428/bin"
  python3 - "$FX1428" <<'PY'
import json, sys
w = sys.argv[1]
body = "".join("line %d of a long issue body, with `code` | pipes and \"quotes\"\n" % i for i in range(60))
json.dump([{"number": i, "title": "item %d" % i, "body": body if i == 0 else "b"} for i in range(200)],
          open(w + "/arr.json", "w"))
json.dump({"number": 1, "title": "T", "body": body, "state": "OPEN", "author": {"login": "a"},
           "labels": [{"name": "priority-p1"}], "milestone": {"title": "Fixture milestone 1428"},
           "url": "https://example.invalid/1"}, open(w + "/issue.json", "w"))
PY
  printf '#!/bin/bash\ncase "$1" in api) cat "%s/arr.json" ;; issue) cat "%s/issue.json" ;; *) exit 1 ;; esac\n' \
    "$FX1428" "$FX1428" > "$FX1428/bin/gh"
  chmod +x "$FX1428/bin/gh"
  run1428() { # run1428 <command>  -> runs it in the fixture with the stub gh first and HOME emptied
    ( cd "$FX1428" && HOME="$FX1428/home" PATH="$FX1428/bin:$PATH" bash -c "$1" ) 2>/dev/null
  }
  hook1428() { # hook1428 <command>  -> what the real hook rewrote it to, empty when it passed through
    payload "$1"
    HOME="$FX1428/home" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to
  }

  # curl. The control: under this HOME rtk really does rewrite it and really does lose the JSON, so
  # a green means the hook stopped it (L159).
  cmd1428c="curl -s file://$FX1428/arr.json"
  ctl1428c="$(HOME="$FX1428/home" rtk rewrite "$cmd1428c" 2>/dev/null)"
  run1428 "$ctl1428c" > "$FX1428/ctl-curl.out"
  if [ -z "$ctl1428c" ] || cmp -s "$FX1428/ctl-curl.out" "$FX1428/arr.json"; then
    echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer condenses the #1428 curl (rewrite was [$ctl1428c]), so the end to end check below proves less than it did."
  fi
  sub1428c="$(hook1428 "$cmd1428c")"
  run1428 "${sub1428c:-$cmd1428c}" > "$FX1428/curl.out"
  cmp -s "$FX1428/curl.out" "$FX1428/arr.json" \
    && check "#1428 a curl that actually runs hands the reader the JSON byte for byte" ok \
    || check "#1428 a curl that actually runs hands the reader the JSON byte for byte" \
         "ran [${sub1428c:-$cmd1428c}]: $(head -c 200 "$FX1428/curl.out")"

  # gh api is KEPT, so this is the pin: the real rtk's filter, run over 200 items and a long body,
  # must give back exactly the bytes gh printed. A future rtk that starts condensing gh api fails
  # here rather than in a session that acts on the fields it dropped.
  sub1428a="$(hook1428 'gh api repos/o/r/issues')"
  [ "$sub1428a" = 'rtk gh api repos/o/r/issues' ] \
    && check "#1428 gh api is still rewritten by the real rtk" ok \
    || check "#1428 gh api is still rewritten by the real rtk" "got [$sub1428a]"
  run1428 "${sub1428a:-gh api repos/o/r/issues}" > "$FX1428/api.out"
  cmp -s "$FX1428/api.out" "$FX1428/arr.json" \
    && check "#1428 and the real rtk gh api hands back gh's JSON byte for byte" ok \
    || check "#1428 and the real rtk gh api hands back gh's JSON byte for byte" \
         "ran [$sub1428a]: $(head -c 200 "$FX1428/api.out")"

  # gh with --json is not rewritten by rtk at all today, and would be refused if it ever were.
  sub1428j="$(hook1428 'gh issue view 1 --json title,body,labels,milestone')"
  [ -z "$sub1428j" ] \
    && check "#1428 gh issue view --json runs as gh itself" ok \
    || check "#1428 gh issue view --json runs as gh itself" "got [$sub1428j]"

  # The human issue view. The control: rtk rewrites it and the milestone does not survive, because
  # rtk never asks gh for it. Through the hook the reader gets gh's own output, milestone included.
  ctl1428v="$(HOME="$FX1428/home" rtk rewrite 'gh issue view 1' 2>/dev/null)"
  if [ -z "$ctl1428v" ] || grep -q 'Fixture milestone 1428' <<< "$(run1428 "$ctl1428v")"; then
    echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer drops the #1428 milestone (rewrite was [$ctl1428v]), so the check below proves less than it did."
  fi
  sub1428v="$(hook1428 'gh issue view 1')"
  [ -z "$sub1428v" ] \
    && check "#1428 a human gh issue view is not rewritten by the real rtk through the hook" ok \
    || check "#1428 a human gh issue view is not rewritten by the real rtk through the hook" "got [$sub1428v]"
fi

# ---------------------------------------------------------------------------
# End to end against the REAL rtk for #1443: aws, wget and prisma, through the real hook, RUN, with
# what reaches the reader (and, for wget, what reaches the disk) compared against the plain command.
#
# Offline by construction: aws, wget and prisma are stubs first on PATH with fixed output, so rtk
# runs its real filter over known bytes and nothing reaches AWS or the network (L2). None of the
# three is installed on either Mac, which is why the stubs, and not the real tools, are the subject.
# Same empty HOME as #1419, so no rtk config.toml can exclude them and leave this measuring nothing.
# Each control shows the real rtk under this HOME still makes the bad rewrite, so a green means the
# hook stopped it (L159).
# ---------------------------------------------------------------------------
if ! command -v rtk >/dev/null 2>&1; then
  echo "note: rtk is not installed on this Mac, so the #1443 end to end check did not run."
else
  FX1443="$TMPROOT/fx1443"; mkdir -p "$FX1443/home" "$FX1443/bin" "$FX1443/run"
  python3 - "$FX1443" <<'PY'
import json, sys
w = sys.argv[1]
json.dump({"Contents": [{"Key": "reports/%03d.csv" % i, "Size": 1000 + i, "StorageClass": "STANDARD"}
                        for i in range(40)], "KeyCount": 40, "Name": "fixture-bucket"},
          open(w + "/list.json", "w"), indent=4)
open(w + "/body.txt", "w").write("line one of a downloaded file\n{\"k\": [1, 2, 3]}\n")
open(w + "/generate.txt", "w").write(
    "Prisma schema loaded from prisma/schema.prisma\n\n"
    "Generated Prisma Client (v5.10.2) to ./node_modules/@prisma/client in 81ms\n")
PY
  printf '#!/bin/sh\ncat "%s/list.json"\n' "$FX1443" > "$FX1443/bin/aws"
  printf '#!/bin/sh\ncat "%s/generate.txt"\n' "$FX1443" > "$FX1443/bin/prisma"
  # A wget that honours -O, the one behaviour the measurement turned on: -O - is the terminal, any
  # other -O names the file to write, and without one it writes body.txt.
  cat > "$FX1443/bin/wget" <<STUB
#!/bin/sh
out=body.txt
while [ \$# -gt 0 ]; do case "\$1" in -O) out="\$2"; shift ;; esac; shift; done
if [ "\$out" = - ]; then cat "$FX1443/body.txt"; else cp "$FX1443/body.txt" "\$out"; fi
STUB
  chmod +x "$FX1443/bin/aws" "$FX1443/bin/prisma" "$FX1443/bin/wget"
  run1443() { # run1443 <command>  -> runs it in a fresh run directory, stubs first, HOME emptied
    rm -rf "$FX1443/run"; mkdir -p "$FX1443/run"
    ( cd "$FX1443/run" && HOME="$FX1443/home" PATH="$FX1443/bin:$PATH" bash -c "$1" ) 2>/dev/null
  }
  hook1443() { # hook1443 <command>  -> what the real hook rewrote it to, empty when it passed through
    payload "$1"
    HOME="$FX1443/home" PATH="$FX1443/bin:$PATH" bash "$H" < "$TMPROOT/payload.json" 2>/dev/null | rewritten_to
  }
  for case1443 in 'aws s3api list-objects-v2 --bucket fixture-bucket|list.json' 'prisma generate|generate.txt' 'wget -O - http://127.0.0.1:9/f.txt|body.txt'; do
    cmd1443="${case1443%%|*}"; want1443="$FX1443/${case1443#*|}"
    ctl1443="$(HOME="$FX1443/home" rtk rewrite "$cmd1443" 2>/dev/null)"
    run1443 "$ctl1443" > "$FX1443/ctl.out"
    if [ -z "$ctl1443" ] || cmp -s "$FX1443/ctl.out" "$want1443"; then
      echo "note: this rtk ($(rtk --version 2>/dev/null)) no longer changes what [$cmd1443] prints (rewrite was [$ctl1443]), so the check below proves less than it did."
    fi
    sub1443="$(hook1443 "$cmd1443")"
    run1443 "${sub1443:-$cmd1443}" > "$FX1443/got.out"
    cmp -s "$FX1443/got.out" "$want1443" \
      && check "#1443 [$cmd1443] that actually runs hands the reader the tool's own bytes" ok \
      || check "#1443 [$cmd1443] that actually runs hands the reader the tool's own bytes" \
           "ran [${sub1443:-$cmd1443}]: $(head -c 200 "$FX1443/got.out")"
  done
  # wget asked to save a file. The control: the real rtk's rewrite never writes it. Through the hook
  # the file the command named is on disk with the downloaded bytes.
  cmd1443w='wget http://127.0.0.1:9/f.txt -O saved.txt'
  ctl1443w="$(HOME="$FX1443/home" rtk rewrite "$cmd1443w" 2>/dev/null)"
  run1443 "$ctl1443w" > /dev/null
  if [ -z "$ctl1443w" ] || [ -f "$FX1443/run/saved.txt" ]; then
    echo "note: this rtk ($(rtk --version 2>/dev/null)) now writes the file wget was asked for (rewrite was [$ctl1443w]), so the check below proves less than it did."
  fi
  sub1443w="$(hook1443 "$cmd1443w")"
  run1443 "${sub1443w:-$cmd1443w}" > /dev/null
  cmp -s "$FX1443/run/saved.txt" "$FX1443/body.txt" \
    && check "#1443 a wget asked to save a file really writes that file" ok \
    || check "#1443 a wget asked to save a file really writes that file" "ran [${sub1443w:-$cmd1443w}] and saved.txt is not the download"
fi

# ---- rtk's integrity baseline still describes the hook beside it (claude-config#259 follow-up) ----
# rtk keeps a sha256 of this hook in .rtk-hook.sha256 and REFUSES TO RUN AT ALL when the two
# disagree: no rewriting, no token saving, and a tamper banner on every command. #259 edited the
# hook deliberately, to stop test runs being routed through a summariser that reported
# "PASS (0) FAIL (3)" for a run with 4356 passes, and the baseline was left describing the version
# before that edit. Nothing here noticed; the first sign was the banner.
#
# So the pair is checked HERE, on every run, rather than only when rtk happens to be invoked. That
# is what makes re-baselining safe: the baseline is not a thing somebody remembers to update, it
# is a thing that goes red in the same suite as the hook it describes (L225: the invariant between
# two stored values is checked by something that reads the VALUES).
RTK_HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/rtk-rewrite.sh"
RTK_BASELINE="$(dirname "$RTK_HOOK")/.rtk-hook.sha256"
# The command that re-records the baseline, held ONCE because both the failure message above and
# the check below that RUNS it read this one string. Two independent spellings of the same command
# is exactly what shipped the defect covered below.
RTK_REBASELINE_CMD="shasum -a 256 rtk-rewrite.sh | awk '{print \$1 \"  rtk-rewrite.sh\"}' > .rtk-hook.sha256"
if [ ! -f "$RTK_BASELINE" ]; then
  # Absent is its own answer, not agreement. Without a baseline rtk warns and establishes one, so
  # this is a state worth naming rather than passing over (L98).
  check "the rtk integrity baseline is present" "no .rtk-hook.sha256 beside the hook, so nothing records what rtk expects"
else
  rtk_recorded="$(awk 'NR==1{print $1}' "$RTK_BASELINE" 2>/dev/null)"
  rtk_actual="$(shasum -a 256 "$RTK_HOOK" 2>/dev/null | awk '{print $1}')"
  # Both halves read, and both required to be non-empty: two empty strings agree perfectly, and a
  # comparison that passes by reading nothing is the failure this exists to catch (L98, L178).
  if [ -z "$rtk_recorded" ] || [ -z "$rtk_actual" ]; then
    check "the rtk integrity baseline and the hook can both be read" \
      "recorded=[$rtk_recorded] actual=[$rtk_actual]"
  elif [ "$rtk_recorded" = "$rtk_actual" ]; then
    check "the rtk integrity baseline matches the hook beside it" ok
  else
    check "the rtk integrity baseline matches the hook beside it" \
      "recorded $rtk_recorded but the hook hashes to $rtk_actual, so rtk will refuse to run at all and print a tampering banner on every command. If the hook change was deliberate, re-record it: $RTK_REBASELINE_CMD"
  fi
fi
# The comparison is watched saying NO before it is believed, against a hash built here, or a check
# that has only ever agreed is not yet a check (L1).
rtk_probe_bad="0000000000000000000000000000000000000000000000000000000000000000"
[ "$rtk_probe_bad" = "${rtk_actual:-x}" ] \
  && check "the baseline comparison would notice a hash that does not match" "it read a deliberately wrong hash as matching" \
  || check "the baseline comparison would notice a hash that does not match" ok

# ---- and the baseline is in the FORMAT rtk will actually accept (claude-config#319) ----
# rtk parses this file and refuses the whole run with "Invalid hash format in ... (expected
# 'hash  filename')" unless the hash and the name are separated by TWO spaces, which is what
# shasum itself emits. The check above reads only the FIRST FIELD with awk, so it agreed with a
# file rtk would not read at all: on 2026-09-05 the baseline was re-recorded from the remedy this
# very message names, that remedy wrote ONE space, the suite went green, and every real rtk
# command on the machine started answering "Invalid hash format" and exiting 1 (L63: a guard must
# assert the quantity it exists to protect, never a proxy for it).
#
# Two things are checked, and the second is the one that would have caught it. The committed file
# has to match the format, and the REMEDY this suite tells you to run has to PRODUCE that format,
# proved by running it. A worked example is how a rule actually travels, so an example that
# contradicts the rule teaches the inverse and is then defended with the rule's authority (L562).
rtk_baseline_ok() { # rtk_baseline_ok <line>  -> 0 when rtk would accept it
  # Matched in the shell rather than through `printf ... | grep -q`, because a short circuiting
  # consumer can SIGPIPE its producer under `pipefail` and report a failure that never happened
  # (L183). test-pipefail-shortcircuit.sh caught exactly that here, in this function, on the run
  # that added it.
  [[ "$1" =~ ^[0-9a-f]{64}\ \ rtk-rewrite\.sh$ ]]
}
# The predicate is watched REFUSING the exact malformation that shipped, or it is not yet a check
# (L1). One space is a valid shasum-looking line and the awk reader above accepts it happily.
rtk_bad_line="$(printf '%s rtk-rewrite.sh' "${rtk_actual:-0000000000000000000000000000000000000000000000000000000000000000}")"
rtk_baseline_ok "$rtk_bad_line" \
  && check "the format check refuses the single space form rtk rejects" "it accepted it" \
  || check "the format check refuses the single space form rtk rejects" ok
rtk_baseline_line="$(awk 'NR==1{print}' "$RTK_BASELINE" 2>/dev/null)"
rtk_baseline_ok "$rtk_baseline_line" \
  && check "the committed baseline is in the format rtk accepts" ok \
  || check "the committed baseline is in the format rtk accepts" \
     "rtk needs '<hash>  rtk-rewrite.sh' with two spaces and the file holds [$rtk_baseline_line], so rtk refuses to run at all. Re-record it: $RTK_REBASELINE_CMD"

# The loop closer: run the remedy, in a throwaway directory, against a copy of this same hook, and
# require what it writes to be BYTE FOR BYTE the committed baseline. That proves the remedy is
# correct and that the committed file is what the remedy would produce, from ONE derivation rather
# than two that have to stay in step (L70).
RTK_SANDBOX="$TMPROOT/rebaseline"
mkdir -p "$RTK_SANDBOX"
cp "$RTK_HOOK" "$RTK_SANDBOX/rtk-rewrite.sh"
( cd "$RTK_SANDBOX" && eval "$RTK_REBASELINE_CMD" ) >/dev/null 2>&1
rtk_remedy_line="$(awk 'NR==1{print}' "$RTK_SANDBOX/.rtk-hook.sha256" 2>/dev/null)"
rtk_baseline_ok "$rtk_remedy_line" \
  && check "the remedy this suite names writes a file rtk would accept" ok \
  || check "the remedy this suite names writes a file rtk would accept" \
     "running it produced [$rtk_remedy_line]"
[ -n "$rtk_remedy_line" ] && [ "$rtk_remedy_line" = "$rtk_baseline_line" ] \
  && check "and reproduces the committed baseline exactly" ok \
  || check "and reproduces the committed baseline exactly" \
     "remedy wrote [$rtk_remedy_line] but the file holds [$rtk_baseline_line]"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
