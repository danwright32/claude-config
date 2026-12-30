#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# check-deferrals.sh
# Claude Code PreToolUse(Bash) hook.
#
# Refuse a `git push` whose ADDED lines write a deferral down with no issue number beside it
# (claude-config#430). Two of the ten confirmed findings in the 2026-09-18 Slate review were
# already known and written in the tree: the content security policy deferred in a code comment
# ("a full content CSP is a separate effort", src/lib/security-headers.ts) and a gap named in
# docs/pii.md. Neither had an issue, so no picker offered them, no milestone held them and nothing
# scheduled them (slate#2564, slate#2565). L65 says a deliberately temporary state needs its issue
# filed in the same change; this is the enforcement.
#
# THE RULE lives in ONE detector, lib/deferrals.py, shared with deferral-edit-check.sh, which asks
# the same question of every Edit and Write the moment it happens. This hook is the backstop for
# a deferral that slipped past the edit hook (a heredoc, a python one liner, a file written by a
# tool). The phrase list is lib/deferral-phrases.txt, one line per phrase with a reason.
#
# A finding is a line in a COMMENT (or any line of a markdown or text file) that carries one of the
# phrases and has no `#NNNN` or GitHub issue URL on the line or within two lines either side. The
# remedy is to file the issue and put its number beside the line, which the issue gate makes cheap.
#
# MEASURED before it was turned on (L147, L172), on 2026-09-18, against the whole of Slate's main
# checkout (src/, scripts/, docs/, AGENTS.md, CLAUDE.md: 1,681 files, every comment and every doc
# line, the two lines either side rule applied). With the sixteen phrases the issue proposed:
#
#   later 362, deferred 41, not yet 32, eventually 25, for now 7, follow-up 4,
#   separate effort 3, follow up 2, XXX 1; TODO, FIXME, defer this, future work, someday,
#   when we have time, punt: 0 each (Slate holds no TODO or FIXME at all).
#
# DROPPED, because they fired on true sentences rather than deferrals:
#   later        362 hits, every sampled one a statement about time ("a later statement", "nine
#                days later", "a variant added later is covered by construction"); at most two of
#                the 362 ("a later pass") were deferrals.
#   not yet      32 hits, all describing state ("not yet stale", "callers not yet migrated").
#   eventually   25 hits, "eventually consistent" and "what eventually notices is the alarm".
#   XXX          1 hit, the `BOOKING_API_KEY=xxx` placeholder in a usage comment.
#   deferred     41 hits, 33 of them Slate's own term for `after()` work ("deferred send",
#                "deferred job", `deferred=0`). NARROWED to "deferred to", "deferred until" and
#                "deferred pending", which is how the genuine ones were worded ("deferred to
#                Task 6", "deferred pending a 200 agent soak") and which keep 5 of the 8.
#
# KEPT, with the final list: 21 findings on the whole tree, 13 of them genuine deferrals, 8 noise
# (the noise: "a follow-up commit", "a follow-up PR", "THE FOLLOW UP SENTENCE" in alert copy, "the
# rest deferred to next tick", and two grammatical accidents of "for now": "no builder for now
# throws", "the state the action asked for now"). The real case IS caught:
# src/lib/security-headers.ts:13 "content CSP is a separate effort", whose nearest issue number
# sits four lines away. The docs/pii.md sentence ("That is the single largest gap in this map")
# is NOT detectable by phrase: it contains no deferral wording, and it has #1041 two lines below
# it anyway. Saying so here rather than stretching the list to "gap", which is an ordinary word.
#
# A push judges only the lines it ADDS, so the whole tree rate above (21 in 1,681 files) is the
# ceiling, not the expectation; a typical push adds a handful of comment lines.
#
# Reads the COMMITTED range (merge-base to HEAD) and, when the same command commits before it
# pushes, the PENDING content that commit would carry: the index, plus what the `git add` names,
# plus every tracked change when the commit stages for itself with -a. Untracked files are read
# only when the add takes them, because an untracked file nobody staged cannot be pushed
# (claude-config#350). Removed lines are never judged and cannot clear a finding.
#
# Override: SKIP_DEFERRAL_CHECK=1 git push ...   one push only. Explain to Dan first, in plain
# language, why the line is not a deferral or why it genuinely cannot carry an issue yet; never
# skip silently.
#
# Fails OPEN on anything it cannot read (no repo, no detector file, no phrase list), and SAYS SO in
# one line, as a systemMessage (lib/hook-notice.sh, #1906), because a silent skip is
# indistinguishable from a pass (L98).
#
# ONE exception, and it is a refusal: python3 not being installed at all (claude-config#486). Every
# other skip above is a property of THIS push that the next one can differ on, and the line saying
# so is shown to the person. A missing interpreter is a property of the MACHINE, so it silences this
# gate on every push until it is installed. When this was decided the line saying so never arrived
# (it went to stderr, which Claude Code discards on exit 0); it would now, but a notice repeated on
# every push is one people learn to skip, so that one is still refused by name rather than skipped
# (L490).

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_parse_payload >/dev/null; } || {
  # A library this gate cannot load is not a push with nothing to check (claude-config#1900, L10):
  # with it missing nothing here can tell a push from any other command, so a command naming one
  # is refused, naming the file, and any other passes as it would have.
  payload="$(cat)"
  case "$payload" in *SKIP_DEFERRAL_CHECK=1*) exit 0 ;; esac
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  echo "BLOCKED: check-deferrals.sh could not load $HOOK_DIR/lib/push-scope.sh, which reads whether this command pushes and what it carries, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Reinstall the hooks with claude-sync pull. For this one command: SKIP_DEFERRAL_CHECK=1 <the same command>" >&2
  exit 2
}
DETECTOR="$HOOK_DIR/lib/deferrals.py"

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 30

