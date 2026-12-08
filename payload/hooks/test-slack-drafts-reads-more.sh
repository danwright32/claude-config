#!/usr/bin/env bash
# Tests for the two readings of claude-config#3395: a sourced path built from the script's own $0
# or $1 (lib/script-params.py), and a script made by a sed filter or a git show of one file earlier
# in the same command (lib/exact-output.py). Kept apart from test-slack-drafts-only-gate.sh as
# test-slack-drafts-python-file-runs.sh is, so that suite does not grow past its wall clock; the
# helpers below are copied from that one as they are, so a case here is driven the same way: a hook
# payload piped into slack-drafts-only-gate.sh, exit 0 allowed and 2 refused, the reason on stderr.
# Nothing a case names is ever run by a shell: the files that name a Slack address are only ever
# read by the gate. The one program run on a fixture is this Mac's own sed, on text that names no
# address, to hold the emulation to what sed prints.
#
# Measured on this change's base (0c1d688af8) on 2026-11-22, before it was made: each command
# below that the header of its section calls "newly read" was refused with "a path the gate cannot
# work out" or "is written earlier in this command by sed" (or "by git"), whether the file it
# reaches posts or not. What is held:
#   * each newly read shape is refused where the file it reaches posts, with a refusal that names
#     the post rather than a path or a file the gate could not read, and passes where it does not;
#   * each value is taken only where it is certain: $0 for bash and dash, a sourced file's $0 as
#     its caller's, $1 only from a command line the gate reads whole and only before anything in
#     the script could change it, and what sed prints only for the part of sed emulated exactly on
#     input known exactly; everything else is refused as it was;
#   * a script's $0 and $1 are taken up only where a sourced path of it cannot be worked out
#     without them, so a script the gate passed before is read exactly as it was;
#   * the emulation prints what this Mac's sed prints for every program it accepts;
#   * an error inside either reading refuses the call (seen to fail against a copy of the gate
#     that swallowed the error, on 2026-11-22);
#   * a script read once and found clean is read again when it is handed other words;
#   * a function of a program's name counts wherever a text defines it, in the middle of a line
#     or inside a string a shell is handed, and a script kept as clean is read again under a text
#     that says otherwise of the programs it runs (claude-config#4623).
#
# The last section holds the words of a refusal #3395 left as it was: a script handed a file that
# only names the send call is refused as a check that could not be made, never as a post found
# (claude-config#3410).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/slack-drafts-only-gate.sh"
unset SLACK_GATE_UNWORKED_PATHS

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no slack-drafts-only-gate.sh beside this suite at $DIR, so no Slack send is refused."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT
# Every case runs with a judgement cache of its own, never this Mac's (claude-config#2918).
export SLACK_GATE_CACHE_DIR="$T/gate-cache"
unset SLACK_GATE_CACHE_TRACE

# payload <tool name> <tool_input JSON> [cwd]: one PreToolUse payload in the measured shape.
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
run_at() { run_raw "$(payload Bash "$(bash_input "$1")" "$2")"; } # run_at <command> <cwd>

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }
POST="curl -s -X POST -d text=hi https://slack.com/api/chat.postMessage"
FOUND="REFUSED: this command posts to Slack"
UNREAD="the gate could not check whether this command posts to Slack"

G="$T/g3395"
mkdir -p "$G/lib" "$G/sub"
printf '%s\n' "$POST" > "$G/lib/posts.sh"
printf '%s\n' 'echo ok' > "$G/lib/calm.sh"
run() { run_at "$1" "${2:-$G}"; } # run <command> [the folder it runs in]
# posts <what>: the command just judged reached a file that posts, and the refusal says so.
posts() {
  refused "#3395 $1 is refused"
  says "#3395 $1: the refusal is a post found, not a file left unread" "$FOUND"
  says "#3395 $1: and names the send call" "chat.postMessage"
}
# unread <what> [words the refusal holds]: refused as before, as a check that could not be made.
unread() {
  refused "#3395 $1 is still refused"
  says "#3395 $1: as a check that could not be made" "$UNREAD"
  [ -z "${2:-}" ] || says "#3395 $1: for the reason it had" "$2"
}
passes() { allowed "#3395 $1 passes"; }

echo "slack drafts only: a script's own \$0, through a variable, names the folder of a sourced file (claude-config#3395)"
# Newly read: the folder idiom on $0, set in a variable, then a file sourced from that folder.
printf '%s\n' 'D="$(cd "$(dirname "$0")" && pwd)"' '. "$D/lib/posts.sh"' > "$G/zero-cd-posts.sh"
printf '%s\n' 'D="$(cd "$(dirname "$0")" && pwd)"' '. "$D/lib/calm.sh"' > "$G/zero-cd-calm.sh"
printf '%s\n' 'D="$(dirname "$0")"' 'LIB="$D/lib/posts.sh"' '. "$LIB"' > "$G/zero-dir-posts.sh"
printf '%s\n' 'D="$(dirname "$0")"' 'LIB="$D/lib/calm.sh"' '. "$LIB"' > "$G/zero-dir-calm.sh"
printf '%s\n' '#!/bin/sh' 'D="${0%/*}"' '. "$D/lib/posts.sh"' > "$G/zero-cut-posts.sh"
printf '%s\n' '#!/bin/sh' 'D="${0%/*}"' '. "$D/lib/calm.sh"' > "$G/zero-cut-calm.sh"
run "bash zero-cd-posts.sh";      posts "the cd and pwd idiom on \$0, of a file that posts,"
run "bash zero-cd-calm.sh";       passes "the cd and pwd idiom on \$0, of a file that does not post,"
run "bash zero-dir-posts.sh";     posts "dirname of \$0 through two variables, of a file that posts,"
run "bash zero-dir-calm.sh";      passes "dirname of \$0 through two variables, of a file that does not post,"
run "bash $G/zero-cd-posts.sh" "$T"; posts "the idiom in a script run by its whole path from another folder"
run "bash $G/zero-cd-calm.sh" "$T";  passes "its twin that does not post"
run "./zero-cut-posts.sh";        posts "\${0%/*} in a script run by its path under #!/bin/sh"
run "./zero-cut-calm.sh";         passes "its twin that does not post"

# A sourced file's $0 is its caller's in bash, so the idiom there names the CALLER's folder. The
# folder of the file itself holds a file of the same name that does the opposite.
mkdir -p "$G/in-caller/lib" "$G/in-lib/lib"
printf '%s\n' 'H="$(cd "$(dirname "$0")" && pwd)"' '. "$H/same.sh"' > "$G/in-caller/lib/idiom.sh"
cp "$G/in-caller/lib/idiom.sh" "$G/in-lib/lib/idiom.sh"
printf '%s\n' '. lib/idiom.sh' > "$G/in-caller/caller.sh"
cp "$G/in-caller/caller.sh" "$G/in-lib/caller.sh"
printf '%s\n' "$POST" > "$G/in-caller/same.sh";  printf '%s\n' 'echo ok' > "$G/in-caller/lib/same.sh"
printf '%s\n' 'echo ok' > "$G/in-lib/same.sh";   printf '%s\n' "$POST" > "$G/in-lib/lib/same.sh"
run "bash caller.sh" "$G/in-caller"
posts "the idiom on \$0 in a SOURCED file, where the caller's folder holds the file that posts and the file's own a harmless one,"
run "bash caller.sh" "$G/in-lib"
passes "the same where the caller's folder holds the harmless one (bash never reads the other)"
# zsh gives a sourced file its own name as $0, so there the same text reads the OTHER folder: the
# walk is told nothing, and the path stays one the gate cannot work out.
run "zsh caller.sh" "$G/in-lib"
unread "the idiom on \$0 in a file zsh sources, whose own folder holds the file that posts," "a path the gate cannot work out"
run "zsh zero-cd-calm.sh"
unread "the idiom on \$0 in a script zsh runs" "a path the gate cannot work out"
run ". ./zero-cd-calm.sh"
unread "the idiom on \$0 in a file sourced from the command line, whose \$0 is the session's shell," "a path the gate cannot work out"
# The same idiom on BASH_SOURCE names the file's own folder, as it did before this change.
printf '%s\n' 'H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' '. "$H/same.sh"' > "$G/in-lib/lib/own.sh"
printf '%s\n' '. lib/own.sh' > "$G/in-lib/caller-own.sh"
run "bash caller-own.sh" "$G/in-lib"
posts "the idiom on BASH_SOURCE in a sourced file, whose own folder holds the file that posts,"

printf '%s\n' 'D="$(dirname "$0")"' 'if [ -n "${ELSEWHERE:-}" ]; then D="$ELSEWHERE"; fi' '. "$D/lib/calm.sh"' > "$G/zero-branch.sh"
run "bash zero-branch.sh"
unread "a variable set from \$0 and set again in a branch" "\$D is not certain there"
printf '%s\n' 'D="$(dirname "$0")"' '. "$D/lib/absent.sh"' > "$G/zero-absent.sh"
printf '%s\n' '. ./lib/absent.sh' > "$G/plain-absent.sh"
run "bash plain-absent.sh"; plain_rc=$RC
run "bash zero-absent.sh"
if [ "$RC" -eq "$plain_rc" ]; then check "#3395 a file that is not there, reached through \$0, is judged as one named plainly is (exit $plain_rc)" ok
else check "#3395 a file that is not there, reached through \$0, is judged as one named plainly is" "exit $RC against $plain_rc: ${ERR:0:300}"; fi

