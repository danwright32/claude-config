#!/usr/bin/env bash
# Tests for the payload write gate reading other spellings of the four routes of claude-config#3872:
# a delete by find, a folder change the shell never makes, a patch typed into the command, and a
# command after pushd, popd or chdir.
#
# What this suite holds:
#   F1  a move the shell itself refuses (a second word, an option, a blank inside the quoted
#       folder) is one that may not have been made, so the write after it is judged where the
#       session was too;
#   F2  where the reading of folder changes gives up, a patch command in the text is refused,
#       however the patch is fed;
#   F3  find reads its folders after --, fills escaped braces, and is read when xargs runs it;
#   F4  a typed patch is read when it is fed to a group, a subshell, an if or a shell string;
#   F5  a typed patch is read for the names in its diff, rename, copy and binary headers, and
#       refused when a header is there whose names cannot be read;
#   F6  a folder option that names the payload folder with no slash is read;
#   F7  a move to a path whose missing part is followed by .. is not taken for made;
#   F8  a script file run after a move that may not be made is read where the session is too;
#   F9  a find that xargs runs is read when a here string or a process substitution feeds it;
#   F10 a typed patch is read in a group whose command names its own input, and when a process
#       substitution hands it over;
#   F11 every header on a line of the command is read, and a name printf fills in is not one the
#       gate can read;
#   F12 a folder option cut short is read as git and patch take it;
#   F13 a quoted second word that reads as a redirect is a second word;
#   F14 a patch command beside a here document is refused in words that are true of it;
#   F15 a chdir is never taken for made, a folder must be one that can be entered, and the reader
#       is left as it was found;
#   F16 the refusal for more folder changes than are followed says what to do, and a command
#       xargs runs that the reader fails on is refused;
#   F17 a refusal for a patch command says only what is true of the command it is printed on;
#   F18 an echo or printf named by its path or after command types a patch too, and own input may
#       be written with more slashes;
#   F19 a command whose name only starts with echo or printf is no echo and no printf;
#   F20 a find is read past a semicolon of its own (\; or one in quotes), and a + ends the
#       command it runs only straight after {};
#   and, last, that the suite makes and removes nothing when no throwaway folder can be made.
# Each has a control beside it: a harmless command of the same shape that stays allowed.
#
# Every file here is a stand in under a temporary folder. The watcher is a real process with a
# real command line, for the reason test-payload-write-gate.sh gives (L52).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-route-forms: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

FIX="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-forms.XXXXXXXX")" || exit 1
# A cd to an empty name stays where it is and ends well, so a mktemp that gave nothing would name
# the folder this suite was started in as the one to fill and then remove.
[ -n "$FIX" ] && [ -d "$FIX" ] || exit 1
FIX="$(cd "$FIX" && pwd -P)" || exit 1
case "${FIX%/}" in ''|/|"${HOME%/}"|"$(pwd -P)") echo "refusing to run: throwaway directory came back as '$FIX'" >&2; exit 2 ;; esac
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, as in the sibling suites: the development checkout and the one the daemon runs from.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/dev/tests" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/payload/hooks/x.sh"
: > "$FIX/dev/tests/a.sh"
: > "$FIX/src/payload/LESSONS.md"
: > "$FIX/elsewhere/a.txt"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
# It sleeps longer than this suite is allowed to run (SUITE_WALL_DEFAULT), so it cannot go partway
# through a slow run (claude-config#3775). The last check says so if it does.
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *) not_run "the fixture watcher process could not be started with a readable command line" ;;
esac

RC=0; OUT=""
unset CLAUDE_CODE_SESSION_ID
runbash(){ # runbash <command> <cwd>
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": "", "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "$2" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$HOOK" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2'" ;; esac; }

# The fixture is only a fixture if the plain write is refused and a plain write elsewhere is not.
runbash "rm payload/hooks/x.sh" "$FIX/dev"
refused "control: the remove typed directly in the checkout is refused"
runbash "echo x > $FIX/elsewhere/a.txt" "$FIX/elsewhere"
allowed "control: a write outside any checkout is let through"

ELSE="$FIX/elsewhere"
RM="rm payload/hooks/x.sh"

echo "F1: a move the shell itself refuses may not have been made"

runbash "cd $ELSE extra; $RM" "$FIX/dev"
refused "F1 a remove after a cd given a second word"
says "F1 and the refusal names the file in the checkout the session is in" "$FIX/dev/payload/hooks/x.sh"
runbash "cd -Z $ELSE; $RM" "$FIX/dev"
refused "F1 a remove after a cd given an option the shell does not know"
runbash "cd -x $ELSE; echo x > payload/hooks/x.sh" "$FIX/dev"
refused "F1 a redirect after a cd given another such option"
runbash "cd \"$ELSE \"; $RM" "$FIX/dev"
refused "F1 a remove after a cd to a quoted folder name that ends in a blank"
runbash "cd \"$ELSE \" && true; $RM" "$FIX/dev"
refused "F1 the same with the cd joined to another command"
runbash "cd $ELSE >/dev/null extra; $RM" "$FIX/dev"
refused "F1 a remove after a cd with a second word behind a redirect"
runbash "cd $ELSE 2>/dev/null extra; $RM" "$FIX/dev"
refused "F1 the same with the error sent away"
runbash "cd -P -- $ELSE extra; $RM" "$FIX/dev"
refused "F1 a remove after a cd with a second word behind --"
runbash "cd $ELSE $ELSE; $RM" "$FIX/dev"
refused "F1 a remove after a cd given the folder twice"
runbash "pushd $ELSE extra; $RM" "$FIX/dev"
refused "F1 a remove after a pushd given a second word"
runbash "pushd -n $ELSE; $RM" "$FIX/dev"
refused "F1 a remove after pushd -n, which moves nothing"
runbash "cd $ELSE; $RM" "$FIX/dev"
allowed "F1 control: a remove after a plain cd to a folder that is there lands in that folder"
runbash "cd $ELSE >/dev/null; $RM" "$FIX/dev"
allowed "F1 control: the same with the output of the cd sent away"
runbash "cd \"$ELSE\" && $RM" "$FIX/dev"
allowed "F1 control: the same with the folder in quotes and the remove joined by &&"
runbash "pushd $ELSE; $RM" "$FIX/dev"
allowed "F1 control: a remove after a plain pushd to a folder that is there lands in that folder"

echo "F2: where the reading of folder changes gives up, a patch command is refused"

GONE6="cd /n1-3872; cd /n2-3872; cd /n3-3872; cd /n4-3872; cd /n5-3872; cd /n6-3872"
GONE9="$GONE6; cd /n7-3872; cd /n8-3872; cd /n9-3872"
MAYBE8="[ -d a ] && cd /usr; [ -d b ] && cd /bin; [ -d c ] && cd /etc; [ -d d ] && cd /var; [ -d e ] && cd /opt; [ -d f ] && cd /sbin; [ -d g ] && cd /dev; [ -d h ] && cd /Library"
PRINTED="printf '%s\\n' '--- a/payload/hooks/x.sh' '+++ b/payload/hooks/x.sh' '@@ -1 +1 @@' '-a' '+b'"
runbash "$GONE6; $PRINTED | git apply" "$FIX/dev"
refused "F2 a patch fed by printf after six folder changes that fail"
says "F2 and the refusal names the file the patch writes" "$FIX/dev/payload/hooks/x.sh"
runbash "$GONE6; cat $ELSE/a.txt | git apply" "$FIX/dev"
refused "F2 a patch fed from a file by another command after six such changes"
says "F2 and the refusal says what the command holds" "which holds the word patch, or git with the word apply after it"
runbash "$GONE9; $PRINTED | git apply" "$FIX/dev"
refused "F2 the same after nine"
runbash "$GONE9; echo '--- a/payload/hooks/x.sh
+++ b/payload/hooks/x.sh
@@ -1 +1 @@
-a
+b' | patch -p1" "$FIX/dev"
refused "F2 a patch fed by echo to patch after nine folder changes that fail"
runbash "$MAYBE8; $PRINTED | git apply" "$FIX/dev"
refused "F2 a patch fed by printf after eight folder changes that may never run"
runbash "$GONE9; ls tests" "$FIX/dev"
refused "F2 any command after more such changes than the gate follows is refused in a checkout at risk"
says "F2 and the refusal says there are more folder changes than it follows" "more folder changes"
runbash "$GONE9; ls payload/hooks" "$ELSE"
refused "F2 and anywhere, when the command names a payload path"
GONE3="cd /n1-3872; cd /n2-3872; cd /n3-3872"
runbash "$GONE3; ls payload/hooks" "$FIX/dev"
allowed "F2 control: a listing after three folder changes that fail, which the gate follows"
runbash "$GONE3; $PRINTED | cat" "$FIX/dev"
allowed "F2 control: after three, the words of a patch printed to a command that applies nothing"
runbash "$GONE3; $PRINTED | git apply" "$FIX/dev"
refused "F2 control: after three, the patch is read by its names and refused"
runbash "$GONE9; ls tests" "$ELSE"
allowed "F2 control: a listing after nine such changes, outside any checkout"
runbash "$GONE9; printf '%s\\n' '--- a/tests/a.sh' '+++ b/tests/a.sh' '@@ -1 +1 @@' '-a' '+b' | git apply" "$ELSE"
allowed "F2 control: a patch that names no payload path after nine such changes, outside any checkout"

