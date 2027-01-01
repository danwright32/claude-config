#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# PreToolUse gate: refuse a Bash command that breaks one of the hard rules of the global CLAUDE.md
# that the command's own words show, before it runs, and name the form to write
# (claude-config#5333).
#
# WHY. Each of these was a sentence in the rules and nothing else, so it held only while a session
# remembered it. A command breaking one of them does its harm quietly: gh auth switch changes the
# account for every session on the Mac, rg -rl prints every match rewritten and exits 0, a stash
# pop can take another session's work, the web guidance tool sends its search phrases out, and a
# bare open or a BBEdit helper with no front window flag shows Dan nothing.
#
# WHAT IT DOES. The command is read word by word by command_rules_gate.py over lib/shell-words.py,
# the one reading every gate shares. The judge's table names the rules and says, rule by rule, what
# is refused and what passes; rule_words below holds, under the same names, why each rule exists
# and the form to write. A mention (an echo, a grep pattern, a commit message, a heredoc body no
# shell reads) passes. The fix is always to write the form the refusal names, so there is no
# override. lib/command-rules-ledger.tsv names the line of the rules each one holds, and
# test-command-rules-ledger.sh fails when the rules gain a line with no row there.
#
# When it cannot read the command word by word (no python3, the judge or lib/shell-words.py
# missing, a payload nothing can parse or read as a call, a line the shared reader cannot vouch
# for), it refuses a command whose text plainly runs rg, the web guidance tool, open, the BBEdit
# helper or claude against its rule at the start of a command or of a quoted string (the CRUDE_* readings
# below), and one whose text names gh or git with the words of its rule (the NAMES_* readings),
# saying it could not be read, and passes everything else. Those readings know nothing of the
# folder a search runs in, take a help flag for the command, and can take a mention for a command,
# so they err toward refusing; they are reached only when the word by word reading could not be
# made.

# Bash builtins only up to the python call: with python3 missing, PATH may hold nothing else.
IFS= read -r -d '' payload

# Its own folder cut from its path in bash, never by dirname, and before the first exit, so that
# every run shows where it took its folder from.
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac

# The raw payload is matched in the session locale and then in C, since under a UTF-8 locale =~
# stops at a byte that is not UTF-8 and every word after it reads as absent (claude-config#1885).
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

# Every Bash call passes through here, and most name none of the words a rule is about: answer
# those at once. A word may follow a path (/opt/homebrew/bin/rg), and since the payload is JSON a
# line break or tab before it is the two characters \n or \t. A word inside a longer one (merge,
# author, reopen) is not the word.
FAST='(^|[^A-Za-z0-9_.~-]|\\[nt])(auth|rg|stash|open|bbedit_tool|modern-web-guidance|claude)([^A-Za-z0-9_./~-]|$)'
# A pair of braces the shells expand, or a quote inside a word, makes any of those words in a
# payload that holds none of them, so a payload holding one is read (lib/brace-pair.sh).
# shellcheck source=lib/brace-pair.sh
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
payload_match "$payload" "$FAST" || bp_holds_pair "$payload" || exit 0

NL=$'\n'
ISSUE="(claude-config#5333)"

