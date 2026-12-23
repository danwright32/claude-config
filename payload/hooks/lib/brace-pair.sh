#!/bin/bash
# brace-pair.sh: whether a text a hook judges before any reader loads can make a word it holds
# nowhere: by a pair of braces the shells expand (claude-config#5178), or by a quote or a backslash
# inside a word, which the shells take out (claude-config#5179). `git pu{sh,sh} origin x`, `g\it
# push`, `"g"it push` and `gh pr 'mer'ge 7` all run a command whose words their text does not
# hold. The shared reader writes a pair out and gives a quoted word plain, so a hook that leaves
# on a text holding none of its words reads on when the text holds either. Source it; it defines
# the functions below and the patterns behind them, and it is the one home of all of them.
#
#   bp_holds_pair TEXT [command]
#       exit 0 when the text, a hook payload or a command, holds a pair of the kind the shared
#       reader writes out, a range, or a word cut by quoting (bp_holds_split); exit 1 when it
#       holds none. A byte that is not UTF-8 hides nothing, whatever locale the hook runs in.
#   bp_holds_split TEXT [command]
#       exit 0 when a word of the text is cut by quoting the shells remove: a quoted piece
#       standing against a letter, a digit, a dash or a backslash of the same word (`"g"it`,
#       `g''it`, `--'force'`, `"gi"\t`) or against a quote that opens its next piece
#       (`"g"'it'`), a backslash in front of a letter or a digit inside a word (`g\it`,
#       `sqlite\3`), a backslash and a line break inside a word, or a dollar quote that can
#       hold a word's characters (`$'git'`, `$'g\x69t'`). With `command` the text is a command
#       as the shell gets it. Without, a text that opens as a JSON object and holds a key
#       beginning "tool_, as every hook payload does, is a payload, where a command's backslash
#       is written twice and its double quote behind a backslash; any other text is read as a
#       command.
#
# Every pair the reader writes out is a {, a comma and a } with no blank, quote or brace between
# them, so that is the pair looked for, whatever program the text names: braces can make the
# program's name too. A range, a { and a } with two dots between them, is looked for the same
# way: the reader writes none out, and marks the command it stands in as one whose words cannot
# be worked out, which a hook can only refuse once it has read on (`git pus{h..h} origin x`,
# claude-config#5456). No pair opens with a { that a " follows, and every { of a payload's own
# JSON is one of those, so the same test serves a payload and a command, and a text with no other
# { is answered before the pattern is asked.
#
# A word cut by quoting is looked for by shape, with no word named, since every hook looks for
# words of its own. What it does not say yes to: a quoted piece holding anything a name, a
# subcommand or a flag is not written with, a word quoted whole (`"git" push`, whose text holds
# the word), a backslash in front of a whole word (`\git push`, whose text holds the word too),
# a lone apostrophe inside a word (`don't`), and a dollar quote that opens with an escape for no
# letter or digit (`$'\t'`). A payload's line break (a backslash and n) is not a backslash in
# front of a letter. A command that opens with a brace and a quote and holds "tool_ is read as a
# payload. It is then asked for every form a payload is, which leaves out a single backslash in
# front of b, f, n, r, t or u, and where it holds no single quote and no backslash, for a bare
# double quote against a word, the one form such a text can hold. A caller that knows its text
# is a command says so.
#
# It is a cheap filter, never an answer. A hook loads this file by one line, which asks whether
# the function is there once the file has loaded: a copy cut short above its code loads cleanly
# and defines nothing. Without the function the line's stand in errs wide: yes for a text with a
# { that could open a pair and, where the reader stands beside the hook (shell-words.py in its
# lib folder, or beside a library that carries the line), yes for a text with a single quote or
# a backslash and for one with a double quote that does not open as a payload does. A yes there
# costs a reading. With no reader a yes could only be a refusal, and most commands hold a
# quote, a backslash or a line break, so quoting is not asked and a hook with nothing to read
# by lets through what it let through before quoting was read.
# The scan lib/hand-rolled-brace-pair.py holds every hook to that line:
#
#   { . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
#
# This file sources nothing. The Slack drafts gate follows the files a script sources only a few
# deep, and a library that libraries load may add no level below them.
BP_PAIR='\{[^[:space:]"'"'"'{}]*(,|[.][.])[^[:space:]"'"'"'{}]*\}'
# A word cut by quoting. Each pattern is made of the same parts: a quoted piece holds only what
# a program's name, a subcommand or a flag is written with (a JSON body, a list or a sentence in
# quotes cuts no word), and it counts where a letter, a digit or a dash of the same word stands
# in front of it, where one of those or a backslash stands behind it, or where a quote behind it
# opens a piece that begins with one. A backslash counts in front of a letter, a digit or a
# dash with a word's character before it and the word going on or ending after it, which leaves
# out a format's or a pattern's escape that a quote follows (`'%s\n'`). A dollar quote counts
# where it is empty or opens with a character a word is written with, or with an escape that can
# stand for one (`\x`, `\u`, `\U` or a digit). A range is its bytes under LC_ALL=C, which
# bp_holds_split sets.
BP__SQ="'"
BP__DQ='"'
BP__BS='\\'
BP__NL=$'\n'
BP__IN='[A-Za-z0-9_./-]*'
BP__W='[A-Za-z0-9_-]'
BP__DOLLAR="[\$]'([A-Za-z0-9_./:@%+,'-]|${BP__BS}+[xuU0-7])"
# In a command as the shell gets it.
BP__BEHIND='[A-Za-z0-9_\\-]'
BP__GOES_ON='([A-Za-z0-9_\;&|()<>-]|[[:space:]]|$)'
BP_SPLIT_COMMAND="${BP__SQ}${BP__IN}${BP__SQ}${BP__BEHIND}|${BP__W}${BP__SQ}${BP__IN}${BP__SQ}"
BP_SPLIT_COMMAND+="|${BP__DQ}${BP__IN}${BP__DQ}${BP__BEHIND}|${BP__W}${BP__DQ}${BP__IN}${BP__DQ}"
BP_SPLIT_COMMAND+="|${BP__SQ}${BP__IN}${BP__SQ}${BP__DQ}${BP__W}|${BP__DQ}${BP__IN}${BP__DQ}${BP__SQ}${BP__W}"
BP_SPLIT_COMMAND+="|${BP__W}${BP__BS}[A-Za-z0-9-]${BP__GOES_ON}"
BP_SPLIT_COMMAND+="|[A-Za-z0-9_\"'-]${BP__BS}${BP__NL}[A-Za-z\"'\\\\-]"
BP_SPLIT_COMMAND+="|${BP__DOLLAR}"
# In a payload the command's double quote is \" (BP__PQ), its backslash is written twice
# (BP__PBS) and its line break is a backslash and n, so what stands behind a quoted piece is a
# word's character or two backslashes, never the one backslash a line break begins with. A bare
# double quote is the JSON's own, and no key or value stands against a word's character or a
# single quote, so the bare forms are asked too, with only a word's characters inside, for a
# command read as a payload. So is a single backslash in front of a letter no JSON escape
# begins with, or of a digit. A payload's own text writes a command's quote or backslash with a
# backslash and leaves its single quote as it is, so a text read as a payload that holds neither
# character can hold only the bare forms, and is asked for those alone (BP__PBARE).
BP__PBARE="${BP__DQ}${BP__W}*${BP__DQ}${BP__W}|${BP__W}${BP__DQ}${BP__W}*${BP__DQ}"
BP__PQ='\\"'
BP__PBS='\\\\'
BP__PBEHIND="(${BP__PBS}|${BP__W})"
BP__PGOES_ON="([A-Za-z0-9_;&|()<> \"-]|${BP__PBS}|${BP__BS}[nrt]|\$)"
BP_SPLIT_PAYLOAD="${BP__SQ}${BP__IN}${BP__SQ}${BP__PBEHIND}|${BP__W}${BP__SQ}${BP__IN}${BP__SQ}"
BP_SPLIT_PAYLOAD+="|${BP__PQ}${BP__IN}${BP__PQ}${BP__PBEHIND}|${BP__W}${BP__PQ}${BP__IN}${BP__PQ}"
BP_SPLIT_PAYLOAD+="|${BP__PBARE}"
BP_SPLIT_PAYLOAD+="|${BP__SQ}${BP__IN}${BP__SQ}${BP__PQ}${BP__W}|${BP__PQ}${BP__IN}${BP__PQ}${BP__SQ}${BP__W}"
BP_SPLIT_PAYLOAD+="|${BP__SQ}${BP__IN}${BP__SQ}${BP__DQ}${BP__W}|${BP__DQ}${BP__W}*${BP__DQ}${BP__SQ}${BP__W}"
BP_SPLIT_PAYLOAD+="|${BP__W}${BP__PBS}[A-Za-z0-9-]${BP__PGOES_ON}|${BP__W}${BP__BS}[ac-eg-mo-qsv-zA-Z0-9]"
BP_SPLIT_PAYLOAD+="|[A-Za-z0-9_\"'-]${BP__PBS}${BP__BS}n[A-Za-z\"'\\\\-]"
BP_SPLIT_PAYLOAD+="|${BP__DOLLAR}"
bp_holds_split() {   # $1 = a payload, or a command; $2 = command when $1 is known to be one
  local LC_ALL=C
  if [ "${2:-}" != command ] && [[ "$1" =~ ^[[:space:]]*\{[[:space:]]*\" ]]; then
    case "$1" in
      *'"tool_'*)
        case "$1" in
          *[\'\\]*) [[ "$1" =~ $BP_SPLIT_PAYLOAD ]] ;;
          *) [[ "$1" =~ $BP__PBARE ]] ;;
        esac
        return ;;
    esac
  fi
  case "$1" in *[\'\"\\]*) ;; *) return 1 ;; esac
  [[ "$1" =~ $BP_SPLIT_COMMAND ]]
}
bp__holds_braces() {   # $1 = a payload, or a command
  case "$1" in *'{'[!\"]*) ;; *) return 1 ;; esac
  # A payload can carry a byte that is not UTF-8, and under a UTF-8 locale =~ reads nothing past
  # one, so the pattern is asked bytewise, as the shells expand a pair. It misses no pair the
  # session's locale would find: no byte of a longer character is a blank, a quote or a brace.
  # The setting ends with the function, so the caller's locale is as it was.
  local LC_ALL=C
  [[ "$1" =~ $BP_PAIR ]]
}
bp_holds_pair() {   # $1 = a payload, or a command; $2 = command when $1 is known to be one
  bp__holds_braces "$1" || bp_holds_split "$1" "${2:-}"
}
