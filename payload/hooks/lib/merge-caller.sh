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
#                                  the file is not as committed at HEAD, or what the system
#                                  holds about the process does not bear its command line out
#                             MC_WHY says why for 2 and 3, in words that follow "because".
#                             Only 0 is the tool's own call, and a caller treats every other
#                             answer as a call the tool did not make.
#   mc_helper_caller FILE     FILE is the merge-when-ready.sh installed beside the asking gate
#                             (claude-config#5099). The same answers, read the same way, except
#                             that the file is compared with no commit: the installed hooks are
#                             a copy, and a process running a copy elsewhere is not running FILE.
#
# This answers ONLY who is calling. A gate that asks it lifts the rule about the route for the
# tool's own call and nothing else: whether the pull request is green, level with its base,
# reviewed and pinned to the commit that was judged is every gate's own question still.
#
# A COMMAND LINE IS NOT TAKEN AT ITS WORD. It is what a process was handed, and a process can be
# handed anything: a first word that is itself the whole of the tool's command line (bash's
# exec -a), or an interpreter's name over another program. So a process is RUNNING the file only
# when all of these hold, the last three read from the system and not from the process:
#   - Its first word, read by itself so that a space inside it is not taken for the end of it,
#     names an interpreter (MT_INTERPRETERS, by the name of its program, in any case and with a
#     version after it, since macOS runs python3 as .../MacOS/Python and a virtualenv as
#     python3.12), and the word after it is no option. Some options make an interpreter run
#     other text and take the file as a mere word (bash -c, python -c and -m), so none is read
#     past.
#   - Every way of reading the words after it as a path that exists is a path to that same
#     file. The table writes the words with nothing around them, so `./x tools/t.py` is one
#     path under a folder named `x tools` or a script `./x` handed a word, and which cannot be
#     told: when both exist the process does not count. A relative path is read against the
#     folder the process is in. The file is matched as a file (-ef), so a copy of it under any
#     name or in any other folder is another file, and a path that reaches it through a link is
#     the same one.
#   - The program the process is, is an interpreter too (or dash, which is what sh is on Debian
#     and Ubuntu). This is judged by the NAME of the program's file only, as the first word is
#     (see below for what that leaves open).
#   - It holds the file open, when it is a shell: a shell reads its script as it goes and keeps
#     it open until the end, and has not opened it yet while a start file such as BASH_ENV
#     runs. Python reads its script whole and closes it before the first line runs, so there is
#     nothing of the kind to read for it (MC_READS_WHOLE).
#
# WHAT THIS DOES NOT SEE, each of which takes somebody building it on purpose:
#   - The folder a process was STARTED in. A relative path is read against where the process is
#     now, so a script of the tool's relative name started in another folder, which then moves
#     into this checkout before calling gh, reads as this checkout's tool. What is compared with
#     the commit is the checkout's file, and that other script's text is never read.
#   - What the interpreter was told through its environment or its start files, where that
#     leaves its command line the tool's: a sitecustomize or PYTHONINSPECT for Python, and for
#     a shell a start file that also opens the tool's file itself. A shell running the committed
#     tool, and holding it open, also runs whatever an exported function says (an environment
#     value named BASH_FUNC_gh%%, which bash runs in place of gh) or SHELLOPTS=xtrace with a PS4
#     that holds a command substitution, and neither needs a start file.
#   - What program a process is, beyond its file's name. A program is an interpreter here when
#     its file is NAMED as one: the last part of its path, in any case, with everything from the
#     first digit or dot left off, so python3, Python and python.anything all read as Python. A
#     copy of a program that is no interpreter, saved under such a name, passes this check, and
#     one named python or python3 also skips the open file check. macOS kills a copy of one of
#     its own programs in /usr/bin or /bin when it starts, so /usr/bin/find cannot be run that
#     way there, but a copy of a program from Homebrew can. Telling an interpreter by where its
#     file is or what it holds was not done: the interpreters a tool is run by include ones
#     under folders the user owns (Homebrew, a virtualenv, a CI runner's Python), so a check
#     that trusted only folders the user cannot write would refuse them, and one that trusted
#     those folders would trust the copy too.
#   - The other files the tool loads, which are never compared with the commit: a Python tool
#     finds a module in its own folder before any other, and a shell tool may source a helper.
#   - Which programs the tool's own words reach. PATH decides what `gh`, `jq` or `git` is when
#     the tool calls one by name, and whatever the tool starts is the tool's call.
#   - A process that writes over its own command line in memory, which the system's list is read
#     from. A shell cannot, and a shell must hold the file open besides.
#   - A change to the file after the process read it and before this reads it.
# The process table is read with ps and what the system holds about a process with lsof, each by
# its full path (or from /proc), so a program of either name earlier on PATH is not asked. git is
# run the same way, from a folder only root can write: on macOS the Command Line Tools' own git,
# never /usr/bin/git, which is a stub that picks the real git through a developer folder the
# caller's environment can name (DEVELOPER_DIR, TOOLCHAINS and others), a lookup cache in the
# user's own temporary folder, and by default Xcode in /Applications, which an admin can write.
# Where that git is missing the answer is 2, never a git found some other way.

