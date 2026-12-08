#!/usr/bin/env bash
# Tests that no way of handing a shell its commands runs a guarded command the shared reader does
# not read (claude-config#4507). Run: bash ~/.claude/hooks/test-shell-feed-shapes.sh
#
# lib/shell-feed-shapes.py builds every call its parts make (a feeder, a shell and what stands in
# front of its name), runs each under a real bash and zsh with stand ins that write what ran, and
# asks lib/shell-words.py for its reading. A call whose guarded command a shell ran, and that the
# reader neither gives as a command nor names as a line it could not read, fails here by name.
# The same calls asked of each gate's own hook are test-shell-feed-shapes-gates.sh and
# test-shell-feed-shapes-merge-gates.sh.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

missing=""
for f in lib/shell-feed-shapes.py lib/shell-feed-shapes-suite.sh lib/shell-words.py; do
  [ -f "$DIR/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
  echo "FAIL: test-shell-feed-shapes: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$DIR/lib/shell-feed-shapes-suite.sh"
sfs_setup

echo "the generator: the same calls every time, and as many as its parts make"
# Feeders, launches, calls with no shell named, and calls in all. A part added or removed changes
# this line on purpose, in the commit that does it.
EXPECTED_COUNTS="32 20 23 663"
got="$(python3 -B "$SFS_ENGINE" count 2>&1)"
if [ "$got" = "$EXPECTED_COUNTS" ]; then check "the parts make the calls expected" ok
else check "the parts make the calls expected" "count printed [$got], expected [$EXPECTED_COUNTS]"; fi
python3 -B "$SFS_ENGINE" list > "$WORK/list-1" 2>&1
python3 -B "$SFS_ENGINE" list > "$WORK/list-2" 2>&1
lines="$(grep -c . "$WORK/list-1")"
if [ "$lines" = "${EXPECTED_COUNTS##* }" ]; then check "the list holds every call" ok
else check "the list holds every call" "$lines lines, expected ${EXPECTED_COUNTS##* }"; fi
if cmp -s "$WORK/list-1" "$WORK/list-2"; then check "two listings are the same calls in the same order" ok
else check "two listings are the same calls in the same order" "they differ"; fi
repeated="$(cut -f1 "$WORK/list-1" | sort | uniq -d | tr '\n' ' ')"
if [ -z "$repeated" ]; then check "no two calls share a name" ok
else check "no two calls share a name" "repeated: $repeated"; fi
# The shapes the issue names stand in the list as written there.
cut -f2 "$WORK/list-1" > "$WORK/list-calls"
for want in \
  "echo 'git worktree add /tmp/x -b y' | bash" \
  "printf '%s\\\\n' 'git worktree add /tmp/x -b y' | sh" \
  "bash <<< 'git worktree add /tmp/x -b y'" \
  "cat <<'EOF' | tee /dev/null | bash\\ngit worktree add /tmp/x -b y\\nEOF" \
  "sed -e 's/^#//' <<'EOF' | bash\\n#git worktree add /tmp/x -b y\\nEOF" \
  "{ cat <<'EOF'\\ngit worktree add /tmp/x -b y\\nEOF\\n} | bash" \
  "cat > ./made.sh <<'EOF'\\ngit worktree add /tmp/x -b y\\nEOF\\nbash ./made.sh" \
  "bash <(cat <<'EOF'\\ngit worktree add /tmp/x -b y\\nEOF\\n)" \
  "builtin command bash -c 'git worktree add /tmp/x -b y'" \
  "builtin eval 'git worktree add /tmp/x -b y'"; do
  if grep -qxF -- "\"$want\"" "$WORK/list-calls"; then check "the list holds a shape the issue names" ok
  else check "the list holds a shape the issue names" "not found: $want"; fi
done
# The guarded command typed behind a word the shell reads past (claude-config#4526).
for want in \
  "builtin command git worktree add /tmp/x -b y" \
  "noglob git worktree add /tmp/x -b y" \
  "nocorrect git worktree add /tmp/x -b y" \
  "nocorrect noglob git worktree add /tmp/x -b y"; do
  if grep -qxF -- "\"$want\"" "$WORK/list-calls"; then check "the list holds the command typed behind a word in front" ok
  else check "the list holds the command typed behind a word in front" "not found: $want"; fi
done
# The guarded command typed behind or inside one of zsh's forms that run it (claude-config#4597).
for want in \
  "coproc git worktree add /tmp/x -b y; wait" \
  "repeat 1 git worktree add /tmp/x -b y" \
  "repeat 2 { git worktree add /tmp/x -b y }" \
  "repeat 1 noglob git worktree add /tmp/x -b y" \
  "repeat -1+2 git worktree add /tmp/x -b y"; do
  if grep -qxF -- "\"$want\"" "$WORK/list-calls"; then check "the list holds the command typed behind one of zsh's forms" ok
  else check "the list holds the command typed behind one of zsh's forms" "not found: $want"; fi
done

echo "the reader: every call a real shell runs the guarded command of is read, or named as unreadable"
if sfs_run "the reader, every call" reader --hooks "$DIR" --work "$WORK/reader"; then
  calls="$(sfs_number calls)"; ran="$(sfs_number ran)"; unread="$(sfs_number unread)"
  quiet="$(sfs_number ran_in_no_shell)"; unmeasured="$(sfs_number unmeasured)"
  if [ "${calls:-0}" = "${EXPECTED_COUNTS##* }" ]; then check "the run took every call" ok
  else check "the run took every call" "it took ${calls:-none} of ${EXPECTED_COUNTS##* }"; fi
  # Every call is run and read, run by no shell, or named as unmeasured: none goes missing.
  if [ "$(( ${ran:-0} + ${quiet:-0} + ${unmeasured:-0} ))" = "${calls:-x}" ]; then check "every call is accounted for" ok
  else check "every call is accounted for" "ran ${ran:-0}, ran in no shell ${quiet:-0}, unmeasured ${unmeasured:-0}, of ${calls:-none}"; fi
  if [ "${unread:-x}" = 0 ]; then check "no call ran a guarded command the reader did not read" ok
  else check "no call ran a guarded command the reader did not read" "unread: ${unread:-not counted}"; fi
fi

echo "the reader says which readings may leave a command out, and which commands hand a shell a text unread"
says() {   # says <label> <command> <wanted: read_crudely() as a digit, then each command handed_unread() gives, in [ ], a + after one whose text the line wrote to a file first> [names: read as a caller that asks for builtin and the shell's other words in front as the command's name]
  local got
  got="$(printf '%s' "$2" | python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
sw.MODIFIERS_NAME = sys.argv[2] == "names"
spec.loader.exec_module(sw)
s = sys.stdin.read()
print("%d%s" % (sw.read_crudely(s), "".join("[%s]%s" % (c, "+" if made else "") for c, made in sw.handed_unread(s))))
' "$DIR/lib/shell-words.py" "${4:-}" 2>&1)"
  if [ "$got" = "$3" ]; then check "$1" ok; else check "$1" "got $got, wanted $3"; fi
}
says "a filter's output run by a shell is crude, and the shell is handed it unread" "$(printf "sed -e 's/^#//' <<'EOF' | sh\n#true\nEOF")" "1[sh]"
says "the same behind builtin command gives the command from builtin on, to a caller that asks for builtin as a name" "$(printf "sed -e 's/^#//' <<'EOF' | builtin command sh\n#true\nEOF")" "1[builtin command sh]" names
says "#4526 and the shell itself to every other caller, which is read past builtin command" "$(printf "sed -e 's/^#//' <<'EOF' | builtin command sh\n#true\nEOF")" "1[sh]"
says "a script a filter writes and a shell then runs is handed unread, from a file the line wrote" "sed 's/a/b/' x.sh > f.sh; bash f.sh" "1[bash f.sh]+"
says "an assignment in front is not part of the command given" "sed 's/a/b/' x.sh > f.sh; A=1 bash f.sh" "1[bash f.sh]+"
says "a file a filter writes, read back as a shell's input, is from a file the line wrote" "sed 's/a/b/' x.sh > f.sh; bash < f.sh" "1[bash < f.sh]+"
says "a file a filter writes and the line then sources is from a file the line wrote" "sed 's/a/b/' x.sh > f.sh; source f.sh" "1[source f.sh]+"
says "a file written twice and then run is from a file the line wrote" "echo a > f.sh; sed 's/a/b/' x.sh >> f.sh; bash f.sh" "1[bash f.sh]+"
says "a file on disk read as a shell's input, which the line does not write, is not" "sed 's/a/b/' x.sh > g.sh; bash < f.sh" "1[bash < f.sh]"
says "a script on disk the line does not write hands nothing unread" "sed 's/a/b/' x.sh > g.sh; bash f.sh" "0"
says "a quote that never closes is crude, with nothing handed unread" 'git status "x' "1"
says "words the line states, piped to a shell, are neither" "echo 'git status' | bash" "0"
says "a filter whose output no shell runs is neither" "echo 'git status' | sed -e 's/a/b/'" "0"
# What a -c string's own reading says reaches the line's: the string's commands are commands the
# line runs.
says "a filter's output a shell runs inside a -c string is crude, and that shell is handed it unread" \
  "$(printf "bash -c \"sed -e 's/^#//' <<EOF | sh\n#true\nEOF\"")" "1[sh]"
