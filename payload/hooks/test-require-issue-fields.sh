#!/usr/bin/env bash
# Tests for require-issue-fields.sh and issue_field_gate.py.
#
# The gate is pure string logic on the command about to run, so these tests need no
# network and no gh. Every case feeds a PreToolUse payload on stdin and asserts whether
# the hook denied.
#
# This replaced three suites (milestone, priority, category) that each re-tested the
# same command splitting. With one gate there is one place for that, so it is tested
# once here. Each RULE still gets its own isolated proof: in a rule's section the other
# two axes are satisfied, so only the rule under test can trigger a deny, and a failure
# names which rule broke rather than "something denied".
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/require-issue-fields.sh"

# A PATH holding a shell but no python3, used by the broken-gate test below.
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/bin"
for b in bash mktemp cat tr printf; do
  src="$(command -v "$b" 2>/dev/null)"
  [ -n "$src" ] && ln -sf "$src" "$TMP_DIR/bin/$b"
done
TMP_EMPTY_PATH="$TMP_DIR/bin"
TMP_ERR="$TMP_DIR/stderr.txt"

pass=0
fail=0

# The session a create comes from is read from the environment Claude Code gives the hook
# (claude-config#536). Cleared by default, so the three field rules below are judged the same
# inside a session and in CI, and set explicitly only where the session line is what is tested.
# PAYLOAD_CWD, when set, is the working directory Claude Code reports for the command (the payload's
# cwd), which a relative --body-file is read against (claude-config#1416).
run() {
  printf '%s' "$1" | PAYLOAD_CWD="${PAYLOAD_CWD:-}" python3 -c '
import os, sys, json
payload = {"tool_name": "Bash", "tool_input": {"command": sys.stdin.read()}}
if os.environ.get("PAYLOAD_CWD"):
    payload["cwd"] = os.environ["PAYLOAD_CWD"]
json.dump(payload, sys.stdout)
' | env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID ${SESSION_ENV:-} bash "$HOOK" 2>/dev/null
}
denies() {
  local out; out="$(run "$2")"
  if [[ "$out" == *'"deny"'* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (expected a deny, got: ${out:-<no output>})"; fi
}
allows() {
  local out; out="$(run "$2")"
  if [[ "$out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (expected no deny, got: $out)"; fi
}
says() { # says <description> <needle> <command>
  local out; out="$(run "$3")"
  if [[ "$out" == *"$2"* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (message should contain '$2')"; fi
}
omits() { # omits <description> <needle> <command>
  local out; out="$(run "$3")"
  if [[ "$out" != *"$2"* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (message should NOT contain '$2')"; fi
}

# Satisfy the other rules so the one under test is the only thing that can fire.
M='--milestone "Ungrouped"'
P='--label priority-p2'
C='--label bug'
# The body's Open questions section (#1279), a body of its own: gh takes the last --body, and the
# gate reads the whole command, so every case below that is not about the section carries one.
Q='--body "## Open questions

None"'
ALL="$M $P $C $Q"

# ============================ a complete create passes ============================
allows "all four present"            "gh issue create --title \"T\" --body \"B\" $ALL"
allows "several categories at once"   "gh issue create --title \"T\" $M $P --label accessibility --label tech-debt --label ux $Q"
allows "one comma list carries all"   'gh issue create --title "T" --milestone "Ungrouped" --label "bug,priority-p1"'" $Q"
allows "short flags throughout"       'gh issue create --title "T" -m "Ungrouped" -l priority-p2 -l bug'" $Q"
allows "attached short flag value"    'gh issue create --title "T" -m "Ungrouped" -lpriority-p2 -lbug'" $Q"
allows "equals forms"                 'gh issue create --title "T" --milestone=Ungrouped --label=priority-p2 --label=bug'" $Q"
allows "flags before the title"       "gh issue create $ALL --title \"T\""

# ============================ RULE: milestone ============================
denies "no milestone"                 "gh issue create --title \"T\" $P $C"
# gh takes the subcommand's flags in front of it, and rtk, env or sudo can stand in front of gh
# (claude-config#1188): each is the same create, judged the same.
denies "#1188 -R in front, no milestone"        "gh -R o/x issue create --title \"T\" $P $C"
denies "#1188 -R between issue and create"      "gh issue -R o/x create --title \"T\" $P $C"
denies "#1188 --repo=x in front, behind rtk"    "rtk gh --repo=o/x issue create --title \"T\" $M $P"
denies "#1188 behind env with a setting"        "env GH_TOKEN=x gh issue create --title \"T\" $M $C"
denies "#1188 behind sudo"                      "sudo gh issue create --title \"T\" $P $C"
allows "#1188 -R in front, all three present"   "gh -R o/x issue create --title \"T\" $ALL"
allows "#1188 its --help files nothing"         "gh -R o/x issue create --help"
# A pair of braces both shells expand makes the word issue in a command that holds it nowhere
# (claude-config#5178): they run the first of these as gh -R=o/xue issue create, and the labels
# of the fourth as --label=priority-p2 --label=bug.
denies "#5178 issue made by a pair of braces, no milestone"  "gh {-R=o/x,iss}ue create --title \"T\" $P $C"
denies "#5178 control: the command that pair makes, typed"   "gh -R=o/xue issue create --title \"T\" $P $C"
allows "#5178 issue made by a pair, all three present"       "gh {-R=o/x,iss}ue create --title \"T\" $ALL"
allows "#5178 both labels made by one pair"                  "gh issue create --title \"T\" $M --label={priority-p2,bug} $Q"
denies "#5178 a pair that makes one label and a stray word"  "gh issue create --title \"T\" $M --label {priority-p2,bug} $Q"
allows "#5178 control: a pair among another command's words" "ls issues/{a,b}"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_HOOK="$HOOK"
for bp_how in gone cut; do
  hooks_without "$TMP_DIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$TMP_DIR/bp-$bp_how"
  HOOK="$TMP_DIR/bp-$bp_how/require-issue-fields.sh"
  # The gate reads on for any quote, so the command asked here holds none and names no priority.
  denies "#5178 issue made by a pair of braces in a command with no quote, no milestone, with lib/brace-pair.sh $bp_how" "gh {-R=o/x,iss}ue create --title T $C"
  allows "#5178 control: a pair among another command's words, with lib/brace-pair.sh $bp_how" "ls issues/{a,b}"
done
HOOK="$KEPT_HOOK"
denies "empty milestone value"        "gh issue create --title \"T\" --milestone \"\" $P $C"
denies "milestone flag with no value" "gh issue create --title \"T\" $P $C --milestone"
denies "milestone followed by a flag" "gh issue create --title \"T\" --milestone $P $C"
allows "milestone by number"          "gh issue create --title \"T\" --milestone 4 $P $C $Q"
denies "milestone in a later segment" "gh issue create --title \"T\" $P $C && echo --milestone Foo"
says   "names the milestone rule"     "a milestone" "gh issue create --title \"T\" $P $C"
says   "milestone fix names Ungrouped" "Ungrouped" "gh issue create --title \"T\" $P $C"
says   "milestone fix says FEATURE"   "FEATURE" "gh issue create --title \"T\" $P $C"
says   "milestone fix names the helper" "ensure-milestone.sh" "gh issue create --title \"T\" $P $C"
omits  "no priority advice when priority is fine" "priority-p3   nice to have" "gh issue create --title \"T\" $P $C"

# ============================ RULE: priority ============================
denies "no priority"                  "gh issue create --title \"T\" $M $C"
denies "other labels only"            "gh issue create --title \"T\" $M --label bug --label frontend"
allows "p0"                           "gh issue create --title \"T\" $M $C --label priority-p0 $Q"
allows "p1"                           "gh issue create --title \"T\" $M $C --label priority-p1 $Q"
allows "p3"                           "gh issue create --title \"T\" $M $C --label priority-p3 $Q"
allows "p4"                           "gh issue create --title \"T\" $M $C --label priority-p4 $Q"
allows "uppercase level"              "gh issue create --title \"T\" $M $C --label PRIORITY-P2 $Q"
denies "p5 is off the scale"          "gh issue create --title \"T\" $M $C --label priority-p5"
denies "double digit level"           "gh issue create --title \"T\" $M $C --label priority-p10"
denies "the bare word priority"       "gh issue create --title \"T\" $M --label priority"
denies "p2 without the prefix"        "gh issue create --title \"T\" $M --label p2"
denies "a level only in the title"    "gh issue create --title \"priority-p1 thing\" $M $C"
denies "a level only in the body"     "gh issue create --title \"T\" --body \"should be priority-p1\" $M $C"
says   "names the priority rule"      "a priority label" "gh issue create --title \"T\" $M $C"
says   "priority fix shows the scale" "broken now, drop everything" "gh issue create --title \"T\" $M $C"
says   "priority fix names the helper" "ensure-priority-labels.sh" "gh issue create --title \"T\" $M $C"
says   "priority fix retires severity" "sev-*" "gh issue create --title \"T\" $M $C"

# ============================ RULE: category ============================
denies "no category"                  "gh issue create --title \"T\" $M $P"
denies "priority only, equals form"   "gh issue create --title \"T\" $M --label=priority-p1"
denies "priority only, short flag"    "gh issue create --title \"T\" $M -l priority-p0"
denies "empty label value"            "gh issue create --title \"T\" $M $P --label \"\""
# The vocabulary is open, so the gate must accept a name it has never seen.
allows "a label nobody has used"      "gh issue create --title \"T\" $M $P --label wobbly-gizmo-behaviour $Q"
allows "a label starting like a level" "gh issue create --title \"T\" $M $P --label priority-review $Q"
allows "an off-scale level is a category" "gh issue create --title \"T\" $M --label priority-p2 --label priority-p9 $Q"
allows "a label containing a space"   'gh issue create --title "T" --milestone "Ungrouped" --label priority-p2 --label "help wanted"'" $Q"
says   "names the category rule"      "a category label" "gh issue create --title \"T\" $M $P"
says   "category fix says read first" "gh label list" "gh issue create --title \"T\" $M $P"
says   "category fix says create one" "gh label create" "gh issue create --title \"T\" $M $P"
says   "category fix says many apply" "as many as genuinely apply" "gh issue create --title \"T\" $M $P"
says   "category fix says not fixed"  "not a fixed list" "gh issue create --title \"T\" $M $P"

# ============================ the combined message ============================
# The old design ran three gates, so a create missing everything reported whichever
# one happened to be seen first. One gate says all four rules at once.
says   "all four named together"      "a milestone, a priority label, a category label, an Open questions section" 'gh issue create --title "T"'
says   "counts one issue"             "file 1 issue" 'gh issue create --title "T"'
says   "counts two issues"            "file 2 issues" 'gh issue create --title "A" && gh issue create --title "B"'
says   "says the session picks the level"  "YOU PICK IT, whoever noticed" 'gh issue create --title "T"'
says   "lists all four overrides"     "SKIP_MILESTONE_CHECK=1 / SKIP_PRIORITY_CHECK=1 / SKIP_CATEGORY_CHECK=1 / SKIP_OPEN_QUESTIONS_CHECK=1 <the same command>" 'gh issue create --title "T"'
says   "points at the shared rule"    "NAMING.md" 'gh issue create --title "T"'
says   "only the failing override"    "SKIP_CATEGORY_CHECK=1 <the same command>" "gh issue create --title \"T\" $M $P $Q"
omits  "no milestone advice when fine" "ensure-milestone.sh" "gh issue create --title \"T\" $M $P"

# ============================ overrides ============================
allows "milestone waived"             "SKIP_MILESTONE_CHECK=1 gh issue create --title \"T\" $P $C $Q"
allows "priority waived"              "SKIP_PRIORITY_CHECK=1 gh issue create --title \"T\" $M $C $Q"
allows "category waived"              "SKIP_CATEGORY_CHECK=1 gh issue create --title \"T\" $M $P $Q"
# Each override waives ONE rule. Sharing them would let a single skip hide everything.
denies "one override does not waive the rest" 'SKIP_MILESTONE_CHECK=1 gh issue create --title "T"'
denies "the wrong override for the rule" "SKIP_CATEGORY_CHECK=1 gh issue create --title \"T\" $P $C"
allows "the three field rules waived together"    'SKIP_MILESTONE_CHECK=1 SKIP_PRIORITY_CHECK=1 SKIP_CATEGORY_CHECK=1 gh issue create --title "T"'" $Q"
denies "override named only in the body" "gh issue create --title \"T\" --body \"SKIP_PRIORITY_CHECK=1\" $M $C"
# An override belongs to the ONE command it prefixes. Letting it cover the whole call
# is how a second unmilestoned create slipped past on 2026-07-29.
denies "override does not carry to the next segment" "SKIP_MILESTONE_CHECK=1 gh issue create --title \"A\" $P $C && gh issue create --title \"B\" $P $C"
denies "override on line 1 does not exempt line 3" "SKIP_MILESTONE_CHECK=1 gh issue create --title \"A\" $P $C
echo next
gh issue create --title \"B\" $P $C"

# ============================ commands that file nothing ============================
allows "help"                         'gh issue create --help'
allows "the short help flag"          'gh issue create -h'
allows "help after other flags"       'gh issue create --title "T" --help'
allows "help piped to a reader"       'gh issue create --help | grep label'
# --web hands off to the browser form, where the milestone and label pickers are on
# screen and a person completes the issue. gh files nothing itself.
allows "the browser form"             'gh issue create --web'
allows "the short web flag"           'gh issue create -w'
allows "web with prefilled flags"     'gh issue create --web --title "T" --body "B"'

# ============================ not an issue create ============================
allows "mention inside an echo"       'echo "then run gh issue create --title x"'
allows "mention inside a heredoc"     'cat > notes.md <<EOF
gh issue create --title "T"
EOF'
allows "quoted heredoc delimiter"     "cat > notes.md <<'EOF'
gh issue create --title \"T\"
EOF"
allows "issue edit"                   'gh issue edit 5 --add-label bug'
allows "issue list"                   'gh issue list --state open'
allows "pr create"                    'gh pr create --title "T" --body "B"'
allows "label create"                 'gh label create ux --color ededed'
allows "unrelated command"            'git status'
allows "empty command"                ''

# ============================ command splitting ============================
# One gate now, so this is tested once rather than three times.
denies "create via absolute path"     "/opt/homebrew/bin/gh issue create --title \"T\" $P $C"
denies "create after another command" "git status && gh issue create --title \"T\" $P $C"
allows "chained complete create"      "git status && gh issue create --title \"T\" $ALL"
denies "second of two creates"        "gh issue create --title \"A\" $ALL && gh issue create --title \"B\" $P $C"
denies "create on a later line"       "echo hello
gh issue create --title \"T\" $P $C"
allows "complete create on a later line" "echo hello
gh issue create --title \"T\" $ALL"
denies "create on line 3 after a pipe" "gh issue list | awk 'NR <= 3'
echo checking
gh issue create --title \"T\" $P $C"
allows "backslash continuation, complete" 'gh issue create --title "T" \
  --milestone "Ungrouped" \
  --label priority-p2 --label bug'" $Q"
denies "backslash continuation, incomplete" 'gh issue create --title "T" \
  --label priority-p2 \
  --label bug'
allows "quoted multi-line body, complete" 'gh issue create --title "T" --body "line one
line two" --milestone "Ungrouped" --label priority-p2 --label bug'" $Q"
denies "quoted multi-line body, incomplete" 'gh issue create --title "T" --body "line one
line two"'
denies "real create after a heredoc mentioning one" "cat > notes.md <<EOF
gh issue create --title \"documented example\"
EOF
gh issue create --title \"real one\" $P $C"
allows "heredoc mentioning a create, then an unrelated command" 'cat > notes.md <<EOF
gh issue create --title "T"
EOF
git status'
# The shell runs the substitutions in the body of a heredoc whose end marker is unquoted, so a create
# there is judged (claude-config#2053); a quoted marker keeps the body text, which files nothing.
denies "#2053 a create in an unquoted heredoc body's substitution" "cat > notes.md <<EOF
filed: \$(gh issue create --title \"T\" $P $C)
EOF"
allows "#2053 control: the same in a quoted heredoc body is text" "cat > notes.md <<'EOF'
filed: \$(gh issue create --title \"T\" $P $C)
EOF"
allows "#2053 control: a complete create in an unquoted heredoc body's substitution passes" "cat > notes.md <<EOF
filed: \$(gh issue create --title \"T\" $ALL)
EOF"
# The rest of the opener's line is the command it is, and a partly quoted marker ends its body at
# its own closing line, not at the end of the command (claude-config#2053).
denies "#2053 a create on the rest of a heredoc opener's line" "cat <<EOF | gh issue create --title \"T\" $P $C --body-file -
b
EOF"
denies "#2053 a create after a partly quoted heredoc marker's body" "cat > notes.md <<E\"OF\"
b
EOF
gh issue create --title \"T\" $P $C"

# ============================ failure paths ============================
for payload in 'not json at all' '{}' '{"tool_input":{}}'; do
  out="$(printf '%s' "$payload" | bash "$HOOK" 2>/dev/null)"
  if [[ "$out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: unreadable payload should fail quiet, got: $out"; fi
done
# A command the gate cannot read (claude-config#1485). It used to pass whole, so an incomplete create
# beside a lone apostrophe the lexer could not close was never judged. Now one whose text names a
# command the gate judges is refused, saying which quote and where; one naming none passes untouched.
# The stray quote is a real one (echo don't), which bash itself refuses: an apostrophe inside a
# comment is read as part of the comment by the shared reader, as by bash (claude-config#2059).
UNREAD_CREATE="$(printf 'echo a\necho don'"'"'t\ngh issue create --title T')"
denies "#1485 an unreadable command naming gh issue create is refused" "$UNREAD_CREATE"
denies "#1485 so is one whose quote never closes at all" 'gh issue create --title "unclosed'
says "#1485 it says it could not read the command" "could not read this command" "$UNREAD_CREATE"
says "#1485 it names which quote and where" "the ' at line 2, column 9" "$UNREAD_CREATE"
says "#1485 it names the line the quote is on" "echo don't" "$UNREAD_CREATE"
says "#1485 it names the rules it could not judge, by their own overrides" \
  "SKIP_MILESTONE_CHECK=1 SKIP_PRIORITY_CHECK=1 SKIP_CATEGORY_CHECK=1 SKIP_OPEN_QUESTIONS_CHECK=1 SKIP_BODY_FILE_CHECK=1" "$UNREAD_CREATE"
omits "#1485 and is not the incomplete create message, which it could not know" "would file" "$UNREAD_CREATE"
allows "#1485 every rule it could not judge waived passes it" \
  "SKIP_MILESTONE_CHECK=1 SKIP_PRIORITY_CHECK=1 SKIP_CATEGORY_CHECK=1 SKIP_OPEN_QUESTIONS_CHECK=1 SKIP_BODY_FILE_CHECK=1 $UNREAD_CREATE"
denies "#1485 one override waives only its own rule, so it does not pass it" "SKIP_MILESTONE_CHECK=1 $UNREAD_CREATE"
says "#1485 a command ending in a lone backslash says so" "it ends in a backslash with nothing after it" 'gh issue create --title T \'
denies "#1485 an unreadable gh pr edit with a body file is refused" "$(printf 'echo don'"'"'t\ngh pr edit 5 --body-file b.md')"
says "#1485 by the body file rule's override alone" "SKIP_BODY_FILE_CHECK=1 in front" "$(printf 'echo don'"'"'t\ngh pr edit 5 --body-file b.md')"
omits "#1485 never the issue rules' for a pr edit" "SKIP_MILESTONE_CHECK" "$(printf 'echo don'"'"'t\ngh pr edit 5 --body-file b.md')"
allows "#1485 an unreadable gh pr comment with no body file is nothing the gate judges" "$(printf 'echo don'"'"'t\ngh pr comment 5 --body hi')"
allows "#1485 an unreadable gh issue create --help files nothing" "$(printf 'echo don'"'"'t\ngh issue create --help')"
allows "#1485 an unreadable command naming no gated command passes" "$(printf 'echo don'"'"'t\ngh pr view 5')"
allows "#1485 an unreadable command naming no gh at all passes" "$(printf 'echo don'"'"'t\ngit status')"
# A comment holding an apostrophe is read, as bash reads it, so the create beside it is judged as
# any other: refused with the ordinary message, never waved through and never called unreadable.
COMMENT_CREATE="$(printf 'echo a\n# don'"'"'t\ngh issue create --title T')"
says "#2059 a create beside a comment holding an apostrophe is judged" "missing a milestone" "$COMMENT_CREATE"
omits "#2059 and is not called unreadable" "could not read this command" "$COMMENT_CREATE"
allows "#2059 and the complete one passes" "$COMMENT_CREATE $ALL"
# The control: an apostrophe inside quotes is read, and the command judged as any other.
denies "#1485 control: an incomplete create with an apostrophe in its title is judged" 'gh issue create --title "Don'"'"'t break it"'
says "#1485 control: and refused with the ordinary message" "missing a milestone" 'gh issue create --title "Don'"'"'t break it"'
omits "#1485 control: never the unreadable one" "could not read this command" 'gh issue create --title "Don'"'"'t break it"'
allows "#1485 control: the complete create with that title passes" 'gh issue create --title "Don'"'"'t break it" '"$ALL"
# A body in "$(cat <<'EOF' ...)" holding an apostrophe and double quotes is read and judged.
HD_BODY="$(printf -- '--body "$(cat <<'"'"'EOF'"'"'\nIt says "couldn'"'"'t save" twice.\n\n## Open questions\n\nNone\nEOF\n)"')"
allows "#1485 a complete create with that heredoc body passes" "gh issue create --title T $M $P $C $HD_BODY"
says "#1485 an incomplete one is refused with the ordinary message" "missing a milestone" "gh issue create --title T $P $C $HD_BODY"

# If the gate itself cannot run it must still let the command through, while making
# the gap visible: a gate that fails silently is indistinguishable from one that passed.
# Broken by a copy with no lib/ beside it and no python3 on PATH, run from that same folder, so
# which lib/ the gate could find never depends on where the suite was started (claude-config#2081).
BROKEN="$TMP_DIR/broken"; mkdir -p "$BROKEN"
cp "$HOOK" "$DIR/issue_field_gate.py" "$BROKEN/"
broken_out="$(cd "$BROKEN" && printf '{"tool_input":{"command":"gh issue create --title T"}}' \
  | PATH="$TMP_EMPTY_PATH" bash "$BROKEN/$(basename "$HOOK")" 2>"$TMP_ERR")"
broken_err="$(cat "$TMP_ERR")"
if [[ "$broken_out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: a broken gate should not block the command"; fi
if [[ "$broken_err" == *"ISSUE FIELD GATE DID NOT RUN"* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: a broken gate should announce itself, got: ${broken_err:-<silence>}"; fi

# With nothing on PATH (so no dirname), the gate in place still finds the lib/ beside it, whatever
# folder it is run from, and so still refuses what that library refuses (claude-config#2081). Run
# from a folder holding no lib/, where a gate that fell back to the working directory says its
# library is missing and lets the command through.
own_out="$(cd "$TMP_DIR" && printf '{"tool_input":{"command":"gh issue create --title T"}}' \
  | PATH="$TMP_EMPTY_PATH" bash "$HOOK" 2>&1)"
if [[ "$own_out" != *"is missing beside this hook"* && "$own_out" == *"BLOCKED: require-issue-fields.sh"* ]]; then
  pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #2081 with no dirname the gate must find its own lib/ and refuse, got: ${own_out:-<silence>}"; fi

# The gate and the scanner are separate files, so either can go missing on its own.
MOVED="$TMP_DIR/moved"; mkdir -p "$MOVED"
cp "$HOOK" "$MOVED/"
ns_out="$(printf '{"tool_input":{"command":"gh issue create --title T"}}' \
  | bash "$MOVED/$(basename "$HOOK")" 2>"$TMP_ERR")"
ns_err="$(cat "$TMP_ERR")"
if [[ "$ns_out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: a missing gate file should not block the command"; fi
if [[ "$ns_err" == *"ISSUE FIELD GATE DID NOT RUN"* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: a missing gate file should announce itself, got: ${ns_err:-<silence>}"; fi

cp "$DIR/issue_field_gate.py" "$MOVED/"   # gate present, scanner still absent
nsc_out="$(printf '{"tool_input":{"command":"gh issue create --title T"}}' \
  | bash "$MOVED/$(basename "$HOOK")" 2>"$TMP_ERR")"
nsc_err="$(cat "$TMP_ERR")"
if [[ "$nsc_out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: a missing scanner should not block the command"; fi
if [[ "$nsc_err" == *"ISSUE FIELD GATE DID NOT RUN"* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: a missing scanner should announce itself, got: ${nsc_err:-<silence>}"; fi

# Announced where the person sees it (claude-config#1906). The lines above are on stderr, which
# Claude Code discards on exit 0, so each crash notice must also be the systemMessage on stdout. The
# moved copies have no lib/hook-notice.sh beside them, so they also prove the hook's fallback.
. "$DIR/lib/hook-notice.sh"
for case_out in "broken gate:$broken_out" "missing gate file:$ns_out" "missing scanner:$nsc_out"; do
  why="$(hook_notice_verdict "${case_out#*:}" 'ISSUE FIELD GATE DID NOT RUN')"
  if [ -z "$why" ]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: #1906 a ${case_out%%:*} must be told to the person as a systemMessage: $why"; fi
done

# ============================ the table is the extension point ============================
# The point of the refactor: a new rule is one entry, not another copy of the hook. The Open
# questions section (#1279) is the fourth, in the table like the rest.
rules_n="$(python3 -B -c "
import importlib.util, os
s = importlib.util.spec_from_file_location('g', '$DIR/issue_field_gate.py')
m = importlib.util.module_from_spec(s); os.environ['GATE_DIR'] = '$DIR'; s.loader.exec_module(m)
want = ['a milestone', 'a priority label', 'a category label', 'an Open questions section',
        'choices and a recommended answer on each open question', 'a body file it can read']
names = [r['name'] for r in m.RULES]
print('ok' if names == want else 'missing: %s; not expected: %s; in the table, in order: %s' % (
    [n for n in want if n not in names] or 'none', [n for n in names if n not in want] or 'none', names))
print(all(set(r) >= {'name','check','fix','override'} for r in m.RULES))
")"
# The rules by name, in the order their fixes are listed, so a rule that goes missing is named. A
# body file the gate can read came with #1416, what each open question carries with #4757.
if [[ "$(printf '%s' "$rules_n" | awk 'NR <= 1')" = "ok" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: the rules in the table are not the ones expected: $(printf '%s' "$rules_n" | awk 'NR <= 1')"; fi
if [[ "$(printf '%s' "$rules_n" | tail -1)" = "True" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: every rule needs a name, check, fix and override"; fi

# One process per Bash command, not three. This is why the refactor mattered beyond
# tidiness: the old design spawned three interpreters on EVERY command Claude ran.
# These two ask about the INSTALLED config on this machine, not about the code in this
# repository, so they can only be answered where a config is installed. On a CI runner there is
# no ~/.claude at all, and asserting there produced two failures that said nothing about the
# change under test. They SKIP with a reason rather than passing quietly, because a check that
# was never run must not be counted as one that passed (L98).
if [ -f "$HOME/.claude/settings.json" ]; then
hooks_registered="$(python3 -c "
import json
d = json.load(open('$HOME/.claude/settings.json'))
import os, re
# The issue gate and the three it replaced, by FILE NAME. A substring like 'issue' also matches
# every unrelated hook that merely has the word in its name (check-doc-issue-refs.sh arrived with
# #446 and turned this red on every Mac with a config installed, L178).
gate = re.compile(r'^require-(issue-fields|(milestone|priority|category)-on-issue)\\.sh$')
n = [h['command'] for e in d['hooks']['PreToolUse'] for h in e['hooks']
     if gate.match(os.path.basename(h['command'].split()[-1].strip('\"\\'')))]
print(len(n)); print(n[0] if n else '')
" 2>/dev/null)"
if [[ "$(printf '%s' "$hooks_registered" | awk 'NR <= 1')" = "1" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: exactly one issue gate should be registered, got $(printf '%s' "$hooks_registered" | awk 'NR <= 1')"; fi
if [[ "$(printf '%s' "$hooks_registered" | tail -1)" == *"require-issue-fields.sh" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: the registered gate should be require-issue-fields.sh, got $(printf '%s' "$hooks_registered" | tail -1)"; fi
else
  echo "SKIPPED (2 checks): there is no installed config at $HOME/.claude/settings.json, so which hooks are registered on this machine cannot be checked from here."
fi

# ---------------------------------------------------------------------------
# The Open questions section (#1279, Dan 2026-10-17): every issue's body holds one, listing what only
# Dan can decide, or None, so /sleep can ask each before the night begins. A heading is what counts:
# the words in a sentence are not a section.
# ---------------------------------------------------------------------------
denies "#1279 a body with no Open questions section is refused" "gh issue create --title t --body b $M $P $C"
says "#1279 naming what is missing" "an Open questions section" "gh issue create --title t --body b $M $P $C"
says "#1279 and saying None is enough" "write None under it" "gh issue create --title t --body b $M $P $C"
denies "#1279 a create with no body at all is refused" "gh issue create --title t $M $P $C"
allows "#1279 the section with None passes" "gh issue create --title t --body \"b

## Open questions

None\" $M $P $C"
allows "#1279 a section listing questions passes, at any heading level" "gh issue create --title t --body \"b

### Open questions
- [ ] Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since nothing reads the new one.\" $M $P $C"
denies "#1279 a heading that only starts with the words is another section (lessons review)" "gh issue create --title t --body \"b

## Open questions about the API
- [ ] Keep it?\" $M $P $C"
allows "#1279 the heading written in an ANSI quoted body passes" "gh issue create --title t --body \$'b\\n\\n## Open questions\\n\\nNone' $M $P $C"
denies "#1279 the words in a sentence are not a section" "gh issue create --title t --body \"b, with no open questions.\" $M $P $C"
allows "#1279 the section in a heredoc body passes" "gh issue create --title t $M $P $C --body \"\$(cat <<'EOF'
b

## Open questions

None
EOF
)\""
QF="$TMP_DIR/q-body.md"
printf 'b\n\n## Open questions\n\nNone\n' > "$QF"
allows "#1279 a body file holding the section passes" "gh issue create --title t --body-file $QF $M $P $C"
printf 'b\n' > "$QF"
denies "#1279 a body file without it is refused" "gh issue create --title t --body-file $QF $M $P $C"
allows "#1279 the section has its own visible override" "SKIP_OPEN_QUESTIONS_CHECK=1 gh issue create --title t --body b $M $P $C"
denies "#1279 and that override waives nothing else" "SKIP_OPEN_QUESTIONS_CHECK=1 gh issue create --title t --body b $M $C"

# #1320: a line inside a fenced code block is code, never the section's heading. Judged first on the
# one committed set of cases mod-kit's reader is held to as well (mods/mod-kit/tests/
# openquestions-fixtures.ts, L26), each body as a body file through the gate's own reader, then end to
# end on the ways a body is spelled in a command. The count first, so a set read as empty cannot pass.
FENCE_FIXTURES="$DIR/../mods/mod-kit/tests/openquestions-fixtures.ts"
fence_out="$(sed -n '/^export const FENCE_FIXTURES = /,$p' "$FENCE_FIXTURES" | sed '1s/^export const FENCE_FIXTURES = //' |
  GATE="$DIR/issue_field_gate.py" WORK="$TMP_DIR" python3 -c '
import importlib.util, json, os, sys
s = importlib.util.spec_from_file_location("gate", os.environ["GATE"])
g = importlib.util.module_from_spec(s)
s.loader.exec_module(g)
cases = json.load(sys.stdin)
print("COUNT %d" % len(cases))
for i, c in enumerate(cases):
    p = os.path.join(os.environ["WORK"], "fence%d.md" % i)
    with open(p, "w", newline="") as f:
        f.write(c["body"])
    got = g.has_open_questions(["--body-file", p], "gh issue create --body-file " + p)
    print("%s %s (found %s, expected %s)" % ("ok" if got == c["found"] else "BAD", c["name"], got, c["found"]))
' 2>&1)"
fence_count="$(printf '%s\n' "$fence_out" | sed -n 's/^COUNT //p')"
# Every case the file holds, counted from its text by a second route, so a read that drops some
# cannot pass (lessons review); and never none, so an empty file cannot either.
fence_cases="$(grep -c '"name":' "$FENCE_FIXTURES")"
if [[ "${fence_cases:-0}" -gt 0 && "${fence_count:-}" == "$fence_cases" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #1320 all ${fence_cases:-0} shared fence cases were read (got ${fence_count:-none}: $fence_out)"; fi
while IFS= read -r line; do
  case "$line" in
    ok\ *) pass=$((pass + 1)) ;;
    BAD\ *) fail=$((fail + 1)); echo "FAIL: #1320 shared case: ${line#BAD }" ;;
  esac
done <<<"$fence_out"

denies "#1320 a heredoc body whose only heading is fenced is refused" "gh issue create --title t $M $P $C --body \"\$(cat <<'EOF'
b

\`\`\`md
## Open questions
None
\`\`\`
EOF
)\""
allows "#1320 a heredoc body with a fenced example and the real section passes" "gh issue create --title t $M $P $C --body \"\$(cat <<'EOF'
b

\`\`\`md
## Open questions
\`\`\`

## Open questions

None
EOF
)\""
denies "#1320 an ANSI quoted body whose only heading is fenced is refused" "gh issue create --title t --body \$'b\\n\\n\`\`\`\\n## Open questions\\nNone\\n\`\`\`' $M $P $C"
denies "#1320 a double quoted body with escaped backtick fences is refused" "gh issue create --title t --body \"b

\\\`\\\`\\\`
## Open questions
None
\\\`\\\`\\\`\" $M $P $C"
# Lessons review: a body's last fenced line carries the closing quote (```' or ```"), so in the
# command text that fence never closes. Only what follows the body's closing quote is then read as
# code, which is no part of the body, and the other rules read the parsed arguments, so the verdict
# is unchanged: a real section before the closing fence still passes, and the other fields still count.
allows "#1320 an ANSI quoted body ending in a fenced block, its section before it, passes" "gh issue create --title t --body \$'b\\n\\n## Open questions\\n\\nNone\\n\\n\`\`\`\\nx\\n\`\`\`' $M $P $C"
allows "#1320 a double quoted body ending in a fenced block, its section before it, passes" "gh issue create --title t --body \"b

## Open questions

None

\\\`\\\`\\\`
x
\\\`\\\`\\\`\" $M $P $C"
denies "#1320 and a body ending in a fence still needs its milestone" "gh issue create --title t --body \$'b\\n\\n## Open questions\\n\\nNone\\n\\n\`\`\`\\nx\\n\`\`\`' $P $C"
allows "#1320 a section in a later argument, after a body ending in a fence, is still found in the parsed arguments" "gh issue create --title t --body \$'b\\n\`\`\`\\nx\\n\`\`\`' --body \"## Open questions

None\" $M $P $C"

# ---------------------------------------------------------------------------
# What each open question carries (#4757). /sleep asks the open items of the section in a dialog
# before the night, so a new issue's item that asks a question names the answers Dan can pick, the
# one recommended and one line of why: the shape sleep_note's writer holds a noted question to
# (#4734), judged by that writer's own check. An open item that states something or records a
# decision already made is refused too (#5177): /sleep asks only questions, so such a line would
# sit in the section unasked. Only a create is judged.
# ---------------------------------------------------------------------------
WHOLE='Rename the parser? (choices: Rename it tonight / Leave it as it is) Recommended: Leave it as it is, since two branches still import it.'
# qcreate <the section's lines>: a create complete but for what its section holds.
qcreate() { printf 'gh issue create --title t --body "b\n\n## Open questions\n\n%s" %s %s %s' "$1" "$M" "$P" "$C"; }
allows "#4757 an item naming its choices, the recommended one and why passes" "$(qcreate "- [ ] $WHOLE")"
allows "#4757 and so does a numbered one" "$(qcreate "1. $WHOLE")"
allows "#4757 a reason ending in a closing parenthesis is read with its choices" "$(qcreate '- [ ] Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since it fits (see #5)')"
denies "#4757 a question with no choices is refused" "$(qcreate '- [ ] Keep the old flag?')"
says "#4757 naming what is missing" "choices and a recommended answer on each open question" "$(qcreate '- [ ] Keep the old flag?')"
says "#4757 quoting the line" "Keep the old flag?" "$(qcreate '- [ ] Keep the old flag?')"
says "#4757 saying what the line needs" "(choices: <an answer> / <another answer>)" "$(qcreate '- [ ] Keep the old flag?')"
says "#4757 and how to write it, with an example" "Recommended: Keep it for old reports, since nothing reads the new format yet." "$(qcreate '- [ ] Keep the old flag?')"
omits "#4757 a section that is there is not called missing" "missing an Open questions section" "$(qcreate '- [ ] Keep the old flag?')"
denies "#4757 a numbered question with no choices is refused" "$(qcreate '1. Keep the old flag?')"
denies "#4757 choices with no recommended answer are refused" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy)')"
says "#4757 saying to name the recommended one" "Recommended: <one of the choices>, since <why>" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy)')"
omits "#4757 and not asking for choices it has" "(choices: <an answer> / <another answer>)" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy)')"
denies "#4757 a recommended answer that is none of the choices is refused" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy) Recommended: The medium copy, since it reads best.')"
says "#4757 saying it must be one of them" "word for word" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy) Recommended: The medium copy, since it reads best.')"
denies "#4757 a recommended answer with no reason is refused" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy) Recommended: The short copy.')"
says "#4757 saying to give one" ", since <one line of why>" "$(qcreate '- [ ] Which copy? (choices: The short copy / The long copy) Recommended: The short copy.')"
denies "#4757 choices of one word, which say nothing of what picking them does, are refused" "$(qcreate '- [ ] Merge it tonight? (choices: Yes / No) Recommended: Yes, since it is green.')"
says "#4757 saying what a choice must say" "say what happens if Dan picks it" "$(qcreate '- [ ] Merge it tonight? (choices: Yes / No) Recommended: Yes, since it is green.')"
denies "#4757 one lacking item among whole ones is refused" "$(qcreate "- [ ] $WHOLE
- [ ] Which copy?")"
says "#4757 naming the one that lacks" "Which copy?" "$(qcreate "- [ ] $WHOLE
- [ ] Which copy?")"
omits "#4757 and never the whole one" "Rename the parser?" "$(qcreate "- [ ] $WHOLE
- [ ] Which copy?")"
# #5177. The first two lines are the ones /sleep asked on 2026-12-14 with nothing to pick, in the
# words claude-config#5177 quotes them by: a line stating a cause is not known, and a line recording
# a decision Dan had already made.
STATED='Where X comes from ... is not established.'
DECIDED='Decided by Dan on 2026-12-14 (offer ..., the bigger version): yes, a weekly check is built in this issue'
denies "#5177 a new open item that states something and asks nothing is refused" "$(qcreate "- [ ] $STATED")"
says "#5177 quoting the line" "$STATED" "$(qcreate "- [ ] $STATED")"
says "#5177 saying it asks nothing" "it states something and asks nothing" "$(qcreate "- [ ] $STATED")"
says "#5177 and what to write instead: the question, or the line out of the section" "Write it as the question Dan must answer, ending in a question mark, with its choices and the recommended one, or move it into the issue's own text above the section" "$(qcreate "- [ ] $STATED")"
denies "#5177 a numbered one too" "$(qcreate '1. This waits for pull request 12.')"
denies "#5177 and one given choices, which still asks nothing" "$(qcreate '- [ ] Whether to trim by age or by count. (choices: Trim it by age / Trim it by count) Recommended: Trim it by age, since old rows matter least.')"
denies "#5177 a new open item that records a decision already made is refused" "$(qcreate "- [ ] $DECIDED")"
says "#5177 quoting the line" "Decided by Dan on 2026-12-14" "$(qcreate "- [ ] $DECIDED")"
says "#5177 saying it is a decision, not an open question" "it records a decision already made, which is no open question" "$(qcreate "- [ ] $DECIDED")"
says "#5177 and what to write instead" "Write the decision in the issue's own text above the section, and keep the section for what Dan has still to decide" "$(qcreate "- [ ] $DECIDED")"
omits "#5177 a decision is never told to become a question" "it states something and asks nothing" "$(qcreate "- [ ] $DECIDED")"
denies "#5177 a decision that quotes the question it settled is a decision still" "$(qcreate '- [ ] Decided: Rename the parser? No, it stays.')"
omits "#5177 and is not asked for choices" "(choices: <an answer> / <another answer>)" "$(qcreate '- [ ] Decided: Rename the parser? No, it stays.')"
denies "#5177 a statement among whole questions is refused" "$(qcreate "- [ ] $WHOLE
- [ ] $STATED")"
omits "#5177 and the whole question beside it is not named" "Rename the parser?" "$(qcreate "- [ ] $WHOLE
- [ ] $STATED")"
allows "#5177 None written as an item is none, not a statement" "$(qcreate '- None')"
allows "#5177 with a box and a period too" "$(qcreate '- [ ] None.')"
# A line saying there are no open questions is none however it is worded. "None for this phase." is
# how sessions have written it; a statement that only opens None of, or No, is a statement still.
allows "#5177 None with what it is none for is none" "$(qcreate '- [ ] None for this phase.')"
allows "#5177 None yet" "$(qcreate '- None yet.')"
allows "#5177 None in bold" "$(qcreate '- **None**')"
allows "#5177 N/A" "$(qcreate '- N/A')"
allows "#5177 None with its reason after a colon" "$(qcreate '- None: the fix has one way to go.')"
allows "#5177 No open questions, as a sentence" "$(qcreate '- No open questions.')"
denies "#5177 a statement that opens None of is a statement still" "$(qcreate '- [ ] None of the three caps is measured.')"
denies "#5177 and so is one that opens No" "$(qcreate '- [ ] No batch holding a close has ever run on this Mac, so what its result carries is not measured.')"
# A decision is one wherever its sentence stands on the line: after the question it settled, or
# after a whole question's recommendation.
QW='(choices: Keep it on / Turn it off) Recommended: Keep it on, since nothing reads the new one.'
denies "#5177 a decision written after its question is a decision" "$(qcreate '- [ ] Keep the old flag? Decided by Dan on 2026-12-14: yes')"
says "#5177 and is told so" "it records a decision already made, which is no open question" "$(qcreate '- [ ] Keep the old flag? Decided by Dan on 2026-12-14: yes')"
omits "#5177 not asked for the choices of a question" "(choices: <an answer> / <another answer>)" "$(qcreate '- [ ] Keep the old flag? Decided by Dan on 2026-12-14: yes')"
denies "#5177 a whole question with the decision after its recommendation is a decision" "$(qcreate "- [ ] Keep the old flag? $QW Decided by Dan 2026-12-14: Keep it on.")"
says "#5177 and is told so too" "it records a decision already made, which is no open question" "$(qcreate "- [ ] Keep the old flag? $QW Decided by Dan 2026-12-14: Keep it on.")"
allows "#5177 a question whose choices open Decided by is a question" "$(qcreate '- [ ] Who picks the default? (choices: Decided by Dan each time / Decided by the team once) Recommended: Decided by Dan each time, since it changes weekly.')"
# A question mark closed by an italic mark, or followed by a colon and the question's context,
# still ends its sentence.
allows "#5177 a question in italics is a question" "$(qcreate "- [ ] _Keep the old flag?_ $QW")"
allows "#5177 and so is one whose context follows a colon" "$(qcreate "- [ ] Keep the old flag?: two reports read it $QW")"
denies "#5177 an italic question still needs its choices" "$(qcreate '- [ ] _Keep the old flag?_')"
says "#5177 and is asked for them, as a question" "(choices: <an answer> / <another answer>)" "$(qcreate '- [ ] _Keep the old flag?_')"
omits "#5177 never told it asks nothing" "it states something and asks nothing" "$(qcreate '- [ ] _Keep the old flag?_')"
# /sleep reads every bullet as an item of its own, whatever its indent, and only an item's own
# line. A refusal that comes of either says so, or it reads as a rule against a sub bullet of context.
denies "#5177 a bullet indented under a question is an item of its own, and a statement" "$(qcreate "- [ ] $WHOLE
  - Context: two branches still import it.")"
says "#5177 and the refusal says it is read as an item of its own" "it is indented under another item, and /sleep reads every bullet as an item of its own" "$(qcreate "- [ ] $WHOLE
  - Context: two branches still import it.")"
says "#5177 and where its words can go" "put its words on the line of the item above it" "$(qcreate "- [ ] $WHOLE
  - Context: two branches still import it.")"
omits "#5177 a statement at the section's own indent is not called indented" "indented under another item" "$(qcreate "- [ ] $STATED")"
allows "#5177 a whole question indented under another is asked as its own, so it passes" "$(qcreate "- [ ] $WHOLE
  - [ ] Keep the old flag? $QW")"
denies "#5177 a question on the line under its item's own line is not read" "$(qcreate "- [ ] The export flag is read by two reports.
  Keep the old flag? $QW")"
says "#5177 and the refusal says only the item's own line is read" "/sleep reads only an item's own line, and this one goes on under it" "$(qcreate "- [ ] The export flag is read by two reports.
  Keep the old flag? $QW")"
omits "#5177 a statement of one line is not told so" "goes on under it" "$(qcreate "- [ ] $STATED")"
allows "#5177 a decision already checked off is no open item" "$(qcreate "- [x] $DECIDED")"
allows "#5177 the refusal has the section's own visible override" "SKIP_OPEN_QUESTIONS_CHECK=1 $(qcreate "- [ ] $STATED")"
allows "#5177 a statement in an edit of an issue's body is never judged" "gh issue edit 5 --body \"b

## Open questions

- [ ] $STATED\""
STF="$TMP_DIR/q-stated.md"
printf 'b\n\n## Open questions\n\n- [ ] %s\n' "$STATED" > "$STF"
denies "#5177 a statement in a body file is refused" "gh issue create --title t --body-file $STF $M $P $C"
says "#5177 quoting the file's line" "$STATED" "gh issue create --title t --body-file $STF $M $P $C"
allows "#4757 an item already answered is not judged" "$(qcreate '- [x] Keep the old flag? (answered 2026-12-01 ET: Yes)')"
denies "#4757 a question written as a paragraph, which /sleep never asks, is refused" "$(qcreate 'Should the guard refuse it?')"
says "#4757 saying it is no item" "is not an item" "$(qcreate 'Should the guard refuse it?')"
allows "#4757 a paragraph that asks nothing passes" "$(qcreate 'This waits for pull request 12.')"
allows "#4757 a line continuing a whole item is part of that item" "$(qcreate "- [ ] $WHOLE
  Did anybody object? Nobody did.")"
allows "#4757 a question under a later heading is outside the section" "$(qcreate 'None

## Notes

- Is this the right place?
Is it?')"
allows "#4757 a whole item in a heredoc body passes" "gh issue create --title t $M $P $C --body \"\$(cat <<'EOF'
b

## Open questions

1. $WHOLE
EOF
)\""
denies "#4757 a question with no choices in a heredoc body is refused" "gh issue create --title t $M $P $C --body \"\$(cat <<'EOF'
b

## Open questions

1. Keep the old flag?
EOF
)\""
denies "#4757 and in an ANSI quoted body" "gh issue create --title t --body \$'b\\n\\n## Open questions\\n\\n- [ ] Keep the old flag?' $M $P $C"
allows "#4757 a whole item in an ANSI quoted body passes" "gh issue create --title t --body \$'b\\n\\n## Open questions\\n\\n- [ ] $WHOLE' $M $P $C"
QLF="$TMP_DIR/q-lines.md"
printf 'b\n\n## Open questions\n\n- [ ] Keep the old flag?\n' > "$QLF"
denies "#4757 a body file whose question has no choices is refused" "gh issue create --title t --body-file $QLF $M $P $C"
printf 'b\n\n## Open questions\n\n1. %s\n\n```\n- [ ] Keep the old flag?\n```\n' "$WHOLE" > "$QLF"
allows "#4757 a body file with a whole item passes, a fenced example of a bare one being code" "gh issue create --title t --body-file $QLF $M $P $C"
QWF="$TMP_DIR/q-written-by-the-command.md"
denies "#4757 a body file the command writes is judged from the command" "cat > $QWF <<'EOF'
b

## Open questions

- [ ] Keep the old flag?
EOF
gh issue create --title \"Is it right?\" --body-file $QWF $M $P $C"
allows "#4757 and passes with a whole item, whatever the rest of the command asks" "cat > $QWF <<'EOF'
b

## Open questions

- [ ] $WHOLE
EOF
gh issue create --title \"Is it right?\" --body-file $QWF $M $P $C
echo \"Did it file?\""
denies "#4757 a body in a variable is judged from the command" "BODY=\"b

## Open questions

- [ ] Keep the old flag?\"
gh issue create --title t --body \"\$BODY\" $M $P $C"
allows "#4757 and passes with a whole item" "BODY=\"b

## Open questions

- [ ] $WHOLE\"
gh issue create --title t --body \"\$BODY\" $M $P $C"
# A section the section rule finds is one this rule reads or says it cannot: it never passes a
# create as if the section held no question because of how the command spells the body.
denies "#4757 a body in a variable that opens with the heading is judged too" "BODY=\"## Open questions

- [ ] Keep the old flag?\"
gh issue create --title t --body \"\$BODY\" $M $P $C"
allows "#4757 and passes with a whole item" "BODY=\"## Open questions

- [ ] $WHOLE\"
gh issue create --title t --body \"\$BODY\" $M $P $C"
allows "#4757 and with None" "BODY='## Open questions

None'
gh issue create --title t --body \"\$BODY\" $M $P $C"
denies "#4757 a section spelled so the lines under it cannot be read is refused, never passed unread" "echo \"## Open questions\" > $QWF; echo \"- [ ] Keep the old flag?\" >> $QWF
gh issue create --title t --body-file $QWF $M $P $C"
says "#4757 saying the gate could not read it" "could not read the lines under" "echo \"## Open questions\" > $QWF; echo \"- [ ] Keep the old flag?\" >> $QWF
gh issue create --title t --body-file $QWF $M $P $C"
says "#4757 and how to write the body so it can" "on a line of its own" "echo \"## Open questions\" > $QWF; echo \"- [ ] Keep the old flag?\" >> $QWF
gh issue create --title t --body-file $QWF $M $P $C"
omits "#4757 a section it read is never called unread" "could not read the lines under" "$(qcreate '- [ ] Keep the old flag?')"
says "#4757 of two creates, only the one whose question lacks is counted" "would file 1 issue " "$(qcreate "- [ ] $WHOLE") && $(qcreate '- [ ] Keep the old flag?')"
allows "#4757 the rule has the section's own visible override" "SKIP_OPEN_QUESTIONS_CHECK=1 $(qcreate '- [ ] Keep the old flag?')"
denies "#4757 and that override waives nothing else" "SKIP_OPEN_QUESTIONS_CHECK=1 gh issue create --title t --body \"## Open questions

- [ ] Keep the old flag?\" $M $C"
says "#4757 the override named is the section's" "SKIP_OPEN_QUESTIONS_CHECK=1 <the same command>" "$(qcreate '- [ ] Keep the old flag?')"
# Two creates in one command can fail one Open questions rule each: one whose body file holds a
# question with no choices, one with no section. The override the two rules share is named once.
QTF="$TMP_DIR/q-two-creates.md"
printf 'b\n\n## Open questions\n\n- [ ] Keep the old flag?\n' > "$QTF"
QTWO="gh issue create --title t --body-file $QTF $M $P $C && gh issue create --title t --body b $M $P $C"
says "#4757 two creates can fail the two Open questions rules between them" "missing choices and a recommended answer on each open question, an Open questions section." "$QTWO"
omits "#4757 and are told the one override the rules share once" "SKIP_OPEN_QUESTIONS_CHECK=1 / SKIP_OPEN_QUESTIONS_CHECK=1" "$QTWO"
says "#4757 and are still told it" "SKIP_OPEN_QUESTIONS_CHECK=1 <the same command>" "$QTWO"
# Only a create is judged: an old issue's body is edited as it is, and a comment is no issue.
allows "#4757 an edit of an issue's body is never judged" "gh issue edit 5 --body \"b

## Open questions

- [ ] Keep the old flag?\""
allows "#4757 nor a comment" "gh issue comment 5 --body \"## Open questions

- [ ] Keep the old flag?\""
allows "#4757 nor a pull request" "gh pr create --title t --body \"## Open questions

- [ ] Keep the old flag?\""
says "#4757 a create with no section is told the whole shape at once" "Recommended: <one of the choices>, since <why>" "gh issue create --title t --body b $M $P $C"

# The items of a section, on the one committed set of cases mod-kit's reader is held to as well
# (mods/mod-kit/tests/openquestions-item-fixtures.ts, L26). The count first, so a set read as empty
# cannot pass.
ITEM_FIXTURES="$DIR/../mods/mod-kit/tests/openquestions-item-fixtures.ts"
item_out="$(sed -n '/^export const ITEM_FIXTURES = /,/^]/p' "$ITEM_FIXTURES" | sed '1s/^export const ITEM_FIXTURES = //' |
  GATE="$DIR/issue_field_gate.py" python3 -c '
import importlib.util, json, os, sys
s = importlib.util.spec_from_file_location("gate", os.environ["GATE"])
g = importlib.util.module_from_spec(s)
s.loader.exec_module(g)
cases = json.load(sys.stdin)
print("COUNT %d" % len(cases))
for c in cases:
    got = g.open_items(c["body"])
    print("%s %s (got %s, expected %s)" % ("ok" if got == c["items"] else "BAD", c["name"], json.dumps(got), json.dumps(c["items"])))
' 2>&1)"
item_count="$(printf '%s\n' "$item_out" | sed -n 's/^COUNT //p')"
item_cases="$(grep -c '"name":' "$ITEM_FIXTURES")"
if [[ "${item_cases:-0}" -gt 0 && "${item_count:-}" == "$item_cases" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #4757 all ${item_cases:-0} shared item cases were read (got ${item_count:-none}: $item_out)"; fi
# And every one read was decided: a reader that stops part way prints fewer verdicts than cases.
item_decided="$(printf '%s\n' "$item_out" | grep -c -E '^(ok|BAD) ')"
if [[ "$item_decided" == "${item_cases:-0}" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #4757 all ${item_cases:-0} shared item cases were decided (got $item_decided: $item_out)"; fi
while IFS= read -r line; do
  case "$line" in
    ok\ *) pass=$((pass + 1)) ;;
    BAD\ *) fail=$((fail + 1)); echo "FAIL: #4757 shared item case: ${line#BAD }" ;;
  esac
done <<<"$item_out"

# The check a question is held to is sleep_note's own (lib/sleep-report.py). Without that file the
# gate cannot judge a question, and says so rather than passing it or failing whole; a create with
# no question to judge never needs it.
NOLIB="$TMP_DIR/no-sleep-report"
mkdir -p "$NOLIB"
cp "$HOOK" "$DIR/issue_field_gate.py" "$DIR/gh_issue_scan.py" "$NOLIB/"
cp -RL "$DIR/lib" "$NOLIB/lib"
rm "$NOLIB/lib/sleep-report.py"
nolib() { printf '%s' "$1" | python3 -c 'import sys, json; json.dump({"tool_name": "Bash", "tool_input": {"command": sys.stdin.read()}}, sys.stdout)' \
  | env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID bash "$NOLIB/require-issue-fields.sh" 2>&1; }
nolib_out="$(nolib "$(qcreate "- [ ] $WHOLE")")"
if [[ "$nolib_out" == *'"deny"'* && "$nolib_out" == *"lib/sleep-report.py"* && "$nolib_out" != *"DID NOT RUN"* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #4757 without lib/sleep-report.py a question is refused, naming the file (got: ${nolib_out:-<silence>})"; fi
nolib_out="$(nolib "gh issue create --title t --body b $ALL")"
if [[ -z "$nolib_out" ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #4757 without lib/sleep-report.py a create with no question still passes in silence (got: $nolib_out)"; fi

# ---------------------------------------------------------------------------
# The session that filed it (claude-config#536). Three sessions worked one repo on 2026-09-21 and
# one sent a warning to the wrong session, because nothing on a filed issue says who filed it.
# Commits and pull requests already carry a Claude-Session line; a create now has to as well, and
# the refusal names the exact line, read from the environment Claude Code gives every hook.
# ---------------------------------------------------------------------------
ALL="$M $P $C $Q"
SESSION_ENV="CLAUDE_CODE_BRIDGE_SESSION_ID=session_01AbCdEf CLAUDE_CODE_SESSION_ID=11111111-2222-3333-4444-555555555555"
denies "#536 a create with no session line is refused inside a session" "gh issue create --title t --body b $ALL"
says "#536 and the refusal names the exact line, as a link" "Claude-Session: https://claude.ai/code/session_01AbCdEf" "gh issue create --title t --body b $ALL"
allows "#536 a body carrying the session line passes" "gh issue create --title t --body \"b

Claude-Session: https://claude.ai/code/session_01AbCdEf\" $ALL"
allows "#536 the line in a heredoc body passes too" "gh issue create --title t $ALL --body \"\$(cat <<'EOF'
b

Claude-Session: https://claude.ai/code/session_01AbCdEf
EOF
)\""
BODYF="$TMP_DIR/body.md"
printf 'b\n\nClaude-Session: https://claude.ai/code/session_01AbCdEf\n' > "$BODYF"
allows "#536 a body file carrying the line passes" "gh issue create --title t --body-file $BODYF $ALL"
printf 'b\n' > "$BODYF"
denies "#536 a body file without the line is refused" "gh issue create --title t --body-file $BODYF $ALL"
# A body file the same command writes (claude-config#1246). The gate runs before the command does, so
# the file is not there yet, or holds an older body, and reading the disk let #1242 through with no
# line. When the command writes the file from text it shows (a heredoc, echo, printf), that text is
# the body, and the line is in it only if it is somewhere in the command.
NEWF="$TMP_DIR/written-by-the-command.md"
denies "#1246 a heredoc written body file without the line is refused" "cat > $NEWF <<'EOF'
b
EOF
gh issue create --title t --body-file $NEWF $ALL"
allows "#1246 a heredoc written body file carrying the line passes" "cat > $NEWF <<'EOF'
b

Claude-Session: https://claude.ai/code/session_01AbCdEf
EOF
gh issue create --title t --body-file $NEWF $ALL"
denies "#1246 the redirect may follow the heredoc opener" "cat <<'EOF' > $NEWF
b
EOF
gh issue create --title t --body-file $NEWF $ALL"
denies "#1246 a body file written by printf without the line is refused" "printf 'b\n' > $NEWF && gh issue create --title t --body-file $NEWF $ALL"
denies "#1246 a body file written by echo without the line is refused" "echo b > \"$NEWF\"; gh issue create --title t -F $NEWF $ALL"
denies "#1246 a body file written by tee from a heredoc is refused" "tee $NEWF >/dev/null <<'EOF'
b
EOF
gh issue create --title t --body-file $NEWF $ALL"
printf 'b\n\nClaude-Session: https://claude.ai/code/session_01AbCdEf\n' > "$BODYF"
denies "#1246 an older body on disk does not answer for the one the command writes over it" "cat > $BODYF <<'EOF'
b
EOF
gh issue create --title t --body-file $BODYF $ALL"
allows "#1246 text appended to a body that carries the line keeps it" "echo more >> $BODYF && gh issue create --title t --body-file $BODYF $ALL"
printf 'b\n' > "$BODYF"
denies "#1246 text appended to a body without the line does not add it" "echo more >> $BODYF && gh issue create --title t --body-file $BODYF $ALL"
# What the gate cannot see the text of, it does not judge: the line can come from a script, a
# substitution or a variable, and a refusal there would be a false block.
allows "#1246 a body file a script writes is not judged" "bash make-body.sh > $NEWF && gh issue create --title t --body-file $NEWF $ALL"
allows "#1246 a heredoc that expands a substitution is not judged" "cat > $NEWF <<EOF
b

\$(bash ~/.claude/hooks/lib/claude-session-line.sh)
EOF
gh issue create --title t --body-file $NEWF $ALL"
allows "#1246 printf of a variable is not judged" "printf '%s\n' \"\$BODY\" > $NEWF && gh issue create --title t --body-file $NEWF $ALL"
# Reversed by claude-config#1416: a body file nothing in the command writes and the gate cannot read
# is refused, naming the path, rather than passed. gh cannot file from it either.
denies "#1416 a body file nothing in the command writes, and that does not exist, is refused" "gh issue create --title t --body-file $TMP_DIR/never-written.md $ALL"
# A body read from standard input is judged by the command text alone, as it always was: the
# line has to be in the text the command pipes or feeds in.
denies "#1246 a heredoc body on standard input without the line is refused" "gh issue create --title t -F - $ALL <<'EOF'
b
EOF"
denies "#1246 a body piped in from printf without the line is refused" "printf 'b\n' | gh issue create --title t --body-file - $ALL"
# The attached spellings name standard input too, and are judged the same way, not as a file
# called "-" that cannot be opened (lessons review of #1260).
denies "#1246 --body-file=- is standard input, judged by the command text" "printf 'b\n' | gh issue create --title t --body-file=- $ALL"
denies "#1246 -F- is standard input, judged by the command text" "printf 'b\n' | gh issue create --title t -F- $ALL"
allows "#1246 --body-file=- with the line in the piped text passes" "printf 'b\n\nClaude-Session: https://claude.ai/code/session_01AbCdEf\n' | gh issue create --title t --body-file=- $ALL"
allows "#1246 a heredoc body on standard input carrying the line passes" "gh issue create --title t -F - $ALL <<'EOF'
b

Claude-Session: https://claude.ai/code/session_01AbCdEf
EOF"
allows "#536 the line has its own visible override" "SKIP_SESSION_LINE_CHECK=1 gh issue create --title t --body b $ALL"
denies "#536 and that override waives nothing else" "SKIP_SESSION_LINE_CHECK=1 gh issue create --title t --body b $M $C"
# A session with no claude.ai link is named by its local id, which is what Claude Code gives every
# hook, measured 2026-09-23 on a headless run.
SESSION_ENV="CLAUDE_CODE_SESSION_ID=11111111-2222-3333-4444-555555555555"
says "#536 with no link the local session id is the line" "Claude-Session: local 11111111-2222-3333-4444-555555555555" "gh issue create --title t --body b $ALL"
# A value that is not the shape of an id is not repeated into a filed issue.
SESSION_ENV="CLAUDE_CODE_SESSION_ID=not-an-id"
allows "#536 with no usable session identity the rule stands down rather than guess" "gh issue create --title t --body b $ALL"
SESSION_ENV=""
allows "#536 outside a session (CI, a plain shell) the rule does not apply" "gh issue create --title t --body b $ALL"

# ---------------------------------------------------------------------------
# A body file the gate cannot read (claude-config#1416). slate#3924 and #3925 were filed
# with a body holding only the session line, from --body-file "$D/i7.md" in a Bash call where $D was
# never set (variables do not carry between calls), and the gate passed it because it fails open on
# a file it cannot open. A path naming a variable this command does not set, a file that does not
# exist, and an empty file are each refused now, naming the path as the gate saw it and why. The
# other three fields are satisfied and the body carries no section in the command, so a refusal here
# is the body file's.
# ---------------------------------------------------------------------------
FC="$M $P $C"
U='$ISSUE1416_UNSET_DIR'   # a variable nothing sets, written as the command spells it
mkdir -p "$TMP_DIR/sub"
GOOD="$TMP_DIR/good.md"
printf 'b\n\n## Open questions\n\nNone\n' > "$GOOD"
EMPTYF="$TMP_DIR/empty.md"
: > "$EMPTYF"
BLANKF="$TMP_DIR/blank.md"
printf '  \n\n' > "$BLANKF"
denies "#1416 a path through a variable this command never sets is refused" "gh issue create --title t --body-file \"$U/i7.md\" $FC"
says "#1416 naming the path as the gate saw it" "$U/i7.md" "gh issue create --title t --body-file \"$U/i7.md\" $FC"
says "#1416 and saying the variable is not set in this command" "ISSUE1416_UNSET_DIR is not set in this command" "gh issue create --title t --body-file \"$U/i7.md\" $FC"
says "#1416 in the one message beside the gate's other refusals" "a milestone, a body file it can read" "gh issue create --title t --body-file \"$U/i7.md\" $P $C"
denies "#1416 the braced spelling is the same variable" "gh issue create --title t --body-file \"\${ISSUE1416_UNSET_DIR}/i7.md\" $FC"
denies "#1416 --body-file=path is the same flag" "gh issue create --title t --body-file=\"$U/i7.md\" $FC"
denies "#1416 -F path is the same flag" "gh issue create --title t -F \"$U/i7.md\" $FC"
denies "#1416 -Fpath is the same flag" "gh issue create --title t -F\"$U/i7.md\" $FC"
# A variable the same command sets before the create is the value the shell will use.
allows "#1416 a variable set earlier in the same command is followed" "D=$TMP_DIR; gh issue create --title t --body-file \"\$D/good.md\" $FC"
allows "#1416 an exported one too" "export D=$TMP_DIR && gh issue create --title t --body-file \"\$D/good.md\" $FC"
allows "#1416 one set from another variable the command set" "A=$TMP_DIR; D=\"\$A\"; gh issue create --title t --body-file \"\$D/good.md\" $FC"
denies "#1416 a variable set earlier, naming a file that does not exist, is refused" "D=$TMP_DIR; gh issue create --title t --body-file \"\$D/missing.md\" $FC"
says "#1416 and says the file does not exist, with the path as the shell would read it" "$TMP_DIR/missing.md does not exist" "D=$TMP_DIR; gh issue create --title t --body-file \"\$D/missing.md\" $FC"
# The shell expands a create's arguments before an assignment in front of that create applies.
denies "#1416 an assignment prefixed to the create itself does not reach its arguments" "D=$TMP_DIR gh issue create --title t --body-file \"\$D/good.md\" $FC"
# An assignment in a subshell ends with it.
denies "#1416 an assignment inside a subshell does not outlive it" "(D=$TMP_DIR); gh issue create --title t --body-file \"\$D/good.md\" $FC"
# A variable set from something only running the command can tell, with no write here to judge.
denies "#1416 a variable set from a command substitution, file not written here, is refused" "D=\$(mktemp -d); gh issue create --title t --body-file \"\$D/b.md\" $FC"
says "#1416 and says the gate cannot read what it was set to" "D is set in this command from something the gate cannot read" "D=\$(mktemp -d); gh issue create --title t --body-file \"\$D/b.md\" $FC"
denies "#1416 a path holding a command substitution is refused" "gh issue create --title t --body-file \"\$(git rev-parse --show-toplevel)/b.md\" $FC"
# But a body file the command itself writes is still judged from the command (#1246), however its
# path is spelled, since the file is the one the command makes.
allows "#1416 a file under an unresolvable variable, written by this command from shown text, is judged from the text" "D=\$(mktemp -d); cat > \"\$D/b.md\" <<'EOF'
b

## Open questions

None
EOF
gh issue create --title t --body-file \"\$D/b.md\" $FC"
denies "#1416 and the same without the section is refused for the section, not the file" "D=\$(mktemp -d); cat > \"\$D/b.md\" <<'EOF'
b
EOF
gh issue create --title t --body-file \"\$D/b.md\" $FC"
omits "#1416 the file rule does not fire on a file the command writes" "a body file it can read" "D=\$(mktemp -d); cat > \"\$D/b.md\" <<'EOF'
b
EOF
gh issue create --title t --body-file \"\$D/b.md\" $FC"
# A variable the command fills in as it runs (a for or read loop's, a function's \$1) has no value
# the gate can know, but the files it could name can be looked for. Measured on 2026-10-20 across
# every past create with a body file in this Mac's transcripts: 4 of about 400 used one of these
# shapes, each a real filing loop. One of them passes while some non-empty file matches, and is
# refused when none could.
allows "#1416 a for loop's variable naming files that exist passes" "for k in good; do gh issue create --title t --body-file \"$TMP_DIR/\$k.md\" $FC; done"
allows "#1416 a read loop's variable too" "printf 'good\n' | while IFS=\$'\t' read -r k t; do gh issue create --title t --body-file \"$TMP_DIR/\$k.md\" $FC; done"
allows "#1416 a function's positional parameter too" "f() { gh issue create --title \"\$1\" --body-file \"$TMP_DIR/\$2.md\" $FC; }
f T good"
denies "#1416 a loop variable no file could match is refused" "for k in a b; do gh issue create --title t --body-file \"$TMP_DIR/nothing-\$k.md\" $FC; done"
says "#1416 and says no file matches, showing the pattern" "no file matches $TMP_DIR/nothing-*.md" "for k in a b; do gh issue create --title t --body-file \"$TMP_DIR/nothing-\$k.md\" $FC; done"
mkdir -p "$TMP_DIR/only-empty"
: > "$TMP_DIR/only-empty/e.md"
denies "#1416 a pattern only an empty file matches is refused" "for k in e; do gh issue create --title t --body-file \"$TMP_DIR/only-empty/\$k.md\" $FC; done"
# Home: ~ and \$HOME read as the shell would, from the environment the gate is given.
SESSION_ENV="HOME=$TMP_DIR"
allows "#1416 ~ is home" "gh issue create --title t --body-file ~/good.md $FC"
allows "#1416 \$HOME is home" "gh issue create --title t --body-file \"\$HOME/good.md\" $FC"
allows "#1416 \${HOME} is home" "gh issue create --title t --body-file \"\${HOME}/good.md\" $FC"
denies "#1416 a file missing from home is refused" "gh issue create --title t --body-file \"\$HOME/missing.md\" $FC"
SESSION_ENV=""
# Present but empty: gh would file a blank body.
denies "#1416 an empty body file is refused" "gh issue create --title t --body-file $EMPTYF $FC"
says "#1416 and says it is empty" "$EMPTYF is empty" "gh issue create --title t --body-file $EMPTYF $FC"
denies "#1416 a body file of only blank lines is refused as empty" "gh issue create --title t --body-file $BLANKF $FC"
says "#1416 a missing literal path says it does not exist" "$TMP_DIR/never-written.md does not exist" "gh issue create --title t --body-file $TMP_DIR/never-written.md $FC"
# A readable file holding the section passes, as it always did.
allows "#1416 a readable body file passes" "gh issue create --title t --body-file $GOOD $FC"
# Relative paths are read against the command's working directory, which Claude Code reports in the
# payload, and against any cd the command makes before the create.
PAYLOAD_CWD="$TMP_DIR"
allows "#1416 a relative path is read against the command's working directory" "gh issue create --title t --body-file good.md $FC"
allows "#1416 ./ too" "gh issue create --title t --body-file ./good.md $FC"
PAYLOAD_CWD="$TMP_DIR/sub"
denies "#1416 a relative path missing from the working directory is refused" "gh issue create --title t --body-file good.md $FC"
says "#1416 and names where it looked" "$TMP_DIR/sub/good.md does not exist" "gh issue create --title t --body-file good.md $FC"
allows "#1416 ../ from the working directory" "gh issue create --title t --body-file ../good.md $FC"
PAYLOAD_CWD="/"
allows "#1416 a cd earlier in the command moves where a relative path is read" "cd $TMP_DIR && gh issue create --title t --body-file good.md $FC"
allows "#1416 a relative cd from the working directory" "cd ${TMP_DIR#/} && gh issue create --title t --body-file good.md $FC"
allows "#1416 a cd through a variable the command set" "D=$TMP_DIR; cd \"\$D\"; gh issue create --title t --body-file good.md $FC"
denies "#1416 a cd to a directory without the file is refused" "cd $TMP_DIR/sub && gh issue create --title t --body-file good.md $FC"
denies "#1416 a cd inside a subshell does not move the create after it" "(cd $TMP_DIR) && gh issue create --title t --body-file good.md $FC"
denies "#1416 a cd the gate cannot follow leaves a relative path unresolved" "cd - && gh issue create --title t --body-file good.md $FC"
allows "#1416 an absolute path does not depend on a cd the gate cannot follow" "cd - && gh issue create --title t --body-file $GOOD $FC"
PAYLOAD_CWD=""
# Standard input is judged by the command text, as it always was (#1246), never as a file called -.
allows "#1416 -F - with the section on standard input still passes" "gh issue create --title t -F - $FC <<'EOF'
b

## Open questions

None
EOF"
omits "#1416 and standard input is never a body file it cannot read" "a body file it can read" "printf 'b\n' | gh issue create --title t --body-file=- $FC"
# Two creates in one command: each unreadable path is named once, in the one message.
says "#1416 both creates' paths are named" "$TMP_DIR/never-written.md does not exist" "gh issue create --title a --body-file \"$U/i7.md\" $FC && gh issue create --title b --body-file $TMP_DIR/never-written.md $FC"
says "#1416 and the first one too" "$U/i7.md" "gh issue create --title a --body-file \"$U/i7.md\" $FC && gh issue create --title b --body-file $TMP_DIR/never-written.md $FC"
# Its own visible override, waiving only this rule.
allows "#1416 the rule has its own visible override" "SKIP_BODY_FILE_CHECK=1 gh issue create --title t --body-file \"$U/i7.md\" $FC"
denies "#1416 and that override waives nothing else" "SKIP_BODY_FILE_CHECK=1 gh issue create --title t --body-file \"$U/i7.md\" $P $C"

# ---------------------------------------------------------------------------
# The same body file reader on every gh command that posts a description or a comment from one
# (claude-config#1435). gh refuses a missing file itself, but takes an empty one: gh issue edit and
# gh pr edit then blank the description already there, gh pr create opens a pull request with none,
# and a comment posts whatever the wrong file holds. Only the body file rule applies to them: the
# milestone, priority, category, Open questions and session rules are about filing an issue.
# ---------------------------------------------------------------------------
PLAIN="$TMP_DIR/plain.md"
printf 'a description with no Open questions section\n' > "$PLAIN"
denies "#1435 gh issue edit through a variable this command never sets is refused" "gh issue edit 5 --body-file \"$U/i7.md\""
denies "#1435 gh issue edit with an empty body file is refused" "gh issue edit 5 --body-file $EMPTYF"
denies "#1435 gh pr create with an empty body file is refused" "gh pr create --title t --body-file $EMPTYF"
denies "#1435 gh pr create through an unset variable is refused" "gh pr create --title t --body-file \"$U/i7.md\""
denies "#1435 gh pr edit with -F naming an empty file is refused" "gh pr edit 5 -F $EMPTYF"
# A missing file is gh's own to refuse on these: it stops with "no such file" before any request
# (measured 2026-10-20 on gh 2.89.0, each of the six). Refusing it here too only refused commands that
# write the file through a script the gate cannot read: 10 of about 1550 past ones.
allows "#1435 a missing file is left to gh on these commands" "gh pr edit 5 -F $TMP_DIR/never-written.md"
allows "#1435 so a body file a script in the same command writes passes" "python3 -c \"open('$TMP_DIR/script-1435.md', 'w').write('x')\" && gh issue edit 5 --body-file $TMP_DIR/script-1435.md"
allows "#1435 a loop pattern no file matches at all is left to gh too" "for k in 1 2; do gh issue edit \$k --body-file \"$TMP_DIR/nothing-\$k.md\"; done"
denies "#1435 but a loop pattern only empty files match is refused" "for k in e; do gh pr comment 5 -F \"$TMP_DIR/only-empty/\$k.md\"; done"
denies "#1435 gh issue create still refuses a missing file (#1416)" "gh issue create --title t --body-file $TMP_DIR/never-written.md $FC"
denies "#1435 gh issue comment with an empty body file is refused" "gh issue comment 5 --body-file $EMPTYF"
denies "#1435 gh pr comment with an empty body file is refused" "gh pr comment 5 -F $BLANKF"
denies "#1435 behind -R and rtk it is the same command" "rtk gh -R o/x pr create --title t --body-file $EMPTYF"
says "#1435 the message names the command" "gh pr create" "gh pr create --title t --body-file $EMPTYF"
says "#1435 and the path and why" "$EMPTYF is empty" "gh pr create --title t --body-file $EMPTYF"
says "#1435 and the override for this rule" "SKIP_BODY_FILE_CHECK=1" "gh issue edit 5 --body-file $EMPTYF"
omits "#1435 the issue rules never speak about an edit" "a milestone" "gh issue edit 5 --body-file $EMPTYF"
omits "#1435 nor about a pull request" "Open questions" "gh pr create --title t --body-file $EMPTYF"
omits "#1435 nor does it say an issue is being filed" "would file" "gh pr create --title t --body-file $EMPTYF"
allows "#1435 a readable body file with no section and no session line passes on gh pr create" "gh pr create --title t --body-file $PLAIN"
allows "#1435 and on gh issue edit" "gh issue edit 5 --body-file $PLAIN"
allows "#1435 and on a comment" "gh pr comment 5 -F $PLAIN"
allows "#1435 standard input is not a file" "printf 'b\n' | gh pr create --title t --body-file -"
allows "#1435 a file the command writes from shown text is judged from the command" "cat > $TMP_DIR/pr-1435.md <<'EOF'
a body
EOF
gh pr create --title t --body-file $TMP_DIR/pr-1435.md"
allows "#1435 its own override" "SKIP_BODY_FILE_CHECK=1 gh pr create --title t --body-file $EMPTYF"
allows "#1435 --help posts nothing" "gh pr create --help --body-file $EMPTYF"
# An empty body is a legitimate value for these, or gh refuses one itself, so they are not judged.
allows "#1435 gh pr merge's body file is a commit message, which may be empty" "gh pr merge 5 --squash --body-file $EMPTYF"
allows "#1435 gh pr review refuses a blank comment itself" "gh pr review 5 --comment -F $EMPTYF"
allows "#1435 gh release create's notes file is not judged" "gh release create v1 --notes-file $EMPTYF"
# A create and a pull request in one command: one message, each rule named once.
says "#1435 a create missing a milestone and a pr with an empty file: the milestone" "a milestone" "gh issue create --title t $P $C $Q && gh pr create --title t --body-file $EMPTYF"
says "#1435 and the pr's file" "$EMPTYF is empty" "gh issue create --title t $P $C $Q && gh pr create --title t --body-file $EMPTYF"
says "#1435 and names the pr" "gh pr create" "gh issue create --title t $P $C $Q && gh pr create --title t --body-file $EMPTYF"
says "#1435 the issue's header names only what the issue misses, not the pr's file" "would file 1 issue missing a milestone. Every" "gh issue create --title t $P $C $Q && gh pr create --title t --body-file $EMPTYF"
omits "#1435 an edit clause only where an edit is refused" "an edit would blank" "gh pr create --title t --body-file $EMPTYF"
says "#1435 and there when one is" "an edit would blank the description already there" "gh pr edit 5 --body-file $EMPTYF"

# ---------------------------------------------------------------------------
# Four shapes the #1416 reader refused although the command works (claude-config#1436), each
# narrowed where the command shows the answer, and still refused where it does not.
# ---------------------------------------------------------------------------
# 1. A loop's or function's value holding a /: the value may span directories.
mkdir -p "$TMP_DIR/deep/a/b" "$TMP_DIR/only-empty/sub"
cp "$GOOD" "$TMP_DIR/deep/a/x.md"
cp "$GOOD" "$TMP_DIR/deep/a/b/y.md"
: > "$TMP_DIR/only-empty/sub/e2.md"
allows "#1436 a for loop value holding a / names a file one directory down" "for k in a/x; do gh issue create --title t --body-file \"$TMP_DIR/deep/\$k.md\" $FC; done"
allows "#1436 two directories down" "for k in a/b/y; do gh issue create --title t --body-file \"$TMP_DIR/deep/\$k.md\" $FC; done"
allows "#1436 a function's argument holding a /" "f() { gh issue create --title t --body-file \"$TMP_DIR/deep/\$1.md\" $FC; }
f a/x"
denies "#1436 a pattern only empty files match, at any depth, is still refused" "for k in e sub/e2; do gh issue create --title t --body-file \"$TMP_DIR/only-empty/\$k.md\" $FC; done"
denies "#1436 a pattern nothing matches at any depth is still refused" "for k in a/q; do gh issue create --title t --body-file \"$TMP_DIR/deep/\$k.txt\" $FC; done"
# 2. A variable the hook's environment does not hold: every Bash call starts from that same
# environment (Claude Code's shell snapshot adds only PATH), so it is unset there too. Still refused,
# and the reason says so and names the override on its own line.
says "#1436 an unset variable's reason names a profile variable that is not exported" "without export" "gh issue create --title t --body-file \"$U/i7.md\" $FC"
says "#1436 and the override, in the reason itself" "is set where the command runs, re-run with SKIP_BODY_FILE_CHECK=1" "gh issue create --title t --body-file \"$U/i7.md\" $FC"
# 3. cd -, popd, and pushd are followed when the command itself shows where they go back to.
PAYLOAD_CWD="/"
allows "#1436 cd - after two cds goes back to the first" "cd $TMP_DIR && cd $TMP_DIR/sub && cd - && gh issue create --title t --body-file good.md $FC"
denies "#1436 and a cd - to a directory without the file is refused" "cd $TMP_DIR/sub && cd $TMP_DIR && cd - && gh issue create --title t --body-file good.md $FC"
allows "#1436 popd goes back to where pushd left" "cd $TMP_DIR && pushd sub && popd && gh issue create --title t --body-file good.md $FC"
allows "#1436 two pushds and one popd" "pushd $TMP_DIR && pushd sub && popd && gh issue create --title t --body-file good.md $FC"
denies "#1436 a popd with no pushd in this command is still refused" "popd && gh issue create --title t --body-file good.md $FC"
says "#1436 and says which directory cannot be told" "cannot tell which directory" "popd && gh issue create --title t --body-file good.md $FC"
denies "#1436 a cd to a substitution is still refused" "cd \"\$(git rev-parse --show-toplevel)\" && gh issue create --title t --body-file good.md $FC"
# 4. A file written before a later cd is the file in the directory it was written from.
PAYLOAD_CWD="$TMP_DIR"
allows "#1436 a file written, then a cd, then read by a path back to it" "cat > fresh-1436.md <<'EOF'
b

## Open questions

None
EOF
cd sub && gh issue create --title t --body-file ../fresh-1436.md $FC"
denies "#1436 the same spelling read from another directory is a different file, and refused" "cat > fresh-1436.md <<'EOF'
b

## Open questions

None
EOF
cd sub && gh issue create --title t --body-file fresh-1436.md $FC"
allows "#1436 a write in a subshell's cd is read where it was written" "(cd sub && cat > fresh-1436b.md <<'EOF'
b

## Open questions

None
EOF
) && gh issue create --title t --body-file sub/fresh-1436b.md $FC"
PAYLOAD_CWD=""

# The shared line maker, which the milestone and discussion scripts use too, so one spelling of the
# line exists (L41).
LINE_LIB="$DIR/lib/claude-session-line.sh"
got="$(env -u CLAUDE_CODE_SESSION_ID CLAUDE_CODE_BRIDGE_SESSION_ID=session_01AbCdEf bash "$LINE_LIB" 2>/dev/null)"
[ "$got" = "Claude-Session: https://claude.ai/code/session_01AbCdEf" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: #536 the line maker prints the link line (got [$got])"; }
env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID bash "$LINE_LIB" >/dev/null 2>&1 \
  && { fail=$((fail + 1)); echo "FAIL: #536 the line maker exits non zero with no session"; } || pass=$((pass + 1))
for script in "$DIR/../skills/milestone/create-milestone.sh" "$DIR/../skills/plan-council/post-discussion.sh"; do
  if grep -q 'claude-session-line.sh' "$script"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: #536 $(basename "$script") files issues without the session line"; fi
done

# ============================ a redirection in front of gh (claude-config#2235) ============================
# The shell takes a redirection out of a command before it finds the name, so `2>/dev/null gh issue
# create` files an issue. The scan cut it into `2`, `>`, `/dev/null` and wrote the words back quoted,
# so the gate read a command named 2 and let an unmilestoned create through. Each case is also run
# through a copy of the hooks whose reader reads the redirection the old way, which must let it
# through, so every case is one the fix decides.
for v in rejoin glue; do
  if python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$TMP_DIR/loose-$v" "$v"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: #2235 the $v copy of the hooks could not be made"; fi
done
redirected() { # redirected <description> <command> <loose copy>...
  local name="$1" cmd="$2" v out
  shift 2
  denies "#2235 $name" "$cmd"
  for v in "$@"; do
    out="$(HOOK="$TMP_DIR/loose-$v/require-issue-fields.sh" run "$cmd")"
    if [[ "$out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
      fail=$((fail + 1)); echo "FAIL: #2235 the $v copy should let it through, or the case decides nothing: $name"; fi
  done
}
redirected "no milestone, behind an error redirection" "2>/dev/null gh issue create --title \"T\" $P $C" rejoin glue
redirected "no priority, behind an output redirection" "> /dev/null gh issue create --title \"T\" $M $C" rejoin
redirected "no category, behind input" "</dev/null gh issue create --title \"T\" $M $P" rejoin
redirected "no milestone, behind an assignment and a redirection" "A=1 2>&1 gh issue create --title \"T\" $P $C" rejoin glue
redirected "no milestone, in a later segment behind a redirection" "true && 2>/dev/null gh issue create --title \"T\" $P $C" rejoin glue
allows "#2235 control: a complete create behind a redirection" "2>/dev/null gh issue create --title \"T\" $ALL"
allows "#2235 control: a number then a space runs a command named 2" "2 >/dev/null gh issue create --title \"T\" $P $C"

# ============================ a redirection glued to a word, and a function's body (claude-config#3252) ============================
# `gh>/dev/null issue create` files an issue. The reader split on spaces only, so the gate saw a
# program named gh>/dev/null, or a subcommand named 2>/dev/null or issue>/dev/null, and the first
# command of a function's body as a program named f(), and let an unmilestoned create through.
denies "#3252 no milestone, a redirection glued to gh" "gh>/dev/null issue create --title \"T\" $P $C"
denies "#3252 no priority, a redirection glued to issue" "gh issue>/dev/null create --title \"T\" $M $C"
denies "#3252 no milestone, a redirection between gh and issue" "gh 2>/dev/null issue create --title \"T\" $P $C"
# Refused before the reader fix too (seen beside main's reader, 2026-11-19), so these two are controls.
denies "#3252 control: no category, a redirection glued to create" "gh issue create>/dev/null --title \"T\" $M $P"
denies "#3252 control: no milestone, the first command of a function's body" "f() { gh issue create --title \"T\" $P $C; }; f"
allows "#3252 control: a complete create with a redirection glued to gh" "gh>/dev/null issue create --title \"T\" $ALL"

# ---------------------------------------------------------------------------
# claude-config#3690: a command naming neither issue nor pr leaves before python3 starts. This gate
# runs before every Bash call, and on 2026-11-25 every call started issue_field_gate.py (0.09 s of
# processor time each, most of it python3 starting and compiling the shared reader) to learn that
# `uptime; date` files no issue. While the Mac was busy, that start was part of what took the gates
# on a read only call past their time limits. Every command this gate judges runs gh issue or gh pr,
# so its letters spell issue or pr once quotes, backslashes and line breaks are taken out, or it
# holds a $ or a backtick, whose expansion could spell anything (lib/command-screen.sh). Every other
# command now leaves before python3, with the answer the gate gave it. The rows below pin both
# halves: spellings the gate reads as a create are still refused, and ordinary commands start nothing.
# ---------------------------------------------------------------------------
SHIM3690="$TMP_DIR/shim3690"
mkdir -p "$SHIM3690"
REAL_PY3690="$(command -v python3)"
printf '#!/bin/sh\necho started >> "%s/log"\nexec "%s" "$@"\n' "$SHIM3690" "$REAL_PY3690" > "$SHIM3690/python3"
chmod +x "$SHIM3690/python3"

# starts_python <description> <yes|no> <command>: whether the hook started python3 for this command.
starts_python() {
  local payload got=no
  payload="$(printf '%s' "$3" | python3 -c '
import sys, json
json.dump({"tool_name": "Bash", "tool_input": {"command": sys.stdin.read()}}, sys.stdout)
')"
  : > "$SHIM3690/log"
  printf '%s' "$payload" | env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID PATH="$SHIM3690:$PATH" bash "$HOOK" >/dev/null 2>&1
  [ -s "$SHIM3690/log" ] && got=yes
  if [ "$got" = "$2" ]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (wanted python3 started: $2, got: $got)"; fi
}

# Still judged, and refused. A row naming a joined word spells it nowhere else, so no priority label
# (priority spells pr) and no path under the scratch folder (/private/tmp spells pr): with the screen
# not joining quotes, each of them leaves early and fails (review of #3690).
denies "#3690 a quote inside the group word is still read as a create" "gh is''sue create --title \"T\" $M $C"
denies "#3690 a quoted group word and the new alias are still read as a create" "gh \"issue\" new --title \"T\" $P $C"
denies "#3690 a create inside bash -c is still read" "bash -c 'gh issue create --title T $P $C'"
PAYLOAD_CWD="$TMP_DIR"
denies "#3690 a quote inside pr is still read as a pr create with an empty body file" "gh p''r create --title t --body-file empty.md"
PAYLOAD_CWD=""
denies "#3690 a create with a quote that never closes is still refused" "gh issue create --title 'T $ALL"
# Left early, with the answer the gate gave them.
allows "#3690 uptime; date passes" 'uptime; date'
allows "#3690 a sed of a file passes" "sed -n '40,57p' /tmp/notes.txt"
allows "#3690 a git log passes" 'git log --oneline -3'
starts_python "#3690 uptime; date starts no python3" no 'uptime; date'
starts_python "#3690 a sed of a file starts no python3" no "sed -n '40,57p' /tmp/notes.txt"
starts_python "#3690 a grep with a quoted word starts no python3" no 'grep -n "timeout" /tmp/settings.json | head -20'
# Controls: each command that may name issue or pr still reaches the gate, so the rows above measure
# the early exit and not a shim that never records (L1).
starts_python "#3690 control: gh issue create starts the gate" yes "gh issue create --title \"T\" $ALL"
starts_python "#3690 control: a quote inside the group word starts the gate" yes "gh is''sue create --title \"T\" $M $C"
starts_python "#3690 control: a command holding a \$ starts the gate" yes 'echo "$HOME"'

# The early exit is taken only while python3 and the gate's three files are there (review of
# #3690). With python3 or a gate file missing, a command naming neither issue nor pr must still get
# the notice that the gate did not run, as on main, where every call went to the python3 half and
# that half failed. Each copy below is whole but for the one thing taken away, so lib/push-scope.sh
# and lib/command-screen.sh load and the screen would answer no to `uptime; date`.
# missing_gate <description> <what to take away: a file under the copy, or python3>
missing_gate() {
  local copy="$TMP_DIR/missing-$2" path_for="$PATH" out
  mkdir -p "$copy"
  cp "$HOOK" "$DIR/issue_field_gate.py" "$DIR/gh_issue_scan.py" "$copy/"
  cp -RL "$DIR/lib" "$copy/lib"
  if [ "$2" = python3 ]; then
    # jq stays, so the payload is parsed and the screen is reached: without jq and python3 the
    # payload goes unparsed and never gets that far.
    if ! command -v jq >/dev/null 2>&1; then
      echo "SUITE-PART-UNMEASURED $1 (no jq here, so a missing python3 never reaches the screen)"; return
    fi
    mkdir -p "$copy/bin"
    for b in bash mktemp cat tr printf jq; do ln -sf "$(command -v "$b")" "$copy/bin/$b"; done
    path_for="$copy/bin"
  else
    rm "$copy/$2"
  fi
  out="$(cd "$copy" && printf '{"tool_input":{"command":"uptime; date"}}' \
    | env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID PATH="$path_for" bash "$copy/require-issue-fields.sh" 2>&1)"
  if [[ "$out" == *"ISSUE FIELD GATE DID NOT RUN"* && "$out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (wanted the did not run notice, got: ${out:-<silence>})"; fi
}
missing_gate "#3690 with python3 missing, uptime; date still says the gate did not run" python3
missing_gate "#3690 with issue_field_gate.py missing, uptime; date still says the gate did not run" issue_field_gate.py
missing_gate "#3690 with gh_issue_scan.py missing, uptime; date still says the gate did not run" gh_issue_scan.py
# Without lib/shell-words.py main's python3 half printed nothing for a command naming neither issue
# nor pr (the reader is missing, so it judges by the command's raw words and finds none), so there is
# no notice to keep. What the condition keeps is that half being asked, as on main: it is the one
# that refuses a create it cannot read for want of the reader.
SW_COPY="$TMP_DIR/missing-shell-words"
mkdir -p "$SW_COPY"
cp "$HOOK" "$DIR/issue_field_gate.py" "$DIR/gh_issue_scan.py" "$SW_COPY/"
cp -RL "$DIR/lib" "$SW_COPY/lib"
rm "$SW_COPY/lib/shell-words.py"
: > "$SHIM3690/log"
sw_out="$(printf '{"tool_input":{"command":"uptime; date"}}' \
  | env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID PATH="$SHIM3690:$PATH" bash "$SW_COPY/require-issue-fields.sh" 2>&1)"
if [ -s "$SHIM3690/log" ] && [[ "$sw_out" != *'"deny"'* ]]; then pass=$((pass + 1)); else
  fail=$((fail + 1)); echo "FAIL: #3690 with lib/shell-words.py missing, uptime; date still goes to the python3 half (python3 started: $([ -s "$SHIM3690/log" ] && echo yes || echo no), output: ${sw_out:-<silence>})"; fi

# The hook's own cost on a large command (review of #3690). The command was cut from the parsed
# payload with ${parsed%%$'\x1f'*}, which is quadratic on bash 3.2 (macOS /bin/bash): on 2026-11-27, 15 s of
# processor time for a 306 KB command, past this hook's 15 s limit, where main's copy, which made no
# such cut, took 0.5 s. So the hook, under /bin/bash, on a 300 KB command naming neither issue nor pr,
# must cost no more than three times what main's copy spends on it, its python3 half reading the
# payload, measured in the same run (0.4 s here; the quadratic cut was over thirty times that).
# Processor time, not wall time, so load moves it little; the reference is sampled three times, and
# when those samples spread more than threefold the Mac is too busy to tell and the row says
# UNMEASURED. Under a bash that is not quadratic (bash 5, CI's /bin/bash) the row passes either way.
BIG3690="$TMP_DIR/big3690.json"
python3 -c '
import json, sys
line = "the quick brown fox jumps over the lazy dog, '"'"'quoted'"'"' and \"double\" words here\n"
body = (line * (300 * 1024 // len(line) + 1))[:300 * 1024]
json.dump({"tool_name": "Bash", "tool_input": {"command": "cat > notes.txt <<'"'"'EOF'"'"'\n" + body + "EOF"},
           "cwd": "/w/app"}, open(sys.argv[1], "w"))
' "$BIG3690"
BASH3690=/bin/bash
[ -x "$BASH3690" ] || BASH3690="$(command -v bash)"
cost3690="$(env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID GATE_DIR="$DIR" python3 -c '
import os, resource, signal, subprocess, sys
bash, hook, gate, payload = sys.argv[1:5]
data = open(payload, "rb").read()

def cost(argv, limit):
    """Processor seconds of argv and everything it starts, or None past limit seconds of wall time."""
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    try:
        p.communicate(data, timeout=limit)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
        return None
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    return after.ru_utime - before.ru_utime + after.ru_stime - before.ru_stime

ref = [cost(["python3", gate], 60) for _ in range(3)]
if None in ref or min(ref) <= 0:
    print("UNSURE the python3 half alone could not be timed (%s)" % ref); sys.exit()
if max(ref) > 3 * min(ref):
    print("UNSURE the python3 half alone spread from %.2f to %.2f s, too busy to tell" % (min(ref), max(ref)))
    sys.exit()
bound = 3 * min(ref)
limit = max(10 * bound, 5)
got = []
for _ in range(3):
    c = cost([bash, hook], limit)
    if c is None:
        print("FAIL the hook ran past %.0f s of wall time; main costs %.2f s of processor time" % (limit, min(ref)))
        sys.exit()
    got.append(c)
verdict = "PASS" if min(got) <= bound else "FAIL"
print("%s the hook cost %.2f s against %.2f s for main (bound %.2f s)" % (verdict, min(got), min(ref), bound))
' "$BASH3690" "$HOOK" "$DIR/issue_field_gate.py" "$BIG3690" 2>&1)"
case "$cost3690" in
  PASS*) pass=$((pass + 1)) ;;
  UNSURE*) echo "SUITE-PART-UNMEASURED #3690 a 300 KB command under $BASH3690: ${cost3690#UNSURE }" ;;
  *) fail=$((fail + 1)); echo "FAIL: #3690 a 300 KB command under $BASH3690 costs no more than main (${cost3690#FAIL })" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
