#!/usr/bin/env bash
# Tests for lib/pid-lock.sh: the lock several processes take in turn, and the one reading of a pid
# that every lock, claim and watcher check here shares (claude-config#3601).
#
# kill -0 exits 1 for a process this shell may not signal exactly as for one that has gone, so its
# exit code alone settles nothing: another account's process, and any process under a sandbox that
# refuses signals, is running and answers 1. A process has gone only when kill -0 says "No such
# process". Every other failure is "could not tell", which never takes a lock.
#
# Every lock here is a throwaway file in this suite's own folder. No wait is real: each take is
# asked with a deadline of 0 seconds, which is one look and an answer (L524), and asked twice, as
# the rerun claim asks, because a takeover of a holder that has gone spends the first look. Each
# take runs in a subshell, so what it leaves set is its own; its pid file is this suite's.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/pid-lock.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
want(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "wanted '$2', got '$3'"; fi; }

[ -f "$LIB" ] || { echo "FAIL: no lib at $LIB"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
# shellcheck source=lib/pid-lock.sh
. "$LIB"

# What the EXIT trap removes must be a folder made for this suite, never nothing, the folder this
# suite was started from, the root, the home folder or the temporary folder itself: refuse to run
# instead. test-lock-suites-scratch-guard.sh runs this suite against each of those answers.
FIX="$(mktemp -d "${TMPDIR:-/tmp}/pid-lock.XXXXXXXX")" || FIX=""
_tmp="${TMPDIR:-/tmp}"
case "${FIX%/}" in
  ''|.|/|"${HOME%/}"|"${_tmp%/}") echo "test-pid-lock: refusing to run: throwaway directory came back as '$FIX'." >&2; exit 2 ;;
esac
FIX="$(cd "$FIX" && pwd -P)" || exit 2
LIVE=""
trap 'for _p in $LIVE; do kill -9 "$_p" 2>/dev/null; done; rm -rf "$FIX"' EXIT

# A pid that has certainly gone: a child that ended and was reaped.
perl -e 'exit 0' & DEAD=$!; wait "$DEAD"
# A process this shell may signal, which is running for the whole suite and is bounded by its own
# sleep. Started by a subshell that ends at once, so it is never this script's child.
( sleep 120 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$FIX/live.pid" ) </dev/null >/dev/null 2>&1
ALIVE="$(cat "$FIX/live.pid")"; LIVE="$LIVE $ALIVE"
NOSIGNAL='(version 1)(allow default)(deny signal)'

state_of(){ local rc=0; pid_running "$1" 2>/dev/null || rc=$?; printf %s "$rc"; }
take(){ # take <lock> -> "<rc> <what the lock holds> <PID_LOCK_UNREAD>"
  local rc=0
  take_pid_lock "$1" 0 2>/dev/null || take_pid_lock "$1" 0 2>/dev/null || rc=$?
  printf "%s %s %s" "$rc" "$(cat "$1" 2>/dev/null)" "${PID_LOCK_UNREAD:-}"
}

echo "pid lock: the three answers of one reading"
want "a running process this shell may signal is running" 0 "$(state_of "$ALIVE")"
want "a pid that has gone is gone" 1 "$(state_of "$DEAD")"
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED a process this shell may not signal: this account may signal pid 1, so none could be found"
else
  want "a running process this shell may not signal is could not tell, never gone" 2 "$(state_of 1)"
fi

echo "pid lock: a holder that could not be read keeps its lock"
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED a lock held by a process this shell may not signal: this account may signal pid 1"
else
  # Pid 1 is running on every machine and belongs to another account: a live holder this shell may
  # not signal, whose kill -0 fails as a gone holder's does (claude-config#3601).
  printf '1\n' > "$FIX/other.lock"
  want "a lock whose live holder may not be signalled is not taken, and the take says whose it could not read" \
    "1 1 1" "$(take "$FIX/other.lock")"
  [ ! -e "$FIX/other.lock.break" ] && check "and no break lock is left behind" ok || check "and no break lock is left behind" "it is there"
  # The takeover is the second place the same reading was made, asked of it alone.
  printf '1\n' > "$FIX/other.lock"
  ( break_stale_pid_lock "$FIX/other.lock" 1 ) 2>/dev/null
  want "a takeover asked of a holder that may not be signalled removes nothing" 1 "$(cat "$FIX/other.lock" 2>/dev/null)"
  # The words a caller appends to its refusal, naming the probe and saying it is not the same as gone.
  said="$(PID_LOCK_UNREAD=1; pid_lock_unread_sentence 2>/dev/null)"
  case "$said" in
    *"process 1"*"kill -0 1"*"not the same as"*) check "and the sentence a refusal carries names the process, the probe, and that it is not gone" ok ;;
    *) check "and the sentence a refusal carries names the process, the probe, and that it is not gone" "got '$said'" ;;
  esac