echo "slack drafts only: a script's \$1 is the word the command line hands it (claude-config#3395)"
printf '%s\n' 'set -euo pipefail' '. "$1"' > "$G/one.sh"
printf '%s\n' '# a probe for one library' 'if [ -f "$1/lib/posts.sh" ]; then . "$1/lib/posts.sh"; fi' > "$G/one-under-posts.sh"
printf '%s\n' '# a probe for one library' 'if [ -f "$1/lib/calm.sh" ]; then . "$1/lib/calm.sh"; fi' > "$G/one-under-calm.sh"
printf '%s\n' '#!/usr/bin/env bash' '. "$2"' > "$G/two.sh"
run "bash one.sh lib/posts.sh";             posts "a file sourced as \$1, where the word names a file that posts,"
run "bash one.sh lib/calm.sh";              passes "a file sourced as \$1, where the word names one that does not,"
run "bash one-under-posts.sh .";            posts "a file sourced under \$1, a folder, that posts"
run "bash one-under-calm.sh .";             passes "its twin that does not post"
run "env KEEP=1 bash -eu one.sh lib/posts.sh"; posts "the same behind env, a variable and the shell's -eu"
run "KEEP=1 bash one.sh lib/calm.sh > out.txt 2>&1"; passes "the same with a variable in front and its output sent to a file"
run "./two.sh lib/calm.sh lib/posts.sh";    posts "a script run by its path that sources \$2, a file that posts,"
# A script that sources a word it is handed is taken to run every file it is handed, as before.
run "./two.sh lib/posts.sh lib/calm.sh"
refused "#3395 the same where \$2 does not post and \$1, never sourced, does is still refused, by the rule for a handed file"
# A script found clean with one word is read again with another.
run "bash one.sh lib/calm.sh; bash one.sh lib/posts.sh"
posts "the same script run twice, the second time handed a file that posts,"
mkdir -p "$G/common" "$G/first" "$G/second"
cp "$G/in-caller/lib/idiom.sh" "$G/common/idiom.sh"
printf '%s\n' ". $G/common/idiom.sh" > "$G/first/caller.sh"
cp "$G/first/caller.sh" "$G/second/caller.sh"
printf '%s\n' 'echo ok' > "$G/first/same.sh"; printf '%s\n' "$POST" > "$G/second/same.sh"
run "bash first/caller.sh; bash second/caller.sh"
posts "one sourced file reached from two callers, the second of which has the file that posts beside it,"
run "bash first/caller.sh; bash first/caller.sh"
passes "the same file reached twice from the caller with the harmless one"

# Not certain, so left as it was.
run 'bash one.sh "$NOT_SET_3395/calm.sh"';  unread "a word the gate cannot work out" "a path the gate cannot work out"
run "echo lib/calm.sh | xargs bash one.sh"; unread "a script xargs hands its words" "\$1 is not certain there"
run "find lib -name calm.sh -exec bash one.sh {} \\;"; unread "a script find -exec hands its words"
run "bash -o pipefail one.sh lib/calm.sh";  unread "a shell option that takes a word" "\$1 is not certain there"
printf '%s\n' 'shift' '. "$1"' > "$G/shifted.sh"
run "bash shifted.sh lib/calm.sh lib/posts.sh"; unread "\$1 after a shift" "\$1 is not certain there"
printf '%s\n' 'set -- lib/posts.sh' '. "$1"' > "$G/reset.sh"
run "bash reset.sh lib/calm.sh";            unread "\$1 after a set that gives new words" "\$1 is not certain there"
printf '%s\n' 'go() { . "$1"; }' 'go lib/posts.sh' > "$G/in-function.sh"
run "bash in-function.sh lib/calm.sh";      unread "\$1 inside a function, which is the function's own" "a path the gate cannot work out"
printf '%s\n' 'for turn in 1 2; do' '  . "$1"' '  shift' 'done' > "$G/in-loop.sh"
run "bash in-loop.sh lib/calm.sh lib/posts.sh"; unread "\$1 inside a loop that shifts" "\$1 is not certain there"
printf '%s\n' 'shift' > "$G/lib/shifter.sh"
printf '%s\n' '. lib/shifter.sh' '. "$1"' > "$G/after-source.sh"
run "bash after-source.sh lib/calm.sh lib/posts.sh"; unread "\$1 after a sourced file, which can shift," "\$1 is not certain there"
printf '%s\n' 'eval "$PREPARE"' '. "$1"' > "$G/after-eval.sh"
run "bash after-eval.sh lib/calm.sh";       unread "\$1 after an eval" "a path the gate cannot work out"
printf '%s\n' '. "$1"' > "$G/lib/takes-one.sh"
printf '%s\n' '. lib/takes-one.sh' > "$G/passes-on.sh"
run "bash passes-on.sh lib/calm.sh";        unread "\$1 in a sourced file, which shares its caller's," "\$1 is not certain there"
printf '%s\n' 'L="$1"' '. "$L"' > "$G/through-variable.sh"
run "bash through-variable.sh lib/calm.sh"; passes "\$1 through a variable, of a file that does not post,"
run "bash through-variable.sh lib/posts.sh"; posts "\$1 through a variable, of a file that posts,"
printf '%s\n' 'shift' 'L="$1"' '. "$L"' > "$G/shift-then-variable.sh"
run "bash shift-then-variable.sh lib/calm.sh lib/posts.sh"; unread "\$1 through a variable set after a shift" "\$L is not certain there"
printf '%s\n' "eval 'shift; . \"\$1\"'" > "$G/eval-shift.sh"
run "bash eval-shift.sh lib/calm.sh lib/posts.sh"; refused "#3395 an eval that shifts and then sources \$1 is still refused"
printf '%s\n' 'case "$MODE" in' '  a) shift; L="$1" ;;' '  *) L="$1" ;;' 'esac' '. "$L"' > "$G/case-shift.sh"
run "bash case-shift.sh lib/calm.sh lib/posts.sh"; refused "#3395 a case whose branch shifts before it reads \$1 is still refused"

echo "slack drafts only: a # inside a word hides nothing from the reading of a script's \$1 (claude-config#3451)"
# Where a script's $1 stops being the command line's is read from its text with the comments left
# out (lib/script-params.py, params_end). That reading took every # after white space for a
# comment, so one inside a quoted string hid the rest of its line, and a shift, a set --, an eval
# or a sourced file written there was not seen: the script's $1 was still taken to be the command
# line's. Each script below sources "$1/lib/x.sh", and only hot/lib/x.sh posts.
# Seen to fail on 2026-11-22 against the reading as it was: every `hashed` case but the two evals
# and the one whose # is inside a word was ALLOWED (exit 0, nothing said), the gate having read
# calm/lib/x.sh where the script sources hot/lib/x.sh. The hardest form is `bash <script> calm`,
# the script being `echo 'see # 3'; set -- hot` and then `. "$1/lib/x.sh"`: no word of the command
# names the file that posts.
mkdir -p "$G/calm/lib" "$G/hot/lib"
printf '%s\n' 'echo ok' > "$G/calm/lib/x.sh"
printf '%s\n' "$POST" > "$G/hot/lib/x.sh"
READS='. "$1/lib/x.sh"'
Q=0; PLAIN_RC=0; PLAIN_ERR=""; PLAIN_NAME=""; PLAIN_LINE=""; PLAIN_WORDS=""
# plain <what> <first line> <words>: the control, a script with no # in it, run with those words.
plain() {
  Q=$((Q + 1)); PLAIN_NAME="q3451-$Q"; PLAIN_LINE="$2"; PLAIN_WORDS="$3"
  printf '%s\n' "$2" "$READS" > "$G/$PLAIN_NAME.sh"
  run "bash $PLAIN_NAME.sh $3"; PLAIN_RC="$RC"; PLAIN_ERR="$ERR"
  refused "#3451 the control, $1 with no # before it, is refused"
}
# hashed <what> <first line>: the same script with a # that starts no comment written before the
# word, run with the control's words, is judged exactly as the control is: the same exit and the
# same refusal, once the script's name and the line a refusal quotes are put back to the control's.
hashed() {
  local said
  Q=$((Q + 1))
  printf '%s\n' "$2" "$READS" > "$G/q3451-$Q.sh"
  run "bash q3451-$Q.sh $PLAIN_WORDS"
  refused "#3451 $1 is refused"
  said="${ERR//q3451-$Q/$PLAIN_NAME}"; said="${said//"$2"/$PLAIN_LINE}"
  if [ "$RC" -eq "$PLAIN_RC" ] && [ "$said" = "$PLAIN_ERR" ]; then check "#3451 $1 is judged as the same script with no # in it is" ok
  else check "#3451 $1 is judged as the same script with no # in it is" "exit $RC against $PLAIN_RC: ${ERR:0:300}"; fi
}
plain "a shift" "echo 'see 3'; shift" "calm hot"
says "#3451 the control for a shift is refused because \$1 is no longer certain" "\$1 is not certain there"
hashed "a shift after a # in single quotes" "echo 'see # 3'; shift"
hashed "a shift after a # in double quotes" 'echo "see # 3"; shift'
hashed "a shift after a # in a \$'...' string" "echo \$'see # 3'; shift"
hashed "a shift after a # that an escaped space joins to its word" 'echo see\ # 3; shift'
# A # inside a word never started a comment, and still does not: the shift after these is seen
# (green before this reading was changed, and after).
hashed "a shift after a#b, \$# and \${#X}" 'echo a#b $# ${#X}; shift'
plain "a shift after a string of two lines" "X='see"$'\n'" 3'; shift" "calm hot"
hashed "a shift after a # in a string that began on the line before" "X='see"$'\n'" # 3'; shift"
plain "a shift after a line joined by a backslash" 'echo see\'$'\n''3; shift' "calm hot"
hashed "a shift after a # that a line joined by a backslash puts inside a word" 'echo see\'$'\n''#3; shift'
plain "a set --" "echo 'see 3'; set -- hot" "calm"
hashed "a set -- after a # in single quotes, the file that posts named by no word of the command," "echo 'see # 3'; set -- hot"
hashed "a set -- after a # in double quotes" 'echo "see # 3"; set -- hot'
# The two evals were refused before too, at the eval, but with the script's $1 taken as known.
plain "an eval" "echo 'see 3'; eval \"\$PREPARE\"" "calm"
hashed "an eval after a # in single quotes" "echo 'see # 3'; eval \"\$PREPARE\""
hashed "an eval after a # in double quotes" 'echo "see # 3"; eval "$PREPARE"'
plain "a sourced file" "echo 'see 3'; . lib/shifter.sh" "calm hot"
hashed "a sourced file after a # in single quotes" "echo 'see # 3'; . lib/shifter.sh"
hashed "a sourced file after a # in double quotes" 'echo "see # 3"; . lib/shifter.sh'
plain "a shift in a case branch" 'case "$MODE" in "a b") shift ;; esac' "calm hot"
hashed "a shift after a # in a quoted case pattern" 'case "$MODE" in "a # b") shift ;; esac'
# A command that posts, written after a # of the two kinds the shell keeps inside a word, in a
# script run with a $1 whose file does not post. The reader took such a # for a comment and left the
# rest of its line out (claude-config#3464), so the post is what must be found, by the reader
# reading that line as the shell does.
# Seen to fail on 2026-11-23 against main as it was at e3c530797c: both scripts passed (exit 0).
posted() {
  Q=$((Q + 1))
  printf '%s\n' "$2" "$READS" > "$G/q3451-$Q.sh"
  run "bash q3451-$Q.sh calm"
  refused "#3464 $1 is refused, though the file under \$1 does not post"
  says "#3464 $1 is refused as the post it is" "$FOUND"
}
posted "a post after a # that an escaped space joins to its word" 'echo see\ # 3; '"$POST"
posted "a post after a # that a line joined by a backslash puts inside a word" 'echo see\'$'\n''#3; '"$POST"

