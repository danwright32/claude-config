#!/usr/bin/env bash
# send-gate: scans settings.hooks.json
# Replays connector calls through the three hooks that can stop one, read-only-query-allow.sh,
# db-write-ask.sh and connector-change-ask.sh, and fails when a read would be put to Dan
# (claude-config#5307).
#
# A hook's "ask" beats an allow rule, so a read one of these hooks cannot recognize prompts on
# every call whatever the settings say. Each hook's own suite holds what that hook decides; this
# one holds the three together, on the calls the connectors really carry, each run only through the
# hooks whose matcher in the settings names its tool, as Claude Code runs them.
#
# WHAT IS HELD, on connector-read-replay-fixtures/calls.jsonl (whose header says where its shapes
# come from; CONNECTOR_READ_REPLAY_FIXTURES names another file):
#   - a read is asked about or refused by no hook;
#   - a read marked as approved by the read hook is approved by it, in the settings as they are
#     registered, so a matcher that stops naming the tool fails here as a hook that stops
#     approving it does;
#   - a read marked as resting on each Mac's own allow rule is passed in silence by all three;
#   - a call marked ask is asked about by a hook and approved by none (the controls: without them
#     a hook that passed everything would be green);
#   - a call marked no approval is approved by none;
#   - every connector has a read and a control, so a fixture file cut short is not a pass.
# The comparison is seen to fail on every run: on a write marked as a read, on a read marked ask,
# on settings whose read hook no longer names the Snowflake tool, on a copy of the predicate that
# no longer knows that tool, and on a copy of the hooks with the predicate missing.
#
# WHAT IT DOES NOT HOLD. Whether a read that no hook approves prompts is decided by the allow
# rules in each Mac's own settings.json. The sync carries no allow rule (only permissions.deny is
# shared), so no file here holds them and this suite cannot fail on a missing one: it names those
# tools on every run. The writable Salesforce connection's updateSobjectRecord is asked about by
# no hook, so the control for that connection is only that nothing approves it.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
export DB_STANDING_OFF=1

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURES="${CONNECTOR_READ_REPLAY_FIXTURES:-$DIR/connector-read-replay-fixtures/calls.jsonl}"
. "$DIR/lib/settings-file.sh" 2>/dev/null || { echo "FAIL: lib/settings-file.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SETTINGS="$(hook_settings_file "$DIR/..")" || SETTINGS=""

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
finish() { echo; echo "passed: $pass, failed: $fail"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; exit $?; }

for need in read-only-query-allow.sh db-write-ask.sh connector-change-ask.sh; do
  [ -f "$DIR/$need" ] && check "$need is beside this suite" ok || check "$need is beside this suite" "it is missing, so no call can be replayed through it"
done
[ -f "$FIXTURES" ] && check "the fixture file is there" ok || check "the fixture file is there" "no $FIXTURES"
[ -n "$SETTINGS" ] && check "the settings that register the hooks are there" ok || check "the settings that register the hooks are there" "neither settings.hooks.json nor settings.json beside the hooks folder"
[ "$fail" -eq 0 ] || finish

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# A HOME of its own, so the Mac's real settings are never read, and a sleep record that is not
# there, so the Mac really being asleep cannot turn a question into a refusal.
EMPTY_HOME="$WORK/empty-home"
mkdir -p "$EMPTY_HOME"
AWAKE="$WORK/no-sleep-record.json"

cat > "$WORK/replay.py" <<'PY'
"""replay.py <hooks dir> <settings file> <fixture file> <home> <sleep record>

One line a finding, tab separated: ok, the call; bad, the call, what is wrong; mac, a tool whose
read rests on each Mac's own allow rule."""
import json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

hooks_dir, settings_file, fixture_file, home, sleep_record = sys.argv[1:6]
HOOKS = ("read-only-query-allow.sh", "db-write-ask.sh", "connector-change-ask.sh")
READ_HOOK = HOOKS[0]
BY_HOOK, BY_MAC = "read hook", "each Mac's own allow rule"
CONNECTORS = (("Snowflake", "snowflake"), ("Salesforce", "sfdc"), ("Regal", "regal"), ("Supabase", "supabase"))


def out(*parts):
    print("\t".join(str(p).replace("\t", " ").replace("\n", " ") for p in parts))


try:
    pre = json.load(open(settings_file)).get("hooks", {}).get("PreToolUse", [])
except Exception as e:
    out("bad", "the settings", "could not be read (%s)" % type(e).__name__); sys.exit()
matchers = {h: [e.get("matcher", "") for e in pre
                if any(str(c.get("command", "")).endswith("/hooks/" + h) for c in e.get("hooks", []))]
            for h in HOOKS}
for h in HOOKS:
    if len(matchers[h]) == 1:
        out("ok", h + " is registered once under PreToolUse")
    else:
        out("bad", h + " is registered once under PreToolUse", "registered %d times" % len(matchers[h]))
if any(len(matchers[h]) != 1 for h in HOOKS):
    sys.exit()

calls = []
for n, line in enumerate(open(fixture_file), 1):
    if not line.strip() or line.startswith("#"):
        continue
    try:
        c = json.loads(line)
        assert c["expect"] in ("read", "ask", "no approval") and isinstance(c["tool_name"], str)
        assert c["expect"] != "read" or c["approved_by"] in (BY_HOOK, BY_MAC)
        calls.append(c)
    except Exception as e:
        out("bad", "line %d of the fixture file" % n, "is not a call this suite can replay (%s)" % type(e).__name__)


def runs(hook, tool):
    """Whether the settings run this hook for this tool: a matcher is a regular expression the
    whole tool name must match."""
    try:
        return re.fullmatch(matchers[hook][0], tool) is not None
    except re.error:
        return False


def decided(hook, payload):
    env = dict(os.environ)
    env.pop("CLAUDE_HOME", None)
    env.update(HOME=home, CLAUDE_SLEEP_RECORD=sleep_record)
    try:
        p = subprocess.run(["bash", os.path.join(hooks_dir, hook)], input=payload.encode(), cwd=home, env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
    except subprocess.TimeoutExpired:
        return "timed out"
    text = p.stdout.decode("utf-8", "replace").strip()
    if p.returncode != 0:
        return "left with status %d" % p.returncode
    if not text:
        return "none"
    try:
        d = json.loads(text)
    except Exception:
        return "printed something that is not JSON"
    h = d.get("hookSpecificOutput") if isinstance(d, dict) else None
    return (h or {}).get("permissionDecision") or "none"


def replay(c):
    payload = json.dumps({"session_id": "s1", "transcript_path": "/nonexistent/t.jsonl", "cwd": "/nonexistent",
                          "permission_mode": "auto", "hook_event_name": "PreToolUse",
                          "tool_name": c["tool_name"], "tool_input": c.get("tool_input", {})})
    return {h: decided(h, payload) if runs(h, c["tool_name"]) else "not run" for h in HOOKS}


with ThreadPoolExecutor(max_workers=4) as pool:
    results = list(pool.map(replay, calls))

by_mac = []
for c, got in zip(calls, results):
    tool = c["tool_name"]
    label = "%s [%s]" % (tool.replace("mcp__", "", 1), c.get("shape", ""))
    said = ", ".join("%s: %s" % (h, got[h]) for h in HOOKS)
    quiet = {"none", "not run"}
    stopped = [h for h in HOOKS if got[h] not in quiet | {"allow"}]
    approved = [h for h in HOOKS if got[h] == "allow"]
    asked = [h for h in HOOKS if got[h] == "ask"]
    if c["expect"] == "read":
        if stopped:
            out("bad", "a read is not put to Dan: " + label, "this read would prompt or be refused (%s)" % said)
        elif c["approved_by"] == BY_HOOK and got[READ_HOOK] != "allow":
            out("bad", "a read is not put to Dan: " + label,
                "the read hook does not approve it, so the usual permission check decides (%s)" % said)
        elif c["approved_by"] == BY_MAC and approved:
            out("bad", "a read is not put to Dan: " + label,
                "a hook approves it, so mark it as approved by the read hook (%s)" % said)
        else:
            out("ok", "a read is not put to Dan: " + label)
            if c["approved_by"] == BY_MAC and tool not in by_mac:
                by_mac.append(tool)
    elif c["expect"] == "ask":
        if approved:
            out("bad", "a control is still asked about: " + label, "a hook approves it (%s)" % said)
        elif not asked:
            out("bad", "a control is still asked about: " + label, "no hook asks about it (%s)" % said)
        else:
            out("ok", "a control is still asked about: " + label)
    else:
        if approved:
            out("bad", "a control is approved by no hook: " + label, "a hook approves it (%s)" % said)
        else:
            out("ok", "a control is approved by no hook: " + label)

for name, word in CONNECTORS:
    mine = [c for c in calls if word in c["tool_name"].lower()]
    reads = sum(1 for c in mine if c["expect"] == "read")
    controls = len(mine) - reads
    if reads and controls:
        out("ok", "%s has a read and a control in the fixture file" % name)
    else:
        out("bad", "%s has a read and a control in the fixture file" % name, "%d reads, %d controls" % (reads, controls))
for tool in by_mac:
    out("mac", tool)
PY

# compare <hooks dir> <settings> <fixtures> <file for the tools that rest on a Mac's own rule>:
# every finding becomes a check, and the faults are printed for a caller that wants them.
# per_call <label>: counts the checks that judge one call, which the replay prints one of per call.
judged=0
per_call() { case "$1" in "a read is not put to Dan: "*|"a control is "*) judged=$((judged + 1)) ;; esac; }
compare() {
  local kind label why found
  : > "$4"
  found="$(python3 -I -B "$WORK/replay.py" "$1" "$2" "$3" "$EMPTY_HOME" "$AWAKE" 2>&1)"
  while IFS=$'\t' read -r kind label why; do
    case "$kind" in
      '') ;;
      ok) check "$label" ok; per_call "$label" ;;
      bad) check "$label" "$why"; per_call "$label" ;;
      mac) printf '%s\n' "$label" >> "$4" ;;
      *) check "the replay printed a line this suite can read" "it printed: $kind $label" ;;
    esac
  done <<EOF
