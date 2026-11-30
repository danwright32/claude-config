#!/usr/bin/env bash
#
# push-scope.sh: shared helpers for hooks that act on a `git push`.
#
# Sourced, never executed. Holds the things every push hook has to work out for
# itself, so they exist once rather than once per hook:
#   ps_is_git_push: is this command actually a push (leading tokens, not a
#                      substring, so an `echo "git push"` cannot trigger a hook)
#   ps_repo_dir: which repository the push is about, refusing a command whose pushes run in
#                      more than one (claude-config#1062)
#   ps_repo_dirs: every distinct repository the command's pushes run in, for a caller that
#                      can act on each
#   ps_cd_target: the directory the cds before an action moved its shell to, which the
#                      merge gates read too (lib/merge-target.sh, claude-config#463, #1017)
#   ps_commit_in_chain: does the same command commit before pushing? PreToolUse
#                      runs BEFORE the command, so a `git add … && git commit … &&
#                      git push` has nothing in history yet and the pending work
#                      must be folded in. A `git merge --continue` is a commit too
#                      (claude-config#3081), and either may be written straight after a
#                      bracket or a backquote (claude-config#3091).
#   ps_add_scope / ps_pending_files: what that pending commit will take beyond
#                      the index, as a scope word or as the files themselves
#   ps_add_takes_all: does a git add in the command take more than it names
#   ps_base_ref: the ref a push is judged against
#   ps_merge_base / ps_pending_base / ps_pushed_base: where the range starts, one
#                      per situation a push hook meets (the contract is above them)
#   ps_merged_apart: what that range is diffed from once a merge of the default branch is set
#                      apart, so a branch answers only for its own lines (claude-config#3015)
#   ps_pending_merge_of_default: does the command's commit conclude a merge of the default branch
#                      still in progress, which nothing can set apart before that commit exists, so
#                      push-scope-notice.sh refuses the push for every gate (claude-config#3062)
#   ps_unread_commit_route: does the command run, before a push, a git command that makes commits
#                      no gate can read before it runs (rebase, cherry-pick, revert, am, a merge of
#                      a named branch, pull), which push-scope-notice.sh refuses the same way
#                      (claude-config#3092)
#   ps_unread_move_or_stage: does the command run, before a push, a git command that makes no
#                      commit and still changes what the push sends: one that moves the branch
#                      (checkout, switch, reset), or one that changes the index by a route other
#                      than git add ahead of a commit (stash pop, apply --index, rm), which
#                      push-scope-notice.sh refuses the same way (claude-config#3098)
#   ps_unread_write:   does the command run something that may write a file, then stage, commit
#                      and push, so that what it writes goes out with no gate having read it, which
#                      push-scope-notice.sh refuses the same way (claude-config#3113)
#   ps_unread_push_source: does a push name, as what it sends, something other than the branch
#                      checked out that the gates did not read (commits neither this branch nor
#                      the remote has, a name that cannot be resolved, or one the command moves
#                      first), which push-scope-notice.sh refuses, each kind with its own sentence
#                      (claude-config#3112)
#   ps_push_to_held_branch: does a push send this worktree's commits to the branch name another
#                      worktree has checked out, without building on that branch's own commits,
#                      which push-scope-notice.sh refuses (claude-config#3338)
#
# Each function is defined exactly once. test-push-scope.sh fails on a second
# definition, because bash keeps the last one without a word (claude-config#440).
#
# Every function is pure: it reads its arguments and echoes or returns, touching
# no globals, so a caller can use one without inheriting the others. The one
# exception is the reading of a command (ps__read, claude-config#1040), kept per
# command so one hook asking several questions reads it once; see its comment.

# The exit with which the six questions push-scope-notice.sh asks (ps_pending_merge_of_default,
# the four ps_unread_ ones and ps_push_to_held_branch) answer no (claude-config#3120). It was 1, which is also what bash
# gives for a crash inside one (an unbound variable under set -u, a last command that fails where
# no return follows; measured on bash 3.2.57), so the hook read a crashed question as no and let the
# push through. This is a code no crash inside them gives: bash's own errors are 1, 2, 126, 127 and
# 128 and over, the commands they end on (test, git, grep, awk, python3) give 1, 2 or 128 and over,
# and the helpers they call give 0 to 3. Any exit but 0 and this one is a refusal there.
PS_NO=10

# ---- taking the hook payload off stdin, legible to every reader (claude-config#1944) ----
# jq 1.7.1, the Mac's jq, rejects a WHOLE payload holding one lone surrogate escape: \ud800 with no
# low half after it, or a low half with no high one before it ("Invalid \uXXXX\uXXXX surrogate pair
# escape", exit 5). Any tool input can carry one (an emoji cut in half is enough), and every gate that
# read its payload with jq then read nothing: six merge gates let gh pr merge through, measured on
# 2026-10-30. python3 reads the escape, and then raises on whichever .encode() or print meets it.
#
# So the payload is cleaned once, where it is taken off stdin, before anything parses it: each lone
# surrogate escape becomes �, the rule #1900 applied to a byte that is not UTF-8, and the text
# every reader then sees is the same. A whole pair is left alone, and so is "\\ud800", which is an
# escaped backslash followed by text. Only an escape is changed on purpose: a byte that is not UTF-8
# passes through python3's half as it was, for whichever reader takes it next to replace (#1900),
# and jq's half, which reads the text as UTF-8, makes it U+FFFD itself, as jq parsing it would.
#
#   ps_read_payload           stdin = the payload; prints it cleaned. A hook's capture is
#                             payload="$(ps_read_payload)", in place of payload="$(cat)".
#   ps_clean_payload <text>   prints <text> cleaned. ps_parse_payload runs it too, for a caller
#                             holding a payload taken some other way.
#
# The cleaning reads what jq or python3 can read, like ps_parse_payload: python3 first, which keeps
# every byte as it was, then jq reading the text raw. With neither, the text is handed back as it
# came, and ps_reader_missing says why nothing can read it. A text that cannot hold the escape at all,
# which is nearly every payload, never starts either: a bash pattern decides that.
#
# Both halves find the escapes the way JSON does, which is the whole difficulty: a backslash run is
# read in pairs from its start, so "\\ud800" is an escaped backslash and then text, and "\\\ud800" an
# escaped backslash and then an escape. python3 says that with a lookbehind. jq's regex functions are
# quadratic in the number of matches (20,000 escapes took 45 seconds), so its half splits the text on
# escaped backslashes, then each piece on \u, and judges each escape by its neighbours. Each half
# prints only once it has finished, so a reader failing partway cannot leave half a payload in front
# of the next one's whole one; the trailing x keeps a final newline the capture would otherwise drop.
PS_CLEAN_JQ='
def half: .[0:2] | ascii_downcase
  | if IN("d8", "d9", "da", "db") then "high" elif IN("dc", "dd", "de", "df") then "low" else "" end;
def hexed: .[2:4] | test("^[0-9a-fA-F]{2}$");
def fix:
  if index("\\u") == null then . else
    split("\\u") as $s | ($s | length) as $n
    | [range(1; $n) as $i | $s[$i] | {c: ., h: (if hexed then half else "" end)}] as $e
    | def starts($k): $e[$k].h == "high" and ($e[$k].c | length) == 4 and $k + 1 < ($n - 1) and $e[$k + 1].h == "low";
      $s[0] + ([range(0; $n - 1) as $k
        | if starts($k) or ($k > 0 and starts($k - 1)) or $e[$k].h == "" then "\\u" + $e[$k].c
          else "\\ufffd" + ($e[$k].c[4:]) end] | join(""))
  end;
(split("\\\\") | map(fix) | join("\\\\")) + "x"'
ps_clean_payload() {   # $1 = payload text
  local p="${1-}" out
  case "$p" in
    *'\u'[dD][89abcdefABCDEF]*) ;;
    *) printf '%s' "$p"; return 0 ;;
  esac
  if command -v python3 >/dev/null 2>&1; then
    out="$(printf '%s' "$p" | python3 -c '
import re, sys
pat = re.compile(rb"(?<!\\)((?:\\\\)*)\\u([dD][89abAB][0-9a-fA-F]{2}\\u[dD][c-fC-F][0-9a-fA-F]{2}|[dD][89a-fA-F][0-9a-fA-F]{2})")
def fix(m):
    return m.group(0) if len(m.group(2)) > 4 else m.group(1) + b"\\ufffd"
sys.stdout.buffer.write(pat.sub(fix, sys.stdin.buffer.read()) + b"x")' 2>/dev/null)" \
      && [ "${out: -1}" = x ] && { printf '%s' "${out%x}"; return 0; }
  fi
  if command -v jq >/dev/null 2>&1; then
    out="$(printf '%s' "$p" | jq -R -s -j "$PS_CLEAN_JQ" 2>/dev/null)" \
      && [ "${out: -1}" = x ] && { printf '%s' "${out%x}"; return 0; }
  fi
  printf '%s' "$p"
}

ps_read_payload() {   # stdin = the hook payload
  ps_clean_payload "$(cat)"
}

# What a refusing gate does when ps_parse_payload could not read its payload for any other reason
# (claude-config#1922): truncated, an escape JSON does not have, anything neither jq nor python3
# accepts. Most gates ended `parsed="$(ps_parse_payload ...)" || exit 0`, so such a payload was let
# through in silence, which looks exactly like a call with nothing to refuse (L10, L98).
#
# It is #1900's rule for a library that would not load: nothing here can tell which command this is,
# so the raw text decides. A payload naming any one of the gate's words is refused, saying why; any
# other passes as it would have, since refusing every unreadable call would be a gate nobody keeps
# (L36, L54). The gate's override is read from the raw text the same way, so the refusal is never a
# dead end (L109). One helper and one sentence for every gate, rather than a wording per hook (L613).
#
# The words are looked for in ps_payload_text, not the raw text alone (claude-config#2057): JSON that
# parses into a shape no reader here takes as a call (a command as a list of its words, the input as
# one JSON string) holds every word of the command and spells none of them the way a glob looks for,
# so `"git", "commit"` passed a gate looking for git commit.
#
#   ps_unparsed_refuse <payload> <gate file name> <override variable, or -> <what it judges> <glob>...
#     exits: 0 when the call passes, 2 after saying why on stderr. It never returns.
ps_unparsed_refuse() {
  local payload gate="$2" override="$3" judged="$4" w named=""
  payload="$(ps_payload_text "$1")"
  shift 4
  if [ "$override" != "-" ]; then
    case "$payload" in *"$override=1"*) exit 0 ;; esac
  fi
  for w in "$@"; do
    # shellcheck disable=SC2254 # each word is a pattern by design
    case "$payload" in $w) named=1; break ;; esac
  done
  [ -n "$named" ] || exit 0
  printf 'BLOCKED: %s could not read its hook payload as a call (not JSON either jq or python3 reads, or JSON without the command as text where it belongs), and the payload names %s, so whether this command is %s could not be checked. A payload this gate cannot read is not a command with nothing to check (claude-config#1922, #2057).%s\n' \
    "$gate" "${w//\*/}" "$judged" \
    "$([ "$override" != "-" ] && printf ' For this one command: %s=1 <the same command>.' "$override")" >&2
  exit 2
}