# THE DETECTOR'S OWN READER, asked before anything is measured (claude-config#486, L490).
#
# lib/deferrals.py runs under python3, and with no python3 the capture below held the shell's own
# "command not found" and the hook took its skip path: a line on stderr and exit 0. Claude Code
# discards a PreToolUse hook's stderr on exit 0, so that line reached nobody and every push on
# such a machine went out unjudged, looking exactly like a clean one (L42, L98).
#
# Asked above the payload read, because python3 is also one of the two tools ps_parse_payload
# reads with: with neither jq nor python3 the parse below exits 0 first and this question would
# never be reached (L135, L667). Narrowed by a cheap substring on the raw payload, since nothing
# here can tell a push from an `ls` when the payload is unreadable (L36, L54), and the override is
# read the same way so the refusal is never a dead end (L109).
if ps_reader_missing python3; then
  case "$payload" in
    *SKIP_DEFERRAL_CHECK=1*) exit 0 ;;
    *push*)
      echo "PUSH BLOCKED: $(ps_detector_absent_why "python3 is not on PATH" \
        "check-deferrals.sh runs its detector, lib/deferrals.py, under it to find a line that puts work off with no issue number beside it, so with python3 absent nothing here reads the diff at all." \
        "python3")" >&2
      echo "OVERRIDE, this one push: SKIP_DEFERRAL_CHECK=1 <your original git push command>" >&2
      exit 2 ;;
  esac
  exit 0
fi

parsed="$(ps_parse_payload "$payload" segmented)" \
  || ps_unparsed_refuse "$payload" check-deferrals.sh SKIP_DEFERRAL_CHECK "a push" '*push*'
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

ps_is_git_push "$cmd" || exit 0

if ps_has_override "$cmd" SKIP_DEFERRAL_CHECK; then
  exit 0
fi

# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Allows the push and says so in a systemMessage: Claude Code discards a PreToolUse hook's stderr on
# exit 0, so a skip said only there reached nobody (#1906).
skip() {  # $1 = what could not be measured
  hook_allow_notice "check-deferrals: skipped, $1"
}

[ -f "$DETECTOR" ] || skip "the detector lib/deferrals.py is not beside this hook, so nothing was judged."

repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || skip "no git work tree was named by the command or the session directory, so nothing was judged."
[ -n "$repo_dir" ] || skip "no git work tree was named by the command or the session directory, so nothing was judged."
cd "$repo_dir" 2>/dev/null || skip "could not enter $repo_dir, so nothing was judged."
# A pathspec is read relative to the folder git runs in, so the diffs below are taken from the top
# of the repository, or a push typed from a subfolder is judged on that folder alone
# (claude-config#4050). The folder the command runs in is kept for the one reading written
# relative to it: the paths its git add names.
run_dir="$PWD"
top="$(git rev-parse --show-toplevel 2>/dev/null)"
[ -n "$top" ] || skip "the top of the repository holding $repo_dir could not be found, so nothing was judged."
cd "$top" 2>/dev/null || skip "could not enter $top, so nothing was judged."

