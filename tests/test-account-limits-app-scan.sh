#!/usr/bin/env bash
# R20 for the account limits Mac app: tools/scan-account-limits-app.sh must pass the real
# apps/account-limits/ folder and fail on each identifying thing planted in a copy of it (a team id
# in the project, an xcconfig, an entitlements file or a plist, xcuserdata, a home folder path), while
# leaving the untracked Local.xcconfig, which is where the team id belongs, alone. Every email address
# and organisation in the folder must be on the invented list, through the board tool's own check.
# Runs on any machine with git and bash: nothing here needs Xcode.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCAN="$ROOT/tools/scan-account-limits-app.sh"
APP="apps/account-limits"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }

# A copy of the folder as committed, in a repository of its own, so a planted file can be tracked,
# untracked or ignored exactly as it would be in the real one.
fresh(){
  local dir="$WORK/$1"
  mkdir -p "$dir"
  git -C "$dir" init -q
  # tracked-only: the copy is the folder as committed, so each test plants exactly one finding in it.
  git -C "$ROOT" ls-files -z -- "$APP" | (cd "$ROOT" && xargs -0 tar -cf - 2>/dev/null) | tar -xf - -C "$dir"
  git -C "$dir" add -A >/dev/null 2>&1
  printf '%s\n' "$dir"
}
scan(){ out="$(bash "$SCAN" "$1" 2>&1)"; rc=$?; }

