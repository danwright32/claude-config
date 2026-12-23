#!/usr/bin/env bash
#
# db-write-ask.sh
# Claude Code PreToolUse(Bash|Edit|Write|MultiEdit|mcp__.*)
# hook: ask Dan before any database SQL call that is not read only (claude-config#2521, #2536),
# and before an edge function deploy that turns JWT verification off, or may (#2660). A database Dan
# gave a standing answer for in lib/standing-answers.json is not asked about.
#
# On 2026-11-09 #2356's live checks sent `update <table> set <column> = <column> where false` to a
# production database through the claude.ai Supabase connector's execute_sql, on both Macs, and
# nothing stood in its way: auto mode's classifier judged it harmless itself, no hook saw it and no
# settings rule asked. read-only-query-allow.sh approves reads; nothing stood between a session and a
# real write. Dan decided that day that a hook asks him first, naming the statement and the project.
#
# WHAT IS ASKED ABOUT (permissionDecision "ask", which puts the call in front of Dan)
#   - execute_sql whose call read-only-query-allow.sh would not approve. Both hooks load the one
#     predicate, lib/sql-read-only.py (L342: they ask the same question), so a statement the read
#     hook approves is never asked about, and every other one is. test-db-write-ask.sh runs one set
#     of statements through both hooks and checks exactly one of them decides each (L721).
#   - apply_migration, always: a migration changes the database whatever its text.
#   - Since #2536, a write through any other database tool or through a database client in a
#     shell, which #2521 left unasked. lib/db-write-calls.py says which calls those are and which
#     statements they carry (an MCP tool whose name or input marks it as running SQL or applying a
#     migration; psql, mysql, mariadb, sqlite3 and the Supabase CLI's db and migration subcommands
#     in a Bash command, however wrapped), and each statement goes to the same one predicate. Its
#     header holds the rules and the tool names and counts they were calibrated on.
#     One tool is judged by rules of its own: the claude.ai Snowflake connection's sql_exec_tool,
#     whose role can only read (#5307). The predicate's Snowflake rules let a function call and a
#     write word inside a string pass there, which its other rules ask about, since nearly every
#     read through that connection holds one. Every other Snowflake connection keeps the other
#     rules (lib/sql-read-only.py, 3 under WHAT IS READ ONLY).
#   - Since #2632, the Supabase tools that change a database with no statement in the call, which
#     nothing above could see: merge_branch, reset_branch, rebase_branch, delete_branch,
#     create_branch, create_project, pause_project and restore_project, on any Supabase server,
#     always. The question names the tool, what it does, and the branch or project its input
#     names. The list, and why the connector's other tools are left out, is in
#     lib/db-write-calls.py. The Supabase CLI's branches and projects subcommands that do the same
#     in a shell (create, delete, pause, unpause, update) are asked about with them.
#   - Since #2660, one kind of call that changes no database: a Supabase edge function deploy that
#     turns JWT verification off, or may, which publishes a function the platform lets anyone call
#     without signing in. deploy_edge_function with verify_jwt false on any Supabase server, with
#     the function and the project named; a verify_jwt that is neither true nor false is asked
#     about too, and one that is true or left out is passed, since the connector's schema gives
#     true as its default. And every `supabase functions deploy` in a shell, whatever its flags
#     (Dan, 2026-11-10: "Ask on every shell deploy"), since the setting can sit in the project's
#     supabase/config.toml, which no flag shows and this hook never reads. lib/db-write-calls.py
#     says where each of these was read, and what this cannot see.
#   - Fail closed: a call this cannot classify is asked about, never passed. That covers a missing
#     or non text query, a payload it cannot read whose raw text names a database tool, and
#     lib/sql-read-only.py failing to load (then even a select is asked about, naming the file),
#     and python3 missing from PATH (asked the same way, naming python3). For a shell client it
#     also covers statements in a file or on its input, an option it does not know, a shell
#     variable in a statement, and lib/db-write-calls.py or lib/shell-words.py failing to load.
#     The registration carries onFailure block, so a crash or a timeout refuses the call rather than
#     letting a write through unasked.
#
# WHAT IT LETS THROUGH (permissionDecision "allow"), since #2763: one `supabase db push` that Dan has
# already answered Apply for in the /db-apply skill's picker, in this session, for that migration
# file unchanged and that project, with the migrations folder as the dry run before his Apply found
# it (#2829; lib/db-apply-approval.py says exactly when), in a command that
# is that push and nothing else but cd. One decision, apply this migration, had been put to him up
# to four times. The skill's ad hoc write, a `supabase db query -f <file>` that writes, is let
# through the same way when his Apply named that file and project (Dan, 2026-11-11). Every other
# push or write is asked about, the question saying why no Apply covers it. In
# the same kind of command a `db query -f` file is read and judged by the one predicate, so a
# read back from a file is not asked about either (lib/db-write-calls.py, "ONE SUPABASE RUN").
# Since #2952 neither is a command that writes its own -f files from heredocs and then runs them,
# when every text each file can hold is a read and the command does nothing else
# (lib/db-write-calls.py, "A COMMAND THAT WRITES ITS OWN FILES").
# Since #2643, a `supabase db query -f <file>` write alone in its command (cd aside) passes with no
# Apply, no reason and no notice when the project its directory is linked to is listed in that
# directory's .claude/supabase-test-projects (Dan, 2026-11-14: a per project file, passing silently).
# A list missing, unreadable or holding a line that is not a ref asks as before, as do an inline
# write, a push, and any flag naming another target (lib/db-apply-approval.py, "A TEST PROJECT").
# The list counts only as git has committed it, and an Edit, Write or MultiEdit of it is asked about
# like a database write, which is why the hook is registered for those three tools too. Since #2989
# a shell command that writes the list, or names it where no command of it can be read (a heredoc, a
# string), is asked about too, as is a `git commit` that would add a line other than a blank or a
# comment to any list in its checkout; one only removing lines passes (lib/db-apply-approval.py,
# list_shell_change).
# Since #3023 a line of the list counts only when Dan himself approved it. A line reached HEAD with
# no question through a git alias for commit, git commit-tree, a merge, a cherry pick, a rebase or a
# pull, and naming git commands could never end that. So a write passes only for a project whose
# line is in HEAD and that Dan approved in a picker (AskUserQuestion, metadata source
# "db-test-project", answered Trust), read from this session's transcript as his Apply is and kept
# on this Mac's record, whatever route carried the line there (lib/db-apply-approval.py, "A LINE
# COUNTS ONLY WHEN"). The hook's own question about a commit approves nothing: sleep mode can answer
# a permission prompt with Dan asleep, and never a picker. A subagent's call (agent_id in the
# payload, measured on Claude Code 2.1.325) passes on his picker and writes nothing on the record.
# Since #3058, when the record cannot take a line he approved in a picker, the call still passes on
# that picker (his picker answer of 2026-11-16, `Keep #3041's old trust`), and the hook says so in a
# systemMessage beside it, naming the line, the record and the error: the one notice a test
# project's write carries. Before, the failed save was swallowed, and the next session asked him
# to approve the same line again with no reason given.
#
# A COMMAND READ TWICE, since #3472. The shared reader took a # for a comment by a rule the shell
# does not follow, so a command on the rest of that line was left out of what this hook judged: a
# write there was not asked about, a push Dan applied was let through with that line riding along,
# and a commit there of an unapproved list line was not asked about (all three reproduced,
# test-db-write-ask-unsure-line.sh). The reader now reads on where every shell does, and names a #
# it cannot tell from a comment, but only for a caller that asks. So a Bash command is judged by
# both readings (lib/db-write-calls.py, bash_findings(), dry_push_dir() and second_reading()): what
# either finds is asked about; a reader that cannot be asked is asked about saying so, since nobody
# can say such a command holds no write; and a push or a write from a file is let through only when
# both readings find that same run as the whole of its command, after a dry run that both read as
# a dry run.
#
# WHAT IT REFUSES (permissionDecision "deny"), the one thing: a command holding a line the reader
# names as one it cannot vouch for. That is a # it cannot tell from a comment, and, since the reader
# came to name them (#3492, #3566), a heredoc it cannot find the end of: one whose marker follows a
# body line ending in a backslash or that no line ends, one whose opener line ends in a backslash,
# one whose quoted marker holds a line break, one whose marker holds a dollar quote, and one typed
# on a single line. The second reading was made only of a command holding a #, and a heredoc holds
# none, so a write or a commit the shell runs out of such a heredoc was not asked about (each kind
# reproduced, test-db-write-ask-unsure-line.sh, section 6); it is made of every command now. Such a
# command was asked about where it held a #. It is refused instead, as a command the hook could
# not check (the choice made on #3472 for its second open question, which Dan can overturn): an
# answer to a question about the part that was read lets the rest run with it, and the refusal
# says which line, in a sentence true of the mark the reader named it with (lib/db-write-calls.py,
# UNSURE), and how to write the command so that it can be read. A dry run in an earlier call that
# holds such a line is still only not counted, so its push is asked about as one no Apply covers.
# A refusal is printed whatever state lib/hook-notice.sh is in beside the hook, since printing
# nothing passes the command (refuse_json below; section 7 of that suite).
#
# THE SCREEN. The hook now runs on every Bash and MCP call, and since #2643 every Edit, Write and
# MultiEdit, so it leaves before python3 starts unless the payload holds one of DB_SCREEN_WORDS, which
# every word lib/db-write-calls.py can ask about holds (test-db-write-ask.sh checks that), as does the
# name of the test project list, or names a Salesforce write tool, or, since #2989, is a Bash call
# holding the words git and commit (commit_call, which is no database call).
#
# WHAT A COMMIT COSTS (claude-config#3023) is measured in the README, beside this hook's section,
# with what was cut and the largest cost left alone.
#
# THE SALESFORCE NOTICE. On the work MacBook ~/.claude/settings.local.json pre-allowed the writable
# Salesforce connection's createSobjectRecord, updateSobjectRecord and deleteSobjectRecord, which let
# those writes skip auto mode entirely. That file is not synced and no session edits it, so the fix is
# a step on that Mac. This hook says so in a systemMessage whenever one of those three tools is called
# while such an allow (the tool by name, or the whole server) is in the file on the Mac it runs on, and
# on every database question it asks. It gives those calls no decision of its own.
#
# A payload naming none of these tools is passed in silence, as is an empty one (#1922's decision).
# Every path exits 0.