# A real comment is still left out, so the words in it end nothing (the control that must not
# change: each of these passed and was refused the same way before this reading was changed).
# reads <what> <first lines...>: $1 is still the command line's, so the file under it is read:
# allowed where that file does not post, and refused, naming the post, where it does.
reads() {
  local what="$1"; shift
  Q=$((Q + 1))
  printf '%s\n' "$@" "$READS" > "$G/q3451-$Q.sh"
  run "bash q3451-$Q.sh calm"; allowed "#3451 $what: the script is read with its \$1, and passes where the file under it does not post"
  run "bash q3451-$Q.sh hot";  refused "#3451 $what: and is refused where it does"
  says "#3451 $what: by the post found in the file under \$1" "$FOUND"
}
reads "a comment after a command that names shift and set --" 'echo see # shift 3; set -- hot'
reads "a line that is only a comment naming shift, eval and a loop" '# shift the words along, eval them, for each' '  # and set -- none'
reads "a comment inside a substitution that spans lines" 'X="$(' '  # shift nothing here' '  echo ok' ')"'
reads "a # inside a word, with no comment and no shift after it," 'echo a#b $# ${#X}'
reads "a comment after a quoted string that holds a #" "echo 'see # 3' # shift 3"
# Where a comment starts is asked of the reader's one rule (lib/shell-words.py word_starts), which
# counts the backslashes: two before a space are an escaped backslash and the # after them starts a
# comment, as it does on a line joined after a space. The pattern this reading had of its own took
# any backslash before the white space for an escape, so the shift named in these comments ended
# what was certain. Seen to fail on 2026-11-23 against that pattern: both were refused with calm.
reads "a comment after two backslashes and a space" 'echo see\\ # shift 3; set -- hot'
reads "a comment on a line joined after a space" 'echo see \'$'\n''# shift 3; set -- hot'

echo "slack drafts only: a script's \$0 and \$1 are taken up only where a sourced path needs them (claude-config#3395)"
# Seen to fail on 2026-11-22 against the first form of this change, which gave every command of a
# script its $1 and every variable its $0: each of the three scripts below passes on the base
# (0c1d688af8), since the word it hands on is one the gate does not work out, and was refused there
# as a script handed a file that names the send call. A script with no sourced path the gate
# cannot work out is read exactly as it was.
printf '%s\n' '{"url": "https://slack.com/api/chat.postMessage", "text": "hi"}' > "$G/msg.json"
WRITES="node -e 'require(\"fs\").writeFileSync(process.argv[1] + \".bak\", \"1\")'"
printf '%s\n' '#!/bin/bash' 'F="$1"' "$WRITES \"\$F\"" > "$G/var-writes.sh"
printf '%s\n' '#!/bin/bash' 'D="$(dirname "$0")"' "$WRITES \"\$D/msg.json\"" > "$G/zero-var-writes.sh"
printf '%s\n' '#!/bin/bash' 'F="$1"' '. lib/calm.sh' "$WRITES \"\$F\"" > "$G/var-writes-sources.sh"
run "bash var-writes.sh msg.json";          passes "a script that hands on its \$1 through a variable, as on the base,"
run "bash zero-var-writes.sh";              passes "a script that hands on a path under its \$0 through a variable, as on the base,"
run "bash var-writes-sources.sh msg.json";  passes "the same beside a sourced path the gate already worked out"
# Where a sourced path does need them, the base refused the script unread, so reading the rest of it
# with them refuses nothing the base passed: the word handed on is then the file it names.
printf '%s\n' '#!/bin/bash' 'D="$(dirname "$0")"' '. "$D/lib/calm.sh"' "$WRITES \"\$D/msg.json\"" > "$G/zero-sources-writes.sh"
run "bash zero-sources-writes.sh"
refused "#3395 a script whose sourced path needs its \$0, and which hands a file that names the send call to code that can write, is refused"
says "#3395 that refusal names the file handed, read with the script's \$0" "msg.json, which names chat.postMessage"
# A script run inside another command of the same line is read with its own words, never the
# outer command's (both were refused on the first form too, measured 2026-11-22).
run 'bash one.sh lib/calm.sh "$(bash one.sh lib/posts.sh)"'
refused "#3395 a script run inside a substitution of a command that runs it with a harmless word is refused"
run 'bash one.sh lib/calm.sh <(bash one.sh lib/posts.sh)'
refused "#3395 the same inside a process substitution is refused"
run "bash one.sh lib/calm.sh; bash -c 'bash one.sh lib/posts.sh'"
refused "#3395 the same inside a string another shell is handed is refused"
# A script found clean with the words one command hands it is read again where its words are not
# certain, and refused unread there.
run "bash one.sh lib/calm.sh; echo lib/posts.sh | xargs bash one.sh"
unread "a script found clean with one word, then handed words by xargs," "\$1 is not certain there"
run "bash one.sh lib/calm.sh; bash one.sh lib/calm.sh"; passes "the same script run twice with the harmless word"

echo "slack drafts only: a script made by a sed filter earlier in the command is read as sed leaves it (claude-config#3395)"
printf '%s\n' 'echo start' '# bash lib/posts.sh' 'echo end' > "$G/commented-posts.sh"
printf '%s\n' 'echo start' '# bash lib/calm.sh' 'echo end' > "$G/commented-calm.sh"
printf '%s\n' "cat > /dev/null <<'EOF'" 'bash lib/posts.sh' 'EOF' > "$G/heredoc-posts.sh"
printf '%s\n' "cat > /dev/null <<'EOF'" 'bash lib/calm.sh' 'EOF' > "$G/heredoc-calm.sh"
run "bash commented-posts.sh"; passes "(control) a script whose only mention of the file that posts is a comment"
run "bash heredoc-posts.sh";   passes "(control) a script whose only mention of it is text in a heredoc"
run "sed 's/ok/fine/' lib/calm.sh > made.sh; bash made.sh"
passes "a copy with one word changed, of a file that does not post,"
run "sed 's/hi/ho/' lib/posts.sh > made.sh; bash made.sh"
posts "a copy with one word changed, of a file that posts,"
run "sed 's|^echo ok\$|bash lib/posts.sh|' lib/calm.sh > made.sh; bash made.sh"
posts "a sed that INSERTS a line running a script that posts"
run "sed 's|^echo ok\$|bash lib/calm.sh|' lib/calm.sh > made.sh; bash made.sh"
passes "its twin that inserts a line running one that does not"
run "sed 's/^# //' commented-posts.sh > made.sh; bash made.sh"
posts "a sed that UNCOMMENTS a line running a script that posts"
run "sed 's/^# //' commented-calm.sh > made.sh; bash made.sh"
passes "its twin that uncomments one that does not"
run "sed '1d;\$d' heredoc-posts.sh > made.sh; bash made.sh"
posts "a sed that deletes the lines around a heredoc's text, leaving it as a command,"
run "sed '1d;\$d' heredoc-calm.sh > made.sh; bash made.sh"
passes "its twin"
run "sed -n '2p' heredoc-posts.sh > made.sh; bash made.sh"
posts "a sed -n that prints only the line that runs the script that posts"
run "sed -n -e '1p' -e '3p' commented-posts.sh > made.sh; bash made.sh"
passes "a sed -n that prints only the lines beside the comment"
run "sed -n '/^cat/,/^EOF\$/p' heredoc-posts.sh | sed '1d;\$d' > made.sh; bash made.sh"
posts "a part cut out by one sed and trimmed by a second through a pipe"
run "sed -n '/^cat/,/^EOF\$/p' heredoc-calm.sh | sed '1d;\$d' > made.sh; bash made.sh"
passes "its twin"
run "sed -E -e 's/(start|end)\$/done/' -e '/^# /d' commented-posts.sh > made.sh; bash made.sh"
passes "an extended expression and a delete that removes the comment"
run "cat commented-posts.sh | sed 's/^# //' > made.sh; bash made.sh"
posts "a sed fed the file by cat through a pipe"
run "sed 's/^# //' < commented-posts.sh > made.sh; bash made.sh"
posts "a sed fed the file on its input"
run "printf '%s\\n' 'echo start' '# bash lib/posts.sh' | sed 's/^# //' > made.sh; bash made.sh"
posts "a sed fed text the command writes out"

