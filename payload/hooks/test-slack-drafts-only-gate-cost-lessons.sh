#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/slack-drafts-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-harness.sh is missing, so there is no gate to run and no world to run it in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/slack-drafts-gate-cost-reads.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-reads.sh is missing, so what the cost cases judged cannot be read. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() { # run_raw <stdin text>
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_tool() { run_raw "$(payload "$1" "$2")"; }
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }

. "$DIR/lib/slack-drafts-gate-cost-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-harness.sh is missing, so the cost cases have no limits, no cost.py and no reference gate. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
echo "slack drafts only: a claude-sync line is judged in about the time it took at #2640 (claude-config#2784)"

limit_pair() { printf '%s/%s' "$(cost_limit "$1" Darwin 2>&1)" "$(cost_limit "$1" Linux 2>&1)"; }
limit_is() { if [ "$(limit_pair "$1")" = "$2" ]; then echo ok; else echo "$1 has $(limit_pair "$1") on Darwin/Linux, not $2"; fi; }
limit_tied() {
  local a b
  a="$(limit_pair "$1")"; b="$(limit_pair "$2")"
  case "$a" in
    [0-9]*/[0-9]*) if [ "$a" = "$b" ]; then echo ok; else echo "$1 has $a on Darwin/Linux, $2 $b"; fi ;;
    *) echo "$1 has no limit to compare: '$a'" ;;
  esac
}
limit_default() {
  local here mine
  here="$(cost_limit "$1" 2>&1)"; mine="$(cost_limit "$1" "$(uname -s)" 2>&1)"
  case "$here" in
    ''|*[!0-9]*) echo "with no platform it gave '$here', which is no number" ;;
    *) if [ "$here" = "$mine" ]; then echo ok; else echo "with no platform it gave $here, for $(uname -s) $mine"; fi ;;
  esac
}
check "one claude-sync lesson is held to 36 units on macOS and 46 on Linux (#3170)" "$(limit_is one-lesson 36/46)"
check "where the gate's seconds run out it is held to the one lesson limit on each platform (#3170)" \
  "$(limit_tied short-budget one-lesson)"
check "bash tests/test-claude-sync.sh is held to 67 units on macOS and, on Linux, to 17.8 percent over the line of 2.25 s and 53.5 units, read no faster than 0.0768 s a unit (#3406, #3863)" "$(limit_is suite-cold 67/line:1.178:2.25:53.5:0.0768)"
check "this tree's own copy of bash tests/test-claude-sync.sh is read against 74 units on macOS and, on Linux, 29.3 percent over the same line (#4870)" "$(limit_is suite-live 74/line:1.293:2.25:53.5:0.0768)"
check "a limit is worded for a check's name as its units, or as the line it follows (#3863)" \
  "$(got="$(limit_words 67 least) | $(limit_words line:1.178:2.25:53.5:0.0768 median)"; want="67 units of the yardstick's least sample | 17.8 percent of the line by the runner's speed, 2.25 s and 53.5 units of the yardstick's median sample,"; [ "$got" = "$want" ] && echo ok || echo "it worded them '$got'")"
unit_pair() { printf '%s/%s' "$(cost_unit "$1" Darwin 2>&1)" "$(cost_unit "$1" Linux 2>&1)"; }
unit_is() { if [ "$(unit_pair "$1")" = "$2" ]; then echo ok; else echo "$1 divides by the $(unit_pair "$1") sample on Darwin/Linux, not $2"; fi; }
check "bash tests/test-claude-sync.sh is divided by the least yardstick sample on macOS and the median on Linux (#3406)" "$(unit_is suite-cold least/median)"
check "this tree's own copy of it is divided as the cold case is (#4870)" "$(unit_is suite-live least/median)"
check "every other cost case is divided by the least yardstick sample on each platform (#3406)" \
  "$(for c in one-lesson short-budget own-suite own-suite-folder; do [ "$(unit_pair "$c")" = least/least ] || printf '%s divides by %s; ' "$c" "$(unit_pair "$c")"; done | sed 's/; $//' | grep . || echo ok)"
check "a cost case with no unit of its own is refused rather than given one (#3406)" \
  "$(if got="$(cost_unit no-such-case Linux 2>/dev/null)"; then echo "it was given '$got'"; else echo ok; fi)"
check "the line that starts test-slack-drafts-only-gate.sh and its cost suites is held to 17 units on macOS and 18 on Linux (#3255)" "$(limit_is own-suite 17/18)"
check "judged from the repository folder it is read against 75 units on each, failing no run (#4991)" "$(limit_is own-suite-folder 75/75)"
check "a cost case's limit, asked for with no platform, is this machine's (#3170)" \
  "$(limit_default one-lesson)"
check "a cost case with no limit of its own is refused rather than given one (#3170)" \
  "$(if got="$(cost_limit no-such-case Linux 2>/dev/null)"; then echo "it was given '$got'"; else echo ok; fi)"
