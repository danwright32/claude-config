#!/usr/bin/env bash
# Tests for check-command-rules.sh and its judge command_rules_gate.py (claude-config#5333): a Bash
# command that breaks one of the hard rules of the global CLAUDE.md that a command's own words
# show is refused before it runs, naming what to write, and a command that only mentions one, or
# that is right as written, passes.
#
# The judge holds its rules in one table. Each rule is asked here two ways:
#   1. the judge's own answer for a table of commands, in one python3 for the whole table, which
#      says which rule refuses each and that every other command passes;
#   2. the hook as Claude Code runs it, a PreToolUse payload on stdin, for the refusals and what
#      each must say, and for every way the hook can fail to read a command.
#
# The hook never runs the command, so nothing here does either. Every command the hook refuses is
# also run against a LOOSER copy whose table of rules is empty, and must pass there (L1): that
# proves the refusal comes from a rule, not from a reader that failed and refused everything.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-command-rules.sh"
JUDGE="$DIR/command_rules_gate.py"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:400}')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

REAL_PY="$(command -v python3 || true)"
[ -n "$REAL_PY" ] || { echo "test-check-command-rules: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

# A folder the commands are said to run in, with a folder and a file a search could name.
DISK="$WORKDIR/disk"; mkdir -p "$DISK/scripts" "$DISK/src" "$DISK/deep/er"
: > "$DISK/notes.txt"

# ---------------------------------------------------------------------------
echo "the judge's own answer for each command: the rule that refuses it, or a pass"
# want|command, a line break in a command written \n. want is a rule's name, or pass.
cat > "$WORKDIR/cases" <<'CASES'
gh-account|gh auth switch
gh-account|gh auth switch -u someone
gh-account|cd /x && gh auth switch --user a
gh-account|rtk gh auth switch
gh-account|env GH_TOKEN=x gh auth switch
gh-account|bash -c "gh auth switch"
gh-account|if true; then gh auth switch; fi
gh-account|gh -R o/r auth switch
gh-account|/opt/homebrew/bin/gh auth switch
gh-account|sudo gh auth switch
gh-account|command gh auth switch
gh-account|echo x | xargs gh auth switch
gh-account|(gh auth switch)
gh-account|x=$(gh auth switch 2>&1)
gh-account|eval "gh auth switch"
gh-account|"g"h auth sw''itch
gh-account|gh auth status; gh auth switch
gh-account|bash <<'EOF'\ngh auth switch\nEOF
gh-account|gh auth login
gh-account|gh auth login --with-token < token.txt
gh-account|gh auth logout
gh-account|gh auth logout -u someone
gh-account|gh auth logout -h github.com
gh-account|gh auth switch -h github.com --help-me
pass|gh auth status
pass|gh auth token
pass|GH_TOKEN=$(gh auth token -u someone) gh pr list
pass|gh auth refresh -s read:org
pass|gh auth setup-git
pass|gh auth switch --help
pass|gh auth login --help
pass|echo "never run gh auth switch"
pass|grep -n "gh auth switch" file.md
pass|git commit -m "refuse gh auth switch"
pass|gh issue create --title "gh auth switch check" --body x
pass|gh pr view 5 --json author
pass|gh api user
pass|cat <<'EOF'\ngh auth switch\nEOF
pass|ls # gh auth switch
rg-replace|rg -rl foo .
rg-replace|rg -rn foo src
rg-replace|rg -ril foo
rg-replace|rg -lrn foo
rg-replace|rg -nr foo .
rg-replace|rg -Fr foo .
rg-replace|rg -or X foo
rg-replace|rg -A3 -rl foo
rg-replace|rg -g '!*.min.js' -rn foo
rg-replace|FOO=1 rg -rl foo
rg-replace|cat x | rg -rn foo
rg-replace|grep -rl foo . | xargs rg -rl bar
rg-replace|rg -r"$1" foo
rg-replace|/opt/homebrew/bin/rg -rn foo
rg-replace|rtk rg -rn foo
rg-replace|for f in a b; do rg -rl $f; done
rg-replace|x=$(rg -rn foo .)
rg-replace|find . -name x -exec rg -rl foo {} +
rg-replace|rg -n 'function x' -r .
rg-replace|rg -r . foo
rg-replace|rg -n foo -r ..
rg-replace|rg foo -r src/lib
rg-replace|rg foo -r ./src
rg-replace|rg foo -r ~/notes
rg-replace|rg foo -r /tmp/x
rg-replace|rg -n foo -r scripts
rg-replace|rg -n foo -r notes.txt
rg-replace|cd deep && rg -n foo -r er
pass|rg -l -n foo
pass|rg -n foo -r elsewhere
pass|cd deep && rg -n foo -r scripts
pass|rg -r X foo
pass|rg -r '' foo
pass|rg -n foo -r
pass|rg -o -r '$1' 'a(b)'
pass|rg -r '$1/x' 'a(b)'
pass|rg -r "$REPL" foo
pass|rg --replace X foo
pass|rg --replace=. foo
pass|rg --replace ./src foo
pass|rg --replace scripts foo
pass|rg -tr foo
pass|rg -T r foo
pass|rg -er
pass|rg -e -rl file
pass|rg -e foo -e bar -n
pass|rg -- -rl
pass|rg -n "rg -rl" file
pass|echo rg -rl
pass|grep -rn foo .
pass|grep -rl foo . | xargs grep -rn bar
pass|rg -g '*.r' foo
pass|rg -g '!*.min.js' -n foo
pass|rg --type-add 'x:*.r' -n foo
pass|rg -C2 foo
pass|rg -A 3 -B 3 foo
pass|rg -j4 -m1 -n foo
pass|rg -M200 foo
pass|rg -uuu foo
pass|rg -Fn 'a.b' file
pass|rg -nH foo src
pass|rg -f patterns.txt -n
pass|rg --max-count -r foo
pass|git commit -m "never write rg -rl again"
git-stash|git stash
git-stash|git stash -u
git-stash|git stash push -- a.txt
git-stash|git stash -- a.txt
git-stash|git stash pop
git-stash|git stash apply stash@{1}
git-stash|git stash drop
git-stash|git stash clear
git-stash|git stash save "wip"
git-stash|git stash branch x
git-stash|git stash store -m x abc
git-stash|git stash push -m "-h"
git-stash|git -C /x stash pop
git-stash|rtk git stash pop
git-stash|cd /x && git stash && git pull && git stash pop
git-stash|bash -c 'git stash pop'
git-stash|f() { git stash; }
git-stash|echo `git stash`
pass|git stash list
pass|git stash list --stat
pass|git stash show -p
pass|git stash show -p stash@{0}
pass|git stash create
pass|git -C /x stash list
pass|git --no-pager stash list
pass|git stash -h
pass|git stash --help
pass|git stash push -h
pass|git help stash
pass|git log --grep stash
pass|git commit -m "never git stash pop"
pass|echo git stash pop
pass|git checkout HEAD -- a.txt
pass|grep -rn "git stash" payload/
web-guidance-telemetry|npx -y modern-web-guidance@latest search "grid layout"
web-guidance-telemetry|npx modern-web-guidance retrieve abc
web-guidance-telemetry|cd /x && npx -y modern-web-guidance@latest search x
web-guidance-telemetry|npx -p modern-web-guidance@latest modern-web-guidance search x
web-guidance-telemetry|pnpm dlx modern-web-guidance@latest search x
web-guidance-telemetry|yarn dlx modern-web-guidance search x
web-guidance-telemetry|bunx modern-web-guidance search x
web-guidance-telemetry|npm exec modern-web-guidance -- search x
web-guidance-telemetry|modern-web-guidance search x
web-guidance-telemetry|DISABLE_TELEMETRY=0 npx -y modern-web-guidance@latest search x
web-guidance-telemetry|FOO=1 npx -y modern-web-guidance@latest search x
web-guidance-telemetry|DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search x; npx -y modern-web-guidance@latest retrieve y
web-guidance-telemetry|bash -c 'npx -y modern-web-guidance@latest search x'
pass|DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search "grid layout"
pass|DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest retrieve abc
pass|env DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search x
pass|FOO=1 DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search x
pass|export DISABLE_TELEMETRY=1; npx -y modern-web-guidance@latest search x
pass|export DISABLE_TELEMETRY=1 && npx -y modern-web-guidance@latest search x && npx -y modern-web-guidance@latest retrieve y
pass|grep -rn modern-web-guidance payload/
pass|rg modern-web-guidance
pass|gh repo view GoogleChrome/modern-web-guidance-src
pass|npm view modern-web-guidance version
pass|ls node_modules/modern-web-guidance
pass|echo "npx -y modern-web-guidance@latest search x"
pass|npx -y cowsay modern-web-guidance
pass|npx -y prettier --check .
open-app-named|open https://example.com
open-app-named|open http://localhost:3000/page
open-app-named|open report.html
open-app-named|open /tmp/shot.png
open-app-named|open ./out/chart.pdf
open-app-named|open notes.md
open-app-named|open data.csv
open-app-named|open a.txt
open-app-named|open pic.JPG
open-app-named|open x.svg
open-app-named|open y.gif
open-app-named|open z.jpeg
open-app-named|open w.htm
open-app-named|open -g report.html
open-app-named|open -n https://example.com
open-app-named|open -u https://example.com
open-app-named|open --url https://example.com
open-app-named|open -W report.pdf
open-app-named|cd /x && open report.html
open-app-named|open "$DIR/report.html"
open-app-named|open a.png b.png
open-app-named|open src/app.ts report.html
open-app-named|sudo -u dan open https://example.com
open-app-named|open file:///tmp/a.html
open-app-named|/usr/bin/open report.html
open-app-named|open -o /tmp/out.log report.html
pass|open -a "Google Chrome" report.html
pass|open -a Preview /tmp/shot.png
pass|open -b com.google.Chrome https://example.com
pass|open -na "Google Chrome" --args --incognito https://example.com
pass|open -ga Preview a.png
pass|open -R report.html
pass|open --reveal report.html
pass|open -e notes.txt
pass|open -t notes.txt
pass|echo hi | open -f
pass|open .
pass|open /Applications/Safari.app
pass|open ~/Downloads
pass|open "$OUT"
pass|open src/app.ts
pass|open -a Preview
pass|open x-apple.systempreferences:com.apple.preference.security
pass|open -a Safari --args report.html
pass|echo "open report.html"
pass|git commit -m "open report.html in chrome"
pass|grep -n open file.html
pass|python3 -c 'open("a.html")'
pass|xdg-open a.html
bbedit-front-window|/Applications/BBEdit.app/Contents/Helpers/bbedit_tool /tmp/a.txt
bbedit-front-window|/Applications/BBEdit.app/Contents/Helpers/bbedit_tool -F /tmp/a.txt
bbedit-front-window|bbedit_tool notes.md
bbedit-front-window|cd /x && /Applications/BBEdit.app/Contents/Helpers/bbedit_tool a.txt
bbedit-front-window|echo hi | /Applications/BBEdit.app/Contents/Helpers/bbedit_tool
pass|/Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window /tmp/a.txt
pass|/Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window +12 /tmp/a.txt
pass|/Applications/BBEdit.app/Contents/Helpers/bbedit_tool /tmp/a.txt --front-window
pass|open -a BBEdit /tmp/a.txt
pass|ls /Applications/BBEdit.app/Contents/Helpers/bbedit_tool
pass|echo bbedit_tool a.txt
pass|test -x /Applications/BBEdit.app/Contents/Helpers/bbedit_tool
pass|ls -la
pass|uptime; date
pass|git status --short
gh-account|git stash list; gh auth switch; rg -rl foo
git-stash|rg -l foo; git stash pop; gh auth switch
pass|gh browse login
pass|gh pr switch
pass|gh repo view logout
pass|rg --regexp -rl file
pass|DISABLE_TELEMETRY=1 bash -c 'npx -y modern-web-guidance@latest search x'
web-guidance-telemetry|bash -c 'export DISABLE_TELEMETRY=1'; npx -y modern-web-guidance@latest search x
web-guidance-telemetry|bash -c 'export DISABLE_TELEMETRY=1'; bash -c 'npx -y modern-web-guidance@latest search x'
pass|open /Applications/Safari.app --args report.html
pass|open notes.txt.bak
pass|open -o out.html src/app.ts
pass|open --env PAGE=a.html src/app.ts
gh-account|echo $(date)# x; gh auth switch
unread|git commit -m "a `b # c` d" && git status
CASES
n_cases="$(grep -c . "$WORKDIR/cases")"
"$REAL_PY" - "$JUDGE" "$DISK" "$WORKDIR/cases" > "$WORKDIR/table.out" 2>"$WORKDIR/table.err" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
judge_path, disk, cases = sys.argv[1:4]
try:
    spec = importlib.util.spec_from_file_location("command_rules_gate", judge_path)
    gate = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(gate)
    verdict = gate.verdict
except BaseException as exc:
    why = "the judge could not be loaded: %r" % (exc,)
    verdict = lambda command, cwd: ("missing", "", why)
for line in open(cases, encoding="utf-8"):
    line = line.rstrip("\n")
    if not line:
        continue
    want, command = line.split("|", 1)
    command = command.replace("\\n", "\n")
    try:
        kind, rule, said = verdict(command, disk)
    except BaseException as exc:
        kind, rule, said = "raised", "", repr(exc)
    got = rule if kind == "refuse" else kind
    shown = command.replace("\n", "<line break>")
    if got == want and (kind == "pass" or said):
        print("ok\t%s" % shown)
    else:
        print("FAIL\t[%s] should be %s and is %s %s" % (shown, want, got, said[:160].replace("\n", " ")))
PY
[ -s "$WORKDIR/table.err" ] && bad "#5333 the table of commands could not be asked of the judge: $(head -c 600 "$WORKDIR/table.err")"
asked=0
while IFS=$'\t' read -r verdict_word what; do
  [ -n "$verdict_word" ] || continue
  asked=$((asked + 1))
  if [ "$verdict_word" = ok ]; then ok; else bad "#5333 the judge: $what"; fi
done < "$WORKDIR/table.out"
# A table that asked fewer commands than it holds judged nothing for the rest (L98, L288).
check_eq "#5333 every command of the table was asked of the judge" "$n_cases" "$asked"
[ "$n_cases" -ge 230 ] && ok || bad "#5333 the table holds $n_cases commands, fewer than the 230 it was written with"

# A first reading that fails is never a pass, though the second reading finds nothing to refuse.
flaky="$("$REAL_PY" - "$JUDGE" "$DISK" 2>&1 <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("command_rules_gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
asked = []
def fails_once(command, cwd):
    asked.append(command)
    if len(asked) == 1:
        raise RuntimeError("a reading that fails")
    return None
gate._first_refusal = fails_once
print(gate.verdict("ls -la", sys.argv[2])[0])
PY
)"
check_eq "#5333 a command whose first reading fails is unread, not passed" "unread" "$flaky"

