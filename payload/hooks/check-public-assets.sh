#!/usr/bin/env bash
#
# check-public-assets.sh
# Claude Code PreToolUse(Bash) hook.
#
# Goal: block a `git push` that leaves a served asset nothing references, or that adds or changes a
# raster image over the size cap (claude-config#429). L29 (dead code is worse than deleted code) had
# no check for assets: the dev team review of Slate (Denys Botsiun, 2026-09-18, slate#2561)
# found three logo SVGs nobody referenced and a 594 KB JPEG for one hero image, and nothing in any
# project measured either.
#
# The detector is lib/public-assets.py; this file only works out WHICH push and WHICH range, and
# turns the detector's answer into a refusal or a line. The rules, the exclusions and every
# measurement behind them are in that file's docstring. In short:
#
#   - Fires in every repo, on every push, and works out the repo's shape itself: `public/`,
#     `static/` or `assets/` at the root. No opt in file, nothing to remember to run.
#   - Compares the pushed tree (HEAD) with its merge-base (or, when the branch merges the default
#     branch in, the tree of that merge-base with the default branch merged into it, #3054), not a
#     stored baseline, so a push fails only on what IT did: adding an unreferenced asset, removing the last reference to one, or
#     adding or changing an image over the cap. A repo's existing dead assets are counted in the
#     summary and left alone.
#   - Cap: 250 KB (decimal), measured on Slate main 2026-09-18. The two rasters under `public/`
#     are 14 KB and 594 KB, so the cap sits in the gap between an icon and the review's finding
#     with room either side; the 186 tracked rasters elsewhere in the tree (review screenshots up
#     to 1.9 MB under `.claude/`, a 1.2 MB icon master) are not served and are out of scope.
#   - `.claude/` never counts as a reference. Measured: with it counted, the detector finds none of
#     the three SVGs, because the brand redesign planning docs name every one of them.
#   - Runtime on Slate main (2,204 tracked files): about 1.5 s wall, 0.4 s of it python.
#
# Allowlist: `.claude/hygiene-allow.txt` in the repo, one path or glob per line, a reason after a
# `#` (required). For an asset only loaded from outside the repo (a widget a partner page embeds, a
# file fetched by name) or an image that genuinely has to be that large.
#
# A chained `git commit && git push` is judged on the commits that exist when the hook runs, so an
# asset added by THAT commit is judged on the next push. A push on its own is the ordinary case.
#
# Outcomes (L11, L98):
#   clean          exit 0, the summary line as a JSON systemMessage (lib/hook-notice.sh, #1906).
#   nothing to judge (no asset directory)
#                  exit 0, ONE line saying so, as a systemMessage too. Neither stderr nor plain
#                  stdout reaches the person on exit 0: the hooks documentation says Claude Code
#                  discards a hook's stderr then, and sends a PreToolUse hook's plain stdout to the
#                  debug log, never the transcript (this header used to say the transcript kept it).
#   could not measure
#                  exit 0 with one line as a JSON systemMessage, which the person is shown
#                  (lib/hook-notice.sh, #1912), the same shape require-tests-before-push.sh uses. It
#                  was exit 1, the non-blocking error, until "onFailure": "block" made exit 1 a
#                  refusal. Reserved for a detector that wanted to decide and could not.
#   lib/two-base-readings.sh could not be loaded whole
#                  exit 2 on a push, naming the file: the push would be judged under one reading
#                  of its base alone (claude-config#3906). Any other command passes.
#   findings       exit 2, the refusal on stderr, naming each file and what to do.
#
# Override: SKIP_ASSET_CHECK=1 git push ...  Explain to the user first, never skip silently.

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# The detector, replaceable from the environment so the test can drive the arms below that a real
# repository cannot reach (a detector that could not measure, a detector that crashed).
SCANNER="${PUBLIC_ASSETS_SCANNER:-$HOOK_DIR/lib/public-assets.py}"

# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
did_not_run() {
  hook_allow_notice "ASSET CHECK DID NOT RUN ($1). Push allowed ungated."
}

# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null || did_not_run "shared push-scope library missing"
# shellcheck source=lib/two-base-readings.sh
{ . "$HOOK_DIR/lib/two-base-readings.sh" 2>/dev/null && declare -F ps_two_readings_whole >/dev/null; } || {
  # This one library refuses where the one above allows: without it a push whose base reads two
  # ways would be judged under one reading alone, with nothing said. A push is refused, naming
  # the file, unless the command carries the override, and any other command passes. A command
  # of one line with no backslash and no heredoc opener has one reading, and ps_is_git_push is
  # asked of it as it is with the file whole. Any other command may have a reading that only
  # the one ps_both_readings call judges, which stands below this block, so its text decides,
  # read across each backslash and line break: holding the word push, it is refused. Where
  # there is no command to ask (a payload that does not parse, or a lib/push-scope.sh that
  # loaded without what asks), the text of the whole call decides, the override with it.
  payload="$(cat)"
  cmd=""
  if declare -F ps_clean_payload ps_parse_payload ps_is_git_push ps_has_override >/dev/null; then
    payload="$(ps_clean_payload "$payload")"
    cmd="$(ps_parse_payload "$payload" raw)" && cmd="${cmd%%$'\x1f'*}" || cmd=""
  fi
  case "$cmd" in
    '') case "$payload" in *SKIP_ASSET_CHECK=1*) exit 0 ;; *push*) ;; *) exit 0 ;; esac ;;
    *$'\n'*|*'\'*|*'<<'*) case "${cmd//\\$'\n'/}" in *push*) ;; *) exit 0 ;; esac ;;
    *) ps_is_git_push "$cmd" || exit 0 ;;
  esac
  [ -z "$cmd" ] || ! ps_has_override "$cmd" SKIP_ASSET_CHECK || exit 0
  echo "BLOCKED: check-public-assets.sh could not load $HOOK_DIR/lib/two-base-readings.sh, which judges a push under each reading of its base, so this command could not be checked. A library this gate cannot load is not a push with nothing to check. Put the file back by copying payload/hooks/lib/two-base-readings.sh over it from the clone claude-sync runs from (~/claude-config-sync). A claude-sync pull can leave it as it is, since it takes a file missing or changed on this Mac for an edit made here. For this one command: SKIP_ASSET_CHECK=1 <the same command>" >&2
  exit 2
}

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 90
# A payload nothing can parse is not a push with no assets (claude-config#1922): one whose raw text
# names a push is let through saying so, the way this gate lets through anything it could not measure.
parsed="$(ps_parse_payload "$payload" segmented)" || {
  case "$payload" in *push*) did_not_run "hook payload did not parse" ;; esac
  exit 0
}
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

ps_is_git_push "$cmd" || exit 0
if ps_has_override "$cmd" SKIP_ASSET_CHECK; then
  exit 0
fi

# The repo comes from the command first and the session cwd second, through the shared helper, so a
# `cd <repo> && git push` from a session rooted elsewhere is judged like any other push.
repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0

# Where the base of this push reads two ways, it is judged under each, in a full run of this hook
# per reading, and refused when either refuses (claude-config#3906). One run may take the seconds
# set here, where a single run is stopped too, and the registered limit holds two.
PS_BASE_RUN=30
ps_base_readings "$payload" 90

[ -f "$SCANNER" ] || did_not_run "detector $SCANNER missing"
command -v python3 >/dev/null 2>&1 || did_not_run "python3 not found"

base="$(ps_base_ref || true)"
mb="$(ps_merge_base "$base")"

