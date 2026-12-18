#!/usr/bin/env bash
# The ledger of hard rules (claude-config#5333): every line of the global CLAUDE.md that holds a
# never word beside a backticked name is answered by a row of lib/command-rules-ledger.tsv saying
# what holds it: a rule of check-command-rules.sh, another hook or mod, or a written reason why it
# stays prose. A rule that lives only in a prompt is a hope (L27), and a new one is easiest to
# leave that way by accident, so this suite fails on the next such line that has no row.
#
# The lines it asks about: one of never, always, do not, don't, must not (any case of their first
# letter) or NOT in capitals, and a name between backticks. That is wider than "a rule a command
# can break", on purpose: a row is one line to write, and a narrower test would decide by itself
# which rules need no answer.
#
# What fails:
#   - a line of the rules with no row answering to it
#   - a row of kind hook or prose whose key no line holds (the line went, so the row goes), or
#     whose key more than one line holds
#   - a row of kind rule naming a rule the judge's table does not hold, and a rule of the table
#     that no row names. A rule's row may outlive its line: the line can go once the check holds.
#   - a row of kind hook naming a file that is not there, or a hook no settings entry registers
#   - a row of kind prose with no reason
#
# The checker is run first on a small set of rules written here, clean and then with each fault
# planted, so every refusal above has been seen (L1), then on the real files.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LEDGER="$DIR/lib/command-rules-ledger.tsv"
JUDGE="$DIR/command_rules_gate.py"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:400}')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-command-rules-ledger: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

# The checker: <rules file> <ledger> <config root> <settings file> <file of the judge's rule names>.
# It prints one fault a line and then "LINES n ROWS m", and exits 1 when there is a fault.
cat > "$WORKDIR/checker.py" <<'PY'
import json, os, re, sys

rules_path, ledger_path, root, settings_path, names_path = sys.argv[1:6]
WORD = re.compile(r"\b(?:[Nn]ever|NEVER|NOT|[Dd]o not|[Dd]on't|[Mm]ust not|[Aa]lways|ALWAYS)\b")
TICK = re.compile(r"`[^`]+`")
KINDS = ("rule", "hook", "prose")
NO_REASON = {"", "-", "none", "n/a", "na", "todo", "tbd"}
faults = []


def lines_of(path, what):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().split("\n")
    except OSError as exc:
        faults.append("%s, %s, could not be read: %s" % (path, what, exc))
        return []


rule_lines = [(n, line) for n, line in enumerate(lines_of(rules_path, "the rules"), 1)
              if WORD.search(line) and TICK.search(line)]
names = [w for w in lines_of(names_path, "the judge's list of its rules") if w.strip()]
try:
    registered = json.dumps(json.load(open(settings_path, encoding="utf-8")).get("hooks", {}))
except (OSError, ValueError) as exc:
    faults.append("%s, the settings that register the hooks, could not be read: %s" % (settings_path, exc))
    registered = ""

rows = []
for at, line in enumerate(lines_of(ledger_path, "the ledger"), 1):
    if not line.strip() or line.startswith("#"):
        continue
    cells = line.split("\t")
    if len(cells) != 4:
        faults.append("ledger line %d has %d columns where four are needed (kind, key, holder, reason), a tab "
                      "between each" % (at, len(cells)))
        continue
    rows.append(dict(zip(("kind", "key", "holder", "reason"), (c.strip() for c in cells)), at=at))

for row in rows:
    where = "ledger line %d (%s)" % (row["at"], row["key"][:60] or "a row with no key")
    answers = [n for n, line in rule_lines if row["key"] and row["key"] in line]
    row["answers"] = answers
    if row["kind"] not in KINDS:
        faults.append("%s has the kind %r: write rule, hook or prose" % (where, row["kind"]))
        continue
    if not row["key"]:
        faults.append("ledger line %d has no key, the words that find its line in the rules" % row["at"])
        continue
    if len(answers) > 1:
        faults.append("%s answers to %d lines of the rules (%s): make the key words only one line holds"
                      % (where, len(answers), ", ".join(str(n) for n in answers)))
    if row["kind"] == "rule":
        if row["holder"] not in names:
            faults.append("%s names the rule %r, which the table of command_rules_gate.py does not hold (it "
                          "holds: %s)" % (where, row["holder"], ", ".join(names) or "none"))
        continue
    if not answers:
        faults.append("%s answers to no line of the rules: the line went or was reworded, so take the row out "
                      "or give it the new words" % where)
    if row["kind"] == "hook":
        path = os.path.join(root, row["holder"])
        if not row["holder"] or row["holder"] == "-" or not os.path.exists(path):
            faults.append("%s names the holder %r, and no such file or folder is under %s"
                          % (where, row["holder"], root))
        elif row["holder"].startswith("hooks/") and row["holder"].endswith(".sh") \
                and ("/" + row["holder"]) not in registered:
            faults.append("%s names %s, which no entry of %s registers, so it holds nothing"
                          % (where, row["holder"], settings_path))
    elif row["reason"].lower() in NO_REASON:
        faults.append("%s is kind prose and gives no reason: say why a command's words cannot show the breach, "
                      "or why nothing is gained by refusing it" % where)

