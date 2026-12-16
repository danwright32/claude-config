#!/usr/bin/env bash
# Tests for check-gh-watch-interval.sh (claude-config#1014): a gh watcher that would poll GitHub
# faster than once a minute is refused before it runs, with the command that fixes it; every other
# command, and a watcher at a minute or slower, passes untouched.
#
# The hook never calls gh, so nothing here stubs it: each case hands the hook a PreToolUse payload
# and reads its exit code and what it said. Nothing reaches the network (L2).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-gh-watch-interval.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

payload(){ # payload <command> [tool]
  python3 -c 'import json, sys; print(json.dumps({"tool_name": sys.argv[2], "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[3]}))' "$1" "${2:-Bash}" "$WORKDIR"
}
judge(){ # judge <command> [tool]: sets out and rc
  out="$(payload "$1" "${2:-Bash}" | bash "$HOOK" 2>&1)"; rc=$?
}
refused(){ # refused <name> <command>
  judge "$2"
  check_eq "#1014 refused: $1" "2" "$rc"
  check "#1014 and the refusal names the fix: $1" "--interval 60" "$out"
}
allowed(){ # allowed <name> <command>
  judge "$2"
  check_eq "#1014 allowed: $1" "0" "$rc"
  check_eq "#1014 and nothing is said: $1" "" "$out"
}

# 1. A watcher at gh's own default, or any interval under a minute, is refused.
refused "gh pr checks --watch at gh's 10 second default" "gh pr checks 12 --watch"
refused "an interval of 10" "gh pr checks 12 --watch --interval 10"
refused "an interval of 30, short flag" "gh pr checks 12 --watch -i 30"
refused "an interval of 20, joined with =" "gh pr checks --watch --interval=20 12"
refused "an interval of 5, short flag joined" "gh pr checks 12 --watch -i5"
refused "behind rtk, piped on" "rtk gh pr checks 1036 --watch 2>&1 | tail -15"
refused "behind a scoped token and a cd" 'cd /tmp && GH_TOKEN=$(gh auth token -u someone) gh pr checks 3 --watch'
refused "gh named by its path" "/opt/homebrew/bin/gh pr checks 3 --watch --repo acme/widget"
refused "on the second line of the command" "$(printf 'echo start\ngh pr checks 9 --watch')"
refused "gh run watch at its 3 second default" "gh run watch 123456"
refused "gh run watch at 5 seconds" "gh run watch 123456 -i 5"
# A quote never closed leaves only the crude cut at every separator, which still holds the watcher;
# this used to stand the guard down in silence (claude-config#1065).
refused "after a quote never closed, read by the crude cut" "echo don't; gh pr checks 12 --watch"
# gh takes the subcommand's flags in front of it (claude-config#1188).
refused "#1188 -R in front of pr checks" "gh -R acme/widget pr checks 12 --watch"
refused "#1188 -R between run and watch" "gh run -R acme/widget watch 123456"
refused "#1188 --repo=x in front, behind env" "env GH_TOKEN=x gh --repo=acme/widget pr checks 12 --watch -i 5"
# Run by another program it is the same watch (claude-config#1478).
refused "#1478 in bash -c" "bash -c 'gh pr checks 12 --watch'"
refused "#1478 through eval" "eval gh run watch 123456"
refused "#1478 through nohup in the background" "nohup gh pr checks 12 --watch &"
refused "#1478 through timeout" "timeout 600 gh run watch 123456"
# The shell runs the substitutions in the body of a heredoc whose end marker is unquoted
# (claude-config#2053); a quoted marker keeps the body text.
refused "#2053 in a substitution in an unquoted heredoc body" $'cat <<EOF\n$(gh pr checks 12 --watch)\nEOF'
allowed "#2053 in a quoted heredoc body, which is text" $'cat <<\'EOF\'\n$(gh pr checks 12 --watch)\nEOF'
judge "gh -R acme/widget pr checks 12 --watch"
check "#1188 the command it suggests keeps the flag that was in front" "gh pr checks -R acme/widget 12 --watch --interval 60" "$out"

judge "gh pr checks 12 --watch"
check "#1014 the refusal says what the default costs" "every 10 seconds" "$out"
check "#1014 and whose allowance it spends" "GraphQL allowance" "$out"
check "#1014 and gives the command to run instead" "gh pr checks 12 --watch --interval 60" "$out"
judge "rtk gh pr checks 1036 --watch -i 30 2>&1 | tail -15"
check "#1014 the command it suggests leaves out the shell's redirection" "  gh pr checks 1036 --watch --interval 60" "$out"
judge "gh run watch 123456"
check "#1014 a run watch refusal names its own default" "every 3 seconds" "$out"
check "#1014 and gives its own command to run instead" "gh run watch 123456 --interval 60" "$out"