reference_commit_is_whole() {
  local got
  got="$(cost_reference commit 2>&1)"
  case "$got" in
    ''|*[!0-9a-f]*) echo "it is '$got'" ;;
    *) if [ "${#got}" -eq 40 ]; then echo ok; else echo "it is '$got', ${#got} characters"; fi ;;
  esac
}
reference_tied() {
  local a b
  a="$(cost_reference "$1" 2>&1)"; b="$(cost_reference "$2" 2>&1)"
  case "$a" in
    [0-9]*) if [ "$a" = "$b" ]; then echo ok; else echo "$1 has $a, $2 $b"; fi ;;
    *) echo "$1 has no share to compare: '$a'" ;;
  esac
}
check "the reference gate the cold cost cases are held to is one commit, named in full (#4054)" "$(reference_commit_is_whole)"
check "one lesson may cost 16.5 percent over the reference gate, three lessons 13 and the cold line 11 (#4054)" \
  "$(got="$(cost_reference one-lesson 2>&1)/$(cost_reference three-lessons 2>&1)/$(cost_reference suite-cold 2>&1)"; [ "$got" = 16.5/13/11 ] && echo ok || echo "they are $got")"
check "where the gate's seconds run out it is held to one lesson's share over the reference gate (#4054)" "$(reference_tied short-budget one-lesson)"
check "a cost case with no share over the reference gate is refused rather than given one (#4054)" \
  "$(if got="$(cost_reference no-such-case 2>/dev/null)"; then echo "it was given '$got'"; else echo ok; fi)"
if [ -z "$CS" ]; then
  echo "SUITE-PART-UNMEASURED #2784: no claude-sync in this checkout or at ~/claude-config-sync, so the time to judge a claude-sync line was not measured"
else
  cat > "$T/work.py" <<'PY'
import importlib.util, os, re, sys
gate_path, cs = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("gate", gate_path)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
spec = importlib.util.spec_from_file_location("shell_words", os.path.join(os.path.dirname(gate_path), "lib", "shell-words.py"))
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
reads, rests = {}, {}
plain, plain_rest = sw.commands, sw.command_rest
def commands(s, cwd="", heredocs=None, parts=None, spans=None, comments=None, unsure=None):
    if heredocs is None and spans is None:
        reads[(s, cwd)] = reads.get((s, cwd), 0) + 1
    return plain(s, cwd, heredocs=heredocs, parts=parts, spans=spans, comments=comments, unsure=unsure)
def command_rest(text, passed=None):
    if passed is None:
        rests[text] = rests.get(text, 0) + 1
    return plain_rest(text, passed)
sw.commands, sw.command_rest = commands, command_rest
remember = getattr(gate, "remember_readings", None)
if remember is None:
    print("the gate has no remember_readings, so the reader reads each text afresh for every caller"); sys.exit()
remember(sw)
judge = gate.Judge(sw)
line = cs + " lesson L174; " + cs + " lesson L290"
if judge.line(line, "/", 0, line) is not None:
    print("two claude-sync lessons were refused"); sys.exit()
text = open(cs).read()
wrong = []
whole = sum(n for (s, _), n in reads.items() if s == text)
if whole != 1:
    wrong.append("claude-sync was read into commands %d times" % whole)
again = sorted(n for n in rests.values() if n > 1)
if again:
    wrong.append("one command's words were read %d times" % again[-1])
SH_BINDERS = (r"\b(?:read|for|select|local|declare|typeset|export|readonly|unset|getopts|mapfile|readarray|let)\b"
              r"[^\n;&|]*?(?<![\w$]){0}\b|\bprintf\b[^\n;&|]*?\s-v\s*['\"]?{0}\b|\$\{{{0}:?=")
def comment(t, at):
    s = t.rfind("\n", 0, at) + 1
    return t[s:at + 1].lstrip(" \t").startswith("#")
def before(name, t, allowed=0):
    if name not in t:
        return False
    n = re.escape(name)
    if sum(1 for m in re.finditer(r"(?<![\w$])" + n + r"(?:\[[^\]\n]*\])?\+?=", t)
           if not comment(t, m.start()) and not gate.sh_quoted_word_at(t, m.start())) > allowed:
        return True
    if any(not comment(t, m.start()) for m in re.finditer(r"\(\([^()]*(?<![\w$])" + n + r"\b", t)):
        return True
    pat, pos = re.compile(SH_BINDERS.format(n)), 0
    while True:
        m = pat.search(t, pos)
        if not m:
            return False
        w = m.group(0)
        if not comment(t, m.start()) and not re.match(r"(?:export|readonly)\b", w) and (
                w.startswith("$") or (gate.sh_command_at(t, t.rfind("\n", 0, m.start()) + 1, m.start())
                                      and not gate.sh_quoted_word_at(t, m.end() - len(name)))):
            return True
        pos = m.start() + 1
piece = text[200000:260000]
names = sorted(set(re.findall(r"\b[A-Za-z_]\w*\b", piece)))
edges = ["x=1", "\nx=1", "$x=1", "ax=1", "x[1]=a\n", "local\nx", "read -r a x", "export x", "export x=1",
         "(( y +\n x ))", "((a)) x", "echo ${x:=d}", "for x in a", "a; read x", "x", "local y x\nexport x",
         "printf -v x %s", "y=x=1", "x+=1", "x\n=1", "readonly x;x=2", "# read x", "  # x=1", "printf 'x %s'",
         'echo "now read x"', "IFS= read -r x", "if read x", "a # read x\nread x", "f() { local x; }",
         "local top='x=1'", "printf '%s' 'x=1'", "export 'x=1'", "trap 'x=1' EXIT", "echo \"x=1\"; x=2"]