says "a quote that never closes inside a -c string is crude, with nothing handed unread" "bash -c \"git status 'x\"" "1"
says "a -c string the reader reads whole is neither" "bash -c 'git status; echo ok'" "0"
read_exit() {   # read_exit <label> <command> <wanted exit code of the read mode>
  local code
  printf '%s' "$2" | python3 -B "$DIR/lib/shell-words.py" read >/dev/null 2>&1
  code=$?
  if [ "$code" = "$3" ]; then check "$1" ok; else check "$1" "exited $code, wanted $3"; fi
}
read_exit "the read mode exits 3 for a filter's output a shell runs inside a -c string" \
  "$(printf "bash -c \"sed -e 's/^#//' <<EOF | sh\n#true\nEOF\"")" 3
read_exit "the read mode exits 0 for a -c string it reads whole" "bash -c 'git status; echo ok'" 0

# The same call asked twice is run afresh each time: the second run neither sees the first's files
# nor reads its stand ins' lines.
oracle_work="$(mktemp -d "${TMPDIR:-/tmp}/feed-oracle.XXXXXX")"
repeat="$(python3 -B - "$DIR/lib/shell-feed-shapes.py" "$oracle_work" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("feed_shapes_repeat", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
oracle = m.Oracle(sys.argv[2])
call = "[ -e ran-once ] || git push; touch ran-once"
first, _ = oracle.ran(call, "git push")
call2 = "[ -e ran-once ] && git push; touch ran-once"
second, _ = oracle.ran(call2, "git push")
third, _ = oracle.ran(call2, "git push")
again, _ = oracle.ran(call, "git push")
print("%d %d %d %d" % (len(first), len(second), len(third), len(again)))
PY
)"
rm -rf "$oracle_work"
outer=0
for s in bash zsh; do [ -x "/bin/$s" ] || [ -x "/usr/bin/$s" ] && outer=$((outer + 1)); done
if [ "$repeat" = "$outer 0 0 $outer" ]; then check "the stand in oracle runs a repeated call afresh" ok
else check "the stand in oracle runs a repeated call afresh" "got $repeat, wanted $outer 0 0 $outer"; fi