fi
# The real thing rather than a stand in, where this Mac has it: a sandbox that refuses every signal,
# where even this account's own live holder cannot be signalled.
printf '%s\n' "$ALIVE" > "$FIX/sandboxed.lock"
printf '%s\n' "$DEAD" > "$FIX/sandboxed-dead.lock"
if [ "$(sandbox-exec -p "$NOSIGNAL" /bin/bash -c 'kill -0 "$1" 2>/dev/null && echo signalled || echo refused' _ "$ALIVE" 2>/dev/null)" = refused ]; then
  got="$(sandbox-exec -p "$NOSIGNAL" /bin/bash -c '. "$1"; rc=0; take_pid_lock "$2" 0 || take_pid_lock "$2" 0 || rc=$?; printf "%s %s" "$rc" "$(cat "$2" 2>/dev/null)"' _ "$LIB" "$FIX/sandboxed.lock" 2>/dev/null)"
  want "under a sandbox that refuses signals, a live holder's lock is not taken" "1 $ALIVE" "$got"
  # The recovery the safe side keeps: a holder that HAS gone is still said to be gone there, so its
  # lock is still taken over.
  got="$(sandbox-exec -p "$NOSIGNAL" /bin/bash -c '. "$1"; rc=0; take_pid_lock "$2" 0 || take_pid_lock "$2" 0 || rc=$?; printf "%s" "$rc"' _ "$LIB" "$FIX/sandboxed-dead.lock" 2>/dev/null)"
  want "and under the same sandbox a holder that has gone still has its lock taken over" 0 "$got"
else
  echo "SUITE-PART-UNMEASURED a lock under a sandbox that refuses signals: sandbox-exec is not here, or could not start, or did not refuse the signal"
fi

echo "pid lock: what is settled stays settled"
printf '%s\n' "$DEAD" > "$FIX/dead.lock"
want "a lock whose holder has gone is taken over, with nothing said of an unread holder" "0 $$ " "$(take "$FIX/dead.lock")"
printf '%s\n' "$ALIVE" > "$FIX/alive.lock"
want "a lock whose holder is running is left alone, with nothing said of an unread holder" "1 $ALIVE " "$(take "$FIX/alive.lock")"
printf '\n' > "$FIX/empty.lock"
want "a lock with no pid in it is never broken on a guess" "1  " "$(take "$FIX/empty.lock")"

echo "pid lock: the look a person is sent to before removing a kept lock"
# The step is followed by a person, so it has to be safe where ps is cut short or cannot run: a
# command line cut before the program's name reads as some other program, and a ps that could not
# start prints nothing about a holder that is running.
step="$(pid_lock_look_step 77 claude-sync 'remove the thing' 2>/dev/null || true)"
case "$step" in
  *'ps -ww -o command= -p 77 '*'names no claude-sync, remove the thing'*) check "the step gives the command that prints the whole command line, what to look for, and what to do then" ok ;;
  *) check "the step gives the command that prints the whole command line, what to look for, and what to do then" "got '$step'" ;;
esac
case "$step" in
  *'an error or nothing'*'could not look'*'leave the lock'*) check "and it says an error or an empty answer means ps could not look, so the lock stays" ok ;;
  *) check "and it says an error or an empty answer means ps could not look, so the lock stays" "got '$step'" ;;
esac
# What a step says to remove: the lock is a file and a takeover's leftover is a folder, which a
# plain rm refuses, so each is named with the command that removes it, quoted where the shell needs it.
want "the words that remove a lock name rm for the file and rmdir for the takeover's folder" \
  "remove it with  rm /a/lock  and, if /a/lock.break is there, remove that folder with  rmdir /a/lock.break" \
  "$(pid_lock_remove_words /a/lock 2>/dev/null || true)"
