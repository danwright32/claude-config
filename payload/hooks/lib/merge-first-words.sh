#!/usr/bin/env bash
# merge-first-words.sh: whether a hook payload could hold a merge of a pull request at all, read off
# the payload's raw text before any reader loads (claude-config#3772). Source it; it defines two
# functions.
#
#   mfw_may_merge PAYLOAD   exit 0 when the payload names a merge, by the words every merge typed
#                           into a command holds (mt__might_merge in lib/merge-target.sh), names a
#                           push, which can land a branch on the default branch, names graphql,
#                           where a document sent from a file holds the merge's words and the
#                           command none (mt__may_send_document in lib/merge-target.sh), names
#                           another spelling of that address beside a file (mfw_names_graphql), or
#                           may run a script file, whose merge is in the file and not in the command
#                           (srw_may_run_script in lib/script-run-words.sh); exit 1 otherwise.
#   mfw_names_graphql TEXT  exit 0 when the text may name a GraphQL address, as written or in
#                           another spelling gh requests; exit 1 otherwise.
#
# It is a cheap filter, never an answer: it says only when lib/merge-target.sh is worth loading, so
# it errs wide. Every merge gate asks it first, so that one copy decides which commands they read.
#
# A payload that names no merge is sent on, for the push, the graphql or the script run it names,
# only where the reader can read those: python3, which cuts a command and a script into commands,
# and jq, which the gates read the payload with, both on PATH. Without them a gate has only its
# refusal for a merge it cannot read, and that sentence is about a command naming a merge, so a
# command that names none leaves here.
#
# With lib/script-run-words.sh missing this file does not load: it returns 1 before it defines
# anything, so a gate sees one failed load whichever of the two files is gone. What a gate does then
# is the gate's: it refuses a payload naming a merge, naming this file, and sends every other
# payload on to the reader, since a filter that could not be asked has not said no.

# Its own folder by parameter expansion, never dirname (claude-config#1104).
_MFW_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MFW_LIB" != "${BASH_SOURCE[0]}" ] || _MFW_LIB=.
# shellcheck source=script-run-words.sh
{ . "$_MFW_LIB/script-run-words.sh" 2>/dev/null && declare -F srw_may_run_script >/dev/null; } || return 1

# Whether a text may name a GraphQL address without spelling graphql as written
# (claude-config#4599): gh requests the address in any capitals, with an escape in it, or with the
# checkout's owner, repository or branch filled in for a placeholder, and what stands there is the
# reader's to place. This is the one definition: mt__gh_may_send_document in lib/merge-target.sh
# and the guard on gh ask it, and test-merge-target.sh holds it to the reader's own placing of
# each address (api_address in lib/merge-selector.py).
#
# A placeholder may be the word only in the last segment of the address, which is the one the
# reader places. It is read as inside a path that goes on only when a slash and the start of
# another segment follow it and no `..` comes after it: a dot segment takes away the segments
# before it, and a loose reading drops a segment that is empty or blank. Anything else after it
# (the end of a word, a query, a backslash, more of the same segment) leaves it the last. The
# text is not cut into words, so what stands before a placeholder is not read, and
# repos/{owner}/{repo} at the end of an address is sent on for the reader to place. gh takes
# :owner, :repo and :branch as a placeholder only where no letter, digit or underscore follows,
# and those are written out one by one because a range can hold other letters under a locale.
mfw_names_graphql() {   # $1 = a payload, or a call's words
  local mark word
  case "$1" in
    *[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*|*%[0-9A-Fa-f][0-9A-Fa-f]*) return 0 ;;
    *"{owner}"*|*"{repo}"*|*"{branch}"*|*:owner*|*:repo*|*:branch*) ;;
    *) return 1 ;;
  esac
  for mark in '{owner}' '{repo}' '{branch}' ':owner' ':repo' ':branch'; do
    word=""
    case "$mark" in :*) word='abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_' ;; esac
    # shellcheck disable=SC2254 # $word is the inside of a bracket by design
    case "$1" in
      *"$mark"|*"$mark"/|*"$mark"[!/$word]*|*"$mark"/[!-A-Za-z0-9_{:]*|*"$mark"*..*) return 0 ;;
    esac
  done
  return 1
}

mfw_may_merge() {   # $1 = the hook payload, as received
  case "$1" in *merge*|*Merge*|*enqueuePullRequest*) return 0 ;; esac
  command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 1
  case "$1" in *push*|*graphql*) return 0 ;; esac
  # Another spelling of the address matters only where a file may hold the document, and the
  # words that name one are few enough to keep an escape in an ordinary command from the reader.
  if mfw_names_graphql "$1"; then
    case "$1" in *@*|*--input*) return 0 ;; esac
  fi
  srw_may_run_script "$1"
}