set -uo pipefail

payload="$(cat 2>/dev/null || true)"

# Every word this hook prints is built by lib/hook-notice.sh, valid whatever the statement holds
# (#1906). Without the library it still asks, keeping only characters that need no escaping.
NOTICE_LIBRARY=loaded
load_notice() {
  # shellcheck source=lib/hook-notice.sh
  . "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || {  # the library is missing
    NOTICE_LIBRARY=missing
    hook_ask_json() {
      local n="${2:-}"
      if [ -n "$n" ]; then printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask", "permissionDecisionReason": "%s (lib/hook-notice.sh is missing beside this hook)"}, "systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}" "${n//[^A-Za-z0-9 .,:;()\/_=+#-]/}"
      else printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask", "permissionDecisionReason": "%s (lib/hook-notice.sh is missing beside this hook)"}}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; fi; }
    hook_notice_json() { printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; }
    hook_allow_json() {
      local r="${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"
      printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "allow"%s}, "systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${r:+, \"permissionDecisionReason\": \"$r\"}" "${2//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; }
  }
}

# The payload is matched under LC_ALL=C too, so a byte that is not UTF-8 hides no word after it
# (claude-config#1885). The session's locale is tried first, since only it counts a Unicode space
# as [[:space:]], so a match is only ever added, never lost.
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