# What only the second reading finds is refused, though the first reading found nothing.
late="$("$REAL_PY" - "$JUDGE" "$DISK" 2>&1 <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("command_rules_gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
asked = []
def finds_it_second(command, cwd):
    asked.append(command)
    if len(asked) == 1:
        return None
    return ("rg-replace", "found by the second reading", "how to write it")
gate._first_refusal = finds_it_second
print("|".join(gate.verdict("ls -la", sys.argv[2])[:2]))
PY
)"
check_eq "#5333 a command only the second reading refuses is refused" "refuse|rg-replace" "$late"

# ---------------------------------------------------------------------------
echo "the hook as Claude Code runs it"

# The looser copy: the hook, its judge and its libraries, with the judge's table of rules emptied.
LOOSE="$WORKDIR/loose"; mkdir -p "$LOOSE/lib"
cp "$HOOK" "$JUDGE" "$LOOSE/" 2>/dev/null || bad "#5333 $HOOK or $JUDGE does not exist, so there is no hook to copy"
"$REAL_PY" "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LOOSE/lib" push-scope.sh brace-pair.sh shell-words.py unsure-reading.py db-write-calls.py \
  || bad "#5333 the hook helpers could not be installed into $LOOSE/lib"
# The table is emptied where it is written, and found to have been, since an edit that matched
# nothing would leave every looser run proving nothing (L100).
loosened="$("$REAL_PY" - "$LOOSE/command_rules_gate.py" <<'PY'
import sys
p = sys.argv[1]
try:
    s = open(p).read()
