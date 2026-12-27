#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# check-duplication.sh
# Claude Code PreToolUse(Bash) hook.
#
# Goal: block a `git push` that ADDS duplicated code to a repo's source tree (claude-config#428).
# "Consolidate from the start" (CLAUDE.md) and L613 were prompt rules with nothing behind them
# (L27): the 2026-09-18 dev team review of Slate found one button class string hand written at
# eleven sites, one comparator copied five times and one table header cell written twice, and the
# twelve auditor lesson sweep three days earlier missed all of them because duplication had no
# detector shape anywhere in the config.
#
# The detector is lib/duplication.py (python3, standard library only). The verdict is a COMPARISON,
# never a stored baseline: the tree at the merge base is measured (with the default branch merged
# into it when the branch merges main in, #3054), the tree being pushed is measured, and the push is refused only for a duplicate group whose copy count GREW. Existing
# duplication never fails a push (Slate's is #2561 and #2562), and there is no state file to go
# stale. Source roots are found from the tree itself (src, app, lib, components, worker, scripts,
# whichever exist), at the top of the repository the push is for, whichever of its folders the
# command runs in. A push typed in a subfolder that holds source roots of its own (a package of a
# repository of several) has those compared as well, in a comparison of their own, and is refused
# when either comparison finds a new copy. A repo with none in either place prints ONE line saying
# so and exits 0, because a silent skip is indistinguishable from a pass (L98).
#
# THRESHOLDS, measured against Slate main fc7397d7 on 2026-09-18 (796 code files read across
# src, worker, scripts; test files, fixtures and generated output skipped):
#
#   line   one normalized line of at least 100 characters appearing 2 or more times.
#          Whole tree: 29 groups (15 across files), every one a hand written copy: class strings,
#          an <svg> opener written 7 times in 2 files, DAY_NAMES in 3 files, a helper in 2. It
#          names the review's Booker finding as two groups: 3 identical lines (Booker.tsx 1036,
#          1144, 1196) and a pair (1022, 1174), once `${...}` interpolations are blanked.
#          Replayed over the last 40 real commits on main, parent against child: fired on 2, both
#          genuine copies (a long error <div> class string, a not-configured message).
#          At 60 characters it is 411 groups and fired on 19 of 40; at 100 chars and 3 copies it
#          fired on 0 of 40 and misses the pair.
#
#   block  2 consecutive non-trivial lines totalling at least 160 characters, in 2 or more places.
#          Whole tree: 16 groups (10 across files). Replay: fired on 4 of 40, each a real copy (a
#          deps type, the entry point idiom in the bare node alerters, a JSX pair).
#          The review's day header cell (AvailabilityGridTable.tsx:67-68 against
#          BucketSupplyTable.tsx:233-234) is 131 characters over its two identical lines and is
#          NOT caught at this setting. Catching it needs 131 or lower, and at 130 the guard fired
#          on 10 of the 40 real commits (25%), mostly the tenth and eleventh copy of a two line
#          `notify:/resolve:` deps type; at 120 it is 108 groups and 12 of 40. That is the dense
#          middle of the distribution (L172), so the header stays out and the trade is written
#          here rather than paid by every push (L36).
#
#   The review's comparator (`return a < b ? -1 : a > b ? 1 : 0;`, 36 characters) is identical at
#   only two of its five sites; the rest differ in field names or direction. Catching the pair
#   needs a 36 character floor at 2 copies, which is 1,440 groups and fired on 27 of 40. Out of
#   reach for a text detector; a semantic one is a different tool.
#
#   Together: 45 groups in the whole tree at these settings, and 6 of the last 40 real commits
#   would have been refused. Three of them are the positive controls on real history, replayed
#   through the shipped `compare` on 2026-09-18: 2cddc905 (two new long class string copies and a
#   two line block in the business hours forms), a88baccb (a second copy of a not-configured
#   message across two scripts) and 325d3af9 (a third copy of the alerter entry idiom, "the base
#   had 2").
#
# Runtime on the Slate tree: 1.45s end to end (payload in, both archives, both scans, verdict out),
# three runs on 2026-09-18, all within 0.01s of each other, on a quiet Mac.
#
# ITS OWN TIME (claude-config#5147). What a push costs here grows with the repository's source
# roots, never with the push: both sides are unpacked whole and python3 is started for each
# reading. That is process starts and disk, the work that queues longest on a busy Mac. Claude
# Code ends the hook at its registered limit, 180 seconds, and then refuses the push with "timed
# out" and a hook number, none of this check's words. So once a command is known to push, the
# rest of the check runs in a shell of its own against a stop this shell keeps
# (lib/gate-budget.sh), 170 seconds from the hook's start. At the stop the run and what it
# started are ended, the folder it unpacked into is removed, and the push is refused by name:
# which check it was, the step it was in, that nothing was compared, and to send the same push
# again. Time that runs out is a refusal, never a pass, and it offers no override, which is for a
# copy that cannot share code. A hook told to end by a signal ends its run and removes the folder
# the same way, and makes no refusal of its own: whoever ended it answers. Not under the stop:
# reading the command before it is known to push, which every Bash call pays and only Claude
# Code's limit bounds.
#
# What is read on the pushed side: the COMMITS (HEAD) for a plain push. When the same command
# commits before it pushes, nothing is in history yet, so what that commit will carry is read
# instead: the index, plus the files ps_pending_files says its git add (or commit -a) takes
# (claude-config#457). Only when the add cannot be read is the whole working tree read, and the
# refusal SAYS so, because a line from a file that commit will not carry may then be named (L11).
#
# GENERATED SECTIONS (claude-config#3187). A file a generator writes PART of marks that part, and
# the detector does not read it, the same as a whole `.generated.` file:
#
#     -- >>> GENERATED by scripts/gen-guards.ts from the table list. Do not edit by hand.
#     ... what the generator prints ...
#     -- <<< END GENERATED
#
# The opening line is a comment (`--`, `//`, `#`, `/*`, `{/*`, `*`, `<!--` or `;`) holding
# `GENERATED by <path>` followed on the same line by `Do not edit by hand`; the closing line is a
# comment starting `<<< END GENERATED`. <path> is the generator, relative to the repository root.
# A marker is honoured only when: it is closed before another opens, it names a generator the
# pushed side holds (the whole repository, not just the source roots, so this hook hands the
# detector each side's file list), and that generator is not the marked file itself. Anything
# else is read as hand written and SAID, on a pass and on a refusal, as is every section skipped,
# with its lines and generator, and "(new in this push)" when the base did not hold it (L129, L678).
# Lines inside a section pair with nothing, so the template that writes them is not counted as
# their copy, and neither is a single hand written copy of a generated line elsewhere; two hand
# written copies are still a finding between themselves.
#
# Override: SKIP_DUPLICATION_CHECK=1 git push ...   Explain why to the user first, in plain
# language, same as the test gate. Never skip silently. The skip prints one line either way.
#
# Fails OPEN on a git error: it prints one line saying what could not be measured and allows the
# push. A hook payload it cannot parse is refused when its raw text names a push (claude-config#1922),
# and so is a push whose comparison did not finish in the check's own time (above).

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_parse_payload >/dev/null; } || {
  # A library this gate cannot load is not a push with nothing to check (claude-config#1900, L10):
  # with it missing nothing here can tell a push from any other command, so a command naming one
  # is refused, naming the file, and any other passes as it would have.
  payload="$(cat)"
  case "$payload" in *SKIP_DUPLICATION_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: check-duplication.sh could not load $HOOK_DIR/lib/push-scope.sh, which reads whether this command pushes and what it carries, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Reinstall the hooks with claude-sync pull. For this one command: SKIP_DUPLICATION_CHECK=1 <the same command>" >&2
  exit 2
}
DETECTOR="$HOOK_DIR/lib/duplication.py"

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 180

