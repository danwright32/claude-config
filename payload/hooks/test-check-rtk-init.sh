#!/usr/bin/env bash
# Tests for check-rtk-init.sh (claude-config#1468): a Bash command that runs `rtk init` is refused
# before it runs, in any spelling that runs it, and a command that only mentions it is not.
#
# Measured in claude-config#1446: `rtk init -g` deletes this config's rtk-rewrite.sh and its hash
# baseline, installs rtk's own hook with none of its refusals, and adds @RTK.md to CLAUDE.md. Dan
# decided on 2026-10-21 that both Macs stay on rtk 0.31.0 and nobody runs it.
#
# The hook never runs rtk, so nothing here does either: each case hands the hook a PreToolUse
# payload and reads its exit code and what it said.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-rtk-init.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-check-rtk-init: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

payload(){ # payload <command>
  python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))' "$1" "$WORKDIR"
}
judge(){ # judge <command>: sets out and rc
  out="$(payload "$1" | bash "$HOOK" 2>&1)"; rc=$?
}
refused(){ # refused <name> <command>
  judge "$2"
  check_eq "#1468 refused: $1" "2" "$rc"
  check "#1468 and the refusal offers the one command override: $1" "SKIP_RTK_INIT_CHECK=1" "$out"
}
allowed(){ # allowed <name> <command>
  judge "$2"
  check_eq "#1468 allowed: $1" "0" "$rc"
  check_eq "#1468 and nothing is said: $1" "" "$out"
}

# 1. Every spelling that runs rtk init is refused.
refused "rtk init, bare" "rtk init"
refused "rtk init -g" "rtk init -g"
refused "rtk init --global --auto-patch" "rtk init --global --auto-patch"
refused "rtk init --uninstall" "rtk init -g --uninstall"
refused "rtk init for another agent" "rtk init --agent cursor"
refused "rtk's own option in front of init" "rtk -v init -g"
refused "after cd &&" "cd /tmp && rtk init -g"
refused "after a semicolon" "git status; rtk init"
refused "after ||" "false || rtk init -g"
refused "in a subshell" "(cd /tmp && rtk init -g)"
refused "in a command substitution" 'echo "$(rtk init -g)"'
# The shell runs the substitutions in the body of a heredoc whose end marker is unquoted
# (claude-config#2053); a quoted marker keeps the body text.
refused "in a substitution in an unquoted heredoc body (#2053)" $'cat <<EOF\n$(rtk init -g)\nEOF'
allowed "in a quoted heredoc body, which is text (#2053)" $'cat <<\'EOF\'\n$(rtk init -g)\nEOF'
refused "inside if" "if true; then rtk init -g; fi"
refused "on the second line of the command" "$(printf 'echo start\nrtk init -g')"
refused "by its path under the home folder" "~/.local/bin/rtk init -g"
refused "by a path built from HOME, quoted" '"$HOME/.local/bin/rtk" init'
refused "by an absolute path" "/opt/homebrew/bin/rtk init --auto-patch"
refused "behind command" "command rtk init"
refused "behind env" "env rtk init -g"
refused "behind env with a setting" "env RTK_TELEMETRY_DISABLED=1 rtk init -g"
refused "behind an inline assignment" "HOME=/tmp/x rtk init -g"
refused "behind sudo" "sudo rtk init"
# A pair of braces both shells expand makes either word in a payload that holds it nowhere
# (claude-config#5178): they run the first of these as rtk init in-g.
refused "#5178 init made by a pair of braces" "rtk in{it,-g}"
refused "#5178 control: the command that pair makes, typed plain" "rtk init in-g"
refused "#5178 rtk made by a pair of braces" "env -u {X,r}tk init -g"
refused "#5178 control: the command that pair makes, typed plain" "env -u Xtk rtk init -g"
allowed "#5178 control: a pair that makes neither word" "ls src/{a,b}"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_HOOK="$HOOK"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  HOOK="$WORKDIR/bp-$bp_how/check-rtk-init.sh"
  refused "#5178 init made by a pair of braces, with lib/brace-pair.sh $bp_how" "rtk in{it,-g}"
  allowed "#5178 control: a pair that makes neither word, with lib/brace-pair.sh $bp_how" "ls src/{a,b}"
