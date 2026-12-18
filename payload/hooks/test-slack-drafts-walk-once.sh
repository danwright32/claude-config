#!/usr/bin/env bash
# Tests that the Slack drafts gate walks a script's variables once for every directory the script
# is read from, and that doing so changes nothing it decides (claude-config#4328,
# lib/walk-once.py). A library sourced from two directories was walked once for each, every command
# of it read again; the first walk now serves both, where it never turned on the directory.
#
# A count and a comparison, never a time: a time measures the Mac's load. The gate's own code runs,
# through a copy that counts each walk by the file walked and can make the gate walk afresh every
# time, as it did. Each case is judged three ways: as shipped, walking afresh (the gate before), and
# with every walk given again also made afresh and compared (SLACK_GATE_WALK_CHECK). The three must
# give the same exit, the same words and the same count of steps. Nothing a case names is ever run.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/slack-drafts-only-gate.sh"
unset SLACK_GATE_UNWORKED_PATHS SLACK_GATE_CACHE_TRACE SLACK_GATE_TIME_LOG SLACK_GATE_WALK_CHECK

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no slack-drafts-only-gate.sh beside this suite at $DIR, so no Slack send is refused."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

# payload <command> <cwd>: one PreToolUse payload for a Bash call, in the measured shape.
payload() {
  python3 -c '
import json, sys
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": sys.argv[2],
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": "Bash",
                  "tool_input": {"command": sys.argv[1], "description": "d"},
                  "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2"
}

# The folder the cases are judged from, by its real path, as a checkout is.
S="$(cd "$T" && pwd -P)/src"
mkdir -p "$S/lib" "$S/sub" "$S/other"
printf '%s\n' '#!/bin/bash' 'echo ok' > "$S/ok.sh"
printf '%s\n' '#!/bin/bash' 'curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage' > "$S/posts.sh"

# The gate's own code, counting each walk of a script's variables by the name of the file walked,
# each walk given again, and each time the reader cuts a text into commands, by the text. With
# WALK_4328=afresh no walk is ever given again and every text is cut again for each directory,
# which is the gate as it was. The counts, and the steps the judgement took on the step clock, are
# written where COUNTS_4328 says once the verdict is printed.
mkdir -p "$T/counting"
cp "$HOOK" "$T/counting/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/counting/lib"
cat > "$T/counting/slack_drafts_only_gate.py" <<'PY'
import hashlib, importlib.util, json, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_4328"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
seen = {"walks": {}, "again": 0, "steps": None, "reads": {}}
afresh = os.environ.get("WALK_4328") == "afresh"
real_walk = gate.Judge.sh_walk
def sh_walk(self, s, cwd, script, cwd_known, depth):
    if not getattr(self, "walk_alone", 0):  # a check's own walk is no walk of the judgement's
        name = os.path.basename(script) if script else "-"
        seen["walks"][name] = seen["walks"].get(name, 0) + 1
    return real_walk(self, s, cwd, script, cwd_known, depth)
gate.Judge.sh_walk = sh_walk
real_again = getattr(gate.Judge, "walk_again", None)
if real_again is not None:
    def walk_again(self, kind, key, depth):
        got = None if afresh else real_again(self, kind, key, depth)
        seen["again"] += got is not None
        return got
    gate.Judge.walk_again = walk_again
real_remember = gate.remember_readings
def remember_readings(mod):
    cut = mod.commands
    def commands(s, cwd="", **asked):
        if not any(asked.get(k) is not None for k in ("heredocs", "spans", "comments")):
            name = hashlib.sha256(s.encode("utf-8", "surrogateescape")).hexdigest()
            seen["reads"][name] = seen["reads"].get(name, 0) + 1
        return cut(s, cwd, **asked)
    mod.commands = commands
    return real_remember(mod)
gate.remember_readings = remember_readings
once = getattr(gate, "WALK_ONCE", None)
if afresh and hasattr(once, "read_once"):
    once.read_once = lambda read: read
try:
    gate.main()
