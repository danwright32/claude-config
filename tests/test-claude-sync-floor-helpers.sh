#!/usr/bin/env bash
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
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,25p' | sed 's/^/    /'
  fi
  return 0
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-floor-helpers.XXXXXXXX")" || exit 1
case "${WORK%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_CLONE_REGISTRY="$WORK/clone-registry"; : > "$SYNC_CLONE_REGISTRY"
export SYNC_ZSHRC="$WORK/zshrc" SYNC_HOLD_FILE="$WORK/hold" SYNC_RETIRED_FILE="$WORK/retired"
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_NOTIFY=1

clone(){   # $1 = name, then the helpers to install beside its claude-sync -> prints its folder
  local d="$WORK/$1"; shift
  mkdir -p "$d/payload/hooks/lib" "$d/home" "$d/repo"
  cp "$SCRIPT" "$d/claude-sync"
  [ "$#" -eq 0 ] || python3 "$HERE/../payload/hooks/lib/install-hook-libs.py" "$HERE/../payload/hooks/lib" "$d/payload/hooks/lib" "$@" >/dev/null \
    || echo "FAIL: the helpers $* could not be installed into $d" >&2
  printf '%s' "$d"
}
said(){ local d="$1"; CLAUDE_HOME="$d/home" SYNC_REPO="$d/repo" bash "$d/claude-sync" help 2>&1 >/dev/null; }

d="$(clone only-allowance gh-allowance.sh)"
check "(fixture) the clone holds gh-allowance.sh and no merged-prs.sh" \
  "[ -f '$d/payload/hooks/lib/gh-allowance.sh' ] && [ ! -e '$d/payload/hooks/lib/merged-prs.sh' ]"
o="$(said "$d")"
check "gh-allowance.sh without merged-prs.sh is said: the floor is not kept, and how to restore it" \
  "grep -q 'merged-prs.sh is missing' <<< \"\$o\" && grep -q 'without the allowance floor' <<< \"\$o\" && grep -q 'git checkout -- payload/hooks/lib/merged-prs.sh' <<< \"\$o\"" "$o"

d="$(clone both merged-prs.sh)"
check "(fixture) installing merged-prs.sh brings gh-allowance.sh with it" \
  "[ -f '$d/payload/hooks/lib/gh-allowance.sh' ] && [ -f '$d/payload/hooks/lib/merged-prs.sh' ]"
o="$(said "$d")"
check "with both there nothing is said about the floor" "! grep -q 'allowance floor' <<< \"\$o\"" "$o"

d="$(clone neither)"
o="$(said "$d")"
check "with neither there nothing is said about the floor, as before #5757" "! grep -q 'allowance floor' <<< \"\$o\"" "$o"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
