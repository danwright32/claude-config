#!/usr/bin/env bash
# claude-sync's daily count of old open pull requests (claude-config#4691): the launch agent that,
# once a day, reads this Mac's project list (its block of the Projects section, or its own
# projects.local.txt where the block says its projects are kept there), counts in each project's
# GitHub repository the open pull requests of Dan's older than 2 days, and alerts Dan only when
# there are any or a repository could not be read. A missed run is said by `claude-sync stuck`, so
# a count that stopped running cannot read as a clean one.
#
# Everything runs as a planted Mac: HOME is a throwaway inside WORK with its own ~/.claude and
# project checkouts, gh is the next-issue skill's fake (it answers from files written here),
# launchctl and the notifier are stubs that log. Ages are written into the records, never waited for.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
PAY="$HERE/../payload/hooks"
. "$PAY/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/old-prs-job.XXXXXX")"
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
NOTES="$WORK/notified"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> %q\n' "$NOTES" > "$STUBS/notifier"; chmod +x "$STUBS/notifier"
RUNPATH="$STUBS:$PATH"
if [ "$(PATH="$RUNPATH" command -v launchctl)" != "$STUBS/launchctl" ]; then
  echo "FAIL: the stub launchctl is not the one on PATH, so this suite would reach the real launchd. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
FSWATCH="$WORK/fswatch"; printf '#!/bin/bash\ntrue\n' > "$FSWATCH"; chmod +x "$FSWATCH"
G="$WORK/gh"; mkdir -p "$G"
printf '#!/bin/bash\nexec python3 -I %q "$@"\n' "$HERE/../payload/skills/next-issue/tests/fake-gh.py" > "$STUBS/fake-gh"; chmod +x "$STUBS/fake-gh"
printf '["dan-a"]\n' > "$G/accounts.json"

export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_NO_HOOK_TESTS=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e

FAKEHOME="$WORK/mac"; OWN="$FAKEHOME/.claude"; AGENTS="$FAKEHOME/Library/LaunchAgents"
mkdir -p "$OWN/state" "$AGENTS"
project(){ git init -q "$FAKEHOME/$1"; git -C "$FAKEHOME/$1" remote add origin "$2"; }
project one https://github.com/o/one.git
project two git@github.com:o/two.git
project three https://github.com/o/three
list_block(){ printf '# Global\n\n## Projects\n\nOn testmac (this one):\n%s\n\nOn othermac:\n- `~/elsewhere`\n\n## Writing Style\n' "$1" > "$OWN/CLAUDE.md"; }
list_block '- `~/one`: the first
- `~/two`'

CLONE="$WORK/clone"; git init -q -b main "$CLONE"
printf 'seed\n' > "$CLONE/README"; git -C "$CLONE" add README
git -C "$CLONE" commit -q -m seed
: > "$LOADED"