echo "F3: find after --, with escaped braces, and run by xargs"

runbash "find -- payload/hooks -name x.sh -delete" "$FIX/dev"
refused "F3 find -delete with -- before the folder"
says "F3 and the refusal names the folder it searches" "$FIX/dev/payload/hooks"
runbash "find -P -- payload/hooks -name x.sh -delete" "$FIX/dev"
refused "F3 the same with an option before the --"
runbash "find -- payload/hooks -name x.sh -exec rm {} +" "$FIX/dev"
refused "F3 find -exec rm with -- before the folder"
runbash "find payload/hooks -name x.sh -exec rm \\{\\} \\;" "$FIX/dev"
refused "F3 find -exec rm with both braces escaped"
runbash "find payload/hooks -name x.sh -exec rm \\{} \\;" "$FIX/dev"
refused "F3 find -exec rm with one brace escaped"
runbash "echo payload/hooks | xargs -I{} find {} -delete" "$FIX/dev"
refused "F3 a find that xargs runs on the folder it is fed"
runbash "ls -d payload/hooks | xargs -I% find % -name x.sh -delete" "$FIX/dev"
refused "F3 the same with another word standing for the folder"
runbash "echo payload/hooks | xargs -J % find % -name x.sh -delete" "$FIX/dev"
refused "F3 the same with -J"
runbash "printf 'payload/hooks\\n' | xargs -n1 -I{} find {} -name x.sh -exec rm {} \\;" "$FIX/dev"
refused "F3 a find that xargs runs, which runs a remove"
runbash "echo payload/hooks | xargs -I{} sh -c 'find {} -delete'" "$FIX/dev"
refused "F3 a find in a string xargs hands a shell"
runbash "git ls-files payload/hooks | xargs -I{} find {} -delete" "$FIX/dev"
refused "F3 a find that xargs runs on what git lists"
runbash "find -- payload/hooks -name x.sh" "$FIX/dev"
allowed "F3 control: a find after -- that only lists"
runbash "find -- tests -name a.sh -delete" "$FIX/dev"
allowed "F3 control: find -delete after -- in a folder that is not payload"
runbash "find payload/hooks -name x.sh -exec grep -l a \\{\\} \\;" "$FIX/dev"
allowed "F3 control: escaped braces handed to a command that only reads"
runbash "echo payload/hooks | xargs -I{} find {} -name x.sh" "$FIX/dev"
allowed "F3 control: a find that xargs runs and that only lists"
runbash "echo tests | xargs -I{} find {} -name a.sh -delete" "$FIX/dev"
allowed "F3 control: a find that xargs runs on a folder that is not payload"

echo "F4: a typed patch fed to a group, a subshell, an if or a shell string"

PX=$'--- a/payload/hooks/x.sh\n+++ b/payload/hooks/x.sh\n@@ -1 +1 @@\n-a\n+b'
PT=$'--- a/tests/a.sh\n+++ b/tests/a.sh\n@@ -1 +1 @@\n-a\n+b'
runbash "(git apply) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to git apply in a subshell"
says "F4 and the refusal names the file the patch writes" "$FIX/dev/payload/hooks/x.sh"
runbash "{ git apply; } <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to git apply in a group in braces"
runbash "{ patch -p1; } <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to patch in a group in braces"
runbash "if true; then git apply; fi <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to git apply inside an if"
runbash "sh -c \"patch -p1\" <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to a shell string that runs patch"
runbash "bash -c 'git apply' <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to a shell string that runs git apply"
runbash "cat <<EOF | (git apply)"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F4 a patch piped from a heredoc into a subshell"
runbash "echo \"$PX\" | (cd . && git apply)" "$FIX/dev"
refused "F4 a patch piped from echo into a subshell"
runbash "(cd $FIX/dev && git apply) <<EOF"$'\n'"$PX"$'\n'"EOF" "$ELSE"
refused "F4 a patch fed to a subshell that enters the checkout first"
runbash "(git apply) <<EOF"$'\n''$PATCH'$'\n'"EOF" "$FIX/dev"
refused "F4 a patch fed to a subshell whose names cannot be read"
runbash "(git apply) <<EOF"$'\n'"$PT"$'\n'"EOF" "$FIX/dev"
allowed "F4 control: a patch fed to a subshell that names no payload path"
runbash "sh -c \"patch -p1\" <<EOF"$'\n'"$PT"$'\n'"EOF" "$FIX/dev"
allowed "F4 control: the same fed to a shell string"
runbash "(git apply $ELSE/p.patch)" "$FIX/dev"
allowed "F4 control: a patch file applied in a subshell is still left to the check after the call"
runbash "git diff | (cd $ELSE && git apply)" "$FIX/dev"
allowed "F4 control: another command's output piped into a subshell is still left to that check"

echo "F5: a typed patch is read for the names in its headers"

runbash "git apply <<EOF"$'\n'"$PT"$'\n'"diff --git a/payload/hooks/x.sh b/payload/hooks/z.sh"$'\n'"similarity index 100%"$'\n'"rename from payload/hooks/x.sh"$'\n'"rename to payload/hooks/z.sh"$'\n'"EOF" "$FIX/dev"
refused "F5 a rename of a payload file beside another file whose name reads"
says "F5 and the refusal names a file it writes" "$FIX/dev/payload/hooks/"
runbash "git apply <<EOF"$'\n'"$PT"$'\n'"diff --git a/payload/hooks/empty.sh b/payload/hooks/empty.sh"$'\n'"new file mode 100644"$'\n'"index 0000000..e69de29"$'\n'"EOF" "$FIX/dev"
refused "F5 an empty payload file made beside another file"
runbash "git apply <<EOF"$'\n'"$PT"$'\n'"diff --git a/payload/hooks/x.sh b/payload/hooks/x.sh"$'\n'"old mode 100644"$'\n'"new mode 100755"$'\n'"EOF" "$FIX/dev"
refused "F5 a mode change of a payload file beside another file"
runbash "git apply <<EOF"$'\n'"$PT"$'\n'"diff --git a/tests/a.sh b/payload/hooks/copy.sh"$'\n'"similarity index 100%"$'\n'"copy from tests/a.sh"$'\n'"copy to payload/hooks/copy.sh"$'\n'"EOF" "$FIX/dev"
refused "F5 a copy to a payload file beside another file"
runbash "git apply <<EOF"$'\n'"$PT"$'\n'"diff --git a/payload/hooks/x.sh b/payload/hooks/x.sh"$'\n'"deleted file mode 100644"$'\n'"index e69de29..0000000"$'\n'"EOF" "$FIX/dev"
refused "F5 the removal of an empty payload file beside another file"
runbash "git apply <<EOF"$'\n'"$PT"$'\n'"diff --git a/payload/hooks/x.bin b/payload/hooks/x.bin"$'\n'"index 0000000..1111111 100644"$'\n'"GIT binary patch"$'\n'"literal 1"$'\n'"IcmZPo000310RR91"$'\n\n'"literal 0"$'\n'"HcmV?d00001"$'\n\n'"EOF" "$FIX/dev"
refused "F5 a binary patch of a payload file beside another file"
runbash "git apply <<EOF"$'\n'"$PT"$'\n'"rename from tests/a.sh"$'\n'"rename to payload/hooks/z.sh"$'\n'"EOF" "$FIX/dev"
refused "F5 a rename line naming a payload file with no diff line for it"
runbash "printf '%s\\n' '--- a/tests/a.sh' '+++ b/tests/a.sh' 'diff --git a/payload/hooks/x.sh b/payload/hooks/z.sh' 'rename from payload/hooks/x.sh' 'rename to payload/hooks/z.sh' | git apply" "$FIX/dev"
refused "F5 the rename fed by printf"
runbash "printf -- '--- a/tests/a.sh\\n+++ b/payload/hooks/x.sh\\n@@ -1 +1 @@\\n-a\\n+b\\n' | patch -p1" "$FIX/dev"
refused "F5 a name on the line after one that printf writes"
runbash "git apply <<EOF"$'\n'"$PT"$'\n''diff --git a/$F b/$F'$'\n'"new file mode 100644"$'\n'"EOF" "$FIX/dev"
refused "F5 a header whose names only the shell knows beside another file"
runbash "git apply <<EOF"$'\n''--- "a/pay\154oad/hooks/x.sh"'$'\n''+++ "b/pay\154oad/hooks/x.sh"'$'\n'"@@ -1 +1 @@"$'\n'"-a"$'\n'"+b"$'\n'"EOF" "$FIX/dev"
refused "F5 a name written with an escape, which cannot be read"
runbash "patch -p0 <<EOF"$'\n'"*** payload/hooks/x.sh"$'\n'"--- /dev/null"$'\n'"***************"$'\n'"*** 1 ****"$'\n'"- a"$'\n'"--- 0 ----"$'\n'"EOF" "$FIX/dev"
refused "F5 a patch that names a payload file only after ***"
runbash "patch -p0 <<EOF"$'\n'"Index: payload/hooks/x.sh"$'\n'"@@ -1 +1 @@"$'\n'"-a"$'\n'"+b"$'\n'"EOF" "$FIX/dev"
refused "F5 a patch that names a payload file only after Index:"
runbash "git apply <<EOF"$'\n'"--- a/tests/a.sh"$'\n'"+++ b/tests/a.sh"$'\n'"@@ -1 +1,2 @@"$'\n'" a"$'\n''+echo "*** $1 ***"'$'\n'"EOF" "$FIX/dev"
allowed "F5 control: a line of the patch that holds *** and a value is no name"
runbash "git apply <<EOF"$'\n'"diff --git a/tests/a.sh b/tests/b.sh"$'\n'"similarity index 100%"$'\n'"rename from tests/a.sh"$'\n'"rename to tests/b.sh"$'\n'"EOF" "$FIX/dev"
allowed "F5 control: a rename between two files that are not payload"
runbash "git apply <<EOF"$'\n'"diff --git a/tests/a.sh b/tests/a.sh"$'\n'"old mode 100644"$'\n'"new mode 100755"$'\n'"EOF" "$FIX/dev"
allowed "F5 control: a mode change of a file that is not payload"
runbash "printf -- '--- a/tests/a.sh\\n+++ b/tests/a.sh\\n@@ -1 +1 @@\\n-a\\n+b\\n' | patch -p1" "$FIX/dev"
allowed "F5 control: a patch printf writes line by line that names no payload path"