# 2. A minute or slower passes, as does everything that is not a fast watcher.
allowed "an interval of 60" "gh pr checks 12 --watch --interval 60"
allowed "an interval of 120, joined with =" "gh pr checks 12 --watch --interval=120"
allowed "short flag 60" "gh pr checks 12 --watch -i 60"
allowed "short flag joined 90" "gh pr checks 12 --watch -i90"
allowed "a run watch at 60" "gh run watch 5 --interval 60"
allowed "gh pr checks without --watch reads once" "gh pr checks 12"
allowed "a watcher only quoted in an echo" 'echo "gh pr checks 12 --watch"'
allowed "a watcher only written in a heredoc body" "$(printf "cat > notes.md <<'EOF'\ngh pr checks 1 --watch\nEOF")"
allowed "an interval it cannot read is left to run" 'gh pr checks 12 --watch --interval "$N"'
allowed "an ordinary command" "ls -la"
allowed "a git command that mentions watch" "git log --grep watch"
# A pair of braces both shells expand makes the word watch in a payload that holds it nowhere
# (claude-config#5178): they run the first of these as gh run -R=o/xch watch 123456.
refused "#5178 the word watch made by a pair of braces" "gh run {-R=o/x,wat}ch 123456"
refused "#5178 control: the command that pair makes, typed plain" "gh run -R=o/xch watch 123456"
refused "#5178 the flag made by a pair of braces" "gh pr checks 12 --wat{ch,ch}"
refused "#5178 control: the flag given twice, typed plain" "gh pr checks 12 --watch --watch"
allowed "#5178 control: a pair that makes no watcher" "ls src/{a,b}"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_HOOK="$HOOK"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  HOOK="$WORKDIR/bp-$bp_how/check-gh-watch-interval.sh"
  refused "#5178 the word watch made by a pair of braces, with lib/brace-pair.sh $bp_how" "gh run {-R=o/x,wat}ch 123456"
  allowed "#5178 control: a pair that makes no watcher, with lib/brace-pair.sh $bp_how" "ls src/{a,b}"
done
HOOK="$KEPT_HOOK"

# Built is not wired (L3): the hook is registered to see every Bash call before it runs. In the
# repository the hooks block is payload/settings.hooks.json; installed under ~/.claude it is
# settings.json, the file Claude Code reads. Naming only the repository's spelling passed in CI and
# failed in the hook suite every pull runs, on 2026-10-10, the first pull after #1049.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
# Neither being there is not a pass: a check with no file to read answers like one that found the
# hook unwired, and says nothing about why (L98).
check_eq "#1014 a settings file holding the hooks block is beside the hooks" "yes" \
  "$([ -n "$SETTINGS" ] && echo yes || echo "neither settings.hooks.json nor settings.json beside $DIR")"
wired="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("PreToolUse", []) if m.get("matcher") == "Bash"
          for h in m["hooks"] if h.get("command", "").endswith("/hooks/check-gh-watch-interval.sh")))' "${SETTINGS:-/dev/null}")"
check_eq "#1014 registered once as a PreToolUse hook on Bash" "1" "$wired"

# 3. With no python3 the command cannot be read, and it stands down saying so, never silently: the
# command still runs, exit 0, and the line is the systemMessage on stdout, which Claude Code shows
# (claude-config#1912). It was exit 1, the non-blocking error whose first stderr line is shown
# (#1065), until "onFailure": "block" made exit 1 a refusal. Before #1065 it was exit 0 with the line
# on stderr only, which Claude Code throws away, so the guard was off in silence (L98).
. "$DIR/lib/hook-notice.sh"
# notice_of <label> <ERE>: rc must be 0 and $json one JSON object whose systemMessage matches.
notice_of(){ local why; why="$(hook_notice_verdict "$json" "$2")"; if [ "$rc" -eq 0 ] && [ -z "$why" ]; then ok; else bad "$1 (exit $rc) $why"; fi; }
NOPY="$WORKDIR/nopy"; mkdir -p "$NOPY"
for t in bash cat dirname sed awk tr head grep jq printf; do
  p="$(command -v "$t" 2>/dev/null)" && [ -x "$p" ] && ln -sf "$p" "$NOPY/$t"
done
pl="$(payload "gh pr checks 12 --watch")"
json="$(printf "%s" "$pl" | PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>/dev/null)"; rc=$?
notice_of "#1912 with no python3 it does not block, and says it did not run where it is shown" "DID NOT RUN"

# 4. The shared reader missing, or a payload nothing can read, is the same: the command runs, and one
# line names what is missing and how to put it back (claude-config#1065).
LONE="$WORKDIR/lone"; mkdir -p "$LONE/lib"
cp "$HOOK" "$LONE/"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LONE/lib" hook-notice.sh || bad "#2204 hook-notice.sh could not be installed beside the lone hook"
json="$(payload "gh pr checks 12 --watch" | bash "$LONE/check-gh-watch-interval.sh" 2>/dev/null)"; rc=$?
notice_of "#1065 with lib/push-scope.sh missing it does not block, and names the missing file and the remedy" "lib/push-scope.sh.*claude-sync pull"
notice_of "#1065 in one line" '\A[^\n]*\Z'
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LONE/lib" push-scope.sh || bad "#2204 push-scope.sh could not be installed beside the lone hook"
json="$(payload "gh pr checks 12 --watch" | bash "$LONE/check-gh-watch-interval.sh" 2>/dev/null)"; rc=$?
notice_of "#1065 with lib/shell-words.py missing it does not block, and names that file and the remedy" "shell-words.py.*claude-sync pull"
json="$(printf "{\"tool_input\": {\"command\": \"gh pr checks 12 --watch\"" | bash "$HOOK" 2>/dev/null)"; rc=$?
notice_of "#1065 a payload nothing can read does not block, and says the payload could not be read" "could not read the hook payload"
# The control: the cheap exit for a command that never mentions a watch stays silent and clean, with
# the reader missing, because there was nothing for the guard to judge (L54).
out="$(payload "ls -la" | bash "$LONE/check-gh-watch-interval.sh" 2>&1)"; rc=$?
check_eq "#1065 control: a command with no watch passes in silence even with the reader missing" "0|" "$rc|$out"

