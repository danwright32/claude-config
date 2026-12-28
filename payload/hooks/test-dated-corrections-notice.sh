#!/usr/bin/env bash
# Tests for dated-corrections-notice.sh (claude-config#5334): at session start it notes which model
# the session runs on, and once a model has been in use on this Mac for two weeks with no re-test
# of the dated corrections finished since, it says the re-test is due, at most once a day.
#
# The hook is handed a state folder and a clock of this suite's own, which it reads only under
# HOOK_TESTS_RUNNING=1, so no case waits and none touches the real state.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/dated-corrections-notice.sh"
WORKDIR="$(mktemp -d)"
trap 'chmod -R u+rwx "$WORKDIR" 2>/dev/null; rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:600}')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  expected not to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-dated-corrections-notice: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

DAY=86400
T0=1800000000
STATE="$WORKDIR/state"
fresh(){ chmod -R u+rwx "$STATE" 2>/dev/null; rm -rf "$STATE"; STATE="$WORKDIR/state"; }
# start <model as JSON, or null> [transcript path]: a session start payload
start(){ python3 -c 'import json, sys; d = {"hook_event_name": "SessionStart", "source": "startup", "transcript_path": sys.argv[2]}; m = json.loads(sys.argv[1]); d.update({"model": m} if m is not None else {}); print(json.dumps(d))' "$1" "${2:-$WORKDIR/none/session.jsonl}"; }
# at <seconds> <payload> [extra env assignment]: sets out and rc
at(){ out="$(printf '%s' "$2" | env HOOK_TESTS_RUNNING=1 DATED_CORRECTIONS_STATE_DIR="$STATE" DATED_CORRECTIONS_NOW="$1" ${3:+"$3"} bash "$HOOK" 2>&1)"; rc=$?; }
M1='"claude-test-1"'; M2='"claude-test-2"'

# --- a model is noted the first time it is seen, and the re-test comes due two weeks on ------------
fresh
at "$T0" "$(start "$M1")"
check_eq "#5334 the first session on a model says nothing" "0|" "$rc|$out"
check_eq "#5334 and notes the second the model was first seen" "$T0" "$(cat "$STATE/seen/claude-test-1" 2>/dev/null)"
at "$((T0 + 13 * DAY))" "$(start "$M1")"
check_eq "#5334 thirteen days on it still says nothing" "0|" "$rc|$out"
check_eq "#5334 and a later session does not move the first second" "$T0" "$(cat "$STATE/seen/claude-test-1" 2>/dev/null)"
at "$((T0 + 14 * DAY))" "$(start "$M1")"
check_eq "#5334 fourteen days on it exits 0" "0" "$rc"
check "#5334 and says the re-test is due" "re-test" "$out"
check "#5334 naming the model" "claude-test-1" "$out"
check "#5334 and the command that runs it" "dated-corrections-retest.py" "$out"
check "#5334 and that it is run only when Dan asks" "only when he asks" "$out"
check_eq "#5334 the offer is recorded" "$((T0 + 14 * DAY))" "$(cat "$STATE/last-offered" 2>/dev/null)"
at "$((T0 + 14 * DAY + 3600))" "$(start "$M1")"
check_eq "#5334 an hour later it does not say so again" "0|" "$rc|$out"
at "$((T0 + 15 * DAY + 60))" "$(start "$M1")"
check "#5334 a day later, with no run finished, it says so again" "claude-test-1" "$out"

# --- a finished run settles it -----------------------------------------------------------------------
mkdir -p "$STATE/runs"; printf '%s\n' "$((T0 + 15 * DAY + 120))" > "$STATE/runs/claude-test-1"
at "$((T0 + 17 * DAY))" "$(start "$M1")"
check_eq "#5334 once a run has finished for the model it says nothing" "0|" "$rc|$out"

fresh
at "$T0" "$(start "$M1")"
mkdir -p "$STATE/runs"; printf '%s\n' "$((T0 + DAY))" > "$STATE/runs/claude-test-1"
at "$((T0 + 14 * DAY))" "$(start "$M1")"
check "#5334 a run finished before the model had two weeks of sessions does not settle it" "claude-test-1" "$out"

# --- a second model ----------------------------------------------------------------------------------
fresh
at "$T0" "$(start "$M1")"
mkdir -p "$STATE/runs"; printf '%s\n' "$((T0 + 15 * DAY))" > "$STATE/runs/claude-test-1"
at "$((T0 + 20 * DAY))" "$(start "$M2")"
check_eq "#5334 a new model's first session says nothing" "0|" "$rc|$out"
at "$((T0 + 34 * DAY))" "$(start "$M2")"
check "#5334 two weeks on, the re-test is due for the new model" "claude-test-2" "$out"
check_not "#5334 and the model already re-tested is not named" "claude-test-1" "$out"

# --- where the model is read from ----------------------------------------------------------------------
fresh
at "$T0" "$(start '{"id": "claude-test-3", "display_name": "Test 3"}')"
check_eq "#5334 a model handed over as an object is noted by its id" "$T0" "$(cat "$STATE/seen/claude-test-3" 2>/dev/null)"

