#!/usr/bin/env bash
# claude-sync retire takes a Mac out of the sync (claude-config#2545).
#
# A Mac being cleared for trade in kept com.claudesync.watch and com.claudesync.timer running, so
# every file deleted from its ~/.claude by hand was sent on as a change to the shared config and
# removed from every other Mac. retire is the inverse of install-autosync: it records the Mac as
# retired, unloads and removes every agent agent_labels lists, and reads launchd back to confirm
# none is loaded.
#
# Everything runs as a planted Mac: HOME is a throwaway inside WORK and CLAUDE_HOME is its own
# ~/.claude, so claude-sync treats it as the user's own config and calls launchctl, which here is a
# stub that keeps its own table of loaded jobs. The suite refuses to run unless the stub is what the
# name resolves to, and checks at the end that the real agents on this Mac were not touched.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run
# (payload/hooks/lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2.. = a command that succeeds when the check holds
  local name="$1"; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi
}
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }
same(){ [ "$1" = "$2" ]; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-retire.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

# ---- the real agents on this Mac, read (never changed) so the end of the suite can compare ----
REAL_AGENTS="$HOME/Library/LaunchAgents"
real_agents(){ local f; for f in "$REAL_AGENTS"/com.claudesync.*.plist; do [ -f "$f" ] && printf '%s %s\n' "$f" "$(cksum < "$f")"; done; true; }
REAL_BEFORE="$(real_agents)"

# ---- the stub launchctl: it logs every call and keeps a table of what is loaded ----
# STUCK makes unload and remove do nothing while still exiting 0, which is what a job launchd will
# not let go of looks like from an exit code. LISTFAIL makes list itself fail.
STUBS="$WORK/bin"; mkdir -p "$STUBS"
LCLOG="$WORK/launchctl.log"; LOADED="$WORK/loaded"; STUCK="$WORK/stuck"; LISTFAIL="$WORK/listfail"
cat > "$STUBS/launchctl" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$LCLOG"
touch "$LOADED"
drop(){ grep -vxF "\$1" "$LOADED" > "$LOADED.tmp"; mv "$LOADED.tmp" "$LOADED"; }
case "\$1" in
  load)   l="\$(basename "\$2" .plist)"; grep -qxF "\$l" "$LOADED" || printf '%s\n' "\$l" >> "$LOADED" ;;
  unload) [ -f "$STUCK" ] || drop "\$(basename "\$2" .plist)" ;;
  remove) [ -f "$STUCK" ] || drop "\$2" ;;
  bootout) [ -f "$STUCK" ] || drop "\${2##*/}" ;;
  list)
    [ -f "$LISTFAIL" ] && { echo "Could not talk to launchd" >&2; exit 5; }
    printf 'PID\tStatus\tLabel\n'
    printf -- '-\t0\tcom.apple.something.else\n'
    while IFS= read -r l; do printf -- '-\t0\t%s\n' "\$l"; done < "$LOADED" ;;
esac
exit 0
STUB
chmod +x "$STUBS/launchctl"
RUNPATH="$STUBS:$PATH"
if [ "$(PATH="$RUNPATH" command -v launchctl)" != "$STUBS/launchctl" ]; then
  echo "FAIL: the stub launchctl is not the one on PATH, so this suite would reach the real launchd. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
FSWATCH="$WORK/fswatch"; printf '#!/bin/bash\ntrue\n' > "$FSWATCH"; chmod +x "$FSWATCH"

export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e