told = {t: gate.Judge.sh_binds("x", t) for t in ("local top='x=1'", "printf '%s' 'x=1'", "export 'x=1'",
                                                 "trap 'x=1' EXIT", "local a 'x=1'", "echo 'it''s' x=1")}
if told != {"local top='x=1'": False, "printf '%s' 'x=1'": False, "export 'x=1'": True,
            "trap 'x=1' EXIT": True, "local a 'x=1'": True, "echo 'it''s' x=1": True}:
    wrong.append("a quoted NAME=value was read as %r" % told)
bad = []
for t in [piece] + edges:
    for name in (names if t is piece else ["x"]):
        for allowed in (0, 1):
            if gate.Judge.sh_binds(name, t, allowed) != before(name, t, allowed):
                bad.append((name, t if t is not piece else "claude-sync", allowed))
if bad:
    wrong.append("sh_binds answered differently from the patterns it had for %d cases, first %r" % (len(bad), bad[0]))
if len(names) < 500:
    wrong.append("only %d names were compared" % len(names))
print("; ".join(wrong) or "ok")
PY
  counted_work() {  # <the gate's Python file>: work.py's answer
    HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000 python3 -B "$T/work.py" "$1" "$CS" 2>&1
  }
  work="$(counted_work "$DIR/slack_drafts_only_gate.py")"
  check "claude-sync is read once in a run, and sh_binds answers as it did (#2784)" "$work"
  few="$T/few-seconds"
  mkdir -p "$few" && cp -RL "$DIR/lib" "$few/lib" \
    && sed 's/^BUDGET_SECONDS = 11$/BUDGET_SECONDS = 0.05/' "$DIR/slack_drafts_only_gate.py" > "$few/slack_drafts_only_gate.py"
  if grep -q '^BUDGET_SECONDS = 0\.05$' "$few/slack_drafts_only_gate.py" 2>/dev/null; then
    work="$(counted_work "$few/slack_drafts_only_gate.py" | tail -n 1)"
    check "the readings are counted on the step clock, so a gate with too few seconds to judge the line still counts them (#4054)" "${work:0:300}"
  else
    check "a copy of the gate with too few seconds is made for the count to be seen on (#4054)" "slack_drafts_only_gate.py has no line 'BUDGET_SECONDS = 11' to turn"
  fi

  one_limit="$(python3 -B - "$T/cost.py" <<'PY'
import sys
src = open(sys.argv[1]).read()
start, end = src.find("def unit_ceiling_at("), src.find("line = sys.argv[5] if sys.argv[4] == \"--line\"")
if start < 0 or end < start or "def ceiling_at(" not in src[start:end]:
    print("cost.py holds no unit_ceiling_at and ceiling_at before its --line reading, so the two could not be compared"); sys.exit()
off = []
for line in (None, (1.1, 2.0, 30.0, 0.08), (1.25, 0.5, 6.0, 0.2)):
    g = {"LINE": line, "fixed_ceiling": 66.0, "REF_HOOK": "", "REF_OVER": None, "ref_secs": []}
    exec(src[start:end], g)
    for unit in (0.01, 0.08, 0.095, 0.2, 1.5):
        if g["ceiling_at"](unit) != g["unit_ceiling_at"](unit):
            off.append("%s at a unit of %s s: held to %r, printed %r" % (line or "66 units", unit, g["ceiling_at"](unit), g["unit_ceiling_at"](unit)))
