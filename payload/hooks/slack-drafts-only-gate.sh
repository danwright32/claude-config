#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# slack-drafts-only-gate.sh
# Claude Code PreToolUse(Bash|mcp__.*slack.*|mcp__.*Slack.*) hook: refuse every Slack send or schedule,
# so a session can only save drafts (claude-config#2302). The tools in that line are where the settings
# register it, and test-hook-coverage.sh holds them to it (#413). Two spellings rather than a
# bracketed class, because that check reads each declared pattern as a tool name its matcher must
# match, and a class never matches its own text.
#
# On 2026-11-05 two sessions on the work MacBook each posted a Slack reply after Dan picked a "Post"
# option in a picker, and he did not know either had gone out; one had reworded the text after he
# chose, so what posted was never shown to him. Dan: "it should only ever save as draft in slack,
# never send directly." The rule in CLAUDE.md alone did not stop it: a rule that lives only in a
# prompt is a hope (L27).
#
# The rule and its message live in slack_drafts_only_gate.py; this is the wrapper. It refuses:
#   * slack_send_message, slack_schedule_message (and slack_post_message, slack_reply_to_thread) from
#     ANY tool whose name holds "slack": the Slack plugin, the claude.ai connector, and one added later.
#     slack_send_message_draft and every reading tool pass.
#   * a Bash command that makes the request: curl, wget and the like aimed at chat.postMessage,
#     chat.scheduleMessage, chat.postEphemeral, chat.meMessage or hooks.slack.com; inline code or a
#     script fed on stdin holding one; a script file the command runs that holds one (a project's own
#     alert scripts too), by any path and behind any runner (sudo, env, rtk, nohup, xargs, find
#     -exec); a package script (npm run, pnpm, yarn) whose package.json command posts, read with the
#     words after the script's name, so a file handed to it is judged as one handed to npx is (#3143).
#     Since #3251 also: the files a pattern handed to a runner matches (npx playwright test
#     'tests/*.spec.js'); a package script run through a workspace selector (pnpm --filter, npm -w,
#     yarn workspace), in each folder it chooses; the files a package script's own command hands a
#     bare runner; and a shell whose code or script is named another way: /dev/stdin as the script,
#     $SHELL as the program, a line read and then run, a command xargs builds from its input, and
#     \$( ) in a double quoted string. Where one of those cannot be read, the typed command is
#     refused as unread.
#     A command that only mentions an endpoint (grep, echo, a test) passes.
#   The one script let through to post is /nudge, skills/nudge/nudge.py beside this hooks folder by
#   its real path (it posts as Nudge Bot, never as Dan, and runs only when he types it; his choice,
#   2026-11-05). A copy of it anywhere else is refused. There is no override variable, on purpose.
#   One call is let through without being read: one that is the installed no network wrapper,
#   no-network-run.sh in this folder by that same real path test, and the command it runs, and
#   nothing else, with one `cd <folder> &&` in front at most and nothing after the command's own
#   words. What runs under it has no network access while it runs there, so it cannot post
#   whatever it is (Dan, 2026-11-18: "Yes, any command", claude-config#3173; the rule, and what
#   the route does not contain, are in lib/no-network-route.py). A copy of the wrapper, the
#   wrapper behind a variable, a word of the shell's own or another program, in a loop or a
#   script, with a second command, a pipe or a second line after it, or in a call holding any
#   character but printable ASCII, a tab and a newline, is judged as any other script is.
#
# Why a hook and not a permissions deny list: claude-sync carries the hooks block to both Macs and
# leaves each Mac's permissions alone, so a deny entry would need a new sync feature, while this is
# enforced on both by what already travels. A hook refuses each call; it does not take the tool out
# of the session's list as a deny entry would.
#
# Fails CLOSED. A payload it cannot read that names a send route is refused (lib/push-scope.sh
# ps_unparsed_refuse, #1922); one naming none passes, as every refusing gate does, and so does an
# empty one. python3 missing or crashing on a call it would judge is refused too: letting a send
# through unjudged is exactly the harm this exists to stop, and the remedy (save a draft) is always
# open. So is a call that reaches a pattern below that picks the calls the rule is started for,
# when that pattern does not compile, the refusal naming it (claude-config#4048).

