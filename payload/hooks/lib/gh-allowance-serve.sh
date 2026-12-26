#!/usr/bin/env bash
# gh-allowance-serve.sh DIR: the one helper gh_allowance.py starts for the life of a Python process,
# answering every call it sends, each one as a command of its own would (claude-config#4977).
# Starting bash and reading gh-allowance.sh costs more than most of a call, so the Python twin pays
# it once. The allowance rules are gh-allowance.sh's alone: this file only carries requests to
# gha_checkpoint_command and the answers back.
#
# It is a file of its own, never part of gh-allowance.sh, because it sets environment variables the
# caller names: a shell reader that sources gh-allowance.sh must not carry that, or nothing reading
# the reader could tell what any variable holds after it.
#
# Each request runs in a subshell of the helper, which starts from the helper's state as
# gh-allowance-checkpoint.sh left it, takes the caller's environment and folder, and runs gha_checkpoint_command.
#
# The helper is started with its requests on standard input, its answers on standard output, and
# the Python process's own standard input as its standard error, since those are the descriptors a
# caller can place without naming a number at run time; it moves each where it belongs and writes
# the shell's own errors to DIR/helper.log. Why it stopped, when it stops on a request it refuses,
# goes to DIR/helper.said, which it leaves for the twin to read and remove; the log holds notices
# of calls killed by a timeout too, so it is removed with the folder.
#
# A request comes as fields each ended by a NUL:
#   call ID STDIN CWD N NAME... N NAME=VALUE... N WORD...
#     STDIN is inherit (the Python process's own), null, or fifo (DIR/ID.in); CWD the folder to
#     run in. The names are unset and the pairs exported, which turns the helper's environment into
#     the caller's. Its output and errors go down the fifos DIR/ID.out and DIR/ID.err, which the
#     caller has opened, so no answer is ever put in a file; what gha_checkpoint_command returned is written
#     to DIR/ID.rc.
#   reap PID   waits for that call to end.
# The answers are lines on standard output: "ID pid PID" once the call is started, "ID go" once it
# has opened its pipes, "ID cwd" when it could not go into CWD, and "pPID reaped N" with wait's
# status. A call killed by a signal leaves no ID.rc, and wait's status says which signal.
#
# Job control puts each call in a process group of its own, so the twin's timeout ends gh with it,
# and a GH_ALLOWANCE_KILL_AT kill ends that call and never the helper. When the Python process ends
# its requests end, and any call still going is killed, since nobody will read its answer.

# shellcheck source=gh-allowance-checkpoint.sh
. "${BASH_SOURCE[0]%/*}/gh-allowance-checkpoint.sh" || exit 70

# A field is read into GHA__F and a list into GHA__LIST, and the caller copies each where it goes.
gha__serve_field(){ IFS= read -r -d '' -u 3 GHA__F; }
gha__serve_list(){   # a count, then that many fields, into GHA__LIST
  local n i=0
  GHA__LIST=()
  gha__serve_field || return 1
  n="$GHA__F"
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  while [ "$i" -lt "$n" ]; do
    gha__serve_field || return 1
    GHA__LIST[$i]="$GHA__F"
    i=$(( i + 1 ))
  done
}
gha__serve_call(){   # the rest of a call request, into GHA__ID, GHA__IN, GHA__CWD and the lists
  gha__serve_field || return 1; GHA__ID="$GHA__F"
  case "$GHA__ID" in ''|*[!0-9]*) return 1 ;; esac
  gha__serve_field || return 1; GHA__IN="$GHA__F"
  gha__serve_field || return 1; GHA__CWD="$GHA__F"
  gha__serve_list || return 1; GHA__UNSET=("${GHA__LIST[@]}")
  gha__serve_list || return 1; GHA__SET=("${GHA__LIST[@]}")
  gha__serve_list || return 1; GHA__ARGS=("${GHA__LIST[@]}")
}
gha__serve_one(){
  exec 3<&-
  case "$GHA__IN" in
    null) exec </dev/null ;;
    fifo) exec <"$GHA__DIR/$GHA__ID.in" ;;
  esac
  exec >"$GHA__DIR/$GHA__ID.out" 2>"$GHA__DIR/$GHA__ID.err"
  for GHA__V in "${GHA__UNSET[@]}"; do unset -v "$GHA__V" 2>/dev/null; done
  # IFS from the environment is never the shell's, as in a bash just started.
  for GHA__V in "${GHA__SET[@]}"; do
    case "$GHA__V" in IFS=*) ;; *) export "$GHA__V" 2>/dev/null ;; esac
  done
  if [ -n "$GHA__CWD" ] && ! cd -- "$GHA__CWD" 2>/dev/null; then
    printf '%s cwd\n' "$GHA__ID" >&4
    return 0
  fi
  # A temporary file's name carries GHA__SELF in place of $$, which every call served here shares
  # while several may run at once.
  GHA__SELF="$$.$GHA__ID"; GHA__SERVED=1
  printf '%s go\n' "$GHA__ID" >&4
  # Let go of the answers' pipe, so it ends with the helper, whatever a call still holds.
  exec 4>&-
  gha_checkpoint_command "${GHA__ARGS[@]}"
  printf '%s\n' "$?" > "$GHA__DIR/$GHA__ID.rc"
}
gha__serve_said(){   # WHAT
  printf 'gh-allowance: serve %s, so it stops.\n' "$1" >> "$GHA__DIR/helper.said"
}
gha__serve(){   # DIR
  local kind p
  [ -d "${1:-}" ] || { echo "gh-allowance: serve takes the folder its calls' pipes are made in, and '${1:-}' is not one." >&2; return 64; }
  GHA__DIR="$1"
  exec 3<&0 0<&2 4>&1 1>/dev/null 2>>"$GHA__DIR/helper.log"
  set -m
  while gha__serve_field; do
    kind="$GHA__F"
    case "$kind" in
      call)
        gha__serve_call || { gha__serve_said "was sent a call it could not read whole"; break; }
        gha__serve_one &
        printf '%s pid %s\n' "$GHA__ID" "$!" >&4 ;;
      reap)
        gha__serve_field || break
        p="$GHA__F"
        case "$p" in ''|*[!0-9]*) gha__serve_said "was asked to reap '$p', which is not a process id"; break ;; esac
        wait "$p"
        printf 'p%s reaped %s\n' "$p" "$?" >&4 ;;
      *) gha__serve_said "was sent '$kind', which is not a request"; break ;;
    esac
  done
  for p in $(jobs -p); do kill -KILL -- "-$p" 2>/dev/null; done
  wait
  rm -f -- "$GHA__DIR"/*.out "$GHA__DIR"/*.err "$GHA__DIR"/*.in "$GHA__DIR"/*.rc "$GHA__DIR/helper.log"
  # Left in place when helper.said is there, for the twin to remove once it has read it.
  rmdir -- "$GHA__DIR" 2>/dev/null
  return 0
}

gha__serve "${1:-}"
exit $?