# With no model in the payload, the newest earlier transcript beside this session's says which
# model sessions in this folder run on. A model named inside a tool call is not one.
fresh
mkdir -p "$WORKDIR/proj"
python3 - "$WORKDIR/proj/earlier.jsonl" <<'PY'
import json, sys
with open(sys.argv[1], "w") as f:
    f.write(json.dumps({"type": "user", "message": {"content": "hello"}}) + "\n")
    f.write(json.dumps({"type": "assistant", "message": {"model": "claude-test-4", "content": [
        {"type": "tool_use", "id": "a1", "name": "Agent", "input": {"model": "opus", "prompt": "x"}}]}}) + "\n")
    f.write(json.dumps({"type": "assistant", "message": {"model": "<synthetic>", "content": []}}) + "\n")
    f.write(json.dumps({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "a1", "content": "\"model\": \"not-this\""}]}}) + "\n")
PY
at "$T0" "$(start null "$WORKDIR/proj/new.jsonl")"
check_eq "#5334 with no model in the payload it is read from the newest earlier transcript beside this one" "$T0" "$(cat "$STATE/seen/claude-test-4" 2>/dev/null)"
check_eq "#5334 and nothing else is noted as a model" "claude-test-4" "$(ls "$STATE/seen" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"

fresh
at "$T0" "$(start null)"
check_eq "#5334 a session whose model cannot be told says nothing on the first day" "0|" "$rc|$out"
at "$((T0 + 6 * DAY))" "$(start null)"
check_eq "#5334 and nothing within a week" "0|" "$rc|$out"
at "$((T0 + 8 * DAY))" "$(start null)"
check "#5334 after a week in which no session's model could be told, it says so" "could not tell which model" "$out"
at "$((T0 + 8 * DAY + 60))" "$(start "$M1")"
check_eq "#5334 once a model is told again it stops saying so" "0|" "$rc|$out"
at "$((T0 + 9 * DAY))" "$(start null)"
check_eq "#5334 and one session that cannot tell, a day after one that could, says nothing" "0|" "$rc|$out"

fresh
at "$T0" "$(start '"../../outside"')"
check_eq "#5334 a model name that is not a plain name is not noted" "" "$(ls "$STATE/seen" 2>/dev/null)"
[ ! -e "$WORKDIR/outside" ] && ok || bad "#5334 a model name with a path in it wrote a file outside the state folder"

# --- when it says nothing ------------------------------------------------------------------------------
fresh
at "$T0" '{"hook_event_name": "PostToolUse", "tool_name": "Bash", "model": "claude-test-1"}'
check_eq "#5334 another event says nothing" "0|" "$rc|$out"
[ ! -e "$STATE" ] && ok || bad "#5334 another event made the state folder"
at "$T0" "$(start "$M1")" CLAUDE_DETACHED_RUN=1
check_eq "#5334 a detached run, with nobody to tell, says nothing" "0|" "$rc|$out"
[ ! -e "$STATE" ] && ok || bad "#5334 a detached run noted a model"
at "$T0" '{"hook_event_name": "SessionStart", "model": "claude-te'
check_eq "#5334 a payload cut short says nothing and exits 0" "0|" "$rc|$out"

# --- when it cannot tell -------------------------------------------------------------------------------
fresh
: > "$STATE"
at "$T0" "$(start "$M1")"
check_eq "#5334 a state folder that cannot be made exits 0" "0" "$rc"
check "#5334 and says so, naming it" "$STATE" "$out"
rm -f "$STATE"

fresh
at "$T0" "$(start "$M1")"
printf 'soon\n' > "$STATE/seen/claude-test-1"
at "$((T0 + 14 * DAY))" "$(start "$M1")"
check "#5334 a first second it cannot read is said, naming the file" "seen/claude-test-1" "$out"
check "#5334 and the re-test is not offered on it" "not offered" "$out"

fresh
at "$T0" "$(start "$M1")"
chmod 500 "$STATE"
if [ -w "$STATE" ]; then
  echo "SUITE-PART-UNMEASURED #5334 the offer that cannot be recorded: this suite runs as a user no folder is shut to (run as root?)"
else
  at "$((T0 + 14 * DAY))" "$(start "$M1")"
  check "#5334 an offer that cannot be recorded is not made, and says the folder cannot be written" "cannot be written" "$out"
  check_not "#5334 so it is not offered at every session start" "only when he asks" "$out"
fi
chmod 700 "$STATE"

# --- registered --------------------------------------------------------------------------------------
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
wired="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("SessionStart", []) for h in m["hooks"]
          if h.get("command", "").endswith("/hooks/dated-corrections-notice.sh")))' "${SETTINGS:-/dev/null}")"
check_eq "#5334 registered once as a SessionStart hook" "1" "$wired"
[ -f "$DIR/dated-corrections-retest.py" ] && ok || bad "#5334 the notice names dated-corrections-retest.py, which is not beside it"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