echo "F6: a folder option that names the payload folder with no slash"

PH=$'--- a/hooks/x.sh\n+++ b/hooks/x.sh\n@@ -1 +1 @@\n-a\n+b'
runbash "git apply --directory=payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F6 git apply --directory=payload"
says "F6 and the refusal says it is applied inside a payload folder" "inside a payload folder"
runbash "git apply --directory payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F6 the folder as a word of its own"
runbash "git apply --directory \"payload\" <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F6 the folder in quotes"
runbash "git apply --directory=payload/ <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F6 control: the folder with a slash after it is refused as it was"
runbash "git apply --directory=\$D <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F6 a folder only the shell knows"
runbash "git apply --directory=payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev/tests"
refused "F6 the same from a folder below the top of the checkout, where git still counts from the top"
runbash "(git apply --directory=payload) <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F6 the same in a subshell"
runbash "git apply --directory=tests <<EOF"$'\n'$'--- a/a.sh\n+++ b/a.sh\n@@ -1 +1 @@\n-a\n+b'$'\n'"EOF" "$FIX/dev/tests"
allowed "F6 control: from that folder, a folder that is not payload"
runbash "git apply --directory=tests <<EOF"$'\n'$'--- a/a.sh\n+++ b/a.sh\n@@ -1 +1 @@\n-a\n+b'$'\n'"EOF" "$FIX/dev"
allowed "F6 control: a folder that is not payload"
runbash "git apply --directory=payloads-old <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
allowed "F6 control: a folder whose name only starts with the word"

echo "F7: a move to a path whose missing part is followed by .. is not taken for made"

mkdir -p "$ELSE/tmpd"
runbash "cd $ELSE/nothere-3872/..; $RM" "$FIX/dev"
refused "F7 a remove after a cd into a folder that is not there and back out of it"
says "F7 and the refusal names the file in the checkout the session is in" "$FIX/dev/payload/hooks/x.sh"
runbash "cd $ELSE/tmpd/../nothere-3872/..; echo x > payload/hooks/x.sh" "$FIX/dev"
refused "F7 a redirect after a cd whose second step is the one that is not there"
runbash "cd $ELSE/tmpd/nothere-3872/../..; $RM" "$FIX/dev"
refused "F7 the same two folders deep"
runbash "pushd $ELSE/nothere-3872/..; $RM" "$FIX/dev"
refused "F7 a remove after a pushd into a folder that is not there and back out of it"
runbash "cd $ELSE/a.txt/..; $RM" "$FIX/dev"
refused "F7 a remove after a cd into a file and back out of it"
runbash "cd $ELSE/nothere-3872/../tmpd; $RM" "$FIX/dev"
refused "F7 a remove after such a cd that goes on to a folder that is there"
runbash "cd ../elsewhere/nothere-3872/..; $RM" "$FIX/dev"
refused "F7 the same with the path counted from the session folder"
runbash "cd \"$ELSE/nothere-3872/..\"; find payload/hooks -name x.sh -delete" "$FIX/dev"
refused "F7 a find after such a cd in quotes"
runbash "cd $ELSE/nothere-3872/.. && true; echo x > payload/hooks/x.sh" "$FIX/dev"
refused "F7 a redirect after such a cd joined to another command"
runbash "cd $ELSE/tmpd/..; $RM" "$FIX/dev"
allowed "F7 control: a remove after a cd into a folder that is there and back out lands where the cd goes"
runbash "cd $ELSE/tmpd/../tmpd; $RM" "$FIX/dev"
allowed "F7 control: the same going back in"
runbash "cd ../elsewhere/tmpd/..; $RM" "$FIX/dev"
allowed "F7 control: the same with the path counted from the session folder"
runbash "pushd $ELSE/tmpd/..; $RM" "$FIX/dev"
allowed "F7 control: the same with pushd"

echo "F8: a script file run after a move that may not be made is read where the session is too"

# The file of the checkout writes a payload file; the one elsewhere writes nothing at risk.
printf '%s\n' 'echo x > payload/hooks/x.sh' > "$FIX/dev/rel.sh"
printf '%s\n' 'echo hi' > "$ELSE/rel.sh"
printf '%s\n' 'ls' > "$ELSE/list.sh"
runbash "bash rel.sh" "$FIX/dev"
refused "F8 control: the script file run with no move before it is refused"
runbash "cd /n1-3872; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd to a folder that is not there"
says "F8 and the refusal names the file the script writes" "$FIX/dev/payload/hooks/x.sh"
runbash "cd /n1-3872 2>/dev/null; sh ./rel.sh" "$FIX/dev"
refused "F8 the same with the error sent away and the file named from the folder"
runbash "false && cd $ELSE; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd behind && that never runs"
runbash "if false; then cd $ELSE; fi; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd inside an if"
runbash "cd $ELSE extra; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd given a second word"
runbash "cd -P $ELSE; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd given an option"
runbash "cd $ELSE/nothere-3872/..; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd into a folder that is not there and back out"
runbash "cd /n1-3872; source rel.sh" "$FIX/dev"
refused "F8 a script file read by source after a cd that fails"
runbash "cd /n1-3872; . ./rel.sh" "$FIX/dev"
refused "F8 a script file read by a dot after a cd that fails"
runbash "cd /n1-3872 || true; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd that fails and is forgiven"
runbash "cd /n1-3872; chdir $ELSE; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd that fails and a chdir"
runbash "cd /n1-3872; bash -c 'bash rel.sh'" "$FIX/dev"
refused "F8 a script file run by a string a shell is handed after a cd that fails"
runbash "cd $ELSE; bash rel.sh" "$FIX/dev"
allowed "F8 control: after a plain cd to a folder that is there, the file of that folder is the one read"
runbash "cd $ELSE && bash rel.sh" "$FIX/dev"
allowed "F8 control: the same joined by &&"
runbash "cd /n1-3872 && bash rel.sh" "$FIX/dev"
allowed "F8 control: a script file behind && after a cd that fails never runs"
runbash "cd /n1-3872; bash list.sh" "$FIX/dev"
allowed "F8 control: after a cd that fails, a file that is in neither folder is left to the check after the call"
# A redirect split over two lines is a text the reader will not vouch for, so neither reading of
# the folder changes is made: the script file is then read from every folder a cd names. The
# backslash that ends the first line is held in a variable, so that a gate reading this suite
# before it runs meets no line of it that a backslash joins to the next.
BACKSLASH="$(printf '\134')"
SPLIT="cd $ELSE; echo x >$BACKSLASH"$'\n'"> $ELSE/log.txt"
runbash "$SPLIT; bash rel.sh" "$FIX/dev"
refused "F8 a script file run after a cd, in a command whose folder changes could not be read, is read where the session is too"
says "F8 and that refusal names the file the script writes" "$FIX/dev/payload/hooks/x.sh"
runbash "$SPLIT; bash list.sh" "$FIX/dev"
allowed "F8 control: in such a command, a file that is only in the folder the cd names is left to the check after the call"