parsed="$(ps_parse_payload "$payload" segmented)" \
  || ps_unparsed_refuse "$payload" check-duplication.sh SKIP_DUPLICATION_CHECK "a push" '*push*'
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

ps_is_git_push "$cmd" || exit 0

# Every line it says on a push it lets through goes out as a systemMessage (lib/hook-notice.sh,
# #1906). It used to be plain stdout, which the hooks documentation says a PreToolUse hook's exit 0
# sends to the debug log, never the transcript, so the person read none of it.
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

if ps_has_override "$cmd" SKIP_DUPLICATION_CHECK; then
  hook_allow_notice "duplication check: skipped because the command carries SKIP_DUPLICATION_CHECK=1; nothing was compared."
fi

# One line on every path that measured nothing, so a skip never reads as a pass (L98).
skip() { hook_allow_notice "duplication check: skipped, $1${typed_note:-}"; }

[ -f "$DETECTOR" ] || skip "the detector $DETECTOR is not installed, so nothing was compared."
command -v python3 >/dev/null 2>&1 || skip "python3 is not on the PATH, so nothing was compared."

# THE CHECK'S OWN TIME (claude-config#5147), as the header says. Everything from here on, which is
# every step that reads the repository, is the function compare_push, run in a shell of its own
# against a stop this shell keeps.
#
# The numbers, in seconds from this shell's start. The limit is the registration's, and the suite
# holds the two equal, with the limit handed to ps_both_readings above. The stop leaves 10 of it
# for what runs before this shell's clock (Claude Code's starts first), for ending the run and for
# saying the refusal. This check has no wait of its own to cut short, so GB_BUDGET is read by the
# library alone.
GB_NAME=check-duplication.sh
GB_LIMIT=180
GB_STOP=170
GB_BUDGET=165
# The library empties GB_ON_SIGNAL when it loads, so one still unset afterwards is a copy of the
# library from before it called such a function, under which a run ended by a signal would leave
# its folder behind with nothing said.
unset GB_ON_SIGNAL
if ! . "$HOOK_DIR/lib/gate-budget.sh" 2>/dev/null \
  || ! declare -F gb_supervise gb_test_settings gb_phase gb_run_printed >/dev/null \
  || [ "${GB_ON_SIGNAL+set}" != set ]; then
  echo "BLOCKED: check-duplication.sh could not load $HOOK_DIR/lib/gate-budget.sh, or it is not the version this check reads with. It keeps the duplication check inside the ${GB_LIMIT}s Claude Code gives it, so this push was not compared with its base. A check with no stop of its own is ended by Claude Code with nothing said of why, so it does not run that way. Reinstall the hooks with claude-sync pull, then send the same push again." >&2
  exit 2