# The interpreters that read a script whole and close it before running it, so that no open file
# says which script they run. Every other interpreter must hold its script open.
MC_READS_WHOLE="python python3"
# The programs an interpreter's name can stand in front of.
MC_SH_BODIES="dash"
# As many words of a command line as are tried as the end of a script's path.
MC_MOST_WORDS=256
# The git the comparison with the commit is made by, on macOS and elsewhere.
MC_GIT_DARWIN="/Library/Developer/CommandLineTools/usr/bin/git"
MC_GIT_OTHER="/usr/bin/git"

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

# The first word of a process's command line, as it was handed over. The table's line cannot
# show where it ends: it joins the words with spaces, and a first word can hold spaces.
mc__arg0() {  # $1 = a process id ; prints it, or returns 1
  local word="" ps
  if [ -r "/proc/$1/cmdline" ]; then
    IFS= read -r -d '' word < "/proc/$1/cmdline" || [ -n "$word" ] || return 1
  else
    for ps in /bin/ps /usr/bin/ps; do
      [ -x "$ps" ] || continue
      word="$("$ps" -ww -o comm= -p "$1" 2>/dev/null)"
      break
    done
  fi
  [ -n "$word" ] || return 1
  printf '%s' "$word"
}

# What the system holds about a process, which nothing the process was handed can set: the
# folder it is in (MC_P_CWD), the program it is (MC_P_EXE) and the files it holds open
# (MC_P_OPEN, each a path that reaches the open file). Returns 1 when they cannot be read.
mc__look() {  # $1 = a process id
  local out line fd="" name
  MC_P_CWD=""; MC_P_EXE=""; MC_P_OPEN=()
  if [ -d "/proc/$1" ]; then
    MC_P_CWD="$(readlink "/proc/$1/cwd" 2>/dev/null)"
    MC_P_EXE="$(readlink "/proc/$1/exe" 2>/dev/null)"
    for name in "/proc/$1/fd"/*; do
      [ -e "$name" ] && MC_P_OPEN+=("$name")
    done
  elif [ -x /usr/sbin/lsof ]; then
    # One file a pair of lines: f and what it is to the process (cwd, txt for the program and
    # what it has mapped, a number for an open file), then n and its path. The program is the
    # first txt.
    out="$(/usr/sbin/lsof -p "$1" -F fn 2>/dev/null)"
    while IFS= read -r line; do
      case "$line" in
        f*) fd="${line#f}" ;;
        n*)
          name="${line#n}"
          case "$fd" in
            cwd) MC_P_CWD="$name" ;;
            txt) [ -n "$MC_P_EXE" ] || MC_P_EXE="$name" ;;
            ''|*[!0-9]*) ;;
            *) MC_P_OPEN+=("$name") ;;
          esac ;;
      esac
    done <<MC_LSOF
$out
MC_LSOF
  fi
  [ -n "$MC_P_CWD" ] && [ -d "$MC_P_CWD" ] && [ -n "$MC_P_EXE" ] || return 1
  return 0
}

# The processes above the one given, nearest first, as "<id><tab><command line>". Returns 1
# when the table cannot be read, 3 when it does not hold that process, and 4 when it names one
# process twice: a line written inside a command line would stand as another process's.
mc__ancestors() {  # $1 = a process id
  local table
  table="$(mc__ps)" || return 1
  [ -n "$table" ] || return 1
  printf '%s\n' "$table" | awk -v start="$1" '
    !/^[ \t]*[0-9]+[ \t]+[0-9]+([ \t]|$)/ { next }
    {
      if ($1 in parent) twice = 1
      line = $0; sub(/^[ \t]*[0-9]+[ \t]+[0-9]+[ \t]*/, "", line); parent[$1] = $2; said[$1] = line
    }
    END {
      if (twice) exit 4
      if (!(start in parent)) exit 3
      p = parent[start]
      for (n = 0; n < 64 && p + 0 > 1 && (p in parent); n++) { printf "%s\t%s\n", p, said[p]; p = parent[p] }
    }'
}

# Is this program's name in the list? Its last path component, in lower case, as it is or with
# a version after it left off.
mc__in() {  # $1 = a list of names, $2 = a program, by name or path
  local name="${2##*/}"
  name="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"
  case " $1 " in *" $name "*) return 0 ;; esac
  name="${name%%[0-9.]*}"
  [ -n "$name" ] || return 1
  case " $1 " in *" $name "*) return 0 ;; esac
  return 1
}
mc__interpreter() { mc__in "$MT_INTERPRETERS" "$1"; }

