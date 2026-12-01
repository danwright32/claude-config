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
# publish gate uses, and cannot judge (status 2) when that list is unreadable.
#
#   wnm_push_messages <command>   run in the repository; sets WNM_OUT, WNM_JUDGED, WNM_BASE
#
# WHAT A PUSH ADDS. Every commit reachable from HEAD that is on neither the branch's upstream, when
# that is a branch on the remote (already pushed), nor the remote's default branch (already
# published, or about to be by somebody else's merge). A branch with no upstream, or whose upstream
# is a local branch, is therefore judged against the default branch alone, and a repository that
# knows no remote at all has nothing published, so every commit in it is one the push adds: judged,
# never skipped. Merge commits are judged too, since a squash message carries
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
#   WNM_HELD    on status 1, how many of the judged commits a branch of the remote already holds
#               (0 when none has been pushed anywhere), or empty when git could not count them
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
  local scanner="${WNM_SCANNER:-$WNM_HERE/work-names.py}" up def stream rc
  local -a not=()
  WNM_OUT=""; WNM_JUDGED=""; WNM_BASE=""; WNM_HELD=""
  if ps_commit_in_chain "$1"; then
    WNM_OUT="this command commits before it pushes, and the message of the commit it makes is not written yet, so it cannot be read before the push"
    return 3
  fi
  git rev-parse --verify --quiet HEAD >/dev/null 2>&1 || return 0
  # Both named in full, so a local branch or tag called origin/<branch> cannot answer for either.
  # An upstream that is a local branch says nothing of what the remote holds, so its commits stay
  # judged, and the phrase says that is why. In a run by short names (ps_base_readings in
  # lib/two-base-readings.sh) the upstream is the one git abbreviates and resolves again, a local branch
  # included, as it was before claude-config#3906.
  local local_up=""
  if ps_reading_short; then
    up="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
    if [ -n "$up" ] && git rev-parse --verify --quiet "$up" >/dev/null 2>&1; then up="$(ps__short_named "$up")"; else up=""; fi
  else
    up="$(git rev-parse --symbolic-full-name '@{u}' 2>/dev/null)"
    case "$up" in
      refs/remotes/?*) git rev-parse --verify --quiet "$up^{commit}" >/dev/null 2>&1 || up="" ;;
      refs/heads/?*) local_up="$(ps_ref_label "$up")"; up="" ;;
      *) up="" ;;
    esac
  fi
  def="$(ps__default_ref 2>/dev/null)"
  [ -n "$up" ] && not+=("^$up")
  [ -n "$def" ] && [ "$def" != "$up" ] && not+=("^$def")
  if [ -n "$up" ] && [ -n "$def" ] && [ "$up" != "$def" ]; then WNM_JUDGED="the commits on neither $(ps_ref_label "$up") nor $(ps_ref_label "$def")"
  elif [ -n "$up" ]; then WNM_JUDGED="the commits not on $(ps_ref_label "$up")"
  elif [ -n "$def" ] && [ -n "$local_up" ]; then WNM_JUDGED="the commits not on $(ps_ref_label "$def") (the branch's upstream is the local branch $local_up, which says nothing of what the remote holds)"
  elif [ -n "$def" ]; then WNM_JUDGED="the commits not on $(ps_ref_label "$def") (the branch has no upstream yet)"
  elif [ -n "$local_up" ]; then WNM_JUDGED="every commit, since the branch's upstream is the local branch $local_up and this repository knows no remote branch to compare against"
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
  # --work-repos: the messages are checked against the work repository list too, read live through
  # gh, and a list that cannot be read is no verdict (claude-config#2111).
  WNM_OUT="$(python3 "$scanner" --texts0-from "$stream" --work-repos 2>&1)"; rc=$?
  rm -f "$stream"
  case "$rc" in
    0) return 0 ;;
    1)
      # How many of the judged commits some branch of the remote already holds, for a refusal that
      # says whether rewording them changes anything published. Empty when git could not count.
      local all mine
      all="$(git rev-list --count HEAD ${not[@]+"${not[@]}"} 2>/dev/null)" || all=""
      mine="$(git rev-list --count HEAD ${not[@]+"${not[@]}"} --not --remotes 2>/dev/null)" || mine=""
      case "$all$mine" in ''|*[!0-9]*) ;; *) [ -z "$all" ] || [ -z "$mine" ] || WNM_HELD=$((all - mine)) ;; esac
      return 1 ;;
    *) WNM_OUT="lib/work-names.py gave no verdict (exit $rc): $WNM_OUT"; return 2 ;;
  esac
}