finally:
    if gate.JUDGE_CLOCK[0] is not None:
        clock, started = gate.JUDGE_CLOCK[0]
        seen["steps"] = clock() - started
    with open(os.environ["COUNTS_4328"], "w") as f:
        json.dump(seen, f)
PY
RC=0; OUT=""; ERR=""
# judge <way> <command> [cwd]: judged from S (or cwd) by the counting copy, on the step clock, from
# an empty cache of its own. way is shipped, afresh or check.
judge() {
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  rm -f "$T/counts.json"
  OUT="$(payload "$2" "${3:-$S}" | SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cache.XXXXXX")" HOOK_TESTS_RUNNING=1 \
    SLACK_GATE_TICK_BUDGET=1000000 WALK_4328="$1" SLACK_GATE_WALK_CHECK="$([ "$1" = check ] && echo 1)" \
    REAL_GATE_4328="$DIR/slack_drafts_only_gate.py" COUNTS_4328="$T/counts.json" bash "$T/counting/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
# counted walks <file name> | reads <file> | again | steps: from the last judged run; "none" where
# it left no counts, so a run that judged nothing is never read as a count of 0. reads is how many
# times the reader cut that file's text into commands.
counted() {
  python3 -c '
import hashlib, json, sys
try:
    got = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    print("none")
    sys.exit(0)
if sys.argv[2] == "walks":
    print(got["walks"].get(sys.argv[3], 0))
elif sys.argv[2] == "reads":
    print(got["reads"].get(hashlib.sha256(open(sys.argv[3], "rb").read()).hexdigest(), 0))
else:
    print(got[sys.argv[2]])
' "$T/counts.json" "$@"
}
refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:900}" ;; esac; }

# same <name> <command> [cwd]: the command judged the three ways gives one exit, one text and one
# count of steps. It leaves the shipped run's verdict in RC, OUT and ERR, its counts in WALKS_*.
same() {
  local rc out err steps
  judge afresh "$2" "${3:-}"; rc=$RC; out=$OUT; err=$ERR; steps="$(counted steps)"
  AFRESH_COUNTS="$(cat "$T/counts.json" 2>/dev/null)"
  judge check "$2" "${3:-}"
  if [ "$RC" = "$rc" ] && [ "$OUT" = "$out" ] && [ "$ERR" = "$err" ] && [ "$(counted steps)" = "$steps" ]; then
    check "$1: with each walk given again also made afresh and compared, the two never differ" ok
  else check "$1: with each walk given again also made afresh and compared, the two never differ" "exit $RC (afresh $rc), steps $(counted steps) (afresh $steps), stderr: ${ERR:0:400}"; fi
  judge shipped "$2" "${3:-}"
  if [ "$steps" != none ] && [ "$steps" != None ] && [ "$RC" = "$rc" ] && [ "$OUT" = "$out" ] && [ "$ERR" = "$err" ] && [ "$(counted steps)" = "$steps" ]; then
    check "$1: the same exit, words and steps as walking afresh every time" ok
  else check "$1: the same exit, words and steps as walking afresh every time" "exit $RC (afresh $rc), steps $(counted steps) (afresh $steps), stderr: ${ERR:0:300} (afresh: ${err:0:300})"; fi
}
afresh_reads() { printf '%s' "$AFRESH_COUNTS" | python3 -c 'import hashlib, json, sys; print(json.load(sys.stdin)["reads"].get(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest(), 0))' "$1" 2>/dev/null || echo none; }
afresh_walks() { printf '%s' "$AFRESH_COUNTS" | python3 -c 'import json, sys; print(json.load(sys.stdin)["walks"].get(sys.argv[1], 0))' "$1" 2>/dev/null || echo none; }

echo "slack drafts walk once: a script's variables are walked once for every directory it is read from (claude-config#4328)"

