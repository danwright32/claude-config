#!/bin/bash
# brace-pair.sh: whether a text a hook judges before any reader loads holds a pair of braces the
# shells expand (claude-config#5178). Such a pair can make a word the text holds nowhere (`git
# pu{sh,sh} origin x`), and the shared reader writes it out, so a hook that leaves on a text
# holding none of its words reads on when the text holds one. Source it; it defines one function.
#
#   bp_holds_pair TEXT   exit 0 when the text, a hook payload or a command, may hold such a
#                        pair; exit 1 when it holds none.
#
# Which text holds a pair has one definition, mfw_holds_pair in lib/merge-first-words.sh. It is
# loaded only for a text with a { that could open one, so nearly every call is answered with
# nothing loaded. No pair opens with a { that a " follows, and every { of a payload's own JSON
# is one of those, so the same test serves a payload and a command.
#
# It is a cheap filter, never an answer, so it errs wide: a definition that cannot load is a yes
# for every text with such a {. A hook loads this file by one line, which gives the same answer
# when this file itself cannot load: yes for a text with such a {, and no for a text with none,
# so that a hook with nothing to read by still lets through a command that holds no brace. The
# scan lib/hand-rolled-brace-pair.py holds every hook to that line:
#
#   . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null || bp_holds_pair() { case "$1" in *'{'[!\"]*) ;; *) return 1 ;; esac; }
#
# Its own folder by parameter expansion, never dirname (claude-config#1104).
_BP_LIB="${BASH_SOURCE[0]%/*}"; [ "$_BP_LIB" != "${BASH_SOURCE[0]}" ] || _BP_LIB=.

bp_holds_pair() {   # $1 = a payload, or a command
  case "$1" in *'{'[!\"]*) ;; *) return 1 ;; esac
  # shellcheck source=merge-first-words.sh
  declare -F mfw_holds_pair >/dev/null \
    || { . "$_BP_LIB/merge-first-words.sh" 2>/dev/null && declare -F mfw_holds_pair >/dev/null; } \
    || return 0
  mfw_holds_pair "$1"
}
