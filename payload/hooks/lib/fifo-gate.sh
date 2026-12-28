#!/usr/bin/env bash
#
# fifo-gate.sh: the one way a suite holds a process at a named pipe (claude-config#5000).
#
# A gate is a named pipe one of a suite's processes waits at until another lets it go. Opened the
# plain way it has two faults. An open for reading or for writing waits for the other side with no
# limit, so a side that never comes holds the suite to its deadline. And macOS bash 3.2 does not
# restart an open that a signal interrupts: the redirection fails with "Interrupted system call",
# the command goes on without the pipe, and the process at the other end waits for ever. A child
# ending is such a signal, and under load the child a BASH_ENV file forks can end late enough for
# its signal to land inside the open.
#
# So every open here is read and write (<>), which returns at once on macOS and Linux whether or not
# the other side is there, and every wait is a read of one line bounded by the hang ceiling,
# HANG_S, from lib/hang-wait.sh, which a suite sources before this file. A line put into a pipe that
# nobody has open is lost, so a pipe is held open (fifo_gate_hold) from before anyone can speak into
# it, by the process that reads it or, where that process is the code under test and opens the pipe
# itself, by the coordinating shell on its behalf: the coordinating shell holds the pipe it counts
# arrivals on before it starts the others, and each waiting process holds its own pipe before it
# says it has arrived.
# One reader to a pipe: bash reads a pipe a byte at a time, so two processes reading one pipe split
# its lines between them. A process that only speaks names the path.
#
# A pipe keeps a line only while some process has it open, which for a pipe made here is its keeper
# (below) unless the pipe is unheld. Said by path, the line goes in through a
# write open that does not wait (python3, since bash has no such open), which fails when nobody holds
# the pipe to read, so the say fails naming its step rather than losing the line. Said on a held
# descriptor, the line stays only while the descriptor is held: a shell that says on one and then
# drops it before the reader has the pipe open has lost the line with nothing said, so it keeps the
# descriptor until the reader has read or the exchange is over.
#
# This file is also the one place a suite's pipe is made (claude-config#5036), because the rules
# above reach only what a suite's own shell opens: a program handed the path, a script in another
# file and text run by a child shell open it the plain way. So fifo_gate_make puts a keeper on every
# pipe (lib/fifo-gate-keeper.py), a process that holds the pipe open for reading and writing from
# before the make returns until the hang ceiling has passed since then, or the shell that made the
# pipe has gone. While it holds, no open of the pipe waits, whoever opens it, and a line said into
# it stays until it is read, a reader there yet or not. When it lets go it removes the pipe, so a
# read nothing answered gets end of file and a later open finds no pipe to wait at. One thing
# follows for a reader: a held pipe gives no end of file when a writer closes, only lines, so a
# reader takes a line (read, fifo_gate_wait) and never reads to the end (cat).
#
# A test that needs a plain pipe's waits (an open that holds until the other side comes, an end of
# file when the writer closes) makes it with --unheld. The keeper then leaves the pipe alone until
# the same limit and ends every wait at it there: it opens the pipe itself, which lets each waiting
# open return, and removes it. It keeps a second name for the pipe in a folder of its own
# (claude-config#5053), so a suite that removes an unheld pipe, by hand or with its folder, needs to
# let go of nothing first: the keeper lets every wait there go within a tick of the removal, through
# that name. One exception: where the system names no user temp folder (anything but macOS), the
# keeper's folder is under the temp folder TMPDIR names, so removing that folder removes the second
# name too, and a wait at a pipe inside it is not let go at the removal. Until its limit or its removal, an unheld pipe has both faults this file opens with,
# so each one is named, with its reason, in lib/fifo-gate-exceptions.tsv, and lib/fifo-gate-scan.py
# fails an unheld pipe that list does not name, and any pipe made outside this file that it does
# not name.
#
#   fifo_gate_make [--unheld] <path>...     makes each pipe (one already there is kept) and puts
#                                           a keeper on it, for HANG_S seconds from now
#   fifo_gate_hold <fd> <path> <step>       opens the pipe on fd (3 to 9) in this shell
#   fifo_gate_drop <fd>...                  closes them
#   fifo_gate_wait <path|fd> <step>         reads one line into FIFO_GATE_LINE
#   fifo_gate_say <path|fd> <step> [line]   puts one line (go) into the pipe; never waits
#   fifo_gate_reap <pid> <step>             waits for a child of this shell to end, with the same
#                                           limit, and returns its status
#
# A process let go at a gate runs the code under test, which can itself wait without limit once an
# exchange has gone wrong, so a suite waits for it with fifo_gate_reap, never a bare wait: one still
# running at the limit is stopped with everything it started (lib/kill-tree.sh), and the reap
# returns 124.
#
# A path that is not a pipe is refused rather than opened, since <> would make a plain file there.
# Every failure prints a line starting "fifo gate: " on stderr and returns 1 (a reap, 124). A call
# given a step names it next, "fifo gate: <step>: ..."; fifo_gate_make, which takes none, names the
# pipe it could not make, and a load refused (no hang ceiling, or no lib/whole-number.sh beside
# this file) names what was missing. After a wait or a reap has failed, every later one in the same
# shell gets one second, since the exchange it belongs to is already broken, so a suite with several
# gates in a row fails inside one ceiling rather than one per gate.
# Sourced, never executed. lib/fifo-gate-scan.py, run by test-fifo-gate.sh, fails a suite whose own
# shell opens a pipe it made any other way.