set -uo pipefail

payload="$(cat 2>/dev/null || true)"
case "$payload" in *[![:space:]]*) ;; *) exit 0 ;; esac

# Case blind from here: an endpoint is chat.postMessage however a session spells it, and a tool name
# could arrive as Slack or slack. Bash 3.2 has nocasematch for case and [[ ]] both.
shopt -s nocasematch

# Every Bash call reaches this hook, so the rest skip the python3 start (about 36 ms with the shell
# reader, measured 2026-11-05) unless the payload could post: it names an endpoint or a Slack tool,
# a script file, an interpreter, pytest (which runs the tests it collects, claude-config#2844), or a
# path run from here. Every imprecision runs the gate rather than
# skipping it: the whole payload is read, cwd and description included.
MARKERS='chat[._](postmessage|schedulemessage|postephemeral|memessage)|hooks\.slack\.com|slack_webhook|slack_(send|schedule|post)_message|slack_reply_to_thread'
SCRIPTS='\.(py|sh|bash|zsh|js|mjs|cjs|ts|mts|rb|pl|php|command)([^A-Za-z0-9_]|$)'
# A shell running a script by name (followed by a space, so the payload's own "tool_name":"Bash" does
# not send every call to python3 under nocasematch; since claude-config#3229 by anything else that ends
# the name too, further down). A package manager, whose scripts are followed.
# Where a command starts (the JSON's "command":", or after ; & | ( { ` or an escaped newline), past
# any NAME=value assignments: a first word holding a slash at all (/abs, ~/x, ./x, bin/x, a leading
# redirect), so a script with no extension is still read; and any runner or reserved word the shared
# reader reads through (sudo, env, rtk, nohup, time, xargs, then, ...), whatever follows it. find's
# -exec runs a command mid line. Lessons review, 2026-11-05, twice: each shape listed here was one a
# narrower list let through unjudged.
# A { opens a group only with a space after it, so the payload's own opening {" is not a command start
# (measured: with a bare { every call went to python3, 0.05 s each).
# A name counts where no letter, digit or _ stands in front of it, and also right after an escaped
# newline, return or tab of the payload's JSON (\\[nrt]): the n of `\nbash post` read as a letter in
# front of bash, so a command on a later line skipped the gate whole (claude-config#3020).
# White space after a start is real or escaped: `\n\tenv bin/post` put an escaped tab between the line
# break and the word, and the start was not seen (lessons review at d06d7aa, claude-config#3020).
START='("command"[[:space:]]*:[[:space:]]*"|[;&|(`]|\{[[:space:]]|\\[nr])([[:space:]]|\\[nrt])*'
RUNS='(^|[^A-Za-z0-9_]|\\[nrt])(python[0-9.]*|pypy[0-9.]*|node|nodejs|ruby|perl|php|deno|bun|bunx|npx|pnpx|npm|pnpm|yarn|tsx|ts-node|osascript|uv|source|pytest|py\.test)([^A-Za-z0-9_.]|$)|(^|[^A-Za-z0-9_]|\\[nrt])(bash|sh|zsh|dash|ksh)[[:space:]]|\./'
RUNS+="|${START}([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*[^[:space:];&|()]*/"
RUNS+="|${START}(sudo|doas|env|rtk|command|exec|nohup|nice|time|timeout|gtimeout|caffeinate|stdbuf|xargs|if|then|else|elif|do|while|until|!|\\.)([[:space:]]|\$)"
RUNS+='|[[:space:]]-(exec|execdir|ok|okdir)[[:space:]]'
# NODE_OPTIONS set for any program, which loads the modules it names in every node that program
# starts (claude-config#2912).
RUNS+='|NODE_OPTIONS'
# PYTHONWARNINGS or PYTHONSTARTUP set for any program, which has every python3 that program starts
# import a module or run a file (claude-config#3600).
RUNS+='|PYTHONWARNINGS|PYTHONSTARTUP'
# eval, which runs text it is handed: `eval "$(cat cmd.txt)"` names no script, shell or interpreter,
# so it went unjudged whatever the file held (claude-config#3020).
RUNS+='|(^|[^A-Za-z0-9_]|\\[nrt])eval([^A-Za-z0-9_.]|$)'
# A shell a pipe feeds its code (`cat post.sh | sh`, ending the command, so no space follows it), and
# curl handed a config file, which is the request it describes (claude-config#2887). Under nocasematch
# -K also matches curl's -k, which only sends that call to python3.
RUNS+='|\|&?[[:space:]]*(bash|sh|zsh|dash|ksh)([^A-Za-z0-9_.-]|$)'
# A shell that closes a ( ), which no space follows either: inside a process substitution it reads
# what feeds that (`cat post > >(bash)`), and with a file of no extension nothing else in the payload
# sent the call to python3 (claude-config#3213).
RUNS+='|(^|[^A-Za-z0-9_]|\\[nrt])(bash|sh|zsh|dash|ksh)([[:space:]]|\\[nrt])*\)'
# A shell's name with anything after it that cannot carry the name on, a redirection, a ; or & or |,
# a quote, the end of the command: `bash<post`, `cat post | { true; bash; }` and `exec < post; bash`
# each named a shell with no space after it, so with a file of no extension the call never reached
# python3 (claude-config#3229). A double quote after the name counts only where none stands right
# before it: the payload's own "tool_name":"Bash" has one on both sides, and would otherwise send
# every call there. The one command that leaves out is a shell's bare name as the whole command,
# which nothing in the command feeds.
RUNS+='|(^|[^A-Za-z0-9_]|\\[nrt])(bash|sh|zsh|dash|ksh)([^A-Za-z0-9_."-]|$)'
RUNS+='|(^|[^A-Za-z0-9_"]|\\[nrt])(bash|sh|zsh|dash|ksh)"'
# A command whose first word holds a $, a backquote, a quote or a backslash (claude-config#3251):
# `$SHELL posts`, `$(cat posts)`, `read -r l < posts; $l`, `b\ash posts` and `b''ash posts` name no
# shell, script or interpreter as written, so with a file of no extension the call never reached
# python3. In the payload's JSON a double quote is \" and a backslash \\; the \n, \r and \t of a
# line break or a tab are no part of a word, so the word is read up to its first backslash.
RUNS+="|${START}([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*[^[:space:];&|()'\\\\\$\`]*('|\\\\\\\\|\\\\\"|\\\$|\`)"
RUNS+='|(^|[^A-Za-z0-9_]|\\[nrt])curl(ie)?[[:space:]](.*[[:space:]])?(-[A-Za-z]*K|--config)'
# curl also reads a default config unless -q is its first word (claude-config#2893): so any curl
# call goes to python3 while one of the places curl reads one from holds a file, and so does a call
# that sets a variable placing them or names a curlrc (a write that leaves one naming an endpoint).
for curl_dir in "${CURL_HOME:-}" "${XDG_CONFIG_HOME:-}" "${HOME:-}" "${HOME:+$HOME/.config}"; do
  if [ -n "$curl_dir" ] && { [ -e "$curl_dir/.curlrc" ] || [ -e "$curl_dir/curlrc" ]; }; then
    RUNS+='|(^|[^A-Za-z0-9_]|\\[nrt])curl(ie)?([^A-Za-z0-9_.-]|$)'
    break
  fi
