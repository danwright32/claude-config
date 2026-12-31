#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# check-style-guide.sh
# Claude Code PreToolUse(Bash) hook.
#
# Goal: block a `git push` that introduces an em dash (—), en dash (–), or an
# emoji character on a NEW line, matching the global Writing Style rule. Built
# 2026-07-06 after a cross-project issue audit showed these written rules were
# violated repeatedly (PET issues #542, #179, #178, #176, #146) even after
# being stated in CLAUDE.md -- prose alone wasn't catching it, so this is a
# fast, no-model grep-based backstop for the two unambiguous violations.
#
# Deliberately does NOT try to detect "hyphen used as a sentence connector" --
# that requires natural-language judgment (a hyphen inside "self-aware" is
# fine, one used to join clauses is not) and a regex would false-positive on
# ordinary compound words constantly. Em dash / en dash / emoji are
# unambiguous unicode characters that never appear by accident in normal
# writing or code, so those are the two checks worth automating.
#
# Text that must name one of the characters (a test, a regex, docs describing the
# rule itself) writes it as an escape, so the file holds no literal one, and the
# refusal says so first (claude-config#3082). Override, as the last resort for a
# genuine false positive only: SKIP_STYLE_CHECK=1 git push ... Explain why to the
# user first, same as the test gate; never skip silently.

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_parse_payload >/dev/null; } || {
  # A library this gate cannot load is not a push with nothing to check (claude-config#1900, L10):
  # with it missing nothing here can tell a push from any other command, so a command naming one
  # is refused, naming the file, and any other passes as it would have.
  payload="$(cat)"
  case "$payload" in *SKIP_STYLE_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: check-style-guide.sh could not load $HOOK_DIR/lib/push-scope.sh, which reads whether this command pushes and what it carries, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Reinstall the hooks with claude-sync pull. For this one command: SKIP_STYLE_CHECK=1 <the same command>" >&2
  exit 2
}

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 30

# THE DETECTOR'S OWN READER, asked before anything is measured (claude-config#486, L490).
#
# The scan far below is python3 and nothing here asked whether python3 was installed. Without it
# the scan returned an empty string, both readings came back with no findings, and this gate exited
# 0: on such a machine EVERY push read as style clean, with nothing said. A detector that cannot
# run finds nothing, and finding nothing is exactly what a clean run looks like (L42, L98).
#
# Asked here, above the payload read, rather than beside the scan: python3 is also one of the two
# tools ps_parse_payload reads the payload with, so on a machine with neither jq nor python3 the
# parse below exits 0 first and the question would never be reached (L135, L667).
#
# Nothing here can tell a push from an `ls` when the payload is unreadable, so what is refused is
# narrowed by a cheap substring on the raw payload: a command with no "push" anywhere in it cannot
# be one. Refusing every Bash command would be a gate nobody keeps (L36, L54). The override is read
# the same way, so the refusal is never a dead end (L109).
if ps_reader_missing python3; then
  case "$payload" in
    *SKIP_STYLE_CHECK=1*) exit 0 ;;
    *push*)
      echo "PUSH BLOCKED: $(ps_detector_absent_why "python3 is not on PATH" \
        "check-style-guide.sh scans the lines this push adds for an em dash, an en dash or an emoji with it, so with python3 absent nothing here reads the diff at all." \
        "python3")" >&2
      echo "OVERRIDE, this one command: SKIP_STYLE_CHECK=1 <your original git push command>" >&2
      exit 2 ;;
  esac
  exit 0
fi

parsed="$(ps_parse_payload "$payload" segmented)" \
  || ps_unparsed_refuse "$payload" check-style-guide.sh SKIP_STYLE_CHECK "a push" '*push*'
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

# Push detection is shared with the other push hooks. The local version this
# replaced could not see `git -C <repo> push` at all (the repo path matched
# neither a flag nor an assignment), so those pushes were never style checked.

ps_is_git_push "$cmd" || exit 0

if ps_has_override "$cmd" SKIP_STYLE_CHECK; then
  exit 0
fi

reading_refusal() {
  echo "PUSH BLOCKED: check-style-guide.sh could not read $1, so the commits this push carries were not judged for an em dash, en dash or emoji, and a push it cannot judge is not let through as clean." >&2
  echo "Nothing here is a finding about your change. What git said, if anything, is above. Push again, or, for this one command: SKIP_STYLE_CHECK=1 <your original git push command>" >&2
  exit 2
}
# shellcheck source=lib/push-git.sh
{ . "$HOOK_DIR/lib/push-git.sh" 2>/dev/null && declare -F pg_open >/dev/null; } \
  || reading_refusal "$HOOK_DIR/lib/push-git.sh, the one reader of commits the push gates share (restore it with claude-sync pull)"

