#!/usr/bin/env bash
# Tests for tools/build-account-limits.sh, the one way the account limits app is built, installed and
# restarted. Its parts are driven as functions, and the whole script in --dry-run, against a
# repository, a home folder and tools that are all made up here: nothing is built, installed, quit or
# opened, and the fake xcodebuild, open and ditto fail this suite if the dry run ever calls them.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/tools/build-account-limits.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
absent(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected NOT to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }
same(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: ${2:0:1500}"; echo "  actual:   ${3:0:1500}"; fi; }

# Runs one of the script's functions in a fresh shell, so a refusal's exit cannot end this suite.
fn(){ out="$(ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1 bash -c '. "$1"; shift; "$@"' _ "$SCRIPT" "$@" 2>&1)"; rc=$?; }

tool(){ mkdir -p "$(dirname "$1")"; printf '#!/bin/sh\n%s\n' "${2:-exit 0}" > "$1"; chmod +x "$1"; }

# --- Tools are found by full path, skipping the session's own wrapper folders under ~/.claude.
tool "$WORK/home/.claude/hooks/bin/gh"
tool "$WORK/brew/bin/gh"
fn al_find_tool gh "$WORK/home/.claude/hooks/bin:relative/bin:$WORK/brew/bin:/usr/bin"
exits "a tool on PATH is found" 0 "$rc" "$out"
same "the wrapper under ~/.claude is skipped for the real tool" "$WORK/brew/bin/gh" "$out"
fn al_find_tool claude-nowhere "$WORK/brew/bin"
exits "a tool that is not there is refused" 1 "$rc" "$out"
check "the refusal names the tool" "claude-nowhere" "$out"
mkdir -p "$WORK/rel/bin"; tool "$WORK/rel/bin/node"
fn al_find_tool node "rel/bin"
exits "a relative PATH entry is never used" 1 "$rc" "$out"

# --- The commit, and a refusal when the app's code has changes not committed.
R="$WORK/repo"
mkdir -p "$R/apps/account-limits/Config" "$R/payload/mods/account-room/bin"
git -C "$R" init -q
git -C "$R" config user.email "builder@example.com"; git -C "$R" config user.name "Builder"
printf 'x\n' > "$R/apps/account-limits/a.swift"
printf 'Config/Local.xcconfig\n' > "$R/apps/account-limits/.gitignore"
printf 'y\n' > "$R/payload/mods/account-room/bin/board.ts"
mkdir -p "$R/payload/mods/account-room/.claude-plugin"
cp "$ROOT/payload/mods/account-room/.claude-plugin/plugin.json" "$R/payload/mods/account-room/.claude-plugin/plugin.json"
git -C "$R" add -A; git -C "$R" commit -q -m one
head="$(git -C "$R" rev-parse HEAD)"
fn al_commit "$R"
exits "a clean tree gives its commit" 0 "$rc" "$out"
same "the commit is HEAD" "$head" "$out"
printf 'DEVELOPMENT_TEAM = ABCDE12345\n' > "$R/apps/account-limits/Config/Local.xcconfig"
fn al_commit "$R"
exits "the ignored Local.xcconfig does not make the tree dirty" 0 "$rc" "$out"
printf 'changed\n' >> "$R/apps/account-limits/a.swift"
fn al_commit "$R"
exits "an uncommitted change to the app is refused" 1 "$rc" "$out"
check "the refusal says why" "uncommitted" "$out"
git -C "$R" checkout -q -- apps/account-limits/a.swift
printf 'changed\n' >> "$R/payload/mods/account-room/bin/board.ts"
fn al_commit "$R"
exits "an uncommitted change to the helper is refused too" 1 "$rc" "$out"
git -C "$R" checkout -q -- payload/mods/account-room/bin/board.ts

# --- The team id comes only from Local.xcconfig.
fn al_team "$R"
exits "the team id is read from Local.xcconfig" 0 "$rc" "$out"
same "the team id" "ABCDE12345" "$out"
printf 'DEVELOPMENT_TEAM =\n' > "$R/apps/account-limits/Config/Local.xcconfig"
fn al_team "$R"
exits "an empty team id is refused" 1 "$rc" "$out"
check "the refusal says where the team id goes" "Local.xcconfig" "$out"
rm -f "$R/apps/account-limits/Config/Local.xcconfig"
fn al_team "$R"
exits "no Local.xcconfig is refused" 1 "$rc" "$out"

# --- The install record, as JSON the app decodes.
fn al_install_record "/opt/n/node" "/opt/g/gh" "/opt/c/claude" "/usr/bin/git" "/h/.claude/mods/account-room/bin/board.ts" "/h/my \"code\"" "owner/name"
exits "the install record is written" 0 "$rc" "$out"
same "the install record's exact text" '{"v":1,"node":"/opt/n/node","gh":"/opt/g/gh","claude":"/opt/c/claude","git":"/usr/bin/git","helper":"/h/.claude/mods/account-room/bin/board.ts","checkout":"/h/my \"code\"","repo":"owner/name"}' "$out"
if command -v node >/dev/null 2>&1; then
  parsed="$(printf '%s' "$out" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.parse(s).checkout))' 2>&1)"
  same "a quote in a path survives as JSON" '/h/my "code"' "$parsed"
fi
fn al_install_record "/opt/n/node" "/opt/g/gh" "/opt/c/claude" "/usr/bin/git" "/h/board.ts" "$(printf '/h/a\tb')" "owner/name"
exits "a control character in a path is refused rather than written" 1 "$rc" "$out"

# --- The readings repository: the mod's own default unless one is given.
fn al_readings_repo "$ROOT"
exits "the readings repository is read from the mod's manifest" 0 "$rc" "$out"
check "it is an owner/name" "/" "$out"
out="$(ACCOUNT_LIMITS_READINGS_REPO=someone/else ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1 bash -c '. "$1"; al_readings_repo "$2"' _ "$SCRIPT" "$ROOT" 2>&1)"
same "a repository given in the environment wins" "someone/else" "$out"

# --- The running copy's pid, by its exact executable path, never by a match on text.
EXE="/Applications/AccountLimits.app/Contents/MacOS/AccountLimits"
cat > "$WORK/ps.txt" <<PS
  101 $EXE
  102 /Applications/AccountLimits.app/Contents/MacOS/AccountLimits Helper
  103 /tmp/build/AccountLimits.app/Contents/MacOS/AccountLimits
  104 /usr/bin/vim $EXE
PS
out="$(AL_PS_OUTPUT="$WORK/ps.txt" ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1 bash -c '. "$1"; al_pids_at "$2"' _ "$SCRIPT" "$EXE" 2>&1)"
same "only the process running that exact executable is found" "101" "$out"

# --- Reading back the running copy's commit.
C="0123456789abcdef0123456789abcdef01234567"
printf '{"commit":"%s","pid":101,"startedAt":7}' "$C" > "$WORK/running.json"
fn al_read_back "$WORK/running.json" 101 "$C"
exits "the running copy's commit matches" 0 "$rc" "$out"
check "it says which commit is running" "$C" "$out"
fn al_read_back "$WORK/running.json" 101 "fedcba9876543210fedcba9876543210fedcba98"
exits "a different commit is refused" 1 "$rc" "$out"
check "the refusal names both commits" "fedcba9876543210fedcba9876543210fedcba98" "$out"
fn al_read_back "$WORK/running.json" 202 "$C"
exits "a record written by an earlier launch is refused" 1 "$rc" "$out"
fn al_read_back "$WORK/nothing.json" 101 "$C"
exits "no record is refused" 1 "$rc" "$out"

# --- Saying whether the app starts at login, from the line the running copy wrote in login-item.log
# (settleLoginItem in AccountLimitsCore). It never fails the install, whatever the line says.
L="$WORK/login-item.log"
printf '%s\n' '{"at":1,"decision":"add","pid":101,"says":"yes, it added itself to Login Items on this launch","startsAtLogin":true,"status":"enabled"}' > "$L"
printf '%s\n' '{"at":2,"decision":"leave","pid":1011,"says":"no, written by another pid","startsAtLogin":false,"status":"requiresApproval"}' >> "$L"
fn al_login_item "$L" 101
exits "an added login item is reported, not refused" 0 "$rc" "$out"
check "it says what the running copy recorded" "starts at login: yes, it added itself to Login Items on this launch" "$out"
absent "a pid that only starts with the running one is not read" "another pid" "$out"
printf '%s\n' '{"at":3,"decision":"leave","pid":202,"says":"no, macOS says it waits to be allowed under Login Items in System Settings, and the app leaves that to you","startsAtLogin":false,"status":"requiresApproval"}' >> "$L"
fn al_login_item "$L" 202
exits "a login item switched off by the person does not fail the install" 0 "$rc" "$out"
check "it says it is not set to start at login, and why" "starts at login: no, macOS says it waits to be allowed under Login Items in System Settings" "$out"
printf '%s\n' '{"at":4,"decision":"add","error":"Operation not permitted","pid":303,"says":"no, adding it to Login Items failed (Operation not permitted), and the next launch tries again","startsAtLogin":false,"status":"notRegistered"}' >> "$L"
fn al_login_item "$L" 303
exits "a failed add does not fail the install" 0 "$rc" "$out"
check "it gives the failure's reason" "failed (Operation not permitted)" "$out"
fn al_login_item "$L" 404
exits "no line from the running copy does not fail the install" 0 "$rc" "$out"
check "it says it does not know, and where it looked" "starts at login: not known, the running copy wrote no line about it in $L" "$out"
fn al_login_item "$WORK/no-such.log" 101
exits "no log at all does not fail the install" 0 "$rc" "$out"
check "it says it does not know" "starts at login: not known" "$out"

# --- Installing: the new copy is made whole first, and the old one is gone only once it is in place.
S="$WORK/swap"
mkdir -p "$S/built.app" "$S/apps/Old.app"; printf 'v2\n' > "$S/built.app/v"; printf 'v1\n' > "$S/apps/Old.app/v"
fn al_stage "$S/missing.app" "$S/apps/Old.app"
exits "a copy that fails is refused" 1 "$rc" "$out"
check "it says the installed copy is untouched" "untouched" "$out"
same "the installed copy is untouched after a failed copy" "v1" "$(cat "$S/apps/Old.app/v")"
same "a failed copy leaves no half copy behind" "" "$(ls -d "$S/apps/Old.app.new" 2>/dev/null)"
fn al_stage "$S/built.app" "$S/apps/Old.app"
exits "the new copy is made beside the installed one" 0 "$rc" "$out"
same "the installed copy is still the old one until the swap" "v1" "$(cat "$S/apps/Old.app/v")"
fn al_swap "$S/apps/Old.app"
exits "the swap succeeds" 0 "$rc" "$out"
same "the new copy is in place" "v2" "$(cat "$S/apps/Old.app/v")"
same "nothing is left beside it" "Old.app" "$(ls "$S/apps")"
fn al_swap "$S/apps/Old.app"
exits "a swap with no new copy is refused" 1 "$rc" "$out"
check "it says there is no new copy and nothing was changed" "there is no new copy at $S/apps/Old.app.new, so nothing was changed" "$out"
same "the installed copy was never moved" "v2" "$(cat "$S/apps/Old.app/v")"
same "and nothing was put beside it" "Old.app" "$(ls "$S/apps")"
fn al_stage "$S/built.app" "$S/apps/First.app"
fn al_swap "$S/apps/First.app"
exits "a first install, with no earlier copy, succeeds" 0 "$rc" "$out"
same "the first install is in place" "v2" "$(cat "$S/apps/First.app/v")"
fn al_swap "$S/apps/Never.app"
exits "a swap with neither copy is refused" 1 "$rc" "$out"
check "it says there is no new copy" "there is no new copy" "$out"

# A copy an earlier failed swap left aside can be the only one there is, so it is checked for before
# anything is deleted, and kept until a new copy is in place.
mkdir -p "$S/apps/Lost.app.previous"; printf 'v0\n' > "$S/apps/Lost.app.previous/v"
fn al_swap "$S/apps/Lost.app"
exits "a swap with no new copy and only a copy left aside is refused" 1 "$rc" "$out"
same "the copy left aside is still there" "v0" "$(cat "$S/apps/Lost.app.previous/v" 2>/dev/null)"
# The mv defined beside a swap below fails only for the move of the new copy, and works for every other.
fn al_stage "$S/built.app" "$S/apps/Lost.app"
out="$(ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1 bash -c ". '$SCRIPT'; "'mv(){ case "$*" in *.new\ *) return 1 ;; *) command mv "$@" ;; esac; }; al_swap "$1"' _ "$S/apps/Lost.app" 2>&1)"; rc=$?
exits "a new copy that cannot be put in place is refused" 1 "$rc" "$out"
check "it says the previous copy is back, which it measured" "the previous one is back" "$out"
same "the copy left aside is the one put back" "v0" "$(cat "$S/apps/Lost.app/v" 2>/dev/null)"
mkdir -p "$S/apps/Both.app" "$S/apps/Both.app.previous"; printf 'v1\n' > "$S/apps/Both.app/v"; printf 'v0\n' > "$S/apps/Both.app.previous/v"
fn al_stage "$S/built.app" "$S/apps/Both.app"
out="$(ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1 bash -c ". '$SCRIPT'; "'mv(){ case "$*" in *.new\ *) return 1 ;; *) command mv "$@" ;; esac; }; al_swap "$1"' _ "$S/apps/Both.app" 2>&1)"; rc=$?
exits "with an installed copy and an older one aside, a failed swap is refused" 1 "$rc" "$out"
same "the installed copy is the one put back, not the older one" "v1" "$(cat "$S/apps/Both.app/v" 2>/dev/null)"
fn al_stage "$S/built.app" "$S/apps/Alone.app"
out="$(ACCOUNT_LIMITS_BUILD_SOURCE_ONLY=1 bash -c ". '$SCRIPT'; "'mv(){ case "$*" in *.new\ *) return 1 ;; *) command mv "$@" ;; esac; }; al_swap "$1"' _ "$S/apps/Alone.app" 2>&1)"; rc=$?
exits "a first install whose new copy cannot be put in place is refused" 1 "$rc" "$out"
check "it says there was no earlier copy" "there was no earlier copy" "$out"
fn al_swap "$S/apps/Both.app"
exits "a swap over an installed copy and an older one aside succeeds" 0 "$rc" "$out"
same "the new copy is in place over both" "v2" "$(cat "$S/apps/Both.app/v")"
same "and the older copies are gone" "" "$(ls -d "$S/apps/Both.app.previous" "$S/apps/Both.app.new" 2>/dev/null)"

# --- The whole script in --dry-run, against made up tools: says every step, does none of them.
H="$WORK/dryhome"
mkdir -p "$H/.claude/mods/account-room/bin"; printf '//\n' > "$H/.claude/mods/account-room/bin/board.ts"
printf 'DEVELOPMENT_TEAM = ABCDE12345\n' > "$R/apps/account-limits/Config/Local.xcconfig"
FB="$WORK/fakebin"
for t in node gh claude git; do tool "$FB/$t"; done
rm -f "$FB/git"; ln -s "$(command -v git)" "$FB/git"
for t in xcodebuild open ditto codesign; do tool "$FB/$t" "echo \"$t \$*\" >> '$WORK/forbidden.log'; exit 9"; done
out="$(HOME="$H" PATH="$FB:/usr/bin:/bin" ACCOUNT_LIMITS_ROOT="$R" bash "$SCRIPT" --dry-run 2>&1)"; rc=$?
exits "a dry run succeeds" 0 "$rc" "$out"
check "it names the commit it would build" "$head" "$out"
check "it names the node it would record" "$FB/node" "$out"
check "it says it would build" "would build" "$out"
check "it says it would quit the running copy" "would quit" "$out"
check "it says it would open the installed copy by path" "would open /Applications/AccountLimits.app" "$out"
check "it says it would read back the running commit" "would read back" "$out"
check "it says it would say whether the app starts at login" "would say whether the app starts at login" "$out"
same "the dry run started no build, install or launch" "" "$(cat "$WORK/forbidden.log" 2>/dev/null)"
same "the dry run wrote nothing in the home folder's Library" "" "$(ls -A "$H/Library" 2>/dev/null)"
absent "the team id is never printed" "ABCDE12345" "$out"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
