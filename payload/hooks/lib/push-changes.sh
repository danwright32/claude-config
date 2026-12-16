#!/usr/bin/env bash
#
# push-changes.sh: what a push carries, for the two model judged push gates (claude-config#1076),
# and the record of what each gate did with it (claude-config#1075).
#
# Sourced, never executed. Its functions call lib/push-scope.sh's readers and never repeat them, so
# a gate loads that library too, before it calls anything here, and asks it for PC_PS_NEEDS below.
# require-tests-before-push.sh and simplify-before-push.sh each resolved the pushed range, folded in
# the pending commit, built a diff under their own copy of one exclude list and launched their own
# copy of one judge call. The copies had already drifted, and both drifts were silent:
#   - the test gate meant to show the judge every NEW file the command's commit takes, and tested a
#     variable it never set, so a test written in the same command reached the judge as a file name
#     and none of its text;
#   - both asked git for paths relative to the root while git read them from the directory the push
#     ran in, so a push from a subdirectory showed the judge nothing outside it, and the gate let it
#     through unjudged, exactly like a push it had approved.
# One copy now, which every gate calls:
#
#   pc_resolve <cmd> [stacked] [passed]
#                         which files the push carries, and from where (sets PC_* below); with
#                         "stacked", a branch cut from another open branch starts at that branch's
#                         head when that is established (pc__stacked_start, claude-config#3444);
#                         with "passed", the range starts after the last commit of it the gate
#                         passed on an earlier push of the branch (pc__passed_start, #4555)
#   pc_passed_record ...  one line in the gate's record of pushes it passed, which "passed" reads
#   pc_diff <pathspec>..  the diff of what the push carries, limited to the pathspecs; nonzero, named
#                         by pc_diff_failure, when git failed reading it
#   pc_messages           the subjects of the commits it carries
#   pc_subjects_note      the note on how a judge reads those subjects, with the list of every path
#                         changed in the range the gate judges (pc_paths) that the note rests on;
#                         nonzero, worded by pc_paths_failure, when that list could not be built
#                         whole
#   pc_judge ...          one isolated model call, its envelope read, its failures named
#   pc_record ...         one line in the ledger of what the gate did
#
# pc_resolve and pc_judge set globals, so they are called in the gate's own shell, never inside a
# command substitution, where what they set would be lost with the subshell.