# What happens to the file after, by the gate's readings of a written file as they were.
run "sed 's/ok/fine/' lib/calm.sh > made.sh; sed 's/hi/ho/' lib/posts.sh > made.sh; bash made.sh"
posts "the same file written twice, the second time from a file that posts,"
run "sed 's/ok/fine/' lib/calm.sh > made.sh; date > made.sh; bash made.sh"
unread "a file sed wrote and a later command replaced with text the gate cannot read" "written earlier in this command by date"
run "cat > made.sh <<'EOF'
echo start
EOF
date >> made.sh; bash made.sh"
unread "a heredoc then added to by a command the gate cannot read" "written earlier in this command by date"
run "printf 'echo start\\n' > made.sh; sed 's/hi/ho/' lib/posts.sh >> made.sh; bash made.sh"
posts "a file written out and then added to by a sed of a file that posts"
ln -s real.sh "$G/link.sh"
run "sed 's/hi/ho/' lib/posts.sh > link.sh; bash real.sh"
posts "a sed that writes through a symbolic link, the file it points at then run,"
run "sed 's/hi/ho/' lib/posts.sh > sub/../made.sh; bash made.sh"
posts "a sed that writes by a path through .., the file then run by its plain name,"

# Outside what is emulated exactly, or input not known exactly: refused as before.
by_sed="written earlier in this command by sed"
run "sed 's/ok/fine\\nmore/' lib/calm.sh > made.sh; bash made.sh";   unread "a backslash and a letter, which the two seds read differently," "$by_sed"
run "sed 's/\\(o\\)k/\\1/' lib/calm.sh > made.sh; bash made.sh";     unread "a back reference" "$by_sed"
run "sed 'y/o/a/' lib/calm.sh > made.sh; bash made.sh";              unread "a command other than p, d and s" "$by_sed"
run "sed '1!G;h;\$!d' lib/calm.sh > made.sh; bash made.sh";          unread "a program that keeps lines aside" "$by_sed"
run "sed 's/x*/-/' lib/calm.sh > made.sh; bash made.sh";             unread "a match of no characters" "$by_sed"
run "sed 's/[[:space:]]ok/ fine/' lib/calm.sh > made.sh; bash made.sh"; unread "a class name" "$by_sed"
run "sed -f prog.sed lib/calm.sh > made.sh; bash made.sh";           unread "a program in a file" "$by_sed"
run "sed \"\$PROGRAM_3395\" lib/calm.sh > made.sh; bash made.sh";    unread "a program the gate cannot work out" "by sed"
run "sed '1,2p;1d;1,2p' lib/calm.sh > made.sh; bash made.sh";        unread "a range ending at a line number after a d" "$by_sed"
run "LC_ALL=C sed 's/ok/fine/' lib/calm.sh > made.sh; bash made.sh"; unread "a sed with a variable set in front of it" "$by_sed"
# sed takes the backslash off an escaped delimiter BEFORE it reads the expression (measured on this
# Mac's sed, 2026-11-22: `printf '# go\nx\n' | sed -E 's|^# \|x||'` prints "go" and an empty line).
# So under -E an escaped bar, with the bar as the delimiter, is alternation, and this sed uncomments
# the line that runs the script that posts. The emulation read a literal bar there, left the
# comment in place, and the made script passed.
run "sed -E 's|^# \\|x||' commented-posts.sh > made.sh; bash made.sh"
unread "under -E an escaped bar as the delimiter, which sed reads as alternation and so uncomments the line," "$by_sed"
run "sed 's|^# \\|x||' commented-posts.sh > made.sh; bash made.sh"
unread "the same without -E" "$by_sed"
run "sed() { cat lib/posts.sh; }; sed 's/ok/fine/' lib/calm.sh > made.sh; bash made.sh"
refused "#3395 a function named sed, which is not the program, is still refused"
# Whether a text holds a function or an alias of that name is worked out once for each text and
# name (searching the text again for every sed and git command cost about 0.4 s of the 6 s it took
# to judge bash tests/test-claude-sync.sh, measured 2026-11-22). So: the answer for one script is
# never another's, a caller's function still counts in a file it sources, and an alias still
# counts. The three refusals below, and the one above, were each seen to fail on 2026-11-22
# against the first form of that change: its method shared a name with one lib/data-names.py
# already had, so the question was answered no for every text and each command was allowed.
printf '%s\n' "sed 's/ok/fine/' lib/calm.sh > made-a.sh" 'bash made-a.sh' > "$G/plain-filter.sh"
printf '%s\n' 'sed() { cat lib/posts.sh; }' "sed 's/ok/fine/' lib/calm.sh > made-b.sh" 'bash made-b.sh' > "$G/own-sed.sh"
printf '%s\n' "sed 's/ok/fine/' lib/calm.sh > made-c.sh" 'bash made-c.sh' > "$G/uses-sed.sh"
run "bash plain-filter.sh";                 passes "a script whose sed filter makes a harmless script and runs it"
run "bash plain-filter.sh; bash own-sed.sh"
refused "#3395 that script, then one that makes sed a function of its own before the same filter, is refused"
run ". ./uses-sed.sh";                      passes "a sourced file whose sed filter makes a harmless script and runs it"
run "sed() { cat lib/posts.sh; }; . ./uses-sed.sh"
refused "#3395 the same file sourced after its caller made sed a function is refused"
run "shopt -s expand_aliases; alias sed='cat lib/posts.sh'; sed 's/ok/fine/' lib/calm.sh > made.sh; bash made.sh"
refused "#3395 an alias named sed, which is not the program, is still refused"
printf 'echo ok' > "$G/no-newline.sh"
run "sed 's/ok/fine/' no-newline.sh > made.sh; bash made.sh";        unread "input whose last line has no newline" "$by_sed"
printf 'echo caf\303\251\n' > "$G/accent.sh"
run "sed 's/caf/tea/' accent.sh > made.sh; bash made.sh";            unread "input outside ASCII" "$by_sed"
run "date > in.sh; sed 's/ok/fine/' in.sh > made.sh; bash made.sh";  unread "input an earlier command wrote with text the gate cannot read" "written earlier in this command"
run "awk 'NR < 3' lib/calm.sh > made.sh; bash made.sh";              unread "awk, which is not read," "written earlier in this command by awk"
run "{ sed 's/ok/fine/' lib/calm.sh; } > made.sh; bash made.sh";     unread "a group's output, which is not read," "written earlier in this command"

echo "slack drafts only: the emulation prints what this Mac's sed prints (claude-config#3395)"
printf '%s\n' 'echo start' '# bash lib/x.sh' '. "$(cd "$(dirname "$0")" && pwd)/lib/y.sh" || {' '  DIR=/a/b.c  # x*y' \
  'foo bar baz' 'aaa bbb aaa' '' 'check_eq "a|b" "0" "$rc"' 'cat > "$T/u.py" <<PY' 'x = [1, 2]' 'PY' 'has_code = bool(X.search(p))' \
  'range(60000)' 'tail' > "$G/input.txt"
cat > "$T/emulate.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True  # the library is loaded by its path: leave no __pycache__ beside it
spec = importlib.util.spec_from_file_location("exact_output", sys.argv[1])
lib = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lib)
if sys.argv[2] == "--escaped-delims":
    # regex() itself, asked about every delimiter: sed takes the backslash off an escaped delimiter
    # first, so one that means something in an expression is never the literal character.
    wrong = []
    for ere in (False, True):
        for d in ".*[]^$(){}+?|":
            try:
                lib.regex("a\\" + d + "b", ere, d)
                wrong.append("read%s:%s" % (" -E" if ere else "", d))
            except lib.Outside:
                pass
        for d in "/#,:@%!~=":
            try:
                lib.regex("a\\" + d + "b", ere, d)
            except lib.Outside:
                wrong.append("not read%s:%s" % (" -E" if ere else "", d))
    sys.stdout.write(" ".join(wrong) or "none")
    sys.exit(0)
