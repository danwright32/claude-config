#!/usr/bin/env bash
# `claude-sync status` says when the installed account limits app is older than its code
# (claude-config#3981).
#
# The app carries the commit it was built from in its Info.plist, and the install record the build
# writes names the checkout it was built from. The app is behind when git, asked in that checkout,
# lists a commit to apps/account-limits after the one the app carries. That is the rule the app's
# own list uses (CodeCheck.check in apps/account-limits/AccountLimitsCore/CodeCheck.swift), so the
# two never disagree.
#
# What status says, case by case:
#   behind          the same sentence the app's list shows, naming the app, then what it measured
#   current         nothing, since the commonest state gets the quietest treatment
#   not installed   nothing, since a Mac with no app has nothing to report
#   not known       one line saying it could not be checked and why, never silence and never current
#
# Everything is invented: a throwaway git checkout, a made up app folder and install record, read
# through SYNC_ACCOUNT_LIMITS_APP and SYNC_APP_SUPPORT. Nothing here reads the real /Applications or
# the real checkout, and nothing waits on a fixed time.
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
# Every line status could say about the app names it, so one search finds any of them.
APP_WORDS="account limits app"
BEHIND="The account limits app is older than its code. Ask a Claude Code session to rebuild it."
UNKNOWN="Whether the account limits app is older than its code could not be checked"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/status-account-limits.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

# Everything else status reads from the machine, pointed inside WORK (as test-status-fixture-home.sh).
export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude"
export SYNC_GH="$WORK/no-such-gh"
export SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
unset SYNC_LAUNCHAGENTS SYNC_CLONE_REGISTRY SYNC_ACCOUNT_LIMITS_APP SYNC_APP_SUPPORT

GIT="$(command -v git)"
gitq(){ "$GIT" -C "$1" -c user.email=tester@example.invalid -c user.name=tester "${@:2}" >/dev/null; }

# ---- the checkout the app was built from ----
CUR="$WORK/checkout-current"
mkdir -p "$CUR/apps/account-limits" "$CUR/docs"
"$GIT" init -q "$CUR"
printf 'one\n' > "$CUR/apps/account-limits/App.swift"
gitq "$CUR" add -A; gitq "$CUR" commit -m built
BUILT="$("$GIT" -C "$CUR" rev-parse HEAD)"
# A later commit OUTSIDE the app's folder: the app is still current.
printf 'note\n' > "$CUR/docs/note.md"
gitq "$CUR" add -A; gitq "$CUR" commit -m docs

# The same history plus two commits to the app's folder: the app is behind.
LATE="$WORK/checkout-behind"
"$GIT" clone -q "$CUR" "$LATE"
printf 'two\n' >> "$LATE/apps/account-limits/App.swift"
gitq "$LATE" add -A; gitq "$LATE" commit -m change
printf 'three\n' >> "$LATE/apps/account-limits/App.swift"
gitq "$LATE" add -A; gitq "$LATE" commit -m change-again

# A repository that has never held the built commit: git fails.
STRANGER="$WORK/checkout-stranger"
mkdir -p "$STRANGER"; "$GIT" init -q "$STRANGER"
printf 'x\n' > "$STRANGER/x"; gitq "$STRANGER" add -A; gitq "$STRANGER" commit -m other

# A fixture that did not build would make every silence below pass for the wrong reason (L1).
if ! [[ "$BUILT" =~ ^[0-9a-f]{40}$ ]] \
  || [ "$("$GIT" -C "$LATE" log --format=%H "$BUILT..HEAD" -- apps/account-limits | grep -c .)" != 2 ] \
  || [ "$("$GIT" -C "$CUR" log --format=%H "$BUILT..HEAD" | grep -c .)" != 1 ]; then
  echo "FAIL: $(basename "$0"): the fixture checkouts were not built as this suite needs, so no check below would mean anything."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# ---- the installed app and its install record ----
BUNDLE="test.invented.accountlimits"
APP="$WORK/Applications/AccountLimits.app"
SUPPORT="$WORK/support"
mkdir -p "$APP/Contents" "$SUPPORT/$BUNDLE"