# A library that finds its own files from BASH_SOURCE, as the hooks' libraries do, sources a
# second one, and runs a script by a name it sets: one.sh a script that posts nothing, loud.sh one
# that posts. The gate reads the script run only where the library's walk gives the name.
library() { # library <file> <the script it runs>
  cat > "$S/lib/$1" <<EOF
ONE_DIR="\${BASH_SOURCE[0]%/*}"
. "\$ONE_DIR/two.sh"
RUNNER="\$ONE_DIR/../$2"
one_hello() { local greeting="hello"; echo "\$greeting from one"; }
bash "\$RUNNER"
EOF
}
library one.sh ok.sh
library loud.sh posts.sh
printf '%s\n' 'TWO_DIR="${BASH_SOURCE[0]%/*}"' 'bash "$TWO_DIR/../ok.sh"' > "$S/lib/two.sh"
# caller <file> <library>: a script that sources the library from the folder it starts in, moves
# to another folder, sources it again from there, and from a function, whose folder is wherever it
# is called from.
caller() {
  printf '%s\n' '#!/bin/bash' "HERE=$S" ". \"\$HERE/lib/$2\"" 'cd "$HERE/sub" || exit 1' ". \"\$HERE/lib/$2\"" \
    "again() { . \"\$HERE/lib/$2\"; }" 'again' > "$S/$1"
}

caller quiet.sh one.sh
same "#4328 a library sourced from two folders and a function, running a script that posts nothing" "bash quiet.sh"
allowed "#4328 that script passes"
before="$(afresh_walks one.sh)"
case "$before" in ''|none|0|1) check "#4328 the counting copy counted the library walked more than once where every walk is made afresh" "it counted '$before', so the case below would hold the gate to nothing" ;;
  *) check "#4328 the counting copy counted the library walked more than once where every walk is made afresh" ok ;; esac
if [ "$(counted walks one.sh)" = 1 ]; then check "#4328 the library is walked once, for every folder it is sourced from" ok
else check "#4328 the library is walked once, for every folder it is sourced from" "walked $(counted walks one.sh) times (afresh: $before)"; fi
if [ "$(counted walks two.sh)" = 1 ]; then check "#4328 and the library it sources is walked once" ok
else check "#4328 and the library it sources is walked once" "walked $(counted walks two.sh) times (afresh: $(afresh_walks two.sh))"; fi
case "$(counted again)" in ''|none|0) check "#4328 and the other walks of it were given again from the first" "given again: '$(counted again)'" ;;
  *) check "#4328 and the other walks of it were given again from the first" ok ;; esac

# The walk given again is the walk: the script the library runs is still found by the name the
# walk gives, and refused where it posts, in the second folder as in the first.
caller loud.sh loud.sh
same "#4328 the same library running a script that posts" "bash loud.sh"
refused "#4328 a library that runs a script that posts is refused"
says "#4328 and that refusal is the posting" "chat.postMessage"
printf '%s\n' '#!/bin/bash' "HERE=$S" '. "$HERE/lib/one.sh"' 'cd "$HERE/sub" || exit 1' '. "$HERE/lib/loud.sh"' > "$S/late.sh"
same "#4328 the quiet library, then the one that posts from the second folder" "bash late.sh"
refused "#4328 a library that posts, sourced from the second folder after one that does not, is refused"

# A library whose values turn on the folder it runs in is walked for each folder, as it was: what
# pwd prints names a different script in each. The caller moves by a folder written out, so the
# folder it is in stays certain (one named by a variable is not, which is the callers' above).
printf '%s\n' 'WHERE="$(pwd)"' 'bash "$WHERE/pick.sh"' > "$S/lib/where.sh"
printf '%s\n' '#!/bin/bash' "HERE=$S" '. "$HERE/lib/where.sh"' 'cd sub || exit 1' '. "$HERE/lib/where.sh"' > "$S/picks.sh"
cp "$S/ok.sh" "$S/pick.sh"; cp "$S/posts.sh" "$S/sub/pick.sh"
same "#4328 a library that reads its folder with pwd, the second folder's script posting" "bash picks.sh"
refused "#4328 a script named by pwd in the second folder is refused where the one there posts"
says "#4328 and that refusal is the posting" "chat.postMessage"
case "$(counted walks where.sh)" in ''|none|0|1) check "#4328 a library that reads its folder is walked for each folder" "walked '$(counted walks where.sh)' times" ;;
  *) check "#4328 a library that reads its folder is walked for each folder" ok ;; esac