# 5. A redirection in front of gh is the shell's, never the command's name (claude-config#2235).
# `2>/dev/null gh pr checks 12 --watch` polls at gh's default interval. The reader took the redirection for
# the command's name, so the guard saw a command named 2>/dev/null and let it run. Each case also runs
# through a copy of the hooks whose reader passes no redirection over, which must let it through (L1).
if python3 -B "$DIR/lib/loose-reader.py" "$DIR" "$WORKDIR/loose-redirects" redirects; then ok; else
  bad "#2235 the loose copy of the hooks is made"; fi
redirected(){ # redirected <name> <command>
  refused "#2235 $1" "$2"
  out="$(payload "$2" | bash "$WORKDIR/loose-redirects/check-gh-watch-interval.sh" 2>&1)"; rc=$?
  check_eq "#2235 the loose copy lets it through, so the case is one the fix decides: $1" "0|" "$rc|$out"
}
redirected "behind an error redirection" "2>/dev/null gh pr checks 12 --watch"
redirected "behind an output redirection" "> /dev/null gh run watch 123456"
redirected "behind input and an assignment" "</dev/null A=1 gh pr checks 12 --watch -i 5"
allowed "#2235 control: a minute interval behind a redirection" "2>/dev/null gh pr checks 12 --watch --interval 60"

# The same watcher written across a line a backslash joins to the next is the same watcher
# (claude-config#3470): the shell removes the backslash and its line break before it reads words,
# and the form this gate reads wrote the line break as a separator the backslash then escaped, so
# each of these exited 0. PAIR is that pair, a backslash and then a line break.
PAIR=$'\\\n'
refused "#3470 gh run, the pair, watch" "gh run ${PAIR}watch 123456"
refused "#3470 after && and the pair, gh pr checks --watch" "echo ok && ${PAIR}gh pr checks 12 --watch"
allowed "#3470 control: gh run, the pair, view" "gh run ${PAIR}view 123456"
allowed "#3470 control: a minute interval after the pair" "gh pr checks 12 --watch ${PAIR}--interval 60"

# The same watcher written after a heredoc's opener, on the opener's own line, is the same watcher
# (claude-config#3739): the shell runs every command on that line and reads the body from the next,
# and the form this gate reads wrote the line break as "; ", so the ; after the opener was taken for
# the line break that starts the body and each of these exited 0.
NL=$'\n'
refused "#3739 gh run watch after a heredoc's opener" "cat <<EOF; gh run watch 123456${NL}body${NL}EOF"
refused "#3739 gh pr checks --watch after a quoted marker" "cat <<'EOF'; gh pr checks 12 --watch${NL}body${NL}EOF"
refused "#3739 gh run watch on a command of one line" "cat <<EOF; gh run watch 123456; EOF"
allowed "#3739 control: gh run view after a heredoc's opener" "cat <<EOF; gh run view 123456${NL}body${NL}EOF"
allowed "#3739 control: a minute interval after a heredoc's opener" "cat <<EOF; gh pr checks 12 --watch --interval 60${NL}body${NL}EOF"
allowed "#3739 control: a watcher written in the heredoc's body alone" "cat <<EOF${NL}x; gh run watch 123456${NL}EOF"

# A word written across the pair is in the payload in two pieces, so the look for the word in
# the payload as it arrives answers for no payload that holds the pair (claude-config#3739).
refused "#3739 gh run wat, the pair, ch" "gh run wat${PAIR}ch 123456"
refused "#3739 gh pr checks --wa, the pair, tch" "gh pr checks 12 --wa${PAIR}tch"
refused "#3739 gh run wat, the pair, ch in a wrapper's string" "bash -c 'gh run wat${PAIR}ch 123456'"
allowed "#3739 control: gh run vi, the pair, ew" "gh run vi${PAIR}ew 123456"
# With no reader the pieces cannot be joined, so only a payload naming a watch whole is said to
# be not judged, as it always was.
out="$(payload "echo one ${PAIR}two" | PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1)"; rc=$?
check_eq "#3739 with no python3 a command that holds the pair and names no watch whole passes in silence" "0|" "$rc|$out"
json="$(payload "gh run ${PAIR}watch 123456" | PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>/dev/null)"; rc=$?
notice_of "#3739 with no python3 a command that names a watch whole beside the pair is still said to be not judged" "DID NOT RUN"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