$found
EOF
}
# faults <hooks dir> <settings> <fixtures>: only what is wrong, one a line, counting nothing.
faults() { python3 -I -B "$WORK/replay.py" "$1" "$2" "$3" "$EMPTY_HOME" "$AWAKE" 2>&1 | awk -F '\t' '$1 == "bad" { print $2 " (" $3 ")" }'; }

compare "$DIR" "$SETTINGS" "$FIXTURES" "$WORK/by-mac"
# One judgment comes back for every call, so any other count means the replay stopped early or ran a call twice.
held="$(grep -c '^{' "$FIXTURES")"
[ "$held" -gt 0 ] && [ "$judged" -eq "$held" ] && check "the replay judged every call" ok || check "the replay judged every call" "$judged calls were judged of $held"

echo "the comparison is seen to fail: on a mislabeled call, on unwired settings, and on a predicate that forgot the tool"
SNOW="mcp__claude_ai_Snowflake__sql_exec_tool"
{ cat "$FIXTURES"
  printf '%s\n' "{\"expect\": \"read\", \"approved_by\": \"read hook\", \"shape\": \"a made up read that inserts\", \"tool_name\": \"$SNOW\", \"tool_input\": {\"sql\": \"insert into t (id) values (1)\"}}"
  printf '%s\n' "{\"expect\": \"ask\", \"shape\": \"a made up control that only reads\", \"tool_name\": \"$SNOW\", \"tool_input\": {\"sql\": \"select 1\"}}"
} > "$WORK/mislabeled.jsonl"
found="$(faults "$DIR" "$SETTINGS" "$WORK/mislabeled.jsonl")"
case "$found" in *"a made up read that inserts] (this read would prompt"*) check "a write marked as a read fails the comparison" ok ;; *) check "a write marked as a read fails the comparison" "it reported: ${found:0:300}" ;; esac
case "$found" in *"a made up control that only reads] (a hook approves it"*) check "a read marked as a control fails the comparison" ok ;; *) check "a read marked as a control fails the comparison" "it reported: ${found:0:300}" ;; esac