cp "$S/ok.sh" "$S/sub/pick.sh"
same "#4328 the same library where neither folder's script posts" "bash picks.sh"
allowed "#4328 a script named by pwd passes where the one in each folder posts nothing"

# So is one that names a script by a relative path, which is a different file in each folder.
printf '%s\n' 'NEAR=near.sh' 'bash "./$NEAR"' > "$S/lib/rel.sh"
printf '%s\n' '#!/bin/bash' 'echo near' > "$S/near.sh"
cp "$S/posts.sh" "$S/sub/near.sh"
printf '%s\n' '#!/bin/bash' "HERE=$S" '. "$HERE/lib/rel.sh"' 'cd sub || exit 1' '. "$HERE/lib/rel.sh"' > "$S/rel-caller.sh"
same "#4328 a library that runs a script by a relative path" "bash rel-caller.sh"
refused "#4328 a script the library runs by a relative path from the second folder is refused where the one there posts"

# A file an earlier command of the call writes is read as what it is written from, so a walk kept
# before the file was there is not given again once it is.
printf '%s\n' 'MADE_DIR="${BASH_SOURCE[0]%/*}"' 'MADE_NAME=ok.sh' '[ ! -f "$MADE_DIR/flag.sh" ] || MADE_NAME=posts.sh' \
  'bash "$MADE_DIR/../$MADE_NAME"' > "$S/lib/made.sh"
printf '%s\n' '#!/bin/bash' "HERE=$S" '. "$HERE/lib/made.sh"' > "$S/made-caller.sh"
same "#4328 a library that tests for a file, read before and after an earlier command writes that file" "bash made-caller.sh && cp ok.sh lib/flag.sh && cd sub && bash ../made-caller.sh"
refused "#4328 a library that runs a script that posts once a file is there is refused where an earlier command writes that file"

# A text that sources itself finds nothing certain on the way back in, as it did.
printf '%s\n' 'LOOP_DIR="${BASH_SOURCE[0]%/*}"' 'bash "$LOOP_DIR/../ok.sh"' '[ -n "${LOOPED:-}" ] || { LOOPED=1; . "$LOOP_DIR/loop.sh"; }' > "$S/lib/loop.sh"
printf '%s\n' '#!/bin/bash' "HERE=$S" '. "$HERE/lib/loop.sh"' 'cd "$HERE/sub" || exit 1' '. "$HERE/lib/loop.sh"' > "$S/loop-caller.sh"
same "#4328 a library that sources itself, from two folders" "bash loop-caller.sh"

# Sourced files five deep, past where the gate stops following them, from two folders and again
# from the middle.
for n in 1 2 3 4 5; do
  printf '%s\n' "D$n=\"\${BASH_SOURCE[0]%/*}\"" "bash \"\$D$n/../ok.sh\"" "[ ! -f \"\$D$n/deep$((n + 1)).sh\" ] || . \"\$D$n/deep$((n + 1)).sh\"" > "$S/lib/deep$n.sh"
done
printf '%s\n' '#!/bin/bash' "HERE=$S" '. "$HERE/lib/deep1.sh"' 'cd "$HERE/sub" || exit 1' '. "$HERE/lib/deep1.sh"' '. "$HERE/lib/deep3.sh"' > "$S/deep-caller.sh"
same "#4328 libraries sourcing one another five deep, read from two folders and again from the middle" "bash deep-caller.sh"

# The same library read by two scripts of one call, from two folders, and typed.
same "#4328 two scripts of one call sourcing the library, the second from another folder" "bash quiet.sh && cd other && bash ../quiet.sh"
allowed "#4328 that call passes"
same "#4328 the library that posts sourced by a typed command, after the quiet one from another folder" "cd sub && . ../lib/one.sh && cd ../other && . ../lib/loud.sh"
refused "#4328 a typed command sourcing a library that runs a script that posts is refused"