# EVERY WORD A PAYLOAD HOLDS, for judging one no reader here could take as a call (claude-config#2057).
# Prints the payload as it came, then, when it parses as JSON, each text value in it on a line of its
# own, each list's text values joined by spaces (a command sent as a list of its words reads as the
# command they make), and the same again inside any text value that is itself JSON (an input sent as
# one string). A gate's degraded judgement looks for its words here, so a payload is never let
# through for spelling them differently from the way the gate looks. It can only add text to look
# in, never take any away: with neither reader, or text that is not JSON, it prints the payload alone.
#
#   ps_payload_text <payload>   prints the text, always returns 0
ps_payload_text() {
  local p="${1-}" more=""
  if command -v python3 >/dev/null 2>&1; then
    more="$(printf '%s' "$p" | python3 -c '
import json, sys
sys.stdout.reconfigure(encoding="utf-8", errors="replace")
out = []
def walk(v, depth):
    if depth > 50:
        return
    if isinstance(v, str):
        out.append(v)
        s = v.strip()
        if s[:1] in ("{", "["):
            try:
                walk(json.loads(s), depth + 1)
            except Exception:
                pass
    elif isinstance(v, list):
        words = [x for x in v if isinstance(x, str)]
        if words:
            out.append(" ".join(words))
        for x in v:
            walk(x, depth + 1)
    elif isinstance(v, dict):
        for x in v.values():
            walk(x, depth + 1)
try:
    walk(json.loads(sys.stdin.buffer.read().decode("utf-8", "replace")), 0)
except Exception:
    pass
sys.stdout.write("\n".join(out))' 2>/dev/null)" || more=""
  elif command -v jq >/dev/null 2>&1; then
    more="$(printf '%s' "$p" | jq -r '
      def words: .. | (strings), (arrays | [.[] | strings] | select(length > 0) | join(" "));
      words, (.. | strings | (fromjson? // empty) | words)' 2>/dev/null)" || more=""
  fi
  printf '%s' "$p"
  [ -z "$more" ] || printf '\n%s' "$more"
  return 0
}

# WHETHER A PAYLOAD CAN BE READ AS A CALL, for a gate with a reader of its own (claude-config#2057).
# Three gates read the payload with their own python3 and took a field that was not text as an
# empty one, and a payload that was not an object as one from nobody, so a list of the command's
# words, or the input sent as one string, was let through in silence as a call with nothing to judge.
# The one rule for them all: a payload is unreadable when it is not a JSON object, when its tool
# input is there and not an object, or when the field the gate judges is there and not text. A field
# that is absent or null is readable, and empty: nothing runs from it.
#
#   ps_payload_unread <payload> [field, default command]
#     returns 0 when the payload cannot be read as a call, 1 when it can
ps_payload_unread() {
  local p="${1-}" f="${2:-command}" rc
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$p" | jq -e --arg f "$f" '
      type == "object" and ((.tool_input == null) or ((.tool_input | type) == "object"
        and ((.tool_input[$f] == null) or ((.tool_input[$f] | type) == "string"))))' >/dev/null 2>&1
    rc=$?
    [ "$rc" -eq 0 ] && return 1
    [ "$rc" -eq 1 ] && return 0
  fi
  printf '%s' "$p" | PS_FIELD="$f" python3 -c '
import json, os, sys
f = os.environ["PS_FIELD"]
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    sys.exit(0)
if not isinstance(d, dict):
    sys.exit(0)
ti = d.get("tool_input")
if ti is None:
    sys.exit(1)
if not isinstance(ti, dict):
    sys.exit(0)
v = ti.get(f)
sys.exit(1 if v is None or isinstance(v, str) else 0)' 2>/dev/null
  rc=$?
  [ "$rc" -eq 1 ] && return 1
  return 0
}

# ---- reading the hook payload, once (claude-config#102) ----
# This lived in five near copies across the hooks, and they had already drifted: three flattened a
# newline into "; " and two did not, which is how claude-config#97 came to live in exactly the
# three that guard a push. A fix applied to one copy was not applied to the others, and nothing
# anywhere reported the difference.
#
# Output is always the command, then a unit separator, then the working directory, whether or not
# the caller wants the second half. One shape means every caller reads it the same way.
#
# THE FIRST SEPARATOR ALWAYS ENDS THE COMMAND (claude-config#2055). Every caller takes the command
# as everything before the first unit separator, about 35 of them, so a command holding a 0x1f of
# its own was cut at that byte and whatever followed it was never judged by any gate. So each 0x1f
# inside the command is written as U+FFFD, the character this library already uses for what it
# cannot carry (#1900, #1944), and no caller has to split any other way. U+FFFD is no word separator
# to the shell or to lib/shell-words.py and no shell syntax, so the command keeps the words and the
# shape the shell gives it: a space would have split a word in two, and dropping the byte would
# have removed a word that stood alone, each changing what a gate reads from what runs. Nothing is
# refused for holding the byte, because a refusal here would reach the many callers whose answer to
# an unread payload is to let it through. The folder is left as it came: it is everything after the
# first separator, so a folder holding the byte is carried whole. test-payload-separator.sh holds
# the contract under each reader and the verdict through each family of gate.
#
# MODE decides what happens to a newline, which is the one thing the callers genuinely differ on:
#   segmented  a newline becomes "; ", because it IS a command separator and the caller is about
#              to ask what each segment starts with. Anything that asks "is this a push" needs it.
#   raw        the command is left exactly as typed, for a caller that searches the whole text
#              rather than splitting it, and would otherwise be shown something the person did
#              not write.
#
# A LINE A BACKSLASH JOINS TO THE NEXT IS JOINED FIRST (claude-config#3470). A backslash and the
# line break after it are gone before the shell reads words. Flattened like any other line break,
# the pair became an escaped ; and a space, so the two lines were one command with a ; among its
# words: `echo ok &&`, the pair, `git push` was no push to any hook reading the segmented form, and
# neither was `git`, the pair, `push`, nor an add, a commit or a gh pr create written the same way.
# So a segmented command holding the pair is flattened by lib/shell-words.py (its flatten mode),
# which takes out each pair the shell removes, leaves one inside single quotes, a comment or a
# heredoc's body as it was, and never hands back a text naming fewer commands than the plain
# flattening does. That needs python3 and the reader's file; with either missing, or a command
# that reader cannot vouch for, the text is flattened as it always was. The pair is found in the
# raw payload first, by every way JSON can spell it, so a command holding none starts nothing more.
#
# WHAT THAT TEXT STILL HIDES IS A SECOND READING, NEVER PART OF THIS ONE (claude-config#3739). See
# ps_both_readings below. In the second run it starts, PS__READING is "second" and the segmented
# form is the second reading alone; everywhere else it is the text above.
ps_parse_payload() {   # $1 = payload JSON  $2 = segmented (default) | raw
  local payload mode="${2:-segmented}" sep out
  case "$mode" in
    segmented) sep="; " ;;
    raw)       sep="" ;;
    # An unknown mode is refused rather than guessed at: guessing here decides whether a gate can
    # see a command at all, and the safe side of that is not a default (L50).
    *)         return 2 ;;
  esac
  # A caller that captured the payload some other way still gets it cleaned (#1944).
  payload="$(ps_clean_payload "${1:-}")"
  if [ "$mode" = segmented ] && [ "$PS__READING" = second ]; then
    out="$(printf '%s' "$payload" | python3 "${PS_SHELL_WORDS:-}" second 2>/dev/null && printf x)" \
      && [ "${out: -1}" = x ] || return 1
    printf '%s' "${out%x}"; return 0
  fi
  if [ "$mode" = segmented ]; then
    case "$payload" in
      *'\\\n'*|*'\\\u000'[aA]*|*'\u005'[cC]*)
        # Printed only once the reader has finished, the x keeping a line break that ends the text.
        if command -v python3 >/dev/null 2>&1 && [ -f "${PS_SHELL_WORDS:-}" ]; then
          if out="$(printf '%s' "$payload" | python3 "$PS_SHELL_WORDS" flatten 2>/dev/null && printf x)" \
            && [ "${out: -1}" = x ]; then
            printf '%s' "${out%x}"; return 0
          fi
        fi ;;
    esac
  fi
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$payload" | jq -j --arg sep "$sep" '
      ((.tool_input.command // "") | if $sep == "" then . else gsub("\n"; $sep) end
        | split("\u001f") | join("\ufffd"))
      + "\u001f" + (.cwd // "")
    ' 2>/dev/null && return 0
  fi
  printf '%s' "$payload" | PS_SEP="$sep" python3 -c '
import os, sys, json
# UTF-8 whatever the locale, as jq writes, so the U+FFFD below is never written as a question mark.
# The program itself is ASCII alone, U+FFFD spelled as an escape: under the C locale on Linux,
# python3 decodes a -c program as ASCII, and a literal one fails to compile (#2055).
sys.stdout.reconfigure(encoding="utf-8", errors="replace")
sep = os.environ.get("PS_SEP", "; ")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    sys.exit(1)
ti = d.get("tool_input") or {}
cmd = ti.get("command") or ""
if sep:
    cmd = cmd.replace("\n", sep)
cmd = cmd.replace("\x1f", "\ufffd")
sys.stdout.write(cmd + "\x1f" + (d.get("cwd") or ""))
' 2>/dev/null
}

# A COMMAND THE SEGMENTED FORM HIDES IS JUDGED BY A SECOND RUN OF THE HOOK (claude-config#3739).
#
# Two shapes hide a command from the text above. The shell runs every command on the line that
# opens a heredoc and reads the body from the next line, and with that line break written as "; "
# no reader can tell it from a ; after the opener: in `cat <<EOF; git push`, the body and EOF, the
# push was the body's first line to every hook. And a backslash and line break inside a string a
# wrapper hands a shell, or inside backquotes, is removed by the shell that reads those and by no
# other, so `bash -c 'git`, the pair and `push'` named no push. lib/shell-words.py's second mode
# writes the command as those shells read it.
#
# That text is never written into the first one, because a gate reads the folder, the range and
# the repository of a push from the whole text it is handed, so a command either text holds
# would change how the gate reads the other's. So the two are judged apart:
#   1. the hook is run on the payload with the first reading alone, the text ps_parse_payload
#      gives for a command that hides nothing, with nothing before or after it. What that run
#      says is this hook's answer whenever it is not a pass, so no refusal of that text is lost;
#   2. only once that run has passed and finished, the hook is run again with the second
#      reading in the first's place. It can turn the pass into a refusal and nothing else.
# The first run is over before the second starts, so nothing the second writes (a record, a
# cached judgement) is there for the first to read.
#
# A hook calls this once, at its top level, before its first `ps_parse_payload ... segmented`,
# with the payload as it read it; test-both-readings.sh fails for a hook that reads the segmented
# form without it. It returns at once, having started nothing, for a payload none of three
# patterns match, which is nearly every one (a pair beside a quote, a backquote or a <; a ; and
# a blank after a << before that line ends; a <, a ; or a blank spelled as an escape of its code
# point). Where one matches, the reader is started once to say whether there is a second
# reading, so a command continued over lines that also holds a quote, a backquote or a < costs
# one start of python3 at each hook though it hides nothing. Under a UTF-8
# locale bash's =~ stops at a byte that is not UTF-8 (claude-config#1885), so the opener's pattern
# is asked again under the C locale, which reads every byte as a character.
#
# The run that does the judging is told which reading it is by PS_READING, "first" or "second"
# and the process id of the hook that started it, and believes it only from its own parent: the
# same words in the environment of any other process change nothing, and a hook that finds them
# there when it has two readings to start cannot tell whether it is already inside one, so it
# does not judge the second. Nor is the second reading judged of a command longer than
# PS__SECOND_MAX: what the library does with a command grows with the square of its length, and
# two runs of a long one end at the hook's time limit, which is a refusal that says nothing.
# That number is a chosen limit, not a measured edge.
#
# The two runs share the one time limit Claude Code gives the hook, which the hook hands over in
# seconds as its registration states it (test-both-readings.sh holds the two equal). The second
# run is given what the first left of it, less PS__READING_RESERVE, and is stopped there: a gate
# with a long wait of its own budgets that wait against the whole limit, and started late it
# would be ended by Claude Code with nothing said. A second run there is no time to start, or
# that does not finish in what it was given, was not judged. Only the shell of that run is
# signalled, so what it started is left to finish, a review a gate detached on purpose among it.
# Where both readings reach what a gate acts on, the gate does that work in each run.
#
# A hook that starts itself again part way through (scanners-before-push.sh runs the rest of
# itself as a second process) is not told there which reading it is judging, since PS_READING is
# believed only from the hook that ps_both_readings started and is taken out of the environment
# once read. That second process judges both readings again, sharing out the whole limit afresh
# though part of it is spent. What bounds it is that hook's own stop over the process it starts.
#
# A second reading that was not judged, for any of the reasons above or below, is never a pass
# and never a run left out with nothing said. A gate that runs before the command refuses it,
# saying why and how to write the command. A hook that runs after the command has nothing left to
# refuse, so it ends on a notice that says the same (ps__after_end), having judged the first
# reading wherever it had somewhere to keep that run's answer.
#
#   ps_both_readings <payload> <limit> [after]   returns 0 to carry on with one reading; otherwise
#                                                 it exits with the answer of the two runs and
#                                                 never returns. A hook registered to run after
#                                                 the command says after, and is then never told
#                                                 the command was refused or should be sent again.
[ "${PS__READING_OF-}" = "$$" ] || { PS__READING=""; PS__READING_OF=$$; }
PS__SECOND_MAX=16384
PS__OPENER_LINE='<<([^\\]|\\[^n])*; '
ps__opener_line() { [[ $1 =~ $PS__OPENER_LINE ]] && return 0; local LC_ALL=C; [[ $1 =~ $PS__OPENER_LINE ]]; }
# A single quote and a backquote, written by their codes so no reader of this file meets one open.
PS__QUOTE=$'\047'; PS__TICK=$'\140'
ps__may_hide() {   # $1 = the cleaned payload
  case "$1" in *'\u003'[cCbB]*|*'\u002'[0]*) return 0 ;; esac
  case "$1" in *'<<'*) ps__opener_line "$1" && return 0 ;; esac
  case "$1" in
    *'\\\n'*|*'\\\u000'[aA]*|*'\u005'[cC]*)
      case "$1" in *"$PS__QUOTE"*|*"$PS__TICK"*|*'<'*|*'\u002'[7]*|*'\u006'[0]*) return 0 ;; esac ;;
  esac
  return 1
}
PS__CHILD=""; PS__WATCH=""
# Kept back from the time limit: the clock counts whole seconds, the stop is looked at once a
# second, and a run that does not end at the first signal is given one more.
PS__READING_RESERVE=3
ps__elapsed() { printf '%s' "$SECONDS"; }   # whole seconds since this hook started
PS__HIDES='this command runs something a plain reading of it hides (a command after a heredoc opener on the same line, or one written across a backslash and line break inside a string handed to a shell or inside backquotes).'
PS__WRITE_IT='Write that command on a line of its own, after the heredoc closing line or outside the quoted string, and send the whole command again: a command that hides nothing is judged once, with the whole time limit (claude-config#3739).'
ps__run_reading() {   # $1 = first | second, a reading of the command, or short | full, a reading of the base (ps_base_readings)  $2 = the hook's file  $3 = the working folder  $4 = the seconds it may take, or nothing for no stop
  local rc
  case "$1" in
    # A run under one reading of the base is told which reading of the command its parent is
    # judging, so it does not start those two again, which hook's reading it is, and the seconds
    # it has before its stop.
    short|full) PS_BASE_READING="$1:$$" PS_BASE_KEPT="$3/kept.$1" PS_BASE_SECONDS="${4-}" PS_BASE_SPLIT_OF="$2" PS_READING="${PS__READING:+$PS__READING:$$}" \
      "${BASH:-/bin/bash}" "$2" < "$3/in" > "$3/out.$1" 2> "$3/err.$1" & ;;
    *) PS_READING="$1:$$" "${BASH:-/bin/bash}" "$2" < "$3/in" > "$3/out.$1" 2> "$3/err.$1" & ;;
  esac
  PS__CHILD=$!
  PS__WATCH=""
  if [ -n "${4-}" ]; then
    # The stop. It sleeps a second at a time with nothing of the hook's open, so a sleep it
    # leaves behind is short and holds no pipe Claude Code is reading. It looks for "over"
    # before it signals, because the process id of a run that has ended can by then belong to
    # some other process.
    ( n=0
      while [ "$n" -lt "$4" ] && [ -d "$3" ] && [ ! -e "$3/over" ]; do sleep 1; n=$((n + 1)); done
      [ -d "$3" ] && [ ! -e "$3/over" ] || exit 0
      : > "$3/late"
      kill -TERM "$PS__CHILD"; sleep 1
      [ -e "$3/over" ] || kill -KILL "$PS__CHILD"
    ) </dev/null >/dev/null 2>&1 &
    PS__WATCH=$!
  fi
  # The shell's own line about a run it saw ended by a signal is no part of the answer.
  { wait "$PS__CHILD"; rc=$?; } 2>/dev/null
  if [ -n "$PS__WATCH" ]; then
    : > "$3/over"
    # Never waited for: a signal that reaches it as it starts can be lost, and it ends by itself
    # within a second of "over" being there.
    kill "$PS__WATCH" 2>/dev/null
    PS__WATCH=""
  fi
  return "$rc"
}
ps__say_reading() {   # $1 = first | second  $2 = the working folder
  cat "$2/out.$1" 2>/dev/null
  cat "$2/err.$1" >&2 2>/dev/null
}
ps__after_note() {   # $1 = the hook's name  $2 = why the second reading was not judged, as a clause
  printf 'NOTICE: %s: %s This hook runs after the command, so the command has already run and nothing here refuses it. What it hides was not judged by this hook, because %s. Do not run the command again on account of this notice (claude-config#3739).' "$1" "$PS__HIDES" "$2"
}
# The one way a hook that runs after the command ends when the second reading could not be
# judged: with the notice, and exit 0. Claude Code hears a hook that exits 0 on standard output
# alone, so the notice is always the one thing printed there: through lib/hook-notice.sh where the
# hook loaded it, carrying what the first run said, and inside the first run's own object where
# it said one (hook_notice_into), since a second object beside it would spoil both. Handed no
# working folder there was no first run, and the notice says the hook did nothing else.
ps__after_end() {   # $1 = the hook's name  $2 = the working folder, or nothing where none could be made  $3 = why, as a clause
  local note first="" merged=""
  note="$(ps__after_note "$1" "$3")"
  if [ -n "$2" ]; then
    cat "$2/err.first" >&2 2>/dev/null
    first="$(cat "$2/out.first" 2>/dev/null)"
  else
    note="$note With nowhere to keep the answer of a run, this hook did nothing else for this command either."
  fi
  printf '%s\n' "$note" >&2
  case "$first" in
    '{'*) if declare -F hook_notice_into >/dev/null 2>&1; then merged="$(hook_notice_into "$first" "$note")" || merged=""; fi ;;
  esac
  if [ -n "$merged" ]; then
    printf '%s\n' "$merged"
    exit 0
  fi
  [ -z "$first" ] || note="$note The hook itself said: $first"
  if declare -F hook_notice_json >/dev/null 2>&1; then hook_notice_json "$note" PostToolUse
  else printf '%s\n' "$note"; fi
  exit 0
}
ps_both_readings() {   # $1 = the payload as the hook read it  $2 = the hook's time limit, in seconds  $3 = after, for a hook that runs after the command
  local payload="${1-}" limit="${2-}" after="${3-}" hook="${BASH_SOURCE[1]-}" clean work rc name used left why="" said over=""
  # Taken out of the environment once read, so nothing this run starts is told it is a reading.
  case "${PS_READING-}" in
    "first:$PPID") PS__READING=first; unset PS_READING; return 0 ;;
    "second:$PPID") PS__READING=second; unset PS_READING; return 0 ;;
  esac
  PS__READING=""
  [ -n "$hook" ] && [ -f "$hook" ] || return 0
  clean="$(ps_clean_payload "$payload")"
  ps__may_hide "$clean" || return 0
  command -v python3 >/dev/null 2>&1 && [ -f "${PS_SHELL_WORDS:-}" ] || return 0
  name="${hook##*/}"
  # Exit 4 is the reader saying there is no second reading. Exit 5 is the reader saying one line
  # holds more commands after its heredoc openers than it rewrites, with that number alone on
  # standard error: a text rewritten only that far would pass whatever stands after it. Any
  # other failure is the reader not saying, which is not a command with nothing hidden.
  said="$(printf '%s' "$clean" | python3 "$PS_SHELL_WORDS" second 2>&1 >/dev/null)"; rc=$?
  [ "$rc" -ne 4 ] || return 0
  if [ "$rc" -eq 5 ]; then
    case "$said" in ''|*[!0-9]*) ;; *) over="$said" ;; esac
  fi
  # A gate that runs before the command refuses where the second reading cannot be judged, and
  # says how to write the command. A hook that runs after it has nothing left to refuse and must
  # not ask for the command again, which would run it twice: there the reason is kept in why,
  # the first reading is judged alone, and the hook ends on a notice.
  [ "$after" = after ] || after=""
  if [ -n "$over" ]; then
    [ -n "$after" ] || {
      printf 'BLOCKED: %s: one line of this command holds more than %s commands after its heredoc openers (or such lines stand more than that deep inside one another'\''s bodies), and %s is as far as the reader that looks for a command hidden on an opener'\''s line rewrites one, so what it hides was not judged. Write the commands that follow a heredoc opener on lines of their own, after the heredoc closing line, and send the whole command again (claude-config#3739).\n' "$name" "$over" "$over" >&2
      exit 2
    }
    why="one line of it holds more than $over commands after its heredoc openers, which is as far as the reader that looks for a command hidden on an opener's line rewrites one"
  elif [ "$rc" -ne 0 ]; then
    [ -n "$after" ] || {
      printf 'BLOCKED: %s: the reader that says whether this command hides another (lib/shell-words.py second) failed with exit %s, so whether it hides one was not judged. Write the command more simply, with nothing after a heredoc opener on its line and no line continued inside a quoted string or backquotes, and send it again (claude-config#3739).\n' "$name" "$rc" >&2
      exit 2
    }
    why="the reader that says whether a command hides another (lib/shell-words.py second) failed with exit $rc"
  fi
  # A limit that is no count of seconds gives nothing to share out. A leading 0 is refused with
  # it, since the arithmetic below would read the number as octal.
  if [ -z "$why" ]; then
    case "$limit" in
      ''|*[!0-9]*|0*)
        [ -n "$after" ] || {
          printf 'BLOCKED: %s: this command has two readings to judge, and this gate did not say how long it may take (it handed ps_both_readings "%s" where its time limit in seconds belongs), so the second could not be given what the first leaves. Nothing was judged. That is a fault in the gate and not in the command. Written with nothing after a heredoc opener on its line and no line continued inside a quoted string or backquotes, the command has one reading and is judged as it always was (claude-config#3739).\n' "$name" "$limit" >&2
          exit 2
        }
        why="this hook did not say how long it may take, which is a fault in the hook" ;;
    esac
  fi
  if [ -z "$why" ] && [ "${#clean}" -gt "$PS__SECOND_MAX" ]; then
    [ -n "$after" ] || {
      printf 'BLOCKED: %s: this command runs something a plain reading of it hides (a command after a heredoc opener on the same line, or one written across a backslash and line break inside a string handed to a shell or inside backquotes), and its payload, at %s characters, is longer than the %s set as the most a gate reads a second time, so what it hides was not judged. Write that command on a line of its own, after the heredoc closing line or outside the quoted string, or send the long text in a command of its own (claude-config#3739).\n' \
        "$name" "${#clean}" "$PS__SECOND_MAX" >&2
      exit 2
    }
    why="its payload, at ${#clean} characters, is longer than the $PS__SECOND_MAX set as the most a hook reads a second time"
  fi
  if [ -z "$why" ] && [ -n "${PS_READING-}" ]; then
    [ -n "$after" ] || {
      printf 'BLOCKED: %s: this command has two readings to judge, and PS_READING is already set in this hook environment by something that is not the hook that started it, so it cannot tell whether it is one of the two runs already. Nothing was judged. Unset PS_READING where Claude Code is started (claude-config#3739).\n' "$name" >&2
      exit 2
    }
    why="PS_READING is already set in this hook environment by something that is not the hook that started it"
  fi
  work="$(mktemp -d "${TMPDIR:-/tmp}/ps-readings.XXXXXX" 2>/dev/null)" && [ -d "$work" ] \
    && printf '%s' "$payload" > "$work/in" || {
    [ -z "${work:-}" ] || rm -rf "$work"
    [ -n "$after" ] || {
      printf 'BLOCKED: %s: this command has two readings to judge and no working folder could be made under %s to hold them, so what it hides was not judged (claude-config#3739).\n' "$name" "${TMPDIR:-/tmp}" >&2
      exit 2
    }
    # Going on by itself here, the hook could say an object of its own after the notice, and
    # two things on standard output are heard as neither. So it ends on the notice.
    ps__after_end "$name" "" "${why:-no working folder could be made under ${TMPDIR:-/tmp} to hold the two readings}"
  }
  # shellcheck disable=SC2064 # the folder is named now, on purpose
  trap "rm -rf '$work'" EXIT
  trap 'kill -TERM "$PS__CHILD" 2>/dev/null; [ -z "$PS__WATCH" ] || kill "$PS__WATCH" 2>/dev/null; wait "$PS__CHILD" 2>/dev/null; exit 143' TERM HUP INT
  ps__run_reading first "$hook" "$work"; rc=$?
  if [ "$rc" -ne 0 ]; then
    ps__say_reading first "$work"; exit "$rc"
  fi
  [ -z "$why" ] || ps__after_end "$name" "$work" "$why"
  used="$(ps__elapsed)"
  case "$used" in
    ''|*[!0-9]*)
      [ -z "$after" ] || ps__after_end "$name" "$work" "this hook could not tell how long its first run took, so there was no telling what was left of its time limit"
      printf 'BLOCKED: %s: %s The plain reading passed this gate, and the gate could not tell how long that took (its clock answered "%s"), so the hidden one could not be given what is left of the time limit and was not judged. %s\n' "$name" "$PS__HIDES" "$used" "$PS__WRITE_IT" >&2
      exit 2 ;;
  esac
  left=$(( limit - 10#$used - PS__READING_RESERVE ))
  if [ "$left" -lt 1 ]; then
    [ -z "$after" ] || ps__after_end "$name" "$work" "its first run took $used of the $limit seconds this hook has, which leaves too little to judge the hidden one in"
    printf 'BLOCKED: %s: %s The plain reading passed this gate, and that took %s of the %s seconds the gate has, which leaves too little to judge the hidden one in, so it was not judged. %s\n' "$name" "$PS__HIDES" "$used" "$limit" "$PS__WRITE_IT" >&2
    exit 2
  fi
  ps__run_reading second "$hook" "$work" "$left"; rc=$?
  # A run that was stopped was not judged, whatever it exited with on being stopped.
  if [ -e "$work/late" ]; then
    [ -z "$after" ] || ps__after_end "$name" "$work" "judging it did not finish in the $left seconds left of the $limit this hook has, and was stopped"
    printf 'BLOCKED: %s: %s The plain reading passed this gate. Judging the hidden one did not finish in the %s seconds left of the %s the gate has, and was stopped, so it was not judged. %s\n' "$name" "$PS__HIDES" "$left" "$limit" "$PS__WRITE_IT" >&2
    exit 2
  fi
  if [ "$rc" -ne 0 ] || { [ ! -s "$work/out.first" ] && [ ! -s "$work/err.first" ]; }; then
    ps__say_reading second "$work"; exit "$rc"
  fi
  ps__say_reading first "$work"; exit 0
}

# WHETHER the machine holds a reader at all, and the sentence a gate refuses with when it does not
# (claude-config#480, L490).
#
# A gate handed a payload nothing can read is handed an EMPTY command, and every question it then
# asks of an empty command answers that there is nothing here to refuse. So it exits 0 on exactly
# the command it exists to stop, with nothing said, which is the one failure indistinguishable from
# a clean run (L42, L98). Three did it: block-red-merge.sh parsed the payload with jq one line
# above the check that names gh, check-add-scope.sh read what a `git add` takes with python3, and
# payload-write-gate.sh read the tool name and the cwd with python3.
#
# ANY ONE of the named tools is enough, because ps_parse_payload above reads a payload with jq or
# with python3: a machine holding either can still read one, and a gate refusing on jq's absence
# alone would refuse on a machine that was never in trouble (L54).
#
# One predicate and one sentence for every gate, rather than a check and a wording per hook: the
# sentence is the same sentence, and a second copy of it is a second thing to keep true (L613).
# lib/merge-target.sh's mt_reader_missing is this predicate with python3 already filled in.
ps_reader_missing() {   # $1.. = the tools, ANY ONE of which can do the reading
  local t
  for t in "$@"; do command -v "$t" >/dev/null 2>&1 && return 1; done
  return 0
}

# $1 = the absence, as a clause: "jq is not on PATH"
# $2 = what this gate reads with it, and what goes missing without it, ending in a full stop
# $3 = what to install
ps_reader_absent_why() {
  printf '%s, and %s An absent reader hands this gate an empty payload, and every question it asks of an empty payload answers that there is nothing to refuse, so allowing this would be the gate passing exactly what it exists to stop rather than saying it could not look (L490). Install %s and run the command again.' \
    "$1" "$2" "$3"
}

# The same absence one step further in: the payload WAS legible, and what cannot run is the gate's
# own DETECTOR (claude-config#486).
#
# Ten gates ran their detector through python3 and never asked whether it was installed. The
# detector produced nothing, every one of them tested that nothing for findings, found none, and
# exited 0. check-style-guide.sh is the plainest: its scan of the diff returned an empty string, so
# on a machine with no python3 every push read as style clean, with nothing said.
#
# A separate sentence from ps_reader_absent_why rather than a reworded copy of it, because the two
# describe different failures and a message may claim only what its check measured (L11). That one
# is about a payload nothing could read, so the gate cannot tell WHICH command it is looking at.
# This one is about a command the gate read correctly and then could not judge.
#
# $1 = the absence, as a clause: "python3 is not on PATH"
# $2 = what this gate detects with it, and what goes missing without it, ending in a full stop
# $3 = what to install
ps_detector_absent_why() {
  printf '%s, and %s A detector that cannot run finds nothing, and finding nothing is exactly what a clean run looks like, so allowing this would be the gate passing whatever it exists to catch rather than saying it could not look (L490, L98). Install %s and run the command again.' \
    "$1" "$2" "$3"
}

# True when the command stages with a `git add` and NOTHING here can read what that add takes.
#
# ps__read_adds below is python3 only, and ps_add_takes_all compares its answer against the literal
# "yes": a missing interpreter produced no answer at all, which compared as NO, so check-add-scope.sh
# allowed every unscoped add on such a machine (claude-config#480 item 2). A reading that did not
# happen is a different answer from "this add names its paths", and only the gate can say which of
# the two it is looking at, so the library reports it rather than guessing a direction (L50).
ps_add_scope_unreadable() {   # $1 = command
  ps__git_add_in_chain "$1" || return 1
  ps_reader_missing python3
}

# True when the command runs a git push, judged by the LEADING TOKENS of each
# shell segment. Substring matching is wrong here: a command whose payload
# merely mentions a push (an echo, a doc write, a commit message) would fire a
# hook that has nothing to act on.
ps_is_git_push() { ps__runs_git_sub "$1" push; }

# Is this command a `git commit`, in COMMAND POSITION (claude-config#599)? The same walker as the
# push, so a commit message or a heredoc that only mentions one is not a commit (L673).
ps_is_git_commit() { ps__runs_git_sub "$1" commit; }

# Is this command a `git add`, in COMMAND POSITION? The action check-add-scope.sh asks ps_repo_dir
# about, so the cd it reads is the one in force for the add (claude-config#1017).
ps_is_git_add() { ps__runs_git_sub "$1" add; }

ps__runs_git_sub() {   # $1 = command, $2 = the git subcommand
  local cmd="$1" sub="$2" seg rc i end
  # Most commands never mention it, and this runs before every Bash call, so they leave here
  # without starting anything.
  case "$cmd" in *"$sub"*) ;; *) return 1 ;; esac
  # Split where the SHELL would, outside quotes and heredoc bodies (claude-config#532). The old
  # split cut on every separator in the text, so a push quoted inside an argument (an issue body, a
  # commit message) started a segment of its own and read as a push. Read whole, once, in THIS shell
  # (ps__read, claude-config#1040), with every command's words in the same reading: the words used
  # to be asked of python one command at a time, 43 starts for a heredoc commit then a push. A
  # command whose text does not hold the subcommand cannot run it, so it is not walked at all. With
  # no reader the crude cut below still runs, because missing a real push ships unjudged work (L42).
  ps__read "$cmd"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      case "${PS__R_TEXT[$i]}" in
        *"$sub"*) ps_runs_at git "$i" "$sub" && return 0 ;;
      esac
      i=$((i + 1))
    done
    return 1
  fi
  local loop_input; loop_input="$(ps__crude_cut "$cmd")" || true
  while IFS= read -r seg; do
    case "$seg" in *"$sub"*) ps_runs_git "$seg" "$sub" && return 0 ;; esac
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return 1
}

# The cut every reader falls back to when nothing can read the command (no python3, no
# lib/shell-words.py, or a reader that crashed): one segment per line, cut at every separator, quotes
# and heredoc bodies included. It can only see MORE commands than are there, the direction a gate
# that must not miss a push or a merge needs (L42). One cut for both libraries (claude-config#1040).
ps__crude_cut() {   # $1 = command
  printf '%s\n' "$1" | sed -E 's/(&&|\|\||;|\|)/\n/g'
}

# ---- the one reading of a command (claude-config#1017, #1040) ----
# Every question this file and lib/merge-target.sh ask of a command (does it push, commit, add,
# merge, where does each run) is answered from ONE reading by lib/shell-words.py's read mode, kept
# in THIS shell for the command it was made from. A hook asks several questions of one command,
# and each used to read it again, and to ask python for the words of each of its commands one at a
# time: 48 python starts for a heredoc commit then a push, in every push hook (measured 2026-10-12).
#
# The reading is kept in shell arrays, so it is the one thing in this file that is not pure: a
# question asked in a command substitution reads in that subshell and keeps nothing, which costs a
# start and never an answer. It is found by its command's whole text, compared exactly, so it can
# never answer for another command, and dropped whenever PATH or the reader's path changes, so a
# reader taken away (a test, a reinstall) is never answered for by the one before it.
#
# Each record: PS__R_DIR, the directory the cds before it moved its shell to (empty for none);
# PS__R_TEXT, the command as written; PS__R_WORDS, its words as the shell reads them, 0x1f between;
# PS__R_GITDIR, the directory its `git -C` options name; PS__R_CMD, the command from its own name on,
# past leading reserved words (then, do, {, !, time) and assignments, as written; PS__R_ASSIGNS, those
# assignments, one per line, outer quotes removed; PS__R_TOOL, the gh or git subcommand it runs as gh
# and git themselves find it (shell-words.py tool_field, read by ps_runs_gh and ps_runs_git), or else
# the subcommand of rtk's own it runs, `rtk init` (rtk_field, read by ps_runs_at rtk, claude-config#1468);
# PS__R_WRAP, empty for a command that hands no string to a shell or eval and runs no script file by
# its path or by source (those are `direct` and `source`, below), else the wrapper's name
# (`bash -c`, `eval`, `env -S`), with 0x1d and the reason after it when its string cannot be read
# (ps_unreadable). The commands a wrapper runs are records of their own right after it (shell-words.py
# wrapped, claude-config#1478), so the wrapper's record is a container, never an action of its own
# (ps__action_records). A script file run by its path or sourced is `direct` or `source` with 0x1d and
# the reason (claude-config#1623): unreadable, but holding no records, so it is the command itself and
# stays an action. A command that read on its own is exactly
# that one command (no substitution in it) is kept as a reading of its own as well, so a question
# about one command of the line, the push itself, is answered with no second start.
# Its own folder by parameter expansion, never dirname, which under a PATH without it gave the
# caller's folder (claude-config#1104, test-lib-self-locate.sh).
_PS_LIB="${BASH_SOURCE[0]%/*}"; [ "$_PS_LIB" != "${BASH_SOURCE[0]}" ] || _PS_LIB=.
_PS_LIB="$(cd "${_PS_LIB:-/}" && pwd)"
PS_SHELL_WORDS="$_PS_LIB/shell-words.py"
PS__M_ENV=""
PS__HIT=0
PS__REC=0
PS__M_KEY=(); PS__M_RC=(); PS__M_FIRST=(); PS__M_COUNT=()
PS__R_DIR=(); PS__R_TEXT=(); PS__R_WORDS=(); PS__R_GITDIR=(); PS__R_CMD=(); PS__R_ASSIGNS=(); PS__R_TOOL=(); PS__R_WRAP=()
# How many readings are kept before they are all dropped, which bounds what a lookup compares.
PS__M_MAX=256

ps__forget() {
  PS__M_KEY=(); PS__M_RC=(); PS__M_FIRST=(); PS__M_COUNT=()
  PS__R_DIR=(); PS__R_TEXT=(); PS__R_WORDS=(); PS__R_GITDIR=(); PS__R_CMD=(); PS__R_ASSIGNS=(); PS__R_TOOL=(); PS__R_WRAP=()
}

# Reads $1 unless this shell already holds its reading, and points PS__HIT at it. Returns 0 for a
# reading that can be trusted, 3 for one taken from the crude cut at every separator because a quote
# or substitution never closed (its records are kept all the same), and 1 when nothing could read it:
# no python3, no lib/shell-words.py, or a reader that failed or printed nothing for a command that is
# not blank. Never call it in a command substitution where the answer matters: what it keeps would
# stay in the subshell.
ps__read() {   # $1 = command
  local env="$PATH"$'\x1f'"$PS_SHELL_WORDS" k n out rc rec dir text words gitdir alone first count cmd assigns tool wrap
  if [ "$env" != "$PS__M_ENV" ]; then ps__forget; PS__M_ENV="$env"; fi
  n=${#PS__M_KEY[@]}
  k=0
  while [ "$k" -lt "$n" ]; do
    if [ "${PS__M_KEY[$k]}" = "$1" ]; then PS__HIT=$k; return "${PS__M_RC[$k]}"; fi
    k=$((k + 1))
  done
  command -v python3 >/dev/null 2>&1 || return 1
  [ -f "$PS_SHELL_WORDS" ] || return 1
  # The command goes in on stdin, never the environment, which a heredoc commit message can outgrow.
  out="$(printf '%s' "$1" | python3 "$PS_SHELL_WORDS" read 2>/dev/null)"; rc=$?
  case "$rc" in 0|3) ;; *) return 1 ;; esac
  # A reader that printed nothing for a command holding words has not read it: answering "it runs
  # nothing" would stand every gate down on a reader's crash (L42, L490).
  if [ -z "$out" ]; then case "$1" in *[![:space:]]*) return 1 ;; esac; fi
  [ "$n" -lt "$PS__M_MAX" ] || { ps__forget; n=0; }
  first=${#PS__R_TEXT[@]}; count=0
  local -a alone_at=()
  while IFS= read -r -d $'\x1e' rec; do
    # Split by read, never by pattern removal, which tries every prefix of a 26 KB command.
    IFS=$'\x1c' read -r -d '' dir text words gitdir alone cmd assigns tool wrap <<< "$rec"
    # The last field takes read's trailing newline. Each is tested before anything is removed: a
    # pattern removal that matches nowhere tries every position, and bash 3.2 measures the rest of
    # the string at each, so on a field as long as the command (a commit's words hold its whole
    # message) the cost grew with the square of the length: measured on 2026-11-16 on the personal
    # MacBook, 2 seconds at 79 KB, 5 at 159 KB, 19 at 319 KB, and a 1.6 MB command was not read
    # inside 60 (claude-config#3111). A case reads the field once.
    case "$wrap" in *$'\n') wrap="${wrap%$'\n'}" ;; esac
    case "$tool" in *$'\n') tool="${tool%$'\n'}" ;; esac
    case "$assigns" in *$'\n') assigns="${assigns%$'\n'}" ;; esac
    PS__R_DIR+=("$dir"); PS__R_TEXT+=("$text"); PS__R_WORDS+=("$words"); PS__R_GITDIR+=("$gitdir")
    PS__R_CMD+=("$cmd"); PS__R_ASSIGNS+=("$assigns"); PS__R_TOOL+=("$tool"); PS__R_WRAP+=("$wrap")
    [ "$alone" = 1 ] && [ "$text" != "$1" ] && alone_at+=($((first + count)))
    count=$((count + 1))
  done <<LOOP_INPUT