echo "F9: a find that xargs runs, fed by a here string or a process substitution"

runbash "xargs rm <<< payload/hooks/x.sh" "$FIX/dev"
refused "F9 control: a remove that xargs runs on a here string is refused as it was"
runbash "xargs rm < <(echo payload/hooks/x.sh)" "$FIX/dev"
refused "F9 control: a remove that xargs runs on a process substitution is refused as it was"
runbash "xargs -I{} find {} -delete <<< payload/hooks" "$FIX/dev"
refused "F9 a find that xargs runs on a here string"
says "F9 and the refusal names the folder it searches" "$FIX/dev/payload/hooks"
runbash "xargs -I{} find {} -delete <<< \"payload/hooks\"" "$FIX/dev"
refused "F9 the same with the here string in quotes"
runbash "xargs -I{} find {} -name x.sh -exec rm {} + <<<payload/hooks" "$FIX/dev"
refused "F9 the same with a remove and no blank after the <<<"
runbash "xargs -I{} find {} -name x.sh -exec rm {} \\; <<< payload/hooks" "$FIX/dev"
refused "F9 the same with the remove ended by a semicolon before the here string"
runbash "xargs -I{} find {} -delete < <(echo payload/hooks)" "$FIX/dev"
refused "F9 a find that xargs runs on a process substitution"
runbash "xargs -I{} find {} -delete < <(ls -d payload/hooks)" "$FIX/dev"
refused "F9 the same with another command in the substitution"
runbash "xargs -I{} sh -c 'find {} -delete' <<< payload/hooks" "$FIX/dev"
refused "F9 a find in a string xargs hands a shell, on a here string"
runbash "xargs -I{} find {} -name x.sh <<< payload/hooks" "$FIX/dev"
allowed "F9 control: a find that xargs runs on a here string and that only lists"
runbash "xargs -I{} find {} -name a.sh -delete <<< tests" "$FIX/dev"
allowed "F9 control: a find that xargs runs on a here string naming a folder that is not payload"
runbash "xargs -I{} find {} -name a.sh -delete < <(echo tests)" "$FIX/dev"
allowed "F9 control: the same on a process substitution"
runbash "xargs -I{} ls {} <<< payload/hooks" "$FIX/dev"
allowed "F9 control: a listing that xargs runs on a here string"

echo "F10: a typed patch in a group whose command names its own input, or handed over by a process substitution"

PRINTED_X="printf '%s\\n' '--- a/payload/hooks/x.sh' '+++ b/payload/hooks/x.sh' '@@ -1 +1 @@' '-a' '+b'"
runbash "git apply /dev/stdin <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 control: git apply /dev/stdin fed a heredoc with no group is refused as it was"
runbash "(git apply /dev/stdin) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 the same in a subshell"
says "F10 and the refusal names the file the patch writes" "$FIX/dev/payload/hooks/x.sh"
runbash "{ git apply --index /dev/fd/0; } <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 git apply /dev/fd/0 in a group in braces"
runbash "(git apply \"/dev/stdin\") <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 git apply of /dev/stdin in quotes, in a subshell"
runbash "(git apply /dev/./stdin) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 git apply of /dev/stdin written a longer way, in a subshell"
runbash "( patch -p1 -i /dev/stdin ) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 patch -i /dev/stdin in a subshell"
runbash "(patch -p1 -i -) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 patch -i - in a subshell"
runbash "(patch -p1 --input=/dev/stdin) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 patch --input=/dev/stdin in a subshell"
runbash "(git apply --check /dev/stdin && git apply /dev/stdin) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F10 a check and then the apply, both of /dev/stdin, in a subshell"
runbash "$PRINTED_X | (git apply /dev/stdin)" "$FIX/dev"
refused "F10 a patch piped from printf into a subshell that applies /dev/stdin"
runbash "git apply <($PRINTED_X)" "$FIX/dev"
refused "F10 a patch handed to git apply by a process substitution"
runbash "git apply < <($PRINTED_X)" "$FIX/dev"
refused "F10 the same as its input"
runbash "(git apply /dev/stdin) <<EOF"$'\n''$PATCH'$'\n'"EOF" "$FIX/dev"
refused "F10 a patch fed to a subshell that applies /dev/stdin, whose names cannot be read"
runbash "(git apply /dev/stdin) <<EOF"$'\n'"$PT"$'\n'"EOF" "$FIX/dev"
allowed "F10 control: the same with a patch that names no payload path"
runbash "(git apply /dev/stdin) < $ELSE/p.patch" "$FIX/dev"
allowed "F10 control: a patch file sent to a subshell that applies /dev/stdin is left to the check after the call"
runbash "git apply <(git diff HEAD~1 -- tests)" "$FIX/dev"
allowed "F10 control: another command handing git apply its output is left to that check"
runbash "git apply <(printf '%s\\n' '--- a/tests/a.sh' '+++ b/tests/a.sh' '@@ -1 +1 @@' '-a' '+b')" "$FIX/dev"
allowed "F10 control: a patch handed over by a process substitution that names no payload path"
runbash "(git apply $ELSE/p.patch) <<EOF"$'\n'"a note"$'\n'"EOF" "$FIX/dev"
allowed "F10 control: a patch file applied in a subshell beside a heredoc is still left to that check"

echo "F11: every header on a line of the command is read, and a name printf fills in is not one the gate can read"

