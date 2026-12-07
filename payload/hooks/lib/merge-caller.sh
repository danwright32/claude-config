#!/usr/bin/env bash
# merge-caller.sh: who made a merge call (claude-config#4610). Source it, after
# lib/merge-target.sh, whose MT_INTERPRETERS it reads.
#
# A repository that carries its own commit pinned merge tool (a `pinned` row of MT_MERGE_TOOLS)
# must merge through it, and the tool merges by calling gh itself. The guard on gh hands that
# call to the merge gates as the command a session would have typed (lib/merge-gates.sh), so a
# gate holding a rule about which ROUTE a merge takes cannot tell the tool's own call from a
# typed one by the command's words: they are the same words. It is told apart here, by the
# processes the call came through. Nothing a caller says about itself is read: no word of the
# command and no variable of the environment, since a session or a program can set either.
#
#   mc_tool_caller DIR PATH   DIR is the folder the merge runs in, which carries the tool at the
#                             repository relative PATH. Returns
#                               0  a process this one descends from is running DIR/PATH, and
#                                  that file is the one the commit at HEAD holds
#                               1  no process this one descends from is running that file
#                               2  the processes, or the commit, could not be read
#                               3  one is running or naming that file and it does not count:
#                                  the file is not as committed at HEAD, or the process names
#                                  it behind an option of its interpreter
#                             MC_WHY says why for 2 and 3, in words that follow "because".
#                             Only 0 is the tool's own call, and a caller treats every other
#                             answer as a call the tool did not make.
#
# This answers ONLY who is calling. A gate that asks it lifts the rule about the route for the
# tool's own call and nothing else: whether the pull request is green, level with its base,
# reviewed and pinned to the commit that was judged is every gate's own question still.
#
# A process is RUNNING the file when its command line is an interpreter (MT_INTERPRETERS, by the
# name of its program, in any case and with a version after it, since macOS runs python3 as
# .../MacOS/Python and a virtualenv as python3.12) whose first word after its own name is a path
# to that same file. A relative path is read against the folder the process is in. The file is
# matched as a file (-ef), so a copy of it under any name or in any other folder is another
# file, and a path that reaches it through a link is the same one.
#
# WHAT THIS DOES NOT SEE, each of which takes somebody building it on purpose:
#   - The folder a process was STARTED in. A relative path is read against where the process is
#     now, so a script of the tool's relative name started in another folder, which then moves
#     into this checkout before calling gh, reads as this checkout's tool. What is compared with
#     the commit is the checkout's file, and that other script's text is never read.
#   - What the interpreter was told through its environment or its start files (BASH_ENV, a
#     sitecustomize), which can run other commands inside a process whose command line is the
#     tool's.
#   - A change to the file after the process read it and before this reads it.
# The process table is read with ps by its full path and a process's folder with lsof by its
# full path (or /proc), so a program of either name earlier on PATH is not asked.

# Every process, one a line: its id, its parent's id and its command line.
mc__ps() {
  local ps
  for ps in /bin/ps /usr/bin/ps; do
    [ -x "$ps" ] || continue
    "$ps" -A -ww -o pid=,ppid=,command= 2>/dev/null
    return
  done
  return 127
}

# The folder a process is in. Prints nothing and returns 1 when it cannot be read.
mc__cwd() {  # $1 = a process id
  local d="" out line
  if [ -d "/proc/$1" ]; then
    d="$(readlink "/proc/$1/cwd" 2>/dev/null)"
  elif [ -x /usr/sbin/lsof ]; then
    out="$(/usr/sbin/lsof -a -d cwd -p "$1" -Fn 2>/dev/null)"
    while IFS= read -r line; do
      case "$line" in n*) d="${line#n}"; break ;; esac
    done <<MC_LSOF
$out
MC_LSOF
  fi
  [ -n "$d" ] && [ -d "$d" ] || return 1
  printf '%s' "$d"
}

# The processes above the one given, nearest first, as "<id><tab><command line>". Returns 1
# when the table cannot be read or does not hold that process.
mc__ancestors() {  # $1 = a process id
  local table
  table="$(mc__ps)" || return 1
  [ -n "$table" ] || return 1
  printf '%s\n' "$table" | awk -v start="$1" '
    { line = $0; sub(/^[ \t]*[0-9]+[ \t]+[0-9]+[ \t]+/, "", line); parent[$1] = $2; said[$1] = line }
    END {
      if (!(start in parent)) exit 3
      p = parent[start]
      for (n = 0; n < 64 && p + 0 > 1 && (p in parent); n++) { printf "%s\t%s\n", p, said[p]; p = parent[p] }
    }'
}

# Is this program's name an interpreter's? Its last path component, in lower case, with a
# version after it left off.
mc__interpreter() {  # $1 = the first word of a command line
  local name="${1##*/}"
  name="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"
  case " $MT_INTERPRETERS " in *" $name "*) return 0 ;; esac
  name="${name%%[0-9.]*}"
  [ -n "$name" ] || return 1
  case " $MT_INTERPRETERS " in *" $name "*) return 0 ;; esac
  return 1
}