# The rule is a file now (lib/style-scan.py, claude-config#609), so it can go missing, and a scanner
# that is absent or crashes finds nothing, which is exactly what a clean push looks like (L490). So
# its presence is asked here, by name, before anything is read. The override above still clears it.
SCANNER="$HOOK_DIR/lib/style-scan.py"
scanner_refusal() {  # $1 = what is wrong
  echo "PUSH BLOCKED: $1, so check-style-guide.sh cannot judge this push for an em dash, en dash or emoji, and a push it cannot judge is not let through as clean." >&2
  echo "Restore it from the shared config (claude-sync pull), or, for this one command: SKIP_STYLE_CHECK=1 <your original git push command>" >&2
  exit 2
}
[ -r "$SCANNER" ] || scanner_refusal "the style scanner $SCANNER is missing"

# The repo is resolved from the COMMAND first and the payload cwd second. The cwd
# is the SESSION's directory, so a session rooted outside the project reaches it
# as `cd <repo> && git push`, and reading the cwd alone let every one of those
# pushes past this check with no style scan at all, looking exactly like a push
# it had cleared. Shared with the other push hooks so the three cannot drift.
repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0
# A pathspec is read relative to the folder git runs in, and the paths a push never scans are
# written from the top of the repository, so the diffs below are taken from the top: read in a
# subfolder they cut the scan to that folder (claude-config#4050). The folder the command runs in
# is kept for the one reading written relative to it: the paths its git add names.
run_dir="$PWD"
top_refusal() {  # $1 = what is wrong
  echo "PUSH BLOCKED: $1, so check-style-guide.sh read nothing this push carries and cannot judge it for an em dash, en dash or emoji, and a push it cannot judge is not let through as clean." >&2
  echo "Run the push from inside the repository's work tree, or, for this one command: SKIP_STYLE_CHECK=1 <your original git push command>" >&2
  exit 2
}
top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
[ -n "$top" ] || top_refusal "git could not name the top of the repository holding $run_dir"
cd "$top" 2>/dev/null || top_refusal "check-style-guide.sh could not enter $top, the top of the repository holding $run_dir"

# The ref to judge against comes from the shared helper, not from a copy here (claude-config#339).
# A second push gate needed the same answer, and two copies of "what is this push being compared
# with" drift invisibly: a wrong base scopes a gate to the wrong diff while still reporting a clean
# run (L70, L613).
base="$(ps_base_ref || true)"

commit_in_chain=0
ps_commit_in_chain "$cmd" && commit_in_chain=1

# Where the committed range starts is the shared contract too (claude-config#441). This hook kept
# its own copy, which read a merge base at HEAD as an empty range: on a push with no upstream the
# base is the local main, which IS the branch being pushed, so the commit carrying the character was
# never read and the push passed. A command that commits first has its own entry point, because
# there the pending commit is the change and the last pushed commit is not this push's to answer for.
if [ "$commit_in_chain" -eq 1 ]; then
  mb="$(ps_pending_base "$base")"
else
  mb="$(ps_merge_base "$base")"
fi

# What a push never scans is part of the rule, so it is read from the scanner rather than kept as a
# second list here (claude-config#609): the mod honours the same paths.
EXCLUDES=()
excl="$(python3 "$SCANNER" --excludes)" || scanner_refusal "the style scanner $SCANNER could not list the paths a push never scans (its excluded paths)"
while IFS= read -r pat; do
  [ -n "$pat" ] && EXCLUDES+=(":(exclude)$pat")
done <<< "$excl"

BINARY_TYPES=(ttf otf ttc woff woff2 eot webp ico icns bmp tif tiff avif heic zip gz tgz bz2 xz 7z jar mp3 mp4 m4a mov wav ogg webm)
BINARY_ASSETS=()
binary_assets() {
  local added deleted name ending type
  while IFS=$'\t' read -r added deleted name; do
    [ "$added" = "-" ] && [ "$deleted" = "-" ] || continue
    case "$name" in '"'*) continue ;; *.*) ;; *) continue ;; esac
    ending="$(printf '%s' "${name##*.}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
    for type in "${BINARY_TYPES[@]}"; do
      if [ "$ending" = "$type" ]; then BINARY_ASSETS+=(":(exclude,literal)$name"); break; fi
    done
  done <<< "$1"
}