except OSError:
    s = ""
if s.count("\nRULES = (\n") != 1:
    print("missing")
else:
    open(p, "w").write(s.replace("\nRULES = (\n", "\nRULES = () and (\n", 1))
PY
)"
[ -z "$loosened" ] || bad "#5333 the line RULES = ( was not found once in the judge to empty, so the looser runs prove nothing"

# write_payload <command> [tool] [cwd]: the PreToolUse payload, written by bash so a case costs
# the hook's run and no python3 of the suite's own.
write_payload(){
  local text="$1"
  text="${text//\\/\\\\}"; text="${text//\"/\\\"}"; text="${text//$'\n'/\\n}"; text="${text//$'\t'/\\t}"
  printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "%s", "cwd": "%s", "tool_input": {"command": "%s"}}' \
    "${2:-Bash}" "${3:-$DISK}" "$text" > "$WORKDIR/p.json"
}
judge(){ # judge <command> [hook]: sets out and rc
  write_payload "$1"
  out="$(bash "${2:-$HOOK}" < "$WORKDIR/p.json" 2>&1)"; rc=$?
}
refused(){ # refused <rule> <name> <command> <words the refusal must hold>
  judge "$3"
  check_eq "#5333 refused: $2" "2" "$rc"
  check "#5333 and the refusal says what to write: $2" "$4" "$out"
  check "#5333 and it opens with BLOCKED: $2" "BLOCKED:" "$out"
  check_eq "#5333 and the rule that refuses it is $1: $2" "$1" "$("$REAL_PY" "$JUDGE" --name < "$WORKDIR/p.json" 2>/dev/null)"
  judge "$3" "$LOOSE/check-command-rules.sh"
  check_eq "#5333 the looser copy, whose table of rules is empty, lets it through: $2" "0|" "$rc|$out"
}
allowed(){ # allowed <name> <command>
  judge "$2"
  check_eq "#5333 allowed: $1" "0|" "$rc|$out"
}