# ---- a planted Mac: its own home, its own ~/.claude, a clone of a shared repo ----
FAKEHOME=""; OWN=""; AGENTS=""; CLONE=""; BARE=""; RECORD=""
plant(){   # $1 = a name for this Mac
  FAKEHOME="$WORK/$1"; OWN="$FAKEHOME/.claude"; AGENTS="$FAKEHOME/Library/LaunchAgents"
  RECORD="$FAKEHOME/.claude-sync-retired"
  mkdir -p "$OWN/agents" "$AGENTS"
  printf '# kept\n' > "$OWN/agents/kept.md"
  printf '# to be cleared\n' > "$OWN/agents/cleared.md"
  BARE="$WORK/$1-remote.git"; git init -q --bare -b main "$BARE"
  CLONE="$WORK/$1-clone"; git clone -q "$BARE" "$CLONE" 2>/dev/null
  git -C "$CLONE" checkout -q -b main 2>/dev/null
  printf 'seed\n' > "$CLONE/README"; git -C "$CLONE" add README
  git -C "$CLONE" commit -q -m seed; git -C "$CLONE" push -q -u origin main 2>/dev/null
  rm -f "$STUCK" "$LISTFAIL"; : > "$LCLOG"; : > "$LOADED"
}
case "$WORK" in /*) ;; *) echo "FAIL: WORK is not an absolute path. Refusing to run."; exit 1 ;; esac
run(){   # $1 = command, then NAME=value pairs, then -- and the command's arguments
  local cmd="$1"; shift
  local extra=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do extra+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  env -u SYNC_LAUNCHAGENTS -u SYNC_NO_LAUNCHCTL -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_HOLD_FILE \
    -u SYNC_WATCH_PID_FILE -u SYNC_LOG_FILE -u SYNC_RETIRED_FILE \
    HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$OWN" SYNC_REPO="$CLONE" SYNC_FSWATCH="$FSWATCH" \
    CLAUDE_SUITE_RUN_ID= ${extra[@]+"${extra[@]}"} bash "$SCRIPT" "$cmd" "$@" 2>&1
}
tree_of(){ (cd "$1" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done); }
remote_head(){ git -C "$BARE" rev-parse main 2>/dev/null; }
loaded(){ LC_ALL=C sort "$LOADED" | paste -sd ' ' -; }

# ==== 1. the controls: install-autosync loads every agent, and a push from this Mac does reach the shared repo ====
plant mac-a
# A Mac that is not retired reads as it always has (claude-config#2633): no retired notice, and
# the agents it lacks are offered through install-autosync, which here runs.
out="$(run status)"
check "control: status on a Mac not retired says nothing of retiring" lacks "$out" "RETIRED"
check "control: status on a Mac not retired skips no check" lacks "$out" "Not checked while this Mac is retired"
check "control: status on a Mac not retired still offers install-autosync" has "$out" "Install both with: claude-sync install-autosync"
out="$(run install-autosync)"
check "control: install-autosync wrote all nine agents" test -f "$AGENTS/com.claudesync.timer.plist" -a -f "$AGENTS/com.claudesync.watch.plist" -a -f "$AGENTS/com.claudesync.leftovers.plist" -a -f "$AGENTS/com.claudesync.processes.plist" -a -f "$AGENTS/com.claudesync.nightly-suite.plist" -a -f "$AGENTS/com.claudesync.lapsed-claims.plist" -a -f "$AGENTS/com.claudesync.old-prs.plist" -a -f "$AGENTS/com.claudesync.memory-backup.plist" -a -f "$AGENTS/com.claudesync.memory-drill.plist"
check "control: install-autosync loaded all nine agents" same "$(loaded)" "com.claudesync.lapsed-claims com.claudesync.leftovers com.claudesync.memory-backup com.claudesync.memory-drill com.claudesync.nightly-suite com.claudesync.old-prs com.claudesync.processes com.claudesync.timer com.claudesync.watch"
before_push="$(remote_head)"
out="$(run push)"; rc=$?
check "control: a push before retiring reaches the shared repo" test "$(remote_head)" != "$before_push"
check "control: the file clearing will delete was sent" git -C "$BARE" cat-file -e "main:payload/agents/cleared.md"
[ "$rc" -eq 0 ] || printf '  the control push exited %s and said:\n%s\n' "$rc" "$out"

# ==== 2. without --yes, retire changes nothing and says what it would do ====
: > "$LCLOG"
OWN_BEFORE="$(tree_of "$OWN")"; HEAD_BEFORE="$(remote_head)"
out="$(run retire)"; rc=$?
check "preview: exits 2, so nothing reads it as done" same "$rc" 2
check "preview: says nothing was changed" has "$out" "Nothing was changed"
check "preview: names the confirming flag" has "$out" "claude-sync retire --yes"
check "preview: names all nine agents it would remove" has "$out" "com.claudesync.timer, com.claudesync.watch, com.claudesync.leftovers, com.claudesync.processes, com.claudesync.nightly-suite, com.claudesync.lapsed-claims, com.claudesync.old-prs, com.claudesync.memory-backup, com.claudesync.memory-drill"
check "preview: writes no retired record" test ! -e "$RECORD"
check "preview: all nine agents are still installed" test -f "$AGENTS/com.claudesync.timer.plist" -a -f "$AGENTS/com.claudesync.watch.plist" -a -f "$AGENTS/com.claudesync.leftovers.plist" -a -f "$AGENTS/com.claudesync.processes.plist" -a -f "$AGENTS/com.claudesync.nightly-suite.plist" -a -f "$AGENTS/com.claudesync.lapsed-claims.plist" -a -f "$AGENTS/com.claudesync.old-prs.plist" -a -f "$AGENTS/com.claudesync.memory-backup.plist" -a -f "$AGENTS/com.claudesync.memory-drill.plist"
check "preview: all nine agents are still loaded" same "$(loaded)" "com.claudesync.lapsed-claims com.claudesync.leftovers com.claudesync.memory-backup com.claudesync.memory-drill com.claudesync.nightly-suite com.claudesync.old-prs com.claudesync.processes com.claudesync.timer com.claudesync.watch"
check "preview: unloads nothing" lacks "$(cat "$LCLOG")" "unload"

# ==== 3. retire --yes: recorded, unloaded, removed, confirmed from launchd, and nothing else touched ====
: > "$LCLOG"
out="$(run retire -- --yes)"; rc=$?
check "retire: exits 0" same "$rc" 0
[ "$rc" -eq 0 ] || printf '  retire said:\n%s\n' "$out"
check "retire: writes the retired record outside ~/.claude" test -f "$RECORD"
check "retire: unloads the timer" grep -q "^unload $AGENTS/com.claudesync.timer.plist" "$LCLOG"
check "retire: unloads the watcher" grep -q "^unload $AGENTS/com.claudesync.watch.plist" "$LCLOG"
check "retire: unloads the daily removal of leftovers" grep -q "^unload $AGENTS/com.claudesync.leftovers.plist" "$LCLOG"
check "retire: unloads the process counter" grep -q "^unload $AGENTS/com.claudesync.processes.plist" "$LCLOG"
check "retire: unloads the nightly full run of the hook suite" grep -q "^unload $AGENTS/com.claudesync.nightly-suite.plist" "$LCLOG"
check "retire: unloads the nightly list of lapsed claims" grep -q "^unload $AGENTS/com.claudesync.lapsed-claims.plist" "$LCLOG"
check "retire: unloads the memory backup" grep -q "^unload $AGENTS/com.claudesync.memory-backup.plist" "$LCLOG"
check "retire: unloads the weekly memory drill" grep -q "^unload $AGENTS/com.claudesync.memory-drill.plist" "$LCLOG"
check "retire: removes every plist, the daily removal of leftovers (#3235) and the process counter (#4036) included" test ! -e "$AGENTS/com.claudesync.timer.plist" -a ! -e "$AGENTS/com.claudesync.watch.plist" -a ! -e "$AGENTS/com.claudesync.leftovers.plist" -a ! -e "$AGENTS/com.claudesync.processes.plist" -a ! -e "$AGENTS/com.claudesync.nightly-suite.plist" -a ! -e "$AGENTS/com.claudesync.lapsed-claims.plist" -a ! -e "$AGENTS/com.claudesync.old-prs.plist" -a ! -e "$AGENTS/com.claudesync.memory-backup.plist" -a ! -e "$AGENTS/com.claudesync.memory-drill.plist"
check "retire: no agent is loaded afterwards" same "$(loaded)" ""
check "retire: reads launchd back rather than trusting unload" grep -q '^list$' "$LCLOG"
check "retire: says it confirmed none is loaded" has "$out" "launchctl list shows none of com.claudesync.timer, com.claudesync.watch, com.claudesync.leftovers, com.claudesync.processes, com.claudesync.nightly-suite, com.claudesync.lapsed-claims, com.claudesync.old-prs, com.claudesync.memory-backup, com.claudesync.memory-drill loaded"
check "retire: says what it removed" has "$out" "Unloaded and removed: com.claudesync.timer, com.claudesync.watch, com.claudesync.leftovers, com.claudesync.processes, com.claudesync.nightly-suite, com.claudesync.lapsed-claims, com.claudesync.old-prs, com.claudesync.memory-backup, com.claudesync.memory-drill"
check "retire: says what it left" has "$out" "Left alone:"
check "retire: names the way back" has "$out" "rm $RECORD"
check "retire: ~/.claude is untouched" same "$(tree_of "$OWN")" "$OWN_BEFORE"
check "retire: the shared repo is untouched" same "$(remote_head)" "$HEAD_BEFORE"
check "retire: every launchctl call named the planted Mac's own agents" same "$(grep -c "$WORK" "$LCLOG")" "$(grep -c -e '^unload' -e '^load' "$LCLOG")"
RECORD_SUM="$(cksum < "$RECORD")"

# ==== 4. after retiring, every send is refused and the shared repo does not move ====
rm -f "$OWN/agents/cleared.md"   # what clearing the Mac does
for c in push send sync pull; do
  out="$(run "$c")"; rc=$?
  check "$c after retire: refused" test "$rc" -ne 0
  check "$c after retire: says the Mac is retired" has "$out" "this Mac was retired from the sync"
  check "$c after retire: the shared repo did not move" same "$(remote_head)" "$HEAD_BEFORE"
done
check "after retire: the deletion never reached the shared repo" git -C "$BARE" cat-file -e "main:payload/agents/cleared.md"
out="$(run watch)"; rc=$?
check "watch after retire: refused" test "$rc" -ne 0
check "watch after retire: says the Mac is retired" has "$out" "this Mac was retired from the sync"
: > "$LCLOG"
out="$(run install-autosync)"; rc=$?
check "install-autosync after retire: refused" test "$rc" -ne 0
check "install-autosync after retire: writes no agent" test ! -e "$AGENTS/com.claudesync.timer.plist" -a ! -e "$AGENTS/com.claudesync.watch.plist" -a ! -e "$AGENTS/com.claudesync.leftovers.plist" -a ! -e "$AGENTS/com.claudesync.processes.plist" -a ! -e "$AGENTS/com.claudesync.nightly-suite.plist" -a ! -e "$AGENTS/com.claudesync.lapsed-claims.plist" -a ! -e "$AGENTS/com.claudesync.old-prs.plist" -a ! -e "$AGENTS/com.claudesync.memory-backup.plist" -a ! -e "$AGENTS/com.claudesync.memory-drill.plist"
check "install-autosync after retire: loads nothing" same "$(cat "$LCLOG")" ""
check "install-autosync after retire: names the way back" has "$out" "rm $RECORD"
out="$(run install-schedule)"; rc=$?
check "install-schedule after retire: refused" test "$rc" -ne 0

# ==== 5. retire twice: safe, says so, keeps the first record ====
out="$(run retire -- --yes)"; rc=$?
check "retire twice: exits 0" same "$rc" 0
check "retire twice: says it was already retired" has "$out" "already recorded as retired"
check "retire twice: says there was nothing to remove" has "$out" "no launch agent was installed or loaded"
check "retire twice: the first record is kept" same "$(cksum < "$RECORD")" "$RECORD_SUM"
check "retire twice: still confirms from launchd" has "$out" "launchctl list shows none of"

# ==== 5b. status on a retired Mac says so first, when, and the way back (claude-config#2633) ====
# Before this, status reported the agents as merely not installed and offered install-autosync,
# which refuses. Every remedy it names on a retired Mac must be one that would run.
retired_when="$(date -r "$(awk 'NR == 1 { print $2 }' "$RECORD")" '+%Y-%m-%d %H:%M %Z')"
out="$(run status)"; rc=$?
first_line="$(awk 'NF { print; exit }' <<< "$out")"
check "status on a retired Mac: exits 0" same "$rc" 0
check "status on a retired Mac: the first thing it says is that this Mac is retired" has "$first_line" "this Mac is RETIRED from the sync"
check "status on a retired Mac: says when, from the record" has "$out" "retired from the sync on $retired_when"
check "status on a retired Mac: names the record" has "$out" "as recorded in $RECORD"
check "status on a retired Mac: says it neither sends nor receives" has "$out" "neither sends to nor receives from the shared repo"
check "status on a retired Mac: names the way back" has "$out" "To bring it back: rm $RECORD, then claude-sync install-autosync"
check "status on a retired Mac: automatic sync says it is off because the Mac is retired" has "$out" "automatic sync: off, because this Mac is retired"
check "status on a retired Mac: no longer offers install-autosync as an install" lacks "$out" "Install both with: claude-sync install-autosync"
# install-autosync is offered once, in the way back (the notice also names it among what refuses),
# and no other refusing command is offered at all.
check "status on a retired Mac: install-autosync is offered only in the way back" same "$(grep -c 'claude-sync install-autosync' <<< "$out")" 1
check "status on a retired Mac: offers no send, receive or watch" lacks "$(grep -E "claude-sync (push|pull|send|sync|watch|install-schedule)|'claude-sync (push|pull|send|sync)" <<< "$out" | tr -d '\n')" "claude-sync"
check "status on a retired Mac: says which checks it did not make" has "$out" "Not checked while this Mac is retired"
[ "$fail" -eq 0 ] || printf '  status on the retired Mac said:\n%s\n' "$out"

# A record holding no time is still a retired Mac; status says so without inventing a date.
cp "$RECORD" "$WORK/record-kept"
printf 'retired\n' > "$RECORD"
out="$(run status)"
check "status, record with no time: still says this Mac is retired" has "$out" "this Mac is RETIRED from the sync"
check "status, record with no time: claims no date" lacks "$out" "retired from the sync on"
check "status, record with no time: names the way back" has "$out" "To bring it back: rm $RECORD, then claude-sync install-autosync"
cp "$WORK/record-kept" "$RECORD"

# Every agent install-autosync writes is named when left on a retired Mac, the newest included.
printf '<plist/>\n' > "$AGENTS/com.claudesync.memory-drill.plist"
out="$(run status)"
check "status on a retired Mac: a memory drill agent left on disk is named" has "$out" "com.claudesync.memory-drill is still installed"
rm -f "$AGENTS/com.claudesync.memory-drill.plist"

# ==== 6. an agent launchd will not let go of is reported, never claimed gone ====
plant mac-stuck
run install-autosync >/dev/null
touch "$STUCK"
out="$(run retire -- --yes)"; rc=$?
check "stuck agent: exits non zero" test "$rc" -ne 0
check "stuck agent: says it is still loaded" has "$out" "NOT confirmed"
check "stuck agent: names the label" has "$out" "com.claudesync.watch"
check "stuck agent: makes no claim that none is loaded" lacks "$out" "launchctl list shows none of"
check "stuck agent: the record is still written, so its runs refuse" test -f "$RECORD"
# Status on a retired Mac with an agent's plist back on disk (a hand restore, a migration): it is
# named, and the remedy is retire again, which runs on a retired Mac, never install-autosync.
printf '<plist/>\n' > "$AGENTS/com.claudesync.watch.plist"
out="$(run status)"
check "status, retired with an agent left: says this Mac is retired" has "$out" "this Mac is RETIRED from the sync"
check "status, retired with an agent left: names the agent still installed" has "$out" "com.claudesync.watch is still installed"
check "status, retired with an agent left: offers retire again, which runs on a retired Mac" has "$out" "Remove it with: claude-sync retire --yes"
check "status, retired with an agent left: install-autosync is offered only in the way back" same "$(grep -c 'claude-sync install-autosync' <<< "$out")" 1

# ==== 7. launchd cannot be read: said, and not passed ====
plant mac-unreadable
run install-autosync >/dev/null
touch "$LISTFAIL"
out="$(run retire -- --yes)"; rc=$?
check "unreadable launchd: exits non zero" test "$rc" -ne 0
check "unreadable launchd: says it could not read" has "$out" "could not be read"
check "unreadable launchd: makes no claim that none is loaded" lacks "$out" "launchctl list shows none of"

# ==== 8. a fixture home is refused whole: it is not this Mac's to retire ====
plant mac-fixture
FIXHOME="$WORK/fixture-claude"; mkdir -p "$FIXHOME"
out="$(env -u SYNC_LAUNCHAGENTS -u SYNC_RETIRED_FILE HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$FIXHOME" SYNC_REPO="$CLONE" bash "$SCRIPT" retire --yes 2>&1)"; rc=$?
check "fixture home: refused" test "$rc" -ne 0
check "fixture home: says why" has "$out" "not this user's own ~/.claude"
check "fixture home: no launchctl call" same "$(cat "$LCLOG")" ""
check "fixture home: no record written" test ! -e "$RECORD"

# ==== 8b. a watcher launchd did not start: named when it runs, never passed over when it could not be read (#3584) ====
# retire reads what the process in the watcher's pid file IS with ps. A ps that could not run gave
# the same empty answer as no watcher, so retire said nothing of one that might still be running.
plant mac-watcher
run install-autosync >/dev/null
# The sleep itself carries the watcher's command line, so ending it leaves nothing behind.
bash -c 'exec -a "claude-sync watch" sleep 120' >/dev/null 2>&1 < /dev/null & RW_PID=$!
printf '%s\n' "$RW_PID" > "$FAKEHOME/.claude-sync-watch.pid"
mkdir -p "$WORK/badps"
printf '#!/bin/sh\necho "ps: operation not permitted" >&2\nexit 1\n' > "$WORK/badps/ps"; chmod +x "$WORK/badps/ps"
check "watcher left running: (fixture) the stand in ps fails for a process that is running" test "$(PATH="$WORK/badps:$RUNPATH" ps -o command= -p "$RW_PID" >/dev/null 2>&1; echo $?)" != 0
out="$(run retire -- --yes)"
check "watcher left running: (control) with ps answering it is named, with how to end it" has "$out" "Still running: a claude-sync watcher as process $RW_PID"
out="$(run retire PATH="$WORK/badps:$RUNPATH" -- --yes)"
check "watcher unread: says whether one is still running could not be read" has "$out" "NOT confirmed: whether a claude-sync watcher that launchd did not start is still running could not be read"
check "watcher unread: names the command that failed" has "$out" "ps -o command= -p $RW_PID exited 1"
check "watcher unread: makes no claim that one is running" lacks "$out" "Still running: a claude-sync watcher"
[ "$fail" -eq 0 ] || printf '  retire with a watcher it could not read said:\n%s\n' "$out"
kill -9 "$RW_PID" 2>/dev/null; wait "$RW_PID" 2>/dev/null
out="$(run retire PATH="$WORK/badps:$RUNPATH" -- --yes)"
check "watcher gone: (control) a record left by a watcher that has gone is nothing to report, with ps or without" lacks "$out" "a claude-sync watcher"

# ==== 9. the real agents on this Mac were never touched ====
check "the real agents on this Mac are byte for byte as they were" same "$(real_agents)" "$REAL_BEFORE"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