# A whole file, in the shape the detector reads, for a file git has never seen.
new_file_block() {  # $1 = path, one the scanner has already said is not excluded
  [ -f "$1" ] || return 0
  printf '\n--- NEW FILE: %s ---\n' "$1"
  sed 's/^/+/' "$1" 2>/dev/null | head -c 20000
}

# The COMMITTED content this push would carry. This is the whole reading for a push
# run on its own, which is the ordinary case and the one the gate exists for.
#
# A line is this push's only when the branch itself adds it (claude-config#3015). After a branch
# pushed once merges main in, the range from its upstream holds every line main gained since, and
# this gate refused branches for lines already on main that they never wrote and must not edit. So
# what that merge brought in is set apart by the shared answer the other push gates read
# (ps_merged_apart); a line the conflict resolution adds is still the branch's and still judged.
# When it cannot be set apart the whole range is judged as before, and the refusal says why.
from="$mb"
merge_unsplit=""
if [ -n "$mb" ]; then
  apart="$(ps_merged_apart "$mb")"
  case "$apart" in
    "apart "*) apart="${apart#apart }"; from="${apart%% *}" ;;
    "whole "*) merge_unsplit="${apart#whole }" ;;
  esac
fi
committed_diff=""
if [ -n "$from" ]; then
  pg_open "$top" || reading_refusal "the repository at $top"
  reading="$PG_DIR"
  trap 'pg_close "$reading"' EXIT
  head_id="$(pg_commit "$reading" HEAD)" || reading_refusal "which commit HEAD names in $top"
  binary_stat="$(pg_ask "$reading" -c core.quotePath=false diff --no-renames --numstat "$from" "$head_id" -- . "${EXCLUDES[@]}")" \
    || reading_refusal "which of the files the commits from $from to HEAD change are binary"
  binary_assets "$binary_stat"
  committed_diff="$(pg_without_nulls pg_diff "$reading" "$from" "$head_id" -- . "${EXCLUDES[@]}" ${BINARY_ASSETS[@]+"${BINARY_ASSETS[@]}"})" \
    || reading_refusal "what the commits from $from to HEAD change"
fi

# The PENDING content, when this command commits before it pushes.
#
# It used to be the WHOLE working tree, every modified file and every untracked file
# alike, whether or not the commit was going to take them. On 2026-09-10 that blocked a
# push in the Slate checkout naming two untracked planning documents belonging to a
# different session, neither staged, tracked nor going anywhere; the same push run on
# its own immediately afterwards passed (claude-config#350).
#
# An untracked file nobody staged cannot be pushed, so it can never introduce anything,
# and neither can a tracked file modified but not named in the add. The incident showed
# only the first of those; both are the same fault (L30).
#
# So this reads what the commit would ACTUALLY carry: whatever is already in the index,
# plus what the `git add` in this chain names, plus everything tracked when the commit
# stages for itself with -a. Nothing else.
pending_diff=""
scope_unknown=0
if [ "$commit_in_chain" -eq 1 ]; then
  pending_diff="$(git -c core.quotePath=false diff --cached -- . "${EXCLUDES[@]}" 2>/dev/null)"

  # What the commit will take beyond the index, from the one reader every push hook shares
  # (claude-config#442, #457). This hook turned the add's scope into files itself, and so did two
  # others, each its own way; one of them read the whole working tree (L613).
  pending_list="$(ps_pending_files_in "$run_dir" "$cmd")"
  # Its first line is always a verdict, so an empty answer is a reading that did not happen: the
  # folder could not be entered. Taken for a commit that carries nothing beyond the index, it let
  # the push through unjudged.
  [ -n "$pending_list" ] || {
    echo "PUSH BLOCKED: check-style-guide.sh could not go back to $run_dir, the folder this command was typed in, so the files its git add names were not read and what the commit carries was not judged for an em dash, en dash or emoji. A push it cannot judge is not let through as clean." >&2
    echo "Nothing here is a finding about your change. Run the command again from a folder that still exists, or, for this one command: SKIP_STYLE_CHECK=1 <your original git push command>" >&2
    exit 2
  }
  # WIDENED: the add could not be read (or names a path that is not there), so the list is the
  # whole working tree, and the refusal says so (L98, L11).
  [ "${pending_list%%$'\n'*}" = "WIDENED" ] && scope_unknown=1
  loop_input="$(printf '%s\n' "$pending_list" | tail -n +2)" || true
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if git -C "$top" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      pending_diff="${pending_diff}
$(git -C "$top" -c core.quotePath=false diff HEAD -- "$f" "${EXCLUDES[@]}" 2>/dev/null || git -C "$top" -c core.quotePath=false diff -- "$f" "${EXCLUDES[@]}" 2>/dev/null)"
    else
      # Asked here, outside the subshell below, so a scanner that cannot answer stops the push:
      # 0 excluded, 1 not, anything else a scanner that failed (lessons review of #609).
      (cd "$top" && python3 "$SCANNER" --excluded "$f"); ex=$?
      case "$ex" in
        0) continue ;;
        1) ;;
        *) scanner_refusal "the style scanner $SCANNER failed while judging whether $f is a path a push never scans" ;;
      esac
      pending_diff="${pending_diff}$(cd "$top" && new_file_block "$f")"
    fi
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
fi

