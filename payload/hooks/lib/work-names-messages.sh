#!/usr/bin/env bash
#
# work-names-messages.sh: the messages of the commits a push adds, read by the work names scanner
# (claude-config#1995). Sourced, never executed, after lib/push-scope.sh, whose readers it uses.
#
# This repository is public and squash merges with the commit messages as the body, so a message
# naming a work organisation or a work repository lands in main without ever being a file the whole
# tree scan reads. On 2026-10-31 one did reach a commit (a fixture quoting a work organisation and
# repository) and was caught only by reading it by hand before the push. The scanner is
# lib/work-names.py, the one rule for files and text alike (L370); this file only decides WHICH
# messages a push adds and hands them to it, through its --texts0-from stream, with --work-repos
# (claude-config#2111) so the scanner also reads the work repository list live, the same reader the
# publish gate uses, and cannot judge (status 2) when that list is unreadable. It names the
# repository the commits belong to with --posted-to, read from the checkout's origin, so that
# repository's own name is judged as the publish gate judges the repository a call posts to.
#
#   wnm_push_messages <command>   run in the repository; sets WNM_OUT, WNM_JUDGED, WNM_BASE
#
# WHAT A PUSH ADDS. Every commit reachable from HEAD that is on neither the branch's upstream (already
# pushed) nor the remote's default branch (already published, or about to be by somebody else's
# merge). A branch with no upstream is therefore judged against the default branch alone, and a
# repository that knows no remote at all has nothing published, so every commit in it is one the
# push adds: judged, never skipped. Merge commits are judged too, since a squash message carries
# theirs. HEAD is what is judged, as every other push gate here judges it.
#
# Returns 0 when every message added is clean or there is none to judge (HEAD has no commit), 1 when
# at least one names a work organisation or repository, 2 when the messages could not be judged (git
# could not list them, or the scanner could not run, could not read the work repository list, or
# could not judge them), and 3 when the command commits before
# it pushes: that commit's message is not in git yet, so it cannot be read before the push, and
# reading only the commits already made would pass the one most likely to carry the name.
#   WNM_OUT     what the scanner printed, hits and its summary with the remedy, or why it could not
#   WNM_JUDGED  a phrase naming which commits were judged, for the refusal
#   WNM_BASE    the commit the added ones start from, for a reset that rewords them, or empty
# Seam: WNM_SCANNER (default lib/work-names.py beside this file).

# This file's own folder, by parameter expansion with only builtins after it (claude-config#1104):
# under a PATH without dirname the usual line borrows the CALLER's folder in silence. With no folder
# to be found the scanner path is left empty, which the check below reads as a scanner missing.
WNM_HERE=""
case "${BASH_SOURCE[0]:-}" in
  */*) WNM_HERE="${BASH_SOURCE[0]%/*}"; [ -n "$WNM_HERE" ] || WNM_HERE=/ ;;
  '') ;;
  *) WNM_HERE=. ;;
esac
[ -n "$WNM_HERE" ] && WNM_HERE="$(cd "$WNM_HERE" 2>/dev/null && pwd)"

wnm_push_messages() {   # $1 = the push command
  local scanner="${WNM_SCANNER:-$WNM_HERE/work-names.py}" up def stream rc to
  local -a not=() posted=()
  WNM_OUT=""; WNM_JUDGED=""; WNM_BASE=""
  if ps_commit_in_chain "$1"; then
    WNM_OUT="this command commits before it pushes, and the message of the commit it makes is not written yet, so it cannot be read before the push"
    return 3
  fi
  git rev-parse --verify --quiet HEAD >/dev/null 2>&1 || return 0
  up="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
  git rev-parse --verify --quiet "$up" >/dev/null 2>&1 || up=""
  def="$(ps__default_ref 2>/dev/null)"
  [ -n "$up" ] && not+=("^$up")
  [ -n "$def" ] && [ "$def" != "$up" ] && not+=("^$def")
  if [ -n "$up" ] && [ -n "$def" ] && [ "$up" != "$def" ]; then WNM_JUDGED="the commits on neither $up nor $def"
  elif [ -n "$up" ]; then WNM_JUDGED="the commits not on $up"
  elif [ -n "$def" ]; then WNM_JUDGED="the commits not on $def (the branch has no upstream yet)"
  else WNM_JUDGED="every commit, since this repository knows no remote branch to compare against"; fi
  WNM_BASE="$(git merge-base HEAD "${up:-$def}" 2>/dev/null)"
  [ -f "$scanner" ] || { WNM_OUT="the work names scanner $scanner is missing"; return 2; }
  # Each commit is "commit <sha>" then its whole message. With -z git ends every entry with a NUL
  # (measured on git 2.51: the stream's last byte is one), so a last message that is empty is still a
  # text and never a label left without one, and nothing is added here.
  stream="$(mktemp "${TMPDIR:-/tmp}/work-names-messages.XXXXXX")" \
    || { WNM_OUT="no temporary file could be made for the messages"; return 2; }
  if ! git log -z --format='commit %h%x00%B' HEAD ${not[@]+"${not[@]}"} -- > "$stream" 2>/dev/null; then
    rm -f "$stream"
    WNM_OUT="git could not list the commits this push adds ($WNM_JUDGED)"
    return 2
  fi
  if [ ! -s "$stream" ]; then rm -f "$stream"; return 0; fi
  # --posted-to: the repository these commits belong to, whose name their messages carry, read as
  # the last part of the checkout's origin address. The scanner leaves that name out only where the
  # work MacBook's own project list alone gave it (claude-config#4852). The name alone is handed
  # over, never the address, which can hold a credential. With no origin nothing is handed over
  # and the scanner leaves nothing out.
  to="$(git config --get remote.origin.url 2>/dev/null)"
  to="${to%"${to##*[!/]}"}"; to="${to%.git}"; to="${to##*[/:]}"
  [ -n "$to" ] && posted=(--posted-to "$to")
  # --work-repos: the messages are checked against the work repository list too, read live through
  # gh, and a list that cannot be read is no verdict (claude-config#2111).
  WNM_OUT="$(python3 "$scanner" --texts0-from "$stream" --work-repos ${posted[@]+"${posted[@]}"} 2>&1)"; rc=$?
  rm -f "$stream"
  case "$rc" in
    0|1) return "$rc" ;;
    *) WNM_OUT="lib/work-names.py gave no verdict (exit $rc): $WNM_OUT"; return 2 ;;
  esac
}
