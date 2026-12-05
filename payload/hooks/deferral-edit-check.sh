#!/usr/bin/env bash
#
# deferral-edit-check.sh
# Claude Code PostToolUse(Edit|Write|MultiEdit) hook.
#
# The moment a comment or a doc line that puts work off is WRITTEN, ask for the issue number,
# while the session that wrote it is still there to file one (claude-config#430). The push hook
# beside this, check-deferrals.sh, is the backstop for whatever slips past; this is the half that
# reaches the model at the right moment, with the line still on its screen.
#
# THE RULE lives in ONE detector, lib/deferrals.py, shared with the push hook, and the phrase list
# in lib/deferral-phrases.txt. This file decides nothing about what a deferral is. It hands the
# whole tool payload to the detector's --edit-payload mode, which reads the new text
# (tool_input.new_string for Edit, tool_input.content for Write, each edit's new_string for
# MultiEdit) and locates it inside the file just written, so the two lines either side that can
# carry the issue number are the REAL neighbours in the file rather than the fragment alone.
#
# Never fires on the phrase list, on the guard's own files or on the config repo's test suites,
# whose fixtures are made of the phrases; that exemption is the detector's (is_exempt), so both
# hooks agree on it (L41).
#
# Says nothing about a file nothing will ever push (never_pushed, below): a memory note, or a draft
# in a folder that is no repository. An issue number beside the line means nothing there, and no
# push exists for check-deferrals.sh to gate. That quiet is this hook's alone and is no part of
# is_exempt, so what the push gate refuses is unchanged.
#
# The measurement behind the phrase list (Slate main, 2026-09-18, 1,681 files) is recorded in the
# header of check-deferrals.sh, once, rather than copied here.
#
# On a finding: exit 2 with the finding on stderr and what to do, which PostToolUse feeds back to
# the model. Fails QUIET (exit 0, nothing said) on a payload it cannot read, because this runs on
# every edit in every project and has nothing to say about a tool call it cannot see.
#
# ONE exception, and it speaks ONCE (claude-config#486). A payload it cannot read is a property of
# that one tool call, and the next call can differ. python3 not being installed is a property of
# the MACHINE: it silences this hook on every edit from then on, which is the same quiet as a file
# with nothing wrong in it (L98). So the first edit after that is met with one notice naming the
# interpreter, and a marker stops it being repeated on the hundreds of edits after it, which is
# the one thing that would get this hook switched off (L36). It is a notice and not a refusal
# because there is nothing here to refuse: PostToolUse runs after the write, and the push gate
# check-deferrals.sh is what refuses the same line with the same reason.

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
DETECTOR="$HOOK_DIR/lib/deferrals.py"
[ -f "$DETECTOR" ] || exit 0

if ! command -v python3 >/dev/null 2>&1; then
  # The marker lives in TMPDIR, so it lasts as long as the machine's temporary space does and the
  # notice comes back if python3 is still missing after a restart. A failure to write it leaves
  # the notice speaking every time, which is noisy in the right direction rather than silent.
  said="${TMPDIR:-/tmp}/claude-deferral-edit-check-no-python3"
  [ -f "$said" ] && exit 0
  : > "$said" 2>/dev/null || true
  {
    echo "DEFERRAL CHECK DID NOT RUN: python3 is not on PATH, and deferral-edit-check.sh runs its detector, lib/deferrals.py, under it. Nothing has judged this edit, or any edit in this session, for a line that puts work off with no issue number beside it."
    echo "This is said once rather than on every edit. Until python3 is installed, check any such line by hand: a deferral needs its issue as #NNNN on the line or within two lines of it."
    echo "The push gate check-deferrals.sh refuses the same line at push time, and it refuses by name for the same missing interpreter."
  } >&2
  exit 2
fi