want "and a path the shell would split is quoted in both commands" \
  "remove it with  rm /a\\ b/lock  and, if /a\\ b/lock.break is there, remove that folder with  rmdir /a\\ b/lock.break" \
  "$(pid_lock_remove_words '/a b/lock' 2>/dev/null || true)"
mkdir -p "$FIX/rm words"; printf '1\n' > "$FIX/rm words/lock"; mkdir "$FIX/rm words/lock.break"
( eval "$(pid_lock_remove_words "$FIX/rm words/lock" 2>/dev/null | sed -e 's/^remove it with  //' -e 's/  and, if .* is there, remove that folder with  / \&\& /')" ) >/dev/null 2>&1
[ ! -e "$FIX/rm words/lock" ] && [ ! -e "$FIX/rm words/lock.break" ] \
  && check "and the two commands, run as printed, remove the file and the folder" ok \
  || check "and the two commands, run as printed, remove the file and the folder" "left: $(ls -a "$FIX/rm words" 2>&1 | tr '\n' ' ')"
# The command the step names, measured: at a width that cuts the plain form, it prints the whole line.
long="$FIX/a-folder-with-a-long-name-so-the-command-line-is-wider-than-the-window/claude-sync-standin"
mkdir -p "$(dirname "$long")"; ln -s "$(command -v sleep)" "$long"
( "$long" 120 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$FIX/long.pid" ) </dev/null >/dev/null 2>&1
LONG_PID="$(cat "$FIX/long.pid")"; LIVE="$LIVE $LONG_PID"
# ps cuts a line only when it writes to a terminal, so each form is run on one that is 40 columns wide.
on_terminal(){   # on_terminal <columns> <command...> -> what the command printed there
  python3 -I -c '
import fcntl, os, pty, struct, sys, termios
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack("HHHH", 24, int(sys.argv[1]), 0, 0))
    os.environ.pop("COLUMNS", None)
    os.execvp(sys.argv[2], sys.argv[2:])
said = b""
while True:
    try:
        piece = os.read(fd, 4096)
    except OSError:
        break
    if not piece:
        break
    said += piece
os.waitpid(pid, 0)
sys.stdout.write(said.decode("utf-8", "replace").replace("\r", ""))
' "$@" 2>/dev/null
}
cut_line="$(on_terminal 40 ps -o command= -p "$LONG_PID" || true)"
whole_line="$(on_terminal 40 ps -ww -o command= -p "$LONG_PID" || true)"
case "$cut_line" in
  ''|*claude-sync-standin*) echo "SUITE-PART-UNMEASURED whether the step's command prints a whole line where the plain one is cut: no terminal could be made here, or this ps did not cut a line at 40 columns (it printed '$cut_line')" ;;
  *) case "$whole_line" in
       *claude-sync-standin*) check "at a width that cuts the plain ps before the program's name, the step's command prints the whole line" ok ;;
       *) check "at a width that cuts the plain ps before the program's name, the step's command prints the whole line" "got '$whole_line'" ;;
     esac ;;
esac
# And where ps cannot run at all it says nothing of a holder that is running, which is the answer
# the step tells its reader to take as no answer.
if [ "$(sandbox-exec -p "$NOSIGNAL" /bin/bash -c 'kill -0 "$1" 2>/dev/null && echo signalled || echo refused' _ "$ALIVE" 2>/dev/null)" = refused ]; then
  boxed_rc=0
  boxed="$(sandbox-exec -p "$NOSIGNAL" /bin/bash -c 'ps -ww -o command= -p "$1" 2>/dev/null' _ "$ALIVE" 2>/dev/null)" || boxed_rc=$?
  if [ -z "$boxed" ] && [ "$boxed_rc" -ne 0 ]; then
    check "under a sandbox that refuses signals the step's command fails and names nothing for a holder that is running" ok
  else
    echo "SUITE-PART-UNMEASURED what the step's command says under a sandbox that refuses signals: ps answered there (exit $boxed_rc)"
  fi
else
  echo "SUITE-PART-UNMEASURED what the step's command says under a sandbox that refuses signals: sandbox-exec is not here, or could not start, or did not refuse the signal"
fi

