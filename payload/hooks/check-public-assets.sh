#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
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
#   - A push typed in a folder below the root is read twice (claude-config#4050): those folders at
#     the root, and the same three names in the folder the push was typed in, where an app in a
#     subfolder keeps them. A finding in either refuses, and each is printed under the folder its
#     paths are written from.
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
# file fetched by name) or an image that genuinely has to be that large. The reading of the folder
# a push was typed in takes its allowlist from that folder's own `.claude/hygiene-allow.txt`, and
# the refusal names that file for a finding listed under the folder.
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
#   findings       exit 2, the refusal on stderr, naming each file and what to do.
#   lib/push-scope.sh missing, or in place and leaving a function this check calls undefined
#   (empty, or cut short)
#                  exit 2 for a command naming a push, naming the file, with no override: the
#                  check cannot then tell a push from any other command (#4117).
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

# Every function of lib/push-scope.sh this check calls. A library cut between two functions loads
# with no error and defines only those above the cut, so the load asks for each one, and
# test-gates-fail-closed.sh fails on a call this list lacks. ps_base_ref is the last function that
# library defines, so asking for it also covers, by where it sits, the helpers the others call.
PS_NEEDS=(ps_read_payload ps_both_readings ps_parse_payload ps_is_git_push ps_has_override ps_repo_dir ps_folder_from_top ps_base_ref ps_merge_base ps_merged_apart)
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F "${PS_NEEDS[@]}" >/dev/null; } || {
  # Unlike what this check could not measure, this library gone is not let through. Missing, or in
  # place and leaving a function this check calls undefined, it is not a push with nothing to
  # check (claude-config#4117): the check can then not tell a push from any other command, so a
  # command naming one is refused, naming the file, and any other passes. No override is read: the
  # raw text cannot say where in the command one stands.
  payload="$(cat)"
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  if [ ! -e "$HOOK_DIR/lib/push-scope.sh" ]; then
    echo "BLOCKED: check-public-assets.sh has no $HOOK_DIR/lib/push-scope.sh beside it. The file is missing, and this check reads whether a command pushes and what the push carries with it, so this command could not be checked for unreferenced or oversized assets. A library that is not there is not a push with nothing to check. Put the file back by copying payload/hooks/lib/push-scope.sh to that path from the clone claude-sync runs from (~/claude-config-sync), in a terminal of your own: from Claude, a command naming this file is refused as this one was." >&2
    exit 2
  fi
  lacks=""
  for needed in "${PS_NEEDS[@]}"; do declare -F "$needed" >/dev/null || lacks="$lacks $needed"; done
  # With every name defined the load itself ended in an error, which a cut below them all does.
  if [ -n "$lacks" ]; then why="loading that file did not define$lacks, which this check calls to read whether this command pushes and what the push carries"
  else why="loading that file ended in an error, so what it defines cannot be relied on to read whether this command pushes and what the push carries"; fi
  echo "BLOCKED: check-public-assets.sh has $HOOK_DIR/lib/push-scope.sh beside it, and $why. The file is empty, cut short or not the one this check reads with, so this command could not be checked for unreferenced or oversized assets. A library this check cannot rely on is not a push with nothing to check. Put the file back by copying payload/hooks/lib/push-scope.sh over it from the clone claude-sync runs from (~/claude-config-sync), in a terminal of your own: from Claude, a command naming this file is refused as this one was. A claude-sync pull can leave the file as it is, since it takes a file changed on this Mac for an edit made here." >&2
  exit 2
}

payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 30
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
# Everything stands at the top of the repository, and the folder the push runs in is kept by name.
# The detector reads the folder it is handed, so a push typed in a subfolder is judged twice: at
# the top, where an app at the top keeps public/, and in that folder, where an app that sits in a
# subfolder of its repository keeps its own (claude-config#4050).
run_dir="$PWD"
top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
[ -n "$top" ] || did_not_run "git could not name the top of the repository holding $run_dir"
cd "$top" 2>/dev/null || did_not_run "could not enter $top, the top of the repository holding $run_dir"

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

# One reading of one folder. Sets R_OUT, and R_KIND to clean, none (no asset folder there), findings,
# or unmeasured with R_WHY saying what failed.
#
# A judged run always ends with the detector's "Checked ..." summary. Python exits 1 on an uncaught
# exception too, so exit 1 WITHOUT that line is a crash, not a set of findings, and is reported as
# not having run rather than turned into a refusal about something nobody measured (L11).
read_folder(){  # $1 = the folder handed to the detector
  local rc summary last_line
  R_OUT="$(python3 "$SCANNER" --repo "$1" --head HEAD --base "$from" 2>&1)"; rc=$?
  R_WHY=""
  summary="$(printf '%s\n' "$R_OUT" | awk '/^Checked /{s = $0} END{print s}')"
  last_line="$(printf '%s\n' "$R_OUT" | awk 'NF{s = $0} END{print s}')"
  case "$rc" in
    0) R_KIND=clean ;;
    2) R_KIND=none ;;
    1) if [ -n "$summary" ]; then R_KIND=findings
       else R_KIND=unmeasured; R_WHY="detector exited 1 without a summary: $last_line"; fi ;;
    3) R_KIND=unmeasured; R_WHY="$(printf '%s\n' "$R_OUT" | awk 'NR == 1')" ;;
    *) R_KIND=unmeasured; R_WHY="detector exited $rc: $last_line" ;;
  esac
}