# What one process is to the tool's file:
#   0 running it, 1 nothing, 2 it could not be read, 3 naming it and not borne out.
# MC_RUNS_WHY says which for 2 and 3.
mc__runs() {  # $1 = the process id, $2 = its command line, $3 = the tool's file, $4 = the tool's path in its repository
  local pid="$1" cmd="$2" tool="$3" path="$4" base="${3##*/}" arg0 rest rem word more p f n is other held
  local -a words=()
  MC_RUNS_WHY=""
  # Nothing more is read about a process whose line does not hold the tool's name at all.
  case "$cmd" in *"$base"*) ;; *) return 1 ;; esac
  arg0="$(mc__arg0 "$pid")" || arg0=""
  if [ -z "$arg0" ]; then
    MC_RUNS_WHY="process $pid names a file called $base, and its command line could not be read again (ps or /proc) to tell where its first word ends"
    return 2
  fi
  case "$cmd" in
    "$arg0") return 1 ;;
    "$arg0 "*) rest="${cmd#"$arg0 "}" ;;
    *)
      MC_RUNS_WHY="process $pid names a file called $base, and its command line changed while it was being read"
      return 2 ;;
  esac
  mc__interpreter "$arg0" || return 1
  mc__look "$pid" || {
    MC_RUNS_WHY="process $pid names a file called $base, and the folder it is in, the program it is and the files it holds open could not be read (lsof or /proc), so whether it is running $path could not be told"
    return 2
  }
  case "$rest" in
    -*)
      read -r -a words <<MC_WORDS
$rest
MC_WORDS
      for word in ${words[@]+"${words[@]}"}; do
        case "$word" in "$base"|*/"$base") ;; *) continue ;; esac
        case "$word" in /*) f="$word" ;; *) f="$MC_P_CWD/$word" ;; esac
        [ "$f" -ef "$tool" ] || continue
        MC_RUNS_WHY="process $pid names $path behind an option of its interpreter, and only an interpreter handed the file as its first word is read as running it, since an option can make the file a mere word of another command"
        return 3
      done
      return 1 ;;
  esac
  # Each place a space stands may be the end of the script's path or a space inside it.
  n=0; is=0; other=""; p=""; rem="$rest"
  while :; do
    case "$rem" in
      *" "*) word="${rem%% *}"; rem="${rem#* }"; more=1 ;;
      *) word="$rem"; more=0 ;;
    esac
    if [ "$n" -eq 0 ]; then p="$word"; else p="$p $word"; fi
    n=$((n + 1))
    case "$p" in /*) f="$p" ;; *) f="$MC_P_CWD/$p" ;; esac
    if [ -e "$f" ]; then
      if [ "$f" -ef "$tool" ]; then is=1; elif [ -z "$other" ]; then other="$p"; fi
    fi
    [ "$more" -eq 1 ] || break
    if [ "$n" -ge "$MC_MOST_WORDS" ]; then
      MC_RUNS_WHY="process $pid names a file called $base, and its command line has more than $MC_MOST_WORDS words, which is as many as are read"
      return 2
    fi
  done
  [ "$is" -eq 1 ] || return 1
  if [ -n "$other" ]; then
    MC_RUNS_WHY="process $pid names $path, and its words can also be read as running another file ($other): a command line is listed with nothing around its words, so which file it runs could not be told"
    return 3
  fi
  if ! mc__interpreter "$MC_P_EXE" && ! mc__in "$MC_SH_BODIES" "$MC_P_EXE"; then
    MC_RUNS_WHY="process $pid names $path and calls itself ${arg0##*/}, and the program it is, $MC_P_EXE, is no interpreter"
    return 3
  fi
  if ! mc__in "$MC_READS_WHOLE" "$MC_P_EXE"; then
    held=0
    for f in ${MC_P_OPEN[@]+"${MC_P_OPEN[@]}"}; do
      if [ "$f" -ef "$tool" ]; then held=1; break; fi
    done
    if [ "$held" -eq 0 ]; then
      MC_RUNS_WHY="process $pid names $path and does not hold that file open, which a shell does for as long as it runs a script, so something else is running under the tool's command line"
      return 3
    fi
  fi
  return 0
}