done
HOOK="$KEPT_HOOK"
refused "behind exec" "exec rtk init"
refused "--show beside a flag that writes" "rtk init --show --auto-patch"
# A quote never closed leaves only the crude cut at every separator, which still holds the init.
refused "after a quote never closed, read by the crude cut" "echo don't; rtk init -g"

judge "rtk init -g"
check "#1468 the refusal says what rtk init does to this config" "deletes" "$out"
check "#1468 and names the hook it deletes" "rtk-rewrite.sh" "$out"
check "#1468 and points at the measurement" "claude-config#1446" "$out"
check "#1468 and at the decision" "claude-config#1468" "$out"
check "#1468 and names the read only form that is allowed" "rtk init --show" "$out"

# 2. What only reads, or only mentions it, passes.
allowed "rtk init --show only reads" "rtk init --show"
allowed "rtk init -g --show" "rtk init -g --show"
allowed "rtk -v init --show" "rtk -v init --show"
allowed "rtk init --help" "rtk init --help"
allowed "rtk init -h" "rtk init -h"
allowed "a mention inside echo" 'echo "rtk init"'
allowed "a mention in grep's pattern" 'grep -n "rtk init" notes.md'
allowed "a commit message naming it" 'git commit -m "Refuse rtk init, which replaces our rtk hook"'
allowed "a heredoc body naming it" "$(printf "git commit -F - <<'EOF'\nrtk init -g\nEOF")"
allowed "git's own init through rtk" "rtk git init"
allowed "git init" "git init"
allowed "another rtk subcommand" "rtk gain"
allowed "rtk rewrite of a command naming init" 'rtk rewrite "rtk init -g"'
allowed "an ordinary command" "ls -la"
allowed "the override, for one command" "SKIP_RTK_INIT_CHECK=1 rtk init -g"

# 2a. Run by another program, it is refused as it is bare (claude-config#1478): the shared reader
# reads a shell's -c string, eval, env -S and the launchers, rtk proxy included.
refused "#1478 in bash -c" "bash -c 'rtk init -g'"
refused "#1478 in sh -c" "sh -c \"rtk init -g\""
refused "#1478 in zsh -c" "zsh -c 'rtk init -g'"
refused "#1478 in bash -lc" "bash -lc 'rtk init -g'"
refused "#1478 in bash -c after a cd in the string" "bash -c 'cd /tmp && rtk init -g'"
refused "#1478 through eval" "eval rtk init -g"
refused "#1478 through eval of a string" "eval 'rtk init -g'"
refused "#1478 through env -S" "env -S 'rtk init -g'"
refused "#1478 through xargs" "xargs rtk init -g"
refused "#1478 through nohup" "nohup rtk init -g &"
refused "#1478 through time" "time rtk init -g"
refused "#1478 through nice" "nice -n 5 rtk init -g"
refused "#1478 through timeout" "timeout 30 rtk init -g"
refused "#1478 through caffeinate" "caffeinate -i rtk init -g"
refused "#1478 through rtk proxy" "rtk proxy rtk init -g"
refused "#1478 sudo then a shell" "sudo -u dan bash -c 'rtk init -g'"
refused "#1478 through find -exec" "find . -maxdepth 0 -exec rtk init -g \\;"
refused "#1478 through watch" "watch -n 60 'rtk init -g'"
refused "#1478 through script" "script -q /dev/null rtk init -g"
refused "#1478 through parallel" "parallel rtk init -g ::: x"
allowed "#1478 --show in bash -c only reads" "bash -c 'rtk init --show'"
allowed "#1478 rtk proxy init runs a program named init" "rtk proxy init -g"
allowed "#1478 a wrapper only mentioned by echo" "echo \"bash -c 'rtk init -g'\""