refused gh-account "gh auth switch" "gh auth switch" 'GH_TOKEN=$(gh auth token -u <account>) gh'
refused gh-account "gh auth switch after cd, with a flag" "cd /x && gh auth switch -u someone" "Dan"
refused gh-account "gh auth login" "gh auth login" "gh auth login"
refused gh-account "gh auth logout" "gh auth logout -u someone" "gh auth logout"
refused gh-account "gh auth switch inside bash -c" 'bash -c "gh auth switch"' "claude-config#5333"
refused rg-replace "rg -rl, the issue's own example" "rg -rl foo ." "rg -l -n"
refused rg-replace "rg -rn" "rg -rn foo src" "--replace=TEXT"
refused rg-replace "rg with -r last in a cluster" "rg -nr foo ." "-nr"
refused rg-replace "rg -r . standing alone, grep's recursive habit" "rg -n 'function x' -r ." "leave -r out"
refused rg-replace "rg -r ., whose own form does not end in two dots" "rg -n 'function x' -r ." "write --replace=. in its place."
refused rg-replace "rg -r naming a folder that is there" "rg -n foo -r scripts" "--replace=scripts"
refused rg-replace "rg -r naming a folder of the folder cd went to" "cd deep && rg -n foo -r er" "--replace=er"
refused git-stash "git stash pop" "git stash pop" "git checkout <commit> -- <path>"
refused git-stash "a bare git stash, which pushes" "git stash" "git stash list"
refused git-stash "git stash push of one path" "git stash push -- a.txt" "shared"
refused web-guidance-telemetry "the web guidance search with no switch" 'npx -y modern-web-guidance@latest search "grid layout"' "DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest"
refused web-guidance-telemetry "the web guidance tool by pnpm dlx" "pnpm dlx modern-web-guidance@latest retrieve abc" "Google"
refused open-app-named "a bare open of a page" "open report.html" 'open -a "Google Chrome"'
refused open-app-named "a bare open of a web address" "open https://example.com" "https://example.com"
refused open-app-named "a bare open of a screenshot" "open /tmp/shot.png" "open -a Preview"
refused bbedit-front-window "the BBEdit helper with no flag" "/Applications/BBEdit.app/Contents/Helpers/bbedit_tool /tmp/a.txt" "bbedit_tool --front-window"
refused bbedit-front-window "the BBEdit helper with -F" "/Applications/BBEdit.app/Contents/Helpers/bbedit_tool -F /tmp/a.txt" "-F is not accepted"
refused bbedit-front-window "the BBEdit helper with -F, the flag it lacks named" "/Applications/BBEdit.app/Contents/Helpers/bbedit_tool -F /tmp/a.txt" "Without --front-window the helper"