run(){   # $1 = command, then its arguments
  local cmd="$1"; shift
  env -u SYNC_LAUNCHAGENTS -u SYNC_NO_LAUNCHCTL -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_HOLD_FILE \
    -u SYNC_WATCH_PID_FILE -u SYNC_LOG_FILE -u SYNC_RETIRED_FILE -u SYNC_NO_HOOK_TESTS -u HOOK_TESTS_RUNNING \
    -u HOOK_TESTS_ROOT -u HOOK_TESTS_SLOT -u HOOK_TESTS_DEADLINE -u CI -u SYNC_NO_NOTIFY \
    HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$OWN" SYNC_REPO="$CLONE" SYNC_FSWATCH="$FSWATCH" \
    SYNC_GH="$STUBS/fake-gh" FAKE_GH_DIR="$G" SYNC_HOSTNAME=testmac SYNC_NOTIFIER="$STUBS/notifier" \
    SYNC_POLL_INTERVAL=0.1 \
    bash "$SCRIPT" "$cmd" "$@" 2>&1
}
ago(){ python3 -c 'import datetime,sys; print((datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(days=float(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
listing(){ local f="$G/prs-$(printf '%s' "$1" | tr / _).json"; shift; local IFS=,; printf '[%s]\n' "$*" > "$f"; }
# pr <n> <days old> [login] [more fields, each written ,"key":value]
pr(){ printf '{"number":%s,"createdAt":"%s","author":{"login":"%s"},"baseRefName":"main","isCrossRepository":false%s}' "$1" "$(ago "$2")" "${3:-dan-a}" "${4:-}"; }
DIR="$OWN/state/old-prs"
REC="$DIR/last-run"; LIST="$DIR/list.tsv"; MARK="$DIR/failed"; ALERT="$DIR/alert.txt"
rec(){ mkdir -p "$DIR"; printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" > "$REC"; }
NOW="$(date +%s)"
LABEL="com.claudesync.old-prs"
T="$(printf '\t')"

# ==== 1. install-autosync writes the daily agent beside the others ====
out="$(run status)"
check "not installed: status says so" has "$out" "daily count of old pull requests: not installed"
out="$(run install-autosync)"
check "install-autosync: writes the agent" test -f "$AGENTS/$LABEL.plist"
check "install-autosync: the agent runs old-prs" grep -q '<string>old-prs</string>' "$AGENTS/$LABEL.plist"
check "install-autosync: once a day, at 9:00" grep -q '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>9</integer><key>Minute</key><integer>0</integer>' "$AGENTS/$LABEL.plist"
check "install-autosync: loads it" grep -qxF "$LABEL" "$LOADED"
check "install-autosync: says it installed it" has "$out" "Installed the daily count of old pull requests"
out="$(run status)"
check "installed, never run: status says so" has "$out" "daily count of old pull requests: installed (once a day), and has not finished a run yet"

# ==== 2. a missing agent where the sync agents are installed is said by stuck ====
rm -f "$AGENTS/$LABEL.plist"
out="$(run stuck)"
check "stuck: a Mac with the sync agents but no count agent is told" has "$out" "old-prs-not-installed	"
out="$(run install-autosync)"

# ==== 3. old pull requests: counted per repository, alerted once ====
GREEN=',"mergeable":"MERGEABLE","statusCheckRollup":[{"__typename":"CheckRun","name":"tests","status":"COMPLETED","conclusion":"SUCCESS"}]'
listing o/one "$(pr 11 5 dan-a "$GREEN")" "$(pr 12 1)" "$(pr 13 9 teammate)"
listing o/two "$(pr 21 3)"
: > "$NOTES"
out="$(run old-prs)"; rc=$?
check "old: exits 0" test "$rc" -eq 0
kept_row(){ python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(" ".join("%s:%s" % (r["number"], r["bucket"]) for r in d["rows"]))' "$DIR/lists/$1.json" 2>/dev/null; }
check "old: each repository's sorted list is kept, which is what /next-issue says without reading GitHub again" test "$(kept_row o__one)" = "11:merge"
check "old: one no check has reported on is kept as waiting on Dan, never as ready" test "$(kept_row o__two)" = "21:ask"
check "old: a row per repository on this Mac's list, with its count and oldest age" grep -qxF "o/one${T}1${T}5" "$LIST"
check "old: an ssh remote is read as its repository" grep -qxF "o/two${T}1${T}3" "$LIST"
check "old: a project listed for another Mac is not counted" test "$(wc -l < "$LIST" | tr -d ' ')" = 2
check "old: records passed over 2 repositories with 2 old" grep -q "${T}passed${T}[0-9]*${T}2${T}2${T}" "$REC"
check "old: the alert is written" test -s "$ALERT"
check "old: its first line" test "$(head -1 "$ALERT")" = "*2 pull requests are older than 2 days in 2 repositories*"
check "old: one line per repository" grep -qF "|o/one>: 1, the oldest 5 days" "$ALERT"
check "old: the alert passes the Slack alert standard" python3 "$HERE/../payload/skills/slack-alerts/check_alert.py" --kind alert --app claude-sync "$ALERT"
check "old: Dan is notified, with the first line" grep -qF "2 pull requests are older than 2 days in 2 repositories" "$NOTES"
out="$(run stuck)"
check "old: stuck says it in every session" has "$out" "old-prs-found	2	"
check "old: naming each repository" has "$out" "o/one: 1, the oldest 5 days"
out="$(run old-prs)"
check "old: the same count again is not notified again" test "$(grep -c . "$NOTES")" = 1
listing o/two "$(pr 21 3)" "$(pr 22 4)"
out="$(run old-prs)"
check "old: a changed count is notified" test "$(grep -c . "$NOTES")" = 2
out="$(run status)"
check "old: status says when it last ran" has "$out" "daily count of old pull requests: installed, last ran"

# ==== 4. none old: silence ====
listing o/one "$(pr 12 1)"; listing o/two
: > "$NOTES"
out="$(run old-prs)"; rc=$?
check "none: exits 0" test "$rc" -eq 0
check "none: no alert" test ! -e "$ALERT"
check "none: nothing notified" test ! -s "$NOTES"
check "none: the list holds a zero row for each" grep -qxF "o/one${T}0${T}-" "$LIST"
out="$(run stuck)"
check "none: stuck says nothing about the job" lacks "$out" "old-prs"

# ==== 5. a block that keeps its projects in projects.local.txt ====
list_block 'Its projects are listed in @projects.local.txt beside this file.'
printf -- '- `~/three`\n' > "$OWN/projects.local.txt"
listing o/three "$(pr 31 4)"
out="$(run old-prs)"; rc=$?
check "local list: exits 0" test "$rc" -eq 0
check "local list: counts the repositories it names" grep -qxF "o/three${T}1${T}4" "$LIST"
rm -f "$OWN/projects.local.txt"
out="$(run old-prs)"; rc=$?
check "local list missing: exits 1" test "$rc" -eq 1
check "local list missing: says so, never a count of none" grep -q 'projects.local.txt' "$MARK"
list_block '- `~/one`
- `~/two`'

# ==== 6. a read that fails is said, never counted as none ====
touch "$G/prs-o_two.json.fail"
: > "$NOTES"
out="$(run old-prs)"; rc=$?
check "failed read: exits 1" test "$rc" -eq 1
check "failed read: the marker names the repository and why" grep -q '^o/two: .*HTTP 502' "$MARK"
check "failed read: the other repository is still counted" grep -qxF "o/one${T}0${T}-" "$LIST"
check "failed read: no row for the one that failed" lacks "$(cat "$LIST")" "o/two"
check "failed read: records failed" grep -q "${T}failed${T}" "$REC"
check "failed read: the alert says it" grep -qF "could not read 1 repository" "$ALERT"
check "failed read: the failure alert passes the standard" python3 "$HERE/../payload/skills/slack-alerts/check_alert.py" --kind alert --app claude-sync "$ALERT"
check "failed read: Dan is notified" test -s "$NOTES"
out="$(run stuck)"
check "failed read: stuck says it" has "$out" "old-prs-failed	"
check "failed read: naming the repository" has "$out" "o/two"
rm -f "$G/prs-o_two.json.fail"
list_block '- `~/one`
- `~/gone`'
out="$(run old-prs)"; rc=$?
check "a listed project not on this Mac: exits 1" test "$rc" -eq 1
check "a listed project not on this Mac: the marker says it" grep -q 'gone.*is not on this Mac' "$MARK"
list_block '- `~/one`
- `~/two`'
out="$(run old-prs)"; rc=$?
check "the next clean run: exits 0" test "$rc" -eq 0
check "the next clean run: removes the marker" test ! -e "$MARK"

# ==== 6b. a count that did not finish never speaks with the last run's alert ====
listing o/one "$(pr 11 5)"; listing o/two
: > "$NOTES"
out="$(run old-prs)"
check "stale: an old pull request is alerted and notified" test "$(grep -c . "$NOTES")" = 1
first="$(head -1 "$ALERT")"
touch "$G/accounts.fail"
out="$(run old-prs)"; rc=$?
check "stale: a count that could not start exits 1" test "$rc" -eq 1
check "stale: it leaves no alert from the run before" test ! -e "$ALERT"
check "stale: and Dan is told the count could not be made, not left with the old alert" grep -qF "could not tell which accounts are Dan's" "$NOTES"
rm -f "$G/accounts.fail"
out="$(run old-prs)"
check "stale: the alert that follows is the same one as before the failure" test "$(head -1 "$ALERT")" = "$first"
check "stale: and it is notified again, since the failure was the last thing shown" test "$(grep -c . "$NOTES")" = 3
listing o/one "$(pr 12 1)"
out="$(run old-prs)"

# ==== 6c. an origin address that carries a credential is never written anywhere ====
TOKEN="not-a-real-token-4691"
project four "https://dan:$TOKEN@github.com/o/four.git"
project five "https://dan:$TOKEN@example.com/o/five.git"
list_block '- `~/one`
- `~/four`
- `~/five`'
listing o/four "$(pr 41 4)"
: > "$NOTES"
out="$(run old-prs)"; rc=$?
said="$(run stuck)"
check "origin: exits 1, since one project could not be counted" test "$rc" -eq 1
check "origin: one that is not a GitHub repository is said" grep -qF "five has an origin that could not be read as a GitHub repository" "$MARK"
check "origin: a GitHub origin holding a credential is still counted, as its repository" grep -qxF "o/four${T}1${T}4" "$LIST"
check "origin: the run says the failure" has "$out" "could not be read as a GitHub repository"
check "origin: the credential is in nothing the run prints" lacks "$out" "$TOKEN"
check "origin: stuck says the failure in every session" has "$said" "could not be read as a GitHub repository"
check "origin: and the credential is not in it" lacks "$said" "$TOKEN"
check "origin: Dan is notified" test -s "$NOTES"
check "origin: and the credential is not in the notification" lacks "$(cat "$NOTES")" "$TOKEN"
check "origin: nor in any file the job keeps, its record and marker included" test -z "$(grep -rlF -- "$TOKEN" "$DIR")"
list_block '- `~/one`
- `~/two`'
listing o/four
out="$(run old-prs)"

# ==== 7. a missed run is noticed ====
rec "$(( NOW - 3 * 86400 ))" passed 10 2 0 -
out="$(run stuck)"
check "missed: a last run three days old is overdue" has "$out" "old-prs-overdue	"
rec "$(( NOW - 3600 ))" passed 10 2 0 -
out="$(run stuck)"
check "missed: an hour old is not" lacks "$out" "old-prs-overdue"
rm -f "$REC"
python3 -c 'import os,sys; t=float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$AGENTS/$LABEL.plist" "$(( NOW - 3 * 86400 ))"
out="$(run stuck)"
check "missed: installed three days ago and never run is overdue" has "$out" "old-prs-overdue	"
printf 'garbage\n' > "$REC"
out="$(run stuck)"
check "missed: an unreadable record is said, not read as fine" has "$out" "old-prs-unreadable	"

check "the real launch agents on this Mac were not touched" test "$REAL_BEFORE" = "$(real_agents)"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