# --- The real folder is clean, and was actually read.
scan "$ROOT"
exits "the committed app folder passes the scan" 0 "$rc" "$out"
check "the scan says how many files it read" "files read" "$out"
n="$(printf '%s\n' "$out" | sed -n 's/.* \([0-9][0-9]*\) files read.*/\1/p')"
[ "${n:-0}" -ge 5 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: the scan read the app's files (read ${n:-none}, expected at least 5)"; }

# --- A folder with nothing in it is not a clean folder (L98).
mkdir -p "$WORK/empty"; git -C "$WORK/empty" init -q
scan "$WORK/empty"
exits "a repository with no app folder is refused, never passed" 2 "$rc" "$out"

# --- The untracked, ignored Local.xcconfig is where the team id lives, and is allowed.
d="$(fresh local)"
printf 'DEVELOPMENT_TEAM = ABCDE12345\n' > "$d/$APP/Config/Local.xcconfig"
scan "$d"
exits "a team id in the ignored Local.xcconfig passes" 0 "$rc" "$out"

# --- The same file tracked is refused.
git -C "$d" add -f "$APP/Config/Local.xcconfig"
scan "$d"
exits "a tracked Local.xcconfig with a team id fails" 1 "$rc" "$out"
check "the finding names the file" "Config/Local.xcconfig" "$out"

# --- A team id in the project file.
d="$(fresh pbx)"
pbx="$d/$APP/AccountLimits.xcodeproj/project.pbxproj"
printf '/* planted */ DEVELOPMENT_TEAM = ABCDE12345;\n' >> "$pbx"
scan "$d"
exits "a DEVELOPMENT_TEAM in project.pbxproj fails, untracked change or not" 1 "$rc" "$out"
check "the finding says DEVELOPMENT_TEAM" "DEVELOPMENT_TEAM" "$out"

# --- A team id in a committed xcconfig, even quoted or conditional.
d="$(fresh xcc)"
printf 'DEVELOPMENT_TEAM[config=Release] = "ABCDE12345"\n' >> "$d/$APP/Config/Base.xcconfig"
scan "$d"
exits "a conditional DEVELOPMENT_TEAM in Base.xcconfig fails" 1 "$rc" "$out"

# --- An empty DEVELOPMENT_TEAM is not a team id.
d="$(fresh emptyteam)"
printf 'DEVELOPMENT_TEAM = \n' >> "$d/$APP/Config/Base.xcconfig"
printf '/* planted */ DEVELOPMENT_TEAM = "";\n' >> "$d/$APP/AccountLimits.xcodeproj/project.pbxproj"
scan "$d"
exits "an empty DEVELOPMENT_TEAM passes" 0 "$rc" "$out"

# --- A team prefix in an entitlements file, a new untracked one included.
d="$(fresh ent)"
cat > "$d/$APP/AccountLimits/Planted.entitlements" <<'PL'
<plist version="1.0"><dict><key>com.apple.security.application-groups</key><array><string>ABCDE12345.example.group</string></array></dict></plist>
PL
scan "$d"
exits "a team prefix in an untracked entitlements file fails" 1 "$rc" "$out"
check "the finding names the entitlements file" "Planted.entitlements" "$out"

# --- A team prefix in a plist.
d="$(fresh plist)"
printf '<!-- planted --><string>ABCDE12345.example.app</string>\n' >> "$d/$APP/Config/Info.plist"
scan "$d"
exits "a team prefix in Info.plist fails" 1 "$rc" "$out"
check "the finding says team prefix" "team prefix" "$out"

# --- A build setting reference is not a team prefix.
d="$(fresh plistvar)"
printf '<!-- planted --><string>$(AppIdentifierPrefix)example.app</string>\n' >> "$d/$APP/Config/Info.plist"
scan "$d"
exits "a \$(AppIdentifierPrefix) reference in a plist passes" 0 "$rc" "$out"

# --- xcuserdata: ignored is fine, tracked or not ignored is not.
d="$(fresh xud)"
mkdir -p "$d/$APP/AccountLimits.xcodeproj/xcuserdata/someone.xcuserdatad"
printf 'x\n' > "$d/$APP/AccountLimits.xcodeproj/xcuserdata/someone.xcuserdatad/UserInterfaceState.xcuserstate"
scan "$d"
exits "an ignored xcuserdata folder on disk passes" 0 "$rc" "$out"
git -C "$d" add -f "$APP/AccountLimits.xcodeproj/xcuserdata"
scan "$d"
exits "a tracked xcuserdata folder fails" 1 "$rc" "$out"
check "the finding says xcuserdata" "xcuserdata" "$out"
d="$(fresh xud2)"
rm -f "$d/$APP/.gitignore"
mkdir -p "$d/$APP/AccountLimits.xcodeproj/xcuserdata/someone.xcuserdatad"
printf 'x\n' > "$d/$APP/AccountLimits.xcodeproj/xcuserdata/someone.xcuserdatad/UserInterfaceState.xcuserstate"
scan "$d"
exits "an xcuserdata folder nothing ignores fails" 1 "$rc" "$out"

# --- A Mac user name, through a home folder path.
d="$(fresh home)"
printf '// planted: /Users/someone/claude-config-sync\n' >> "$d/$APP/AccountLimits/AccountLimitsApp.swift"
scan "$d"
exits "a home folder path fails" 1 "$rc" "$out"
check "the finding says home folder" "home folder" "$out"

# --- Every email address and organisation in the folder is an invented one (R20), by the board
# tool's own check. It is TypeScript run by node; a node that cannot run it measures nothing (L411).
if [ "$(node -p 'Boolean(process.features && process.features.typescript)' 2>/dev/null)" = true ]; then
  # The files the scan reads: tracked, and untracked that git would add.
  git -C "$ROOT" ls-files -z --cached --others --exclude-standard -- "$APP" > "$WORK/app-files"
  files=()
  while IFS= read -r -d '' f; do files+=("$ROOT/$f"); done < "$WORK/app-files"
  out="$(node "$ROOT/tools/account-limits-board.ts" invented "$ROOT/tests/account-limits-invented.tsv" "${files[@]}" 2>&1)"; rc=$?
  exits "every email address and organisation in the app folder is invented" 0 "$rc" "$out"
  d="$(fresh email)"
  printf '// planted: someone.real@gmail.com\n' >> "$d/$APP/AccountLimits/AccountLimitsApp.swift"
  out="$(node "$ROOT/tools/account-limits-board.ts" invented "$ROOT/tests/account-limits-invented.tsv" "$d/$APP/AccountLimits/AccountLimitsApp.swift" 2>&1)"; rc=$?
  exits "a real looking email address planted in the app folder is found" 1 "$rc" "$out"
else
  echo "SUITE-PART-UNMEASURED invented accounts in the app folder: node $(node --version 2>/dev/null || echo 'not found') cannot run TypeScript"
fi

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
