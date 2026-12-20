#!/usr/bin/env bash
# Tests for project-list-nudge.sh, which puts check-project-list.sh on a real event
# (claude-config#157).
#
# check-project-list.sh worked and nothing invoked it. It was absent from settings.json and from
# any driver, so the only way it ever fired was somebody typing the command, which is the one case
# where it adds nothing: a person typing it already suspects the list is wrong. The failure it
# exists to catch is silent by nature, since the stale path loads at the start of every session and
# nothing complains. Built is not wired (L3).
#
# So the checks below care about three things: that a missing project is SAID unprompted, that
# saying it does not turn into noise on every prompt, and that a check which could not run says so
# rather than passing for silence (L98).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NUDGE="$DIR/project-list-nudge.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.projnudge.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-project-list-nudge: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

STATE="$TMPROOT/state"
mkdir -p "$STATE" "$TMPROOT/here/AppOne" "$TMPROOT/here/AppTwo"
# Each present project carries its own instructions file, with content in it. This suite is
# about WHEN the nudge speaks, so a fixture project has to be clean on every question the
# checker asks or the quiet case is not quiet. Two of those questions arrived after this suite
# was written: claude-config#469 made a project with no instructions file a finding, and
# claude-config#496 made one whose file supplies nothing a finding of its own.
printf '# fixture instructions\n' > "$TMPROOT/here/AppOne/CLAUDE.md"
printf '# fixture instructions\n' > "$TMPROOT/here/AppTwo/CLAUDE.md"

mklist() { # mklist <name> <body>  -> prints the path
  local f="$TMPROOT/$1"
  printf '%s\n' "$2" > "$f"
  printf '%s' "$f"
}
# The hook payload a real UserPromptSubmit carries. Only the session id matters here.
payload() { printf '{"session_id": "%s", "prompt": "hello"}' "${1:-sess-a}"; }
# The nudge also asks check-trusted-paths.sh about this Mac's auto mode trusted paths
# (claude-config#2491). Every run here points that check at a settings file of the suite's own, so
# a stale path in the real settings.json of whichever Mac runs the suite cannot make a quiet case
# speak. A file that is not there is the check's silent case.
TRUSTED_SETTINGS="$TMPROOT/no-settings.json"
run() { # run <list file> <host> [session]
  payload "${3:-sess-a}" | PROJECT_LIST_FILE="$1" PROJECT_LIST_HOST="$2" \
    TRUSTED_PATHS_SETTINGS_FILE="$TRUSTED_SETTINGS" \
    PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" 2>/dev/null
}
run_err() { # same, but stderr instead
  payload "${3:-sess-a}" | PROJECT_LIST_FILE="$1" PROJECT_LIST_HOST="$2" \
    TRUSTED_PATHS_SETTINGS_FILE="$TRUSTED_SETTINGS" \
    PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" 2>&1 >/dev/null
}

ALL_THERE="$(mklist all.md "## Projects