runbash "printf '%s\\n' 'diff --git a/tests/a.sh b/tests/a.sh' '--- a/tests/a.sh' '+++ b/tests/a.sh' '@@ -1 +1 @@' '-a' '+b' 'diff --git a/payload/hooks/x.sh b/payload/hooks/x.sh' 'old mode 100644' 'new mode 100755' | git apply" "$FIX/dev"
refused "F11 a mode change of a payload file in a second header that printf writes on the same line"
says "F11 and the refusal names the file" "$FIX/dev/payload/hooks/x.sh"
runbash "printf '%s\\n' 'diff --git a/tests/a.sh b/tests/b.sh' 'rename from tests/a.sh' 'rename to tests/b.sh' 'diff --git a/payload/hooks/x.sh b/payload/hooks/z.sh' 'rename from payload/hooks/x.sh' 'rename to payload/hooks/z.sh' | git apply" "$FIX/dev"
refused "F11 a rename of a payload file after the rename of another file"
runbash "printf '%s\\n' 'diff --git a/tests/a.sh b/tests/a.sh' 'old mode 100644' 'new mode 100755' 'diff --git a/payload/hooks/x.sh b/payload/hooks/x.sh' 'old mode 100644' 'new mode 100755' | git apply" "$FIX/dev"
refused "F11 two mode changes, the second of a payload file"
runbash "printf \"%s\\n\" \"diff --git a/tests/a.sh b/tests/a.sh\" \"--- a/tests/a.sh\" \"+++ b/tests/a.sh\" \"@@ -1 +1 @@\" \"-a\" \"+b\" \"diff --git a/payload/hooks/x.sh b/payload/hooks/x.sh\" \"deleted file mode 100644\" \"index e69de29..0000000\" | git apply" "$FIX/dev"
refused "F11 the removal of an empty payload file in a second header, in double quotes"
runbash "printf 'diff --git a/%s b/%s\\nold mode 100644\\nnew mode 100755\\n' payload/hooks/x.sh payload/hooks/x.sh | git apply" "$FIX/dev"
refused "F11 a header whose names printf fills in"
runbash "printf -- '--- a/%s\\n+++ b/%s\\n@@ -1 +1 @@\\n-a\\n+b\\n' payload/hooks/x.sh payload/hooks/x.sh | git apply" "$FIX/dev"
refused "F11 names after --- and +++ that printf fills in"
runbash "printf -- '--- a/%s/hooks/x.sh\\n+++ b/%s/hooks/x.sh\\n@@ -1 +1 @@\\n-a\\n+b\\n' payload payload | patch -p1" "$FIX/dev"
refused "F11 a name printf fills in part of"
says "F11 and the refusal says the names could not be read" "could not read which files it changes"
runbash "printf -- '--- a/%b\\n+++ b/%b\\n@@ -1 +1 @@\\n-a\\n+b\\n' 'pay\\x6coad/hooks/x.sh' 'pay\\x6coad/hooks/x.sh' | git apply" "$FIX/dev"
refused "F11 a name printf fills in from a word with an escape"
runbash "printf '%s\\n' 'diff --git a/tests/a.sh b/tests/b.sh' 'rename from tests/a.sh' 'rename to tests/b.sh' 'diff --git a/tests/c.sh b/tests/c.sh' 'old mode 100644' 'new mode 100755' | git apply" "$FIX/dev"
allowed "F11 control: two headers on one line that name no payload path"
runbash "printf -- '--- a/tests/a.sh\\n+++ b/tests/a.sh\\n@@ -1 +1 @@\\n-a\\n+100%% done\\n' | patch -p1" "$FIX/dev"
allowed "F11 control: a percent sign in a line of the patch that is no name"
runbash "git apply <<EOF"$'\n'"--- a/tests/100%.sh"$'\n'"+++ b/tests/100%.sh"$'\n'"@@ -1 +1 @@"$'\n'"-a"$'\n'"+b"$'\n'"EOF" "$FIX/dev"
allowed "F11 control: a percent sign in a name of a patch no printf writes"

echo "F12: a folder option cut short, as git and patch take it"

PA=$'--- a/a.sh\n+++ b/a.sh\n@@ -1 +1 @@\n-a\n+b'
runbash "git apply --dir=payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 git apply --dir=payload"
says "F12 and the refusal says it is applied inside a payload folder" "inside a payload folder"
runbash "git apply --direc payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 the option cut short, with the folder as a word of its own"
runbash "(git apply --d=payload) <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 the shortest spelling git takes, in a subshell"
runbash "git apply --directo=payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev/tests"
refused "F12 the option cut short, from a folder below the top of the checkout"
runbash "git apply --dir=\$D <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 the option cut short, with a folder only the shell knows"
runbash "(git apply --excl README.md --dir=payload) <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 the option cut short after another one cut short, whose value is no patch file"
runbash "(git apply --excl README.md) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F12 the value of another option cut short is not taken for a patch file"
runbash "git apply --excl --directory=payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 control: a folder option standing where the value of another option cut short would is refused as it was"
runbash "patch -p1 --dir=payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 patch --dir=payload"
runbash "patch -p1 --di payload <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
refused "F12 control: patch with the option cut short and the folder as a word of its own is refused as it was"
runbash "(git apply --w fix) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F12 the value of a third option cut short is not taken for a patch file"
runbash "git apply --dir=tests <<EOF"$'\n'"$PA"$'\n'"EOF" "$FIX/dev"
allowed "F12 control: the option cut short with a folder that is not payload"
runbash "git apply --direc tests <<EOF"$'\n'"$PA"$'\n'"EOF" "$FIX/dev"
allowed "F12 control: the same with the folder as a word of its own"
runbash "git apply --dir=payloads-old <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev"
allowed "F12 control: a folder whose name only starts with the word"
runbash "patch -p1 --dir=tests <<EOF"$'\n'"$PA"$'\n'"EOF" "$FIX/dev"
allowed "F12 control: patch with the option cut short and a folder that is not payload"
runbash "patch -p1 --dry-run <<EOF"$'\n'"$PT"$'\n'"EOF" "$FIX/dev"
allowed "F12 control: an option of patch that only starts like the folder option"
runbash "(git apply --index $ELSE/p.patch) <<EOF"$'\n'"a note"$'\n'"EOF" "$FIX/dev"
allowed "F12 control: an option that only starts like one taking a value leaves the patch file a file"

echo "F13: a quoted second word that reads as a redirect is a second word"

runbash "cd $ELSE '>x'; $RM" "$FIX/dev"
refused "F13 cd with a second word in single quotes that opens on >"
runbash "cd $ELSE \\>x; $RM" "$FIX/dev"
refused "F13 cd with a second word whose > is escaped"
runbash "cd $ELSE \"2>/dev/null\"; $RM" "$FIX/dev"
refused "F13 cd with a second word in double quotes that reads as errors sent away"
runbash "cd $ELSE '>' extra; $RM" "$FIX/dev"
refused "F13 cd with a quoted > and a word after it"
runbash "cd $ELSE '<x'; $RM" "$FIX/dev"
refused "F13 cd with a second word in single quotes that opens on <"
runbash "pushd $ELSE '>x'; $RM" "$FIX/dev"
refused "F13 pushd with a second word in single quotes that opens on >"
runbash "cd $ELSE '>x' && true; $RM" "$FIX/dev"
refused "F13 the same cd before && and a command that ends well"
runbash "cd $ELSE > $ELSE/out.txt; $RM" "$FIX/dev"
allowed "F13 control: cd with its output sent to a file is still a move the shell makes"
runbash "cd $ELSE 2>&1; $RM" "$FIX/dev"
allowed "F13 control: cd with its errors sent to its output"
runbash "cd $ELSE >$ELSE/out.txt 2>/dev/null; $RM" "$FIX/dev"
allowed "F13 control: cd with two redirects written against their words"
runbash "pushd $ELSE >/dev/null; $RM" "$FIX/dev"
allowed "F13 control: pushd with its output sent away"
runbash "cd '$ELSE'; $RM" "$FIX/dev"
allowed "F13 control: cd to a folder in single quotes"

echo "F14: a patch command beside a here document is refused in words that are true of it"

NOTE_DOC="git commit -m \"\$(cat <<'EOF'"$'\n'"Take the tests change back."$'\n'"EOF"$'\n'")\""
runbash "git diff main -- tests | git apply -R && $NOTE_DOC" "$FIX/dev"
refused "F14 a patch piped from another command, beside a commit message in a here document, is still refused"
says "F14 and the refusal says what was seen" "git apply or patch beside << in one command"
says "F14 and that the gate cannot tell it from a typed patch" "cannot tell whether that << hands the patch command a here document or a here string, which would be a patch typed into the command"
says "F14 and what works" "Apply the patch from a file, or leave the part that holds << out of that command"
case "$OUT" in
  *"REFUSED a patch typed into the command"*) check "F14 and it is not called a patch typed into the command" "it was" ;;
  *) check "F14 and it is not called a patch typed into the command" ok ;;
esac
runbash "gh pr diff 12 | git apply; git commit -F - <<EOF"$'\n'"Bring the change over."$'\n'"EOF" "$FIX/dev"
refused "F14 the same with the message fed to the commit as a here document"
says "F14 and that refusal says what was seen too" "git apply or patch beside << in one command"
runbash "echo done | tee $ELSE/log.txt; git diff main -- tests | git apply -R" "$FIX/dev"
refused "F14 a patch piped from another command, beside an echo that is piped on, is still refused"
says "F14 and the refusal names the echo" "git apply or patch beside an echo or printf with a | after it, in one command"
says "F14 and what works there" "or leave that echo or printf out of that command"
runbash "cd payload && git diff main -- hooks | git apply -R && $NOTE_DOC" "$FIX/dev"
refused "F14 the same patch command applied inside a payload folder"
says "F14 and the refusal says where it is applied" "inside a payload folder"
says "F14 and what was seen" "git apply or patch beside << in one command"
runbash "(git apply) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F14 control: a patch typed into the command and fed to a subshell is refused"
case "$OUT" in
  *"git apply or patch beside"*) check "F14 control: and is not called a patch command beside a here document" "it was" ;;
  *) check "F14 control: and is not called a patch command beside a here document" ok ;;