$out
LOOP_INPUT
  PS__M_KEY+=("$1"); PS__M_RC+=("$rc"); PS__M_FIRST+=("$first"); PS__M_COUNT+=("$count")
  PS__HIT=$n
  # Each command that is alone is its own reading too: one record, in no directory of its own.
  for k in ${alone_at[@]+"${alone_at[@]}"}; do
    PS__R_DIR+=(""); PS__R_TEXT+=("${PS__R_TEXT[$k]}")
    PS__R_WORDS+=("${PS__R_WORDS[$k]}"); PS__R_GITDIR+=("${PS__R_GITDIR[$k]}")
    PS__R_CMD+=("${PS__R_CMD[$k]}"); PS__R_ASSIGNS+=("${PS__R_ASSIGNS[$k]}"); PS__R_TOOL+=("${PS__R_TOOL[$k]}")
    PS__R_WRAP+=("${PS__R_WRAP[$k]}")
    PS__M_KEY+=("${PS__R_TEXT[$k]}"); PS__M_RC+=(0)
    PS__M_FIRST+=($((${#PS__R_TEXT[@]} - 1))); PS__M_COUNT+=(1)
  done
  return "$rc"
}

# Does the command hold a wrapper whose command cannot be read (claude-config#1478)? A shell's -c
# string, eval's words or env -S's string are read as commands of their own (lib/shell-words.py
# wrapped), so every gate sees `bash -c 'git push --force'` as the push it is; but `bash -c "$CMD"`,
# a string with a quote that never closes, a shell fed its commands on its input, or an eval that
# changes directory cannot be read, and a gate that took them for nothing would pass what it cannot
# see. Returns 0 with PS_UNREAD_WRAPPER (`bash -c`, `eval`, ...) and PS_UNREAD_WHY set for the first
# one; 1 when there is none, or nothing could read the command (ps_reader_missing says which).
ps_unreadable() {   # $1 = command
  local i end u rc
  PS_UNREAD_WRAPPER=""; PS_UNREAD_WHY=""
  ps__read "$1"; rc=$?
  [ "$rc" -eq 1 ] && return 1
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    u="${PS__R_WRAP[$i]}"
    case "$u" in
      *$'\x1d'*) PS_UNREAD_WRAPPER="${u%%$'\x1d'*}"; PS_UNREAD_WHY="${u#*$'\x1d'}"; return 0 ;;
    esac
    i=$((i + 1))
  done
  return 1
}

# Sets PS__REC to the index of a record whose text is exactly $1, in any reading this shell holds,
# and fails when there is none. A question about one command handed in as text (ps__runs_tool,
# ps_git_c_target) answers from the reading that command came from rather than asking python again.
ps__record_of() {   # $1 = one command's text
  local i=0 n=${#PS__R_TEXT[@]}
  [ "${PS__M_ENV}" = "$PATH"$'\x1f'"$PS_SHELL_WORDS" ] || return 1
  while [ "$i" -lt "$n" ]; do
    if [ "${PS__R_TEXT[$i]}" = "$1" ]; then PS__REC=$i; return 0; fi
    i=$((i + 1))
  done
  return 1
}

# The command's segments, each ended by a record separator (0x1e, because a NUL cannot survive the
# command substitution that captures them): every simple command the shell would run, read by
# ps__read, so outside quotes, heredoc bodies and comments, with a command substitution's commands
# read as commands of their own (claude-config#532, #1017). Fails with 1, printing nothing, when there
# is no reader, so the caller falls back to the crude split, because missing a real push ships
# unjudged work (L42); exit 3, with the segments of the crude cut printed all the same, when the
# reading could not be trusted (a quote never closed). A caller that will ask about each segment
# calls ps__read on the command first, in its own shell, so the questions find the words read here.
ps__shell_segments() {   # $1 = command
  local i end out="" rc
  ps__read "$1"; rc=$?
  [ "$rc" -eq 1 ] && return 1
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do out+="${PS__R_TEXT[$i]}"$'\x1e'; i=$((i + 1)); done
  printf '%s' "$out"
  return "$rc"
}

# Every simple command in the command and the directory it runs in, as "<dir>" 0x1f "<command>"
# 0x1e records, from ps__read: the ONE reading of a command behind both what it runs and where
# (claude-config#1017). <dir> is where the cds before that command, in its own shell, moved it, empty
# when none did. Exit 3 means the reading could not be trusted and the records come from the crude
# cut at every separator; exit 1, that nothing could read it at all.
ps__shell_commands() {   # $1 = command
  local rc i end
  ps__read "$1"; rc=$?
  [ "$rc" -eq 1 ] && return 1
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    printf '%s\x1f%s\x1e' "${PS__R_DIR[$i]}" "${PS__R_TEXT[$i]}"
    i=$((i + 1))
  done
  return "$rc"
}

# Does this ONE segment run `git push`? Asked by linux-sections-before-push.sh of each segment it
# reads the destinations of, through ps_runs_git, the one reading of git, whose PS_RUN_ARGS then hold
# the push's own words (claude-config#1188).
ps__segment_is_push() { ps_runs_git "$1" push; }

# Is this command a `gh pr create`, in COMMAND POSITION (claude-config#560)? Split where the shell
# would, like ps_is_git_push, so one quoted in an argument or written in a heredoc body is not a
# creation (L673). Leading environment assignments are skipped, including one whose value is a
# command substitution holding spaces, `GH_TOKEN=$(gh auth token -u name) gh pr create`, which is
# how a session scopes a call to one of Dan's accounts; `rtk` in front is the same command.
# The cheap tests look for the group's word, pr, never the action's: ps_runs_gh reads `gh pr new` as
# the create it is (lib/shell-words.py GH_ACTION_ALIASES, claude-config#2411), and every other name of
# the pr group holds the word pr (test-gh-write-aliases.sh holds that).
ps_is_gh_pr_create() {   # $1 = command
  local cmd="$1" seg i end
  case "$cmd" in *pr*) ;; *) return 1 ;; esac
  # The one reading, in this shell, so each command's words are the ones it holds (#1040).
  if ps__read "$cmd" || [ "$?" -eq 3 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      case "${PS__R_TEXT[$i]}" in *pr*) ps_runs_gh "${PS__R_TEXT[$i]}" pr create && return 0 ;; esac
      i=$((i + 1))
    done
    return 1
  fi
  local loop_input; loop_input="$(ps__crude_cut "$cmd")" || true
  while IFS= read -r seg; do
    case "$seg" in *pr*) ps_runs_gh "$seg" pr create && return 0 ;; esac
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return 1
}

# Does this ONE command run `gh <sub> [<act>]`, or `git <sub>`, as gh and git themselves read it
# (claude-config#1188)? Past reserved words, assignments and any rtk, env or sudo in front, and past
# the options written in front of the subcommand: gh's (`gh -R o/x pr create`, `gh pr -R o/x create`),
# which gh hands to the subcommand as its own, and git's (`git -C <dir> push`). Read by
# lib/shell-words.py's tool_field, the one reading of gh and git that every gate asks, the merge
# gates included; before #1188 each gate read the command by word position, so a flag in front
# walked a pull request creation past the closing keyword and push scope checks, and env or sudo in
# front of git walked a push past every push gate. On success PS_RUN_SUB, PS_RUN_ACT and PS_RUN_ARGS
# hold the reading: for gh the subcommand's words, the flags written in front first; for git the
# words after its subcommand. A command of a reading this shell holds is answered from it, with no
# start.
#
# With nothing to read it (no python3, no lib/shell-words.py, or a reader that failed), any command
# naming the program and the words asked about is taken for one, so a gate refuses or asks rather
# than letting the command past unread (L42, L490). A trailing ) or } on the last word asked about
# is the crude cut's, `(cd x && gh pr create)`.
ps_runs_gh() { ps__runs_tool "$1" gh "$2" "${3:-}"; }
ps_runs_git() { ps__runs_tool "$1" git "$2"; }

ps__runs_tool() {   # $1 = one command, $2 = gh | git, $3 = the subcommand, $4 = gh's action, or empty for any
  local field
  if ps__record_of "$1"; then
    ps__tool_field "${PS__R_TOOL[$PS__REC]}" "$2" "$3" "${4:-}"; return
  fi
  if [ -f "$PS_SHELL_WORDS" ] && command -v python3 >/dev/null 2>&1 \
    && field="$(printf '%s' "$1" | python3 "$PS_SHELL_WORDS" tool 2>/dev/null)"; then
    ps__tool_field "$field" "$2" "$3" "${4:-}"; return
  fi
  # The words after the last one asked about are taken for its own, split on whitespace, so a caller
  # reading them (the push's remote and refspecs) still has them (the lessons review of #1188).
  local -a words
  local w k=0 last=-1 tool=0 sub=0 act=0
  PS_RUN_SUB=""; PS_RUN_ACT=""; PS_RUN_ARGS=()
  [ -n "${4:-}" ] || act=1
  # With no reader there is no list of gh's aliases (`gh pr new` is gh pr create), so for the pr and
  # issue groups any action counts as the one asked about: the group word alone decides, the reading
  # that sees more, never fewer (claude-config#2424). The words after the action, when it is written,
  # are still its own. Only gh is asked about with an action, so an action names gh's groups.
  local any_act=0
  if [ -n "${4:-}" ]; then
    case "$3" in pr|issue) any_act=1 ;; esac
  fi
  read -r -a words <<< "$1"
  for w in ${words[@]+"${words[@]}"}; do
    w="${w#[(\{]}"; w="${w%%[)\}]*}"
    [ "${w##*/}" = "$2" ] && tool=1   # gh-reader: the crude reading, when there is no other
    if [ "$w" = "$3" ] && [ "$sub" = 0 ]; then
      sub=1
      if [ -z "${4:-}" ] || [ "$any_act" = 1 ]; then last=$k; fi
    fi
    if [ -n "${4:-}" ] && [ "$w" = "$4" ] && [ "$act" = 0 ]; then act=1; last=$k; fi
    k=$((k + 1))
  done
  [ "$any_act" = 1 ] && act=1
  [ "$tool$sub$act" = 111 ] || return 1
  PS_RUN_SUB="$3"; PS_RUN_ACT="${4:-}"
  [ "$last" -ge 0 ] && PS_RUN_ARGS=("${words[@]:$((last + 1))}")
  # No redirection is among them, as none is among the reader's (ps__drop_redirections).
  ps__drop_redirections
  return 0
}

# ps_runs_gh and ps_runs_git for the command at record $2 of a reading this shell holds (ps__read,
# PS__M_FIRST), for a caller walking the records itself: no lookup of the record by its text, and no
# start. Fails, with PS_RUN_SUB still naming what it does run, when it runs something else.
ps_runs_at() {   # $1 = gh | git | rtk, $2 = record index, $3 = subcommand, $4 = gh's action, or empty for any
  ps__tool_field "${PS__R_TOOL[$2]}" "$1" "$3" "${4:-}"
}

ps__tool_field() {   # $1 = a tool_field, $2 = gh | git | rtk, $3 = subcommand, $4 = action or empty
  local field="$1" tool
  PS_RUN_SUB=""; PS_RUN_ACT=""; PS_RUN_ARGS=()
  [ -n "$field" ] || return 1
  tool="${field%%$'\x1d'*}"; field="${field#*$'\x1d'}"
  [ "$tool" = "$2" ] || return 1
  PS_RUN_SUB="${field%%$'\x1d'*}"; field="${field#*$'\x1d'}"
  PS_RUN_ACT="${field%%$'\x1d'*}"; field="${field#*$'\x1d'}"
  PS_RUN_SUB="${PS_RUN_SUB%%[)\}]*}"; PS_RUN_ACT="${PS_RUN_ACT%%[)\}]*}"
  # To the end of the field, never a line: a --body runs over several. From a here string, never a
  # process substitution, whose child this shell would never wait for (claude-config#1984). The
  # here string adds one newline at the very end, so it comes off the last argument again, and a
  # field ending in a separator, which read gives no empty last argument, loses the one the newline
  # made.
  if [ -n "$field" ]; then
    IFS=$'\x1f' read -r -d '' -a PS_RUN_ARGS <<< "$field" || true
    local _last=$(( ${#PS_RUN_ARGS[@]} - 1 ))
    if [ "$_last" -ge 0 ]; then
      PS_RUN_ARGS[$_last]="${PS_RUN_ARGS[$_last]%$'\n'}"
      # Dropped by a slice, never unset "PS_RUN_ARGS[$_last]": a subscript holding a variable can
      # bind any name its value spells, so the Slack drafts gate stops following a script's
      # variables past it (claude-config#2465).
      case "$field" in *$'\x1f') PS_RUN_ARGS=("${PS_RUN_ARGS[@]:0:$_last}") ;; esac
    fi
  fi
  [ "$PS_RUN_SUB" = "$3" ] || return 1
  [ -z "${4:-}" ] || [ "$PS_RUN_ACT" = "$4" ]
}

# Which repository is this push about? The hook payload's cwd is the SESSION's
# directory, which is only the project when the session was started there. A
# session rooted elsewhere reaches a project as `cd <repo> && git push` or
# `git -C <repo> push`, and reading the cwd alone makes every one of those pushes
# invisible to the hook. Invisible is indistinguishable from nothing-to-say, so
# prefer a directory named IN the command and fall back to the cwd.
#
# Echoes the directory, or nothing when neither is a work tree.
#
# A directory the command NAMES but that cannot be used (missing, not a repository, a variable
# this cannot expand) is REFUSED with exit 2 and a sentence on stderr, never replaced by the
# session directory (claude-config#532). The fall through used to make `cd ~/repo` judge the
# SESSION's repository with full confidence, because the tokenizer does not expand a tilde: a push
# from one project was refused over another project's docs. "No directory was named" and "one was
# named and could not be read" need different answers, and only the first is the session's
# (L11, L75). A relative path is relative to the session directory, as the shell running the
# command would read it.
#
# $3 is the action the repository is wanted for (claude-config#1017): a predicate taking one
# command, ps_is_git_push by default, since almost every caller guards a push, and the caller's own
# question otherwise (a commit, an add, a pull request creation). Both the -C and the cd are read for
# THAT command alone: its own `git -C`, then the cd in force for it. The -C used to be the push's or
# else the FIRST git -C anywhere in the command, asked before any cd, so an unrelated
# `git -C <other> status` earlier in the command decided where a later push was judged (lessons
# review of #1017). With no command satisfying the predicate, nothing in the command is read as the
# action's directory, and the session directory answers.
#
# With nothing to read the command (lib/shell-words.py missing, or no python3), a command that names
# a directory with a cd or a -C is REFUSED by name with exit 2 (lessons review of #1017, L490): the
# reader that cannot run reads no cd, and no cd is exactly what judged a push in the session's
# repository. A command naming neither is the session's either way.
#
# EVERY command satisfying $3 is read, not only the first (claude-config#1062). Each gate judges one
# repository per command, so `cd A && git push; cd B && git push` used to be judged in A alone and the
# push to B went out unjudged by every gate. Now each action's directory is resolved, and when they
# land in more than one repository (told apart by work tree top level, so a second push from a
# subdirectory of the same one is still that one) this REFUSES with exit 2 and names them: the answer
# every gate already treats as "nothing here was judged", and push-scope-notice.sh refuses a push on
# it, once, for every push gate. Any one action whose named directory cannot be used refuses the same
# way, where before only the first action's directory was ever looked at. A caller that can act on
# each repository in turn reads ps_repo_dirs below instead.
ps_repo_dir() {
  local cmd="$1" cwd="${2:-}" pred="${3:-ps_is_git_push}" dirs rc what
  ps__read "$cmd" || :
  dirs="$(ps_repo_dirs "$cmd" "$cwd" "$pred")"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  case "$dirs" in
    *$'\n'*)
      # Joined the way push-scope-notice.sh joins its list: empty lines dropped, no trailing
      # separator whatever the input ends with (merge time lessons review of #1072).
      what="$(ps__action_name "$pred")"
      echo "push-scope: this command runs $what in more than one repository ($(printf '%s\n' "$dirs" | awk 'NF' | paste -sd ',' - | sed 's/,/, /g')), and every gate judges one repository per command, so judging only the first would let the rest through unjudged. Nothing was judged rather than judging one of them (claude-config#1062). Run each repository's ${what#a } as a command of its own." >&2
      return 2 ;;
  esac
  printf '%s' "$dirs"
}

# Every DISTINCT repository the command's actions ($3, ps_is_git_push by default) run in, one per
# line, in the order the command reaches them, each the directory ps_repo_dir would answer for that
# action alone (claude-config#1062). Exit 2, with the reason on stderr, when any one of them names a
# directory that cannot be used or nothing here can read the command; exit 1 when no action has a
# repository at all. Two actions in one work tree are one line, the first's directory.
ps_repo_dirs() {
  local cmd="$1" cwd="${2:-}" pred="${3:-ps_is_git_push}" recs rec rc names=0 d drc
  local -a found=()
  # Read here first, so the subshell below and every question after it find the reading (#1040).
  ps__read "$cmd" || :
  recs="$(ps__action_records "$cmd" "$pred")"; rc=$?
  # A cd may open a string a shell or eval runs, `bash -c 'cd <repo> && git push'` (#1478).
  grep -Eq '(^|[[:space:];&|({"'"'"'])cd([[:space:]]|$)|[[:space:]]-C([[:space:]]|$)' <<< "$cmd" && names=1
  if [ "$rc" -eq 2 ] && [ "$names" -eq 1 ]; then
    echo "push-scope: this command names a directory with a cd or a git -C, and nothing here could read which one is in force: $PS_SHELL_WORDS is missing or python3 is not on PATH. Nothing was judged rather than judging ${cwd:-the session directory} in its place (claude-config#1017, L490). Reinstall the hooks (claude-sync pull) or install python3." >&2
    return 2
  elif [ "$rc" -ne 0 ] && [ "$names" -eq 1 ]; then
    # Read, but none of its commands is the action asked about ($pred), so which cd is in force for
    # it cannot be said: refused, never handed the session directory (lessons review of #1017).
    echo "push-scope: this command names a directory with a cd or a git -C, but none of its commands is the one asked about ($pred), so which directory it runs in could not be told. Nothing was judged rather than judging ${cwd:-the session directory} in its place (claude-config#1017)." >&2
    return 2
  fi
  if [ "$rc" -ne 0 ]; then
    if [ -n "$cwd" ] && ps__is_worktree "$cwd"; then printf '%s\n' "$cwd"; return 0; fi
    return 1
  fi
  while IFS= read -r -d $'\x1e' rec; do
    d="$(ps__record_dir "$rec" "$cwd")"; drc=$?
    # 2: this action names a directory that cannot be used, said on stderr already. 1: it names none
    # and the session directory is no repository, so git refuses that one itself.
    [ "$drc" -eq 2 ] && return 2
    [ "$drc" -eq 0 ] && [ -n "$d" ] && found+=("$d")
  done <<< "$recs"
  [ "${#found[@]}" -gt 0 ] || return 1
  # Told apart by work tree top level, asked only when there is more than one to tell apart, so the
  # commonest command, one push, costs nothing more than it did.
  if [ "${#found[@]}" -eq 1 ]; then printf '%s\n' "${found[0]}"; return 0; fi
  local seen=$'\n' top
  for d in "${found[@]}"; do
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || top=""
    [ -n "$top" ] || top="$d"
    case "$seen" in *$'\n'"$top"$'\n'*) continue ;; esac
    seen+="$top"$'\n'
    printf '%s\n' "$d"
  done
  return 0
}

# One action's directory, from its own record "<dir>" 0x1f "<command>": its own `git -C` first, then
# the cd in force for it, then the session directory. Exit 2 with the reason on stderr when a named
# directory cannot be used; exit 1 when nothing names one and the session directory is no repository.
ps__record_dir() {   # $1 = one record  $2 = session directory
  local rec="$1" cwd="${2:-}" dir text cand="" named=""
  dir="${rec%%$'\x1f'*}"; text="${rec#*$'\x1f'}"

  # `git -C <path> … push`, the path read as the shell reads it (claude-config#589). A relative -C
  # is taken from the cd in force, which is where git starts from.
  [ -n "$text" ] && cand="$(ps_git_c_target "$text")"
  if [ -n "$cand" ]; then
    case "$cand" in /*|"~"*) ;; *) [ -n "$dir" ] && cand="${dir%/}/$cand" ;; esac
    named="$(ps__named_path "$cand" "$cwd")"
    if ps__is_worktree "$named"; then printf '%s' "$named"; return 0; fi
    ps__refuse_named "git -C $cand" "$named" "$cwd"; return 2
  fi

  # `cd <path> && … git push`, and the same cd inside a subshell, a brace group or a command
  # substitution: `(cd <path> && git push)`. The cd used to be found by a pattern wanting
  # whitespace or a separator before it, so the subshell form fell through to the SESSION's
  # directory and a gate judged, and refused, a repository the command never touched
  # (claude-config#439, L11). The LAST cd before the action, on any line (claude-config#1017).
  if [ -n "$dir" ]; then
    named="$(ps__named_path "$dir" "$cwd")"
    if ps__is_worktree "$named"; then printf '%s' "$named"; return 0; fi
    ps__refuse_named "cd $dir" "$named" "$cwd"; return 2
  fi

  if [ -n "$cwd" ] && ps__is_worktree "$cwd"; then printf '%s' "$cwd"; return 0; fi
  return 1
}

# What an action predicate is called in a sentence a person reads.
ps__action_name() {   # $1 = the predicate
  case "$1" in
    ps_is_git_push) printf 'a git push' ;;
    ps_is_git_commit) printf 'a git commit' ;;
    ps_is_git_add) printf 'a git add' ;;
    ps_is_gh_pr_create) printf 'a gh pr create' ;;
    mt_runs_merge|mt_is_pr_merge) printf 'a merge' ;;
    *) printf 'a command satisfying %s' "$1" ;;
  esac
}

# A path as the command's own shell would read it: a leading ~ or ~user expanded, and a relative
# path taken from the session directory rather than from wherever the hook happens to run.
ps__named_path() {   # $1 = path as written  $2 = session directory
  local p="$1" cwd="${2:-}"
  case "$p" in
    "~"|"~/"*) p="$HOME${p#\~}" ;;
    "~"*) p="$(PS_P="$p" python3 -c 'import os; print(os.path.expanduser(os.environ["PS_P"]), end="")' 2>/dev/null || printf '%s' "$p")" ;;
  esac
  case "$p" in
    /*) printf '%s' "$p" ;;
    *) if [ -n "$cwd" ]; then printf '%s/%s' "${cwd%/}" "$p"; else printf '%s' "$p"; fi ;;
  esac
}

ps__refuse_named() {   # $1 = what the command said  $2 = where that led  $3 = session directory
  echo "push-scope: the command moves to a directory with \`$1\`, and this could not resolve that to a git work tree (it led to $2), so nothing was judged rather than judging ${3:-the session directory} in its place (claude-config#532)." >&2
}

ps__is_worktree() {
  [ -d "$1" ] || return 1
  git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1
}

# The directory the shell is in when it runs the action asked about: where the cds BEFORE that
# action, in the action's own shell, moved it (claude-config#1017). $2 names the action, a predicate
# that takes one command (ps_is_git_push by default, ps_is_git_commit, mt_runs_merge), and the first
# command in the command that satisfies it is the one asked about. Prints nothing when no cd moved
# that shell, or nothing satisfies the predicate.
#
# Read by ps__shell_commands, the same reading that decides what the command runs, so the two cannot
# disagree. The last cd before the action wins, on any line; a cd inside a subshell or a command
# substitution counts only for commands inside it; a cd written in a heredoc body, a comment or a
# quoted string is not one; a relative cd is taken from the cd before it, or left relative, for the
# caller to take from the session directory. A leading ~ or ~user is expanded as the shell would
# (claude-config#532); a variable is printed as written, so the caller refuses it rather than judging
# somewhere else. This used to take the FIRST cd its tokenizer met and stop at the first word it could
# not read, so a push whose cd followed a heredoc holding an apostrophe was judged in the SESSION's
# repository, and on 2026-10-09 the push gate refused a push from one worktree with another
# repository's findings.
#
# When the reading cannot be trusted (a quote never closed) the crude cut's records are used, the
# same reading ps_is_git_push falls back to, so the action it saw is the one found here.
ps_cd_target() {   # $1 = command  $2 = the action's predicate (default ps_is_git_push)
  local rec
  ps__read "$1" || :
  rec="$(ps__action_record "$1" "${2:-}")" || return 0
  printf '%s' "${rec%%$'\x1f'*}"
}

# EVERY command that satisfies $2 (ps_is_git_push by default), each as its record from
# ps__shell_commands, "<dir>" 0x1f "<command>" 0x1e, in the order the command runs them
# (claude-config#1062). Exit 1 when no command does, 2 when nothing could read the command at all,
# which the caller has to say rather than read as "no directory named" (L490).
#
# A command whose substitution holds the action, `out=$(cd A && git push)`, is listed by the reader
# beside the action inside it, and the predicate, reading the substitution afresh, says yes to both.
# The outer one is not a second action: it is the same push, and its directory is the outer shell's,
# which is not where the push runs. So a matched record holding a substitution ($( or a backquote)
# is asked again with its substitutions emptied (lib/shell-words.py bare), and dropped only when it
# is then no longer the action: the action ran inside the substitution, and the reader lists that
# command as a record of its own. `git push origin "$(git branch)"` is still a push emptied, so it
# stays (lessons review of #1062). A bare reading that cannot run keeps the record, the direction
# that leaves an action judged.
ps__action_records() {   # $1 = command  $2 = the action's predicate
  local pred="${2:-ps_is_git_push}" rc out="" text b i end j
  local -a dirs=() texts=() wraps=()
  # Read in THIS shell (#1040), and the records copied out before any predicate runs: a predicate
  # reads its own command, and a reading can drop the ones it holds (PS__M_MAX).
  ps__read "$1"; rc=$?
  [ "$rc" -eq 1 ] && return 2
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    dirs+=("${PS__R_DIR[$i]}"); texts+=("${PS__R_TEXT[$i]}"); wraps+=("${PS__R_WRAP[$i]}"); i=$((i + 1))
  done
  [ "${#texts[@]}" -gt 0 ] || return 1
  j=0
  while [ "$j" -lt "${#texts[@]}" ]; do
    text="${texts[$j]}"; j=$((j + 1))
    # A wrapper (`bash -c '...'`, eval) holds its commands as records of their own after it, each in
    # the directory it runs in; the wrapper itself is not a second action (claude-config#1478). A
    # script run by its path or sourced (`direct`, `source`, claude-config#1623) holds no records:
    # it is the command itself, so a repo's merge tool run as `./scripts/merge-when-green.sh 7`
    # stays the merge every merge gate reads it as.
    case "${wraps[$((j - 1))]}" in ''|direct$'\x1d'*|source$'\x1d'*) ;; *) continue ;; esac
    "$pred" "$text" </dev/null || continue
    case "$text" in
      *'$('*|*'`'*)
        if b="$(printf '%s' "$text" | python3 "$PS_SHELL_WORDS" bare 2>/dev/null)" \
          && ! "$pred" "$b" </dev/null; then
          continue
        fi ;;
    esac
    out+="${dirs[$((j - 1))]}"$'\x1f'"$text"$'\x1e'
  done
  [ -n "$out" ] || return 1
  printf '%s' "$out"
}

# The FIRST such record, without its 0x1e, for ps_cd_target. Only mt_repo_dir reads that, and every
# merge gate refuses a command whose merges have more than one target before asking it
# (mt_merge_span_why in lib/merge-target.sh, claude-config#1062), so the first is the only one.
ps__action_record() {   # $1 = command  $2 = the action's predicate
  local recs rc
  recs="$(ps__action_records "$1" "${2:-}")"; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  printf '%s' "${recs%%$'\x1e'*}"
}

# The directory ONE command's `git -C <path>` options name (claude-config#589), read by
# lib/shell-words.py's gitdir mode. Since #1017 ps_repo_dir asks it of the action's own command
# only: it used to walk the whole command with a tokenizer of its own, answer with the push's -C or
# else the FIRST git -C anywhere, and stop at the first word it could not read, so an unrelated
# `git -C <other> status` decided where a later push was judged and a -C push after a heredoc
# holding an apostrophe was not found at all. It reads the words the way the push recogniser does
# (past leading reserved words and assignments, so `do git -C <wt> push` names <wt>), keeps a quoted
# path with a space whole, and composes several -C the way git does. Only a leading tilde is
# expanded; a variable is printed as written, so the caller refuses it.
ps_git_c_target() {   # $1 = one command; prints the path, or nothing
  # A command of a reading this shell holds already carries its -C directory (#1040).
  if ps__record_of "$1"; then printf '%s' "${PS__R_GITDIR[$PS__REC]}"; return 0; fi
  command -v python3 >/dev/null 2>&1 || return 0
  [ -f "$PS_SHELL_WORDS" ] || return 0
  printf '%s' "$1" | python3 "$PS_SHELL_WORDS" gitdir 2>/dev/null
}

# The command is handed to grep as a here-string in the three questions below, never piped from
# printf (claude-config#403). A quiet grep leaves on its first match, and with the match near the
# start of a command longer than a pipe buffer (a heredoc commit message) the printf was killed
# holding the rest. Every hook sourcing this file runs under pipefail, so that death became the
# answer and a present override or commit read as absent (L183). This file never says pipefail
# itself, which is how the ratchet for exactly this shape never read it.

# Does the command carry an inline `VAR=1` override, e.g. SKIP_TEST_CHECK=1?
ps_has_override() {
  # $1 command, $2 variable name
  grep -Eq "(^|[[:space:];&|])$2=1([[:space:]]|$)" <<< "$1"
}

ps_commit_in_chain() {
  # A quote may stand either side, since the commit may be a string a shell or eval runs (#1478).
  #
  # git merge --continue commits too (claude-config#3081): with a merge in progress it makes the
  # merge commit, exactly as git commit does there. Read as no commit, no gate folded that pending
  # commit in, so a conflict resolution went out unread, and ps_pending_merge_of_default, which asks
  # this, let a merge of main concluded that way through. It is the one spelling of git merge that
  # concludes a merge (measured on git 2.51.1 with MERGE_HEAD present: a git merge with anything
  # else, or nothing, is refused, and --continue takes no other argument). A git merge naming a
  # branch STARTS a merge, of which nothing is in the index when a gate runs, so it is not one.
  # One pattern with one reading of where a git starts, so the two spellings cannot come apart.
  #
  # A git may start straight after the opener of a subshell or of a command substitution, a bracket
  # or a backquote, as ps__git_add_in_chain has read an add since #2203 (claude-config#3091). Without
  # them `(git commit -m x) && git push` and `x=$(git merge --continue) && git push` were read as no
  # commit, so no gate folded the pending commit in and it went out unread. Either spelling may be
  # the last word of its command, so what closes the brackets, or a separator, may follow it with no
  # space between: `(git commit)`, `git commit;git push`.
  local runs_git='(^|[[:space:];&|"'"'"'(`])([^[:space:]]*/)?(rtk[[:space:]]+)?git([[:space:]]+[^[:space:]]+)*[[:space:]]+'
  grep -Eq "$runs_git"'(commit|merge[[:space:]]+--continue)([[:space:];&|"'"'"')`]|$)' <<< "$1"
}