# A refusal (claude-config#3472). The library's hook_deny_json builds it (added for #3618; this
# hook moved onto it in #3793), by the same builder as its ask and its allow, so its words are
# escaped and cut as theirs are. The hook calls that public name and never the private builder
# behind it (test-hook-notice.sh fails on a hook that names one).
#
# A refusal that is not printed is a command that runs: the hook leaves with 0 either way, and
# Claude Code reads no decision as none. Beside a library that loaded and had no such function (a
# copy from before #3618 that the sync held back), a call to it would print nothing, so a command
# the hook meant to refuse would run with no question at all. So the function is looked for first.
#
# THE RULE for what it printed: the hook passes it on only when it is exactly one JSON object, with
# nothing before or after it, whose only keys are hookSpecificOutput (a PreToolUse deny holding
# only its event, its decision and at most a reason, all texts) and, at most, the library's notice
# field holding a text. Anything else, nothing included, is replaced by refuse_plain's object, which
# needs no library. Claude Code lets a call go ahead when a hook's object fails its validation, and
# its top level continue, suppressOutput and decision are not texts, so a refusal beside one of
# them written as a text is no refusal. An earlier form of this check took any one key beside the
# refusal that held a text, and so took each of those (the second review of #3793).
#
# It is checked in two steps, since this hook may not write the notice field's name: a notice is
# built by the library alone, and test-hook-notice.sh fails on a hook that names the field (#1906).
#   1. refusal_shape reads the text as strict UTF-8 and then with Python's JSON reader, and
#      answers "alone" for a refusal with no other key, "beside" for one with exactly one other
#      key holding a text, and nothing for everything else. It never learns that key's name. For
#      a refusal that is alone this step is all that decides, so its two rules on what stands
#      inside the decision (only the event, the decision and a reason; every value a text) each
#      have their own cases in section 7 of test-db-write-ask-unsure-line.sh (the third review of
#      #3793 took both out and that suite still passed). Strict UTF-8 matters for one form: a
#      lone surrogate written as three bytes, which the JSON reader takes when handed bytes.
#   2. A refusal that is alone is passed on. One with a key beside it is passed on only when the
#      library's hook_decision_verdict, the one place that names the key allowed there, is a
#      function, returned 0 and said nothing. Beside a library with no such function (an older
#      copy), or one whose function fails or says anything, refuse_plain's object goes out. So
#      such a Mac loses the escaped words of a refusal that carries a notice, never the refusal.
# What is still trusted is that function's own answer: a library whose hook_deny_json wrote a
# wrong key and whose hook_decision_verdict called it fine would be passed on. test-hook-notice.sh
# holds that function to each wrong text, and to a copy of itself with each rule taken out.
#
# Before the first review of #3793 the check was a bash match asking only for a { first, a } last
# and the deny somewhere between, and a dot there takes a line break too, so a refusal cut short at
# a brace, two objects on two lines, a raw line break inside the reason and an ask holding a deny
# under another key all went out as the refusal (section 7 of test-db-write-ask-unsure-line.sh
# holds every case named here). The hook reaches a refusal only through its classifier, which is
# python3, so python3 is there. What a refused command costs in python3 starts, all of them
# counted (the third review measured it with a counting stand in): the classifier is one. Beside
# a missing library, or one with no hook_deny_json, that is all. Beside the real library its
# builder is a second, and this check adds a third for a refusal with no notice and a fourth for
# one that carries a notice, the fourth inside hook_decision_verdict. A text that is no refusal
# costs the check one start before refuse_plain replaces it, and a builder that printed nothing
# costs the check none, since refusal_shape returns before it reaches python3. A python3 that
# cannot start, or says nothing, judges nothing, so refuse_plain's object goes out. Whatever
# happens once the classifier has asked for a refusal, exactly one object is printed, and it is
# a refusal.
#
# refusal_shape itself is written further down, below the place where this hook asks whether
# python3 is there and names it when it is not: test-gate-payload-reader.sh holds every hook that
# can refuse to asking for a reader before the first line that reaches for it, and its failure on
# this hook's pull request (the function stood here, above that question) is why it moved.
refuse_json() {
  local built="" shape="" said=""
  if [ "$NOTICE_LIBRARY" = missing ]; then
    refuse_plain "$1" "${2:-}" "lib/hook-notice.sh is missing beside this hook"
    return 0
  fi
  if ! declare -F hook_deny_json >/dev/null; then
    refuse_plain "$1" "${2:-}" "lib/hook-notice.sh beside this hook has no hook_deny_json, which builds a refusal, so this one is written without the characters that need escaping"
    return 0
  fi
  built="$(hook_deny_json "$1" "${2:-}" 2>/dev/null)"
  shape="$(refusal_shape "$built")" || shape=""
  if [ "$shape" = alone ]; then
    printf '%s\n' "$built"
    return 0
  fi
  if [ "$shape" != beside ]; then
    refuse_plain "$1" "${2:-}" "hook_deny_json in lib/hook-notice.sh beside this hook printed no refusal, so this one is written without the characters that need escaping"
    return 0
  fi
  if ! declare -F hook_decision_verdict >/dev/null; then
    refuse_plain "$1" "${2:-}" "lib/hook-notice.sh beside this hook has no hook_decision_verdict, which checks what stands beside a refusal, so this one is written without the characters that need escaping"
    return 0
  fi
  if said="$(hook_decision_verdict "$built" deny 2>&1)" && [ -z "$said" ]; then
    printf '%s\n' "$built"
    return 0
  fi
  refuse_plain "$1" "${2:-}" "hook_decision_verdict in lib/hook-notice.sh beside this hook did not take what hook_deny_json printed as a refusal with at most a notice beside it, so this one is written without the characters that need escaping"
}

# refuse_plain <reason> <notice> <why>: a refusal built with no library, keeping only characters
# that need no escaping, so the object is valid whatever the two texts held. <why> says, at the
# end, why it is written this way; it is this hook's own text and holds no such character.
# The object has one field, the decision. The notice is said inside the reason, after it, and
# never as a systemMessage beside the decision: that field is built by the library alone
# (claude-config#1906; the scan in test-hook-notice.sh failed on one built here), and a refusal
# is read by the session whether or not anything is shown beside it.
refuse_plain() {
  local r="${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}" n="${2:-}" why="$3"
  n="${n//[^A-Za-z0-9 .,:;()\/_=+#-]/}"
  printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "%s%s (%s)"}}\n' "$r" "${n:+ $n}" "$why"
}

# The screen: a payload holding none of these words, in any case, names no database call.
DB_SCREEN_WORDS="sql quer statement migration notebook supabase mariadb pgcli mycli litecli duckdb clickhouse cockroach mongo redis-cli pg_restore dropdb createdb dropuser createuser"
db_call=0
sf_call=0
# A Bash call naming git and a commit is read for one adding a project to a test project list
# (#2989). It is no database call, so when python3 fails or is missing it is asked about as a commit
# (#3023: the question about a commit is how a line comes to be trusted, so it is never skipped).
commit_call=0
shopt -s nocasematch
for w in $DB_SCREEN_WORDS; do
  case "$payload" in *"$w"*) db_call=1; break ;; esac
done
case "$payload" in *sobjectrecord*) sf_call=1 ;; esac
shopt -u nocasematch
# Only a payload whose tool is Bash, by its tool_name and not by the word Bash anywhere in it (an
# Edit whose text held both words was read as a commit, #3023), and only one holding both words: a
# command with no git in it runs no git commit this hook could read.
case "$payload" in
  *commit*)
    case "$payload" in
      *git*)
        bash_tool='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
        if payload_match "$payload" "$bash_tool"; then commit_call=1; fi ;;
    esac ;;