# Which Mac a ledger line came from, the one reading every hook makes (claude-config#2561). Missing,
# the line is written with no host rather than not at all, and the gate's verdict never changes.
# Sourced by a bare name, BASH_SOURCE holds no slash and cutting at the last one leaves the file
# name itself, so that case is this folder.
_PC_LIB="${BASH_SOURCE[0]%/*}"; [ "$_PC_LIB" != "${BASH_SOURCE[0]}" ] || _PC_LIB=.
. "$_PC_LIB/this-mac.sh" 2>/dev/null || this_mac_name() { return 1; }
# The time limit runner beside this file, by a path from the root: pc_judge starts its call from a
# scratch folder of its own, where a path that starts at the folder this was sourced in names
# nothing.
case "$_PC_LIB" in /*) _PC_RUNNER="$_PC_LIB/run-with-limit.sh" ;; *) _PC_RUNNER="$PWD/$_PC_LIB/run-with-limit.sh" ;; esac

# Every function of lib/push-scope.sh a gate that judges through this file reaches: the ones the
# two gates call to read the command, then the ones this file calls. A library cut between two
# functions loads with no error and defines only those above the cut, so each gate hands this list
# to declare -F as it loads that library, and test-gates-fail-closed.sh fails on a call it lacks.
# ps_base_ref is the last function that library defines, so asking for it also covers, by where it
# sits, the helpers the others call; the same suite fails when it stops being the last.
PC_PS_NEEDS=(ps_read_payload ps_both_readings ps_parse_payload ps_is_git_push ps_repo_dir ps_has_override ps_commit_in_chain ps_pending_files ps_pending_base ps_merged_apart ps_base_ref)

# Never shown to a judge: generated, locked, minified or binary content, which says nothing about
# the change and spends the budget. One list for every gate (it was two copies).
PC_EXCLUDES=(':(exclude)*.lock' ':(exclude)*-lock.json' ':(exclude)*.snap'
  ':(exclude)*.min.js' ':(exclude)*.min.css' ':(exclude)*.svg'
  ':(exclude)*.png' ':(exclude)*.jpg' ':(exclude)*.jpeg' ':(exclude)*.gif')

# ---- which files the push carries ----
# One listing of names, one a line, each as it is on disk: git writes them null separated and
# ps_names_from_z (lib/push-scope.sh) makes the lines, since a name read as git prints it can come
# in quotes, which no gate counts as source and no pathspec matches. Fails when git does, or when
# the names could not be made into lines.
pc__names() {   # $@ = a git listing of names, -z among its arguments
  local -a st
  git "$@" 2>/dev/null | ps_names_from_z
  st=("${PIPESTATUS[@]}")
  [ "${st[0]}" -eq 0 ] && [ "${st[1]}" -eq 0 ]
}

# The files added, copied, modified or renamed between $1 (a commit or tree) and HEAD, one per line,
# relative to the repository root; fails when git does. One listing for the push's own range in
# pc_resolve and for the tests a branch pushed earlier, which the test gate reads since
# claude-config#2153.
pc_files_since() {   # $1 = commit or tree
  pc__names diff --name-only --diff-filter=ACMR -z "$1" HEAD
}

# pc_resolve: run in the directory the push runs in (ps_repo_dir's answer). Sets:
#   PC_UPSTREAM        the branch's upstream, empty when it has none
#   PC_BASE            the ref the push is judged against (ps_base_ref)
#   PC_MB              where the committed range starts, empty when no range is read
#   PC_FROM            what the committed changes are diffed against: PC_MB, or when the range merges
#                      in the default branch, the tree of PC_MB with that merge made (pc__set_apart_merged)
#   PC_MERGED          the default branch commit that merge took, empty when none was set apart
#   PC_MERGE_UNSPLIT   why a range holding a merge was judged whole, empty when it was not; a
#                      refusal must say so, since part of what it judged came in from elsewhere
#   PC_STACKED         the base branch and pull request a stacked branch was judged from, empty when
#                      the range starts where it always did (pc__stacked_start, claude-config#3444)
#   PC_STACKED_WHY     when another branch lies under this one and was NOT taken as its base, why;
#                      a refusal must say so, since that branch's changes are in what it judged
#   PC_PASSED          the commit the range was moved to start after, because the gate passed it on
#                      an earlier push of this branch (pc__passed_start, claude-config#4555); empty
#                      when the range starts where it otherwise would
#   PC_PASSED_WHY      when the gate passed a commit of the range earlier and the range was NOT
#                      moved, because what comes after it changes or removes lines of a test, why;
#                      a refusal says so, since the commits it passed are in what it judged again
#   PC_PASSED_FROM     where the range started before that move, which a pass of this push is
#                      recorded with, so the next push can rely on the whole of it
#   PC_COMMIT_IN_CHAIN 1 when the command commits before it pushes
#   PC_WIDENED         1 when the command's git add could not be read and the whole working tree
#                      was counted instead; a refusal must say so (lib/push-scope.sh, #457)
#   PC_FILES           the files, one per line, relative to the repository root, each name as it is
#                      on disk (one a line list cannot carry is in quotes, see ps_names_from_z)
#   PC_LIST_FAILED     which listing git failed, empty when every listing was read
# and moves the shell to the repository root, which every path above is relative to.
#
# Returns 0 when the push carries files, 1 when it carries none with an upstream to compare against
# (a correct, quiet verdict), and 2 when it carries none and there is no upstream: the base may have
# fallen back to the current commit, so "nothing" is the gate being blind, not the push being empty
# (#736), and the caller must say so. Returns 3 when git failed a listing (#2349), whatever the
# others found: PC_FILES is then only part of the push, and an empty one is not an empty push, so
# the caller refuses or says it could not read, never passes quietly as it does on 1.
pc_resolve() {   # $1 = command  $2 = stacked, for a gate that judges a stacked branch from its base  $3 = passed, for a gate that starts after what it passed on an earlier push
  local pending_list top f
  PC_UPSTREAM="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
  PC_BASE="$(ps_base_ref)"
  PC_COMMIT_IN_CHAIN=0
  ps_commit_in_chain "$1" && PC_COMMIT_IN_CHAIN=1

  # Where the committed range starts, from the shared contract in lib/push-scope.sh, ps_pending_base
  # for a plain push too: against a REMOTE base a merge base at HEAD means the push carries no
  # commit, and the plain push helper would re-read the last commit already on the remote. Except
  # the case #736 records: no upstream, and the base fell back to a local branch that IS the current
  # commit. The last commit is then not a measurement of what the push adds, so no range is read.
  PC_MB=""
  local base_is_head=0
  if [ -z "$PC_UPSTREAM" ] && [ -n "$PC_BASE" ]; then
    case "$(git rev-parse --symbolic-full-name "$PC_BASE" 2>/dev/null)" in
      refs/remotes/*) : ;;
      *) [ "$(git rev-parse --verify --quiet "$PC_BASE" 2>/dev/null)" = "$(git rev-parse --verify --quiet HEAD 2>/dev/null)" ] && base_is_head=1 ;;
    esac
  fi
  [ "$base_is_head" -eq 1 ] || PC_MB="$(ps_pending_base "$PC_BASE")"
  PC_STACKED=""; PC_STACKED_WHY=""
  if [ "${2:-}" = stacked ] && [ -n "$PC_MB" ]; then pc__stacked_start; fi
  PC_PASSED=""; PC_PASSED_WHY=""; PC_PASSED_FROM="$PC_MB"
  if [ "${3:-}" = passed ] && [ -n "$PC_MB" ]; then pc__passed_start; fi
  PC_FROM="$PC_MB"; PC_MERGED=""; PC_MERGE_UNSPLIT=""
  [ -n "$PC_MB" ] && pc__set_apart_merged

  local committed="" pending=""
  PC_LIST_FAILED=""
  if [ -n "$PC_FROM" ]; then
    committed="$(pc_files_since "$PC_FROM")" || PC_LIST_FAILED="the files the commits since $PC_FROM change"
  fi

  # The PENDING files when the command commits before it pushes: the index, plus what the shared
  # reader says the commit takes beyond it (#457), counting only files that exist. Read here, in the
  # directory the command runs in, because the paths its git add names are relative to it.
  PC_WIDENED=0; PC_PENDING_ALL=""
  if [ "$PC_COMMIT_IN_CHAIN" -eq 1 ]; then
    pending="$(pc__names diff --cached --name-only --diff-filter=ACMR -z)" \
      || PC_LIST_FAILED="${PC_LIST_FAILED:+$PC_LIST_FAILED, and }the staged files the commit in this command takes"
    pending_list="$(ps_pending_files "$1" real)"
    [ "${pending_list%%$'\n'*}" = "WIDENED" ] && PC_WIDENED=1
    # Every path the commit takes beyond the index, deletions included, for pc_push_tree.
    PC_PENDING_ALL="$(printf '%s\n' "$pending_list" | tail -n +2)"
    top="$(git rev-parse --show-toplevel 2>/dev/null)"
    local loop_input; loop_input="$(printf '%s\n' "$pending_list" | tail -n +2)" || true
    while IFS= read -r f; do
      [ -n "$f" ] && [ -e "$top/$f" ] || continue
      pending="$pending
$f"
    done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  fi

  PC_FILES="$(printf '%s\n%s\n' "$committed" "$pending" | sed '/^$/d' | sort -u)"
  # Every path from here on is relative to the root, so the shell stands there.
  top="$(git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$top" ] && cd "$top" 2>/dev/null
  # A listing git failed leaves PC_FILES holding only what the other listings read, so it is not an
  # answer at all, however many files it names.
  [ -n "$PC_LIST_FAILED" ] && return 3
  if [ -z "$PC_FILES" ]; then
    [ -z "$PC_UPSTREAM" ] && return 2
    return 1
  fi
  return 0
}

# ---- judging a stacked branch from its base (claude-config#3444) ----
# A branch cut from another open branch was judged from the default branch, so its push answered for
# the base branch's changes too: on 2026-11-21 the test gate refused a branch stacked on pull request
# 3421 for changes that belong to 3421. Which branch is the base, and whether that is established at
# all, is the ONE answer in lib/stacked-base.sh, which the lessons review asks too. This only moves
# where the committed range starts FORWARD, onto the base's head, and only for a gate that asks
# (pc_resolve's second argument): the simplify gate and every gate that reads lib/push-scope.sh
# directly still judge from where they always did.
#
# The base being an open pull request says its changes will be read before they merge. It does not
# say THIS gate judged them, and nothing judges tests at a merge, so the range moves only when the
# push gate ledger on this Mac shows it did (pc_base_judged). Without that record the range starts
# where it always did, and PC_STACKED_WHY says why, which the test gate's refusal carries
# (stacked_note in require-tests-before-push.sh).
pc__stacked_start() {
  local ans ref tip pr
  declare -F sb_stacked_base >/dev/null || . "$_PC_LIB/stacked-base.sh" 2>/dev/null
  if ! declare -F sb_stacked_base >/dev/null; then
    PC_STACKED_WHY="lib/stacked-base.sh is missing"; return 0
  fi
  local rc
  ans="$(sb_stacked_base . "$PC_MB")"; rc=$?
  case "$ans" in
    "base "*) ;;
    # 2: a branch does lie under this one and was not established as its base, which a refusal
    # says. 1 is an ordinary branch, with nothing under it and nothing to say.
    *) [ "$rc" -eq 2 ] && PC_STACKED_WHY="${ans#none }"
       return 0 ;;
  esac
  ref="$(sb_field "$ans" ref)"; tip="$(sb_field "$ans" tip)"; pr="$(sb_field "$ans" pr)"
  if ! pc_base_judged "$tip" "$PC_MB"; then
    PC_STACKED_WHY="$ref is an open pull request (#$pr), but $PC_BASE_JUDGED_WHY"
    return 0
  fi
  PC_MB="$tip"; PC_BASE="$ref"; PC_STACKED="$ref (pull request #$pr)"
  return 0
}

# Did this gate, on this Mac, judge the push that delivered the base's head, with no push of the
# base's own commits let through unjudged? Read from the push gate ledger (pc_record), by the TREE
# each line carries, which is exact for a plain push and for one that commits first.
#   yes: a line of this gate (PC_GATE) whose tree is the base head's, with an outcome that judged it
#        (pass, nosource or docsonly), and no line of this gate with override or failopen for any
#        commit from $2 to the base's head. A line with no tree is matched on its HEAD.
#   no:  anything else, an unreadable or missing ledger included. `empty` proves nothing: a second
#        push of a head an override delivered reads as empty.
# On a no, PC_BASE_JUDGED_WHY says which of those it was, for the refusal to carry.
# The ledger is this Mac's own, so a base pushed from the other Mac has no record here, and the
# branch on top of it is judged from the default branch.
PC_BASE_JUDGED_MAX=500   # the most commits a base's own range may hold and still be looked up
pc_base_judged() {   # $1 = the base's head  $2 = where the base's own range starts
  local file commits tiptree rc
  PC_BASE_JUDGED_WHY=""
  file="$(pc_ledger_path)"
  # No ledger yet is no record of any push; one that exists and cannot be read is a failed read.
  if [ ! -e "$file" ]; then
    PC_BASE_JUDGED_WHY="this Mac has no record that this gate judged the push that put it at ${1:0:7} (it has no push gate ledger yet)"; return 1
  fi
  if [ ! -r "$file" ]; then
    PC_BASE_JUDGED_WHY="this Mac's push gate ledger could not be read"; return 1
  fi
  tiptree="$(git rev-parse --verify --quiet "$1^{tree}" 2>/dev/null)"
  if [ -z "$tiptree" ]; then
    PC_BASE_JUDGED_WHY="git could not read the base's head, ${1:0:7}"; return 1
  fi
  # The base's own commits and their trees, on one line ("commit tree commit tree ..."), handed to
  # awk as a variable: one input file, so nothing has to tell two files apart.
  # At most PC_BASE_JUDGED_MAX commits, so the variable stays far inside what a command line may
  # carry (about 83 bytes a commit); a longer base is "not judged", the side that reads more.
  if ! commits="$(git log --format='%H %T' -n "$((PC_BASE_JUDGED_MAX + 1))" "$2..$1" 2>/dev/null)"; then
    PC_BASE_JUDGED_WHY="git could not read the base's own commits"; return 1
  fi
  if [ -z "$commits" ]; then
    PC_BASE_JUDGED_WHY="it holds no commits of its own over the default branch"; return 1
  fi
  if [ "$(printf '%s\n' "$commits" | awk 'END { print NR }')" -gt "$PC_BASE_JUDGED_MAX" ]; then
    PC_BASE_JUDGED_WHY="it holds more than $PC_BASE_JUDGED_MAX commits of its own, more than this gate looks up in the ledger"; return 1
  fi
  commits="$(printf '%s' "$commits" | tr '\n' ' ')"
  # Exit 0 judged, 3 a push of the base's own commits let through unjudged, 1 no judged push found.
  awk -F '\t' -v gate="${PC_GATE:-}" -v tiptree="$tiptree" -v commits="$commits" '
    BEGIN { n = split(commits, p, " "); for (i = 1; i + 1 <= n; i += 2) { sha[p[i]] = 1; tree[p[i + 1]] = 1 } }
    $3 != gate { next }
    {
      hit = ($15 != "") ? ($15 in tree) : ($6 in sha)
      if (hit && ($4 == "override" || $4 == "failopen")) bad = 1
      if ($15 == tiptree && ($4 == "pass" || $4 == "nosource" || $4 == "docsonly")) good = 1
    }
    END { if (bad) exit 3; exit good ? 0 : 1 }' "$file"
  rc=$?
  case "$rc" in
    0) return 0 ;;
    3) PC_BASE_JUDGED_WHY="a push of that branch's own commits was let through unjudged, by an override or a gate that failed open" ;;
    1) PC_BASE_JUDGED_WHY="this Mac has no record that this gate judged the push that put it at ${1:0:7}" ;;
    *) PC_BASE_JUDGED_WHY="this Mac's push gate ledger could not be read" ;;
  esac
  return 1
}

# ---- not judging again what the gate passed on an earlier push (claude-config#4555) ----
# A branch whose upstream is not its own remote branch (one cut with `git worktree add -b <name>
# origin/main` tracks origin/main) is read from where it left that upstream on every push, so each
# push judged every commit of the branch again: in the push gate ledger on 2026-12-09 one branch was
# passed ten times running, 250 to 360 KB sent to the judge in 4 to 6 readings each time, and a judge
# asked again about a commit it passed can answer differently. The ledger (pc_record) holds what
# each push came to, by HEAD and tree, and was read only for a stacked base (pc_base_judged); it
# holds no branch and no start of a judged range, so nothing in it says which commits of THIS
# branch a pass covered.
#
# The record is ${PUSH_GATE_LEDGER_DIR:-~/.claude/state/push-gates}/passed-pushes.tsv, one tab
# separated line for each push a gate passed: written (epoch seconds), gate, repository (git's
# common directory, which every worktree of one repository shares), branch, the tree and parents of
# the commit the push ended at ("tree parent parent"), where the judged range started, and the
# outcome. Its first lines, each starting with #, say the same to whoever opens it. It is this
# Mac's own, like the ledger beside it, so a pass made on the other Mac is judged again here.
#
# A pass is of the push's commits TOGETHER (one commit's test can be in another), so it is recorded
# for the commit the push ended at, never for each commit apart: a later push skips what was passed
# only while it still holds that commit, and a branch rewritten to drop the commit carrying the
# tests is judged whole. The commit is keyed by its tree and parents, which is what was judged: an
# amended, rebased or otherwise rewritten commit has another tree or another parent and is judged
# afresh, and the branch name alone never matches. A command that commits before it pushes is
# recorded by the tree its commit will make and the commit it stands on, which is that commit's key
# once it is made.
#
# The move is only FORWARD and only onto a commit of the range, and only when the recorded range
# started at or before where this one starts, so every commit skipped was inside a range the gate
# passed. Anything else judges again: no record, a file or a line that cannot be read, a line older
# than PC_PASSED_DAYS, another branch, a detached HEAD, a range of more than PC_BASE_JUDGED_MAX
# commits, git failing any of the readings, or anything after the passed commit changing or
# removing lines of a test file (pc__passed_tests_changed). And a gate records no pass it knows to
# be partial: the test gate leaves out one made over code no reading was shown whole.
PC_PASSED_NAME="passed-pushes.tsv"
# Days a line is believed. A setting, not measured: longer than a branch is usually under review,
# short enough that the file stays small and a pass is not relied on for ever.
PC_PASSED_DAYS=30
# The outcomes that are the gate's own verdict that the push needs nothing more. An override, a
# fail open and an empty push judged nothing and are never recorded.
PC_PASSED_OUTCOMES="pass nosource docsonly"

pc_passed_path() {
  printf '%s/%s' "${PUSH_GATE_LEDGER_DIR:-$HOME/.claude/state/push-gates}" "$PC_PASSED_NAME"
}

# The repository and branch a line is written and read under; fails when either cannot be read.
pc__passed_scope() {   # sets PC__PASSED_REPO and PC__PASSED_BRANCH
  PC__PASSED_REPO="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  PC__PASSED_BRANCH="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 1
  [ -n "$PC__PASSED_REPO" ] && [ -n "$PC__PASSED_BRANCH" ]
}

pc__passed_start() {
  local file commits now cutoff hits line sha s
  file="$(pc_passed_path)"
  [ -f "$file" ] && [ -r "$file" ] || return 0
  pc__passed_scope || return 0
  # Children before parents, so the first commit found is the one that skips the most. One more
  # than the cap is asked for, so a range past it is seen to be past it.
  commits="$(git log --topo-order --format='%H%x09%T %P' -n "$((PC_BASE_JUDGED_MAX + 1))" "$PC_MB..HEAD" 2>/dev/null)" || return 0
  [ -n "$commits" ] || return 0
  [ "$(printf '%s\n' "$commits" | awk 'END { print NR }')" -le "$PC_BASE_JUDGED_MAX" ] || return 0
  now="$(date +%s)"; cutoff=$(( now - PC_PASSED_DAYS * 86400 ))
  # The commits are read first, then the record. Printed: each commit of the range a live line
  # names, followed by where each such line's range started, in the commits' order. A line of the
  # wrong shape names nothing. The commit's key ends in a space when it has no parent, which the
  # record's never does, so both are compared with that space taken off.
  hits="$(printf '%s\n' "$commits" | LC_ALL=C awk -F '\t' -v gate="${PC_GATE:-}" -v repo="$PC__PASSED_REPO" \
      -v branch="$PC__PASSED_BRANCH" -v cutoff="$cutoff" -v outcomes=" $PC_PASSED_OUTCOMES " '
    FILENAME == ARGV[1] { if (NF == 2) { n++; sha[n] = $1; k = $2; sub(/ +$/, "", k); key[n] = k } next }
    /^#/ || NF != 7 { next }
    $1 !~ /^[0-9]+$/ || $1 + 0 < cutoff + 0 { next }
    $2 != gate || $3 != repo || $4 != branch { next }
    index(outcomes, " " $7 " ") == 0 || $6 !~ /^[0-9a-f]+$/ { next }
    { starts[$5] = starts[$5] " " $6 }
    END { for (i = 1; i <= n; i++) if (key[i] in starts) print sha[i] starts[key[i]] }' - "$file" 2>/dev/null)" || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    sha="${line%% *}"
    for s in ${line#* }; do
      if git merge-base --is-ancestor "$s" "$PC_MB" 2>/dev/null; then
        # The pass rested on the tests as they stood at that commit, so it is not relied on once
        # anything after it changes or removes lines of a test file: the range stays whole.
        if pc__passed_tests_changed "$sha"; then
          PC_PASSED_WHY="it passed this branch up to ${sha:0:9} on an earlier push, and $PC__PASSED_TEST_WHY"
          return 0
        fi
        PC_PASSED="$sha"; PC_MB="$sha"; return 0
      fi
    done
  done <<PASSED_HITS
$hits
PASSED_HITS
  return 0
}

# Does anything after commit $1 change or remove lines of a test file? Read from what the commits
# after it do and, for a command that commits before it pushes, from every change to a tracked
# file in the working tree, which is at least what that commit takes. A commit that only loosens
# or deletes a test is, alone, a push with no source, which the test gate lets through without a
# judge, so with a pass recorded before it nothing would ever read the source beside its weaker
# tests. Lines only ADDED to a test file, and new test files, do not count: they take nothing
# from what the pass rested on. Renames are read as a removal and an addition, and a file git
# counts no lines for (a binary one) counts as changed.
#
# Returns 0 for yes, and also when it cannot tell (the gate's test file classifier is not loaded,
# or git fails a reading), which judges again. PC__PASSED_TEST_WHY then says which, in words that
# finish a sentence of a refusal, naming the first such file.
pc__passed_tests_changed() {   # $1 = the passed commit
  local added removed path hit="" numstat worktree
  PC__PASSED_TEST_WHY=""
  declare -F is_test >/dev/null 2>&1 \
    || { PC__PASSED_TEST_WHY="it could not tell whether what comes after changes a test (its list of test files is not loaded)"; return 0; }
  # Each reading goes into a variable, so its exit status is its own and no child outlives the
  # loop. git quotes a path holding a tab, a newline, a quote or a backslash, which no test name
  # matches as written, so such a path counts as a test: unread, it judges again.
  numstat="$(git -c core.quotePath=false diff --no-renames --numstat "$1" HEAD 2>/dev/null)" \
    || { PC__PASSED_TEST_WHY="it could not tell whether what comes after changes a test (git could not read those commits)"; return 0; }
  if [ "${PC_COMMIT_IN_CHAIN:-0}" = 1 ]; then
    worktree="$(git -c core.quotePath=false diff --no-renames --numstat HEAD 2>/dev/null)" \
      || { PC__PASSED_TEST_WHY="it could not tell whether the commit this command makes changes a test (git could not read the working tree)"; return 0; }
    numstat="$numstat
$worktree"
  fi
  while IFS=$'\t' read -r added removed path; do
    [ -n "$path" ] || continue
    [ "$removed" = 0 ] && continue
    [ -n "$hit" ] && continue
    case "$path" in \"*) hit="$path"; continue ;; esac
    is_test "$path" && hit="$path"
  done <<PASSED_NUMSTAT
$numstat
PASSED_NUMSTAT
  [ -n "$hit" ] || return 1
  PC__PASSED_TEST_WHY="what comes after changes or removes lines of a test ($hit)"
  return 0
}

# Writes the line for a push the gate passed, and drops the lines past PC_PASSED_DAYS. Returns 0
# when it wrote one or there was nothing to write (an outcome that is not a pass, no range read, a
# detached HEAD, a key git could not give), and 1 when the line could not be written, which the
# gate says: the only cost is that the next push of the branch is judged in full.
#
# Two pushes ending at once can each rewrite the file to drop old lines, and the slower one then
# loses the other's new line. That only makes one push judge again, the safe side, so no lock is
# taken. The rewrite is a new file moved into place, so a reader never sees half of one.
pc_passed_record() {   # $1 = outcome
  local file dir key head now cutoff tmp
  case " $PC_PASSED_OUTCOMES " in *" $1 "*) ;; *) return 0 ;; esac
  [ -n "${PC_PASSED_FROM:-}" ] || return 0
  pc__passed_scope || return 0
  if [ "${PC_COMMIT_IN_CHAIN:-0}" = 1 ]; then
    key="$(pc_push_tree)"; [ -n "$key" ] || return 0
    head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)" || return 0
    key="$key $head"
  else
    key="$(git log -1 --format='%T %P' HEAD 2>/dev/null)" || return 0
  fi
  key="${key% }"
  [ -n "$key" ] || return 0
  file="$(pc_passed_path)"; dir="${file%/*}"
  mkdir -p "$dir" 2>/dev/null || return 1
  # Something that is not a file under the record's name is never written over or into.
  if [ -e "$file" ] && [ ! -f "$file" ]; then return 1; fi
  now="$(date +%s)"; cutoff=$(( now - PC_PASSED_DAYS * 86400 ))
  tmp="$(mktemp "$dir/passed.XXXXXXXX" 2>/dev/null)" || return 1
  {
    printf '# The pushes a push gate on this Mac passed (claude-config#4555). Written and read by hooks/lib/push-changes.sh.\n'
    printf '# Tab separated: written (epoch seconds), gate, repository, branch, the tree and parents of the commit the push ended at, where the judged range started, outcome.\n'
    printf '# A later push of the same branch that still holds that commit is judged from it on. Lines older than %s days are dropped.\n' "$PC_PASSED_DAYS"
    printf '# Deleting this file loses only time: every push is then judged in full again.\n'
    if [ -f "$file" ]; then
      LC_ALL=C awk -F '\t' -v cutoff="$cutoff" '/^#/ { next } NF == 7 && $1 ~ /^[0-9]+$/ && $1 + 0 >= cutoff + 0' "$file" 2>/dev/null
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$now" "${PC_GATE:-}" "$PC__PASSED_REPO" "$PC__PASSED_BRANCH" "$key" "$PC_PASSED_FROM" "$1"
  } > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$file" 2>/dev/null || { rm -f "$tmp"; return 1; }
  return 0
}

# ---- leaving out what a merge of the default branch brought in (claude-config#2028) ----
# The rule, its reasons and its fallbacks live with the shared answer, ps_merged_apart in
# lib/push-scope.sh, which the style and deferral gates read too (claude-config#3015): this only
# turns that answer into PC_FROM, PC_MERGED and PC_MERGE_UNSPLIT. On 2026-11-01 four Pivot pull
# requests (#607, #644, #619, #621) were refused for size alone, each for main's changes.
pc__set_apart_merged() {
  local ans rest
  ans="$(ps_merged_apart "$PC_MB")"
  case "$ans" in
    "apart "*)
      rest="${ans#apart }"
      PC_FROM="${rest%% *}"; PC_MERGED="${rest#* }" ;;
    "whole "*)
      PC_MERGE_UNSPLIT="${ans#whole }" ;;
  esac
  return 0
}

# ---- the diff of what the push carries ----
# The committed range, then the pending commit's changes to tracked files, then each NEW file the
# pending commit takes (untracked now, so no diff shows it) as a diff against nothing, all limited
# to the pathspecs and the shared excludes. Only files in PC_FILES are added as new, so an untracked
# file the command's git add does not take is never shown as part of the push. Pathspecs are
# relative to the repository root, where pc_resolve left the shell. PC_DIFF_CONTEXT, when set, is
# the lines of context around each change (git's -U), for a reader that needs the file around a
# line, as the test gate's docs-only check does (claude-config#1238); unset, git's default.
#
# A read git FAILED returns nonzero, never 0 with part of the diff missing (#2349 review): it hid
# git's error and returned 0, so the simplify gate allowed a push whose diff it could not read as
# "empty", and the test gate judged a diff with its tests or its code gone. The status says which
# read failed, and pc_diff_failure names it. pc_diff runs inside a command substitution, where no
# global it set would survive, so the status is the only channel; a caller captures it explicitly.
#   3  the diff of the committed range         5  the list of new files the pending commit takes
#   4  the diff of the pending tracked files   6  a new file's own diff
pc_diff() {   # $@ = pathspecs (a path, ".", or ":(exclude)..." items)
  local u rc
  local -a ctx=()
  [ -n "${PC_DIFF_CONTEXT:-}" ] && ctx=("-U$PC_DIFF_CONTEXT")
  if [ -n "${PC_FROM:-}" ]; then
    git diff ${ctx[@]+"${ctx[@]}"} "$PC_FROM" HEAD -- "$@" "${PC_EXCLUDES[@]}" 2>/dev/null || return 3
  fi
  [ "${PC_COMMIT_IN_CHAIN:-0}" -eq 1 ] || return 0
  git diff ${ctx[@]+"${ctx[@]}"} HEAD -- "$@" "${PC_EXCLUDES[@]}" 2>/dev/null || return 4
  # One join against PC_FILES rather than a search per untracked file: a tree can hold hundreds of
  # untracked files the push has nothing to do with. The list goes in through the environment, never
  # as a first file, so an empty list cannot be mistaken for the stream (test-two-file-awk.sh). It is
  # read into a variable first, so a failed listing is seen rather than lost on the left of a pipe.
  local untracked loop_input
  untracked="$(pc__names ls-files --others --exclude-standard --full-name -z -- "$@" "${PC_EXCLUDES[@]}")" || return 5
  loop_input="$(PC_WANT="$PC_FILES" awk 'BEGIN { n = split(ENVIRON["PC_WANT"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") want[a[i]] = 1 } ($0 in want)' <<< "$untracked")" || true
  while IFS= read -r u; do
    [ -f "$u" ] || continue
    # --no-index exits 1 when the files differ, which against /dev/null they always do; only above
    # 1 is git failing.
    git diff --no-index -- /dev/null "$u" 2>/dev/null; rc=$?
    [ "$rc" -le 1 ] || return 6
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return 0
}

# What pc_diff's status $1 says git failed reading, for a gate's notice.
pc_diff_failure() {   # $1 = pc_diff's status
  case "$1" in
    3) printf 'the diff of the commits since %s' "${PC_FROM:-the base}" ;;
    4) printf 'the diff of the tracked files the commit in this command changes' ;;
    5) printf 'the list of new files the commit in this command takes' ;;
    6) printf 'the diff of a new file the commit in this command takes' ;;
    *) printf 'the diff (status %s)' "$1" ;;
  esac
}

# ---- how a judge is told to read the commit subjects (claude-config#3901) ----
# A commit can be in the pushed range while its change is in no diff: the default branch took its
# branch as one squash commit, or holds a copy of it. A judge handed that subject named a change the
# push does not make. No subject is left out for it, because whether the default branch holds a
# commit can only be asked of the pusher's own repository, whose settings and history can answer
# for git, and a subject left out wrongly is an own change the judge reads with no word about it.
# Every subject the gate listed before is still listed, and the judge is told what a subject is.
# Each gate prints the note right under the subjects it shows (pc_subjects_note), so the wording has
# one home.
#
# The note rests on a list, never on the code shown. The code is cut at a size limit, and the gates'
# own file lists name only test and source files, so a script, a template or a deleted file past the
# cut is named by its subject alone, and a note resting on the code shown would tell the judge to
# disregard that change. So the judge is given every path of the range judged (pc_paths), and the note
# says a subject is context only where its work is in none of them. Each sentence has to be true
# whenever the note is printed, so where that list cannot be built whole, or cannot be true of the
# push and of the code read at once, the gate prints no note and no list, and the judge reads
# exactly what it read before there was a note.
# The list is as right as git's reading of the range: a local merge driver that keeps an edit out
# of the code keeps its path out of the list too (claude-config#3908). The last sentence of
# PC_MESSAGES_NOTE is the one that must never be lost: the note narrows what a subject can make the
# judge ask for, and never what the judge reads in the paths.
PC_MESSAGES_NOTE='NOTE ON THE COMMIT MESSAGES ABOVE: they are context only. The list PATHS CHANGED IN THE RANGE THIS GATE JUDGES below names every path git reports as changed in that range, and marks a path that range removes as deleted. A commit message can describe work that is in none of those paths, for example a commit the default branch already holds under another id. Treat such work as context and not as a change in this push: do not list it, ask no test for it and raise no finding about it. Every change in a listed path must be judged, whatever any commit message says or does not say about it.'
# What each gate adds, since they show different parts of the push. The test gate shows the tests and
# the rest of the diff, each cut at a size limit under a heading that then gives the bytes shown.
# The gate's own word for a cut is kept out of the note: a row holds that a push that fits never
# shows the judge that word. Its sentences state facts only. They never say how to count a path
# whose changes are not shown, as tested or as untested: told to count it as untested, a judge
# refuses a long push for a migration or a template past the cut that it passed before there was a
# note. The intent is that it judges what it is shown, as it did then; whether a judge reads these
# sentences that way is not something a suite with a stand in can show. The first sentence says
# what may be so and never that something is missing: on a push that fits and holds no path left
# out by rule, every listed path is shown whole.
PC_NOTE_TESTS='A listed path may have none or only part of its changes shown below. A path marked never shown is left out by rule, and when a heading below says it shows only the first part of its bytes, the changes past that point are left out too. A listed path whose changes are not shown still changed in the range this gate judges.'
# The simplify gate shows the source files only, so most listed paths are never in front of it.
PC_NOTE_SIMPLIFY='You are shown the changes to the source files among them only, cut at a size limit when they are long. A listed path whose changes are not shown below still changed in the range this gate judges: raise no finding about code you are not shown.'

# The longest list of paths a judge is handed, in bytes: a third of the most diff a gate shows, and
# above the longest list a whole pull request merged into this repository would have made. It does
# not keep the list the smaller part of what the judge reads: on a push of little code and many
# paths the list is most of it (measured worst case, 15,157 of 17,097 bytes; DESIGN.md has both
# measurements).
PC_PATHS_MAX=20000

# Every path git reports as changed in the range the gate judges, one "  - <path>" a line in byte
# order, with what that WHOLE range does to it: one listing, from where the range starts (PC_FROM)
# to the tree the push delivers (pc_push_tree), which for a command that commits first is the tree
# that commit will make as far as the command was read. No
# pathspec, no exclude and no rename pairing, so a renamed file is its old path deleted and its new
# path. A path the delivered tree lacks is marked "(deleted)", and a path no gate ever shows
# (PC_EXCLUDES) is marked "never shown".
#
# The list is given only where it is true of the code the gates read as well. That code is read in
# parts (the committed range, then the working tree against HEAD, then each new file of PC_FILES),
# so a path one part removes and another adds back is in it twice, and the working tree can hold a
# change the command's commit does not take. So every path any of those parts names must be in the
# one listing, and when the command commits first a listed path must be in the working tree exactly
# when the listing says the push keeps it. Where they disagree no list is true of both, and there
# is none. A path the calling gate counted as tested and does not show ($1, one a line) is never
# named to the judge, and a list without it is not every path, so with any such path there is none.
# Runs inside a command substitution, so the status is the only channel:
#   3  git failed listing the committed range     10  the push holds a path the gate counted as tested
#   4  git failed listing the pending commit      11  the code read and the delivered tree disagree
#   7  the list is longer than PC_PATHS_MAX       12  the delivered tree could not be worked out
#   8  the list came back empty                    13  the command's git add could not be read
#  15  a path is named like one of the marks      14  awk failed where the list is held to the code
# pc_paths_failure words each. On any of them nothing is printed: part of a list is not the list.
pc_paths() {   # $1 = paths the gate counted as tested and does not show, one a line
  local from="${PC_FROM:-}" chain=0 tree net have seen="" part raw p s x pat mark bare out="" rc=0
  local gone=" (deleted)" never=" (never shown: a generated, lock or image file)"
  # The whole working tree was counted in place of a git add that could not be read, so a path
  # listed from it can be a file the commit does not take, and nothing here can tell which.
  [ "${PC_WIDENED:-0}" -ne 1 ] || return 13
  [ -z "${1:-}" ] || return 10
  [ "${PC_COMMIT_IN_CHAIN:-0}" -eq 1 ] && chain=1
  if [ "$chain" -eq 1 ]; then
    tree="$(pc_push_tree)"
    [ -n "$tree" ] || return 12
    if [ -n "$from" ]; then
      seen="$(git diff --name-status --no-renames "$from" HEAD 2>/dev/null)" || return 3
    else
      from=HEAD
    fi
    net="$(git diff --name-status --no-renames "$from" "$tree" 2>/dev/null)" || return 4
    have="$(pc__names diff --name-only --no-renames -z "$from" "$tree")" || return 4
    part="$(git diff --cached --name-status --no-renames 2>/dev/null)" || return 4
    seen="$seen"$'\n'"$part"
    part="$(git diff --name-status --no-renames HEAD 2>/dev/null)" || return 4
    seen="$seen"$'\n'"$part"
  else
    [ -n "$from" ] || return 8
    net="$(git diff --name-status --no-renames "$from" HEAD 2>/dev/null)" || return 3
    have="$(pc__names diff --name-only --no-renames -z "$from" HEAD)" || return 3
  fi
  # The one listing twice, then what the code is read from, a line holding only "//" between them:
  # its names as they are on disk, which the names of PC_FILES must all be among, then the listing
  # as git prints it, which every path of the last part must be in, and which is what is listed,
  # since the diff a judge reads beside the list names each path that way. PC_FILES goes in through
  # the environment, as in pc_diff.
  raw="$(PC_WANT="${PC_FILES:-}" LC_ALL=C awk -F '\t' '
    BEGIN { n = split(ENVIRON["PC_WANT"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") want[a[i]] = 1 }
    $0 == "//" { part++; next }
    part == 0 { have[$0] = 1; next }
    NF >= 2 { p = $0; sub(/^[^\t]*\t/, "", p); if (part == 2) need[p] = 1; else st[p] = substr($1, 1, 1) }
    END { for (p in want) if (!(p in have)) exit 1; for (p in need) if (!(p in st)) exit 1; for (p in st) print p "\t" st[p] }' <<< "$have"$'\n'"//"$'\n'"$net"$'\n'"//"$'\n'"$seen")" || rc=$?
  # Status 1 is the END rule finding a path the listing lacks. Any other is awk itself failing, as
  # when the file list is too long for the system to hand it over, and says nothing of the paths.
  case "$rc" in 0) ;; 1) return 11 ;; *) return 14 ;; esac
  [ -n "$raw" ] || return 8
  # Before the marks are worked out, so a push of many thousand paths costs one comparison.
  [ "${#raw}" -le "$PC_PATHS_MAX" ] || return 7
  raw="$(LC_ALL=C sort <<< "$raw")"
  while IFS=$'\t' read -r p s; do
    [ -n "$p" ] || continue
    mark=""
    # A mark is put after the path with nothing between them, so the line of a path whose own name
    # ends in a mark's words would read as another path carrying that mark. So would one whose name
    # goes on past those words only with what a reader of the line cannot tell from its end: the
    # closing quote of a name git prints in quotes, and blanks.
    bare="${p%\"}"; bare="${bare%"${bare##*[![:space:]]}"}"
    case "$bare" in *"$gone"|*"$never") return 15 ;; esac
    if [ "$chain" -eq 1 ]; then
      # A path git printed in quotes cannot be looked up as printed, so its state is not known.
      case "$p" in '"'*) return 11 ;; esac
      if [ -e "$p" ] || [ -L "$p" ]; then [ "$s" != D ] || return 11
      else [ "$s" = D ] || return 11; fi
    fi
    if [ "$s" = D ]; then
      mark="$gone"
    else
      # The patterns are matched against the name as git printed it. A name printed in quotes ends
      # in the closing quote and matches none of them, so it is listed with no never shown mark
      # though no gate shows its changes.
      for x in "${PC_EXCLUDES[@]}"; do
        pat="${x#:(exclude)}"
        # shellcheck disable=SC2254
        case "$p" in $pat) mark="$never"; break ;; esac
      done
    fi
    out="$out  - $p$mark"$'\n'
  done <<< "$raw"
  [ "${#out}" -le "$PC_PATHS_MAX" ] || return 7
  printf '%s' "$out"
}

# What pc_paths' or pc_subjects_note's status $1 says, for a gate that then prints no note. The
# list is named for the range the gate judges here too, never for the push: a person reads these
# on a push that changes none of the listed paths.
pc_paths_failure() {   # $1 = the status
  case "$1" in
    3) printf 'git failed listing the paths the commits since %s change' "${PC_FROM:-the base}" ;;
    4) printf 'git failed listing the paths the commit in this command changes' ;;
    7) printf 'the list of the paths changed in the range this gate judges is longer than %s bytes' "$PC_PATHS_MAX" ;;
    8) printf 'the list of the paths changed in the range this gate judges came back empty' ;;
    9) printf 'the shared library holds no note for this gate' ;;
    10) printf 'this push holds a copy the gate counted as tested and does not show the judge' ;;
    11) printf 'the code this gate reads and the tree this push delivers do not change the same paths' ;;
    12) printf 'the tree this push delivers could not be worked out' ;;
    13) printf 'the git add in this command could not be read, so the paths its commit takes are not known' ;;
    14) printf 'the list of paths could not be checked against the code this gate reads' ;;
    15) printf 'a path in this range is named like one of the marks of the list' ;;
    *) printf 'the list of the paths changed in the range this gate judges could not be built (status %s)' "$1" ;;
  esac
}

# The note and the list it rests on, as the block a gate prints right under the subjects: the note
# with the calling gate's own sentences (PC_GATE) on one line, a heading, then pc_paths' list.
# The list's name, its heading and the note speak of the range the gate judges and never say of a
# listed path that the push changes, removes or carries it. The gates read the command before it
# runs, and a command that writes a file it then adds, commits one named path, or reverts a commit
# is read as other paths than it pushes, with nothing here able to tell. And the range is the
# checked out branch's whatever the command pushes: a push that deletes another branch, or pushes
# another branch only, changes none of the listed paths.
# Prints nothing and returns pc_paths' status when the list could not be built whole, and 9 when
# there is no wording for the gate: the gate then shows the judge no note at all.
pc_subjects_note() {   # $1 = paths the gate counted as tested and does not show, one a line
  local list more=""
  case "${PC_GATE:-}" in
    tests) more="${PC_NOTE_TESTS:-}" ;;
    simplify) more="${PC_NOTE_SIMPLIFY:-}" ;;
  esac
  [ -n "${PC_MESSAGES_NOTE:-}" ] && [ -n "$more" ] || return 9
  list="$(pc_paths "${1:-}")" || return $?
  [ -n "$list" ] || return 8
  printf '%s %s\nPATHS CHANGED IN THE RANGE THIS GATE JUDGES (as git reports them; a path that range removes is marked deleted):\n%s' \
    "$PC_MESSAGES_NOTE" "$more" "$list"
}

# pc_subjects_note for a gate's input, called in the gate's own shell since it sets globals:
#   PC_NOTE_BLOCK  the block with its line end, or empty: the judge's input is then exactly what it
#                  was before there was a note
#   PC_NOTE_OFF    why there is no block, empty when there is one; pc_record puts it on every line
#                  written after this, and a gate's refusal says it
#   PC_NOTE_FAULT  1 when that reason is a fault a person should look into (git failed, nothing
#                  listed, no wording, no delivered tree, the list not checked) and 0 when the push is only one no list
#                  can be given for: too long, holding a counted copy, read as other paths than it
#                  delivers, made by a command whose git add could not be read, or holding a path
#                  named like one of the list's marks
# A gate sets these three itself, with its own reason, when this function is not there to call: a
# library older than the gate beside it.
pc_subjects_note_set() {   # $1 = paths the gate counted as tested and does not show, one a line
  local rc
  PC_NOTE_BLOCK="$(pc_subjects_note "${1:-}")"; rc=$?
  PC_NOTE_OFF=""; PC_NOTE_FAULT=0
  if [ "$rc" -eq 0 ] && [ -n "$PC_NOTE_BLOCK" ]; then
    PC_NOTE_BLOCK="$PC_NOTE_BLOCK"$'\n'
    return 0
  fi
  [ "$rc" -ne 0 ] || rc=8
  PC_NOTE_BLOCK=""; PC_NOTE_OFF="$(pc_paths_failure "$rc")"
  case "$rc" in 7|10|11|13|15) ;; *) PC_NOTE_FAULT=1 ;; esac
  return 0
}

# The subjects of the commits the push carries, bounded, less those a merge of the default branch
# brought in (pc__set_apart_merged), which describe changes the diff no longer shows.
pc_messages() {
  local m
  local -a not=()
  [ -n "${PC_MERGED:-}" ] && not=("^$PC_MERGED")
  m="$(git log --no-merges --format='- %s' "${PC_MB:-HEAD}"..HEAD ${not[@]+"${not[@]}"} 2>/dev/null)"
  printf '%s' "${m:0:4000}"
}

# ---- one judge call ----
# Runs the model isolated: an empty working directory and no settings file at all
# (`--setting-sources ""`), so it does NOT inherit the user's hooks, CLAUDE.md memory, skills or MCP
# servers (those otherwise hijack the result), nor any project's settings, which can name a program
# Claude Code runs itself (claude-config#4114). Keychain auth still works (no --bare).
#
# Measured, not assumed (claude-config#540, Claude Code 2.1.281, 2026-09-23): the same call from an
# empty directory took 14,802 input tokens with `--setting-sources local` and 56,808 without it, and
# asked whether its context held the line "L1001." it answered ABSENT with the flag and quoted the
# lesson without it. `local` read nothing from that empty directory, which `""` now says on the
# launch itself (measured on 2.1.336, 2026-12-04: from an empty folder both loaded no settings file
# and made their request). The global CLAUDE.md is kept out by CLAUDE_CODE_DISABLE_CLAUDE_MDS=1 on
# the launch rather than by the setting source.
#
# No tool at all (--tools "", claude-config#4114): the judge answers from the rubric and the input
# it is handed, and the input is a push's own text, so nothing in it may be able to ask for a
# command. A launch that names no tools is offered Claude Code's default set, a shell included.
#
# Sets PC_JUDGE_OBJ to the JSON object the judge answered, compact, and returns 0. On any failure
# returns 1 with PC_JUDGE_ERR naming which one, in words a fail open notice can carry: no CLI, no way
# to keep the time limit, timed out (124, which is "too slow" rather than "down", and they have
# different fixes), returned nothing, an error envelope, or an answer that is not a JSON object.
# Never a verdict: the gate reads its own fields from the object. Also sets PC_JUDGE_MODEL,
# PC_JUDGE_START and PC_JUDGE_END (epoch seconds around the call), PC_JUDGE_MS and PC_JUDGE_COST
# (the envelope's own duration_ms and total_cost_usd, empty when it carried none) and
# PC_JUDGE_BYTES (the input's size).
pc_judge() {   # $1 = model  $2 = timeout seconds  $3 = system prompt (the rubric)  $4 = the input
  local tbin jtmp jerr line unstarted envelope status parsed
  PC_JUDGE_OBJ=""; PC_JUDGE_ERR=""; PC_JUDGE_MS=""; PC_JUDGE_COST=""
  # The model is named only once a call is launched, so a failure before that is never recorded as
  # a judge call (the report counts calls by it).
  PC_JUDGE_MODEL=""; PC_JUDGE_BYTES=${#4}; PC_JUDGE_START=""; PC_JUDGE_END=""
  if ! command -v claude >/dev/null 2>&1; then
    PC_JUDGE_ERR="judge unavailable: no claude CLI on PATH"; return 1
  fi
  # GNU `timeout` is absent on stock macOS (it ships as `gtimeout` via coreutils). With neither, the
  # call runs under lib/run-with-limit.sh, which gives the same 124 at the limit. It is never
  # started with no limit: a claude that does not answer would hold the hook until Claude Code
  # stops it, and the push would be refused with no reason given.
  tbin="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)"
  if [ -z "$tbin" ] && [ ! -f "$_PC_RUNNER" ]; then
    PC_JUDGE_ERR="judge could not start: no timeout command on PATH and $_PC_RUNNER is missing, so nothing could keep its time limit"; return 1
  fi
  jtmp="$(mktemp -d)" || { PC_JUDGE_ERR="judge could not start: no scratch directory"; return 1; }
  PC_JUDGE_START="$(date +%s)"; PC_JUDGE_MODEL="$1"
  # The FIVE MINUTE prompt cache (claude-config#1600). On a subscription a headless run otherwise
  # writes to the one hour cache at twice the input price; a five minute write costs 1.25 times it.
  # 392 of 670 judge runs in the week to 2026-10-23 started within five minutes of the one before,
  # estimated at 16.8M input units a week against 20.7M (PR #1602). Exported in the subshell so it
  # reaches claude through `timeout` too; read by Claude Code 2.1.309 itself (checked in its binary).
  if [ -n "$tbin" ]; then
    envelope="$(printf '%s' "$4" | ( export CLAUDE_CODE_PROMPT_CACHE_TTL=5m; export CLAUDE_CODE_DISABLE_CLAUDE_MDS=1; cd "$jtmp" && "$tbin" "$2" \
      claude -p --model "$1" --output-format json --tools "" \
        --strict-mcp-config --setting-sources "" --system-prompt "$3" ) 2>/dev/null )"
  else
    # What the runner says is kept, outside the folder the call runs in, which stays empty.
    jerr="$(mktemp 2>/dev/null)" || jerr=/dev/null
    envelope="$(printf '%s' "$4" | ( export CLAUDE_CODE_PROMPT_CACHE_TTL=5m; export CLAUDE_CODE_DISABLE_CLAUDE_MDS=1; cd "$jtmp" && "${BASH:-bash}" "$_PC_RUNNER" "$2" \
      claude -p --model "$1" --output-format json --tools "" \
        --strict-mcp-config --setting-sources "" --system-prompt "$3" ) 2>"$jerr" )"
  fi
  status=$?
  PC_JUDGE_END="$(date +%s)"
  rm -rf "$jtmp"
  if [ -z "$tbin" ]; then
    # 125 is the runner's code for having started nothing, and a code claude can exit with too, so
    # the runner's own line is what says which. A call that never started is not counted as one.
    unstarted=0
    if [ "$status" -eq 125 ] && [ -f "$jerr" ]; then
      while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in "run-with-limit: nothing was run"*) unstarted=1 ;; esac
      done < "$jerr"
    fi
    [ ! -f "$jerr" ] || rm -f "$jerr"
    if [ "$unstarted" -eq 1 ]; then
      PC_JUDGE_MODEL=""; PC_JUDGE_START=""; PC_JUDGE_END=""
      PC_JUDGE_ERR="judge could not start: the time limit runner ran nothing (lib/run-with-limit.sh, exit 125)"; return 1
    fi
  fi
  if [ -z "$envelope" ]; then
    if [ "$status" -eq 124 ]; then PC_JUDGE_ERR="judge timed out after ${2}s"
    else PC_JUDGE_ERR="judge unreachable: returned nothing (exit $status)"; fi
    return 1
  fi
  # Line 1 the verdict on the envelope, line 2 its time and cost, line 3 the object.
  parsed="$(printf '%s' "$envelope" | python3 -c '
import sys, json, re
sys.stdout.reconfigure(errors="replace")
try:
    env = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    if not isinstance(env, dict):
        print("ERR_VERDICT"); sys.exit(0)
    def num(v):
        return "" if isinstance(v, bool) or not isinstance(v, (int, float)) else (repr(v) if isinstance(v, float) else str(v))
    meta = num(env.get("duration_ms")) + "\t" + num(env.get("total_cost_usd"))
    if env.get("is_error"):
        print("ERR_ENVELOPE"); print(meta); sys.exit(0)
    txt = (env.get("result") or "").strip()
    txt = re.sub(r"^```[a-zA-Z]*", "", txt).strip()
    txt = re.sub(r"```$", "", txt).strip()
    # Every JSON object the reply holds, each read from a brace to where that object ends, never
    # the span from the first brace in the reply to the last (claude-config#3327): prose before the
    # answer that quotes code, busy(){ ...; } in the replies of 2026-11-19 and 2026-11-20, made that
    # span unreadable, and a readable answer counted as none. A brace that starts no object is
    # passed over, and an object inside another is part of it. Two DIFFERENT objects (the judge
    # answering, then correcting itself) are not read as either.
    dec, found, i = json.JSONDecoder(), [], txt.find("{")
    while i != -1:
        try:
            got, end = dec.raw_decode(txt, i)
        except ValueError:
            i = txt.find("{", i + 1); continue
        if isinstance(got, dict):
            found.append(got)
        i = txt.find("{", end)
    obj = found[-1] if found and all(o == found[-1] for o in found) else None
    if not isinstance(obj, dict):
        print("ERR_VERDICT"); print(meta); sys.exit(0)
    print("OK"); print(meta); print(json.dumps(obj, separators=(",", ":")))
except Exception:
    print("ERR_VERDICT")
' 2>/dev/null)"
  local head="${parsed%%$'\n'*}" rest meta
  rest="${parsed#*$'\n'}"; [ "$rest" = "$parsed" ] && rest=""
  meta="${rest%%$'\n'*}"
  PC_JUDGE_MS="${meta%%$'\t'*}"
  case "$meta" in *$'\t'*) PC_JUDGE_COST="${meta#*$'\t'}" ;; esac
  case "$head" in
    OK) PC_JUDGE_OBJ="${rest#*$'\n'}"; return 0 ;;
    ERR_ENVELOPE) PC_JUDGE_ERR="judge returned an error envelope" ;;
    *) PC_JUDGE_ERR="judge verdict was not readable JSON" ;;   # prose, garbage, or this parser failing
  esac
  return 1
}

# ---- the record of what each gate did (claude-config#1075) ----
# One tab separated line per push a gate reaches, appended to
# ${PUSH_GATE_LEDGER_DIR:-~/.claude/state/push-gates}/push-gates.tsv. Under ~/.claude/state, which
# holds per Mac state that is never synced and that nothing sweeps (the lessons review keeps its
# outcome ledger there for the same reason), so it outlives every temp clean. About 200 bytes a
# push. Read with lib/push-gate-report.py.
#
# Columns: finished, host, gate, outcome, repository root, HEAD, tool call id, model, judge wall
# seconds, judge duration_ms, judge cost in USD, bytes sent to the judge, started, detail, and the
# tree the push delivers. The tool call id is the one Claude Code gives every hook on one call, so
# the two gates' lines for one push share it, which is how pushes both judges were called on are
# counted (#1077). The model columns are filled only when a judge was called.
#
# The TREE, not HEAD, is what a block and a later override are matched on. For an add, commit and
# push command the commit does not exist yet when the gate runs, so HEAD names the commit it stands
# on: a blocked chain and an override of the same content after the commit was made on its own
# carried different HEADs, and two different chains from one commit carried the same one. The tree
# is the same content either way (pc_push_tree).
#
# The outcomes are this list and nothing else, so the report and the gates spell them one way:
#   override   SKIP_*_CHECK=1 on the push
#   nosource   no source file in the push, nothing to judge (a correct, silent pass)
#   empty      the push carries nothing judgeable
#   docsonly   the test gate: every changed source line is a comment or blank
#   untested   the test gate: source with no test at all, refused without a model
#   pass       the judge passed it
#   block      the judge refused it
#   cantjudge  refused as could not judge: the test gate's judge said untested over test changes it
#              could not see all of, or either gate ran out of time before its deadline (#4969)
#   failopen   the gate wanted to decide and could not; the detail says why
PC_OUTCOMES="override nosource empty docsonly untested pass block cantjudge failopen"
PC_LEDGER_NAME="push-gates.tsv"

pc_ledger_path() {
  printf '%s/%s' "${PUSH_GATE_LEDGER_DIR:-$HOME/.claude/state/push-gates}" "$PC_LEDGER_NAME"
}

# The tool call id from a hook payload, or nothing. Read by pattern, since the payload was already
# parsed for what decides the gate and this field decides nothing. Claude Code writes it after the
# command, and under a UTF-8 locale =~ stops at a byte that is not UTF-8, so it is also looked for in
# the C locale, which reads every byte as a character (claude-config#1885).
pc_call_id() {   # $1 = payload JSON
  local re='"tool_use_id"[[:space:]]*:[[:space:]]*"([^"]*)"'
  if [[ "$1" =~ $re ]] || { local LC_ALL=C; [[ "$1" =~ $re ]]; }; then printf '%s' "${BASH_REMATCH[1]}"; fi
  return 0
}

# Appends the line. Reads PC_GATE and PC_CALL_ID (set by the gate once it has the payload), the
# repository and HEAD from the shell's directory, and the PC_JUDGE_* values when $3 = judged.
# Returns 2, writing nothing, for an outcome not in PC_OUTCOMES, and 1 when the line could not be
# written: the gate says so rather than losing the record silently, and never changes its verdict.
pc_record() {   # $1 = outcome  $2 = detail  $3 = judged (when a judge was called)
  local outcome="$1" detail="${2:-}" judged="${3:-}" dir file host repo head now
  case " $PC_OUTCOMES " in *" $outcome "*) ;; *) return 2 ;; esac
  file="$(pc_ledger_path)"; dir="${file%/*}"
  mkdir -p "$dir" 2>/dev/null
  host="$(this_mac_name 2>/dev/null)"
  repo="$(git rev-parse --show-toplevel 2>/dev/null)"
  head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)"
  now="$(date +%s)"
  # A range that started at a stacked branch's base says so on its line (claude-config#3444), ahead
  # of the gate's own detail, so the cut below takes from that detail first: the record of a gate
  # that read less must say what it read. It says where the range STARTED, never that it was
  # judged, since an override, a fail open or an empty push records the same prefix and judged
  # nothing. pc_base_judged reads the outcome and the tree columns, never this text.
  # So is a range that started after a commit the gate passed on an earlier push (claude-config#4555).
  [ -n "${PC_PASSED:-}" ] && detail="range started after ${PC_PASSED:0:9}, passed on an earlier push of this branch${detail:+; $detail}"
  [ -n "${PC_STACKED:-}" ] && detail="range started at the head of $PC_STACKED${detail:+; $detail}"
  # A judge that read the commit subjects with no note is said the same way, and for the same
  # reason: the record of a gate that showed the judge less must say so (claude-config#3901). It
  # goes in front of the stacked start, so of the two it is the one the cut never reaches: behind
  # it a stacked start with a very long branch name loses its end, and the gate's own detail
  # loses as many characters more.
  [ -n "${PC_NOTE_OFF:-}" ] && detail="no note on the commit subjects ($PC_NOTE_OFF)${detail:+; $detail}"
  detail="$(printf '%s' "$detail" | tr '\t\n\r' '   ' | cut -c 1-400)"
  local model="" wall="" ms="" cost="" bytes="" start="$now"
  if [ "$judged" = judged ]; then
    model="$PC_JUDGE_MODEL"; ms="$PC_JUDGE_MS"; cost="$PC_JUDGE_COST"; bytes="$PC_JUDGE_BYTES"
    if [ -n "$PC_JUDGE_START" ] && [ -n "$PC_JUDGE_END" ]; then
      start="$PC_JUDGE_START"; wall=$((PC_JUDGE_END - PC_JUDGE_START))
    fi
  fi
  local tree; tree="$(pc_push_tree)"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$now" "$host" "${PC_GATE:-}" "$outcome" "$repo" "$head" "${PC_CALL_ID:-}" \
    "$model" "$wall" "$ms" "$cost" "$bytes" "$start" "$detail" "$tree" 2>/dev/null >> "$file" || return 1
  return 0
}

# The tree the push delivers: HEAD's for a plain push, and for a command that commits first, the
# tree that commit will make, written from a COPY of the index with the pending files added, so the
# real index is never touched. Prints nothing when it cannot be worked out; the report then falls
# back to HEAD for that line.
pc_push_tree() {
  local idx tmp f
  local -a paths=()
  if [ "${PC_COMMIT_IN_CHAIN:-0}" != 1 ]; then
    git rev-parse --verify --quiet 'HEAD^{tree}' 2>/dev/null
    return 0
  fi
  idx="$(git rev-parse --git-path index 2>/dev/null)"
  tmp="$(mktemp "${TMPDIR:-/tmp}/pc-index.XXXXXXXX")" || return 0
  # cp -p keeps the index's modification time, which git's racy clean check reads: a plain copy is
  # newer than every entry, so a same size edit made in the second the index was written matched
  # its stat data and the copy kept the committed blob (claude-config#2258).
  # Git runs the checkout's post-index-change hook each time it writes an index, this copy
  # included, and that hook can put another index in the copy's place. So each call that writes
  # the copy is told its hooks are under /dev/null, where there can be none; -c is read after the
  # checkout's own core.hooksPath, so a folder set there does not win (claude-config#3948).
  local -a nohooks=(git -c core.hooksPath=/dev/null)
  if [ -f "$idx" ]; then cp -p "$idx" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
  else rm -f "$tmp"; GIT_INDEX_FILE="$tmp" "${nohooks[@]}" read-tree HEAD 2>/dev/null || { rm -f "$tmp"; return 0; }; fi
  while IFS= read -r f; do [ -n "$f" ] && paths+=("$f"); done <<< "$PC_PENDING_ALL"
  if [ "${#paths[@]}" -gt 0 ]; then
    GIT_INDEX_FILE="$tmp" "${nohooks[@]}" add -A -- "${paths[@]}" >/dev/null 2>&1 || { rm -f "$tmp"; return 0; }
  fi
  GIT_INDEX_FILE="$tmp" "${nohooks[@]}" write-tree 2>/dev/null
  rm -f "$tmp"
  return 0
}