fi
gb_test_settings DUPLICATION
# The folder the run unpacks into, kept where the shell that ends it can read it: the run's own
# variables end with its shell, and a run that is killed removes nothing.
work_known() {
  [ -n "$GB_DIR" ] && printf '%s\n' "$WORK" > "$GB_DIR/work" 2>/dev/null
  return 0
}
# Removes that folder once the run is ended, and does not wait for the removal: on a Mac this
# busy it can outlast what is left of the limit, or the second that whoever sent a signal allows
# before a kill, and a hook ended there loses the refusal it has just made. The removal is
# started by a subshell that ends at once, so it is never this shell's child: bash 3.2 can drop
# what a shell prints after a child it never waited for exits. It is tried twice because a step
# sent a hangup can still be writing into the folder as it ends.
drop_work() {
  local work=""
  [ -n "$GB_DIR" ] && [ -f "$GB_DIR/work" ] && read -r work < "$GB_DIR/work"
  case "$work" in
    */claude-sync-work.dupcheck.????????)
      ( ( rm -rf "$work"; [ ! -e "$work" ] || { sleep 1; rm -rf "$work"; } ) </dev/null >/dev/null 2>&1 & ) ;;
  esac
  return 0
}
# The shell told to end (the helper that judges two readings cuts the second run that way) never
# reaches out_of_time, so the folder is removed from there too.
GB_ON_SIGNAL=drop_work
out_of_time() {
  # A run stopped while it was writing an answer of its own is not left unheard.
  gb_run_printed
  if [ -n "$GB_NO_CODE" ]; then
    # The run ended as the stop came and only its exit code was lost, so it may have compared.
    printf '%s\n' "PUSH BLOCKED: the duplication check's answer was lost, so nothing here is a finding about the push. $GB_SAID The comparison may have finished: anything the check had printed is shown above, and without its exit code this refusal cannot say whether it found a copy. What to do next: send the same push again as it is. If this refusal comes back while the Mac is quiet, report it to Dan." >&2
  else
    printf '%s\n' "PUSH BLOCKED: the duplication check did not finish, so this push was not compared with its base and nothing here is a finding about the push. $GB_SAID This Mac was too busy for the check to finish in that time, or the step named hung. What to do next: send the same push again as it is. If this refusal comes back while the Mac is quiet, report it to Dan with the step named above." >&2
  fi
  # After the words, so nothing stands between the stop and the refusal.
  drop_work
  return 0
}