echo "pid lock: one reading of a pid, in one place (L370)"
# The three answer reading has one home, this library. A copy of it in claude-sync or in
# lib/sync-clone.sh could drift from it, so neither may define one.
# The checkout this copy sits in (lib/checkout-root.sh, #1567); the installed copy is in none.
PL_CHECKOUT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -n "$PL_CHECKOUT" ] && [ -f "$PL_CHECKOUT/claude-sync" ]; then
  n="$(cat "$PL_CHECKOUT/claude-sync" "$DIR/lib/sync-clone.sh" | grep -c -E '^(pid_running|process_read|sc_pid_running)\(\)')"
  want "neither claude-sync nor lib/sync-clone.sh defines a pid reading of its own" 0 "$n"
  # claude-sync carries the look step's sentence a second time, for a run that finds this library
  # missing, and a copy that drifted would hand out an older step there.
  look_words="$(grep -m1 -F "printf 'run  ps -ww -o command= -p %s " "$LIB" || true)"
  remove_words="$(grep -m1 -F "printf 'remove it with  rm %q " "$LIB" || true)"
  [ -n "$look_words" ] && grep -q -F -- "$look_words" "$PL_CHECKOUT/claude-sync" \
    && [ -n "$remove_words" ] && grep -q -F -- "$remove_words" "$PL_CHECKOUT/claude-sync" \
    && check "and the look step claude-sync says without this library is this library's sentence, word for word" ok \
    || check "and the look step claude-sync says without this library is this library's sentence, word for word" "the library's line: '$look_words'"
else
  echo "SUITE-PART-UNMEASURED whether claude-sync keeps a pid reading of its own: this copy of the hooks is in no checkout of the repository"
fi

echo "pid lock: one look at an empty lock, in one place (L370)"
# Whether a lock is an empty file is asked in ONE look, and two callers act on the answer: the push
# gate's words and claude-sync's takeover of its record lock. A look of its own in either could be
# written as two, between which a lock changes hands, so both ask this library.
: > "$FIX/look-empty"; printf '7\n' > "$FIX/look-held"; mkdir "$FIX/look-folder"; ln -s "$FIX/look-empty" "$FIX/look-link"
got=""
for f in empty held missing folder link; do
  if ( pid_lock_is_empty_file "$FIX/look-$f" ) 2>/dev/null; then got="$got $f=yes"; else got="$got $f=no"; fi
done
want "only a regular file of no bytes is an empty lock: not one holding a number, a missing one, a folder, or a link to an empty file" \
  " empty=yes held=no missing=no folder=no link=no" "$got"
rm -rf "$FIX/look-empty" "$FIX/look-held" "$FIX/look-folder" "$FIX/look-link"
looks(){ grep -c -E -- 'find .*-size 0c' "$1" || true; }
want "this library holds the look once" 1 "$(looks "$LIB")"
[ "$(looks "$DIR/scanners-before-push.sh")" = 0 ] && grep -q -F 'pid_lock_is_empty_file "$1"' "$DIR/scanners-before-push.sh" \
  && check "and the push gate asks this library, with no look of its own" ok \
  || check "and the push gate asks this library, with no look of its own" "looks in the gate: $(looks "$DIR/scanners-before-push.sh"); its calls: $(grep -c 'pid_lock_is_empty_file' "$DIR/scanners-before-push.sh" || true)"
if [ -n "$PL_CHECKOUT" ] && [ -f "$PL_CHECKOUT/claude-sync" ]; then
  [ "$(looks "$PL_CHECKOUT/claude-sync")" = 0 ] && [ "$(grep -c -F 'pid_lock_is_empty_file "$HOOK_RECORD_LOCK"' "$PL_CHECKOUT/claude-sync" || true)" = 2 ] \
    && check "and claude-sync's takeover asks this library at both of its looks, with no look of its own" ok \
    || check "and claude-sync's takeover asks this library at both of its looks, with no look of its own" "looks in claude-sync: $(looks "$PL_CHECKOUT/claude-sync"); its calls: $(grep -c 'pid_lock_is_empty_file' "$PL_CHECKOUT/claude-sync" || true)"
else
  echo "SUITE-PART-UNMEASURED whether claude-sync keeps a look at an empty lock of its own: this copy of the hooks is in no checkout of the repository"