esac
# A word cut by quoting holds none of the words above and runs the client all the same (`ps\ql`,
# `mon"go"sh`, and `"p"sql`, which holds sql and is no client's name to the classifier), since the
# shells take the quoting out first (claude-config#5179). So a Bash call holding one is read, with
# the quoting off. Which payload holds one is lib/brace-pair.sh's to say, asked only of a payload
# holding a quote or a backslash and the word Bash. This hook's folder is cut from its path here,
# with no subshell and outside the case: the Slack drafts gate reads this file when a command
# runs it, and works out a sourced path only from a name the script sets plainly before it.
split_call=0
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
case "$payload" in
  *'"Bash"'*)
    case "$payload" in
      *[\'\\]*)
        # shellcheck source=lib/brace-pair.sh
        { . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
        declare -F bp_holds_split >/dev/null || bp_holds_split() { bp_holds_pair "$@"; }
        if bp_holds_split "$payload" && payload_match "$payload" '"tool_name"[[:space:]]*:[[:space:]]*"Bash"'; then split_call=1; fi ;;
    esac ;;
esac
[ "$db_call$sf_call$commit_call$split_call" != 0000 ] || exit 0

# Its own folder as a full path, cut from its path in bash and never by dirname
# (claude-config#2081, #2130). Made full below the screen, since that costs a subshell and nothing
# above this line needs more than the cut.
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"

load_notice

# Cleaned by the shared reader before python3 parses it (claude-config#1944). The reader's cleaning
# hands back, as it came, any payload not holding the escape below, and loading the reader is the
# costliest step before python3, so it is loaded only for a payload it would change
# (claude-config#4362; test-db-write-ask.sh holds this arm to the reader's own). Without the
# library the payload is read as it came, and python3 is looked for directly.
reader=unloaded
case "$payload" in
  *'\u'[dD][89abcdefABCDEF]*)
    # shellcheck source=lib/push-scope.sh
    . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && reader=loaded ;;
esac
if [ "$reader" = loaded ]; then
  payload="$(ps_clean_payload "$payload")"
else
  ps_reader_missing() { ! command -v "$1" >/dev/null 2>&1; }
fi

[ -n "$payload" ] || exit 0

# The classifier is python3. Without it no statement can be judged read only, so every database
# call is asked about, a select included, naming what is missing (#486). A Salesforce write gets no
# decision from this hook either way.
if ps_reader_missing python3; then
  [ "$db_call" = 1 ] && hook_ask_json "db-write-ask.sh asks before this database call because python3 is not on PATH, and it is what classifies a statement as read only, so nothing could be. Install python3 (claude-config#2521)"
  [ "$db_call$commit_call" = 01 ] && hook_ask_json "db-write-ask.sh asks before this commit because python3 is not on PATH, so whether it adds a project to a test project list could not be told. Install python3 (claude-config#3023)"
  [ "$db_call$commit_call$split_call" = 001 ] && hook_ask_json "db-write-ask.sh asks before this command because python3 is not on PATH, and a word of the command is written with a quote or a backslash inside it, so whether it names a database client could not be told. Install python3 (claude-config#5179)"
  exit 0
fi

# refusal_shape <text>: step 1 of the rule above refuse_json. It prints "alone" for exactly one
# object holding only a PreToolUse deny, "beside" for one with exactly one other key holding a
# text, and nothing for everything else. Written here, below the question about python3 just
# above, so that no line of this hook reaches for python3 before the hook has asked for it
# (test-gate-payload-reader.sh). refuse_json, its one caller, runs only after the classifier.
refusal_shape() {
  [ -n "$1" ] || return 1
  printf '%s' "$1" | python3 -I -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
def once(pairs):
    d = dict(pairs)
    if len(d) != len(pairs):
        raise ValueError("a key is written twice")
    return d
raw = sys.stdin.buffer.read()
if not (raw.startswith(b"{") and raw.endswith(b"}")):
    sys.exit(1)
try:
    d = json.loads(raw.decode("utf-8", "strict"), object_pairs_hook=once)
except Exception:
    sys.exit(1)
h = d.get("hookSpecificOutput")
if not (isinstance(h, dict) and h.get("hookEventName") == "PreToolUse" and h.get("permissionDecision") == "deny"
        and set(h) <= {"hookEventName", "permissionDecision", "permissionDecisionReason"}
        and all(isinstance(v, str) for v in h.values())):
    sys.exit(1)
others = [v for k, v in d.items() if k != "hookSpecificOutput"]
if not others:
    print("alone")
elif len(others) == 1 and isinstance(others[0], str):
    print("beside")
else:
    sys.exit(1)' 2>/dev/null
}

# -S: the hook uses the standard library only, and the site module was 5.2 ms of every start
# (the personal MacBook, 2026-11-15, claude-config#3023).
#
# classify <how>: the classifier's verdict by one reading of the payload. <how> is 1 for a Bash
# call read with the quoting off, typed for the same call read a second time as typed, and 0 for
# every other call.
classify() {
  printf '%s' "$payload" | python3 -I -B -S -c '
import atexit, importlib.util, json, os, re, sys
sys.stdout.reconfigure(errors="replace")

DB_SQL = "mcp__claude_ai_Supabase__execute_sql"
DB_MIGRATION = "mcp__claude_ai_Supabase__apply_migration"
SF_SERVER = "mcp__claude_ai_SFDC_USE"
SF_WRITES = [SF_SERVER + "__" + t for t in ("createSobjectRecord", "updateSobjectRecord", "deleteSobjectRecord")]
WATCHED = [DB_SQL, DB_MIGRATION] + SF_WRITES
STATEMENT_SHOWN = 600
# How many database commands of one Bash call a question spells out; the rest are counted.
FINDINGS_SHOWN = 5

raw = sys.stdin.buffer.read().decode("utf-8", "replace")

def part(name, file):
    """(a library beside the hook, None), or (None, a clause naming the one that did not load).
    Loaded by its path, never by name, so no module in the working directory can stand in for it."""
    try:
        spec = importlib.util.spec_from_file_location(name, sys.argv[1] + "/lib/" + file)
        lib = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(lib)
        return lib, None
    except Exception as e:
        return None, "lib/" + file + " could not be loaded beside the hook (" + type(e).__name__ + ")"

def mac_name():
    import socket  # here, not at the top: only a question names the Mac (1.3 ms, 2026-11-15, #3023)
    host = socket.gethostname().split(".")[0]
    if host.startswith("Daniels-MacBook-Pro-2"):
        return "the personal MacBook"
    if host.startswith("Dans-MacBook-Pro"):
        return "the work MacBook"
    return "this Mac (" + host + ")"

def sf_notice():
    """A sentence naming the pre-allowed Salesforce write tools on this Mac, or None."""
    home = os.environ.get("CLAUDE_HOME") or os.path.join(os.path.expanduser("~"), ".claude")
    path = os.path.join(home, "settings.local.json")
    if not os.path.exists(path):
        return None
    try:
        with open(path, "rb") as f:
            allow = json.loads(f.read().decode("utf-8", "replace"))["permissions"]["allow"]
        if not isinstance(allow, list):
            raise ValueError("permissions.allow is not a list")
    except KeyError:
        return None
    except Exception as e:
        return ("db-write-ask.sh could not read " + path + " (" + type(e).__name__ + ") on " + mac_name()
                + ", so it could not check whether Salesforce writes are pre-allowed there (claude-config#2521).")
    hits = [r for r in allow if isinstance(r, str) and (r in SF_WRITES or r in (SF_SERVER, SF_SERVER + "__*"))]
    if not hits:
        return None
    return ("SALESFORCE WRITES SKIP AUTO MODE on " + mac_name() + ": " + path + " pre-allows "
            + ", ".join(hits) + ", so those Salesforce writes run with no check at all. Remove "
            + ("that rule" if len(hits) == 1 else "those rules") + " from that file on that Mac; it is not synced, "
            "so no session or sync removes it (claude-config#2521).")

# What lib/db-apply-approval.py could not save on the record of approved lines during this call: a
# line Dan approved in a picker is trusted for the call all the same (his picker answer of
# 2026-11-16), so each is said as a notice beside whatever verdict the call leaves with, never as
# a question (claude-config#3058).
UNKEPT = []
# Whether a verdict was written. A run that leaves with none, by any of the bare exits below, still
# says what could not be saved: no_verdict runs at every exit, so no exit can drop the notice.
VERDICT = []

def plain(*texts):
    """The texts that say anything, as one, with the unit separator that splits a verdict taken
    out (and NUL, which a shell variable cannot hold)."""
    return " ".join(t for t in texts if t).replace("\x1f", " ").replace("\x00", "")

def leave(verdict=None):
    if verdict is not None:
        VERDICT.append(verdict)
        sys.stdout.write(verdict)
    sys.exit()

@atexit.register
def no_verdict():
    if UNKEPT and not VERDICT:
        sys.stdout.write("note\x1f" + plain(*UNKEPT))

def release(reason):
    """Let the call through: Dan has already answered for it (claude-config#2763)."""
    leave("allow\x1f" + plain(reason) + "\x1f" + plain(*UNKEPT))

def emit(decision_reason=None, message=None):
    """Hand the verdict to the shell, which builds the JSON through lib/hook-notice.sh: "ask", the
    reason and the notice, or "note" and the notice, split by the unit separator. The notice is
    message and whatever could not be saved (UNKEPT)."""
    notice = plain(message, *UNKEPT)
    if decision_reason is not None:
        leave("ask\x1f" + plain(decision_reason) + "\x1f" + notice)
    leave("note\x1f" + notice if notice else None)

DATABASE_CALL = "database call"
# The one kind of call asked about that changes no database: an edge function deploy that turns
# JWT verification off, or may (claude-config#2660).
DEPLOY = "edge function deploy"

def ask(why, issue="2521", what=DATABASE_CALL):
    """Ask, saying which kind of call it is and the issue that decided it; issue may name two,
    for a command that holds both kinds."""
    emit("db-write-ask.sh asks before this " + what + ": " + why + " (claude-config#" + issue + ")", sf_notice())

def refuse(why, how, issue):
    """Refuse the command as one this hook could not check (claude-config#3472): the shared reader
    named a line of it that it cannot vouch for, so nobody can say what the command runs, and an
    answer to a question about the part that was read would let the rest run with it. The refusal
    says which line, by the mark the reader named it with, and how to write the command so that it
    can be read; the notice beside it is the one a question carries."""
    leave("deny\x1f" + plain("db-write-ask.sh refuses this command, which it could not check: " + why + ". "
                             + how + ", then send the command again (claude-config#" + issue + ")")
          + "\x1f" + plain(sf_notice(), *UNKEPT))

def standing(database):
    """The date of the standing answer Dan gave for a database, or None."""
    if database is None or os.environ.get("DB_STANDING_OFF") == "1":
        return None
    try:
        with open(sys.argv[1] + "/lib/standing-answers.json", "rb") as f:
            entry = json.loads(f.read().decode("utf-8"))["databases"][database]
        said_on = entry["on"]
        return said_on if entry["said"].strip() and re.fullmatch(r"\d{4}-\d{2}-\d{2}", said_on) else None
    except Exception:
        return None

def readable(statement):
    return isinstance(statement, str) and bool(statement.strip())

def settle(database, approve=True):
    """Leave without asking when a standing answer covers the call: approved, or left to the
    checks that run after this hook."""
    said_on = standing(database)
    if said_on is None:
        return
    if approve:
        release("db-write-ask.sh lets this through: Dan gave a standing answer for " + database + " on " + said_on)
    sys.exit()

try:
    d = json.loads(raw)
except Exception:
    d = None
tool = d.get("tool_name") if isinstance(d, dict) else None

# Which other calls reach a database, and which statements they carry (claude-config#2536). A Bash
# call the screen found no database word in (the second argument) is here only as a commit, and a
# commit check needs this library to take a redirection out of a command and, since #3472, to read
# the command a second time, so it is loaded in the commit check and not before: a call that is
# neither still pays nothing for it (7 ms a load, the personal MacBook, 2026-11-15, claude-config#3023).
# A Bash call the screen found a word cut by quoting in (the third argument) is read with the
# quoting off, as the shells run it (claude-config#5179): every test below, of a word or by the
# reader, is of that text. Such a call is read past the commit check whatever the screen found.
# Where the quoting could not be taken off, the command is read as typed, and asked about below
# where it then names no client, since the quoting may be what hides one.
SPLIT = tool == "Bash" and sys.argv[3:4] == ["1"]
# A call that reading asks nothing about is read a second time (the third argument is then
# "typed") with every word as typed but one that is a dollar quote whole, and the hook asks where
# either reading asks. Written plain, `psql"x"` is the word psqlx, so a line this hook cannot
# read, and asks about for the client it names as typed, would name none. Every reader loaded for
# that reading is put inside its as_typed for the life of the process. A reader that has none
# reads as it always does, and the second reading then says what the first said.
TYPED = tool == "Bash" and sys.argv[3:4] == ["typed"]
def reader():
    lib, why = part("shell_words_shared", "shell-words.py")
    typed = getattr(lib, "as_typed", None) if TYPED else None
    if callable(typed):
        typed().__enter__()
    return lib, why
split_sw, split_failed = None, None
if SPLIT and isinstance(d.get("tool_input"), dict) and isinstance(d["tool_input"].get("command"), str):
    split_sw, split_failed = reader()
    try:
        d["tool_input"]["command"] = split_sw.quoting_off(d["tool_input"]["command"])
    except Exception as e:
        split_failed = split_failed or "lib/shell-words.py beside the hook could not take the quoting off (" + type(e).__name__ + ")"
        split_sw = None
if TYPED and isinstance(d.get("tool_input"), dict) and isinstance(d["tool_input"].get("command"), str):
    split_sw, _ = reader()
    if callable(getattr(split_sw, "as_typed", None)):
        try:
            d["tool_input"]["command"] = split_sw.quoting_off(d["tool_input"]["command"])
        except Exception:
            # The command stays as typed, a dollar quote included: the reading that asks the most.
            pass
COMMIT_ONLY = tool == "Bash" and sys.argv[2:3] == ["0"] and not SPLIT
calls, calls_why = None, None
def load_calls():
    global calls, calls_why
    if calls is None and calls_why is None:
        calls, calls_why = part("db_write_calls_shared", "db-write-calls.py")
if not COMMIT_ONLY:
    load_calls()
if not isinstance(tool, str):
    # A payload it cannot read is judged by its raw text: one naming a database tool is asked about.
    named = [t for t in WATCHED if t in raw]
    m = re.search(r"\"tool_name\"\s*:\s*\"([^\"\\\\]*)\"", raw)
    said = m.group(1) if m else ""
    if not named and said.startswith("mcp__") and calls is not None and calls.named_as_function_deploy(said):
        # An edge function deploy whose verify_jwt cannot be read (claude-config#2660).
        ask("the hook payload could not be read as a tool call, and its text names " + said
            + ", so whether the deploy keeps JWT verification on could not be told", "2660", DEPLOY)
    if not named and said.startswith("mcp__") and (calls is None or calls.named_as_database_call(said)):
        named = [said]
    if not named and said == "Bash" and (calls is None or calls.CLIENT_WORD.search(raw)):
        named = ["Bash and a database client"]
    if named:
        ask("the hook payload could not be read as a tool call, and its text names " + ", ".join(named)
            + ", so the call could not be classified as read only")
    sys.exit()

if tool in SF_WRITES:
    emit(None, sf_notice())
# An Edit, Write or MultiEdit of the list of test Supabase projects of a checkout, whose file runs pass
# unasked, is held like a database write (claude-config#2643). Anything else they write is passed.
if tool in ("Edit", "Write", "MultiEdit"):
    ap, ap_why = part("db_apply_approval_shared", "db-apply-approval.py")
    if ap is None:
        ti = d.get("tool_input")
        fp = ti.get("file_path") if isinstance(ti, dict) else None
        if isinstance(fp, str) and "supabase-test-projects" in fp:
            ask(ap_why + ", so whether " + fp + " is a test project list could not be told", "2643",
                "edit of a test project list")
        sys.exit()
    try:
        listed = ap.is_test_list(tool, d.get("tool_input"))
    except Exception as e:
        listed = "the file (" + type(e).__name__ + " reading its path)"
    if listed is not None:
        ask(tool + " writes " + listed + ", the list of the test Supabase projects of this checkout, whose "
            "supabase db query -f runs pass without asking", "2643", "edit of a test project list")
    # The record of the list lines Dan approved is held the same way (claude-config#3023): only a
    # picker he answered Trust may add to it, which this hook reads and no commit stands in for.
    try:
        recorded = ap.is_list_record(tool, d.get("tool_input"))
    except Exception as e:
        recorded = "the file (" + type(e).__name__ + " reading its path)"
    if recorded is not None:
        ask(tool + " writes " + recorded + ", in the record this hook keeps of the test project lines Dan "
            "approved, which only a picker he answered Trust adds to", "3023",
            "edit of the record of approved test project lines")
    sys.exit()
# A shell command that writes that list, and a commit that adds a line to one, are held the same way
# (claude-config#2989). lib/db-apply-approval.py says which commands those are.
if tool == "Bash":
    bti = d.get("tool_input")
    bcmd = bti.get("command") if isinstance(bti, dict) else None
    if isinstance(bcmd, str) and ("supabase-test-projects" in bcmd.lower() or "commit" in bcmd):
        ap, ap_why = part("db_apply_approval_shared", "db-apply-approval.py")
        bsw, bsw_why = reader()
        def strip(s, found=None):
            # Every redirection strip_redirects takes out holds < or >, so text holding neither
            # is its own answer (test-db-write-ask-approved-lines.sh holds that of the library).
            if calls is None and "<" not in s and ">" not in s:
                return s
            load_calls()
            return calls.strip_redirects(s, found)
        missing = ap_why or bsw_why or calls_why
        if missing:
            ask(missing + ", so whether this command writes the test project list of a checkout, or commits a "
                "project onto one, could not be told", "2989", "change to a test project list")
        def shell_change():
            return ap.list_shell_change(bcmd, d.get("cwd"), bsw, strip, d.get("session_id"),
                                        d.get("transcript_path"), bool(d.get("agent_id")), UNKEPT)
        untold_what = "whether it writes a test project list of a checkout, or commits a project onto one, could not be told"
        untold = ", so " + untold_what
        decided_by = "2989, claude-config#3023"
        try:
            change = shell_change()
            # The reader left out the rest of a line whose # the shell reads inside a word, so a
            # commit there was never seen (claude-config#3472). The command is read again as the
            # reader gives it to a caller that asks, and one holding a line the reader names is
            # refused as a command this hook could not check, in the words for the mark it was
            # named with: a # it cannot tell from a comment, or a heredoc it cannot find the end
            # of. That second reading was made only of a command holding a #, and a heredoc holds
            # none, so a commit the shell runs out of one was never seen either. It is made of every
            # command now, one whose commit is in plain sight among them: an answer to the question
            # about that commit would let whatever the named line hides run with it.
            load_calls()
            held = change
            if calls is None:
                if held is None:
                    change = calls_why + ", so the command could not be read as the shell runs it" + untold
            else:
                bcwd = d.get("cwd")
                try:
                    again, unsure = calls.second_reading(bcmd, bsw, bcwd if isinstance(bcwd, str) and bcwd.startswith("/") else "",
                                                         held, shell_change if held is None else (lambda: held))
                except Exception:
                    # The question about a change already found is still put, in its own words.
                    if held is None:
                        raise
                    again, unsure = held, None
                # Read twice, what could not be saved is said once.
                UNKEPT[:] = list(dict.fromkeys(UNKEPT))
                how = None if unsure is None else calls.unsure_fix(unsure)
                if how is not None:
                    refuse(calls.unsure_why(unsure, untold_what), how, decided_by + ", claude-config#3472")
                if held is None:
                    change = again if unsure is None else calls.unsure_why(unsure, untold_what)
            if held is None and change is not None:
                decided_by += ", claude-config#3472"
        except Exception as e:
            change = (calls_why or "the command could not be read (" + type(e).__name__ + ")") + untold
        if change is not None:
            ask(change, decided_by, "change to a test project list")
if COMMIT_ONLY:
    # Nothing else to read: the screen found no word a database call could hold.
    sys.exit()
if tool not in (DB_SQL, DB_MIGRATION) and tool != "Bash" and not tool.startswith("mcp__"):
    sys.exit()

ti = d.get("tool_input")
project = ti.get("project_id") if isinstance(ti, dict) else None
query = ti.get("query") if isinstance(ti, dict) else None
where = "project " + (project if isinstance(project, str) and project else "(none named)")

def said(q):
    """The statement as the question shows it, cut at STATEMENT_SHOWN characters."""
    if not isinstance(q, str):
        return "Statement: (no text query in the call)"
    shown = q.strip()
    if len(shown) > STATEMENT_SHOWN:
        shown = shown[:STATEMENT_SHOWN] + " ... (" + str(len(q)) + " characters in all)"
    return "Statement: " + (shown or "(empty)")

stmt = said(query)
covered_database = calls.standing_tool_database(tool) if calls is not None else None

if tool == DB_MIGRATION:
    if readable(query):
        settle(covered_database)
    ask("apply_migration always changes the database, on " + where + ". " + stmt)

# The one predicate for read only, which read-only-query-allow.sh approves by.
ro, ro_why = part("sql_read_only_shared", "sql-read-only.py")
if tool == DB_SQL:
    if ro is None:
        ask(ro_why + ", so no statement can be classified as read only, on " + where + ". " + stmt)
    ok, why = ro.read_only_approval(tool, ti)
    if ok:
        sys.exit()
    if readable(query):
        settle(covered_database)
    ask("execute_sql is not provably read only (" + why + "), on " + where + ". " + stmt)
# The Snowflake connection whose role can only read is judged by the predicate too, under its
# Snowflake rules, so what read-only-query-allow.sh approves there is not asked about. Without the
# predicate, or with a copy that does not know the tool, the call goes on to the rules below.
if ro is not None and tool == getattr(ro, "SNOWFLAKE_TOOL", None):
    ok, why = ro.read_only_approval(tool, ti)
    if ok:
        sys.exit()
    if isinstance(ti, dict) and readable(ti.get("sql")):
        settle(covered_database)
    ask(tool + " is not provably read only (" + why + "). " + said(ti.get("sql") if isinstance(ti, dict) else None), "2536")

# Any other database tool, and a database client in a Bash command (claude-config#2536). Which
# calls those are is lib/db-write-calls.py; whether a statement is read only stays the predicate.
if calls is None:
    ask(calls_why + ", so whether this call reaches a database could not be told", "2536")

def judge(q):
    if ro is None:
        return ro_why + ", so no statement can be classified as read only"
    return ro.judge(q)

if tool == "Bash":
    command = ti.get("command") if isinstance(ti, dict) else None
    if not isinstance(command, str):
        if calls.CLIENT_WORD.search(raw):
            ask("the Bash call holds no text command and its payload names a database client, so the "
                "call could not be classified as read only", "2536")
        sys.exit()
    if not calls.CLIENT_WORD.search(command):
        if split_failed is not None:
            ask(split_failed + ", and a word of the command is written with a quote or a backslash inside it, so "
                "whether it names a database client could not be told", "5179", "command")
        sys.exit()
    sw, sw_why = (split_sw, None) if split_sw is not None else reader()
    if sw is None:
        ask(sw_why + ", so the command, which names a database client, could not be read", "2536")
    cwd = d.get("cwd")
    try:
        found = calls.bash_findings(command, judge, sw, cwd if isinstance(cwd, str) else "")
    except Exception as e:
        ask("the command names a database client and could not be read (" + type(e).__name__
            + "), so the call could not be classified as read only", "2536")
    if not found:
        sys.exit()
    # A line the shared reader named, a # it cannot tell from a comment or a heredoc it cannot find
    # the end of, is refused as a command this hook could not check, in the words for that mark
    # (claude-config#3472). It was asked about, and only in a command holding a #.
    for f in found:
        how = calls.unsure_fix(f)
        if how is not None:
            refuse(f[0], how, "2536, claude-config#3472")
    # A `supabase db push`, or a `supabase db query` write from a -f file, that is the whole of its
    # command is let through when the Apply Dan answered in the /db-apply picker in this session
    # covers it, and asked about, saying why, when none does (claude-config#2763). A finding is
    # Applicable only in a command that holds nothing else but cd, by both of the reader readings
    # since #3472, so letting it through lets nothing else through with it.
    pushes = [f for f in found if calls.is_applicable(f)]
    if pushes:
        ap, ap_why = part("db_apply_approval_shared", "db-apply-approval.py")
        kept, released = [], []
        for f in found:
            if not calls.is_applicable(f):
                kept.append(f)
                continue
            # A `db query -f` run on a project its checkout marks as test needs no Apply, and passes
            # with nothing said (claude-config#2643). Any doubt about the list falls through to the
            # Apply, then to the question, which says why neither covers it.
            test_why = None
            if f.file is not None:
                if ap is None:
                    test_why = ap_why
                else:
                    try:
                        is_test, test_why = ap.on_test_project(f.workdir, f.flags, d.get("session_id"), d.get("transcript_path"), bool(d.get("agent_id")), UNKEPT)
                    except Exception as e:
                        is_test, test_why = False, "whether its project is a test one could not be checked (" + type(e).__name__ + ")"
                    if is_test:
                        continue
            if ap is None:
                ok, why = False, ap_why
            else:
                try:
                    ok, why = ap.covered(f.workdir, f.flags, d.get("session_id"), d.get("transcript_path"), f.file,
                                         lambda c, w: calls.dry_push_dir(c, sw, w))
                except Exception as e:
                    ok, why = False, "whether Dan applied it could not be checked (" + type(e).__name__ + ")"
            if ok:
                released.append(why)
            else:
                kept.append((f[0] + ", and no /db-apply Apply covers it: " + why
                             + ("" if test_why is None else "; nor a test project: " + test_why), f[1]))
        if not kept and not released:
            leave("pass\x1f" + plain(*UNKEPT))
        if not kept:
            release("db-write-ask.sh lets this through: " + "; ".join(released) + " (claude-config#2763)")
        found = kept
    uncovered = [f for f in found if standing(calls.standing_run_database(f, command)) is None]
    if not uncovered:
        whole = not SPLIT and calls.whole_supabase_write(command, found, sw, cwd if isinstance(cwd, str) else "")
        settle(calls.standing_run_database(found[0], command), whole)
    found = uncovered + [f for f in found if f not in uncovered]
    shown =[why + ("" if s is None else ". " + said(s)) for why, s in found[:FINDINGS_SHOWN]]
    more = len(found) - len(shown)
    # An edge function deploy is not a database call, so the question says which of the two the
    # command holds, or both, and names the issue behind each (claude-config#2660).
    deploys = [f for f in found if calls.is_function_deploy(f)]
    kinds = ([DATABASE_CALL] if len(deploys) < len(found) else []) + ([DEPLOY] if deploys else [])
    # A finding only the second reading of the command accounts for names the issue that decided
    # it (claude-config#3472): a # that cannot be told from a comment, or a run that is not the
    # whole of its command once the shell reads on past a #.
    issues = ((["2536"] if len(deploys) < len(found) else []) + (["2660"] if deploys else [])
              + (["2763"] if pushes else []) + (["3472"] if any(calls.is_second_reading(f) for f in found) else []))
    ask("; ".join(shown) + ("; and " + str(more) + " more in the same command" if more else ""),
        ", claude-config#".join(issues), " and ".join(kinds))

# A Supabase tool that changes a database with no statement to judge: a branch merge, reset, rebase
# or delete, a new branch or project, a pause or a restore (claude-config#2632). The library builds
# the whole sentence, the branch or project the input names included.
try:
    change = calls.supabase_change(tool, ti)
except Exception as e:
    covered_database = None
    change = (tool + " could not be read (" + type(e).__name__ + "), so whether it changes a database "
              "could not be told")
if change is not None:
    settle(covered_database, approve=False)
    ask(change, "2632")

# A Supabase edge function deploy with JWT verification off, which publishes a function the
# platform lets anyone call without signing in (claude-config#2660). It changes no database, and
# is the one deploy asked about: one that keeps verification on is passed. The library builds the
# sentence, with the function and the project the input names.
try:
    deploy = calls.supabase_open_deploy(tool, ti)
except Exception as e:
    deploy = (tool + " could not be read (" + type(e).__name__ + "), so whether the deploy keeps JWT "
              "verification on could not be told")
if deploy is not None:
    ask(deploy, "2660", DEPLOY)

try:
    found = calls.mcp_finding(tool, ti, judge)
except Exception as e:
    found = (tool + " could not be read (" + type(e).__name__ + "), so the call could not be classified "
             "as read only", None)
if found is None:
    sys.exit()
why, s = found
if readable(s):
    settle(covered_database)
elif tool in calls.ALWAYS_ASKED:
    settle(covered_database, approve=False)
ask(why + (", on " + where if isinstance(project, str) and project else "")
    + ("" if s is None else ". " + said(s)), "2536")
' "$HOOK_DIR" "$db_call" "$1" 2>/dev/null
}
out="$(classify "$split_call")"
rc=$?

US=$'\x1f'
# The second reading, of a call the first asks nothing about and refuses nothing of. It is made
# only where the screen found a word this hook reads a command for, since a call it found none in
# was never read as typed. A classifier that fails there, or says anything that is no verdict,
# is answered below as one that failed.
if [ "$rc" -eq 0 ] && [ "$split_call" = 1 ] && [ "$db_call$sf_call$commit_call" != 000 ]; then
  case "$out" in
    "ask$US"*|"deny$US"*) ;;
    *)
      typed="$(classify typed)" || rc=1
      case "$typed" in
        "ask$US"*|"deny$US"*) [ "$rc" -eq 0 ] && out="$typed" ;;
        ''|"note$US"*|"allow$US"*|"pass$US"*) ;;
        *) rc=1 ;;
      esac ;;
  esac