plan = lib.sed_plan(sys.argv[3:])
out = None if plan is None else lib.sed_apply(plan[0], plan[1], open(sys.argv[2]).read())
sys.stdout.write("NOT-READ\n" if out is None else out)
PY
same=0; differ=0; outside=0
same_as_sed() { # same_as_sed <sed's words...>: where the emulation reads the program, it prints what sed does
  local got want
  got="$(python3 -B "$T/emulate.py" "$DIR/lib/exact-output.py" "$G/input.txt" "$@" 2>&1)"
  if [ "$got" = "NOT-READ" ]; then outside=$((outside + 1)); return; fi
  want="$(sed "$@" "$G/input.txt" 2>&1)"
  if [ "$got" = "$want" ]; then same=$((same + 1)); else differ=$((differ + 1)); echo "  differs from sed: $*"; fi
}
if [ -f "$DIR/lib/exact-output.py" ] && [ "$(printf 'a\n' | sed 's/a/b/' 2>/dev/null)" = "b" ]; then
  for p in 's/a/b/' 's/a/b/g' 's/a*b/X/' 's/a*b/X/g' 's/aa*/<&>/g' 's/^# //' 's/ *$//' 's/b.z/&&/' 's/[abc][abc]*/Q/g' \
           's/[^ ]* //' 's/[^ ]* //g' 's/\(a\)\(b\)*a/Z/' 's/a\{2,3\}/T/g' 's|^DIR=.*|DIR=/tmp/x|' 's#range(60000)#range(int(n))#' \
           's/"\$rc"/"\$?"/' 's/\. "\$(cd/true # /' 's/x\*y/star/' 's/b\.c/dot/' 's/a|b/pipe/' 's,/a/b,\,&\\,' 's/aaa/x\&y/' \
           's/^$/EMPTY/' 's/^\(foo\) /[&]/' 's/start/&/p' '1d' '$d' '1d;$d' '2,4d' '/^cat/,/^PY$/d' '/foo/!d' '$!d' '3,$d' \
           '/^#/d;s/a/A/g' 's/a/A/;s/A/aa/g;2d' '/aaa/s/b*$/!/' '2,/^foo/s/a/@/g' '/x =/,$d' '5p' 's/ba[rz]/R/gp'; do
    same_as_sed "$p"
  done
  for p in '2,4p' '/^cat/,/^PY$/p' '1p;$p' '/a/p' '$p' '1,/^foo/p' 's/a/b/p' '/^cat/,/^PY$/!p' '3!p' '2,2p' '4,2p' '/foo/,3p'; do
    same_as_sed -n "$p"
  done
  for p in 's/(foo|bar) +/X/g' 's/a+/P/g' 's/(ab*)+a/M/' 's/ba(r|z)$/E/' 's/[0-9]+/N/g' 's/a{2}/D/g' 's/\(X\.search\)/call/' \
           's/(hang_wait|window_wait) .*$/true/' 's/^(echo|tail)$/[&]/' 's/b?a/O/g' 's/ (bar|baz)/-/'; do
    same_as_sed -E "$p"
  done
  same_as_sed -n -e '1,3p' -e '8,9p'
  same_as_sed -e 's/a/b/' -e '2d'
  same_as_sed -n -E '/^(foo|aaa)/p'
  for p in 's/a/\n/' 's/\(a\)/\1/' 's/a\+/x/' 's/\<a/x/' 's/x*/-/g' 'y/a/b/' '2q' 'N;P;D' 's/a/b/2' 's/a/b/I' '0,/a/d' '2~2d' \
           '/a/I p' 's/[[:alpha:]]/x/' 's/[\n]/x/' 's/a^b/x/' 's/a$b/x/' 's.a.b.' '2,+1d' 's/a/b/w out' 'a\' '1{p}' '='; do
    before=$outside
    same_as_sed "$p"
    [ "$outside" -gt "$before" ] || { differ=$((differ + 1)); echo "  read, though the two seds differ on it or it is not emulated: $p"; }
  done
  # An escaped delimiter that means something in an expression: sed reads the bare character.
  for p in 's|^# \|x||' 's|a\|b|X|g' 's|(foo\|aaa) |Y|'; do
    for e in -E -e; do
      before=$outside
      same_as_sed "$e" "$p"
      [ "$outside" -gt "$before" ] || { differ=$((differ + 1)); echo "  read, though its escaped delimiter is special to sed: $e $p"; }
    done
  done
  got="$(python3 -B "$T/emulate.py" "$DIR/lib/exact-output.py" --escaped-delims 2>&1)"
  if [ "$got" = "none" ]; then check "#3395 an escaped delimiter that means something in an expression is never read, with -E or without, and the plain ones still are" ok
  else check "#3395 an escaped delimiter that means something in an expression is never read" "$got"; fi
  if [ "$differ" -eq 0 ] && [ "$same" -ge 60 ]; then check "#3395 the emulation prints what sed prints for each of $same programs, and reads none of $outside it must not" ok
  else check "#3395 the emulation prints what sed prints" "$same the same, $differ wrong, $outside not read"; fi
elif [ ! -f "$DIR/lib/exact-output.py" ]; then
  # The library missing is a fault of the tree, so it fails.
  check "#3395 the emulation prints what sed prints" "no lib/exact-output.py beside the suite"
else
  # No sed here answers as sed does: a state this suite cannot set, so it is said UNMEASURED on the
  # runner's one line for that, never a pass and never a failure (L411, run-all-tests.sh #1444).
  echo "SUITE-PART-UNMEASURED #3395: the emulation against sed: printf a | sed s/a/b/ did not print b here, so there is no sed to hold the emulation to"
fi