# The rest of the check, to the end of the file. Its lines stand at the margin, as a gate's do.
compare_push() {
gb_phase "finding the repository this push is for"
repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || skip "no git work tree could be found for this command, so nothing was compared."
[ -n "$repo_dir" ] || skip "no git work tree could be found for this command, so nothing was compared."
cd "$repo_dir" 2>/dev/null || skip "could not enter $repo_dir, so nothing was compared."
# The source roots are folders at the top of the repository, and git lists and archives a tree
# relative to the folder it runs in, so everything below is read from the top (claude-config#4050).
# The folder the command runs in is kept for the one reading written relative to it: the paths
# its git add names.
run_dir="$PWD"
top="$(git rev-parse --show-toplevel 2>/dev/null)"
[ -n "$top" ] || skip "the repository root could not be found, so nothing was compared."
cd "$top" 2>/dev/null || skip "could not enter $top, so nothing was compared."

# Does this same command commit before it pushes? Then nothing is in history yet and the pushed
# side has to be built from what that commit will carry (claude-config#350, #457).
from_worktree=0
ps_commit_in_chain "$cmd" && from_worktree=1

# The folder the command runs in, as git names it from the top: empty at the top, otherwise a path
# ending in a slash. A subfolder that holds source roots of its own is compared as well as the top,
# in a comparison of its own, so a copy added inside a package is still refused when the push is
# typed in that package.
#
# No name is also the answer for the top, so a folder that could not be named would read as a push
# typed there. The top is still compared, and every outcome says the folder's own roots were not.
typed_note=""
sub="$(ps_folder_from_top "$run_dir")" || {
  sub=""
  typed_note=" The folder this push was typed in, $run_dir, could not be entered, so source roots of its own were not compared."
}

# Which source roots the pushed side holds in one folder of the repository. Asked of the detector,
# so the list exists once.
gb_phase "listing the source roots the pushed side holds"
root_names="$(python3 "$DETECTOR" root-names 2>/dev/null)"
roots_in() {  # $1 = the folder, as sub above names one; nothing for the top
  local held added
  held="$(git ls-tree --name-only "HEAD:${1%/}" 2>/dev/null | python3 "$DETECTOR" roots 2>/dev/null)"
  if [ "$from_worktree" -eq 1 ]; then
    # A commit in this same command may be adding the first source root, which HEAD cannot show.
    added="$(ls -1 "$top/$1" 2>/dev/null | python3 "$DETECTOR" roots 2>/dev/null)"
    held="$(printf '%s\n%s\n' "$held" "$added" | awk 'NF && !seen[$0]++')"
  fi
  printf '%s' "$held"
}
head_roots="$(roots_in "")"
sub_roots=""
[ -n "$sub" ] && sub_roots="$(roots_in "$sub")"
if [ -z "$head_roots$sub_roots" ]; then
  skip "$(basename "$top") has none of the source roots this reads ($root_names)${sub:+ at its top or in $sub}."
fi

# What the push is measured against, from the shared helpers (claude-config#339). Where the range
# starts is the shared contract too (claude-config#441): a command that commits first has its own
# entry point, because its pending commit is the change and the last commit already on the remote
# is not this push's to answer for. This hook kept a private version of that rule, which also took
# HEAD as the base when the base was only the local branch itself, so an unpushed last commit was
# never compared.
gb_phase "working out the commit this push is measured against"
base="$(ps_base_ref || true)"
if [ "$from_worktree" -eq 1 ]; then
  mb="$(ps_pending_base "$base")"
else
  mb="$(ps_merge_base "$base")"
fi
[ -n "$mb" ] || skip "no base commit could be worked out for this push (no upstream, no origin/main, no previous commit), so nothing was compared."

# A copy is this push's only when the branch itself adds it (claude-config#3054). After a branch
# pushed once merges main in, the tree at its upstream lacks everything main gained since, so this
# gate refused branches for copies already on main that they never wrote. So the base is what
# merging that main commit into the start gives, the shared answer the other push gates read
# (ps_merged_apart, #3015): a copy the conflict resolution adds is still the branch's and still
# judged. When it cannot be set apart the start is the base as before, and the refusal says why.
from="$mb"
merge_unsplit=""
apart="$(ps_merged_apart "$mb")"
case "$apart" in
  "apart "*) apart="${apart#apart }"; from="${apart%% *}" ;;
  "whole "*) merge_unsplit="${apart#whole }" ;;