done
RUNS+='|(^|[^A-Za-z0-9_]|\\[nrt])(CURL_HOME|XDG_CONFIG_HOME|HOME)=|curlrc'
# Under a UTF-8 locale bash's =~ stops at a byte that is not UTF-8, so a word after one would read as
# absent and the call would pass unjudged (claude-config#1885); the C locale is tried as well.
# Its answer is the last =~'s: 0 for a match, 1 for none, and 2 for a pattern that does not compile.
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

couldnt() {
  printf 'BLOCKED: slack-drafts-only-gate.sh could not judge this call (%s), so whether it sends a Slack message was not checked, and a send is the one thing this gate exists to stop (claude-config#2302). To put a message in Slack, call slack_send_message_draft with the same channel and thread, then tell Dan where the draft is. If this call does not touch Slack, the gate itself is broken: say so to Dan.\n' "$1" >&2
  exit 2
}

# payload_names <MARKERS, SCRIPTS or RUNS>: whether that pattern names the payload. A pattern that
# does not compile matches nothing, which would read as a call the rule need not be started for
# and pass every call only that pattern names, so the call is refused, naming the pattern
# (claude-config#4048). Every match in this file is made here, so none reads that fault as a miss.
# payload_match stays the one line every hook holds (test-payload-match-locale.sh), so the three
# answers are told apart here.
payload_names() {
  payload_match "$payload" "${!1}"
  case "$?" in 0) return 0 ;; 1) return 1 ;; esac
  couldnt "its own pattern $1 does not compile as a regular expression, so no call can be matched against it until the lines that build $1 in ${BASH_SOURCE[0]} are repaired"
}
if ! { payload_names MARKERS || payload_names SCRIPTS || payload_names RUNS; }; then
  exit 0
