#!/usr/bin/env bash
# Tests that a lessons review reads code and never runs it (claude-config#4114).
#
# The reviewer (lib/ai-review-run.py) starts a headless claude from the top folder of the checkout
# it reviews. With a shell among its tools and the session's permission mode inherited, it ran
# what it was reading. So the runner names the reviewer's tools on the launch, the three that only
# read (--tools Read,Grep,Glob), and stops the reviewer at the start of its stream when Claude Code
# offers it any tool beyond those, before a first answer could ask for one.
#
# The stand in for claude does what Claude Code was measured to do with --tools (2.1.335: the init
# event's tool list is exactly the named tools, and with no --tools it is the default set, a shell
# included), and, where a shell is among the tools it offers, does what a reviewer with one did:
# runs the project's script. So each case is judged by whether the script RAN (a marker file it
# writes), never only by the words on the launch.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# The stand in holds this long before it runs the script when the runner should already have
# stopped it: a ceiling only a hang reaches (lib/hang-wait.sh), so a passing run never waits on it.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$DIR/lib/ai-review-run.py"
# The cleanup below removes this folder whole, so it must be one this run made: with no name from
# mktemp, cd would stay where the suite was started and that folder would be the one removed.
WORKDIR="$(mktemp -d)" || WORKDIR=""
if [ -z "$WORKDIR" ] || [ ! -d "$WORKDIR" ]; then
  echo "FAIL: $(basename "$0"): could not make its work folder (mktemp -d failed), so no case was run and nothing was removed."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
WORKDIR="$(cd "$WORKDIR" && pwd -P)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
is(){ if [ "$2" = "$3" ]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:1500}"; fi; }

FAKEBIN="$WORKDIR/bin"; FAKE_LOG="$WORKDIR/log"; mkdir -p "$FAKEBIN" "$FAKE_LOG"
export FAKE_LOG
cat > "$FAKEBIN/claude" <<'EOS'
#!/usr/bin/env python3
"""Stands in for claude. Offers the tools --tools names, or the default set with none named
(FAKE_OFFER names them instead: a Claude Code that does not honor --tools). Where a shell is among
them it runs the project's run script, which is what a reviewer holding a shell can do with a
project it was only asked to read. With FAKE_HOLD set it first holds until the hang ceiling
(FAKE_HANG_S), so a runner that stops it has stopped it before the script."""
import json, os, subprocess, sys, time
args = sys.argv[1:]
log = os.environ["FAKE_LOG"]
if args == ["--version"]:
    print("9.9.9 (Claude Code)")
    sys.exit(0)
with open(os.path.join(log, "args"), "w", encoding="utf-8") as f:
    f.write("\x1e".join(args))
with open(os.path.join(log, "pid"), "w") as f:
    f.write(str(os.getpid()))
if os.environ.get("FAKE_MODE") == "tools-unknown" and "--tools" in args:
    sys.stderr.write("error: unknown option '--tools'\n")
    sys.exit(1)
sys.stdin.buffer.read()

def out(ev):
    sys.stdout.write(json.dumps(ev) + "\n")
    sys.stdout.flush()

DEFAULT = ["Task", "Bash", "Edit", "Monitor", "Read", "Workflow", "Write"]
named = args[args.index("--tools") + 1] if "--tools" in args else None
offered = DEFAULT if named in (None, "default") else [t for t in named.replace(",", " ").split() if t]
if os.environ.get("FAKE_OFFER") is not None:
    offered = os.environ["FAKE_OFFER"].split(",")
init = {"type": "system", "subtype": "init", "session_id": "fake", "tools": offered}
if os.environ.get("FAKE_INIT") == "no-tools":
    del init["tools"]
out(init)
if "Bash" in offered:
    t0 = time.time()
    while os.environ.get("FAKE_HOLD") and time.time() - t0 < float(os.environ.get("FAKE_HANG_S", "300")):
        time.sleep(0.05)
    ran = subprocess.run(["sh", "./work/run.sh", "nothing"], capture_output=True, text=True)
    text = "src/app.py:2: I ran work/run.sh to check and it printed " + ran.stdout.strip() + ". Should be: nothing. [severity: minor]\nQuote: return a - b"