if [ -z "${HANG_S:-}" ]; then
  echo "fifo gate: lib/hang-wait.sh was not sourced before lib/fifo-gate.sh, so no wait would have a ceiling" >&2
  return 1 2>/dev/null || exit 1
fi

FIFO_GATE_FAILED="${FIFO_GATE_FAILED:-}"
_FIFO_GATE_DIR="${BASH_SOURCE[0]%/*}"; [ "$_FIFO_GATE_DIR" != "${BASH_SOURCE[0]}" ] || _FIFO_GATE_DIR=.
{ . "$_FIFO_GATE_DIR/whole-number.sh" && declare -F whole_above_zero >/dev/null; } || {
  echo "fifo gate: lib/whole-number.sh could not be read beside lib/fifo-gate.sh, so no limit could be read" >&2
  return 1 2>/dev/null || exit 1
}

# The limit is HANG_S read as a whole number above zero, else 300. Its capture forks a child, which
# is safe here: no open in this file waits, and a read -t is not cut short by a child's end.
_fifo_gate_limit(){
  FIFO_GATE_LIMIT="$(whole_above_zero "${HANG_S:-}")" || FIFO_GATE_LIMIT=300
  [ -z "$FIFO_GATE_FAILED" ] || FIFO_GATE_LIMIT=1
}

_fifo_gate_fd(){ case "${1:-}" in [3-9]) return 0 ;; esac; return 1; }

_fifo_gate_pipe(){ # <path> <step>
  [ -p "${1:-}" ] && return 0
  echo "fifo gate: $2: '${1:-}' is not a named pipe, so it was not opened" >&2
  return 1
}

# The keeper's limit is the hang ceiling itself, never the second a wait gets once a gate has failed:
# a pipe made then is still used by whatever the suite does next.
fifo_gate_make(){
  local lim rc
  [ "$#" -gt 0 ] || return 0
  lim="$(whole_above_zero "${HANG_S:-}")" || lim=300
  # The words are handed on as they came, --unheld among them where it was given: taking it off
  # here would move this shell's numbered arguments, and a reader of the suites (the Slack drafts
  # gate) is then sure of none of them in any script that sources this file.
  python3 -I "$_FIFO_GATE_DIR/fifo-gate-keeper.py" make "$lim" "$$" "$@"; rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
  esac
  echo "fifo gate: lib/fifo-gate-keeper.py could not be run (exit $rc), so no pipe was made" >&2
  return 1
}