esac

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.dupcheck.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") skip "a throwaway directory could not be made, so nothing was compared." ;;
esac
trap 'rm -rf "$WORK"' EXIT
work_known

gb_phase "listing the files each side holds"
# What the commit this command is about to make will take beyond the index, from the shared reader
# (claude-config#457), read once for both comparisons. The pushed side used to be the whole working
# tree of the source roots, so a copy in a file the add never named, another session's untracked
# work included, was blamed on this commit (claude-config#350).
pending_widened=0
loop_input=""
if [ "$from_worktree" -eq 1 ]; then
  # Its first line is always a verdict, so an empty answer is a reading that did not happen.
  pending_list="$(ps_pending_files_in "$run_dir" "$cmd")"
  [ -n "$pending_list" ] || skip "what the commit will carry could not be read from $run_dir, so nothing was compared."
  [ "${pending_list%%$'\n'*}" = "WIDENED" ] && pending_widened=1
  loop_input="$(printf '%s\n' "$pending_list" | tail -n +2)" || true
fi

# Every path each side holds, whole repository, for the generated section markers (#3187): a marker
# is honoured only when the generator it names is there, and generators often sit outside the
# source roots the compared trees are cut to.
if ! git ls-tree -r --full-tree --name-only "$from" > "$WORK/base-files" 2>/dev/null; then
  skip "the file list at $(git rev-parse --short "$from" 2>/dev/null) could not be read, so nothing was compared."
fi
if [ "$from_worktree" -eq 1 ]; then
  # What the pending commit will hold: the index, plus each file its git add takes that is still on
  # disk (a file the add deletes stays listed by the index, so a generator removed in this same
  # commit still counts as present; the next push, from history, sees it gone).
  git -C "$top" ls-files > "$WORK/head-files" 2>/dev/null \
    || skip "the index file list could not be read, so nothing was compared."
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$top/$f" ] && printf '%s\n' "$f"
  done >> "$WORK/head-files" <<LOOP_INPUT
$loop_input
LOOP_INPUT
else
  git ls-tree -r --full-tree --name-only HEAD > "$WORK/head-files" 2>/dev/null \
    || skip "the file list at HEAD could not be read, so nothing was compared."
fi

# One comparison, of the source roots one folder of the repository holds, with every path the
# detector names written from that folder. Sets cmp_rc (0 no new group, 1 new groups, 3 not
# compared, with cmp_unread saying what could not be read), cmp_summary, cmp_marks and cmp_body.
compare_in() {  # $1 = the folder, as sub names one; $2 = its source roots on the pushed side; $3 = a name for its trees
  local pre="$1" roots="$2" w="$WORK/$3" base_roots r f rel head_tree report
  local where="at the top of the repository"
  local -a paths=()
  [ -z "$pre" ] || where="in $pre"
  cmp_rc=3; cmp_unread=""; cmp_summary=""; cmp_marks=""; cmp_body=""
  gb_phase "unpacking the source roots $where as the base has them"
  mkdir -p "$w/base" "$w/head"
  # The base tree: only the roots that exist at the merge base (or the tree with main merged in,
  # above). A first push that creates src/ has an empty base, and everything duplicated in it is
  # then genuinely new.
  base_roots="$(git ls-tree --name-only "$from:${pre%/}" 2>/dev/null | python3 "$DETECTOR" roots 2>/dev/null)"
  if [ -n "$base_roots" ]; then
    # shellcheck disable=SC2086
    if ! git archive "$from:${pre%/}" $base_roots 2>/dev/null | tar -x -C "$w/base" 2>/dev/null; then
      cmp_unread="the tree at $(git rev-parse --short "$from" 2>/dev/null) could not be read"; return 0
    fi
  fi
  # The pushed tree.
  gb_phase "unpacking the source roots $where as this push has them"
  head_tree="$w/head"
  if [ "$from_worktree" -eq 1 ]; then
    # What the commit will carry: the index, then each file it takes beyond it. The index is
    # written out under each file's path from the top, so the tree the detector reads is this
    # folder's place inside it.
    for r in $roots; do paths+=("$pre$r"); done
    if ! git ls-files -z -- "${paths[@]}" 2>/dev/null | git checkout-index -z -f --stdin --prefix="$w/head/" 2>/dev/null; then
      cmp_unread="the index could not be read"; return 0
    fi
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      # Only this folder's source roots are compared, on both sides.
      case "$f" in "$pre"*) rel="${f#"$pre"}" ;; *) continue ;; esac
      printf '%s\n' "$roots" | awk -v r="${rel%%/*}" '$0 == r { found = 1 } END { exit !found }' || continue
      if [ -f "$top/$f" ]; then
        mkdir -p "$w/head/$(dirname "$f")" && cp -P "$top/$f" "$w/head/$f" 2>/dev/null
      else
        rm -f "$w/head/$f"
      fi
    done <<LOOP_INPUT
