#!/usr/bin/env bash
#
# spool-end-marker.sh: the files issue-spool-session-end.sh leaves its failures in, for the next
# prompt to say (claude-config#1949). Sourced, never run, by that hook, which writes them, and by
# sync-stuck-notice.sh, which says them once on a prompt and removes them. One place for the paths,
# so the writer and the reader cannot drift apart; test-session-end-notice.sh drives both.
#
# What a SessionEnd hook says on stderr was seen not to reach the person on 2026-11-18
# (lib/hook-notice.sh, "THAT RESTED ON THE DOCUMENTATION, UNTIL IT WAS WATCHED"), while a
# UserPromptSubmit systemMessage was. So a failure at the end of one session is said at the first
# prompt of the next.
#
#   sem_paths sets both, for the environment it is called in:
#   SEM_SPOOL_FILE   in the spool root, beside what it reports on
#   SEM_TMP_FILE     in TMPDIR, for when the spool is what cannot be written. Named after the spool
#                    root it stands in for, so a test's throwaway spool never shares a file with
#                    the real one.
#
# A hook sourcing this declares its own sem_paths as the fallback, which sets both empty, so a
# missing library costs the marker and nothing else (test-session-end-notice.sh runs each hook
# with it gone).
#
# The spool root is read as issue_spool_root in lib/issue-spool.sh reads it. Under a test run with
# the spool left at its real place, both are empty, so neither hook writes or takes a marker there:
# the rule that library keeps for every write into the real spool (claude-config#278).

sem_paths() { # set SEM_SPOOL_FILE and SEM_TMP_FILE for the environment as it is now
  local root key told
  root="${CLAUDE_ISSUE_SPOOL_DIR:-$HOME/.claude-issue-spool}"
  if [ -n "${CLAUDE_SUITE_RUN_ID:-}" ]; then
    told="real"
    [ "$root" = "${HOME%/}/.claude-issue-spool" ] \
      || told="$(. "${BASH_SOURCE[0]%/*}/issue-spool.sh" 2>/dev/null && { issue_spool_root_is_real; printf 'told %s' "$?"; })"
    if [ "$told" != "told 1" ]; then
      SEM_SPOOL_FILE=""
      SEM_TMP_FILE=""
      return 0
    fi
  fi
  SEM_SPOOL_FILE="${root%/}/session-end-failed"
  key="${root//[^A-Za-z0-9_-]/_}"
  [ "${#key}" -le 150 ] || key="${key: -150}"
  SEM_TMP_FILE="${TMPDIR:-/tmp}"
  SEM_TMP_FILE="${SEM_TMP_FILE%/}/claude-issue-spool-session-end-failed.$key"
}