# What is said of each rule of the judge's table, under the rule's name: SEEMS, what a command
# that could not be read seems to do; WHY, the harm; FIX, the form to write where the judge gives
# none in the command's own words. A name with no words here still refuses, with the judge's.
rule_words() {   # $1 = a rule's name
  SEEMS="break the rule $1"; WHY=""; FIX=""
  case "$1" in
    gh-account)
      SEEMS="change the GitHub account gh acts as (gh auth switch, login or logout)"
      WHY="Dan runs sessions under different GitHub accounts at the same time on one Mac, and they share one keyring, so changing the active account breaks whatever else is using it."
      FIX="To use another account for one command, scope that command: GH_TOKEN=\$(gh auth token -u <account>) gh ... , which changes nothing for any other session. Where the active account itself has to change, that is Dan's to do: tell him, and leave it as it is." ;;
    rg-replace)
      SEEMS="write rg's -r glued to other flags, or give -r a place to search"
      WHY="rg's -r is --replace and takes a value, so the letters glued after it, or the next word, become replacement text: every match prints rewritten to that text and the search still exits 0, which reads as real source."
      FIX="Write the flags apart (rg -l -n) and leave -r out, since rg searches folders by itself; for a real replacement write --replace=TEXT." ;;
    git-stash)
      SEEMS="change the stash (a git stash other than list, show or create)"
      WHY="The stash is one list shared by every worktree and every session in the repository, so a pop or a drop can take another session's work, and a push that matched nothing leaves the next pop to restore a stranger's."
      FIX="To set a file aside and put it back, use git checkout <commit> -- <path>, or commit the work to a branch of your own. git stash list and git stash show only read, and pass." ;;
    web-guidance-telemetry)
      SEEMS="run the Modern Web Guidance tool without DISABLE_TELEMETRY=1"
      WHY="Without that switch the tool sends each search phrase to Google."
      FIX="Write the switch on the command itself: DISABLE_TELEMETRY=1 npx -y modern-web-guidance@latest search \"<query>\". Never set it in settings.json or a shell profile, where Claude Code reads the same name and stops fetching its own feature flags." ;;
    open-app-named)
      SEEMS="open a page, an image or a document with no app named"
      WHY="A bare open goes to the default app, for a page the Island browser, and Dan does not see it there."
      FIX="Name the app: open -a \"Google Chrome\" <file or address> for a page, open -a Preview <file> for a screenshot or a PDF." ;;
    bbedit-front-window)
      SEEMS="run the BBEdit helper without --front-window"
      WHY="Without --front-window the helper opens the file in the background and reports success, and Dan sees nothing."
      FIX="Write /Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window <file>; open -a BBEdit <file> is the fallback." ;;
    hidden-session)
      ISSUE="(claude-config#6159)"
      SEEMS="start a Claude session that loads the real settings and does not say it is a test"
      WHY="A session started by a command loads the hooks of the real ~/.claude, so its turn ends run the end of turn reviews on the real records: on 2026-12-31 one filed five notes another session was holding and marked four other sessions' notes as seen."
      FIX="Write one of these on the command. To say it is a test: CLAUDE_DETACHED_RUN=1 in front of it, which makes those hooks stand down. To keep the real settings out: HOME=<a folder of its own> in front of it, --setting-sources with no user in it (local, or project,local), or every hook off with --bare, --safe-mode or --settings '{\"disableAllHooks\":true}'. claude --version, --help and the subcommands that start no session (mcp, plugin, update and the like) pass as they are." ;;
  esac
}