# Does the command stage with a git add, and does its commit stage for itself with -a? Two
# questions, because ps_add_scope has to tell them apart: an add names what it stages, a
# `commit -a` stages every tracked change and names nothing. The first is a cheap filter only;
# ps__read_adds decides what an add really is.
#
# Two shapes the first pattern cannot see (claude-config#2203): a git written straight after a
# substitution's opener, `x=$(git add -A)` or a backquote, and an add reached through a variable,
# whose word add comes before any git (`SUB=add; git $SUB -A`) or follows a program held in one
# (`$G add -A`). So two variable shapes are handed to the parser too: a program held in a variable or
# a substitution with the word add straight after it, and a git whose subcommand, past its own
# options, is a variable or a substitution in a command that names add anywhere, alone or as a
# value. Not any $ beside any add, which hands the parser every heredoc whose prose says add.
ps__git_add_in_chain() {
  grep -Eq '(^|[[:space:];&|"'"'"'(`])([^[:space:]]*/)?(rtk[[:space:]]+)?git([[:space:]]+[^[:space:]]+)*[[:space:]]+add([[:space:]"'"'"')`]|$)' <<< "$1" && return 0
  grep -Eq '(^|[[:space:];&|(`])"?(\$[{]?[A-Za-z_][A-Za-z0-9_]*[}]?|\$\([^)]*\)|`[^`]*`)"?[[:space:]]+add([[:space:];&|)`]|$)' <<< "$1" && return 0
  grep -Eq '(^|[[:space:];&|"'"'"'(`])([^[:space:]]*/)?(rtk[[:space:]]+)?git([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|-[^Cc[:space:]][^[:space:]]*))*[[:space:]]+"?[$`]' <<< "$1" \
    && grep -Eq '(^|[[:space:];&|"'"'"'(`=])add([[:space:];&|"'"'"')`]|$)' <<< "$1"
}
# The reach the first pattern had before #2203, and still the only one an unreadable wrapper is
# judged by: a script run or a wrapper nobody can read into is refused beside a named add only where
# a git and the word add share a line, as before (#2078). The shapes #2203 added refuse only on an
# add the parser finds being run; measured over 6,597 real commands, letting them reach that rule
# too refused 40 that stage nothing, most of them a script run beside a heredoc whose prose says add.
ps__git_names_add() {
  grep -Eq '(^|[[:space:];&|"'"'"'])([^[:space:]]*/)?(rtk[[:space:]]+)?git([[:space:]]+[^[:space:]]+)*[[:space:]]+add([[:space:]"'"'"']|$)' <<< "$1"
}
ps__commit_stages_all() {
  grep -Eq 'git[[:space:]][^&|;]*commit[[:space:]][^&|;]*-[A-Za-z]*a' <<< "$1"
}

# What the git adds in a command stage, read before any of it runs. The one parser behind
# ps_add_scope and ps_add_takes_all (claude-config#442, #457); no hook keeps its own.
#
# Each shell segment is tokenised on its own, split where ps_is_git_push splits them. The whole
# command used to be tokenised at once, so the commonest commit there is, a heredoc message whose
# body holds an apostrophe, failed the read and every gate widened to the whole working tree. Now a
# segment that cannot be tokenised only matters when it is itself a git add, and a git add counts
# only in COMMAND position (after a subshell or brace opener and any inline variables), so an add
# named inside an echo or a message is not one.
#
# $2 is the question:
#   scope  prints ALL, TRACKED then the paths the adds name one per line (all but those of an add
#          that is surely -u and paths and nothing more), PATHS then the paths one per line,
#          UNKNOWN (an add was seen but could not be read, or it names nothing), or NONE (no add
#          at all)
#   takes  prints yes when any add takes more than the paths it names (ALL or TRACKED), else no;
#          when the only such adds are in a script file the command runs, two more lines follow:
#          the directory the first of them inside a repository runs in (its own git -C counted,
#          claude-config#3234), or the first when none is, then that script file's path
#
# $3, when given, is the session's directory, and asks for the script files the command runs to be
# read as well (lib/shell-words.py every_command, claude-config#2301): their commands are judged as
# the command's own, a relative script name resolved against $3. Reading only adds commands, so an
# unreadable script is judged exactly as it was without $3.
ps__read_adds() {   # $1 = command  $2 = scope | takes  $3 = the session directory, to read scripts
  # The command goes in on stdin, never in the environment: a heredoc commit message can pass the
  # platform's limit on argument and environment size, and python then never starts at all.
  #
  # The reserved words that lead a command (then, do, else, ...) are looked past, read from
  # lib/shell-words.py's tool_command, the one reading of git the push recogniser uses, so `if x; then
  # git add -A; fi` (lessons review of #1017) and `env X=1 git -C <dir> add -A` (#1188) are adds here
  # as they are to ps_is_git_add. With that file missing, any segment naming git and add is one.
  # -B: loading shell-words.py as a module would otherwise leave a bytecode cache in the hooks' lib/.
  local git_names_add=0
  ps__git_names_add "$1" && git_names_add=1
  printf '%s' "$1" | PS_MODE="${2:-scope}" PS_GIT_NAMES_ADD="$git_names_add" PS_SCRIPTS_CWD="${3:-}" PS_SHELL_WORDS="$PS_SHELL_WORDS" python3 -B -c '
import importlib.util, io, os, re, shlex, sys
cmd = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()
mode = os.environ.get("PS_MODE", "scope")
scripts_cwd = os.environ.get("PS_SCRIPTS_CWD", "")
# The script files read (claude-config#2301), (path, text) each, only when a session directory came.
scripts = [] if scripts_cwd else None
try:
    spec = importlib.util.spec_from_file_location("shell_words", os.environ["PS_SHELL_WORDS"])
    shell_words = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(shell_words)
    git_command = shell_words.git_command
    # Every command the shell would run, as segments of their own beside the cut below: the commands
    # a wrapper runs (bash -c, eval, env -S, claude-config#1478), the commands inside a command
    # substitution, `echo "$(git add -A)"` or `x=$(git add -A)` (claude-config#2203), which the cut
    # below reads only as the word after echo or an assignment, and each wrapper whose string cannot
    # be read. The cut below still reads what it always read; these only add to it.
    wrapped = shell_words.every_command(cmd, scripts_cwd, scripts) if scripts is not None \
        else shell_words.every_command(cmd)
except Exception:
    shell_words, wrapped = None, []
    # With no reader of git, any segment naming git and add is an add, the words after add its own:
    # the reading that sees more adds, never fewer (L42). A git glued behind an assignment or a
    # substitution opener, `x=$(git`, is git too (claude-config#2203).
    def git_command(toks):
        names = [re.split(r"[=(`{]", t)[-1].split("/")[-1] for t in toks]
        if "git" in names and "add" in toks:  # gh-reader: the crude reading, when there is no other
            return ("add", [], toks[toks.index("add") + 1:])
        return None
# The words of a segment, as shlex.split(posix=True) gives them, raising as it raises. shlex
# builds a word a character at a time, adding to a string held on itself, which python copies
# whole each time: a heredoc message is one word as long as the message, so the reading cost the
# square of its length, 3 seconds at 399 KB and 34 at 1.6 MB, measured on the personal MacBook on
# 2026-11-16 (claude-config#3125). shell_split,
# from lib/shell-words.py, reads a piece at a time and gives the same words (claude-config#2918);
# shlex is the reading only where that file cannot be loaded.
split_words = getattr(shell_words, "shell_split", None) or (lambda s: shlex.split(s, posix=True))
def names_an_add(text):
    # Does this text name a git add anywhere a wrapper nobody can read into might run it
    # (claude-config#2078)? The bare word add anywhere used to count, so a `git worktree add` or a
    # search whose quoted words held one was an add. Two readings, each seeing more than the parser:
    # every `git` in the text with its quotes opened, read by the one reading of git, whose
    # subcommand is add or a variable (CMD="git add -A"; eval "$CMD" is still one); and a shell word
    # that is add, or an assignment of it, outside a git command running another subcommand
    # (bash ./wrapper.sh add -A, SUB=add).
    for piece in re.split(r"[;&|()\n`]", re.sub(r"[\"\x27]", " ", text)):
        words = piece.split()
        for i in range(len(words)):
            # git_read answers None for any word that is not git, by name or by path.
            found = shell_words.git_read(words[i:])
            if found and (found[0] == "add" or "$" in found[0]):
                return True
    return add_named(text)
def add_named(text):
    # Is the word add named anywhere a variable could carry it into a command: a shell word that is
    # add, or an assignment of it, outside a git command running another subcommand (SUB=add,
    # `for s in add`, bash ./wrapper.sh add -A)? The second reading of names_an_add, and what makes
    # a git whose subcommand is a variable an add (claude-config#2203).
    for seg in re.split(r"&&|\|\||;|\||\n", text):
        try:
            toks = split_words(seg)
        except ValueError:
            toks = seg.split()
        found = git_command(toks)
        if found and found[0] and "$" not in found[0]:
            continue
        if any(t.strip("({)}") == "add" or t.endswith("=add") for t in toks):
            return True
    return False
EVERYTHING = {"-A", "--all", "--no-ignore-removal", ".", "./", ":/", "*"}
TRACKED_ONLY = {"-u", "--update"}
REDIRECT = re.compile(r"\d*(>>?|<<?)&?")
# A segment of plain words only: nothing in it can start a second command or stand for other text.
PLAIN = re.compile(r"[A-Za-z0-9_./=+,:@%~ \t-]*\Z")
# A quoted run of those same characters, which the shell reads as the words themselves. A quote
# holding anything else (a variable, a glob, the other kind of quote) is no match and stays. The
# single quote is written \x27, because this program is itself inside a pair of them.
QUOTED_PLAIN = re.compile(r"\"[A-Za-z0-9_./=+,:@%~ \t-]*\"|\x27[A-Za-z0-9_./=+,:@%~ \t-]*\x27")
saw_add, takes_all, tracked, unreadable, unread_wrapper, paths = False, False, False, False, False, []
# Each segment as (directory, script, text): the directory and the script file it is in for the
# commands of a script the command runs (claude-config#2301), None for every other.
segments = [(None, None, s) for s in re.split(r"&&|\|\||;|\||\n", cmd)]
# The text a variable could carry the word add in from: the command, and every script it runs.
named = "\n".join([cmd] + [t for _, t in (scripts or [])])
in_script, next_script = [], 0
for k, (d, text, wrapper, why, depth) in enumerate(wrapped):
    while in_script and in_script[-1][0] >= depth:
        in_script.pop()
    # A script whose commands were read has them right after its record, one deeper, in the order
    # shell_words gave the scripts (every_command), so the next entry is this one.
    if shell_words is not None and scripts and why and shell_words.script_file(why) and k + 1 < len(wrapped) \
            and wrapped[k + 1][4] == depth + 1 and next_script < len(scripts):
        in_script.append((depth, scripts[next_script][0]))
        next_script += 1
    if why:
        # A wrapper whose string cannot be read, in a command naming an add: what it stages cannot be
        # told, so it is an add nobody can account for (UNKNOWN), never no add at all (L98).
        # Judged only where a git and the word add share a line, the reach this rule had before
        # #2203 widened the filter in front of this reader (ps__git_names_add).
        if os.environ.get("PS_GIT_NAMES_ADD") == "1" and names_an_add(cmd):
            saw_add, unreadable, unread_wrapper = True, True, True
        continue
    segments.append((d, in_script[-1][1], text) if in_script else (None, None, text))
direct_takes, script_takes = False, []
for where, script, seg in segments:
    try:
        toks, readable = split_words(seg), True
    except ValueError:
        toks, readable = seg.split(), False
    while toks and toks[0].strip("({") == "":
        toks = toks[1:]
    # Which git subcommand it runs, from the one reading of git (shell-words.py git_command,
    # claude-config#1188): past reserved words, assignments, rtk, env and sudo, and the options
    # git takes itself.
    found = git_command(toks)
    # An add reached through a variable (claude-config#2203): a git whose subcommand is a variable or
    # a substitution in a command naming add (SUB=add; git $SUB -A), or a program held in one whose
    # first word is add ($G add -A, "$GIT" add ., $(command -v git) add -A). What either really runs
    # is known only as it runs, so it is an add nobody can account for, the words after it read as
    # the words of an add.
    through_variable = False
    if shell_words is not None:
        if found and re.search(r"[$`]", found[0]) and add_named(named):
            found, through_variable = ("add",) + tuple(found[1:]), True
        elif not found:
            rest, _ = shell_words.command_rest(seg)
            head = shell_words.command_words(shell_words.bare(rest))
            if len(head) > 1 and head[0][:1] in "$`" and head[1] == "add":
                found, through_variable = ("add", [], head[2:]), True
    if not found or found[0].rstrip(")}") != "add":
        continue
    saw_add = True
    if not readable or through_variable:
        unreadable = True
    skip, this_takes, updates, flagged, own = False, False, False, False, []
    for a in found[2]:
        if skip:
            skip = False
            continue
        a = a.rstrip(")}")
        m = REDIRECT.match(a)
        if m:
            skip = m.end() == len(a)
            continue
        if a in EVERYTHING:
            takes_all = this_takes = True
        elif a in TRACKED_ONLY:
            tracked = this_takes = updates = True
        elif a.startswith("-"):
            flagged = True
        elif a and readable:
            own.append(a)
    # An add with -u takes no untracked file, so the paths it names itself add nothing to the
    # tracked reading and are left out, but only where the add is surely that and nothing more:
    # its other words are all paths, and its segment is plain words, quoted or not. Any other flag
    # keeps them, because one can take the -u back (git stages the new file named after
    # `-u --no-update`, or any short form of that flag), and so does a double dash, after which a
    # -u is a file name. Anything else in the segment keeps them too, because another command in it
    # may be what names them (`git add new.txt & git add -u`, claude-config#3879).
    if not (updates and not flagged and PLAIN.match(QUOTED_PLAIN.sub("", seg))):
        for a in own:
            # Once: a command is read both by the cut and by the records of the shell reader.
            if a not in paths:
                paths.append(a)
    if this_takes:
        if script is None:
            direct_takes = True
        else:
            # The add runs where its own `git -C` sends it from the directory the script is in
            # (claude-config#3234): the `git -C "$T" add -A` of a suite fixture stages its throwaway
            # repository, never the one the session stands in. Read by shell-words.py git_dir, the
            # one reading of git -C. A variable stays as written, so the directory is one nobody can
            # name, judged as a `cd "$T"` in the script already is.
            if shell_words is not None:
                try:
                    to = shell_words.git_dir(shell_words.command_rest(shell_words.rejoin(toks))[0])
                except Exception:
                    # Unread, the add is judged where the script runs, as it was before this.
                    to = ""
                if to:
                    where = to if (to.startswith("/") or not where) else os.path.join(where, to)
            script_takes.append((where, script))
if mode == "takes":
    print("yes" if (takes_all or tracked or unread_wrapper) else "no")
    # Where an add that takes everything runs when only a script holds one (claude-config#2301): the
    # command itself has no add to find its repository by.
    if (takes_all or tracked) and not direct_takes and not unread_wrapper and script_takes:
        # The first that runs inside a repository (claude-config#3234), so an add in the directory
        # of a fixture, or one that is no repository, never stands in for a real add later in the
        # script; with none in a repository, the first, which stages nothing anywhere.
        def in_repository(d):
            # An empty directory is the session directory, never one that is no repository.
            d = os.path.abspath(d or scripts_cwd or os.getcwd())
            if not os.path.isdir(d):
                return False
            while True:
                if os.path.exists(os.path.join(d, ".git")):
                    return True
                up = os.path.dirname(d)
                if up == d:
                    return False
                d = up
        judged = next((t for t in script_takes if in_repository(t[0])), script_takes[0])
        print(judged[0])
        print(judged[1])
elif not saw_add:
    print("NONE")
elif takes_all:
    print("ALL")
elif unreadable:
    print("UNKNOWN")
elif tracked:
    # The paths other adds name follow: one may be untracked, which no add -u takes.
    print("TRACKED")
    for p in paths:
        print(p)
elif paths:
    print("PATHS")
    for p in paths:
        print(p)
else:
    print("UNKNOWN")
' 2>/dev/null
}

# What the commit in a chained `… git commit … && git push` will take BEYOND what is already in the
# index, read from the command before any of it runs (claude-config#442). This lived as inline
# python in check-style-guide.sh (written for claude-config#350) and again in a second push hook
# that needed the same reading of pending work; two copies of one rule drift, and the drift is
# silent in the worst direction, one gate reading a push's pending work one way and its sibling
# another (L370, L613).
#
# Prints a scope word on the first line and, for PATHS, one path per line after it:
#   INDEX    no add and no -a: the commit takes the index and nothing else
#   TRACKED  `git add -u`, or a `commit -a`: every tracked change. When another add also names
#            paths, they follow one per line, and the caller reads them too, because a named path
#            may be untracked and neither -u nor -a ever takes one.
#   ALL      `git add -A`, `.`, `:/` or `*`: every change, untracked files included
#   PATHS    the paths the add names, and the paths the commit names itself (`git commit <paths>`,
#            claude-config#3111), exactly as written, for the caller to resolve
#   UNKNOWN  an add this cannot account for (it names nothing, or it cannot be tokenised), or a
#            commit that names its paths in a file (--pathspec-from-file)
# UNKNOWN is an answer, not a failure: the caller must widen to the whole working tree AND say so,
# because a reading quietly narrowed to nothing reports a clean push it never measured (L98).
#
# Only meaningful for a command that commits; a caller asks ps_commit_in_chain first.
ps_add_scope() {   # $1 = command
  local out="" named="" p
  # The pattern is a cheap filter only: the parser decides, so an add named inside a message
  # (`git commit -m "fix git add"`) is not taken for one.
  if ps__git_add_in_chain "$1"; then
    out="$(ps__read_adds "$1" scope)"
    # No answer at all (python missing or dead) is the same as an add nobody can account for.
    [ -n "$out" ] || out="UNKNOWN"
  fi
  case "$out" in
    ''|NONE) if ps__commit_stages_all "$1"; then out=TRACKED; else out=INDEX; fi ;;
    # An add naming paths beside a `commit -a`: the commit takes every tracked change too, so
    # reporting the paths alone left a tracked edit nobody named unread (claude-config#457).
    PATHS*) ps__commit_stages_all "$1" && out="TRACKED${out#PATHS}" ;;
  esac
  # The paths a commit names itself, `git commit <paths>`, which it takes from the files with no add
  # (claude-config#3111). They join whatever the adds take: under ALL they are in it already, and
  # paths nobody can read from the command (a list in a file) make the whole answer UNKNOWN.
  case "$1" in *commit*) named="$(ps__commit_paths "$1")" ;; esac
  case "$named" in
    '') ;;
    UNKNOWN*) [ "$out" = ALL ] || out=UNKNOWN ;;
    *)
      case "$out" in
        INDEX) out="PATHS"$'\n'"$named" ;;
        PATHS*|TRACKED*)
          while IFS= read -r p; do
            [ -n "$p" ] || continue
            case "$out"$'\n' in *$'\n'"$p"$'\n'*) ;; *) out="$out"$'\n'"$p" ;; esac
          done <<LOOP_INPUT
$named
LOOP_INPUT
          ;;
      esac ;;
  esac
  printf '%s\n' "$out"
}

# ---- what a commit takes straight from the files (claude-config#3111) ----
# `git commit <paths>` commits those paths as they stand in the working tree, with no git add.
# Measured on git 2.51.1 in a throwaway repository: a named file's edit is in the commit while a
# file staged beside it is left out (-o, --only, the default); with -i or --include the staged file
# goes in as well; a directory takes the tracked edits under it; an untracked path is refused by
# git; and --pathspec-from-file takes the paths a file lists. The gates read a git add's paths and a
# commit -a, never these, so the real style gate exited 0 on `git commit notes/feat.txt -m x && git
# push` with a line it refuses in that file. The paths are in the command, so they are read as an
# add's are (ps_add_scope) rather than the command being refused. What is read is the working tree
# beyond the index, as for an add: a file staged beside a commit --only is still read from the
# index though the commit leaves it out, which reads more and never less.
#
# A redirection is none of the program's words, and PS_RUN_ARGS hold none (claude-config#3322). The
# reader takes each out where it makes the words, from the command's text, where a quoted `'>'` is
# still told from the operator (lib/shell-words.py tool_words). Until then each one was handed over
# among the words, five readers here stepped over it themselves, and the ones that did not took it
# for a word: the stacked branch delete gate read >/dev/null as the endpoint of a gh api and let the
# delete of a branch with a pull request based on it run unasked. With nothing to read the command
# the words are the crude cut's (ps__runs_tool), which knows no quotes, so there a word is taken for
# a redirection by its look alone, here, once, for every reader: ps__redirection says whether a word
# is one, and sets PS__REDIR_FILE to 1 when the file it names is the next word (`> out.txt`).
# A reader that judges where a command's output goes reads the command's own words, PS__W, which
# keep every redirection (ps__writes_out).
PS__REDIR_FILE=0
ps__redirection() {   # $1 = one word
  PS__REDIR_FILE=0
  case "$1" in
    [0-9]\>*|[0-9]\<*|\>*|\<*|\&\>*)
      case "$1" in *[\<\>\|]) PS__REDIR_FILE=1 ;; esac
      return 0 ;;
  esac
  return 1
}
ps__drop_redirections() {   # PS_RUN_ARGS, as the crude cut left them
  local a file=0
  local -a kept=()
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    if [ "$file" = 1 ]; then file=0; continue; fi
    if ps__redirection "$a"; then file="$PS__REDIR_FILE"; continue; fi
    kept+=("$a")
  done
  PS_RUN_ARGS=(${kept[@]+"${kept[@]}"})
}

# What closes a subshell or ends the command comes off the end of a word, into PS__WORD: everything
# from its first ), } or ; on. Those are the crude cut's, never the word's. It is the pattern
# removal ${1%%[)\};]*} for a word of ordinary length. A longer one (a message glued to its option,
# --message=..., is a word as long as the message) is split by read instead, which passes over it
# once: the removal tries every position up to the first match and bash 3.2 measures the rest of
# the string at each, so its cost grows with the square of the length (claude-config#3111).
PS__WORD=""
ps__word_end() {   # $1 = one word
  PS__WORD="$1"
  case "$1" in *[\)\}\;]*) ;; *) return 0 ;; esac
  if [ "${#1}" -le 4096 ]; then PS__WORD="${1%%[)\};]*}"; return 0; fi
  # The word holds one of the three, so the first field ends at it and the here string's own
  # newline falls in what follows. None of them is whitespace, so a word that starts with one
  # gives an empty first field, as the removal does.
  IFS=')};' read -r -d '' PS__WORD _ <<< "$1" || true
  return 0
}

# The paths the git commit last read (PS_RUN_SUB, PS_RUN_ARGS) names, into PS__COMMIT_PATHS as
# written, and PS__COMMIT_UNREAD set to 1 when it names them in a file. Every word that is no option
# and no option's value is a path, and so is everything after `--`; no word is a redirection
# (ps__redirection above), so a message or a path that only looks like one (`-m "> quoted"`,
# `'>odd'`) is read as the word it is. An option this does not
# know is taken to have no value, so its value, if it has one, is read as a path: more read, never
# less (L42). PS__COMMIT_ALL is set to 1 when the commit stages tracked changes itself: an a or a p
# in a cluster of short options before any that takes a value (-a, -am, -qam, -p), or --all,
# --patch or --interactive. Read from the options, so --allow-empty and --amend, which stage
# nothing, are not taken for it.
PS__COMMIT_PATHS=(); PS__COMMIT_UNREAD=0; PS__COMMIT_ALL=0
ps__commit_takes() {
  local a c skip=0 rest=0
  PS__COMMIT_PATHS=(); PS__COMMIT_UNREAD=0; PS__COMMIT_ALL=0
  [ "$PS_RUN_SUB" = commit ] || return 0
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    ps__word_end "$a"; a="$PS__WORD"
    [ -n "$a" ] || continue
    if [ "$rest" = 1 ]; then PS__COMMIT_PATHS+=("$a"); continue; fi
    case "$a" in
      --) rest=1 ;;
      --pathspec-from-file) PS__COMMIT_UNREAD=1; skip=1 ;;
      --pathspec-from-file=*) PS__COMMIT_UNREAD=1 ;;
      -m|-F|-C|-c|-t|--message|--file|--reuse-message|--reedit-message|--fixup|--squash|--author|--date|--template|--cleanup|--trailer) skip=1 ;;
      --all|--patch|--interactive) PS__COMMIT_ALL=1 ;;
      --*|-) ;;
      -*)
        # A cluster of short options: the first of m F C c t takes a value, the rest of the word
        # when there is any and the next word otherwise. -S and -u take theirs glued on only.
        c="${a#-}"
        while [ -n "$c" ]; do
          case "$c" in
            [mFCct]) skip=1; break ;;
            [mFCctSu]*) break ;;
            [ap]*) PS__COMMIT_ALL=1 ;;
          esac
          c="${c#?}"
        done ;;
      *) PS__COMMIT_PATHS+=("$a") ;;
    esac
  done
}