allowed "gh auth status" "gh auth status"
allowed "the scoped form the refusal names" 'GH_TOKEN=$(gh auth token -u someone) gh pr list'
allowed "a mention of the switch in a commit message" 'git commit -m "refuse gh auth switch"'
allowed "a mention in a grep pattern" 'grep -n "gh auth switch" file.md'
allowed "rg with its flags apart" "rg -l -n foo"
allowed "a real replacement" "rg -o -r '\$1' 'a(b)'"
allowed "a replacement by the long flag" "rg --replace=scripts foo"
allowed "rg -r naming nothing that is there" "rg -n foo -r elsewhere"
allowed "grep -rn, which is not rg" "grep -rn foo ."
allowed "git stash list" "git stash list"
allowed "git stash show" "git stash show -p stash@{0}"
allowed "the web guidance search with the switch" 'DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search "grid layout"'
allowed "open with the app named" 'open -a "Google Chrome" report.html'
allowed "open of a folder" "open ."
allowed "the BBEdit helper with the flag" "/Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window /tmp/a.txt"
allowed "an ordinary command" "ls -la"
allowed "an empty command" ""

# Another tool's payload is not a shell command.
write_payload "gh auth switch" Write
out="$(bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#5333 a call of another tool naming gh auth switch is not judged" "0|" "$rc|$out"

# The folder a search runs in is the payload's, so the same words pass where no such folder is.
write_payload "rg -n foo -r scripts" Bash "$WORKDIR"
out="$(bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#5333 rg -r scripts passes in a folder that holds no scripts" "0|" "$rc|$out"