for n, line in rule_lines:
    if not any(n in row.get("answers", ()) for row in rows):
        faults.append("line %d of the rules holds a never word beside a backticked name and no row of the ledger "
                      "answers to it: add a row to lib/command-rules-ledger.tsv saying which check holds it "
                      "(rule or hook), or why it stays prose. The line: %s" % (n, line.strip()[:140]))
for name in names:
    if not any(row["kind"] == "rule" and row["holder"] == name for row in rows):
        faults.append("the rule %s of command_rules_gate.py is named by no row of the ledger: add a row of kind "
                      "rule with the words of the line it holds" % name)

for fault in faults:
    print(fault)
print("LINES %d ROWS %d" % (len(rule_lines), len(rows)))
sys.exit(1 if faults else 0)
PY
ask(){ # ask <rules> <ledger> <root> <settings> <names>: sets out and rc
  out="$(python3 "$WORKDIR/checker.py" "$@" 2>&1)"; rc=$?
}

# ---------------------------------------------------------------------------
echo "the checker, on rules written here"
FX="$WORKDIR/fx"; mkdir -p "$FX/hooks" "$FX/mods/held-mod"
: > "$FX/hooks/held-gate.sh"; : > "$FX/hooks/loose-gate.sh"
printf '%s\n' '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/held-gate.sh"}]}]}}' > "$FX/settings.json"
printf '%s\n' frob-all quux-flag > "$FX/names"
{
  printf '%s\n' '# Rules'
  printf '%s\n' '- Never run `frob --all` in a shared checkout.'
  printf '%s\n' '- Always pass `--dry` to `quux` first.'
  printf '%s\n' '- A push is never forced: `hooks/held-gate.sh` refuses it.'
  printf '%s\n' '- The panel is never drawn twice; `held-mod` keeps count.'
  printf '%s\n' '- Do not stop a process (`ps`) another session started.'
  printf '%s\n' '- Never guess a column name.'
  printf '%s\n' '- Use `rg` to search.'
} > "$FX/rules.md"
row(){ printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }
clean_ledger(){
  printf '%s\n' '# kind, key, holder, reason'
  row rule 'Never run `frob --all`' frob-all -
  row rule 'Always pass `--dry`' quux-flag -
  row hook 'A push is never forced' hooks/held-gate.sh -
  row hook 'The panel is never drawn twice' mods/held-mod -
  row prose 'Do not stop a process' - "whose process it is does not show in a command's words"
}
clean_ledger > "$FX/ledger.tsv"
ask "$FX/rules.md" "$FX/ledger.tsv" "$FX" "$FX/settings.json" "$FX/names"
check_eq "#5333 control: rules whose every line has a row pass" "0|LINES 5 ROWS 5" "$rc|$out"

planted(){ # planted <name> <words the fault must hold>: asks with $FX/try.md, $FX/try.tsv, $FX/try-names
  ask "$FX/try.md" "$FX/try.tsv" "$FX" "$FX/settings.json" "$FX/try-names"
  check_eq "#5333 $1: the checker fails" "1" "$rc"
  check "#5333 $1: and says which" "$2" "$out"
}
fresh(){ cp "$FX/rules.md" "$FX/try.md"; clean_ledger > "$FX/try.tsv"; cp "$FX/names" "$FX/try-names"; }

fresh; printf '%s\n' '- Never run `zap --hard` on a shared branch.' >> "$FX/try.md"
planted "the rules gain a never rule naming a command, with no row" 'no row of the ledger answers to it'
check "#5333 and the fault quotes the new line" 'zap --hard' "$out"
check "#5333 and names its line" 'line 9 of the rules' "$out"
fresh; printf '%s\n' "- Don't call \`zap\` twice." >> "$FX/try.md"
planted "a rule written with don't, with no row" 'zap'
fresh; printf '%s\n' '- A lock must not be taken by `zap`.' >> "$FX/try.md"
planted "a rule written with must not, with no row" 'zap'
fresh; printf '%s\n' '- The value is NOT read by `zap`.' >> "$FX/try.md"
planted "a rule written with NOT in capitals, with no row" 'zap'
fresh; printf '%s\n' '- A value that is not read by `zap` is fine.' '- A rule that never names a command is fine too.' >> "$FX/try.md"
ask "$FX/try.md" "$FX/try.tsv" "$FX" "$FX/settings.json" "$FX/try-names"
check_eq "#5333 control: a lowercase not beside a name, and a never with no name beside it, need no row" "0|LINES 5 ROWS 5" "$rc|$out"