# Every path the commits in a command name, one per line, each once; the one line UNKNOWN when any
# of them names its paths in a file; nothing when none names any. Read from the one reading of the
# command, so a commit only named in a message or an echo is not one; with nothing to read the
# command, from the crude cut, whose words keep their quotes, so a message of several words reads
# as paths that are not there and the caller widens to the whole tree and says so (L42, L98).
ps__commit_paths() {   # $1 = command
  local cmd="$1" rc i end seg p unread=0 out="" loop_input
  ps__read "$cmd"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      case "${PS__R_TEXT[$i]}" in
        *commit*)
          if ps_runs_at git "$i" commit; then
            ps__commit_takes
            [ "$PS__COMMIT_UNREAD" = 1 ] && unread=1
            for p in ${PS__COMMIT_PATHS[@]+"${PS__COMMIT_PATHS[@]}"}; do
              case $'\n'"$out" in *$'\n'"$p"$'\n'*) ;; *) out="$out$p"$'\n' ;; esac
            done
          fi ;;
      esac
      i=$((i + 1))
    done
  else
    loop_input="$(ps__crude_cut "$cmd")" || true
    while IFS= read -r seg; do
      case "$seg" in *commit*) ;; *) continue ;; esac
      ps_runs_git "$seg" commit || continue
      ps__commit_takes
      [ "$PS__COMMIT_UNREAD" = 1 ] && unread=1
      for p in ${PS__COMMIT_PATHS[@]+"${PS__COMMIT_PATHS[@]}"}; do
        case $'\n'"$out" in *$'\n'"$p"$'\n'*) ;; *) out="$out$p"$'\n' ;; esac
      done
    done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  fi
  if [ "$unread" = 1 ]; then printf 'UNKNOWN\n'; else printf '%s' "$out"; fi
}

# Does a git add in this command take more than the paths it names: `-A`, `--all`, `.`, `:/`, `*`
# or `-u` (claude-config#457 item 6)? check-add-scope.sh answered this with a detector of its own.
# It is a different question from ps_add_scope's, because a `commit -a` is not an add and an add
# that names paths is scoped whatever the commit does, so it is its own entry point over the same
# parser rather than a second parser (L342). Returns 0 for yes.
#
# $2, when given, is the session's directory, and the script files the command runs are read as well
# (claude-config#2301), so `bash ./wrapper.sh` holding `git add -A` is an add that takes everything.
# Only a caller that has already asked whether the command can run a script at all
# (srw_may_run_script, lib/script-run-words.sh) should pass it, since reading starts python. When the
# only adds that take everything are in a script, PS_ADD_SCRIPT_DIR is set to the directory the
# first of them inside a repository runs in, its own git -C counted (claude-config#3234), and
# PS_ADD_SCRIPT to that script's path; both are empty otherwise.
ps_add_takes_all() {   # $1 = command  $2 = the session directory, to read the scripts it runs
  local out
  PS_ADD_SCRIPT_DIR=""; PS_ADD_SCRIPT=""
  ps__git_add_in_chain "$1" || [ -n "${2:-}" ] || return 1
  out="$(ps__read_adds "$1" takes "${2:-}")"
  [ "${out%%$'\n'*}" = "yes" ] || return 1
  case "$out" in
    *$'\n'*) out="${out#*$'\n'}"; PS_ADD_SCRIPT_DIR="${out%%$'\n'*}"; PS_ADD_SCRIPT="${out#*$'\n'}" ;;
  esac
  return 0
}

# The working tree files the commit in this command takes BEYOND the index, from ps_add_scope, as
# one list (claude-config#457). Three hooks each turned the scope into files their own way, and one
# read the whole working tree for every commit then push, which is how another session's untracked
# files came to be judged as this push's work (claude-config#350).
#
# Run inside the repository. The first line is a verdict:
#   EXACT    the list is what the commit will take
#   WIDENED  the add could not be accounted for (UNKNOWN, or a named path that is not there), so
#            the whole working tree was listed instead. The caller must say so (L98, L11).
# Then one path per line, relative to the repository root wherever the command runs: tracked files
# changed against the index (a deletion included, so a caller checks the file exists) and untracked
# files. Nothing for a command with no commit's worth of extra work (INDEX).
ps_pending_files() {   # $1 = command
  local scope kind pth verdict=EXACT paths
  scope="$(ps_add_scope "$1")"
  kind="${scope%%$'\n'*}"
  # The paths under the first line, read whole here and fed to each loop from a here document,
  # never through process substitution: the printf below would be writing while a child this shell
  # never waits for could exit, and bash 3.2 drops the rest of a write that signal interrupts
  # (claude-config#1984, L1035).
  paths="$(printf '%s\n' "$scope" | tail -n +2)" || true
  case "$kind" in
    UNKNOWN) verdict=WIDENED ;;
    PATHS)
      while IFS= read -r pth; do
        [ -n "$pth" ] || continue
        [ -e "$pth" ] || { verdict=WIDENED; break; }
      done <<LOOP_INPUT
$paths
LOOP_INPUT
      ;;
  esac
  printf '%s\n' "$verdict"
  {
    if [ "$verdict" = WIDENED ] || [ "$kind" = ALL ]; then
      git diff --name-only 2>/dev/null
      git ls-files --others --exclude-standard --full-name -- ':/' 2>/dev/null
    else
      case "$kind" in
        TRACKED)
          git diff --name-only 2>/dev/null
          while IFS= read -r pth; do
            [ -n "$pth" ] || continue
            git ls-files --others --exclude-standard --full-name -- "$pth" 2>/dev/null
          done <<LOOP_INPUT
$paths
LOOP_INPUT
          ;;
        PATHS)
          while IFS= read -r pth; do
            [ -n "$pth" ] || continue
            git diff --name-only -- "$pth" 2>/dev/null
            git ls-files --others --exclude-standard --full-name -- "$pth" 2>/dev/null
          done <<LOOP_INPUT
$paths
LOOP_INPUT
          ;;
      esac
    fi
  } | awk 'NF && !seen[$0]++'
}

# ---- where a push's range starts: the contract (claude-config#441) ----
# A push hook meets three situations, and each needs a different answer when the merge base with the
# base ref comes back as HEAD itself. One helper with one fallback served the first and was wrong
# for the other two, so each has its own entry point, and a caller picks the one for its situation:
#
#   ps_merge_base   A PLAIN push, read before it runs (PreToolUse). A merge base at HEAD is never
#                   read as an empty range: the most recent change is read instead. What it gets
#                   wrong: on a branch whose real upstream is already HEAD, a push that carries
#                   nothing re-reads the last commit, which is already on the remote. A base that is
#                   not placed on the remote is not believed at all (ps__unplaced_start, below).
#   ps_pending_base A command that COMMITS before it pushes, read before it runs. The pending commit
#                   is not in history yet and is the change, so when the base is a REMOTE ref and
#                   the merge base is HEAD, the range starts at HEAD and the caller adds the pending
#                   work. HEAD~1 there blamed the push for the last commit already on the remote,
#                   and in a one commit repository did not exist, so the gate skipped. Against a
#                   LOCAL base a merge base at HEAD says nothing about what the remote holds, so it
#                   gives the plain push answer, which for a base that is not placed on the remote
#                   is ps__unplaced_start's: every commit no remote tracking reference holds, and
#                   every file where there is none.
#   ps_pushed_base  AFTER the push (PostToolUse). The upstream now IS HEAD, so the merge base is HEAD
#                   and the plain push answer read one commit however many the push carried. It
#                   takes the upstream's previous tip from its reflog when that is an ancestor of
#                   HEAD (exactly what this push added), then the fork point from the remote's
#                   default branch (a first push of a branch), and only then the plain push answer.
#
# ps_merge_base and ps_pending_base both read the merge base through ps__base_merge_base, so a branch
# rebased onto a newer main and force pushed is judged from where it now leaves main, never from its
# pre rebase upstream tip (claude-config#456). ps_pushed_base already reaches the same answer: after
# a force push the reflog's previous tip is not an ancestor, so it falls to the default branch.
#
# Each prints a start (a commit, or a tree, below) and returns 0, or prints nothing and returns 1 when there is no range at all
# (no commits, or nothing earlier than HEAD to start from). A caller getting nothing decides for
# itself what that means, and must say so rather than read it as a clean result (L98).
#
# A base that cannot be placed on the remote (none at all, a local branch, or one sharing no history
# with HEAD) gives the widest start instead, from ps__unplaced_start: the commit everything no remote
# tracking reference holds was built on, or the id of the EMPTY TREE when there is no such commit.
# So an answer is a commit or the empty tree: a caller diffs from it, and asks git for commits only
# after checking it names one. That is the reading by full names. In a run by short names
# (ps_base_readings, below) both entry points answer as they did before claude-config#3906.

# The merge base of the base ref with HEAD, corrected for a REWRITTEN branch (claude-config#456).
# After a rebase onto a newer main, the upstream still names the pre rebase tip, which is no longer
# an ancestor of HEAD, and its merge base is the OLD fork point: every commit main gained since was
# judged as part of the push. So when the base is not an ancestor of HEAD, the merge base with the
# remote's default branch is taken too, and the NEWER of the two wins. The newer one, rather than
# always the default branch's: a branch that diverged because somebody else pushed to it was not
# rebased, and its upstream merge base is still the closer, correct start. Prints nothing when
# there is no base or no merge base; what a merge base at HEAD means is left to each entry point.
ps__base_merge_base() {   # $1 = the base ref
  local base="${1:-}" mb="" def cand
  [ -n "$base" ] || return 0
  git rev-parse --verify --quiet "$base" >/dev/null 2>&1 || return 0
  mb="$(git merge-base "$base" HEAD 2>/dev/null)"
  if [ -n "$mb" ] && ! git merge-base --is-ancestor "$base" HEAD 2>/dev/null; then
    def="$(ps__default_ref)"
    if [ -n "$def" ]; then
      cand="$(git merge-base "$def" HEAD 2>/dev/null)"
      if [ -n "$cand" ] && [ "$cand" != "$mb" ] && git merge-base --is-ancestor "$mb" "$cand" 2>/dev/null; then
        mb="$cand"
      fi
    fi
  fi
  printf '%s' "$mb"
}

# The remote's default branch as a remote tracking ref: what origin/HEAD names, then the usual
# names. Remote refs only, never a local branch, because the question is where the branch leaves
# what the remote holds.
#
# Printed as a reference named in full, refs/remotes/origin/<branch>, and only one that names a
# commit (claude-config#3906). git resolves a short name such as origin/main to a tag of that name
# first, then a local branch, and only then the remote tracking reference, so a short name means
# whatever a local `git branch origin/main` says it does. An origin/HEAD that names no commit, or
# points outside refs/remotes/origin, is passed over for the usual names.
ps__default_ref() {
  local def c
  if ps_reading_short; then
    def="$(ps__short_default_ref)" || return 1
    ps__short_named "$def"; return 0
  fi
  def="$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)"
  case "$def" in
    refs/remotes/origin/?*) if ps__names_commit "$def"; then printf '%s' "$def"; return 0; fi ;;
  esac
  for c in refs/remotes/origin/main refs/remotes/origin/master; do
    if ps__names_commit "$c"; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

# Does $1, a reference named in full, name a commit? A short name is never asked about: it is
# refused, so no caller can hand one on by mistake.
ps__names_commit() {   # $1 = a reference named in full
  case "${1:-}" in refs/?*) ;; *) return 1 ;; esac
  git rev-parse --verify --quiet "$1^{commit}" >/dev/null 2>&1
}

# A reference named in full as a person writes it (origin/main, main), for a message. Never handed
# back to git: the short form is the one a local branch or tag can answer for. A tag is shortened
# too, since the reading by short names can hold one (ps__short_named).
ps_ref_label() {   # $1 = a reference named in full
  case "${1:-}" in
    refs/remotes/*) printf '%s' "${1#refs/remotes/}" ;;
    refs/heads/*) printf '%s' "${1#refs/heads/}" ;;
    refs/tags/*) printf '%s' "${1#refs/tags/}" ;;
    *) printf '%s' "${1:-}" ;;
  esac
}

# Is the checkout at $1 standing on the remote's default branch (claude-config#599)? Work there is
# not a branch, so the lessons review of a branch is neither started at its commits nor asked at its
# pushes. With no default branch known at all (the first push of a new repository), main and master
# count as it. A detached HEAD is not on it.
#
# Yes means less is reviewed, so a run that is neither reading (ps_base_readings) answers yes only
# when both readings do (claude-config#3906).
ps_on_default_branch() {   # $1 = a directory inside the repository
  if [ -z "${PS__BASE_READING-}" ]; then
    ( PS__BASE_READING=full; ps__on_default_branch "$1" ) && ( PS__BASE_READING=short; ps__on_default_branch "$1" )
    return
  fi
  ps__on_default_branch "$1"
}
ps__on_default_branch() {   # $1 = a directory inside the repository
  local branch def
  branch="$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 1
  [ -n "$branch" ] || return 1
  def="$(cd "$1" 2>/dev/null && ps__default_ref)"
  if [ -n "$def" ]; then
    def="$(ps_ref_label "$def")"
    [ "$branch" = "${def#origin/}" ]
    return
  fi
  case "$branch" in main|master) return 0 ;; esac
  return 1
}

# The remote's default branch under every reading the run answers for, one a line: its own in a
# run that is a reading, and both, by full names first, in a run that is neither. For a question
# whose yes is a refusal and which no second run of the hook asks again: it is asked of each line
# and is yes when any line says yes. A reading that names no default branch leaves an empty line.
ps__default_refs() {
  if [ -n "${PS__BASE_READING-}" ]; then ps__default_ref; echo; return 0; fi
  ( PS__BASE_READING=full; ps__default_ref ); echo
  ( PS__BASE_READING=short; ps__default_ref ); echo
}

ps_merge_base() {   # $1 = the base ref, usually from ps_base_ref
  if ps_reading_short; then ps__short_merge_base "${1:-}"; return; fi
  ps__full_merge_base "${1:-}"
}

ps_pending_base() {   # $1 = the base ref, usually from ps_base_ref
  if ps_reading_short; then ps__short_pending_base "${1:-}"; return; fi
  ps__full_pending_base "${1:-}"
}

# The two entry points as the reading by full names answers them.
ps__full_merge_base() {   # $1 = the base ref
  local base="${1:-}" mb="" head start
  head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)"
  mb="$(ps__base_merge_base "$base")"
  start="$mb"
  if [ -z "$start" ] || [ "$start" = "$head" ]; then
    start="$(git rev-parse --verify --quiet HEAD~1 2>/dev/null)"
  fi
  # Only a base placed on the remote, and sharing history with HEAD, says where the push starts.
  if [ -n "$head" ] && { [ -z "$mb" ] || ! ps__placed "$base"; }; then
    start="$(ps__unplaced_start "$start")"
  fi
  [ -n "$start" ] || return 1
  printf '%s' "$start"
}

ps__full_pending_base() {   # $1 = the base ref
  local base="${1:-}" head mb
  head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)" || return 1
  [ -n "$head" ] || return 1
  if ps__placed "$base"; then
    mb="$(ps__base_merge_base "$base")"
    if [ "$mb" = "$head" ]; then printf '%s' "$head"; return 0; fi
  fi
  ps__full_merge_base "$base"
}

# ---- the base read two ways, and a push judged under each (claude-config#3906) ----
# The base of a push was once read by short names (origin/main), which a local branch or tag can
# answer for. Reading it by full names, and from further back when it cannot be placed on the
# remote, is right, but it is not always reading MORE. A range read from further back shows the net
# change: a line the remote holds, taken out in one unpushed commit and put back in the newest, is
# in the newest commit alone and in no diff from the remote. A file the newest commit changes with
# no added line is in one reading's list of files and not in the other's. And a default branch
# found where the short reading found none sets a merge apart that it judged whole.
#
# A gate takes more than one thing from a reading (the files, the added lines, what a merge sets
# apart, the commits), and no one start shows no less of each than two others do, so nothing is
# built from the two. Where they differ the gate is run once under each, each run a whole gate with
# one reading throughout, and the push is refused when either run refuses (ps_base_readings). The
# run by short names answers as this library did before #3906, so it refuses whatever a gate that
# read short names refused.
#
# Which reading a run is: PS__BASE_READING, short or full, and empty in a run that is neither,
# which reads by full names. It is taken from PS_BASE_READING ("short:<process id>") only when that
# names this process's parent, so the same words in any other process's environment change nothing,
# and it is taken out of the environment once read, so nothing this run starts is told it is a
# reading. Every place the two readings differ asks ps_reading_short.
#
# A hook that makes no two runs (push-scope-notice.sh), and a gate before it makes them, still ask
# where the default branch is, and nothing asks them again under the other reading. So the three
# questions they ask answer for both readings in a run that is neither: ps_on_default_branch, where
# yes means less is reviewed, is yes only when both say yes, and ps_pending_merge_of_default and
# ps_push_to_held_branch refuse when either reading does (ps__default_refs). Beside those and what
# ps_base_readings itself asks, a function that reaches ps_reading_short answers for one reading,
# and test-base-readings.sh derives which functions those are and fails a hook that names one
# before its call to ps_base_readings.
#
# A run that is a reading is also told how many seconds it has, which is where its stop is set:
# what was left of the hook's time limit when it started, less, for the run by short names of a
# gate that keeps time for two runs, what is kept for the other, and for that gate's run by full
# names a full run's time where that is the smaller number (PS_BASE_SECONDS, believed only
# with the reading). ps_reading_seconds prints the number, and returns 1 in a run that was told none. A
# gate with a long wait of its own asks it, so that it can end the wait itself and say what it did
# not judge: stopped in the wait, the run is a reading that was not judged, which refuses the push.
if [ "${PS__BASE_READING_OF-}" != "$$" ]; then
  PS__BASE_READING=""; PS__KEPT=""; PS__BASE_TOLD=""
  case "${PS_BASE_READING-}" in
    "short:$PPID") PS__BASE_READING=short ;;
    "full:$PPID") PS__BASE_READING=full ;;
  esac
  if [ -n "$PS__BASE_READING" ]; then
    PS__KEPT="${PS_BASE_KEPT-}"
    case "${PS_BASE_SECONDS-}" in
      ''|*[!0-9]*|0?*) ;;
      *) PS__BASE_TOLD="$PS_BASE_SECONDS" ;;
    esac
  fi
  unset PS_BASE_READING PS_BASE_KEPT PS_BASE_BOTH PS_BASE_SECONDS PS_BASE_RUN
  PS__BASE_READING_OF=$$
fi
ps_reading_short() { [ "${PS__BASE_READING-}" = short ]; }
ps_reading_seconds() { [ -n "${PS__BASE_TOLD-}" ] || return 1; printf '%s' "$PS__BASE_TOLD"; }

# ps_keep append|replace <file>, with what to write on standard input.
# How a gate writes anything it keeps of a push: a count, a line in a record, a stamp. A push that
# is judged under two readings is still one push, so what the two runs keep is written once: a run
# that is a reading sets its writes aside, and ps_base_readings writes those of the one reading
# whose answer it reports, and drops the other's. So the record of a push says what the push was
# told. A run that is not a reading writes there and then. Returns 1 when the write, or setting it
# aside, failed, and also when a reading can see now that the file could not be written later, so
# the gate says its record was not kept in the same cases as a single run does. A reading that reads
# the file back sees it as it stood before the push: nothing it keeps is there until it has answered.
ps_keep() {   # $1 = append | replace  $2 = the file
  local how="${1-}" file="${2-}" part
  case "$how" in append|replace) ;; *) return 2 ;; esac
  [ -n "$file" ] || return 2
  if [ -z "${PS__BASE_READING-}" ]; then
    if [ "$how" = append ]; then cat 2>/dev/null >> "$file" || return 1
    else cat 2>/dev/null > "$file" || return 1; fi
    return 0
  fi
  [ -n "${PS__KEPT-}" ] && [ -d "$PS__KEPT" ] || return 1
  if [ -e "$file" ]; then [ -f "$file" ] && [ -w "$file" ] || return 1
  else [ -d "${file%/*}" ] && [ -w "${file%/*}" ] || return 1; fi
  part="$(mktemp "$PS__KEPT/k.XXXXXX" 2>/dev/null)" || return 1
  [ -n "$part" ] || return 1
  cat 2>/dev/null > "$part" || return 1
  printf '%s' "$how" 2>/dev/null > "$part.how" || return 1
  printf '%s' "$file" 2>/dev/null > "$part.to" || return 1
  printf '%s\n' "${part##*/}" 2>/dev/null >> "$PS__KEPT/list" || return 1
  return 0
}

# Writes what one reading kept (ps_keep), in the order it kept it. A write that fails is said and
# changes no answer: the push was judged, and only its record is short.
ps__keep_write() {   # $1 = the folder the reading kept in  $2 = the hook's name
  local k how to
  [ -f "$1/list" ] || return 0
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    how="$(cat "$1/$k.how" 2>/dev/null)"; to="$(cat "$1/$k.to" 2>/dev/null)"
    case "$how" in
      append) [ -n "$to" ] && cat "$1/$k" 2>/dev/null >> "$to" ;;
      replace) [ -n "$to" ] && cat "$1/$k" 2>/dev/null > "$to" ;;
      *) false ;;
    esac || printf '%s: what this push was to leave in %s could not be written there, so that record is missing this push.\n' "$2" "${to:-a file it did not name}" >&2
  done < "$1/list"
  return 0
}

# A short name as the reference git resolves it to, named in full: what the code before #3906
# reached each time it handed the short name to git, so the run by short names can hand a full name
# to code written for one. git looks for a short name under refs, then among the tags, the local
# branches and the remote tracking references, in that order, and the first of those holding what
# the short name resolves to is the one. (git rev-parse --symbolic-full-name prints nothing for a
# name two references answer to, so it cannot be asked.) A name that resolves to nothing is
# answered as the remote tracking reference of that name, which resolves to nothing either.
ps__short_named() {   # $1 = a short name
  local id c
  id="$(git rev-parse --verify --quiet "$1" 2>/dev/null)" || id=""
  if [ -z "$id" ]; then printf 'refs/remotes/%s' "$1"; return 0; fi
  for c in "$1" "refs/$1" "refs/tags/$1" "refs/heads/$1" "refs/remotes/$1" "refs/remotes/$1/HEAD"; do
    case "$c" in refs/?*) ;; *) continue ;; esac
    if [ "$(git rev-parse --verify --quiet "$c" 2>/dev/null)" = "$id" ]; then printf '%s' "$c"; return 0; fi
  done
  printf '%s' "$id"
}