fi

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"

# The shared reader cleans the payload before python3 parses it: a lone surrogate escape survives the
# parse and raises when written back out (claude-config#1944). It is optional: without it the payload
# is read as it came, and an unreadable one is judged by the plain match below.
have_scope=""
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && { have_scope=1; payload="$(ps_clean_payload "$payload")"; }

command -v python3 >/dev/null 2>&1 || couldnt "python3 is not on the PATH"

# String hashing fixed, so the gate iterates its sets in the same order on every run and a judgement
# it keeps is the one a fresh run would make: the cache keeps and uses nothing otherwise (#2965).
out="$(printf '%s' "$payload" | GATE_DIR="$HOOK_DIR" PYTHONHASHSEED=0 python3 "$HOOK_DIR/slack_drafts_only_gate.py" 2>&1)"
rc=$?
verdict="${out%%$'\n'*}"
detail=""
case "$out" in *$'\n'*) detail="${out#*$'\n'}" ;; esac

if [ "$rc" -ne 0 ]; then
  couldnt "slack_drafts_only_gate.py failed, rc=$rc: ${out//$'\n'/ }"
fi

# What to do instead, for a call the gate could not judge in time that runs the merge helper
# (claude-config#2576). On 2026-11-09 no merge through lib/merge-when-ready.sh could start on the work
# MacBook, and a session retried the same line seven times: the refusal named no other way to merge.
# The other merge gates (block-red-merge.sh, pr-review-gate.sh) still judge the direct merge.
merge_instead() {
  case "$payload" in *merge-when-ready.sh*) ;; *) return 0 ;; esac
  printf '%s\n' 'This call runs merge-when-ready.sh, so do not retry it in a loop. If one more try is refused the same way, merge the pull request without the helper once every check on it is green: gh pr merge <number> --repo <owner>/<repo> --squash, with no --delete-branch (the helper deletes a branch only after moving the pull requests stacked on it), then confirm with gh pr view <number> --repo <owner>/<repo> --json state, and tell Dan the helper could not be started and the branch is still there.' >&2
}

case "$verdict" in
  allow) exit 0 ;;
  refuse) printf '%s\n' "$detail" >&2; exit 2 ;;
  outoftime) printf '%s\n' "$detail" >&2; merge_instead; exit 2 ;;
  unreadable)
    # The words a send route is written in, matched case blind (nocasematch above).
    if [ -n "$have_scope" ]; then
      ps_unparsed_refuse "$payload" slack-drafts-only-gate.sh - "a Slack send" \
        '*chat[._]postmessage*' '*chat[._]schedulemessage*' '*chat[._]postephemeral*' '*chat[._]memessage*' \
        '*hooks.slack.com*' '*slack_webhook*' '*slack_send_message*' '*slack_schedule_message*' \
        '*slack_post_message*' '*slack_reply_to_thread*'
    fi
    if payload_names MARKERS; then
      printf 'BLOCKED: slack-drafts-only-gate.sh could not read its hook payload as a call (%s), and the payload names a Slack send route, so whether this sends a Slack message could not be checked (claude-config#2302, #1922). Save a draft with slack_send_message_draft instead.\n' "$detail" >&2
      exit 2
    fi
    exit 0
    ;;
  *) couldnt "slack_drafts_only_gate.py said nothing it should: ${out//$'\n'/ }" ;;
esac