fresh; row prose 'Do not stop a process' - - > "$FX/tail"; grep -v 'Do not stop' "$FX/try.tsv" > "$FX/t2"; cat "$FX/t2" "$FX/tail" > "$FX/try.tsv"
planted "a prose row with no reason" 'gives no reason'
fresh; row hook 'A push is never forced' hooks/gone-gate.sh - > "$FX/tail"; grep -v 'A push is never' "$FX/try.tsv" > "$FX/t2"; cat "$FX/t2" "$FX/tail" > "$FX/try.tsv"
planted "a hook row naming a file that is not there" 'no such file or folder'
fresh; row hook 'A push is never forced' hooks/loose-gate.sh - > "$FX/tail"; grep -v 'A push is never' "$FX/try.tsv" > "$FX/t2"; cat "$FX/t2" "$FX/tail" > "$FX/try.tsv"
planted "a hook row naming a hook nothing registers" 'registers'
fresh; row rule 'Never run `frob --all`' frob-everything - > "$FX/tail"; grep -v 'frob-all' "$FX/try.tsv" > "$FX/t2"; cat "$FX/t2" "$FX/tail" > "$FX/try.tsv"
planted "a rule row naming a rule the table does not hold" 'does not hold'
check "#5333 and the table's rule then has no row" 'the rule frob-all of command_rules_gate.py is named by no row' "$out"
fresh; printf '%s\n' new-rule >> "$FX/try-names"
planted "a rule of the table that no row names" 'the rule new-rule of command_rules_gate.py is named by no row'
fresh; row prose 'A sentence the rules no longer hold' - 'it was true once' >> "$FX/try.tsv"
planted "a prose row whose line went" 'answers to no line of the rules'
fresh; row prose 'ever' - 'too short a key' >> "$FX/try.tsv"
planted "a key more than one line holds" 'make the key words only one line holds'
fresh; row maybe 'Do not stop a process' - 'x' >> "$FX/try.tsv"
planted "a kind that is none of the three" 'write rule, hook or prose'
fresh; printf 'prose\ttwo columns only\n' >> "$FX/try.tsv"
planted "a row with too few columns" 'four are needed'
# A rule's row may outlive its line: the sentence can go from the rules once the check holds it.
fresh; grep -v 'frob --all' "$FX/try.md" > "$FX/t2"; cp "$FX/t2" "$FX/try.md"
ask "$FX/try.md" "$FX/try.tsv" "$FX" "$FX/settings.json" "$FX/try-names"
check_eq "#5333 a rule's row passes after its line has gone from the rules" "0|LINES 4 ROWS 5" "$rc|$out"
fresh
ask "$FX/missing.md" "$FX/try.tsv" "$FX" "$FX/settings.json" "$FX/try-names"
check_eq "#5333 rules that cannot be read fail" "1" "$rc"
check "#5333 and the fault says the rules could not be read" 'could not be read' "$out"

# ---------------------------------------------------------------------------
echo "the real rules against the real ledger"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
RULES_FILE="$DIR/../CLAUDE.md"
[ -f "$LEDGER" ] && ok || bad "#5333 $LEDGER, the ledger, is missing"
[ -f "$RULES_FILE" ] && ok || bad "#5333 $RULES_FILE, the global rules, is missing"
python3 "$JUDGE" --rules > "$WORKDIR/names" 2>/dev/null
[ -s "$WORKDIR/names" ] && ok || bad "#5333 python3 $JUDGE --rules listed no rule, so no row of kind rule could be checked"
ask "$RULES_FILE" "$LEDGER" "$DIR/.." "${SETTINGS:-/dev/null}" "$WORKDIR/names"
if [ "$rc" -eq 0 ]; then ok; else
  bad "#5333 the ledger does not answer for every hard rule line of $RULES_FILE:"
  printf '%s\n' "$out" | sed 's/^/  /'
fi
# A test that found almost no line judged almost nothing (L98).
found="$(printf '%s\n' "$out" | sed -n 's/^LINES \([0-9]*\) ROWS .*/\1/p')"
[ "${found:-0}" -ge 25 ] && ok || bad "#5333 only ${found:-0} lines of $RULES_FILE hold a never word beside a backticked name, where more than 25 did when this was written: the test for such a line is reading the wrong thing"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
