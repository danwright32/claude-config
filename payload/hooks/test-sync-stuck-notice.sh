#!/usr/bin/env bash
# Tests for sync-stuck-notice.sh, the per prompt notice that the automatic config sync has been
# stuck for a long time, and that it has cleared (claude-config#391).
#
# On 2026-09-17 one Mac skipped 57 sends in a row over 11 hours and refused 52 receives, and nothing
# said so until somebody happened to run `claude-sync status`. The detection already existed; only
# the delivery was missing.
#
# What has to be proven is as much the QUIET as the speaking: a notice on every prompt is the noise
# that teaches a person to skip it (L36), and a notice that never comes back when the stretch ends
# leaves it standing for ever (L160). So every loud case below is followed by the prompt after it,
# in the same fixture, and the silent cases run where the loud ones can fire (L159).
#
# The predicate is NOT copied here, and not stubbed. The hook runs the real `claude-sync stuck`
# against a fixture clone, which is the same function `claude-sync status` prints from, so this
# suite fails if the two ever stop agreeing about what stuck means (L41, L52).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
HOOK="$DIR/sync-stuck-notice.sh"
# The checkout is found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663),
# which prints nothing for an installed copy or a copy inside some other repository.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
# The installed copy of these hooks has no claude-sync beside it, and this suite drives the real
# one, so there it reports NOT RUN in the shape the runner reads rather than failing for a reason
# that has nothing to do with the hook (the same rule test-lesson-entry-check.sh follows).
if [ -z "$REPO" ]; then
  echo "test-sync-stuck-notice: $DIR/.. is not the payload of a claude-config checkout, so the tool this suite drives is not there." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository above it, and $DIR/.. is not the payload of one"
  echo "passed: 0, failed: 0"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
says() { # says <description> <text> <substring>
  case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "did not say '$3' (said: ${2:0:300})" ;; esac
}
never_says() { # never_says <description> <text> <substring>
  case "$2" in *"$3"*) check "$1" "it said '$3' (said: ${2:0:300})" ;; *) check "$1" ok ;; esac
}
silent() { # silent <description> <text>
  if [ -z "$(printf '%s' "$2" | tr -d '[:space:]')" ]; then check "$1" ok; else check "$1" "it said: ${2:0:300}"; fi
}
# fault_said <description> <stdout> <ERE>: a fault is said to the person and to nobody else. stdout
# is one JSON object whose systemMessage says it, with no plain text and no additionalContext, which
# are what reach the session on a UserPromptSubmit hook (claude-config#1906). It used to go to
# stderr, which Claude Code discards on exit 0, so the person never heard it either.
. "$DIR/lib/hook-notice.sh"
fault_said() {
  local why; why="$(hook_notice_verdict "$2" "$3")"
  [ -z "$why" ] && case "$2" in *hookSpecificOutput*) why="it also handed the session context: ${2:0:300}" ;; esac
  if [ -z "$why" ]; then check "$1" ok; else check "$1" "$why"; fi
}