print("ok" if not off else "the limit a case falls back to with no reference gate and the figure printed as by the unit limit alone differ: " + "; ".join(off[:3]))
PY
)"
  check "with no reference gate a case is held to the very limit its records print as by the unit limit alone (#4054)" "$one_limit"
  if [ -n "$REPO" ]; then
    asked_dir="$(mktemp -d "$T/asked.XXXXXX")"; asked_ctl="$(mktemp -d "$T/asked-control.XXXXXX")"
    python3 -B -c 'import json, sys; r = sys.argv[1]; json.dump({"reads": [["isfile", [r + "/claude-sync"], ["ok", True]], ["listdir", [r + "/tests"], ["ok", []]], ["glob", [r + "/payload/hooks/*.sh"], ["ok", []]], ["read", ["/etc/hosts"], ["ok", "x"]], ["env", ["HOME"]]]}, open(sys.argv[2], "w"))' "$REPO" "$asked_dir/entry.json"
    python3 -B -c 'import json, sys; json.dump({"reads": [["realpath", [sys.argv[1] + "/claude-sync"], ["ok", sys.argv[1] + "/claude-sync"]]]}, open(sys.argv[2], "w"))' "$REPO" "$asked_ctl/entry.json"
    asked="$(reads_under "$asked_dir" "$REPO")"
    check "a judgement that only asks whether a checkout file is there, lists a checkout folder and matches a pattern in one is counted as asking about three checkout paths (#4870)" "$([ "$asked" = 3 ] && echo ok || echo "it counted '$asked'")"
    asked="$(reads_under "$asked_dir" "$REPO" count "$asked_ctl")/$(reads_under "$asked_dir" "$REPO" list "$asked_ctl")"
    check "a checkout path a control judgement also asked about is left out of that count, and the others are not (#4870)" "$([ "$asked" = "2/$(realpath "$REPO")/payload/hooks, $(realpath "$REPO")/tests" ] && echo ok || echo "it gave '$asked'")"
    asked_row="$(mktemp -d "$T/asked-row.XXXXXX")"; asked_none="$(mktemp -d "$T/asked-none.XXXXXX")"; mkdir -p "$asked_row/tree" "$asked_row/reference"
    python3 -B -c 'import json, sys; r, g = sys.argv[1], sys.argv[2]; json.dump({"reads": [["exists", [g + "/lib"], ["ok", True]], ["read", [r + "/claude-sync"], ["ok", "x"]]]}, open(sys.argv[3], "w"))' "$REPO" "$asked_row/gate" "$asked_row/tree/entry.json"
    python3 -B -c 'import json, sys; r = sys.argv[1]; json.dump({"reads": [["read", [r + "/tests/x.sh"], ["ok", "x"]]]}, open(sys.argv[2], "w"))' "$REPO" "$asked_row/reference/entry.json"
    python3 -B -c 'import json, sys; json.dump({"reads": [["read", ["/etc/hosts"], ["ok", "x"]]]}, open(sys.argv[1], "w"))' "$asked_none/entry.json"
    asked="$(reads_under "$asked_row" "$REPO" list "$asked_none" "$asked_row/gate")"
    check "over a folder of caches, only the judgements of the gate named are counted (#4932)" "$([ "$asked" = "$(realpath "$REPO")/claude-sync" ] && echo ok || echo "it gave '$asked'")"
  fi
  several="one-lesson"
  lesson_ceiling="$(cost_limit one-lesson)"
  ref_on one-lesson "$ref_tree/claude-sync lesson L174"
  one_cache="$(row_cache)"
  cost="$(SLACK_GATE_COST_LABEL=one-lesson SLACK_GATE_COST_SAMPLES=3 SLACK_GATE_CACHE_DIR="$one_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$lesson_cs" "$lesson_ceiling" L174 2>&1)"
  cost_case "one claude-sync lesson is judged within $(within one-lesson "$lesson_ceiling units of the yardstick") on $(uname -s) (#2784, #3170, #4054)" "$cost" "#4054"
  frozen_reads one-lesson "$(dirname "$one_cache")" "$DIR"
  ref_on three-lessons "$ref_tree/claude-sync lesson L174 ; $ref_tree/claude-sync lesson L290 ; $ref_tree/claude-sync lesson L656"
  three_cache="$(row_cache)"
  cost="$(SLACK_GATE_COST_LABEL=three-lessons SLACK_GATE_CACHE_DIR="$three_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$lesson_cs" 66 L174 L290 L656 2>&1)"
  cost_case "three claude-sync lessons in one line are judged within $(within three-lessons "66 units of the yardstick") (#2784, #4054)" "$cost" "#4054"
  frozen_reads three-lessons "$(dirname "$three_cache")" "$DIR"
  ref_off
  replay_ref() {  # <percent> <the changed list's lines after the checkout, or none, or @ and a list made by cost_changed_list> <the judgements, a JSON list> [<the checkout>]
    local d
    d="$(mktemp -d "$T/replay.XXXXXX")" && mkdir "$d/cache" || { echo "no folder to replay in"; return; }
    printf '%s\n' "$3" > "$d/judgements.json"
    case "$2" in
      none) ;;
      @*) cp "${2#@}" "$d/changed.txt" ;;
      *) printf '%s\n%s\n' "${4:-$(cd "$DIR/.." && pwd)}" "$2" | tr '\n' '\0' > "$d/changed.txt" ;;
    esac
    env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING -u SLACK_GATE_COST_SAMPLES -u SLACK_GATE_COST_ATTEMPTS \
      ${1:+SLACK_GATE_COST_OVER_REFERENCE="$1"} SLACK_GATE_COST_REFERENCE_HOOK="$HOOK" SLACK_GATE_COST_LABEL=replay-reference SLACK_GATE_COST_LOG="$d/cost.log" \
      SLACK_GATE_COST_REPLAY="$d/judgements.json" SLACK_GATE_CACHE_DIR="$d/cache" SLACK_GATE_COST_CHANGED="$([ "$2" = none ] || echo "$d/changed.txt")" \
      SLACK_GATE_COST_GATE_DIR="${replay_gate-$DIR}" \
      python3 -B "$T/cost.py" "${replay_hook-$HOOK}" "$CS" 66 L174 L290 L656 2>&1
    sed 's/^/logged: /' "$d/cost.log" 2>/dev/null
  }
  answers() {  # <the check's name> <a pattern its answer must match> <the answer>
    # shellcheck disable=SC2254
    case "$3" in
      $2) check "$1" ok ;;
      *) check "$1" "cost.py answered: ${3:0:700}" ;;
    esac
  }
  rr() { printf '{"seconds": %s, "reference": [%s], "reads": [%s], "said": ["qos: not raised: not macOS", "miss: no signing key", "stored"]}' "$1" "$2" "${3:-}"; }
  here_root="$(cd "$DIR/.." && pwd)"
  answers "replayed, three lessons 0.8 percent over the reference gate's least reading pass, held to a limit read from it (#4054)" \
    "ok"$'\n'"logged: replay-reference *ceiling 6.9, samples 6.2;*ceiling by the reference gate, 13 percent over its least of 2 readings, 6.100 and 6.140 s*by the unit limit alone, 66.0, inside*" \
    "$(replay_ref 13 none "[$(rr 6.151 "6.10, 6.14")]")"
  answers "replayed, run 47220272296's three readings fail where each is past 13 percent over the reference gate's least, and the answer names both (#4054)" \
    "judging it took at least 6.2 s of processor time, 6.2 units*past 6.0, in each of 3 samples (6.2, 6.2, 6.4)*13 percent over the 5.300 s the reference gate took at its least of 4 readings on this machine in this run (#4054)*" \
    "$(replay_ref 13 none "[$(rr 6.151 "5.30, 5.35"), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, one reading of the tree past the share and the next inside it pass, as one slow moment is not the cost (#4054)" \
    "ok"$'\n'"logged: replay-reference *samples 7.5, 6.2;*" \
    "$(replay_ref 13 none "[$(rr 7.5 "6.10, 6.12"), $(rr 6.151 6.11)]")"
  answers "replayed, one slow reading of the reference gate cannot pass a dearer tree: its least reading sets the limit (#4054)" \
    "judging it took at least 7.0 s*past 6.8, in each of 3 samples*over the 6.000 s the reference gate took*" \
    "$(replay_ref 13 none "[$(rr 7.0 "9.0, 6.0"), $(rr 7.0 6.0), $(rr 7.0 6.0)]")"
  answers "replayed, a reading past the share on a change that touches nothing the judgement read is not held against that change, and says what it read (#4054)" \
    "unmeasured: this change touches nothing this judgement read*2 files read, 2 paths changed against 0123abc*not held against this change*6.2 units against the limit of 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"README.md"$'\n'"docs/notes.md" "[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\", \"$here_root/tests/lib.sh\", [\"isdir\", \"$here_root\"], [\"isdir\", \"/\"]"), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, the same reading on a change under a folder the judgement asked the presence of, where git cannot say the folder stood before, fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"hooks/notes.md" "[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\", [\"isdir\", \"$here_root/hooks\"]"), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, the same reading on a change to a file the judgement read fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"README.md"$'\n'"claude-sync" "[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\", \"$here_root/tests/lib.sh\""), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, the same reading on a change inside a folder the judgement listed fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"tests/new-file.sh" "[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\", [\"listdir\", \"$here_root/tests\"]"), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, the same reading on a change to the gate's own code fails, whatever the judgement read (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"$(basename "$DIR")/lib/shell-words.py" "[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\""), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, the same reading where no judgement was kept to say what it read fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"README.md" "[$(rr 6.151 "5.30, 5.35"), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  answers "replayed, a reading inside the share on such a change is a pass, never an unmeasured part (#4054)" \
    "ok"$'\n'"logged: *" \
    "$(replay_ref 13 "0123abc"$'\n'"README.md" "[$(rr 6.151 "6.10, 6.14" "\"$here_root/claude-sync\"")]")"
  ref_tree_real="$ref_tree"
  check "this run prints the unmeasured line about the reference gate exactly when it has no reference tree (#4054)" \
    "$(said="$(grep -c '^SUITE-PART-UNMEASURED #4054: ' "$T/reference.out" || true)"; if { [ -n "$ref_tree" ] && [ "$said" = 0 ]; } || { [ -z "$ref_tree" ] && [ "$said" = 1 ]; }; then echo ok; else echo "the reference tree is '${ref_tree}' and $said such line(s) were printed"; fi)"
  reference_unpack 0123456789abcdef0123456789abcdef01234567 "$T/no-reference" "$REPO" "$(dirname "$CS")" > "$T/no-reference.out" 2>&1
  answers "where no checkout holds the reference commit, the run says so in an unmeasured line that names the limits judging in its place (#4054)" \
    "SUITE-PART-UNMEASURED #4054: *no checkout here holds commit 012345678*limit in units*" "$(cat "$T/no-reference.out")"
  check "where no checkout holds the reference commit there is no reference tree (#4054)" "$([ -z "$ref_tree" ] && echo ok || echo "the reference tree is $ref_tree")"
  if [ -n "$ref_tree_real" ]; then
    reference_unpack "$ref_commit" "$T/cost.py/no-folder-can-be-here" "$REPO" "$(dirname "$CS")" > "$T/no-unpack.out" 2>&1
    answers "where a checkout holds the reference commit and its tree cannot be unpacked, the run says that, in words of its own (#4054)" \
      "SUITE-PART-UNMEASURED #4054: *holds commit ${ref_commit:0:9}*could not be unpacked*limit in units*" "$(cat "$T/no-unpack.out")"
    check "where the reference tree cannot be unpacked there is no reference tree (#4054)" "$([ -z "$ref_tree" ] && echo ok || echo "the reference tree is $ref_tree")"
  fi
  ref_tree="$ref_tree_real"
  past="[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\""), $(rr 6.164 5.31), $(rr 6.354 5.33)]"
  answers "replayed, where the gate judged is a copy outside the checkout, a change to the gate's own code in the checkout fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_hook="$T/a-copy-of-the-gate/slack-drafts-only-gate.sh" replay_ref 13 "0123abc"$'\n'"$(basename "$DIR")/slack_drafts_only_gate.py" "$past")"
  answers "replayed, where the gate judged is a copy outside the checkout, a change under the gate's lib in the checkout fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_hook="$T/a-copy-of-the-gate/slack-drafts-only-gate.sh" replay_ref 13 "0123abc"$'\n'"$(basename "$DIR")/lib/judgement-cache.py" "$past")"
  answers "replayed, where the gate judged is a copy outside the checkout and the gate's folder is not named, the reading fails whatever changed (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_hook="$T/a-copy-of-the-gate/slack-drafts-only-gate.sh" replay_gate="" replay_ref 13 "0123abc"$'\n'"README.md" "$past")"
  answers "replayed, where the gate judged is a copy and its folder in the checkout is named, a change to neither is not held against that change (#4054)" \
    "unmeasured: this change touches nothing this judgement read*not held against this change*" \
    "$(replay_hook="$T/a-copy-of-the-gate/slack-drafts-only-gate.sh" replay_ref 13 "0123abc"$'\n'"README.md" "$past")"
  answers "replayed, the same reading on a new file matching a pattern the judgement asked, its wildcard partway through a folder's name, fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"tests/moved/new-file.sh" "[$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\", [\"glob\", \"$here_root/tests/mov*/*.sh\"]"), $(rr 6.164 5.31), $(rr 6.354 5.33)]")"
  asked_past() { printf '[%s, %s, %s]' "$(rr 6.151 "5.30, 5.35" "\"$here_root/claude-sync\", $1")" "$(rr 6.164 5.31)" "$(rr 6.354 5.33)"; }
  answers "replayed, the same reading where the judgement asked a question that names no one path, a module looked for in a list of folders, fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"tests/helper.py" "$(asked_past "[\"pathfinder\", [\"helper\", [\"$here_root/tests\"]]]")")"
  answers "replayed, the same reading where a question about a file names it by something that is no text fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"README.md" "$(asked_past "[\"isfile\", [7]]")")"
  answers "replayed, the same reading where the judgement read a path written from the directory it ran in, and does not say which directory that was, fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"tests/lib.sh" "$(asked_past "[\"read\", \"tests/lib.sh\"]")")"
  answers "replayed, the same reading on a change to a file the judgement read by a path written from the directory it ran in, which it names, fails (#4054)" \
    "judging it took at least 6.2 s*past 6.0*" \
    "$(replay_ref 13 "0123abc"$'\n'"tests/lib.sh" "$(asked_past "[\"getcwd\", [], [\"ok\", \"$here_root\"]], [\"read\", \"tests/lib.sh\"]")")"
  answers "replayed, a judgement that read a path written from the directory it ran in, which it names, and asked of the environment and of a user's home, is not held against a change elsewhere (#4054)" \
    "unmeasured: this change touches nothing this judgement read (2 files read, 1 paths changed against 0123abc)*not held against this change*" \
    "$(replay_ref 13 "0123abc"$'\n'"README.md" "$(asked_past "[\"getcwd\", [], [\"ok\", \"$here_root\"]], [\"read\", [\"<unknown>\"], [\"raise\", \"FileNotFoundError\", 2]], [\"env\", [\"HOME\"], [\"ok\", \"/srv/someone\"]], [\"home\", [\"\"], [\"ok\", \"/srv/someone\"]]")")"
  probe="$T/probe"
  pg() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$probe" -c user.name=probe -c user.email=probe@example.invalid -c commit.gpgsign=false "$@"; }
  probe_made=""
  if mkdir -p "$probe/tests" && pg init -q -b main >/dev/null 2>&1 && pg config core.fsmonitor false \
    && echo one > "$probe/tests/helper.sh" && echo kept > "$probe/keep.txt" && echo stays > "$probe/stay.txt" \
    && pg add tests/helper.sh keep.txt stay.txt && pg commit -q -m one \
    && probe_a="$(pg rev-parse HEAD)" \
    && mkdir -p "$probe/tests/moved" && pg mv tests/helper.sh tests/moved/helper2.sh && pg commit -q -m two \
    && probe_b="$(pg rev-parse HEAD)" \
    && echo more >> "$probe/keep.txt" && pg add keep.txt && pg commit -q -m three \
    && probe_c="$(pg rev-parse HEAD)" \
    && pg update-ref refs/remotes/origin/main "$probe_c" \
    && : > "$probe/tests/we\"ird.sh" && ln -s stay.txt "$probe/link.sh"; then
    probe_made=1
  fi
  if [ -n "$probe_made" ]; then
    probe_past() { printf '[%s, %s, %s]' "$(rr 6.151 "5.30, 5.35" "$1")" "$(rr 6.164 5.31)" "$(rr 6.354 5.33)"; }
    probe_listed="$(cost_changed_list "$probe" "$probe_a" "$T/probe-list.txt" && echo made)"
    check "the list of what a change touches is made for the made repository (#4054)" "$([ "$probe_listed" = made ] && echo ok || echo "cost_changed_list failed on $probe against $probe_a")"
    answers "a reading past its share on a change that renames away a file the judgement asked about fails: the list names the old path too (#4054)" \
      "judging it took at least 6.2 s*past 6.0*" \
      "$(replay_ref 13 "@$T/probe-list.txt" "$(probe_past "[\"isfile\", \"$probe/tests/helper.sh\"]")")"
    answers "a reading past its share on a change that adds a file whose name git prints in quotes, which the judgement read, fails (#4054)" \
      "judging it took at least 6.2 s*past 6.0*" \
      "$(replay_ref 13 "@$T/probe-list.txt" "$(probe_past "\"$probe/tests/we\\\"ird.sh\"")")"
    answers "a reading past its share on a change that adds a link the judgement read, to a file that stood before, fails (#4054)" \
      "judging it took at least 6.2 s*past 6.0*" \
      "$(replay_ref 13 "@$T/probe-list.txt" "$(probe_past "\"$probe/link.sh\"")")"
    answers "the same list on a judgement that asked about none of its paths is not held against that change (#4054)" \
      "unmeasured: this change touches nothing this judgement read*against ${probe_a:0:9})*not held against this change*" \
      "$(replay_ref 13 "@$T/probe-list.txt" "$(probe_past "\"$probe/stay.txt\"")")"
    answers "replayed, the same reading on a change under folders the judgement asked the presence and the listing of, which git says stood in the commit compared with, is not held against that change (#4054)" \
      "unmeasured: this change touches nothing this judgement read (1 files read, 1 paths changed against ${probe_a:0:9})*not held against this change*" \
      "$(replay_ref 13 "$probe_a"$'\n'"tests/a-made-note.md" "$(probe_past "\"$probe/stay.txt\", [\"isdir\", \"$probe/tests\"], [\"listdir\", \"$probe\"]")" "$probe")"
    answers "replayed, the same reading on a change under a folder the judgement asked the presence of, which git says did not stand in the commit compared with, fails (#4054)" \
      "judging it took at least 6.2 s*past 6.0*" \
      "$(replay_ref 13 "$probe_a"$'\n'"tests/moved/a-made-note.md" "$(probe_past "\"$probe/stay.txt\", [\"isdir\", \"$probe/tests/moved\"]")" "$probe")"
    printf '{"before": "%s", "after": "%s"}\n' "$probe_a" "$probe_c" > "$T/probe-push.json"
    printf '{"before": "%s", "after": "%s"}\n' "$probe_a" "$probe_b" > "$T/probe-push-other.json"
    printf '{"before": "0000000000000000000000000000000000000000", "after": "%s"}\n' "$probe_c" > "$T/probe-push-new.json"
    probe_side="$(pg commit-tree "$probe_a^{tree}" -p "$probe_a" -m side 2>/dev/null)"
    printf '{"before": "%s", "after": "%s"}\n' "$probe_side" "$probe_c" > "$T/probe-push-forced.json"
    printf '{"before": "0123456789abcdef0123456789abcdef01234567", "after": "%s"}\n' "$probe_c" > "$T/probe-push-gone.json"
    check "on main, a push of several commits is compared with the commit before the push, as its event names it (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME=push GITHUB_EVENT_PATH="$T/probe-push.json" cost_base_of "$probe")"; [ "$got" = "$probe_a" ] && echo ok || echo "compared with '${got:0:9}', and the push began after ${probe_a:0:9}")"
    check "on main, with no push event to say where the push began, there is no commit to compare with, so no list (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME="" GITHUB_EVENT_PATH="" cost_base_of "$probe")"; [ -z "$got" ] && echo ok || echo "compared with '${got:0:9}'")"
    check "on main, a push event for another commit than the one checked out gives no commit to compare with (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME=push GITHUB_EVENT_PATH="$T/probe-push-other.json" cost_base_of "$probe")"; [ -z "$got" ] && echo ok || echo "compared with '${got:0:9}'")"
    check "on main, a push event that names no commit before it gives no commit to compare with (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME=push GITHUB_EVENT_PATH="$T/probe-push-new.json" cost_base_of "$probe")"; [ -z "$got" ] && echo ok || echo "compared with '${got:0:9}'")"
    check "on main, an event of another kind than a push gives no commit to compare with (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME=workflow_dispatch GITHUB_EVENT_PATH="$T/probe-push.json" cost_base_of "$probe")"; [ -z "$got" ] && echo ok || echo "compared with '${got:0:9}'")"
    check "the made repository holds a commit beside main, which main does not descend from (#4054)" \
      "$(if [ "${#probe_side}" = 40 ] && pg cat-file -e "$probe_side^{commit}" 2>/dev/null && ! pg merge-base --is-ancestor "$probe_side" "$probe_c" 2>/dev/null; then echo ok; else echo "git made '${probe_side:0:9}' and main is at ${probe_c:0:9}"; fi)"
    check "on main, a forced push, whose event names a commit main no longer descends from, gives no commit to compare with (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME=push GITHUB_EVENT_PATH="$T/probe-push-forced.json" cost_base_of "$probe")"; [ -z "$got" ] && echo ok || echo "compared with '${got:0:9}', which main at ${probe_c:0:9} does not descend from")"
    check "on main, a push event that names a commit this checkout does not hold gives no commit to compare with (#4054)" \
      "$(got="$(GITHUB_EVENT_NAME=push GITHUB_EVENT_PATH="$T/probe-push-gone.json" cost_base_of "$probe")"; [ -z "$got" ] && echo ok || echo "compared with '${got:0:9}', which the made repository does not hold")"
    if echo four > "$probe/four.txt" && pg add four.txt && pg commit -q -m four; then
      check "a branch ahead of main is compared with the commit it left main at (#4054)" \
        "$(got="$(GITHUB_EVENT_NAME=push GITHUB_EVENT_PATH="$T/probe-push.json" cost_base_of "$probe")"; [ "$got" = "$probe_c" ] && echo ok || echo "compared with '${got:0:9}', and it left main at ${probe_c:0:9}")"
    else
      check "a fourth commit is made in the made repository (#4054)" "git could not commit in $probe"
    fi
  else
    check "a made repository for the list of what a change touches (#4054)" "git could not make one at $probe"
  fi
  mkdir -p "$T/planted" && awk 'BEGIN { for (i = 1; i <= 4000; i++) printf "printf \"%%s\\n\" line%d | tr a-z A-Z\n", i }' > "$T/planted/big.sh"
  planted_run() {  # <the changed path> [<the script judged, big.sh>] [<the checkout the path is in>] [<the gate judged>]: cost.py's answer
    printf '%s\0%s\0%s\0' "${3:-$T/planted}" "a made commit" "$1" > "$T/planted-changed.txt"
    SLACK_GATE_COST_REFERENCE_HOOK="$HOOK" SLACK_GATE_COST_REFERENCE_LINE=true SLACK_GATE_COST_OVER_REFERENCE=13 SLACK_GATE_COST_CHANGED="$T/planted-changed.txt" \
      SLACK_GATE_COST_GATE_DIR="$DIR" \
      SLACK_GATE_COST_LABEL=planted SLACK_GATE_COST_LOG="$T/cost-planted.log" SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cold.XXXXXX")" \
      env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "${4:-$HOOK}" "$CS" 66 --line "bash $T/planted/${2:-big.sh}" 2>&1
  }
  answers "a real judgement past its share, of a script this change touches, fails (#4054)" \
    "judging it took*the reference gate took*" "$(planted_run big.sh)"
  answers "the same judgement where the change touches another file is not held against it, by what the kept judgement says it read (#4054)" \
    "unmeasured: this change touches nothing this judgement read (* files read, 1 paths changed against a made co)*not held against this change*" "$(planted_run other.txt)"
  ln -s big.sh "$T/planted/link.sh"
  answers "a real judgement past its share, of a link this change adds to a script that stood before, fails (#4054)" \
    "judging it took*the reference gate took*" "$(planted_run link.sh link.sh)"
  mkdir -p "$T/copy-gate" && cp "$HOOK" "$DIR/slack_drafts_only_gate.py" "$T/copy-gate/" && cp -RL "$DIR/lib" "$T/copy-gate/lib"
  answers "a real judgement past its share by a copy of the gate, on a change to the gate's own code in the checkout, fails (#4054)" \
    "judging it took*the reference gate took*" "$(planted_run "$(basename "$DIR")/slack_drafts_only_gate.py" big.sh "$here_root" "$T/copy-gate/slack-drafts-only-gate.sh")"
  answers "replayed, a reference gate that refuses the line fails the case in words (#4054)" \
    "the reference gate refused the line (exit 2)*BLOCKED: no*so no limit could be read from it (#4054)*" \
    "$(replay_ref 13 none "[$(printf '{"seconds": 6.151, "reference": [{"exit": 2, "stderr": "BLOCKED: no"}], "said": ["miss: no signing key", "stored"]}')]")"
  answers "a case held to a reference gate with no share to hold it to is refused, never given one (#4054)" \
    "SLACK_GATE_COST_OVER_REFERENCE is *so no limit could be placed (#4054)*" \
    "$(replay_ref "" none "[$(rr 6.151 "6.10, 6.14")]")"
  base="$(sed -n 's/^one-lesson .*: \([0-9.]*\) (.*/\1/p' "$T/cost.log")"
  base="${base%%$'\n'*}"
  if [ -n "$base" ]; then
    over="$(awk -v b="$base" 'BEGIN { printf "%.1f", b * 1.25 }')"
    slow_cache="$(row_cache)"
    cost="$(SLACK_GATE_COST_REFERENCE_HOOK="$HOOK" SLACK_GATE_COST_OVER_REFERENCE="$(cost_reference one-lesson)" SLACK_GATE_COST_LABEL=slow-reader SLACK_GATE_COST_HELD_PAST=1 SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_CACHE_DIR="$slow_cache" HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000 python3 -B "$T/cost.py" "$slow/slack-drafts-only-gate.sh" "$lesson_cs" "$over" L174 2>&1)"
    case "$cost" in
      "judging it took"*"the reference gate took"*) planted=ok ;;
      *) planted="the slowed gate was not failed against the gate itself: ${cost:0:400}" ;;
    esac
    check "a gate whose reader is eleven times as slow fails against the gate itself as its reference, past $(cost_reference one-lesson) percent over it (#4054)" "$planted"
    frozen_reads slow-reader "$(dirname "$slow_cache")" "$slow"
    slow_units="$(sed -n 's/^slow-reader .*: \([0-9.]*\) (.*/\1/p' "$T/cost.log" | sed -n 1p)"
    cost="$(awk -v u="$slow_units" -v o="$over" 'BEGIN { if (u == "") print "no slow-reader line in the cost log"; else if (u + 0 > o + 0) print "ok"; else printf "the slowed gate read %s units, no dearer than %s, so the yardstick moved with the gate", u, o }')"
    check "a gate whose reader is eleven times as slow is measured as dearer, past $over against $base (#2918)" "$cost"
  else
    check "the one lesson cost check recorded its measurement in the cost log (#2918)" "$(cat "$T/cost.log" 2>&1)"
  fi
fi
cost_doctors="one-lesson"
. "$DIR/lib/slack-drafts-gate-cost-notes.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-notes.sh is missing, so this suite's cost readings cannot be printed or checked. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo
sdg_harness_result