# The default branch and the base as the code before #3906 named them, word for word.
ps__short_default_ref() {
  local def c
  def="$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)"
  def="${def#refs/remotes/}"
  if [ -n "$def" ]; then printf '%s' "$def"; return 0; fi
  for c in origin/main origin/master; do
    if git rev-parse --verify --quiet "$c" >/dev/null 2>&1; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

ps__short_base_ref() {
  local up c
  up="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
  if [ -n "$up" ]; then printf '%s' "$up"; return 0; fi
  if ps__short_default_ref; then return 0; fi
  for c in main master; do
    if git rev-parse --verify --quiet "$c" >/dev/null 2>&1; then printf '%s' "$c"; return 0; fi
  done
  return 1
}

# ps_merge_base and ps_pending_base as they stood before #3906, word for word but for the name of
# the first. ps__base_merge_base, which they call, is the same code under both readings and asks
# ps__default_ref, which answers for the reading.
ps__short_merge_base() {   # $1 = the base ref
  local base="${1:-}" mb=""
  mb="$(ps__base_merge_base "$base")"
  if [ -z "$mb" ] || [ "$mb" = "$(git rev-parse HEAD 2>/dev/null)" ]; then
    mb="$(git rev-parse --verify --quiet HEAD~1 2>/dev/null)"
  fi
  [ -n "$mb" ] || return 1
  printf '%s' "$mb"
}

ps__short_pending_base() {   # $1 = the base ref
  local base="${1:-}" head mb full
  head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)" || return 1
  [ -n "$head" ] || return 1
  if [ -n "$base" ] && git rev-parse --verify --quiet "$base" >/dev/null 2>&1; then
    mb="$(ps__base_merge_base "$base")"
    full="$(git rev-parse --symbolic-full-name "$base" 2>/dev/null)"
    case "$full" in
      refs/remotes/*)
        if [ "$mb" = "$head" ]; then printf '%s' "$head"; return 0; fi ;;
    esac
  fi
  ps__short_merge_base "$base"
}

# What a reading answers wherever the other may answer differently, one answer a line: the default
# branch, the base, whether the base is a branch on the remote, and the two starts. Names and commit
# ids only: no diff is read, so nothing a checkout's settings do to a diff's text reaches it.
ps__reading_answers() {   # under the reading PS__BASE_READING names
  local base placed=no
  base="$(ps_base_ref)" || base=""
  if ps__placed "$base"; then placed=yes; fi
  printf 'default %s\nbase %s\nplaced %s\nplain %s\npending %s\n' \
    "$(ps__default_ref)" "$base" "$placed" "$(ps_merge_base "$base")" "$(ps_pending_base "$base")"
}

# Do the two readings agree here, so that a run under each would be the same run? Only when every
# answer above is the same under both AND the base is a branch on the remote. The second is not
# implied by the first: an upstream that is a local branch on HEAD, one commit past what the remote
# holds, starts both readings at that one commit, and the commit message check still sets the
# upstream's commits apart under one reading and judges them under the other.
ps__readings_agree() {
  local full short
  full="$(PS__BASE_READING=full; ps__reading_answers)"
  short="$(PS__BASE_READING=short; ps__reading_answers)"
  [ "$full" = "$short" ] || return 1
  case "$full" in *$'\nplaced yes\n'*) return 0 ;; esac
  return 1
}

# The repair for a short name that a local branch or tag answers for, and nothing when $2 is neither
# of those: a sentence is printed only for a reference that was read just now.
ps__in_the_way() {   # $1 = the short name  $2 = what git resolves it to, in full
  case "${2:-}" in
    "refs/heads/$1") printf ' The local branch %s is what answers for that short name, and git branch -m %s <another name> takes it out of the way.' "$1" "$1" ;;
    "refs/tags/$1") printf ' The tag %s is what answers for that short name, and git tag -d %s takes it out of the way.' "$1" "$1" ;;
  esac
}

# How the two readings differ in the checkout the shell stands in, as sentences for a refusal. Each
# says only what git answered just now, and a repair is named only where the reference it removes
# or resets was read.
ps__readings_how() {
  local fd sd fb sb s sym up cur gone rem out=""
  fd="$(PS__BASE_READING=full; ps__default_ref)"; sd="$(PS__BASE_READING=short; ps__default_ref)"
  fb="$(PS__BASE_READING=full; ps_base_ref)"; sb="$(PS__BASE_READING=short; ps_base_ref)"
  if [ "$fd" != "$sd" ]; then
    s="$(ps__short_default_ref)"
    out=" By full names origin's default branch is ${fd:-not known}. By its short name it is ${s:-not known}"
    if [ -n "$s" ]; then
      if git rev-parse --verify --quiet "$sd^{commit}" >/dev/null 2>&1; then out="$out, which git resolves to $sd"
      else out="$out, which names no commit"; fi
    fi
    out="$out.$(ps__in_the_way "$s" "$sd")"
    sym="$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)"
    if [ -n "$sym" ] && [ "$sym" != "$fd" ]; then
      out="$out refs/remotes/origin/HEAD points at $sym, and git remote set-head origin --auto makes it name the remote's default branch again."
    fi
  fi
  if [ "$fb" != "$sb" ] && { [ "$fb" != "$fd" ] || [ "$sb" != "$sd" ]; }; then
    s="$(ps__short_base_ref)"
    out="$out By full names the base of this push is ${fb:-not known}."
    if [ "$s" = '@{u}' ]; then
      # git hands the question back in place of a name when the upstream set for the branch is
      # not a reference this checkout holds, and a short name that is the question tells nobody
      # which branch that was.
      cur="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)"
      gone="$(git config --get "branch.$cur.merge" 2>/dev/null)"
      rem="$(git config --get "branch.$cur.remote" 2>/dev/null)"
      out="$out This branch's upstream, ${gone#refs/heads/} on ${rem:-its remote}, names no commit in this checkout (the branch is gone from the remote, or was never fetched), so by short names the push is its newest commit alone."
    else
      out="$out By its short name it is ${s:-not known}"
      if [ -n "$s" ]; then
        if git rev-parse --verify --quiet "$sb^{commit}" >/dev/null 2>&1; then out="$out, which git resolves to $sb"
        else out="$out, which names no commit"; fi
      fi
      out="$out.$(ps__in_the_way "$s" "$sb")"
    fi
  fi
  if ! ps__placed "$fb"; then
    up="$(git rev-parse --symbolic-full-name '@{u}' 2>/dev/null)"
    case "$fb" in
      refs/heads/?*)
        if [ "$fb" = "$up" ]; then out="$out This branch's upstream is the local branch $(ps_ref_label "$fb"), which says nothing of what the remote holds."
        else out="$out This branch has no upstream and this checkout holds no default branch of origin, so the only base is the local branch $(ps_ref_label "$fb"), which says nothing of what the remote holds."; fi ;;
      *) out="$out This checkout holds nothing of the remote to compare the push against." ;;
    esac
    out="$out By full names the push is every commit no branch of the remote holds, and by short names it is read as it was before."
  elif [ -z "$out" ]; then
    out=" The base, $(ps_ref_label "$fb"), shares no history with the checked out commit, so by full names the push is every commit no branch of the remote holds."
  fi
  printf '%s' "${out# }"
}

# One refusal for every way the two runs cannot be made or finished. Never a pass: a reading that
# was not judged is not a reading that allowed the push.
ps__readings_blocked() {   # $1 = the hook's name  $2 = why, as a sentence  $3 = how the readings differ
  printf 'BLOCKED: %s: this checkout gives the base of this push two readings, and a push is judged under each and refused when either refuses (claude-config#3906). %s Nothing was let through on the reading that was judged. %s\n' "$1" "$2" "$3" >&2
  exit 2
}

# ps_base_readings <payload> <limit> [after | <directory>]
# Called by every hook that reads the base of a push, once it stands in the repository (or handed
# the repository's directory) and before it reads a base. Returns 0 to carry on as one run: in a run
# that is already one of the two readings, where the two agree, outside a work tree, handed an
# empty directory by a gate that found no repository, and in a hook that runs after the command,
# which has nothing left to refuse and reads by full names, except in a question that answers for
# both readings in a run that is neither (ps_on_default_branch).
# Otherwise it runs the hook's own file once under each reading, by short names and then by full
# names, and never returns. The two share the hook's time limit, each stopped at what is left of
# it and told that number (ps_reading_seconds), and a run that could not be started or did not
# finish is a refusal (ps__readings_blocked) unless the other reading had refused already, whose
# refusal then stands.
#
# A gate whose one run can take most of a limit sized for one is registered with a limit that
# holds two, and sets PS_BASE_RUN before the call to the seconds one run may take: its own budget
# for a single judgement and what it keeps past that to say what it found. The run by short names
# is then stopped while that much, and what is kept back for a run, is still left, so the run by
# full names always starts with a full run's time, and a refusal for time says which reading was
# not judged and that the limit holds two. The run by full names is stopped at a full run's time
# as well, where that is less than all that is left (never less than the run by short names had,
# unless less is left), so one that hangs is refused in the gate's words while part of the limit
# is still to come, not ended by Claude Code beside it. The limit must hold twice the run and twice what is
# kept back, or the gate is at fault and the push refused. Only the gate's own line sets the
# name, which is taken out of the environment when this library loads.
#
# One reading is the answer, and three things are always that one reading's: the words reported,
# the note under a refusal naming the reading and saying what the other answered, and whatever the
# gate keeps of the push (ps_keep). Which one, the first of these that holds:
#   1. the run by full names refused (exit 2): it is the answer, since it is the one that reads
#      what the remote holds;
#   2. the run by short names refused (exit 2);
#   3. a run that exited 0 with a refusal on standard output, the run by full names before the other;
#   4. a run that ended on any other error, which refuses nothing, the run by full names first;
#   5. both allowed: the run by full names, or the run by short names where it alone printed an
#      answer on standard output.
# A refusal by short names ends the judging there, with the run by full names not made, since the
# push is refused whatever that run would say. A gate sets PS_BASE_BOTH=1 before the call when that
# is not enough for it: its refusal is another program's report about the base it was handed, so
# the report is of the push only when both readings were run. Then the run by full names is made
# whatever the run by short names answered. Only the gate's own line sets it: the name is taken out
# of the environment when this library loads.
ps_base_readings() {   # $1 = the payload as the hook read it  $2 = the hook's time limit, in seconds  $3 = after, or the repository's directory
  local payload="${1-}" limit="${2-}" dir="${3-.}" whole="${PS_BASE_BOTH-}" hook="${BASH_SOURCE[1]-}" name how work rc used left r other said mine theirs
  local short_rc=0 full_rc=0 unrun="" ans="" ans_rc=0 short_out full_out run="${PS_BASE_RUN-}" keep=0 took=0 stop fit="" first=0 one had
  [ -z "${PS__BASE_READING-}" ] || return 0
  [ "$dir" != after ] || return 0
  # A directory handed over empty is the gate saying it found no repository for the push. The
  # directory the hook stands in is not the push's, so it is not read in its place.
  [ -n "$dir" ] || return 0
  [ "$(git -C "$dir" rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || return 0
  ( cd "$dir" 2>/dev/null && ps__readings_agree ) && return 0
  name="${hook##*/}"
  how="$(cd "$dir" 2>/dev/null && ps__readings_how)"
  [ -n "$hook" ] && [ -f "$hook" ] \
    || ps__readings_blocked "${name:-a push gate}" "This gate could not find its own file to run once under each, which is a fault in the gate and not in the push." "$how"
  # Beneath a run of this same hook that was started as a reading, and not told which one it is:
  # going on would start two more runs from each of the two, without end.
  [ "${PS_BASE_SPLIT_OF-}" != "$hook" ] \
    || ps__readings_blocked "$name" "This run was started beneath a run of the same gate under one of the two readings and was not told which, so it cannot judge either." "$how"
  case "$limit" in
    ''|*[!0-9]*|0*) ps__readings_blocked "$name" "This gate did not say how long it may take (it handed ps_base_readings \"$limit\" where its time limit in seconds belongs), so the two runs could not share it. That is a fault in the gate and not in the push." "$how" ;;
  esac
  # A gate that keeps time for two full runs: what is kept for the run by full names while the run
  # by short names is made, and the sentence a refusal for time ends on.
  case "$run" in
    '') ;;
    *[!0-9]*|0*) ps__readings_blocked "$name" "This gate did not say how long one of its two runs may take (it set PS_BASE_RUN to \"$run\" where seconds belong), so the time for the second could not be kept. That is a fault in the gate and not in the push." "$how" ;;
    *)
      [ $(( 2 * run + 2 * PS__READING_RESERVE )) -le "$limit" ] \
        || ps__readings_blocked "$name" "This gate says one run may take $run seconds and has $limit for two, which cannot hold both. That is a fault in the gate and not in the push." "$how"
      keep=$(( run + PS__READING_RESERVE ))
      fit="The $limit seconds this gate has hold two full runs of $run each, so send the same push again when the Mac is less busy." ;;
  esac
  work="$(mktemp -d "${TMPDIR:-/tmp}/ps-base-readings.XXXXXX" 2>/dev/null)" && [ -d "$work" ] \
    && printf '%s' "$payload" > "$work/in" || {
    [ -z "${work:-}" ] || rm -rf "$work"
    ps__readings_blocked "$name" "No working folder could be made under ${TMPDIR:-/tmp} to hold the two runs." "$how"
  }
  trap 'kill -TERM "$PS__CHILD" 2>/dev/null; [ -z "$PS__WATCH" ] || kill "$PS__WATCH" 2>/dev/null; wait "$PS__CHILD" 2>/dev/null; rm -rf "$work"; exit 143' TERM HUP INT
  for r in short full; do
    used="$(ps__elapsed)"
    case "$used" in ''|*[!0-9]*) used="$limit" ;; esac
    used=$(( 10#$used + took ))
    left=$(( limit - used - PS__READING_RESERVE ))
    # Where the run is stopped: at what is left. A gate that keeps time for two has its run by
    # short names stopped while a whole run's time is still left for the run by full names, and
    # its run by full names stopped at a whole run's time where less than all that is left: what
    # was kept for it, or the stop the run by short names had where that was longer. A run by
    # full names that hangs is then refused here, in words, with the rest of the limit to come,
    # where a stop at all that is left ends beside the limit and Claude Code can end the hook first.
    stop="$left"; had="left"
    if [ "$r" != full ]; then
      stop=$(( left - keep )); first="$stop"
    elif [ -n "$fit" ]; then
      one="$keep"
      [ "$first" -le "$one" ] || one="$first"
      [ "$one" -ge "$left" ] || { stop="$one"; had="it had"; }
    fi
    if [ "$stop" -lt 1 ]; then
      if [ "$r" = full ] && [ "$short_rc" -eq 2 ]; then unrun="was not run, because the $limit seconds this gate has were spent by then"; break; fi
      rm -rf "$work"
      [ -n "$fit" ] || ps__readings_blocked "$name" "By the time the reading by $r names could start, $used of the $limit seconds this gate has were spent, which leaves too little to judge it in, so it was not judged. Send the same push again when the Mac is less busy." "$how"
      [ "$r" = full ] || ps__readings_blocked "$name" "Neither reading was judged: by the time the first could start, $used of the $limit seconds this gate has for both runs were spent, which leaves too little for two. $fit" "$how"
      ps__readings_blocked "$name" "The reading by full names was not judged: by the time it could start, $used of the $limit seconds this gate has for both runs were spent, so the two runs did not fit. $fit" "$how"
    fi
    rm -f "$work/over" "$work/late"
    mkdir "$work/kept.$r" 2>/dev/null
    ps__run_reading "$r" "$hook" "$work" "$stop"; rc=$?
    if [ -e "$work/late" ]; then
      # Stopped at a whole run's time with more of the limit left, the seconds it had are not the
      # seconds left, and the two runs were not short of room.
      if [ "$r" = full ] && [ "$short_rc" -eq 2 ]; then
        unrun="did not finish in the $stop seconds left of the $limit this gate has and was stopped, so it was not judged"
        [ "$had" = left ] || unrun="did not finish in the $stop seconds it had and was stopped, so it was not judged"
        break
      fi
      rm -rf "$work"
      [ -n "$fit" ] || ps__readings_blocked "$name" "Judging the reading by $r names did not finish in the $stop seconds left of the $limit this gate has and was stopped, so it was not judged. Send the same push again when the Mac is less busy." "$how"
      [ "$r" = full ] || ps__readings_blocked "$name" "The reading by short names was not judged: it did not finish in the $stop seconds it had and was stopped. $fit" "$how"
      [ "$had" = left ] || ps__readings_blocked "$name" "The reading by full names was not judged: it did not finish in the $stop seconds it had and was stopped. $fit" "$how"
      ps__readings_blocked "$name" "The reading by full names was not judged: it did not finish in the $stop seconds left and was stopped, so the two runs did not fit in the $limit seconds this gate has for both. $fit" "$how"
    fi
    if [ "$r" = full ]; then full_rc="$rc"; continue; fi
    short_rc="$rc"
    # A suite's row about the time limit sets the clock in place of waiting: under the hooks' test
    # marker alone, it says how many seconds the run by short names took. That only moves the
    # clock on, which can refuse a push and never let one through.
    if [ "${HOOK_TESTS_RUNNING-}" = 1 ]; then
      case "${PS_BASE_FIRST_TOOK-}" in ''|*[!0-9]*|0*) ;; *) took="$PS_BASE_FIRST_TOOK" ;; esac
    fi
    # A refusal by short names ends the judging, unless the gate asked for both readings.
    if [ "$rc" -eq 2 ] && [ "$whole" != 1 ]; then unrun="was not run"; break; fi
  done
  # Which reading is the answer (the order is in the header). Claude Code reads an answer on
  # standard output only from a run that exited 0, so a refusal there counts only from such a run.
  short_out="$(cat "$work/out.short" 2>/dev/null)"; full_out=""
  [ -n "$unrun" ] || full_out="$(cat "$work/out.full" 2>/dev/null)"
  if [ -z "$unrun" ] && [ "$full_rc" -eq 2 ]; then ans=full; ans_rc=2
  elif [ "$short_rc" -eq 2 ]; then ans=short; ans_rc=2
  elif [ "$full_rc" -eq 0 ] && ps__refused_aloud "$full_out"; then ans=full; ans_rc=0
  elif [ "$short_rc" -eq 0 ] && ps__refused_aloud "$short_out"; then ans=short; ans_rc=0
  elif [ "$full_rc" -ne 0 ]; then ans=full; ans_rc="$full_rc"
  elif [ "$short_rc" -ne 0 ]; then ans=short; ans_rc="$short_rc"
  fi
  if [ -n "$ans" ]; then
    ps__keep_write "$work/kept.$ans" "$name"
    ps__say_reading "$ans" "$work"
    rm -rf "$work"
    # A note under a refusal by exit, and under the error of the run by full names as before. A
    # run that exited 0 is heard on standard output alone, and an error of the run by short names
    # is passed on as it was.
    if [ "$ans_rc" -eq 0 ] || { [ "$ans" = short ] && [ "$ans_rc" -ne 2 ]; }; then exit "$ans_rc"; fi
    if [ "$ans" = short ]; then
      other=full; said="This refusal is from the reading by short names, which is how the base of a push was read before, and the reading by full names"
      if [ -n "$unrun" ]; then said="$said $unrun."
      elif [ "$full_rc" -eq 0 ]; then said="$said allowed the push."
      else said="$said ended on an error (exit $full_rc) and refused nothing."; fi
    else
      other=short; said="This refusal is from the reading by full names; the reading by short names"
      if [ "$short_rc" -eq 2 ]; then said="$said refused it too."
      elif [ "$short_rc" -ne 0 ]; then said="$said ended on an error (exit $short_rc) and refused nothing."
      else said="$said allowed the push."; fi
    fi
    # Whether the refusing reading judged a merge of the default branch whole where the other
    # sets it apart, asked of the range a plain push starts.
    mine="$(cd "$dir" 2>/dev/null && PS__BASE_READING="$ans" && ps_merged_apart "$(ps_merge_base "$(ps_base_ref)")")"
    theirs="$(cd "$dir" 2>/dev/null && PS__BASE_READING="$other" && ps_merged_apart "$(ps_merge_base "$(ps_base_ref)")")"
    case "$theirs" in "apart "*)
      case "$mine" in "apart "*) ;; *) said="$said By $ans names the merge of origin's default branch in this push is not set apart, so it judged both what that merge brought in and the branch's own changes." ;; esac ;;
    esac
    printf 'NOTE: %s: this checkout gives the base of this push two readings, and a push is judged under each and refused when either refuses (claude-config#3906). %s %s\n' "$name" "$said" "$how" >&2
    exit "$ans_rc"
  fi
  # Both allowed. What the run by short names said on the way is what was said before, a notice
  # that a gate could not judge included, so it is not lost where the run by full names said
  # something else: its standard error is passed on first, and its standard output where the other
  # printed none (one answer at most may stand on standard output). Its words are true of its
  # reading alone (a gate that skipped by short names may have judged by full names), so a line
  # under them says whose they are.
  if [ -s "$work/err.short" ] && ! cmp -s "$work/err.short" "$work/err.full"; then
    cat "$work/err.short" >&2 2>/dev/null
    printf 'NOTE: %s: what stands above is from the reading by short names, which is how the base of a push was read before (claude-config#3906). The reading by full names allowed the push as well, and whatever it said follows.\n' "$name" >&2
  fi
  if [ ! -s "$work/out.full" ] && [ -s "$work/out.short" ]; then
    ps__keep_write "$work/kept.short" "$name"
    cat "$work/out.short" 2>/dev/null; cat "$work/err.full" >&2 2>/dev/null
    rm -rf "$work"
    exit 0
  fi
  ps__keep_write "$work/kept.full" "$name"
  ps__say_reading full "$work"
  rm -rf "$work"
  exit 0
}

# Is what a run printed on standard output a refusal: a decision to deny, to ask, or to block? An
# ask and a block stop the command from running unasked as a denial does, so one reading's must
# not be lost to the allowing answer the other reading printed.
ps__refused_aloud() {   # $1 = what the run printed on standard output
  case "$1" in
    *'"permissionDecision": "deny"'*|*'"permissionDecision":"deny"'*|*'"permissionDecision": "ask"'*|*'"permissionDecision":"ask"'*|*'"decision": "block"'*|*'"decision":"block"'*) return 0 ;;
  esac
  return 1
}

# Is the base $1 placed on the remote: a remote tracking reference that names a commit? A local
# branch says nothing about what the remote holds, whether it is the last fallback of ps_base_ref
# or an upstream set to a local branch, and neither does a base that is missing.
ps__placed() {   # $1 = a base ref
  local full="${1:-}"
  [ -n "$full" ] || return 1
  case "$full" in refs/?*) ;; *) full="$(git rev-parse --symbolic-full-name "$full" 2>/dev/null)" ;; esac
  case "$full" in refs/remotes/?*) ps__names_commit "$full" ;; *) return 1 ;; esac
}

# Where a push starts when its base cannot be placed (claude-config#3906): the most it could hold.
# That is every commit of HEAD no remote tracking reference holds, so the start is the commit they
# were built on, and the empty tree when no remote tracking reference shares any history with HEAD
# (every file is then the push's). $1 is the start the base alone gave, which may be empty; the
# answer is never later than it, so a push is never read as holding less than it was before. With
# HEAD already on a remote there is nothing more to hold, and $1 stands.
ps__unplaced_start() {   # $1 = the start the base gave
  local given="${1:-}" empty out line wide="" held
  local -a bounds=()
  empty="$(git hash-object -t tree /dev/null 2>/dev/null)"
  # A symbolic reference is left out: one command points refs/remotes/origin/HEAD at a local
  # branch, and what it names on the remote is in the list under its own name anyway.
  held="$(git for-each-ref --format='%(refname) %(symref)' refs/remotes 2>/dev/null | awk 'NF == 1 { print "^" $1 }')"
  if [ -z "$held" ]; then
    printf '%s' "$empty"; return 0
  fi
  out="$(printf '%s\n' "$held" | git rev-list --boundary HEAD --stdin 2>/dev/null)" || { printf '%s' "$empty"; return 0; }
  [ -n "$out" ] || { printf '%s' "$given"; return 0; }
  while IFS= read -r line; do
    case "$line" in -?*) bounds+=("${line#-}") ;; esac
  done <<PS_BOUNDS
$out
PS_BOUNDS
  if [ "${#bounds[@]}" -gt 0 ]; then
    wide="$(git merge-base --octopus "${bounds[@]}" ${given:+"$given"} 2>/dev/null)"
  fi
  printf '%s' "${wide:-$empty}"
}

ps_pushed_base() {
  local head prev def cand
  head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)" || return 1
  [ -n "$head" ] || return 1
  prev="$(git rev-parse --verify --quiet '@{u}@{1}' 2>/dev/null)"
  if [ -n "$prev" ] && [ "$prev" != "$head" ] && git merge-base --is-ancestor "$prev" HEAD 2>/dev/null; then
    printf '%s' "$prev"; return 0
  fi
  def="$(ps__default_ref)"
  if [ -n "$def" ]; then
    cand="$(git merge-base "$def" HEAD 2>/dev/null)"
    if [ -n "$cand" ] && [ "$cand" != "$head" ]; then printf '%s' "$cand"; return 0; fi
  fi
  ps_merge_base "$(ps_base_ref)"
}

# ---- leaving out what a merge of the default branch brought in (claude-config#2028, #3015) ----
# A branch that merges a busy main and then pushes carries, from its last pushed tip, every change
# main gained since. Those already went through the gates on their own branches, and judging them
# again blamed the branch for lines it never wrote: on 2026-11-01 four Pivot pull requests were
# refused for size alone (#2028), and on 2026-11-14 four branches in one day were refused by the
# style and deferral gates for two lines a guide on main holds byte for byte (#3015).
#
# So the committed range is diffed not against where it starts but against what merging the newest
# default branch commit HEAD holds into that start gives, a tree git merge-tree writes without
# touching the index or the working tree (it does add objects to the repository, which gc collects).
# What is left is exactly what the branch did beyond that merge: its own commits, and anything the
# merge commit holds that is in neither parent, a conflict resolution or an edit slipped in. A
# conflicted file is written with its conflict markers, so however it was resolved, even by taking
# one side whole, it differs and is judged: the conservative side of a choice somebody made.
#
# Nothing is set apart, and the range is judged whole as before, when the range merges nothing,
# when the merged default branch commit was already in the start, or when the base IS the default
# branch (no upstream), whose merge base already starts past what was merged. The fallbacks (L93):
# with no default branch known, or a merge git cannot work out (merge-tree missing before git 2.38,
# or failing), the range is judged whole, never not at all. What that gets wrong is the defect
# itself, main's changes judged as the branch's, so the answer says why, for a refusal to carry.
# Only the default branch is set apart: a merge of any other branch brings commits the gates never
# judged on main, and they stay in.
#
# Prints one line, and nothing when there is nothing to set apart:
#   apart <tree> <commit>   diff the range from <tree>; <commit> is the default branch commit merged
#   whole <reason>          the range merges main but is judged whole, for <reason>
#
# The default branch is the one the run's reading names (ps__default_ref), so a run by short names
# sets apart exactly what was set apart before claude-config#3906, and where the two readings name
# different commits each run judges the push its own way (ps_base_readings).
ps_merged_apart() {   # $1 = where the committed range starts (a ps_*_base answer)
  local start="${1:-}" head def m out rc tree
  [ -n "$start" ] || return 0
  head="$(git rev-parse --verify --quiet HEAD 2>/dev/null)" || return 0
  [ -n "$head" ] && [ "$start" != "$head" ] || return 0
  [ -n "$(git rev-list --merges -n 1 "$start..HEAD" 2>/dev/null)" ] || return 0
  def="$(ps__default_ref)" || def=""
  if [ -z "$def" ]; then
    printf 'whole %s\n' "this checkout knows no default branch for origin (no origin/HEAD, origin/main or origin/master), so main's commits could not be told from the branch's; git fetch origin, then git remote set-head origin --auto, gives it one"
    return 0
  fi
  m="$(git merge-base "$def" HEAD 2>/dev/null)"
  [ -n "$m" ] || return 0
  git merge-base --is-ancestor "$m" "$start" 2>/dev/null && return 0
  out="$(git merge-tree --write-tree --no-messages "$start" "$m" 2>/dev/null)"; rc=$?
  tree="${out%%$'\n'*}"
  if { [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]; } && [ -n "$tree" ] \
     && git rev-parse --verify --quiet "$tree^{tree}" >/dev/null 2>&1; then
    printf 'apart %s %s\n' "$tree" "$m"
    return 0
  fi
  printf 'whole %s\n' "git merge-tree could not work out the merge of $(ps_ref_label "$def") into the last pushed commit (exit $rc; it needs git 2.38 or later)"
}

# ---- a merge of the default branch still in progress, concluded by the pushing command (claude-config#3062) ----
# ps_merged_apart sets apart a merge that is COMMITTED. In `git commit --no-edit && git push` with a
# conflicted merge of main in progress, the merge commit does not exist yet when a PreToolUse hook
# runs, so there is no merge in the range to set apart, and every gate folds the commit the command
# is about to make in as a change against HEAD, the branch's last commit: the whole of what main
# brought in reads as the branch's own. The #3015 and #3054 builders both met it.
#
# Two ways out were weighed. Reading the pending merge as a merge of its second parent would mean
# every gate diffing its pending part from a merge-tree of HEAD and that parent instead of HEAD, and
# each gate reads the pending part its own way (the index, the files an add names, the files a
# commit -a takes, new files whole), so the fix would be one opt in per gate, which a new gate
# misses without a word (L621). Refusing the combined form loses nothing: run as two commands, the
# merge commit exists when the push is judged and ps_merged_apart sets it apart, already tested. So
# push-scope-notice.sh refuses it, once, for every push gate, on this question.
#
# Asked with ps_commit_in_chain, the very question each gate asks before folding the pending commit
# in, so it is true exactly where the gates would misread. That question counts a git merge
# --continue as a commit since claude-config#3081, so `git merge --continue && git push` is refused
# here like the commit form; before, it was read as no commit by the gates and by this, and went out
# with nothing having read the merge commit.
#
# Only a merge bringing in default branch commits HEAD lacks counts: a merge of any other branch
# brings lines the gates never judged, which are the push's own and are read right already. With no
# default branch known nothing can say what came from main, and the gates judge the range whole as
# ps_merged_apart says; this answers no there rather than refusing a push the separated form would
# judge no differently.
#
# Every commit MERGE_HEAD names is read (an octopus merge names several). Prints the default
# branch's short name, for a message, and returns 0 when the command concludes such a merge; returns
# PS_NO otherwise.
ps_pending_merge_of_default() {   # $1 = the command  $2 = the repository directory (default .)
  local cmd="$1" d="${2:-.}" mh def defs sha rest m
  ps_commit_in_chain "$cmd" || return "$PS_NO"
  mh="$(git -C "$d" rev-parse --path-format=absolute --git-path MERGE_HEAD 2>/dev/null)" || return "$PS_NO"
  [ -f "$mh" ] || return "$PS_NO"
  # Yes is the refusal here, so a run that is neither reading of the base asks both and answers yes
  # when either does (claude-config#3906, ps__default_refs).
  defs="$(cd "$d" 2>/dev/null && ps__default_refs)"
  while IFS= read -r def; do
    [ -n "$def" ] || continue
    while read -r sha rest; do
      [ -n "$sha" ] || continue
      m="$(git -C "$d" merge-base "$def" "$sha" 2>/dev/null)" || continue
      [ -n "$m" ] || continue
      git -C "$d" merge-base --is-ancestor "$m" HEAD 2>/dev/null && continue
      ps_ref_label "$def"
      return 0
    done < "$mh"
  done <<PS_DEFS
$defs
PS_DEFS
  return "$PS_NO"
}