[ -n "$committed_diff$pending_diff" ] || exit 0

# The detector is lib/style-scan.py, the ONE definition of the Writing Style character rule, which
# the style-check mod runs too, so a write refused there and a push refused here are refused by the
# same code (claude-config#609, L370). test-check-style-guide.sh drives that script directly, and
# also asserts this file keeps no copy of the rule.
scan() {  # $1 = diff text ; prints one line per finding, and fails when the scanner did
  printf '%s' "$1" | python3 "$SCANNER"
}

committed_findings="$(scan "$committed_diff")" || scanner_refusal "the style scanner $SCANNER failed while reading the commits"
pending_findings="$(scan "$pending_diff")" || scanner_refusal "the style scanner $SCANNER failed while reading the pending commit"

[ -n "$committed_findings$pending_findings" ] || exit 0

# The refusal may claim only what it actually measured (L11).
#
# It used to say "this push introduces an em dash", always, including when the reading
# came from the working tree because the commit had not happened yet. A reader believes
# their own change is at fault and goes looking in the wrong place, and the only remedy
# offered was the override, which is the one habit this gate cannot afford
# (claude-config#350).
{
  if [ -n "$committed_findings" ]; then
    echo "PUSH BLOCKED: this push introduces an em dash, en dash, or emoji character,"
    echo "which the Writing Style rule in CLAUDE.md forbids."
    echo ""
    echo "In the commits being pushed:"
    printf '%s\n' "$committed_findings"
    if [ -n "$merge_unsplit" ]; then
      echo ""
      echo "These commits merge the default branch in, and what that merge brought could not be"
      echo "set apart, so a line above may already be on the default branch rather than this"
      echo "branch's own: $merge_unsplit."
    fi
  fi

  if [ -n "$pending_findings" ]; then
    [ -n "$committed_findings" ] && echo ""
    if [ -z "$committed_findings" ]; then
      echo "PUSH BLOCKED: the commit this command is about to make would introduce an"
      echo "em dash, en dash, or emoji character, which the Writing Style rule in"
      echo "CLAUDE.md forbids."
      echo ""
    fi
    echo "In content that has not been committed yet, read from what this command is"
    echo "about to stage and commit:"
    printf '%s\n' "$pending_findings"
  fi

  if [ "$scope_unknown" -eq 1 ]; then
    echo ""
    echo "Which paths that commit would take could not be worked out from the command,"
    echo "so the whole working tree was read and a line above may belong to a file this"
    echo "commit will not carry. To find out, run the commit and the push as"
    echo "two separate commands: a push on its own judges the commits only."
  fi

  echo ""
  echo "Fix the text (use a period, comma, colon, or parentheses instead of a dash;"
  echo "remove the emoji), then push again."
  echo "If the text must name the character itself (a test asserting copy holds"
  echo "none, a regex stripping one, a lint rule, a document about this rule),"
  echo "write it as an escape instead, so the file holds no literal character for"
  printf '%s\n' 'this gate to catch: \u2014 for the em dash, \u2013 for the en dash,'
  printf '%s\n' '\u{1F600} for an emoji. Do not skip this check to name the character.'
  echo "LAST RESORT, only for a genuine false positive that no rewording or escape"
  echo "can fix, re-run with:"
  echo "    SKIP_STYLE_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical"
  echo "language, WHY skipping is legitimate here, so they can judge whether it"
  echo "makes sense. Never override silently."
} >&2
exit 2