echo "a caller that reads what a shell is handed its own way can ask for the reading without it"
feeds() {   # feeds <label> <command> <feed, as python writes it> <wanted: every_command()'s commands, a | between>
  local got
  got="$(printf '%s' "$2" | python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("sw", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
# feed="builtin" is asked by a caller that reads builtin as the name of the command, so that is
# how the reader is loaded for it.
sw.MODIFIERS_NAME = sys.argv[2] == "builtin"
spec.loader.exec_module(sw)
feed = {"True": True, "False": False}.get(sys.argv[2], sys.argv[2])
print(" | ".join(t.strip() for _, t, _, _, _ in sw.every_command(sys.stdin.read(), feed=feed)))
' "$DIR/lib/shell-words.py" "$3" 2>&1)"
  if [ "$got" = "$4" ]; then check "$1" ok; else check "$1" "got $got, wanted $4"; fi
}
feeds "asked for nothing, the piped words follow the shell" "echo 'git status' | bash" True "echo 'git status' | bash | git status"
feeds "feed=False leaves the piped words out" "echo 'git status' | bash" False "echo 'git status' | bash"
feeds "feed=False leaves out a file the line writes and runs" "echo 'git status' > f.sh; bash f.sh" False "echo 'git status' > f.sh | bash f.sh"
feeds "feed=False still reads a string" "bash -c 'git status'" False "bash -c 'git status' | git status"
feeds "#4526 asked for nothing, the words piped to a shell behind builtin follow it too" "echo 'git status' | builtin command bash" True "echo 'git status' | builtin command bash | git status"
feeds "#4526 and so do those piped to a shell behind noglob" "echo 'git status' | noglob bash" True "echo 'git status' | noglob bash | git status"
feeds "feed=builtin leaves the piped words out of a shell with no builtin in front" "echo 'git status' | bash" builtin "echo 'git status' | bash"
feeds "feed=builtin gives the words piped to a shell behind builtin" "echo 'git status' | builtin command bash" builtin "echo 'git status' | builtin command bash | git status"
feeds "feed=builtin gives a process substitution a shell behind builtin reads" "A=1 builtin command sh < <(echo 'git status')" builtin "echo 'git status' | A=1 builtin command sh < <(echo 'git status') | git status"
feeds "feed=builtin gives a file the line writes and then sources behind builtin" "echo 'git status' > f.sh; builtin source f.sh" builtin "echo 'git status' > f.sh | builtin source f.sh | git status"
feeds "feed=builtin inside a string reads the same way" "bash -c \"echo 'git status' | builtin command bash; echo 'git log' | sh\"" builtin "bash -c \"echo 'git status' | builtin command bash; echo 'git log' | sh\" | echo 'git status' | builtin command bash | git status | echo 'git log' | sh"

# A guarded command file holding a byte that is not UTF-8 is refused in words, never with a traceback.
bad_slack="$(mktemp "${TMPDIR:-/tmp}/feed-bad-slack.XXXXXX")"
printf 'gh pr merge \377 7\n' > "$bad_slack"
bad_err="$(python3 -B "$DIR/lib/shell-feed-shapes.py" count --slack "$bad_slack" 2>&1 >/dev/null)"; bad_rc=$?
rm -f "$bad_slack"
if [ "$bad_rc" = 2 ]; then check "a guarded command with a byte that is not text exits 2" ok; else check "a guarded command with a byte that is not text exits 2" "exit $bad_rc"; fi
case "$bad_err" in
  *Traceback*) check "a byte that is not text raises no traceback" "got: ${bad_err:0:200}" ;;
  *"does not stand whole"*) check "a byte that is not text raises no traceback" ok ;;
  *) check "a byte that is not text is named as a character that does not stand whole" "got: ${bad_err:0:200}" ;;
esac

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
