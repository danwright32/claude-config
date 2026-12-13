#!/usr/bin/env bash
# claude-sync's nightly list of issues held only by a lapsed claim (claude-config#4598): the launch
# agent that asks the claim script about every repository sleep mode works in, once a night, and
# keeps the answer in ~/.claude/state/lapsed-claims for the morning report, so the report spends no
# GitHub time. An empty answer writes an empty list; a read that fails writes a failure marker, never
# a list that reads as whole; a missed or failed run is said by `claude-sync stuck`.
#
# Everything runs as a planted Mac: HOME is a throwaway inside WORK, CLAUDE_HOME its own ~/.claude
# holding a stand in for the claim script that answers from fixture files (the claim script's own
# reading is tested in payload/skills/orchestrate/test-claim-issue.sh), and launchctl a stub that
# keeps its own table. Ages are written into the records, never waited for.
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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/lapsed-claims.XXXXXX")"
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

FAKEHOME="$WORK/mac"; OWN="$FAKEHOME/.claude"; AGENTS="$FAKEHOME/Library/LaunchAgents"
mkdir -p "$OWN/state/sessions" "$OWN/skills/orchestrate" "$OWN/mods" "$AGENTS"
# The stand in for the claim script: `lapsed <repo>` prints $WORK/claims/<owner_repo> when it exists,
# and fails as the real one does when <owner_repo>.fail exists. Every call is logged.
CLAIMS="$WORK/claims"; mkdir -p "$CLAIMS"
cat > "$OWN/skills/orchestrate/claim-issue.sh" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$WORK/calls"
[ "\$1" = lapsed ] || exit 9
f="$CLAIMS/\$(printf '%s' "\$2" | tr / _)"
if [ -e "\$f.fail" ]; then echo "CANNOT READ: the search for claimed issues in \$2 failed: HTTP 502"; echo "TRACE LINE after the reason"; exit 3; fi
[ -f "\$f" ] && cat "\$f"
exit 0
STUB
REPOS="$OWN/mods/sleep-repos.local.json"
printf '%s\n' '{"mergeOnly":[{"repo":"o/merge-only"}],"mayDeploy":["o/deploys","o/merge-only"]}' > "$REPOS"

# The synced clone claude-sync expects; this job never sends or receives, so it needs no remote.
CLONE="$WORK/clone"; git init -q -b main "$CLONE"
printf 'seed\n' > "$CLONE/README"; git -C "$CLONE" add README
git -C "$CLONE" commit -q -m seed
: > "$LOADED"

