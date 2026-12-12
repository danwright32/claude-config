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
# nobody has open is lost, so a pipe is held open (fifo_gate_hold) by the process that reads it from
# before anyone can speak into it: the coordinating shell holds the pipe it counts arrivals on before
# it starts the others, and each waiting process holds its own pipe before it says it has arrived.
# One reader to a pipe: bash reads a pipe a byte at a time, so two processes reading one pipe split
# its lines between them. A process that only speaks names the path.
#
#   fifo_gate_make <path>...                makes each pipe (one already there is kept)
#   fifo_gate_hold <fd> <path> <step>       opens the pipe on fd (3 to 9) in this shell
#   fifo_gate_drop <fd>...                  closes them
#   fifo_gate_wait <path|fd> <step>         reads one line into FIFO_GATE_LINE
#   fifo_gate_say <path|fd> <step> [line]   puts one line (go) into the pipe; never waits
#
# A path that is not a pipe is refused rather than opened, since <> would make a plain file there.
# Every failure prints "fifo gate: <step>: ..." on stderr and returns 1. After a wait has failed,
# every later wait in the same shell gets one second, since the exchange it belongs to is already
# broken, so a suite with several gates in a row fails inside one ceiling rather than one per gate.
# Sourced, never executed. lib/fifo-gate-scan.py, run by test-fifo-gate.sh, fails a suite whose own
# shell opens a pipe it made any other way.

if [ -z "${HANG_S:-}" ]; then
  echo "fifo gate: lib/hang-wait.sh was not sourced before lib/fifo-gate.sh, so no wait would have a ceiling" >&2
  return 1 2>/dev/null || exit 1
fi

FIFO_GATE_FAILED="${FIFO_GATE_FAILED:-}"

# Sets FIFO_GATE_LIMIT rather than printing it: a command substitution forks a child, and the end of
# a child is the very signal a gate must not meet.
_fifo_gate_limit(){
  FIFO_GATE_LIMIT="${HANG_S:-}"
  case "$FIFO_GATE_LIMIT" in ''|*[!0-9]*|0) FIFO_GATE_LIMIT=300 ;; esac
  [ -z "$FIFO_GATE_FAILED" ] || FIFO_GATE_LIMIT=1
}

_fifo_gate_fd(){ case "${1:-}" in [3-9]) return 0 ;; esac; return 1; }

_fifo_gate_pipe(){ # <path> <step>
  [ -p "${1:-}" ] && return 0
  echo "fifo gate: $2: '${1:-}' is not a named pipe, so it was not opened" >&2
  return 1
}

fifo_gate_make(){
  local p
  for p in "$@"; do
    [ -p "$p" ] && continue
    mkfifo "$p" 2>/dev/null || { echo "fifo gate: could not make the pipe '$p'" >&2; return 1; }
  done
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
    printf '%s\n' "$line" 1<> "$src" 2>/dev/null && return 0
  fi
  echo "fifo gate: $step: the line could not be put into $src" >&2
  return 1
}
