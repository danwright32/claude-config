#!/usr/bin/env bash
# merge-first-words.sh: whether a hook payload could hold a merge of a pull request at all, read off
# the payload's raw text before any reader loads (claude-config#3772). Source it; it defines four
# functions.
#
#   mfw_may_merge PAYLOAD   exit 0 when the payload names a merge, by the words every merge typed
#                           into a command holds (mt__might_merge in lib/merge-target.sh), names a
#                           push, which can land a branch on the default branch, names git in
#                           any capitals, whose subcommand can be a push no word of the text
#                           spells (mt__git_unplaced in lib/merge-target.sh), names graphql,
#                           where a document sent from a file holds the merge's words and the
#                           command none (mt__may_send_document in lib/merge-target.sh), holds a
#                           pair of braces, which can make any of those words (bp_holds_pair in
#                           lib/brace-pair.sh), names
#                           another spelling of that address beside a file (mfw_names_graphql),
#                           may ask gh api for a pull request's merge endpoint in a spelling that
#                           holds none of those words (mfw_names_merge_endpoint), may be a gh api
#                           call that can write (mfw_api_may_write), or may run a script file,
#                           whose merge is in the file and not in the command
#                           (srw_may_run_script in lib/script-run-words.sh); exit 1 otherwise.
#   mfw_names_graphql TEXT  exit 0 when the text may name a GraphQL address, as written or in
#                           another spelling gh requests; exit 1 otherwise.
#   mfw_names_merge_endpoint TEXT
#                           exit 0 when the text names gh api and may name a pull request's merge
#                           endpoint in another spelling gh requests; exit 1 otherwise.
#   mfw_api_may_write TEXT  exit 0 when the text names gh api and a method, a field, a request
#                           body or a GraphQL address, so the call may write; exit 1 otherwise.
#
# It is a cheap filter, never an answer: it says only when lib/merge-target.sh is worth loading, so
# it errs wide. Every merge gate asks it first, so that one copy decides which commands they read.
#
# A payload that names no merge is sent on, for the push, the graphql, the address or the script
# run it names, only where the reader can read those: python3, which cuts a command and a script
# into commands,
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
# A pair of braces the shells expand can make the word merge, or push, in a text that holds
# neither (`gh pr mer{ge,ge} 7`, claude-config#5243), and so can a quote or a backslash inside a
# word (`gh pr mer"g"e 7`, claude-config#5179). Which text holds one is lib/brace-pair.sh's to
# say. Without that file the stand in sends on to the reader every text with a brace that could
# open a pair and, where lib/shell-words.py is there to write a word plain, every text with a
# single quote, a backslash, or a double quote that is no payload's.
# shellcheck source=brace-pair.sh
{ . "$_MFW_LIB/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }

# Whether a text may name a GraphQL address, or a pull request's merge endpoint, without spelling
# the word as written (claude-config#4599): gh requests an address in any capitals, with an escape
# in it, or with the checkout's owner, repository or branch filled in for a placeholder, and what
# stands there is the reader's to place. The reader places an address by its last segment, for
# either word, so the two questions share the part that is not the word itself (mfw__respelled):
# an escape, or a placeholder that may be the last segment. These are the one definition of each:
# the reader's own tests in lib/merge-target.sh and the guard on gh ask them, and
# test-merge-target-documents.sh holds them to the reader's own placing of each address (api_address in
# lib/merge-selector.py).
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
mfw__respelled() {   # $1 = a payload, or a call's words
  local mark word
  case "$1" in
    *%[0-9A-Fa-f][0-9A-Fa-f]*) return 0 ;;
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

mfw_names_graphql() {   # $1 = a payload, or a call's words
  case "$1" in *[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*) return 0 ;; esac
  mfw__respelled "$1"
}

# A call to a merge endpoint by any method but GET is a merge with or without a file, and in
# another spelling it holds none of a merge's words. Only gh api requests an address, so a text
# without that word is not asked, which keeps an escape or a placeholder in any other command
# from the reader.
mfw_names_merge_endpoint() {   # $1 = a payload, or a call's words
  case "$1" in *api*) ;; *) return 1 ;; esac
  case "$1" in *[Mm][Ee][Rr][Gg][Ee]*) return 0 ;; esac
  mfw__respelled "$1"
}

# A gh api call that can write is sent on whatever its address spells (claude-config#4650). The
# shell hands gh the word merge from a text that does not hold it, cut by a quote or a backslash
# or filled in from a variable, and which texts arrive as the word is the reader's to work out,
# as it is which document a GraphQL call sends. So no word of the address is matched: a call can
# write when it names a method, a field or a request body, or GraphQL's address in any spelling.
# The flags are matched as text, in each form gh takes one (-X PUT, -XPUT, --method=PUT, -f, -F,
# --field, --raw-field, --input, and a short flag behind -i in one cluster), and the method is
# not read: a GET named by its flag is sent on too, as is any other command that holds api and
# one of those flags (rm -f src/api/x). Either costs a read and refuses nothing the reader would
# not. A flag starts a word, so its dash counts only after something that can end the word
# before it: any character but a letter, a digit, an underscore, a dot, a slash or a dash, or the
# n, t or r that ends a newline, a tab or a return as a payload's JSON writes one. That keeps a
# dash inside a name (auto-fix, x-files) from sending every command beside it to the reader.
mfw_api_may_write() {   # $1 = a payload, or a call's words
  local flag
  case "$1" in *api*) ;; *) return 1 ;; esac
  for flag in -X -f -F --method --input --field --raw-field '-i[XfF]' -ii; do
    # shellcheck disable=SC2254 # each flag is a pattern by design
    case " $1" in *[!A-Za-z0-9_./-]$flag*|*\\[ntr]$flag*) return 0 ;; esac
  done
  mfw_names_graphql "$1"
}

mfw_may_merge() {   # $1 = the hook payload, as received
  case "$1" in *merge*|*Merge*|*enqueuePullRequest*) return 0 ;; esac
  command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 1
  case "$1" in *push*|*graphql*) return 0 ;; esac
  # git, in any capitals: a git command can push with a subcommand that holds no word push (a
  # substitution, a variable, an alias), and the reader refuses one it cannot place by name
  # (mt__git_unplaced in lib/merge-target.sh, claude-config#5456). The letters are looked for
  # anywhere in the text, so github sends a payload on too: a test of where the name stands would
  # be a reading of the command, and a payload sent on for nothing costs one read.
  case "$1" in *[Gg][Ii][Tt]*) return 0 ;; esac
  if bp_holds_pair "$1"; then return 0; fi
  # Another spelling of the GraphQL address matters only where a file may hold the document, and
  # the words that name one are few enough to keep an escape in an ordinary command from the
  # reader. A merge endpoint in another spelling needs no file.
  if mfw_names_graphql "$1"; then
    case "$1" in *@*|*--input*) return 0 ;; esac
  fi
  if mfw_names_merge_endpoint "$1"; then return 0; fi
  if mfw_api_may_write "$1"; then return 0; fi
  srw_may_run_script "$1"
}