# The reader cuts a text into commands once for every directory it is read from: a script run from
# two folders, each written out so that it is certain, is the same commands in each, only the
# folder each runs in differing. A cd inside it still moves from the folder it was run from.
printf '%s\n' '#!/bin/bash' 'echo one' 'cd lib || exit 1' 'bash ../pick.sh' 'cd - || exit 1' 'bash ./pick.sh' > "$S/twice.sh"
mkdir -p "$S/sub/lib"
cp "$S/twice.sh" "$S/sub/twice.sh"
cp "$S/ok.sh" "$S/pick.sh"; cp "$S/posts.sh" "$S/sub/pick.sh"
same "#4328 one script text run from two folders, the second folder's script posting" "bash twice.sh && cd sub && bash twice.sh"
refused "#4328 a script that runs another by a relative path is refused from the folder where that one posts"
says "#4328 and that refusal is the posting" "chat.postMessage"
before="$(afresh_reads "$S/twice.sh")"
case "$before" in ''|none|0|1) check "#4328 the counting copy counted the text cut into commands more than once where every reading is made afresh" "it counted '$before', so the case below would hold the gate to nothing" ;;
  *) check "#4328 the counting copy counted the text cut into commands more than once where every reading is made afresh" ok ;; esac
if [ "$(counted reads "$S/twice.sh")" = 1 ]; then check "#4328 the text is cut into commands once, for every folder it is read from" ok
else check "#4328 the text is cut into commands once, for every folder it is read from" "cut $(counted reads "$S/twice.sh") times (afresh: $before)"; fi
cp "$S/ok.sh" "$S/sub/pick.sh"
same "#4328 the same two runs where neither folder's script posts" "bash twice.sh && cd sub && bash twice.sh"
allowed "#4328 that call passes"

# A sourced file that comes to define a function evaluating its argument EARLIER than it did in
# the kept walk changes what the commands after it bind, though the walk ends knowing the same
# such functions. The library sets a name, sources a file (which sources a helper that an earlier
# command of the call writes), calls run_arg with an assignment to the name, sources the file
# that defines run_arg, then sources the script the name gives. Before the helper is there
# run_arg is not yet known to evaluate, so the name stays certain; once it is, the name is not,
# and the gate refuses a path it cannot work out.
printf '%s\n' 'run_arg() {' '  eval "$1"' '}' > "$S/lib/ev-def.sh"
cp "$S/lib/ev-def.sh" "$S/lib/ev-late.sh"
printf '%s\n' ". $S/lib/ev-helper.sh" > "$S/lib/ev-early.sh"
printf '%s\n' 'PICKED=ok.sh' ". $S/lib/ev-early.sh" 'run_arg "PICKED=posts.sh"' ". $S/lib/ev-late.sh" ". \"$S/\$PICKED\"" > "$S/lib/ev-lib.sh"
printf '%s\n' '#!/bin/bash' ". $S/lib/ev-lib.sh" > "$S/ev-run.sh"
same "#4328 a library whose evaluating function is defined after its call, read from two folders" "bash ev-run.sh && cd sub && bash ../ev-run.sh"
allowed "#4328 that library passes while the function is defined after the call"
case "$(counted again)" in ''|none|0) check "#4328 and its walk was given again for the second folder" "given again: '$(counted again)'" ;;
  *) check "#4328 and its walk was given again for the second folder" ok ;; esac