# An asset is this push's only when the branch itself adds it (claude-config#3054). After a branch
# pushed once merges main in, its upstream lacks every asset main gained since, so this gate refused
# branches for files already on main that they never added. So the base is what merging that main
# commit into the start gives, the shared answer the other push gates read (ps_merged_apart,
# #3015), a tree id the detector takes as its base. When it cannot be set apart the start is the
# base as before, and the refusal says why.
from="$mb"
merge_unsplit=""
if [ -n "$mb" ]; then
  apart="$(ps_merged_apart "$mb")"
  case "$apart" in
    "apart "*) apart="${apart#apart }"; from="${apart%% *}" ;;
    "whole "*) merge_unsplit="${apart#whole }" ;;
  esac
fi

out="$(python3 "$SCANNER" --repo "$repo_dir" --head HEAD --base "$from" 2>&1)"
rc=$?

# A judged run always ends with the detector's "Checked ..." summary. Python exits 1 on an uncaught
# exception too, so exit 1 WITHOUT that line is a crash, not a set of findings, and is reported as
# not having run rather than turned into a refusal about something nobody measured (L11).
summary="$(printf '%s\n' "$out" | awk '/^Checked /{s = $0} END{print s}')"
last_line="$(printf '%s\n' "$out" | awk 'NF{s = $0} END{print s}')"

case "$rc" in
  0)
    hook_allow_notice "$out" ;;
  2)
    hook_allow_notice "ASSET CHECK SKIPPED: $out" ;;
  1)
    [ -n "$summary" ] || did_not_run "detector exited 1 without a summary: $last_line" ;;
  3)
    did_not_run "$(printf '%s\n' "$out" | awk 'NR == 1')" ;;
  *)
    did_not_run "detector exited $rc: $last_line" ;;
esac

# Say only what was measured: the headline is built from the kinds of finding actually present.
unref=0; oversize=0
while IFS= read -r line; do
  case "$line" in
    *"references it"*) unref=1 ;;
    *"over the "*" cap"*) oversize=1 ;;
  esac
done <<< "$out"
# Findings this hook cannot classify are not something it can write a refusal about.
[ "$unref" -eq 1 ] || [ "$oversize" -eq 1 ] || did_not_run "detector reported findings this hook could not read: $last_line"

{
  if [ "$unref" -eq 1 ] && [ "$oversize" -eq 1 ]; then
    echo "PUSH BLOCKED: this push leaves a served asset that nothing references, and carries an"
    echo "image over the size cap."
  elif [ "$unref" -eq 1 ]; then
    echo "PUSH BLOCKED: this push leaves a served asset that nothing in the repo references."
  else
    echo "PUSH BLOCKED: this push carries an image over the size cap."
  fi
  echo ""
  printf '%s\n' "$out"
  echo ""
  if [ -n "$merge_unsplit" ]; then
    echo "These commits merge the default branch in, and what that merge brought could not be"
    echo "set apart, so a file above may already be on the default branch rather than this"
    echo "branch's own: $merge_unsplit."
    echo ""
  fi
  echo "What to do:"
  if [ "$unref" -eq 1 ]; then
    echo "  - An asset nothing references: delete it, or reference it from the code that should load"
    echo "    it (by its served path, such as /brand/x.svg, or by its file name)."
  fi
  if [ "$oversize" -eq 1 ]; then
    echo "  - An image over the cap: re-encode it at the size it is displayed (WebP or AVIF) and"
    echo "    commit the smaller file."
  fi
  echo "  - An asset only loaded from outside this repo (a script a partner page embeds, a file"
  echo "    fetched by name), or an image that has to be this large: add a line to"
  echo "    .claude/hygiene-allow.txt in this repo, with the reason after a #, then push again:"
  echo "        public/widget.js  # loaded by partner landing pages, never referenced here"
  echo "OVERRIDE: if this is a false positive, re-run with:"
  echo "    SKIP_ASSET_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical"
  echo "language, WHY skipping is legitimate here, so they can judge whether it"
  echo "makes sense. Never override silently."
} >&2
exit 2