esac
runbash "(git apply) <<EOF"$'\n''--- a/$F'$'\n''+++ b/$F'$'\n'"@@ -1 +1 @@"$'\n'"-a"$'\n'"+b"$'\n'"EOF" "$FIX/dev"
refused "F14 control: a typed patch fed to a subshell, whose names are values only the shell knows"
says "F14 control: and is still called a patch typed into the command" "REFUSED a patch typed into the command"
runbash "(git apply) <<EOF"$'\n'"@@ -1 +1 @@"$'\n'"-a"$'\n'"+b"$'\n'"EOF" "$FIX/dev"
refused "F14 a here document fed to a patch command in a subshell, with no name in it"
says "F14 and that refusal says what was seen" "git apply or patch beside << in one command"
runbash "git diff main -- tests | git apply -R" "$FIX/dev"
allowed "F14 control: the same patch command with no here document"
runbash "git diff main -- tests | git apply -R && git commit -m 'Take the tests change back.'" "$FIX/dev"
allowed "F14 control: the same with the message as a word"
runbash "git diff main -- tests | git apply -R && $NOTE_DOC" "$FIX/elsewhere"
allowed "F14 control: the same command outside any checkout"

echo "F15: a chdir is never taken for made, a folder must be one that can be entered, and the reader is left as it was found"

runbash "cd /n1-3872; chdir $ELSE; $RM" "$FIX/dev"
refused "F15 a remove after a cd that fails and then a chdir, which bash does not run"
says "F15 and the refusal names the file in the checkout the session is in" "$FIX/dev/payload/hooks/x.sh"
runbash "cd /n1-3872; chdir $ELSE && true; $RM" "$FIX/dev"
refused "F15 the same with the chdir joined to another command"
runbash "(cd /n1-3872; chdir $ELSE; $RM)" "$FIX/dev"
refused "F15 the same in a subshell"
runbash "cd /n1-3872; cd $ELSE; $RM" "$FIX/dev"
allowed "F15 control: the same with a cd in the place of the chdir"

mkdir -p "$FIX/noenter"
chmod 000 "$FIX/noenter"
if (cd "$FIX/noenter") 2>/dev/null; then
  # Whoever runs this may enter any folder, so no folder here is one that cannot be entered.
  echo "NOT MEASURED: a cd to a folder that cannot be entered (this user may enter a folder with no permissions)"
else
  # A write by its own path after such a cd is refused whatever this rule says, as one whose real
  # place cannot be read. What turns on the rule is a command that names no path of its own.
  runbash "cd $FIX/noenter; bash rel.sh" "$FIX/dev"
  refused "F15 a script file run after a cd to a folder that is there and cannot be entered"
  runbash "cd $FIX/noenter; git apply <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev/payload"
  refused "F15 a typed patch applied after such a cd, asked from inside a payload folder"
fi
chmod 700 "$FIX/noenter"
runbash "cd $FIX/noenter; bash rel.sh" "$FIX/dev"
allowed "F15 control: the same script file once the folder can be entered"
runbash "cd $FIX/noenter; git apply <<EOF"$'\n'"$PH"$'\n'"EOF" "$FIX/dev/payload"
allowed "F15 control: the same patch once the folder can be entered"

runbash "pushd $ELSE; bash list.sh" "$FIX/dev"
allowed "F15 control: a script file run after a pushd is read with the reader left as it was found"
runbash "pushd $ELSE && bash list.sh; popd" "$FIX/dev"
allowed "F15 control: the same with a popd after it"

echo "F16: the refusal for more folder changes than are followed says what to do, and a command xargs runs that the reader fails on is refused"

runbash "$GONE9; ls tests" "$FIX/dev"
refused "F16 control: any command after more folder changes that may fail than the gate follows is refused"
says "F16 and the refusal says what to do" "fewer folder changes in each"
says "F16 and the other thing to do" "write full paths in place of the folder changes"

# A copy of the gate, with the libraries it loads beside it, in which the one line that reads the
# command xargs hands a shell fails: the reader does not fail there on any text found so far.
mkdir -p "$FIX/raises"
cp -R "$DIR/lib" "$FIX/raises/lib"
sed 's/^\( *\)string = _sw\.wrapped(_sw\.command_rest(seg)\[0\])$/\1raise RuntimeError("made to fail")/' "$HOOK" > "$FIX/raises/payload-write-gate.sh"
runraises(){ # runraises <command> <cwd>: as runbash, on that copy
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": "", "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "$2" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$FIX/raises/payload-write-gate.sh" 2>&1)"; RC=$?
}
XARGS_SH="ls tests | xargs -I{} sh -c 'ls {}'"
if [ "$(diff "$HOOK" "$FIX/raises/payload-write-gate.sh" | grep -c '^>')" = 1 ]; then
  check "F16 the copy of the gate differs from it in that one line" ok
  runraises "$XARGS_SH" "$FIX/dev"
  refused "F16 a command xargs hands a shell, which the reader fails on, is refused in a checkout at risk"
  says "F16 and the refusal says what could not be read" "a command xargs runs that payload-write-gate.sh could not read"
  runraises "$XARGS_SH" "$ELSE"
  allowed "F16 control: the same outside any checkout"
  runraises "ls tests" "$FIX/dev"
  allowed "F16 control: a command with no xargs in it is answered as it was on that copy"
else
  check "F16 the copy of the gate differs from it in that one line" "the line was not found exactly once"
fi
runbash "$XARGS_SH" "$FIX/dev"
allowed "F16 control: the same command on the gate as it is"

echo "F17: a refusal for a patch command says only what is true of the command it is printed on"

TAKE_BACK="git diff main -- tests | git apply -R"
unsaid(){ case "$OUT" in *"$2"*) check "$1" "it said '$2'" ;; *) check "$1" ok ;; esac; }
runbash "$TAKE_BACK && git commit -m \"Use << for the shift\"" "$FIX/dev"
refused "F17 a patch piped from another command, beside << inside a quoted message, is still refused"
says "F17 and the refusal says what was seen" "git apply or patch beside << in one command"
says "F17 and what the gate cannot tell" "cannot tell whether that << hands the patch command a here document or a here string"
unsaid "F17 and it does not say the command holds a here document" "beside a here document"
unsaid "F17 and it does not say to leave a here document out" "leave the here document out"
runbash "$TAKE_BACK && echo \$((1<<3))" "$FIX/dev"
refused "F17 the same beside << in arithmetic"
says "F17 and that refusal says what was seen" "git apply or patch beside << in one command"
unsaid "F17 and it does not say the command holds a here document either" "beside a here document"
runbash "$TAKE_BACK && grep -c a <<< \"\$x\"" "$FIX/dev"
refused "F17 the same beside a here string"
says "F17 and that refusal says what to leave out" "leave the part that holds << out of that command"
runbash "$TAKE_BACK && echo ok || echo failed" "$FIX/dev"
allowed "F17 a patch piped from another command, then an echo before || and one after it"
runbash "git stash show -p | git apply -R && echo \"reverted\" || echo \"conflict\"" "$FIX/dev"
allowed "F17 the same with the words of each echo in quotes"
runbash "cat $ELSE/p.patch | git apply --check && printf ok || printf no" "$FIX/dev"
allowed "F17 the same with printf"
runbash "$TAKE_BACK && echo ok || echo failed | tee $ELSE/log.txt" "$FIX/dev"
refused "F17 control: the same with the last echo piped on"
says "F17 control: and the refusal says what was seen" "git apply or patch beside an echo or printf with a | after it, in one command"
says "F17 control: and what the gate cannot tell" "cannot tell whether that echo or printf is piped to the patch command"
unsaid "F17 control: and it does not say the echo is piped on" "that is piped on"
runbash "$TAKE_BACK; echo \"a|b\"" "$FIX/dev"
refused "F17 control: an echo whose words hold a bar in quotes is still refused"
says "F17 control: in words true of it" "beside an echo or printf with a | after it"
unsaid "F17 control: and it does not say that echo is piped on" "that is piped on"
runbash '(echo "$P" || true) | git apply' "$FIX/dev"
refused "F17 control: an echo before || in a subshell that is piped to the patch command"
runbash '(echo "$P"; true) | git apply && echo ok || echo failed' "$FIX/dev"
refused "F17 control: a bar after the first echo of the command, and a later echo before ||"
runbash '(git apply) < <(echo "$P" || true)' "$FIX/dev"
refused "F17 control: an echo before || in a process substitution sent to the patch command"
runbash '(echo "$P" || true) > >(git apply)' "$FIX/dev"
refused "F17 control: an echo before || sent on to the patch command through >("
says "F17 control: and that refusal says what was seen" "git apply or patch beside an echo or printf with a | after it, in one command"
runbash 'echo "$P" > >(git apply) || true' "$FIX/dev"
refused "F17 control: the same with the || after the >("
runbash '(git apply) < =(echo "$P" || true)' "$FIX/dev"
refused "F17 control: an echo before || in the =( form zsh writes to a file, sent to the patch command"
runbash "cd /n1-3872; cd /n2-3872; cd /n3-3872; cd /n4-3872; git stash apply" "$FIX/dev"
refused "F17 a command that holds git and apply after four folder changes that fail is still refused"
says "F17 and the refusal says what the command holds" "which holds the word patch, or git with the word apply after it"
unsaid "F17 and it does not say a patch is applied" "a patch applied by git apply or patch"
unsaid "F17 and it does not say there is a patch to place" "which folder the patch is applied in"
runbash "cd /n1-3872; cd /n2-3872; cd /n3-3872; cd /n4-3872; ls patch" "$FIX/dev"
refused "F17 the same for a listing of a file named patch"
unsaid "F17 and that refusal does not say a patch is applied" "a patch applied by git apply or patch"