payload="$(cat 2>/dev/null || true)"
# Cleaned by the shared reader when it loads: a lone surrogate escape anywhere in the payload
# (an emoji cut in half is enough) makes jq read none of it (claude-config#1944). Without the
# library the payload is read as it came, as before.
case "${BASH_SOURCE[0]}" in */*) _ps_dir="${BASH_SOURCE[0]%/*}" ;; *) _ps_dir=. ;; esac
. "$_ps_dir/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"
[ -n "$payload" ] || exit 0

findings="$(printf '%s' "$payload" | python3 "$DETECTOR" --edit-payload 2>/dev/null)" || exit 0
[ -n "$findings" ] || exit 0

# True only when nothing will ever push the file: it sits in no git work tree, and in no part of an
# installed config that claude-sync sends from, whose push never passes check-deferrals.sh. Every
# question that cannot be answered counts as a no, so the edit is judged.
#
# An installed config is the folder this hook runs from, and the user's own ~/.claude. Inside one,
# a file at its top and everything under a tree the sync mirrors (SYNCED_TREES) counts as sent.
# That is more than the sync carries, which leaves some skills entries behind and takes only the
# top level files CLAUDE.md imports; the larger set keeps this check on a file the sync might send.
#
# Runs in a subshell, for nocasematch: a path can name a folder in another case than the disk holds
# it in, and the physical path keeps the case as written.
never_pushed() (   # $1 = the path the edit named
  path="$1"
  shopt -s nocasematch
  case "$path" in /*) ;; *) return 1 ;; esac
  # A file that is a link is written wherever the link leads.
  [ ! -L "$path" ] || return 1
  dir="${path%/*}"
  while [ -n "$dir" ] && [ ! -d "$dir" ]; do dir="${dir%/*}"; done
  physdir="$(cd "${dir:-/}" 2>/dev/null && pwd -P)" || return 1
  [ -n "$physdir" ] || return 1
  rest="${path#"$dir"}"
  phys="${physdir%/}/${rest#/}"
  case "$phys" in */../*|*/./*) return 1 ;; esac

  SYNCED_TREES=()
  # shellcheck source=payload/hooks/lib/synced-trees.sh
  # A list that did not load names no tree, and the line after it reads that as not known.
  . "$HOOK_DIR/lib/synced-trees.sh" 2>/dev/null || true
  [ "${#SYNCED_TREES[@]}" -gt 0 ] || return 1
  for root in "$HOOK_DIR/.." "${HOME:-}/.claude"; do
    root="$(cd "$root" 2>/dev/null && pwd -P)" || continue
    case "$phys" in "$root"/*) ;; *) continue ;; esac
    rest="${phys:${#root}+1}"
    case "$rest" in */*) ;; *) return 1 ;; esac
    for tree in "${SYNCED_TREES[@]}"; do
      case "${rest%%/*}" in "$tree") return 1 ;; esac
    done
  done

  # git exits 128 for every fatal error, so its words decide, read in the one language matched.
  out="$(LC_ALL=C git -C "$physdir" rev-parse --is-inside-work-tree 2>&1)"; rc=$?
  [ "$rc" -eq 128 ] || return 1
  case "$out" in *"not a git repository (or any of the parent directories)"*) return 0 ;; esac
  return 1
)
edited="$(printf '%s' "$payload" | python3 "$DETECTOR" --edit-path 2>/dev/null)" || edited=""
if [ -n "$edited" ] && never_pushed "$edited"; then exit 0; fi

fragment=0
case "$findings" in *":new text line "*) fragment=1 ;; esac

{
  echo "DEFERRAL WITHOUT AN ISSUE: the text just written puts work off and names no issue."
  printf '%s\n' "$findings" | awk 'NR <= 10'
  if [ "$fragment" -eq 1 ]; then
    echo "(The new text was not found where the tool said it wrote it, so the line numbers count"
    echo "from the start of the text just written and its neighbours in the file were not read.)"
  fi
  echo ""
  echo "Before moving on: file the issue for this work (gh issue create, with its milestone,"
  echo "priority and category) and put its number beside the line, as #NNNN on the line or"
  echo "within two lines of it. If the line is not a deferral, reword it so it does not read as"
  echo "one. A deferral with no issue is one nothing will ever schedule (L65). The push gate"
  echo "check-deferrals.sh refuses the same line at push time."
} >&2
exit 2