# The folder the push was typed in, as git names it from the top: empty at the top itself, where
# there is one folder and one reading.
sub="$(ps_folder_from_top "$run_dir")" || {
  # No name is also the answer for the top, so going on would judge the top alone and say nothing
  # about the folder the push was typed in.
  echo "PUSH BLOCKED: check-public-assets.sh could not go back to $run_dir, the folder this push was typed in, so public/, static/ and assets/ there were not judged. A push it cannot judge is not let through as clean." >&2
  echo "Nothing here is a finding about your change. Push again from a folder that still exists." >&2
  echo "OVERRIDE, this one push: SKIP_ASSET_CHECK=1 <your original git push command>" >&2
  exit 2
}
sub_findings=0
read_folder "$top"
if [ -z "$sub" ]; then
  case "$R_KIND" in
    clean) hook_allow_notice "$R_OUT" ;;
    none) hook_allow_notice "ASSET CHECK SKIPPED: $R_OUT" ;;
    unmeasured) did_not_run "$R_WHY" ;;
  esac
  out="$R_OUT"
else
  # Typed in a subfolder, the push is judged in both places: the top, where an app at the top keeps
  # its assets, and the typed folder, where an app in a subfolder keeps its own.
  t_kind="$R_KIND"; t_out="$R_OUT"; t_why="$R_WHY"
  read_folder "$run_dir"
  s_kind="$R_KIND"; s_out="$R_OUT"; s_why="$R_WHY"
  [ "$s_kind" = findings ] && sub_findings=1
  no_dir="no public/, static/ or assets/ directory there, so no assets to judge."
  if [ "$t_kind" != findings ] && [ "$s_kind" != findings ]; then
    if [ "$t_kind" = none ] && [ "$s_kind" = none ]; then
      hook_allow_notice "ASSET CHECK SKIPPED: No public/, static/ or assets/ directory at the top of the repository or in $sub, so there were no assets to judge."
    fi
    case "$t_kind" in
      clean) t_line="At the top of the repository: $t_out" ;;
      none) t_line="At the top of the repository: $no_dir" ;;
      *) t_line="ASSET CHECK DID NOT RUN at the top of the repository ($t_why). Push allowed ungated there." ;;
    esac
    case "$s_kind" in
      clean) s_line="In $sub, the folder this push was typed in: $s_out" ;;
      none) s_line="In $sub, the folder this push was typed in: $no_dir" ;;
      *) s_line="ASSET CHECK DID NOT RUN in $sub, the folder this push was typed in ($s_why). Push allowed ungated there." ;;
    esac
    hook_allow_notice "$t_line
$s_line"
  fi
  # At least one reading has findings. Each is printed under the folder its paths are written from.
  case "$t_kind" in
    findings) t_part="At the top of the repository:
$t_out" ;;
    clean) t_part="At the top of the repository: $t_out" ;;
    none) t_part="" ;;
    *) t_part="At the top of the repository: not judged ($t_why)." ;;
  esac
  case "$s_kind" in
    findings) s_part="In $sub, the folder this push was typed in (each path below is written from $sub):
$s_out" ;;
    clean) s_part="In $sub, the folder this push was typed in: $s_out" ;;
    none) s_part="" ;;
    *) s_part="In $sub, the folder this push was typed in: not judged ($s_why)." ;;
  esac
  out="$t_part${t_part:+${s_part:+

}}$s_part"
fi
last_line="$(printf '%s\n' "$out" | awk 'NF{s = $0} END{print s}')"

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
  if [ "$sub_findings" -eq 1 ]; then
    echo "    A file listed under $sub above is exempted in ${sub}.claude/hygiene-allow.txt instead,"
    echo "    by its path written from $sub."
  fi
  echo "OVERRIDE: if this is a false positive, re-run with:"
  echo "    SKIP_ASSET_CHECK=1 <your original git push command>"
  echo "BEFORE overriding you MUST explain to the user, in plain non-technical"
  echo "language, WHY skipping is legitimate here, so they can judge whether it"
  echo "makes sense. Never override silently."
} >&2
exit 2
