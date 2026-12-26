#!/usr/bin/env bash
# tools/memory-backup.sh: the backup of each Mac's memory notes (~/.claude/projects/*/memory) to a
# private repository of its own, the restore that brings them back on a new Mac, the weekly drill
# that proves the backup holds every note, and the records `claude-sync stuck` prints when there is
# something to look into.
#
# Everything runs against a planted home inside WORK: the private repository is a bare repository on
# disk, and the secrets scanner is a stand in that flags any file holding FAKEKEY, so the suite
# needs no network and no gitleaks. Ages are written into the records, never waited for.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$HERE/../tools/memory-backup.sh"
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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/memory-backup.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
case "$WORK" in /*) ;; *) echo "FAIL: WORK is not an absolute path. Refusing to run."; exit 1 ;; esac

export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export GIT_CONFIG_GLOBAL="$WORK/gitconfig"; : > "$GIT_CONFIG_GLOBAL"

# The stand in scanner takes gitleaks' own arguments for a folder scan and reports, as gitleaks does,
# a JSON list of findings with each one's File.
SCAN="$WORK/fake-gitleaks"
cat > "$SCAN" <<'STUB'
#!/bin/bash
[ "$1" = dir ] || { echo "fake gitleaks: expected the dir subcommand, got $1" >&2; exit 2; }
src="$2"; shift 2; report=""
while [ $# -gt 0 ]; do case "$1" in --report-path) report="$2"; shift 2 ;; *) shift ;; esac; done
[ -n "$report" ] || { echo "fake gitleaks: no --report-path" >&2; exit 2; }
found=$(grep -rn FAKEKEY "$src" 2>/dev/null)
if [ -z "$found" ]; then echo '[]' > "$report"; exit 0; fi
{ printf '['; sep=""; while IFS= read -r hit; do f="${hit%%:*}"; rest="${hit#*:}"; printf '%s{"File": "%s", "RuleID": "fake", "StartLine": %s, "Secret": "FAKEKEY"}' "$sep" "$f" "${rest%%:*}"; sep=","; done <<< "$found"; printf ']\n'; } > "$report"
exit 1
STUB
chmod +x "$SCAN"

plant_home(){   # $1 = home
  local h="$1"
  mkdir -p "$h/.claude/projects/-proj-a/memory" "$h/.claude/projects/-proj-b/memory/sub"
  printf '# index\n' > "$h/.claude/projects/-proj-a/memory/MEMORY.md"
  printf 'first note\n' > "$h/.claude/projects/-proj-a/memory/note.md"
  printf 'b note\n' > "$h/.claude/projects/-proj-b/memory/x.md"
  printf 'nested\n' > "$h/.claude/projects/-proj-b/memory/sub/deep.md"
  printf '{"a transcript": "with customer data"}\n' > "$h/.claude/projects/-proj-a/session.jsonl"
}

H="$WORK/home"; plant_home "$H"
REMOTE="$WORK/remote.git"; git init -q --bare -b main "$REMOTE"
mb(){ HOME="$H" CLAUDE_HOME="$H/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
remote_files(){ git --git-dir="$REMOTE" ls-tree -r --name-only main 2>/dev/null; }

# --- setup and the first pass ---
out="$(mb setup "$REMOTE" 2>&1)"; rc=$?
check "setup: exits 0 on a clean first backup ($out)" [ "$rc" -eq 0 ]
files="$(remote_files)"
same_list(){ [ "$(sort <<< "$1")" = "$(printf '%s\n' -proj-a/memory/MEMORY.md -proj-a/memory/note.md -proj-b/memory/sub/deep.md -proj-b/memory/x.md | sort)" ]; }
check "setup: the first pass pushes every memory note, nested ones included" same_list "$files"
check "setup: a transcript beside the memory folder is never backed up" lacks "$files" "session.jsonl"

out="$(mb stuck-records 2>&1)"
check "stuck: a healthy backup prints nothing ($out)" [ -z "$out" ]

# --- a change and a deletion ---
printf 'second version\n' > "$H/.claude/projects/-proj-a/memory/note.md"
rm "$H/.claude/projects/-proj-b/memory/x.md"
mb backup >/dev/null 2>&1; rc=$?
check "backup: exits 0 on a change and a deletion" [ "$rc" -eq 0 ]
check "backup: pushes the changed note" [ "$(git --git-dir="$REMOTE" show main:-proj-a/memory/note.md 2>/dev/null)" = "second version" ]
check "backup: a deleted note leaves the newest backup" lacks "$(remote_files)" "-proj-b/memory/x.md"
old="$(git --git-dir="$REMOTE" log --format=%H -1 --diff-filter=D -- -proj-b/memory/x.md 2>/dev/null)"
check "backup: a deleted note is still in the history, one commit before its deletion" [ "$(git --git-dir="$REMOTE" show "$old^:-proj-b/memory/x.md" 2>/dev/null)" = "b note" ]

n_before="$(git --git-dir="$REMOTE" rev-list --count main)"
mb backup >/dev/null 2>&1; rc=$?
check "backup: a pass with nothing changed exits 0" [ "$rc" -eq 0 ]
check "backup: a pass with nothing changed pushes no commit" [ "$(git --git-dir="$REMOTE" rev-list --count main)" = "$n_before" ]

# --- a note holding a key is held back, and every other note still goes ---
printf 'token FAKEKEY here\n' > "$H/.claude/projects/-proj-a/memory/leaky.md"
printf 'innocent\n' > "$H/.claude/projects/-proj-b/memory/clean.md"
mb backup >/dev/null 2>&1; rc=$?
check "key: a pass that held a note back exits non zero" [ "$rc" -ne 0 ]
files="$(remote_files)"
check "key: the note holding a key never reaches the repository" lacks "$files" "leaky.md"
check "key: the other new note is still backed up" has "$files" "-proj-b/memory/clean.md"
out="$(mb stuck-records 2>&1)"
check "key: stuck names the held note ($out)" has "$out" "-proj-a/memory/leaky.md"
check "key: stuck uses the key held kind" has "$out" "memory-backup-key-held"
check "key: stuck never prints the key itself" lacks "$out" "FAKEKEY"
rm "$H/.claude/projects/-proj-a/memory/leaky.md"
mb backup >/dev/null 2>&1
check "key: once the note is gone, stuck is silent again" [ -z "$(mb stuck-records 2>&1)" ]

# --- a note whose type changes is scanned like any other change ---
ln -s note.md "$H/.claude/projects/-proj-a/memory/linked.md"
mb backup >/dev/null 2>&1
mode(){ git --git-dir="$REMOTE" ls-tree main -- "$1" | cut -c1-6; }
check "type change: a note that is a link is backed up as a link (control)" [ "$(mode -proj-a/memory/linked.md)" = "120000" ]
rm "$H/.claude/projects/-proj-a/memory/linked.md"
printf 'now FAKEKEY\n' > "$H/.claude/projects/-proj-a/memory/linked.md"
mb backup >/dev/null 2>&1
check "type change: a link that becomes a note holding a key never reaches the repository" [ "$(mode -proj-a/memory/linked.md)" = "120000" ]
check "type change: and is named as held" has "$(mb stuck-records 2>&1)" "-proj-a/memory/linked.md"
rm "$H/.claude/projects/-proj-a/memory/linked.md"
mb backup >/dev/null 2>&1

# --- no scanner means nothing is pushed, and three failed passes in a row are said ---
printf 'unscanned\n' > "$H/.claude/projects/-proj-a/memory/unscanned.md"
noscan(){ HOME="$H" CLAUDE_HOME="$H/.claude" MEMORY_BACKUP_SCANNER="$WORK/no-such-scanner" bash "$TOOL" backup >/dev/null 2>&1; }
noscan; rc=$?
check "no scanner: the pass fails" [ "$rc" -ne 0 ]
check "no scanner: the unscanned note is not pushed" lacks "$(remote_files)" "unscanned.md"
out="$(mb stuck-records 2>&1)"
check "no scanner: one failed pass is not said yet, since the next one in 5 minutes may pass ($out)" lacks "$out" "memory-backup-failed"
noscan; noscan
out="$(mb stuck-records 2>&1)"
check "no scanner: three failed passes in a row are said ($out)" has "$out" "memory-backup-failed"
check "no scanner: with how many failed in a row" has "$out" "memory-backup-failed	3	"
check "no scanner: and why" has "$out" "no secrets scanner"
mb backup >/dev/null 2>&1
check "no scanner: the next pass with a scanner pushes the note" has "$(remote_files)" "unscanned.md"
check "no scanner: and a passing pass clears the count" [ -z "$(mb stuck-records 2>&1)" ]

# --- a failed push is said ---
git --git-dir="$H/.claude-memory-backup" remote set-url origin "$WORK/missing.git"
printf 'after the remote moved\n' > "$H/.claude/projects/-proj-a/memory/moved.md"
mb backup >/dev/null 2>&1; rc=$?
check "push: a push that fails makes the pass fail" [ "$rc" -ne 0 ]
check "push: one failed push, such as on a wake before the network is up, is not said" lacks "$(mb stuck-records 2>&1)" "memory-backup-failed"
mb backup >/dev/null 2>&1; mb backup >/dev/null 2>&1
out="$(mb stuck-records 2>&1)"
check "push: three failed pushes in a row are said ($out)" has "$out" "memory-backup-failed"
git --git-dir="$H/.claude-memory-backup" remote set-url origin "$REMOTE"
mb backup >/dev/null 2>&1; rc=$?
check "push: the next pass pushes the commit the failed one made" has "$(remote_files)" "moved.md"
check "push: and stuck is silent again" [ -z "$(mb stuck-records 2>&1)" ]

# --- overdue, judged against the time the Mac last woke ---
STATE="$H/.claude/state/memory-backup"
now="$(date +%s)"
printf '%s\tpassed\t-\n' "$(( now - 3 * 3600 ))" > "$STATE/last-run"
printf '%s\n' "$(( now - 3 * 3600 ))" > "$STATE/last-ok"
out="$(MEMORY_BACKUP_NOW="$now" MEMORY_BACKUP_WAKETIME="$(( now - 5 * 3600 ))" MEMORY_BACKUP_BOOTTIME="$(( now - 9 * 3600 ))" mb stuck-records 2>&1)"
check "overdue: no backup in 3 hours on a Mac awake for 5 says so ($out)" has "$out" "memory-backup-overdue"
out="$(MEMORY_BACKUP_NOW="$now" MEMORY_BACKUP_WAKETIME="$(( now - 120 ))" MEMORY_BACKUP_BOOTTIME="$(( now - 9 * 3600 ))" mb stuck-records 2>&1)"
check "overdue: a Mac that woke 2 minutes ago is given time to run ($out)" lacks "$out" "memory-backup-overdue"
out="$(MEMORY_BACKUP_NOW="$now" MEMORY_BACKUP_WAKETIME=0 MEMORY_BACKUP_BOOTTIME="$(( now - 120 ))" mb stuck-records 2>&1)"
check "overdue: a Mac started 2 minutes ago that has never slept is given time to run ($out)" lacks "$out" "memory-backup-overdue"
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
for apart in "the same as the system's:0" "a year ahead:31536000" "a day behind:-86400"; do
  words="${apart%%:*}"; ahead="${apart##*:}"; system=$(( now - ahead ))
  out="$(PATH="$WORK/sysctl-says:$PATH" OS_CLOCK_NOW="$system" STAND_IN_WOKE="$(( system - 120 ))" STAND_IN_BOOTED="$(( system - 9 * 3600 ))" \
    MEMORY_BACKUP_NOW="$now" mb stuck-records 2>&1)"
  check "overdue, wall clock $words: a Mac sysctl says woke 2 minutes ago is given time to run ($out)" lacks "$out" "memory-backup-overdue"
  out="$(PATH="$WORK/sysctl-says:$PATH" OS_CLOCK_NOW="$system" STAND_IN_WOKE="$(( system - 5 * 3600 ))" STAND_IN_BOOTED="$(( system - 9 * 3600 ))" \
    MEMORY_BACKUP_NOW="$now" mb stuck-records 2>&1)"
  check "overdue, wall clock $words: no backup in 3 hours on a Mac sysctl says has been awake for 5 says so ($out)" has "$out" "memory-backup-overdue"
done
out="$(PATH="$WORK/sysctl-says:$PATH" OS_CLOCK_NOW="no clock" STAND_IN_WOKE="$(( now - 120 ))" STAND_IN_BOOTED="$(( now - 9 * 3600 ))" \
  MEMORY_BACKUP_NOW="$now" mb stuck-records 2>&1)"
check "overdue, a system clock that cannot be read: the wake 2 minutes ago cannot be placed, so no time is given and the overdue backup is said ($out)" has "$out" "memory-backup-overdue"
check "overdue, a system clock that cannot be read: nothing else is written, no error of the shell's among it ($out)" lacks "$out" "os-clock.sh"
printf '%s\tfailed\tthe push to the private repository failed: no route\t1\t%s\n' "$(( now - 3 * 3600 ))" "$(( now - 3 * 3600 ))" > "$STATE/last-run"
out="$(MEMORY_BACKUP_NOW="$now" MEMORY_BACKUP_WAKETIME=0 MEMORY_BACKUP_BOOTTIME="$(( now - 9 * 3600 ))" mb stuck-records 2>&1)"
check "overdue: gives what the last pass said ($out)" has "$out" "no route"
check "overdue: and points at no log the tool never writes" lacks "$out" ".claude-sync.log"
printf '%s\tfailed\tbefore the Mac slept\t2\t%s\n' "$(( $(date +%s) - 7200 ))" "$(( $(date +%s) - 7500 ))" > "$STATE/last-run"
printf 'after the sleep\n' > "$H/.claude/projects/-proj-a/memory/aftersleep.md"
noscan
check "count: the pass after the sleep failed (control)" [ "$(cut -f2 "$STATE/last-run")" = "failed" ]
check "count: a failure 2 hours after the last one starts a new count, since the Mac slept between" [ "$(cut -f4 "$STATE/last-run")" = "1" ]
mb backup >/dev/null 2>&1

# --- not set up ---
H2="$WORK/home2"; plant_home "$H2"
out="$(HOME="$H2" CLAUDE_HOME="$H2/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" stuck-records 2>&1)"
check "not set up: stuck says how to set it up ($out)" has "$out" "memory-backup-not-set-up"
HOME="$H2" CLAUDE_HOME="$H2/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" backup >/dev/null 2>&1; rc=$?
check "not set up: a scheduled pass exits 0 and leaves the saying to stuck" [ "$rc" -eq 0 ]

# --- a pass already running ---
mkdir -p "$STATE/lock"; printf '%s\n' "$$" > "$STATE/lock/pid"
printf 'during lock\n' > "$H/.claude/projects/-proj-a/memory/locked.md"
mb backup >/dev/null 2>&1; rc=$?
check "lock: a second pass while one runs exits 0" [ "$rc" -eq 0 ]
check "lock: and pushes nothing" lacks "$(remote_files)" "locked.md"
printf '999999\n' > "$STATE/lock/pid"
mb backup >/dev/null 2>&1
check "lock: a lock left by a process that has ended is taken over" has "$(remote_files)" "locked.md"

# --- restore on a new Mac ---
H3="$WORK/home3"; mkdir -p "$H3/.claude/projects/-proj-a/memory"
printf 'newer local copy\n' > "$H3/.claude/projects/-proj-a/memory/note.md"
out="$(HOME="$H3" CLAUDE_HOME="$H3/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" restore "$REMOTE" 2>&1)"; rc=$?
check "restore: exits 0 ($out)" [ "$rc" -eq 0 ]
check "restore: brings back a missing note" [ "$(cat "$H3/.claude/projects/-proj-b/memory/sub/deep.md" 2>/dev/null)" = "nested" ]
check "restore: never overwrites a note already on disk" [ "$(cat "$H3/.claude/projects/-proj-a/memory/note.md")" = "newer local copy" ]
check "restore: names the note it left alone" has "$out" "-proj-a/memory/note.md"
check "restore: leaves this Mac set up to back up" [ -d "$H3/.claude-memory-backup" ]

# --- the weekly drill ---
# The drill skips notes changed in the last 15 minutes, and every note here was just written, so the
# drill is run an hour ahead. Both times are settings, not measured.
LATER="$(( $(date +%s) + 3600 ))"
out="$(MEMORY_BACKUP_NOW="$LATER" mb drill 2>&1)"; rc=$?
check "drill: compares notes changed long enough ago (control: a skip of every note would pass too)" has "$out" "Drill passed"
check "drill: passes when the repository holds every note ($out)" [ "$rc" -eq 0 ]
check "drill: a passing drill leaves stuck silent" [ -z "$(mb stuck-records 2>&1)" ]
OTHER="$WORK/other"; git clone -q "$REMOTE" "$OTHER"
git -C "$OTHER" rm -q -- -proj-b/memory/clean.md && git -C "$OTHER" commit -q -m "lose a note" && git --git-dir="$REMOTE" fetch -q "$OTHER" +HEAD:main
out="$(MEMORY_BACKUP_NOW="$LATER" mb drill 2>&1)"; rc=$?
check "drill: fails when the repository lost a note this Mac still has" [ "$rc" -ne 0 ]
out="$(mb drill 2>&1)"; rc=$?
check "drill: a note changed in the last 15 minutes is not judged yet" [ "$rc" -eq 0 ]
MEMORY_BACKUP_NOW="$LATER" mb drill >/dev/null 2>&1
out="$(mb stuck-records 2>&1)"
check "drill: stuck says the drill failed ($out)" has "$out" "memory-drill-failed"
check "drill: and names the missing note" has "$out" "-proj-b/memory/clean.md"

# --- a drill that cannot reach the repository is tried again, not called a failure ---
git --git-dir="$H/.claude-memory-backup" remote set-url origin "$WORK/missing.git"
MEMORY_BACKUP_NOW="$LATER" mb drill >/dev/null 2>&1; rc=$?
check "drill unreachable: exits non zero" [ "$rc" -ne 0 ]
out="$(MEMORY_BACKUP_NOW="$LATER" mb stuck-records 2>&1)"
check "drill unreachable: keeps an earlier failed drill on record until one passes ($out)" has "$out" "memory-drill-failed"
printf '%s\tpassed\t-\n' "$LATER" > "$STATE/drill"
MEMORY_BACKUP_NOW="$LATER" mb drill >/dev/null 2>&1
out="$(MEMORY_BACKUP_NOW="$LATER" mb stuck-records 2>&1)"
check "drill unreachable: is not said as a failed drill ($out)" lacks "$out" "memory-drill-failed"
check "drill unreachable: and not as overdue while the last pass is recent ($out)" lacks "$out" "memory-drill-overdue"
out="$(MEMORY_BACKUP_NOW="$(( LATER + 9 * 86400 ))" mb stuck-records 2>&1)"
check "drill unreachable: no drill passing in 9 days is said ($out)" has "$out" "memory-drill-overdue"
check "drill unreachable: with what the last try met" has "$out" "could not reach"
git --git-dir="$H/.claude-memory-backup" remote set-url origin "$REMOTE"
MEMORY_BACKUP_NOW="$LATER" mb drill-if-due >/dev/null 2>&1
check "drill due: a drill that passed under a week ago is not run again" has "$(cat "$STATE/drill")" "unreachable"
MEMORY_BACKUP_NOW="$(( LATER + 7 * 86400 ))" mb drill-if-due >/dev/null 2>&1
check "drill due: one that passed a week ago runs (here it finds the lost note)" has "$(cut -f2 "$STATE/drill")" "failed"

# --- install-autosync writes every job in the sync's own list ---
INST="$WORK/install"; mkdir -p "$INST/home/.claude" "$INST/agents"
env HOME="$INST/home" CLAUDE_HOME="$INST/home/.claude" SYNC_LAUNCHAGENTS="$INST/agents" SYNC_NO_LAUNCHCTL=1 \
  SYNC_ZSHRC="$INST/zshrc" SYNC_FSWATCH=/usr/bin/true bash "$HERE/../claude-sync" install-autosync >/dev/null 2>&1; rc=$?
check "install-autosync: exits 0 in a planted home" [ "$rc" -eq 0 ]
labels="$(grep -m1 '^agent_labels()' "$HERE/../claude-sync" | grep -o 'com\.claudesync\.[a-z-]*')"
check "install-autosync: the job list was read (control)" has "$labels" "com.claudesync.memory-drill"
missing=""; for l in $labels; do [ -f "$INST/agents/$l.plist" ] || missing="$missing $l"; done
check "install-autosync: writes every job in agent_labels (missing:$missing)" [ -z "$missing" ]
check "install-autosync: the backup job also runs when the Mac starts" grep -q RunAtLoad "$INST/agents/com.claudesync.memory-backup.plist"
check "install-autosync: the drill job runs the due check, so a missed drill is tried the next day" grep -q memory-drill-due "$INST/agents/com.claudesync.memory-drill.plist"

# --- a pass never empties the backup ---
H5="$WORK/home5"; plant_home "$H5"; REMOTE5="$WORK/remote5.git"; git init -q --bare -b main "$REMOTE5"
mb5(){ HOME="$H5" CLAUDE_HOME="$H5/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
count5(){ git --git-dir="$REMOTE5" ls-tree -r --name-only main | grep -c .; }
mb5 setup "$REMOTE5" >/dev/null 2>&1
check "empty: the planted notes were backed up (control)" [ "$(count5)" -eq 4 ]
rm -rf "$H5/.claude/projects/-proj-a/memory" "$H5/.claude/projects/-proj-b/memory"
mb5 backup >/dev/null 2>&1; rc=$?
check "empty: a pass that would remove every note fails" [ "$rc" -ne 0 ]
check "empty: and leaves every note in the repository" [ "$(count5)" -eq 4 ]
check "empty: and says why" has "$(cut -f3 "$H5/.claude/state/memory-backup/last-run")" "no memory notes left"

# --- setup against a repository that already holds notes, on a Mac with none ---
H6="$WORK/home6"; mkdir -p "$H6/.claude/projects"
mb6(){ HOME="$H6" CLAUDE_HOME="$H6/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
S6="$H6/.claude/state/memory-backup"
out="$(mb6 setup "$REMOTE5" 2>&1)"; rc=$?
check "setup over notes: exits 0 ($out)" [ "$rc" -eq 0 ]
check "setup over notes: brings the repository's notes onto this Mac" [ "$(cat "$H6/.claude/projects/-proj-b/memory/sub/deep.md" 2>/dev/null)" = "nested" ]
check "setup over notes: never pushes a tree without them" [ "$(count5)" -eq 4 ]
out="$(mb6 drill 2>&1)"
check "drill: compares nothing when every note changed in the last 15 minutes ($out)" has "$out" "nothing to compare"
check "drill: and records no pass for it" [ ! -f "$S6/drill-ok" ]
out="$(MEMORY_BACKUP_NOW="$(( $(date +%s) + 9 * 86400 ))" mb6 stuck-records 2>&1)"
check "drill: a Mac set up 9 days ago with no drill passed says so ($out)" has "$out" "memory-drill-overdue"

# --- restore on a Mac already set up, and restore during a pass ---
out="$(mb6 restore "$REMOTE" 2>&1)"; rc=$?
check "restore elsewhere: a Mac already set up refuses another repository" [ "$rc" -ne 0 ]
check "restore elsewhere: and names the one it backs up to ($out)" has "$out" "$REMOTE5"
check "restore elsewhere: and still backs up there" [ "$(git --git-dir="$H6/.claude-memory-backup" remote get-url origin)" = "$REMOTE5" ]
mkdir -p "$S6/lock"; printf '%s\n' "$$" > "$S6/lock/pid"
out="$(mb6 restore "$REMOTE5" 2>&1)"; rc=$?
check "restore during a pass: refused while a pass holds the lock" [ "$rc" -ne 0 ]
check "restore during a pass: says to try again ($out)" has "$out" "run this again"
rm -rf "$S6/lock"

# --- a lock taken a moment ago has no pid yet ---
mkdir -p "$S6/lock"
printf 'mid take\n' > "$H6/.claude/projects/-proj-a/memory/midtake.md"
mb6 backup >/dev/null 2>&1
check "lock: one taken a moment ago with no pid yet is not taken over" lacks "$(git --git-dir="$REMOTE5" ls-tree -r --name-only main)" "midtake.md"
touch -t 202001010000 "$S6/lock"
mb6 backup >/dev/null 2>&1
check "lock: one with no pid that is a minute old is taken over" has "$(git --git-dir="$REMOTE5" ls-tree -r --name-only main)" "midtake.md"

# --- a restore that fails partway leaves this Mac not set up ---
H7="$WORK/home7"; mkdir -p "$H7/.claude/projects/-proj-b/memory"
mb7(){ HOME="$H7" CLAUDE_HOME="$H7/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
chmod 555 "$H7/.claude/projects/-proj-b/memory"
out="$(mb7 restore "$REMOTE5" 2>&1)"; rc=$?
check "partial restore: a restore that cannot write every note fails ($out)" [ "$rc" -ne 0 ]
check "partial restore: it wrote the notes it could (control: the failure came partway)" [ -f "$H7/.claude/projects/-proj-a/memory/note.md" ]
check "partial restore: and leaves this Mac not set up, so no pass can push a backup missing notes" [ ! -e "$H7/.claude-memory-backup" ]
n5="$(count5)"
mb7 backup >/dev/null 2>&1
check "partial restore: a pass afterwards changes nothing in the repository" [ "$(count5)" -eq "$n5" ]
chmod 755 "$H7/.claude/projects/-proj-b/memory"
out="$(mb7 restore "$REMOTE5" 2>&1)"; rc=$?
check "partial restore: run again once the folder can be written, it exits 0 ($out)" [ "$rc" -eq 0 ]
check "partial restore: and brings the rest back" [ "$(cat "$H7/.claude/projects/-proj-b/memory/sub/deep.md" 2>/dev/null)" = "nested" ]

# --- the drill on a Mac with no notes, and on one whose folder it cannot read ---
out="$(mb5 drill 2>&1)"
check "drill: a Mac with no notes whose repository holds some records no pass ($out)" [ ! -f "$H5/.claude/state/memory-backup/drill-ok" ]
check "drill: and says what the repository holds" has "$out" "no memory notes but the repository holds"
H8="$WORK/home8"; mkdir -p "$H8/.claude/projects"; REMOTE8="$WORK/remote8.git"; git init -q --bare -b main "$REMOTE8"
mb8(){ HOME="$H8" CLAUDE_HOME="$H8/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
mb8 setup "$REMOTE8" >/dev/null 2>&1
out="$(mb8 drill 2>&1)"; rc=$?
check "drill: a Mac with no notes and an empty repository passes, with nothing to lose ($out)" [ "$rc" -eq 0 ]
check "drill: and records the pass" [ -f "$H8/.claude/state/memory-backup/drill-ok" ]
chmod 000 "$H6/.claude/projects"
out="$(mb6 drill 2>&1)"; rc=$?
chmod 755 "$H6/.claude/projects"
check "drill: a projects folder it cannot read fails the drill ($out)" [ "$rc" -ne 0 ]
check "drill: and is recorded as failed" [ "$(cut -f2 "$S6/drill")" = "failed" ]

# --- the drill reads the memory folders and nothing else under projects ---
later=$(( $(date +%s) + 3600 ))
mkdir -p "$H6/.claude/projects/-proj-a/locked-session"; chmod 000 "$H6/.claude/projects/-proj-a/locked-session"
out="$(MEMORY_BACKUP_NOW="$later" mb6 drill 2>&1)"; rc=$?
chmod 755 "$H6/.claude/projects/-proj-a/locked-session"
check "drill: a folder it cannot read outside every memory folder does not fail it ($out)" [ "$rc" -eq 0 ]
check "drill: and it compared notes (control: it really looked)" has "$out" "Drill passed"
chmod 000 "$H6/.claude/projects/-proj-a/memory"
out="$(MEMORY_BACKUP_NOW="$later" mb6 drill 2>&1)"; rc=$?
chmod 755 "$H6/.claude/projects/-proj-a/memory"
check "drill: a memory folder it cannot read fails it ($out)" [ "$rc" -ne 0 ]
check "drill: and says it could not read the memory folders" has "$out" "could not read every memory folder"

# --- a folder that is not a backup already where the backup goes ---
H9="$WORK/home9"; mkdir -p "$H9/.claude/projects" "$H9/.claude-memory-backup"
printf 'not a repository\n' > "$H9/.claude-memory-backup/own-file"
mb9(){ HOME="$H9" CLAUDE_HOME="$H9/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
out="$(mb9 restore "$REMOTE5" 2>&1)"; rc=$?
check "restore over a folder that is not a backup: refused ($out)" [ "$rc" -ne 0 ]
check "restore over a folder that is not a backup: names the folder in the way" has "$out" "$H9/.claude-memory-backup"
check "restore over a folder that is not a backup: leaves it as it was" [ "$(ls -A "$H9/.claude-memory-backup")" = "own-file" ]
check "restore over a folder that is not a backup: writes no notes, since nothing would back them up" [ ! -e "$H9/.claude/projects/-proj-a" ]
out="$(mb9 setup "$REMOTE8" 2>&1)"; rc=$?
check "setup over a folder that is not a backup: refused ($out)" [ "$rc" -ne 0 ]
check "setup over a folder that is not a backup: leaves it as it was" [ "$(ls -A "$H9/.claude-memory-backup")" = "own-file" ]

# --- a restore killed partway leaves its temporary clone, and the next one clears it ---
H10="$WORK/home10"; mkdir -p "$H10/.claude/projects" "$H10/.claude-memory-backup.partial.99999/objects"
mb10(){ HOME="$H10" CLAUDE_HOME="$H10/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
out="$(mb10 restore "$REMOTE5" 2>&1)"; rc=$?
check "restore after a killed one: exits 0 ($out)" [ "$rc" -eq 0 ]
check "restore after a killed one: clears the temporary clone it left" [ ! -e "$H10/.claude-memory-backup.partial.99999" ]

# --- setup against a repository it cannot reach ---
H11="$WORK/home11"; plant_home "$H11"
mb11(){ HOME="$H11" CLAUDE_HOME="$H11/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
out="$(mb11 setup "$WORK/no-such-repository.git" 2>&1)"; rc=$?
check "setup, unreachable repository: refused ($out)" [ "$rc" -ne 0 ]
check "setup, unreachable repository: says it could not reach it" has "$out" "could not reach"
check "setup, unreachable repository: sets nothing up, so no pass starts a second history" [ ! -e "$H11/.claude-memory-backup" ]

# --- a Mac whose git has no name or email, as under a launch agent with no config ---
# useConfigOnly stands in for a Mac whose host name gives git no email to guess, where it refuses.
H12="$WORK/home12"; plant_home "$H12"; REMOTE12="$WORK/remote12.git"; git init -q --bare -b main "$REMOTE12"
printf '[user]\n\tuseConfigOnly = true\n' > "$WORK/gitconfig-no-identity"
out="$(env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL EMAIL= \
  GIT_CONFIG_GLOBAL="$WORK/gitconfig-no-identity" \
  HOME="$H12" CLAUDE_HOME="$H12/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" setup "$REMOTE12" 2>&1)"; rc=$?
check "no git identity: setup still backs up ($out)" [ "$rc" -eq 0 ]
check "no git identity: the notes reach the repository" has "$(git --git-dir="$REMOTE12" ls-tree -r --name-only main 2>/dev/null)" "-proj-a/memory/note.md"
mb12_env(){ HOME="$H12" CLAUDE_HOME="$H12/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }

# --- setup run again with a new repository ---
REMOTE13="$WORK/remote13.git"; git init -q --bare -b main "$REMOTE13"
out="$(mb12_env setup "$REMOTE13" 2>&1)"; rc=$?
check "new repository: setup again exits 0 ($out)" [ "$rc" -eq 0 ]
check "new repository: the notes reach it, not only the old one" has "$(git --git-dir="$REMOTE13" ls-tree -r --name-only main 2>/dev/null)" "-proj-a/memory/note.md"

# --- a note whose name has an accented letter, which git quotes in a plain listing ---
printf 'accented\n' > "$H12/.claude/projects/-proj-a/memory/caf$(printf '\303\251').md"
mb12_env backup >/dev/null 2>&1
H14="$WORK/home14"; mkdir -p "$H14/.claude/projects"
mb14(){ HOME="$H14" CLAUDE_HOME="$H14/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
out="$(mb14 restore "$REMOTE13" 2>&1)"; rc=$?
check "accented name: restore exits 0 ($out)" [ "$rc" -eq 0 ]
check "accented name: the note comes back under its own name" [ "$(cat "$H14/.claude/projects/-proj-a/memory/caf$(printf '\303\251').md" 2>/dev/null)" = "accented" ]

# --- a failure whose reason runs over several lines stays one record line ---
LOUD="$WORK/loud-scanner"
printf '#!/bin/bash\nprintf "first line\\tof the fault\\nsecond line\\n" >&2\nexit 2\n' > "$LOUD"; chmod +x "$LOUD"
printf 'loud\n' > "$H12/.claude/projects/-proj-a/memory/loud.md"
HOME="$H12" CLAUDE_HOME="$H12/.claude" MEMORY_BACKUP_SCANNER="$LOUD" bash "$TOOL" backup >/dev/null 2>&1
check "multi line reason: the run record stays one line" [ "$(wc -l < "$H12/.claude/state/memory-backup/last-run")" -eq 1 ]
check "multi line reason: and keeps its five fields" [ "$(awk -F'\t' '{ print NF }' "$H12/.claude/state/memory-backup/last-run")" -eq 5 ]
check "multi line reason: and still says what went wrong" grep -q "second line" "$H12/.claude/state/memory-backup/last-run"
mb12_env backup >/dev/null 2>&1

# --- setup on a Mac already set up, pointed somewhere new ---
out="$(mb12_env setup "$WORK/no-such-repository.git" 2>&1)"; rc=$?
check "re-point, unreachable: refused ($out)" [ "$rc" -ne 0 ]
check "re-point, unreachable: keeps backing up where it did" [ "$(git --git-dir="$H12/.claude-memory-backup" remote get-url origin)" = "$REMOTE13" ]
out="$(mb12_env setup "$REMOTE5" 2>&1)"; rc=$?
check "re-point, a repository holding another backup: refused ($out)" [ "$rc" -ne 0 ]
check "re-point, a repository holding another backup: keeps backing up where it did" [ "$(git --git-dir="$H12/.claude-memory-backup" remote get-url origin)" = "$REMOTE13" ]

# --- a key gitleaks passes, written with no word it looks for, is held back too ---
# The value is made when the suite runs, so the file holds nothing key shaped.
lone(){ python3 -I -c '
import hashlib, sys
a = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
s = "".join(a[b % len(a)] for b in hashlib.sha512(sys.argv[1].encode()).digest()[:40])
print("Q7z" + s[3:])' "$1"; }
H20="$WORK/home20"; plant_home "$H20"
REMOTE20="$WORK/remote20.git"; git init -q --bare -b main "$REMOTE20"
mb20(){ HOME="$H20" CLAUDE_HOME="$H20/.claude" MEMORY_BACKUP_SCANNER="$SCAN" bash "$TOOL" "$@"; }
mb20 setup "$REMOTE20" >/dev/null 2>&1
KEY1="$(lone one)"
printf 'Shared token generated this session: `%s`\n' "$KEY1" > "$H20/.claude/projects/-proj-a/memory/lone.md"
mb20 backup >/dev/null 2>&1; rc=$?
check "lone key: the pass holds a note back" [ "$rc" -ne 0 ]
check "lone key: the note never reaches the repository" lacks "$(git --git-dir="$REMOTE20" ls-tree -r --name-only main)" "lone.md"
check "lone key: stuck names it as held" has "$(mb20 stuck-records 2>&1)" "-proj-a/memory/lone.md"

# --- the sweep reads every note on disk, never a transcript, and never prints a value ---
KEY2="$(lone two)"
printf '{"text": "token %s"}\n' "$KEY2" > "$H20/.claude/projects/-proj-a/session.jsonl"
out="$(mb20 sweep 2>&1)"; rc=$?
check "sweep: exits 1 while a note holds a key ($out)" [ "$rc" -eq 1 ]
check "sweep: names the note, line and label" has "$out" "-proj-a/memory/lone.md:1: token"
check "sweep: never reads a transcript" lacks "$out" "session.jsonl"
check "sweep: never prints the value" lacks "$out" "$KEY1"
check "sweep: without --strip, changes nothing" has "$(cat "$H20/.claude/projects/-proj-a/memory/lone.md")" "$KEY1"
# A key gitleaks itself flags is held by the pass, so the sweep must find and strip it too, or the
# held note's remedy would be a command that leaves it held.
printf 'line one\napi token FAKEKEY here\n' > "$H20/.claude/projects/-proj-b/memory/gl.md"
printf 'token FAKEKEY in a transcript\n' > "$H20/.claude/projects/-proj-b/talk.jsonl"
out="$(mb20 sweep 2>&1)"; rc=$?
check "sweep: names a note gitleaks flags, by line and its rule ($out)" has "$out" "-proj-b/memory/gl.md:2: gitleaks fake"
check "sweep: still never reads a transcript, gitleaks included" lacks "$out" "talk.jsonl"

# --- the history already pushed holds a key from before this check: rebuild refuses until strip ---
KEY3="$(lone three)"
printf 'Hardcoded: `%s`\n' "$KEY3" > "$H20/.claude/projects/-proj-b/memory/old.md"
git --git-dir="$H20/.claude-memory-backup" --work-tree="$H20/.claude/projects" add -- -proj-b/memory/old.md
git --git-dir="$H20/.claude-memory-backup" --work-tree="$H20/.claude/projects" commit -q -m "a pass from before the check"
git --git-dir="$REMOTE20" fetch -q "$H20/.claude-memory-backup" HEAD:refs/heads/main
git --git-dir="$H20/.claude-memory-backup" update-ref refs/memory-backup/pushed HEAD
check "rebuild: the fixture's history holds the old key (control)" has "$(git --git-dir="$REMOTE20" log -p main)" "$KEY3"
before="$(git --git-dir="$REMOTE20" rev-parse main)"
out="$(mb20 rebuild 2>&1)"; rc=$?
check "rebuild: refused while a note on disk holds a key ($out)" [ "$rc" -ne 0 ]
check "rebuild: and says to strip first" has "$out" "memory-secrets-sweep --strip"
check "rebuild: and leaves the repository as it was" [ "$(git --git-dir="$REMOTE20" rev-parse main)" = "$before" ]

out="$(TZ=UTC MEMORY_BACKUP_NOW=1796770000 mb20 sweep --strip 2>&1)"; rc=$?
check "strip: exits 0 ($out)" [ "$rc" -eq 0 ]
check "strip: the value is gone from the note" lacks "$(cat "$H20/.claude/projects/-proj-a/memory/lone.md")" "$KEY1"
check "strip: a placeholder dated from the clock stands in its place" has "$(cat "$H20/.claude/projects/-proj-a/memory/lone.md")" "<secret removed 2026-12-08>"
check "strip: the transcript is untouched" has "$(cat "$H20/.claude/projects/-proj-a/session.jsonl")" "$KEY2"
check "strip: a key gitleaks flags is replaced too" [ "$(cat "$H20/.claude/projects/-proj-b/memory/gl.md")" = "$(printf 'line one\napi token <secret removed 2026-12-08> here')" ]
check "strip: and listed for rotating under its rule" has "$(cat "$H20/.claude/state/memory-backup/rotate" 2>/dev/null)" "-proj-b/memory/gl.md:2: gitleaks fake"
check "strip: a transcript gitleaks would flag is untouched" has "$(cat "$H20/.claude/projects/-proj-b/talk.jsonl")" "FAKEKEY"
check "strip: the keys to rotate are listed by note, line and label" has "$(cat "$H20/.claude/state/memory-backup/rotate" 2>/dev/null)" "-proj-b/memory/old.md:1: hardcoded"
check "strip: the list holds no value" lacks "$(cat "$H20/.claude/state/memory-backup/rotate" 2>/dev/null)" "$KEY3"
out="$(mb20 sweep 2>&1)"; rc=$?
check "strip: a sweep after it finds nothing ($out)" [ "$rc" -eq 0 ]

# --- the history is rebuilt only from where this Mac last pushed ---
OTHER="$WORK/other20"; git clone -q "$REMOTE20" "$OTHER"
printf 'another writer\n' > "$OTHER/-proj-a/memory/other.md"
git -C "$OTHER" add -A && git -C "$OTHER" commit -q -m other && git --git-dir="$REMOTE20" fetch -q "$OTHER" HEAD:refs/heads/main
moved="$(git --git-dir="$REMOTE20" rev-parse main)"
out="$(mb20 rebuild 2>&1)"; rc=$?
check "rebuild: refused when the repository moved past this Mac's last push ($out)" [ "$rc" -ne 0 ]
check "rebuild: and the repository keeps the other writer's commit" [ "$(git --git-dir="$REMOTE20" rev-parse main)" = "$moved" ]
git --git-dir="$REMOTE20" update-ref refs/heads/main "$before"

# A note the backup holds that is not on disk would be lost for good by a history it is not in.
mv "$H20/.claude/projects/-proj-b/memory/sub/deep.md" "$WORK/deep.md.aside"
out="$(mb20 rebuild 2>&1)"; rc=$?
check "rebuild: refused while a note the backup holds is missing on disk ($out)" [ "$rc" -ne 0 ]
check "rebuild: and names it" has "$out" "-proj-b/memory/sub/deep.md"
check "rebuild: and leaves the repository as it was" [ "$(git --git-dir="$REMOTE20" rev-parse main)" = "$before" ]
mv "$WORK/deep.md.aside" "$H20/.claude/projects/-proj-b/memory/sub/deep.md"

# A scanner that says it found something and names nothing is a failure, never a clean sweep.
MUTE="$WORK/mute-scanner"
printf '#!/bin/bash\nwhile [ $# -gt 0 ]; do [ "$1" = --report-path ] && echo "[]" > "$2"; shift; done\nexit 1\n' > "$MUTE"; chmod +x "$MUTE"
out="$(HOME="$H20" CLAUDE_HOME="$H20/.claude" MEMORY_BACKUP_SCANNER="$MUTE" bash "$TOOL" sweep 2>&1)"; rc=$?
check "sweep: a scanner flagging what it does not name exits 2 ($out)" [ "$rc" -eq 2 ]

out="$(mb20 rebuild 2>&1)"; rc=$?
check "rebuild: exits 0 once the notes are clean ($out)" [ "$rc" -eq 0 ]
check "rebuild: the repository's main is one commit" [ "$(git --git-dir="$REMOTE20" rev-list --count main)" -eq 1 ]
check "rebuild: no commit the repository reaches holds the old key" lacks "$(git --git-dir="$REMOTE20" log -p main)" "$KEY3"
check "rebuild: the note it was in is still backed up, stripped" has "$(git --git-dir="$REMOTE20" show main:-proj-b/memory/old.md)" "<secret removed 2026-12-08>"
check "rebuild: every note on disk is in it" has "$(git --git-dir="$REMOTE20" ls-tree -r --name-only main)" "-proj-b/memory/sub/deep.md"
check "rebuild: the local checkout keeps no object holding the old key" lacks "$(git --git-dir="$H20/.claude-memory-backup" cat-file --batch-all-objects --batch 2>/dev/null)" "$KEY3"
out="$(mb20 stuck-records 2>&1)"
check "rotate: stuck says keys wait to be rotated ($out)" has "$out" "memory-backup-rotate	3	"
check "rotate: and where the list is" has "$out" "state/memory-backup/rotate"
check "rotate: and never prints a value" lacks "$out" "$KEY3"
rm "$H20/.claude/state/memory-backup/rotate"
check "rebuild: once the list is cleared, stuck is silent" [ -z "$(mb20 stuck-records 2>&1)" ]
printf 'after the rebuild\n' > "$H20/.claude/projects/-proj-a/memory/later.md"
mb20 backup >/dev/null 2>&1; rc=$?
check "rebuild: the next pass pushes on top of it" [ "$rc" -eq 0 ] && check "rebuild: as a second commit" [ "$(git --git-dir="$REMOTE20" rev-list --count main)" -eq 2 ]
out="$(mb20 drill 2>&1)"; rc=$?
check "rebuild: a drill afterwards passes ($out)" [ "$rc" -eq 0 ]

# --- a key a strip removed is remembered, so a note written later holding it is held back ---
ST20="$H20/.claude/state/memory-backup"
perms(){ ls -l "$1" 2>/dev/null | cut -c1-10; }
check "remembered: the strip left a fingerprint file" [ -s "$ST20/removed" ]
check "remembered: one digest for each of the three values it removed" [ "$(grep -c -E '^[0-9a-f]{64}$' "$ST20/removed" 2>/dev/null)" -eq 3 ]
check "remembered: the fingerprint file holds no value" [ -z "$(grep -F -e "$KEY1" -e "$KEY3" -e FAKEKEY "$ST20/removed" 2>&1)" ]
check "remembered: the salt file holds no value" [ -z "$(grep -aF -e "$KEY1" -e "$KEY3" -e FAKEKEY "$ST20/removed.salt" 2>&1)" ]
check "remembered: the fingerprint file is mode 600 ($(perms "$ST20/removed"))" [ "$(perms "$ST20/removed")" = "-rw-------" ]
check "remembered: the salt file is mode 600 ($(perms "$ST20/removed.salt"))" [ "$(perms "$ST20/removed.salt")" = "-rw-------" ]
AGAIN="$WORK/again/-proj-a/memory"; mkdir -p "$AGAIN"
printf -- '- `%s` (a test user)\n' "$KEY1" | tee "$AGAIN/again.md" > "$H20/.claude/projects/-proj-a/memory/again.md"
out="$(python3 -I "$HERE/../tools/memory_secrets.py" scan "$WORK/again" 2>&1)"; rc=$?
check "remembered: nothing in the new note names the value, so the key check alone passes it (control) ($out)" [ "$rc" -eq 0 ]
mb20 backup >/dev/null 2>&1; rc=$?
check "remembered: the pass holds the new note back" [ "$rc" -ne 0 ]
check "remembered: the note never reaches the repository" lacks "$(git --git-dir="$REMOTE20" ls-tree -r --name-only main)" "again.md"
check "remembered: stuck names it as held" has "$(mb20 stuck-records 2>&1)" "-proj-a/memory/again.md"
out="$(mb20 sweep 2>&1)"; rc=$?
check "remembered: the sweep lists it as a copy of a removed key ($out)" has "$out" "-proj-a/memory/again.md:1: copy of a removed key"
check "remembered: and never prints the value" lacks "$out" "$KEY1"
# A fingerprint file that cannot be trusted fails the pass, rather than letting the note through.
cp "$ST20/removed" "$WORK/removed20.good"
printf 'not a digest\n' >> "$ST20/removed"
mb20 backup >/dev/null 2>&1; rc=$?
check "remembered: a malformed fingerprint file fails the pass" [ "$rc" -ne 0 ]
check "remembered: and the run record says the pass failed" has "$(cat "$ST20/last-run")" "	failed	"
check "remembered: and names the fingerprint file" has "$(cat "$ST20/last-run")" "$ST20/removed"
check "remembered: and nothing new reaches the repository" lacks "$(git --git-dir="$REMOTE20" ls-tree -r --name-only main)" "again.md"
cp "$WORK/removed20.good" "$ST20/removed"
out="$(TZ=UTC MEMORY_BACKUP_NOW=1796770000 mb20 sweep --strip 2>&1)"; rc=$?
check "remembered: the strip takes it out again ($out)" [ "$rc" -eq 0 ]
check "remembered: leaving the placeholder" [ "$(cat "$H20/.claude/projects/-proj-a/memory/again.md")" = '- `<secret removed 2026-12-08>` (a test user)' ]
check "remembered: without remembering the same value twice" [ "$(grep -c . "$ST20/removed")" -eq 3 ]
mb20 backup >/dev/null 2>&1; rc=$?
check "remembered: and the next pass backs the note up" [ "$rc" -eq 0 ] && check "remembered: stripped" has "$(git --git-dir="$REMOTE20" show main:-proj-a/memory/again.md 2>/dev/null)" "<secret removed 2026-12-08>"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