[ -f "$HOOK" ] || { echo "FAIL: no hook at $HOOK"; echo "passed: 0, failed: 1"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.stucknotice.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT

# EVERYTHING the hook or the tool could read from the real machine is pointed into the fixture: the
# home directory, the config root, the launch agents naming which clone runs automatically, and the
# per session record. Without the launch agents seam the hook would ask the real scheduled clone
# (L2, L284).
FHOME="$WORK/home"; mkdir -p "$FHOME/.claude" "$WORK/agents" "$WORK/state"
# The clone carries the real payload, whose shared settings make `status` ask the claude command
# which model this Mac runs (#828). Pointed at nothing here too, so a run outside the runner
# cannot start a real Claude Code either (L2).
export SYNC_CLAUDE_BIN="$WORK/no-such-claude"
# A fixture clone is a directory holding the real tool and the real payload, so the tool resolves
# its own libraries exactly as a real clone does and reads its state from this directory.
CLONE="$WORK/clone"; mkdir -p "$CLONE"
ln -s "$REPO/claude-sync" "$CLONE/claude-sync"
mkdir -p "$CLONE/tools" && ln -s "$REPO/tools/memory-backup.sh" "$CLONE/tools/memory-backup.sh"
ln -s "$REPO/payload" "$CLONE/payload"

agent_for() { # agent_for <clone dir>  -> a launch agent plist naming that clone's tool, as the installer writes it
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.watch</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>watch</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.watch.plist"
  # The daily removal of leftovers is installed beside it, as install-autosync leaves a healthy Mac
  # (claude-config#3235); without it `stuck` rightly says it is missing.
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.leftovers</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>remove-leftovers</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.leftovers.plist"
  # So is the resident process counter (claude-config#4036). Written just now, so it is within its
  # first ten minutes and `stuck` does not yet expect a heartbeat from it.
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.processes</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>count-processes</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.processes.plist"
  # And so is the nightly full run of the hook suite (claude-config#4432), for the same reason.
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.nightly-suite</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>nightly-suite</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.nightly-suite.plist"
  # And the nightly list of lapsed claims (claude-config#4598).
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.lapsed-claims</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>lapsed-claims</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.lapsed-claims.plist"
  # And the daily count of old open pull requests (claude-config#4691).
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.old-prs</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>old-prs</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.old-prs.plist"
  # And the backup of the memory notes, set up and confirmed just now.
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.memory-backup</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>memory-backup</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.memory-backup.plist"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n<key>Label</key><string>com.claudesync.memory-drill</string>\n<key>ProgramArguments</key><array>\n<string>/bin/bash</string>\n<string>%s/claude-sync</string>\n<string>memory-drill-due</string>\n</array>\n</dict></plist>\n' "$1" \
    > "$WORK/agents/com.claudesync.memory-drill.plist"
  git init -q --bare "$FHOME/.claude-memory-backup"
  mkdir -p "$FHOME/.claude/state/memory-backup" && date +%s > "$FHOME/.claude/state/memory-backup/last-ok"
}
agent_for "$CLONE"

NOW="$(date +%s)"
prompt() { # prompt <session id> [now]  -> runs the hook as a UserPromptSubmit would
  printf '{"session_id":"%s","transcript_path":"/x/%s.jsonl","cwd":".","prompt":"carry on"}' "$1" "$1" \
    | HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_LAUNCHAGENTS="$WORK/agents" \
      CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/state" CLAUDE_SYNC_STUCK_NOW="${2:-$NOW}" \
      SYNC_NO_NOTIFY=1 bash "$HOOK" 2>/dev/null
}
clear_state() { rm -f "$CLONE/.behind-skips" "$CLONE/.ci-red-since" "$CLONE/.watch-stale" "$CLONE/.send-refused"; }

echo "sync stuck notice: a healthy sync says nothing"

clear_state
out="$(prompt healthy)"
silent "no stuck record means nothing is said" "$out"

echo "sync stuck notice: a missed run of the daily removal of leftovers reaches the session (#3235)"

# Installed three days ago and never finished a run: `stuck` says leftovers-overdue, and this hook
# says it, through the branch every kind it does not name goes through.
python3 -c 'import os,sys; t=float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$WORK/agents/com.claudesync.leftovers.plist" "$(( NOW - 3 * 86400 ))"
out="$(prompt leftovers-missed)"
says "a missed run of the daily removal of leftovers is said in the session" "$out" "the daily removal of old leftovers has never finished a run"
out="$(prompt leftovers-missed)"
never_says "and only once in that session" "$out" "daily removal of old leftovers"
touch "$WORK/agents/com.claudesync.leftovers.plist"

echo "sync stuck notice: a process counter that never polled reaches the session (#4036)"
python3 -c 'import os,sys; t=float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$WORK/agents/com.claudesync.processes.plist" "$(( NOW - 3 * 86400 ))"
out="$(SYNC_WAKE_TIME="$(( NOW - 4 * 86400 ))" prompt counter-missed)"
says "a process counter installed three days ago that never polled is said in the session" "$out" "the process counter (#4036) has never polled"
touch "$WORK/agents/com.claudesync.processes.plist"

echo "sync stuck notice: a memory restore drill that is not installed reaches the session"
mv "$WORK/agents/com.claudesync.memory-drill.plist" "$WORK/drill.plist.aside"
out="$(prompt drill-missing)"
says "the backup installed without its drill is said in the session" "$out" "memory notes is not fully installed"
mv "$WORK/drill.plist.aside" "$WORK/agents/com.claudesync.memory-drill.plist"

echo "sync stuck notice: sending stuck past the threshold is said once, then clears once"

# Fields as the tool writes them: count, first skip, last skip, last reconcile attempt.
printf '57 %s %s %s\n' "$(( NOW - 39600 ))" "$(( NOW - 60 ))" "$(( NOW - 60 ))" > "$CLONE/.behind-skips"
out="$(prompt s1)"
says "a send stuck for eleven hours is reported" "$out" "sending is stuck"
says "with the words status uses, count included" "$out" "skipped 57 send(s) in a row"
says "and names the clone it is about" "$out" "$CLONE"
says "and says what it means for the person" "$out" "not reaching the other Mac"
out="$(prompt s1)"
silent "the next prompt in the same session is quiet" "$out"
out="$(prompt s1)"
silent "and so is the one after" "$out"
# Per session: a session that has never been told has not been told.
out="$(prompt s2)"
says "a different session is told once too" "$out" "sending is stuck"
# The count growing is the same stretch, not a new one, so it is not said again.
printf '60 %s %s %s\n' "$(( NOW - 39600 ))" "$(( NOW - 30 ))" "$(( NOW - 30 ))" > "$CLONE/.behind-skips"
out="$(prompt s1)"
silent "more skips in the same stretch are not a new notice" "$out"

clear_state
out="$(prompt s1)"
says "when it clears, the session that was told hears that it has" "$out" "moving again"
never_says "and the recovery does not repeat the stuck wording" "$out" "sending is stuck"
out="$(prompt s1)"
silent "and the prompt after the recovery is quiet" "$out"
out="$(prompt healthy)"
silent "a session never told it was stuck is not told it recovered" "$out"

echo "sync stuck notice: a stretch younger than the threshold stays quiet until it is not"

printf '2 %s %s %s\n' "$(( NOW - 300 ))" "$(( NOW - 30 ))" "$(( NOW - 30 ))" > "$CLONE/.behind-skips"
out="$(prompt young)"
silent "five minutes of waiting on CI says nothing" "$out"
out="$(prompt young "$(( NOW + 1800 ))")"
silent "nor at thirty five minutes" "$out"
# The clock is injected, so the boundary is exercised without waiting for it (L290).
out="$(prompt young "$(( NOW - 300 + 3600 ))")"
says "at the threshold it is said" "$out" "sending is stuck"
out="$(prompt young "$(( NOW + 7200 ))")"
silent "and not again afterwards" "$out"
# A stuck stretch that recovered while nobody prompted and started again is a NEW stretch.
printf '1 %s %s %s\n' "$(( NOW + 3600 ))" "$(( NOW + 3600 ))" "$(( NOW + 3600 ))" > "$CLONE/.behind-skips"
out="$(prompt young "$(( NOW + 3700 ))")"
says "a stretch that ended between prompts is reported as ended" "$out" "moving again"
out="$(prompt young "$(( NOW + 3600 + 3600 ))")"
says "and the new one is reported once it too is past the threshold" "$out" "sending is stuck"
clear_state

echo "sync stuck notice: receiving stuck is its own notice"

# Fields as the tool writes them: since, count, and the moment it was escalated (may be empty).
printf '%s 52 %s\n' "$(( NOW - 39600 ))" "$(( NOW - 36000 ))" > "$CLONE/.ci-red-since"
out="$(prompt r1)"
says "eleven hours with no shared commit applied is reported" "$out" "receiving is stuck"
says "with the words status uses" "$out" "failed results read: 52"
says "and says what it means for the person" "$out" "not arriving here"
never_says "and it is not described as sending" "$out" "sending is stuck"
out="$(prompt r1)"
silent "the next prompt is quiet" "$out"
applied_at() { printf '%s aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' "$1" > "$CLONE/.shared-applied"; }
clear_state
applied_at "$(( NOW - 30 ))"
out="$(prompt r1)"
says "and its end is said once a shared commit was applied" "$out" "moving again"
says "naming which direction moved" "$out" "receiving"
out="$(prompt r1)"
silent "once" "$out"
rm -f "$CLONE/.shared-applied"

echo "sync stuck notice: receiving is moving again only once a shared commit was applied (#5746)"

RED_FIRST="$(( NOW - 39600 ))"
printf '%s 52 %s\n' "$RED_FIRST" "$(( NOW - 36000 ))" > "$CLONE/.ci-red-since"
out="$(prompt r2)"
says "set up: a record of the older format is said as failed tests" "$out" "failed results read: 52"
printf '%s 52 %s\nunreadable\n' "$RED_FIRST" "$(( NOW - 36000 ))" > "$CLONE/.ci-red-since"
out="$(prompt r2)"
silent "failed then unreadable is the same stretch, so nothing is said" "$out"
out="$(prompt r3)"
says "and a session first told now hears that the result could not be read" "$out" "could not be read"
never_says "and not that the newest commit failed its tests" "$out" "The newest one failed"
printf '%s 52 %s\npending\n' "$RED_FIRST" "$(( NOW - 36000 ))" > "$CLONE/.ci-red-since"
out="$(prompt r2)"
silent "failed then still being tested is the same stretch too" "$out"
printf '%s 53 %s\nfailed\n' "$RED_FIRST" "$(( NOW - 36000 ))" > "$CLONE/.ci-red-since"
out="$(prompt r2)"
silent "and so is failed again" "$out"
printf 'not a record\n' > "$CLONE/.ci-red-since"
out="$(prompt r2)"
never_says "a record that stopped being readable is not a recovery" "$out" "moving again"
clear_state
out="$(prompt r2)"
never_says "a record that went away with nothing applied is not a recovery" "$out" "moving again"
applied_at "$(( RED_FIRST - 60 ))"
out="$(prompt r2)"
silent "nor is a shared commit applied before the stretch began" "$out"
applied_at "$(( NOW - 30 ))"
out="$(prompt r2)"
says "once a shared commit is applied, the session that was told hears it" "$out" "receiving on this Mac is moving again"
out="$(prompt r2)"
silent "and hears it once" "$out"
rm -f "$CLONE/.shared-applied"

printf '%s\treceiving\t%s\n%s\treceiving\t%s\n%s\treceiving\t?\n' "$CLONE" "$RED_FIRST" "$CLONE" "$(( RED_FIRST + 3600 ))" "$CLONE" \
  > "$WORK/state/claude-sync-stuck-r4.state"
out="$(prompt r4)"
silent "a told list written by the older hook gets no false message once its record is gone" "$out"
applied_at "$(( NOW - 30 ))"
out="$(prompt r4)"
check "and one message for two stretches that one applied commit ended" \
  "$([ "$(grep -c 'moving again' <<< "$out")" = 1 ] && echo ok || echo "it said: ${out:0:300}")"
rm -f "$CLONE/.shared-applied" "$WORK/state/claude-sync-stuck-r4.state"

echo "sync stuck notice: a red cost trend alarm is said once, and is not a stuck sync (#5725)"

printf '%s aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa a drafts gate cost row is near its limit\n' "$(( NOW - 120 ))" > "$CLONE/.trend-alarm"
out="$(prompt ta1)"
says "a red cost trend alarm is reported" "$out" "a cost trend alarm is red"
says "with the reason main gave" "$out" "a drafts gate cost row is near its limit"
says "and that the alarm is not what holds config back" "$out" "This alarm never holds config back"
never_says "and it is not described as a stuck receive" "$out" "receiving is stuck"
out="$(prompt ta1)"
silent "the next prompt is quiet" "$out"
printf 'not a record\n' > "$CLONE/.trend-alarm"
out="$(prompt ta1)"
never_says "a record that stopped being readable is not said as an alarm that cleared" "$out" "no longer red"
printf '%s aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa the cold cost case went unmeasured too long\n' "$(( NOW - 60 ))" > "$CLONE/.trend-alarm"
out="$(prompt ta1)"
says "a new stretch in the same session is said again" "$out" "the cold cost case went unmeasured too long"
printf 'clear aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$CLONE/.trend-alarm"
out="$(prompt ta1)"
says "and its end is said to the session that heard it" "$out" "cost trend alarm reported earlier in this session is no longer red"
out="$(prompt ta1)"
silent "once" "$out"
out="$(prompt ta2)"
silent "and a session that never heard of it is told nothing" "$out"
printf '%s aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa the cold cost case went unmeasured too long\n' "$(( NOW - 60 ))" > "$CLONE/.trend-alarm"
out="$(prompt ta3)"
printf 'not a record\n' > "$CLONE/.trend-alarm"
out="$(prompt ta3)"
printf 'clear aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n' > "$CLONE/.trend-alarm"
out="$(prompt ta3)"
says "an alarm whose record was unreadable for a while still has its end said" "$out" "no longer red"
rm -f "$CLONE/.trend-alarm"

echo "sync stuck notice: a watcher stuck on an older claude-sync is said at once, and so is its end (#1569)"

# Fields as the watcher writes them: first refused tick, count, the script it runs, the newer one on
# disk, and what is wrong with that one. Two minutes old, far under the threshold: no restart can fix
# this and no wait will, so holding it back for an hour would only hide it.
printf '%s 3 aaaaaaaaaaaa bbbbbbbbbbbb parse\n' "$(( NOW - 120 ))" > "$CLONE/.watch-stale"
out="$(prompt w1)"
says "a watcher that cannot restart onto a broken claude-sync is reported without waiting" "$out" "change watcher"
says "naming the newer copy and what is wrong with it" "$out" "bbbbbbbbbbbb, does not parse"
says "and what it means for the person" "$out" "not reaching the other Mac"
out="$(prompt w1)"
silent "the next prompt is quiet" "$out"
clear_state
out="$(prompt w1)"
says "and its end is said to the session that heard it" "$out" "no longer stuck on an older claude-sync"

echo "sync stuck notice: a watcher that stopped restarting a copy that kept ending is said at once, and so is its end (#1594)"

# Fields as a stopped watcher writes them: the copy it runs is the copy on disk, and the reason is
# how many starts of it fell inside how many seconds. A minute old, far under the threshold.
printf '%s 1 cccccccccccc cccccccccccc loop:4:300\n' "$(( NOW - 60 ))" > "$CLONE/.watch-stale"
out="$(prompt w2)"
says "a watcher that kept ending as soon as it started is reported without waiting" "$out" "keeps stopping as soon as it starts"
says "naming the copy and how often it started" "$out" "cccccccccccc started 4 times in 5 minutes"
says "and what it means for the person" "$out" "not reaching the other Mac"
never_says "and it is not described as stuck on an older copy, which it is not" "$out" "stuck on an older claude-sync"
out="$(prompt w2)"
silent "the next prompt is quiet" "$out"
clear_state
out="$(prompt w2)"
says "and its end is said to the session that heard it" "$out" "no longer stopped for ending as soon as it started"

echo "sync stuck notice: a refused send is said at once, a higher count is the same stretch, and its end is said (#2530)"

# Fields as the scans write them: latest refusal, what was found, why, how many in a row, and when
# the first was. A minute old, far under the threshold: a refusal never clears by itself, and before
# this it reached only the watcher's log.
printf '%s\tpayload/LESSONS.md:12\twork-names\t5\t%s\n' "$(( NOW - 60 ))" "$(( NOW - 600 ))" > "$CLONE/.send-refused"
out="$(prompt sr1)"
says "a refused send is reported without waiting" "$out" "sending is refused"
says "naming the file and line the scan found" "$out" "payload/LESSONS.md:12"
says "and how many times in a row" "$out" "5 times in a row"
says "and what it means for the person" "$out" "not reaching the other Mac"
printf '%s\tpayload/LESSONS.md:12\twork-names\t6\t%s\n' "$(( NOW - 30 ))" "$(( NOW - 600 ))" > "$CLONE/.send-refused"
out="$(prompt sr1)"
silent "a sixth refusal in the same run is not said again" "$out"
clear_state
out="$(prompt sr1)"
says "and its end is said to the session that heard it" "$out" "no longer refused"

echo "sync stuck notice: config a receive left unverified is said at once, and so is its end (#3396)"

# The record a pull writes when its hook suite was stopped at its limit, owed since ten minutes ago.
# Far under the threshold: the hooks that landed are live now, unchecked, and a session about to rely
# on them is the one that has to hear it.
printf 'outcome=incomplete\tat=%s\texit=0\tran=?\tnotrun=?\tseconds=1800\tnotrun_names=?\towed_since=%s\tstopped=1\n' \
  "$(( NOW - 600 ))" "$(( NOW - 600 ))" > "$CLONE/.hook-tests"
out="$(prompt hv1)"
says "a receive whose hook suite was stopped at its limit is reported without waiting" "$out" "UNVERIFIED"
says "saying why" "$out" "stopped at its 1800 second limit"
says "and until when" "$out" "until a later run of the suite completes"
out="$(prompt hv1)"
silent "the next prompt is quiet" "$out"
# The rerun that is still owed rewrites the record with a later at, the same chain: not a new notice.
printf 'outcome=incomplete\tat=%s\texit=0\tran=?\tnotrun=?\tseconds=1800\tnotrun_names=?\towed_since=%s\tstopped=1\tdeferred_at=%s\tdeferred_load=40\n' \
  "$(( NOW - 60 ))" "$(( NOW - 600 ))" "$(( NOW - 60 ))" > "$CLONE/.hook-tests"
out="$(prompt hv1)"
silent "a deferred rerun of the same stretch is not said again" "$out"
# A later hook landed and ITS run was stopped too: a new chain, owed from a later time. Nothing has
# completed in between, so this is a new notice and never the end of the old one.
printf 'outcome=incomplete\tat=%s\texit=0\tran=?\tnotrun=?\tseconds=1800\tnotrun_names=?\towed_since=%s\tstopped=1\n' \
  "$(( NOW - 30 ))" "$(( NOW - 30 ))" > "$CLONE/.hook-tests"
out="$(prompt hv1)"
says "a new chain of unverified config is a new notice" "$out" "UNVERIFIED"
never_says "and is not reported as the old one having been verified" "$out" "no longer unverified"
printf 'outcome=passed\tat=%s\texit=0\tran=3\tnotrun=0\tseconds=40\tnotrun_names=\n' "$NOW" > "$CLONE/.hook-tests"
out="$(prompt hv1)"
says "once a run completes, the session that heard it is told" "$out" "no longer unverified"
out="$(prompt hv1)"
silent "and the prompt after is quiet" "$out"
rm -f "$CLONE/.hook-tests"

echo "sync stuck notice: a record nobody can read is not a healthy sync"

printf 'garbage\n' > "$CLONE/.behind-skips"
out="$(prompt u1)"
says "an unreadable record of skipped sends is reported" "$out" "could not be read"
says "naming the file" "$out" "$CLONE/.behind-skips"
never_says "and it is not reported as stuck, which was never measured" "$out" "sending is stuck"
out="$(prompt u1)"
silent "and only once" "$out"
clear_state

# A count that reads but a start that does not: stuck is measured, how long is not, so it cannot be
# held back behind a threshold it cannot be compared with.
printf '9 notatime\n' > "$CLONE/.behind-skips"
out="$(prompt u2)"
says "a stuck record whose start cannot be read is reported rather than held back for ever" "$out" "sending is stuck"
says "and says the start could not be read" "$out" "could not be read"
out="$(prompt u2)"
silent "once" "$out"
clear_state

echo "sync stuck notice: a clone that cannot be asked says so, once"

OLD="$WORK/oldclone"; mkdir -p "$OLD"
cat > "$OLD/claude-sync" <<'OLDEOF'
#!/usr/bin/env bash
echo "claude-sync: unknown command '$1' (try: push, pull, sync, status, help)" >&2
exit 1
OLDEOF
chmod +x "$OLD/claude-sync"
agent_for "$OLD"
out="$(prompt old1)"
says "a clone too old to have the command says it could not check" "$out" "cannot be checked"
says "and names that clone" "$out" "$OLD"
never_says "and does not claim the sync is fine or stuck" "$out" "is stuck"
out="$(prompt old1)"
silent "once" "$out"

# A session that was told it was stuck, whose clone then cannot be asked, has learned NOTHING about
# whether it recovered, so it is not told that it did (L11).
agent_for "$CLONE"
printf '57 %s %s %s\n' "$(( NOW - 39600 ))" "$(( NOW - 60 ))" "$(( NOW - 60 ))" > "$CLONE/.behind-skips"
out="$(prompt told)"
says "set up: told it is stuck" "$out" "sending is stuck"
clear_state
# The SAME clone becomes unaskable, which is the case that matters: a different clone would simply
# be a different subject.
rm -f "$CLONE/claude-sync"; cp "$OLD/claude-sync" "$CLONE/claude-sync"
out="$(prompt told)"
never_says "a clone that cannot be asked is not read as recovered" "$out" "moving again"
says "and it says it could not check instead" "$out" "cannot be checked"
rm -f "$CLONE/claude-sync"; ln -s "$REPO/claude-sync" "$CLONE/claude-sync"
out="$(prompt told)"
says "and once it can be asked again, the recovery is said" "$out" "moving again"

echo "sync stuck notice: what it needs to run"

# No automatic sync installed on this Mac: nothing runs unattended, so nothing can be stuck without
# somebody watching the run that got stuck.
rm -f "$WORK/agents/"*.plist
printf '57 %s %s %s\n' "$(( NOW - 39600 ))" "$(( NOW - 60 ))" "$(( NOW - 60 ))" > "$CLONE/.behind-skips"
out="$(prompt noagents)"
silent "with no automatic sync installed there is nothing to report" "$out"
agent_for "$CLONE"

# No session to key on means a first prompt cannot be told from a later one, so it says that it did
# not run, to the person as a systemMessage (#1906) and on stderr for the debug log, and hands the
# session nothing.
out="$(printf '{"cwd":"."}' | HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_LAUNCHAGENTS="$WORK/agents" \
       CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/state" SYNC_NO_NOTIFY=1 bash "$HOOK" 2>"$WORK/err")"