# ---- commits a command makes by a route no gate can read, then pushes (claude-config#3092) ----
# A gate folds in the commit a command is about to make only for the two spellings
# ps_commit_in_chain reads, git commit and git merge --continue, whose content is in the index when
# the gate runs. Six other git commands put commits on the branch, and what they will make exists
# nowhere a gate can read before the command runs: rebase, cherry-pick, revert, am, a merge of a
# named branch, and pull. Chained before a push, `git cherry-pick abc123 && git push`, every gate
# judged the range as it stood and said nothing of what was about to join it.
#
# Measured in throwaway repositories on git 2.51.1, one fresh repository per spelling, counting the
# commits a push would send afterwards that were not on HEAD when a gate would have run:
#   rebase       --continue 2, --skip 1, onto a branch 2
#   cherry-pick  --continue 1, of a named commit 1
#   revert       --continue 1, of a named commit 1
#   am           --continue 1, of a patch 1
#   merge        of a named branch 2 (1 when it only fast forwards, which makes no commit and still
#                puts the other branch's commits on this one, --ff-only and --no-commit included)
#   pull         1 when the branches have diverged (the merge commit, or with --rebase this branch's
#                commit replayed), 2 from a local branch; 0 when it only fast forwards to what the
#                remote already holds or finds nothing new
#   --abort and --quit of each: no commit made. --abort still moves HEAD back to where the sequence
#                began (rebase, cherry-pick, revert, am) or the index back to HEAD (merge), which
#                ps_unread_move_or_stage reads, below (claude-config#3098); --quit changes neither
# -n and --no-commit on cherry-pick and revert, and --squash and --no-commit on a merge that is not
# a fast forward, make no commit but STAGE the change, for a `git commit` later in the command, which
# the gates would fold in from an index that does not hold it yet. So they are routes too.
#
# So the rule is by command, never by spelling (L247): any of the six, unless it is abandoned or
# left (--abort, --quit), or is the git merge --continue the gates already read. A pull is refused
# whole, though one that only fast forwards sends nothing unread: which it will be is not known
# until it has fetched, and telling a pull of the branch's own remote from a pull of anything else
# would be one more reading to keep right. The cost is small where it was counted: on the personal
# MacBook, in the transcripts of the 45 days to 2026-11-16, about 4,067 Bash calls ran a push, and
# 2 of them (one command, a rebase onto main before a first push) ran any of the six before it; none
# ran a pull. That is a count by a pattern written beside this code, never by this function, so it
# sizes the cost and proves nothing about what this function matches (L107). The work MacBook is
# not counted.
#
# It refuses, like ps_pending_merge_of_default and for its reason: reading these commits before
# they exist would be a second reading in every gate, and run as two commands they are in the range
# when the push is judged, which every gate already reads.
#
# Read from the command's own words in command position (ps__read), so a commit message or a heredoc
# that only names a route is not one. Only a route with a push AFTER it in the command counts: what
# a route makes after the push is not carried by it. That is by the order the commands are written
# in, so a push in a function or a loop written before the route and run after it is not seen.
# With nothing to read the command, the crude cut answers, which can only see more routes (L42).
#
# Not read here: what moves HEAD onto commits that already exist without making one (git checkout
# or switch to another branch, git reset, and --abort, which makes no commit and still puts HEAD
# back where the sequence began), and what stages by another route (git apply --index, git stash
# pop, git rm). Those are ps_unread_move_or_stage's, below (claude-config#3098).
#
# Prints the route as written, `git rebase --continue`, `git merge`, and returns 0; returns
# PS_NO otherwise.
ps_unread_commit_route() {   # $1 = the command
  local cmd="$1" rc i end seg sub found="" loop_input
  case "$cmd" in *push*) ;; *) return "$PS_NO" ;; esac
  case "$cmd" in *rebase*|*cherry-pick*|*revert*|*merge*|*pull*|*am*) ;; *) return "$PS_NO" ;; esac
  ps__read "$cmd"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      # ps_runs_at leaves the subcommand this record does run, and its words, for ps__commit_route.
      if ps_runs_at git "$i" push; then
        [ -n "$found" ] && { printf '%s' "$found"; return 0; }
      elif [ -z "$found" ] && ps__commit_route; then
        found="$PS__ROUTE"
      fi
      i=$((i + 1))
    done
    return "$PS_NO"
  fi
  loop_input="$(ps__crude_cut "$cmd")" || true
  while IFS= read -r seg; do
    if [ -n "$found" ]; then
      case "$seg" in *push*) ps_runs_git "$seg" push && { printf '%s' "$found"; return 0; } ;; esac
      continue
    fi
    for sub in rebase cherry-pick revert am merge pull; do
      case "$seg" in *"$sub"*) ;; *) continue ;; esac
      if ps_runs_git "$seg" "$sub" && ps__commit_route; then found="$PS__ROUTE"; break; fi
    done
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return "$PS_NO"
}

# Is the git command ps_runs_at or ps_runs_git last read (PS_RUN_SUB, PS_RUN_ARGS) one of the routes
# above? Sets PS__ROUTE to it as written and returns 0; returns 1 for any other command, for one
# abandoned or left, and for the git merge --continue ps_commit_in_chain reads.
PS__ROUTE=""
ps__commit_route() {
  local a word=""
  PS__ROUTE=""
  case "$PS_RUN_SUB" in rebase|cherry-pick|revert|am|merge|pull) ;; *) return 1 ;; esac
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    ps__word_end "$a"; a="$PS__WORD"
    case "$a" in
      --abort|--quit) return 1 ;;
      --continue) [ "$PS_RUN_SUB" = merge ] && return 1; word=" --continue" ;;
      --skip) word=" --skip" ;;
    esac
  done
  PS__ROUTE="git $PS_RUN_SUB$word"
}

# ---- a branch moved, or a commit staged, by a route no gate reads, then pushed (claude-config#3098) ----
# The six commands above MAKE commits. Two more kinds of git command change what a push in the same
# command sends, after every gate has read HEAD and the index, without making one:
#
#   move   HEAD names another commit afterwards. The push then sends commits that already existed
#          and were never in the range a gate read (a checkout of another branch), or leaves out
#          ones a gate read as part of it (a reset to an earlier commit), and either way the tree it
#          sends is not the one judged.
#   stage  the index changes by a route other than git add, so a git commit later in the command
#          takes something other than what the gates folded in, which is the index as it was before
#          the command ran.
#
# Measured in throwaway repositories on git 2.51.1, one fresh repository per spelling, comparing
# HEAD, the tree the index holds and the files before and after (130 spellings):
#   checkout, switch   of a branch, a commit, `-`, --detach, --orphan, or -b/-c/-B/-C with a start
#                      point: HEAD moves. -b/-c/-B/-C with a name alone: nothing changes.
#                      `<tree> -- <paths>`: the index takes them. `-- <paths>`, `.`: files only.
#   reset              to anything but HEAD: HEAD moves. With no commit or HEAD (with or without
#                      paths, --hard or not): the index is emptied of what was staged. --soft with
#                      no commit: nothing.
#   update-ref         of HEAD or the branch: HEAD moves. symbolic-ref with a target: HEAD moves;
#                      reading it: nothing.
#   bisect start, reset; filter-branch; stash branch (onto the commit the stash was made on): HEAD moves.
#   rebase, cherry-pick, revert, am --abort   HEAD goes back to where the sequence began, off the
#                      commit it stood on when the gates ran. --quit of each: nothing.
#   merge --abort      the index goes back to HEAD. merge --quit: nothing.
#   apply              --index, --cached, --3way: the index takes the patch. Alone: files only.
#                      --check, --stat: nothing.
#   rm, mv             the index takes the removal or the rename. -n: nothing.
#   restore            --staged (-S): the index. Without it: files only.
#   stash              push, save, or bare: the index is emptied. pop, apply: the index takes what
#                      the stash held staged, a new file among it. list, show, drop, create: nothing.
#   read-tree          the index. update-index: the index, except --refresh, which changes nothing.
#   branch -f, -m, -M  nothing here: git refuses to force the current branch, and a rename keeps
#                      its commit.
#
# So the rule is by command (L247), with only the spellings measured to change nothing let through:
# a branch made where HEAD already is, paths written back from the index, the dry runs and the
# forms that only look. What cannot be told from the words is read as the worse case: `git checkout
# x` is a move though x may be a file, and `git reset x` too.
#
# A move counts with any push after it. A staging route counts only with a commit after it AND a
# push after that: with no commit the push carries what HEAD already held, which the gates read.
#
# The cost is small where it was counted: on the personal MacBook, in the transcripts of the 45
# days to 2026-11-16, of about 4,064 Bash calls that ran a push, 1 ran any of these first (a script
# in a heredoc), by a pattern written beside this code, which sizes the cost and proves nothing
# about what this function matches (L107). The same commands as the 4,067 counted above for #3092:
# each count used its own pattern for what a push is, and they differ by 3 calls. The work MacBook
# is not counted.
#
# It refuses, like ps_unread_commit_route and for its reason: the remedy is one more command, after
# which the branch and the index are what the gates read.
#
# Read as ps_unread_commit_route reads: in command position, by the order the commands are written
# in, and with nothing to read the command, by the crude cut, which can only see more (L42).
#
# Not read here: files a command writes before a git add or a commit -a in the same command (git
# apply with no --index, git checkout -- <path>, or any program), which are ps_unread_write's, below
# (claude-config#3113); a push that names another branch, which is ps_unread_push_source's (#3112);
# and git submodule add, which could not be measured and which no gate reads.
#
# Prints `move` or `stage`, a space, and the route as written (`move git checkout`, `stage git stash
# pop`) and returns 0; returns PS_NO otherwise. A move is named ahead of a staging route.
ps_unread_move_or_stage() {   # $1 = the command
  local cmd="$1" rc i end seg sub move="" stage="" taken=0 loop_input
  case "$cmd" in *push*) ;; *) return "$PS_NO" ;; esac
  case "$cmd" in
    *checkout*|*switch*|*reset*|*update-ref*|*symbolic-ref*|*bisect*|*filter-branch*|*--abort*) ;;
    *stash*|*apply*|*[[:space:]]rm*|*[[:space:]]mv*|*restore*|*read-tree*|*update-index*) ;;
    *) return "$PS_NO" ;;
  esac
  ps__read "$cmd"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      # ps_runs_at leaves the subcommand this record does run, and its words, for the two readers.
      if ps_runs_at git "$i" push; then
        [ -n "$move" ] && { printf 'move %s' "$move"; return 0; }
        [ "$taken" = 1 ] && { printf 'stage %s' "$stage"; return 0; }
      elif ps__commits_here; then
        [ -n "$stage" ] && taken=1
      elif ps__move_or_stage; then
        case "$PS__ROUTE_KIND" in
          move) [ -n "$move" ] || move="$PS__ROUTE" ;;
          *) [ -n "$stage" ] || stage="$PS__ROUTE" ;;
        esac
      fi
      i=$((i + 1))
    done
    return "$PS_NO"
  fi
  loop_input="$(ps__crude_cut "$cmd")" || true
  while IFS= read -r seg; do
    case "$seg" in
      *push*) if ps_runs_git "$seg" push; then
          [ -n "$move" ] && { printf 'move %s' "$move"; return 0; }
          [ "$taken" = 1 ] && { printf 'stage %s' "$stage"; return 0; }
          continue
        fi ;;
    esac
    for sub in commit merge checkout switch reset update-ref symbolic-ref bisect filter-branch rebase cherry-pick revert am stash apply rm mv restore read-tree update-index; do
      case "$seg" in *"$sub"*) ;; *) continue ;; esac
      ps_runs_git "$seg" "$sub" || continue
      # The crude reading takes any word of the segment for the subcommand, so a branch named merge
      # is asked about as a merge first: only an answer ends the asking.
      if ps__commits_here; then
        [ -n "$stage" ] && taken=1
        break
      elif ps__move_or_stage; then
        case "$PS__ROUTE_KIND" in
          move) [ -n "$move" ] || move="$PS__ROUTE" ;;
          *) [ -n "$stage" ] || stage="$PS__ROUTE" ;;
        esac
        break
      fi
    done
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return "$PS_NO"
}

# Is the git command last read (PS_RUN_SUB, PS_RUN_ARGS) one of the two ps_commit_in_chain reads as a
# commit, git commit or git merge --continue?
ps__commits_here() {
  local a
  [ "$PS_RUN_SUB" = commit ] && return 0
  [ "$PS_RUN_SUB" = merge ] || return 1
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    ps__word_end "$a"
    [ "$PS__WORD" = --continue ] && return 0
  done
  return 1
}

# Is the git command last read (PS_RUN_SUB, PS_RUN_ARGS) one that moves the branch or changes the
# index, by the table above? Sets PS__ROUTE to it as written and PS__ROUTE_KIND to move or stage, and
# returns 0; returns 1 for any other command and for a spelling measured to change neither.
PS__ROUTE_KIND=""
ps__move_or_stage() {
  local a word="" kind="" first="" n=0 opts=0 dashes=0 before=0 after=0 creates=0 flag=""
  PS__ROUTE=""; PS__ROUTE_KIND=""
  case "$PS_RUN_SUB" in
    checkout|switch|reset|update-ref|symbolic-ref|bisect|filter-branch|rebase|cherry-pick|revert|am|merge) ;;
    stash|apply|rm|mv|restore|read-tree|update-index) ;;
    *) return 1 ;;
  esac
  # One pass over the words: the first that is no option, how many are no option before and after a
  # `--`, how many options are anything but -q, and the flags each command's rule turns on.
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    ps__word_end "$a"; a="$PS__WORD"
    [ -n "$a" ] || continue
    if [ "$a" = -- ] && [ "$dashes" = 0 ]; then dashes=1; continue; fi
    if [ "$dashes" = 1 ]; then after=$((after + 1)); continue; fi
    case "$a" in
      -q|--quiet) ;;
      -b|-B|-c|-C|--create|--force-create) creates=$((creates + 1)) ;;
      --abort|--soft|--staged|--index|--cached|--3way|-3|-n|--dry-run|--refresh|--really-refresh)
        flag="$flag $a "; opts=$((opts + 1)) ;;
      -S*|-[!-]*S*) [ "$PS_RUN_SUB" = restore ] && flag="$flag --staged "; opts=$((opts + 1)) ;;
      -*) opts=$((opts + 1)) ;;
      *) before=$((before + 1)); [ -n "$first" ] || first="$a" ;;
    esac
  done
  n=$((before + after))
  case "$PS_RUN_SUB" in
    checkout|switch)
      if [ "$dashes" = 1 ]; then
        # `<tree> -- <paths>` stages them; `<branch> --` is the branch; `-- <paths>` writes files only.
        if [ "$before" -gt 0 ]; then
          if [ "$after" -gt 0 ]; then kind=stage; else kind=move; fi
        fi
      elif [ "$opts" = 0 ] && [ "$creates" = 1 ] && [ "$before" = 1 ]; then :   # a branch made at HEAD
      else
        # Nothing named at all, or only the dot (every file, written back from the index), is no
        # move. The dot is matched as a pattern: written as a word after a test's `=`, the helper
        # install reads the line as one that sources a file.
        case "$opts$creates$before:$first" in
          000:|001:[.]) ;;
          *) kind=move ;;
        esac
      fi ;;
    reset)
      case "$first" in
        ""|HEAD|@) case "$flag" in *" --soft "*) ;; *) kind=stage ;; esac ;;
        *) kind=move ;;
      esac ;;
    update-ref|bisect|filter-branch) kind=move ;;
    symbolic-ref) [ "$n" -ge 2 ] && kind=move ;;
    rebase|cherry-pick|revert|am) case "$flag" in *" --abort "*) kind=move; word=" --abort" ;; esac ;;
    merge) case "$flag" in *" --abort "*) kind=stage; word=" --abort" ;; esac ;;
    stash)
      case "$first" in
        list|show|drop|clear|create|store) ;;
        branch) kind=move; word=" branch" ;;
        pop|apply) kind=stage; word=" $first" ;;
        *) kind=stage ;;
      esac ;;
    apply)
      case "$flag" in
        *" --index "*|*" --cached "*|*" --3way "*|*" -3 "*) kind=stage ;;
      esac ;;
    rm|mv) case "$flag" in *" -n "*|*" --dry-run "*) ;; *) kind=stage ;; esac ;;
    restore) case "$flag" in *" --staged "*) kind=stage ;; esac ;;
    read-tree) kind=stage ;;
    update-index)
      # Only a refresh, alone or with -q, was measured to change nothing.
      case "$flag" in *" --refresh "*|*" --really-refresh "*) [ "$opts" = 1 ] && [ "$n" = 0 ] || kind=stage ;; *) kind=stage ;; esac ;;
  esac
  [ -n "$kind" ] || return 1
  PS__ROUTE="git $PS_RUN_SUB$word"; PS__ROUTE_KIND="$kind"
}

# ---- files written, then staged, committed and pushed in one command (claude-config#3113) ----
# The gates read the working files as they stand BEFORE the command runs. A command that writes a
# file and then stages, commits and pushes it sends lines no gate read: the real style gate exited 0
# on `cp held.txt notes/copied.md && git add -A && git commit -m x && git push`, and exited 2 on the
# add, commit and push once the copy was already made. Measured the same for a copy onto a tracked
# file before a commit -a or a commit naming the path, an append by redirection, sed -i, git apply
# with no --index, and a script.
#
# What a program will write is nowhere to be read before it runs, so this refuses, once, as the two
# questions above do: run as two commands, the files are written when the gates read them.
#
# The rule is by the state reached, never by a list of programs that write (L247, L96): ANY command
# before the staging step counts, unless it is one measured to change no file. Those are:
#   cd, pushd, popd, true, :, test, [, [[, echo, printf, pwd, export, set, ls, cat, head, tail,
#   grep, wc, sleep, and what closes a block (fi, done, esac), with no output sent into a file;
#   git status, diff, log, show, rev-parse, rev-list, branch, tag, fetch, remote, ls-files,
#   merge-base, describe, and a checkout -b or switch -c of a new name alone, with no --output and
#   no output sent into a file; and a git add or git commit, which stage or commit and write nothing.
# Each was run in a throwaway repository with the files hashed before and after. A redirection to
# /dev/null or to another descriptor (2>&1) writes no file. A wrapper whose commands were read
# (bash -c '...') is judged by them; a script file, or a wrapper nobody can read into, may write.
#
# It counts only in this order: something that may write, then a staging step (a git add, or a
# commit that takes files itself: -a, paths it names, or a list of them in a file), then a commit
# (that same one will do), then a push. A write after the last staging step is not in the commit; a
# write nothing stages is not either; and with no push nothing is sent.
#
# The cost is small where it was counted: on the personal MacBook, in the transcripts of the 45
# days to 2026-11-16, of about 4,005 Bash calls that ran a push, 11 staged, committed and pushed in
# one command, and 2 of those ran anything outside the list first (both building a throwaway
# repository), by a pattern written beside this code, which sizes the cost and proves nothing about
# what this function matches (L107). The work MacBook is not counted.
#
# Read as the two questions above read: in command position, by the order the commands are written
# in, and with nothing to read the command, by the crude cut, where a segment is let stand only when
# its first word is one of the commands above that is no git: which subcommand a git runs is the
# reader's to say, so with no reader any git but an add, a commit or a push may write.
#
# Prints what may write, as written (`cp`, `git apply`, `echo into a file`), and returns 0; returns
# PS_NO otherwise.
ps_unread_write() {   # $1 = the command
  local cmd="$1" rc i end seg prog wrote="" stale="" taken=0 loop_input
  case "$cmd" in *push*) ;; *) return "$PS_NO" ;; esac
  case "$cmd" in *commit*|*merge*) ;; *) return "$PS_NO" ;; esac
  ps__read "$cmd"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      # ps_runs_at leaves the subcommand this record does run, and its words, for the readers below.
      if ps_runs_at git "$i" push; then
        [ "$taken" = 1 ] && { printf '%s' "$stale"; return 0; }
      elif ps__commits_here; then
        ps__commit_takes
        if [ -n "$wrote" ] && [ -z "$stale" ]; then
          if [ "${#PS__COMMIT_PATHS[@]}" -gt 0 ] || [ "$PS__COMMIT_UNREAD" = 1 ] || [ "$PS__COMMIT_ALL" = 1 ]; then
            stale="$wrote"
          fi
        fi
        [ -n "$stale" ] && taken=1
      elif [ "$PS_RUN_SUB" = add ]; then
        [ -n "$wrote" ] && [ -z "$stale" ] && stale="$wrote"
      elif [ -z "$wrote" ]; then
        prog=""; read -r prog _ <<< "${PS__R_CMD[$i]}" || true
        case "${PS__R_WRAP[$i]}" in
          # A script file, or a wrapper whose string nobody can read: what it runs is not known.
          *$'\x1d'*) wrote="${prog:-${PS__R_WRAP[$i]%%$'\x1d'*}}" ;;
          '') ps__words_at "$i"; ps__may_write "$prog" && wrote="$PS__WRITER" ;;
          # A wrapper whose commands were read: they are records of their own, right after it.
        esac
      fi
      i=$((i + 1))
    done
    return "$PS_NO"
  fi
  loop_input="$(ps__crude_cut "$cmd")" || true
  while IFS= read -r seg; do
    case "$seg" in *[![:space:]]*) ;; *) continue ;; esac
    if ps_runs_git "$seg" push; then
      [ "$taken" = 1 ] && { printf '%s' "$stale"; return 0; }
      continue
    fi
    if ps_runs_git "$seg" commit || { ps_runs_git "$seg" merge && ps__commits_here; }; then
      ps__commit_takes
      if [ -n "$wrote" ] && [ -z "$stale" ]; then
        if [ "${#PS__COMMIT_PATHS[@]}" -gt 0 ] || [ "$PS__COMMIT_UNREAD" = 1 ] || [ "$PS__COMMIT_ALL" = 1 ]; then
          stale="$wrote"
        fi
      fi
      [ -n "$stale" ] && taken=1
      continue
    fi
    if ps_runs_git "$seg" add; then
      [ -n "$wrote" ] && [ -z "$stale" ] && stale="$wrote"
      continue
    fi
    [ -z "$wrote" ] || continue
    ps__crude_program "$seg"
    ps__may_write "$PS__PROG" && wrote="$PS__WRITER"
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return "$PS_NO"
}

# The words of the record at $1 of a reading this shell holds, into PS__W.
PS__W=()
ps__words_at() {   # $1 = record index
  local n
  PS__W=()
  [ -n "${PS__R_WORDS[$1]}" ] || return 0
  # To the end of the field, never a line; the here string's one newline comes off the last word.
  IFS=$'\x1f' read -r -d '' -a PS__W <<< "${PS__R_WORDS[$1]}" || true
  n=$(( ${#PS__W[@]} - 1 ))
  # Tested before it is removed, as in ps__read: a removal that matches nowhere costs the square of
  # the word's length on bash 3.2.
  if [ "$n" -ge 0 ]; then case "${PS__W[$n]}" in *$'\n') PS__W[$n]="${PS__W[$n]%$'\n'}" ;; esac; fi
  return 0
}

# With nothing to read the command: one segment of the crude cut as a program and its words (PS__W).
# Past what opens a subshell or a block, reserved words and plain assignments. Only for
# ps__may_write, which lets a segment stand on its FIRST word alone, so a word this cannot place (an
# assignment holding a substitution) is the program, and one that is not on the list. A git is never
# let stand here: which subcommand it runs is read in one place (lib/shell-words.py, asked through
# ps_runs_git), and this does not keep a second reading of it by counting words (claude-config#1188,
# lib/word-position-scan.py). PS_RUN_SUB is left empty, so ps__may_write judges the program alone.
PS__PROG=""
ps__crude_program() {   # $1 = one segment of ps__crude_cut
  local w="" k=0 n
  PS__PROG=""; PS_RUN_SUB=""; PS_RUN_ACT=""; PS_RUN_ARGS=(); PS__W=()
  read -r -a PS__W <<< "$1" || true
  n=${#PS__W[@]}
  while [ "$k" -lt "$n" ]; do
    w="${PS__W[$k]}"
    while :; do case "$w" in [\(\{]*) w="${w#?}" ;; *) break ;; esac; done
    case "$w" in
      ''|then|do|else|elif|if|while|until|'!'|time) ;;
      [A-Za-z_]*=*) case "$w" in *'$('*|*'`'*) break ;; esac ;;
      *) break ;;
    esac
    k=$((k + 1))
  done
  [ "$k" -lt "$n" ] || return 0
  PS__PROG="$w"
  # An rtk in front is looked past, and a program that is git is named with the word after it, so
  # the refusal says `git apply` and not `git`. Whether the word is git is asked of the one reading
  # of git (ps_runs_git, on the word with a subcommand after it), never compared here.
  if [ "${w##*/}" = rtk ] && [ "$((k + 1))" -lt "$n" ]; then k=$((k + 1)); w="${PS__W[$k]}"; fi
  if [ "$((k + 1))" -lt "$n" ] && ps_runs_git "$w status" status; then
    ps__word_end "${PS__W[$((k + 1))]}"
    PS__PROG="$w $PS__WORD"
  fi
  PS_RUN_SUB=""; PS_RUN_ACT=""; PS_RUN_ARGS=()
  return 0
}

# Does a command send output into a file? Asked of its words: `> f`, `>> f`, `2> f`, `&> f`, `>| f`,
# with the file glued on or as the next word. /dev/null, and a copy of one descriptor onto another
# (2>&1, >&2), write no file.
ps__writes_out() {   # $@ = one command's words
  local a next=0
  for a in "$@"; do
    if [ "$next" = 1 ]; then
      next=0
      [ "$a" = /dev/null ] || return 0
      continue
    fi
    case "$a" in
      [0-9]\>\&[0-9-]*|\>\&[0-9-]*) ;;
      [0-9]\>|[0-9]\>\>|\>|\>\>|\&\>|\&\>\>|\>\||[0-9]\>\|) next=1 ;;
      [0-9]\>*|\>*|\&\>*)
        a="${a##*>}"; a="${a#|}"
        [ "$a" = /dev/null ] || return 0 ;;
    esac
  done
  [ "$next" = 1 ]
}