$loop_input
LOOP_INPUT
    head_tree="$w/head/${pre%/}"
    mkdir -p "$head_tree"
  else
    # shellcheck disable=SC2086
    if ! git archive "HEAD:${pre%/}" $roots 2>/dev/null | tar -x -C "$w/head" 2>/dev/null; then
      cmp_unread="the tree at HEAD could not be read"; return 0
    fi
  fi
  gb_phase "comparing the two copies of the source roots $where for new duplicates"
  report="$(python3 "$DETECTOR" compare "$w/base" "$head_tree" \
    --base-files "$WORK/base-files" --pushed-files "$WORK/head-files" 2>"$w/err")"
  cmp_rc=$?
  if [ "$cmp_rc" -gt 1 ]; then
    cmp_rc=3; cmp_unread="the detector failed ($(awk 'NR == 1' "$w/err" 2>/dev/null))"; return 0
  fi
  cmp_summary="$(printf '%s\n' "$report" | awk 'NR == 1')"
  # The generated sections it did not read and the markers it did not honour, said on a pass as well
  # as a refusal, so a skip is never silent (L129, L678). The prefixes are MARK_PREFIXES in the detector.
  cmp_marks="$(printf '%s\n' "$report" | awk 'NR > 1 && (/^generated section not compared: / || /^marker not honoured: /)')"
  cmp_body="$(printf '%s\n' "$report" | awk 'NR > 1 && !(/^generated section not compared: / || /^marker not honoured: /)')"
}

# The top's source roots, then those of the folder the push was typed in. A folder with none is
# not compared and is left at 0, which a comparison that found nothing new also is.
rc=0; unread=""; summary=""; marks=""; body=""
if [ -n "$head_roots" ]; then
  compare_in "" "$head_roots" top
  rc="$cmp_rc"; unread="$cmp_unread"; summary="$cmp_summary"; marks="$cmp_marks"; body="$cmp_body"
fi
sub_rc=0; sub_unread=""; sub_summary=""; sub_marks=""; sub_body=""
if [ -n "$sub_roots" ]; then
  compare_in "$sub" "$sub_roots" typed
  sub_rc="$cmp_rc"; sub_unread="$cmp_unread"; sub_summary="$cmp_summary"; sub_marks="$cmp_marks"; sub_body="$cmp_body"
fi
all_marks="$(printf '%s\n%s\n' "$marks" "$sub_marks" | awk 'NF')"

if [ "$rc" -ne 1 ] && [ "$sub_rc" -ne 1 ]; then
  # Nothing new was found. A comparison that could not be made is said, never passed over (L98).
  [ "$rc" -eq 3 ] && [ -z "$sub_summary" ] && skip "$unread, so nothing was compared."
  [ "$sub_rc" -eq 3 ] && [ -z "$summary" ] && skip "$sub_unread, so nothing was compared."
  merged_note=""
  [ "$from" != "$mb" ] && merged_note=" with the default branch it merges in"
  measured="$summary"
  [ -n "$sub_summary" ] && measured="${measured:+$measured; }in $sub: $sub_summary"
  not_made=""
  [ "$rc" -eq 3 ] && not_made=" The source roots at the top were not compared: $unread."
  [ "$sub_rc" -eq 3 ] && not_made=" The source roots in $sub were not compared: $sub_unread."
  hook_allow_notice "duplication check: no new duplicate groups ($measured; against $(git rev-parse --short "$mb" 2>/dev/null)$merged_note).$not_made$typed_note${all_marks:+