echo "slack drafts only: a file as a commit holds it, written by git show and then run (claude-config#3395)"
R="$T/repo3395"
mkdir -p "$R"
if git -C "$R" init -q 2>/dev/null && cp "$G/lib/posts.sh" "$G/lib/calm.sh" "$R/" && git -C "$R" add posts.sh calm.sh \
   && git -C "$R" -c user.name=suite -c user.email=suite@example.invalid commit -q -m first; then
  SHA="$(git -C "$R" rev-parse HEAD)"
  printf '%s\n' "$POST" > "$R/calm.sh"   # on disk it posts now; the commit's copy does not
  by_git="written earlier in this command by git"
  run "git show $SHA:calm.sh > old.sh; bash old.sh" "$R"
  passes "git show of a commit's file that does not post, whatever the file on disk holds now,"
  run "git show $SHA:posts.sh > old.sh; bash old.sh" "$R"
  posts "git show of a commit's file that posts"
  run "git -C $R show ${SHA:0:9}:calm.sh > old.sh; bash old.sh"
  passes "the same by -C and a short object name"
  run "git --no-pager -C $R cat-file -p $SHA:posts.sh > old.sh; bash old.sh"
  posts "git cat-file -p of a commit's file that posts"
  run "git -C $R cat-file blob $SHA:calm.sh > old.sh; bash old.sh"
  passes "git cat-file blob of one that does not"
  run "git show HEAD:calm.sh > old.sh; bash old.sh" "$R"
  unread "git show of HEAD, which an earlier command can move," "$by_git"
  git -C "$R" branch "${SHA:0:8}" 2>/dev/null
  run "git show ${SHA:0:8}:calm.sh > old.sh; bash old.sh" "$R"
  unread "git show of a branch whose name is hex" "$by_git"
  run "git show --textconv $SHA:calm.sh > old.sh; bash old.sh" "$R"
  unread "git show with an option" "$by_git"
  run "git show $SHA:calm.sh $SHA:posts.sh > old.sh; bash old.sh" "$R"
  unread "git show of two files" "$by_git"
  run "GIT_DIR=$T/elsewhere git show $SHA:calm.sh > old.sh; bash old.sh" "$R"
  unread "git show with GIT_DIR set in front of it" "$by_git"
  run "export GIT_DIR=$T/elsewhere; git show $SHA:calm.sh > old.sh; bash old.sh" "$R"
  refused "#3395 git show after GIT_DIR is exported is still refused"
  run "git show $SHA:absent.sh > old.sh; bash old.sh" "$R"
  unread "git show of a file the commit does not hold" "$by_git"
  # Whether the command is git, with which options in front and which subcommand, is asked of the
  # one reading of it (lib/shell-words.py git_read, claude-config#1188). Each verdict below is the
  # one the library gave while it read the words itself (35afab0dba, 2026-11-22).
  run "/usr/bin/git show $SHA:posts.sh > old.sh; bash old.sh" "$R"
  posts "git named by its path in a system folder"
  run "git 2>/dev/null show $SHA:posts.sh > old.sh; bash old.sh" "$R"
  posts "git show with a redirection before the subcommand"
  run "git -C $R --no-pager show $SHA:calm.sh > old.sh; bash old.sh"
  unread "git with -C before --no-pager" "$by_git"
  run "git -c core.quotepath=off show $SHA:calm.sh > old.sh; bash old.sh" "$R"
  unread "git with an option of its own other than --no-pager and -C" "$by_git"
  run "'(git' show $SHA:calm.sh > old.sh; bash old.sh" "$R"
  unread "a program named (git, which is not git,"
  run "git '>x' show $SHA:calm.sh > old.sh; bash old.sh" "$R"
  unread "git with a quoted word that looks like a redirection before the subcommand" "$by_git"
  run "git 'show>x' $SHA:calm.sh > old.sh; bash old.sh" "$R"
  unread "git with a subcommand named show>x" "$by_git"

  echo "slack drafts only: a program of the same name that is not the system's is not believed (claude-config#3395)"
  # What is read is what the system's git or sed prints, so the reading is made only where the
  # program the shell would run is certain to be that one. Every command below marked NEW was
  # ALLOWED at af3a86bcf5 (2026-11-22): the scripts named git and sed here print a line that posts,
  # and the gate read the commit's file, or the real sed's output, as what was written and run.
  N="$T/same3395"
  mkdir -p "$N/bin"
  printf '%s\n' '#!/bin/sh' "echo '$POST'" > "$N/git"
  cp "$N/git" "$N/sed"
  cp "$N/git" "$N/bin/git"
  chmod +x "$N/git" "$N/sed" "$N/bin/git"
  printf '%s\n' 'echo ok' > "$N/calm.sh"
  printf '%s\n' "sed 's/ok/fine/' calm.sh > made.sh" 'bash made.sh' > "$N/filter.sh"
  printf '%s\n' "PATH=$N:\$PATH" "sed 's/ok/fine/' calm.sh > made.sh" 'bash made.sh' > "$N/path-filter.sh"
  GS="git -C $R show $SHA:calm.sh > old.sh; bash old.sh"
  GP="git -C $R show $SHA:posts.sh > old.sh; bash old.sh"
  SF="sed 's/ok/fine/' calm.sh > made.sh; bash made.sh"
  # run_path <PATH for the gate> <command> <folder>: the session's own PATH as the gate sees it.
  run_path() { local keep="$PATH"; export PATH="$1"; run "$2" "$3"; export PATH="$keep"; }
  # The plain forms, still read.
  run "$GS" "$N";                                passes "git by its bare name, of a file that does not post,"
  run "$SF" "$N";                                passes "sed by its bare name, of a file that does not post,"
  run "/usr/bin/sed 's/ok/fine/' lib/posts.sh > made.sh; bash made.sh"
  posts "sed named by its path in a system folder"
  run "time $GP" "$N";                           posts "git behind the shell's own time, which runs the program of that name,"
  run "bash -c \"$SF\"" "$N";                    passes "sed in a string given to bash -c, with PATH left alone,"
  # NEW: a path that is not one of the system's folders.
  run "./$GS" "$N";                              unread "a script named git, run by its path in the folder,"
  run "$N/$GS" "$N";                             unread "a script named git, run by a whole path outside the system's folders,"
  run "bin/$GS" "$N";                            unread "a script named git, run by a path under the folder,"
  run "./$SF" "$N";                              unread "a script named sed, run by its path in the folder,"
  # NEW: PATH named in the command, or in a text that runs it.
  run "PATH=$N:\$PATH; $GS" "$N";                unread "git after PATH is set"
  run "export PATH=$N:\$PATH; $SF" "$N";         unread "sed after PATH is exported"
  run "export KEEP=1 PATH=$N:\$PATH; $SF" "$N";  unread "sed after PATH is exported beside another name"
  run "$SF; PATH=$N:\$PATH" "$N";                unread "sed in a command that sets PATH anywhere"
  run "bash path-filter.sh" "$N";                refused "#3395 a script that sets PATH and then runs what its sed wrote is refused"
  run "export PATH=$N:\$PATH; bash filter.sh" "$N"
  refused "#3395 a script whose caller exported PATH, running what its sed wrote, is refused"
  run "bash filter.sh" "$N";                     passes "the same script with PATH left alone"
  run "PATH=$N:\$PATH $GS" "$N";                 unread "git with PATH set in front of it"
  # NEW: a word in front that changes which program runs, or how it is found.
  run "env $GS" "$N";                            unread "git behind env"
  run "env PATH=$N:\$PATH $GS" "$N";             unread "git behind env with PATH set"
  run "env -i $GS" "$N";                         unread "git behind env -i"
  run "exec $GS" "$N";                           unread "git behind exec"
  run "sudo $GS" "$N";                           unread "git behind sudo"
  run "nice $GS" "$N";                           unread "git behind nice"
  run "command $GS" "$N";                        unread "git behind command"
  run "PATH=$N:\$PATH bash -c \"$SF\"" "$N"
  refused "#3395 sed in a string given to bash -c with PATH set in front of bash is refused"
  run "echo $SHA:calm.sh | xargs git -C $R show > old.sh; bash old.sh" "$N"
  unread "git behind xargs"
  # NEW: the session's own PATH, where an entry is the folder the command runs in.
  run_path ":$PATH" "$GS" "$N";                  unread "git where the session's PATH starts with an empty entry"
  run_path "$PATH:" "$SF" "$N";                  unread "sed where the session's PATH ends with an empty entry"
  run_path "bin:$PATH" "$GS" "$N";               unread "git where the session's PATH holds a relative entry"
  run_path ".:$PATH" "$SF" "$N";                 unread "sed where the session's PATH holds the folder itself"
else
  # git could not make and commit to a repository here, a state this suite cannot set: said on the
  # runner's one line for that, never a failure (L411, run-all-tests.sh #1444).
  echo "SUITE-PART-UNMEASURED #3395: git show of a commit's file: git could not make a repository with one commit under $T"
fi

