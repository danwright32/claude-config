#!/usr/bin/env bash
# claude-sync's side of the resident process counter (claude-config#4036): the launch agent that
# keeps lib/process_counter.py running (`claude-sync count-processes`), written by install-autosync
# and removed by retire like the other agents, and the records `claude-sync stuck` prints when the
# counter is not installed, never ran, stopped polling while the Mac was awake, or cannot read the
# process list, which the per prompt sync-stuck-notice.sh puts in front of Dan.
#
# Everything runs as a planted Mac: HOME is a throwaway inside WORK, launchctl a stub that keeps its
# own table, and the heartbeat ages and the Mac's wake time are written in, never waited for. The
# counter itself is never started here: its own suite is payload/hooks/test-process-counter.sh.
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
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-process-counter.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
case "$WORK" in /*) ;; *) echo "FAIL: WORK is not an absolute path. Refusing to run."; exit 1 ;; esac

REAL_AGENTS="$HOME/Library/LaunchAgents"
real_agents(){ local f; for f in "$REAL_AGENTS"/com.claudesync.*.plist; do [ -f "$f" ] && printf '%s %s\n' "$f" "$(cksum < "$f")"; done; true; }
REAL_BEFORE="$(real_agents)"

STUBS="$WORK/bin"; mkdir -p "$STUBS"
LOADED="$WORK/loaded"
cat > "$STUBS/launchctl" <<STUB
#!/bin/bash
touch "$LOADED"
case "\$1" in
  load)   l="\$(basename "\$2" .plist)"; grep -qxF "\$l" "$LOADED" || printf '%s\n' "\$l" >> "$LOADED" ;;
  unload) grep -vxF "\$(basename "\$2" .plist)" "$LOADED" > "$LOADED.tmp"; mv "$LOADED.tmp" "$LOADED" ;;
  list)   printf 'PID\tStatus\tLabel\n'; while IFS= read -r l; do printf -- '-\t0\t%s\n' "\$l"; done < "$LOADED" ;;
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
export SYNC_NO_HOOK_TESTS=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e

FAKEHOME=""; OWN=""; AGENTS=""; CLONE=""
plant(){
  FAKEHOME="$WORK/$1"; OWN="$FAKEHOME/.claude"; AGENTS="$FAKEHOME/Library/LaunchAgents"
  mkdir -p "$OWN/state/sessions" "$AGENTS"
  local bare="$WORK/$1-remote.git"; git init -q --bare -b main "$bare"
  CLONE="$WORK/$1-clone"; git clone -q "$bare" "$CLONE" 2>/dev/null
  git -C "$CLONE" checkout -q -b main 2>/dev/null
  printf 'seed\n' > "$CLONE/README"; git -C "$CLONE" add README
  git -C "$CLONE" commit -q -m seed; git -C "$CLONE" push -q -u origin main 2>/dev/null
  : > "$LOADED"
}
WAKE=""
run(){   # $1 = command, then its arguments
  local cmd="$1"; shift
  env -u SYNC_LAUNCHAGENTS -u SYNC_NO_LAUNCHCTL -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_HOLD_FILE \
    -u SYNC_WATCH_PID_FILE -u SYNC_LOG_FILE -u SYNC_RETIRED_FILE \
    HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$OWN" SYNC_REPO="$CLONE" SYNC_FSWATCH="$FSWATCH" \
    SYNC_NO_NOTIFY=1 SYNC_WAKE_TIME="$WAKE" CLAUDE_SUITE_RUN_ID= bash "${SELF:-$SCRIPT}" "$cmd" "$@" 2>&1
}
NOW="$(date +%s)"
PC_DIR(){ printf '%s' "$OWN/state/process-count"; }
beat(){   # $1 = when, $2 = outcome, $3 = reason
  mkdir -p "$(PC_DIR)"
  printf '%s\t4242\tabc1234567\t%s\t22\tMTLCompilerServ\t725\t10666\tunreadable=9\t%s\n' "$1" "$2" "$3" > "$(PC_DIR)/heartbeat"
}
age(){ python3 -c 'import os,sys; t=float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$1" "$2"; }
PROC="com.claudesync.processes"

# ==== 1. install-autosync writes the counter's agent, kept alive and started at load ====
plant mac-a
WAKE="$(( NOW - 86400 ))"
out="$(run status)"
check "not installed: status says so and names the installer" has "$out" "process counter: not installed"
out="$(run install-autosync)"
check "install-autosync: writes the process counter agent" test -f "$AGENTS/$PROC.plist"
check "install-autosync: the agent runs count-processes" grep -q '<string>count-processes</string>' "$AGENTS/$PROC.plist"
check "install-autosync: kept alive" grep -q '<key>KeepAlive</key><true/>' "$AGENTS/$PROC.plist"
check "install-autosync: started at load" grep -q '<key>RunAtLoad</key><true/>' "$AGENTS/$PROC.plist"
check "install-autosync: runs this clone's claude-sync" grep -qF "<string>$(cd "$HERE/.." && pwd)/claude-sync</string>" "$AGENTS/$PROC.plist"
check "install-autosync: loads it" grep -qxF "$PROC" "$LOADED"
check "install-autosync: says it installed it" has "$out" "Installed the process counter"

# ==== 2. an outdated copy is reported ====
sed -i.bak 's/count-processes/count-processes-old/' "$AGENTS/$PROC.plist"; rm -f "$AGENTS/$PROC.plist.bak"
out="$(run status)"
check "outdated: status names the counter's agent as out of date" has "$out" "launch agents out of date on this Mac: $PROC"
run install-autosync >/dev/null

# ==== 3. stuck: not installed, never ran, stopped polling, failing ====
rm -f "$AGENTS/$PROC.plist"
out="$(run stuck)"
check "stuck: sync agents installed but no counter is said" has "$out" "processes-not-installed	"
check "stuck: and how to install it" has "$out" "claude-sync install-autosync"
run install-autosync >/dev/null
out="$(run stuck)"
check "stuck: just installed, no heartbeat yet: nothing said" lacks "$out" "processes-"
age "$AGENTS/$PROC.plist" "$(( NOW - 3600 ))"
out="$(run stuck)"
check "stuck: installed an hour ago and never polled is said" has "$out" "processes-never-ran	"
NOSYSCTL="$WORK/stubs-no-sysctl"; mkdir -p "$NOSYSCTL"
printf '#!/bin/bash\nexit 1\n' > "$NOSYSCTL/sysctl"; chmod +x "$NOSYSCTL/sysctl"
saved_wake="$WAKE"; WAKE=""
out="$(RUNPATH="$NOSYSCTL:$RUNPATH" run stuck)"; rc=$?
check "stuck: a Mac whose wake and boot times cannot be read still finishes" test "$rc" -eq 0
check "stuck: and still says the counter never polled, judged from its install time" has "$out" "processes-never-ran	"
WAKE="$saved_wake"
beat "$(( NOW - 7200 ))" ok -
out="$(run stuck)"
check "stuck: a heartbeat two hours old, awake for a day, is said as stopped" has "$out" "processes-stale	"
check "stuck: the stale sentence says it stopped while the Mac was awake" has "$out" "while this Mac was awake"
WAKE="$(( NOW - 120 ))"
out="$(run stuck)"
check "stuck: the same heartbeat two minutes after a wake: nothing said" lacks "$out" "processes-"
WAKE="$(( NOW - 86400 ))"
beat "$(( NOW - 20 ))" ok -
out="$(run stuck)"
check "stuck: a heartbeat 20 seconds old: nothing said" lacks "$out" "processes-"
beat "$(( NOW - 20 ))" failed "the process list could not be read: proc_listpids returned -1"
out="$(run stuck)"
check "stuck: a poll that failed is said" has "$out" "processes-failing	"
check "stuck: with the counter's own reason" has "$out" "proc_listpids returned -1"
printf 'garbage\n' > "$(PC_DIR)/heartbeat"
out="$(run stuck)"
check "stuck: an unreadable heartbeat is said, not read as fine" has "$out" "processes-unreadable	"

# ==== 4. status says how the counter is doing ====
beat "$(( NOW - 20 ))" ok -
out="$(run status)"
check "status: a running counter with its last poll and top count" has "$out" "process counter: running"
check "status: names the top count and the total" has "$out" "22 copies"
printf '%s\t4242\tabc1234567\tok\t0\t-\t725\t10666\tunreadable=725\tno command line could be read, so copies of one command line are not judged\n' "$(( NOW - 20 ))" > "$(PC_DIR)/heartbeat"
out="$(run status)"
check "status: a poll that read no command line is said as that" has "$out" "725 processes of a limit of 10666. It stops nothing. But: no command line could be read"
check "status: and gives no count of copies for a command it does not have" test "$(grep -c '(-)' <<< "$out")" = 0

# ==== 5. count-processes with no counter program beside it records a failed start ====
mkdir -p "$WORK/bare-copy"; cp "$SCRIPT" "$WORK/bare-copy/claude-sync"
rm -f "$(PC_DIR)/heartbeat"
out="$(SELF="$WORK/bare-copy/claude-sync" run count-processes)"; rc=$?
check "no counter program: count-processes exits non zero" test "$rc" -ne 0
check "no counter program: says the program is missing" has "$out" "process_counter.py"
check "no counter program: the heartbeat records the failed start" test "$(cut -f4 "$(PC_DIR)/heartbeat" 2>/dev/null)" = failed
out="$(run stuck)"
check "no counter program: stuck then says it" has "$out" "processes-failing	"

# ==== 6. retire removes it and reads launchd back ====
mkdir -p "$WORK/retired"
run install-autosync >/dev/null
check "retire: the counter's agent is there to remove" grep -qxF "$PROC" "$LOADED"
out="$(env -u SYNC_LAUNCHAGENTS -u SYNC_NO_LAUNCHCTL -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_HOLD_FILE \
  -u SYNC_WATCH_PID_FILE -u SYNC_LOG_FILE HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$OWN" SYNC_REPO="$CLONE" \
  SYNC_FSWATCH="$FSWATCH" SYNC_NO_NOTIFY=1 SYNC_RETIRED_FILE="$WORK/retired/record" CLAUDE_SUITE_RUN_ID= \
  bash "$SCRIPT" retire --yes 2>&1)"
check "retire: the counter's agent is removed" test ! -f "$AGENTS/$PROC.plist"
check "retire: and unloaded" lacks "$(cat "$LOADED")" "$PROC"

plant wallclock
run install-autosync >/dev/null 2>&1
mkdir -p "$WORK/sysctl-says"
cat > "$WORK/sysctl-says/sysctl" <<'EOS'
#!/usr/bin/env bash
[ "${1:-}" = "-n" ] || exit 3
shift
for key in "$@"; do
  case "$key" in
    kern.wake*) printf '{ sec = %s, usec = 743212 } Fri Dec 18 09:39:13 2026\n' "$STAND_IN_WOKE" ;;
    kern.boottime) printf '{ sec = %s, usec = 196712 } Thu Dec 17 20:56:57 2026\n' "$STAND_IN_BOOTED" ;;
    *) exit 3 ;;
  esac
done
EOS
chmod +x "$WORK/sysctl-says/sysctl"
WAKE=""
for apart in "the same as the system's:0" "a year ahead:31536000" "a day behind:-86400"; do
  words="${apart%%:*}"; ahead="${apart##*:}"
  NOW="$(date +%s)"; system=$(( NOW - ahead ))
  beat "$(( NOW - 7200 ))" ok -
  out="$(RUNPATH="$WORK/sysctl-says:$RUNPATH" OS_CLOCK_NOW="$system" STAND_IN_WOKE="$(( system - 120 ))" STAND_IN_BOOTED="$(( system - 86400 ))" run stuck)"
  check "stuck, wall clock $words: a heartbeat two hours old on a Mac sysctl says woke two minutes ago: nothing said" lacks "$out" "processes-"
  out="$(RUNPATH="$WORK/sysctl-says:$RUNPATH" OS_CLOCK_NOW="$system" STAND_IN_WOKE="$(( system - 43200 ))" STAND_IN_BOOTED="$(( system - 86400 ))" run stuck)"
  check "stuck, wall clock $words: the same heartbeat on a Mac sysctl says has been awake twelve hours is said as stopped" has "$out" "processes-stale	"
done
NOW="$(date +%s)"
beat "$(( NOW - 7200 ))" ok -
out="$(RUNPATH="$WORK/sysctl-says:$RUNPATH" OS_CLOCK_NOW="no clock" STAND_IN_WOKE="$(( NOW - 120 ))" STAND_IN_BOOTED="$(( NOW - 86400 ))" run stuck)"; rc=$?
check "stuck, a system clock that cannot be read: the wake two minutes ago cannot be placed, so the heartbeat two hours old is said as stopped" has "$out" "processes-stale	"
out="$(RUNPATH="$WORK/sysctl-says:$RUNPATH" OS_CLOCK_NOW="$NOW" STAND_IN_WOKE="$(( NOW - 43200 ))" STAND_IN_BOOTED="$(( NOW - 86400 ))" run stuck)"; want=$?
check "and stuck ends as it does with a clock it can read (it ended $rc, against $want)" test "$rc" = "$want"

check "the real launch agents on this Mac were not touched" test "$REAL_BEFORE" = "$(real_agents)"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