fault_said "a payload with no session says nothing to the session, and tells the person" "$out" "neither a session id"
says "and says on stderr why it did not run" "$(cat "$WORK/err")" "session"

# A threshold nobody can read falls back to the default and says so, rather than being silently
# ignored or read as zero, which would speak on every young stretch.
printf '2 %s %s %s\n' "$(( NOW - 300 ))" "$(( NOW - 30 ))" "$(( NOW - 30 ))" > "$CLONE/.behind-skips"
out="$(printf '{"session_id":"badthreshold"}' | HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_LAUNCHAGENTS="$WORK/agents" \
       CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/state" CLAUDE_SYNC_STUCK_NOW="$NOW" SYNC_STUCK_NOTICE_AFTER=soon SYNC_NO_NOTIFY=1 bash "$HOOK" 2>"$WORK/err")"
fault_said "an unreadable threshold is not read as zero, and the person is told the default was used" "$out" "SYNC_STUCK_NOTICE_AFTER='soon' is not a whole number"
says "and says it on stderr too, for the debug log" "$(cat "$WORK/err")" "SYNC_STUCK_NOTICE_AFTER"
clear_state

echo "sync stuck notice: status and the notice share one predicate"

# The tool's own stuck command, run directly: the same sentence the notice carried, which is the one
# status prints. A regression that gave status its own copy again would show here as a mismatch.
printf '57 %s %s %s\n' "$(( NOW - 39600 ))" "$(( NOW - 60 ))" "$(( NOW - 60 ))" > "$CLONE/.behind-skips"
raw="$(HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_NO_NOTIFY=1 "$CLONE/claude-sync" stuck 2>&1)"
says "claude-sync stuck reports the stretch" "$raw" "sending is stuck"
st="$(cd "$CLONE" && HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_LAUNCHAGENTS="$WORK/agents" \
      SYNC_CLONE_REGISTRY="$WORK/noreg" "$CLONE/claude-sync" status 2>&1)"