write_plist(){   # $1 = the AccountLimitsCommit value, or "-" for none
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    printf '<plist version="1.0"><dict>\n'
    printf '  <key>CFBundleIdentifier</key><string>%s</string>\n' "$BUNDLE"
    [ "$1" = - ] || printf '  <key>AccountLimitsCommit</key><string>%s</string>\n' "$1"
    printf '</dict></plist>\n'
  } > "$APP/Contents/Info.plist"
}
record_json(){   # $1 = checkout  $2 = git  $3 = version
  printf '{"v":%s,"node":"/invented/bin/node","gh":"/invented/bin/gh","claude":"/invented/bin/claude","git":"%s","helper":"/invented/helper.mjs","checkout":"%s","repo":"invented/readings"}\n' "$3" "$2" "$1"
}
write_record(){   # $1 = checkout  [$2 = git]  [$3 = version]
  record_json "$1" "${2:-$GIT}" "${3:-1}" > "$SUPPORT/$BUNDLE/install.json"
}

FIXHOME="$WORK/fixture-home"; mkdir -p "$FIXHOME"
FAKEHOME="$WORK/home"; mkdir -p "$FAKEHOME/.claude"
REPO="$WORK/repo"; mkdir -p "$REPO/payload"

status_with(){   # any arguments are extra environment
  env HOME="$FAKEHOME" CLAUDE_HOME="$FIXHOME" SYNC_REPO="$REPO" \
    SYNC_ACCOUNT_LIMITS_APP="$APP" SYNC_APP_SUPPORT="$SUPPORT" "$@" bash "$SCRIPT" status 2>&1
}
app_lines(){ grep -F -- "$APP_WORDS" <<< "$1" || true; }

# ---- 1. behind: a commit to the app's folder after the one it carries ----
write_plist "$BUILT"; write_record "$LATE"
out="$(status_with)"
check "behind: says the app is older than its code, in the list's own words" has "$out" "$BEHIND"
check "behind: says what it measured, naming the app, the commit and the checkout" \
  has "$out" "$APP was built from commit ${BUILT:0:12}, and 2 commit(s) to apps/account-limits in $LATE came after it."
check "behind: is not also said to be unknown" lacks "$out" "$UNKNOWN"

# ---- 2. current: later commits only outside the app's folder ----
write_record "$CUR"
out="$(status_with)"
check "current: says nothing about the app at all (got: $(app_lines "$out"))" lacks "$out" "$APP_WORDS"

# ---- 3. not installed: no app at the path says nothing ----
out="$(status_with SYNC_ACCOUNT_LIMITS_APP="$WORK/Applications/NotHere.app")"
check "not installed: says nothing about the app (got: $(app_lines "$out"))" lacks "$out" "$APP_WORDS"
# A fixture home with no seam reads no app at all, so a suite never reports this Mac's real one.
write_record "$LATE"
out="$(env -u SYNC_ACCOUNT_LIMITS_APP HOME="$FAKEHOME" CLAUDE_HOME="$FIXHOME" SYNC_REPO="$REPO" SYNC_APP_SUPPORT="$SUPPORT" bash "$SCRIPT" status 2>&1)"
check "fixture home with no seam: reads no app, so says nothing (got: $(app_lines "$out"))" lacks "$out" "$APP_WORDS"

# ---- 4. not known: each reason said, never silence and never current ----
write_plist -
out="$(status_with)"
check "no commit: said as unknown, with the app's own reason" has "$out" "$UNKNOWN, because this build carries no commit."
write_plist "${BUILT:0:12}"
out="$(status_with)"
check "a commit that is not a full one: said as unknown, never passed to git" has "$out" "$UNKNOWN, because this build carries no commit."

write_plist "$BUILT"; write_record "$STRANGER"
out="$(status_with)"
check "git failing (the checkout never held the commit): said as unknown with what git said" has "$out" "$UNKNOWN, because git said: "
check "git failing: is not reported as behind" lacks "$out" "$BEHIND"

write_record "$WORK/no-such-checkout"
out="$(status_with)"
check "git failing (the checkout is gone): said as unknown with what git said" has "$out" "$UNKNOWN, because git said: "

write_record "$CUR" "$WORK/no-such-git"
out="$(status_with)"
check "the recorded git is not there: said as unknown" has "$out" "$UNKNOWN, because git, at the path the install record names ($WORK/no-such-git), could not start."