$all_marks}"
fi

# The folder's own comparison is listed unless the top's already lists the same files: a folder
# inside one of the top's source roots, on a push the top's comparison refuses.
list_sub=0
if [ "$sub_rc" -eq 1 ]; then
  list_sub=1
  if [ "$rc" -eq 1 ] && printf '%s\n' "$head_roots" | awk -v r="${sub%%/*}" '$0 == r { found = 1 } END { exit !found }'; then
    list_sub=0
  fi
fi
roots_said() {  # $1 = a list of roots, one a line; $2 = the folder they are in -> "a, b"
  printf '%s\n' "$1" | awk -v pre="$2" 'NF { printf "%s%s%s", (n++ ? ", " : ""), pre, $0 }'
}

# The refusal may claim only what it measured (L11).
{
  base_label="$(git rev-parse --short "$mb" 2>/dev/null)"
  [ -n "$base" ] && base_label="$base_label (the merge base with $base)"
  [ "$from" != "$mb" ] && base_label="$base_label with the default branch it merges in"
  if [ "$from_worktree" -eq 1 ]; then
    echo "PUSH BLOCKED: the commit this command is about to make would add duplicated code"
    echo "that the base did not have."
  else
    echo "PUSH BLOCKED: this push adds duplicated code that the base did not have."
  fi
  echo "CLAUDE.md asks for one implementation from the start (Consolidate from the start,"
  echo "L613); this is the check behind that rule."
  echo ""
  if [ "$rc" -eq 1 ]; then
    echo "Compared against $base_label, in $(roots_said "$head_roots" ""):"
    printf '%s\n' "$body"
    echo ""
  fi
  if [ "$list_sub" -eq 1 ]; then
    echo "Compared against $base_label, in $(roots_said "$sub_roots" "$sub"), the source roots of the"
    echo "folder this push was typed in (each path below is written from $sub):"
    printf '%s\n' "$sub_body"
    echo ""
  fi
  if [ "$rc" -eq 3 ]; then
    echo "The source roots at the top of the repository were not compared: $unread."
    echo ""
  elif [ "$sub_rc" -eq 3 ]; then
    echo "The source roots in $sub were not compared: $sub_unread."
    echo ""
  fi
  if [ -n "$typed_note" ]; then
    echo "${typed_note# }"
    echo ""
  fi
  if [ -n "$all_marks" ]; then
    echo "Generated sections (claude-config#3187):"
    printf '%s\n' "$all_marks"
    echo ""
  fi
  if [ -n "$merge_unsplit" ]; then
    echo "These commits merge the default branch in, and what that merge brought could not be"
    echo "set apart, so a copy above may already be on the default branch rather than this"
    echo "branch's own: $merge_unsplit."
    echo ""
  fi
  if [ "$pending_widened" -eq 1 ]; then
    echo "The git add in this command could not be read, so the whole working tree was"
    echo "read, and a line above may belong to a file this commit will not carry. To judge"
    echo "the commits only, run the commit and the push as two separate commands: a push"
    echo "on its own judges the commits only."
    echo ""
  elif [ "$from_worktree" -eq 1 ]; then
    echo "Read from what the commit will carry, because this command commits before it"
    echo "pushes and nothing is in history yet: the index, plus what its git add names."
    echo ""
  fi
  echo "Move the copied code into one shared function, component or constant and call it"
  echo "from every site, then push again. Duplication that was already there does not block"
  echo "a push; only what this push adds does."
  echo "OVERRIDE: if this is a false positive (a copy that genuinely cannot share code),"
  echo "re-run with:"
  echo "    SKIP_DUPLICATION_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical"
  echo "language, WHY skipping is legitimate here, so they can judge whether it"
  echo "makes sense. Never override silently."
} >&2
exit 2
}
gb_supervise compare_push out_of_time