sentence="$(printf '%s\n' "$raw" | awk -F'\t' '$1=="sending"{print $4}')"
says "and status prints exactly the sentence it carries" "$st" "$sentence"
clear_state

echo "sync stuck notice: a fixture config reads no real launch agents (claude-config#1470)"

# The launch agents belong to the Mac, so with no SYNC_LAUNCHAGENTS a config other than this user's
# own ~/.claude reads none, as claude-sync does: left at the real default, a hook run against a
# fixture home asked whatever clone this Mac's real agents name. The planted "real" agents sit in
# the fixture HOME, and the control runs as that home's own config, set and unset, to show they are
# reachable (L1).
mkdir -p "$FHOME/Library/LaunchAgents"
cp "$WORK/agents/com.claudesync.watch.plist" "$FHOME/Library/LaunchAgents/"
prompt_home() { # prompt_home <session id> <CLAUDE_HOME, or nothing for unset>  -> no launch agents seam
  local home=(CLAUDE_HOME="$2")
  [ -n "$2" ] || home=()
  printf '{"session_id":"%s","transcript_path":"/x/%s.jsonl","cwd":".","prompt":"carry on"}' "$1" "$1" \
    | env -u SYNC_LAUNCHAGENTS -u CLAUDE_HOME HOME="$FHOME" ${home[@]+"${home[@]}"} \
      CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/state" CLAUDE_SYNC_STUCK_NOW="$NOW" \
      SYNC_NO_NOTIFY=1 bash "$HOOK" 2>/dev/null
}
printf '57 %s %s %s\n' "$(( NOW - 39600 ))" "$(( NOW - 60 ))" "$(( NOW - 60 ))" > "$CLONE/.behind-skips"
out="$(prompt_home fixturehome "$WORK/fixture-config")"
silent "a fixture config is told nothing about a clone the real agents name" "$out"
out="$(prompt_home ownhome "$FHOME/.claude")"
says "control: this user's own config reads the real agents" "$out" "sending is stuck"
out="$(prompt_home unsethome "")"
says "control: an unset CLAUDE_HOME is this user's own config" "$out" "sending is stuck"
clear_state