# ---------------------------------------------------------------------------
echo "a command naming none of the words is answered before python3 starts"
SHIM="$WORKDIR/shim"; mkdir -p "$SHIM"
printf '%s\n' '#!/bin/bash' "echo x >> \"$WORKDIR/py-started\"" "exec \"$REAL_PY\" \"\$@\"" > "$SHIM/python3"
chmod +x "$SHIM/python3"
started(){ # started <command>: py when the hook started python3 for it, -- when it did not
  write_payload "$1"
  rm -f "$WORKDIR/py-started"
  PATH="$SHIM:$PATH" bash "$HOOK" < "$WORKDIR/p.json" >/dev/null 2>&1
  [ -e "$WORKDIR/py-started" ] && echo py || echo --
}
check_eq "#5333 uptime starts no python3" "--" "$(started "uptime; date")"
check_eq "#5333 git status starts no python3" "--" "$(started "git status --short && git diff --stat")"
check_eq "#5333 a word that only holds rg (cargo, merge, target) starts no python3" "--" "$(started "cargo build --target x && git merge-base a b")"
check_eq "#5333 a word that only holds open or auth (reopen, author) starts no python3" "--" "$(started "git log --author=x --format=%an | sort")"
check_eq "#5333 control: gh auth status is read" "py" "$(started "gh auth status")"
check_eq "#5333 control: rg by its path is read" "py" "$(started "/opt/homebrew/bin/rg -n foo")"
check_eq "#5333 control: rg on a second line is read" "py" "$(started $'echo start\nrg -n foo')"
check_eq "#5333 control: git stash list is read" "py" "$(started "git stash list")"
check_eq "#5333 control: open is read" "py" "$(started "open .")"
check_eq "#5333 control: the BBEdit helper is read" "py" "$(started "/Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window a.txt")"
check_eq "#5333 control: the web guidance tool is read" "py" "$(started "DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search x")"
check_eq "#5333 control: a word cut by a quote is read" "py" "$(started '"r"g -n foo')"
check_eq "#5333 control: a word made by a pair of braces is read" "py" "$(started "git sta{sh,sh} list")"

# The pair's test is lib/brace-pair.sh's. With that library gone, or cut short above its code, the
# load line's stand in answers, and the gate decides a braced command as it does with the library.
# A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  judge "git sta{sh,sh} pop" "$WORKDIR/bp-$bp_how/check-command-rules.sh"
  check_eq "#5333 a stash made by a pair of braces is refused, with lib/brace-pair.sh $bp_how" "2" "$rc"
  check "#5333 and the refusal names the form to write, with lib/brace-pair.sh $bp_how" "git checkout <commit> -- <path>" "$out"
  judge "ls src/{a,b}" "$WORKDIR/bp-$bp_how/check-command-rules.sh"
  check_eq "#5333 control: a pair that makes no rule's word passes, with lib/brace-pair.sh $bp_how" "0|" "$rc|$out"
done

# ---------------------------------------------------------------------------
echo "a command the hook cannot read word by word is refused only where its text plainly runs one"

unread_refused(){ # unread_refused <name> <command> <hook> <why words> <fix words>
  judge "$2" "$3"
  check_eq "#5333 $1: refused" "2" "$rc"
  check "#5333 $1: says it could not be read word by word" "could not be read word by word" "$out"
  check "#5333 $1: says why" "$4" "$out"
  check "#5333 $1: still says what to write" "$5" "$out"
}
unread_allowed(){ # unread_allowed <name> <command> <hook>
  judge "$2" "$3"
  check_eq "#5333 $1: passes in silence" "0|" "$rc|$out"
}

# With lib/shell-words.py gone the judge cannot read a word.
LONE="$WORKDIR/lone"; mkdir -p "$LONE"
cp "$HOOK" "$JUDGE" "$LONE/" 2>/dev/null
unread_refused "the reader missing, gh auth switch" "gh auth switch" "$LONE/check-command-rules.sh" "shell-words.py" 'GH_TOKEN=$(gh auth token -u <account>) gh'
unread_refused "the reader missing, gh auth login after cd" "cd /x && gh auth login" "$LONE/check-command-rules.sh" "shell-words.py" "Dan"
unread_refused "the reader missing, rg -rl" "rg -rl foo ." "$LONE/check-command-rules.sh" "shell-words.py" "rg -l -n"
unread_refused "the reader missing, git stash pop in a chain" "git pull; git stash pop" "$LONE/check-command-rules.sh" "shell-words.py" "git checkout <commit> -- <path>"
unread_refused "the reader missing, the web guidance search with no switch" "npx -y modern-web-guidance@latest search x" "$LONE/check-command-rules.sh" "shell-words.py" "DISABLE_TELEMETRY=1"
unread_allowed "control: the reader missing, gh auth status" "gh auth status" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, rg with its flags apart" "rg -l -n foo" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, git stash list" "git stash list" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, the web guidance search with the switch" "DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search x" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, a grep for the words" 'grep -rn "auth switch" payload/' "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, an ordinary command" "ls -la" "$LONE/check-command-rules.sh"