fifo_gate_hold(){
  _fifo_gate_fd "${1:-}" || { echo "fifo gate: ${3:-a gate}: hold takes a descriptor from 3 to 9, not '${1:-}'" >&2; return 1; }
  _fifo_gate_pipe "${2:-}" "${3:-a gate}" || return 1
  # Each descriptor written out, so no command is built from a value, and a reader of the suites
  # (the Slack drafts gate) still knows every variable past this call.
  case "$1" in
    3) exec 3<>"$2" ;; 4) exec 4<>"$2" ;; 5) exec 5<>"$2" ;; 6) exec 6<>"$2" ;;
    7) exec 7<>"$2" ;; 8) exec 8<>"$2" ;; 9) exec 9<>"$2" ;;
  esac || { echo "fifo gate: ${3:-a gate}: could not open '$2'" >&2; return 1; }
}

fifo_gate_drop(){
  local fd
  for fd in "$@"; do
    case "$fd" in
      3) exec 3>&- ;; 4) exec 4>&- ;; 5) exec 5>&- ;; 6) exec 6>&- ;;
      7) exec 7>&- ;; 8) exec 8>&- ;; 9) exec 9>&- ;;
    esac
  done
  return 0
}

fifo_gate_wait(){
  local src="${1:-}" step="${2:-a gate}" line="" lim rc where earlier="$FIFO_GATE_FAILED"
  FIFO_GATE_LINE=""
  _fifo_gate_limit; lim="$FIFO_GATE_LIMIT"
  if _fifo_gate_fd "$src"; then
    where="descriptor $src"
    IFS= read -r -t "$lim" line <&"$src"; rc=$?
  else
    where="'$src'"
    _fifo_gate_pipe "$src" "$step" || return 1
    IFS= read -r -t "$lim" line <> "$src"; rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    if [ -n "$earlier" ]; then
      echo "fifo gate: $step: nothing came through $where within ${lim}s, the wait given once an earlier gate ($earlier) had failed" >&2
    else
      echo "fifo gate: $step: nothing came through $where within ${lim}s, so the side that was to let it go never did" >&2
      FIFO_GATE_FAILED="$step"
    fi
    return 1
  fi
  FIFO_GATE_LINE="$line"
}

fifo_gate_say(){
  local src="${1:-}" step="${2:-a gate}" line="${3-go}"
  if _fifo_gate_fd "$src"; then
    printf '%s\n' "$line" >&"$src" 2>/dev/null && return 0
  else
    _fifo_gate_pipe "$src" "$step" || return 1
    # Exits 3 when nobody holds the pipe to read (ENXIO), 4 when the line did not all go in.
    python3 -I -c '
import errno, os, sys
try:
    fd = os.open(sys.argv[1], os.O_WRONLY | os.O_NONBLOCK)
except OSError as e:
    sys.exit(3 if e.errno == errno.ENXIO else 4)
data = (sys.argv[2] + "\n").encode()
try:
    sys.exit(0 if os.write(fd, data) == len(data) else 4)
except OSError:
    sys.exit(4)
' "$src" "$line" 2>/dev/null
    case $? in
      0) return 0 ;;
      3) echo "fifo gate: $step: nobody holds '$src' open to read, so the line would have been lost" >&2; return 1 ;;
    esac
  fi
  echo "fifo gate: $step: the line could not be put into $src" >&2
  return 1
}

fifo_gate_reap(){
  local pid="${1:-}" step="${2:-a process}" lim earlier="$FIFO_GATE_FAILED"
  case "$pid" in ''|*[!0-9]*) echo "fifo gate: $step: reap takes a process id, not '$pid'" >&2; return 1 ;; esac
  _fifo_gate_limit; lim="$FIFO_GATE_LIMIT"
  if HANG_S="$lim" hang_wait '! kill -0 "$pid" 2>/dev/null'; then
    wait "$pid"
    return $?
  fi
  bash "$_FIFO_GATE_DIR/kill-tree.sh" "$pid" 2>/dev/null
  kill -KILL "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  if [ -n "$earlier" ]; then
    echo "fifo gate: $step: process $pid had not ended within ${lim}s, the wait given once an earlier gate ($earlier) had failed" >&2
  else
    echo "fifo gate: $step: process $pid had not ended within ${lim}s, so it was stopped with everything it started" >&2
    FIFO_GATE_FAILED="$step"
  fi
  return 124
}