run(){   # $1 = command, then its arguments
  local cmd="$1"; shift
  env -u SYNC_LAUNCHAGENTS -u SYNC_NO_LAUNCHCTL -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_HOLD_FILE \
    -u SYNC_WATCH_PID_FILE -u SYNC_LOG_FILE -u SYNC_RETIRED_FILE -u SYNC_NO_HOOK_TESTS -u HOOK_TESTS_RUNNING \
    -u HOOK_TESTS_ROOT -u HOOK_TESTS_SLOT -u HOOK_TESTS_DEADLINE -u CI \
    HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$OWN" SYNC_REPO="$CLONE" SYNC_FSWATCH="$FSWATCH" \
    SYNC_NO_NOTIFY=1 SYNC_POLL_INTERVAL=0.1 \
    bash "$SCRIPT" "$cmd" "$@" 2>&1
}
DIR="$OWN/state/lapsed-claims"
REC="$DIR/last-run"; LIST="$DIR/list.tsv"; MARK="$DIR/failed"
rec(){ mkdir -p "$DIR"; printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" > "$REC"; }
NOW="$(date +%s)"
LABEL="com.claudesync.lapsed-claims"
T="$(printf '\t')"

# ==== 1. install-autosync writes the nightly agent beside the others ====
out="$(run status)"
check "not installed: status says so and names the installer" has "$out" "nightly list of lapsed claims: not installed"
out="$(run install-autosync)"
check "install-autosync: writes the agent" test -f "$AGENTS/$LABEL.plist"
check "install-autosync: the agent runs lapsed-claims" grep -q '<string>lapsed-claims</string>' "$AGENTS/$LABEL.plist"
check "install-autosync: once a night, at 3:00" grep -q '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>0</integer>' "$AGENTS/$LABEL.plist"
check "install-autosync: loads it" grep -qxF "$LABEL" "$LOADED"
check "install-autosync: says it installed it" has "$out" "Installed the nightly list of lapsed claims"
out="$(run status)"
check "installed, never run: status says so" has "$out" "nightly list of lapsed claims: installed (once a night), and has not finished a run yet"

# ==== 2. a missing agent where the sync agents are installed is said by stuck ====
rm -f "$AGENTS/$LABEL.plist"
out="$(run stuck)"
check "stuck: a Mac with the sync agents but no lapsed claims agent is told" has "$out" "lapsed-claims-not-installed	"
out="$(run install-autosync)"

# ==== 3. a run with issues to list: one row each, the repository first ====
printf 'LAPSED\t4036\tsleep/4036\t1795101939\ta session on the personal MacBook claimed it.\nLAPSED\t4280\tfix/4280-two-days\t1794932739\tanother sentence.\n' > "$CLAIMS/o_deploys"
: > "$WORK/calls"
out="$(run lapsed-claims)"; rc=$?
check "rows: exits 0" test "$rc" -eq 0
check "rows: asks the claim script about each repository once, duplicates dropped" test "$(cut -d' ' -f1-2 "$WORK/calls" | sort | tr '\n' '|')" = "lapsed o/deploys|lapsed o/merge-only|"
check "rows: writes one row per issue" test "$(wc -l < "$LIST" | tr -d ' ')" = 2
check "rows: each row is repo, issue, branch, lapsed at, sentence" grep -qxF "o/deploys${T}4036${T}sleep/4036${T}1795101939${T}a session on the personal MacBook claimed it." "$LIST"
check "rows: the second issue too" grep -qF "o/deploys${T}4280${T}fix/4280-two-days${T}1794932739${T}" "$LIST"
check "rows: no failure marker" test ! -e "$MARK"
check "rows: records passed over two repositories" grep -q "${T}passed${T}[0-9]*${T}2${T}" "$REC"
out="$(run stuck)"
check "rows: stuck says nothing about the job" lacks "$out" "lapsed-claims"
out="$(run status)"
check "rows: status says when it last ran and that it read everything" has "$out" "nightly list of lapsed claims: installed, last ran"
check "rows: status says it read them all" has "$out" "over 2 repositories"

# ==== 4. nothing lapsed: an empty list, no marker ====
rm -f "$CLAIMS/o_deploys"
out="$(run lapsed-claims)"; rc=$?
check "empty: exits 0" test "$rc" -eq 0
check "empty: the list exists" test -f "$LIST"
check "empty: and is empty" test ! -s "$LIST"
check "empty: no failure marker" test ! -e "$MARK"

# ==== 5. a read that fails: a marker naming it, never a list read as whole ====
printf 'LAPSED\t4036\tsleep/4036\t1795101939\tsentence.\n' > "$CLAIMS/o_deploys"
: > "$CLAIMS/o_merge-only.fail"
out="$(run lapsed-claims)"; rc=$?
check "failed read: exits 1" test "$rc" -eq 1
check "failed read: writes the failure marker" test -s "$MARK"
check "failed read: the marker names the repository and the reason" grep -q '^o/merge-only: CANNOT READ: .*HTTP 502' "$MARK"
check "failed read: only the first line of the read's output reaches the marker" test "$(grep -c 'TRACE LINE' "$MARK")" -eq 0
check "failed read: the rows of the read that worked are kept" grep -qF "o/deploys${T}4036${T}" "$LIST"
check "failed read: records failed" grep -q "${T}failed${T}" "$REC"
out="$(run stuck)"
check "failed read: stuck says it, naming the repository" has "$out" "lapsed-claims-failed	"
check "failed read: stuck names the repository" has "$out" "o/merge-only"
out="$(run status)"
check "failed read: status says it could not read everything" has "$out" "could not read everything"
rm -f "$CLAIMS/o_merge-only.fail"
out="$(run lapsed-claims)"; rc=$?
check "the next clean run: exits 0" test "$rc" -eq 0
check "the next clean run: removes the marker" test ! -e "$MARK"

# ==== 5b. a repository only another logged in account can read is read with that account ====
# On the personal MacBook the active account cannot see the work repositories sleep mode lists, so
# without this every morning would say the list could not be read (measured 2026-12-07: 6 of 16).
cat > "$STUBS/gh" <<STUB
#!/bin/bash
printf 'gh %s\n' "\$*" >> "$WORK/gh-calls"
case "\$1 \$2" in
  "auth status") printf 'github.com\n  Logged in to github.com account first (keyring)\n  Logged in to github.com account second (keyring)\n' ;;
  "auth token") printf 'tok-%s\n' "\$4" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$STUBS/gh"