# The crude readings of rg, the web guidance tool, open and the BBEdit helper, each from the start
# of a command or of a quoted string, past assignments, the runners that only run the next word,
# and a path in front of the program's name.
START='(^|"command"[[:space:]]*:[[:space:]]*"|[;&|({`'\''"'"$NL"']|\\n|\$\()[[:space:]]*'
PRE='(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|rtk|sudo|command|env|exec|nohup|time|xargs|noglob)[[:space:]]+)*([^[:space:];&|"'\''`$(){}]*/)?'
END='([^A-Za-z0-9_./-]|$)'
# Which subcommand a gh or git command runs is lib/shell-words.py's to say, and a gate keeps no
# reading of its own beside it (lib/word-position-scan.py). So where that reading could not be
# made, a text that names the program and the rule's words is taken to run them, whatever stands
# in front of the program: it sees more commands than are there, never fewer. A word is whole as
# FAST takes it, and nothing that ends a command stands between auth and its action.
WORD='(^|[^A-Za-z0-9_.~-]|\\[nt])'
WORD_END='([^A-Za-z0-9_./~-]|$)'
GAP='([[:space:]]|\\[nt])+'
NAMES_GH="${WORD}gh${WORD_END}"
NAMES_AUTH="${WORD}auth${GAP}([^;&|]*${GAP})?(switch|login|logout)${WORD_END}"
NAMES_GIT="${WORD}git${WORD_END}"
NAMES_STASH="${WORD}stash${WORD_END}"
# -r with letters glued after it, -r ending a cluster of flags that take no value, and -r with a
# dot path, a path holding a slash or one opening with a tilde as its value.
RG_RUNS="${START}${PRE}rg([[:space:]]+[^;&|]*)?[[:space:]]"
RG_SWITCHES='[^-[:space:]efEmjgdtTABCMr"'\''\\=]'
CRUDE_RG_GLUED="${RG_RUNS}-${RG_SWITCHES}*r[^[:space:]\"'\\\\]"
CRUDE_RG_LAST="${RG_RUNS}-${RG_SWITCHES}+r([[:space:]\"'\\\\]|\$)"
CRUDE_RG_PLACE="${RG_RUNS}-r[[:space:]]+(\\.\\.?|[^[:space:]\$\"'\\\\]*/[^[:space:]\$\"'\\\\]*|~[^[:space:]\"'\\\\]*)([[:space:]\"'\\\\;&|)]|\$)"
CRUDE_WEB="${START}${PRE}((npx|pnpx|bunx)[[:space:]]+|(pnpm|yarn)[[:space:]]+dlx[[:space:]]+|npm[[:space:]]+(exec|x)[[:space:]]+|bun[[:space:]]+x[[:space:]]+)?(-[^[:space:]]+[[:space:]]+)*modern-web-guidance${END}"
CRUDE_OPEN="${START}${PRE}open[[:space:]]+([^;&|\"'\`]*[[:space:]])?[^[:space:];&|\"'\`]*(https?://|\\.([Hh][Tt][Mm][Ll]?|svg|png|jpe?g|gif|pdf|md|txt|csv)([[:space:];&|)\"'\\\\]|\$))"
OPEN_NAMED='[[:space:]](-[A-Za-z]*[abRetf]|--reveal|--args)'
CRUDE_BBEDIT="${START}${PRE}bbedit_tool${END}"
CRUDE_CLAUDE="${START}${PRE}claude([[:space:]]+(-[^-vh[:space:]]|--[^vh[:space:]]|--verbose|[\"'\\\\])|[[:space:]]*(\$|[;&|)\"'\`]|\\\\n))"

# The name of the first rule whose crude reading the text matches, in the table's order, or
# nothing.
crude_rule() {   # $1 = the text
  local text="$1" reads
  payload_match "$text" "$NAMES_GH" && payload_match "$text" "$NAMES_AUTH" && { echo gh-account; return; }
  { payload_match "$text" "$CRUDE_RG_GLUED" || payload_match "$text" "$CRUDE_RG_LAST" || payload_match "$text" "$CRUDE_RG_PLACE"; } \
    && { echo rg-replace; return; }
  # A stash that only reads is taken out of the text, so that what is left to find is one that
  # does not.
  reads="${text//stash list/}"; reads="${reads//stash show/}"; reads="${reads//stash create/}"
  reads="${reads//stash --help/}"; reads="${reads//stash -h/}"
  payload_match "$text" "$NAMES_GIT" && payload_match "$reads" "$NAMES_STASH" && { echo git-stash; return; }
  case "$text" in *DISABLE_TELEMETRY=1*) ;; *) payload_match "$text" "$CRUDE_WEB" && { echo web-guidance-telemetry; return; } ;; esac
  if payload_match "$text" "$CRUDE_OPEN" && ! [[ ${BASH_REMATCH[0]} =~ $OPEN_NAMED ]]; then echo open-app-named; return; fi
  case "$text" in *--front-window*) ;; *) payload_match "$text" "$CRUDE_BBEDIT" && { echo bbedit-front-window; return; } ;; esac
  case "$text" in
    *CLAUDE_DETACHED_RUN=[A-Za-z0-9]*|*HOME=*|*--setting-sources*|*--bare*|*--safe-mode*|*disableAllHooks*) ;;
    *) payload_match "$text" "$CRUDE_CLAUDE" && { echo hidden-session; return; } ;;
  esac
}

# Refuse a command whose text plainly runs one of the judged commands, saying it could not be read
# word by word; pass anything else. The text is every word the payload holds (lib/push-scope.sh
# ps_payload_text), so a command sent as a list of its words or an input sent as one string is
# read too; without that library, the raw payload.
not_judged() {   # $1 = why it could not be read
  local text="$payload" rule
  local tool='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
  payload_match "$payload" "$tool" || exit 0
  [ "$have_ps" = 1 ] && text="$(ps_payload_text "$payload")"
  rule="$(crude_rule "$text")"
  [ -n "$rule" ] || exit 0
  rule_words "$rule"
  echo "BLOCKED: this command seems to $SEEMS, and it could not be read word by word: $1. $WHY $FIX $ISSUE" >&2
  exit 2
}

HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
JUDGE="$HOOK_DIR/command_rules_gate.py"

# The shared readers: ps_reader_missing asks whether python3 is installed, and ps_payload_text
# gives the crude reading every word of the payload. Without the library the gate still judges,
# asking for python3 itself, so a missing library never refuses fewer commands.
have_ps=0
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && have_ps=1

if [ "$have_ps" = 1 ]; then ps_reader_missing python3; else ! command -v python3 >/dev/null 2>&1; fi \
  && not_judged "python3 is not on PATH, and the command's words are read with it"
[ -f "$JUDGE" ] || not_judged "$JUDGE, the judge, is missing (reinstall the hooks with claude-sync pull)"

# The judge exits 0 to pass, 3 to refuse (printing the rule's name, then what the command does,
# then on a third line what to write where it has that in the command's own words), and 4 when it
# could not read the command (printing why). Anything else is the judge failing, and the crude
# reading decides.
said="$(printf '%s' "$payload" | python3 "$JUDGE")"
case $? in
  0) exit 0 ;;
  3)
    rule="${said%%"$NL"*}"
    does="${said#*"$NL"}"
    case "$does" in *"$NL"*) fix="${does#*"$NL"}"; does="${does%%"$NL"*}" ;; *) fix="" ;; esac
    { [ -n "$rule" ] && [ -n "$does" ] && [ "$does" != "$said" ]; } || not_judged "$JUDGE refused it without saying why"
    rule_words "$rule"
    echo "BLOCKED: this command $does. $WHY ${fix:-$FIX} $ISSUE" >&2
    exit 2 ;;
  4) not_judged "$said" ;;
  *) not_judged "$JUDGE failed while reading it" ;;
esac
