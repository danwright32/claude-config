#!/usr/bin/env bash
HOOK="$DIR/payload-write-gate.sh"
# Started from a git hook the suite inherits git's own variables, and a GIT_DIR there outranks
# the -C its fixture checkouts are made with: the init, commit and worktree add below would land
# in the repository the hook belongs to. So none of them is carried.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_NAMESPACE GIT_CONFIG_PARAMETERS \
  GIT_CONFIG_COUNT

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-text-forms: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-forms.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder $FIX_MADE resolved to nothing"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, as in the sibling suites: the development checkout and the one the daemon runs from.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/dev/tests" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/payload/hooks/x.sh"
: > "$FIX/dev/tests/a.sh"
: > "$FIX/elsewhere/a.txt"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
# It sleeps longer than this suite is allowed to run, and the last check says so if it ever goes.
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *) not_run "the fixture watcher process could not be started with a readable command line" ;;
esac

RC=0; OUT=""
unset CLAUDE_CODE_SESSION_ID
SID="11111111-aaaa-4bbb-8ccc-000000000001"
runbash(){ # runbash <command> [cwd, the development checkout when left out]
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "${2:-$FIX/dev}" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2', said: ${OUT:0:160}"; esac; }

# A command read from a heredoc of this suite, so its quotes need no escaping. @DEV@ stands for
# the development checkout and @ELSE@ for a folder outside every checkout.
cmd(){ CMD="$(cat)"; CMD="${CMD//@DEV@/$FIX/dev}"; CMD="${CMD//@ELSE@/$FIX/elsewhere}"; }
# The text of a Python script, read the same way.
body(){ BODY="$(cat)"; }
# The call on record: cat writes the script to a file outside every checkout, and python3 runs
# that file as the next command. $2 is what follows the file name on the python3 line.
PYF="$FIX/elsewhere/t3.py"
filed(){ printf 'cat > %s <<\x27PY\x27\n%s\nPY\npython3 %s%s' "$PYF" "$1" "$PYF" "${2:-}"; }

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "control a01: a redirect to the checkout's payload is refused"
runbash "echo x > $FIX/dev/tests/a.sh"
allowed "control a02: a redirect outside payload is let through"

body <<'PY'
p = 'tests/a.sh'
s = open(p).read()
new = """TC="$WORK/clash"
mkdir -p "$TC/payload/skills/a17"
"""
open(p, 'w').write(s + new)
PY
B10="$BODY"
body <<'PY'
import os
note = 'see "$RA/payload/x" in the suite'
open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write(note)
PY
MADE="$BODY"
NOTE='| `bash <head>/payload/hooks/lib/push-scope.sh` (3,166 lines) |'
RUNS='echo x > "$FIX/dev/payload/LESSONS.md"'
cmd <<'C'
sed -i '' 's#^src="$W/payload/hooks/t.sh"#src="$S8/trees/hd/payload/hooks/t.sh"#' @DEV@/tests/a.sh
C
A30="$CMD"

text_forms_result(){
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
}
