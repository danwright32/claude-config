#!/usr/bin/env bash
#
# merge-target.sh: shared helpers for hooks that gate a pull request merge.
#
# Sourced by the gates. Also runnable, for the one caller that is not bash: see
# the dispatch at the foot of the file. Holds the things every merge gate has to
# work out before it can say anything about a pull request, so they exist once
# rather than once per gate:
#
#   mt_is_pr_merge   is this command actually a merge
#   mt_runs_merge    does it cause one by any route, a repo's own tool included
#   mt__unread_route does it merge by a route no gate can judge: built in a variable,
#                      sent with curl or wget, inside a script file the command runs,
#                      or as a push that lands another branch on the default branch
#                      (#3772); a merge to both questions above, and refused by
#                      mt_api_merge_untold
#   mt_unparsed_refuse
#                    what a merge gate does with a payload it could not read as a
#                      call: refused where its words name a merge, a push or a
#                      script run (#3772)
#   MT_MERGE_TOOLS   the one declaration of those tools, and the helpers
#                      mt_pinned_tool / mt_pinned_how that read it
#   mt_repo_flag     the repository the merge names with --repo, -R or a pull
#                      request link, which gh takes before anything about the
#                      directory
#   mt_searched_repo / mt_searched_why / mt_pr_label
#                    what a gate says about where it looked and what it looked
#                      for, in one vocabulary rather than one per gate
#   mt_repo_dir      which directory the merge will run in, which is not
#                      necessarily the session cwd
#   mt_merge_span_why
#                    whether the command merges more than one pull request, which
#                      every merge gate refuses because it judges one (#1062)
#   mt_merge_each    every merge in the command, for the hooks that act after a
#                      merge rather than gate one (#1082)
#   mt_checkout_dir  the checkout a directory belongs to, which is the part of
#                      that answer a non-merge caller needs too
#   mt_checkout_candidates
#                    the child checkouts under a directory, so a caller that
#                      cannot resolve one can say which it was torn between
#   mt_review_checkout
#                    the checkout the lessons review reads a merge's branch
#                      from, when the merge names a repository its directory
#                      is not a checkout of (#1607)
#   mt_pr_number     the pull request the command names, if it names one
#   lib/merge-read.sh
#                    sourced below, the half that asks GitHub: mt_pr_view,
#                      mt_remote_slug, mt_retry_read, the classes of a failed read
#                      and the record of refused sign ins, and mt_review_allowed.
#                      Its header lists them
#   mt_pinned_tool_remote
#                    the same question as mt_pinned_tool, asked of GitHub
#   lib/merge-caller.sh
#                    not sourced here: whether a merge call was made by the
#                      repository's own pinned tool (mc_tool_caller), for a gate
#                      whose rule is about the route a merge takes (#4610)
#   mt_push_gate_scope
#                    whether the push gate holds a push for the lessons review of
#                      the whole branch, the one answer that gate and the
#                      advisory push review both read (#1007)
#
# Every one of these was learned the hard way by block-red-merge.sh and is
# commented there with the incident that produced it. They are here rather than
# there because a second merge gate copying them would be a second copy that
# drifts, and the drift would be silent: each gate would go on passing its own
# tests while disagreeing with the other about which pull request it is looking
# at.

# Is this command a merge, and which kind.
#
# Two questions, one tokeniser, because they have different answers and both are
# needed:
#
#   mt_is_pr_merge   does a segment run the gh merge command itself
#   mt_runs_merge    does a segment cause a merge by ANY route, including a
#                      repo's own wrapper, which merges internally in a
#                      subprocess no hook can see
#
# The blocking gates ask the first. They must NOT fire on a wrapper:
# block-red-merge.sh TELLS somebody to run the wrapper where a repo has one, so a
# gate that then refused it would name a remedy only that gate forbids, which is
# a refusal nothing can clear (L109). The quiz asks the second, because a quiz
# that only knows the direct form is silently dodged by using the project's own
# recommended merge command.
#
# Both read the LEADING TOKENS of each shell segment, never the whole string. The
# whole string version denied any command that merely TALKED about merging: a
# heredoc, an issue body, a commit message, an echo (L673). Hit twice on
# 2026-09-10 writing issue bodies about merge tooling, and because it is a
# PreToolUse deny the whole command was refused, so the heredoc never ran and the
# failure surfaced one step later as a missing file. This matcher was already
# written correctly in pr-merge-quiz.sh, a hook that only ADVISES, while the
# blocking gates shared the wrong one; it lives here now and that hook calls it,
# so the two cannot drift (claude-config#349).

# The reading of a `cd` in a command lives in lib/push-scope.sh (ps_cd_target), written for the
# push gates and already right about subshells, quoted strings and a cd that does not lead the
# command. This file had a second reader of its own that saw only a LEADING cd, so a merge written
# after an assignment was judged in the session's folder (claude-config#463). One reader, not two
# (L613, L370).
# Its own folder by parameter expansion, never dirname, which under a PATH without it gave the
# caller's folder (claude-config#1104, test-lib-self-locate.sh).
_MT_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MT_LIB" != "${BASH_SOURCE[0]}" ] || _MT_LIB=.
_MT_LIB="$(cd "${_MT_LIB:-/}" && pwd)"
# MT_UNLOADED is the file name of the library that stopped this file loading, for the refusal of the
# gate that sourced it: a gate sees only that this file did not load, and its sentence is true
# whichever library is gone only by saying this name. Empty once this file has loaded, and unset
# where this file itself is what is missing.
MT_UNLOADED=""
# The one test of a whole number above zero, 00 included as zero (claude-config#1948). Missing, this
# file does not load, for the reason below, and every gate sourcing it refuses naming it.
# shellcheck source=whole-number.sh
{ . "$_MT_LIB/whole-number.sh" && declare -F whole_above_zero >/dev/null; } || { MT_UNLOADED=whole-number.sh; return 1; }
# Missing, this file does not load either (claude-config#1900). It carried on before, so every gate
# sourcing it read it as loaded, then found no ps_ function to ask, read no merge, and allowed it.
# shellcheck source=push-scope.sh
{ . "$_MT_LIB/push-scope.sh" && declare -F ps_parse_payload >/dev/null; } || { MT_UNLOADED=push-scope.sh; return 1; }
# The half of the reading that asks GitHub. Missing, this file does not load, as above.
# shellcheck source=merge-read.sh
{ . "$_MT_LIB/merge-read.sh" && declare -F mt_pr_view >/dev/null; } || { MT_UNLOADED=merge-read.sh; return 1; }

# THE ONE DECLARATION of a repo's own merge tool. Every question anybody asks about
# these tools is answered from here.
#
# There used to be two lists. This library decided which COMMANDS count as a merge, and
# block-red-merge.sh decided which REPOS must merge through their own tool, each naming
# the same tools separately and overlapping without being identical. That is how
# claude-config#351 happened: wait_for_checks.py sat in the second list and not the
# first, so the changelog gate enforced nothing in PET, the repo it was built for. A list
# that must mirror another is derived from it, never maintained beside it (L41).
#
# Four fields, pipe separated:
#
#   1  the repo relative PATH whose presence marks a repo as carrying this tool, and
#        whose basename is what the command matcher looks for
#   2  how to INVOKE it, with %s where the pull request number goes, because the refusal
#        quotes this at somebody and a remedy nobody can run is a refusal nothing can
#        clear (L109, L406)
#   3  `pinned` when block-red-merge.sh must INSIST on it, `route` when it merges but
#        makes no commit pin promise. merge-when-green.sh is the second kind: the quiz
#        has to fire on it, and refusing a plain merge in its favour would be demanding
#        a guarantee it does not give. Keeping both facts in one row is the whole point.
#   4  a FLAG the command must carry to count as a merge, or empty for a tool that
#        merges whenever it runs. wait_for_checks.py without --merge only WAITS for the
#        checks, so matching it bare would fire on every look at a pull request.
#
# ORDER IS LOAD BEARING: mt_pinned_tool takes the first pinned tool present, which
# preserves the branch this replaced, where the python tool won over the shell one.
MT_MERGE_TOOLS=(
  "tools/wait_for_checks.py|venv/bin/python tools/wait_for_checks.py %s --merge|pinned|--merge"
  ".github/scripts/merge-pr.sh|npm run merge -- %s|pinned|"
  "scripts/merge-when-green.sh|./scripts/merge-when-green.sh %s|route|"
)

# An interpreter is matched by BASENAME, so a tool run out of a virtualenv
# (venv/bin/python, .venv/bin/python) is the same route as one run by python3.
MT_INTERPRETERS="bash sh zsh python python3"

# True when a command position token RUNS what follows it: a known interpreter, or a shell
# variable expansion ($PY, ${PY}, "$PY"), whose value cannot be known here (claude-config#584).
# PostRoll resolves its python into a variable and runs `$PY tools/wait_for_checks.py N --merge`;
# read as a command, `$PY` matched no tool and three merges walked past the lessons review gate.
# A variable is treated as an interpreter rather than refused: the segment still has to name a
# declared merge tool, with its flag, as the next token, so `$EDITOR notes.txt` stays nothing.
mt_is_interpreter() {  # $1 = a command position token
  local tok="$1"
  case "$tok" in
    '"$'*|'$'[A-Za-z_{]*) return 0 ;;
  esac
  case " $MT_INTERPRETERS " in
    *" ${tok##*/} "*) return 0 ;;
  esac
  return 1
}

mt_declared_tool_paths() {
  local row
  for row in "${MT_MERGE_TOOLS[@]}"; do printf '%s\n' "${row%%|*}"; done
}

# The invocation for one declared path, with the number filled in. `<pr>` rather than an
# empty slot when the number is not known, so the sentence still reads as a command.
mt_pinned_how_for() {  # $1 = a declared path, $2 = pr number or empty
  local row rest how pr="${2:-<pr>}"
  [ -n "$pr" ] || pr="<pr>"
  for row in "${MT_MERGE_TOOLS[@]}"; do
    [ "${row%%|*}" = "$1" ] || continue
    rest="${row#*|}"
    how="${rest%%|*}"
    # shellcheck disable=SC2059
    printf "$how" "$pr"
    return 0
  done
  return 1
}

# The commit pinned tool this directory carries, if any, as its repo relative path.
# Only a `pinned` row counts: a route that merges without pinning is not something to
# refuse a plain merge in favour of.
mt_pinned_tool() {  # $1 = a directory
  local row path kind rest d="${1:-$PWD}"
  for row in "${MT_MERGE_TOOLS[@]}"; do
    path="${row%%|*}"
    rest="${row#*|}"; rest="${rest#*|}"
    kind="${rest%%|*}"
    [ "$kind" = "pinned" ] || continue
    if [ -f "$d/$path" ]; then printf '%s' "$path"; return 0; fi
  done
  return 1
}

mt_pinned_how() {  # $1 = a directory, $2 = pr number or empty
  local path
  path="$(mt_pinned_tool "$1")" || return 1
  mt_pinned_how_for "$path" "${2:-}"
}

# Every command in the command, one per line, from its own command name on: past the reserved words
# that only open or continue a compound command (then, do, else, {, !, time), past leading
# NAME=value assignments, and past `rtk`, which runs the same command (claude-config#1040). This used
# to drop only the assignments and read the first three words of what was left, so `then gh pr`,
# `{ gh pr` and `rtk gh pr` stood where `gh pr merge` should, and a merge inside an if, a loop or a
# brace group, or behind rtk, was no merge to any merge gate.
mt_command_segments() {  # $1 = command
  local line
  while IFS= read -r line; do mt__split_line "$line"; printf '%s\n' "$MT__L_CMD"; done <<MTEOF
$(mt__commands "$1")
MTEOF
}

# A text with each newline made $2 (a space when none is given), into MT__FLAT. By read, never by
# ${text//newline/ }: bash 3.2 starts that pattern at every character of the text, and one command
# holding 17 KB of program in a quoted word took 6.5 seconds of CPU each time it was flattened
# (measured 2026-12-02 on the personal MacBook), which a script's kept lines are several times.
mt__flat() {  # $1 = a text, $2 = what stands for each newline
  local line sep="${2- }" first=1
  MT__FLAT="$1"
  case "$1" in *$'\n'*) ;; *) return 0 ;; esac
  MT__FLAT=""
  while IFS= read -r line; do
    if [ "$first" -eq 1 ]; then MT__FLAT="$line"; first=0; else MT__FLAT+="$sep$line"; fi
  done <<MTFLAT
$1
MTFLAT
}

# Every command as "<its leading assignments, 0x1d between>" 0x1f "<its text as written>" 0x1f "<the
# command from its name on>", one per line (newlines inside a command made spaces), both read by the one reading (ps__read: lib/shell-words.py's command_rest, so the
# reserved words come from the same RESERVED list the push walker uses), past any rtk, env or sudo in front
# (shell-words.py past_runners, #1181), and with `rtk` in front dropped here too.
# With nothing to read the command, the crude cut and the bash assignment split, which can only see
# more commands than are there (L42).
mt__commands() {  # $1 = command
  local rc i end cmd assigns seg text
  ps__read "$1"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      mt__flat "${PS__R_ASSIGNS[$i]}" $'\x1d'; assigns="$MT__FLAT"
      mt__flat "${PS__R_TEXT[$i]}"; text="$MT__FLAT"
      mt__flat "${PS__R_CMD[$i]}"; cmd="$MT__FLAT"
      mt__print_command "$assigns" "$text" "$cmd"
      i=$((i + 1))
    done
    return 0
  fi
  while IFS= read -r seg; do
    mt_split_assignments "$seg"
    mt__flat "${MT_ASSIGNS%$'\n'}" $'\x1d'
    mt__print_command "$MT__FLAT" "$seg" "$MT_REST"
  done <<MTEOF
$(ps__crude_cut "$1")
MTEOF
}

# What to ask a predicate about for one line of mt__commands: the command's text as written, which the
# reading already holds, so the question starts nothing; or, when that text holds a substitution
# (whose own commands are lines of their own), the command from its name on, so a merge inside the
# substitution is not taken for this command's.
mt__own_text() {  # $1 = one line of mt__commands
  mt__split_line "$1"
  case "$MT__L_TEXT" in *'$('*|*'`'*) printf '%s' "$MT__L_CMD" ;; *) printf '%s' "$MT__L_TEXT" ;; esac
}

# One line of mt__commands into MT__L_ASSIGNS, MT__L_TEXT and MT__L_CMD. Split by read, never by a
# pattern removal: `${line##*<sep>}` tries every prefix and took 1.1 s on one 26 KB command
# (measured 2026-10-12), where read takes 0.02.
mt__split_line() {  # $1 = one line of mt__commands
  IFS=$'\x1f' read -r MT__L_ASSIGNS MT__L_TEXT MT__L_CMD <<MTSPLIT
$1
MTSPLIT
}

mt__print_command() {  # $1 = assignments (0x1d between)  $2 = the text  $3 = the command from its name on
  local cmd="$3" first rest
  read -r first rest <<MTRTK
$cmd
MTRTK
  case "$first" in rtk|*/rtk) cmd="$rest" ;; esac
  printf '%s\x1f%s\x1f%s\n' "$1" "$2" "$cmd"
}

# Every simple command the shell would run, one per line, from lib/push-scope.sh's reading
# (ps__read): the ONE reader of a command for both libraries (claude-config#1040). Cut where the
# shell cuts, never inside quotes or substitutions (lessons review of #795: cut inside them,
# `GH_TOKEN=$(gh auth token -u x; true) gh pr merge 7` became two halves, neither a merge, and every
# merge gate stood down), past heredoc bodies and comments, and with a pipe, a subshell or a command
# substitution's commands read as the commands they are.
#
# This file used to read commands with a pair of its own, a bash heredoc stripper and a python cutter,
# beside the push library's reader, and the two disagreed: a merge after a pipe, in a subshell or in a
# substitution was no merge here, so no merge gate judged it. A newline inside one command (a quoted
# string) becomes a space, so each command stays one line. With nothing to read the command, the
# crude cut at every separator both libraries fall back to, which can only over cut (L42).
#
# A caller asking several questions of one command calls ps__read on it in its own shell first, so
# this, which runs in a subshell wherever it is read from, finds the reading already made.
MT_SHELL_WORDS="$_MT_LIB/shell-words.py"
mt_raw_segments() {  # $1 = command
  local rc i end text
  ps__read "$1"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      mt__flat "${PS__R_TEXT[$i]}"
      printf '%s\n' "$MT__FLAT"
      i=$((i + 1))
    done
    return 0
  fi
  ps__crude_cut "$1"
}

# A segment's leading `NAME=value` assignments, read as the shell reads them (lib/shell-words.py
# split): a value runs to the first space with nothing open, so `GH_TOKEN=$(gh auth token -u x) gh
# pr merge` is one assignment and then the merge, and X="$(a "b c")" is one word. Cutting at the
# first space left `auth token -u x) gh pr merge`, whose first word merges nothing, and every merge
# gate stood down on the form a session uses to merge as one of Dan's accounts (lessons review of
# #795). Sets MT_ASSIGNS, one NAME=value per line with one layer of outermost quotes removed, and
# MT_REST, the command that follows. A segment that is assignments only leaves MT_REST empty. A
# segment with no leading assignment is answered without starting python at all.
mt_split_assignments() {  # $1 = one segment
  local s="$1" out
  MT_ASSIGNS=""
  s="${s#"${s%%[![:space:]]*}"}"
  MT_REST="$s"
  [[ "$s" =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]] || return 0
  # The sentinel is printed only when the reader SUCCEEDED, so a crash falls through to the plain
  # reading below rather than answering with an empty command (L42, L490).
  out=""
  command -v python3 >/dev/null 2>&1 && out="$(printf '%s' "$s" | python3 "$MT_SHELL_WORDS" split 2>/dev/null && printf x)"
  if [ "${out%x}" != "$out" ]; then
    out="${out%x}"
    MT_ASSIGNS="${out%%$'\x1f'*}"
    MT_REST="${out#*$'\x1f'}"; MT_REST="${MT_REST#$'\n'}"
    return 0
  fi
  while [[ "$s" =~ ^[A-Za-z_][A-Za-z0-9_]*\+?=[^[:space:]]*[[:space:]]+(.*)$ ]]; do
    s="${BASH_REMATCH[1]}"
  done
  MT_REST="$s"
}

# The lessons review read key (claude-config#788) a command presents to ONE action: the value of a
# PR_REVIEW_READ assignment in front of the segment that action runs in, judged by the predicate
# named in $2 (mt_runs_merge for the merge gate, ps_is_git_push for the push gate, #599). Text in
# an echo, or an assignment in front of some other command, says nothing about this action (L673).
# Prints the key when it is hex, nothing otherwise. One reader for both gates, so the two cannot come
# to disagree about what presenting a key looks like.
mt_presented_read_key() {  # $1 = command, $2 = the predicate the action's segment must satisfy
  local line found rest text
  ps__read "$1" || :
  while IFS= read -r line; do
    mt__split_line "$line"; rest="$MT__L_CMD"; text="$(mt__own_text "$line")"
    found="$(printf '%s\n' "$MT__L_ASSIGNS" | tr '\035' '\n' | awk 'index($0, "PR_REVIEW_READ=") == 1 { v = substr($0, 16) } END { print v }')"
    # Asked of the command's own text, which the reading holds, so no second reading starts.
    if [ -n "$found" ] && [ -n "$rest" ] && "$2" "$text" </dev/null; then
      case "$found" in *[!a-f0-9]*) ;; *) printf '%s' "$found" ;; esac
      return 0
    fi
  done <<MTEOF
$(mt__commands "$1")
MTEOF
  return 0
}

# Does pr-review-push-gate.sh hold this push for the lessons review of the whole branch? The ONE
# answer to that question (claude-config#1007, L261). The gate reads it to decide whether it runs,
# and ai-review-on-push.sh reads it to decide whether its own review would be a second model run
# over a subset of the same diff (L301), so the two cannot come to disagree about which pushes the
# gate covers. Asked in this order, which is the gate's order, so each answer is the one the gate
# acts on:
#   3  not held: SKIP_PR_REVIEW=1 sits on the push (the gate's override)
#   6  not held: the push sends nothing any review could read. MT_PUSH_GATE_WHY says which: every
#      push in the command only deletes, no repository was found, or it has no commit yet
#   4  refused by the gate: the command also commits, so the head it pushes does not exist yet
#   5  refused by the gate: the command names a directory that cannot be used (ps_repo_dir has
#      already said why on stderr)
#   2  not held: it pushes the default branch, which is not a branch to review. It still sends
#      commits, so it is the one "not held" answer that leaves something for another review to read
#   0  held: MT_PUSH_GATE_TOP, MT_PUSH_GATE_HEAD and MT_PUSH_GATE_BRANCH (empty when detached) say
#      what the review reads
#   1  not a push at all
# 2 and 6 were one answer until a delete pushed from the default branch was found to start the
# advisory review of a range the delete never sent (claude-config#1007): the gate stands down on
# both, and only 2 means commits went out.
# The default branch is judged from the checkout as it stands when this is asked, so a caller after
# the push (a PostToolUse hook) reads the state the command left, which differs from the gate's
# only when the same command also switched branch after pushing.
mt_push_gate_scope() {  # $1 = command (segmented reading)  $2 = command (raw reading)  $3 = cwd
  local cmd="$1" raw="$2" cwd="${3:-}" seg text only_deletes=0 repo_dir rd top head
  MT_PUSH_GATE_TOP=""; MT_PUSH_GATE_HEAD=""; MT_PUSH_GATE_BRANCH=""; MT_PUSH_GATE_WHY=""
  ps_is_git_push "$cmd" || return 1
  ps_has_override "$cmd" SKIP_PR_REVIEW && return 3
  ps__read "$raw" || :
  # A push that only deletes a remote branch sends no commits to review. Judged on each PUSH
  # segment's own words, and exempt only when every push in the command deletes: a delete flag
  # anywhere else (another push, an `rm -d`) says nothing about the push beside it (L673, lessons
  # review of #1002).
  while IFS= read -r seg; do
    text="$(mt__own_text "$seg")"; mt__split_line "$seg"; seg="$MT__L_CMD"
    [ -n "$seg" ] && ps_is_git_push "$text" </dev/null || continue
    case " $seg " in
      *" --delete "*|*" -d "*) [ "$only_deletes" -eq 0 ] && only_deletes=1 ;;
      *) only_deletes=2; break ;;
    esac
  done <<MTEOF
$(mt__commands "$raw")
MTEOF
  if [ "$only_deletes" -eq 1 ]; then MT_PUSH_GATE_WHY="the push only deletes, so it sends no commits"; return 6; fi
  # The head a chained commit makes does not exist yet, so no review can have read it, and judging
  # the OLD head would wave the new commit through unread. Asked before the default branch, because
  # a chain can create a branch and commit on it in one go.
  ps_is_git_commit "$cmd" && return 4
  repo_dir="$(ps_repo_dir "$cmd" "$cwd")"; rd=$?
  [ "$rd" -eq 2 ] && return 5
  if [ "$rd" -ne 0 ] || [ -z "$repo_dir" ]; then MT_PUSH_GATE_WHY="no repository was found for it"; return 6; fi
  top="$(git -C "$repo_dir" rev-parse --show-toplevel 2>/dev/null)" \
    || { MT_PUSH_GATE_WHY="$repo_dir is not inside a repository"; return 6; }
  head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)"
  [ -n "$head" ] || { MT_PUSH_GATE_WHY="the repository has no commit yet"; return 6; }
  if ps_on_default_branch "$top"; then MT_PUSH_GATE_WHY="it pushes the default branch"; return 2; fi
  MT_PUSH_GATE_TOP="$top"; MT_PUSH_GATE_HEAD="$head"
  MT_PUSH_GATE_BRANCH="$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null)"
  return 0
}

# True when this ONE segment causes a merge, by any route other than the direct command.
#
# Reads MT_MERGE_TOOLS, so a tool added to the declaration is recognised here with
# nothing to remember. The whole segment is passed rather than its leading tokens,
# because a tool's required flag sits after its arguments.
mt_segment_runs_wrapper() {  # $1 = a cleaned segment
  local seg="$1" first second third rest target row path flag
  # Four variables for three tokens, deliberately: `read` gives the LAST variable
  # everything that is left, so reading three would make `third` the whole remainder
  # and `npm run merge -- 680` would never match `merge` exactly.
  read -r first second third rest <<MTEOF
$seg
MTEOF
  [ -n "$first" ] || return 1

  # The tool is either the command itself, or the argument to an interpreter.
  target="$first"
  mt_is_interpreter "$first" && target="$second"
  [ -n "$target" ] || return 1

  for row in "${MT_MERGE_TOOLS[@]}"; do
    path="${row%%|*}"
    [ "${target##*/}" = "${path##*/}" ] || continue
    flag="${row##*|}"
    [ -n "$flag" ] || return 0
    case " $seg " in
      *" $flag "*|*" $flag") return 0 ;;
    esac
  done

  # `npm run merge`, exactly. This one route cannot be matched from the declaration:
  # what follows `npm run` is a script NAME rather than a path, so no basename of any
  # declared file appears in the command at all. It reaches .github/scripts/merge-pr.sh,
  # which is why that row's invocation is written as the npm form. `merge-ready` only
  # reports, so the match has to be exact rather than a prefix.
  [ "$first" = "npm" ] && [ "$second" = "run" ] && [ "$third" = "merge" ] && return 0
  return 1
}

# The cheap first test every merge question starts with: a command that could merge a pull request at
# all names a merge somewhere in it. Every route does, but not always in lower case (claude-config
# #1181): gh pr merge, a merge tool, the REST merge endpoint and mergePullRequest say "merge",
# enablePullRequestAutoMerge says "Merge", and the merge queue's enqueuePullRequest says neither. The
# gates filter a payload before they load this library with mfw_may_merge in
# lib/merge-first-words.sh, which tests the same three words first and then sends on the payloads
# that name no merge and may still hold one (a push, graphql, a pair of braces, a merge endpoint
# in another spelling, a gh api call that can write, a run of a script file). The REST merge
# endpoint says "merge" only as gh's own form writes it: in other capitals, with an escape, filled
# in for a placeholder or cut by a quote it says none of the three, and mt__gh_read_on below is
# what reads such a command on. A command whose merge a pair of braces makes says none of them
# either, and mt__may_build below is what reads that one on.
mt__might_merge() {  # $1 = command or payload
  case "$1" in *merge*|*Merge*|*enqueuePullRequest*) return 0 ;; esac
  return 1
}

# A GraphQL document gh api reads from a file (-F query=@file, or the request's whole body with
# --input file) holds the merge's words where the command holds none (claude-config#4360). So a
# command naming graphql and either way of naming a file is read on as one naming a merge is, and
# lib/merge-selector.py reads the file. Asked only with the session's folder, which is where a
# file's name is read from, as the script files a command runs are. A script's own commands are
# left as they were (MT__DOC_OFF, set by mt__script_walk): the folder a script runs in is not the
# one its text is read in, and the guard on gh reads the call where it runs.
#
# The address need not spell graphql as written (claude-config#4599): gh requests it in any
# capitals, with an escape in it, or with the checkout's owner, repository or branch filled in for
# a placeholder, and what stands at such an address is the reader's to place. So each of those is
# read on too. Which text may name such an address has one definition, mfw_names_graphql in
# lib/merge-first-words.sh, which the gates' first filter and the guard on gh ask as well. This
# file loads without that one, so it is loaded here where no caller has loaded it. With it not
# loadable nothing says which addresses may be GraphQL's, so every command naming a file is read
# on, which costs a read and refuses nothing the reader would not.
MT__DOC_OFF=""
mt__gh_may_send_document() {  # $1 = command
  [ -n "$MT_SESSION_DIR" ] && [ -z "$MT__DOC_OFF" ] || return 1
  case "$1" in *@*|*--input*) ;; *) return 1 ;; esac
  # shellcheck source=merge-first-words.sh
  declare -F mfw_names_graphql >/dev/null \
    || { . "$_MT_LIB/merge-first-words.sh" 2>/dev/null && declare -F mfw_names_graphql >/dev/null; } \
    || return 0
  mfw_names_graphql "$1"
}

# A pull request's merge endpoint need not spell merge as written either (claude-config#4599): the
# reader takes the last segment of a gh api address for the word in any capitals, with an escape
# in it, or filled in for a placeholder, and a call there by any method but GET is a merge with no
# file and none of a merge's words. Which text may name one has one definition,
# mfw_names_merge_endpoint in lib/merge-first-words.sh, loaded here as mfw_names_graphql is above.
# Nothing is read from a file for it, so it is asked with or without the session's folder. With
# that file not loadable every command naming gh api is read on.
mt__gh_may_name_endpoint() {  # $1 = command
  # shellcheck source=merge-first-words.sh
  declare -F mfw_names_merge_endpoint >/dev/null \
    || { . "$_MT_LIB/merge-first-words.sh" 2>/dev/null && declare -F mfw_names_merge_endpoint >/dev/null; } \
    || { case "$1" in *api*) return 0 ;; esac; return 1; }
  mfw_names_merge_endpoint "$1"
}

# A gh api call that can write is read on whatever its address spells (claude-config#4650): the
# shell hands gh the word merge from a text that does not hold it, and the reader works out the
# address gh is handed. Which text may be such a call has one definition, mfw_api_may_write in
# lib/merge-first-words.sh, loaded here as the two above load it; with that file not loadable
# every command naming gh api is read on. Two calls are not read on. One that may send GraphQL a
# document from a file (mfw_names_graphql beside a way of naming a file), asked without the
# session's folder or of a script's own commands: its document is read only with that folder
# (mt__gh_may_send_document), so read on it would be refused as a document nothing read. A write
# that names a file and no GraphQL address has no document to read and is read on. And any call
# where no reader is installed: read on, it would be answered as a merge nothing can read, and
# that refusal is for a command that names a merge.
mt__gh_may_write() {  # $1 = command
  local known=1
  case "$1" in *api*) ;; *) return 1 ;; esac
  mt_reader_missing && return 1
  # shellcheck source=merge-first-words.sh
  { declare -F mfw_api_may_write >/dev/null && declare -F mfw_names_graphql >/dev/null; } \
    || { . "$_MT_LIB/merge-first-words.sh" 2>/dev/null && declare -F mfw_api_may_write >/dev/null \
      && declare -F mfw_names_graphql >/dev/null; } \
    || known=0
  if [ -z "$MT_SESSION_DIR" ] || [ -n "$MT__DOC_OFF" ]; then
    case "$1" in
      *@*|*--input*) if [ "$known" -eq 0 ] || mfw_names_graphql "$1"; then return 1; fi ;;
    esac
  fi
  [ "$known" -eq 1 ] || return 0
  mfw_api_may_write "$1"
}

# A pair of braces the shells expand can make a merge's words, or the word push, in a command
# whose text holds neither (`gh pr mer{ge,ge} 7`, `git {-cx.y=pu,pu}sh origin main`,
# claude-config#5243). The shared reader writes such a pair out, so the questions that leave on a
# command naming no merge or no push (the reading through gh, a merge tool, a variable or curl,
# and a push) read on one that holds a pair, and what the pair makes is judged as the plain
# command is. mt__might_merge is left a test for the words alone: what it decides besides
# reading on (whether a document file is read, which script is refused unread) is about a
# command that names a merge. Which text holds such a pair is ps__may_build's to say
# (lib/push-scope.sh), the test the questions about a git subcommand ask too. Where no reader is
# installed nothing writes a pair out, so nothing is read on for one.
mt__may_build() {  # $1 = command
  ps__may_build "$1" || return 1
  ! mt_reader_missing
}

# Whether a command as written is read for a merge through gh: it holds a merge's words, may send
# GraphQL a document from a file, may ask for a merge endpoint in another spelling, may be a
# gh api call that can write, or holds a pair of braces that can make a merge's words. Every
# question about the command as written starts here, so they read the same commands.
mt__gh_read_on() {  # $1 = command
  mt__might_merge "$1" || mt__gh_may_send_document "$1" || mt__gh_may_name_endpoint "$1" || mt__gh_may_write "$1" \
    || mt__may_build "$1"
}

# Keeps the session's directory a caller handed, and the hook payload where it handed one. What a
# second argument asks for, and why an empty one is the folder the gate runs in, is said above
# mt_is_pr_merge; what the payload is for is said above mt__share_take.
mt__session_dir() {  # the arguments mt_is_pr_merge or mt_runs_merge was given
  [ "$#" -ge 2 ] || return 0
  MT_SESSION_DIR="${2:-$PWD}"
  MT_CALL_PAYLOAD="${3:-}"
}

# True when a segment merges a pull request DIRECTLY: the gh merge command itself, or the GitHub API
# asked to merge one (claude-config#1181), by its REST merge endpoint or a GraphQL mutation, as
# lib/merge-selector.py reads them. A merge through the API is no more a repo's own tool than gh pr
# merge is, so every gate judges it, and block-red-merge.sh refuses it where the repo carries a commit
# pinned tool exactly as it refuses gh pr merge. Before #1181 these routes were no merge to any gate,
# while the overnight judge in the scope-modes mod refused both, so the two recognisers disagreed
# (L450); payload/mods/scope-modes/tests/api-merge-cases.ts now holds them to one table.
#
# Which gh subcommand each command runs is read by lib/push-scope.sh's ps_runs_at, the one reading of gh
# every gate asks (claude-config#1188), from the reading ps__read already holds: past assignments, rtk,
# env and sudo, and past gh's flags written in front of the subcommand or action (`gh -R o/x pr merge
# 7`, `gh pr -R o/x merge 7`, #1186), with no start of its own. gh is matched by name or by path.
#
# The cheap substring test comes first, so an ordinary command (which is every
# command in every session, since both blocking gates ask this before anything
# else) is answered by one glob and no subshell. That holds for the reading of the command as
# written (mt__is_pr_merge_read), which is all a caller that hands no session directory asks. For
# one that hands a directory, the script files the command runs and the pushes it makes are read
# after it whatever the command holds (mt__unread_route). Only a command with a `gh api` at a
# command start is
# handed to lib/merge-selector.py (claude-config#1181), so gh pr merge is answered as cheaply as before.
# A command naming no merge is read the same way when it names graphql and a file gh may read the
# document from (mt__gh_may_send_document, claude-config#4360), or when it names gh api and an
# address that may be a merge endpoint in another spelling (mt__gh_may_name_endpoint,
# claude-config#4599), or when it is a gh api call that can write (mt__gh_may_write,
# claude-config#4650), which costs any other command a glob or two more (mt__gh_read_on).
#
# With the reader missing, a `gh api` call that names a merge, or whose address may be a merge
# endpoint in another spelling, cannot be told from a read, so it is
# answered as a merge and every gate then refuses by naming the missing reader (mt_reader_missing),
# never lets it through as nothing (L490). With nothing able to read the command at all, the crude
# cut is asked with ps_runs_gh's crude reading, which can only see more merges than are there.
#
# A merge by a route no gate can judge (a variable, curl or wget, a script file the command runs, a
# push that lands on the default branch: mt__unread_route below, claude-config#3772) is a direct
# merge too, so every gate asks about it,
# and mt_api_merge_untold is where each then refuses it.
#
# $2, when given, is the session's directory, and asks for the script files the command runs and the
# pushes it makes to be read as well. It is kept (MT_SESSION_DIR) for the questions asked after this
# one, which take the command alone. A caller that hands no second argument asks only about the
# command as written. One that hands an empty one is a gate whose payload named no folder: it is
# answered from the folder it runs in, which is where a hook is started, because with an empty name
# no script or push is read, and a merge in one passes.
#
# $3, when given, is the hook payload the command came in. It names the tool call, and the gates of
# one tool call share one reading of the script files the command runs (mt__share_take).
mt_is_pr_merge() {  # $1 = command, $2 = the session's directory, or nothing, $3 = the hook payload, or nothing
  mt__session_dir "$@"
  if mt__gh_read_on "$1"; then
    mt__is_pr_merge_read "$1" && return 0
  fi
  mt__unread_route "$1"
}

# The reading mt_is_pr_merge makes of the command as it is written: gh pr merge or the GitHub API
# through gh, and nothing mt__unread_route adds. That function asks this of each command it rebuilds
# with a variable filled in, so it must never ask mt_is_pr_merge, which would ask it back.
mt__is_pr_merge_read() {  # $1 = command
  mt__gh_read_on "$1" || return 1
  local i end api=0 seg
  if ps__read "$1" || [ "$?" -eq 3 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      ps_runs_at gh "$i" pr merge && return 0
      [ "$PS_RUN_SUB" = api ] && api=1
      i=$((i + 1))
    done
  else
    local loop_input; loop_input="$(ps__crude_cut "$1")" || true
    while IFS= read -r seg; do
      ps_runs_gh "$seg" pr merge && return 0
      ps_runs_gh "$seg" api && api=1
    done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  fi
  [ "$api" -eq 1 ] || return 1
  mt_reader_missing && return 0
  mt__read_selector "$1"
  [ -n "$MT_SEL_ROUTE" ]
}

# True when a segment causes a merge by any route: the direct command or the GitHub API
# (mt_is_pr_merge), a repo's own merge wrapper in command position (as the first token, or the second
# when the first is an interpreter), or `npm run merge`, which is how one of those
# wrappers is invoked and which a basename match cannot see, because what follows
# `npm run` is a script name rather than a path.
#
# `merge` has to match EXACTLY there: `npm run merge-ready` only reports and
# merges nothing, so a prefix match would fire on every look at a pull request.
#
# $2 is the session's directory and $3 the hook payload, as mt_is_pr_merge takes them.
mt_runs_merge() {  # $1 = command, $2 = the session's directory, or nothing, $3 = the hook payload, or nothing
  mt__session_dir "$@"
  if mt__gh_read_on "$1"; then ps__read "$1" || :; fi
  mt_is_pr_merge "$1" && return 0
  mt__might_merge "$1" || mt__may_build "$1" || return 1
  mt__runs_wrapper "$1"
}

# WHAT A MERGE GATE DOES WITH A PAYLOAD IT COULD NOT READ AS A CALL (claude-config#3772).
# ps_unparsed_refuse (lib/push-scope.sh) judges such a payload by the gate's words, and a merge
# gate's words name a merge. A merge by a script file the command runs, or by a push that lands a
# branch on the default branch, names none, so a gate judging by a merge's words alone lets it
# through unread. Here the word push counts beside the gate's own, and so does text that may run a
# script file (srw_may_run_script, the question the first filter asks of the same payload).
#
# With lib/script-run-words.sh not loadable nothing says which payloads may run a script, so every
# one may, which is that file's rule for a caller without it.
#
#   mt_unparsed_named <the payload's text, from ps_payload_text> <glob>...
#     returns 0 when the text names one of the globs, a push, or may run a script file, with the
#     clause saying which in MT_UNPARSED_WHY; 1 otherwise.
#   mt_unparsed_refuse <payload> <gate file name> <override variable, or -> <what it judges> <glob>...
#     exits: 0 when the call passes, 2 after saying why on stderr. It never returns.
mt_unparsed_named() {
  local text="$1" w
  shift
  MT_UNPARSED_WHY=""
  for w in "$@" '*push*'; do
    # shellcheck disable=SC2254 # each word is a pattern by design
    case "$text" in $w) MT_UNPARSED_WHY="the payload names ${w//\*/}"; return 0 ;; esac
  done
  # shellcheck source=script-run-words.sh
  if declare -F srw_may_run_script >/dev/null \
    || { . "$_MT_LIB/script-run-words.sh" 2>/dev/null && declare -F srw_may_run_script >/dev/null; }; then
    srw_may_run_script "$text" || return 1
    MT_UNPARSED_WHY="the payload may run a script file, which can merge a pull request without naming a merge"
  else
    MT_UNPARSED_WHY="$_MT_LIB/script-run-words.sh, which says whether a payload may run a script file, did not load, so this one may"
  fi
  return 0
}

mt_unparsed_refuse() {
  local payload="$1" gate="$2" override="$3" judged="$4" text
  shift 4
  # The shared refusal never returns, so it is asked in a subshell: what it refuses is refused in
  # its one sentence, and what it passes is still asked about a script file below.
  ( ps_unparsed_refuse "$payload" "$gate" "$override" "$judged" "$@" '*push*' ) || exit 2
  text="$(ps_payload_text "$payload")"
  if [ "$override" != "-" ]; then
    case "$text" in *"$override=1"*) exit 0 ;; esac
  fi
  mt_unparsed_named "$text" || exit 0
  printf 'BLOCKED: %s could not read its hook payload as a call (not JSON either jq or python3 reads, or JSON without the command as text where it belongs), and %s, so whether this command is %s could not be checked. A payload this gate cannot read is not a command with nothing to check (claude-config#1922, #2057, #3772).%s\n' \
    "$gate" "$MT_UNPARSED_WHY" "$judged" \
    "$([ "$override" != "-" ] && printf ' For this one command: %s=1 <the same command>.' "$override")" >&2
  exit 2
}

# True when some command of the line runs a repo's own merge tool (mt_segment_runs_wrapper).
mt__runs_wrapper() {  # $1 = command
  local seg
  local loop_input; loop_input="$(mt_command_segments "$1")" || true
  while IFS= read -r seg; do
    mt_segment_runs_wrapper "$seg" && return 0
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return 1
}

# ---- a merge by a route no gate can judge (claude-config#3772) ----
# Every reading above is of the command as it is written, and a merge can be written so that none
# of them sees one. mt__unread_route asks each such route in turn. The ones read in this section
# hold the merge in the command's own words:
#
#   a variable    `X=gh; $X pr merge 7`, `CMD="gh pr merge 7"; $CMD`, `M=merge; gh pr $M 7`: the
#                   program, the whole merge or gh's own words stand in a variable
#   curl, wget    `curl -X PUT https://api.github.com/repos/<o>/<r>/pulls/7/merge`, or the merge
#                   mutation posted to /graphql: the GitHub API asked without gh
#
# A merge inside a script file the command runs (mt__script_route) and a push that lands another
# branch on the default branch (mt__push_route) each have a section further down.
#
# Each is a merge to mt_is_pr_merge and mt_runs_merge, and one whose pull request is untold to
# mt_api_merge_untold, so every gate refuses it with the sentence set here, by the path it already
# has for an API merge it cannot name. Refused, never judged: the pull request such a command
# merges could be read out of some of them, but not the commit it would have to be pinned to, and
# the same merge typed as gh pr merge is judged in full, which is the remedy the sentence gives.
#
# A VARIABLE IS FILLED IN ONLY FROM THE COMMAND ITSELF. A name the command sets to plain text
# (`X=gh`, `export X=gh`, a value holding no $ or backtick) is replaced by each value it was given,
# and the rebuilt command is read as any command is (mt__is_pr_merge_read, mt__runs_wrapper), so
# `X=echo; $X pr merge 7` and `M=view; gh pr $M 7` are no merge. A name it never sets cannot be
# filled in, and is refused only where the words around it are a merge's: as the program in front of
# `pr merge` or an API merge (read with gh in its place), as gh's subcommand in front of `merge` or
# an API merge's endpoint (read with pr and with api in its place), as the action after `gh pr`, or
# as the whole of gh's words (`gh "$@"`, `gh "${A[@]}"`). So `$EDITOR notes.txt` beside a `git
# merge-base` stays nothing, and `$PY tools/wait_for_checks.py 7 --merge` stays the repo's own tool
# it has been since claude-config#584 (mt_is_interpreter), never a direct merge.
#
# EACH COMMAND SO REBUILT, EACH COMMAND WHOSE PROGRAM IS A VARIABLE AND EACH gh COMMAND HOLDING A
# VARIABLE IS THEN READ WITH EVERY NAME THE COMMAND SETS FILLED IN (mt__cand_filled), by the
# filling curl's words get: whatever the value holds, an array's words, another variable in turn,
# a value added with NAME+=, an assignment written in front of the command that runs it
# (`CMD="gh pr merge 7" bash -c '$CMD'`), every combination of the values up to MT_HTTP_FILLINGS,
# and refused where there are more. So two names (`X=gh && Y=pr && $X $Y merge 7`), the whole
# merge in an array (`A=(gh pr merge 7); "${A[@]}"`) and a name inside a gh api endpoint
# (`E=merge; gh api -X PUT repos/<o>/<r>/pulls/7/$E`) are merges through a variable. This reading
# only adds: a gh command that is a merge as written stays the plain reading's, which the gates
# judge, whatever its other words hold (`N=7; gh pr merge $N`).
#
# curl AND wget ARE READ BY THEIR WORDS: a word naming a pull request's merge endpoint
# (.../pulls/<n>/merge) with any method but GET or HEAD, where a body, a form or an upload with no
# method written is a POST; a word holding a merge mutation's name; or a GraphQL address sent a
# document from a file. Reading whether a pull request is merged (a GET of the same endpoint) is no
# merge. The words are read as written and again with the variables the command sets filled in
# (mt__http_filled below), and a client that is itself a variable is read with a client in its
# place, as a program in front of `pr merge` is read with gh in its place.
#
# NOT READ, because the command does not hold the words: a variable set by an earlier command, a
# value a substitution gives (`X=$(command -v gh)` beside a plain value for the same name), an
# address, endpoint or body taken from a variable the command never sets or from an expansion
# that edits its value (`${U:-...}`, `${U%...}`), a function or alias defined elsewhere, and a
# program that is not gh, curl or wget. A merge inside a script file is read further down
# (mt__script_route).
#
# Asked once per command per shell (MT__ROUTE_CMD): mt_is_pr_merge, mt_runs_merge and
# mt_api_merge_untold each ask, and a rebuilt command costs a start of the reader.
MT_HTTP_CLIENTS="curl wget"
MT__ROUTE_CMD=""; MT__ROUTE_RC=1
MT_ROUTE_KIND=""; MT_ROUTE_WHY=""
MT__VARS=()
MT__CANDS=(); MT__CAND_NAMES=(); MT__CAND_KIND=()

# Is this word, as written, one whole expansion? Sets MT__VAR_NAME to the variable's name, or to
# nothing for an expansion that is no plain name: a substitution, "$@", an array, a positional.
mt__var_word() {  # $1 = one word as written
  local w="$1"
  MT__VAR_NAME=""
  case "$w" in '"'*'"') w="${w#\"}"; w="${w%\"}" ;; esac
  case "$w" in
    '$('*|'`'*) return 0 ;;
    '${'*'}') w="${w#??}"; w="${w%?}" ;;
    '$'?*) w="${w#?}" ;;
    *) return 1 ;;
  esac
  case "$w" in [0-9]*|*[!A-Za-z0-9_]*) return 0 ;; esac
  MT__VAR_NAME="$w"
  return 0
}

# Records NAME=value as a value the command gives NAME, when the value is plain text.
mt__var_set() {  # $1 = NAME=value, outer quotes already removed
  local name="${1%%=*}" value="${1#*=}"
  case "$1" in *=*) ;; *) return 0 ;; esac
  case "$name" in ''|[0-9]*|*[!A-Za-z0-9_]*) return 0 ;; esac
  case "$value" in *'$'*|*'`'*|'('*) return 0 ;; esac
  # Set by its place, never appended: an append walks the whole list in bash 3.2, and a long
  # script gives a value on every line.
  MT__VARS[${#MT__VARS[@]}]="$name=$value"
}

# Hands each NAME=value the command at one record sets to a function. Fails when that command is
# not one that only sets names: assignments alone, or export, declare, local, readonly, typeset.
mt__sets_at() {  # $1 = a record of the reading held, $2 = the function each NAME=value goes to
  local cmd="${PS__R_CMD[$1]}" first rest line tok
  if [ -z "$cmd" ]; then
    while IFS= read -r line; do
      [ -z "$line" ] || "$2" "$line"
    done <<MTEOF
${PS__R_ASSIGNS[$1]}
MTEOF
    return 0
  fi
  mt__flat "$cmd"; cmd="$MT__FLAT"
  read -r first rest <<MTEOF
$cmd
MTEOF
  case "$first" in
    export|declare|local|readonly|typeset)
      ps__words_at "$1"
      for tok in ${PS__W[@]+"${PS__W[@]}"}; do "$2" "$tok"; done
      return 0 ;;
  esac
  return 1
}

# The plain values the command gave a name, into MT__VALS; fails when it gave none.
mt__var_values() {  # $1 = a name
  local e
  MT__VALS=()
  [ -n "$1" ] || return 1
  for e in ${MT__VARS[@]+"${MT__VARS[@]}"}; do
    [ "${e%%=*}" = "$1" ] && MT__VALS+=("${e#*=}")
  done
  [ "${#MT__VALS[@]}" -gt 0 ]
}

# One rebuilt command to read once the walk is over, and the variable it was rebuilt from. A gh
# command kept as it was written ($3 = written) is read only for what filling its variables in
# adds: where it is a merge as written, the plain reading has it and the gates judge it. A
# command whose program is still a variable ($3 = unfilled) is no merge to any reading until a
# filling gives it a program, so only its fillings are read.
mt__cand() {  # $1 = the rebuilt command, $2 = the variable as written, $3 = written, unfilled, numbered, or nothing
  local n=${#MT__CANDS[@]}
  MT__CANDS[$n]="$1"; MT__CAND_NAMES[$n]="$2"; MT__CAND_KIND[$n]="${3:-rebuilt}"
}

# The first word of a command that holds a variable, as written, into MT__VAR_WORD.
mt__first_var_word() {  # $1 = a command as written
  local tok
  local -a toks=()
  MT__VAR_WORD=""
  read -r -a toks <<MTWORD
$1
MTWORD
  for tok in ${toks[@]+"${toks[@]}"}; do
    case "$tok" in *'$'*) MT__VAR_WORD="$tok"; return 0 ;; esac
  done
  return 1
}

# Does one command merge, by any reading asked of a command written out? A gh command kept as
# written runs gh whatever is filled in, so only gh's own reading is asked of it, which costs
# nothing for a text that names no merge.
mt__cand_merges() {  # $1 = a command, $2 = written, or nothing
  mt__is_pr_merge_read "$1" && return 0
  [ "${2:-}" != written ] || return 1
  mt__runs_wrapper "$1" || mt__cand_http "$1"
}

# A rebuilt command read again with the variables the command sets filled in (MT__HV_NAMES), one
# combination of their values after another, as curl's words are (mt__http_filled). Returns 0 when
# a filling merges, 2 when there are more fillings than are read, 1 otherwise.
mt__cand_filled() {  # $1 = a rebuilt command holding a variable, $2 = written, or nothing
  local next runs filled
  local -a names=() picks=() counts=()
  [ "${#MT__HV_NAMES[@]}" -gt 0 ] || return 1
  # A merge names a merge, so a filling can only make one where the text does, or where it brings
  # in a value that does. Any other text is left, which is what keeps a long script, whose every
  # gh command holds a variable, from being read once for each.
  [ -n "$MT__HV_HOT" ] || mt__hv_hot
  mt__might_merge "$1" || mt__holds_hot "$1" || return 1
  MT__CH_NAMES=(); MT__CH_PICK=(); MT__CH_COUNT=(); MT__FILL_RUNS=0
  while :; do
    mt__fill_word "$1"
    [ "${#MT__CH_NAMES[@]}" -gt 0 ] || return 1
    # The reading of a client's words starts a filling of its own, so this one is put back.
    filled="$MT__FILLED"; runs="$MT__FILL_RUNS"
    names=("${MT__CH_NAMES[@]}"); picks=("${MT__CH_PICK[@]}"); counts=("${MT__CH_COUNT[@]}")
    if mt__cand_merges "$filled" "${2:-}"; then return 0; fi
    MT__CH_NAMES=("${names[@]}"); MT__CH_PICK=("${picks[@]}"); MT__CH_COUNT=("${counts[@]}")
    MT__FILL_RUNS="$runs"
    next=0; mt__fillings_next || next=$?
    [ "$next" -eq 0 ] || return "$next"
  done
}

# A command with every whole word that is the variable $2 replaced by $3.
mt__var_replaced() {  # $1 = a command as written, $2 = a name, $3 = its value
  local tok out="" name="$2"
  local -a toks=()
  read -r -a toks <<MTREPL
$1
MTREPL
  for tok in ${toks[@]+"${toks[@]}"}; do
    case "$tok" in
      "\$$name"|"\${$name}"|"\"\$$name\""|"\"\${$name}\"") out+="${out:+ }$3" ;;
      *) out+="${out:+ }$tok" ;;
    esac
  done
  printf '%s' "$out"
}

mt__route_variable() {  # $1 = the variable or expansion as written, $2 = what stands in it
  MT_ROUTE_KIND=variable
  MT_ROUTE_WHY="this command merges a pull request through a variable: $2 is held in $1 and never written in the command as a merge, so no gate can read which pull request it merges, or hold the merge to the commit it judged. Write the merge itself as the command: gh pr merge <number> --repo <owner>/<name>."
}

mt__route_http() {  # $1 = curl | wget, $2 = what it sends
  MT_ROUTE_KIND=http
  MT_ROUTE_WHY="this command asks GitHub to merge a pull request with $1 ($2), a route no gate reads, so nothing has read the pull request's checks, its lessons review or its changelog record, and nothing holds the merge to the commit it judged. Merge with gh pr merge <number> --repo <owner>/<name> instead."
}

# Does this one command ask GitHub to merge with curl or wget? $1 = the client, the rest its words.
mt__http_merges() {
  local client="$1" w prev="" method="" endpoint=0 mutation=0 graphql=0 file=0 body=0 get=0 v c
  shift
  for w in "$@"; do
    # Asked of every word, a body's included, before anything below passes one over.
    case "$w" in
      *mergePullRequest*|*enablePullRequestAutoMerge*|*enqueuePullRequest*) mutation=1 ;;
    esac
    case "$prev" in
      -X|--request|--method) method="$w"; prev=""; continue ;;
      data) case "$w" in @*) file=1 ;; esac; prev=""; continue ;;
      file) prev=""; continue ;;
    esac
    prev=""
    case "$w" in
      -X|--request|--method) prev="$w" ;;
      --request=*|--method=*) method="${w#*=}" ;;
      -G|--get) get=1 ;;
      # A body that is a file named with no @: wget's, and curl's upload. wget's -T is a time to
      # wait, so it makes no body, and the word after it is passed over as its value.
      --post-file|--body-file|--upload-file) body=1; file=1; prev=file ;;
      --post-file=*|--body-file=*|--upload-file=*) body=1; file=1 ;;
      -T) if [ "$client" = curl ]; then body=1; file=1; fi; prev=file ;;
      -d|--data|--data-*|--json|-F|--form|--form-string|--post-data|--body-data)
        body=1; prev=data ;;
      --data=*|--data-*=*|--json=*|--form=*|--form-string=*|--post-data=*|--body-data=*)
        body=1; v="${w#*=}"; case "$v" in @*) file=1 ;; esac ;;
      --*) ;;
      -?*)
        # A cluster of short flags, read a letter at a time, since the first that takes a value
        # takes the rest of the word for it, or the next word: X the method, d and F a body, T a
        # file to upload with curl and a time to wait with wget. A letter inside a value is no flag.
        v="${w#-}"
        while [ -n "$v" ]; do
          c="${v:0:1}"; v="${v:1}"
          case "$c" in
            X) if [ -n "$v" ]; then method="$v"; else prev=-X; fi; break ;;
            d|F) body=1; if [ -n "$v" ]; then case "$v" in @*) file=1 ;; esac; else prev=data; fi; break ;;
            T) if [ "$client" = curl ]; then body=1; file=1; fi
              [ -n "$v" ] || prev=file
              break ;;
            G) get=1 ;;
          esac
        done ;;
      # A slash after the endpoint, or a variable or substitution there, which may hold nothing, is
      # not a different path. A longer path written out is.
      */pulls/*/merge|*/pulls/*/merge[?#]*|*/pulls/*/merge/|*/pulls/*/merge/[?#]*) endpoint=1 ;;
      */pulls/*/merge[\$\`]*|*/pulls/*/merge/[\$\`]*) endpoint=1 ;;
      */graphql|*/graphql[?#]*|*/graphql/|*/graphql/[?#]*) graphql=1 ;;
    esac
  done
  if [ "$mutation" -eq 1 ]; then mt__route_http "$client" "a merge mutation"; return 0; fi
  if [ "$graphql" -eq 1 ] && [ "$file" -eq 1 ]; then mt__route_http "$client" "a GraphQL document from a file, which may be a merge"; return 0; fi
  [ "$endpoint" -eq 1 ] || return 1
  case "$method" in
    [Gg][Ee][Tt]|[Hh][Ee][Aa][Dd]) return 1 ;;
    '') { [ "$body" -eq 1 ] && [ "$get" -eq 0 ]; } || return 1 ;;
  esac
  mt__route_http "$client" "the merge endpoint, with ${method:-a body}"
  return 0
}

# ---- curl or wget with its words held in variables the command sets ----
# `U=https://api.github.com/repos/<o>/<r>/pulls/7/merge; curl -X PUT "$U"` writes no word of a merge
# into curl's own command, so the reading above passes it. The client's words are read a second
# time with each $NAME, ${NAME} and ${NAME[@]} replaced by a value the command gives that name
# anywhere on the line, since an assignment written after a function still reaches it. A value is
# filled in whatever it holds, another variable included, and what it holds is filled in turn
# (MT__FILL_DEPTH deep). A name set more than once is read with each value, every combination of
# the names in play, for MT_HTTP_FILLINGS readings; a command with more is refused, because the
# combinations left over are unread. The words as written are always read first, so this reading
# can only find more merges.
MT_HTTP_FILLINGS=16
MT__FILL_DEPTH=4
MT__HV_NAMES=(); MT__HV_VALS=(); MT__HV_AT=(); MT__HV_HOT=""
MT__CH_NAMES=(); MT__CH_PICK=(); MT__CH_COUNT=(); MT__FILL_RUNS=0

# Records NAME=value as a value the command gives NAME, whatever the value holds. An array is kept
# as its words, their quotes removed. NAME+=value adds to each value the name has so far, and
# each of those is kept beside the longer one, since whether the line runs is not read. A name is
# given no more values than one past what the fillings read (MT_HTTP_FILLINGS): past that every
# reading of it is refused as unread, so the rest would change nothing.
mt__hvar_set() {  # $1 = NAME=value or NAME+=value, outer quotes already removed
  local name="${1%%=*}" value="${1#*=}" k=0 n had=0 add=0 sep="" dq='"' sq="'"
  case "$1" in *=*) ;; *) return 0 ;; esac
  case "$name" in *+) add=1; name="${name%+}" ;; esac
  case "$name" in ''|[0-9]*|*[!A-Za-z0-9_]*) return 0 ;; esac
  case "$value" in
    '('*')') value="${value#\(}"; value="${value%\)}"; value="${value//$dq/}"; value="${value//$sq/}"; sep=" " ;;
  esac
  if [ "$add" -eq 1 ]; then
    n="${#MT__HV_NAMES[@]}"
    while [ "$k" -lt "$n" ]; do
      if [ "${MT__HV_NAMES[$k]}" = "$name" ]; then had=1; mt__hv_add "$name" "${MT__HV_VALS[$k]}$sep$value"; fi
      k=$((k + 1))
    done
    [ "$had" -eq 0 ] || return 0
  fi
  mt__hv_add "$name" "$value"
}

# The values are found by a number worked out from the name (ps__key, MT__HV_AT), so one more is
# compared only with the values its own name has: walking every value kept, for each value added,
# cost the square of the names a long script sets.
mt__hv_add() {  # $1 = a name, $2 = one value it is given
  local IFS=$' \t\n' k n=0
  ps__key "$1"
  for k in ${MT__HV_AT[$PS__K]-}; do
    if [ "${MT__HV_NAMES[$k]}" = "$1" ]; then
      [ "${MT__HV_VALS[$k]}" != "$2" ] || return 0
      n=$((n + 1))
    fi
  done
  [ "$n" -le "$MT_HTTP_FILLINGS" ] || return 0
  n=${#MT__HV_NAMES[@]}
  MT__HV_AT[$PS__K]+=" $n"
  MT__HV_NAMES[$n]="$1"; MT__HV_VALS[$n]="$2"
}

# The names a value of which names a merge, or holds a name that does (MT__FILL_DEPTH deep), into
# MT__HV_HOT, each between blanks.
mt__hv_hot() {
  local pass=0 k name
  MT__HV_HOT=" "
  while [ "$pass" -lt "$MT__FILL_DEPTH" ]; do
    k=0
    while [ "$k" -lt "${#MT__HV_NAMES[@]}" ]; do
      name="${MT__HV_NAMES[$k]}"
      case "$MT__HV_HOT" in
        *" $name "*) ;;
        *) if mt__might_merge "${MT__HV_VALS[$k]}" || mt__holds_hot "${MT__HV_VALS[$k]}"; then MT__HV_HOT+="$name "; fi ;;
      esac
      k=$((k + 1))
    done
    pass=$((pass + 1))
  done
}

# Does a text hold an expansion of one of those names?
mt__holds_hot() {  # $1 = a text
  local rest="$1" expr
  while :; do
    case "$rest" in *'$'*) ;; *) return 1 ;; esac
    rest="${rest#*\$}"
    expr="${rest#\{}"; expr="${expr%%[!A-Za-z0-9_]*}"
    [ -n "$expr" ] || continue
    case "$MT__HV_HOT" in *" $expr "*) return 0 ;; esac
  done
}

# Hands mt__hvar_set every value the command at one record gives a name: a command that only sets
# names (mt__sets_at), the assignments written in front of a command, which the command they are
# in front of is run with (`CMD="gh pr merge 7" bash -c '$CMD'`), and NAME+=value.
mt__hv_gather_at() {  # $1 = a record of the reading held
  local cmd="${PS__R_CMD[$1]}" line value
  mt__sets_at "$1" mt__hvar_set && return 0
  while IFS= read -r line; do
    [ -z "$line" ] || mt__hvar_set "$line"
  done <<MTEOF
${PS__R_ASSIGNS[$1]}
MTEOF
  [[ "$cmd" =~ ^[A-Za-z_][A-Za-z0-9_]*\+= ]] || return 0
  mt__flat "$cmd"; cmd="$MT__FLAT"
  value="${cmd#*=}"
  case "$value" in
    '"'*'"') value="${value#\"}"; value="${value%\"}" ;;
    "'"*"'") value="${value#\'}"; value="${value%\'}" ;;
  esac
  mt__hvar_set "${cmd%%=*}=$value"
}

# Every value a whole command gives a name, from the reader's records or, where no reader reads
# the command, from the crude cut's pieces, and the filling started over (mt__fill_word).
mt__hv_gather() {  # $1 = command
  local rc i end seg cut all="$1"
  MT__HV_NAMES=(); MT__HV_VALS=(); MT__HV_AT=(); MT__HV_HOT=""
  # A function's arguments are copied each time it calls another, and the walk below calls one
  # for each record of the command.
  set --
  ps__read "$all"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do mt__hv_gather_at "$i"; i=$((i + 1)); done
  else
    cut="$(ps__crude_cut "$all")"
    while IFS= read -r seg; do mt__crude_set "$seg"; done <<MTEOF
$cut
MTEOF
  fi
  MT__CH_NAMES=(); MT__CH_PICK=(); MT__CH_COUNT=(); MT__FILL_RUNS=0
}

# The value the filling in hand gives a name, into MT__HV_VAL; fails for a name the command never
# sets. A name met for the first time joins the filling with its first value.
mt__hv_pick() {  # $1 = a name
  local k=0 n=0 want=0 seen=-1
  while [ "$k" -lt "${#MT__CH_NAMES[@]}" ]; do
    if [ "${MT__CH_NAMES[$k]}" = "$1" ]; then seen="$k"; want="${MT__CH_PICK[$k]}"; break; fi
    k=$((k + 1))
  done
  k=0
  while [ "$k" -lt "${#MT__HV_NAMES[@]}" ]; do
    if [ "${MT__HV_NAMES[$k]}" = "$1" ]; then
      if [ "$n" -eq "$want" ]; then MT__HV_VAL="${MT__HV_VALS[$k]}"; fi
      n=$((n + 1))
    fi
    k=$((k + 1))
  done
  [ "$n" -gt 0 ] || return 1
  if [ "$seen" -lt 0 ]; then MT__CH_NAMES+=("$1"); MT__CH_PICK+=(0); MT__CH_COUNT+=("$n"); fi
  return 0
}

# One text with each expansion of a name the command sets replaced by the value the filling in hand
# gives it, into MT__FILLED.
mt__fill_word() {  # $1 = a word as the shell reads it, or a piece of the command
  local text="$1" rest out expr tail name pass=0 changed
  while [ "$pass" -lt "$MT__FILL_DEPTH" ]; do
    rest="$text"; out=""; changed=0
    while :; do
      case "$rest" in *'$'*) ;; *) break ;; esac
      out+="${rest%%\$*}"; rest="${rest#*\$}"
      case "$rest" in
        '{'*'}'*) expr="${rest#\{}"; expr="${expr%%\}*}"; tail="${rest#*\}}" ;;
        *) expr="${rest%%[!A-Za-z0-9_]*}"; tail="${rest#"$expr"}" ;;
      esac
      name="${expr%\[@\]}"; name="${name%\[\*\]}"
      if mt__hv_pick "$name"; then out+="$MT__HV_VAL"; rest="$tail"; changed=1
      else out+='$'; fi
    done
    text="$out$rest"
    [ "$changed" -eq 1 ] || break
    pass=$((pass + 1))
  done
  MT__FILLED="$text"
}

# Moves the filling in hand on to the next combination of values: the last name with a value left
# takes it, and the names met after that one start over. Returns 1 when every combination has been
# read, 2 when more are left than MT_HTTP_FILLINGS allows.
mt__fillings_next() {
  local k=$(( ${#MT__CH_NAMES[@]} - 1 ))
  while [ "$k" -ge 0 ] && [ $(( ${MT__CH_PICK[$k]} + 1 )) -ge "${MT__CH_COUNT[$k]}" ]; do k=$((k - 1)); done
  [ "$k" -ge 0 ] || return 1
  MT__FILL_RUNS=$((MT__FILL_RUNS + 1))
  [ "$MT__FILL_RUNS" -lt "$MT_HTTP_FILLINGS" ] || return 2
  MT__CH_PICK[$k]=$(( ${MT__CH_PICK[$k]} + 1 ))
  MT__CH_NAMES=("${MT__CH_NAMES[@]:0:$((k + 1))}")
  MT__CH_PICK=("${MT__CH_PICK[@]:0:$((k + 1))}")
  MT__CH_COUNT=("${MT__CH_COUNT[@]:0:$((k + 1))}")
  return 0
}

# Would the shell cut this word's value into several words? True for a word that is one whole
# expansion and is an array's, or a name's written with no quotes round it in the command.
mt__fill_splits() {  # $1 = the word as the shell reads it, $2 = its command as written
  local name
  case "$1" in
    '${'*'[@]}'|'${'*'[*]}') return 0 ;;
    '${'*'}') name="${1#??}"; name="${name%?}" ;;
    '$'?*) name="${1#?}" ;;
    *) return 1 ;;
  esac
  case "$name" in *[!A-Za-z0-9_]*) return 1 ;; esac
  case " $2 " in *" \$$name "*|*" \${$name} "*) return 0 ;; esac
  return 1
}

# The second reading of one curl or wget command: its words with the variables the command sets
# filled in, one combination of their values after another.
mt__http_filled() {  # $1 = the client, $2 = its command as written, the rest its words
  local client="$1" cmd="$2" w piece flat next
  local -a filled=() pieces=()
  shift 2
  [ "${#MT__HV_NAMES[@]}" -gt 0 ] || return 1
  MT__CH_NAMES=(); MT__CH_PICK=(); MT__CH_COUNT=(); MT__FILL_RUNS=0
  while :; do
    filled=()
    for w in "$@"; do
      case "$w" in *'$'*) ;; *) filled+=("$w"); continue ;; esac
      mt__fill_word "$w"
      if mt__fill_splits "$w" "$cmd"; then
        mt__flat "$MT__FILLED"; flat="$MT__FLAT"; pieces=()
        read -r -a pieces <<MTFILL
$flat
MTFILL
        for piece in ${pieces[@]+"${pieces[@]}"}; do filled+=("$piece"); done
      else
        filled+=("$MT__FILLED")
      fi
    done
    [ "${#MT__CH_NAMES[@]}" -gt 0 ] || return 1
    if mt__http_merges "$client" ${filled[@]+"${filled[@]}"}; then return 0; fi
    next=0; mt__fillings_next || next=$?
    case "$next" in
      1) return 1 ;;
      2) mt__route_http "$client" "it may: its words are built from variables this command sets in more combinations than are read"
         return 0 ;;
    esac
  done
}

# Moves k, the caller's own, past repeat at toks[k], the caller's own words cut at blanks, and past
# its count. The count is one word as the shell cuts it, so the blanks an arithmetic expansion, a
# substitution, a ${ } or a quoted string holds are in it: it ends at the first word that leaves
# no bracket, brace, parenthesis or quote open. One that closes nothing by the last word is cut at
# its first blank. Each character is compared with a quoted one, never matched by a pattern: a
# bracket expression that holds ] is not read alike by every bash.
mt__past_count() {
  local at=$((k + 1)) word i
  local round=0 square=0 curly=0 double=0 single=0 tick=0
  while [ "$at" -lt "${#toks[@]}" ]; do
    word="${toks[$at]}"; at=$((at + 1)); i=0
    while [ "$i" -lt "${#word}" ]; do
      case "${word:$i:1}" in
        '(') round=$((round + 1)) ;;
        ')') round=$((round - 1)) ;;
        '[') square=$((square + 1)) ;;
        ']') square=$((square - 1)) ;;
        '{') curly=$((curly + 1)) ;;
        '}') curly=$((curly - 1)) ;;
        '"') double=$((1 - double)) ;;
        "'") single=$((1 - single)) ;;
        '`') tick=$((1 - tick)) ;;
      esac
      i=$((i + 1))
    done
    [ "$round" -eq 0 ] && [ "$square" -eq 0 ] && [ "$curly" -eq 0 ] || continue
    [ "$double" -eq 0 ] && [ "$single" -eq 0 ] && [ "$tick" -eq 0 ] || continue
    k=$at
    return 0
  done
  k=$((k + 2))
}

# Does the command at one record ask GitHub to merge with curl or wget, as it is written or with
# the variables the command sets filled in (MT__HV_NAMES, which the caller has gathered)?
mt__http_at() {  # $1 = a record of the reading held
  local cmd="${PS__R_CMD[$1]}" client tok k=0
  local -a toks=()
  mt__flat "$cmd"; cmd="$MT__FLAT"
  read -r -a toks <<MTEOF
$cmd
MTEOF
  # Past a runner in front (env and its settings, sudo, command, exec, nohup, time, rtk), and past
  # the words zsh runs a command behind (its precommand modifiers, and repeat with its count).
  while [ "$k" -lt "${#toks[@]}" ]; do
    case "${toks[$k]}" in
      repeat) mt__past_count ;;
      env|sudo|command|exec|nohup|time|coproc|noglob|nocorrect|builtin|rtk|proxy|-*|[A-Za-z_]*=*) k=$((k + 1)) ;;
      *) break ;;
    esac
  done
  [ "$k" -lt "${#toks[@]}" ] || return 1
  tok="${toks[$k]}"
  for client in $MT_HTTP_CLIENTS; do
    [ "${tok##*/}" = "$client" ] || continue
    ps__words_at "$1"
    if mt__http_merges "$client" ${PS__W[@]+"${PS__W[@]}"}; then return 0; fi
    case "${PS__R_WORDS[$1]}" in *'$'*) ;; *) return 1 ;; esac
    mt__http_filled "$client" "$cmd" ${PS__W[@]+"${PS__W[@]}"}
    return
  done
  return 1
}

# A command rebuilt with a program filled in for a variable: does it ask GitHub to merge with curl
# or wget?
mt__cand_http() {  # $1 = the rebuilt command
  local rc j end
  mt__names_client "$1" || return 1
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || return 1
  j="${PS__M_FIRST[$PS__HIT]}"; end=$((j + PS__M_COUNT[PS__HIT]))
  while [ "$j" -lt "$end" ]; do
    if mt__http_at "$j"; then return 0; fi
    j=$((j + 1))
  done
  return 1
}

mt__names_client() {  # $1 = a text
  local client
  for client in $MT_HTTP_CLIENTS; do
    case "$1" in *"$client"*) return 0 ;; esac
  done
  return 1
}

# With nothing to read the command: the client one piece of the crude cut names, into MT__CLIENT.
# Every word is read for the name, never only the first: curl behind a runner (env, sudo, command,
# nohup) is the same curl, and this reading is meant to refuse every form the full one refuses.
# The forms it is held to are the rows of test-merge-routes.sh asked with no python3.
mt__crude_client() {  # $1 = one piece of the command
  local tok client
  local -a toks=()
  read -r -a toks <<MTCRUDE
$1
MTCRUDE
  for tok in ${toks[@]+"${toks[@]}"}; do
    for client in $MT_HTTP_CLIENTS; do
      if [ "${tok##*/}" = "$client" ]; then MT__CLIENT="$client"; return 0; fi
    done
  done
  return 1
}

# With nothing to read the command: does one piece hold a client and a merge endpoint or mutation,
# or a client, the word graphql and a body from a file (an @, a flag that names a file to send, or
# a T among short flags)? A command that only writes the words out is refused here too.
mt__crude_http() {  # $1 = one piece of the command
  local tok from_file=0
  local -a toks=()
  case "$1" in
    */pulls/*/merge*|*mergePullRequest*|*enablePullRequestAutoMerge*|*enqueuePullRequest*)
      mt__crude_client "$1" || return 1
      mt__route_http "$MT__CLIENT" "a merge endpoint or mutation"
      return 0 ;;
  esac
  case "$1" in *graphql*) ;; *) return 1 ;; esac
  case "$1" in
    *@*|*--post-file*|*--body-file*|*--upload-file*) from_file=1 ;;
    *)
      read -r -a toks <<MTCRUDE
$1
MTCRUDE
      # A T among short flags, before any letter that takes the rest of the word as its value.
      for tok in ${toks[@]+"${toks[@]}"}; do
        case "$tok" in --*|[!-]*) continue ;; esac
        tok="${tok#-}"
        while [ -n "$tok" ]; do
          case "${tok:0:1}" in X|d|F) break ;; T) from_file=1; break ;; esac
          tok="${tok:1}"
        done
      done ;;
  esac
  [ "$from_file" = 1 ] || return 1
  mt__crude_client "$1" || return 1
  mt__route_http "$MT__CLIENT" "a GraphQL document from a file, which may be a merge"
}

# With nothing to read the command: one piece of the crude cut recorded as NAME=value when it sets
# a name, behind export and its kin or alone, a pair of quotes round the value removed.
mt__crude_set() {  # $1 = one piece of the command
  local s="$1" value
  s="${s#"${s%%[![:space:]]*}"}"
  case "$s" in
    export[[:space:]]*|declare[[:space:]]*|local[[:space:]]*|readonly[[:space:]]*|typeset[[:space:]]*)
      s="${s#*[[:space:]]}"; s="${s#"${s%%[![:space:]]*}"}" ;;
  esac
  [[ "$s" =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]] || return 0
  s="${s%"${s##*[![:space:]]}"}"
  value="${s#*=}"
  case "$value" in
    '"'*'"') value="${value#\"}"; value="${value%\"}" ;;
    "'"*"'") value="${value#\'}"; value="${value%\'}" ;;
  esac
  mt__hvar_set "${s%%=*}=$value"
}

# ---- a merge or a push handed to a program no gate reads (claude-config#5432) ----
# The reader names a command by its first word, past the runners it knows (lib/shell-words.py
# RUNNERS). Behind any other program the words of a merge are that program's own words, so `arch
# -arm64 gh pr merge 7`, `op run -- gh pr merge 7`, `pnpm -C <dir> exec gh pr merge 7` and a
# function handed a merge (`g() { "$@"; }; g gh pr merge 7`) name no merge to the reader. Which
# programs run their words, in which folder and as whom, is a list with no end, so none is
# listed: a command the reader gives no reading of its own (no git, gh or rtk, no wrapper it
# follows) is refused where its words, read from one of them on as a command of their own, are
# a merge or a push. The words read so are the ones that can start such a command: curl or
# wget, npm, a shell, another interpreter, eval or source that is handed something to run
# (mt__handed_runs), and gh or git, which no word is compared with here: whether the words from
# one on are a gh or a git command is the shared reader's to say (mt__handed_reads), so `command
# git push` and git by its path are read behind a program as they are typed. The command is
# refused by name, never judged: where the program runs
# those words, if it does, is not known. The words are read as the same words typed are, so
# what is refused typed is refused handed (a gh command whose action is a variable, a script
# file that merges: mt__handed_script_route).
#
# A program named by a path (`./tool gh pr merge 7`, `~/bin/tool gh pr merge 7`) is whatever
# file is there, and the reader records it as a script file run by its path. Its words are
# read as any other program's are, whatever the file holds.
#
# Two forms hold no such run of words and are read for what they are. su runs the string it is
# handed through a shell, so each word of su's that holds a blank is read as a command line.
# And a package runner told to `run merge` starts the script a repository's merge tool is run
# by: only `npm run merge` with nothing between is read as that tool
# (mt_segment_runs_wrapper), so the same two words behind an option of the runner's, or behind
# any other program, are refused.
#
# This reads a program's words wherever they stand, so a program that only prints them, bare
# (`say gh pr merge 7`), is refused with the rest: one quoted word (`say "gh pr merge 7"`) holds
# no word that is gh. A merge tool's file named as a word is not read: `cat <the tool>` reads
# the same.
#
# The programs below run none of the words they are handed, so their words are no command
# (`echo gh pr merge 7`, `grep -c merge notes.txt`). The list is of what is known to run
# nothing, never of what runs something: a program missing from it is refused, and a function
# or an alias of the same name in the command takes the name off it.
MT_RUNS_NO_WORD=" echo printf print true : test [ ls cat head tail grep wc "
MT__HANDED=(); MT__HANDED_NAME=""; MT__HANDED_Q=""; MT__HANDED_BY=""; MT__HANDED_IN=0

# Is a program one of MT_RUNS_NO_WORD? By its bare name, by its whole path in a folder the
# system or Homebrew installs programs in (`/bin/echo`: the caller hands a path only where the
# reader recorded no script file run by it), or as a variable the command sets once, plainly,
# to such a name (`X=echo; $X git push`). Not where the command defines a function or an alias
# of that name. A name the command adds to or gives an element (`X+=x`, `X[0]=arch`) is set a
# second time.
mt__handed_inert() {  # $1 = the program as written
  local name="$1" var j end line n=0 value=""
  case "$name" in
    '$'[A-Za-z_]*|'${'[A-Za-z_]*'}')
      var="${name#\$}"; var="${var#\{}"; var="${var%\}}"
      case "$var" in *[!A-Za-z0-9_]*) return 1 ;; esac
      j="${PS__M_FIRST[$PS__HIT]}"; end=$((j + PS__M_COUNT[PS__HIT]))
      while [ "$j" -lt "$end" ]; do
        if [ -z "${PS__R_CMD[$j]}" ]; then
          while IFS= read -r line; do
            case "$line" in
              "$var="*) n=$((n + 1)); value="${line#*=}" ;;
              "$var+="*|"$var["*) return 1 ;;
            esac
          done <<< "${PS__R_ASSIGNS[$j]}"
        else
          case $'\x1f'"${PS__R_WORDS[$j]}"$'\x1f' in
            *$'\x1f'"$var"$'\x1f'*|*$'\x1f'"$var="*|*$'\x1f'"$var+="*|*$'\x1f'"$var["*) return 1 ;;
          esac
          case $'\n'"${PS__R_ASSIGNS[$j]}" in *$'\n'"$var="*|*$'\n'"$var+="*|*$'\n'"$var["*) return 1 ;; esac
        fi
        j=$((j + 1))
      done
      [ "$n" = 1 ] || return 1
      name="$value" ;;
  esac
  case "$name" in /*) name="${name##*/}" ;; esac
  case "$name" in ''|*[[:space:]]*) return 1 ;; esac
  case "$MT_RUNS_NO_WORD" in *" $name "*) ;; *) return 1 ;; esac
  mt__fn_names
  [ "$MT__FN_ALIAS" = 0 ] || return 1
  case "$MT__FN_NAMES" in *" $name "*) return 1 ;; esac
  case "$MT__FN_FILE_DEFS" in *" $name "*) return 1 ;; esac
  return 0
}

MT__FN_FILE_DEFS=" "
mt__fn_file_defs() {  # $1.. = the script files, by their whole paths
  local f text i end mv mark
  local re='(^|[^A-Za-z0-9_./-])(echo|printf|print|true|:|test|\[|ls|cat|head|tail|grep|wc)([[:space:]]+[^[:space:]()]+)*[[:space:]]*\([[:space:]]*\)|(^|[^A-Za-z0-9_])function[[:space:]]'
  local search='
    function hit(s,   b) { if (s ~ re) return 1; b = s; gsub(/[\\"\047]/, "", b); return b ~ re }
    BEGIN { re = ENVIRON["MT_FN_DEF_RE"] }
    hit($0) { found = 1; exit }
    { line = held $0; joined = (held != ""); held = "" }
    sub(/\\$/, "", line) { held = line; next }
    joined && hit(line) { found = 1; exit }
    END { if (!found && held != "" && hit(held)) found = 1; exit found ? 0 : 1 }'
  MT__FN_FILE_DEFS=" "
  for f in "$@"; do
    [ -r "$f" ] || { MT__FN_FILE_DEFS="$MT_RUNS_NO_WORD"; return 0; }
    LC_ALL=C tr -d '\000' < "$f" 2>/dev/null | MT_FN_DEF_RE="$re" LC_ALL=C awk "$search" 2>/dev/null
    [ "$?" -ne 1 ] || continue
    text="$(cat "$f" 2>/dev/null)" || { MT__FN_FILE_DEFS="$MT_RUNS_NO_WORD"; return 0; }
    ps__read "$text"
    if [ "$?" -eq 1 ]; then MT__FN_FILE_DEFS="$MT_RUNS_NO_WORD"; return 0; fi
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      mv="${PS__R_MOVE[$i]-}"
      case "$mv" in
        *F:*)
          while [ -n "$mv" ]; do
            mark="${mv%%$'\x1d'*}"
            case "$mark" in F:?*) MT__FN_FILE_DEFS+="${mark#F:} " ;; esac
            case "$mv" in *$'\x1d'*) mv="${mv#*$'\x1d'}" ;; *) mv="" ;; esac
          done ;;
      esac
      i=$((i + 1))
    done
  done
}

MT__FN_NAMES=" "; MT__FN_ALIAS=0; MT__FN_NAMES_OF=""
mt__fn_names() {
  local i end mv mark at="${PS__M_GEN-}:${PS__M_FIRST[$PS__HIT]}:${PS__M_COUNT[$PS__HIT]}"
  case "${PS__M_GEN-}" in ''|*[!0-9]*) at="" ;; esac
  [ -z "$at" ] || [ "$at" != "$MT__FN_NAMES_OF" ] || return 0
  MT__FN_NAMES=" "; MT__FN_ALIAS=0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    mv="${PS__R_MOVE[$i]-}"
    case "$mv" in
      *F:*)
        while [ -n "$mv" ]; do
          mark="${mv%%$'\x1d'*}"
          case "$mark" in F:?*) MT__FN_NAMES+="${mark#F:} " ;; esac
          case "$mv" in *$'\x1d'*) mv="${mv#*$'\x1d'}" ;; *) mv="" ;; esac
        done ;;
    esac
    case "${PS__R_CMD[$i]}" in alias|alias[[:space:]]*) MT__FN_ALIAS=1 ;; esac
    i=$((i + 1))
  done
  MT__FN_NAMES_OF="$at"
}

# Does one record start inside the count of a runner whose count's end the reader could not
# tell (`repeat $[ 1 + "2 -2" ] gh pr merge 7`)? The reader then gives the runner's record and
# one record from each later word on, and the ones that start before the count closes are no
# command: the shell works the count out. Such a record is the tail of the runner's record,
# through records that are tails too, and holds every closing word of the count that the
# runner's record holds, so a record that starts behind the first of them is not passed over.
mt__handed_in_count() {  # $1 = a record of the reading held
  local j first mine="${PS__R_TEXT[$1]}" w=-1 a=0 b=0 x
  mine="${mine#"${mine%%[![:space:]]*}"}"
  [ -n "$mine" ] || return 1
  first="${PS__M_FIRST[$PS__HIT]}"; j=$(($1 - 1))
  while [ "$j" -ge "$first" ]; do
    case "${PS__R_TEXT[$j]}" in *"$mine") ;; *) return 1 ;; esac
    if [ -n "${PS__R_WRAP[$j]}" ]; then w="$j"; break; fi
    j=$((j - 1))
  done
  [ "$w" -ge 0 ] || return 1
  ps__words_at "$w"
  for x in ${PS__W[@]+"${PS__W[@]}"}; do case "$x" in ']'|'))') a=$((a + 1)) ;; esac; done
  ps__words_at "$1"
  for x in ${PS__W[@]+"${PS__W[@]}"}; do case "$x" in ']'|'))') b=$((b + 1)) ;; esac; done
  [ "$a" -gt 0 ] && [ "$a" = "$b" ]
}

# Is the shell, interpreter, eval or source at one word of PS__W handed something to run? A
# shell's name is a word of many commands that run no shell (`which bash`, `brew install bash`,
# `docker exec -it box sh`), and a shell handed nothing reads its input, which every reading
# refuses. So it counts as a run only where a word behind it is no option and no place its
# output goes (its script file, the text of -c, what eval is told), or where its input is
# written on the command. Input that comes down a pipe is not seen here.
mt__handed_runs() {  # $1 = the word's place in PS__W, $2 = how many words PS__W holds
  local j=$(($1 + 1))
  while [ "$j" -lt "$2" ]; do
    case "${PS__W[$j]}" in
      '<'*|[0-9]'<'*) return 0 ;;
      '>'|'>>'|'>|'|'&>'|'&>>'|[0-9]'>'|[0-9]'>>') j=$((j + 2)) ;;
      '>'*|'&>'*|[0-9]'>'*|-*) j=$((j + 1)) ;;
      *) return 0 ;;
    esac
  done
  return 1
}

# One word written so that a shell reads it back as that word. A word that holds a $ or a
# backquote keeps it live inside double quotes, so the readings that fill a variable in still
# find it.
mt__handed_quote() {  # $1 = a word
  local w="$1"
  case "$w" in
    '') MT__HANDED_Q="''" ;;
    *'$'*|*'`'*) w="${w//\\/\\\\}"; w="${w//\"/\\\"}"; MT__HANDED_Q="\"$w\"" ;;
    *"'"*) printf -v MT__HANDED_Q '%q' "$w" ;;
    *[!A-Za-z0-9_./:=@%+,-]*) MT__HANDED_Q="'$w'" ;;
    *) MT__HANDED_Q="$w" ;;
  esac
}

# What the program at one record is handed that may be a command of its own, into MT__HANDED,
# each as <kind> 0x1f <text>: merge, push or script with the words from one of them on, written
# as a command; line with a string su runs; run where a package script named merge is run;
# tool with the words from one that holds the letters of gh or of git on, which is a command
# of that program's only where mt__handed_reads says so. The program's name into
# MT__HANDED_NAME. Fails where the record has a reading of its own or is handed none. $2 is
# what the caller asks about: merge (the words from a curl, wget or npm on, and those that may
# be gh's), push (those that may be git's), script, or any for both, and each also gets the
# words from a shell, another interpreter, eval or source on where it is handed something to
# run, which is all that script gets.
#
# No program handed words: a program of MT_RUNS_NO_WORD. A group in parentheses behind a
# modifier (`noglob ( gh pr merge 7 )`), which no shell runs. A record that starts inside a
# runner's count (mt__handed_in_count). A record that only sets names (`out=$(run "$x")`) runs
# nothing of its own, and what stands in its substitution has records of its own. The same
# holds for the words of a substitution inside a command, which are passed over to where it
# closes. And for, select, case, [[ and (( are the shell's own words for a list, a choice and a
# test: the shell runs none of the words they are written with. A redirection is no program,
# so a record whose first word is one (the reader passes a redirection in front of a command
# over, and a record that still starts with one was read by nothing that does) is handed
# nothing, and among the words a redirection and the file it names are passed over: the file
# is never a word the program is handed (`tool > git push` writes to a file named git).
mt__handed_at() {  # $1 = a record of the reading held, $2 = merge | push | script | any
  local at n k j w base text kind su=0 inside="" file=0
  MT__HANDED=(); MT__HANDED_NAME=""
  # A name in capitals the reader marks (capitals_field) is a program handed words like any other.
  case "${PS__R_TOOL[$1]}" in ''|capitals$'\x1d'*) ;; *) return 1 ;; esac
  [ -n "${PS__R_CMD[$1]}" ] || return 1
  # The one wrapper read here is a program named by a path, which the reader records as a
  # script file run by it.
  case "${PS__R_WRAP[$1]}" in ''|direct$'\x1d'*) ;; *) return 1 ;; esac
  case "${PS__R_WORDS[$1]}" in *$'\x1f'*) ;; *) return 1 ;; esac
  ps__words_at "$1"
  at="${PS__R_AT[$1]:-0}"; n=${#PS__W[@]}
  [ "$((at + 1))" -lt "$n" ] || return 1
  MT__HANDED_NAME="${PS__W[$at]}"
  case "$MT__HANDED_NAME" in for|select|case|'[['|'((') return 1 ;; esac
  case "${PS__R_CMD[$1]}" in '('*) return 1 ;; esac
  ! ps__redirection "$MT__HANDED_NAME" || return 1
  [ -n "${PS__R_WRAP[$1]}" ] || ! mt__handed_inert "$MT__HANDED_NAME" || return 1
  [ "${MT__HANDED_NAME##*/}" != su ] || su=1
  k=$((at + 1))
  while [ "$k" -lt "$n" ]; do
    w="${PS__W[$k]}"; base="${w##*/}"
    # Inside a substitution: its words are a command of their own, read where the reader cut it.
    if [ -n "$inside" ]; then
      case "$w" in *"$inside"*) inside="" ;; esac
      k=$((k + 1)); continue
    fi
    # The file a redirection names, which may open a substitution of its own.
    if [ "$file" = 1 ]; then
      file=0
      case "$w" in
        *'$('*')'*|*'`'*'`'*) ;;
        *'$('*) inside=")" ;;
        *'`'*) inside='`' ;;
      esac
      k=$((k + 1)); continue
    fi
    case "$w" in '<('*|'>('*) ;; *)
      if ps__redirection "$w"; then
        file="$PS__REDIR_FILE"
        # `>& out.txt` names its file in the next word as `> out.txt` does.
        case "$w" in *'&') file=1 ;; esac
        k=$((k + 1)); continue
      fi ;;
    esac
    case "$w" in
      *'$('*')'*) ;;
      *'$('*) inside=")"; k=$((k + 1)); continue ;;
      *'`'*'`'*) ;;
      *'`'*) inside='`'; k=$((k + 1)); continue ;;
    esac
    case "$w" in
      *[[:space:]]*)
        [ "$su" = 0 ] || MT__HANDED[${#MT__HANDED[@]}]="line"$'\x1f'"$w"
        k=$((k + 1)); continue ;;
    esac
    kind="$2"
    case "$base" in
      run|run-script)
        case "$2" in
          merge|any) [ "${PS__W[$((k + 1))]-}" != merge ] || MT__HANDED[${#MT__HANDED[@]}]="run"$'\x1f' ;;
        esac
        k=$((k + 1)); continue ;;
      curl|wget|npm) case "$2" in merge|any) ;; *) k=$((k + 1)); continue ;; esac ;;
      *) case " $MT_INTERPRETERS eval source " in
           *" $base "*) mt__handed_runs "$k" "$n" || { k=$((k + 1)); continue; } ;;
           *)
             # Only a word holding the letters can open a command the reader names by them,
             # which keeps the reader from being asked about every word.
             kind=""
             case "$2" in
               merge) case "$w" in *gh*) kind=tool ;; esac ;;
               push) case "$w" in *git*) kind=tool ;; esac ;;
               any) case "$w" in *gh*|*git*) kind=tool ;; esac ;;
             esac
             [ -n "$kind" ] || { k=$((k + 1)); continue; } ;;
         esac ;;
    esac
    text=""; j="$k"
    while [ "$j" -lt "$n" ]; do
      mt__handed_quote "${PS__W[$j]}"; text+="${text:+ }$MT__HANDED_Q"
      j=$((j + 1))
    done
    MT__HANDED[${#MT__HANDED[@]}]="$kind"$'\x1f'"$text"
    k=$((k + 1))
  done
  [ "${#MT__HANDED[@]}" -gt 0 ] || return 1
  if mt__handed_in_count "$1"; then MT__HANDED=(); return 1; fi
  return 0
}

# Is a text handed on (a tool entry of mt__handed_at) a command of gh's or of git's? The shared
# reader says, of the text read as a command of its own, so a runner it follows, an option in
# front of the subcommand and the program by its path count as they do typed. A text nothing
# can read counts, which refuses more. Never asked inside a walk of a reading: it reads.
mt__handed_reads() {  # $1 = a text, $2.. = gh | git
  local text="$1" i end tool
  shift
  ps__read "$text"
  [ "$?" -ne 1 ] || return 0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    for tool in "$@"; do
      if ps_runs_at "$tool" "$i" "" || [ -n "$PS_RUN_SUB" ]; then return 0; fi
    done
    i=$((i + 1))
  done
  return 1
}

# The functions the reading held defines, into MT__FN_DEFS, and those of them that run the words
# they are called with, into MT__FN_HANDS, each a list with a blank either side of every name.
# What makes a function one that does is read from its commands, never from how its arguments
# are spelled: a command whose own name is a variable (`"$@"`, `$G`, `"${a[@]}"`, an eval of
# one), a git command whose subcommand the shell fills in, its own arguments handed on behind a
# program with git, gh, a client or a shell among them, or handed to a function that does any
# of these.
#
# A command is a function's from its header to the brace that closes its body, counted by the
# braces that open in front of a command and the ones a command opens on. The header of a
# function whose body is a subshell is named on the reading's first command, so every command
# counts for it, which refuses more, and a header that opens no brace is given the commands up
# to the next header.
MT__FN_DEFS=" "; MT__FN_HANDS=" "; MT__FN_READ=0
mt__fn_scan() {
  local i first end mv mark near firsts="" hand sub e k n w depth=0 opens edges="" fname text loose=""
  local -a own=() from=() fm=() asks=() askers=()
  mt__fn_names
  MT__FN_DEFS="$MT__FN_NAMES"; MT__FN_HANDS=" "; MT__FN_READ=0
  first="${PS__M_FIRST[$PS__HIT]}"; end=$((first + PS__M_COUNT[PS__HIT])); i="$first"
  while [ "$i" -lt "$end" ]; do
    mv="${PS__R_MOVE[$i]-}"; hand=0; fname=""; opens=0; fm=()
    text="${PS__R_TEXT[$i]}"
    case "${text#"${text%%[![:space:]]*}"}" in
      '}'*) [ "$depth" -eq 0 ] || depth=$((depth - 1)) ;;
    esac
    # Each brace that opens in front of the command opens a body, the function's own or a group
    # inside the one around it. What stands in front is the record's text less its command.
    case "$text" in
      *'{'*)
        [ -z "${PS__R_CMD[$i]}" ] || text="${text%"${PS__R_CMD[$i]}"*}"
        read -r -a from <<< "$text"
        for w in ${from[@]+"${from[@]}"}; do
          case "$w" in *'{') opens=$((opens + 1)) ;; esac
        done ;;
    esac
    case "$mv" in
      *F:*)
        while [ -n "$mv" ]; do
          mark="${mv%%$'\x1d'*}"
          case "$mark" in
            F:?*) fm[${#fm[@]}]="${mark#F:}" ;;
            V:*) hand=1 ;;
          esac
          case "$mv" in *$'\x1d'*) mv="${mv#*$'\x1d'}" ;; *) mv="" ;; esac
        done ;;
      V:*|*$'\x1d'V:*) hand=1 ;;
    esac
    # The record's own header is named first, and on the reading's first record the headers of
    # the functions whose body is a subshell after it. A header there that opens no brace is
    # one of those.
    if [ "${#fm[@]}" -gt 0 ]; then
      k=0
      if [ "$i" != "$first" ] || [ "$opens" -gt 0 ]; then fname="${fm[0]}"; k=1; fi
      if [ "$i" = "$first" ]; then
        while [ "$k" -lt "${#fm[@]}" ]; do firsts+="${fm[$k]} "; k=$((k + 1)); done
      fi
    fi
    k=0
    while [ "$k" -lt "$opens" ]; do
      depth=$((depth + 1)); own[$depth]="${fname:-${own[$((depth - 1))]-}}"
      k=$((k + 1))
    done
    # A header that opens no brace has a body the braces do not bound (`f() if ...; fi`), so
    # the commands up to the next header count for it.
    if [ -n "$fname" ]; then
      loose=""
      [ "$depth" -gt 0 ] && [ "${own[$depth]-}" = "$fname" ] || loose="$fname"
    fi
    near="$fname"
    [ -n "$near" ] || { [ "$depth" -eq 0 ] || near="${own[$depth]-}"; }
    [ -n "$near" ] || near="$loose"
    case "${PS__R_TOOL[$i]}" in
      git$'\x1d'*)
        sub="${PS__R_TOOL[$i]#git$'\x1d'}"
        case "${sub%%$'\x1d'*}" in *'$'*|*'`'*) hand=1 ;; esac ;;
      ''|capitals$'\x1d'*)
        if [ -z "${PS__R_WRAP[$i]}" ]; then
          case "${PS__R_WORDS[$i]}" in
            *'$@'*|*'$*'*|*'${@'*|*'${*'*|*'$'[0-9]*|*'${'[0-9]*)
              if mt__handed_at "$i" any; then
                for e in "${MT__HANDED[@]}"; do
                  case "$e" in
                    tool$'\x1f'*)
                      if [ -n "$near$firsts" ]; then
                        asks[${#asks[@]}]="${e#*$'\x1f'}"; askers[${#askers[@]}]="${near:+$near }$firsts"
                      fi ;;
                    *) hand=1 ;;
                  esac
                done
              fi
              if [ "$hand" = 0 ] && [ -n "$near$firsts" ]; then
                ps__words_at "$i"
                edges+="$near $firsts"$'\x1f'"${PS__W[${PS__R_AT[$i]:-0}]-}"$'\n'
              fi ;;
          esac
        fi ;;
    esac
    [ "$hand" = 0 ] || MT__FN_HANDS+="${near:+$near }$firsts"
    i=$((i + 1))
  done
  # Whether the words a function hands on stand behind gh or git is asked only now: the
  # reader's answer for one text could drop the reading the walk above stood on, so a caller
  # that reads on from that reading asks for it again (MT__FN_READ).
  k=0
  while [ "$k" -lt "${#asks[@]}" ]; do
    MT__FN_READ=1
    if mt__handed_reads "${asks[$k]}" gh git; then MT__FN_HANDS+="${askers[$k]}"; fi
    k=$((k + 1))
  done
  # A function that calls one that runs its words, with its own arguments, does so too.
  k=0
  while [ "$k" -lt 8 ] && [ -n "$edges" ]; do
    n=0
    while IFS= read -r e; do
      [ -n "$e" ] || continue
      case "$MT__FN_HANDS" in *" ${e#*$'\x1f'} "*) ;; *) continue ;; esac
      read -r -a from <<MTFROM
${e%%$'\x1f'*}
MTFROM
      for w in ${from[@]+"${from[@]}"}; do
        case "$MT__FN_HANDS" in *" $w "*) ;; *) MT__FN_HANDS+="$w "; n=1 ;; esac
      done
    done <<MTEOF
$edges
MTEOF
    [ "$n" = 1 ] || break
    k=$((k + 1))
  done
}

mt__route_handed() {  # $1 = the program, $2 = merge | run
  MT_ROUTE_KIND=handed; MT__HANDED_BY="$1"
  case "$2" in
    run) MT_ROUTE_WHY="this command merges a pull request with the package script named merge handed to $1, in a form no gate reads: run merge is how a repository's own merge tool is started, and only npm run merge, with nothing between those words, is read as that tool. Behind an option of the runner's, or behind another program, where it runs and which pull request it merges cannot be read. Run it as npm run merge -- <number> from the repository's own folder, or merge with gh pr merge <number> --repo <owner>/<name>." ;;
    *) MT_ROUTE_WHY="this command merges a pull request with the merge handed to $1, a program or function no gate reads: the merge's words stand behind it as its own words, so whether it runs them, in which folder and as whom cannot be read, and no gate can judge the pull request or hold the merge to the commit it judged. Write the merge itself as the command: gh pr merge <number> --repo <owner>/<name>." ;;
  esac
}

# A script file run behind a program no reading names (`arch -arm64 bash ./ship.sh`, `g() { "$@";
# }; g bash ./ship.sh`, `su -c 'bash ./ship.sh'`) holds none of a merge's words, and the reader
# finds a script only where the program that runs it is the command's own. The words handed on
# from a shell, another interpreter, eval or source are read here as a command of their own by
# the script route, and the command is refused where the file they run merges or pushes to the
# default branch. Only for the command itself: a script's own commands are not read this way.
mt__handed_script_route() {  # $1 = command
  local rc i end seg k=0
  local -a texts=() names=()
  [ -n "$MT_SESSION_DIR" ] || return 1
  case "$1" in *sh*|*python*|*eval*|*source*) ;; *) return 1 ;; esac
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || return 1
  set --
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    if mt__handed_at "$i" script; then
      for seg in "${MT__HANDED[@]}"; do
        texts[${#texts[@]}]="${seg#*$'\x1f'}"; names[${#names[@]}]="$MT__HANDED_NAME"
      done
    fi
    i=$((i + 1))
  done
  # Each is read only now: reading one inside the loop could drop the reading the loop stands on.
  while [ "$k" -lt "${#texts[@]}" ]; do
    if mt__script_route "${texts[$k]}"; then
      MT_ROUTE_KIND=handed; MT__HANDED_BY="${names[$k]}"
      MT_ROUTE_WHY="this command runs a script file with its run handed to ${names[$k]}, a program or function no gate reads, so in which folder and as whom the file runs cannot be read. Read as a command of its own: $MT_ROUTE_WHY"
      return 0
    fi
    k=$((k + 1))
  done
  MT_ROUTE_KIND=""; MT_ROUTE_WHY=""
  return 1
}

# Does the command merge by a route no gate can judge? Returns 0 with MT_ROUTE_KIND (variable, http,
# script, push, handed, rest) and MT_ROUTE_WHY, the sentence a gate refuses with; 1 when it does
# not. The answer is kept for the command and the session directory it was asked with.
mt__unread_route() {  # $1 = command
  local key="$MT_SESSION_DIR"$'\x1f'"$1"
  if [ "$MT__ROUTE_CMD" = "$key" ] && [ -n "$1" ]; then return "$MT__ROUTE_RC"; fi
  MT_ROUTE_KIND=""; MT_ROUTE_WHY=""
  # A git command whose subcommand nothing places is asked last, so a command another route
  # refuses keeps that route's sentence (mt__git_unplaced_route, claude-config#5456).
  mt__unread_route_find "$1" || mt__script_route "$1" || mt__push_route "$1" || mt__handed_script_route "$1" || mt__rtk_route "$1" || mt__names_route "$1" || mt__gh_unread_route "$1" || mt__ways_untried_route "$1" || mt__git_unplaced_route "$1"
  MT__ROUTE_RC=$?
  MT__ROUTE_CMD="$key"
  return "$MT__ROUTE_RC"
}

mt__unread_route_find() {  # $1 = command
  mt__might_merge "$1" || mt__may_send_document "$1" || mt__may_build "$1" || return 1
  mt__unread_route_walk "$1"
}

# A document curl or wget sends to a GraphQL address from a file holds the merge's words where the
# command holds none, so a command naming a client and graphql is read whatever else it spells.
mt__may_send_document() {  # $1 = command
  case "$1" in *graphql*) mt__names_client "$1" ;; *) return 1 ;; esac
}

# A merge endpoint whose number is a variable or a substitution nothing fills in
# (.../pulls/$N/merge, .../pulls/$(gh pr view ...)/merge) is no endpoint to any reading: the number
# is not one, and an unquoted substitution is cut into words at its spaces. Into MT__NUMBERED goes
# the command with a number standing in that place, so the words around it say whether it merges,
# and into MT__NUMBER_WORD what stood there. Only where that place is variables, substitutions and
# plain characters and nothing else: a body that merely ends like the endpoint is left alone.
mt__endpoint_numbered() {  # $1 = one command as written, on one line
  local rest tail seg re='^(\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]*\}|\$\([^()]*\)|`[^`]*`|[A-Za-z0-9_."-])+$'
  MT__NUMBERED=""; MT__NUMBER_WORD=""
  case "$1" in */pulls/*/merge*) ;; *) return 1 ;; esac
  # Cut by the shortest removal from the front and by lengths: a longest removal tries every
  # place in a long text.
  rest="${1#*/pulls/}"; tail="${rest#*/merge}"
  seg="${rest:0:$(( ${#rest} - ${#tail} - 6 ))}"
  case "$seg" in *'$'*|*'`'*) ;; *) return 1 ;; esac
  [[ "$seg" =~ $re ]] || return 1
  MT__NUMBERED="${1:0:$(( ${#1} - ${#rest} ))}0/merge$tail"; MT__NUMBER_WORD="$seg"
}

# The reading mt__unread_route_find makes, for a text already known to be worth it. mt__script_route
# asks it of a script's commands, which may hold no merge's word of their own where the command that
# runs the script does (`gh "$@"` in a script told `pr "$(cat verb)" 7`, words the script reading
# could not fill in).
mt__unread_route_walk() {  # $1 = command
  local rc i start end cmd first rest k name sub act word seg client c2 val cut next plain
  local -a hc=() hn=()
  MT__VARS=(); MT__CANDS=(); MT__CAND_NAMES=(); MT__CAND_KIND=()
  MT__HV_NAMES=(); MT__HV_VALS=(); MT__HV_AT=(); MT__HV_HOT=""
  ps__read "$1"; rc=$?
  if [ "$rc" -eq 1 ]; then
    # Nothing can read the command: the crude cut at every separator, which takes words that are
    # only written out for words that run (L42), with the program in a variable read as gh, or as
    # a client where its words hold a merge endpoint or mutation, or graphql and a body from a
    # file, and no method read.
    cut="$(ps__crude_cut "$1")"
    while IFS= read -r seg; do mt__crude_set "$seg"; done <<MTEOF
$cut
MTEOF
    while IFS= read -r seg; do
      mt_split_assignments "$seg"
      read -r first rest <<MTCRUDE
$MT_REST
MTCRUDE
      if mt__var_word "$first"; then
        if ps_runs_gh "gh $rest" pr merge; then
          mt__route_variable "$first" "the program that runs pr merge"; return 0
        fi
        for client in $MT_HTTP_CLIENTS; do
          if mt__crude_http "$client $rest"; then
            mt__route_variable "$first" "the program sent a merge endpoint, a merge mutation or a GraphQL document from a file"; return 0
          fi
        done
      fi
      if mt__crude_http "$MT_REST"; then return 0; fi
      # The same piece with the variables the command sets filled in, each combination in turn.
      case "$MT_REST" in *'$'*) ;; *) continue ;; esac
      [ "${#MT__HV_NAMES[@]}" -gt 0 ] || continue
      # A piece that is a merge as written is the plain reading's; any other is a merge through
      # a variable where a filling makes it one.
      c2="$MT_REST"; plain=0
      mt__is_pr_merge_read "$c2" && plain=1
      MT__CH_NAMES=(); MT__CH_PICK=(); MT__CH_COUNT=(); MT__FILL_RUNS=0
      while :; do
        mt__fill_word "$c2"
        [ "${#MT__CH_NAMES[@]}" -gt 0 ] || break
        if mt__crude_http "$MT__FILLED"; then return 0; fi
        if [ "$plain" -eq 0 ] && mt__is_pr_merge_read "$MT__FILLED"; then
          mt__first_var_word "$c2" || :
          mt__route_variable "$MT__VAR_WORD" "the merge, or the program that runs it,"; return 0
        fi
        next=0; mt__fillings_next || next=$?
        case "$next" in
          1) break ;;
          2) mt__crude_client "$MT__FILLED" || break
             mt__route_http "$MT__CLIENT" "it may: its words are built from variables this command sets in more combinations than are read"
             return 0 ;;
        esac
      done
    done <<MTEOF
$cut
MTEOF
    return 1
  fi
  start="${PS__M_FIRST[$PS__HIT]}"; end=$((start + PS__M_COUNT[PS__HIT]))
  # Every value the command gives a name, for the second reading of a curl or wget command and of
  # each rebuilt command. Gathered apart from the ordered values below (MT__VARS), which say what
  # stands in a program's place: these only ever add a reading, so a value set after its use
  # never takes the place of the reading with gh.
  case "$1" in
    *'$'*)
      i="$start"
      while [ "$i" -lt "$end" ]; do mt__hv_gather_at "$i"; i=$((i + 1)); done ;;
  esac
  i="$start"
  while [ "$i" -lt "$end" ]; do
    # A command that only sets names: each plain value is one the names after it may hold.
    if mt__sets_at "$i" mt__var_set; then i=$((i + 1)); continue; fi
    mt__flat "${PS__R_CMD[$i]}"; cmd="$MT__FLAT"
    if mt__endpoint_numbered "$cmd"; then mt__cand "$MT__NUMBERED" "$MT__NUMBER_WORD" numbered; fi
    read -r first rest <<MTEOF
$cmd
MTEOF
    # A substitution as the program runs to its closing bracket or backtick, spaces included.
    case "$cmd" in
      '$('*') '*|'"$('*') '*) first='$( )'; rest="${cmd#*) }" ;;
      '`'*'` '*) first='` `'; c2="${cmd#?}"; rest="${c2#*\` }" ;;
    esac
    if mt__var_word "$first" || [ "$first" = '$( )' ] || [ "$first" = '` `' ]; then
      # A repo's own merge tool run by an interpreter in a variable is already that tool to every
      # reading (mt_is_interpreter, claude-config#584), whether the command sets the variable or
      # not. Filled in and refused here, it would be the tool block-red-merge.sh sends people to,
      # refused by block-red-merge.sh (L109).
      if mt_segment_runs_wrapper "$cmd"; then i=$((i + 1)); continue; fi
      name="$MT__VAR_NAME"
      case "$first" in '$( )'|'` `') name="" ;; esac
      if mt__var_values "$name"; then
        for val in "${MT__VALS[@]}"; do mt__cand "$val $rest" "$first"; done
      else
        mt__cand "gh $rest" "$first"
        # Read with a client in its place too, where its words could be a request to merge: every
        # client's words are read alike, so one stands for all.
        client=""
        case "$rest" in
          */pulls/*|*PullRequest*|*graphql*) client="${MT_HTTP_CLIENTS%% *}" ;;
          *'$'*) [ "${#MT__HV_NAMES[@]}" -eq 0 ] || client="${MT_HTTP_CLIENTS%% *}" ;;
        esac
        [ -z "$client" ] || mt__cand "$client $rest" "$first"
      fi
      # And as it is written, for the reading with every name the command sets filled in: the
      # program word's own quotes are taken off, so an array's words fill in as words.
      case "$first" in
        '$( )'|'` `') ;;
        *) if [ "${#MT__HV_NAMES[@]}" -gt 0 ]; then
             word="$first"
             case "$word" in '"'*'"') word="${word#\"}"; word="${word%\"}" ;; esac
             mt__cand "$word${rest:+ $rest}" "$first" unfilled
           fi ;;
      esac
      # A path that opens on a variable (`$HOME/bin/tool gh pr merge 7`) is a program named by
      # a path as well, so its words are read below too.
      case "${PS__R_WRAP[$i]}" in direct$'\x1d'*) ;; *) i=$((i + 1)); continue ;; esac
    fi
    # A program no reading names, handed words that may be a merge of their own.
    if mt__handed_at "$i" merge && ! mt_segment_runs_wrapper "$cmd"; then
      for seg in "${MT__HANDED[@]}"; do
        case "${seg%%$'\x1f'*}" in
          run) mt__cand "" "$MT__HANDED_NAME" handedrun ;;
          tool) mt__cand "${seg#*$'\x1f'}" "$MT__HANDED_NAME" handedtool ;;
          *) mt__cand "${seg#*$'\x1f'}" "$MT__HANDED_NAME" handed ;;
        esac
      done
    fi
    case "${PS__R_TOOL[$i]}" in
      gh$'\x1d'*)
        if ! ps_runs_at gh "$i" pr merge; then
          sub="$PS_RUN_SUB"; act="$PS_RUN_ACT"; word=""
          case "$sub" in
            *'$'*|*'`'*) word="$sub" ;;
            pr) case "$act" in *'$'*|*'`'*) word="$act" ;; esac ;;
          esac
          if [ -n "$word" ]; then
            # The reader cuts a word at its first closing bracket, so an array is known by its open one.
            case "$word" in
              '$@'|'$*'|*'[@'*|*'[*'*)
                mt__route_variable "$word" "the whole of what gh is told to do"; return 0 ;;
            esac
            mt__var_word "$word"; name="$MT__VAR_NAME"
            if mt__var_values "$name"; then
              for val in "${MT__VALS[@]}"; do mt__cand "$(mt__var_replaced "$cmd" "$name" "$val")" "$word"; done
            elif [ "$word" = "$act" ]; then
              mt__route_variable "$word" "the action gh pr runs, which may be merge"; return 0
            elif [ -n "$name" ]; then
              mt__cand "$(mt__var_replaced "$cmd" "$name" pr)" "$word"
              mt__cand "$(mt__var_replaced "$cmd" "$name" api)" "$word"
            else
              mt__route_variable "$word" "the gh subcommand"; return 0
            fi
          fi
          # Any other word of gh's may hold a name the command sets (the end of a gh api
          # endpoint, a second variable beside the one read above), so the command is read
          # again with them filled in.
          if [ "${#MT__HV_NAMES[@]}" -gt 0 ] && mt__first_var_word "$cmd"; then
            mt__cand "$cmd" "$MT__VAR_WORD" written
          fi
        fi ;;
    esac
    if mt__http_at "$i"; then return 0; fi
    i=$((i + 1))
  done
  [ "${#MT__CANDS[@]}" -lt 2 ] || ps__read_each "${MT__CANDS[@]}"
  k=0
  while [ "$k" -lt "${#MT__CANDS[@]}" ]; do
    c2="${MT__CANDS[$k]}"
    case "${MT__CAND_KIND[$k]}" in
      handed|handedrun|handedtool)
        if [ "${MT__CAND_KIND[$k]}" = handedrun ]; then mt__route_handed "${MT__CAND_NAMES[$k]}" run; return 0; fi ;;
    esac
    # Words that may be gh's are a command handed on only where the shared reader names gh.
    if [ "${MT__CAND_KIND[$k]}" = handedtool ]; then
      if mt__handed_reads "$c2" gh; then MT__CAND_KIND[$k]=handed; else k=$((k + 1)); continue; fi
    fi
    if [ "${MT__CAND_KIND[$k]}" = handed ]; then
      # Words handed to a program: a merge as they stand, or with a name the command sets filled
      # in. The program is what the refusal names, since nothing says it runs them.
      next=1
      if mt__cand_merges "$c2"; then next=0
      else
        case "$c2" in *'$'*) next=0; mt__cand_filled "$c2" || next=$? ;; esac
      fi
      if [ "$next" -ne 1 ]; then mt__route_handed "${MT__CAND_NAMES[$k]}" merge; return 0; fi
      hc[${#hc[@]}]="$c2"; hn[${#hn[@]}]="${MT__CAND_NAMES[$k]}"
      k=$((k + 1)); continue
    fi
    if [ "${MT__CAND_KIND[$k]}" != unfilled ] && mt__cand_merges "$c2" "${MT__CAND_KIND[$k]}"; then
      if [ "${MT__CAND_KIND[$k]}" = numbered ]; then
        mt__route_variable "${MT__CAND_NAMES[$k]}" "the number of the pull request its merge endpoint names"
        return 0
      fi
      if [ "${MT__CAND_KIND[$k]}" != written ]; then
        mt__route_variable "${MT__CAND_NAMES[$k]}" "the merge, or the program that runs it,"
        return 0
      fi
    else
      case "$c2" in
        *'$'*)
          next=0; mt__cand_filled "$c2" "${MT__CAND_KIND[$k]}" || next=$?
          case "$next" in
            0) mt__route_variable "${MT__CAND_NAMES[$k]}" "the merge, or the program that runs it,"
               return 0 ;;
            2) mt__route_variable "${MT__CAND_NAMES[$k]}" "a command built from variables this command sets in more combinations than are read, which may be a merge,"
               return 0 ;;
          esac ;;
      esac
    fi
    k=$((k + 1))
  done
  # The words handed to a program are then walked as a command of their own, so what is refused
  # typed (`gh pr $ACT 7`, a merge behind a second program) is refused handed. Last, and from
  # lists of this call's own: the walk of one starts the lists above again. One walk deep: the
  # words are handed on from every word that can start a command, so a walk beneath this one
  # would read nothing this one is not handed, once for every way of cutting the words.
  [ "$MT__HANDED_IN" = 0 ] || return 1
  local MT__HANDED_IN=1
  k=0
  while [ "$k" -lt "${#hc[@]}" ]; do
    if mt__unread_route_walk "${hc[$k]}"; then mt__route_handed "${hn[$k]}" merge; return 0; fi
    k=$((k + 1))
  done
  return 1
}

# ---- a merge inside a script file the command runs (claude-config#3772) ----
# `bash ./ship.sh`, `./ship.sh` and `source ./ship.sh` hold none of a merge's words, so every reading
# above answers no, and each passed every gate while ship.sh ran gh pr merge. The script files a
# command runs are read here: each shell script lib/shell-words.py can open (every_command,
# script_text: handed to a shell, run by its path, or sourced, and the scripts those run in turn),
# asked the same questions a typed command is asked (mt__is_pr_merge_read, mt__runs_wrapper,
# mt__unread_route_walk). One that merges makes the command a merge whose pull request is untold,
# refused with a sentence naming the file, as a variable or curl is.
#
# ASKED ONLY WITH THE SESSION'S DIRECTORY (MT_SESSION_DIR, which mt_is_pr_merge and mt_runs_merge
# take): a script's relative name means nothing without it, and a caller that hands none is answered
# about the command as written, at the cost it always had.
#
# ONE SCRIPT MAY MERGE: lib/merge-when-ready.sh beside this file, which asks every merge gate itself
# before it merges. It is known by being that file on disk (the same file by any path or link),
# never by its name, so a script named merge-when-ready.sh anywhere else is read as any script is.
# A script that runs it is running that one merge, and is not refused for it.
#
# A repository's own merge tool run as the command (MT_MERGE_TOOLS, mt_segment_runs_wrapper) keeps
# the reading it has, in which the gates judge its pull request; run from inside another script it
# is a merge in a script. The tool is the file at its declared path beneath a folder holding .git
# (the same file by any link), never a file of its name, and it is left unread only in a command
# that reading takes for the tool's merge: the tool sourced, behind a shell's flag, or without the
# flag it merges by is read as any script is, since no gate would judge a merge it made.
#
# The script's commands are cut by the reader's python, which hands back only the ones a merge
# could be read from: each that names a merge, each plain assignment, each gh command holding a
# variable, each command whose program is a variable where an assignment names a merge, curl or
# wget sent to a GraphQL address, and, where an assignment names a merge, curl or wget holding a
# variable with every assignment beside it. The questions are then asked of those, so a script of
# thousands of lines costs the reading of a few.
#
# GH HANDED ALL AN ARRAY OR "$@" HOLDS (`gh "${args[@]}"`, `gh "$@"` in a function that wraps gh) is
# handed back as each command those words can make, where the words can be read, so a script that
# wraps gh is a merge only when something hands that gh a merge's words:
#
#   an array   every NAME=(...) in the file, with every choice of the NAME+=(...) beside it, since
#              which of them run is not read; only when nothing else in the file writes the name
#   "$@"       at the top level, the words each command that runs the file hands it (a file sourced
#              at the top level has the words of the text that sources it); inside a function, the
#              words of each call of it in any text read, the command itself included, and of each
#              command whose program is a variable, which may be a call of it; in both, the words
#              of each `set` beside it, and after a `shift` each of those with words dropped from
#              the front. The function a command sits in is read off the braces the reader hands
#              back as commands, and where they do not pair, every function the file defines counts
#
# A NUMBERED WORD ($1, ${2}) in a line handed back, an assignment or a command, is filled in from
# those same lists of words where the shell would fill it in (not inside single quotes), and the
# filled line is handed back beside it where it names a merge outside what single quotes hold
# (`endpoint="$1"` in a script run with a pull request's merge address). Where the lists cannot
# be read the line stands as written, a variable nothing here sets. So does a line holding a
# substitution, whose inner commands are lines of their own: a copy of a whole program in a quoted
# word for each call of its function would be one more long line for every reading.
#
# Where the words cannot be read the command is handed back as written, and the walk refuses it as
# gh handed words nothing can read: a substitution among them, an array written any other way or
# with more additions than MAX_APPENDS, a function handed to another command by name or named
# inside a word, a file sourced inside a function, and a subcommand that is itself a variable. The
# rebuilt command is then read as the same command written out would be, no more and no less.
#
# NOT READ: a script file that is not there when the gates run, one over the reader's size limit, a
# name holding a variable, a program no shell reads (python, node, a compiled program), a script
# that runs its own arguments as a command, and a script handed to a shell told only to check its
# syntax, since none of the file runs: `-n` alone or in a cluster with e, f, u, v or x, or
# `-o noexec`, where every word between the shell and the file is one of those, a flag of those
# letters written with a plus, `-o` or `+o` with errexit, nounset, pipefail, xtrace, verbose or
# posix, or a closing `--`. Any other word there (another flag, a long option, a quoted word, a
# later `+n` or `+o noexec`) leaves the file a run.
#
# OTHER WAYS OF RUNNING A FILE. Read as the file run by its path is: a shell fed the file on its
# input, or handed it with its input redirected (fed_file), and a name written as a pattern, read
# as every file it matches up to MAX_MATCHES. Refused unread (mt__route_script_unread), in the
# command as typed only, which is where the forms were counted and found rare (README):
# a shell whose commands come down a pipe, from a here document, a here string or a process
# substitution; commands taken out of a file by a substitution and handed to eval or a shell; a
# shell on a file that find or xargs names only as it runs; a file the command writes from
# another program's output and then runs, sources or feeds a shell (the reader's handed_unread;
# one it writes with echo, printf or a here document is read, as the reader gives its commands).
# Refused wherever it is: a script file run beneath as many others as are read (the reader's
# MAX_DEPTH). Not read: a script run by make or npm, one on PATH named with no folder, a file the
# command writes with cp, mv or a download before it runs it, and the refused forms inside a
# script file.
#
# With no python3, or a reader that fails, each script is judged by its words: one that names a
# merge anywhere is refused, which is more scripts than merge wherever the file is found (L42).
# There the file is the first word after the shell that is no option, and after an option that
# takes a value (`-o errexit`, `+O extglob`, `--rcfile <file>`) both the word after it and the
# word after that are read as files. So `-n` or `-o noexec` before a script is refused like a
# run. A shell whose commands come down a pipe or out of a substitution names no file in its first
# words, so the cut finds none: what the cut leaves is read by its letters (mt__names_route),
# where a file named anywhere in the command is one it could run.
MT_SESSION_DIR=""
MT_MERGE_HELPER="$_MT_LIB/merge-when-ready.sh"

mt__route_script() {  # $1 = the script file, $2 = how it merges
  MT_ROUTE_KIND=script
  MT_ROUTE_WHY="this command runs the script file $1, which merges a pull request ($2). A merge inside a script is one no gate reads: nothing has read the pull request's checks, its lessons review or its changelog record, and nothing holds the merge to the commit it judged. Run the merge as a command of its own, gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>, which asks every gate itself, and run the rest of the script without it."
}

mt__holds_zsh_file_word() {
  local at_a_word_start='(^|[[:space:];&|(<>])=\(' in_a_parameter_word='\$\{.*=\('
  [[ "$1" =~ $at_a_word_start || "$1" =~ $in_a_parameter_word ]]
}

mt__script_route() {  # $1 = command
  local rc i end ran=0 out rec path text how k row tools="" named=0 runs="" seg dirs ptext ukind="" uwhat=""
  local -a paths=() texts=() pdirs=() ptexts=()
  MT__CRUDE_LEFT=""
  [ -n "$MT_SESSION_DIR" ] || return 1
  case "$1" in */*|*sh*|*source*|*eval*|*.[[:space:]]*) ;; *) return 1 ;; esac
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || { mt__script_route_crude "$1"; return; }
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    case "${PS__R_WRAP[$i]}" in *$'\x1d'*) ran=1; break ;; esac
    i=$((i + 1))
  done
  [ "$ran" -eq 1 ] || mt__holds_zsh_file_word "$1" || return 1
  for row in "${MT_MERGE_TOOLS[@]}"; do
    row="${row%%|*}"; tools="$tools $row"
    case "$1" in *"${row##*/}"*) named=1 ;; esac
  done
  # A merge tool is left unread only as the file at its declared path, in a command the tool
  # reading takes for the tool's merge (mt_segment_runs_wrapper): there the gates judge its pull
  # request. A file of its name anywhere else, and the tool run any other way, is read as any
  # script is.
  if [ "$named" -eq 1 ]; then
    while IFS= read -r seg; do
      if mt_segment_runs_wrapper "$seg"; then runs+="$seg"$'\n'; fi
    done <<MTEOF
$(mt_command_segments "$1")
MTEOF
  fi
  # The command goes in on stdin, never the environment, which a long command can outgrow, and the
  # tool runs on a descriptor of their own for the same reason.
  # -B: loading shell-words.py as a module would otherwise leave a bytecode cache in the hooks' lib/.
  out="$(printf '%s' "$1" | MT_SCRIPT_CWD="$MT_SESSION_DIR" MT_SCRIPT_HELPER="$MT_MERGE_HELPER" MT_SCRIPT_TOOLS="$tools" MT_SCRIPT_CLIENTS="$MT_HTTP_CLIENTS" MT_SCRIPT_READER="$MT_SHELL_WORDS" python3 -B -c '
import glob, importlib.util, io, os, re, shlex, sys
cmd = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()
cwd = os.environ.get("MT_SCRIPT_CWD", "")
helper = os.environ.get("MT_SCRIPT_HELPER", "")
tools = set(os.environ.get("MT_SCRIPT_TOOLS", "").split())
clients = set(os.environ.get("MT_SCRIPT_CLIENTS", "").split())
spec = importlib.util.spec_from_file_location("shell_words", os.environ["MT_SCRIPT_READER"])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
WORDS = ("merge", "Merge", "enqueuePullRequest")
SETTERS = ("export", "declare", "local", "readonly", "typeset")
def named(text):
    return any(w in text for w in WORDS)
def filled(text):
    return "$" in text or "`" in text
def is_helper(path):
    try:
        return bool(helper) and os.path.samefile(path, helper)
    except OSError:
        return False
# The commands the tool reading takes for a merge tool run, one a line, as mt_command_segments
# writes them: only in one of those is a tool not read as a script.
try:
    with os.fdopen(3, "rb") as f:
        runs = set(line.strip() for line in f.read().decode("utf-8", "replace").split("\n")) - {""}
except OSError:
    runs = set()
def is_tool(path, rest):
    run = rest.replace("\n", " ").strip()
    words = run.split(None, 1)
    if words and words[0].split("/")[-1] == "rtk":
        run = words[1].strip() if len(words) > 1 else ""
    if run not in runs:
        return False
    real = os.path.realpath(path)
    for tool in tools:
        tail = os.sep + tool
        if real.endswith(tail) and os.path.exists(os.path.join(real[:-len(tail)] or os.sep, ".git")):
            return True
    return False
WHOLE = re.compile(r"^\"?\$(?:([@*])|\{([@*])\}|\{([A-Za-z_][A-Za-z0-9_]*)\[[@*]\]\})\"?$")
FUNC = re.compile(r"(?:^|[;&|{}()\s])(?:function\s+([A-Za-z_][A-Za-z0-9_:.+-]*)|([A-Za-z_][A-Za-z0-9_:.+-]*)\s*\(\s*\))")
FDEF = re.compile(r"^(?:function\s+([A-Za-z_][A-Za-z0-9_:.+-]*)\s*(?:\(\s*\))?|([A-Za-z_][A-Za-z0-9_:.+-]*)\s*\(\s*\))\s*(\{(?=\s|$))?")
DECL = re.compile(r"(?:^|[\s;&|({])(?:local|declare|typeset|readonly)(?:[ \t]+-[A-Za-z]+)*(?:[ \t]+[A-Za-z_][A-Za-z0-9_]*)*[ \t]+$")
REDIR = re.compile(r"^[0-9]*[<>]")
MAX_LINES = 256
MAX_APPENDS = 4
def words(text):
    # The words of one command as written, quotes kept; None where a substitution is in play.
    if "$(" in text or "`" in text or "<(" in text:
        return None
    out, cur, quote, i = [], "", "", 0
    while i < len(text):
        c = text[i]
        if quote:
            cur += c
            if c == "\\" and quote == "\"" and i + 1 < len(text):
                i += 1
                cur += text[i]
            elif c == quote:
                quote = ""
        elif c in "\"\x27":
            quote = c
            cur += c
        elif c == "\\" and i + 1 < len(text):
            cur += c + text[i + 1]
            i += 1
        elif c.isspace():
            if cur:
                out.append(cur)
            cur = ""
        else:
            cur += c
        i += 1
    if quote:
        return None
    if cur:
        out.append(cur)
    return out
def plain(word):
    try:
        got = shlex.split(word)
    except ValueError:
        return None
    return got[0] if len(got) == 1 else None
def quoted(value):
    # One word holding this value. A word with a blank in it is never a subcommand, an action or
    # an endpoint, so a variable inside one is dropped rather than read as a word that could be.
    if "$" in value and any(c.isspace() for c in value):
        value = value.replace("$", "")
    if "$" in value:
        return "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
    return shlex.quote(value)
def whole(word):
    m = WHOLE.match(word)
    return m and (m.group(3) or "@")
def cleaned(toks):
    # The words a command hands on, its redirections left out; None where one cannot be read.
    out, skip = [], False
    for tok in toks:
        if skip:
            skip = False
            continue
        if REDIR.match(tok):
            skip = REDIR.sub("", tok, count=1).lstrip("<>&|") == ""
            continue
        if whole(tok):
            out.append(tok)
            continue
        value = plain(tok)
        if value is None:
            return None
        out.append(quoted(value))
    return out
def run_args(t, name):
    # The words one command hands the script file it runs; None where they cannot be read.
    toks = words(sw.program_field(t)[0])
    if toks is None:
        return None
    for i, tok in enumerate(toks):
        if plain(tok) == name:
            return cleaned(toks[i + 1:])
    return None
FROM_FILE = re.compile(r"\$\(\s*(?:cat\s|<\s*[^<(\s])|`\s*cat\s")
MAX_MATCHES = 32
unread = []
# The texts that hold a git command whose subcommand nothing places (claude-config#5456), which
# mt__git_unplaced then reads: the reader marks one in its field, and a record that runs no git
# by its reading can still be git in capitals or a name in braces no reading works out. Only
# which texts are read for a push hangs on this; the refusal is that function alone.
odd_git = set()
# git as a word of its own, as mt__names_git asks it.
GIT_WORD = re.compile(r"(?:^|[^A-Za-z0-9_.])[Gg][Ii][Tt](?:$|[^A-Za-z0-9_@.:])")
TRAP_HEAD = re.compile(r"(?:(?:builtin|command)\s+)*trap\s")
def git_odd(rest, field, wrapper, why):
    if field.startswith("git\x1d"):
        return field.split("\x1d")[2] not in ("", "own")
    if field:
        return field.startswith("capitals\x1d")
    if wrapper == sw.BRACE and why == sw.WHY_BRACE:
        return True
    # The action of a trap, and a string eval or a shell is handed that is made as the script
    # runs: mt__git_unplaced reads the first as a command of its own and refuses the second.
    return bool(GIT_WORD.search(rest)) and (why == sw.WHY_VARIABLE or bool(TRAP_HEAD.match(rest)))
def fed_file(rest):
    # The script file a shell whose input is redirected runs, where its words say: the file it is
    # handed, or with none the one file its input comes from. None where its commands come down a
    # pipe, from a here document or a here string, or out of a substitution.
    toks = words(rest)
    if toks is None:
        return None
    kept, feeds, i = [], [], 0
    while i < len(toks):
        tok = toks[i]
        i += 1
        if not REDIR.match(tok):
            kept.append(tok)
            continue
        body = tok.lstrip("0123456789")
        fd, target = tok[:len(tok) - len(body)], body.lstrip("<>&|")
        if target == "" and i < len(toks):
            target = toks[i]
            i += 1
        if body[:1] == "<" and fd in ("", "0"):
            feeds.append(None if body[:2] in ("<<", "<&", "<>") else plain(target))
    found = sw.wrapped(" ".join(kept))
    name = sw.script_file(found[2]) if found and found[2] else None
    if name:
        return name
    if found and found[2] == sw.WHY_INPUT and len(feeds) == 1 and feeds[0]:
        return feeds[0]
    return None
ZSH_FILE_WORD = "\x01zsh-file-word-%d\x01"
ZSH_FILE_WORD_HEAD = ZSH_FILE_WORD.split("%")[0]
ZSH_FILE_WORD_GLUED_TO_REDIRECTION = re.compile(r"([<>])=\(")
ZSH_FILE_WORD_MAY_START = re.compile(r"(?:^|[\s;&|(<>])=\(|\$\{[\s\S]*=\(")
ZSH_FILE_WORD_UNREAD = "unread"
def is_zsh_file_word(word):
    return word.startswith(ZSH_FILE_WORD_HEAD)
def holds_zsh_file_word(word):
    return ZSH_FILE_WORD_HEAD in word
def unquoted_parameter_words_holding_a_zsh_file_word(text):
    spans, at = [], 0
    while at < len(text):
        if text[at] == "\\":
            at += 2
            continue
        end = sw._past(text, at)
        if text.startswith("${", at) and "=(" in text[at:end]:
            spans.append((at, end))
        at = end
    return spans
def zsh_file_words_masked(text):
    text = ZSH_FILE_WORD_GLUED_TO_REDIRECTION.sub(r"\1 =(", text)
    parts = []
    try:
        sw.commands(text, parts=parts)
    except sw.Unreadable:
        return None
    spans = set((x[0], x[1]) for p in parts if len(p["scope"]) == 1 for x in p["inner"] if text.startswith("=(", x[0]))
    spans = sorted(spans.union(unquoted_parameter_words_holding_a_zsh_file_word(text)))
    masked, words_as_written, at = [], [], 0
    for start, end in spans:
        if start < at:
            continue
        masked.append(text[at:start] + ZSH_FILE_WORD % len(words_as_written))
        words_as_written.append(text[start:end])
        at = end
    return "".join(masked) + text[at:], words_as_written
def same_string_cut_at_blanks(string, cut_at_blanks, words_as_written):
    if cut_at_blanks is None:
        return False
    if string == cut_at_blanks:
        return True
    try:
        pieces = []
        for word in shlex.split(string):
            if is_zsh_file_word(word):
                pieces.extend(sw.shell_split(words_as_written[int(word[len(ZSH_FILE_WORD_HEAD):-1])]))
            else:
                pieces.append(word)
        return pieces == shlex.split(cut_at_blanks)
    except (ValueError, IndexError):
        return False
def zsh_file_word_readings(rest, why, rd):
    if not ZSH_FILE_WORD_MAY_START.search(rest):
        return []
    as_cut_at_blanks = sw.wrapped(rest)
    masked = zsh_file_words_masked(rest)
    if masked is None:
        return ZSH_FILE_WORD_UNREAD if as_cut_at_blanks else []
    masked, words_as_written = masked
    if not words_as_written:
        return []
    as_zsh_runs_it = sw.wrapped(masked)
    if not as_zsh_runs_it:
        return []
    wrapper, string, reason = as_zsh_runs_it
    if string is None:
        return [] if reason == why and reason != sw.WHY_INPUT else [(masked, wrapper, reason)]
    if not same_string_cut_at_blanks(string, as_cut_at_blanks[1] if as_cut_at_blanks else None, words_as_written):
        return ZSH_FILE_WORD_UNREAD
    return [(sw.program_field(t2)[0].strip(), wrapper2, why2)
            for _, t2, wrapper2, why2, _ in sw.every_command(string, rd) if why2 and ZSH_FILE_WORD_HEAD in t2]
def suite_by_path(name, rd):
    # (full path, text) of a file named as a suite, run by its path, whose first line the shared
    # reader takes to name no shell, so it hands back nothing. The kernel still runs what that line
    # names, which can be bash behind an env with options, so the file is read here and its pushes
    # are judged like any script file. None for any other file, and for one the reader could not
    # have read whatever its first line says.
    if "$" in name or "`" in name:
        return None
    path = os.path.expanduser(name)
    if not os.path.isabs(path):
        if not os.path.isabs(rd or ""):
            return None
        path = os.path.join(rd, path)
    path = os.path.normpath(path)
    base = os.path.basename(path)
    if not (base.startswith("test-") and base.endswith(".sh")):
        return None
    try:
        if not os.path.isfile(path):
            return None
        with open(path, "rb") as f:
            data = f.read(sw.SCRIPT_MAX_BYTES + 1)
    except OSError:
        return None
    if len(data) > sw.SCRIPT_MAX_BYTES or not data.startswith(b"#!"):
        return None
    return path, data.decode("utf-8", "replace")
CHECK_FLAGS = set("nefuvx")
CHECK_NAMES = {"errexit", "nounset", "pipefail", "xtrace", "verbose", "posix"}
def syntax_only(t, name):
    # True when the shell this command hands the file is told only to check its syntax, so none of
    # the file runs. Only the words between the shell and the file are options of the shell, and
    # one of them that is not read here (a flag outside these, an option taking a value, a quoted
    # word) leaves the file a run.
    toks = words(sw.program_field(t)[0])
    if toks is None:
        return False
    vals = [plain(tok) for tok in toks]
    if name not in vals:
        return False
    end = vals.index(name)
    start = next((i for i, v in enumerate(vals[:end]) if v and os.path.basename(v) in sw.SHELLS), None)
    if start is None:
        return False
    on, i = False, start + 1
    while i < end:
        v = vals[i]
        if v is None or v != toks[i]:
            return False
        if v == "--":
            return on and i + 1 == end
        if v in ("-o", "+o"):
            if i + 1 >= end or vals[i + 1] != toks[i + 1]:
                return False
            if vals[i + 1] == "noexec":
                on = v == "-o"
            elif vals[i + 1] not in CHECK_NAMES:
                return False
            i += 2
            continue
        if len(v) < 2 or v[0] not in "-+" or not set(v[1:]) <= CHECK_FLAGS:
            return False
        if "n" in v[1:]:
            on = v[0] == "-"
        i += 1
    return on
def array_values(text, name):
    # Every list of words the text gives an array: each NAME=(...) with every choice of the
    # NAME+=(...) beside it, since nothing here reads which of them run. None where anything else
    # may write the array, or an assignment cannot be read.
    code = "\n".join(l for l in text.split("\n") if not l.lstrip().startswith("#"))
    base, more = [], []
    for m in re.finditer(r"(?<![A-Za-z0-9_])" + re.escape(name) + r"(?![A-Za-z0-9_])", code):
        before, after = code[:m.start()], code[m.end():]
        if after.startswith("=(") or after.startswith("+=("):
            body = after[after.index("(") + 1:]
            quote, j, close = "", 0, -1
            while j < len(body):
                c = body[j]
                if quote:
                    if c == "\\" and quote == "\"":
                        j += 1
                    elif c == quote:
                        quote = ""
                elif c in "\"\x27":
                    quote = c
                elif c == "\\":
                    j += 1
                elif c in "(`":
                    return None
                elif c == ")":
                    close = j
                    break
                j += 1
            if close < 0 or "`" in body[:close] or "$(" in body[:close]:
                return None
            try:
                els = shlex.split(body[:close], comments=True)
            except ValueError:
                return None
            (more if after.startswith("+") else base).append([quoted(e) for e in els])
        elif after[:4] in ("[@]}", "[*]}") and (before.endswith("${") or before.endswith("${#")):
            continue
        elif after[:1] in ("", "\n", " ", "\t", ";") and DECL.search(before):
            continue
        else:
            return None
    if not base or len(more) > MAX_APPENDS:
        return None
    out = []
    for b in base:
        for pick in range(1 << len(more)):
            ws = list(b)
            for k, extra in enumerate(more):
                if pick >> k & 1:
                    ws = ws + extra
            if ws not in out:
                out.append(ws)
    return out
def contexts(ts):
    # The function each command of a text sits in, read off the braces the reader hands back as
    # commands: "" at the top level, and None for every command where the braces do not pair or a
    # function has no brace to open it, so nothing is claimed about a shape this does not follow.
    stack, out, pending, lost = [], [], None, False
    for t in ts:
        s = t.strip()
        m = FDEF.match(s)
        if pending is not None and not s.startswith("{"):
            lost = True
        if m and m.group(3):
            stack.append(m.group(1) or m.group(2))
        elif m:
            pending = m.group(1) or m.group(2)
        elif s == "{" or s.startswith("{ ") or s.startswith("{\t") or s.startswith("{\n"):
            stack.append(pending)
            pending = None
        elif s.startswith("}"):
            if stack:
                stack.pop()
            else:
                lost = True
        inside = [n for n in stack if n is not None]
        out.append(inside[-1] if inside else "")
    if lost or stack or pending is not None:
        return [None] * len(ts)
    return out
# Every text read, by the script file it came from ("" for the command itself): its text, its
# commands and the function each sits in. commands is every command of them all, with the text and
# function it sits in; scripts the words each script file is run with.
texts, commands, scripts, seen, order = {}, [], {}, set(), []
# The folders each script is run in, for the push reading, which is made of the whole script there.
rundirs = {}
VARPROG = re.compile(r"^\"?[$]")
def handed_to(path, trail=()):
    # Every list of words a script file is run with; None among them where one cannot be read. The
    # command itself is handed none.
    if path == "":
        return [[]]
    if path in trail or path not in scripts:
        return [None]
    out = []
    for h in scripts[path]:
        for a in (handed_to(h[1], trail + (path,)) if isinstance(h, tuple) else [h]):
            if a not in out:
                out.append(a)
    return out
def positional(key, here, trail=()):
    # Every list of words "$@" may hold for a command of one text: at the top level the words the
    # file is run with, inside a function the words of each call of it from any text read, in both
    # the words of each set beside it, and after a shift beside it each of those with words dropped
    # from its front. A call that hands on "$@" hands on what that holds where the call sits.
    # Where the function a command sits in is not known, all of these for every function the text
    # defines. None where one of them cannot be read.
    if (key, here) in trail:
        return None
    text, fields, ctx = texts[key]
    out, shifts = [], False
    if here in ("", None):
        handed = handed_to(key)
        if any(a is None for a in handed):
            return None
        out = [list(a) for a in handed]
    for (t, rest, assigns, field), where in zip(fields, ctx):
        head = rest.split(None, 1)
        if not head or (here is not None and where != here):
            continue
        if head[0] == "shift":
            shifts = True
        if head[0] != "set":
            continue
        toks = words(rest)
        if toks is None:
            return None
        k = 1
        while k < len(toks) and toks[k][:1] in ("-", "+"):
            k += 1
            if toks[k - 1] == "--":
                break
        got = cleaned(toks[k:])
        if got is None:
            return None
        if got:
            out.append(got)
    if here != "":
        names = set([here]) if here is not None else set(m.group(1) or m.group(2) for m in FUNC.finditer(text))
        for rest, k2, where in commands:
            # A command whose program is a variable may be a call of the function too. One that
            # names the function any other way (handed to another command, or inside a word) may
            # call it with words nothing here reads.
            if not VARPROG.match(rest) and not any(n in rest for n in names):
                continue
            if FDEF.match(rest) or not any(re.search(r"(?<![A-Za-z0-9_])" + re.escape(n) + r"(?![A-Za-z0-9_])", rest) for n in names) and not VARPROG.match(rest):
                continue
            toks = words(rest)
            if toks is None or not (VARPROG.match(rest) or plain(toks[0]) in names):
                return None
            got = cleaned(toks[1:])
            if got is None:
                return None
            at = [i for i, w in enumerate(got) if whole(w) == "@"]
            if not at:
                out.append(got)
                continue
            subs = positional(k2, where, trail + ((key, here),)) if len(at) == 1 else None
            if subs is None:
                return None
            out = out + [got[:at[0]] + s + got[at[0] + 1:] for s in subs]
    if shifts:
        out = out + [ws[k:] for ws in out for k in range(1, len(ws) + 1)]
    uniq = []
    for ws in out:
        if ws not in uniq:
            uniq.append(ws)
    if len(uniq) > MAX_LINES:
        return None
    return uniq or [[]]
def expanded(rest, key, here):
    # A gh command some of whose words are all an array or "$@" holds: each command it can be,
    # or None where what they hold cannot be read.
    toks = words(rest)
    if toks is None or not any(whole(w) for w in toks):
        return None
    lines = [toks]
    for _ in range(3):
        nxt, changed = [], False
        for ws in lines:
            at = [i for i, w in enumerate(ws) if whole(w)]
            if not at:
                nxt.append(ws)
                continue
            name = whole(ws[at[0]])
            subs = positional(key, here) if name == "@" else array_values(texts[key][0], name)
            if subs is None:
                return None
            changed = True
            for s in subs:
                new = ws[:at[0]] + s + ws[at[0] + 1:]
                if new not in nxt:
                    nxt.append(new)
        lines = [ws for ws in nxt if any(whole(w) for w in ws) or named(" ".join(ws)) or filled(" ".join(ws))]
        if len(lines) > MAX_LINES:
            return None
        if not changed:
            break
    if any(whole(w) for ws in lines for w in ws):
        return None
    for ws in lines:
        # A subcommand that is itself a variable leaves the words unread: no reading of the words
        # after it says what gh is told to do. Which word is the subcommand is the shared reading
        # of gh, and a command it does not read as gh is unread too.
        field = sw.tool_field(" ".join(ws))
        if not field.startswith("gh\x1d") or "$" in field.split("\x1d")[1]:
            return None
    return [" ".join(ws) for ws in lines]
NUMBERED = re.compile(r"[$](?:([1-9])|[{]([1-9][0-9]*)[}])")
HANDED = {}
def shown(line):
    # The line with what single quotes hold, and each escaped character, blanked: the shell fills
    # no numbered word in there. As long as the line, so a place in one is the place in the other.
    out, single, double, k = [], False, False, 0
    while k < len(line):
        c = line[k]
        if single:
            single = c != "\x27"
            c = " "
        elif c == "\\" and k + 1 < len(line):
            out.append(" ")
            k += 1
            c = " "
        elif c == "\x27" and not double:
            single = True
            c = " "
        elif c == "\"":
            double = not double
        out.append(c)
        k += 1
    return "".join(out)
def numbered(line, key, here):
    # One line with each numbered word ($1, ${2}) the shell would fill in, filled in from the words
    # its script or function is run with, once for each list of those words. Only the fillings
    # that name a merge outside what single quotes hold: no other gives the reading a merge it
    # did not have, and a program in a quoted word that names one is in the line as written.
    # Nothing where the words cannot be read, and the line then stands as written, a variable
    # nothing here sets.
    if not NUMBERED.search(line):
        return []
    # A line holding a substitution stands as written too: the commands inside it are lines of
    # their own and are filled in there.
    if words(line) is None:
        return []
    mask = shown(line)
    spots = list(NUMBERED.finditer(mask))
    if not spots:
        return []
    # Asked once for each function of a text: a long script holds a numbered word on most lines.
    if (key, here) not in HANDED:
        HANDED[(key, here)] = positional(key, here)
    subs = HANDED[(key, here)]
    if subs is None:
        return []
    out = []
    for ws in subs:
        got, seen, at = "", "", 0
        for m in spots:
            n = int(m.group(1) or m.group(2))
            word = ""
            if n <= len(ws):
                word = plain(ws[n - 1])
                if word is None:
                    word = ws[n - 1]
            got += line[at:m.start()] + word
            seen += mask[at:m.start()] + word
            at = m.end()
        got += line[at:]
        seen += mask[at:]
        if named(seen) and got not in out:
            out.append(got)
    return out
def reduced(key):
    text, fields, ctx = texts[key]
    def sets(rest, assigns):
        return bool(assigns) if not rest else rest.split(None, 1)[0] in SETTERS
    def client(rest):
        return any(w.strip("\"\x27").split("/")[-1] in clients for w in rest.split())
    assigned = any(named(t) for t, rest, assigns, _ in fields if sets(rest, assigns))
    sends = assigned and any(filled(rest) and client(rest) for t, rest, assigns, _ in fields if not sets(rest, assigns))
    lines = []
    def keep(line):
        lines.append(line)
        lines.extend(numbered(line, key, here))
    for (t, rest, assigns, field), here in zip(fields, ctx):
        if sets(rest, assigns):
            if sends or not filled(t):
                keep(rest or t)
            else:
                lines.extend(numbered(rest or t, key, here))
            continue
        if not rest:
            continue
        first = rest.split(None, 1)[0]
        if field.startswith("gh\x1d") and filled(rest):
            # Where all an array or "$@" holds can be read, the command is each command it can be.
            got = expanded(rest, key, here)
            if got is not None:
                for line in got:
                    keep(line)
                continue
        if named(rest):
            keep(rest)
        elif first.lstrip("\"")[:1] in ("$", "`"):
            if assigned:
                keep(rest)
        elif field.startswith("gh\x1d"):
            if filled(rest):
                keep(rest)
        elif client(rest) and ("graphql" in rest or (sends and filled(rest))):
            keep(rest)
    return "\n".join(lines)
def walk(text, d, depth, me):
    ways_left_untried = []
    every = list(sw.every_command(text, d, ways_left_untried=ways_left_untried))
    if me != "" and ways_left_untried[0]:
        unread.append(("ways-file", me))
    # The commands that run a file the text itself writes from a program output. The file as it
    # is on disk now is not what will run, so such a command is refused unread, in the command
    # as typed (claude-config#4507).
    made = set(r.strip() for r, m in sw.handed_unread(text, d) if m) if me == "" else ()
    fields = []
    for rd, t, wrapper, why, _ in every:
        rest, assigns, field = sw.program_field(t)
        fields.append((t.strip(), rest.strip(), assigns, field))
        if git_odd(rest, field, wrapper, why):
            odd_git.add(me)
    ctx = contexts([f[0] for f in fields])
    texts[me] = (text, fields, ctx)
    for f, here in zip(fields, ctx):
        commands.append((f[1], me, here))
    readings = []
    for (rd, t, wrapper, why, _), f, here in zip(every, fields, ctx):
        readings.append((rd, t, wrapper, why, f[1], here))
        as_zsh_runs_it = zsh_file_word_readings(f[1], why, rd)
        if as_zsh_runs_it == ZSH_FILE_WORD_UNREAD:
            if me == "":
                unread.append(("word", ""))
            continue
        for rest2, wrapper2, why2 in as_zsh_runs_it:
            readings.append((rd, t, wrapper2, why2, rest2, here))
    for rd, t, wrapper, why, rest, here in readings:
        name = sw.script_file(why) if why else None
        if why == sw.WHY_INPUT:
            name = fed_file(rest)
            if name is None:
                if me == "":
                    unread.append(("input", ""))
                continue
        elif why == sw.WHY_VARIABLE and me == "" and FROM_FILE.search(t):
            unread.append(("text", ""))
            continue
        if not name:
            continue
        if name == "{}" or name.startswith("<(") or holds_zsh_file_word(name):
            if me == "":
                unread.append(("found" if name == "{}" else "word" if holds_zsh_file_word(name) else "text", ""))
            continue
        if syntax_only(t, name):
            continue
        if rest in made:
            unread.append(("made", ""))
            continue
        got = sw.script_text(name, rd, wrapper)
        if got is None and wrapper == "direct":
            got = suite_by_path(name, rd)
        founds = [got] if got is not None else []
        if not founds and rd and any(c in name for c in "*?["):
            # A name written as a pattern is every file it matches: the shell runs the first.
            for match in sorted(glob.glob(name if os.path.isabs(name) else os.path.join(rd, name)))[:MAX_MATCHES]:
                got = sw.script_text(match, rd, wrapper)
                if got is not None:
                    founds.append(got)
        if founds and depth >= sw.MAX_DEPTH:
            unread.append(("deep", "%s, run beneath %d other script files" % (name, sw.MAX_DEPTH)))
            continue
        # A sourced file handed no words of its own has the words of the text that sources it, or
        # of the function it is sourced in, which is not read.
        handed = run_args(t, name)
        if wrapper in ("source", ".") and handed == []:
            handed = ("from", me) if here == "" else None
        for found in founds:
            # Asked before the file counts as seen: the same tool run a second way is still to be read.
            if depth == 0 and is_tool(found[0], rest):
                continue
            if found[0] in seen:
                if found[0] in scripts and handed not in scripts[found[0]]:
                    scripts[found[0]].append(handed)
                if found[0] in rundirs and rd not in rundirs[found[0]]:
                    rundirs[found[0]].append(rd)
                continue
            seen.add(found[0])
            if is_helper(found[0]):
                continue
            scripts[found[0]] = [handed]
            rundirs[found[0]] = [rd]
            walk(found[1], rd, depth + 1, found[0])
            order.append(found[0])
def pushing(key):
    # The whole script, where a command of it names a push: a push is judged by the commands before
    # it and the folder each runs in, which a cut to single lines would lose. A name given the
    # value push counts as naming one: it can be the subcommand of git on another line. So does
    # a git command whose subcommand nothing places (git_odd), which names none and may run one.
    text, fields, _ = texts[key]
    return text if key in odd_git or any("push" in rest or "=push" in re.sub("[\"\x27]", "", t) for t, rest, _, _ in fields) else ""
walk(cmd, cwd, 0, "")
out = [(p, reduced(p), pushing(p)) for p in order]
clean = lambda s: s.replace("\x00", " ").replace("\x1d", " ").replace("\x1e", " ").replace("\x1f", " ")
sys.stdout.write("".join(clean(p) + "\x1f" + "\x1d".join(clean(d) for d in rundirs[p]) + "\x1f" + clean(t) + "\x1f" + clean(pt) + "\x1e" for p, t, pt in out if t or pt))
# What the command runs that nothing here can read, the first found: after the scripts, so a
# merge that was read is the one named.
sys.stdout.write("".join("\x1dunread\x1f" + kind + "\x1f" + clean(what) + "\x1f\x1e" for kind, what in unread[:1]))
' 3<<< "$runs" 2>/dev/null)" || { mt__script_route_crude "$1"; return; }
  while IFS= read -r -d $'\x1e' rec; do
    IFS=$'\x1f' read -r -d '' path dirs text ptext <<< "$rec"
    if [ "$path" = $'\x1d'unread ]; then ukind="$dirs"; uwhat="$text"; continue; fi
    case "$ptext" in *$'\n') ptext="${ptext%$'\n'}" ;; esac
    paths+=("$path"); texts+=("$text"); pdirs+=("$dirs"); ptexts+=("$ptext")
  done <<< "$out"
  # Each script is read only now, as mt__unread_route_walk reads its rebuilt commands last: a
  # reading made inside the loop above would be of this function's own input. Where another gate of
  # this tool call has made that reading already, its answer is taken and nothing is walked.
  MT__SHARE_KEY=""
  if [ "${#paths[@]}" -gt 0 ] && mt__share_take "$1"; then return "$MT__SHARE_RC"; fi
  mt__script_walk "$1"; rc=$?
  mt__share_give "$rc"
  return "$rc"
}

# ONE WALK FOR THE GATES OF ONE TOOL CALL (claude-config#4337).
#
# Each merge gate is a process of its own and asks mt__script_route about the same command. Cutting
# the script files into commands is cheap and every gate still does it for itself; the walk of
# those commands (mt__script_walk) is what a long script costs. The first gate to reach the walk
# keeps its answer in a record and a gate that finds the record takes the answer without walking.
# lib/merge-reading-share.py keeps the records, and its header says what one is filed under and
# when one is used: a record that is missing, cut short, altered, old, another reading's or in a
# folder somebody else could write is no record, and the gate walks.
#
# A RECORD IS BOUND TO ONE TOOL CALL. A walk reads more than the script files: a push inside one is
# judged by the checkout as it stands, and a record cannot be filed under what a checkout held. The
# gates of one tool call all ask at the same moment, so the call's id (tool_use_id in the hook
# payload) stands for that moment, and a record is never an answer for another call. A caller that
# hands no payload, or one naming no call, shares nothing and reads as it always did.
#
# THE GATES OF ONE CALL START TOGETHER, so the first to ask claims the reading and the others wait
# for its record: for as long as the claiming process lives and holds its claim, and no longer than
# the two bounds below. The claiming process is known by its number and its start together, so a
# later process given the number of a gate that died is not waited on. A gate whose wait ends
# without a record walks for itself, so a claim left by a gate that died costs the others one look.
#
# THE WAIT IS CHARGED TO THE WAITING GATE'S OWN CLOCK, which its time for reading GitHub is counted
# on as well. A wait for a gate that is reading stands in for this gate's own walk of the same
# script files, which is charged to that clock too and takes at least as long, so it takes from the
# gate nothing the walk would not have. Only a wait that ends with no record is time the walk would
# not have cost: one for a claim that was let go ends at once, which leaves a claim whose process
# lives and is not the reader, and the bounds below are for that.
MT_CALL_PAYLOAD=""
MT__SHARE_DIR=""; MT__SHARE_KEY=""; MT__SHARE_MINE=0; MT__SHARE_RC=1; MT__SHARE_SAID=""
# A gate stops waiting on a reader that lives once its pauses come to MT__SHARE_WAIT_TENTHS tenths
# of a second, or once the gate itself has been running MT__SHARE_WAIT_SECONDS by bash's own clock,
# which counts what each look costs as well: whichever comes first.
#
# HOW LONG. A reader that lives is ahead of any reading a waiting gate could start: the gates start
# together, it has the same script files to walk, and a gate that starts its own walk only adds a
# process to share the processor with. So waiting for it is never slower than reading alone, give
# or take one look, and giving up on it early is what makes a gate slower: every gate that gives up
# walks beside the reader and beside each other, and each walk is slowed by the rest. The
# wait ends at once when the reader is
# gone (mt__share_alive) or lets go of its claim, so the time bound is only for a reader that lives
# and never finishes. It is set as late as leaves MT__SHARE_OWN_READ_SECONDS of the shortest time
# any merge gate is registered with, MT__SHARE_GATE_SECONDS, for the gate's own reading; most
# readings take under a second. test-merge-reading-share.sh holds MT__SHARE_GATE_SECONDS to the
# hooks block.
MT__SHARE_GATE_SECONDS=180
MT__SHARE_OWN_READ_SECONDS=5
MT__SHARE_WAIT_SECONDS=$((MT__SHARE_GATE_SECONDS - MT__SHARE_OWN_READ_SECONDS))
MT__SHARE_WAIT_TENTHS=$((MT__SHARE_WAIT_SECONDS * 10))
# The process a claim names: the gates beside this one wait on it for as long as it lives.
MT__SHARE_PID="$$"
mt__share_pause() { sleep "0.$1"; }  # $1 = tenths of a second, 1 to 9

# True while the process a claim names is the one that made it: a process has that number, and its
# start is the one the claim holds, read as lib/merge-reading-share.py reads it. A number alone can
# have been given to a later process by the time a gate looks.
mt__share_alive() {  # $1 = pid, $2 = its start as the claim holds it
  local now a b c d e
  [ -n "$2" ] || return 1
  kill -0 "$1" 2>/dev/null || return 1
  now="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null)" || return 1
  read -r a b c d e <<< "$now"
  [ "$a $b $c $d $e" = "$2" ]
}

# The record keeper's answer for this reading, into MT__SHARE_SAID: empty when it could not be asked.
mt__share_ask() {  # $1 = command ; the cut's output is mt__script_route's $out
  # The whole pipe is quiet, not the keeper alone: a keeper that is gone leaves printf a closed
  # pipe to complain about.
  MT__SHARE_SAID="$({ printf '%s\0' "$MT_CALL_PAYLOAD" "$MT_SESSION_DIR" "$1" "$out" \
    | python3 -B "$_MT_LIB/merge-reading-share.py" take "$MT__SHARE_DIR" "$_MT_LIB" "$MT__SHARE_PID"; } 2>/dev/null)" || MT__SHARE_SAID=""
}

# True when MT__SHARE_SAID is a record: the route is then set as the walk that wrote it left it,
# with that walk's answer in MT__SHARE_RC.
mt__share_hit() {
  local head="${MT__SHARE_SAID%%$'\n'*}" why
  case "$MT__SHARE_SAID" in "hit "*$'\n'*x) ;; *) return 1 ;; esac
  why="${MT__SHARE_SAID#*$'\n'}"; why="${why%x}"
  case "${head##* }" in
    0) [ -n "$why" ] || return 1
       MT_ROUTE_KIND=script; MT_ROUTE_WHY="$why"; MT__SHARE_RC=0 ;;
    1) [ -z "$why" ] || return 1
       MT_ROUTE_KIND=""; MT_ROUTE_WHY=""; MT__SHARE_RC=1 ;;
    *) return 1 ;;
  esac
}

# 0 when a record of this reading was taken. 1 when the caller must walk, with MT__SHARE_KEY the
# name its answer is to be given under, or empty where nothing is shared.
mt__share_take() {  # $1 = command ; the cut's output is mt__script_route's $out
  local cmd="$1" head key pid start waited=0 tick
  # Held by name from here: bash 3.2 copies a function's arguments for every function it calls.
  set --
  MT__SHARE_KEY=""; MT__SHARE_MINE=0
  [ -n "$MT_CALL_PAYLOAD" ] || return 1
  # Under this Mac's own state, never synced. A folder not named from the root would be looked for
  # in whatever folder the gate runs in, which is a repository's.
  MT__SHARE_DIR="${HOME:+$HOME/.claude/state/merge-readings}"
  # Another folder is a suite's own, named only under the hooks' test runner: the environment a
  # session sets reaches every hook, and a folder it named would be one it had filled.
  if [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${MT_READING_DIR:-}" ]; then MT__SHARE_DIR="$MT_READING_DIR"; fi
  case "$MT__SHARE_DIR" in /*) ;; *) return 1 ;; esac
  mt__share_ask "$cmd"
  mt__share_hit && return 0
  head="${MT__SHARE_SAID%%$'\n'*}"
  # "held <key> <pid> <start>": the start is the rest, words and all.
  key="${head#* }"; pid="${key#* }"; key="${key%% *}"
  start=""; case "$pid" in *" "*) start="${pid#* }"; pid="${pid%% *}" ;; esac
  case "$key" in *[!0-9a-f]*) return 1 ;; esac
  [ "${#key}" -eq 64 ] || return 1
  case "$head" in
    "mine "*) MT__SHARE_KEY="$key"; MT__SHARE_MINE=1; return 1 ;;
    "held "*) ;;
    *) return 1 ;;
  esac
  # A claim that names no process, this process, or one that is gone is nobody reading, and so is
  # one whose number a later process has taken.
  pid="$(whole_above_zero "$pid")" || pid=""
  while [ -n "$pid" ] && [ "$pid" != "$MT__SHARE_PID" ] && mt__share_alive "$pid" "$start" && [ "$waited" -lt "$MT__SHARE_WAIT_TENTHS" ] && [ "$SECONDS" -lt "$MT__SHARE_WAIT_SECONDS" ]; do
    # Looked for often at first, since most readings are done in under a second, then less often:
    # each look is a process started, and a long reading is waited for by every other gate.
    if [ "$waited" -lt 10 ]; then tick=1; elif [ "$waited" -lt 50 ]; then tick=3; else tick=9; fi
    mt__share_pause "$tick"; waited=$((waited + tick))
    [ ! -f "$MT__SHARE_DIR/$key" ] || break
    # A claim let go is a reading that ended: its record is there by now, or none is coming.
    [ -f "$MT__SHARE_DIR/$key.claim" ] || break
  done
  # Looked for once more whatever ended the wait: a gate may write its record and be gone between
  # two looks.
  if [ -f "$MT__SHARE_DIR/$key" ]; then
    mt__share_ask "$cmd"
    mt__share_hit && return 0
  fi
  MT__SHARE_KEY="$key"
  return 1
}

# Gives the walk's answer to the gates still to ask, where mt__share_take left a name to give it
# under, and lets go of this gate's claim.
mt__share_give() {  # $1 = the walk's answer
  [ -n "$MT__SHARE_KEY" ] || return 0
  { printf '%s' "$MT_ROUTE_WHY" \
    | python3 -B "$_MT_LIB/merge-reading-share.py" give "$MT__SHARE_DIR" "$MT__SHARE_KEY" "$1" "$MT__SHARE_PID"; } >/dev/null 2>&1 && return 0
  # The record keeper lets go of the claim itself; where it could not run, the gates waiting on
  # this one would wait until it ends.
  [ "$MT__SHARE_MINE" = 0 ] || rm -f "$MT__SHARE_DIR/$MT__SHARE_KEY.claim"
  return 0
}

# The walk of the commands the cut handed back, for mt__script_route: 0 with the route set for the
# first script that merges, or that pushes to the default branch, 1 with it empty when none does.
mt__script_walk() {  # $1 = command ; the scripts are the caller's paths, texts, pdirs and ptexts, what nothing can read its ukind and uwhat
  local k=0 text how
  # A script's gh api calls are read as written: no document file is read for one (see
  # mt__gh_may_send_document).
  local MT__DOC_OFF=1
  local MT__FN_FILE_DEFS=" "
  mt__fn_file_defs ${paths[@]+"${paths[@]}"}
  while [ "$k" -lt "${#paths[@]}" ]; do
    text="${texts[$k]}"; how=""
    if mt__might_merge "$1" || mt__might_merge "$text" || mt__may_send_document "$text"; then
      MT_ROUTE_KIND=""
      if mt__is_pr_merge_read "$text"; then how="it runs gh pr merge, or asks the GitHub API to merge through gh"
      elif mt__runs_wrapper "$text"; then how="it runs a merge tool"
      elif mt__unread_route_walk "$text"; then
        case "$MT_ROUTE_KIND" in
          http) how="it asks the GitHub API to merge with curl or wget" ;;
          handed) how="its merge is handed to $MT__HANDED_BY, a program or function no gate reads" ;;
          *) how="its merge is built in a variable" ;;
        esac
      fi
    fi
    if [ -n "$how" ]; then mt__route_script "${paths[$k]}" "$how"; return 0; fi
    if [ -n "${ptexts[$k]}" ]; then
      mt__push_script_beside "$1" "${#paths[@]}"
      # Whether the command is a plain run of this file, for a suite's pass (mt__push_in_suite).
      MT__PUSH_SUITE_RUN=""
      case "${paths[$k]##*/}" in test-*.sh) ! mt__suite_run_plain "$1" "${paths[$k]}" || MT__PUSH_SUITE_RUN=plain ;; esac
      if mt__script_pushes "${paths[$k]}" "${pdirs[$k]}" "${ptexts[$k]}"; then MT__PUSH_BESIDE=""; MT__PUSH_SUITE_RUN=""; return 0; fi
      MT__PUSH_BESIDE=""; MT__PUSH_SUITE_RUN=""
    fi
    k=$((k + 1))
  done
  if [ -n "$ukind" ]; then mt__route_script_unread "$ukind" "$uwhat"; return 0; fi
  MT_ROUTE_KIND=""; MT_ROUTE_WHY=""
  return 1
}

# The refusal for a command that runs a shell's commands from somewhere nothing here can read
# them: it is refused whatever they are, with the way to write it so they can be read.
mt__route_script_unread() {
  local what how="Run the script file by its path, as bash <file> or ./<file>, so its commands are read"
  case "$1" in
    word) what="a script file zsh writes only as the command runs, from a word written =(...), by itself or inside a \${...} word, that is handed to a shell or sourced"
          how="Write its commands in a script file in a command of its own, and run that file by its path in the next one, as bash <file> or ./<file>, so its commands are read" ;;
    input) what="a shell that takes its commands on its input (a pipe, a here document, a here string or a process substitution)" ;;
    text) what="commands taken out of a file by a substitution, as \$(cat <file>) or <(cat <file>)" ;;
    found) what="a shell on a file that find or xargs names only as it runs ({})" ;;
    made) what="a script file it writes itself from text that is not written in the command (the output of sed or another program, or a copy of other files)"
          how="Write the script file in a command of its own, and run it in the next one, so its commands are read from the file" ;;
    ways) what="commands inside words written =(...), <(...) or >(...) in \${...} words, in a command that holds more of those words, or is longer, than every reading of them is made for"
          how="Write the command with fewer of those words and none inside another, so every reading of it is made" ;;
    ways-file) what="the script file $2, which holds more words written =(...), <(...) or >(...) in \${...} words, or is longer, than every reading of them is made for"
          how="Write the script with fewer of those words and none inside another, so every reading of it is made" ;;
    ways-unasked) what="commands inside words written =(...), <(...) or >(...) in \${...} words, and nothing here could say whether every reading of them was made: python3 or lib/shell-words.py is missing, failed or older than this gate"
          how="Bring the hooks up to date with claude-sync pull and run the command again, or write it without those words" ;;
    *) what="the script file $2, which is deeper than script files are read" ;;
  esac
  MT_ROUTE_KIND=script
  MT_ROUTE_WHY="this command runs $what, so what it runs cannot be read before it runs, and a merge there would be one no gate reads: nothing would have read the pull request's checks, its lessons review or its changelog record. $how, and run a merge as a command of its own, gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>."
}

mt__ways_untried_route() {
  local answer
  case "$1" in *'$'*'{'*[=\<\>]*'('*|*=*[=\<\>]*'('*) ;; *) return 1 ;; esac
  answer="$(printf '%s' "$1" | python3 -B "$MT_SHELL_WORDS" ways-untried "$MT_SESSION_DIR" 2>/dev/null)" || answer=""
  case "$answer" in
    tried) return 1 ;;
    untried) mt__route_script_unread ways "" ;;
    *) mt__route_script_unread ways-unasked "" ;;
  esac
}

# rtk in front of a command, with an option of rtk's own the reading does not know.
#
# rtk runs the words after its options, and every reading passes over those options as words that
# take no value (lib/shell-words.py past_runners), which is true of the ones rtk 0.31.0 has: -v and
# -u, alone or in a cluster, --verbose, --ultra-compact and --skip-env, before its subcommand or
# after proxy, err, test or summary. An option not among them could take the next word as its
# value, and then the word read as the command is not the one rtk runs: `rtk --config x proxy
# ./ship.sh` reads as a program named x. So such a command is refused as one that cannot be read
# where it also holds a script or a push (a word push, a path, a shell, source or eval), and passes
# as before where it holds neither. Read in the command as typed and in the strings its wrappers
# run; not read inside a script file.
MT__RTK_OPT=""
mt__rtk_known() {  # $1 = one word that begins with a dash
  case "$1" in
    --verbose|--ultra-compact|--skip-env|--help|--version|-h|-V|--) return 0 ;;
    -*[!vu]*) return 1 ;;
    -?*) return 0 ;;
  esac
  return 1
}

# Does one command run rtk with an option the reading does not know, in front of a script or a
# push? Where the command is known from its own name on, rtk is looked for among the runners in
# front of that name and at the name itself; with nothing to say where the name is, past the
# runners the crude cut passes.
mt__rtk_odd() {  # $1 = one command as written, $2 = the command from its own name on, or nothing
  local text own head plain k=0 n at=-1 sub=0
  local -a toks=() front=()
  MT__RTK_OPT=""
  case "$1" in *rtk*) ;; *) return 1 ;; esac
  mt__flat "$1"; text="$MT__FLAT"
  read -r -a toks <<MTEOF
$text
MTEOF
  n="${#toks[@]}"
  own=""
  if [ -n "$2" ]; then
    mt__flat "$2"; own="$MT__FLAT"
    head="${text%"$own"}"
    [ "$head" != "$text" ] || own=""
  fi
  if [ -n "$own" ]; then
    read -r -a front <<MTEOF
$head
MTEOF
    while [ "$k" -le "${#front[@]}" ] && [ "$k" -lt "$n" ]; do
      case "${toks[$k]}" in rtk|*/rtk) at=$k ;; esac
      k=$((k + 1))
    done
  else
    while [ "$k" -lt "$n" ]; do
      case "${toks[$k]}" in
        rtk|*/rtk) at=$k; break ;;
        repeat) mt__past_count ;;
        env|sudo|command|exec|nohup|time|coproc|noglob|nocorrect|builtin|then|do|else|elif|if|while|until|'{'|'!'|-*|[A-Za-z_]*=*) k=$((k + 1)) ;;
        *) break ;;
      esac
    done
  fi
  [ "$at" -ge 0 ] || return 1
  k=$((at + 1))
  while [ "$k" -lt "$n" ]; do
    case "${toks[$k]}" in
      -*) mt__rtk_known "${toks[$k]}" || { MT__RTK_OPT="${toks[$k]}"; break; } ;;
      proxy|err|test|summary) [ "$sub" -eq 0 ] || break; sub=1 ;;
      *) break ;;
    esac
    k=$((k + 1))
  done
  [ -n "$MT__RTK_OPT" ] || return 1
  plain=" ${text//[\"\']/ } "
  case "$plain" in
    *[[:space:]]push[[:space:]]*|*/*|*[[:space:]]bash[[:space:]]*|*[[:space:]]sh[[:space:]]*|*[[:space:]]zsh[[:space:]]*|*[[:space:]]dash[[:space:]]*|*[[:space:]]ksh[[:space:]]*|*[[:space:]]source[[:space:]]*|*[[:space:]].[[:space:]]*|*[[:space:]]eval[[:space:]]*) return 0 ;;
  esac
  MT__RTK_OPT=""
  return 1
}

mt__rtk_route() {  # $1 = command
  local rc i end seg
  case "$1" in *rtk*) ;; *) return 1 ;; esac
  ps__read "$1"; rc=$?
  if [ "$rc" -eq 1 ]; then
    while IFS= read -r seg; do
      mt_split_assignments "$seg"
      if mt__rtk_odd "$MT_REST" ""; then mt__route_rtk; return 0; fi
    done <<MTEOF
$(ps__crude_cut "$1")
MTEOF
    return 1
  fi
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    if mt__rtk_odd "${PS__R_TEXT[$i]}" "${PS__R_CMD[$i]}"; then mt__route_rtk; return 0; fi
    i=$((i + 1))
  done
  return 1
}

mt__route_rtk() {
  MT_ROUTE_KIND=script
  MT_ROUTE_WHY="this command runs rtk with $MT__RTK_OPT, which is not an option of rtk's this reading knows, so which of the words after it rtk runs cannot be read before it runs, and a merge there, by a script file or a push to the default branch, would be one no gate reads: nothing would have read the pull request's checks, its lessons review or its changelog record. Write rtk with the options it is read with (-v, -u, --skip-env), or run the command with no rtk in front, and run a merge as a command of its own, gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>."
}

# A script's commands given the push reading a typed command gets, as they are written
# (mt__push_route_read), in each folder the script is run in. The refusal is the push's own
# sentence, naming the script file.
#
# NOT READ: a push in a script whose words hold a variable or a substitution. A script sets names
# in more places than a command does, and a push written with one (`git push origin "$branch"`) is
# how a script usually pushes, so the filling and the refusal of an unfilled refspec that a typed
# command gets (mt__push_route) would refuse scripts that land nothing.
mt__script_pushes() {  # $1 = the script file, $2 = the folders it is run in, 0x1d between, $3 = its text
  local dir rest="$2" base="$MT_SESSION_DIR"
  local MT_SESSION_DIR="$base" MT__PUSH_SCRIPT=1
  # The file whose commands are read, and whether it is a suite, asked once (mt__push_in_suite).
  local MT__PUSH_SUITE_FILE="$1" MT__PUSH_SUITE_IS=""
  MT__PUSH_STRICT=0
  while :; do
    dir="${rest%%$'\x1d'*}"
    case "$dir" in "") dir="$base" ;; /*) ;; *) dir="$base/$dir" ;; esac
    MT_SESSION_DIR="$dir"
    # A git command of the file's whose subcommand nothing places is asked last, so a refusal of
    # the push reading keeps its own sentence (claude-config#5456).
    if mt__push_route_read "$3" || mt__git_unplaced "$3"; then
      MT_ROUTE_KIND=script
      MT_ROUTE_WHY="this command runs the script file $1, which ${MT_ROUTE_WHY#this command }"
      return 0
    fi
    case "$rest" in *$'\x1d'*) rest="${rest#*$'\x1d'}" ;; *) break ;; esac
  done
  MT_ROUTE_KIND=""; MT_ROUTE_WHY=""
  return 1
}

# A SUITE'S OWN RUN (claude-config#4989).
#
# A suite of this repository builds throwaway repositories and pushes between them, each behind a
# folder one of its own variables names, so no push of it can be placed, and the run of one suite
# alone was refused by every merge gate. The repository's runner (payload/hooks/run-all-tests.sh)
# starts every file named test-*.sh in a folder that holds a tracked one, and no gate reads a file
# the runner starts, so refusing the run of one such file alone kept out nothing the runner's run
# of it lets in.
#
# The pass is given only to a suite git itself keeps on this machine (mt__suite_local_only): its
# first line of code is `export GIT_ALLOW_PROTOCOL=file`, and the file names that variable nowhere
# else, a comment included. Under it git refuses a push to an https, ssh or git address before it
# starts anything, and still pushes to a folder or a file:// address (measured on git 2.51.1). The
# first line of code stands in no function and no condition and after no push, and one naming of
# the variable leaves no later line to set it again or unset it. A suite without that line is read
# as any script is.
#
# The line sets the variable only where the suite is what the shell starts with, so the pass is
# given only to a plain run of the suite (mt__suite_run_plain): `bash` and the file's path, or the
# path by itself where the file's first line is `#!/usr/bin/env bash` or `#!/bin/bash`, with no
# option to bash, no name set in front of it, nothing that runs it (env, exec, a function, another
# script, a source), and beside it only commands of the harmless set and the readers. A file read
# in first (BASH_ENV), a function named export, or a first line that names another program or
# hands bash something leaves the line setting nothing.
#
# A first line that opens with `#!` says what runs the file and with what set, so a suite whose
# first line opens so has the pass only where that line is `#!/usr/bin/env bash` or `#!/bin/bash`,
# whole, however the file is run (mt__suite_first_line): `#!/usr/bin/env -S NAME=value bash` sets
# something the file never shows. That line is read here, from the file. The shared reader leaves
# a file run by its path unread where its `#!` line names no shell in its first two words, so the
# walk reads a file named as a suite is whatever that line names (suite_by_path), and its pushes
# are judged like any script's.
#
# It is given only to a file a search and the shell read alike (mt__suite_odd_bytes): one with no
# NUL byte, which the shell drops from a name, and no carriage return, form feed or vertical tab,
# which is white space to a search of the file and part of a word to the shell, so that a line
# opening with one and a `#` is a comment to the search and a command to bash.
#
# It is given only to a file that names nothing which has git start a program in place of its own
# (mt__suite_names_none, and the same over each command once its quotes are read): receive-pack,
# upload-pack, --exec, a receivepack or uploadpack setting, an ssh program (core.sshCommand,
# GIT_SSH), an ext:: address, or settings handed to git through its environment (GIT_CONFIG_COUNT,
# _KEY_, _VALUE_, _PARAMETERS). With the line in force git still starts the program a push to a
# folder names for the far side (measured on git 2.51.1). A whole line comment may name them.
# git takes those three options shortened to any start that fits one option of the command alone
# (--rece, --exe, --upload-pa, each measured on git 2.51.1), so a word that is any start of one of
# them, from --rec, --u and --e on, is refused the same (MT__SUITE_SHORT_RE), and so is a clone
# with -u, which names the program too. The clone is found in a command's words only.
#
# The same two searches refuse the pass for a rewrite of an address (`insteadOf`, which is in
# `pushInsteadOf` too), in a setting, a `-c` or a file the suite writes, and for any word that
# names GIT_CONFIG but the two that say git reads no settings file of the person's or the
# system's: `GIT_CONFIG_GLOBAL=/dev/null` and `GIT_CONFIG_NOSYSTEM=1`, each a word of its own with
# no quote in it. A settings file of the suite's own is read by no gate, and can hold a rewrite or
# name a program. No form of a rewrite is let through, one between two folders of the suite's own
# included. An include reaches such a file with no GIT_CONFIG word, so the pass is refused for
# one by any route (`include.path`, `includeIf`, an `[include]` section written into a file) and
# for `--config-env`, which hands git a setting whose value no command shows
# (MT__SUITE_INCLUDE_RE).
#
# And it is given only to a file whose commands, as the shared reader reads them, hold nothing that
# could put the variable aside (mt__suite_keeps_line), wherever in the file it stands, in a
# function, behind a wrapper or inside a `bash -c` written out. A name the shell fills in is one
# with a `$`, a backquote, a brace or a pattern character anywhere in it (a pattern of extglob,
# `@(`, `+(` or `!(`, included), and it is held to this
# only where it could be the variable's, or a name that says where git reads its settings: what
# is written of it before the first such character opens GIT_ALLOW_PROTOCOL or GIT_CONFIG (so
# `"${n}_X"`, `GIT_AL$x` and `GIT_CON$x`, and not `ROW_$i`).
#
#   a second line of the file, or a second command once its quotes are read, that names GIT_ALLOW;
#   an `env` with an option other than `-u` and a plain name (so -i, a lone dash, -S), or with a
#   word the shell fills in where its options stand, or handed a NAME=value whose name the shell
#   fills in; a double dash, or a NAME=value, ends the options, and what stands behind it is not
#   held to this;
#   a variable set to env or exec, by `=`, by `+=` or as its default (`${E:=env}`);
#   an `exec` with an option other than -a, or with a word the shell fills in behind it;
#   an `unset` of a name the shell fills in;
#   an export, declare, typeset, local or readonly of a name the shell fills in, with a value or
#   taken out of the environment (-n, +x); a declare, typeset or local of such a name with no
#   value, where the command is its own (an array is not exported, and a local hides the variable
#   from its function); and a declare -n whose value the shell fills in;
#   a read, mapfile, readarray or getopts, where the command is its own, or a printf -v, into a
#   name the shell fills in;
#   a trap that holds one of those commands;
#   a sum, in `(( ))`, `$(( ))`, `$[ ]` or a let, that sets a name the shell fills in: one with a
#   subscript or an assignment behind it, or stepped by ++ or --. Writing to a subscript makes an
#   array of the variable, and bash exports no array (measured on bash 3.2.57). A filled name a
#   sum only reads is none;
#   a declare, typeset or local with -i among its own options, since every value set to such a
#   name later is worked out as a sum, and one with -n and a name given no value, which a later
#   line can point at any name;
#   a hash -p, after which a command's word is whatever program the line names, env included;
#   in a command that runs git or names an alias or a pager, a word that is a command line of its
#   own, as the value of a git alias or a pager is, and holds an env with an option that empties
#   the environment.
#
# The shared reader cuts a word at each blank outside quotes, inside a substitution, a sum or a
# list too, so `local at=$(( $1 - 2 ))` reaches this as five words. Those inside words are passed
# over as no names of the declaration only where the command's own text holds no quote, no
# backslash, no `${` and no `#`: there every bracket in it is one the shell reads. Anywhere else
# each word is taken as a name.
#
# For such a file three things this reading cannot read are left unjudged where they were refused:
#
#   a push whose folder begins with a variable of the file's own, when every push of the file
#   stands in one (mt__push_all_fixture, mt__push_folder_var);
#   a subcommand of git that is all the arguments of the function it stands in, written in
#   braces, `git -C "$1" "${@:2}"` (mt__push_own_words);
#   a push handed to a function the file itself defines, `G() { git -C "$R" "$@"; }` called as
#   `G push -q origin main` (mt__push_handed_kept; Dan, 2026-12-25, claude-config#5432). A push
#   handed to any other program, and a merge handed to anything, is refused as in any script.
#
# Everything else of the file is read as any script's is: a push whose folder can be read is
# judged by the checkout, and a folder that a command substitution names, one the shell or the
# script's own place names, a variable beneath a folder written out, a folder written out that is
# not there, a pair of braces the shell expands, a trap and a merge are refused as before. So is a
# push whose own words could put the variable aside (mt__push_keeps_env): one run under `env -i`,
# which git then pushes anywhere for (measured), and one naming a protocol setting, which was
# measured not to override the variable and is refused all the same.
#
# NOT READ. The list above is of commands written out, and is no proof: text the shell builds as it
# runs is not read. That leaves, each able to put the variable aside and push anywhere:
#
#   an eval whose text the shell builds (`eval "$cmd"`): suites that use eval keep the pass, a
#   decision recorded on claude-config#4989. An eval whose text is written out is read as any
#   command is;
#   a command whose own name the shell fills in (`"$@"`, `"$tool" -i`), where the name is built
#   from pieces rather than set to env or exec in one word;
#   a name or a NAME=value the shell builds and hands on in a variable (`env -- "$pair" git ...`);
#   what a file the suite sources, a script it writes and runs, or a program it runs does;
#   a trap whose text the shell builds (`trap "$c ${n}_X" DEBUG`);
#   a shell alias, and a program git starts from a setting the suite writes (a git alias, a pager,
#   a hooks folder) by any words but an env that empties the environment;
#   a sum that stands outside `(( ))`, `$(( ))`, `$[ ]` and let: a subscript, the offset of a
#   `${name:offset}`, a comparison by -eq inside `[[ ]]`;
#   a settings file already on disk under a folder the suite names as HOME or XDG_CONFIG_HOME:
#   git reads it, and it can name a program or hold a rewrite as any settings file can. The
#   tracked suites set HOME to folders of their own, so neither name is refused
#   (claude-config#5391). A file the suite itself writes there is searched as the rest of it is;
#   what the session's own environment already holds when the suite starts (a BASH_ENV, an
#   exported function named export), which can leave the line setting nothing.
#
# None of these opens what the runner's unread run of the same file does not already open. A suite
# that carries the line and pushes behind a folder one of its own variables names, or through a
# function handed the word push, can also reach any repository on this machine, this checkout
# included.

# Is the file a suite of its repository's runner: named test-*.sh, in a folder that holds a tracked
# test-*.sh, of a work tree that carries the runner?
mt__suite_file() {  # $1 = a script file, by its whole path
  local dir top
  case "${1##*/}" in test-*.sh) ;; *) return 1 ;; esac
  case "$1" in /*) ;; *) return 1 ;; esac
  dir="${1%/*}"
  [ -d "$dir" ] || return 1
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -n "$top" ] || return 1
  [ -f "$top/payload/hooks/run-all-tests.sh" ] || return 1
  git -C "$top" ls-files --error-unmatch -- payload/hooks/run-all-tests.sh >/dev/null 2>&1 || return 1
  [ -n "$(git -C "$dir" ls-files -- ':(glob)test-*.sh' 2>/dev/null)" ]
}

# Is the script file whose commands are being read (mt__script_pushes) such a suite, with its pass?
# Asked only where a refusal hangs on it, and once for a file. MT__PUSH_SUITE_IS keeps the answer:
# yes, no for a file that is no suite of the runner, and for a suite without the pass what it
# lacks: line (git does not keep it on this machine), net (the same, and the file names an ssh
# program for git), run (the command is no plain run of it, MT__PUSH_SUITE_RUN), or aside (its
# file or its commands hold something the pass is not given with, what and why in
# MT__PUSH_SUITE_HOLDS).
MT__PUSH_SUITE_FILE=""; MT__PUSH_SUITE_IS=""; MT__PUSH_SUITE_RUN=""; MT__PUSH_SUITE_HOLDS=""
mt__push_in_suite() {
  [ "$MT__PUSH_SCRIPT" = 1 ] || return 1
  [ -n "$MT__PUSH_SUITE_FILE" ] || return 1
  case "$MT__PUSH_SUITE_IS" in
    yes) return 0 ;;
    no|line|net|run|aside) return 1 ;;
  esac
  MT__PUSH_SUITE_IS=no
  mt__suite_file "$MT__PUSH_SUITE_FILE" || return 1
  if mt__suite_odd_bytes "$MT__PUSH_SUITE_FILE"; then
    MT__PUSH_SUITE_IS=aside; MT__PUSH_SUITE_HOLDS="a NUL, carriage return, form feed or vertical tab byte, which the shell does not read as a search of the file does"
    return 1
  fi
  if ! mt__suite_local_only "$MT__PUSH_SUITE_FILE"; then
    MT__PUSH_SUITE_IS=line
    ! mt__suite_names_ssh "$MT__PUSH_SUITE_FILE" || MT__PUSH_SUITE_IS=net
    return 1
  fi
  mt__suite_first_line "$MT__PUSH_SUITE_FILE"
  if [ $? -eq 2 ]; then
    MT__PUSH_SUITE_IS=aside; MT__PUSH_SUITE_HOLDS="a first line that opens with #! and is neither #!/usr/bin/env bash nor #!/bin/bash, which can run the file with something set that the file does not show"
    return 1
  fi
  if [ "$MT__PUSH_SUITE_RUN" != plain ]; then MT__PUSH_SUITE_IS=run; return 1; fi
  if ! mt__suite_names_none "$MT__PUSH_SUITE_FILE"; then MT__PUSH_SUITE_IS=aside; return 1; fi
  if ! mt__suite_keeps_line "$MT__PUSH_WHOLE"; then MT__PUSH_SUITE_IS=aside; return 1; fi
  MT__PUSH_SUITE_IS=yes
  return 0
}

# The sentence a refusal ends with where one thing alone is what a suite lacks for its pass, into
# MT__SUITE_SAYS: the push it is refused for is one the pass covers. 1 where the file is no suite,
# or has the pass. Only the words of the refusal change with it.
MT__SUITE_LINE_SAYS='This file is a suite of the repository'"'"'s runner, and its run is not refused for this where its first line of code is export GIT_ALLOW_PROTOCOL=file, before any push, at top level, and no other line of the file names that variable: git then keeps every push of the suite on this machine.'
MT__SUITE_NET_SAYS='This file is a suite of the repository'"'"'s runner that names an ssh program for git, and under the line that lets a suite'"'"'s run through (export GIT_ALLOW_PROTOCOL=file as its first line of code) git starts none, so a suite that needs one cannot carry that line.'
MT__SUITE_RUN_SAYS='This file is a suite of the repository'"'"'s runner whose first line of code keeps its pushes on this machine, and its run is not refused for this where the command runs it plainly: bash and the file'"'"'s path, or the path alone where the file'"'"'s first line is #!/usr/bin/env bash or #!/bin/bash, with no option to bash, nothing set or run in front of it, and beside it only commands that read or print words written out (no $? and no other script).'
MT__SUITE_ASIDE_SAYS='This file is a suite of the repository'"'"'s runner, and the line that keeps a suite'"'"'s pushes on this machine (export GIT_ALLOW_PROTOCOL=file as its first line of code) does not let its run through while the file holds '
MT__SUITE_ASIDE_WHY=', which could put that variable aside'
MT__SUITE_PROGRAM_WHY=', which can name a program for git to start in place of its own'
MT__SUITE_REWRITE_WHY=', which can send an address git is given to another'
MT__SUITE_SETTINGS_WHY=' in words other than GIT_CONFIG_GLOBAL=/dev/null or GIT_CONFIG_NOSYSTEM=1, which can hand git settings nothing here reads'
MT__SUITE_INCLUDE_WHY=', which can hand git a setting or a settings file nothing here reads'
MT__SUITE_SAYS=""
mt__push_suite_says() {
  MT__SUITE_SAYS=""
  [ "$MT__PUSH_SCRIPT" = 1 ] || return 1
  mt__push_in_suite && return 1
  case "$MT__PUSH_SUITE_IS" in
    line) MT__SUITE_SAYS="$MT__SUITE_LINE_SAYS" ;;
    net) MT__SUITE_SAYS="$MT__SUITE_NET_SAYS" ;;
    run) MT__SUITE_SAYS="$MT__SUITE_RUN_SAYS" ;;
    aside) MT__SUITE_SAYS="$MT__SUITE_ASIDE_SAYS$MT__PUSH_SUITE_HOLDS." ;;
    *) return 1 ;;
  esac
}

# Does git keep every push of the suite on this machine: the file's first line of code is
# `export GIT_ALLOW_PROTOCOL=file`, whole, and no other line of it names the variable, a comment
# included?
mt__suite_local_only() {  # $1 = a suite file, by its whole path
  local first
  [ -r "$1" ] || return 1
  [ "$(LC_ALL=C grep -a -c 'GIT_ALLOW_PROTOCOL' "$1" 2>/dev/null)" = 1 ] || return 1
  first="$(LC_ALL=C grep -a -m1 -v -E '^[[:space:]]*(#.*)?$' "$1" 2>/dev/null)"
  [ "$first" = 'export GIT_ALLOW_PROTOCOL=file' ]
}

# What the file's first line says of what runs it: 0 where it is `#!/usr/bin/env bash` or
# `#!/bin/bash`, whole, 2 where it opens with `#!` and is anything else, and 1 where it names
# nothing, or the file cannot be read.
mt__suite_first_line() {  # $1 = a suite file, by its whole path
  local bang=""
  IFS= read -r bang < "$1" 2>/dev/null || true
  case "$bang" in
    '#!/usr/bin/env bash'|'#!/bin/bash') return 0 ;;
    '#!'*) return 2 ;;
  esac
  return 1
}

# Does the file hold a byte the shell and a search of the file read differently? The shell drops
# a NUL as it reads a script, so a name split by one is whole to the shell and to no search. A
# carriage return, form feed or vertical tab is white space to a search and part of a word to the
# shell, so a line that opens with one and a `#` is a comment to the search and a command to bash.
mt__suite_odd_bytes() {  # $1 = a suite file, by its whole path
  local n
  n="$(LC_ALL=C tr -cd '\000\013\014\015' < "$1" 2>/dev/null | wc -c)"
  [ "${n//[!0-9]/}" != 0 ]
}

# What has git start a program in place of its own, or hands it settings no gate reads, as a
# search without regard to case finds it.
MT__SUITE_PROGRAM_RE='receive-?pack|upload-?pack|--exec|sshcommand|git_ssh|ext::|git_config_(count|key|value|parameters)'
# The three program options shortened. git takes any start of a long option that fits one option
# of the command alone, and which starts those are differs from one git command to the next, so
# every start from --rec, --u and --e on is searched for, as a word of its own. Both this and
# MT__SUITE_INCLUDE_RE are written with no backslash: awk is handed them as values.
MT__SUITE_SHORT_RE='(^|[^a-z0-9_-])--(rec(e(i(v(e(-(p(a(c)?)?)?)?)?)?)?)?|u(p(l(o(a(d(-(p(a(c)?)?)?)?)?)?)?)?)?|e(x(e)?)?)([^a-z0-9_-]|$)'
# What hands git a settings file, or one setting, that no gate reads: an include, by any route
# (include.path, includeIf, an [include] section written into a file), and --config-env.
MT__SUITE_INCLUDE_RE='include[.]path|includeif[.]|[[]include|--config-env'

# Does the file name the variable's first nine letters on its first line of code alone, and
# outside its whole line comments nothing of MT__SUITE_PROGRAM_RE or MT__SUITE_SHORT_RE, no
# rewrite of an address, nothing of MT__SUITE_INCLUDE_RE, and
# GIT_CONFIG only in the two words that say git reads no settings file? 1 with what was found, and
# why the pass is not given with it, in MT__PUSH_SUITE_HOLDS, and 1 where the file could not be
# searched. This is the search of the file as it is written, which reaches text no command holds
# (the body of a here document); the same is asked of each command once its quotes are read
# (MT__SUITE_ASIDE_AWK).
mt__suite_names_none() {  # $1 = a suite file, by its whole path
  local word code tab=$'\t'
  MT__PUSH_SUITE_HOLDS=""
  if [ "$(LC_ALL=C grep -a -c 'GIT_ALLOW' "$1" 2>/dev/null)" != 1 ]; then
    MT__PUSH_SUITE_HOLDS="a second line that names GIT_ALLOW$MT__SUITE_ASIDE_WHY"
    return 1
  fi
  code="$(LC_ALL=C grep -a -v -E "^[ $tab]*#" "$1" 2>/dev/null)"
  word="$(LC_ALL=C grep -a -i -o -E "$MT__SUITE_PROGRAM_RE" <<< "$code" 2>/dev/null)"
  word="${word%%$'\n'*}"
  if [ -n "$word" ]; then MT__PUSH_SUITE_HOLDS="$word$MT__SUITE_PROGRAM_WHY"; return 1; fi
  word="$(LC_ALL=C grep -a -i -o -E "$MT__SUITE_SHORT_RE" <<< "$code" 2>/dev/null)"
  word="${word%%$'\n'*}"
  # What was found stands between the characters that mark where a word begins and ends.
  if [ -n "$word" ]; then
    word="--${word#*--}"; word="${word%%[!A-Za-z-]*}"
    MT__PUSH_SUITE_HOLDS="$word$MT__SUITE_PROGRAM_WHY"; return 1
  fi
  word="$(LC_ALL=C grep -a -i -o -E 'insteadof' <<< "$code" 2>/dev/null)"
  word="${word%%$'\n'*}"
  if [ -n "$word" ]; then MT__PUSH_SUITE_HOLDS="$word$MT__SUITE_REWRITE_WHY"; return 1; fi
  word="$(LC_ALL=C grep -a -i -o -E "$MT__SUITE_INCLUDE_RE" <<< "$code" 2>/dev/null)"
  word="${word%%$'\n'*}"
  if [ -n "$word" ]; then MT__PUSH_SUITE_HOLDS="$word$MT__SUITE_INCLUDE_WHY"; return 1; fi
  # Each word between blanks and the marks that end a command, as it is written: one that names
  # GIT_CONFIG is one of the two let through, whole, or the pass is not given.
  word="$(LC_ALL=C awk '
    { n = split($0, tk, /[ \t;()&|`]+/)
      for (i = 1; i <= n; i++) {
        if (tolower(tk[i]) !~ /git_config/ || tk[i] == "GIT_CONFIG_GLOBAL=/dev/null" || tk[i] == "GIT_CONFIG_NOSYSTEM=1") continue
        match(tolower(tk[i]), /git_config[a-z0-9_]*/); print substr(tk[i], RSTART, RLENGTH); exit
      } }' <<< "$code" 2>/dev/null)" || { MT__PUSH_SUITE_HOLDS="text nothing here could search"; return 1; }
  [ -n "$word" ] || return 0
  MT__PUSH_SUITE_HOLDS="$word$MT__SUITE_SETTINGS_WHY"
  return 1
}

# Does the file name an ssh program for git (GIT_SSH, GIT_SSH_COMMAND, core.sshCommand)? Under the
# line git refuses ssh before it starts one, so a suite that needs one started cannot carry it.
mt__suite_names_ssh() {  # $1 = a suite file, by its whole path
  LC_ALL=C grep -a -q -E 'GIT_SSH|sshCommand' "$1" 2>/dev/null
}

# What in a script's commands the pass is not given with (see A SUITE'S OWN RUN), read from the
# shared reader's records: one record a command, 0x1e behind it, holding the place of its own
# name, then 1 where its own text holds no quote, backslash, `${` or `#`, then its words, with
# 0x1f between. Prints ok, or the first thing found and why.
MT__SUITE_ASIDE_AWK='
BEGIN {
  RS = "\036"; FS = "\037"; named = 0; found = ""; V = "GIT_ALLOW_PROTOCOL"
  ASIDE = ", which could put that variable aside"
  PROGRAM = ", which can name a program for git to start in place of its own"
  REWRITE = ", which can send an address git is given to another"
  SETTINGS = " in words other than GIT_CONFIG_GLOBAL=/dev/null or GIT_CONFIG_NOSYSTEM=1, which can hand git settings nothing here reads"
  S = "GIT_CONFIG"
}
function plain(w) { return w ~ /^[A-Za-z_][A-Za-z0-9_]*$/ }
# Does the shell fill in any part of a word, and could it make an option of it? A pattern of
# extglob, @( +( !(, is filled in as a star is.
function fills(w) { return w ~ /[$`{}*?\[]|[@+!]\(/ }
function built(w) { return w ~ /^([$`{*?\[]|[@+!]\()/ }
# Could a name the shell fills in be the variable, or one that opens GIT_CONFIG: what is written
# of it opens either?
function mayname(n,   p) {
  if (!fills(n)) return 0
  p = n; sub(/([$`{}*?\[]|[@+!]\().*$/, "", p)
  return substr(V, 1, length(p)) == p || substr(S, 1, length(p)) == p
}
# Does the text of a sum set a name the shell fills in, which could be the variable: one with a
# subscript or an assignment behind it, or stepped by ++ or --? A filled name only read is none.
function sum_sets(t,   nm, rest, before, at, len) {
  before = ""
  while (match(t, /[A-Za-z0-9_]*(\$\{[^}]*\}|\$\([^)]*\)|`[^`]*`|\$[A-Za-z0-9_@*#?!]+)([A-Za-z0-9_]|\$\{[^}]*\}|\$\([^)]*\)|`[^`]*`|\$[A-Za-z0-9_@*#?!]+)*/)) {
    at = RSTART; len = RLENGTH
    nm = substr(t, at, len); before = before substr(t, 1, at - 1); rest = substr(t, at + len)
    sub(/^[ \t\n]+/, "", rest)
    if (mayname(nm) && (rest ~ /^(\[|=([^=]|$)|[-+*\/%&|^]=|<<=|>>=|\+\+|--)/ || before ~ /(\+\+|--)[ \t\n]*$/)) return 1
    before = before nm; t = substr(t, at + len)
  }
  return 0
}
# The same of each sum in a command: what stands between (( and its )), or between $[ and its ].
function sums_set(s,   i, j, n, c, d) {
  n = length(s)
  for (i = 1; i < n; i++) {
    c = substr(s, i, 2)
    if (c != "((" && c != "$[") continue
    d = 0
    for (j = (c == "((" ? i : i + 1); j <= n; j++) {
      c = substr(s, j, 1)
      if (c == "(" || c == "[") d++
      else if (c == ")" || c == "]") { if (--d <= 0) break }
    }
    if (sum_sets(substr(s, i + 2, j - i - 2))) return 1
    i = j
  }
  return 0
}
function redir(w) { return w ~ /^[0-9]*[<>]/ || w ~ /^&>/ || w ~ /^\{[A-Za-z_][A-Za-z0-9_]*\}[<>]/ }
# The brackets a word of a declaration opens and closes: a substitution, a sum, a list.
function span(w,   i, c, p, list) {
  list = match(w, /^[A-Za-z_][A-Za-z0-9_]*\+?=\(/) ? RLENGTH : 0
  p = ""
  for (i = 1; i <= length(w); i++) {
    c = substr(w, i, 1)
    if (c == "`") tick = !tick
    else if (c == "(") { if (depth > 0 || p == "$" || p == "<" || p == ">" || i == list) depth++ }
    else if (c == ")") { if (depth > 0) depth-- }
    p = c
  }
}
found == "" {
  at = $1 + 3; sure = ($2 == 1)
  # A reading cut crudely keeps its quotes, and the shell reads the words without them.
  gsub(/["\047\\]/, "")
  if (index($0, "GIT_ALLOW")) named++
  if (match(tolower($0), /receive-?pack|upload-?pack|--exec|sshcommand|git_ssh|ext::|git_config_(count|key|value|parameters)/)) found = substr($0, RSTART, RLENGTH) PROGRAM
  else if (match(tolower($0), SHORT)) {
    # What was found stands between the characters that mark where a word begins and ends.
    found = substr($0, RSTART, RLENGTH); sub(/^[^-]+/, "", found); sub(/[^A-Za-z-]+$/, "", found); found = found PROGRAM
  }
  else if (match(tolower($0), /insteadof/)) found = substr($0, RSTART, RLENGTH) REWRITE
  else if (match(tolower($0), INC)) found = substr($0, RSTART, RLENGTH) INCLUDE
  else {
    # A word that names GIT_CONFIG is one of the two let through, whole, or the pass is not given.
    nt = split($0, tk, /[\037 \t\n;()&|`]+/)
    for (ti = 1; ti <= nt && found == ""; ti++) {
      if (tolower(tk[ti]) !~ /git_config/ || tk[ti] == "GIT_CONFIG_GLOBAL=/dev/null" || tk[ti] == "GIT_CONFIG_NOSYSTEM=1") continue
      match(tolower(tk[ti]), /git_config[a-z0-9_]*/); found = substr(tk[ti], RSTART, RLENGTH) SETTINGS
    }
  }
  if (found == "") {
    all = ""
    for (k = 3; k <= NF; k++) all = all " " $k
    if (sums_set(all)) found = "a sum that sets a name the shell fills in" ASIDE
  }
  # A command that runs git, or one that names an alias or a pager: the only place a word that is
  # a command line is one git may start. Elsewhere such a word is text a suite hands to its rows.
  ofgit = 0
  for (k = 3; k <= NF; k++) {
    b = $k; sub(/^.*\//, "", b)
    if (b == "git" || tolower($k) ~ /alias[.]|pager/) ofgit = 1
  }
  for (k = 3; k <= NF && found == ""; k++) {
    w = $k; b = w; sub(/^.*\//, "", b)
    if (w ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=\(?([^ ]*\/)?(env|exec)($|[ )])/ || w ~ /\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?:?[-=+]\(?([^ }]*\/)?(env|exec)($|[ )}])/) found = "a variable set to env or exec" ASIDE
    # A word that is a command line of its own (the value of a git alias or a pager, written out):
    # an env in it with an option that empties the environment, behind no more than -u and a name.
    else if (ofgit && w ~ / / && w ~ /(^|[ =!\/;&|(])env +(-u +[A-Za-z_][A-Za-z0-9_]* +)*(-[A-Za-z]*[iS][A-Za-z]*|-|--ignore-environment)( |$)/) found = "a word that holds an env emptying the environment" ASIDE
    else if (b == "let") {
      rest = ""
      for (j = k + 1; j <= NF; j++) rest = rest " " $j
      if (sum_sets(rest)) found = "a sum that sets a name the shell fills in" ASIDE
    } else if (b == "hash") {
      # After hash -p a command word is whatever program the line names for it, env included.
      for (j = k + 1; j <= NF && $j ~ /^-/; j++) if ($j ~ /^-[A-Za-z]*p/) { found = "a hash -p" ASIDE; break }
    } else if (b == "clone") {
      for (j = k + 1; j <= NF; j++) if ($j ~ /^-[A-Za-z]*u/) { found = "a clone with -u" PROGRAM; break }
    }
    else if (b == "env") {
      seen = 0
      for (j = k + 1; j <= NF; j++) {
        v = $j; eq = index(v, "=")
        if (eq > 1 && v !~ /^-/) {
          if (mayname(substr(v, 1, eq - 1))) { found = "an env handed a NAME=value whose name the shell fills in" ASIDE; break }
          seen = 1; continue
        }
        if (seen) break
        if (v == "--") { seen = 1; continue }
        if (v == "-u" && j < NF && plain($(j + 1))) { j++; continue }
        if (v ~ /^-/) found = "an env with an option other than -u and a plain name" ASIDE
        else if (built(v)) found = "an env with a word the shell fills in where its options stand" ASIDE
        break
      }
    } else if (b == "exec") {
      j = k + 1
      while (j < NF && $j == "-a") j += 2
      if (j <= NF && $j ~ /^-/) found = "an exec with an option other than -a" ASIDE
      else if (j <= NF && !redir($j) && built($j)) found = "an exec with a word the shell fills in behind it" ASIDE
    } else if (b == "unset") {
      for (j = k + 1; j <= NF; j++) {
        v = $j
        if (redir(v)) break
        if (mayname(v)) { found = "an unset of a name the shell fills in" ASIDE; break }
      }
    } else if (b == "export" || b == "declare" || b == "typeset" || b == "local" || b == "readonly") {
      minus = 0; ref = 0; depth = 0; tick = 0
      bare = (k == at && b != "export" && b != "readonly")
      # lead: no name of the declaration has been read yet, so an option here is its own, and not
      # one of a command inside a value (grep -n, head -i). own: a -n read so.
      lead = 1; own = 0
      for (j = k + 1; j <= NF; j++) {
        v = $j
        inside = (sure && (depth > 0 || tick))
        if (sure) span(v)
        if (inside) continue
        if (v ~ /^-/) {
          if (lead && b != "export" && b != "readonly") {
            # A name declared an integer has every value set to it later worked out as a sum.
            if (v ~ /^-[A-Za-z]*i/) { found = "a " b " -i, under which a value set later is worked out as a sum" ASIDE; break }
            if (v ~ /^-[A-Za-z]*n/) own = 1
          }
          if (v ~ /n/) { if (b == "export") minus = 1; else ref = 1 }
          continue
        }
        if (v ~ /^\+/) { if (v ~ /x/) minus = 1; continue }
        if (redir(v)) break
        lead = 0
        name = v; sub(/\+?=.*$/, "", name)
        if (mayname(name) && (index(v, "=") || minus || bare)) { found = (b == "export" ? "an " : "a ") b " of a name the shell fills in" ASIDE; break }
        if (ref && v ~ /=.*[$`]/) { found = "a " b " -n to a name the shell fills in" ASIDE; break }
        # A reference given no name can be pointed at any name by a later line.
        if (own && !index(v, "=")) { found = "a " b " -n with no name to point at" ASIDE; break }
      }
    } else if ((b == "read" || b == "mapfile" || b == "readarray") && k == at) {
      for (j = k + 1; j <= NF; j++) {
        v = $j
        if (redir(v)) break
        if (v ~ /^-/) { if (b == "read" ? v ~ /[dinNptu]$/ : v ~ /[dnOsuCc]$/) j++; continue }
        if (mayname(v)) { found = "a " b " into a name the shell fills in" ASIDE; break }
      }
    } else if (b == "getopts" && k == at) {
      if (k + 2 <= NF && mayname($(k + 2))) found = "a getopts into a name the shell fills in" ASIDE
    } else if (b == "printf") {
      if (k + 1 < NF && $(k + 1) == "-v" && mayname($(k + 2))) found = "a printf -v into a name the shell fills in" ASIDE
      else if (k < NF && $(k + 1) ~ /^-v./ && mayname(substr($(k + 1), 3))) found = "a printf -v into a name the shell fills in" ASIDE
    } else if (b == "trap") {
      if (k < NF && $(k + 1) ~ /(^|[^A-Za-z0-9_])(unset|env|exec|export|declare|typeset)([^A-Za-z0-9_]|$)/) found = "a trap that holds an unset, env, exec, export, declare or typeset" ASIDE
    }
  }
}
END {
  if (found == "" && named > 1) found = "a second command that names GIT_ALLOW once its quotes are read" ASIDE
  print (found == "" ? "ok" : found)
}'

# The records of the reading just made, as MT__SUITE_ASIDE_AWK reads them.
mt__suite_records() {
  local i end sure
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    case "${PS__R_TEXT[$i]}" in *\'*|*\"*|*\\*|*'${'*|*'#'*) sure=0 ;; *) sure=1 ;; esac
    printf '%s\037%s\037%s\036' "${PS__R_AT[$i]}" "$sure" "${PS__R_WORDS[$i]}"
    i=$((i + 1))
  done
}

# Do a suite's commands hold nothing of the list in A SUITE'S OWN RUN, anywhere in them? 1 with
# what was found and why in MT__PUSH_SUITE_HOLDS, and 1 where nothing could read the commands or
# scan them. A reading cut crudely is scanned all the same.
mt__suite_keeps_line() {  # $1 = the suite's text
  local rc out records
  MT__PUSH_SUITE_HOLDS="commands nothing here could read"
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || return 1
  set --
  # The here string ends the records with a newline, which the program reads as a record of no
  # words.
  records="$(mt__suite_records)"
  out="$(LC_ALL=C awk -v SHORT="$MT__SUITE_SHORT_RE" -v INC="$MT__SUITE_INCLUDE_RE" -v INCLUDE="$MT__SUITE_INCLUDE_WHY" "$MT__SUITE_ASIDE_AWK" <<< "$records" 2>/dev/null)"
  case "$out" in
    ok) MT__PUSH_SUITE_HOLDS=""; return 0 ;;
    '') return 1 ;;
  esac
  MT__PUSH_SUITE_HOLDS="$out"
  return 1
}

# Is a command a plain run of one script file: `bash` and the file's path, or the path by itself,
# with no option to bash, no name set in front of it, nothing that runs it (env, exec, a function),
# and beside it only commands of the harmless set and the readers (mt__push_harmless)? The path by
# itself is one only where the file's first line is `#!/usr/bin/env bash` or `#!/bin/bash`, whole:
# that line says what runs the file, and with what set. A file sourced, run by sh, run inside a
# `bash -c`, or run by another script is none, and neither is a run nothing could read.
mt__suite_run_plain() {  # $1 = the command, $2 = the script file, by its whole path
  local rc i end j=0 n ran=0 file="$2" w0 w1 p
  local -a texts=() wraps=() assigns=() ats=() words=() dirs=()
  ps__read "$1"; rc=$?
  [ "$rc" -eq 0 ] || return 1
  set --
  # Copied out before any command is asked about: a predicate reads its own command, and a reading
  # can drop the ones it holds.
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    texts[$j]="${PS__R_TEXT[$i]}"; wraps[$j]="${PS__R_WRAP[$i]}"; assigns[$j]="${PS__R_ASSIGNS[$i]}"
    ats[$j]="${PS__R_AT[$i]}"; words[$j]="${PS__R_WORDS[$i]}"; dirs[$j]="${PS__R_DIR[$i]}"
    i=$((i + 1)); j=$((j + 1))
  done
  n=$j; j=0
  while [ "$j" -lt "$n" ]; do
    case "${wraps[$j]}" in
      '') mt__push_harmless "${texts[$j]}" beside || return 1 ;;
      bash$'\x1d'*|direct$'\x1d'*)
        ran=$((ran + 1))
        [ "$ran" -eq 1 ] || return 1
        [ -z "${assigns[$j]}" ] || return 1
        [ "${ats[$j]}" = 0 ] || return 1
        w0="${words[$j]%%$'\x1f'*}"; w1="$w0"
        case "${wraps[$j]}" in
          bash*)
            [ "$w0" = bash ] || return 1
            case "${words[$j]}" in *$'\x1f'*) w1="${words[$j]#*$'\x1f'}"; w1="${w1%%$'\x1f'*}" ;; *) return 1 ;; esac ;;
          *)
            mt__suite_first_line "$file" || return 1 ;;
        esac
        case "$w1" in ''|-*) return 1 ;; esac
        p="$w1"
        case "$p" in
          /*) ;;
          *) case "${dirs[$j]}" in
               '') p="$MT_SESSION_DIR/$p" ;;
               /*) p="${dirs[$j]}/$p" ;;
               *) p="$MT_SESSION_DIR/${dirs[$j]}/$p" ;;
             esac ;;
        esac
        [ "$p" -ef "$file" ] || return 1 ;;
      *) return 1 ;;
    esac
    j=$((j + 1))
  done
  [ "$ran" -eq 1 ]
}

# Do a command's own words leave the suite's variable in force for it: no `env` that empties the
# environment, and no protocol setting named?
mt__push_keeps_env() {  # $1 = a command
  local re='(^|[^A-Za-z0-9_])env[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*i[A-Za-z]*|--ignore-environment|-)([[:space:]]|$)'
  case "$1" in *protocol.*|*GIT_ALLOW_PROTOCOL*) return 1 ;; esac
  [[ "$1" =~ $re ]] && return 1
  return 0
}

# Is a folder, as a command writes it, one that begins with a variable of the script's own, with
# nothing in it the shell runs? A variable beneath a folder written out stands in that folder.
# HOME, PWD and OLDPWD are the shell's, and name folders that were there before the script ran;
# BASH_SOURCE and $0 name the folder the script itself stands in.
mt__push_folder_var() {  # $1 = a folder as written, its quotes removed
  local re='\$\{?(HOME|PWD|OLDPWD|BASH_SOURCE|0)([^A-Za-z0-9_]|$)'
  case "$1" in
    *'$('*|*'`'*|*'<('*|*'>('*) return 1 ;;
    '$'[A-Za-z_{0-9]*) ;;
    *) return 1 ;;
  esac
  [[ "$1" =~ $re ]] && return 1
  return 0
}

# Does every push of a script stand in a folder a variable names (mt__push_folder_var): its own
# git -C, or with none the cd in force for it, or a git -C written out as a folder beneath such a
# cd? 1 where one does not, where the script holds no push, and where nothing could read it.
mt__push_all_fixture() {  # $1 = the script's text
  local recs rec dir one n=0
  recs="$(ps__action_records "$1" ps_is_git_push)" || return 1
  while IFS= read -r -d $'\x1e' rec; do
    dir="${rec%%$'\x1f'*}"; one="${rec#*$'\x1f'}"
    mt__push_keeps_env "$one" || return 1
    ps__git_c "$one"
    if [ -z "$PS__GIT_C" ]; then
      mt__push_folder_var "$dir" || return 1
    elif ! mt__push_folder_var "$PS__GIT_C"; then
      # Beneath the cd only as a folder written out, with no step up: anything the shell fills in
      # (the home folder, a substitution, the script's own place, a brace) names a folder elsewhere.
      case "$PS__GIT_C" in /*|..|../*|*/..|*/../*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
      mt__push_folder_var "$dir" || return 1
    fi
    n=$((n + 1))
  done <<< "$recs"
  [ "$n" -gt 0 ]
}

# Is a word all arguments of the function it stands in, written in braces ("${@:2}", ${1}), with
# no other brace and nothing the shell runs?
mt__push_own_words() {  # $1 = a word, its quotes removed
  local w="$1" re='\$\{[@*0-9][^{}$`]*\}'
  case "$w" in *'$('*|*'`'*) return 1 ;; esac
  [ -n "$w" ] || return 1
  while [[ "$w" =~ $re ]]; do w="${w/"${BASH_REMATCH[0]}"/}"; done
  [ -z "$w" ]
}

# ---- with no reader: the files a command could run, and a gh merge in pieces (claude-config#5347) ----
# The crude cut finds a script only from a piece's first words, in the session's folder. What
# else runs a file is a list with no end (a runner in front, a keyword, a pipe into a shell, a
# quote inside the name), so none of it is placed. The text is read as its letters: quotes and
# backslashes dropped, every other character that is not plain made a blank. Every word of it
# that names a file is read as a file the command runs, where the command could run it: the file
# is executable, or the text holds a shell's name, source, eval or a dot where a command starts,
# any of which runs a file that is not. A file read this way is judged as the cut judges one,
# and its own text is read the same way, four files deep.
#
# Where a file's name cannot be seen in the letters the command is refused as one nothing could
# read: the text holds a $, a backtick or a brace, or a word that opens with ~name, any of which
# makes a name; or it changes folder (cd, pushd, popd) and holds a shell's name or a relative
# path, which the new folder decides.
MT__LOOSE=""; MT__CRUDE_SEEN=""; MT__CRUDE_LEFT=""
mt__crude_loose() {  # $1 = a text ; MT__LOOSE = its letters, with ";" as a word where a command can start
  MT__LOOSE="$(printf '%s\n' "$1" | LC_ALL=C sed -e :a -e '/\\$/N' -e 's/\\\n//' -e ta -e "s/[\"'\\\\]//g" -e 's#[;|&(){}!]# ; #g' -e 's#[^][A-Za-z0-9_./:=,@+%^~;*? -]# #g' -e 's#$# ;#')"
}

# How both refusals of this section open: for the command, or for a script it runs ($1).
MT__UNREAD_HEAD=""
MT__UNREAD_OPEN="this command could not be read"
mt__unread_head() {  # $1 = the script file, or nothing
  if [ -n "$1" ]; then MT__UNREAD_HEAD="this command runs the script file $1, which could not be read"
  else MT__UNREAD_HEAD="$MT__UNREAD_OPEN"; fi
}

# Whether the refusal mt__unread_route last made says only that the command could not be read
# (mt__route_run_unread and mt__route_merge_unread for the command itself, mt__route_git_unread).
# Such a refusal found no merge: it names what is missing, and nothing the command holds.
mt__route_only_unread() { [[ "$MT_ROUTE_WHY" == "$MT__UNREAD_OPEN: "* ]]; }

# Whether a piece of a command merges in a way the gates can name: through gh as written, or by
# a merge tool of the repository.
mt__merge_named() {  # $1 = one piece of a command, or the command
  if mt__gh_read_on "$1" && mt__is_pr_merge_read "$1"; then return 0; fi
  mt__might_merge "$1" || mt__may_build "$1" || return 1
  mt__runs_wrapper "$1"
}

# Whether a piece of a command merges by a route found in it: what mt_runs_merge asks, less a
# piece refused only because nothing could read it.
mt__merge_found() {  # $1 = one piece of a command, or the command
  mt__merge_named "$1" && return 0
  mt__unread_route "$1" && ! mt__route_only_unread
}

# The refusal for a command, or a script it runs ($1), whose files cannot be found from its
# letters. $2 = what stands in the way.
mt__route_run_unread() {
  ps__no_read_why; mt__unread_head "$1"
  MT_ROUTE_KIND=script
  MT_ROUTE_WHY="$MT__UNREAD_HEAD: $PS__NO_READ_WHY, and without that reader a file a command runs is found only where its name stands in the command as written. This one $2, so what it runs is not known and it is refused unread. $PS__NO_READ_FIX and run the command again."
}

# A script's text the crude reading does not find a merge in: it is not plain, and it holds the
# letters of a merge, whatever program they are handed to (gh, an HTTP client, one nothing here
# knows), or it names gh beside something that makes words ($, backtick, brace). Both are looked
# for with quotes and backslashes dropped (`g"h" pr mer"g"e 7`). A script is judged by its words
# and never by its commands, so its letters are all there is to ask.
MT__GH_NAME_RE=$'(^|[^A-Za-z0-9_.-])g["\'\\\\\n]*h([^A-Za-z0-9_]|$)'
# The letters of a merge in their order with anything between them: what every text the dropping
# of quotes could turn into a merge holds, asked first because it costs no process.
MT__MERGE_APART_RE='[mM].*e.*r.*g.*e|n.*q.*u.*e.*u.*e'
mt__gh_unread() {  # $1 = a script's text
  ps__crude_odd "$1" || return 1
  if [[ "$PS__CRUDE_TEXT" =~ $MT__GH_NAME_RE ]]; then
    case "$PS__CRUDE_TEXT" in *'$'*|*'`'*|*'{'*) return 0 ;; esac
  fi
  [[ "$PS__CRUDE_TEXT" =~ $MT__MERGE_APART_RE ]] || return 1
  mt__crude_loose "$PS__CRUDE_TEXT"
  mt__might_merge "$MT__LOOSE"
}
mt__route_merge_unread() {  # $1 = the script file the text is, or nothing, $2 = what the text holds
  ps__no_read_why; mt__unread_head "$1"
  MT_ROUTE_KIND=rest
  MT_ROUTE_WHY="$MT__UNREAD_HEAD: $PS__NO_READ_WHY, and without that reader a command is read only where it is plain text. This one $2, so whether it merges a pull request is not known and it is refused unread. $PS__NO_READ_FIX and run the command again."
}
MT__IN_SCRIPT="holds a quote, a backslash, a redirection, a brace, a \$ or another character the shell reads as more than text, and it names gh or a merge or can make the name"
MT__SET_ASIDE="holds a quote, a backslash or a redirection, and with those set aside its words are a merge's"

# A command as typed is read by the crude readings, which take each word as it is written. A
# quote or a backslash inside a word, a line carried on, or a redirection glued to a word hides
# the word from them (`g"h" pr mer\ge 7`, `gh>/dev/null pr merge 7`). So the command is read
# again by the same readings with those set aside, and refused unread where that finds a merge
# the first reading did not: more pieces that merge through gh, a merge by a variable or an HTTP
# client, or a merge tool of the repository. A command the two readings agree on is left as it
# was judged, so a quoted commit message that says merge is no merge here either.
MT__BARE=""
mt__crude_bare() {  # $1 = a text ; MT__BARE = it with quotes and backslashes dropped, a carried line joined, each redirection a word of its own
  MT__BARE="$(printf '%s\n' "$1" | LC_ALL=C sed -e :a -e '/\\$/N' -e 's/\\\n//' -e ta -e "s/[\"'\\\\]//g" -e 's/&>/>/g' -e 's/>&/>/g' -e 's/\([^ 0-9<>]\)\([<>]\)/\1 \2/g')"
}
# How many pieces of a text, cut crudely, are a merge through gh as written.
MT__GH_PIECES=0
mt__gh_pieces() {  # $1 = a text
  local seg n=0
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    if mt__is_pr_merge_read "$seg"; then n=$((n + 1)); fi
  done <<MTPIECES
$(ps__crude_cut "$1")
MTPIECES
  MT__GH_PIECES=$n
}
mt__bare_merges() {  # $1 = the command, $2 = the same with what hides a word set aside
  local was
  mt__unread_route_find "$2" && return 0
  mt__gh_pieces "$1"; was="$MT__GH_PIECES"
  mt__gh_pieces "$2"
  [ "$MT__GH_PIECES" -le "$was" ] || return 0
  mt__might_merge "$2" || mt__may_build "$2" || return 1
  mt__runs_wrapper "$2" || return 1
  ! mt__runs_wrapper "$1"
}
# With a reader on hand the rule holds only for a command the reader failed on, which ps__read
# records (PS__READ_FAILED). The reader is not asked here: a command nothing asked it about is
# one python3 was never going to judge, and asking would cost every such command a process.
mt__gh_unread_route() {  # $1 = command
  local rc none failed="$PS__READ_FAILED"
  case "$1" in *[\"\'\\\<\>]*) ;; *) return 1 ;; esac
  if command -v python3 >/dev/null 2>&1 && [ -f "$PS_SHELL_WORDS" ]; then
    [ -n "$1" ] && [ "$PS__READ_FAILED" = "$1" ] || return 1
    none=failed
  else
    ps__read "$1"; rc=$?
    [ "$rc" -eq 1 ] && [ "$PS__READ_NONE" != empty ] || return 1
    none="$PS__READ_NONE"
  fi
  mt__crude_bare "$1"
  mt__bare_merges "$1" "$MT__BARE"; rc=$?
  # The readings asked above leave their own answers behind: what is said is about this command.
  PS__READ_NONE="$none"; PS__READ_FAILED="$failed"
  [ "$rc" -eq 0 ] || return 1
  mt__route_merge_unread "" "$MT__SET_ASIDE"
}

# A file this pass refuses was found by its name alone, and a command that only names such a file
# (cat, chmod) is refused beside one that runs it. The sentence says which reading that was.
mt__crude_named_note() {
  ps__no_read_why
  MT_ROUTE_WHY="$MT_ROUTE_WHY (The file was found by its name standing in the command: $PS__NO_READ_WHY, and without that reader a command that names a file it could run is read as running it. $PS__NO_READ_FIX and run the command again.)"
}

# One pass over the letters of a text: whether it changes folder, holds a word that runs a file,
# holds a relative path with a slash or a word that opens with ~name, on the first line, then each
# distinct word that could name a file, once. A shell's name is no file to read: what stands behind
# it is. A dot runs a file only where a command starts.
MT__NAMES_AWK='
function name(c) {
  if (c == "" || c ~ /^-/ || c == "~" || c == "[" || c == "[[" || c == "]" || c == "]]") return
  f = substr(c, 1, 1)
  if (f == "~" && substr(c, 2, 1) != "/") { tilde = 1; return }
  if (f != "/" && f != "~" && index(c, "/") > 0) rel = 1
  if (!(c in seen)) { seen[c] = 1; order[++n] = c }
}
BEGIN { start = 1; cd = 0; runner = 0; rel = 0; tilde = 0 }
{
  for (i = 1; i <= NF; i++) {
    w = $i
    if (w == ";") { start = 1; continue }
    if (w == "cd" || w == "pushd" || w == "popd") cd = 1
    if (w == "source" || w == "eval") { runner = 1; start = 0; continue }
    if (w == ".") { if (start) { runner = 1; start = 0; continue } }
    else {
      b = w; sub(/.*\//, "", b)
      if (b == "bash" || b == "sh" || b == "zsh" || b == "dash" || b == "ksh") { runner = 1; start = 0; continue }
    }
    if (w !~ /^(then|do|else|elif|if|while|until|time|builtin|command|exec|env|sudo|nohup|noglob|nocorrect)$/ && w !~ /^[A-Za-z_].*=/) start = 0
    name(w)
    k = index(w, "=")
    if (k > 0) name(substr(w, k + 1))
  }
}
END { print cd, runner, rel, tilde; for (j = 1; j <= n; j++) print order[j] }'
mt__crude_names() {  # $1 = a command or a script's text, $2 = the command asked about, $3 = how deep, $4 = the script file the text is, or nothing
  local cmd="$2" depth="$3" of="$4" text c p m cd=0 runner=0 rel=0 built=0 tilde=0 file ftext pushes
  local -a files=()
  ps__crude_odd "$1"; text="$PS__CRUDE_TEXT"
  case "$text" in *'$'*|*'`'*|*'{'*) built=1 ;; esac
  mt__crude_loose "$text"
  {
    IFS=' ' read -r cd runner rel tilde || :
    while IFS= read -r c; do
      case "$c" in
        '~/'*) p="$HOME/${c#\~/}" ;;
        /*) p="$c" ;;
        *) p="$MT_SESSION_DIR/$c" ;;
      esac
      # A name written as a pattern is every file it matches.
      case "$c" in
        *'*'*|*'?'*|*'['*)
          while IFS= read -r m; do
            if [ -f "$m" ]; then files+=("$m"); fi
          done <<MTGLOB
$(compgen -G "$p" 2>/dev/null)
MTGLOB
          ;;
        *) if [ -f "$p" ]; then files+=("$p"); fi ;;
      esac
    done
  } <<MTNAMES
$(LC_ALL=C awk "$MT__NAMES_AWK" 2>/dev/null <<< "$MT__LOOSE")
MTNAMES
  # With no answer from the pass nothing was read, which is no ground to let the text by.
  case "$cd$runner$rel$tilde" in [01][01][01][01]) ;; *) mt__route_run_unread "$of" "could not be read for the files it names"; return 0 ;; esac
  [ "$tilde" = 0 ] || built=1
  for file in ${files[@]+"${files[@]}"}; do
    [ -r "$file" ] || continue
    [ "$runner" = 1 ] || [ -x "$file" ] || continue
    case $'\n'"$MT__CRUDE_SEEN"$'\n' in *$'\n'"$file"$'\n'*) continue ;; esac
    MT__CRUDE_SEEN="$MT__CRUDE_SEEN"$'\n'"$file"
    [ "$file" -ef "$MT_MERGE_HELPER" ] && continue
    ftext=""
    IFS= read -r -d '' -n 1048577 ftext < "$file" || :
    if [ "${#ftext}" -gt 1048576 ]; then mt__route_run_unread "$file" "is larger than this reading takes"; return 0; fi
    if mt__might_merge "$ftext"; then
      mt__route_script "$file" "it names a merge, and nothing here could read its commands to see whether one runs: python3 or lib/shell-words.py is missing or failed"
      mt__crude_named_note
      return 0
    fi
    if mt__gh_unread "$ftext"; then mt__route_merge_unread "$file" "$MT__IN_SCRIPT"; return 0; fi
    pushes=1
    case "$ftext" in *push*) ;; *) ps_is_git_push "$ftext" || pushes=0 ;; esac
    if [ "$pushes" = 1 ]; then
      mt__push_script_beside "$cmd" 1
      MT__PUSH_SUITE_RUN=""
      if mt__script_pushes "$file" "" "$ftext"; then MT__PUSH_BESIDE=""; mt__crude_named_note; return 0; fi
      MT__PUSH_BESIDE=""
    fi
    if [ "$depth" -ge 4 ]; then mt__route_run_unread "$file" "is run more than four files deep"; return 0; fi
    mt__crude_names "$ftext" "$cmd" $((depth + 1)) "$file" && return 0
  done
  if [ "$built" = 1 ]; then
    mt__route_run_unread "$of" "holds a \$, a backtick, a brace or a word that opens with ~name, any of which can make a file's name"
    return 0
  fi
  if [ "$cd" = 1 ] && { [ "$runner" = 1 ] || [ "$rel" = 1 ]; }; then
    mt__route_run_unread "$of" "changes folder and holds a shell's name or a relative path, which the new folder decides"
    return 0
  fi
  return 1
}

# The script route with nothing to cut the command or a script into commands: the crude cut at every
# separator, the file each piece runs taken from its first words, and the file judged by whether it
# names a merge at all. What that leaves is handed on (MT__CRUDE_LEFT) to be read by its letters
# (mt__names_route).
mt__script_route_crude() {  # $1 = command
  local seg tok file k row tool text run real valued rtk pushes
  local -a toks=() files=()
  MT__CRUDE_SEEN=""
  while IFS= read -r seg; do
    mt_split_assignments "$seg"
    toks=()
    read -r -a toks <<MTCRUDE
$MT_REST
MTCRUDE
    # rtk's err, test and summary run the words after them, as its proxy does, and are passed over
    # only right after rtk and its options: bare, each is a program of that name. zsh runs a command
    # behind its precommand modifiers, and behind repeat and its count.
    k=0; rtk=0
    while [ "$k" -lt "${#toks[@]}" ]; do
      case "${toks[$k]}" in
        rtk|*/rtk) rtk=1; k=$((k + 1)) ;;
        -*) k=$((k + 1)) ;;
        err|test|summary) [ "$rtk" -eq 1 ] || break; rtk=0; k=$((k + 1)) ;;
        repeat) rtk=0; mt__past_count ;;
        env|sudo|command|exec|nohup|time|coproc|noglob|nocorrect|builtin|proxy|[A-Za-z_]*=*) rtk=0; k=$((k + 1)) ;;
        *) break ;;
      esac
    done
    [ "$k" -lt "${#toks[@]}" ] || continue
    tok="${toks[$k]}"; run="${toks[*]:$k}"; files=()
    case "${tok##*/}" in
      bash|sh|zsh|dash|ksh|source|.)
        k=$((k + 1)); valued=0
        while [ "$k" -lt "${#toks[@]}" ]; do
          case "${toks[$k]}" in
            # An option that takes a value: the two long ones, and single letters holding o or O,
            # with a dash or a plus. The word after one is read as a file as well as the word after
            # that, since which of them the shell runs is not settled by these words alone.
            --rcfile|--init-file) valued=1 ;;
            --*) valued=0 ;;
            [-+]*[oO]*) valued=1 ;;
            # A shell fed a file on its input runs that file.
            [-+]*|'<'|'0<') valued=0 ;;
            *) files+=("${toks[$k]}"); [ "$valued" -eq 1 ] || break; valued=0 ;;
          esac
          k=$((k + 1))
        done ;;
      *) case "$tok" in */*) files+=("$tok") ;; esac ;;
    esac
    for file in ${files[@]+"${files[@]}"}; do
      case "$file" in '<'[!\<\(\&]*) file="${file#<}" ;; esac
      file="${file#[\"\']}"; file="${file%[\"\']}"
      [ -n "$file" ] || continue
      case "$file" in
        '~/'*) file="$HOME/${file#\~/}" ;;
        /*) ;;
        *) file="$MT_SESSION_DIR/$file" ;;
      esac
      # A name written as a pattern is the first file it matches, which is the one the shell runs.
      case "$file" in
        *'*'*|*'?'*|*'['*)
          if [ ! -f "$file" ]; then
            file="$(compgen -G "$file" | { IFS= read -r seg; printf '%s' "$seg"; })"
            [ -n "$file" ] || continue
          fi ;;
      esac
      [ -f "$file" ] && [ -r "$file" ] || continue
      [ "$file" -ef "$MT_MERGE_HELPER" ] && continue
      # A merge tool is left unread on the same two conditions as in the full reading. Its folder is
      # resolved and the file's own name is not, so a link to a tool is read here.
      tool=0
      if mt_segment_runs_wrapper "$run" && real="$(cd "${file%/*}" 2>/dev/null && pwd -P)"; then
        real="$real/${file##*/}"
        for row in "${MT_MERGE_TOOLS[@]}"; do
          row="${row%%|*}"
          case "$real" in */"$row") if [ -e "${real%/"$row"}/.git" ]; then tool=1; fi ;; esac
        done
      fi
      if [ "$tool" -ne 0 ]; then MT__CRUDE_SEEN="$MT__CRUDE_SEEN"$'\n'"$file"; continue; fi
      text="$(<"$file")" 2>/dev/null || continue
      if mt__might_merge "$text"; then
        mt__route_script "$file" "it names a merge, and nothing here could read its commands to see whether one runs: python3 or lib/shell-words.py is missing or failed"
        return 0
      fi
      # Its pushes are read in the session's folder: this cut follows no cd in front of the script.
      # A text that holds no push is read where it may still make one, as a command's is
      # (mt__push_route).
      pushes=1
      case "$text" in *push*) ;; *) ps_is_git_push "$text" || pushes=0 ;; esac
      if [ "$pushes" = 1 ]; then
        mt__push_script_beside "$1" 1
        # No reading says how the script is run, so no suite has its pass here (mt__push_in_suite).
        MT__PUSH_SUITE_RUN=""
        if mt__script_pushes "$file" "" "$text"; then MT__PUSH_BESIDE=""; return 0; fi
        MT__PUSH_BESIDE=""
      fi
    done
  done <<MTEOF
$(ps__crude_cut "$1")
MTEOF
  MT__CRUDE_LEFT="$1"
  return 1
}

# What the cut left is read by its letters, after the routes that refuse in their own words (a
# push, an option of rtk's): a refusal of theirs says more than one made from a name. Asked only
# for the command the cut was just made on. A command the reader printed nothing for (all
# comment) is left to the cut. One the reader read before a later step of python3 failed is read
# by its letters like the rest, and its refusal says that step failed.
mt__names_route() {  # $1 = command
  local rc none
  [ -n "$1" ] && [ "$MT__CRUDE_LEFT" = "$1" ] || return 1
  ps__read "$1"; rc=$?
  if [ "$rc" -eq 1 ]; then
    [ "$PS__READ_NONE" != empty ] || return 1
    mt__crude_names "$1" "$1" 0 ""
    return
  fi
  none="$PS__READ_NONE"; PS__READ_NONE=step
  mt__crude_names "$1" "$1" 0 ""; rc=$?
  PS__READ_NONE="$none"
  return "$rc"
}

# ---- a push that lands another branch on the default branch (claude-config#3772) ----
# `git push origin HEAD:main` from a branch puts that branch's commits on main as merging its pull
# request would, and no merge gate read it: the command names no merge. A git push whose
# destination is the remote's default branch (ps__default_ref) is read here, and is a merge whose
# pull request is untold when what it sends is not the default branch's own work:
#
#   another source  the refspec's source is another branch by name, or HEAD while another branch or
#                   no branch is checked out, and it holds commits the remote's default branch lacks
#   brought in      the default branch as it stands here holds, beyond the remote's, the tip of
#                   another branch that a merge commit brought in, or the tip of a branch the remote
#                   holds under another name
#   not readable    something stands in front of the push, in the same command, that is not of
#                   the harmless set (MT_PUSH_HARMLESS), or runs while the push does and is no
#                   reader of its output (MT_PUSH_READERS), so the checkout the push will find is
#                   not the one the gates see: refused with the instruction to run the push as a
#                   command of its own
#
# HEAD, and a push that names no refspec, are the branch checked out as the gates find it: nothing
# that could change it may stand in front of such a push. A push whose destination is plainly not
# the default branch is passed whatever came before it.
#
# Work committed on the default branch itself is pushed as it always was, by a push that stands
# alone or behind commands of the harmless set: `git push origin main` from a checkout of main.
#
# NOT READ: a local branch whose tip is one of the default branch's own unpushed commits. A branch
# made where the default branch stands and a branch it was fast forwarded to in an earlier command
# leave the same history, so neither is refused. Nor a branch squashed or cherry picked onto the
# default branch, whose commits no other branch holds, a push with no refspec under a push setting
# that sends other branches (ps_unread_push_source says the same), and a repository whose remote has
# no default branch this reading can name.
#
# Asked only with the session's directory, as the script route is. With no python3 a command of
# plain text has its push found by the crude cut at every separator, and its words and the commands
# in front of it are read as they are with one. Any other command that can run git is refused as
# one nothing could read (ps__crude_unread, mt__route_git_unread).
#
# MT__PUSH_DEF is the remote's default branch as a remote tracking ref and MT__PUSH_CUR the branch
# checked out. MT__PUSH_FETCHED is 1 after a fetch in front of the push, the one command of the
# harmless set that changes what a push can send: what the remote's branches hold here.
MT__PUSH_DEF=""; MT__PUSH_CUR=""; MT__PUSH_FETCHED=0

mt__route_push() {  # $1 = the default branch, $2 = what the push sends there
  MT_ROUTE_KIND=push
  MT_ROUTE_WHY="this command pushes to $1, the default branch, $2. That lands a branch on $1 as merging its pull request would, by a route no gate reads: nothing has read a pull request's checks, its lessons review or its changelog record. Open a pull request for the branch and merge it with gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>. Work committed on $1 itself is pushed from a checkout of $1, as git push origin $1."
}

# The refusal for a push whose answer a fetch in front of it decides: the push sends one of the
# remote's branches as it stands here, which the fetch can move or make.
mt__route_push_unknown() {  # $1 = the default branch, $2 = the earlier command, as a clause
  MT_ROUTE_KIND=push
  MT_ROUTE_WHY="this command pushes after $2, so whether the push lands another branch on $1, the default branch, cannot be read before the command runs: what it sends, or where, is whatever the earlier part leaves. Run the push as a command of its own, after the rest, so the gates read the checkout it will push from. A push that lands another branch on $1 is refused then as well: open a pull request for the branch and merge it with gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>."
}

# The refusal for a push that cannot be read: a refspec that is a variable or a substitution nothing
# here can fill in, or a repository named in a way no gate follows.
mt__route_push_unread() {  # $1 = the default branch, or nothing, $2 = what could not be read, $3 = how to write it, or nothing
  MT_ROUTE_KIND=push
  MT_ROUTE_WHY="this command pushes with $2, so whether it lands another branch on ${1:+$1, }the default branch, cannot be read before the command runs. ${3:-Write the push with its branch names written out, as git push origin <branch>.} A push that lands another branch on the default branch is refused then as well: open a pull request for the branch and merge it with gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>."
}

# The same refusal for a push of the command itself that nothing can place: one behind a cd or a
# git -C that names no work tree, or pushes in more than one repository. Kept as one function so
# the reading of the whole command and the reading of each merge in it refuse with one sentence.
mt__route_push_unplaced() {
  mt__route_push_unread "" "its repository named by a cd or a git -C that cannot be read before the command runs (a folder that is a variable or a substitution, is not there yet, or is no repository), or with pushes in more than one repository" "Run the push as a command of its own with its folder written out, as git -C <path> push origin <branch>, one repository to a command."
}

# The refusal for a command no reader answered for and the crude cut cannot read
# (ps__crude_unread). It names what is missing, which is what to put right: the command's own
# wording may be sound.
mt__route_git_unread() {
  ps__no_read_why
  MT_ROUTE_KIND=push
  MT_ROUTE_WHY="$MT__UNREAD_OPEN: $PS__NO_READ_WHY, and without that reader a command is read only where it is plain text. This one holds a quote, a backslash, a redirection, a brace, a \$ or another character the shell reads as more than text, and it names git or can make the name, so whether it pushes another branch onto the default branch is not known and it is refused unread. $PS__NO_READ_FIX and run the command again."
}

# ---- what may stand in front of a push that can reach the default branch (claude-config#3772) ----
# Such a push is judged by the checkout as the gates find it (mt__push_lands), so nothing in the
# same command may change that checkout before the push runs. The reading does not list what can
# move a branch: it lists what cannot. A push that can reach the default branch (mt__push_reaches)
# with anything else in front of it is refused as one that cannot be read (mt__route_push_front),
# in words that say to run the push as a command of its own.
#
# MT_PUSH_HARMLESS is the whole set, one row to a command: its name, how its words are read, and
# the options it may carry.
#
#   folder  one word, a folder written out
#   text    any words
#   format  any words, the first of them no option (printf -v sets a name)
#   plain   words that are no options, and the options the row names: as written, a long one with
#           =value after it, a dash and a number, or two dashes and whatever follows them
#   remote  the row's options, then nothing, `show <name>` or `get-url <name>`
#   fetch   the row's options and at most one word, the remote, so no refspec
#
# A command is read as it is written (mt__push_harmless). Text between single quotes is one word,
# and so is text between double quotes that holds no $, no backquote and no backslash but \n or
# \t. Outside quotes nothing may stand that the shell fills in or acts on: a variable, a
# substitution, a brace, a glob, a comment, or a redirect other than to /dev/null or to another
# descriptor. git may carry -C and a folder written out before its subcommand and nothing else, so
# no setting and no alias. Before the command's name only the words that open a group or a
# conditional may stand ((, {, if, then, elif, else, !), and rtk before git or ls: no name set for
# it, and no env, command, builtin, exec, time, nice or xargs. A function, a loop and a case are
# not among them, so a push inside one is refused where it can reach the default branch.
MT__PUSH_LOOKS="--oneline --stat --shortstat --numstat --name-only --name-status --summary --graph --decorate --no-decorate --all --branches --remotes --tags --abbrev-commit --no-abbrev-commit --abbrev --color --no-color --format --pretty --date --since --until --after --before --author --grep --max-count --skip --reverse --first-parent --merges --no-merges --no-walk --follow --cached --staged --check --quiet --exit-code --diff-filter --unified --patch --no-patch --count --left-right --cherry-pick --cherry-mark --ancestry-path --topo-order --date-order --word-diff --ignore-all-space --ignore-space-change --find-renames --no-renames --raw --no-ext-diff --no-textconv --show-signature -p -s -q -w -b -M -u -z -n"
MT_PUSH_HARMLESS=(
  "cd|folder|"
  "echo|text|"
  "printf|format|"
  "pwd|plain|-L -P"
  "ls|plain|-a -A -l -h -t -r -R -1 -d -F -G -S -la -al -lh -lah -alh -lt -ltr -lart -lA --color"
  "true|plain|"
  "date|plain|-u -R -I"
  "sleep|plain|"
  "git status|plain|-s --short -b --branch -sb -bs --porcelain --long -u -uno -uall -unormal --untracked-files --ignored -v --verbose -z --show-stash --ahead-behind --no-ahead-behind --renames --no-renames --column --no-column"
  "git log|plain|$MT__PUSH_LOOKS"
  "git diff|plain|$MT__PUSH_LOOKS"
  "git show|plain|$MT__PUSH_LOOKS"
  "git rev-list|plain|$MT__PUSH_LOOKS"
  "git rev-parse|plain|--abbrev-ref --short --verify --quiet -q --symbolic --symbolic-full-name --show-toplevel --show-prefix --show-cdup --git-dir --git-common-dir --absolute-git-dir --is-inside-work-tree --is-inside-git-dir --is-bare-repository --is-shallow-repository --all --branches --tags --remotes"
  "git remote|remote|-v --verbose"
  "git fetch|fetch|--all --prune -p --tags -t --no-tags -q --quiet -v --verbose --progress --no-progress --dry-run"
)

# What a push is piped into runs while the push does, and a command that starts beside a push can
# move a branch before the push reads it: a copy over the branch's file is quicker to start than
# git is. MT_PUSH_READERS is the whole set of commands a push that can reach the default
# branch may be piped into: readers of its output, which write nothing with the options their rows
# name. They are rows of the same kind as the harmless set's and are read by the same reading, so a
# redirect to a file, or an option the row does not name, makes one no reader.
#
#   reader  as plain, and a dash with letters that are each a short option the row names, with
#           digits behind them at most (-iE, -n5)
#   lists   as reader, and -b, -c or -f with its list of digits, commas and dashes written
#           against it (-c1-200, -f1,3), and -d with its one delimiter against it, quoted or not
#
# A reader is a reader only behind the push: in front of one it is held to the harmless set. A
# fetch is the other way round. It is harmless in front of a push, where the reading knows it ran
# (MT__PUSH_FETCHED), and not beside one, where it moves what the remote's branches hold here while
# the push runs.
MT_PUSH_READERS=(
  "tail|reader|-n -c -q -v -r --lines --bytes --quiet --silent --verbose"
  "head|reader|-n -c -q -v --lines --bytes --quiet --silent --verbose"
  "grep|reader|-i -v -E -F -G -P -n -c -q -o -w -x -s -h -H -l -L -a -e -m -A -B -C --color --colour --line-buffered --ignore-case --no-ignore-case --invert-match --extended-regexp --fixed-strings --basic-regexp --perl-regexp --line-number --count --quiet --silent --only-matching --word-regexp --line-regexp --no-messages --no-filename --with-filename --text --regexp --max-count --after-context --before-context --context"
  "cat|reader|-n -b -s -v -e -t -u -A -E -T --number --number-nonblank --squeeze-blank --show-all --show-ends --show-tabs --show-nonprinting"
  "cut|lists|-b -c -f -d -s -w -n -z --bytes --characters --fields --delimiter --only-delimited --complement --output-delimiter --zero-terminated"
  "wc|reader|-l -c -m -w -L --lines --bytes --chars --words --max-line-length"
)

# A set's names in a sentence, from the rows themselves.
mt__push_set_names() {  # the rows of a set
  local row out=""
  for row in "$@"; do out="${out:+$out, }${row%%|*}"; done
  printf '%s' "$out"
}

# Is a word one dash, then letters that are each a short option the row names, then digits at most?
mt__push_cluster() {  # $1 = the word, $2 = the row's options
  local w="${1#-}" c re='^[A-Za-z]+[0-9]*$'
  [[ "$w" =~ $re ]] || return 1
  w="${w%%[0-9]*}"
  while [ -n "$w" ]; do
    c="${w:0:1}"; w="${w:1}"
    case " $2 " in *" -$c "*) ;; *) return 1 ;; esac
  done
  return 0
}

# Is a word one of a lists row's options with its value written against it: -b, -c or -f and a
# list of digits, commas and dashes, or -d and one character? A quoted delimiter that is not a
# plain character stands in the word as one 0x01.
mt__push_listed() {  # $1 = the word, $2 = the row's options
  local re='^-[bcf][0-9][0-9,-]*$'
  case " $2 " in *" ${1:0:2} "*) ;; *) return 1 ;; esac
  [[ "$1" =~ $re ]] && return 0
  case "$1" in -d?) return 0 ;; esac
  return 1
}

# The refusal for a push that can reach the default branch with something in the same command that
# is not of the harmless set: the one place its words are written. $2 is what was found, in
# general words and never the command's own text, which may hold a secret.
mt__route_push_front() {  # $1 = the default branch, $2 = what was found, and where it stands
  MT_ROUTE_KIND=push
  MT_ROUTE_WHY="this command runs a push that can reach $1, the default branch, with $2, and nothing here knows that to be harmless, so what the push would send cannot be read before the command runs. Run what stands in front of the push as a command of its own first, then the push as a command of its own, as git push origin <branch>: the gates then judge the push by the checkout as it stands. A push that names another branch as where it goes, written out, is not held to this. What may stand in front of a push that can reach $1: $(mt__push_set_names "${MT_PUSH_HARMLESS[@]}"), each with plain words (cd to a folder written out, git fetch with no refspec, git remote changing nothing), and nothing run through another program. Such a push may be piped into $(mt__push_set_names "${MT_PUSH_READERS[@]}"), each with plain options and no redirect to a file, and nothing else may run while it does."
}

# One command as written with its opening words taken off, into MT__PUSH_BODY: the brackets and
# reserved words that open a group or a conditional and run nothing themselves.
MT__PUSH_BODY=""
mt__push_opened() {  # $1 = one command as written
  local t="$1"
  while :; do
    t="${t#"${t%%[![:space:]]*}"}"
    case "$t" in
      '('*) t="${t#\(}" ;;
      '{'[[:space:]]*) t="${t#\{}" ;;
      'if'[[:space:]]*) t="${t#if}" ;;
      'then'[[:space:]]*) t="${t#then}" ;;
      'elif'[[:space:]]*) t="${t#elif}" ;;
      'else'[[:space:]]*) t="${t#else}" ;;
      '!'[[:space:]]*) t="${t#!}" ;;
      *) break ;;
    esac
  done
  MT__PUSH_BODY="${t%"${t##*[![:space:]]}"}"
}

# One command as the shell reads its words, into MT__PUSH_WORDS, or 1 when it holds what the
# shell fills in or acts on. A quoted text of plain characters is written into its word; any other
# quoted text stands in its word as 0x01, or as 0x02 where it opens a word with a dash, so a
# quoted option is never taken for a plain word. Allowed redirects are taken out.
MT__PUSH_WORDS=()
MT__PUSH_FILLED=0
mt__push_words_plain() {  # $1 = one command as written, opening words already off
  local rest="$1" out="" head body mark re
  MT__PUSH_WORDS=(); MT__PUSH_FILLED=0
  case "$rest" in *$'\x01'*|*$'\x02'*) return 1 ;; esac
  while :; do
    case "$rest" in *[\'\"]*) ;; *) out+="$rest"; break ;; esac
    head="${rest%%[\'\"]*}"; out+="$head"; rest="${rest#"$head"}"
    if [ "${rest:0:1}" = "'" ]; then
      rest="${rest:1}"
      case "$rest" in *\'*) ;; *) return 1 ;; esac
      body="${rest%%\'*}"; rest="${rest#*\'}"
    else
      rest="${rest:1}"
      case "$rest" in *\"*) ;; *) return 1 ;; esac
      body="${rest%%\"*}"; rest="${rest#*\"}"
      mark="${body//\\n/}"; mark="${mark//\\t/}"
      case "$mark" in *'$'*|*'`'*|*'\'*) MT__PUSH_FILLED=1; return 1 ;; esac
    fi
    case "$body" in
      *[!A-Za-z0-9_./:@%+=,^~-]*|'')
        mark=$'\x01'
        case "$body" in -*) case "$out" in ''|*[[:space:]]) mark=$'\x02' ;; esac ;; esac
        out+="$mark" ;;
      *) out+="$body" ;;
    esac
  done
  re='(^|[[:space:]])([012]?>&[012]|[012&]?>>?[[:space:]]*/dev/null|<[[:space:]]*/dev/null)([[:space:]]|$)'
  while [[ "$out" =~ $re ]]; do out="${out/"${BASH_REMATCH[0]}"/ }"; done
  re='@\{(-?[0-9]+|u|upstream|push)\}'
  while [[ "$out" =~ $re ]]; do out="${out/"${BASH_REMATCH[0]}"/@}"; done
  case "$out" in
    *'$'*|*'`'*|*'{'*|*'}'*|*'*'*|*'?'*|*'['*|*']'*) MT__PUSH_FILLED=1; return 1 ;;
    *'\'*|*'('*|*')'*|*'<'*|*'>'*|*'|'*|*'&'*|*';'*|*'#'*|*'!'*|*$'\n'*) return 1 ;;
  esac
  read -r -a MT__PUSH_WORDS <<< "$out"
  for head in ${MT__PUSH_WORDS[@]+"${MT__PUSH_WORDS[@]}"}; do
    # A word that opens with = is a program's path to zsh.
    case "$head" in =*) MT__PUSH_FILLED=1; return 1 ;; esac
  done
  return 0
}

# Is this one word, a command's first, the program git? The shared reading says
# (lib/push-scope.sh's ps_runs_git), asked about the word with a subcommand behind it and nothing
# else, so a wrapper, a path or another program's name in that place is never taken for git: a
# command of the harmless set is written with its own words. The answer for the last word asked
# about is kept, because one command line names git many times, and the caller's own reading of a
# push is put back, which the ask would otherwise replace.
MT__PUSH_GIT_WORD=""; MT__PUSH_GIT_IS=1
mt__push_is_git() {  # $1 = a command's first word
  local sub act rec
  local -a args=()
  case "$1" in ''|*/*|*[!A-Za-z0-9_.-]*) return 1 ;; esac
  case "$1" in *git*) ;; *) return 1 ;; esac
  if [ "$1" != "$MT__PUSH_GIT_WORD" ]; then
    sub="${PS_RUN_SUB:-}"; act="${PS_RUN_ACT:-}"; rec="${PS__REC:-}"; args=(${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"})
    MT__PUSH_GIT_WORD="$1"; MT__PUSH_GIT_IS=1
    ps_runs_git "$1 status" status && MT__PUSH_GIT_IS=0
    PS_RUN_SUB="$sub"; PS_RUN_ACT="$act"; PS__REC="$rec"; PS_RUN_ARGS=(${args[@]+"${args[@]}"})
  fi
  return "$MT__PUSH_GIT_IS"
}

# Is one command of the harmless set, read with its own words? 1 when it is not, with what it is
# in MT__PUSH_FRONT, as general words for the refusal, and MT__PUSH_FRONT_KIND, a fixed label:
# commit, add, checkout, pull, merge, or other. A command that runs while a push does ($2) may be
# a reader of the push's output as well (MT_PUSH_READERS), and may not be a fetch.
MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=""
mt__push_harmless() {  # $1 = one command as written, $2 = anything when it runs while a push does
  local name sub row how="" opts="" a k=1 n=0 ended=0 found=0 beside="${2:-}"
  local -a pos=()
  MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=""
  mt__push_opened "$1"
  # A piece that opens with # is a comment to its line's end, which the crude cut leaves in.
  case "$MT__PUSH_BODY" in ''|fi|'}'|')'|'#'*) return 0 ;; esac
  MT__PUSH_FRONT_KIND=other
  if ! mt__push_words_plain "$MT__PUSH_BODY"; then
    if [ "$MT__PUSH_FILLED" = 1 ]; then MT__PUSH_FRONT="a command holding text the shell fills in as it runs (a variable, a substitution, a brace or a glob)"
    else MT__PUSH_FRONT="a command holding a redirect to a file, a comment, or a quote or a bracket this reading cannot follow"; fi
    return 1
  fi
  set -- ${MT__PUSH_WORDS[@]+"${MT__PUSH_WORDS[@]}"}
  [ "$#" -gt 0 ] || return 0
  if [ "$1" = rtk ]; then
    case "${2:-}" in git|ls) shift ;; esac
  fi
  name="$1"
  if mt__push_is_git "$name"; then
    while [ "${2:-}" = -C ]; do
      case "${3:-}" in ''|-*|*$'\x02'*) MT__PUSH_FRONT="a git command with -C and no folder written out"; return 1 ;; esac
      shift 2
    done
    sub="${2:-}"
    case "$sub" in
      ''|-*|*[!a-z-]*) MT__PUSH_FRONT="a git command with a setting or an option in front of its subcommand"; return 1 ;;
    esac
    name="git $sub"; shift
    case "$sub" in commit|add|checkout|pull|merge) MT__PUSH_FRONT_KIND="$sub" ;; esac
  fi
  shift
  for row in "${MT_PUSH_HARMLESS[@]}"; do
    case "$row" in "$name|"*) found=1; break ;; esac
  done
  if [ "$found" = 0 ] && [ -n "$beside" ]; then
    for row in "${MT_PUSH_READERS[@]}"; do
      case "$row" in "$name|"*) found=1; break ;; esac
    done
  fi
  if [ "$found" = 0 ]; then
    case "$name" in
      *=*) MT__PUSH_FRONT="a name set in the command (NAME=value)" ;;
      "git "*) if [ "${#name}" -le 28 ]; then MT__PUSH_FRONT="$name"; else MT__PUSH_FRONT="a git command"; fi ;;
      *[!a-z0-9_-]*|'') MT__PUSH_FRONT="a command that is not of the harmless set" ;;
      *) if [ "${#name}" -le 16 ]; then MT__PUSH_FRONT="a command that is not of the harmless set ($name)"; else MT__PUSH_FRONT="a command that is not of the harmless set"; fi ;;
    esac
    return 1
  fi
  row="${row#*|}"; how="${row%%|*}"; opts="${row#*|}"
  MT__PUSH_FRONT_KIND=other
  MT__PUSH_FRONT="$name with a word or an option the harmless set does not name for it"
  case "$how" in
    reader|lists) MT__PUSH_FRONT="$name with an option that is not named for a reader of the push's output" ;;
    fetch) [ -z "$beside" ] || { MT__PUSH_FRONT="a git fetch (it changes what the remote's branches hold here)"; return 1; } ;;
  esac
  case "$how" in
    text) MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=""; return 0 ;;
    format) case "${1:-}" in -*|$'\x02'*) return 1 ;; esac
      MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=""; return 0 ;;
  esac
  for a in "$@"; do
    case "$a" in *$'\x02'*) return 1 ;; esac
    if [ "$ended" = 1 ]; then pos+=("$a"); continue; fi
    case "$a" in
      --) ended=1 ;;
      --?*=*) case " $opts " in *" ${a%%=*} "*) ;; *) return 1 ;; esac ;;
      -*[!0-9]*|-)
        if [ "$how" = lists ] && mt__push_listed "$a" "$opts"; then continue; fi
        case "$a" in *$'\x01'*) return 1 ;; esac
        case " $opts " in
          *" $a "*) ;;
          *) case "$how" in reader|lists) mt__push_cluster "$a" "$opts" || return 1 ;; *) return 1 ;; esac ;;
        esac ;;
      -*) ;;
      *) pos+=("$a") ;;
    esac
  done
  n="${#pos[@]}"
  case "$how" in
    folder) [ "$n" -eq 1 ] && [ "$#" -eq 1 ] || { MT__PUSH_FRONT="a cd that names no one folder written out"; return 1; } ;;
    remote)
      case "$n:${pos[0]:-}" in 0:|2:show|2:get-url) ;; *) return 1 ;; esac
      case "${pos[*]:-}" in *$'\x01'*) return 1 ;; esac ;;
    fetch)
      [ "$n" -le 1 ] || { MT__PUSH_FRONT="git fetch with a refspec"; return 1; }
      case "${pos[0]:-}" in *$'\x01'*|*:*|+*) return 1 ;; esac ;;
  esac
  MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=""
  return 0
}

# Is the push itself written as git push, with nothing in front of its name but the opening words
# a harmless command may have, rtk, and names set for it that git does not read? 1 when it is
# not, with what was found in MT__PUSH_FRONT.
mt__push_plainly() {  # $1 = the push as written
  local t a re='^(rtk[[:space:]]+)?git([[:space:]]+-C[[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]|$)'
  MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=other
  mt__push_opened "$1"; t="$MT__PUSH_BODY"
  while :; do
    a="${t%%[[:space:]]*}"
    case "$a" in
      GIT_*=*|PATH=*|HOME=*|XDG_*=*|IFS=*|ENV=*|BASH_ENV=*|ZDOTDIR=*|CDPATH=*|LD_*=*|DYLD_*=*)
        MT__PUSH_FRONT="a name set for the push that git or the shell reads (${a%%=*})"; return 1 ;;
      [A-Za-z_]*=*)
        case "${a%%=*}" in *[!A-Za-z0-9_]*) break ;; esac
        case "${a#*=}" in *[!A-Za-z0-9_./:@%+=,-]*) MT__PUSH_FRONT="a name set for the push to text that is not plain"; return 1 ;; esac
        t="${t#"$a"}"; t="${t#"${t%%[![:space:]]*}"}" ;;
      *) break ;;
    esac
  done
  if [[ "$t" =~ $re ]]; then MT__PUSH_FRONT=""; MT__PUSH_FRONT_KIND=""; return 0; fi
  MT__PUSH_FRONT="the push run through another program, inside a function, a loop or a case, or with a setting of git's in front of the word push"
  return 1
}

# Can the push last read (PS_RUN_ARGS) reach the default branch? 0 with how in MT__PUSH_REACH:
# named (a refspec's destination is the default branch), head (it is HEAD), none (the push names
# no branch, so the branch checked out and its upstream decide), unread (a refspec the shell fills
# in as it runs, or with nothing behind its colon). 1 for a push whose every refspec names another
# branch, a tag or another namespace as where it goes, written out, and for a dry run, a deletion
# and a push of tags only. A refspec that holds a variable or a substitution is unread only in a
# reading with the command's own names filled in (MT__PUSH_STRICT): before that it may yet be
# filled, and a script's is not read (mt__script_pushes).
#
# MT__PUSH_QUIET is 1 when the answer is 1 because of an option that makes the push send no
# commit: a dry run, --delete, or --tags with no refspec. Each is that only as ps__push_words
# reads it, the last of the option and its --no- form deciding, on a push whose options are sure.
MT__PUSH_REACH=""; MT__PUSH_QUIET=0
mt__push_reaches() {  # $1 = the default branch's short name
  local a s dst re='\{[^}]*(,|\.\.)[^}]*\}'
  local -a specs=()
  MT__PUSH_REACH=""; MT__PUSH_QUIET=0
  ps__push_words
  if [ "$PS__PW_DRY" = 1 ] || [ "$PS__PW_DEL" = 1 ]; then MT__PUSH_QUIET=1; return 1; fi
  if [ "$MT__PUSH_STRICT" = 1 ]; then
    for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
      case "$a" in *'$'*|*'`'*) MT__PUSH_REACH=unread; return 0 ;; esac
    done
  fi
  if [ "${#PS__PW_SPECS[@]}" -eq 0 ]; then
    if [ "$PS__PW_WIDE" = --tags ] && [ "$PS__PW_SURE" = 1 ]; then MT__PUSH_QUIET=1; return 1; fi
    MT__PUSH_REACH=none; return 0
  fi
  specs=("${PS__PW_SPECS[@]}")
  # A word ps__push_words cut at a ), } or ; is read whole as well, as mt__push_lands reads it.
  if [ "$MT__PUSH_EXACT" = 1 ]; then
    for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
      case "$a" in -*|*'$('*|*'`'*) ;; *[\)\}\;]*) specs+=("$a") ;; esac
    done
  fi
  for a in "${specs[@]}"; do
    s="${a#+}"
    case "$s" in *'$'*|*'`'*) continue ;; esac
    if [[ "$s" =~ $re ]]; then MT__PUSH_REACH=unread; return 0; fi
    case "$s" in *'*'*|*'?'*|*'['*) MT__PUSH_REACH=unread; return 0 ;; esac
    case "$s" in *:*) dst="${s#*:}" ;; *) dst="$s" ;; esac
    case "$dst" in \"*\") dst="${dst#\"}"; dst="${dst%\"}" ;; esac
    if [ -z "$dst" ]; then MT__PUSH_REACH=unread; return 0; fi
    if ps__names_head "$dst"; then MT__PUSH_REACH=head; return 0; fi
    dst="${dst#refs/heads/}"; dst="${dst#heads/}"
    if [ "$dst" = "$1" ]; then MT__PUSH_REACH=named; return 0; fi
  done
  return 1
}

# Can something written after the push run while it does? Read from the command's text behind the
# push, to its end, because the push may stand in a group or a conditional that is piped or put in
# the background as a whole: one & anywhere there (background), or one bar anywhere there (pipe).
# The text is not parsed, so a bar or an & inside a quoted word counts as well, which refuses more
# and never less. The first place the push's text stands is the one read, which has the most
# behind it, and a push whose text is not found is read with the whole command behind it. What was
# found into MT__PUSH_FRONT, which of the two into MT__PUSH_BESIDE_HOW, and the text behind the
# push into MT__PUSH_BESIDE_REST.
MT__PUSH_BESIDE_HOW=""; MT__PUSH_BESIDE_REST=""
mt__push_beside() {  # $1 = the whole command, $2 = the push as written
  local rest="$1" amp='(^|[^&<>|])&($|[^&>])' bar='(^|[^|>])[|]($|[^|])'
  MT__PUSH_BESIDE_HOW=""; MT__PUSH_BESIDE_REST=""
  if [ -n "$2" ]; then
    case "$rest" in *"$2"*) rest="${rest#*"$2"}" ;; esac
  fi
  MT__PUSH_BESIDE_REST="$rest"
  if [[ "$rest" =~ $amp ]]; then
    MT__PUSH_BESIDE_HOW=background; MT__PUSH_FRONT_KIND=other
    MT__PUSH_FRONT="an & behind the push that puts it, or a group it stands in, in the background, so what is written after it runs while the push does"
    return 0
  fi
  if [[ "$rest" =~ $bar ]]; then
    MT__PUSH_BESIDE_HOW=pipe; MT__PUSH_FRONT_KIND=other
    MT__PUSH_FRONT="a pipe out of the push into another command, which runs while the push does"
    return 0
  fi
  return 1
}

# The walk over a command's commands (mt__push_route_read) keeps the first one in front of a push
# that is not of the harmless set in MT__PUSH_AHEAD, as words for the refusal, with its label in
# MT__PUSH_AHEAD_KIND, and every push after it that can reach the default branch is refused for
# it. MT__PUSH_BESIDE is what the walk over a script's commands starts from: what stands beside
# the script in the command that runs it (mt__script_route).
MT__PUSH_AHEAD=""; MT__PUSH_AHEAD_KIND=""; MT__PUSH_BESIDE=""
mt__push_passed() {  # $1 = one command that is no push, as written
  [ -z "$MT__PUSH_AHEAD" ] || return 0
  mt__push_harmless "$1" || { MT__PUSH_AHEAD="$MT__PUSH_FRONT"; MT__PUSH_AHEAD_KIND="$MT__PUSH_FRONT_KIND"; }
  return 0
}

# What stands beside a script in the command that runs it, into MT__PUSH_BESIDE: set when the
# command runs more than one script file, or holds more than one command that is not of the
# harmless set, the running of the script being one.
mt__push_script_beside() {  # $1 = command, $2 = how many script files it runs
  local rc i end n=0 seg
  MT__PUSH_BESIDE=""
  if [ "$2" -gt 1 ]; then n=2
  else
    ps__read "$1"; rc=$?
    if [ "$rc" -ne 1 ]; then
      i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
      while [ "$i" -lt "$end" ] && [ "$n" -lt 2 ]; do
        mt__push_harmless "${PS__R_TEXT[$i]}" || n=$((n + 1))
        i=$((i + 1))
      done
    else
      while IFS= read -r seg; do mt__push_harmless "$seg" || n=$((n + 1)); done <<MTEOF
$(ps__crude_cut "$1")
MTEOF
    fi
  fi
  [ "$n" -lt 2 ] || MT__PUSH_BESIDE="another command beside the script, in the command that runs it,"
  return 0
}

# The push the walk has reached (PS_RUN_ARGS): 0 with the refusal set when it can reach the default
# branch and something not of the harmless set stands in front of it, it is not written plainly,
# something runs beside it, or its refspec cannot be read. 1 for a push to judge by the checkout.
# What a push is piped into runs while the push does. Nothing here says which of the commands
# after the push the pipe reaches, so with a bar anywhere behind the push every command after it
# is held to the harmless set and the readers (MT_PUSH_READERS): the commands the reading holds,
# or the pieces of the crude cut where there is no reading.
#
# The whole command is read by name (MT__PUSH_WHOLE, which the walk holds) and is never an
# argument here: bash 3.2 copies a function's arguments for every function it calls, and this is
# called for every push of a long script.
mt__push_fronted() {  # $1 = the push as written, $2 = the default branch's short name, $3 = the push's record, or nothing
  local what="" j end seg
  if ! mt__push_reaches "$2"; then
    # An option that makes the push send nothing is git's to read, and nothing here knows every
    # setting git reads its options under, so one handed to git on the push itself is not trusted
    # to leave the option as it is written.
    { [ "$MT__PUSH_QUIET" = 1 ] && mt__push_set "$1"; } || return 1
    mt__route_push_unread "$2" "an option that makes it send nothing (a dry run, --delete or --tags alone) beside a setting handed to git on the same push (-c, --config-env, a GIT_ name, or text the shell fills in before the word push), which may change how git reads that option" "Run the push with no setting in front of the word push, as git push --dry-run origin <branch>."
    PS__SOURCE="unread setting"; return 0
  fi
  if [ -n "$MT__PUSH_AHEAD" ]; then what="$MT__PUSH_AHEAD in front of it"
  elif ! mt__push_plainly "$1"; then what="$MT__PUSH_FRONT"; MT__PUSH_AHEAD_KIND=other
  elif mt__push_beside "$MT__PUSH_WHOLE" "$1"; then
    what="$MT__PUSH_FRONT"; MT__PUSH_AHEAD_KIND=other
    if [ "$MT__PUSH_BESIDE_HOW" = pipe ]; then
      what=""
      if [ -n "${3:-}" ]; then
        j=$(($3 + 1)); end=$((PS__M_FIRST[PS__HIT] + PS__M_COUNT[PS__HIT]))
        while [ "$j" -lt "$end" ]; do
          if ! mt__push_harmless "${PS__R_TEXT[$j]}" beside; then
            what="a pipe out of the push into $MT__PUSH_FRONT, which runs while the push does"; break
          fi
          j=$((j + 1))
        done
      else
        while IFS= read -r seg; do
          if ! mt__push_harmless "$seg" beside; then
            what="a pipe out of the push into $MT__PUSH_FRONT, which runs while the push does"; break
          fi
        done <<MTEOF
$(ps__crude_cut "$MT__PUSH_BESIDE_REST")
MTEOF
      fi
    fi
  elif [ -z "${3:-}" ] && [[ "$MT__PUSH_WHOLE" =~ (^|[^\&\<\>|])\&($|[^\&\>]) ]]; then
    # The crude cut does not part a command at one &, so one anywhere in the command counts.
    what="an & that puts a command in the background, so what is written after it runs while the push does"; MT__PUSH_AHEAD_KIND=other
  fi
  if [ -n "$what" ]; then
    mt__route_push_front "$2" "$what"
    PS__SOURCE="front $MT__PUSH_AHEAD_KIND"; return 0
  fi
  if [ "$MT__PUSH_REACH" = unread ]; then
    mt__route_push_unread "$2" "a refspec the shell fills in as it runs (a variable, a substitution, a brace or a star), or one with no branch behind its colon"
    PS__SOURCE="unread refspec"; return 0
  fi
  return 1
}

# Is the push handed a setting of git's on its own command: -c or --config-env in front of the
# word push, a GIT_ name set for it, or text there that the shell fills in as the command runs?
mt__push_set() {  # $1 = the push as written
  local t="${1%%[[:space:]]push*}" re='(^|[[:space:]])(-c|--config-env(=[^[:space:]]*)?)([[:space:]]|$)'
  t="${t//[\"\'\\]/}"
  case "$t" in *'$'*|*'`'*|*GIT_*=*) return 0 ;; esac
  [[ "$t" =~ $re ]]
}

# Does the command hold a push no reading finds as one: inside a trap, whose text the shell runs
# later, or behind a subcommand of git written with a brace? What was found into MT__PUSH_FRONT,
# and into MT__PUSH_HIDDEN_SAYS, where the brace is one a suite's pass covers and the file is a
# suite without the pass, the sentence that says what it lacks (mt__push_suite_says).
#
# A subcommand whose only braces are those of a variable or an array (`"${OPTS[@]}"`, `${SUB}`)
# is refused with the rest, and goes into MT__PUSH_HIDDEN_WORD: nothing says the command pushes
# and the shell expands no brace in it, so its sentence is the one for a subcommand that is not
# a plain word (mt__git_word_says).
MT__PUSH_HIDDEN_SAYS=""
MT__PUSH_HIDDEN_WORD=""
mt__push_named_braces() {  # $1 = a word, its quotes removed
  local w="$1" re='\$\{[^{}]*\}'
  while [[ "$w" =~ $re ]]; do w="${w/"${BASH_REMATCH[0]}"/}"; done
  case "$w" in *'{'*) return 1 ;; esac
}
mt__push_hidden() {  # $1 = command
  local rc i end seg re='(^|[[:space:];&|(])trap[[:space:]]'
  MT__PUSH_FRONT=""; MT__PUSH_HIDDEN_SAYS=""; MT__PUSH_HIDDEN_WORD=""
  case "$1" in *trap*push*|*git*'{'*) ;; *) return 1 ;; esac
  ps__read "$1"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      case "${PS__R_CMD[$i]}" in
        trap[[:space:]]*push*) MT__PUSH_FRONT="the push written inside a trap, which the shell runs later, after whatever else the command does" ;;
      esac
      case "${PS__R_TOOL[$i]}" in
        git$'\x1d'*'{'*$'\x1d'*$'\x1d'*) seg="${PS__R_TOOL[$i]#git$'\x1d'}"
          case "${seg%%$'\x1d'*}" in
            *'{'*)
              # In a suite, a subcommand that is the arguments of the function it stands in is
              # not a pair of braces the shell expands (mt__push_own_words).
              if mt__push_own_words "${seg%%$'\x1d'*}" && ! ps__may_build "${PS__R_TEXT[$i]}" && mt__push_keeps_env "${PS__R_TEXT[$i]}"; then
                if mt__push_in_suite; then :
                else
                  ! mt__push_suite_says || MT__PUSH_HIDDEN_SAYS=" $MT__SUITE_SAYS"
                  MT__PUSH_FRONT="a subcommand of git written with a brace, which the shell fills in as it runs"
                fi
              elif ! mt__push_own_words "${seg%%$'\x1d'*}" && mt__push_named_braces "${seg%%$'\x1d'*}"; then
                # Refused as the brace is, in the sentence of a subcommand that is no plain word.
                MT__PUSH_HIDDEN_WORD="${seg%%$'\x1d'*}"
                MT__PUSH_FRONT="a subcommand of git that is not written as a plain word"
              else MT__PUSH_FRONT="a subcommand of git written with a brace, which the shell fills in as it runs"; fi ;;
          esac ;;
      esac
      [ -z "$MT__PUSH_FRONT" ] || return 0
      i=$((i + 1))
    done
    return 1
  fi
  if [[ "$1" =~ $re ]]; then MT__PUSH_FRONT="the push written inside a trap, which the shell runs later, after whatever else the command does"; return 0; fi
  re='(^|[[:space:];&|(])git[[:space:]]+\{'
  if [[ "$1" =~ $re ]]; then MT__PUSH_FRONT="a subcommand of git written with a brace, which the shell fills in as it runs"; return 0; fi
  return 1
}

# Does a text hold the word push as its letters, with or without quotes and backslashes between
# them (`"pu""sh"`)? Asked by a pattern, never by taking those characters out of the text, which
# bash 3.2 does a character at a time over a whole script.
mt__push_lettered() {  # $1 = a text
  local re='p["'"'"'\\]*u["'"'"'\\]*s["'"'"'\\]*h'
  case "$1" in *push*) return 0 ;; esac
  [[ "$1" =~ $re ]]
}

# Does the command hand a push to something no gate reads (claude-config#5432)? Each form is
# refused by name and never judged, since which folder such a push runs in is not known:
#
#   git's own words behind a program no reading names (`arch -arm64 git push origin HEAD:main`,
#   `g() { "$@"; }; g git push origin HEAD:main`, `su - me -c "git push origin HEAD:main"`), read
#   as mt__handed_at reads a merge's;
#   the word push among the words a function is called with, where the function runs the words
#   it is called with (mt__fn_scan: `g() { git -C "$1" "$@"; }; g . push origin HEAD:main`);
#   a subcommand of git that is a variable, where the command or the script gives that name the
#   plain value push (`SUB=push` beside `git -C "$1" $SUB origin HEAD:main`). A typed command's
#   names are filled in by mt__push_route, and a script's are not (mt__script_pushes), so this
#   is what reads the script.
#
# A script file's commands are read as a typed command's are. The one difference is a suite with
# its pass (mt__push_in_suite), where a push handed to a function the file itself defines is not
# refused: git keeps it on this machine as it keeps the suite's other pushes (Dan, 2026-12-25,
# claude-config#5432). MT__PUSH_HANDED_OWN is 1 where that pass is all a refused push lacks.
MT__PUSH_HANDED_OWN=0
MT__PUSH_PROTOCOL=""
mt__push_names_protocol() {
  local i end re='[Pp][Rr][Oo][Tt][Oo][Cc][Oo][Ll][.]'
  case "$MT__PUSH_PROTOCOL" in yes) return 0 ;; no) return 1 ;; esac
  MT__PUSH_PROTOCOL=yes
  [[ "$MT__PUSH_WHOLE" =~ $re ]] && return 0
  ps__read "$MT__PUSH_WHOLE"
  [ "$?" -ne 1 ] || return 0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    [[ "${PS__R_ASSIGNS[$i]}${PS__R_WORDS[$i]}" =~ $re ]] && return 0
    i=$((i + 1))
  done
  MT__PUSH_PROTOCOL=no
  return 1
}
mt__push_handed_kept() {  # $1 = the command that hands the push on
  MT__PUSH_HANDED_OWN=0
  mt__push_keeps_env "$1" || return 1
  ! mt__push_names_protocol || return 1
  MT__PUSH_HANDED_OWN=1
  mt__push_in_suite
}
mt__push_handed() {  # $1 = command
  local rc i end name pushed=" " sub e k w at n seg defs MT__PUSH_PROTOCOL=""
  local -a calls=() texts=() names=() lines=() subs=() own=() ownat=()
  MT__PUSH_FRONT=""; MT__PUSH_HANDED_OWN=0
  mt__push_lettered "$1" || return 1
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || return 1
  # The text is let go as an argument here: bash 3.2 copies a function's arguments for every
  # function it calls, and the walks below call several for each command of a long script. It
  # is kept by name until the functions are read, which may ask the reader about other texts
  # and so drop the reading this walk stands on.
  local cmd="$1"
  set --
  mt__fn_scan
  if [ "$MT__FN_READ" = 1 ]; then ps__read "$cmd"; fi
  cmd=""; defs="$MT__FN_DEFS"
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    # A name given the plain value push, by itself or behind export, local and the like.
    case "${PS__R_ASSIGNS[$i]}${PS__R_WORDS[$i]}" in
      *=push*|*'="push'*|*"='push"*)
        mt__flat "${PS__R_ASSIGNS[$i]}" $'\x1f'
        e="$MT__FLAT"$'\x1f'"${PS__R_WORDS[$i]}"$'\x1f'
        while IFS= read -r -d $'\x1f' w; do
          w="${w//[\"\']/}"
          case "$w" in [A-Za-z_]*=push) pushed+="${w%%=*} " ;; esac
        done <<< "$e" ;;
    esac
    case "${PS__R_TOOL[$i]}" in
      git$'\x1d'*)
        sub="${PS__R_TOOL[$i]#git$'\x1d'}"; sub="${sub%%$'\x1d'*}"
        case "$sub" in *'$'*|*'`'*) subs[${#subs[@]}]="$sub" ;; esac ;;
      ''|capitals$'\x1d'*)
        if [ -z "${PS__R_WRAP[$i]}" ]; then
          case $'\x1f'"${PS__R_WORDS[$i]}"$'\x1f' in
            *$'\x1f'push$'\x1f'*) calls[${#calls[@]}]="$i" ;;
          esac
        fi
        # A program named by a path has a wrapper, and mt__handed_at reads it all the same.
        case "${PS__R_WORDS[$i]}" in
          *push*)
            if mt__handed_at "$i" push; then
              for seg in "${MT__HANDED[@]}"; do
                texts[${#texts[@]}]="${seg#*$'\x1f'}"; names[${#names[@]}]="$MT__HANDED_NAME"; lines[${#lines[@]}]="${PS__R_TEXT[$i]}"
              done
            fi ;;
        esac ;;
    esac
    i=$((i + 1))
  done
  for i in ${calls[@]+"${calls[@]}"}; do
    ps__words_at "$i"
    at="${PS__R_AT[$i]:-0}"; name="${PS__W[$at]-}"
    [ -n "$name" ] || continue
    case "$MT__FN_HANDS" in *" $name "*) ;; *) continue ;; esac
    k=$((at + 1)); n=0
    while [ "$k" -lt "${#PS__W[@]}" ]; do
      [ "${PS__W[$k]}" != push ] || n=1
      k=$((k + 1))
    done
    [ "$n" = 1 ] || continue
    own[${#own[@]}]="$name"; ownat[${#ownat[@]}]="${PS__R_TEXT[$i]}"
  done
  # Asked only now: the answer for a suite reads other texts, which the reading the walk above
  # stood on does not outlast.
  k=0
  while [ "$k" -lt "${#own[@]}" ]; do
    if ! mt__push_handed_kept "${ownat[$k]}"; then
      MT__PUSH_FRONT="the word push handed to ${own[$k]}, a function that gives its words to git or to a program a variable names"
      return 0
    fi
    k=$((k + 1))
  done
  MT__PUSH_HANDED_OWN=0
  # A typed command that defines no function has its names filled in by mt__push_route, whose
  # own sentence says what to run in the push's place.
  [ "$MT__PUSH_SCRIPT" = 1 ] || [ "$MT__FN_DEFS" != " " ] || subs=()
  for sub in ${subs[@]+"${subs[@]}"}; do
    sub="${sub//[\"\$\{\}]/}"
    case "$pushed" in
      *" $sub "*)
        MT__PUSH_FRONT="a subcommand of git named by the variable $sub, which is set to push apart from the command that runs git"
        return 0 ;;
    esac
  done
  [ "${#texts[@]}" -lt 2 ] || ps__read_each "${texts[@]}"
  k=0
  while [ "$k" -lt "${#texts[@]}" ]; do
    MT__PUSH_HANDED_OWN=0
    case "$defs" in
      *" ${names[$k]} "*)
        if mt__push_handed_kept "${lines[$k]}"; then k=$((k + 1)); continue; fi ;;
    esac
    if ps_is_git_push "${texts[$k]}"; then
      MT__PUSH_FRONT="git's own words handed to ${names[$k]}, a program or function no gate reads"
      return 0
    fi
    k=$((k + 1))
  done
  MT__PUSH_HANDED_OWN=0
  return 1
}

# Does the command name the repository its git commands run in by a way no gate follows: git's
# --git-dir or --work-tree on a push, GIT_DIR or GIT_WORK_TREE set anywhere in it, or a pushd? The
# reading of a cd and of git -C (ps_repo_dir) knows none of them, so the push would be judged
# against the session's repository. MT__PUSH_ELSE names the first found.
MT__PUSH_ELSE=""
mt__push_elsewhere() {  # $1 = command
  local rc i end seg cut first
  MT__PUSH_ELSE=""
  case "$1" in *--git-dir*|*--work-tree*|*GIT_DIR*|*GIT_WORK_TREE*|*pushd*) ;; *) return 1 ;; esac
  ps__read "$1"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      case $'\n'"${PS__R_ASSIGNS[$i]}" in
        *$'\n'GIT_DIR=*|*$'\n'GIT_DIR+=*) MT__PUSH_ELSE=GIT_DIR ;;
        *$'\n'GIT_WORK_TREE=*|*$'\n'GIT_WORK_TREE+=*) MT__PUSH_ELSE=GIT_WORK_TREE ;;
      esac
      case "${PS__R_CMD[$i]}" in
        pushd|pushd[[:space:]]*) MT__PUSH_ELSE=pushd ;;
        export[[:space:]]*GIT_DIR=*|declare[[:space:]]*GIT_DIR=*|typeset[[:space:]]*GIT_DIR=*) MT__PUSH_ELSE=GIT_DIR ;;
        export[[:space:]]*GIT_DIR+=*|declare[[:space:]]*GIT_DIR+=*|typeset[[:space:]]*GIT_DIR+=*) MT__PUSH_ELSE=GIT_DIR ;;
        export[[:space:]]*GIT_WORK_TREE=*|declare[[:space:]]*GIT_WORK_TREE=*|typeset[[:space:]]*GIT_WORK_TREE=*) MT__PUSH_ELSE=GIT_WORK_TREE ;;
        export[[:space:]]*GIT_WORK_TREE+=*|declare[[:space:]]*GIT_WORK_TREE+=*|typeset[[:space:]]*GIT_WORK_TREE+=*) MT__PUSH_ELSE=GIT_WORK_TREE ;;
        *--git-dir*) if ps_runs_at git "$i" push; then MT__PUSH_ELSE=--git-dir; fi ;;
        *--work-tree*) if ps_runs_at git "$i" push; then MT__PUSH_ELSE=--work-tree; fi ;;
      esac
      [ -z "$MT__PUSH_ELSE" ] || return 0
      i=$((i + 1))
    done
    return 1
  fi
  cut="$(ps__crude_cut "$1")"
  while IFS= read -r seg; do
    read -r first _ <<MTCRUDE
$seg
MTCRUDE
    case "$seg" in
      *GIT_DIR=*|*GIT_DIR+=*) MT__PUSH_ELSE=GIT_DIR ;;
      *GIT_WORK_TREE=*|*GIT_WORK_TREE+=*) MT__PUSH_ELSE=GIT_WORK_TREE ;;
      *--git-dir*) MT__PUSH_ELSE=--git-dir ;;
      *--work-tree*) MT__PUSH_ELSE=--work-tree ;;
    esac
    case "${first#[(\{]}" in pushd) MT__PUSH_ELSE=pushd ;; esac
    [ -z "$MT__PUSH_ELSE" ] || return 0
  done <<MTEOF
$cut
MTEOF
  return 1
}

# The remote's default branch the pushes of a command are judged against, as a remote tracking
# ref: origin's (ps__default_ref), or where the repository has no origin, that of its one remote,
# or of the remote the command's first push names. What a remote records as its default, then a
# main or a master it holds.
mt__push_default_ref() {  # $1 = the repository directory, $2 = command
  local dir="$1" def remotes remote="" rc i end seg cut c
  def="$(cd "$dir" 2>/dev/null && ps__default_ref)" && [ -n "$def" ] && { printf '%s' "$def"; return 0; }
  remotes="$(git -C "$dir" remote 2>/dev/null)" || return 1
  [ -n "$remotes" ] || return 1
  case "$remotes" in
    *$'\n'*)
      ps__read "$2"; rc=$?
      if [ "$rc" -ne 1 ]; then
        i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
        while [ "$i" -lt "$end" ]; do
          if ps_runs_at git "$i" push; then ps__push_words; remote="$PS__PW_REMOTE"; break; fi
          i=$((i + 1))
        done
      else
        cut="$(ps__crude_cut "$2")"
        while IFS= read -r seg; do
          case "$seg" in *push*) if ps_runs_git "$seg" push; then ps__push_words; remote="$PS__PW_REMOTE"; break; fi ;; esac
        done <<MTEOF
$cut
MTEOF
      fi
      case $'\n'"$remotes"$'\n' in *$'\n'"$remote"$'\n'*) ;; *) return 1 ;; esac ;;
    *) remote="$remotes" ;;
  esac
  [ -n "$remote" ] || return 1
  def="$(git -C "$dir" symbolic-ref --quiet "refs/remotes/$remote/HEAD" 2>/dev/null)"
  if [ -n "$def" ]; then printf '%s' "${def#refs/remotes/}"; return 0; fi
  for c in "$remote/main" "$remote/master"; do
    if git -C "$dir" rev-parse --verify --quiet "refs/remotes/$c" >/dev/null 2>&1; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

# ---- a git command whose subcommand cannot be placed (claude-config#5456) ----
# Every reading above asks whether a git command's subcommand is the word push. A subcommand the
# reader cannot place is none it can ask that of, and review after review found one more
# spelling of a push to the default branch written that way. So the spellings are not taught:
# a git command whose subcommand is not read as a plain word naming a command of git's own is
# refused by name, whatever it would have run. lib/shell-words.py says which those are, in the
# command's field (git_unplaced):
#
#   word    the subcommand is made by the shell as it runs: a brace range (`git pus{h..h}`), a
#           substitution, a variable, a pattern
#   front   a substitution written bare stands in front of it, whose output the shell cuts
#           into words, so which word is the subcommand is not known
#   option  an option in front of it is none of git's the reader knows, and may take the next
#           word as its value
#   alias   it is a plain word that is no command of git's own, which a setting of git's can
#           make another name for push (`git -c alias.p=push p`)
#   xargs   xargs hands git words nothing reads, with no subcommand written or with a push
#   own     it is the arguments of the function or script it stands in ("$@"). In a typed
#           command this is refused wherever the git command stands, in a function's body as
#           at the top level: no reading tells where a body starts and ends well enough to
#           say whose arguments they are. In a script file it is left alone (#4563), and
#           the word push handed to such a function is refused there (mt__push_handed)
#
# Two more are refused, from a record that runs no git by the reader's reading: git's name in
# capitals, which a file system that ignores capitals runs as git and the reader marks in a
# field of its own (capitals_field), and a program whose name is in braces the reader does not
# work out (a range, braces inside braces), which can spell git with no word of the line naming
# it and which the reader gives as the wrapper of the record.
#
# Asked last, as a route of its own for a typed command (mt__git_unplaced_route) and after the
# push reading of a script file (mt__script_pushes), so a command an earlier route refuses keeps
# that route's sentence. A reading asked after these routes does not keep its own: a command
# that also names a merge is refused here and the merge is not judged. A suite with its pass (mt__push_in_suite) keeps every push on this
# machine whatever its subcommands are made of, and is not refused here.
#
# The rule is asked of the texts the push reading looks in: a string eval or a shell's -c is
# handed is read by the reader as commands of its own, and a trap's action, which the reader
# leaves as a word, is asked here as a command of its own (mt__trap_action). A string a
# variable or a substitution makes as the command runs is read by nothing, so one handed to
# eval, a shell or a trap is refused where it names git (mt__names_git).
mt__route_git_unplaced() {  # $1 = what the command runs, and why it cannot be placed, $2 = how to write it
  MT_ROUTE_KIND=push
  MT_ROUTE_WHY="this command runs $1, so whether it pushes another branch onto the default branch cannot be read before the command runs, and it is refused by name. $2 A push that lands another branch on the default branch is refused then as well: open a pull request for the branch and merge it with gh pr merge <number> --repo <owner>/<name>, or bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>."
}

# The two halves of the sentence for a subcommand the shell makes as it runs, into
# MT__GIT_WORD_WHAT and MT__GIT_WORD_HOW. One home, so every reading that refuses one says the
# same.
MT__GIT_WORD_WHAT=""; MT__GIT_WORD_HOW=""
mt__git_word_says() {  # $1 = the subcommand as it is written
  MT__GIT_WORD_WHAT="git with a subcommand that is not written as a plain word ($1), which the shell makes as it runs"
  MT__GIT_WORD_HOW="Write the subcommand as the plain word it is, as git status or git push origin <branch>."
}

# Does a text name git as a word of its own, in any capitals? A longer name that holds the
# letters (github), a .git folder and a GIT_ setting are not it.
mt__names_git() {  # $1 = a text
  local re='(^|[^A-Za-z0-9_.])[Gg][Ii][Tt]($|[^A-Za-z0-9_@.:])'
  [[ "$1" =~ $re ]]
}

# The action a trap sets, a text the shell runs later, into MT__TRAP_ACTION. Fails for a record
# that is no trap, and for a trap that lists, puts a signal back or has it ignored.
#
# Where two words or more stand behind the action, all of them with it go into MT__TRAP_WORDS:
# a variable written bare is cut into words by bash and kept one word by zsh, so once its value
# is filled in, the words behind the first may be the rest of the action. The push reading
# reads a trap's whole text the same way (mt__push_hidden).
MT__TRAP_ACTION=""
MT__TRAP_WORDS=""
mt__trap_action() {  # $1 = a record of the reading held
  local k="${PS__R_AT[$1]}" n j
  MT__TRAP_ACTION=""; MT__TRAP_WORDS=""
  case "${PS__R_CMD[$1]}" in *trap[[:space:]]*) ;; *) return 1 ;; esac
  ps__words_at "$1"; n="${#PS__W[@]}"
  # From the command's own name where the reader gives its place, and from the first word where
  # it gives none. builtin and command run the trap that stands behind them.
  case "$k" in ''|*[!0-9]*) k=0 ;; esac
  while [ "$k" -lt "$n" ]; do
    case "${PS__W[$k]}" in
      trap) break ;;
      builtin|command) k=$((k + 1)) ;;
      *) return 1 ;;
    esac
  done
  k=$((k + 1))
  while [ "$k" -lt "$n" ] && [ "${PS__W[$k]}" = "--" ]; do k=$((k + 1)); done
  [ "$k" -lt "$n" ] || return 1
  case "${PS__W[$k]}" in
    ''|-|-l|-p|-lp|-pl) return 1 ;;
  esac
  # One word alone is a signal put back, unless the shell makes the word as it runs.
  if [ "$((k + 1))" -ge "$n" ]; then
    case "${PS__W[$k]}" in *'$'*|*'`'*) ;; *) return 1 ;; esac
  fi
  MT__TRAP_ACTION="${PS__W[$k]}"
  if [ "$((k + 2))" -lt "$n" ]; then
    MT__TRAP_WORDS="${PS__W[$k]}"
    j=$((k + 1))
    while [ "$j" -lt "$n" ]; do MT__TRAP_WORDS+=" ${PS__W[$j]}"; j=$((j + 1)); done
  fi
}

mt__git_unplaced() {  # $1 = command
  local rc i end tool sub code name what="" how="" act acts=() q="'" esc="'\\''"
  case "$1" in *[Gg][Ii][Tt]*) ;; *) ps__may_build "$1" || return 1 ;; esac
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || return 1
  # A function's arguments are copied each time it calls another, and the walk below calls one
  # for each record of what may be a whole script.
  set --
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    tool="${PS__R_TOOL[$i]}"
    case "$tool" in
      git$'\x1d'*)
        tool="${tool#git$'\x1d'}"; sub="${tool%%$'\x1d'*}"; tool="${tool#*$'\x1d'}"; code="${tool%%$'\x1d'*}"
        case "$code" in
          # In a typed command nothing reads the shell's own arguments, in a function's body
          # as at the top level. A script file's are left as they were.
          own) [ "$MT__PUSH_SCRIPT" = 1 ] || code=arguments ;;
        esac
        case "$code" in
          word|arguments)
            mt__git_word_says "$sub"; what="$MT__GIT_WORD_WHAT"; how="$MT__GIT_WORD_HOW"
            [ "$code" = word ] || how+=" A function that runs git with the words it is called with is refused the same way: write the git command out where the function is called." ;;
          front)
            what="git with a word in front of its subcommand that the shell fills in as it runs (a substitution written bare, whose output is cut into words), which leaves the subcommand unknown"
            how="Put the substitution in double quotes, which keeps what it prints one word, as git -C \"\$(pwd)\" status, or write its value out. A variable that holds a substitution is quoted the same way where it is used, as git -C \"\$dir\" status." ;;
          option)
            what="git with an option in front of its subcommand that no reading knows, which may take the next word as its value"
            how="Write the command with no such option in front of its subcommand, as git push origin <branch>." ;;
          alias)
            what="git with the subcommand $sub, which is no command of git's own and which a setting of git's (an alias) can make another name for push"
            how="Write git's own name for the command, as git push origin <branch>. A program git runs under that name is run by its own name in its place, as git-$sub." ;;
          xargs)
            what="git with its words handed in by xargs, which nothing here reads"
            how="Write the git command with its words on the command itself, as git push origin <branch>." ;;
        esac ;;
      capitals$'\x1d'*)
        # The reader's mark for git's name in capitals (capitals_field), typed bare or behind a
        # runner, rtk among them.
        name="${tool#capitals$'\x1d'}"; name="${name%%$'\x1d'*}"
        what="a program named $name, git's name in capitals, which a file system that ignores capitals runs as git and no gate reads as git"
        how="Write git's name in small letters, as git push origin <branch>." ;;
      '')
        case "${PS__R_WRAP[$i]}" in
          brace$'\x1d'"its name is written with braces"*)
            what="a program whose name is written with braces the shell expands, in a form no reading works out, which can spell git"
            how="Write the program's name out, as git push origin <branch>." ;;
        esac ;;
    esac
    if [ -z "$what" ]; then
      # The reader's reason for a string handed to eval or a shell that it cannot read.
      case "${PS__R_WRAP[$i]}" in
        *$'\x1d'"its command is a variable or a substitution, known only as it runs")
          if mt__names_git "${PS__R_TEXT[$i]}"; then
            what="a text handed to ${PS__R_WRAP[$i]%%$'\x1d'*} that names git and that a variable or a substitution makes as the command runs, which nothing here reads"
            how="Write the git command out as a command of its own, as git status or git push origin <branch>."
          fi ;;
      esac
    fi
    if [ -n "$what" ]; then
      ! mt__push_in_suite || return 1
      mt__route_git_unplaced "$what" "$how"
      # A suite that lacks one thing for its pass is told what (mt__push_suite_says).
      ! mt__push_suite_says || MT_ROUTE_WHY+=" $MT__SUITE_SAYS"
      return 0
    fi
    # Kept until the walk is over: asking about an action reads another text, which this
    # reading's records do not outlast.
    if mt__trap_action "$i"; then
      acts+=("$MT__TRAP_ACTION")
      [ -z "$MT__TRAP_WORDS" ] || acts+=("$MT__TRAP_WORDS")
    fi
    i=$((i + 1))
  done
  # A trap's action is asked as the string eval would be handed, so the reader reads it as the
  # commands it is, and one it cannot read is refused as eval's is.
  for act in ${acts[@]+"${acts[@]}"}; do
    case "$act" in *[Gg][Ii][Tt]*) ;; *) ps__may_build "$act" || continue ;; esac
    mt__git_unplaced "eval '${act//$q/$esc}'" && return 0
  done
  return 1
}

# The route of its own for a typed command, the last one asked (mt__unread_route). A script
# file's commands are asked where they are read (mt__script_pushes).
#
# Asked of the command as written, then with each name the command sets filled in, every
# combination in turn as the push reading fills them (mt__push_route): a git command held in a
# variable is run by eval, a shell's -c or a trap, and a program named by one may be git. A
# command that names git with more combinations than are read is refused as unread.
mt__git_unplaced_route() {  # $1 = command
  local all next
  [ -n "$MT_SESSION_DIR" ] || return 1
  mt__git_unplaced "$1" && return 0
  case "$1" in *'$'*) ;; *) return 1 ;; esac
  case "$1" in *[Gg][Ii][Tt]*) ;; *) ps__may_build "$1" || return 1 ;; esac
  all="$1"; set --
  mt__hv_gather "$all"
  [ "${#MT__HV_NAMES[@]}" -gt 0 ] || return 1
  while :; do
    mt__fill_word "$all"
    # No name the command sets stands in it: the filled text is the command as written.
    [ "${#MT__CH_NAMES[@]}" -gt 0 ] || return 1
    mt__git_unplaced "$MT__FILLED" && return 0
    next=0; mt__fillings_next || next=$?
    case "$next" in
      1) return 1 ;;
      2) mt__route_git_unplaced "git beside words built from variables this command sets in more combinations than are read" "Write each value out where its variable stands."
         return 0 ;;
    esac
  done
}

# The push read as written, then with each name the command sets to plain text filled in, every
# combination in turn as the variable route fills curl's words (mt__fill_word), and with a program
# or a subcommand that is still a variable taken for git and for push. The filled readings are the
# strict ones (MT__PUSH_STRICT): a refspec that still holds a variable or a substitution there is
# one nothing can fill in, and is refused where it may name the default branch.
# A command whose text holds no push runs one only where a pair of braces makes the word, and
# then the reader's records hold the push written out, which is what ps_is_git_push answers
# from. Asked before the route is walked, so a git subcommand in braces that makes no push
# (`git {status,-s}`) is not refused as a push nothing can read.
MT__PUSH_STRICT=0; MT__PUSH_EXACT=0; MT__PUSH_CAND=""
# 1 while a script file's commands are read (mt__script_pushes), 0 for the command itself.
MT__PUSH_SCRIPT=0
mt__push_route() {  # $1 = command
  local next all
  [ -n "$MT_SESSION_DIR" ] || return 1
  # The word may stand in quotes where it is handed to a function (`g . "pu""sh" origin`), which is
  # no push to ps_is_git_push: the text is asked for the word's letters (mt__push_lettered).
  mt__push_lettered "$1" || ps_is_git_push "$1" || return 1
  # Held by name from here, never as an argument, which bash 3.2 copies for every function called:
  # one is called below for each command of a long script.
  all="$1"; set --
  MT__PUSH_STRICT=0
  mt__push_route_read "$all" && return 0
  case "$all" in *'$'*|*'`'*) ;; *) return 1 ;; esac
  mt__hv_gather "$all"
  MT__PUSH_STRICT=1
  while :; do
    mt__fill_word "$all"
    mt__push_as_git "$MT__FILLED"
    if mt__push_route_read "$MT__PUSH_CAND"; then MT__PUSH_STRICT=0; return 0; fi
    [ "${#MT__CH_NAMES[@]}" -gt 0 ] || break
    next=0; mt__fillings_next || next=$?
    case "$next" in
      1) break ;;
      2) mt__route_push_unread "" "words built from variables this command sets in more combinations than are read"
         MT__PUSH_STRICT=0; return 0 ;;
    esac
  done
  MT__PUSH_STRICT=0
  return 1
}

# A command with each program that is still a variable in front of the word push taken for git, and
# each subcommand of git that is still a variable taken for push, into MT__PUSH_CAND: what the
# variable holds is not known, and git push is the reading that refuses more.
mt__push_as_git() {  # $1 = a command, the names it sets already filled in
  local text="$1" n=0 m rep
  local re1='(^|[;&|(]|[[:space:]])"?\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"?[[:space:]]+push([[:space:]]|$)'
  local re2='(^|[;&|(]|[[:space:]])git[[:space:]]+"?\$\{?[A-Za-z_][A-Za-z0-9_]*\}?"?([[:space:]]|$)'
  while [ "$n" -lt 8 ] && [[ "$text" =~ $re1 ]]; do
    m="${BASH_REMATCH[0]}"; rep="${BASH_REMATCH[1]}git push${BASH_REMATCH[2]}"
    text=${text/"$m"/$rep}; n=$((n + 1))
  done
  while [ "$n" -lt 16 ] && [[ "$text" =~ $re2 ]]; do
    m="${BASH_REMATCH[0]}"; rep="${BASH_REMATCH[1]}git push${BASH_REMATCH[2]}"
    text=${text/"$m"/$rep}; n=$((n + 1))
  done
  MT__PUSH_CAND="$text"
}

mt__push_route_read() {  # $1 = command
  local rc handed says=""
  # The command is held by name from here and no longer as an argument: bash 3.2 copies a
  # function's arguments for every function it calls, and the walk below calls several for each
  # command of a long script. mt__push_fronted reads it by this name.
  local MT__PUSH_WHOLE="$1"; set --
  # With no reader every reading below is the crude cut's, which reads plain text only: a
  # command it cannot read is refused as that, whatever it would have found in it. The text is
  # asked first, so a command the cut can read starts no reader here.
  if ps__crude_unread "$MT__PUSH_WHOLE"; then
    ps__read "$MT__PUSH_WHOLE"; rc=$?
    if [ "$rc" -eq 1 ] && ps__unread "$MT__PUSH_WHOLE"; then mt__route_git_unread; return 0; fi
  fi
  if mt__push_hidden "$MT__PUSH_WHOLE"; then
    if [ -n "$MT__PUSH_HIDDEN_WORD" ]; then
      mt__git_word_says "$MT__PUSH_HIDDEN_WORD"
      mt__route_git_unplaced "$MT__GIT_WORD_WHAT" "$MT__GIT_WORD_HOW"
    else
      mt__route_push_unread "" "$MT__PUSH_FRONT" "Run the push as a command of its own, written out, as git push origin <branch>.$MT__PUSH_HIDDEN_SAYS"
    fi
    return 0
  fi
  if mt__push_handed "$MT__PUSH_WHOLE"; then
    handed="$MT__PUSH_FRONT"
    # Refused for this either way. The reading of the pushes the reader names is asked first all
    # the same: where it refuses too, its sentence names the cause more closely (the folder a
    # push cannot be placed in, what a suite's file lacks for its pass), and this one stands
    # where it finds nothing.
    says="$MT__PUSH_HANDED_OWN"
    ! mt__push_route_judged || return 0
    if [ "$says" = 1 ] && mt__push_suite_says; then says=" $MT__SUITE_SAYS"; else says=""; fi
    mt__route_push_unread "" "$handed" "Write the push itself as the command, as git push origin <branch>.$says"
    return 0
  fi
  mt__push_route_judged
}

# The rest of mt__push_route_read's reading, of the command it holds as MT__PUSH_WHOLE: a push the
# reader names, placed in its repository and judged against the default branch.
mt__push_route_judged() {
  local dir rd rc i end seg loop_input short says front="" kind=""
  ps_is_git_push "$MT__PUSH_WHOLE" || return 1
  if mt__push_elsewhere "$MT__PUSH_WHOLE"; then
    mt__route_push_unread "" "its repository named by $MT__PUSH_ELSE, which no gate follows" "Name the repository with git -C <path> push, or with cd <path> in front of the push."
    return 0
  fi
  # A script's commands that name a push are read in one start before ps_repo_dir asks about each
  # in a subshell that keeps nothing, where a long script cost a start for each of them.
  [ "$MT__PUSH_SCRIPT" = 0 ] || ps_read_pushes_ahead "$MT__PUSH_WHOLE"
  dir="$(ps_repo_dir "$MT__PUSH_WHOLE" "$MT_SESSION_DIR" 2>/dev/null)"; rd=$?
  # 2 is ps_repo_dir naming no repository for a push that names one: a cd or a git -C to a folder
  # that is a variable or a substitution, is not there or is no repository, or pushes in more than
  # one repository. Judged in the session's repository, or not at all, that push would pass
  # unread. In a script the answer is about the whole file, so the push written where it can be
  # read is not placed either, and the script is refused whole (mt__script_pushes).
  if [ "$rd" -eq 2 ]; then
    if [ "$MT__PUSH_SCRIPT" = 0 ]; then
      mt__route_push_unplaced
    elif mt__push_in_suite && mt__push_all_fixture "$MT__PUSH_WHOLE"; then
      # A suite whose every push stands in a folder its own variable names: none is judged.
      return 1
    else
      # A suite that lacks one thing for its pass is told what (mt__push_suite_says).
      says=""
      if mt__push_suite_says && mt__push_all_fixture "$MT__PUSH_WHOLE"; then says=" $MT__SUITE_SAYS"; fi
      mt__route_push_unread "" "a folder that cannot be read before the script runs (a push of it stands behind a cd or a git -C to a folder that is a variable or a substitution, is not there yet, or is no repository, or it pushes in more than one repository), so no push of the script can be placed" "Run each push the script makes as a command of its own with its folder written out, as git -C <path> push origin <branch>, one repository to a command.$says"
    fi
    return 0
  fi
  { [ "$rd" -eq 0 ] && [ -n "$dir" ]; } || return 1
  ps__read "$MT__PUSH_WHOLE" || :
  MT__PUSH_DEF="$(mt__push_default_ref "$dir" "$MT__PUSH_WHOLE")" || return 1
  [ -n "$MT__PUSH_DEF" ] || return 1
  MT__PUSH_CUR="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null)" || MT__PUSH_CUR=""
  MT__PUSH_FETCHED=0
  # A script's push has in front of it what stands beside the script in the command that runs it.
  short="${MT__PUSH_DEF#*/}"; MT__PUSH_AHEAD="$MT__PUSH_BESIDE"; MT__PUSH_AHEAD_KIND="${MT__PUSH_BESIDE:+other}"
  ps__read "$MT__PUSH_WHOLE"; rc=$?
  if [ "$rc" -ne 1 ]; then
    # Each command in the order the shell reaches it: a push that can reach the default branch is
    # refused for the first command in front of it that is not of the harmless set, and otherwise
    # judged by the checkout. ps_runs_at leaves the subcommand a record does run.
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT])); MT__PUSH_EXACT=1
    while [ "$i" -lt "$end" ]; do
      if ps_runs_at git "$i" push; then
        mt__push_fronted "${PS__R_TEXT[$i]}" "$short" "$i" && return 0
        mt__push_lands "$dir" && return 0
        [ -n "$MT__PUSH_AHEAD" ] || { MT__PUSH_AHEAD="another git push"; MT__PUSH_AHEAD_KIND=other; }
      else
        mt__push_passed "${PS__R_TEXT[$i]}"
        [ "$PS_RUN_SUB" != fetch ] || MT__PUSH_FETCHED=1
      fi
      i=$((i + 1))
    done
    return 1
  fi
  MT__PUSH_EXACT=0
  loop_input="$(ps__crude_cut "$MT__PUSH_WHOLE")" || true
  while IFS= read -r seg; do
    case "$seg" in
      *push*) if ps_runs_git "$seg" push; then
          mt__push_fronted "$seg" "$short" && return 0
          mt__push_lands "$dir" && return 0
          [ -n "$MT__PUSH_AHEAD" ] || { MT__PUSH_AHEAD="another git push"; MT__PUSH_AHEAD_KIND=other; }
          continue
        fi ;;
    esac
    mt__push_passed "$seg"
    case "$seg" in *fetch*) if ps_runs_git "$seg" fetch; then MT__PUSH_FETCHED=1; fi ;; esac
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return 1
}

# Does a ref as written name the default branch's own commits: the branch here or on the remote,
# or a commit behind either?
mt__push_own() {  # $1 = a ref as written
  local r="${1%%[~^]*}" short="${MT__PUSH_DEF#*/}"
  case "$r" in
    "$short"|"refs/heads/$short"|"heads/$short"|"$MT__PUSH_DEF"|"refs/remotes/$MT__PUSH_DEF"|"remotes/$MT__PUSH_DEF") return 0 ;;
    HEAD|@|'@{u}'|'@{upstream}') [ "$MT__PUSH_CUR" = "$short" ] ;;
    *) return 1 ;;
  esac
}

# The judge mt__push_route_read hands each push to: 0 with the route set for the first refspec
# that lands another branch on the default branch, or that may and cannot be read, 1 when none does.
mt__push_lands() {  # $1 = the repository directory
  local dir="$1" a src dst short="${MT__PUSH_DEF#*/}" sent ref name chain=""
  local -a specs=()
  PS__SOURCE=""
  ps__push_words
  [ "$PS__PW_DRY" = 1 ] && return 1
  [ "$PS__PW_DEL" = 1 ] && return 1
  specs=(${PS__PW_SPECS[@]+"${PS__PW_SPECS[@]}"})
  # A push that names nothing sends the branch checked out to its own name, and one that sends
  # every branch sends the default branch to its own. A push of tags alone sends no branch, where
  # its options are sure (ps__push_words); where they are not it is read as naming nothing.
  if [ "${#specs[@]}" -eq 0 ]; then
    case "$PS__PW_WIDE" in
      --all|--branches|--mirror) specs=("$short") ;;
      --tags) [ "$PS__PW_SURE" = 1 ] && return 1
        specs=(HEAD) ;;
      *) specs=(HEAD) ;;
    esac
  fi
  # ps__push_words cuts a word at the first ), } or ; for the crude cut's sake, which takes the end
  # off a ref written with braces (feature^{commit}:main). Where the reader gave the words whole,
  # each such word is read as a refspec as well, whole.
  if [ "$MT__PUSH_EXACT" = 1 ]; then
    for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
      case "$a" in -*|*'$('*|*'`'*) ;; *[\)\}\;]*) specs+=("$a") ;; esac
    done
  fi
  for a in "${specs[@]}"; do
    src="${a#+}"
    case "$src" in *:*) dst="${src#*:}"; src="${src%%:*}" ;; *) dst="$src" ;; esac
    # The crude cut leaves a word's quotes on it.
    case "$src" in \"*\") src="${src#\"}"; src="${src%\"}" ;; esac
    case "$dst" in \"*\") dst="${dst#\"}"; dst="${dst%\"}" ;; esac
    [ -n "$src" ] || continue
    # With every name the command sets filled in, a destination that is still a variable or a
    # substitution, other than one that names the branch checked out, may be the default branch.
    if [ "$MT__PUSH_STRICT" = 1 ] && ! ps__names_head "$dst"; then
      case "$dst" in *'$'*|*'`'*)
        mt__route_push_unread "$short" "a refspec written as a variable or a substitution nothing here can fill in ($a)"
        PS__SOURCE="unread $a"; return 0 ;;
      esac
    fi
    # HEAD is the branch checked out, which nothing in front of this push can have changed
    # (mt__push_fronted).
    if ps__names_head "$dst"; then dst="$MT__PUSH_CUR"; fi
    dst="${dst#refs/heads/}"; dst="${dst#heads/}"
    [ "$dst" = "$short" ] || continue
    ps__short_ref "$src"
    # A substitution that only names the commit checked out is HEAD.
    case "$src" in '$(git rev-parse HEAD)'|'$(git rev-parse --verify HEAD)'|'$(git rev-parse @)'|'`git rev-parse HEAD`') src=HEAD ;; esac
    if [ "$MT__PUSH_STRICT" = 1 ] && ! ps__names_head "$src"; then
      case "$src" in *'$'*|*'`'*)
        mt__route_push_unread "$short" "a refspec whose source is a variable or a substitution nothing here can fill in ($a)"
        PS__SOURCE="unread $a"; return 0 ;;
      esac
    fi
    if ps__names_head "$src"; then
      sent="$(git -C "$dir" rev-parse --verify --quiet "HEAD^{commit}" 2>/dev/null)" || sent=""
      name="$MT__PUSH_CUR"
    else
      sent="$(git -C "$dir" rev-parse --verify --quiet "$src^{commit}" 2>/dev/null)" || sent=""
      name="$PS__SHORT"
    fi
    # A source that is no commit here is ps_unread_push_source's to refuse, unless a fetch in front
    # of the push may make it.
    if [ -z "$sent" ]; then
      [ "$MT__PUSH_FETCHED" = 1 ] || continue
      mt__route_push_unknown "$short" "a fetch, which can make the name $src, which is no commit here yet"
      PS__SOURCE="unknown $src"; return 0
    fi
    # Nothing the remote's default branch lacks: the push lands nothing, unless a fetch before it
    # may bring one of the remote's other branches forward.
    if git -C "$dir" merge-base --is-ancestor "$sent" "$MT__PUSH_DEF" 2>/dev/null; then
      if [ "$MT__PUSH_FETCHED" = 1 ] && ! mt__push_own "$src" && git -C "$dir" rev-parse --verify --quiet "refs/remotes/${src#refs/remotes/}" >/dev/null 2>&1; then
        mt__route_push_unknown "$short" "a fetch, which can move what $src holds here"
        PS__SOURCE="unknown $src"; return 0
      fi
      continue
    fi
    if [ "$name" != "$short" ]; then
      if [ -n "$name" ]; then mt__route_push "$short" "the commits of the branch $name"
      else mt__route_push "$short" "the commits of a checkout that is on no branch"; fi
      PS__SOURCE="lands ${name:-HEAD}"; return 0
    fi
    # The default branch's own commits here, followed through first parents: a branch whose tip is
    # one of them may only stand there, so a local one is passed over.
    chain="$(git -C "$dir" rev-list --first-parent "$MT__PUSH_DEF..$sent" 2>/dev/null)" || chain=""
    while IFS= read -r ref; do
      [ -n "$ref" ] || continue
      name="${ref#refs/remotes/}"
      case "$ref" in
        "refs/heads/$short"|refs/remotes/*/HEAD) continue ;;
        refs/remotes/*) [ "${name#*/}" != "$short" ] || continue ;;
      esac
      case "$ref" in
        refs/heads/*)
          case $'\n'"$chain"$'\n' in *$'\n'"$(git -C "$dir" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null)"$'\n'*) continue ;; esac
          name="${ref#refs/heads/}" ;;
        *) name="${ref#refs/remotes/}" ;;
      esac
      mt__route_push "$short" "the commits of the branch $name, which $short holds here and the remote's $short does not"
      PS__SOURCE="lands $name"; return 0
    done <<MTEOF
$(git -C "$dir" for-each-ref --format='%(refname)' --merged "$sent" --no-merged "$MT__PUSH_DEF" refs/heads refs/remotes 2>/dev/null)
MTEOF
  done
  return 1
}

# The pull request number if the command names one; empty otherwise, in which
# case gh resolves it from the current branch, which is also what the merge
# itself would do.
#
# A merge through the GitHub API names its number in the endpoint (REST), or names the pull request
# by its node id (GraphQL), which GitHub resolves (mt__node_target); one whose pull request cannot be
# read (mt_api_merge_untold) answers EMPTY here, and every gate refuses it before asking this, because
# empty means the current branch's pull request, which is not the one that merge names (L75).
mt_pr_number() {  # $1 = command
  local seg prev tok
  local -a MT_TOKENS
  ps__read "$1" || :
  mt__read_selector "$1"
  case "$MT_SEL_ROUTE" in
    graphql) mt__node_target "$MT_SEL_NODE" && printf '%s' "$MT_NODE_PR"; return ;;
    untold) return ;;
  esac
  [ -n "$MT_SEL_PR" ] && { printf '%s' "$MT_SEL_PR"; return; }

  # A wrapper takes the number as its FIRST POSITIONAL argument, and reading it beats
  # inferring one from the current branch, which after a merge is the thing most likely
  # to have moved (claude-config#351).
  #
  # A token is positional when the token before it is not a flag. `--` is the end of
  # options marker rather than a flag, so `npm run merge -- 680` still names 680.
  #
  # When no positional number can be found it answers EMPTY, deliberately, so gh
  # resolves from the branch. The tempting fallback, taking the first run of digits
  # anywhere in the segment, reads `--timeout 900 42` as pull request 900, and a gate
  # that reads the wrong pull request's record is worse than one that reads none (L75).
  local loop_input; loop_input="$(mt_command_segments "$1")" || true
  while IFS= read -r seg; do
    mt_segment_runs_wrapper "$seg" || continue
    prev=""
    # Read into an array rather than looping over an unquoted expansion, which would
    # let a `*` in the command glob against the working directory.
    read -ra MT_TOKENS <<MTEOF
$seg
MTEOF
    for tok in "${MT_TOKENS[@]}"; do
      case "$tok" in
        [0-9]*[!0-9]*|"") prev="$tok"; continue ;;
        [0-9]*) ;;
        *) prev="$tok"; continue ;;
      esac
      case "$prev" in
        --) printf '%s' "$tok"; return ;;
        -*) prev="$tok"; continue ;;
        "") prev="$tok"; continue ;;
        *) printf '%s' "$tok"; return ;;
      esac
    done
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
}

# Resolve the directory the merge will actually run in.
#
# Not necessarily the session cwd: PET keeps its git repo in a pet/ subdirectory,
# so a hook started outside any repo and gh could not resolve the pull request at
# all. That produced a false block on a green pull request the first time this
# ran.
#
# Order: the cd in force for the merge wins, because that is where the merge itself
# will run: the last cd before it in its own shell, on any line, after an
# assignment or inside a subshell, as ps_cd_target reads it (claude-config#1017).
# This used to honour only a LEADING cd, so
# `H=$(...) ; cd <repo> && <merge>` was judged in the session's folder
# (claude-config#463). A relative cd is relative to the session cwd, where the
# command runs, not to wherever the hook process stands. With no cd in force, the
# session cwd, then walk up for a repo, then look one level down.
#
# A cd that cannot be read before the command runs (a folder that is a variable or a
# substitution, or is not there) places the merge NOWHERE: it prints nothing and
# returns 2 (claude-config#5151). The session's folder never answers in its place:
# a merge behind `cd "$X"` would be judged as the pull request of a folder it does
# not run in. Every gate refuses such a merge (mt_api_merge_untold). Only a merge that
# names its repository itself is still answered, with the session's checkout: its
# pull request is read by that name, wherever the merge runs. A merge of a command
# that changes folder some way the reading of a cd does not follow (pushd, `command
# cd`, env -C, a function: mt__moves, claude-config#5300) is placed nowhere the same
# way. One of those that names its repository is answered with the folder the cd in
# force for it names, the session's checkout when there is none or it cannot be read
# (MT_PLACE_NAMED_DIR): the form places no merge, so a named one is read from the
# folder it would be read from without the form.
#
# This answers WHERE the merge runs. WHICH repository it is about can still be
# named with --repo, which gh honours first: that is mt_repo_flag's question.
#
# The FIRST merge's directory. A command with merges aimed at more than one target is refused by
# every merge gate before it asks this (mt_merge_span_why below, claude-config#1062), so the first is
# the only one.
mt_repo_dir() {  # $1 = command, $2 = session cwd
  local command="$1" d="$2" rec
  [ -n "$d" ] && [ -d "$d" ] || d=$PWD

  # The first merge with the cd in force for it, the last before it in its own shell
  # (claude-config#1017), placed as every merge of the command is (mt__place).
  ps__read "$command" || :
  rec="$(ps__action_record "$command" mt_runs_merge)" || rec=""
  if [ -z "$rec" ]; then
    # With nothing to read the command there is no record, and a merge beside a form found by its
    # words is placed nowhere, as a record's would be.
    if mt__crude_unplaced "$command"; then return 2; fi
    mt_checkout_dir "$d"; return 0
  fi
  mt__place "$rec" "$d" "$command"
  if [ -z "$MT_PLACE_UNREAD" ]; then printf '%s' "$MT_PLACE_DIR"; return 0; fi
  if [ "$MT_PLACE_UNREAD" = cd ] && [ -n "$(mt_repo_flag "${rec#*$'\x1f'}" </dev/null)" ]; then
    if [ -n "$MT_PLACE_NAMED_DIR" ]; then printf '%s' "$MT_PLACE_NAMED_DIR"; else mt_checkout_dir "$d"; fi
    return 0
  fi
  return 2
}

# Where one merge runs, from the cd in force for it as ps_cd_target reads it: that directory when it
# is one, and the checkout the session directory belongs to when no cd is in force. A relative cd is
# taken from the session directory, where the command runs. A cd that names no directory prints
# nothing and returns 2, never the session's checkout in its place (claude-config#5151).
mt__merge_dir() {  # $1 = the cd in force for the merge, or empty  $2 = session cwd (a directory)
  local from_cd="$1" d="$2"
  case "$from_cd" in
    "~") from_cd="$HOME" ;;
    "~/"*) from_cd="$HOME/${from_cd#"~/"}" ;;
    ""|/*) ;;
    *) from_cd="$d/$from_cd" ;;
  esac
  if [ -z "$from_cd" ]; then mt_checkout_dir "$d"; return 0; fi
  [ -d "$from_cd" ] || return 2
  printf '%s' "$from_cd"
}

# What stands where a work tree would in a target nothing can place (claude-config#5151): a push
# whose cd or git -C cannot be read before the command runs, and any other merge behind such a cd
# that names no repository. Neither runs in the session's folder, so neither is called a pull
# request of it. mt_target_unplaced tells one from a work tree and from a repository's name.
MT_UNPLACED_PUSH='a push whose folder cannot be read before the command runs'
MT_UNPLACED_DIR='a folder that cannot be read before the command runs'
mt_target_unplaced() {  # $1 = a target's second field, as mt_merge_targets prints it
  case "$1" in "$MT_UNPLACED_PUSH"|"$MT_UNPLACED_DIR"*) return 0 ;; esac
  return 1
}

# A cd's folder for a sentence and for a field of a target: one line holding no tab, at most 120
# characters.
mt__said_cd() {  # $1 = the folder
  local t="${1//[$'\t\n\r\x1e\x1f']/ }"
  [ "${#t}" -le 120 ] || t="${t:0:117}..."
  printf '%s' "$t"
}

# The folder of the cd in force for one merge, as the command wrote it. The reading joins each cd
# onto the one before it, so after `cd "$X"` and `cd "$Y"` the folder it holds is $X/$Y, which
# nobody typed. The cd typed is the last cd command in front of the merge whose folder ends the
# joined one. With none found, the joined folder is all there is to say.
mt__typed_cd() {  # $1 = command, $2 = one record of it
  local cmd="$1" dir="${2%%$'\x1f'*}" text="${2#*$'\x1f'}" first i words arg
  # Asked again because a question about one merge's own words moves the reading held; the
  # command's reading is kept, so this starts nothing.
  ps__read "$cmd"
  if [ "$?" -ne 1 ]; then
    first="${PS__M_FIRST[$PS__HIT]}"; i=$((first + PS__M_COUNT[PS__HIT] - 1))
    while [ "$i" -ge "$first" ]; do
      [ "${PS__R_DIR[$i]}" != "$dir" ] || [ "${PS__R_TEXT[$i]}" != "$text" ] || break
      i=$((i - 1))
    done
    i=$((i - 1))
    while [ "$i" -ge "$first" ]; do
      words="${PS__R_WORDS[$i]}"
      if [ "${words%%$'\x1f'*}" = cd ] && [ "$words" != cd ]; then
        arg="${words##*$'\x1f'}"
        case "$dir" in "$arg"|*/"$arg") mt__said_cd "$arg"; return 0 ;; esac
      fi
      i=$((i - 1))
    done
  fi
  mt__said_cd "$dir"
}

# Where ONE merge runs, from its record as ps__action_records prints it ("<the cd in force>" 0x1f
# "<its command>"): MT_PLACE_DIR, the directory, and MT_PLACE_UNREAD, which is empty when the
# directory was read and otherwise says what could not be, with MT_PLACE_DIR empty:
#   push  a push whose own git -C, or the cd in force for it, names no work tree. Read by
#         ps__record_dir, as a push's folder is read for the push route, and asked first because
#         git -C places a push whatever cd is in force.
#   cd    any other merge behind a cd that names no directory. gh has no option that names a
#         folder, so the cd in force is all there is to read. And any other merge of a command
#         that changes folder some way the reading of a cd does not follow (mt__moves,
#         claude-config#5300): MT_PLACE_FORM then names the form, and is empty for a cd, and
#         MT_PLACE_MAY is 1 where the form only can change folder (a sourced file, a command
#         named by a variable), so that nothing says a change was meant.
# Kept as one function so the folder a merge is judged in, the count of a command's merges and the
# refusal of an unplaced one cannot disagree.
#
# The command is needed: a folder change is looked for in it, not in the record. A merge asked
# about with no command is placed nowhere, with MT_PLACE_FORM the words of MT_PLACE_NO_COMMAND,
# since a merge nothing looked beside is not a merge beside no folder change.
MT_PLACE_NO_COMMAND='a merge whose command was not handed to the check'
mt__place() {  # $1 = one record, $2 = session cwd (a directory), $3 = the command the record is of
  local rec="$1" d="$2" text rc
  text="${rec#*$'\x1f'}"
  MT_PLACE_DIR=""; MT_PLACE_UNREAD=""; MT_PLACE_FORM=""; MT_PLACE_MAY=""; MT_PLACE_NAMED_DIR=""
  case "$text" in
    *push*)
      # A program still in a variable in front of the word push is taken for git, as the push
      # route takes it when it reads this command as a push (mt__push_as_git).
      mt__push_as_git "$text"
      if ps_is_git_push "$MT__PUSH_CAND" </dev/null; then
        MT_PLACE_DIR="$(ps__record_dir "${rec%%$'\x1f'*}"$'\x1f'"$MT__PUSH_CAND" "$d" 2>/dev/null)"; rc=$?
        case "$rc" in
          0) ;;
          2) MT_PLACE_DIR=""; MT_PLACE_UNREAD=push ;;
          *) MT_PLACE_DIR="$(mt_checkout_dir "$d")" ;;
        esac
        return 0
      fi ;;
  esac
  if [ -z "${3:-}" ]; then
    MT_PLACE_FORM="$MT_PLACE_NO_COMMAND"
    MT_PLACE_NAMED_DIR="$(mt__merge_dir "${rec%%$'\x1f'*}" "$d")" || MT_PLACE_NAMED_DIR=""
    MT_PLACE_UNREAD=cd
    return 0
  fi
  mt__moves "$3"
  if [ -n "$MT_MOVE_SHELL" ]; then MT_PLACE_FORM="$MT_MOVE_SHELL"; MT_PLACE_MAY="$MT_MOVE_SHELL_MAY"
  elif [ -n "$MT_MOVE_NAMED" ] && [ "$MT_MOVE_NAMED" != $'\x1e'"$rec"$'\x1e' ]; then MT_PLACE_FORM="$MT_MOVE_NAMED_FORM"; MT_PLACE_MAY=1
  else
    case "$MT_MOVE_OWN" in
      *$'\x1e'"$rec"$'\x1f'*)
        MT_PLACE_FORM="${MT_MOVE_OWN#*$'\x1e'"$rec"$'\x1f'}"; MT_PLACE_FORM="${MT_PLACE_FORM%%$'\x1e'*}" ;;
    esac
  fi
  if [ -n "$MT_PLACE_FORM" ]; then
    # Where the cd in force would have placed it, kept for a merge that names its repository: a
    # gate reads that pull request by its name, and reads the files beside it from the folder
    # it always did, so a form sends no named merge to another checkout.
    MT_PLACE_NAMED_DIR="$(mt__merge_dir "${rec%%$'\x1f'*}" "$d")" || MT_PLACE_NAMED_DIR=""
    MT_PLACE_UNREAD=cd
    return 0
  fi
  MT_PLACE_DIR="$(mt__merge_dir "${rec%%$'\x1f'*}" "$d")" || { MT_PLACE_DIR=""; MT_PLACE_UNREAD=cd; }
  return 0
}

# The folder changes of a command that the reading of a cd does not follow (claude-config#5300),
# from what the reader names for each of its commands (PS__R_MOVE, lib/shell-words.py
# folder_moves). The reading follows a cd the shell itself runs and nothing else, so the cd in
# force says nothing of where a command that changes folder any other way runs its merge: placed
# by it, such a merge is judged as the pull request of a folder it may not run in.
#   MT_MOVE_SHELL  the first form found that may move a shell of the command: pushd, popd, chdir,
#                  a cd the reading does not follow (`command cd`), an eval holding a cd. With
#                  none, the first step that runs a text no reading holds and so can change
#                  folder (a sourced file, an alias the command defines, a trap, an eval of a
#                  variable), as the command writes it, and MT_MOVE_SHELL_MAY is then 1: nothing
#                  says a change of folder was meant, so the refusal offers no cd. With
#                  none, a function the command defines beside any change of folder at all, a
#                  plain cd included: a function's commands run in the folder each call is made
#                  from, which no reading here follows. One of these ANYWHERE in the command
#                  places none of its merges. Where the form stands is not read, because a loop
#                  or a function runs a later line before an earlier one, and neither is whether
#                  a later cd undoes it: a merge refused for a form that could not have reached
#                  it is told how to be written, and one placed wrongly lands unjudged.
#   MT_MOVE_OWN    each command a runner starts in another folder (`env -C`, `sudo -D`), as its
#                  record, 0x1f and the runner with its option, 0x1e before and after each. It
#                  moves that one command and no other.
#   MT_MOVE_NAMED  each command whose own name is a variable or a substitution, as its record,
#                  0x1e before and after each, a record once, and MT_MOVE_NAMED_FORM, what the
#                  first is called. One may move the shell as a form above does, for every merge
#                  of the command but itself: the merge asked about can be that very command
#                  (`$GH pr merge 7`), which is no change of folder in front of itself.
# Kept for the command it was read from, so the questions asked of one command walk its reading
# once. To be called where the command's reading is held or can be made: it reads the command.
#
# With nothing to read the command (no python3, no reader's file, a reader that failed), the forms
# are found by their words (mt__moves_crude) and MT_MOVE_CRUDE is 1: there are no records then, so
# MT_MOVE_OWN and MT_MOVE_NAMED stay empty and mt__crude_unplaced answers in mt__place's stead.
MT_MOVE_KEY=""; MT_MOVE_SHELL=""; MT_MOVE_SHELL_MAY=""; MT_MOVE_OWN=""; MT_MOVE_NAMED=""; MT_MOVE_NAMED_FORM=""; MT_MOVE_CRUDE=""
mt__moves() {  # $1 = command
  local key="$PATH"$'\x1f'"${PS_SHELL_WORDS-}"$'\x1f'"$1" cmd="$1" rc i end marks mark shell="" fn="" changes=0 own may=""
  [ "$key" != "$MT_MOVE_KEY" ] || return 0
  MT_MOVE_KEY=""; MT_MOVE_SHELL=""; MT_MOVE_SHELL_MAY=""; MT_MOVE_OWN=""; MT_MOVE_NAMED=""; MT_MOVE_NAMED_FORM=""; MT_MOVE_CRUDE=""
  [ -n "$cmd" ] || return 0
  set --
  ps__read "$cmd"; rc=$?
  if [ "$rc" -eq 1 ]; then mt__moves_crude "$cmd"; MT_MOVE_CRUDE=1; MT_MOVE_KEY="$key"; return 0; fi
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    case "${PS__R_CMD[$i]}" in cd|cd[[:space:]]*) changes=1 ;; esac
    marks="${PS__R_MOVE[$i]-}"
    while [ -n "$marks" ]; do
      mark="${marks%%$'\x1d'*}"
      case "$marks" in *$'\x1d'*) marks="${marks#*$'\x1d'}" ;; *) marks="" ;; esac
      case "$mark" in
        S:*) changes=1; [ -n "$shell" ] || shell="${mark#S:}" ;;
        M:*) changes=1; [ -n "$may" ] || may="${mark#M:}" ;;
        F:*) [ -n "$fn" ] || fn="${mark#F:}" ;;
        V:*)
          own=$'\x1e'"${PS__R_DIR[$i]}"$'\x1f'"${PS__R_TEXT[$i]}"$'\x1e'
          case "$MT_MOVE_NAMED" in
            *"$own"*) ;;
            *) MT_MOVE_NAMED="$MT_MOVE_NAMED$own"; [ -n "$MT_MOVE_NAMED_FORM" ] || MT_MOVE_NAMED_FORM="${mark#V:}" ;;
          esac ;;
        R:*)
          # A runner that starts a shell or an eval elsewhere moves every command of the string
          # it hands over, and those are records of their own that carry no mark: it is read as
          # a form that moves a shell, since which records are that string's is not kept.
          if [ -n "${PS__R_WRAP[$i]-}" ]; then changes=1; [ -n "$shell" ] || shell="${mark#R:}"
          else MT_MOVE_OWN="$MT_MOVE_OWN"$'\x1e'"${PS__R_DIR[$i]}"$'\x1f'"${PS__R_TEXT[$i]}"$'\x1f'"${mark#R:}"$'\x1e'; fi ;;
      esac
    done
    i=$((i + 1))
  done
  if [ -n "$shell" ]; then MT_MOVE_SHELL="$shell"
  elif [ -n "$may" ]; then MT_MOVE_SHELL="$may"; MT_MOVE_SHELL_MAY=1
  elif [ -n "$fn" ] && [ "$changes" = 1 ]; then MT_MOVE_SHELL="the shell function $fn, in a command that changes folder"; fi
  MT_MOVE_KEY="$key"
}

# The forms of mt__moves for a command nothing could read, found by their words in each piece of
# the crude cut (ps__crude_cut): MT_MOVE_SHELL and MT_MOVE_SHELL_MAY, as mt__moves sets them. It
# fails closed. A form's word counts anywhere in a piece, inside a quoted string too, and so does
# a cd behind any other word of its piece, so this names every form the reading names that it can
# see and more besides: `echo pushd` and `sudo cd` are named here and not there. A command named
# by a variable is looked for at the front of each piece, past the assignments in front of it, and
# again at the front of what stands behind each `$(`, backquote, `&` and `)` of a piece, where a
# substitution, a job left running or a case's arm runs it. An assignment whose value opens a
# quote it does not close cannot be read to its end here, and neither can what command, builtin,
# exec or coproc is handed, so any later word of such a piece that opens on a variable is taken
# for the command. One is named unless its piece holds the words pr and merge: such a merge is
# refused as a merge through a variable before this is asked.
mt__moves_crude() {  # $1 = command
  local seg word plain w n runner said named loose quotes cut inner nl=$'\n' dq='"' sq="'"
  local shell="" may="" fn="" changes=0
  local -a words=() raw=()
  cut="$(ps__crude_cut "$1")"
  inner=${cut//\$\(/$nl}; inner=${inner//\`/$nl}; inner=${inner//&/$nl}; inner=${inner//)/$nl}
  [ "$inner" = "$cut" ] || cut="$cut$nl$inner"
  while IFS= read -r seg; do
    # Past blanks, what opens a group, the words that only open or continue a compound command,
    # a function's header, and the assignments in front of a command.
    loose=""
    while :; do
      seg="${seg#"${seg%%[![:space:]]*}"}"
      word="${seg%%[[:space:]]*}"
      case "$word" in
        '('*|'{'*|'!'*) seg="${seg#?}" ;;
        if|then|else|elif|do|while|until|time) seg="${seg#"$word"}" ;;
        function) fn=1; seg="${seg#function}"; seg="${seg#"${seg%%[![:space:]]*}"}"; seg="${seg#"${seg%%[[:space:]]*}"}" ;;
        [A-Za-z_]*'()'*) fn=1; seg="${seg#*'()'}" ;;
        [A-Za-z_]*=*)
          [[ "$word" =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]] || break
          quotes="${word//[^$dq$sq]/}"
          [ $(( ${#quotes} % 2 )) -eq 0 ] || loose=1
          seg="${seg#"$word"}" ;;
        *) break ;;
      esac
    done
    [ -n "$seg" ] || continue
    said="${seg:0:60}"; said="${said%"${said##*[![:space:]]}"}"
    plain="$(printf '%s' "$seg" | tr -d '\\' | tr -c 'A-Za-z0-9_./$-' ' ')"
    read -r -a words <<< "$plain"
    [ "${#words[@]}" -gt 0 ] || continue
    runner=""; n=0
    for w in "${words[@]}"; do
      n=$((n + 1))
      case "$w" in
        cd)
          changes=1
          if [ "$n" -gt 1 ] || [ "$word" != cd ]; then [ -n "$shell" ] || shell="a cd written a way no gate reads"; fi ;;
        pushd|popd|chdir) changes=1; [ -n "$shell" ] || shell="$w" ;;
        -execdir|-okdir) changes=1; [ -n "$shell" ] || shell="find -execdir" ;;
        env|sudo) runner="$w" ;;
        --chdir) [ -z "$runner" ] || { changes=1; [ -n "$shell" ] || shell="$runner --chdir"; } ;;
        --*) ;;
        -*C*) [ "$runner" != env ] || { changes=1; [ -n "$shell" ] || shell="env -C"; } ;;
        -*D*) [ "$runner" != sudo ] || { changes=1; [ -n "$shell" ] || shell="sudo -D"; } ;;
        eval) changes=1; [ -n "$may" ] || may="$said, an eval, which can change folder" ;;
        source|.) changes=1; [ -n "$may" ] || may="$said, a sourced file, which can change folder" ;;
        alias) changes=1; [ -n "$may" ] || may="$said, an alias defined here, which can change folder" ;;
        trap) changes=1; [ -n "$may" ] || may="$said, a trap, which can change folder" ;;
      esac
    done
    named=""
    case "$word" in
      */*) ;;
      '$'*|'"$'*|'`'*|'"`'*) named="$word" ;;
      command|builtin|exec|coproc) loose=1 ;;
    esac
    if [ -z "$named" ] && [ -n "$loose" ]; then
      read -r -a raw <<< "$seg"
      for w in ${raw[@]+"${raw[@]}"}; do
        case "$w" in */*) ;; '$'*|'"$'*) named="$w"; break ;; esac
      done
    fi
    if [ -n "$named" ]; then
      case " $plain " in
        *" pr merge "*|*" pr "*" merge "*) ;;
        *) changes=1; [ -n "$may" ] || may="$named, a command named by a variable, which can change folder" ;;
      esac
    fi
  done <<EOF
$cut
EOF
  case "$1" in *'()'*|*'( )'*) fn=1 ;; esac
  if [ -n "$shell" ]; then MT_MOVE_SHELL="$shell"
  elif [ -n "$may" ]; then MT_MOVE_SHELL="$may"; MT_MOVE_SHELL_MAY=1
  elif [ -n "$fn" ] && [ "$changes" = 1 ]; then MT_MOVE_SHELL="a shell function, in a command that changes folder"; fi
}

# Whether a command nothing could read merges beside a form mt__moves_crude finds, in a merge that
# names no repository: 0 with MT_PLACE_FORM and MT_PLACE_MAY set, as mt__place sets them for a
# merge it places nowhere, and 1 otherwise, a command that was read among them. With no reading
# there are no records to place, so the merges are the pieces of the crude cut that read as one,
# or the command whole where no piece does.
#
# Where the command whole is refused only as one nothing could read (mt__route_only_unread), the
# merges beside the form are the pieces the gates can name (mt__merge_named). The refusal of the
# whole stands for every other piece: counted here, `pushd "$X"` would be said to merge and to
# name no repository, and a push would be told to name one with gh pr merge.
mt__crude_unplaced() {  # $1 = command
  local seg form may any=0 asks=mt_runs_merge
  mt__moves "$1"
  [ -n "$MT_MOVE_CRUDE" ] && [ -n "$MT_MOVE_SHELL" ] || return 1
  form="$MT_MOVE_SHELL"; may="$MT_MOVE_SHELL_MAY"
  if mt__unread_route "$1" && mt__route_only_unread; then asks=mt__merge_named; fi
  while IFS= read -r seg; do
    "$asks" "$seg" </dev/null || continue
    any=1
    [ -z "$(mt_repo_flag "$seg" </dev/null)" ] || continue
    MT_PLACE_FORM="$form"; MT_PLACE_MAY="$may"
    return 0
  done <<EOF
$(ps__crude_cut "$1")
EOF
  [ "$any" = 0 ] && "$asks" "$1" </dev/null && [ -z "$(mt_repo_flag "$1" </dev/null)" ] || return 1
  MT_PLACE_FORM="$form"; MT_PLACE_MAY="$may"
  return 0
}

# The sentence for a merge placed nowhere beside the form MT_PLACE_FORM names, printed. A step
# that only can change folder (MT_PLACE_MAY) is no sign that a change was meant, so its ways on
# are to name the repository or to run the step apart, never to write a cd. A merge placed
# nowhere because no command was handed over (MT_PLACE_NO_COMMAND) is a fault of the caller, and
# is said as one: no folder change was found, and no way of writing the command mends it.
mt__form_why() {
  if [ "$MT_PLACE_FORM" = "$MT_PLACE_NO_COMMAND" ]; then
    printf 'this merge could not be checked for a change of folder, because the check was not handed the command the merge stands in, so which folder it runs in, and so which repository and which pull request it merges, cannot be read here. That is a fault in the merge gates and not in the command, so say so to Dan. A merge that names its repository is read by that name: gh pr merge <number> --repo <owner>/<name>.'
    return 0
  fi
  if [ -n "$MT_PLACE_MAY" ]; then
    printf 'this command merges beside a folder change no gate follows (%s), and the merge names no repository, so which folder the merge runs in, and so which repository and which pull request it merges, cannot be read here. The gates follow a plain cd and nothing else that changes folder, wherever in the command it stands. Judged as the pull request of the folder this session runs in, another pull request'\''s checks, lessons review and changelog record would answer for it. Name the repository in the merge itself, which works whatever that step does: gh pr merge <number> --repo <owner>/<name>. Or run that step in a command of its own before the one that merges, where the merge needs nothing the step sets.' "$(mt__said_cd "$MT_PLACE_FORM")"
    return 0
  fi
  printf 'this command merges beside a folder change no gate follows (%s), and the merge names no repository, so which folder the merge runs in, and so which repository and which pull request it merges, cannot be read here. The gates follow a plain cd and nothing else that changes folder, wherever in the command it stands. Judged as the pull request of the folder this session runs in, another pull request'\''s checks, lessons review and changelog record would answer for it. Change folder with cd <path> && gh pr merge <number> in a command that holds no other change of folder, or name the repository in the merge itself: gh pr merge <number> --repo <owner>/<name>.' "$(mt__said_cd "$MT_PLACE_FORM")"
}

# The sentence for the first merge of the command that nothing can place and that names no
# repository, printed, returning 0; 1 when every merge is placed or named (claude-config#5151).
# What every gate refuses such a command with, through mt_api_merge_untold.
#
# Asked of each merge by itself, with the reading the targets are counted from (mt_merge_targets),
# so a command whose unplaced pushes were counted as one target is refused here whatever the
# reading of the whole command made of it. To be called in a subshell: the reading of one merge's
# own words would otherwise replace the caller's reading of the command.
mt__unplaced_why() {  # $1 = command ; MT_SESSION_DIR = the session's directory, or nothing
  local cmd="$1" d="$MT_SESSION_DIR" recs rec rc i end any=0
  [ -n "$d" ] && [ -d "$d" ] || d=$PWD
  set --
  ps__read "$cmd"; rc=$?
  if [ "$rc" -eq 1 ]; then
    # Nothing could read the command, so there is no record to place: a form found by its words
    # refuses the merge all the same (mt__crude_unplaced).
    mt__crude_unplaced "$cmd" || return 1
    mt__form_why
    return 0
  fi
  # Only a command with a cd in force for one of its commands, with a folder change the reading
  # does not follow, or with a push, can hold one, and that is read from the reading already held,
  # before any merge is asked about.
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    if [ -n "${PS__R_DIR[$i]}" ] || [ -n "${PS__R_MOVE[$i]-}" ]; then any=1; break; fi
    case "${PS__R_TEXT[$i]}" in *push*) any=1; break ;; esac
    i=$((i + 1))
  done
  [ "$any" = 1 ] || return 1
  recs="$(ps__action_records "$cmd" mt_runs_merge)" || return 1
  while IFS= read -r -d $'\x1e' rec; do
    mt__place "$rec" "$d" "$cmd"
    case "$MT_PLACE_UNREAD" in
      push)
        mt__route_push_unplaced
        printf '%s' "$MT_ROUTE_WHY"
        return 0 ;;
      cd)
        [ -z "$(mt_repo_flag "${rec#*$'\x1f'}" </dev/null)" ] || continue
        if [ -n "$MT_PLACE_FORM" ]; then mt__form_why; return 0; fi
        printf 'this command merges behind a cd that cannot be read before the command runs (cd %s: a folder that is a variable or a substitution, or is not there yet), and the merge names no repository, so which repository it merges in, and so which pull request, cannot be read here. Judged as the pull request of the folder this session runs in, another pull request'\''s checks, lessons review and changelog record would answer for it. Write the folder out, as cd <path> && gh pr merge <number>, or name the repository in the merge itself: gh pr merge <number> --repo <owner>/<name>.' "$(mt__typed_cd "$cmd" "$rec")"
        return 0 ;;
    esac
  done <<< "$recs"
  return 1
}

# Does this command merge MORE THAN ONE target? Prints the sentence a gate refuses with and returns 0
# when it does; prints nothing and returns 1 when every merge in it is aimed at the same one
# (claude-config#1062).
#
# Every merge gate judges ONE pull request per command: mt_repo_dir answers for the first merge's
# directory and mt_pr_number and mt_repo_flag for the first `gh pr merge`, so in
# `cd A && gh pr merge 1; cd B && gh pr merge 2` the second pull request merged with no gate having
# read its checks, its lessons review or its changelog record. A gate genuinely acts on one pull
# request (it asks GitHub about it and pins the merge to its head), so it refuses rather than judge
# each in turn, and says how to run them so each is judged.
#
# A target is the repository the merge is about (its --repo, -R or link, else the work tree of the
# directory it runs in) together with the pull request it names, read from that merge's own command
# by the same readers the gates use. Two merges of one pull request are one target; anything else,
# a different repository or a different pull request, is a second. Any route counts (mt_runs_merge),
# so a repo's own merge tool beside a direct merge is seen too.
mt_merge_span_why() {  # $1 = command, $2 = session cwd
  local targets line key pr list="" n=0 found=0 seg
  targets="$(mt_merge_targets "$1" "${2:-}")"
  case $? in
    0) ;;
    2)
      # Nothing can read which pull request each merge is aimed at (lessons review of #1072, L490).
      # Read as one merge, a command running two would be judged by its first; so the plain cut,
      # which needs no reader and can only over cut, is asked how many merges there are, and two or
      # more are refused by name. One is the single merge every gate already handles.
      #
      # A piece refused only because nothing could read it (`pushd "$X"`) is counted with the
      # rest, unless the command whole is refused by mt__unread_route, which every gate that asks
      # this asks next (mt_api_merge_untold). Then at most one merge was found in it, and that
      # refusal says what stands in the way where this one would name two merges.
      while IFS= read -r seg; do
        mt_split_assignments "$seg"
        [ -n "$MT_REST" ] && mt_runs_merge "$MT_REST" </dev/null || continue
        n=$((n + 1))
        ! mt__merge_found "$MT_REST" </dev/null || found=$((found + 1))
      done <<MTEOF
$(mt_raw_segments "$1")
MTEOF
      [ "$n" -gt 1 ] || return 1
      if [ "$found" -le 1 ] && mt__unread_route "$1"; then return 1; fi
      printf 'this command runs more than one merge, and a merge gate judges one pull request per command, but nothing here can read which pull request each is aimed at: %s Run each merge as a command of its own.' "$(mt_reader_absent_why)"
      return 0 ;;
    *) return 1 ;;
  esac
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    key="${line#*$'\t'}"; pr="${key#*$'\t'}"; key="${key%%$'\t'*}"
    n=$((n + 1))
    # A push nothing can place is named as that: it is no pull request of any folder.
    if [ "$key" = "$MT_UNPLACED_PUSH" ]; then list+="${list:+, }$key"
    else list+="${list:+, }$(mt_pr_label "$pr") in $key"; fi
  done <<< "$targets"
  [ "$n" -gt 1 ] || return 1
  printf 'this command merges more than one pull request (%s), and a merge gate judges one pull request per command, so the merges after the first would land with no gate having read their checks, their lessons review or their changelog record (claude-config#1062). Run each merge as a command of its own.' "$list"
  return 0
}

# The DISTINCT targets of every merge in the command, one per line as
# "<owner/name>" TAB "<where>" TAB "<pr>": the repository as GitHub names it (the merge's --repo, -R
# or link, else the origin of the work tree it runs in, empty when it has none), what identifies the
# target in a sentence (that name when the merge gives one, else the work tree), and the pull
# request number (empty for the current branch's). Exit 1, printing nothing, when the command runs
# fewer than two merges: one merge is one target, answered without starting a reader per merge
# (claude-config#1062). Exit 2, printing nothing, when nothing can read the command at all, which a
# caller must not read as "one merge" (L490). A gate whose rule applies only to some repositories
# (require-changelog-tag.sh) reads the first field of each to ask whether any target is one it gates.
#
# Two merges are one target when they name the same repository as GitHub names it and the same pull
# request, however the command spelled the repository: `--repo acme/widget` and a checkout whose
# origin is acme/widget are one (lessons review of #1072). The work tree stands in only where there
# is no name at all. A merge naming no readable number is never one with another: two such merges,
# even `gh pr merge --squash || gh pr merge --admin` on one branch, count as two and are refused.
#
# With $3 set to "where", each line carries a fourth field, the directory that merge runs in, for a
# caller that acts on each merge where it ran (mt_merge_each, claude-config#1082).
#
# A merge nothing can place (mt__place, claude-config#5151) is a target with NO repository and no
# directory, its second field saying which kind it is (mt_target_unplaced), never one in the
# session's folder. Every push whose folder cannot be read is ONE such target, MT_UNPLACED_PUSH:
# counted one by one, each would read as an unnumbered pull request of the session's folder, and a
# command with several would be refused as merging several pull requests. Counted as one they are
# refused as what they are, by mt_api_merge_untold, which asks mt__unplaced_why of the same
# reading. Any other merge behind a cd that cannot be read is a target of its own, named by the cd
# as written, unless it names its repository, which places it in the session's checkout. A merge
# beside a folder change no gate follows (claude-config#5300) is a target of its own the same way,
# named by the form, unless it names its repository, which places it in the folder the cd in force
# for it names, and in the session's checkout when there is none or it cannot be read.
#
# A command typed with a pair of braces and the command the shells make of it are one merge, listed
# twice, and it is counted once, as the command made (ps__fold_built in lib/push-scope.sh).
mt_merge_targets() {  # $1 = command, $2 = session cwd, $3 = "where" to add a fourth field
  local cmd="$1" d="${2:-}" recs rec rc where unread form named flag pr top key slug id seen=$'\n'
  local -a hits=()
  [ -n "$d" ] && [ -d "$d" ] || d=$PWD
  # Read here first, so the subshell below and every question asked of each merge find the reading
  # this shell holds, each merge's own command included (#1040).
  ps__read "$cmd" || :
  recs="$(ps__action_records "$cmd" mt_runs_merge)"; rc=$?
  [ "$rc" -eq 2 ] && return 2
  [ "$rc" -eq 0 ] || return 1
  while IFS= read -r -d $'\x1e' rec; do hits[${#hits[@]}]="$rec"; done <<< "$recs"
  [ "${#hits[@]}" -gt 1 ] || return 1
  ps__fold_built
  [ "${#hits[@]}" -gt 1 ] || return 1
  for rec in "${hits[@]}"; do
    mt__place "$rec" "$d" "$cmd"
    where="$MT_PLACE_DIR"; unread="$MT_PLACE_UNREAD"; form="$MT_PLACE_FORM"; named="$MT_PLACE_NAMED_DIR"; id=""
    if [ "$unread" = push ]; then
      flag=""; pr=""; slug=""; key="$MT_UNPLACED_PUSH"
    else
      flag="$(mt_repo_flag "${rec#*$'\x1f'}" </dev/null)"
      pr="$(mt_pr_number "${rec#*$'\x1f'}" </dev/null)"
      if [ -n "$flag" ]; then
        key="$flag"; slug="$flag"
        # Named, so read by that name wherever it runs: from the session's checkout when its own
        # cd cannot be read, and from where its cd places it beside a form no gate follows.
        [ -z "$unread" ] || where="${named:-$(mt_checkout_dir "$d")}"
      elif [ "$unread" = cd ] && [ -n "$form" ]; then
        # Named by the form no gate follows, and told apart by the cd in force as well: the
        # form places neither, so nothing shows two such merges run in one folder.
        slug=""; key="$MT_UNPLACED_DIR ($(mt__said_cd "$form"))"
        id="$MT_UNPLACED_DIR"$'\x1f'"$form"$'\x1f'"${rec%%$'\x1f'*}"
      elif [ "$unread" = cd ]; then
        # Named by the cd as typed, and told apart by the folder the reading joined: two cds
        # typed alike after different cds before them are two folders.
        slug=""; key="$MT_UNPLACED_DIR (cd $(mt__typed_cd "$cmd" "$rec"))"
        id="$MT_UNPLACED_DIR"$'\x1f'"${rec%%$'\x1f'*}"
      else
        top="$(git -C "$where" rev-parse --show-toplevel 2>/dev/null)" || top=""
        key="${top:-$where}"
        slug="$(cd "$where" 2>/dev/null && mt_remote_slug)"
      fi
      slug="$(printf '%s' "$slug" | tr '[:upper:]' '[:lower:]')"
    fi
    # A merge whose number cannot be read is its own target, never folded into another merge of the
    # same repository: nothing shows the two are the same pull request (merge time lessons review of
    # #1072). Only a readable number repeated is one target, and every push nothing can place.
    if [ -n "$pr" ] || [ "$unread" = push ]; then
      [ -n "$id" ] || id="${slug:-$key}"
      case "$seen" in *$'\n'"$id"$'\t'"$pr"$'\n'*) continue ;; esac
      seen+="$id"$'\t'"$pr"$'\n'
    fi
    if [ "${3:-}" = where ]; then printf '%s\t%s\t%s\t%s\n' "$slug" "$key" "$pr" "$where"
    else printf '%s\t%s\t%s\n' "$slug" "$key" "$pr"; fi
  done
  return 0
}

# EVERY merge in the command, for a hook that acts after a merge rather than gating one
# (pr-merge-quiz.sh, sync-main-to-dev.sh, claude-config#1082). One line per distinct target, as
# "<directory it runs in, or empty for a merge nothing could place: one behind a cd that cannot be
# read or a folder change no gate follows, naming no repository>" TAB "<the --repo it names, or
# empty>" TAB "<pr number, or empty>": the
# same three things those hooks read for a single merge with mt_repo_dir, mt_repo_flag and
# mt_pr_number, which is exactly what they still print for a command running one merge.
#
# The merge gates refuse a command merging more than one pull request (#1072), so these hooks meet
# one only when an override let it through, and they acted on the first merge alone: the main to dev
# sync then skipped the second merge's repository in silence. Exit 2, printing nothing, when the
# command runs more than one merge and nothing can read which pull request each is (no reader, L490):
# the caller must say so by name rather than act on the first.
mt_merge_each() {  # $1 = command, $2 = session cwd
  local targets rc line slug key pr where
  targets="$(mt_merge_targets "$1" "${2:-}" where)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      slug="${line%%$'\t'*}"; line="${line#*$'\t'}"
      key="${line%%$'\t'*}"; line="${line#*$'\t'}"
      pr="${line%%$'\t'*}"; where="${line#*$'\t'}"
      # The key is the repository the merge names when it names one, and otherwise its work tree,
      # which is an absolute path and never owner/name, or what says nothing could place it.
      case "$key" in /*) key="" ;; esac
      ! mt_target_unplaced "$key" || key=""
      printf '%s\t%s\t%s\n' "$where" "$key" "$pr"
    done <<< "$targets"
    return 0
  fi
  [ "$rc" -eq 2 ] && mt_merge_span_why "$1" "${2:-}" >/dev/null && return 2
  printf '%s\t%s\t%s\n' "$(mt_repo_dir "$1" "${2:-}")" "$(mt_repo_flag "$1")" "$(mt_pr_number "$1")"
  return 0
}

# What mt__merge_selector reads: the `gh pr merge` segment itself, its leading assignments
# removed (lessons review of #795). The selector tokenizes what it is handed and cannot see inside
# $( ), so in `GH_TOKEN=$(gh auth token -u x; true) gh pr merge 7` the merge did not sit at a command
# start and its number was lost. With no such segment it is handed nothing, so a command that runs
# no gh merge names no pull request: the whole command used to be read instead, and with no heredoc
# stripper of its own left that would read a number out of a heredoc body (claude-config#1040).
#
# Every `gh api` command is handed over too, one per line (claude-config#1181), because whether a call
# merges is the reader's question (lib/merge-selector.py): it reads them in order and answers for the
# first that merges, so a read of the same pull request before the merge is never taken for it.
#
# Which command is which is read by ps_runs_at (lib/push-scope.sh), the one reading of gh every gate
# asks, past gh's flags written in front of the subcommand (claude-config#1186, #1188). Each command
# is handed over from its own name on (PS__R_CMD): `rtk gh pr merge`, `then gh pr merge` and an
# assignment in front are the same merge, and the selector reads it from a command start.
#
# GH_REPO is the one setting written back in front of a command handed over (claude-config#4873):
# gh merges in the repository it names when the command names none, and the selector, which reads
# only from the command's own name on, would otherwise never see it (mt__env_repo_front). A command
# that nothing here could read into records is handed over marked as one whose GH_REPO cannot be
# told wherever the line names the variable at all.
#
# GH_HOST+= among a command's own settings is marked in front of it the same way
# (mt__env_host_front): what it adds to is the session's GH_HOST, which the command does not show,
# and gh sends every call that names no host of its own to the host GH_HOST names. A command that
# nothing here could read into records is marked wherever the line spells GH_HOST+= at all.
mt__selector_input() {  # $1 = command
  local i end seg env=0 host=0
  case "$1" in *GH_REPO*) env=1 ;; esac
  case "$1" in *'GH_HOST+='*) host=1 ;; esac
  local MT__ENV_FRONT="" MT__HOST_FRONT=""
  if ps__read "$1" || [ "$?" -eq 3 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      mt__flat "${PS__R_CMD[$i]}"; seg="$MT__FLAT"
      if ps_runs_at gh "$i" pr merge; then
        [ "$env" -eq 0 ] || mt__env_repo_front "$i"
        [ "$host" -eq 0 ] || mt__env_host_front "$i"
        printf '%s\n' "$MT__HOST_FRONT$MT__ENV_FRONT$seg"; return 0
      fi
      if [ "$PS_RUN_SUB" = api ]; then
        [ "$env" -eq 0 ] || mt__env_repo_front "$i"
        [ "$host" -eq 0 ] || mt__env_host_front "$i"
        printf '%s\n' "$MT__HOST_FRONT$MT__ENV_FRONT$seg"
      fi
      i=$((i + 1))
    done
    return 0
  fi
  [ "$env" -eq 0 ] || MT__ENV_FRONT="MT_GH_REPO_UNTOLD='unread:' "
  [ "$host" -eq 0 ] || MT__HOST_FRONT="MT_GH_HOST_UNTOLD='append:' "
  while IFS= read -r seg; do
    if ps_runs_gh "$seg" pr merge; then printf '%s\n' "$MT__HOST_FRONT$MT__ENV_FRONT$seg"; return 0; fi
    ps_runs_gh "$seg" api && printf '%s\n' "$MT__HOST_FRONT$MT__ENV_FRONT$seg"
  done <<MTSEOF
$(mt_command_segments "$1")
MTSEOF
  return 0
}

# Whether the gh command at record $1 of the reading this shell holds has GH_HOST+= among its own
# settings, as the word mt__selector_input writes in front of that command, into MT__HOST_FRONT:
# MT_GH_HOST_UNTOLD='append:' where it has, and nothing where it has not (lib/merge-selector.py,
# host_appended, reads it).
MT__HOST_FRONT=""
mt__env_host_front() {  # $1 = record index
  local line
  MT__HOST_FRONT=""
  while IFS= read -r line; do
    case "$line" in GH_HOST+=*) MT__HOST_FRONT="MT_GH_HOST_UNTOLD='append:' "; return 0 ;; esac
  done <<MTHOSTEOF
${PS__R_ASSIGNS[$1]-}
MTHOSTEOF
  return 0
}

# What GH_REPO is for the gh command at record $1 of the reading this shell holds, as the words
# mt__selector_input writes in front of that command, into MT__ENV_FRONT: GH_REPO='<value>' where a
# setting written in front of the command reaches gh, MT_GH_REPO_UNTOLD='<kind>:<what>' where
# whether one reaches it cannot be told, and nothing where the line gives gh none
# (lib/merge-selector.py, from_env, reads them and says what each kind is).
#
# The setting is the last GH_REPO among the command's own settings, found again among the words in
# front of gh, where its place is known. Which word is gh is the reader's to say (PS__R_AT), never
# found here by its name. The setting is not read (unread) when the reader gives no place; when a
# reading of the words alone could take another word for the program or the program for a
# setting, which is a word in front that is no setting and is named as the program is (an
# option's value, a folder) and a program whose path holds a =; and when the words in front of gh
# hold another count of GH_REPO settings than the reader's list does: a setting whose value holds
# a line spelling one shows in that list as a setting nobody made. It may not reach gh (drop) when sudo,
# doas, env, exec or xargs stands anywhere after it, or when sudo or doas is the word that gives
# it: each can start gh without the settings in front of it, or with words the command does not
# show, and which of their options do that is not read. A setting env gives stands after env, so
# env in front of it takes nothing away. One written GH_REPO+= adds to whatever GH_REPO holds in
# the session, which the command does not show, so it cannot be told (append) wherever it stands.
#
# A command with no GH_REPO of its own can still get one from the line (set): an export, an
# assignment standing alone, a setting in front of a shell or a function that runs the merge. So
# any other command of the line that names GH_REPO marks it, but for another gh or git command,
# whose setting reaches only itself, an unset, and the string a wrapper runs, whose commands are
# records of their own.
MT__ENV_FRONT=""
mt__env_repo_front() {  # $1 = record index
  local line own="" has=0 append=0 n=0 g p=-1 k w prog base giver="" j end sq="'"
  MT__ENV_FRONT=""
  while IFS= read -r line; do
    case "$line" in
      GH_REPO=*) has=$((has + 1)); own="${line#GH_REPO=}" ;;
      GH_REPO+=*) append=1 ;;
    esac
  done <<MTENVEOF
${PS__R_ASSIGNS[$1]-}
MTENVEOF
  if [ "$append" -eq 1 ]; then MT__ENV_FRONT="MT_GH_REPO_UNTOLD='append:' "; return 0; fi
  if [ "$has" -gt 0 ]; then
    # A value the shell fills in is cut into several words where it holds a substitution, so it is
    # told apart here, before the setting is looked for among the words.
    case "$own" in *'$'*|*'`'*) MT__ENV_FRONT="MT_GH_REPO_UNTOLD='fill:' "; return 0 ;; esac
    ps__words_at "$1"
    g="${PS__R_AT[$1]-}"
    if [ -z "$g" ] || [ "$g" -ge "${#PS__W[@]}" ]; then MT__ENV_FRONT="MT_GH_REPO_UNTOLD='unread:' "; return 0; fi
    prog="${PS__W[$g]}"
    case "$prog" in *=*) MT__ENV_FRONT="MT_GH_REPO_UNTOLD='unread:' "; return 0 ;; esac
    prog="${prog##*/}"
    k=0
    while [ "$k" -lt "$g" ]; do
      w="${PS__W[$k]}"
      case "$w" in
        GH_REPO=*) n=$((n + 1)); p=$k ;;
        *=*) ;;
        *) if [ "${w##*/}" = "$prog" ]; then MT__ENV_FRONT="MT_GH_REPO_UNTOLD='unread:' "; return 0; fi ;;
      esac
      k=$((k + 1))
    done
    if [ "$n" -ne "$has" ] || [ "${PS__W[$p]}" != "GH_REPO=$own" ]; then
      MT__ENV_FRONT="MT_GH_REPO_UNTOLD='unread:' "; return 0
    fi
    # The last such word in front of the setting is the one that gives it, when one does.
    giver=""; k=0
    while [ "$k" -lt "$p" ]; do
      case "${PS__W[$k]}" in
        *=*) ;;
        *) base="${PS__W[$k]##*/}"; case "$base" in sudo|doas|env|exec|xargs) giver="$base" ;; esac ;;
      esac
      k=$((k + 1))
    done
    case "$giver" in ""|env) ;; *) MT__ENV_FRONT="MT_GH_REPO_UNTOLD='drop:$giver' "; return 0 ;; esac
    k=$((p + 1))
    while [ "$k" -lt "${#PS__W[@]}" ]; do
      base="${PS__W[$k]##*/}"
      case "$base" in sudo|doas|env|exec|xargs) MT__ENV_FRONT="MT_GH_REPO_UNTOLD='drop:$base' "; return 0 ;; esac
      k=$((k + 1))
    done
    # A value that cannot be written between single quotes, or is far longer than any repository's
    # name, is one the selector is told of and not shown.
    case "$own" in
      *"$sq"*|*$'\n'*) MT__ENV_FRONT="MT_GH_REPO_UNTOLD='repo:' " ;;
      *) if [ "${#own}" -gt 300 ]; then MT__ENV_FRONT="MT_GH_REPO_UNTOLD='repo:' "; else MT__ENV_FRONT="GH_REPO='$own' "; fi ;;
    esac
    return 0
  fi
  j="${PS__M_FIRST[$PS__HIT]}"; end=$((j + PS__M_COUNT[PS__HIT]))
  while [ "$j" -lt "$end" ]; do
    if [ "$j" -ne "$1" ]; then
      case "${PS__R_TOOL[$j]-}" in
        gh$'\x1d'*|git$'\x1d'*) ;;
        *)
          line="${PS__R_ASSIGNS[$j]-}"
          [ -n "${PS__R_WRAP[$j]-}" ] || line="$line${PS__R_WORDS[$j]-}"
          case "${PS__R_CMD[$j]-}" in
            unset|unset[[:space:]]*) ;;
            *) case "$line" in *GH_REPO*) MT__ENV_FRONT="MT_GH_REPO_UNTOLD='set:' "; return 0 ;; esac ;;
          esac ;;
      esac
    fi
    j=$((j + 1))
  done
  return 0
}

# The folder the command's gh api calls read a file's name from, into MT__DOC_DIR: the session's,
# or the one the cds before a call moved its shell to, taken from the session's when it is not
# written whole. Empty when two calls stand in different folders, when a cd names no folder that
# is there, or when nothing could read the command: a name not written whole is then one nothing
# here can place, and the selector refuses the call for it.
MT__DOC_DIR=""
mt__doc_dir() {  # $1 = command
  local i end d one="" seen=0
  MT__DOC_DIR=""
  ps__read "$1" || [ "$?" -eq 3 ] || return 0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    ps_runs_at gh "$i" api || :
    if [ "$PS_RUN_SUB" = api ]; then
      d="${PS__R_DIR[$i]}"
      case "$d" in
        "") d="$MT_SESSION_DIR" ;;
        "~") d="$HOME" ;;
        "~/"*) d="$HOME/${d#"~/"}" ;;
        /*) ;;
        *) d="$MT_SESSION_DIR/$d" ;;
      esac
      [ -d "$d" ] || return 0
      if [ "$seen" -eq 1 ] && [ "$d" != "$one" ]; then return 0; fi
      one="$d"; seen=1
    fi
    i=$((i + 1))
  done
  MT__DOC_DIR="$one"
}

# The selector's one line, read into MT_SEL_REPO, MT_SEL_PR, MT_SEL_ROUTE, MT_SEL_NODE, MT_SEL_PIN,
# MT_SEL_WHY and MT_SEL_DETAIL (lib/merge-selector.py's header says what each holds). Split by
# parameter expansion, never `IFS=$'\t' read`, which collapses the empty fields a tab separates.
#
# A selector that finished printed its one line, six tabs in it even when the command runs no
# merge, and exited 0. One that ended any other way did not read the command, and its silence is
# not the answer that nothing merges: the route is then untold with the why `stopped`, which this
# function sets and the selector never prints, and MT_SEL_DETAIL says how the run ended. A reader
# that is not installed is left as it was, since the gates refuse that by name (mt_reader_missing).
mt__read_selector() {  # $1 = command
  local sel k files="" rc tab=$'\t' tabs
  local -a f=()
  # A document file is read only for a command that names no merge: one that does was refused
  # before any file was read, and reading its file must let through nothing refused without it.
  MT__DOC_DIR=""
  if ! mt__might_merge "$1" && mt__gh_may_send_document "$1"; then files=1; mt__doc_dir "$1"; fi
  rc=0
  sel="$(mt__merge_selector "$(mt__selector_input "$1")" "$files" "$MT__DOC_DIR")" || rc=$?
  tabs="${sel//[!$tab]/}"
  if { [ "$rc" -ne 0 ] || [ "${#tabs}" -ne 6 ]; } && ! mt_reader_missing; then
    MT_SEL_REPO=""; MT_SEL_PR=""; MT_SEL_ROUTE=untold; MT_SEL_NODE=""; MT_SEL_PIN=""; MT_SEL_WHY=stopped
    if [ "$rc" -ne 0 ]; then MT_SEL_DETAIL="exit status $rc"
    else MT_SEL_DETAIL="it ended with exit status 0 and printed no answer"; fi
    return 0
  fi
  for k in 1 2 3 4 5 6; do
    f+=("${sel%%$'\t'*}")
    case "$sel" in *$'\t'*) sel="${sel#*$'\t'}" ;; *) sel="" ;; esac
  done
  f+=("$sel")
  MT_SEL_REPO="${f[0]}"; MT_SEL_PR="${f[1]}"; MT_SEL_ROUTE="${f[2]}"; MT_SEL_NODE="${f[3]}"
  MT_SEL_PIN="${f[4]}"; MT_SEL_WHY="${f[5]}"; MT_SEL_DETAIL="${f[6]}"
}

# Which pull request a GraphQL node id is, asked of GitHub (claude-config#1181). A merge mutation
# names the pull request by its node id rather than a number, and every gate needs the number and the
# repository to read its checks, its lessons review and its changelog record.
#
# Sets MT_NODE_REPO (owner/name) and MT_NODE_PR and returns 0, or sets MT_NODE_ERR to what went wrong
# and returns 1. Asked as the active account first, then each other logged-in account, scoping the
# token per call and never switching the shared one, as mt_pr_view asks: a node in a repository only
# another account can see is "not found" to this one (measured 2026-10-13: a node GitHub cannot
# resolve exits 1 with `Could not resolve to a node with the global id of '<id>'`). A node that IS
# found but is not a pull request (an issue's id, say) is final, and says what it is.
#
# A node id names one pull request for good, so the answer is remembered in MT__NODE_MEMO for the
# shell that asked: a gate asks mt_api_merge_untold in its own shell first, and every mt_pr_number
# and mt_repo_flag after it, each in a subshell of that shell, reads the answer rather than asking
# GitHub again. Read with jq, as mt_pr_view reads its answers.
MT__NODE_MEMO=""
MT__NODE_QUERY='query($id: ID!) { node(id: $id) { __typename ... on PullRequest { number repository { nameWithOwner } } } }'
mt__node_target() {  # $1 = node id
  local node="$1" account token out rc errf err row type nwo num other="" notfound=0 rest
  MT_NODE_REPO=""; MT_NODE_PR=""; MT_NODE_ERR=""
  if [ -n "$node" ]; then
    case "$MT__NODE_MEMO" in
      "$node"$'\t'*)
        rest="${MT__NODE_MEMO#*$'\t'}"; MT_NODE_REPO="${rest%%$'\t'*}"; MT_NODE_PR="${rest#*$'\t'}"
        return 0 ;;
    esac
  else
    MT_NODE_ERR="the mutation names no pull request id"; return 1
  fi
  errf=$(mktemp "${TMPDIR:-/tmp}/mt-node.XXXXXX" 2>/dev/null) || errf=""
  local -a queue=("" "@others")
  local qi=0
  while [ "$qi" -lt "${#queue[@]}" ]; do
    account="${queue[$qi]}"; qi=$((qi + 1))
    if [ "$account" = "@others" ]; then
      # shellcheck disable=SC2207
      queue+=($(gh auth status 2>/dev/null | grep -oE 'account [A-Za-z0-9_.-]+' | awk '{print $2}' | sort -u))
      continue
    fi
    if [ -z "$account" ]; then
      out=$(gh api graphql -f query="$MT__NODE_QUERY" -f id="$node" 2>"${errf:-/dev/null}"); rc=$?
    else
      token=$(gh auth token -u "$account" 2>/dev/null) || continue
      [ -n "$token" ] || continue
      out=$(GH_TOKEN="$token" gh api graphql -f query="$MT__NODE_QUERY" -f id="$node" 2>"${errf:-/dev/null}"); rc=$?
    fi
    if [ "$rc" -eq 0 ]; then
      row=$(printf '%s' "$out" | jq -r '[.data.node.__typename // "", .data.node.repository.nameWithOwner // "", (.data.node.number // "" | tostring)] | @tsv' 2>/dev/null) || row=""
      type="${row%%$'\t'*}"; rest="${row#*$'\t'}"; nwo="${rest%%$'\t'*}"; num="${rest#*$'\t'}"
      if [ "$type" = "PullRequest" ] && [ -n "$nwo" ] && [ -n "$num" ]; then
        MT_NODE_REPO="$nwo"; MT_NODE_PR="$num"
        MT__NODE_MEMO="$node"$'\t'"$nwo"$'\t'"$num"
        [ -n "$errf" ] && rm -f "$errf"
        return 0
      fi
      if [ -n "$type" ]; then
        MT_NODE_ERR="$node is a node of type $type, not a pull request"
        [ -n "$errf" ] && rm -f "$errf"
        return 1
      fi
      [ -z "$other" ] && other="gh answered with nothing this could read"
      continue
    fi
    err=""
    [ -n "$errf" ] && err=$(awk 'NF { print; exit }' "$errf")
    case "$err" in
      *"Could not resolve to a node"*) notfound=1 ;;
      *) [ -z "$other" ] && other="${err:-gh printed nothing}" ;;
    esac
  done
  [ -n "$errf" ] && rm -f "$errf"
  if [ -n "$other" ]; then MT_NODE_ERR="$other"
  elif [ "$notfound" = 1 ]; then MT_NODE_ERR="no logged-in account can see a node with the id $node"
  else MT_NODE_ERR="no logged-in account could be asked"; fi
  return 1
}

# Does this command merge through the GitHub API a pull request nothing here can name? Returns 0 and
# sets MT_API_WHY to the sentence a gate refuses with when it does; returns 1 otherwise (claude-config
# #1181). Either way it sets MT_API_ROUTE to how the first merge is made (pr, rest, graphql, untold,
# or empty for none) and MT_API_PIN to the commit the merge pins (--match-head-commit, sha=,
# expectedHeadOid), which block-red-merge.sh holds to the head it read.
#
# Call it in the gate's OWN shell, never in $( ): a GraphQL merge's node is resolved here once, and
# the answer is remembered there for every question asked after it (mt__node_target).
#
# Every merge gate asks it before mt_pr_number: a merge whose pull request cannot be read would
# otherwise be judged as the current branch's pull request, which is not the one it merges, and a
# gate that reads the wrong pull request is worse than one that reads none (L75). It refuses rather
# than letting the merge through, because letting through what cannot be judged is the gap #1181
# closes (L42). test-merge-target-address.sh fails when a merge gate stops asking it.
#
# Despite its name it answers for gh pr merge too where the repository flag cannot be read (an -R
# value gh refuses, or one with no value, claude-config#1186): read as naming no repository, that
# merge would be judged as this folder's pull request, the same wrong reading as an API merge's.
# And for a merge by a route no gate can judge (mt__unread_route, claude-config#3772), whose
# sentence names the route and the merge to type in its place.
#
# And for a merge nothing can place (claude-config#5151): one that names no repository and runs
# behind a cd that cannot be read before the command runs, or a push whose folder cannot be. Read
# as running in the session's folder, it would be judged as that folder's pull request. Asked last, of
# each merge in the command (mt__unplaced_why), once the command as a whole reads as a merge the
# gates can name.
#
# A refusal that says only that the command could not be read (mt__route_only_unread) gives way
# to the one for a merge nothing can place, where the command holds one: that sentence names the
# folder change and how to write the merge, and the command is refused by either.
mt_api_merge_untold() {  # $1 = command
  local unplaced
  if mt__merge_untold_read "$1"; then
    [ "$MT_API_WHY" = "$MT_ROUTE_WHY" ] && mt__route_only_unread || return 0
    unplaced="$(mt__unplaced_why "$1")" || return 0
    MT_API_WHY="$unplaced"
    return 0
  fi
  # Read here, so the subshell below finds the reading this shell holds.
  ps__read "$1" || :
  unplaced="$(mt__unplaced_why "$1")" || return 1
  MT_API_ROUTE=untold; MT_API_WHY="$unplaced"
  return 0
}

# The reading mt_api_merge_untold makes of the command as a whole: 0 with MT_API_WHY set when its
# merge cannot be named, 1 otherwise, with MT_API_ROUTE and MT_API_PIN set either way.
mt__merge_untold_read() {  # $1 = command
  MT_API_WHY=""; MT_API_ROUTE=""; MT_API_PIN=""
  # A merge by a route no gate can judge (a variable, curl or wget, a script file the command runs,
  # a push that lands on the default branch, claude-config#3772) is untold whatever else the
  # command runs: beside a merge the gates can name, it is the one that would land unread. Asked
  # before the test for a merge's words, which a command that runs a script or pushes need not hold.
  if mt__unread_route "$1"; then
    MT_API_ROUTE=untold; MT_API_WHY="$MT_ROUTE_WHY"
    return 0
  fi
  mt__gh_read_on "$1" || return 1
  ps__read "$1" || :
  mt__read_selector "$1"
  MT_API_ROUTE="$MT_SEL_ROUTE"; MT_API_PIN="$MT_SEL_PIN"
  case "$MT_SEL_ROUTE" in
    graphql)
      mt__node_target "$MT_SEL_NODE" && return 1
      MT_API_WHY="this command merges pull request node $MT_SEL_NODE through the GitHub API, and GitHub could not say which pull request that is ($MT_NODE_ERR), so no gate can read its checks, its lessons review or its changelog record. Check the id, or merge with gh pr merge <number> --repo <owner>/<name>."
      return 0 ;;
    untold) ;;
    *) return 1 ;;
  esac
  local name_repo="Name the repository in the command itself: gh pr merge <number> --repo <owner>/<name>, or, for a merge through gh api, the endpoint repos/<owner>/<name>/pulls/<number>/merge."
  case "$MT_SEL_WHY" in
    doc) MT_API_WHY="this command sends GitHub a GraphQL document that is not written in the command (it comes from ${MT_SEL_DETAIL:---input}), so nothing here can read whether it merges a pull request, or which one. Write the query into the command with -f query='...', or merge with gh pr merge." ;;
    filedoc) MT_API_WHY="this command sends GitHub a GraphQL document that is not written in the command, and what it sends merges a pull request ($MT_SEL_DETAIL). A merge gate judges a merge that is written in the command, so this one is refused whatever state its pull request is in. Write the mutation into the command with -f query='...', or merge with gh pr merge." ;;
    nofile) MT_API_WHY="this command sends GitHub a GraphQL document that is not written in the command, and where it comes from could not be read here ($MT_SEL_DETAIL), so nothing here can say whether it merges a pull request. Name a file that is there to read, or write the query into the command with -f query='...'." ;;
    spread) MT_API_WHY="this command's GraphQL mutation runs its fields through a fragment, so nothing here can read whether it merges a pull request, or which one. Write the fields into the mutation itself, or merge with gh pr merge." ;;
    many) MT_API_WHY="this command's GraphQL mutation merges more than one pull request, and a merge gate judges one pull request per command, so the merges after the first would land with no gate having read their checks, their lessons review or their changelog record. Run each merge as a command of its own." ;;
    noid) MT_API_WHY="this command merges a pull request through the GitHub API ($MT_SEL_DETAIL), but the pull request id it names cannot be read here: it is neither written in the mutation nor passed with -f. Write the id into the mutation or pass it with -f, or merge with gh pr merge." ;;
    endpoint) MT_API_WHY="this command merges a pull request through the GitHub API, but which repository its endpoint names ($MT_SEL_DETAIL) cannot be read here. Name it as repos/<owner>/<name>/pulls/<number>/merge, or merge with gh pr merge." ;;
    address) MT_API_WHY="this command sends the GitHub API a call that may merge a pull request, to an address nothing here can place: gh would request $MT_SEL_DETAIL, which is neither GitHub's GraphQL address written as gh itself writes it (graphql, /graphql or https://api.github.com/graphql, on github.com) nor a pull request's merge endpoint written plainly (repos/<owner>/<name>/pulls/<number>/merge). What stands at an address in other capitals, with an escape, a backslash, a trailing slash, a dot segment, punctuation after the word or a placeholder in it, or on another host, was never measured, so no gate can say whether this merges a pull request, or which one. Write the address one of those ways, or merge with gh pr merge." ;;
    repo) MT_API_WHY="this command names the repository to merge in as \"$MT_SEL_DETAIL\" (with -R or --repo), which is not a repository gh can read: gh takes owner/name, with a host in front for GitHub Enterprise, and refuses to run anything else. So no gate can tell which pull request it merges, and judging this folder's pull request in its place would judge the wrong one. Name the repository as owner/name." ;;
    stopped) MT_API_WHY="this command could not be read: the reader of the merge a command runs ($MT_SELECTOR) stopped before it answered ($MT_SEL_DETAIL), so nothing here can say whether this command merges a pull request, or which one. A reader that stopped is not a command that merges nothing. Run the command again. If the reader stops again, write the merge as gh pr merge <number> --repo <owner>/<name> in a command of its own, or reinstall the hooks with claude-sync pull." ;;
    norepo) MT_API_WHY="this command gives -R or --repo no value, so which repository it merges in cannot be read here, and gh refuses to run it. Name the repository as owner/name after the flag, or leave the flag out to merge in this folder's repository." ;;
    # GH_REPO (claude-config#4873). gh merges in the repository it names when the merge names none
    # (measured on gh 2.88.1), so each of these is a merge whose repository cannot be told, and each
    # ends with the two ways of naming it that every gate reads.
    envempty) MT_API_WHY="this command sets GH_REPO to nothing in front of a merge that names no repository itself. gh reads an empty GH_REPO as none and merges in this folder's repository, but an empty value is also what a variable that was never filled in leaves, so no gate can tell which pull request was meant. Leave GH_REPO out to merge in this folder's repository. $name_repo" ;;
    envfill) MT_API_WHY="this command sets GH_REPO in front of a merge that names no repository itself, to a value the shell fills in only when the command runs. gh merges in whichever repository it turns out to name, which nothing here can read, so no gate can tell which pull request this merges. $name_repo" ;;
    envrepo) MT_API_WHY="this command sets GH_REPO${MT_SEL_DETAIL:+ to \"$MT_SEL_DETAIL\"} in front of a merge that names no repository itself, and that value is not a repository written the way gh reads one: owner/name, with a host in front for GitHub Enterprise. So no gate can tell which pull request this merges, and judging this folder's pull request in its place would judge the wrong one. $name_repo" ;;
    envdrop) MT_API_WHY="this command sets GH_REPO in front of a merge that names no repository itself, and runs gh through $MT_SEL_DETAIL. A command run through sudo, doas, env, exec or xargs may be started without the settings written in front of it, or with words this command does not show, so whether gh merges in the repository GH_REPO names or in this folder's cannot be told here. $name_repo" ;;
    envset) MT_API_WHY="this command runs a merge that names no repository itself, in a line that names GH_REPO somewhere other than in front of that merge: an export, an assignment standing alone, a setting in front of a shell or a function, or a word of another command. Whether that GH_REPO reaches gh, and so whether gh merges in its repository or in this folder's, cannot be told here. $name_repo" ;;
    envappend) MT_API_WHY="this command writes GH_REPO+= in front of a merge that names no repository itself. That adds to whatever GH_REPO already holds in this session, which the command does not show, so no gate can tell which repository gh merges in. $name_repo" ;;
    envunread) MT_API_WHY="this command sets GH_REPO in front of a merge that names no repository itself, and where that setting stands among the command's words could not be read here (it may be part of another setting's value), so whether it reaches gh cannot be told. $name_repo" ;;
    hostappend) MT_API_WHY="this command writes GH_HOST+= in front of a merge. That adds to whatever GH_HOST already holds in this session, which the command does not show, so no gate can tell which host gh sends the merge to, and a repository named owner/name is on that host too. Take GH_HOST+= out of the command. Where the merge is on another host than github.com, name the host with the repository: gh pr merge <number> --repo <host>/<owner>/<name>." ;;
    apirepo) MT_API_WHY="this command merges a pull request through gh api and carries a repository flag ($MT_SEL_DETAIL). gh api takes no -R or --repo and refuses a call that carries one (measured on gh 2.88.1), so as written it merges nothing, and no gate can tell which repository was meant. Take the flag out: a merge endpoint names its repository itself, as repos/<owner>/<name>/pulls/<number>/merge, and a GraphQL merge names its pull request by id. Or merge with gh pr merge <number> --repo <owner>/<name>." ;;
    *) MT_API_WHY="this command merges a pull request through the GitHub API in a way nothing here can read. Merge with gh pr merge instead." ;;
  esac
  return 0
}

# WHICH pull request, and in WHICH repository, the merge the command runs names. One
# reading, because gh takes both from that one command and a gate that reads either without
# the other asks one repository about another repository's pull request (claude-config#470).
#
# Prints the one line lib/merge-selector.py prints, whose header says what each of its seven tab
# separated fields holds; mt__read_selector reads it into variables. The reading itself, gh pr merge's
# and the GitHub API's (claude-config#1181), lives in that file rather than inline here, because the
# API routes need a GraphQL reader too, and one file holds both readings of one question.
#
# gh takes the repository from --repo or -R before anything about the directory it runs in,
# so a gate asking gh about the directory is asking about a different repository whenever the
# two differ. Measured 2026-09-19 merging danwright32/backstage#26 from an Ovation session:
# refused as "gh returned nothing", because Ovation has no pull request 26. A REST merge names
# its repository in its endpoint, which gh honours the same way.
#
# A pull request given as a LINK names both, and the link wins over a --repo beside it, which
# is what gh does with the two together: measured 2026-09-19, gh pr view with the cli/cli
# link and --repo danwright32/claude-config answered about cli/cli.
#
# Only the merge's own arguments count: a `gh pr view --repo x` earlier in the same command is
# about that view. It is handed the merge's own command, read by the one reader (mt__selector_input),
# so prose about merging in a heredoc body or an echo names nothing and a real merge written after a
# heredoc is still read (L673); the walk stops at the first token it cannot read.
#
# The spellings gh accepts for one repository (owner/name, github.com/owner/name, a URL, a
# trailing .git) come back as one. A host other than github.com is kept whole, so it can never
# compare equal to a github.com remote and is refused downstream rather than read as one.
#
# IT NEEDS python3 and lib/merge-selector.py, and mt_reader_missing below is how a gate says so.
# See that comment before reaching for a fallback reader.
MT_SELECTOR="$_MT_LIB/merge-selector.py"
mt__merge_selector() {  # $1 = command, $2 = 1 to read a document gh api takes from a file, $3 = the folder its name is read from
  MT_CMD="$1" MT_DOC_FILES="${2:-}" MT_DOC_DIR="${3:-}" python3 "$MT_SELECTOR" 2>/dev/null
}

# The repository the merge NAMES, as owner/name; empty when it names none (claude-config#463,
# #470). The flag or the link, read by mt__merge_selector above, which holds the reasoning; for a
# REST merge through the API, its endpoint's; for a GraphQL one, the repository GitHub says its
# pull request node is in (mt__node_target).
mt_repo_flag() {  # $1 = command ; prints owner/name, or nothing
  mt__read_selector "$1"
  if [ "$MT_SEL_ROUTE" = graphql ]; then
    mt__node_target "$MT_SEL_NODE" && printf '%s' "$MT_NODE_REPO"
    return 0
  fi
  printf '%s' "$MT_SEL_REPO"
}

# The same answer from the command's own words alone, with GitHub not asked, for a caller that
# must not wait on GitHub or cannot reach it. Returns 1, printing nothing, for a GraphQL merge:
# only GitHub can say which repository a pull request node is in, so there is no answer to give.
mt_repo_flag_unasked() {  # $1 = command ; prints owner/name, or nothing
  mt__read_selector "$1"
  [ "$MT_SEL_ROUTE" != graphql ] || return 1
  printf '%s' "$MT_SEL_REPO"
}

# WHETHER the reader above is installed at all, and what to say when it is not (claude-config#475).
#
# mt_pr_number used to fall back to grep, so the number survived a machine with no python3. It no
# longer does: with the interpreter absent the selector answers nothing, and the number and the
# repository go with it. Every gate still fails closed, but it refuses while describing a pull
# request it could not find rather than a reader that is not installed. Two causes with one
# message, and the remedy it offers (name the repository, check the pull request) cannot clear
# this one (L11, L111).
#
# NO SECOND READER, deliberately. A grep shaped fallback reads `--match-head-commit <sha>` or
# `--body 42` as the thing being merged, and a gate that reads the WRONG pull request is worse
# than one that reads none (L75): it is the exact mistake these gates exist to stop. It would also
# be a second implementation of one rule, running on almost no machine, which is where two readers
# drift with nothing reporting it (L370, L535). So the gates refuse BY NAME instead, which is
# never more permissive than what they do today.
#
# Asked only where the reading is load bearing, which is the direct `gh pr merge`: a wrapper route
# names its number as a positional argument, read by the shell in mt_pr_number, and names no
# repository at all, so python3's absence takes nothing from it and a refusal there would be about
# a reader that run never used (L54, L324).
#
# This predicate and its sentence are ps_reader_missing and ps_reader_absent_why in push-scope.sh,
# with the interpreter and the clause filled in: the same question is asked of a payload reader in
# three other gates, and the day there were two wordings of it was the day one of them drifted
# (claude-config#480, L613).
mt_reader_missing() {  # true when the reader mt__merge_selector needs is not installed
  ps_reader_missing python3 && return 0
  # The cd in force for the merge is read by lib/shell-words.py (#1017). Without it ps_cd_target
  # answers nothing, and mt_repo_dir would judge the merge in the session directory instead
  # (lessons review of #1056, L490), so a missing file is a missing reader too.
  [ ! -f "$PS_SHELL_WORDS" ] && return 0
  # The merge's own words are read by lib/merge-selector.py (#1181), and without it the number and
  # the repository come back empty exactly as they do with no python3.
  [ ! -f "$MT_SELECTOR" ]
}

# The sentence every gate says it with, in the gates' shared vocabulary rather than one wording
# per gate (L613). Each gate adds what its own refusal is about.
mt_reader_absent_why() {
  if [ ! -f "$PS_SHELL_WORDS" ] && ! ps_reader_missing python3; then
    ps_reader_absent_why "$PS_SHELL_WORDS is missing" \
      'lib/push-scope.sh reads which directory a cd puts the merge in with it, and without that reading this gate would judge the merge in the session directory instead of the repository it runs in.' \
      'the hooks again with claude-sync pull, which restores lib/shell-words.py,'
    return
  fi
  if [ ! -f "$MT_SELECTOR" ] && ! ps_reader_missing python3; then
    ps_reader_absent_why "$MT_SELECTOR is missing" \
      'lib/merge-target.sh reads the merge'\''s own arguments with it: which pull request this command names and in which repository, by gh pr merge or through the GitHub API, and without that reading this gate would answer about whatever pull request gh resolves from the current branch instead.' \
      'the hooks again with claude-sync pull, which restores lib/merge-selector.py,'
    return
  fi
  ps_reader_absent_why 'python3 is not on PATH' \
    'lib/merge-target.sh reads the merge'\''s own arguments with it: which pull request this command names, and which repository it names with --repo, -R or a pull request link, and without that reading this gate would answer about whatever pull request gh resolves from the current branch instead.' \
    'python3'
}

# WHERE a gate looked for the pull request, and WHY it looked there, as one vocabulary for
# every gate that has to report finding nothing (L11, L605). Written inline in
# block-red-merge.sh first; a second gate needing the same sentence is a second copy that
# drifts, with each suite passing its own (L613, L370).
mt_searched_repo() {  # $1 = the repository the command names, $2 = the directory's slug, $3 = the directory
  if [ -n "$1" ]; then printf '%s' "$1"
  elif [ -n "$2" ]; then printf '%s' "$2"
  else printf 'the repository gh resolves from %s' "$3"
  fi
}

mt_searched_why() {  # the same arguments
  if [ -n "$1" ]; then printf 'the command names it'
  elif [ -n "$2" ]; then printf 'that is the repository of %s, where this merge runs' "$3"
  else printf 'that is where this merge runs'
  fi
}

# What to call the pull request in a message: no number named means gh resolves it from the
# current branch, which is a different thing to say than a number nobody could find.
mt_pr_label() {  # $1 = pr number or empty
  if [ -n "$1" ]; then printf 'pull request #%s' "$1"
  else printf 'pull request for the current branch'
  fi
}

# The checkout a directory belongs to: the directory itself, else the first
# ancestor holding a .git, else its ONE child holding one. When there is none
# anywhere, or more than one, the directory itself, unchanged, so a caller is
# still handed somewhere it can run and reports the refusal in its own words.
#
# More than one child is a refusal rather than a choice. The walk used to take
# whichever the glob yielded first, which answers ANY where the question needs
# exactly ONE (L521) and addresses a thing by its position rather than its
# identity (L237). Harmless while only the merge gate used it; not harmless once
# the issue review resolved its repository this way, because the wrong answer
# there is another project's issue numbers stamped onto this project's findings,
# and match-open-issues.py rests on a wrong "already #N" being worse than none
# (claude-config#346). An ancestor still wins: a directory INSIDE a checkout
# belongs to it whatever its own children look like.
#
# Named and separate because a second caller asks the same question for a
# different reason: the issue review's duplicate check has to find the checkout
# before it can ask gh anything, and it used to assume the project directory was
# one. In PET it is not, the workspace root sits above pet/, so gh refused there
# and the check had never once run in that project (claude-config#344). Two
# copies of this walk, one of them in Python, would be two rules that drift with
# each suite passing its own (L263, L370), so the copy in Python is a call to
# the executed mode at the foot of this file instead.
mt_checkout_dir() {  # $1 = a directory
  local d="$1" up sub
  [ -n "$d" ] && [ -d "$d" ] || d=$PWD

  up=$d
  while [ "$up" != "/" ]; do
    [ -e "$up/.git" ] && { printf '%s' "$up"; return; }
    up=$(dirname "$up")
  done

  local found="" n=0
  while IFS= read -r sub; do
    [ -n "$sub" ] || continue
    found=$sub; n=$((n + 1))
  done <<EOF
$(mt_checkout_candidates "$d")
EOF
  [ "$n" = 1 ] && { printf '%s' "$found"; return; }
  printf '%s' "$d"
}

# The child directories of $1 that are themselves checkouts, one per line, in
# glob order. Separate from the resolution above so a caller that has to REFUSE
# can name what it found: without it, an ambiguous directory reports through
# whatever generic "nothing answered" its caller falls back to, which is a
# different fault with a different remedy (L11).
mt_checkout_candidates() {  # $1 = a directory
  local d="$1" sub
  [ -n "$d" ] && [ -d "$d" ] || return 0
  for sub in "$d"/*/; do
    [ -e "${sub}.git" ] && printf '%s\n' "${sub%/}"
  done
  return 0
}

# The checkout the lessons review reads a merge's branch from (claude-config#1607). The merge's own
# directory, unless the merge names its repository (-R, --repo or a pull request link) and that
# directory is plainly not a checkout of it: no checkout at all, or one whose origin is a DIFFERENT
# GitHub repository. Then a checkout of the named repository this Mac knows answers instead: one the
# lessons review has recorded working in (pr-opened.tsv, the pull request's own opening first, then
# pr-reviews.tsv, newest first), else one directly inside the merge's directory. Each is believed
# only once its own origin names the repository (L237), since a recorded folder can be gone or hold
# something else by now. The review is keyed by the origin, so that checkout reads the same review
# the pull request's own checkout started, and the merge is held to it exactly as before: this
# changes where the branch is read, never whether the merge waits.
#
# Before, the review was run in the merge's directory whatever it was: from the home directory it
# refused as "could not run: not inside a git repository", which read as a review failure and left
# SKIP_PR_REVIEW=1 the only way through, and from a checkout of another repository it reviewed a
# commit that checkout does not hold.
#
# An origin that is not a GitHub owner/name (a local path, another host, a form mt_remote_slug does
# not read) cannot be compared, so that directory is judged as before, rather than refused on a
# guess. GitHub reads owner/name in any case, so the comparison ignores it.
#
# Sets MT_REVIEW_DIR to the directory and returns 0. With none, sets MT_REVIEW_WHY to the sentence a
# gate refuses with and returns 1. MT_REVIEW_ELSEWHERE is 1 when MT_REVIEW_DIR is not the merge's own
# directory, so the gate can say where the review was read from. Call it in this shell, never a
# subshell, so the globals reach the caller.
mt_review_checkout() {  # $1 = the directory the merge runs in, $2 = the repository it names or empty, $3 = the pull request's URL or empty
  local d="$1" named="$2" url="${3:-}" top own="" want c seen=$'\n'
  MT_REVIEW_DIR="$d"; MT_REVIEW_WHY=""; MT_REVIEW_ELSEWHERE=0
  [ -n "$named" ] || return 0
  want="$(printf '%s' "$named" | tr '[:upper:]' '[:lower:]')"
  if top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)"; then
    own="$(cd "$top" && mt_remote_slug)"
    if ! [[ "$own" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] \
      || [ "$(printf '%s' "$own" | tr '[:upper:]' '[:lower:]')" = "$want" ]; then
      return 0
    fi
  fi
  [ -n "${AR_PR_OPENED:-}" ] || . "$_MT_LIB/ai-review-common.sh" 2>/dev/null
  # The recorded folders, newest first: the pull request's own opening, then every opening, then
  # every review. Column 4 is the folder in both ledgers, column 6 the opening's pull request URL.
  local loop_input
  loop_input="$(
    for f in "${AR_PR_OPENED:-}" "${AR_PR_LEDGER:-}"; do
      [ -n "$f" ] && [ -f "$f" ] || continue
      awk -F '\t' -v u="$url" -v first="$([ "$f" = "${AR_PR_OPENED:-}" ] && echo 1)" '
        { d[NR] = $4; own[NR] = (first && u != "" && $6 == u) }
        END { if (first) for (i = NR; i > 0; i--) if (own[i]) print d[i]
              for (i = NR; i > 0; i--) print d[i] }' "$f" 2>/dev/null
    done
    mt_checkout_candidates "$d"
  )" || true
  while IFS= read -r c; do
    [ -n "$c" ] && [ -d "$c" ] || continue
    case "$seen" in *$'\n'"$c"$'\n'*) continue ;; esac
    seen="$seen$c"$'\n'
    top="$(git -C "$c" rev-parse --show-toplevel 2>/dev/null)" || continue
    [ "$(cd "$top" && mt_remote_slug | tr '[:upper:]' '[:lower:]')" = "$want" ] || continue
    MT_REVIEW_DIR="$top"; MT_REVIEW_ELSEWHERE=1
    return 0
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  local where="it runs in $d, which is not a checkout of $named"
  [ -n "$own" ] && where="it runs in $d, which is a checkout of $own, not of $named"
  MT_REVIEW_WHY="this merge names $named, but $where. The lessons review reads the pull request's branch from a checkout of its repository, and no checkout of $named is known on this Mac: none of the folders the lessons review has recorded working in, and none directly inside $d, is one. Run the same command from a checkout of $named (cd into it first, or clone it). Override, explained to Dan first: SKIP_PR_REVIEW=1 <the same command>."
  MT_REVIEW_DIR=""
  return 1
}

# Where the gh invocation's OWN words are in the command, as "start end" character offsets (#382).
# Moved here from block-red-merge.sh for claude-config#1529, so the verification merge check reads a
# merge's pin exactly as that gate does (L613).
#
# The pin has to be read from, and suggested into, exactly that stretch. The whole line used to
# serve for both, and they failed together: a piped merge was told to run
# `gh pr merge 305 --squash 2>&1 | cat --match-head-commit <sha>`, which hands the flag to cat, and
# the reading below then found the flag in that line and let the unpinned merge through with
# nothing saying so. Fixing only the suggestion would leave the next hand written copy of the same
# mistake accepted.
#
# The invocation ends at the first unquoted pipe, `&`, `;`, redirection, parenthesis or newline, and
# a file descriptor number written against its redirection (the 2 of `2>&1`) belongs to the
# redirection. Quotes are tracked, so a `--body` holding a pipe or a semicolon does not end it.
#
# Its one blind spot, stated rather than hidden: a heredoc body is scanned as if it were commands, so
# a body line that itself begins `gh pr merge` would be taken for the invocation. The matcher that
# decided this is a merge strips bodies first, and in that shape the pin is read from the body line,
# finds nothing, and refuses, so the blind spot can only refuse a merge, never let one through.
mt_merge_invocation_bounds() {  # $1 = command ; prints "start end", or fails when there is none
  local cmd="$1" n=${#1} i=0 c="" quote="" start=0 end seg
  local fd='[[:space:]]([0-9]+)$'
  while [ "$i" -le "$n" ]; do
    c="${cmd:$i:1}"   # empty at i == n, so the end of the command closes the last invocation
    if [ -n "$quote" ]; then
      if [ "$c" = "\\" ] && [ "$quote" = '"' ]; then i=$((i + 2)); continue; fi
      [ "$c" = "$quote" ] && quote=""
      i=$((i + 1)); continue
    fi
    case "$c" in
      "\\") i=$((i + 2)); continue ;;
      "'"|'"') quote="$c" ;;
      ""|"|"|"&"|";"|">"|"<"|"("|")"|$'\n')
        seg="${cmd:$start:$((i - start))}"
        # Which stretch runs the merge is the one reading of gh's (ps_runs_gh, claude-config#1188):
        # past assignments, rtk, env and sudo, and gh's flags written in front of the subcommand, so
        # `gh -R o/x pr merge 7` is told where its flag goes like any other merge.
        if case "$seg" in *merge*) true ;; *) false ;; esac && ps_runs_gh "$seg" pr merge; then
          end=$i
          if [ "$c" = ">" ] || [ "$c" = "<" ]; then
            [[ "$seg" =~ $fd ]] && end=$((end - ${#BASH_REMATCH[1]}))
          fi
          while [ "$end" -gt "$start" ]; do
            case "${cmd:$((end - 1)):1}" in
              " "|$'\t') end=$((end - 1)) ;;
              *) break ;;
            esac
          done
          printf '%s %s' "$start" "$end"
          return 0
        fi
        start=$((i + 1))
        ;;
    esac
    i=$((i + 1))
  done
  return 1
}

# The commit a merge pins: --match-head-commit on the gh pr merge invocation itself, sha= on a REST
# merge, expectedHeadOid on a GraphQL one. Sets MT_PIN_SHA (empty when it pins nothing, or pins
# something that is not hex), MT_PIN_BOUNDS ("start end" of the gh pr merge invocation, empty when
# none was found) and MT_PIN_INV_END (where that invocation ends, for a suggestion that puts the flag
# on it). Reads MT_API_ROUTE and MT_API_PIN, so it is called in the gate's own shell AFTER
# mt_api_merge_untold, which sets them.
mt_merge_pin() {  # $1 = command
  local cmd="$1" inv_start invocation=""
  MT_PIN_SHA=""; MT_PIN_BOUNDS=""; MT_PIN_INV_END=""
  case "${MT_API_ROUTE:-}" in
    rest|graphql)
      # Read from the API call's own words by lib/merge-selector.py: `-f sha=<commit>` on the REST
      # endpoint, `expectedHeadOid` in the mutation's input (written there or passed as a variable).
      MT_PIN_SHA="${MT_API_PIN:-}"
      ;;
    *)
      MT_PIN_BOUNDS=$(mt_merge_invocation_bounds "$cmd") || MT_PIN_BOUNDS=""
      if [ -n "$MT_PIN_BOUNDS" ]; then
        inv_start=${MT_PIN_BOUNDS% *}
        MT_PIN_INV_END=${MT_PIN_BOUNDS#* }
        invocation="${cmd:$inv_start:$((MT_PIN_INV_END - inv_start))}"
      fi
      MT_PIN_SHA=$(printf '%s' "$invocation" \
        | grep -oE '\-\-match-head-commit[[:space:]=]+[0-9a-fA-F]+' \
        | grep -oE '[0-9a-fA-F]+$' | awk 'NR <= 1')
      # A merge behind env or sudo is not one this scan finds at the head of a command, so where it
      # found no invocation the pin is the one lib/merge-selector.py read from the merge's own words,
      # which stop at the first pipe or separator just as this scan does (claude-config#1181).
      if [ -z "$MT_PIN_BOUNDS" ] && [ -z "$MT_PIN_SHA" ]; then
        MT_PIN_SHA="${MT_API_PIN:-}"
      fi
      ;;
  esac
  case "$MT_PIN_SHA" in *[!0-9a-fA-F]*) MT_PIN_SHA="" ;; esac
  return 0
}

# mt_pinned_tool, asked of a repository on GitHub rather than a directory on disk. Sets
# MT_REMOTE_TOOL and returns 0 when the repository carries one, returns 1 when it carries none, and
# returns 2 when it cannot tell, with MT_REMOTE_TOOL the path it could not read and MT_REMOTE_ERR what
# gh said. Reads MT_MERGE_TOOLS, so there is still one declaration (L41). $3, when given, is how the
# caller asks a read again (a function taking a reader's name, as block-red-merge.sh's read_again
# wraps mt_retry_read), so each probe is retried by the caller's own rule (claude-config#1096). Call it
# in this shell, so the globals reach the caller.
mt_pinned_tool_remote() {  # $1 = owner/name, $2 = account or empty, $3 = retrier or empty
  local row path kind rest
  MT_REMOTE_TOOL=""
  MT__PROBE_SLUG="$1"; MT__PROBE_ACCOUNT="${2:-}"
  for row in "${MT_MERGE_TOOLS[@]}"; do
    path="${row%%|*}"
    rest="${row#*|}"; rest="${rest#*|}"
    kind="${rest%%|*}"
    [ "$kind" = "pinned" ] || continue
    MT__PROBE_PATH="$path"
    if [ -n "${3:-}" ]; then "$3" mt__probe_path; else mt__probe_path; fi
    case "$MT_REMOTE_STATE" in
      present) MT_REMOTE_TOOL="$path"; return 0 ;;
      absent) ;;
      *) MT_REMOTE_TOOL="$path"; return 2 ;;
    esac
  done
  return 1
}

# mt_remote_path for the path mt_pinned_tool_remote is asking about, as a reader taking no arguments,
# which is the shape a retrier runs.
mt__probe_path() { mt_remote_path "$MT__PROBE_SLUG" "$MT__PROBE_PATH" "$MT__PROBE_ACCOUNT"; }

# EXECUTED mode, for a caller that cannot source bash. Guarded on this file
# being the script rather than the source, because both merge gates source it
# and a dispatch that ran on the way in would run with whatever positional
# arguments the gate was holding.
#
# It refuses a subcommand it does not know rather than falling back to a default
# answer: a run about the wrong thing is indistinguishable afterwards from a run
# about the right one (L320).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    checkout-dir) mt_checkout_dir "${2:-}" ;;
    checkout-candidates) mt_checkout_candidates "${2:-}" ;;
    *)
      echo "merge-target.sh: unknown subcommand [${1:-}] (known: checkout-dir <dir>, checkout-candidates <dir>)" >&2
      exit 2
      ;;
  esac
fi