base="$(ps_base_ref || true)"
commit_in_chain=0
ps_commit_in_chain "$cmd" && commit_in_chain=1
# Where the committed range starts, from the shared contract (claude-config#441). A command that
# commits before it pushes has its own entry point: the pending commit is the change, so on a branch
# already level with its upstream the range starts at HEAD, where the plain push answer (HEAD~1)
# blamed this push for the last commit already on the remote.
if [ "$commit_in_chain" -eq 1 ]; then
  mb="$(ps_pending_base "$base")"
else
  mb="$(ps_merge_base "$base")"
fi

# Two lines of context is what the detector's window needs; three is git's default and is kept.
CTX=(-U3)
EXCLUDES=(':(exclude)*.lock' ':(exclude)*-lock.json' ':(exclude)*.snap'
  ':(exclude)*.min.js' ':(exclude)*.min.css' ':(exclude)*.svg'
  ':(exclude)*.png' ':(exclude)*.jpg' ':(exclude)*.jpeg' ':(exclude)*.gif'
  ':(exclude)*.pdf' ':(exclude)*.woff' ':(exclude)*.woff2')

# No merge base (one commit, nothing upstream) means no COMMITTED range to read; the pending
# reading below still runs, because a first commit made by the same command is exactly what
# such a repository pushes. The skip for having read nothing at all is decided after both.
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
reading_refusal() {
  echo "PUSH BLOCKED: check-deferrals.sh could not read $1, so the commits this push carries were not judged for a deferral written down with no issue number, and a push it cannot judge is not let through as clean." >&2
  echo "Nothing here is a finding about your change. What git said, if anything, is above. Push again, or, for this one push: SKIP_DEFERRAL_CHECK=1 <your original git push command>" >&2
  exit 2
}
committed_diff=""
if [ -n "$from" ]; then
  { . "$HOOK_DIR/lib/push-git.sh" 2>/dev/null && declare -F pg_open >/dev/null; } \
    || reading_refusal "$HOOK_DIR/lib/push-git.sh, the one reader of commits the push gates share (restore it with claude-sync pull)"
  pg_open "$top" || reading_refusal "the repository at $top"
  reading="$PG_DIR"
  trap 'pg_close "$reading"' EXIT
  head_id="$(pg_commit "$reading" HEAD)" || reading_refusal "which commit HEAD names in $top"
  committed_diff="$(pg_diff "$reading" "$from" "$head_id" "${CTX[@]}" -- . "${EXCLUDES[@]}")" \
    || reading_refusal "what the commits from $from to HEAD change"
fi

# The PENDING content, when this command commits before it pushes. What the commit would ACTUALLY
# carry: the index, plus what the `git add` in this chain names, plus every tracked change when
# the commit stages for itself with -a. Never the whole working tree, which held another
# session's untracked documents the day check-style-guide.sh read it (claude-config#350).
pending_diff=""
scope_unknown=0
untracked_block() {  # $1 = an untracked path; a real unified diff against nothing
  [ -f "$1" ] || return 0
  case "$1" in
    *.lock|*-lock.json|*.snap|*.min.js|*.min.css|*.svg|*.png|*.jpg|*.jpeg|*.gif|*.pdf|*.woff|*.woff2) return 0 ;;
  esac
  # awk rather than head, so the producer is read to its end: a consumer that leaves early kills
  # the producer under pipefail and the pipeline reads as failed (L183).
  git diff --no-index "${CTX[@]}" /dev/null "$1" 2>/dev/null | awk 'NR <= 4000'
  printf '\n'
}
if [ "$commit_in_chain" -eq 1 ]; then
  pending_diff="$(git diff --cached "${CTX[@]}" -- . "${EXCLUDES[@]}" 2>/dev/null)"
  # What the commit will take beyond the index, from the one reader every push hook shares
  # (claude-config#442, #457). This hook turned the add's scope into files itself, and so did two
  # others, each its own way; one of them read the whole working tree (L370, L613).
  pending_list="$(ps_pending_files_in "$run_dir" "$cmd")"
  # WIDENED: the add could not be read (or names a path that is not there), so the list is the
  # whole working tree, and the refusal says so (L98, L11). Its first line is always a verdict, so
  # an empty answer is a reading that did not happen.
  [ -n "$pending_list" ] || skip "what the commit will carry could not be read from $run_dir, so nothing was judged."
  [ "${pending_list%%$'\n'*}" = "WIDENED" ] && scope_unknown=1
  loop_input="$(printf '%s\n' "$pending_list" | tail -n +2)" || true
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if git -C "$top" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      pending_diff="${pending_diff}
$(git -C "$top" diff "${CTX[@]}" HEAD -- "$f" "${EXCLUDES[@]}" 2>/dev/null || git -C "$top" diff "${CTX[@]}" -- "$f" "${EXCLUDES[@]}" 2>/dev/null)"
    else
      pending_diff="${pending_diff}