# A byte that is not UTF-8 in front of the session id stops bash's =~ under a UTF-8 locale
# (claude-config#1885), so the payload read as carrying no session and the sync went unchecked.
bad_byte_measured regex "#1885 the session id past a byte that is not UTF-8" || true
bad_prompt() { # bad_prompt <payload printf format>  -> stderr too, under a UTF-8 locale
  printf "$1" | HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_LAUNCHAGENTS="$WORK/agents" \
    CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/state" CLAUDE_SYNC_STUCK_NOW="$NOW" \
    SYNC_NO_NOTIFY=1 LC_ALL="$BAD_BYTE_LOCALE" bash "$HOOK" 2>&1
}
out="$(bad_prompt '{"cwd":"/x/\377","prompt":"carry on"}')"
says "#1885 control: a byte that is not UTF-8 and no session is said to carry none" "$out" "neither a session id"
out="$(bad_prompt '{"cwd":"/x/\377","session_id":"bad1885","prompt":"carry on"}')"
never_says "#1885 a byte that is not UTF-8 in front of the session id does not hide it" "$out" "neither a session id"
out="$(bad_prompt '{"cwd":"/x/\377","transcript_path":"/x/bad1885.jsonl","prompt":"carry on"}')"
never_says "#1885 nor in front of the transcript path" "$out" "neither a session id"
clear_state