cat > "$CLAIMS/o_merge-only.token" <<'EOF'
tok-second
EOF
cat > "$OWN/skills/orchestrate/claim-issue.sh" <<STUB
#!/bin/bash
printf '%s %s\n' "\$*" "\${GH_TOKEN:-active}" >> "$WORK/calls"
[ "\$1" = lapsed ] || exit 9
f="$CLAIMS/\$(printf '%s' "\$2" | tr / _)"
if [ -e "\$f.fail" ]; then echo "CANNOT READ: the search for claimed issues in \$2 failed: HTTP 502"; exit 3; fi
if [ -f "\$f.token" ] && [ "\${GH_TOKEN:-}" != "\$(cat "\$f.token")" ]; then echo "COULD NOT CHECK: could not read the open issues carrying a claim for \$2"; exit 3; fi
[ -f "\$f" ] && cat "\$f"
exit 0
STUB
printf 'LAPSED\t77\tfix/77\t1795101939\tsentence.\n' > "$CLAIMS/o_merge-only"
: > "$WORK/calls"
out="$(SYNC_GH="$STUBS/gh" run lapsed-claims)"; rc=$?
check "another account: exits 0" test "$rc" -eq 0
check "another account: no failure marker" test ! -e "$MARK"
check "another account: its row is listed" grep -qF "o/merge-only${T}77${T}fix/77${T}" "$LIST"
check "another account: read with that account's token" grep -qxF "lapsed o/merge-only tok-second" "$WORK/calls"
check "another account: a repository the active account reads is asked once" test "$(grep -c '^lapsed o/deploys ' "$WORK/calls")" = 1
check "another account: no token is ever printed" lacks "$out" "tok-"
check "another account: nor kept in the list or the record" test -z "$(grep -l 'tok-' "$LIST" "$REC" 2>/dev/null)"
printf 'tok-nobody\n' > "$CLAIMS/o_merge-only.token"
out="$(SYNC_GH="$STUBS/gh" run lapsed-claims)"; rc=$?
check "no account can read it: exits 1" test "$rc" -eq 1
check "no account can read it: the marker gives the active account's reason" grep -q '^o/merge-only: COULD NOT CHECK' "$MARK"
rm -f "$CLAIMS/o_merge-only.token" "$CLAIMS/o_merge-only" "$STUBS/gh"

# ==== 6. a search that came back full: a marker, since some may be missing ====
printf 'PARTIAL\tthe search for open issues carrying a claim returned 300, the most it asks for, so some may be missing\n' > "$CLAIMS/o_merge-only"
out="$(run lapsed-claims)"; rc=$?
check "partial: exits 1" test "$rc" -eq 1
check "partial: the marker says some may be missing" grep -q '^o/merge-only: .*some may be missing' "$MARK"
rm -f "$CLAIMS/o_merge-only"

# ==== 7. nothing to ask: a marker, never an empty list read as whole ====
mv "$REPOS" "$REPOS.away"
out="$(run lapsed-claims)"; rc=$?
check "no repository list: exits 1" test "$rc" -eq 1
check "no repository list: the marker says the list could not be read" grep -q 'could not be read' "$MARK"
printf '{"mergeOnly":[],"mayDeploy":[]}\n' > "$REPOS"
out="$(run lapsed-claims)"; rc=$?
check "a list naming no repository: exits 1" test "$rc" -eq 1
check "a list naming no repository: the marker says so" grep -q 'names no repository' "$MARK"
mv "$REPOS.away" "$REPOS"
mv "$OWN/skills/orchestrate/claim-issue.sh" "$WORK/claim-away.sh"
out="$(run lapsed-claims)"; rc=$?
check "no claim script: exits 1" test "$rc" -eq 1
check "no claim script: the marker says where it looked" grep -q 'the claim script is not at' "$MARK"
mv "$WORK/claim-away.sh" "$OWN/skills/orchestrate/claim-issue.sh"

# ==== 8. a missed run is noticed ====
rec "$(( NOW - 3 * 86400 ))" passed 10 2 -
out="$(run stuck)"
check "missed: a last run three days old is overdue" has "$out" "lapsed-claims-overdue	"
rec "$(( NOW - 3600 ))" passed 10 2 -
out="$(run stuck)"
check "missed: an hour old is not" lacks "$out" "lapsed-claims-overdue"
rm -f "$REC"
python3 -c 'import os,sys; t=float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$AGENTS/$LABEL.plist" "$(( NOW - 3 * 86400 ))"
out="$(run stuck)"
check "missed: installed three days ago and never run is overdue" has "$out" "lapsed-claims-overdue	"
printf 'garbage\n' > "$REC"
out="$(run stuck)"
check "missed: an unreadable record is said, not read as fine" has "$out" "lapsed-claims-unreadable	"

check "the real launch agents on this Mac were not touched" test "$REAL_BEFORE" = "$(real_agents)"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