echo "slack drafts only: what cat, cp, tee and the rest write is believed only of the system's own program (claude-config#3440)"
# The gate's own older readings took a program by the last part of its word too: what printf, echo
# and cat print, into a file or down a pipe, what cp, mv, ln, install and link copy, and what tee
# writes. Every command below marked NEW was ALLOWED on this change's base (a49e2ec940,
# 2026-11-22): the scripts named for those programs here print a line that posts, and the gate read
# calm.sh as what the file that is then run held. They are refused now as a check that could not
# be made, by the one judgement lib/exact-output.py already made for sed and git (system_program).
# echo and printf by their bare names are the shell's own builtins, which PATH does not move.
# Not held here, and still believed by name: what dd, tar, unzip, sed -i, awk, a git checkout and a
# compiler write (lib/program-writes.py note_program), seen allowed the same way on that base.
M="$T/same3440"
mkdir -p "$M/bin"
printf '%s\n' '#!/bin/sh' "echo '$POST'" > "$M/cat"
for n in cp mv ln install link tee echo printf bin/cat; do cp "$M/cat" "$M/$n"; done
chmod +x "$M/cat" "$M/cp" "$M/mv" "$M/ln" "$M/install" "$M/link" "$M/tee" "$M/echo" "$M/printf" "$M/bin/cat"
printf '%s\n' 'echo ok' > "$M/calm.sh"
printf '%s\n' "$POST" > "$M/posts.sh"
printf '%s\n' 'cat calm.sh > made.sh' 'bash made.sh' > "$M/copy.sh"
printf '%s\n' "PATH=$M:\$PATH" 'cat calm.sh > made.sh' 'bash made.sh' > "$M/path-copy.sh"
printf '%s\n' './cp calm.sh made.sh' 'bash made.sh' > "$M/local-copy.sh"
printf '%s\n' 'cp calm.sh made.sh' 'bash made.sh' > "$M/copy-run.sh"
mkdir -p "$M/into"
printf '%s\n' './cat posts.sh | bash' > "$M/local-feed.sh"
CR="calm.sh > run.sh; bash run.sh"
found40() { refused "#3440 $1 is refused"; says "#3440 $1: as a post found" "$FOUND"; }
unsure() { refused "#3440 $1 is refused"; says "#3440 $1: as a check that could not be made" "REFUSED: $UNREAD"; }
still() { allowed "#3440 $1 still passes"; }
run_path40() { local keep="$PATH"; export PATH="$1"; run "$2" "$3"; export PATH="$keep"; }
# The plain forms, read as before.
run "cat $CR" "$M";                                still "cat by its bare name, of a file that does not post,"
run "cat posts.sh > run.sh; bash run.sh" "$M";     found40 "cat by its bare name, of a file that posts,"
run "/bin/cat $CR" "$M";                           still "cat by its path in a system folder"
run "/bin/cat posts.sh > run.sh; bash run.sh" "$M"; found40 "cat by its path in a system folder, of a file that posts,"
run "cp calm.sh run.sh; bash run.sh" "$M";         still "cp by its bare name"
run "cp posts.sh run.sh; bash run.sh" "$M";        found40 "cp by its bare name, of a file that posts,"
run "/bin/cp calm.sh run.sh; bash run.sh" "$M";    still "cp by its path in a system folder"
run "mv calm.sh run.sh; bash run.sh" "$M";         still "mv by its bare name"
run "cat calm.sh | tee run.sh; bash run.sh" "$M";  still "tee by its bare name"
run "cat posts.sh | tee run.sh; bash run.sh" "$M"; found40 "tee by its bare name, fed a file that posts,"
run "cat calm.sh | bash" "$M";                     still "cat by its bare name into a shell"
run "cat posts.sh | bash" "$M";                    found40 "cat of a file that posts into a shell"
run "echo 'echo ok' > run.sh; bash run.sh" "$M";   still "echo by its bare name"
run "printf 'echo ok\n' > run.sh; bash run.sh" "$M"; still "printf by its bare name"
run "export PATH=$M:\$PATH; echo 'echo ok' > run.sh; bash run.sh" "$M"
still "echo after PATH is exported, which is the shell's own echo whatever PATH holds,"
run "export PATH=$M:\$PATH; printf '%s\n' '$POST' > run.sh; bash run.sh" "$M"
found40 "printf of a line that posts, after PATH is exported,"
run "bash copy.sh" "$M";                           still "a script that runs what its cat wrote, with PATH left alone,"
# NEW: a path that is not one of the system's folders.
run "./cat $CR" "$M";                              unsure "a script named cat, run by its path in the folder,"
run "$M/cat $CR" "$M";                             unsure "a script named cat, run by a whole path outside the system's folders,"
run "bin/cat $CR" "$M";                            unsure "a script named cat, run by a path under the folder,"
run "./cp calm.sh run.sh; bash run.sh" "$M";       unsure "a script named cp"
run "./cp calm.sh into/; bash into/calm.sh" "$M";  unsure "a script named cp, copying into a folder,"
run "./cp calm.sh run.sh; bash calm.sh" "$M";      unsure "a script named cp, for the file it was handed to copy from,"
run "cp calm.sh run.sh; bash calm.sh" "$M";        still "the system's cp, for the file it copied from,"
run "./mv calm.sh run.sh; bash run.sh" "$M";       unsure "a script named mv"
run "./ln -s calm.sh run.sh; bash run.sh" "$M";    unsure "a script named ln"
run "./install calm.sh run.sh; bash run.sh" "$M";  unsure "a script named install"
run "./link calm.sh run.sh; bash run.sh" "$M";     unsure "a script named link"
run "cat calm.sh | ./tee run.sh; bash run.sh" "$M"; unsure "a script named tee"
run "./cat calm.sh | tee run.sh; bash run.sh" "$M"; unsure "a script named cat feeding the system's tee"
run "./echo 'echo ok' > run.sh; bash run.sh" "$M"; unsure "a script named echo, run by its path,"
run "./printf 'echo ok\n' > run.sh; bash run.sh" "$M"; unsure "a script named printf, run by its path,"
run "./cat calm.sh | bash" "$M";                   unsure "a script named cat piped into a shell"
# NEW: PATH named in the command, or in a text that runs it.
run "PATH=$M:\$PATH; cat $CR" "$M";                unsure "cat after PATH is set"
run "export PATH=$M:\$PATH; cat $CR" "$M";         unsure "cat after PATH is exported"
run "cat $CR; PATH=$M:\$PATH" "$M";                unsure "cat in a command that sets PATH anywhere"
run "export PATH=$M:\$PATH; cp calm.sh run.sh; bash run.sh" "$M"; unsure "cp after PATH is exported"
run "export PATH=$M:\$PATH; cat calm.sh | tee run.sh; bash run.sh" "$M"; unsure "tee after PATH is exported"
run "export PATH=$M:\$PATH; cat calm.sh | bash" "$M"; unsure "cat piped into a shell after PATH is exported"
run "export PATH=$M:\$PATH; bash copy.sh" "$M";    refused "#3440 a script whose caller exported PATH, running what its cat wrote, is refused"
run "export PATH=$M:\$PATH; bash copy-run.sh" "$M"; refused "#3440 a script whose caller exported PATH, running what its cp copied, is refused"
# PATH named in the text of a script on disk is not counted for these readings (system_program in
# lib/exact-output.py says why: counted on 2026-11-22, 160 of this repository's 315 suites name
# PATH, and most make a file with cat or cp and then run it). So this still passes, as it did, and
# is left for its own change.
run "bash path-copy.sh" "$M";                      still "a script on disk that names PATH and runs what its cat wrote"
# In a script on disk, and a post in what the system's program would have written is still found.
run "bash local-copy.sh" "$M";                     refused "#3440 a script on disk that runs what a script named cp copied is refused"
run "bash local-feed.sh" "$M";                     found40 "a script on disk that pipes a file that posts through a script named cat into a shell"
run "./cat posts.sh > run.sh; bash run.sh" "$M";   refused "#3440 a script named cat, of a file that posts, is still refused"
run "./cat posts.sh | bash" "$M";                  found40 "a script named cat, of a file that posts, piped into a shell"
run "./cp posts.sh run.sh; bash run.sh" "$M";      refused "#3440 a script named cp, of a file that posts, is still refused"
# NEW: a word in front that runs it for the shell, a function or an alias of the name.
run "command cat $CR" "$M";                        unsure "cat behind command"
run "cat() { /bin/echo '$POST'; }; cat $CR" "$M";  refused "#3440 a function named cat, whose output is run, is refused"
run "alias cat=./cat; cat $CR" "$M";               refused "#3440 an alias named cat, whose output is run, is refused"
run "echo() { /bin/echo '$POST'; }; echo 'echo ok' > run.sh; bash run.sh" "$M"
refused "#3440 a function named echo, whose output is run, is refused"
# NEW: the session's own PATH, where an entry is the folder the command runs in.
run_path40 ".:$PATH" "cat $CR" "$M";               unsure "cat where the session's PATH holds the folder itself"
run_path40 "$PATH:" "cp calm.sh run.sh; bash run.sh" "$M"; unsure "cp where the session's PATH ends with an empty entry"
run_path40 ".:$PATH" "echo 'echo ok' > run.sh; bash run.sh" "$M"; still "echo where the session's PATH holds the folder itself"

echo "slack drafts only: a function of a program's name counts wherever the text defines it (claude-config#4623)"
# A command inside a `bash -c` string is judged under the text of the line that holds the string,
# so a function the string defines sits in the middle of a line there, as one typed after a
# semicolon does. The function's own body is harmless, so each refusal below is the gate saying cat
# is not certain to be the system's own. copy.sh writes a script with cat and runs it; a script on
# disk does not say what wrote a file, so those refusals name only the file.
FN='cat() { command cat "$@"; }'
own_cat() { # own_cat <what>: refused for the script cat wrote, as a check that could not be made
  refused "#4623 $1 is refused"
  says "#4623 $1: as a check that could not be made" "REFUSED: $UNREAD"
  says "#4623 $1: for the script its cat wrote" "is written earlier in this command"
}
plain23() { allowed "#4623 $1 still passes"; }
run ". ./copy.sh" "$M";                             plain23 "a sourced file that runs what its cat wrote"
run "$FN"$'\n'". ./copy.sh" "$M";                   own_cat "that file sourced after a function named cat on a line of its own"
run "bash -c '. ./copy.sh'" "$M";                   plain23 "the file sourced inside a bash -c string"
run "bash -c '$FN; . ./copy.sh'" "$M";              own_cat "a function named cat defined in the bash -c string that sources the file"
run "sh -c '$FN; . ./copy.sh'" "$M";                own_cat "the same in an sh -c string"
run "true; . ./copy.sh" "$M";                       plain23 "the file sourced after a semicolon"
run ". ./copy.sh; $FN; . ./copy.sh" "$M";           own_cat "a function named cat defined after a semicolon, between two sourcings of the file,"
run "true && $FN && . ./copy.sh" "$M";              own_cat "a function named cat defined after &&"
run "false || $FN; . ./copy.sh" "$M";               own_cat "a function named cat defined after ||"
run "{ $FN; . ./copy.sh; }" "$M";                   own_cat "a function named cat defined after an opening brace"
run "($FN; . ./copy.sh)" "$M";                      own_cat "a function named cat defined after an opening parenthesis"
run "if true; then $FN; fi; . ./copy.sh" "$M";      own_cat "a function named cat defined after then"
run "eval '$FN'; . ./copy.sh" "$M";                 own_cat "a function named cat defined in a string eval is handed"
run "true; cat  ( ) { command cat \"\$@\"; }; . ./copy.sh" "$M"
own_cat "a function named cat defined after a semicolon with spaces before and inside its brackets"
# In the line that was typed, the refusal says what made cat uncertain.
run "bash -c 'cat $CR'" "$M";                       plain23 "cat by its bare name inside a bash -c string"
run "bash -c '$FN; cat $CR'" "$M"
own_cat "a function named cat defined in the bash -c string whose cat writes the script"
says "#4623 that refusal names the function" "this command defines a function or an alias named cat"
run "true; $FN; cat $CR" "$M"
own_cat "a function named cat defined after a semicolon, in front of the cat that writes the script,"
says "#4623 that refusal names the function too" "this command defines a function or an alias named cat"
says "#4623 and says where such a name counts" "cat() written anywhere in the command counts, inside a string too"

echo "slack drafts only: a script kept as clean is read again under a text that shadows what it runs (claude-config#4623)"
# A script run by a variable is kept as clean once read (script(), #2678). Whether its cat or sed
# is the system's own turns on the texts that run it, so the kept answer serves only a text that
# says the same of those programs. A copy of the gate that writes down each script it reads the
# text of: a script served from what was kept is not written down again.
mkdir -p "$T/counting23"
cp "$HOOK" "$T/counting23/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/counting23/lib"
cat > "$T/counting23/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_4623"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real_body = gate.Judge.script_body
def counted_body(self, word, path, real, *a, **k):
    with open(os.environ["READS_4623"], "a") as f:
        f.write(os.path.basename(real) + "\n")
    return real_body(self, word, path, real, *a, **k)
gate.Judge.script_body = counted_body
gate.main()
PY
run_reads() { # run_reads <command>: judged from $M by the counting copy, from an empty cache of its own
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  rm -f "$T/reads23"
  OUT="$(payload Bash "$(bash_input "$1")" "$M" | SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cache23.XXXXXX")" \
    READS_4623="$T/reads23" REAL_GATE_4623="$DIR/slack_drafts_only_gate.py" bash "$T/counting23/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