# A git the bound stopped. This one ends itself with the same alarm signal the bound sends, so the
# real bound's reading of a stopped git is exercised and nothing waits for it.
printf '#!/bin/sh\nkill -ALRM $$\n' > "$WORK/git-stopped"; chmod +x "$WORK/git-stopped"
write_record "$CUR" "$WORK/git-stopped"
out="$(status_with)"
check "git stopped by the time limit: said as unknown" has "$out" "$UNKNOWN, because git timed out after 20 seconds."

write_record "$CUR" "$GIT" 2
out="$(status_with)"
check "a record in a version this does not read: said as unknown" has "$out" "$UNKNOWN, because the install record at $SUPPORT/$BUNDLE/install.json is in version 2, which this check does not read."

printf '{"v":1,"git":"%s","checkout":"%s"}\n' "$GIT" "$CUR" > "$SUPPORT/$BUNDLE/install.json"
out="$(status_with)"
check "a record missing a field the app requires: said as unknown, as the app would" has "$out" "$UNKNOWN, because the install record at $SUPPORT/$BUNDLE/install.json could not be read: it has no node."

rm -f "$SUPPORT/$BUNDLE/install.json"
out="$(status_with)"
check "no install record: said as unknown, naming where it looked" has "$out" "$UNKNOWN, because there is no install record at $SUPPORT/$BUNDLE/install.json; tools/build-account-limits.sh writes it."

rm -f "$APP/Contents/Info.plist"
out="$(status_with)"
check "an app with no Info.plist: said as unknown" has "$out" "$UNKNOWN, because its Info.plist at $APP/Contents/Info.plist could not be read"

# A fixture home that names the app but not the Application Support folder reads no install record
# from this Mac's real one, and says so rather than going quiet.
write_plist "$BUILT"; write_record "$LATE"
out="$(env -u SYNC_APP_SUPPORT HOME="$FAKEHOME" CLAUDE_HOME="$FIXHOME" SYNC_REPO="$REPO" SYNC_ACCOUNT_LIMITS_APP="$APP" bash "$SCRIPT" status 2>&1)"
check "fixture home with no Application Support seam: said as unknown, never read from the real folder" has "$out" "$UNKNOWN, because its install record was not read: this run's config ($FIXHOME) is not this user's own ~/.claude"

# ---- 5. this user's own config reads the install record from ~/Library/Application Support ----
OWNSUP="$FAKEHOME/Library/Application Support/$BUNDLE"
mkdir -p "$OWNSUP"; record_json "$LATE" "$GIT" 1 > "$OWNSUP/install.json"
out="$(env -u SYNC_APP_SUPPORT HOME="$FAKEHOME" CLAUDE_HOME="$FAKEHOME/.claude" SYNC_REPO="$REPO" SYNC_ACCOUNT_LIMITS_APP="$APP" bash "$SCRIPT" status 2>&1)"
check "own config: the install record is read from the home's Application Support folder" has "$out" "$BEHIND"
# /Applications is not under HOME, so a suite that fakes HOME and runs as that home's own config is
# still on the real Mac. With no app named it must read no app, rather than this Mac's real one. On
# a Mac with no app at /Applications this cannot fail, and says nothing about the rule there.
out="$(env -u SYNC_APP_SUPPORT -u SYNC_ACCOUNT_LIMITS_APP HOME="$FAKEHOME" CLAUDE_HOME="$FAKEHOME/.claude" SYNC_REPO="$REPO" bash "$SCRIPT" status 2>&1)"
check "own config under a home that is not this account's: reads no app from /Applications (got: $(app_lines "$out"))" lacks "$out" "$APP_WORDS"
# When the account's own home cannot be looked up, whether to read /Applications is not known, and
# that is said rather than read as no app installed.
mkdir -p "$WORK/broken-perl"; printf '#!/bin/sh\nexit 1\n' > "$WORK/broken-perl/perl"; chmod +x "$WORK/broken-perl/perl"
out="$(env -u SYNC_APP_SUPPORT -u SYNC_ACCOUNT_LIMITS_APP PATH="$WORK/broken-perl:$PATH" HOME="$FAKEHOME" CLAUDE_HOME="$FAKEHOME/.claude" SYNC_REPO="$REPO" bash "$SCRIPT" status 2>&1)"
check "own config, the account's home cannot be looked up: said as unknown, never as no app" has "$out" "$UNKNOWN, because this account's own home folder could not be looked up, so whether this run may read /Applications/AccountLimits.app is not known."

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