# Built is not wired (L3): the hook is registered to see every Bash call before it runs. In the
# repository the hooks block is payload/settings.hooks.json; installed it is settings.json.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
check_eq "#1468 a settings file holding the hooks block is beside the hooks" "yes" \
  "$([ -n "$SETTINGS" ] && echo yes || echo "neither settings.hooks.json nor settings.json beside $DIR")"
wired="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("PreToolUse", []) if m.get("matcher") == "Bash"
          for h in m["hooks"] if h.get("command", "").endswith("/hooks/check-rtk-init.sh")))' "${SETTINGS:-/dev/null}")"
check_eq "#1468 registered once as a PreToolUse hook on Bash" "1" "$wired"

# 3. With no python3 the command cannot be read. The harm here is the loss of the hook, so a command
# whose text names both rtk and init is refused as not judged, saying so, rather than let through;
# one that names neither still passes in silence.
NOPY="$WORKDIR/nopy"; mkdir -p "$NOPY"
for t in bash cat dirname sed awk tr head grep jq printf; do
  p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NOPY/$t"
done
nopy(){ out="$(payload "$1" | PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1)"; rc=$?; }
nopy "rtk init -g"
check_eq "#1468 with no python3 a command naming rtk init is refused" "2" "$rc"
check "#1468 and says it could not be judged" "could not be read" "$out"
check "#1468 and offers the override" "SKIP_RTK_INIT_CHECK=1" "$out"
nopy "SKIP_RTK_INIT_CHECK=1 rtk init -g"
check_eq "#1468 with no python3 the override still lets it run" "0|" "$rc|$out"
nopy "ls -la"
check_eq "#1468 control: with no python3 a command naming neither passes in silence" "0|" "$rc|$out"

# 4. The shared reader missing is the same: refused as not judged, naming what is missing.
LONE="$WORKDIR/lone"; mkdir -p "$LONE"
cp "$HOOK" "$LONE/"
out="$(payload "rtk init -g" | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#1468 with lib/push-scope.sh missing a command naming rtk init is refused" "2" "$rc"
check "#1468 and names the missing file" "lib/push-scope.sh" "$out"
check "#1468 and the remedy" "claude-sync pull" "$out"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LONE/lib" push-scope.sh || bad "#2204 push-scope.sh could not be installed beside the lone hook"
out="$(payload "rtk init -g" | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#1468 with lib/shell-words.py missing it is refused" "2" "$rc"
check "#1468 and names that file" "shell-words.py" "$out"
out="$(printf '{"tool_input": {"command": "rtk init -g"' | bash "$HOOK" 2>&1)"; rc=$?
check_eq "#1468 a payload nothing can read, naming rtk init, is refused" "2" "$rc"
check "#1468 and says the payload could not be read" "could not read the hook payload" "$out"
out="$(payload "ls -la" | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#1468 control: a command naming neither passes in silence even with the reader missing" "0|" "$rc|$out"
# A pair of braces can make both words, and nothing here can write the pair out, so a command
# holding one gets the answer one naming them gets, said of what it holds (claude-config#5178).
out="$(payload "ls src/{a,b}" | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#5178 with lib/shell-words.py missing a command holding a pair of braces is refused, as one naming rtk init is" "2" "$rc"
check "#5178 and says what it holds" "holds a pair of braces or a word cut by a quote or a backslash, which can make the words rtk and init" "$out"
check "#5178 and names that file" "shell-words.py" "$out"
# A word cut by quoting makes both words too (claude-config#5179), and the refusal says what the
# text may hold, since the question it asked covers both.
out="$(payload 'r\tk in"it" -g' | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#5179 with lib/shell-words.py missing a command whose words quoting cuts is refused, as one naming rtk init is" "2" "$rc"
check "#5179 and says what it may hold" "or a word cut by a quote or a backslash, which can make the words rtk and init" "$out"
out="$(payload "grep -n 'foo' \"a b\"" | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#5179 control: a command whose quoting cuts no word passes in silence there" "0|" "$rc|$out"
out="$(payload "echo {a b}" | bash "$LONE/check-rtk-init.sh" 2>&1)"; rc=$?
check_eq "#5178 control: a command whose braces are no pair passes in silence" "0|" "$rc|$out"
nopy "ls src/{a,b}"
check_eq "#5178 with no python3 a command holding a pair of braces is refused" "2" "$rc"
check "#5178 and says it could not be judged" "could not be read" "$out"