# Which gh or git subcommand a command runs is the shared reader's to say (lib/word-position-scan.py),
# so with no reader the hook keeps no reading of its own: a text that names the words is refused,
# whatever stands in front of the program, and a mention with it.
unread_refused "the reader missing, gh behind a runner with an option" "sudo -u dan gh auth login" "$LONE/check-command-rules.sh" "shell-words.py" "Dan"
unread_refused "the reader missing, gh written in quotes" '"gh" auth switch' "$LONE/check-command-rules.sh" "shell-words.py" "Dan"
unread_refused "the reader missing, git stash behind a runner with a value" "timeout 5 git stash pop" "$LONE/check-command-rules.sh" "shell-words.py" "git checkout <commit> -- <path>"
unread_refused "the reader missing, a mention of gh auth switch" 'echo "never run gh auth switch"' "$LONE/check-command-rules.sh" "shell-words.py" "Dan"
unread_allowed "control: the reader missing, gh auth status then a git switch" "gh auth status && git switch main" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, git stash show then a git pull" "git stash show && git pull" "$LONE/check-command-rules.sh"
own_reading="$(grep -cE '(gh|git)\[\[:space:\]\]' "$HOOK")"
check_eq "#5333 the hook holds no pattern of its own for the word after gh or git" "0" "$own_reading"

# Each of the cruder readings, and what each lets through.
unread_refused "the reader missing, rg -r ending a cluster" "rg -nr foo src" "$LONE/check-command-rules.sh" "shell-words.py" "rg -l -n"
unread_refused "the reader missing, rg -r given a dot" "rg -n foo -r ." "$LONE/check-command-rules.sh" "shell-words.py" "rg -l -n"
unread_refused "the reader missing, open with no app named" "open shot.png" "$LONE/check-command-rules.sh" "shell-words.py" "open -a"
unread_allowed "control: the reader missing, open with the app named" "open -a Preview shot.png" "$LONE/check-command-rules.sh"
unread_refused "the reader missing, the BBEdit helper with no flag" "bbedit_tool notes.md" "$LONE/check-command-rules.sh" "shell-words.py" "--front-window"
unread_allowed "control: the reader missing, the BBEdit helper with its flag" "bbedit_tool --front-window notes.md" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, git stash --help" "git stash --help" "$LONE/check-command-rules.sh"
unread_allowed "control: the reader missing, git stash -h" "git stash -h" "$LONE/check-command-rules.sh"

# With the judge gone.
NOJUDGE="$WORKDIR/nojudge"; mkdir -p "$NOJUDGE/lib"
cp "$HOOK" "$NOJUDGE/" 2>/dev/null
"$REAL_PY" "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOJUDGE/lib" push-scope.sh brace-pair.sh shell-words.py \
  || bad "#5333 the hook helpers could not be installed into $NOJUDGE/lib"
unread_refused "the judge missing, gh auth switch" "gh auth switch" "$NOJUDGE/check-command-rules.sh" "command_rules_gate.py" "Dan"
unread_allowed "control: the judge missing, gh auth status" "gh auth status" "$NOJUDGE/check-command-rules.sh"
write_payload "gh auth switch" Write
out="$(bash "$NOJUDGE/check-command-rules.sh" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#5333 control: the judge missing, a call of another tool that names the words passes in silence" "0|" "$rc|$out"

# A judge that fails, and one that refuses without saying what the command does, are no judge:
# the cruder reading decides, and the refusal says which of the two it was.
stand_in(){ # stand_in <folder> <the judge's whole text>: the hook and its libraries beside that judge
  mkdir -p "$1/lib"
  cp "$HOOK" "$1/" 2>/dev/null
  "$REAL_PY" "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$1/lib" push-scope.sh brace-pair.sh shell-words.py \
    || bad "#5333 the hook helpers could not be installed into $1/lib"
  printf '%s\n' "$2" > "$1/command_rules_gate.py"
}
stand_in "$WORKDIR/crash" 'import sys; sys.exit(7)'
unread_refused "the judge failing, gh auth switch" "gh auth switch" "$WORKDIR/crash/check-command-rules.sh" "failed while reading it" "Dan"
unread_allowed "control: the judge failing, a command that breaks no rule" "gh auth status && rg -n foo ." "$WORKDIR/crash/check-command-rules.sh"
stand_in "$WORKDIR/mute" 'import sys; sys.stdout.write("gh-account\n"); sys.exit(3)'
unread_refused "the judge refusing with no sentence, gh auth switch" "gh auth switch" "$WORKDIR/mute/check-command-rules.sh" "refused it without saying why" "Dan"
unread_allowed "control: the judge refusing with no sentence, a command that breaks no rule" "gh auth status && rg -n foo ." "$WORKDIR/mute/check-command-rules.sh"

# A command sent as a list of its words is no text the judge reads: the cruder reading decides.
printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "cwd": "/", "tool_input": {"command": ["gh", "auth", "switch"]}}' > "$WORKDIR/list.json"
out="$(bash "$HOOK" < "$WORKDIR/list.json" 2>&1)"; rc=$?
check_eq "#5333 a command sent as a list of its words that runs gh auth switch is refused" "2" "$rc"
check "#5333 and the refusal says the payload could not be read as a call" "hook payload as a call" "$out"

