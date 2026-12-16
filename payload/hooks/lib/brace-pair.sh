#!/bin/bash
# brace-pair.sh: whether a text a hook judges before any reader loads holds a pair of braces the
# shells expand (claude-config#5178). Such a pair can make a word the text holds nowhere (`git
# pu{sh,sh} origin x`, `gh pr mer{ge,ge} 7`), and the shared reader writes it out, so a hook that
# leaves on a text holding none of its words reads on when the text holds one. Source it; it
# defines one function and the pattern behind it, and it is the one home of both.
#
#   bp_holds_pair TEXT   exit 0 when the text, a hook payload or a command, holds a pair of the
#                        kind the shared reader writes out; exit 1 when it holds none. A byte
#                        that is not UTF-8 hides no pair, whatever locale the hook runs in.
#
# Every pair the reader writes out is a {, a comma and a } with no blank, quote or brace between
# them, so that is the pair looked for, whatever program the text names: braces can make the
# program's name too. No pair opens with a { that a " follows, and every { of a payload's own
# JSON is one of those, so the same test serves a payload and a command, and a text with no other
# { is answered before the pattern is asked.
#
# It is a cheap filter, never an answer. A hook loads this file by one line, which asks whether
# the function is there once the file has loaded: a copy cut short above its code loads cleanly
# and defines nothing. Without the function the line's stand in errs wide: yes for a text with a
# { that could open a pair, and no for a text with none, so that a hook with nothing to read by
# still lets through a command that holds no brace. The scan lib/hand-rolled-brace-pair.py holds
# every hook to that line:
#
#   { . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { case "$1" in *'{'[!\"]*) ;; *) return 1 ;; esac; }
#
# This file sources nothing. The Slack drafts gate follows the files a script sources only a few
# deep, and a library that libraries load may add no level below them.
BP_PAIR='\{[^[:space:]"'"'"'{}]*,[^[:space:]"'"'"'{}]*\}'
bp_holds_pair() {   # $1 = a payload, or a command
  case "$1" in *'{'[!\"]*) ;; *) return 1 ;; esac
  # A payload can carry a byte that is not UTF-8, and under a UTF-8 locale =~ reads nothing past
  # one, so the pattern is asked bytewise, as the shells expand a pair. It misses no pair the
  # session's locale would find: no byte of a longer character is a blank, a quote or a brace.
  # The setting ends with the function, so the caller's locale is as it was.
  local LC_ALL=C
  [[ "$1" =~ $BP_PAIR ]]
}
