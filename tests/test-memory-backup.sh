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
found=$(grep -rl FAKEKEY "$src" 2>/dev/null)
if [ -z "$found" ]; then echo '[]' > "$report"; exit 0; fi
{ printf '['; sep=""; while IFS= read -r f; do printf '%s{"File": "%s", "RuleID": "fake"}' "$sep" "$f"; sep=","; done <<< "$found"; printf ']\n'; } > "$report"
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

# --- no scanner means nothing is pushed ---
printf 'unscanned\n' > "$H/.claude/projects/-proj-a/memory/unscanned.md"
HOME="$H" CLAUDE_HOME="$H/.claude" MEMORY_BACKUP_SCANNER="$WORK/no-such-scanner" bash "$TOOL" backup >/dev/null 2>&1; rc=$?
check "no scanner: the pass fails" [ "$rc" -ne 0 ]
check "no scanner: the unscanned note is not pushed" lacks "$(remote_files)" "unscanned.md"
out="$(mb stuck-records 2>&1)"
check "no scanner: stuck says the backup failed ($out)" has "$out" "memory-backup-failed"
mb backup >/dev/null 2>&1
check "no scanner: the next pass with a scanner pushes the note" has "$(remote_files)" "unscanned.md"

# --- a failed push is said ---
git --git-dir="$H/.claude-memory-backup" remote set-url origin "$WORK/missing.git"
printf 'after the remote moved\n' > "$H/.claude/projects/-proj-a/memory/moved.md"
mb backup >/dev/null 2>&1; rc=$?
check "push: a push that fails makes the pass fail" [ "$rc" -ne 0 ]
out="$(mb stuck-records 2>&1)"
check "push: stuck says the backup failed ($out)" has "$out" "memory-backup-failed"
git --git-dir="$H/.claude-memory-backup" remote set-url origin "$REMOTE"
mb backup >/dev/null 2>&1; rc=$?
check "push: the next pass pushes the commit the failed one made" has "$(remote_files)" "moved.md"
check "push: and stuck is silent again" [ -z "$(mb stuck-records 2>&1)" ]

# --- overdue, judged against the time the Mac last woke ---
STATE="$H/.claude/state/memory-backup"
now="$(date +%s)"
printf '%s\tpassed\t-\n' "$(( now - 3 * 3600 ))" > "$STATE/last-run"
printf '%s\n' "$(( now - 3 * 3600 ))" > "$STATE/last-ok"
out="$(MEMORY_BACKUP_NOW="$now" MEMORY_BACKUP_WAKETIME="$(( now - 5 * 3600 ))" mb stuck-records 2>&1)"
check "overdue: no backup in 3 hours on a Mac awake for 5 says so ($out)" has "$out" "memory-backup-overdue"
out="$(MEMORY_BACKUP_NOW="$now" MEMORY_BACKUP_WAKETIME="$(( now - 120 ))" mb stuck-records 2>&1)"
check "overdue: a Mac that woke 2 minutes ago is given time to run ($out)" lacks "$out" "memory-backup-overdue"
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
# drill is run an hour ahead.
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

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