On Mac-A:
- \`$TMPROOT/here/AppOne\`
- \`$TMPROOT/here/AppTwo\`
")"
ONE_GONE="$(mklist gone.md "## Projects

On Mac-A:
- \`$TMPROOT/here/AppOne\`
- \`$TMPROOT/here/AppMoved\`
")"
TWO_GONE="$(mklist gone2.md "## Projects

On Mac-A:
- \`$TMPROOT/here/AppOne\`
- \`$TMPROOT/here/AppMoved\`
- \`$TMPROOT/here/AppAlsoMoved\`
")"

# ---------------------------------------------------------------------------
# Nothing wrong is nothing said. A hook that speaks on every prompt is the noise this has to
# avoid, and it would be speaking about the case that needs no action at all.
# ---------------------------------------------------------------------------
out_ok="$(run "$ALL_THERE" Mac-A sess-quiet)"; code_ok=$?
[ "$code_ok" -eq 0 ] \
  && check "a list whose projects are all present exits 0" ok \
  || check "a list whose projects are all present exits 0" "exit=$code_ok"
[ -z "$out_ok" ] \
  && check "and says nothing at all" ok \
  || check "and says nothing at all" "it said: $out_ok"

# ---------------------------------------------------------------------------
# A missing project is SAID, unprompted. This is the whole issue.
# ---------------------------------------------------------------------------
out_gone="$(run "$ONE_GONE" Mac-A sess-b)"; code_gone=$?
case "$out_gone" in
  *AppMoved*) check "a project that is not there is reported" ok ;;
  *) check "a project that is not there is reported" "it said: $out_gone" ;;
esac
# It must NEVER block the prompt. A UserPromptSubmit hook that exits non-zero stops the turn, and
# a moved project is a thing to mention, not a reason to refuse to work (L54).
[ "$code_gone" -eq 0 ] \
  && check "and it still exits 0, so the prompt is not blocked" ok \
  || check "and it still exits 0, so the prompt is not blocked" "exit=$code_gone"
# The one that IS present must not be named, or the reader cannot tell which to act on.
case "$out_gone" in
  *AppOne*) check "and a project that IS present is not named as missing" "it named AppOne: $out_gone" ;;
  *) check "and a project that IS present is not named as missing" ok ;;
esac

# ---------------------------------------------------------------------------
# Once per divergence, not once per prompt.
# ---------------------------------------------------------------------------
out_again="$(run "$ONE_GONE" Mac-A sess-b)"
[ -z "$out_again" ] \
  && check "a second prompt in the same session with the same answer is quiet" ok \
  || check "a second prompt in the same session with the same answer is quiet" "it repeated: $out_again"
# But a CHANGE speaks again, or the first notice silences every later one and a second project
# going missing would never be mentioned (L152).
out_changed="$(run "$TWO_GONE" Mac-A sess-b)"
case "$out_changed" in
  *AppAlsoMoved*) check "and a second project going missing is reported" ok ;;
  *) check "and a second project going missing is reported" "it said: $out_changed" ;;
esac
# A different session is told too, because that session loaded the stale list at ITS startup and
# has never been told anything.
out_other="$(run "$TWO_GONE" Mac-A sess-c)"
case "$out_other" in
  *AppMoved*) check "and a different session is told rather than inheriting the first one's silence" ok ;;
  *) check "and a different session is told rather than inheriting the first one's silence" "it said: $out_other" ;;
esac

# ---------------------------------------------------------------------------
# A check that could not run says so. Reading nothing and finding nothing wrong are
# indistinguishable otherwise, and this hook's silence is what says the list is sound (L98).
# ---------------------------------------------------------------------------
out_nofile="$(run "$TMPROOT/no-such-file.md" Mac-A sess-d)"; code_nofile=$?
case "$out_nofile" in
  *[![:space:]]*) check "a list that cannot be read is reported rather than passed over" ok ;;
  *) check "a list that cannot be read is reported rather than passed over" "it said nothing" ;;
esac
[ "$code_nofile" -eq 0 ] \
  && check "and that does not block the prompt either" ok \
  || check "and that does not block the prompt either" "exit=$code_nofile"

# A machine the list says nothing about is NOT a failure, and must stay quiet: both Macs read one
# list, and the block for the other one is not this machine's business.
NOBLOCK="$(mklist other.md "## Projects

On Some-Other-Mac:
- \`$TMPROOT/here/AppOne\`
")"
out_noblock="$(run "$NOBLOCK" Mac-A sess-e)"
[ -z "$out_noblock" ] \
  && check "a list naming no block for this machine stays quiet" ok \
  || check "a list naming no block for this machine stays quiet" "it said: $out_noblock"

# ---------------------------------------------------------------------------
# No session id in the payload. It cannot deduplicate, so it SPEAKS rather than staying silent: a
# moved project said twice is a smaller failure than one never said (L11), and it says on stderr
# why it could not deduplicate.
# ---------------------------------------------------------------------------
out_nosess="$(printf '{}' | PROJECT_LIST_FILE="$ONE_GONE" PROJECT_LIST_HOST=Mac-A \
  TRUSTED_PATHS_SETTINGS_FILE="$TRUSTED_SETTINGS" \
  PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" 2>/dev/null)"
case "$out_nosess" in
  *AppMoved*) check "a payload with no session id still reports the missing project" ok ;;
  *) check "a payload with no session id still reports the missing project" "it said: $out_nosess" ;;
esac
err_nosess="$(printf '{}' | PROJECT_LIST_FILE="$ONE_GONE" PROJECT_LIST_HOST=Mac-A \
  TRUSTED_PATHS_SETTINGS_FILE="$TRUSTED_SETTINGS" \
  PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" 2>&1 >/dev/null)"
case "$err_nosess" in
  *[![:space:]]*) check "and says on stderr that it could not deduplicate" ok ;;
  *) check "and says on stderr that it could not deduplicate" "stderr was empty" ;;
esac

# ---------------------------------------------------------------------------
# A stale auto mode trusted path is said through the same once per divergence record
# (claude-config#2491), not a second mechanism. Invented paths only.
# ---------------------------------------------------------------------------
TRUSTED_GONE="$TMPROOT/trusted-gone.json"
printf '{\n  "autoMode": {\n    "environment": [\n      "**Trusted repo**: %s/here/AppOne",\n      "**Old repo**: %s/here/TrustedMoved"\n    ]\n  }\n}\n' \
  "$TMPROOT" "$TMPROOT" > "$TRUSTED_GONE"
run_trusted() { # run_trusted <list file> <session>
  payload "$2" | PROJECT_LIST_FILE="$1" PROJECT_LIST_HOST=Mac-A \
    TRUSTED_PATHS_SETTINGS_FILE="$TRUSTED_GONE" \
    PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" 2>/dev/null
}
out_tr="$(run_trusted "$ALL_THERE" sess-trusted)"; code_tr=$?
case "$out_tr" in
  *TrustedMoved*) check "a missing trusted path is said even when every listed project is present" ok ;;
  *) check "a missing trusted path is said even when every listed project is present" "it said: $out_tr" ;;
esac
[ "$code_tr" -eq 0 ] \
  && check "and it does not block the prompt" ok \
  || check "and it does not block the prompt" "exit=$code_tr"
out_tr2="$(run_trusted "$ALL_THERE" sess-trusted)"
[ -z "$out_tr2" ] \
  && check "a second prompt with the same stale trusted path is quiet" ok \
  || check "a second prompt with the same stale trusted path is quiet" "it repeated: $out_tr2"
# Both findings at once are one answer, and a project going missing on top of the stale trusted
# path is a change, so it is said, carrying both.
out_tr3="$(run_trusted "$ONE_GONE" sess-trusted)"
case "$out_tr3" in
  *TrustedMoved*AppMoved*|*AppMoved*TrustedMoved*) check "a project going missing as well is said, with both findings" ok ;;
  *) check "a project going missing as well is said, with both findings" "it said: $out_tr3" ;;
esac
# The record of what was said holds no path from it: on the work MacBook those paths name work
# repositories, and the record only has to tell one answer from another.
if grep -r -l -F 'TrustedMoved' "$STATE" > /dev/null 2>&1; then
  check "the once per divergence record does not hold the paths it was told about" "a file in $STATE holds TrustedMoved"
else
  check "the once per divergence record does not hold the paths it was told about" ok
fi

# ---------------------------------------------------------------------------
# The daily read of GitHub that check-trusted-paths.sh judges this Mac's repository lines by is
# started from here (claude-config#5337): once a day, again within the hour after a try that
# failed, never while one is running, and never as part of the prompt. The Mac is
# automode-environment-fixtures/fixture.sh's and gh is its stand in.
# ---------------------------------------------------------------------------
. "$DIR/automode-environment-fixtures/fixture.sh"
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
ae_fixture "$TMPROOT/daily"
MARK="$AE_STATE/read.in-progress"
nudge_daily() { # nudge_daily <session>
  payload "$1" | ae_run env PROJECT_LIST_FILE="$ALL_THERE" PROJECT_LIST_HOST=Mac-A \
    PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" 2>/dev/null
}
# Waits on the condition, never a fixed time: a read that was started wrote its mark before the
# nudge returned and removes it only once it has finished.
settled() { hang_wait '[ ! -e "$MARK" ]'; }
old() { touch -t 202001010000 "$@"; }

: > "$AE_GH_DIR/down"
nudge_daily daily-0 > /dev/null; code=$?
[ "$code" -eq 0 ] && check "a prompt on a Mac with no reading yet is not blocked" ok \
  || check "a prompt on a Mac with no reading yet is not blocked" "exit=$code"
settled
[ -s "$AE_STATE/asked-since" ] && [ ! -e "$AE_STATE/reading.local.json" ] \
  && check "while no read has worked, when one first fell due is recorded" ok \
  || check "while no read has worked, when one first fell due is recorded" "state: $(ls "$AE_STATE" 2>/dev/null | tr '\n' ' ')"
rm -f "$AE_GH_DIR/down"
old "$AE_STATE/attempt.local.json"
nudge_daily daily-1 > /dev/null; settled
read_log="$(cat "$AE_STATE/read.log" 2>/dev/null)"
[ -s "$AE_STATE/reading.local.json" ] && check "the read a prompt started kept what GitHub said" ok \
  || check "the read a prompt started kept what GitHub said" "no reading under $AE_STATE after the read: ${read_log:0:600}"
[ ! -e "$AE_STATE/asked-since" ] && check "and a read that worked ends the count of days one was due" ok \
  || check "and a read that worked ends the count of days one was due" "asked-since is still there"
calls="$(ae_calls)"
[ "$calls" -ge 1 ] && check "GitHub was asked" ok || check "GitHub was asked" "$calls calls"

# The try is made old, so the reading being today's is the only thing that holds the second read.
old "$AE_STATE/attempt.local.json"
nudge_daily daily-2 > /dev/null; settled
[ "$(ae_calls)" -eq "$calls" ] && check "a prompt the same day starts no second read" ok \
  || check "a prompt the same day starts no second read" "calls went from $calls to $(ae_calls)"

old "$AE_STATE/reading.local.json"
touch "$AE_STATE/attempt.local.json"
nudge_daily daily-3 > /dev/null; settled
[ "$(ae_calls)" -eq "$calls" ] && check "a reading a day old is not read again within the hour of the last try" ok \
  || check "a reading a day old is not read again within the hour of the last try" "calls went from $calls to $(ae_calls)"
old "$AE_STATE/attempt.local.json"
nudge_daily daily-4 > /dev/null; settled
[ "$(ae_calls)" -gt "$calls" ] && check "a reading a day old, last tried over an hour ago, is read again" ok \
  || check "a reading a day old, last tried over an hour ago, is read again" "still $calls calls"

: > "$AE_GH_DIR/down"
old "$AE_STATE/reading.local.json" "$AE_STATE/attempt.local.json"
nudge_daily daily-5 > /dev/null; code=$?; settled
[ "$code" -eq 0 ] && check "a read that fails does not block the prompt" ok \
  || check "a read that fails does not block the prompt" "exit=$code"
case "$(cat "$AE_STATE/attempt.local.json" 2>/dev/null)" in
  *'"ok": false'*) check "and is recorded as a try that failed" ok ;;
  *) check "and is recorded as a try that failed" "attempt record: $(cat "$AE_STATE/attempt.local.json" 2>/dev/null)" ;;
esac
[ -s "$AE_STATE/asked-since" ] && check "and since when a read has been due is recorded again" ok \
  || check "and since when a read has been due is recorded again" "no asked-since under $AE_STATE"
rm -f "$AE_GH_DIR/down"

# A settings file the nudge is pointed at is not this Mac's, so nothing is read for it.
ae_fixture "$TMPROOT/daily-pointed"
payload daily-6 | ae_run env PROJECT_LIST_FILE="$ALL_THERE" PROJECT_LIST_HOST=Mac-A \
  TRUSTED_PATHS_SETTINGS_FILE="$TRUSTED_SETTINGS" PROJECT_LIST_STATE_DIR="$STATE" bash "$NUDGE" > /dev/null 2>&1
[ ! -e "$AE_STATE/asked-since" ] && [ ! -e "$AE_STATE/read.in-progress" ] && [ "$(ae_calls)" -eq 0 ] \
  && check "a nudge pointed at another settings file starts no read" ok \
  || check "a nudge pointed at another settings file starts no read" "state: $(ls "$AE_STATE" 2>/dev/null | tr '\n' ' '), calls: $(ae_calls)"

# A read that dies before it records anything leaves only what the nudge wrote, which is what the
# check counts the days without a read from. The stand in python3 ends a --read at once and is
# python3 for everything else.
ae_fixture "$TMPROOT/daily-dies"
mkdir -p "$TMPROOT/no-read"
printf '#!/bin/sh\ncase " $* " in *" --read "*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v python3)" > "$TMPROOT/no-read/python3"
chmod +x "$TMPROOT/no-read/python3"
AE_ENV=(PATH="$TMPROOT/no-read:$PATH")
nudge_daily daily-9 > /dev/null
AE_ENV=()
[ -s "$AE_STATE/asked-since" ] && [ ! -e "$AE_STATE/attempt.local.json" ] \
  && check "a read that dies before recording anything still leaves since when one has been due" ok \
  || check "a read that dies before recording anything still leaves since when one has been due" "state: $(ls "$AE_STATE" 2>/dev/null | tr '\n' ' ')"

# On a Mac whose lines are right, the read runs and the prompt hears nothing.
ae_fixture "$TMPROOT/daily-healthy"
MARK="$AE_STATE/read.in-progress"
shown="$(ae_run python3 "$AE_GEN" 2>&1)"
ae_run python3 "$AE_GEN" --yes "$(ae_id "$shown")" > /dev/null 2>&1
old "$AE_STATE/reading.local.json" "$AE_STATE/attempt.local.json"
out_h="$(nudge_daily daily-7)"; settled
[ -z "$out_h" ] && check "a healthy Mac's prompt hears nothing while its daily read runs" ok \
  || check "a healthy Mac's prompt hears nothing while its daily read runs" "it said: $out_h"
out_h2="$(nudge_daily daily-8)"
[ -z "$out_h2" ] && check "and nothing once that read is in" ok \
  || check "and nothing once that read is in" "it said: $out_h2"

# ---------------------------------------------------------------------------
# Wired, not merely written. The defect this closes is a check nothing invokes, so the hook being
# named in the settings the sync ships is part of the fix and not a separate chore (L3, L27).
# ---------------------------------------------------------------------------
# The file to ask is whichever one registers THIS copy of the hook, and that differs by where the
# copy is (claude-config#175). In the checkout the hooks live under payload/ beside
# settings.hooks.json, which is the statement of what the sync will install. On a deployed Mac they
# live in ~/.claude/hooks, one level under settings.json, which is what Claude Code actually reads,
# so the deployed answer is the more meaningful of the two rather than a place the question cannot
# be asked (L63). Asking only for the shipped file made this check report
# `FAIL: the settings the sync ships could be read` on every deployed run, on both Macs, and a
# permanently red suite is one nobody reads (L36).
SETTINGS_DIR="${PROJECT_LIST_NUDGE_SETTINGS_DIR:-$DIR/..}"
# The one lookup (lib/settings-file.sh, claude-config#1237), which prefers the shipped file where
# both exist: inside the checkout an installed copy sitting beside the shipped one would otherwise
# answer for the version about to be shipped.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$SETTINGS_DIR")"
case "$SETTINGS" in
  */settings.json) SETTINGS_KIND="the settings installed on this Mac" ;;
  ?*) SETTINGS_KIND="the settings the sync ships" ;;
  *) SETTINGS_KIND="" ;;
esac
if [ -z "$SETTINGS" ]; then
  # Neither file is there, so there is nothing that could answer the question. Said in the one
  # agreed shape the runner reads, in wording of its own, so a settings file that could not be READ
  # and a place with no settings file at ALL stay distinguishable from each other and from the two
  # sibling suites that refuse for want of a repository (L11, L98).
  echo "test-project-list-nudge: neither settings.hooks.json nor settings.json is in $SETTINGS_DIR, so nothing there states which hooks are registered and the wiring could not be checked." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the settings file that registers the hook, and $SETTINGS_DIR holds neither settings.hooks.json nor settings.json"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
fi
grep -F 'project-list-nudge.sh' "$SETTINGS" > /dev/null \
  && check "the hook is named in $SETTINGS_KIND" ok \
  || check "the hook is named in $SETTINGS_KIND" "$(basename "$SETTINGS") does not mention project-list-nudge.sh"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