fi
if [ "$rc" -eq 0 ]; then
  case "$out" in
    '') exit 0 ;;
    "ask$US"*)
      rest="${out#ask$US}"
      hook_ask_json "${rest%%"$US"*}" "${rest#*"$US"}"
      exit 0 ;;
    "deny$US"*)
      # A command the shared reader named a line of, refused as one that could not be checked
      # (claude-config#3472), with the notice a question would carry beside it.
      rest="${out#deny$US}"
      refuse_json "${rest%%"$US"*}" "${rest#*"$US"}"
      exit 0 ;;
    "note$US"*)
      hook_notice_json "${out#note$US}"
      exit 0 ;;
    "allow$US"*)
      # Dan's /db-apply Apply covers this push (claude-config#2763). The reason keeps only
      # characters that need no escaping, as read-only-query-allow.sh's approval does. After it
      # comes what could not be saved on the record of approved lines, said as a notice beside
      # the allow (claude-config#3058); with nothing to say, no second python3 is started.
      rest="${out#allow$US}"
      reason="${rest%%"$US"*}"
      reason="${reason//[^A-Za-z0-9 .,:;()\/_=+#-]/}"
      case "$rest" in *"$US"?*) hook_allow_json "$reason" "${rest#*"$US"}"; exit 0 ;; esac
      printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "allow", "permissionDecisionReason": "%s"}}\n' "$reason"
      exit 0 ;;
    "pass$US"*)
      # A file run on a project its checkout marks as test (claude-config#2643): let through with
      # no reason and no notice, as Dan chose (2026-11-14). The one thing said beside it is that
      # his approval of its line could not be saved on the record (claude-config#3058).
      notice="${out#pass$US}"
      if [ -n "$notice" ]; then hook_allow_json "" "$notice"; exit 0; fi
      printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "allow"}}\n'
      exit 0 ;;
  esac
fi
# python3 itself failed, or printed something that is not a verdict: fail closed for anything the
# screen let through as a database call, by the raw text, since nothing parsed it.
[ "$db_call" = 1 ] && hook_ask_json "db-write-ask.sh asks before this database call because its classifier (python3) failed, so the statement could not be classified as read only (claude-config#2521)"
[ "$db_call$commit_call" = 01 ] && hook_ask_json "db-write-ask.sh asks before this commit because its classifier (python3) failed, so whether it adds a project to a test project list could not be told (claude-config#2989)"
[ "$db_call$commit_call$split_call" = 001 ] && hook_ask_json "db-write-ask.sh asks before this command because its classifier (python3) failed, and a word of the command is written with a quote or a backslash inside it, so whether it names a database client could not be told (claude-config#5179)"
exit 0