fi
grep -q -E '^pid_running\(\)' "$LIB" && grep -q -E '^process_read\(\)' "$LIB" \
  && check "and lib/pid-lock.sh holds the one reading" ok || check "and lib/pid-lock.sh holds the one reading" "it does not define pid_running and process_read"

echo "pid lock: a command to copy is followed by a space and words, or ends its line"
# A person copies the command out of a refusal, so a full stop or a comma straight after it, or the
# next sentence one space on, goes into the shell with it. These files mark a command to copy with
# two spaces before it, or a colon and a space. The rows read the commands and the kinds of path
# named in CP_CMD and CP_ARG, and nothing beyond them: a command in brackets is not read.
step="$(pid_lock_look_step 77 claude-sync "$(pid_lock_remove_words /a/lock 2>/dev/null)" 2>/dev/null || true)"
case "$step" in
  *'rmdir /a/lock.break  '[a-z]*) check "the look step follows a remove command in its last slot with two spaces and words" ok ;;
  *) check "the look step follows a remove command in its last slot with two spaces and words" "got '$step'" ;;
esac
want "and puts no full stop, comma or new sentence straight after either remove command" 0 \
  "$(printf '%s\n' "$step" | grep -c -E -- '(rm|rmdir) /a/lock(\.break)?([.,]( |$)| [A-Z])' || true)"
CP_CMD='(  |: )(rm|rm -r|rmdir|cat|kill|ls -l|ps -ww -o command= -p) '
CP_ARG='(%[qsd]|@PID@|\$\{?[A-Za-z_]+\}?|\$\(printf '"'"'%q'"'"' "\$[A-Za-z_]+"\))(\.break)?'
# A command whose path is followed by a full stop or a comma, or by one space and a capital letter.
cp_bad_after(){ grep -n -E -- "${CP_CMD}${CP_ARG}([.,]([ \"']|\$)| [A-Z])" "$1" || true; }
# The remove words end on a command, so what a caller writes straight after them is read too.
cp_bad_use(){ grep -n -E -- 'pid_lock_remove_words "[^"]*"\)([.,]| [A-Z])' "$1" || true; }
# Words that end on a command and are handed to a caller to place, apart from the remove words.
cp_ends_on(){ grep -n -E -- "${CP_CMD}${CP_ARG}'" "$1" | grep -v -F 'remove it with  rm %q  and, if %q.break is there' || true; }
cp_files="$LIB $DIR/lib/disk-remove.sh $DIR/scanners-before-push.sh"
[ -z "$PL_CHECKOUT" ] || [ ! -f "$PL_CHECKOUT/claude-sync" ] || cp_files="$cp_files $PL_CHECKOUT/claude-sync"
cp_found=""
for f in $cp_files; do
  [ -f "$f" ] || { cp_found="$cp_found ${f##*/}: not there to read;"; continue; }
  hit="$(cp_bad_after "$f")$(cp_bad_use "$f")"
  [ -z "$hit" ] || cp_found="$cp_found ${f##*/}: $hit;"
done
want "no refusal in the lock library, disk-remove, the push gate or claude-sync writes a full stop, a comma or a new sentence straight after a command to copy" "" "$cp_found"
# The scan above is only as good as its pattern, so it is shown a line of each kind it must refuse.
printf '%s\n' "printf 'remove it with  rm %q. Then' \"\$1\"" "printf 'with  rmdir %q.break, so' \"\$1\"" \
  "echo \"end it with: kill \$PID Then\"" "die \"\$(pid_lock_remove_words \"\$lock\").\"" > "$FIX/cp-planted"
want "(control) the scan refuses each of four planted lines" 4 "$( { cp_bad_after "$FIX/cp-planted"; cp_bad_use "$FIX/cp-planted"; } | grep -c . || true)"
rm -f "$FIX/cp-planted"
if [ -n "$PL_CHECKOUT" ] && [ -f "$PL_CHECKOUT/claude-sync" ]; then
  # claude-sync's callers put a full stop after the words they are handed, so no words of its own
  # may end on a command. The remove words do, and the scan above reads what follows each use.
  want "and in claude-sync no words handed to a caller end on a command to copy, apart from the remove words" "" "$(cp_ends_on "$PL_CHECKOUT/claude-sync")"
else
  echo "SUITE-PART-UNMEASURED whether claude-sync's words end on a command to copy: this copy of the hooks is in no checkout of the repository"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