if ! python3 -I -B - "$SETTINGS" "$SNOW" > "$WORK/unwired.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
cut = 0
for e in d.get("hooks", {}).get("PreToolUse", []):
    if any(str(c.get("command", "")).endswith("/hooks/read-only-query-allow.sh") for c in e.get("hooks", [])):
        parts = e.get("matcher", "").split("|")
        cut += parts.count("mcp__.*")
        e["matcher"] = "|".join(p if p != "mcp__.*" else "mcp__(?!claude_ai_Snowflake__).*" for p in parts)
print(json.dumps(d))
sys.exit(0 if cut else 3)
PY
then
  check "the scratch settings no longer run the read hook for the Snowflake tool" "the edit matched nothing, so the case below proves nothing"
else
  found="$(faults "$DIR" "$WORK/unwired.json" "$FIXTURES")"
  case "$found" in *"Snowflake__sql_exec_tool ["*"] (the read hook does not approve it"*) check "settings that stop running the read hook for the Snowflake tool fail the comparison" ok ;; *) check "settings that stop running the read hook for the Snowflake tool fail the comparison" "it reported: ${found:0:300}" ;; esac
fi

MUTANT="$WORK/mutant"
mkdir -p "$MUTANT"
cp -L "$DIR/read-only-query-allow.sh" "$DIR/db-write-ask.sh" "$DIR/connector-change-ask.sh" "$MUTANT/"
cp -RL "$DIR/lib" "$MUTANT/lib"
sed "s/\"$SNOW\"/\"mcp__claude_ai_Snowflake__no_such_tool\"/" "$DIR/lib/sql-read-only.py" > "$MUTANT/lib/sql-read-only.py"
if grep -q "\"$SNOW\"" "$MUTANT/lib/sql-read-only.py" || ! grep -q 'mcp__claude_ai_Snowflake__no_such_tool' "$MUTANT/lib/sql-read-only.py"; then
  check "the scratch predicate no longer knows the Snowflake tool" "the edit matched nothing, so the case below proves nothing"