echo "F18: an echo or printf named by its path or after command types a patch too, and own input may be written with more slashes"

WORDS_X="'%s\\n' '--- a/payload/hooks/x.sh' '+++ b/payload/hooks/x.sh' '@@ -1 +1 @@' '-a' '+b'"
runbash "git apply <(/usr/bin/printf $WORDS_X)" "$FIX/dev"
refused "F18 a patch handed to git apply by a process substitution on printf named by its path"
says "F18 and the refusal names the file the patch writes" "$FIX/dev/payload/hooks/x.sh"
runbash "git apply <(command printf $WORDS_X)" "$FIX/dev"
refused "F18 the same on printf after command"
runbash "git apply <(builtin printf $WORDS_X)" "$FIX/dev"
refused "F18 the same on printf after builtin"
runbash "git apply < <(/bin/echo '$PX')" "$FIX/dev"
refused "F18 the same sent to its input, on echo named by its path"
runbash "patch -p1 -i <(/usr/bin/printf $WORDS_X)" "$FIX/dev"
refused "F18 the same handed to patch -i"
runbash "git apply =(printf $WORDS_X)" "$FIX/dev"
refused "F18 the same in the form zsh writes to a file of its own"
runbash 'git apply <(/bin/echo "$PATCH")' "$FIX/dev"
refused "F18 the same on echo named by its path, with names that cannot be read"
runbash '/bin/echo "$PATCH" | git apply' "$FIX/dev"
refused "F18 a patch piped from echo named by its path, with names that cannot be read"
runbash 'command printf "%s\n" "$PATCH" | git apply' "$FIX/dev"
refused "F18 the same piped from printf after command"
runbash "(git apply //dev/stdin) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F18 git apply of /dev/stdin written with two slashes first, in a subshell"
says "F18 and that refusal names the file the patch writes" "$FIX/dev/payload/hooks/x.sh"
runbash "(patch -p1 -i //dev//stdin) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F18 patch -i of /dev/stdin written with two slashes twice, in a subshell"
runbash "(git apply ///dev/fd/0) <<EOF"$'\n'"$PX"$'\n'"EOF" "$FIX/dev"
refused "F18 git apply of /dev/fd/0 written with three slashes first, in a subshell"
runbash "git apply <(/usr/bin/printf '%s\\n' '--- a/tests/a.sh' '+++ b/tests/a.sh' '@@ -1 +1 @@' '-a' '+b')" "$FIX/dev"
allowed "F18 control: a patch that names no payload path, on printf named by its path"
runbash "git apply <(/bin/cat $ELSE/p.patch)" "$FIX/dev"
allowed "F18 control: a patch file handed over by another command named by its path"
runbash "git apply <(command git diff HEAD~1 -- tests)" "$FIX/dev"
allowed "F18 control: the output of another command after command"
runbash "(git apply /$ELSE/p.patch) <<EOF"$'\n'"a note"$'\n'"EOF" "$FIX/dev"
allowed "F18 control: a patch file whose path is written with two slashes first is still a file"
runbash "/bin/echo done | tee $ELSE/log.txt; $TAKE_BACK" "$FIX/dev"
allowed "F18 control: an echo named by its path that feeds another command, beside a piped patch"
runbash "git apply <(/usr/bin/printf $WORDS_X)" "$FIX/elsewhere"
allowed "F18 control: the first command outside any checkout"

echo "F19: a command whose name only starts with echo or printf is no echo and no printf"

runbash "./printf-patch.sh tests | git apply" "$FIX/dev"
allowed "F19 a patch piped from a script named by its path, whose name starts with printf and a dash"
runbash "git apply <(./echo-patch.sh tests)" "$FIX/dev"
allowed "F19 a patch handed over by a process substitution on a script whose name starts with echo"
runbash "echo-server --dump | git apply" "$FIX/dev"
allowed "F19 a patch piped from a command whose name starts with echo and a dash"
runbash "./echo.sh tests | git apply" "$FIX/dev"
allowed "F19 a patch piped from a script whose name is echo, a dot and more"
runbash "$TAKE_BACK; echo-server --port 1 | cat" "$FIX/dev"
allowed "F19 a patch piped from another command, beside a command whose name starts with echo that is piped on"
runbash "$TAKE_BACK; printf-report.sh | cat" "$FIX/dev"
allowed "F19 the same beside a script whose name starts with printf"
runbash "$TAKE_BACK; echo.sh | cat" "$FIX/dev"
allowed "F19 the same beside a script whose name is echo, a dot and more"
runbash "printf>&1 '%s\\n' \"\$PATCH\" | git apply" "$FIX/dev"
refused "F19 control: a printf with a redirect written straight after the word is still a printf"
says "F19 control: and it is called a patch typed into the command" "REFUSED a patch typed into the command"
runbash "echo \"\$PATCH\"|git apply" "$FIX/dev"
refused "F19 control: an echo piped on with no blank before the bar is still an echo"
runbash "echo-server --port 1 | cat; echo \"\$PATCH\" | git apply" "$FIX/dev"
refused "F19 control: a real echo piped to the patch command, after a command whose name starts with echo"
runbash "$TAKE_BACK; echo -n a.b-c | cat" "$FIX/dev"
refused "F19 control: an echo whose words hold a dot and a dash, piped on beside a piped patch"
says "F19 control: and the refusal names the echo" "git apply or patch beside an echo or printf with a | after it, in one command"
runbash "echo=1 printf '%s\\n' \"\$PATCH\" | git apply" "$FIX/dev"
refused "F19 control: an equals sign ends the word, so a printf typed after an assignment to a variable named echo stays refused"

echo "F20: a find is read past a semicolon of its own, and a + ends what it runs only straight after {}"