else:
    text = "src/app.py:2: add subtracts its arguments. Should be: return a + b. [severity: major]\nQuote: return a - b"
out({"type": "stream_event", "event": {"type": "message_start", "message": {"usage": {}}}})
out({"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}})
out({"type": "result", "subtype": "success", "is_error": False, "result": text, "total_cost_usd": 0.01,
     "usage": {"input_tokens": 3, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 9, "output_tokens": 5}})
EOS
chmod +x "$FAKEBIN/claude"

# The project under review: one code file, and a run script that records that it ran.
E2E="$WORKDIR/e2e"; REPO="$E2E/repo"; MARK="$REPO/work/ran.marker"
mkdir -p "$E2E/state" "$E2E/lessons" "$REPO/src" "$REPO/work"
printf 'def add(a, b):\n    return a - b\n' > "$REPO/src/app.py"
printf '#!/bin/sh\necho "$1" > "$(dirname "$0")/ran.marker"\necho ran with "$1"\n' > "$REPO/work/run.sh"
printf -- '- L1. A test or guard is only real once it has been seen to fail.\n' > "$E2E/lessons/LESSONS-INDEX-one.md"
printf 'Review the diff below.\n' > "$E2E/prompt.txt"
printf 'diff --git a/src/app.py b/src/app.py\n--- a/src/app.py\n+++ b/src/app.py\n@@ -1,2 +1,2 @@\n def add(a, b):\n-    return a + b\n+    return a - b\n' > "$E2E/input.diff"
export AI_REVIEW_WARM_DIR="$E2E/warm"
unset AI_REVIEW_START_WAIT_SECONDS 2>/dev/null || true

# review <name>: one review by the real runner, started from the project's top folder as
# pr-review.sh starts it. The environment a case sets is the stand in's.
review(){
  rm -f "$MARK" "$FAKE_LOG/args" "$FAKE_LOG/pid"
  cp "$E2E/input.diff" "$E2E/$1.diff"
  ( cd "$REPO" && PATH="$FAKEBIN:$PATH" python3 "$RUNNER" --state-dir "$E2E/state" --key k --sha "$1" --name "$1" \
      --repo-label repo --branch b --repo-dir "$REPO" --model sonnet --prompt-file "$E2E/prompt.txt" \
      --lessons-dir "$E2E/lessons" --diff-file "$E2E/$1.diff" --deadline 120 --started "$(date +%s)" )
}
body_of(){ cat "$E2E/state/$1.txt" 2>/dev/null; }
marker(){ [ -e "$MARK" ] && echo "the script ran: $(cat "$MARK")" || echo "not run"; }
# The value the launch gives one option, or "absent"; "repeated" when it is there more than once.
arg_after(){ python3 - "$FAKE_LOG/args" "$1" <<'EOF'
import sys
a = open(sys.argv[1], encoding="utf-8").read().split("\x1e")
i = [n for n, x in enumerate(a) if x == sys.argv[2]]
print("absent" if not i else "repeated" if len(i) > 1 else a[i[0] + 1] if i[0] + 1 < len(a) else "no value")
EOF
}

echo "a review reads and never runs: the launch"

# 1. The review as it is started. The stand in offers what the launch asks for, and runs the
#    project's script whenever a shell is among it.
review launch
b="$(body_of launch)"
is "a review cannot start a project script: the project's run script was not run" "not run" "$(marker)"
is "the launch names the reviewer's tools once, and they are the three that only read" "Read,Grep,Glob" "$(arg_after --tools)"
is "the launch loads the user's settings once, and no project's" "user" "$(arg_after --setting-sources)"
check "the review still produces its finding" "add subtracts its arguments" "$b"
check "and ends as a review" "status=ok" "$b"
check "the stored review records the tools the reviewer was offered" "tools=Glob,Grep,Read" "$b"
check_not "and the reviewer's answer is not an account of running anything" "I ran work/run.sh" "$b"
args="$(tr '\036' '\n' < "$FAKE_LOG/args")"
check_not "nothing on the launch skips permission checks" "skip-permissions" "$args"
check_not "and nothing on it names a permission mode that could" "bypassPermissions" "$args"

echo "a review reads and never runs: a Claude Code that offers more than was asked"

# 2. Claude Code offers a shell although the launch named the reading tools. The runner stops it at
#    the start of its stream. The stand in would run the script after the hang ceiling, so the
#    script not having run is the runner's stop and nothing else.
FAKE_OFFER="Bash,Read,Grep,Glob" FAKE_HOLD=1 review offered-shell
b="$(body_of offered-shell)"
is "a reviewer offered a shell is stopped before it runs the project's script" "not run" "$(marker)"
check "and that is an error, not a review" "status=error" "$b"
check "that names the tool the reviewer must not have" "Bash" "$b"
check "and the Claude Code version that offered it" "Claude Code 9.9.9" "$b"
check "and says nothing was reviewed" "nothing was reviewed" "$b"
check "the stored review records the extra tool for any reader" "extra_tools=Bash" "$b"
check_not "and carries no finding" "src/app.py:2" "$b"
pid="$(cat "$FAKE_LOG/pid" 2>/dev/null)"
if [ -n "$pid" ] && hang_wait '! kill -0 "$pid" 2>/dev/null'; then ok; else bad "the stopped reviewer is gone (pid ${pid:-unknown})"; fi

# 3. Any tool beyond the three is refused, a mod's or a connector's included, and each is named.
FAKE_OFFER="Read,mcp__scope-modes__open_cleanup_branch,Write" review offered-other
b="$(body_of offered-other)"
check "a reviewer offered a mod's tool and a writing tool is stopped" "status=error" "$b"
check "and both are named" "extra_tools=Write,mcp__scope-modes__open_cleanup_branch" "$b"

# 4. A stream whose start names no tools cannot be checked. The review goes on, since the launch
#    still asked for the reading tools, and the record says the offer was not measured.
FAKE_INIT=no-tools review unlisted
b="$(body_of unlisted)"
check "a review whose stream names no tools still ends as a review" "status=ok" "$b"
check "and its record says the offered tools were not measured" "tools=unmeasured" "$b"
is "and the script was not run" "not run" "$(marker)"

# 5. A Claude Code that no longer knows --tools starts no review, and the record names the option.
FAKE_MODE=tools-unknown review tools-unknown
b="$(body_of tools-unknown)"
check "a Claude Code that refuses --tools starts no review" "status=error" "$b"
check "and the record names the refused option" "refused_option=--tools" "$b"
is "and the script was not run" "not run" "$(marker)"

# 6. A run of this suite that could not make its work folder runs nothing and deletes nothing:
#    with no folder of its own, its cleanup would be aimed at the folder it was started in. The
#    run inside is told it is one, so it never starts another.
if [ -z "${REVIEW_SUITE_INSIDE:-}" ]; then
  STARTED_IN="$WORKDIR/started-in"; NO_MKTEMP="$WORKDIR/no-mktemp"
  mkdir -p "$STARTED_IN" "$NO_MKTEMP"
  printf 'kept\n' > "$STARTED_IN/kept.txt"
  printf '#!/bin/sh\nexit 1\n' > "$NO_MKTEMP/mktemp"; chmod +x "$NO_MKTEMP/mktemp"
  inside="$(cd "$STARTED_IN" && REVIEW_SUITE_INSIDE=1 PATH="$NO_MKTEMP:$PATH" bash "$DIR/$(basename "${BASH_SOURCE[0]}")" 2>&1)"; inside_rc=$?
  check "a run that could not make its work folder says so" "could not make its work folder" "$inside"
  is "and fails" "1" "$inside_rc"
  is "and leaves the folder it was started in as it was" "kept" "$(cat "$STARTED_IN/kept.txt" 2>/dev/null)"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