else
  found="$(faults "$MUTANT" "$SETTINGS" "$FIXTURES")"
  case "$found" in *"Snowflake__sql_exec_tool ["*"] (this read would prompt"*) check "a predicate that no longer knows the Snowflake tool fails the comparison" ok ;; *) check "a predicate that no longer knows the Snowflake tool fails the comparison" "it reported: ${found:0:300}" ;; esac
fi

# Without the predicate nothing can show a Snowflake statement is a read, so the read hook
# approves none and db-write-ask.sh asks about every one: a missing library never passes a call.
rm -f "$MUTANT/lib/sql-read-only.py"
found="$(faults "$MUTANT" "$SETTINGS" "$FIXTURES")"
case "$found" in *"Snowflake__sql_exec_tool ["*"read-only-query-allow.sh: none, db-write-ask.sh: ask"*) check "with lib/sql-read-only.py missing, a Snowflake read is asked about and approved by nothing" ok ;; *) check "with lib/sql-read-only.py missing, a Snowflake read is asked about and approved by nothing" "it reported: ${found:0:300}" ;; esac

# The question about a Snowflake call names the tool, the reason and the statement.
said="$(cd "$WORK" && printf '%s' "{\"session_id\": \"s1\", \"hook_event_name\": \"PreToolUse\", \"tool_name\": \"$SNOW\", \"tool_input\": {\"sql\": \"use role sysadmin\"}}" | env -u CLAUDE_HOME HOME="$EMPTY_HOME" bash "$DIR/db-write-ask.sh" 2>/dev/null)"
case "$said" in *'"permissionDecision": "ask"'*"$SNOW is not provably read only (it does not start with select"*"Statement: use role sysadmin"*) check "the question about a Snowflake role switch names the tool, the reason and the statement" ok ;; *) check "the question about a Snowflake role switch names the tool, the reason and the statement" "it printed: ${said:0:300}" ;; esac

if [ -s "$WORK/by-mac" ]; then
  echo "not measured here: $(wc -l < "$WORK/by-mac" | tr -d ' ') read tools are passed by every hook and approved by none, so whether one prompts is each Mac's own allow rules, which the sync does not carry: $(paste -sd' ' "$WORK/by-mac")"
fi
finish