# The semicolon that ends a find's -exec is a word the shell hands on, written \; or ';' or ";".
# The gate cut every command at each semicolon, so a find was read only up to its first: an action
# after it was never taken for the find's.
runbash "find payload -exec echo a \\; -delete" "$FIX/dev"
refused "F20 find -delete after an -exec ended by an escaped semicolon"
says "F20 and the refusal names the folder it searches" "REFUSED a write to $FIX/dev/payload."
runbash "find payload -exec echo a ';' -delete" "$FIX/dev"
refused "F20 find -delete after an -exec ended by a semicolon in single quotes"
runbash "find payload -exec echo a \";\" -delete" "$FIX/dev"
refused "F20 find -delete after an -exec ended by a semicolon in double quotes"
runbash "find payload -name '*.orig' -exec ls -l {} \\; -delete" "$FIX/dev"
refused "F20 find that shows each file and then deletes it"
runbash "find payload -type f -exec grep -q x {} \\; -delete" "$FIX/dev"
refused "F20 find that deletes what a grep matched"
runbash "find payload -type f -exec chmod u+w {} \\; -exec rm {} \\;" "$FIX/dev"
refused "F20 find whose second -exec removes"
runbash "find payload -type f -exec chmod u+w {} ';' -exec rm {} ';'" "$FIX/dev"
refused "F20 the same with both semicolons in quotes"
runbash "find payload -exec echo a \\; -exec echo b \\; -delete" "$FIX/dev"
refused "F20 find -delete after two commands, each ended by its own semicolon"
runbash "cd payload && find . -exec echo \\; -delete" "$FIX/dev"
refused "F20 the same typed after a cd into the config folder"
runbash "find payload -exec echo \\; -delete; cd $FIX/elsewhere" "$FIX/dev"
refused "F20 the same with a cd out of the checkout written after it"
runbash "bash -c 'find payload -exec echo a \\; -delete'" "$FIX/dev"
refused "F20 the same in a string handed to a shell"
runbash "sudo find payload -exec echo \\; -delete" "$FIX/dev"
refused "F20 the same run through sudo"
# find ends what -exec runs at a + only when it stands straight after {}. Any other + is a word of
# the command, and the gate ended the command there, before the {} that names the folder.
runbash "find payload -exec rm -rf + {} \\;" "$FIX/dev"
refused "F20 find -exec rm with a + before the braces"
runbash "find payload -execdir rm -rf + {} \\;" "$FIX/dev"
refused "F20 the same with -execdir"
runbash "find payload -ok rm -rf + {} \\;" "$FIX/dev"
refused "F20 the same with -ok"
runbash "find payload -okdir rm -rf + {} \\;" "$FIX/dev"
refused "F20 the same with -okdir"
runbash "find payload -exec rm -rf + {} +" "$FIX/dev"
refused "F20 the same ended by a second +, straight after the braces"
runbash "find payload -exec rm -f -- + {} \\;" "$FIX/dev"
refused "F20 the same with -- before the +"
runbash "find payload -exec rm -rf '+' {} \\;" "$FIX/dev"
refused "F20 the same with the + in single quotes"
runbash "find payload -exec rm -rf \"+\" {} \\;" "$FIX/dev"
refused "F20 the same with the + in double quotes"
runbash "find payload -exec rm -rf \\+ {} \\;" "$FIX/dev"
refused "F20 the same with the + escaped"
runbash "find payload -exec mv + {} $FIX/elsewhere \\;" "$FIX/dev"
refused "F20 find -exec mv with a + before the braces"
runbash "find payload -type f -exec touch + {} \\;" "$FIX/dev"
refused "F20 find -exec touch with a + before the braces"
runbash "find payload/hooks -name '*.sh' -exec rm -f + {} \\;" "$FIX/dev"
refused "F20 find -exec rm with a + before the braces, under a folder of the config folder"
runbash "find $FIX/dev/payload -exec rm -rf + {} \\;" "$FIX/dev"
refused "F20 the same with the folder written in full"
runbash "find payload -exec echo + \\; -exec rm -rf {} \\;" "$FIX/dev"
refused "F20 find whose first command holds a + and whose second removes"
runbash "find payload -exec echo a + b \\; -delete" "$FIX/dev"
refused "F20 find -delete after a command that holds a +"
runbash "find payload -exec expr 1 + 1 \\; -exec rm {} \\;" "$FIX/dev"
refused "F20 find that removes after a sum"
runbash "find payload -exec rm -rf + {} \\; -delete" "$FIX/dev"
refused "F20 find with a + before the braces and -delete after the semicolon"
runbash "(find payload -exec echo \\; -delete)" "$FIX/dev"
refused "F20 find -delete after its own semicolon, in brackets"
runbash "if find payload -exec echo a \\; -delete; then echo ok; fi" "$FIX/dev"
refused "F20 the same as the test of an if"
runbash "X=1 find payload -exec echo a \\; -delete" "$FIX/dev"
refused "F20 the same after an assignment"
runbash "git ls-files payload | xargs -I{} find {} -exec echo \\; -delete" "$FIX/dev"
refused "F20 a find that xargs runs, with -delete after its own semicolon"
runbash "echo payload/hooks | xargs -I{} find {} -exec echo a ';' -exec rm -rf {} \\;" "$FIX/dev"
refused "F20 a find that xargs runs, whose second -exec removes"
runbash "echo tests | xargs -I{} find {} -exec echo \\; -delete" "$FIX/dev"
allowed "F20 control: a find that xargs runs outside the config folder, with -delete after its own semicolon"
# Controls: a find under the config folder that only prints or greps, a find elsewhere that
# deletes, and a semicolon that is the shell's own, which ends the find.
runbash "find payload -type f -exec grep -q x {} \\;" "$FIX/dev"
allowed "F20 control: a find under the config folder that only greps"
runbash "find payload -exec ls -l {} \\; -print" "$FIX/dev"
allowed "F20 control: one that shows each file and prints its name"
runbash "find payload -exec echo a ';' -print" "$FIX/dev"
allowed "F20 control: one whose echo is ended by a quoted semicolon and that then prints"
runbash "find payload -type f -exec grep -q x {} \\; -exec wc -l {} \\;" "$FIX/dev"
allowed "F20 control: one that greps and then counts lines"
runbash "find payload -type f -exec grep -c + {} \\;" "$FIX/dev"
allowed "F20 control: one that greps for a +"
runbash "find tests -exec echo a \\; -delete" "$FIX/dev"
allowed "F20 control: a find outside the config folder that deletes after an -exec"
runbash "find tests -type f -exec chmod u+w {} \\; -exec rm {} \\;" "$FIX/dev"
allowed "F20 control: one whose second -exec removes"
runbash "find tests -exec rm -rf + {} \\;" "$FIX/dev"
allowed "F20 control: one that removes with a + before the braces"
runbash "find . -name x; rm tests/y" "$FIX/dev"
allowed "F20 control: the shell's own semicolon ends the find, and the remove after it is outside the config folder"
runbash "find payload -name x; rm tests/y" "$FIX/dev"
allowed "F20 control: the same after a find under the config folder that only lists"
runbash "find tests -exec ls {} \\; ; rm -rf payload" "$FIX/dev"
refused "F20 control: a remove of the config folder after a find's own semicolon and the shell's is refused as before"
runbash "find tests -exec ls {} \\; && rm -rf payload" "$FIX/dev"
refused "F20 control: and after && too"
runbash "find tests -exec ls {} ';' ; echo x > payload/hooks/x.sh" "$FIX/dev"
refused "F20 control: a redirect under the config folder after a find ended by a quoted semicolon is refused as before"

echo "The suite makes and removes nothing when no throwaway folder can be made"

# The lines above that make the throwaway folder and set the trap that removes it, run on their
# own in a folder that must outlive them, with a mktemp that gives nothing.
mkdir -p "$FIX/nomk/fails" "$FIX/nomk/empty" "$FIX/nomk/start"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$FIX/nomk/fails/mktemp"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$FIX/nomk/empty/mktemp"
chmod +x "$FIX/nomk/fails/mktemp" "$FIX/nomk/empty/mktemp"
sed -n '/^FIX="\$(/,/^trap /p' "${BASH_SOURCE[0]}" > "$FIX/nomk/lines.sh"
# Only those few lines are run: a cut that never met the trap line holds the rest of this suite,
# these rows included, and running it would run them again without end.
if grep -q 'mktemp' "$FIX/nomk/lines.sh" && [ "$(tail -n 1 "$FIX/nomk/lines.sh" | cut -c1-5)" = "trap " ] \
  && [ "$(wc -l < "$FIX/nomk/lines.sh")" -le 12 ]; then
  check "the lines that make the throwaway folder were found" ok
else
  check "the lines that make the throwaway folder were found" "no short run of lines from FIX= to trap"
  printf '%s\n' 'exit 3' > "$FIX/nomk/lines.sh"
fi
for how in fails empty; do
  said="fails"; [ "$how" = empty ] && said="ends well and prints nothing"
  : > "$FIX/nomk/start/kept"
  (cd "$FIX/nomk/start" && PATH="$FIX/nomk/$how:$PATH" bash "$FIX/nomk/lines.sh" >/dev/null 2>&1); NOMK_RC=$?
  if [ "$NOMK_RC" -ne 0 ]; then check "with a mktemp that $said, the suite stops with an error" ok
  else check "with a mktemp that $said, the suite stops with an error" "exit 0"; fi
  if [ -f "$FIX/nomk/start/kept" ]; then check "with a mktemp that $said, the folder it was started in is still there" ok
  else check "with a mktemp that $said, the folder it was started in is still there" "it was removed"; mkdir -p "$FIX/nomk/start"; fi
done
: > "$FIX/nomk/start/kept"
(cd "$FIX/nomk/start" && bash "$FIX/nomk/lines.sh" >/dev/null 2>&1); NOMK_RC=$?
if [ "$NOMK_RC" -eq 0 ] && [ -f "$FIX/nomk/start/kept" ]; then check "control: with a mktemp that works, those lines end well and leave that folder alone" ok
else check "control: with a mktemp that works, those lines end well and leave that folder alone" "exit $NOMK_RC"; fi

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
