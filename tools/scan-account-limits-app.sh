#!/usr/bin/env bash
# R20 for the account limits Mac app: nothing in apps/account-limits/ that is committed, or could be
# committed by a plain `git add`, may carry an Apple team id or a Mac user name.
#
#   bash tools/scan-account-limits-app.sh <repository root>
#
# It reads every file git tracks there plus every untracked file git does not ignore, so the
# untracked, ignored Config/Local.xcconfig (the one home of the team id) is left alone, while the same
# file added by force is read. It fails on:
#   - a DEVELOPMENT_TEAM given any value, in any file;
#   - a team prefix (ten capitals or digits and a dot, as in ABCDE12345.some.group) in any
#     entitlements file or plist;
#   - any path with xcuserdata in it;
#   - a home folder path (/Users/<name>), which names a Mac user.
# Email addresses and organisations are the board tool's `invented` check, which
# tests/test-account-limits-app-scan.sh runs over the same folder.
#
# Exit 0 clean, 1 naming each finding, 2 when there is no app folder or no file in it to read.
set -uo pipefail

ROOT="${1:-}"
APP="apps/account-limits"
[ -n "$ROOT" ] && [ -d "$ROOT" ] || { echo "usage: scan-account-limits-app.sh <repository root>" >&2; exit 2; }

list="$(mktemp)" || { echo "scan-account-limits-app: no temporary file for the list of files" >&2; exit 2; }
trap 'rm -f "$list"' EXIT
git -C "$ROOT" ls-files -z --cached --others --exclude-standard -- "$APP" > "$list" 2>/dev/null
files=()
# Tracked and untracked files are disjoint, so no file is listed twice.
while IFS= read -r -d '' f; do files+=("$f"); done < "$list"
if [ "${#files[@]}" -eq 0 ]; then
  echo "scan-account-limits-app: no file under $APP in $ROOT to read, so nothing was checked" >&2
  exit 2
fi

findings=0
say(){ findings=$((findings + 1)); printf '%s\n' "$1"; }

for f in "${files[@]}"; do
  case "$f" in
    */xcuserdata/*|*/xcuserdata) say "$f: xcuserdata holds one Mac user's Xcode state and its user name, and is never committed" ;;
  esac
  p="$ROOT/$f"
  [ -f "$p" ] || continue
  # -a reads a file with a stray binary byte as text, so its lines are still printed (L329).
  hits="$(LC_ALL=C grep -a -n -E 'DEVELOPMENT_TEAM[[:space:]]*(\[[^]]*\])?[[:space:]]*=[[:space:]]*"?[^";[:space:]]' "$p")"
  while IFS= read -r line; do
    [ -n "$line" ] && say "$f:${line%%:*}: DEVELOPMENT_TEAM has a value; the team id belongs only in the untracked Config/Local.xcconfig"
  done <<< "$hits"
  case "$f" in
    *.entitlements|*.plist)
      hits="$(LC_ALL=C grep -a -n -E '(^|[^A-Za-z0-9$(])[A-Z0-9]{10}\.[A-Za-z0-9]' "$p")"
      while IFS= read -r line; do
        [ -n "$line" ] && say "$f:${line%%:*}: a team prefix (a team id and a dot); use \$(AppIdentifierPrefix) or \$(TeamIdentifierPrefix) instead"
      done <<< "$hits"
      ;;
  esac
  hits="$(LC_ALL=C grep -a -n -E '/Users/[A-Za-z0-9._-]+' "$p")"
  while IFS= read -r line; do
    case "$line" in ""|*/Users/Shared*) continue ;; esac
    say "$f:${line%%:*}: a home folder path, which names a Mac user; write ~ or \$HOME instead"
  done <<< "$hits"
done

if [ "$findings" -gt 0 ]; then
  echo "scan-account-limits-app: $findings findings in ${#files[@]} files read" >&2
  exit 1
fi
echo "scan-account-limits-app: clean, ${#files[@]} files read"