# 5. A redirection in front of rtk is the shell's, never the command's name (claude-config#2235).
# `2>/dev/null rtk init -g` runs rtk init. The reader took the redirection for the command's name, so
# the gate saw a command named 2>/dev/null and let it run. Each case also runs through a copy of the
# hooks whose reader passes no redirection over, which must let it through (L1).
if python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORKDIR/loose-redirects" redirects; then ok; else
  bad "#2235 the loose copy of the hooks is made"; fi
redirected(){ # redirected <name> <command>
  refused "#2235 $1" "$2"
  out="$(payload "$2" | bash "$WORKDIR/loose-redirects/check-rtk-init.sh" 2>&1)"; rc=$?
  check_eq "#2235 the loose copy lets it through, so the case is one the fix decides: $1" "0" "$rc"
}
redirected "behind an error redirection" "2>/dev/null rtk init -g"
redirected "behind an output redirection" "> /dev/null rtk init --auto-patch"
redirected "behind input and an assignment" "</dev/null A=1 rtk init -g"
redirected "after true && and a redirection" "true && 2>&1 rtk init"
allowed "#2235 control: rtk gain behind a redirection" "2>/dev/null rtk gain"

# The same command written across a line a backslash joins to the next is the same command
# (claude-config#3470): the shell removes the backslash and its line break before it reads words,
# and the form this gate reads wrote the line break as a separator the backslash then escaped, so
# each of these exited 0. PAIR is that pair, a backslash and then a line break.
PAIR=$'\\\n'
refused "#3470 rtk, the pair, init -g" "rtk ${PAIR}init -g"
refused "#3470 after && and the pair, rtk init -g" "echo ok && ${PAIR}rtk init -g"
allowed "#3470 control: rtk, the pair, gain" "rtk ${PAIR}gain"

# The same command written after a heredoc's opener, on the opener's own line, is the same command
# (claude-config#3739): the shell runs every command on that line and reads the body from the next,
# and the form this gate reads wrote the line break as "; ", so the ; after the opener was taken for
# the line break that starts the body and each of these exited 0.
NL=$'\n'
refused "#3739 rtk init -g after a heredoc's opener" "cat <<EOF; rtk init -g${NL}body${NL}EOF"
refused "#3739 the same after a quoted marker" "cat <<'EOF'; rtk init -g${NL}body${NL}EOF"
allowed "#3739 control: rtk gain after a heredoc's opener" "cat <<EOF; rtk gain${NL}body${NL}EOF"
allowed "#3739 control: rtk init written in the heredoc's body alone" "cat <<EOF${NL}x; rtk init -g${NL}EOF"

# A word written across the pair is in the payload in two pieces, so the look for the words in
# the payload as it arrives answers for no payload that holds the pair (claude-config#3739).
refused "#3739 rtk in, the pair, it -g" "rtk in${PAIR}it -g"
refused "#3739 rt, the pair, k init -g" "rt${PAIR}k init -g"
refused "#3739 rtk in, the pair, it -g in a wrapper's string" "bash -c 'rtk in${PAIR}it -g'"
allowed "#3739 control: rtk ga, the pair, in" "rtk ga${PAIR}in"
# With no reader the pieces cannot be joined, so only a payload naming both words whole is refused
# as not judged, as it always was.
nopy "echo one ${PAIR}two"
check_eq "#3739 with no python3 a command that holds the pair and names neither word whole passes in silence" "0|" "$rc|$out"
nopy "rtk ${PAIR}init -g"
check_eq "#3739 with no python3 a command that names both words whole beside the pair is still refused" "2" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