echo "sync stuck notice: an issue review that ran out of time is said at the next prompt of its session (#4357)"

# feature-issue-review.sh keeps lib/review-timeout-marker.sh's file while it runs and removes it when
# it ends in time, so one left behind is a review Claude Code stopped waiting for.
RT_TMP="$WORK/rt-tmp"; mkdir -p "$RT_TMP"
rt_prompt() { # rt_prompt <session id>: a prompt whose temp folder is the fixture's
  printf '{"session_id":"%s","transcript_path":"/x/%s.jsonl","cwd":".","prompt":"carry on"}' "$1" "$1" \
    | TMPDIR="$RT_TMP" HOME="$FHOME" CLAUDE_HOME="$FHOME/.claude" SYNC_LAUNCHAGENTS="$WORK/agents" \
      CLAUDE_SYNC_STUCK_STATE_DIR="$WORK/state" CLAUDE_SYNC_STUCK_NOW="$NOW" \
      SYNC_NO_NOTIFY=1 bash "$HOOK" 2>/dev/null
}
rt_leave() { # rt_leave <session id> <started epoch> <state>: the file a run of the review left
  printf 'started=%s\npid=1\nstep=pending\nsteps=payload=0 turn_worked=1\nstate=%s\n' "$2" "$3" \
    > "$RT_TMP/claude-issue-review-running.$1"
}
rt_leave rt1 "$(( NOW - 120 ))" running
rt_leave rtother "$(( NOW - 120 ))" running
out="$(rt_prompt rt1)"
says "#4357 a review stopped at its limit is said at the session's next prompt" "$out" "did not finish within its 15 second limit"
says "#4357 naming the step it was in" "$out" "still in its pending step"
says "#4357 and that no review started" "$out" "No issue review started at that turn end"
out="$(rt_prompt rt1)"
never_says "#4357 and it is said once" "$out" "did not finish within"
[ -e "$RT_TMP/claude-issue-review-running.rtother" ] \
  && check "#4357 another session's review is left for that session" ok \
  || check "#4357 another session's review is left for that session" "it was taken"
# A review still inside its limit is running, not stopped.
rt_leave rtfresh "$NOW" running
out="$(rt_prompt rtfresh)"
never_says "#4357 a review still inside its limit is not said" "$out" "did not finish within"
[ -e "$RT_TMP/claude-issue-review-running.rtfresh" ] \
  && check "#4357 and is left in place" ok \
  || check "#4357 and is left in place" "it was taken"
# With no file at all nothing is said.
out="$(rt_prompt rtnone)"
never_says "#4357 a session whose reviews all finished hears nothing about them" "$out" "issue review"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