# Does this path, as a process wrote it, name the tool's file?
#   0 it does, 1 it does not, 2 it is relative and the process's folder could not be read.
mc__same_file() {  # $1 = the process id, $2 = a path as written, $3 = the tool's file
  local cwd
  case "$2" in
    /*) [ "$2" -ef "$3" ] && return 0; return 1 ;;
  esac
  cwd="$(mc__cwd "$1")" || return 2
  [ "$cwd/$2" -ef "$3" ] && return 0
  return 1
}

# What one process is to the tool's file:
#   0 running it, 1 nothing, 2 its folder could not be read, 3 naming it behind an option.
mc__runs() {  # $1 = the process id, $2 = its command line, $3 = the tool's file
  local cmd="$2" tool="$3" base="${3##*/}" first rest cand word rc
  local -a words=()
  first="${cmd%% *}"
  [ "$first" != "$cmd" ] || return 1
  rest="${cmd#* }"
  mc__interpreter "$first" || return 1
  case "$rest" in
    -*)
      # An option stands where the script would. Some options make an interpreter run other
      # text and take the file as a mere word (bash -c, python -c and -m), so none is read
      # past: the process is only said to name the file, when one of its words does.
      read -r -a words <<MC_WORDS
$rest
MC_WORDS
      for word in ${words[@]+"${words[@]}"}; do
        case "$word" in "$base"|*/"$base") ;; *) continue ;; esac
        mc__same_file "$1" "$word" "$tool" && return 3
      done
      return 1 ;;
  esac
  # The script's path runs to the first place the tool's own name ends a word, so a folder
  # named with a space is read whole.
  case "$rest" in
    *"$base "*) cand="${rest%%"$base "*}$base" ;;
    *) cand="$rest" ;;
  esac
  case "$cand" in "$base"|*/"$base") ;; *) return 1 ;; esac
  mc__same_file "$1" "$cand" "$tool"; rc=$?
  return "$rc"
}

# git, asked about DIR's own repository whatever the caller's environment points git at.
mc__git() {  # $1 = DIR, the rest = git's words
  local dir="$1"; shift
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY \
      -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_COMMON_DIR -u GIT_NAMESPACE \
      git -C "$dir" "$@"
}

mc_tool_caller() {  # $1 = DIR, $2 = PATH
  local dir="$1" path="$2" tool="$1/$2" list pid cmd rc found="" named="" unread="" want have
  MC_WHY=""
  if [ -z "${MT_INTERPRETERS:-}" ]; then
    MC_WHY="lib/merge-target.sh, which names the interpreters a merge tool is run by, is not loaded"
    return 2
  fi
  [ -f "$tool" ] || return 1
  list="$(mc__ancestors "$$")" || {
    MC_WHY="the processes this call came through could not be listed (ps gave no table, or the table does not hold this process)"
    return 2
  }
  # Each line is split in bash, never by read, which drops a backslash and joins the fields of a
  # line that ends in one.
  while IFS= read -r cmd; do
    pid="${cmd%%$'\t'*}"; cmd="${cmd#*$'\t'}"
    [ -n "$pid" ] || continue
    mc__runs "$pid" "$cmd" "$tool"; rc=$?
    case "$rc" in
      0) found="$pid"; break ;;
      2) [ -n "$unread" ] || unread="$pid" ;;
      3) [ -n "$named" ] || named="$pid" ;;
    esac
  done <<MC_LIST
$list
MC_LIST
  if [ -z "$found" ]; then
    if [ -n "$named" ]; then
      MC_WHY="process $named names $path behind an option of its interpreter, and only an interpreter handed the file as its first word is read as running it, since an option can make the file a mere word of another command"
      return 3
    fi
    if [ -n "$unread" ]; then
      MC_WHY="process $unread names a file called ${path##*/} by a relative path, and the folder that process is in could not be read (lsof or /proc), so whether it is $path could not be told"
      return 2
    fi
    return 1
  fi
  mc__git "$dir" rev-parse -q --verify HEAD >/dev/null 2>&1 || {
    MC_WHY="process $found is running $path, and no commit could be read in $dir to compare the file with"
    return 2
  }
  want="$(mc__git "$dir" rev-parse -q --verify "HEAD:./$path" 2>/dev/null)" || want=""
  if [ -z "$want" ]; then
    MC_WHY="process $found is running $path, and the commit at HEAD holds no such file, so what ran is nothing the repository committed"
    return 3
  fi
  have="$(mc__git "$dir" hash-object -- "$path" 2>/dev/null)" || have=""
  if [ -z "$have" ]; then
    MC_WHY="process $found is running $path, and git could not read that file to compare it with the commit at HEAD"
    return 2
  fi
  if [ "$have" != "$want" ]; then
    MC_WHY="process $found is running $path, and that file is not as committed at HEAD: it has been changed since, so what ran is not what the repository committed"
    return 3
  fi
  return 0
}