$(cd "$top" && untracked_block "$f")"
    fi
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
fi

if [ -z "$committed_diff$pending_diff" ]; then
  # Nothing added is an ordinary allowed push. Having had NOTHING to read is a skip, and is said.
  if [ -z "$mb" ] && [ "$commit_in_chain" -eq 0 ]; then
    skip "no commit to compare this push against (a repository with one commit and no upstream), so nothing was judged."
  fi
  exit 0
fi

# The detector's stdout is its findings and its stderr is its refusal, and it never writes both,
# so one capture holds whichever it produced and the exit code says which (L184).
scan() {  # $1 = diff text; prints one finding per line, or the detector's own refusal
  printf '%s\n' "$1" | python3 "$DETECTOR" --diff 2>&1
}
committed_findings="$(scan "$committed_diff")"; rc=$?
if [ "$rc" -ne 0 ]; then
  err="${committed_findings%%$'\n'*}"
  skip "the detector could not run (${err:-exit $rc}), so nothing was judged."
fi
pending_findings=""
if [ -n "$pending_diff" ]; then
  pending_findings="$(scan "$pending_diff")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    err="${pending_findings%%$'\n'*}"
    skip "the detector could not run (${err:-exit $rc}), so nothing was judged."
  fi
fi

[ -n "$committed_findings$pending_findings" ] || exit 0

{
  echo "PUSH BLOCKED: a deferral is written down with no issue number beside it."
  echo ""
  echo "A comment or a doc line that puts work off (\"for now\", \"separate effort\", \"TODO\","
  echo "\"follow up\", \"deferred to\") needs the issue that will pick it up, as #NNNN on that"
  echo "line or within two lines of it. Without one, nothing schedules the work: no picker"
  echo "offers it and no milestone holds it (the 2026-09-18 Slate review found two such lines)."
  if [ -n "$committed_findings" ]; then
    echo ""
    echo "In the commits being pushed:"
    printf '%s\n' "$committed_findings" | awk 'NR <= 25'
    if [ -n "$merge_unsplit" ]; then
      echo ""
      echo "These commits merge the default branch in, and what that merge brought could not be set"
      echo "apart, so a line above may already be on the default branch rather than this branch's"
      echo "own: $merge_unsplit."
    fi
  fi
  if [ -n "$pending_findings" ]; then
    echo ""
    echo "In content this command is about to commit (read from what it would stage):"
    printf '%s\n' "$pending_findings" | awk 'NR <= 25'
  fi
  if [ "$scope_unknown" -eq 1 ]; then
    echo ""
    echo "Which paths that commit would take could not be worked out from the command, so the"
    echo "whole working tree was read and a line above may belong to a file this commit will not"
    echo "carry. Run the commit and the push as two separate commands to find out."
  fi
  echo ""
  echo "To fix: file the issue (gh issue create, with its milestone, priority and category) and"
  echo "put its number beside the line, for example \"... is a separate effort (#1234).\" If the"
  echo "line is not a deferral, reword it so it does not read as one."
  echo "OVERRIDE, one push only: SKIP_DEFERRAL_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical language, WHY"
  echo "skipping is legitimate here, so they can judge whether it makes sense. Never override"
  echo "silently."
} >&2
exit 2