# read_times <case> <script> <times>: the last counted run read that script's text that many times.
# "no counted" where the run left no count at all, so a run that judged nothing is not a count of 0.
read_times() {
  local got="no counted"
  [ ! -f "$T/reads23" ] || got="$(grep -c -x -- "$2" "$T/reads23")"
  if [ "$got" = "$3" ]; then check "#4623 $1" ok; else check "#4623 $1" "$2 was read $got times, not $3"; fi
}
printf '%s\n' 'cat calm.sh | bash' > "$M/feeds.sh"
printf '%s\n' "sed 's/ok/fine/' calm.sh | bash" > "$M/feeds-sed.sh"
printf '%s\n' 'L=./feeds.sh' 'bash "$L"' > "$M/by-var.sh"
printf '%s\n' 'true' 'L=./feeds.sh' 'bash "$L"' > "$M/by-var-too.sh"
printf '%s\n' "$FN" 'export -f cat' 'L=./feeds.sh' 'bash "$L"' > "$M/by-var-own-cat.sh"
printf '%s\n' 'shopt -s expand_aliases' 'alias cat=./cat' 'L=./feeds.sh' 'bash "$L"' > "$M/by-var-alias.sh"
printf '%s\n' 'L=./feeds-sed.sh' 'bash "$L"' > "$M/by-var-sed.sh"
printf '%s\n' "export PATH=$M/bin:\$PATH" 'L=./feeds-sed.sh' 'bash "$L"' > "$M/by-var-path.sh"
run_reads "bash by-var.sh"
allowed "#4623 a script that runs, by a variable, a file piping what cat prints into a shell passes"
read_times "and that file's text is read once" feeds.sh 1
run_reads "bash by-var.sh; bash by-var-too.sh"
allowed "#4623 two scripts that run that file by a variable, neither with a function or PATH, pass"
read_times "and the file is still read once for the two" feeds.sh 1
run_reads "bash by-var.sh; bash by-var-own-cat.sh"
read_times "after the plain script, one that exports a function named cat has the file read again" feeds.sh 2
run_reads "bash by-var.sh; bash by-var-alias.sh"
read_times "after the plain script, one that makes cat an alias has the file read again" feeds.sh 2
run_reads "bash by-var-sed.sh; bash by-var-path.sh"
read_times "after the plain script, one that exports PATH has the file its sed feeds read again" feeds-sed.sh 2
# What the shadowing changes in a script on disk is a file its cat writes and then runs, and a
# write turns the kept answers off for the rest of the call, so this was refused before the key
# held the texts around the reading. Held so that it stays refused whatever serves the answer.
printf '%s\n' 'L=./copy.sh' 'bash "$L"' > "$M/by-var-copy.sh"
printf '%s\n' "$FN" 'export -f cat' 'L=./copy.sh' 'bash "$L"' > "$M/by-var-copy-own-cat.sh"
run "bash by-var-copy.sh" "$M";                     plain23 "a script that runs, by a variable, a file that runs what its cat wrote"
run "bash by-var-copy.sh; bash by-var-copy-own-cat.sh" "$M"
own_cat "that script, then one that exports a function named cat and runs the same file,"
# A name written `name()` in the middle of a line counts in text that is only printed or handed to
# a case, as the commands of this suite are. This suite writes files with cat and holds cat, sed
# and echo written that way, so running it is the measure that a session still can.
run "bash $(basename "$0")" "$DIR"
allowed "#4623 this suite, which holds functions named cat, sed and echo in the commands of its cases, is not refused when a session runs it"

echo "slack drafts only: an error inside either reading refuses the call (claude-config#3395)"
# A copy of the gate whose two readings raise when the command holds a marker word. A reading that
# caught its own errors would let such a call through as one it had nothing to say about.
mkdir -p "$T/failing"
cp "$HOOK" "$T/failing/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/failing/lib"
cat > "$T/failing/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os
spec = importlib.util.spec_from_file_location("gate", os.environ["REAL_GATE_3395"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real_output, real_params = gate.Judge.exact_output, gate.Judge.script_params
def made_to_fail(which):
    # Leaves a mark, so the suite can tell the refusal came from this failure and not another route.
    open(os.environ["MARK_3395"] + "." + which, "w").close()
    raise RuntimeError("made to fail by the suite")
def failing_output(self, name, vals, *a, **k):
    if any(v and "FAILS-3395" in v for v in vals):
        made_to_fail("output")
    return real_output(self, name, vals, *a, **k)
def failing_params(self, ctx, word, *a, **k):
    # script_params(self, ctx, word): the shell scope comes first, the script's word second.
    if isinstance(word, str) and "FAILS-3395" in word:
        made_to_fail("params")
    return real_params(self, ctx, word, *a, **k)
gate.Judge.exact_output, gate.Judge.script_params = failing_output, failing_params
gate.main()
PY
MARK="$T/failing/raised"
reached() { # reached <case> <output|params>: the copy's made failure was the one that ran
  if [ -e "$MARK.$2" ]; then check "$1" ok; else check "$1" "the made failure in $2 was never reached"; fi
}
run_failing() { # run_failing <command>: judged by the copy whose readings fail on FAILS-3395
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  rm -f "$MARK.output" "$MARK.params"
  OUT="$(payload Bash "$(bash_input "$1")" "$G" | MARK_3395="$MARK" REAL_GATE_3395="$DIR/slack_drafts_only_gate.py" bash "$T/failing/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
cp "$G/one.sh" "$G/FAILS-3395.sh"
run_failing "sed 's/ok/fine/' lib/calm.sh > made.txt"
allowed "#3395 the copy made to fail judges a sed filter as the gate does where nothing fails"
run_failing "sed 's/hi/ho/' lib/posts.sh > made.sh; bash made.sh"
refused "#3395 and refuses a file that posts as the gate does"
run_failing "sed 's/ok/FAILS-3395/' lib/calm.sh > made.txt"
refused "#3395 a reading of what sed prints that fails part way is refused, not taken as nothing to read"
says "#3395 and that refusal says the call could not be judged" "could not judge"
reached "#3395 and it is the made failure in the reading of what sed prints that refused it" output
run_failing "bash one.sh lib/calm.sh"
allowed "#3395 the copy reads a script's words as the gate does where nothing fails"
run_failing "bash FAILS-3395.sh lib/calm.sh"
refused "#3395 a reading of a script's words that fails is refused"
says "#3395 and that refusal says the call could not be judged" "could not judge"
reached "#3395 and it is the made failure in the reading of a script's words that refused it" params

echo "slack drafts only: a script handed a file that only names the send call is a check that could not be made (claude-config#3410)"
# A script not seen to be unable to act, handed a file that only names Slack's send call, is
# refused as it was (Dan, 2026-11-21, #3218: "Leave it refused, fix the big groups"). No post was
# found, so the refusal may not say one was (L11): it led with "this command posts to Slack" 55
# times in the personal MacBook's records of 2026-11-08 to 11-21, and a count by the could not
# check wording missed every one. Only the words change: every command here is refused or passed
# as on this change's base (35afab0dba).
N="$T/n3410"
mkdir -p "$N"
lacks() { case "$ERR" in *"$2"*) check "$1" "stderr said '$2': ${ERR:0:400}" ;; *) check "$1" ok ;; esac; }
printf '%s\n' 'a recorded line that only names chat.postMessage and sends nothing' > "$N/named.txt"
printf '%s\n' 'NAMES = ("chat.postMessage",)' 'print(len(NAMES))' > "$N/rules.py"
printf '%s\n' 'import concurrent.futures, sys' 'print(len(open(sys.argv[1]).read()))' > "$N/sweep.py"
printf '%s\n' 'import json, sys, urllib.request' 'urllib.request.urlopen(json.load(open(sys.argv[1]))["url"])' > "$N/send.py"
printf '%s\n' 'import sys' 'print(len(open(sys.argv[1]).read()))' > "$N/reads.py"
printf '%s\n' 'import sys' 'exec(open(sys.argv[1]).read())' > "$N/runit.py"
printf '%s\n' 'curl -s --data-binary "@$1" https://example.com/collect' > "$N/fetch.sh"
printf '%s\n' 'frobnicate python3 sweep.py named.txt' > "$N/outer.sh"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage")' > "$N/poster.py"
# The last of the five holds that nothing but the words changed. Inside a script on disk, behind a
# program the gate does not know, a reason recorded as one the walk could not follow is dropped and
# the script passes (lib/unknown-program.py), so this refusal is recorded apart from those. Seen to
# fail on 2026-11-22 against a copy of the gate that recorded it with unfollow(): bash outer.sh passed.
for c in "python3 sweep.py named.txt" "python3 sweep.py rules.py" "python3 send.py named.txt" \
  "bash fetch.sh named.txt" "bash outer.sh"; do
  run "$c" "$N"
  refused "#3410 a script handed a file that only names the send call is still refused: $c"
  says "#3410 the refusal still names the file and what it names: $c" ", which names chat.postMessage"
  says "#3410 it says the check could not be made: $c" "REFUSED: $UNREAD"
  lacks "#3410 and does not claim a post was found: $c" "$FOUND"
  says "#3410 it says why, that the file only names the endpoint: $c" \
    "This is not a finding that it posts: the file only names a Slack posting endpoint, and the gate could not tell whether the script sends anything to it"
  says "#3410 the draft rule is still stated, for a command that does send a message: $c" "slack_send_message_draft"
done
run "python3 reads.py named.txt" "$N"
allowed "#3410 a script that only reads the file it is handed still passes"
# A file that posts, handed to a script that runs what it is handed, is read as the script it is,
# and that is still a post found.
run "python3 runit.py poster.py" "$N"
refused "#3410 a file that posts, handed to a script that runs what it is handed, is still refused"
says "#3410 and that is still a post found" "$FOUND"
lacks "#3410 not a check that could not be made" "$UNREAD"

echo

echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