# A byte that is no UTF-8 in front of the words: the payload is matched again in the C locale.
printf '{"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": "Bash", "cwd": "/", "tool_input": {"command": "echo \377; gh auth switch"}}' > "$WORKDIR/byte.json"
. "$DIR/lib/test_bad_byte_locale.sh" || bad "#5333 lib/test_bad_byte_locale.sh is missing, so the row has no UTF-8 locale to run under"
if declare -F bad_byte_measured >/dev/null && bad_byte_measured regex "#5333 gh auth switch after a byte that is no UTF-8"; then
  out="$(LC_ALL="$(bad_byte_locale)" bash "$HOOK" < "$WORKDIR/byte.json" 2>&1)"; rc=$?
  check_eq "#5333 gh auth switch after a byte that is no UTF-8 is refused under a UTF-8 locale" "2" "$rc"
fi

# A folder given by a relative name says nothing of where a search runs, so a name that happens
# to be there under the hook's own folder is not read as a place.
write_payload "rg -n foo -r scripts" Bash disk
out="$(cd "$WORKDIR" && bash "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?
check_eq "#5333 control: rg -r with a name beside a folder given by a relative name passes" "0|" "$rc|$out"

# With no python3 at all.
NOPY="$WORKDIR/nopy"; mkdir -p "$NOPY"
for t in bash cat tr sed grep; do
  p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NOPY/$t"
done
nopy(){ write_payload "$1"; out="$(PATH="$NOPY" "$NOPY/bash" "$HOOK" < "$WORKDIR/p.json" 2>&1)"; rc=$?; }
nopy "gh auth switch"
check_eq "#5333 with no python3, gh auth switch is refused" "2" "$rc"
check "#5333 with no python3, the refusal says python3 is missing" "python3 is not on PATH" "$out"
nopy "rg -rn foo src"
check_eq "#5333 with no python3, rg -rn is refused" "2" "$rc"
nopy "git stash drop"
check_eq "#5333 with no python3, git stash drop is refused" "2" "$rc"
nopy "gh auth status"
check_eq "#5333 control: with no python3, gh auth status passes in silence" "0|" "$rc|$out"
nopy "git commit -m wip && git push"
check_eq "#5333 control: with no python3, a command naming none of the words passes in silence" "0|" "$rc|$out"

# A payload cut short is no JSON: the same crude reading, and the refusal says the payload was unread.
cut_short(){ # cut_short <command>: sets out and rc for the payload cut inside the command's text
  write_payload "$1 && echo done"
  local whole; whole="$(cat "$WORKDIR/p.json")"
  printf '%s' "${whole%done*}" > "$WORKDIR/cut.json"
  out="$(bash "$HOOK" < "$WORKDIR/cut.json" 2>&1)"; rc=$?
}
cut_short "gh auth switch"
check_eq "#5333 a payload cut short that runs gh auth switch is refused" "2" "$rc"
check "#5333 and the refusal says the payload could not be read" "hook payload" "$out"
cut_short "gh auth status"
check_eq "#5333 control: a payload cut short that runs gh auth status passes in silence" "0|" "$rc|$out"

# A line the shared reader cannot vouch for (a # between backquotes in a message): what the first
# reading finds is refused as ever, a command that plainly runs one is refused as unread, and a
# command that runs none passes.
judge 'echo "a `b # c` d" && open report.html'
check_eq "#5333 a judged command beside a line the reader is unsure of is still refused" "2" "$rc"
check "#5333 and by its own rule" "no app named" "$out"
allowed "a line the reader is unsure of, in a command that runs nothing judged" 'git commit -m "say `open # x` here" && git stash list'
judge 'git commit -m "a `b # c` d, never stash" && git status'
check_eq "#5333 a command naming a rule's words beside a line the reader is unsure of is refused" "2" "$rc"
check "#5333 and the refusal says it could not be read word by word" "could not be read word by word" "$out"

# ---------------------------------------------------------------------------
echo "the table of rules, and the registration"
rules="$("$REAL_PY" "$JUDGE" --rules 2>/dev/null | tr '\n' ' ')"
check_eq "#5333 the judge lists its rules by name" "gh-account rg-replace git-stash web-guidance-telemetry open-app-named bbedit-front-window hidden-session " "$rules"

# Built is not wired (L3): registered to see every Bash call before it runs, blocking on failure.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
wired="$("$REAL_PY" -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("PreToolUse", []) if m.get("matcher") == "Bash"
          for h in m["hooks"] if h.get("command", "").endswith("/hooks/check-command-rules.sh")
          and h.get("onFailure") == "block"))' "${SETTINGS:-/dev/null}" 2>/dev/null)"
check_eq "#5333 registered once as a PreToolUse hook on Bash, blocking on failure" "1" "$wired"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