# May the command last read write a file? $1 is its program as written, PS_RUN_SUB and PS_RUN_ARGS
# its git reading (PS_RUN_SUB empty when it is no git) and PS__W its words. Returns 1 only for the
# commands the table above lists, measured to change no file; for anything else sets PS__WRITER to
# what the refusal names and returns 0.
PS__WRITER=""
ps__may_write() {   # $1 = the program as written
  local prog="${1##*/}" sub="$PS_RUN_SUB" a n=0 creates=0 other=0
  PS__WRITER=""
  if [ -n "$sub" ]; then
    case "$sub" in
      status|diff|log|show|rev-parse|rev-list|branch|tag|fetch|remote|ls-files|merge-base|describe) ;;
      checkout|switch)
        # Only a branch made where HEAD already is: one create option, one name, nothing else.
        for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
          ps__word_end "$a"; a="$PS__WORD"
          case "$a" in
            ''|-q|--quiet) ;;
            -b|-c|--create) creates=$((creates + 1)) ;;
            -*) other=1 ;;
            *) n=$((n + 1)) ;;
          esac
        done
        if [ "$other" != 0 ] || [ "$creates" != 1 ] || [ "$n" != 1 ]; then PS__WRITER="git $sub"; return 0; fi ;;
      *) PS__WRITER="git $sub"; return 0 ;;
    esac
    for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
      case "$a" in --output|--output=*) PS__WRITER="git $sub"; return 0 ;; esac
    done
    if ps__writes_out ${PS__W[@]+"${PS__W[@]}"}; then PS__WRITER="git $sub into a file"; return 0; fi
    return 1
  fi
  # A program written with a folder in front (./cat, bin/test, scripts/set) is whatever file is
  # there, never the command of that name the list measured, so it may write.
  case "$1" in */*) PS__WRITER="$1"; return 0 ;; esac
  case "$prog" in
    '') return 1 ;;
    cd|pushd|popd|true|:|test|'['|'[['|echo|printf|pwd|export|set|ls|cat|head|tail|grep|wc|sleep|fi|done|esac) ;;
    *) PS__WRITER="$1"; return 0 ;;
  esac
  if ps__writes_out ${PS__W[@]+"${PS__W[@]}"}; then PS__WRITER="$prog into a file"; return 0; fi
  return 1
}

# ---- a push that names what it sends (claude-config#3112) ----
# Every gate reads the branch checked out: its range, from where it leaves the base to HEAD, and its
# working files. A push can name something else: on feat, `git push origin other` sends the branch
# other, and the real style gate exited 0 on a line only other holds, where the same push made from
# a checkout of other exited 2. So did other:other, +other:refs/heads/x, a tag on other, and --all.
#
# What the push names is in the command, so it is READ first, and most of it is what the gates
# already judged:
#   HEAD, @, the branch checked out by its name (or as HEAD:<any name>): the gates read exactly this.
#   $(git branch --show-current) and the three other spellings of the same (git rev-parse
#   --abbrev-ref HEAD, git symbolic-ref --short HEAD, with or without --quiet): the branch checked out.
#   a name this command makes where HEAD is before the push (git checkout -b, git switch -c, git
#   branch <name>, git tag <name>): it holds what HEAD holds.
#   anything whose commits are all in HEAD's history or already on the remote: a branch already
#   pushed, main once the branch has merged it, a tag on HEAD, HEAD~1. The push then gives the
#   remote nothing the gates did not read. Asked of git as
#       git rev-list --count <source> --not HEAD --remotes=<the remote pushed to>
#   and measured in a throwaway repository: 1 for a branch with a commit of its own, 0 for each of
#   those. A remote named by a URL has no remote tracking refs here, so only HEAD's history counts.
#   a deletion (--delete, -d, an empty source) and a dry run: nothing is sent.
#
# What is left cannot be judged from here, and is refused with its own kind (L11):
#   other       the source holds commits that are neither in HEAD's history nor on the remote. The
#               gates read this checkout's branch and files, never that one's, so the remedy is to
#               push it from a checkout of it. --all, --branches, --mirror and --tags are asked the
#               same of every branch, ref or tag they send.
#   unresolved  the source is not a commit git can name before the command runs: a variable, a
#               substitution, a pattern, or a name that is no branch, tag or commit here.
#   moved       the command makes or moves the source before the push (git branch with a start point
#               or a force, git tag the same, git fetch <src>:<name>, git worktree add -b), or
#               commits before pushing a ref that is not the branch checked out, so where it will
#               stand is not known when the gates run.
#
# Why refuse `other` rather than read that branch's range in every gate: several gates judge the
# working files (the scanners run the suites in them, the test gate reads them), and the files here
# are another branch's. A checkout of the branch is the one place every gate can judge it.
#
# What it costs could not be counted by a pattern: which branch was checked out when a push ran is
# not in the transcripts (the recorded branch lags, and a cd carries over from an earlier call).
# Asked instead of each checkout's own reflog, for the checkouts that still exist on the personal
# MacBook on 2026-11-16: of 107 pushes naming a branch in the 45 days before, 104 named the branch
# checked out there and 3 another one, all three from a main session, and none of the three can be
# judged today because the branches are gone. The other 1,915 ran in worktrees since removed. So
# pushing another branch does happen, rarely, and how many of those held unread commits is unknown.
# The work MacBook is not counted.
#
# Not read: a push that names no refspec under push.default=matching or a remote.<name>.push
# setting, which can send other branches too.
#
# Prints the kind, a space, and the source as written (`other other`, `unresolved $BRANCH`, `moved
# v9`, `other --all`) for the first refspec that cannot be judged, and returns 0; returns PS_NO otherwise.
PS__SRC_MADE=" "; PS__SRC_MADE_CUR=" "; PS__SRC_MOVED=" "; PS__SRC_COMMITTED=0
ps_unread_push_source() {   # $1 = the command  $2 = the repository directory the push runs in (default .)
  ps__walk_pushes "$1" "${2:-.}" ps__push_sources
}

# Every git push in the command, in order, handed to a judge: $3, a function given the repository
# directory, which reads the push last read (PS_RUN_ARGS, as ps__push_words does) and returns 0 with
# PS__SOURCE set for the first thing it refuses. Every other git command is handed to ps__ref_step on
# the way, so a judge can see the names the command makes or moves before its push. Prints PS__SOURCE
# and returns 0 for the first refusal; returns PS_NO when the judge refuses nothing. One walk for
# every question about what a push names (claude-config#3112, #3338), so they cannot read the same
# command differently.
ps__walk_pushes() {   # $1 = the command  $2 = the repository directory  $3 = the judge
  local cmd="$1" dir="$2" judge="$3" rc i end seg sub loop_input
  PS__SRC_MADE=" "; PS__SRC_MADE_CUR=" "; PS__SRC_MOVED=" "; PS__SRC_COMMITTED=0
  case "$cmd" in *push*) ;; *) return "$PS_NO" ;; esac
  ps__read "$cmd"; rc=$?
  if [ "$rc" -ne 1 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      # ps_runs_at leaves the subcommand this record does run, and its words, for the readers below.
      if ps_runs_at git "$i" push; then
        if "$judge" "$dir"; then printf '%s' "$PS__SOURCE"; return 0; fi
      else
        ps__ref_step
      fi
      i=$((i + 1))
    done
    return "$PS_NO"
  fi
  loop_input="$(ps__crude_cut "$cmd")" || true
  while IFS= read -r seg; do
    case "$seg" in
      *push*) if ps_runs_git "$seg" push; then
          if "$judge" "$dir"; then printf '%s' "$PS__SOURCE"; return 0; fi
          continue
        fi ;;
    esac
    for sub in commit merge checkout switch branch tag fetch worktree; do
      case "$seg" in *"$sub"*) ;; *) continue ;; esac
      ps_runs_git "$seg" "$sub" || continue
      ps__ref_step
      break
    done
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  return "$PS_NO"
}

# A ref's name without the folder git files it under, into PS__SHORT.
PS__SHORT=""
ps__short_ref() {   # $1 = a ref as written
  PS__SHORT="${1#refs/heads/}"; PS__SHORT="${PS__SHORT#refs/tags/}"
  PS__SHORT="${PS__SHORT#heads/}"; PS__SHORT="${PS__SHORT#tags/}"
}

# What the git command last read (PS_RUN_SUB, PS_RUN_ARGS) does to the names a later push may send,
# for ps_unread_push_source: a commit is noted; a name made where HEAD is goes into PS__SRC_MADE (git
# branch, git tag) or PS__SRC_MADE_CUR (git checkout -b, git switch -c, which also check it out);
# a name made with a start point, forced, renamed, deleted, fetched into or made by git worktree add
# goes into PS__SRC_MOVED. Where the words cannot say which, the name is taken as moved.
ps__ref_step() {
  local a n=0 opts=0 creates=0 skip=0 names=" " flag=""
  case "$PS_RUN_SUB" in
    commit) PS__SRC_COMMITTED=1; return 0 ;;
    merge) ps__commits_here && PS__SRC_COMMITTED=1; return 0 ;;
    checkout|switch|branch|tag|fetch|worktree) ;;
    *) return 0 ;;
  esac
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    ps__word_end "$a"; a="$PS__WORD"
    [ -n "$a" ] || continue
    case "$PS_RUN_SUB" in
      checkout|switch)
        case "$a" in
          -q|--quiet) ;;
          -b|-c|--create) creates=$((creates + 1)) ;;
          -*) opts=$((opts + 1)) ;;
          *) n=$((n + 1)); ps__short_ref "$a"; names="$names$PS__SHORT " ;;
        esac ;;
      branch)
        case "$a" in
          -q|--quiet) ;;
          -*) opts=$((opts + 1)) ;;
          *) n=$((n + 1)); ps__short_ref "$a"; names="$names$PS__SHORT " ;;
        esac ;;
      tag)
        case "$a" in
          -a|-s|-e|-q|--annotate|--sign|--no-sign|--edit) ;;
          -m|-F|-u|--message|--file|--local-user|--cleanup) skip=1 ;;
          --message=*|--file=*|--local-user=*|--cleanup=*|-m?*|-F?*|-u?*) ;;
          -*) opts=$((opts + 1)) ;;
          *) n=$((n + 1)); ps__short_ref "$a"; names="$names$PS__SHORT " ;;
        esac ;;
      fetch)
        case "$a" in
          -*) ;;
          *:?*) ps__short_ref "${a##*:}"; names="$names$PS__SHORT " ;;
        esac ;;
      worktree)
        if [ "$flag" = b ]; then flag=""; ps__short_ref "$a"; names="$names$PS__SHORT "
        else case "$a" in -b|-B) flag=b ;; esac; fi ;;
    esac
  done
  [ "$names" != " " ] || return 0
  case "$PS_RUN_SUB" in
    checkout|switch)
      [ "$opts" = 0 ] && [ "$creates" = 1 ] && [ "$n" = 1 ] && PS__SRC_MADE_CUR="$PS__SRC_MADE_CUR${names# }" ;;
    branch|tag)
      if [ "$opts" = 0 ] && [ "$n" = 1 ]; then PS__SRC_MADE="$PS__SRC_MADE${names# }"
      else PS__SRC_MOVED="$PS__SRC_MOVED${names# }"; fi ;;
    *) PS__SRC_MOVED="$PS__SRC_MOVED${names# }" ;;
  esac
  return 0
}

# Does this text open more round brackets than it closes? For putting back together a substitution
# the reader cut at its spaces. Text longer than any refspec is not counted and is not open: it is
# then judged as it stands, and a substitution in it cannot be resolved.
ps__bracket_open() {   # $1 = text
  local o c
  [ "${#1}" -le 4096 ] || return 1
  o="${1//[^(]/}"; c="${1//[^)]/}"
  [ "${#o}" -gt "${#c}" ]
}

# The refspecs of the git push last read (PS_RUN_ARGS), judged in the repository at $1 by the rule
# above. Sets PS__SOURCE to the kind and the source as written and returns 0 for the first that
# cannot be judged; returns 1 when the gates read everything the push sends.
PS__SOURCE=""
ps__push_sources() {   # $1 = the repository directory
  local dir="$1" a dry del wide remote src ref short cur count rs="" tag=0 revs
  local -a specs=()
  PS__SOURCE=""
  ps__push_words
  dry="$PS__PW_DRY"; del="$PS__PW_DEL"; wide="$PS__PW_WIDE"; remote="$PS__PW_REMOTE"
  specs=(${PS__PW_SPECS[@]+"${PS__PW_SPECS[@]}"})
  # Nothing is sent by a dry run, and with --delete every refspec is a deletion.
  [ "$dry" = 1 ] && return 1
  [ "$del" = 1 ] && return 1
  # With no commit yet there is nothing to compare against, and git refuses the push itself.
  git -C "$dir" rev-parse --verify --quiet 'HEAD^{commit}' >/dev/null 2>&1 || return 1
  cur="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null)" || cur=""
  if [ -z "$remote" ]; then
    [ -z "$cur" ] || remote="$(git -C "$dir" config --get "branch.$cur.remote" 2>/dev/null)" || remote=""
    [ -n "$remote" ] || remote=origin
  fi
  # Only a remote this repository has by that name has remote tracking refs to read.
  case "$remote" in
    ''|*[!A-Za-z0-9._/-]*) ;;
    *) if git -C "$dir" config --get "remote.$remote.url" >/dev/null 2>&1; then rs="--remotes=$remote"; fi ;;
  esac
  if [ -n "$wide" ]; then
    case "$wide" in --mirror) revs=--all ;; --tags) revs=--tags ;; *) revs=--branches ;; esac
    count="$(git -C "$dir" rev-list --count "$revs" --not HEAD ${rs:+"$rs"} 2>/dev/null)" || count=""
    case "$count" in
      0) ;;
      ''|*[!0-9]*) PS__SOURCE="unresolved $wide"; return 0 ;;
      *) PS__SOURCE="other $wide"; return 0 ;;
    esac
  fi
  for a in ${specs[@]+"${specs[@]}"}; do
    # `tag <name>` is the tag of that name.
    if [ "$a" = tag ] && [ "$tag" = 0 ]; then tag=1; continue; fi
    src="${a#+}"
    case "$src" in *:*) src="${src%%:*}" ;; esac
    # An empty source deletes.
    if [ -z "$src" ]; then tag=0; continue; fi
    ref="$src"
    if [ "$tag" = 1 ]; then ref="refs/tags/$src"; tag=0
    else
      ps__names_head "$src" && continue
      if [ -n "$cur" ]; then
        case "$src" in "$cur"|"refs/heads/$cur"|"heads/$cur") continue ;; esac
      fi
    fi
    case "$src" in *'$'*|*'`'*|*'*'*|*'?'*|*'['*) PS__SOURCE="unresolved $src"; return 0 ;; esac
    ps__short_ref "$src"; short="$PS__SHORT"
    case "$PS__SRC_MOVED" in *" $short "*) PS__SOURCE="moved $src"; return 0 ;; esac
    if git -C "$dir" rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1; then
      # It stands somewhere now. A commit this command makes first may be what it is about to carry.
      if [ "$PS__SRC_COMMITTED" = 1 ]; then PS__SOURCE="moved $src"; return 0; fi
      count="$(git -C "$dir" rev-list --count "$ref" --not HEAD ${rs:+"$rs"} 2>/dev/null)" || count=""
      case "$count" in
        0) ;;
        ''|*[!0-9]*) PS__SOURCE="unresolved $src"; return 0 ;;
        *) PS__SOURCE="other $src"; return 0 ;;
      esac
    else
      # It is nothing yet: read only when this command makes it where HEAD is before the push.
      case "$PS__SRC_MADE$PS__SRC_MADE_CUR" in
        *" $short "*) ;;
        *) PS__SOURCE="unresolved $src"; return 0 ;;
      esac
    fi
  done
  return 1
}

# Is a push's source, as written, the commit checked out? HEAD, @, and the four spellings of the
# branch checked out that ask git for it (claude-config#3112).
ps__names_head() {   # $1 = the source as written
  case "$1" in
    HEAD|@) return 0 ;;
    '$(git branch --show-current)'|'$(git rev-parse --abbrev-ref HEAD)'|'$(git symbolic-ref --short HEAD)'|'$(git symbolic-ref --quiet --short HEAD)') return 0 ;;
  esac
  return 1
}

# The words of the git push last read (PS_RUN_ARGS), sorted once for every question that judges a
# push's refspecs: PS__PW_REMOTE (the remote as written, or empty), PS__PW_SPECS (the refspecs as
# written), PS__PW_DRY and PS__PW_DEL (1 for a dry run or --delete), PS__PW_WIDE (--all,
# --branches, --mirror or --tags, or empty). One reading, so the questions cannot disagree about
# which word is the remote and which a refspec (claude-config#3338).
PS__PW_REMOTE=""; PS__PW_DRY=0; PS__PW_DEL=0; PS__PW_WIDE=""; PS__PW_SPECS=()
ps__push_words() {
  local a c skip=0 n=0 dry=0 del=0 wide="" remote="" part=""
  local -a specs=()
  for a in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    # A substitution written with no quotes round it arrives cut at its spaces, `$(git`,
    # `rev-parse`, `--abbrev-ref`, `HEAD)`, so it is put back together before anything is asked of
    # a word: one of its pieces can look like an option, and the whole is what the push names. One
    # that never closes is kept as it stands, and cannot be resolved.
    if [ -n "$part" ]; then
      part="$part $a"
      if ps__bracket_open "$part"; then continue; fi
      a="$part"; part=""
    else
      case "$a" in *'$('*) if ps__bracket_open "$a"; then part="$a"; continue; fi ;; esac
    fi
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    # What closes a subshell or ends the command is the crude cut's, never the word's; a
    # substitution the reader handed over whole keeps its own bracket.
    case "$a" in *'$('*|*'`'*) ;; *) ps__word_end "$a"; a="$PS__WORD" ;; esac
    [ -n "$a" ] || continue
    case "$a" in
      --dry-run) dry=1 ;;
      --delete) del=1 ;;
      --all|--branches|--mirror) wide="$a" ;;
      --tags) [ -n "$wide" ] || wide="$a" ;;
      -o|--push-option|--repo|--receive-pack|--exec) skip=1 ;;
      --*) ;;
      -?*)
        # git push's short options are f, u, q, v, 4, 6, n (dry run), d (delete) and o, whose
        # value is the rest of the word, or the next word when o ends the cluster. Only the letters
        # before the o are options: an n or a d in its value (-onotify, -odeploy) is neither a dry
        # run nor a deletion, and read as one it let the push through unjudged. The o ends the cluster
        # only when it is the FIRST o and nothing follows it: a value glued on that itself ends in o
        # (-oecho) is the value, and taking the next word for it as well read the remote as the
        # value and the branch as the remote, so what the push sends went unread (claude-config#3133).
        c="${a#-}"
        case "$c" in
          *o*)
            # The letters before the first o, and whether anything follows that o, counted from them
            # rather than by a second pattern removal.
            c="${c%%o*}"
            [ "${#a}" -eq $((${#c} + 2)) ] && skip=1 ;;
        esac
        case "$c" in *n*) dry=1 ;; esac
        case "$c" in *d*) del=1 ;; esac ;;
      *) if [ "$n" = 0 ]; then remote="$a"; else specs+=("$a"); fi; n=$((n + 1)) ;;
    esac
  done
  # A substitution that never closed took every word after it: what the push names is in there.
  [ -z "$part" ] || specs+=("$part")
  PS__PW_REMOTE="$remote"; PS__PW_DRY="$dry"; PS__PW_DEL="$del"; PS__PW_WIDE="$wide"
  PS__PW_SPECS=(${specs[@]+"${specs[@]}"})
}

# ---- a push that sends its commits to the branch name another worktree has checked out ----
# On 2026-11-20 at 3:13 PM ET a builder ran `git push origin HEAD:fix/3279-git-moves-hidden-names`
# with no -C. Its shell stood in the #3277 worktree, so GitHub's branch of that name was made at the
# #3277 commit, while the worktree fix-3279-b had that name checked out with its own commits. The
# push printed success and every gate passed it: HEAD is the branch checked out, which is what the
# gates read (claude-config#3338).
#
# The rule: a refspec <src>:<dst> whose <dst> is a branch another worktree of the repository has
# checked out is refused unless what it sends BUILDS ON that branch's own work, meaning the commit
# sent contains that worktree's tip and the tip holds commits the remote's default branch lacks; or
# unless the commit sent is that tip exactly. Let through without asking: <dst> the branch checked
# out here, <src> the branch <dst> by its own name (ps_unread_push_source judges that), a tag or any
# other namespace, a deletion, a dry run.
#
# Why not plain name equality (refuse HEAD:<name> unless <name> is the branch checked out here): on
# this Mac's transcripts from 2026-10-23 to 2026-11-20 it would have refused 49 of 280 pushes
# written <src>:<dst>, and 48 of those were deliberate: an agent resolving a conflict, applying a
# review fix or finishing another agent's work in a worktree of its own, then pushing onto that
# agent's branch, which the agent's worktree still had checked out. Each built on that branch. The
# 49th was the incident. A fix up that does NOT build on the branch is a push git rejects as not a
# fast forward anyway, unless it creates the name, which is the incident.
#
# Why the default branch: a worktree whose branch has no commits of its own yet stands on main's tip,
# and every other worktree's HEAD contains main's tip, so containment alone would pass the incident
# whenever the owner had not committed yet. With no default branch known, containment alone decides.
# The hook that asks this makes no second run of itself under each reading of the base, so both
# readings of the default branch are asked here, and a tip that either one holds has no commits of
# its own (claude-config#3906).
#
# When the worktree list cannot be read, the name is reported as unlisted and the push is refused:
# a check that could not be made is not one that passed, a refused push is run again once the list
# reads, and a pass here would be the silent fail open this exists to end.
#
# Prints `held <dst>` then, each after a unit separator, the worktree holding it, the source as
# written and the remote as written (empty when none was), and returns 0; or `unlisted <dst>`, or
# `unresolved <dst>` for a name that cannot be read before the command runs, and returns 0;
# returns PS_NO when every refspec is let through.
ps_push_to_held_branch() {   # $1 = the command  $2 = the repository directory the push runs in (default .)
  ps__walk_pushes "$1" "${2:-.}" ps__push_dests
}

# The judge ps_push_to_held_branch hands each push to: 0 with PS__SOURCE set for the first refspec it
# refuses, 1 when it refuses none.
ps__push_dests() {   # $1 = the repository directory
  local dir="$1" a src dst short cur list="" listed=0 holder sent tip def defs own
  PS__SOURCE=""
  ps__push_words
  [ "$PS__PW_DRY" = 1 ] && return 1
  [ "$PS__PW_DEL" = 1 ] && return 1
  cur="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null)" || cur=""
  for a in ${PS__PW_SPECS[@]+"${PS__PW_SPECS[@]}"}; do
    case "$a" in *:?*) ;; *) continue ;; esac
    src="${a#+}"; dst="${src#*:}"; src="${src%%:*}"
    [ -n "$src" ] || continue
    # The branch checked out here, spelled as a question to git, is this worktree's own name. Any
    # other name that cannot be read before the command runs (a variable, a substitution, a
    # pattern) cannot be compared with the names the worktrees hold, so it is refused, never
    # skipped: skipped, it would be the one spelling this check never judges.
    if ps__names_head "$dst"; then continue; fi
    case "$dst" in *'$'*|*'`'*|*'*'*|*'?'*|*'['*) PS__SOURCE="unresolved $dst"; return 0 ;; esac
    # A branch by any spelling; a tag or another namespace is not a worktree's to hold.
    case "$dst" in
      refs/heads/*) short="${dst#refs/heads/}" ;;
      heads/*) short="${dst#heads/}" ;;
      refs/*) continue ;;
      *) short="$dst" ;;
    esac
    [ -n "$short" ] || continue
    [ "$short" = "$cur" ] && continue
    case "$src" in "$short"|"refs/heads/$short"|"heads/$short") continue ;; esac
    if [ "$listed" = 0 ]; then
      list="$(git -C "$dir" worktree list --porcelain 2>/dev/null)" || { PS__SOURCE="unlisted $dst"; return 0; }
      listed=1
    fi
    # A record git marks prunable is a worktree whose folder is gone: nobody works there, and the
    # push the refusal would name cannot be run from it, so it holds nothing here.
    holder="$(printf '%s\n\n' "$list" | awk -v b="refs/heads/$short" '
      /^worktree / { w = substr($0, 10); has = 0; gone = 0 }
      $1 == "branch" && $2 == b { has = 1 }
      $1 == "prunable" { gone = 1 }
      /^$/ { if (has && !gone && !found) { print w; found = 1 }; has = 0; gone = 0 }')"
    [ -n "$holder" ] || continue
    # What is sent. A name this command makes where HEAD is before the push (git branch new, git
    # checkout -b new) does not resolve yet and holds what HEAD holds, as ps_unread_push_source
    # reads it. Anything else that does not resolve sends what nobody can tell, so it is judged
    # as not building on the branch: ps_unread_push_source refuses those first in any case.
    ps__short_ref "$src"
    if ps__names_head "$src"; then sent="$(git -C "$dir" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null)" || sent=""
    else sent="$(git -C "$dir" rev-parse --verify --quiet "$src^{commit}" 2>/dev/null)" || sent=""; fi
    if [ -z "$sent" ]; then
      case "$PS__SRC_MADE$PS__SRC_MADE_CUR" in
        *" $PS__SHORT "*) sent="$(git -C "$dir" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null)" || sent="" ;;
      esac
    fi
    tip="$(git -C "$dir" rev-parse --verify --quiet "refs/heads/$short^{commit}" 2>/dev/null)" || tip=""
    [ -n "$tip" ] && [ "$sent" = "$tip" ] && continue
    if [ -n "$tip" ] && git -C "$dir" merge-base --is-ancestor "$tip" "$sent" 2>/dev/null; then
      # The branch has work of its own unless a default branch holds its tip. No is the refusal
      # here, so it is no when either reading's default branch holds the tip (ps__default_refs).
      own=1
      defs="$(cd "$dir" 2>/dev/null && ps__default_refs)"
      while IFS= read -r def; do
        [ -n "$def" ] || continue
        if git -C "$dir" merge-base --is-ancestor "$tip" "$def" 2>/dev/null; then own=0; fi
      done <<PS_DEFS
$defs
PS_DEFS
      [ "$own" = 1 ] && continue
    fi
    PS__SOURCE="held $dst"$'\x1f'"$holder"$'\x1f'"$src"$'\x1f'"$PS__PW_REMOTE"
    return 0
  done
  return 1
}

# The ref a push should be judged AGAINST (claude-config#339). The upstream if there is one, then
# the remote's own default branch, then the usual names, then nothing. Written once here because
# three push hooks each need the same answer and three copies of it would drift, and this is the
# half whose drift is invisible: a wrong base scopes a gate to the wrong diff while still reporting
# a clean run (L70, L613).
#
# Prints the ref and returns 0, or prints nothing and returns 1. A caller that gets nothing must
# decide for itself what to do; there is no fallback here, because "judge against HEAD~1" and
# "judge nothing" are different decisions and the gates do not make them the same way.
#
# Every answer is a reference named in full, for the reason ps__default_ref gives
# (claude-config#3906): the upstream as git records it, the remote's default branch from
# ps__default_ref, then the local main or master as refs/heads/<name>.
ps_base_ref() {
  local up c
  if ps_reading_short; then
    up="$(ps__short_base_ref)" || return 1
    ps__short_named "$up"; return 0
  fi
  up="$(git rev-parse --symbolic-full-name '@{u}' 2>/dev/null)"
  case "$up" in refs/?*) printf '%s' "$up"; return 0 ;; esac
  if ps__default_ref; then return 0; fi
  for c in refs/heads/main refs/heads/master; do
    if ps__names_commit "$c"; then printf '%s' "$c"; return 0; fi
  done
  return 1
}