# git, asked about DIR's own repository whatever the caller's environment points git at or
# configures it with. Config the repository's own files hold is still read, so a caller who can
# write them can still set what git does: the comparison below hashes with --no-filters for that.
# The git is the one at a fixed path (MC_GIT_DARWIN or MC_GIT_OTHER), and the variables that would
# have it load other code are cleared too.
mc__git() {  # $1 = DIR, the rest = git's words
  local dir="$1" v; shift
  [ -n "${MC_GIT_BIN:-}" ] || return 127
  (
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
          GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_NAMESPACE GIT_EXEC_PATH \
          GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM \
          DEVELOPER_DIR TOOLCHAINS EXTERNAL_TOOLCHAINS_DIR SDKROOT PLATFORM_NAME \
          XCODE_DEVELOPER_USR_PATH XCODE_OVERRIDING_SDKS_DIRECTORY xcrun_db \
          LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT
    for v in ${!GIT_CONFIG_KEY_*} ${!GIT_CONFIG_VALUE_*} ${!DYLD_*}; do unset "$v"; done
    export GIT_CONFIG_NOSYSTEM=1
    exec "$MC_GIT_BIN" -C "$dir" "$@"
  )
}

# Sets MC_GIT_BIN to the git at the fixed path for this system, or returns 1 with none.
mc__find_git() {
  local want
  MC_GIT_BIN=""
  case "$(/usr/bin/uname -s 2>/dev/null)" in
    Darwin) want="$MC_GIT_DARWIN" ;;
    '') return 1 ;;
    *) want="$MC_GIT_OTHER" ;;
  esac
  [ -f "$want" ] && [ -x "$want" ] || return 1
  MC_GIT_BIN="$want"
}

# Which process this one descends from is running FILE, named PATH in what is said. Answers as
# mc_tool_caller does before it compares the file with a commit, with MC_FOUND the process id on 0.
mc__runner_of() {  # $1 = FILE, $2 = PATH
  local tool="$1" path="$2" list pid cmd rc named="" unread=""
  MC_WHY=""; MC_FOUND=""
  if [ -z "${MT_INTERPRETERS:-}" ]; then
    MC_WHY="lib/merge-target.sh, which names the interpreters a merge tool is run by, is not loaded"
    return 2
  fi
  [ -f "$tool" ] || return 1
  list="$(mc__ancestors "$$")"; rc=$?
  case "$rc" in
    0) ;;
    4)
      MC_WHY="the list of processes names one process twice, so which line is that process's own could not be told"
      return 2 ;;
    *)
      MC_WHY="the processes this call came through could not be listed (ps gave no table, or the table does not hold this process)"
      return 2 ;;
  esac
  # Each line is split in bash, never by read, which drops a backslash and joins the fields of a
  # line that ends in one.
  while IFS= read -r cmd; do
    pid="${cmd%%$'\t'*}"; cmd="${cmd#*$'\t'}"
    [ -n "$pid" ] || continue
    mc__runs "$pid" "$cmd" "$tool" "$path"; rc=$?
    case "$rc" in
      0) MC_FOUND="$pid"; return 0 ;;
      2) [ -n "$unread" ] || unread="$MC_RUNS_WHY" ;;
      3) [ -n "$named" ] || named="$MC_RUNS_WHY" ;;
    esac
  done <<MC_LIST
$list
MC_LIST
  if [ -n "$named" ]; then MC_WHY="$named"; return 3; fi
  if [ -n "$unread" ]; then MC_WHY="$unread"; return 2; fi
  return 1
}

# The helper's own call (claude-config#5099): 0 when a process this one descends from is running
# FILE, the merge-when-ready.sh installed beside the gate that asks, and otherwise as mc_tool_caller.
# The installed hooks are a copy and no commit, so there is nothing to compare the file with.
mc_helper_caller() {  # $1 = FILE
  mc__runner_of "$1" "${1##*/}"
}

mc_tool_caller() {  # $1 = DIR, $2 = PATH
  local dir="$1" path="$2" rc found want have
  mc__runner_of "$1/$2" "$2"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  found="$MC_FOUND"
  mc__find_git || {
    MC_WHY="process $found is running $path, and no git was found at $MC_GIT_DARWIN (macOS, the Command Line Tools) or $MC_GIT_OTHER (elsewhere) to compare the file with the commit, and a git from anywhere else is not used"
    return 2
  }
  mc__git "$dir" rev-parse -q --verify HEAD >/dev/null 2>&1 || {
    MC_WHY="process $found is running $path, and no commit could be read in $dir to compare the file with"
    return 2
  }
  want="$(mc__git "$dir" rev-parse -q --verify "HEAD:./$path" 2>/dev/null)" || want=""
  if [ -z "$want" ]; then
    MC_WHY="process $found is running $path, and the commit at HEAD holds no such file, so what ran is nothing the repository committed"
    return 3
  fi
  # A clean filter or a line ending setting would hash the file as git would store it, which a
  # filter can make the committed blob whatever the file holds. The bytes on disk are what ran.
  have="$(mc__git "$dir" hash-object --no-filters -- "$path" 2>/dev/null)" || have=""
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