# The same two runs with the helper written between them. A kept walk found not to hold is walked
# afresh after the readings already made again, so the steps may only be more than walking afresh
# every time, never fewer, and the exit and the words are the same.
late="bash ev-run.sh && cp lib/ev-def.sh lib/ev-helper.sh && cd sub && bash ../ev-run.sh"
judge afresh "$late"; late_rc=$RC; late_err=$ERR; late_steps="$(counted steps)"; late_walks="$(counted walks ev-lib.sh)"
refused "#4328 walking afresh, a name a function evaluates over before the script it names is sourced is refused"
says "#4328 and that refusal is the name that is not certain" "PICKED"
judge shipped "$late"
if [ "$RC" = "$late_rc" ] && [ "$ERR" = "$late_err" ]; then check "#4328 as shipped, the same exit and words where the function comes to be defined earlier than in the kept walk" ok
else check "#4328 as shipped, the same exit and words where the function comes to be defined earlier than in the kept walk" "exit $RC (afresh $late_rc), stderr: ${ERR:0:300} (afresh: ${late_err:0:300})"; fi
shipped_steps="$(counted steps)"
if [ "$late_steps" != none ] && [ "$shipped_steps" != none ] && python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= float(sys.argv[2]) else 1)' "$shipped_steps" "$late_steps" 2>/dev/null; then
  check "#4328 and no fewer steps than walking afresh" ok
else check "#4328 and no fewer steps than walking afresh" "steps $shipped_steps (afresh $late_steps)"; fi
case "$late_walks" in ''|none|0|1) check "#4328 and the library is walked as many times as walking afresh" "walking afresh counted '$late_walks' walks, so this holds the gate to nothing" ;;
  *) if [ "$(counted walks ev-lib.sh)" = "$late_walks" ]; then check "#4328 and the library is walked as many times as walking afresh" ok
     else check "#4328 and the library is walked as many times as walking afresh" "walked $(counted walks ev-lib.sh) times (afresh $late_walks)"; fi ;;
esac
judge check "$late"
if [ "$RC" = "$late_rc" ] && [ "$ERR" = "$late_err" ] && [ "$(counted steps)" = "$shipped_steps" ]; then check "#4328 and with the check on, the same exit, words and steps as shipped" ok
else check "#4328 and with the check on, the same exit, words and steps as shipped" "exit $RC (afresh $late_rc), steps $(counted steps) (shipped $shipped_steps), stderr: ${ERR:0:400}"; fi

echo

echo "slack drafts walk once: a kept walk of a text is used again only under the same reading (#5387)"
# remember_readings keeps every_command's walk of each text. The reader writes a word cut by quoting
# plain outside as_typed() and leaves it as typed inside, so a walk kept outside is no answer inside:
# each must equal a fresh reader's walk asked the same way.
IFS= read -r -d '' typed_prog <<'PY' || true
import importlib.util, sys
sys.dont_write_bytecode = True
def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod
gate, sw, fresh = load(sys.argv[1], "gate"), load(sys.argv[2], "sw"), load(sys.argv[2], "fresh")
gate.remember_readings(sw)
text = "g\\it push origin $'main'"
outside = sw.every_command(text, "/tmp")
with sw.as_typed():
    inside = sw.every_command(text, "/tmp")
with fresh.as_typed():
    want_inside = fresh.every_command(text, "/tmp")
want_outside = fresh.every_command(text, "/tmp")
print("ok" if want_inside != want_outside else "a fresh reader walks the text alike either way, so this holds nothing")
print("ok" if outside == want_outside else "outside as_typed it gave %r" % [r[1] for r in outside])
print("ok" if inside == want_inside else "inside as_typed it gave %r, kept from outside, where a fresh reader gives %r"
      % ([r[1] for r in inside], [r[1] for r in want_inside]))
PY
typed_rows="$(python3 -B -c "$typed_prog" "$DIR/slack_drafts_only_gate.py" "$DIR/lib/shell-words.py" < /dev/null)"
{ read -r typed_control; read -r typed_out; read -r typed_in; } <<< "$typed_rows"
check "#5387 control: a fresh reader walks a word cut by quoting differently inside as_typed()" "${typed_control:-the probe printed nothing}"
check "#5387 the kept walk outside as_typed() is a fresh reader's" "${typed_out:-the probe printed nothing}"
check "#5387 inside as_typed() the walk is not the one kept outside it" "${typed_in:-the probe printed nothing}"

echo

echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
