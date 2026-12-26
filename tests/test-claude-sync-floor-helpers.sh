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
check(){
  local name="$1" holds="$2" shown="${3:-}"
  if eval "$holds"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $name"
    [ -n "$shown" ] && printf '%s\n' "$shown" | sed -n '1,25p' | sed 's/^/    /'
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

STUB="$WORK/gh"
cat > "$STUB" <<STUBGH
#!/usr/bin/env bash
printf 'call\n' >> "\$FLOOR_CALLS"
. "$HERE/../payload/hooks/gh-allowance-fixtures/fake-log.sh"
gha_fake_log core 100
echo answered
STUBGH
chmod +x "$STUB"

LIFTED="$WORK/lifted.sh"
{
  printf 'sync_gh(){ printf %%s "%s"; }\n' "$STUB"
  printf '%s\n' 'GHA_RUN_NAMED=1'
  sed -n '/^MERGED_PRS_LOADED=""$/,/^\[ -n "\$GHA_RUN_NAMED" \] || export -n GHA_RUN$/p;/^floor_gh(){/,/^}/p;/^floor_gh_run(){/,/^}/p' "$SCRIPT" 2>/dev/null
  printf '%s\n' \
    'if declare -F gha_gh >/dev/null; then echo "gha_gh=yes"; else echo "gha_gh=no"; fi' \
    'floor_gh 0 api repos/acme/widgets/commits/abc/status >/dev/null 2>"$FLOOR_ERR"; echo "first=$?"' \
    'floor_gh 0 api repos/acme/widgets/commits/def/status >/dev/null 2>>"$FLOOR_ERR"; echo "second=$?"'
} > "$LIFTED"
lifted_heads="$(grep -c -E '^(MERGED_PRS_LOADED=""|floor_gh[(][)][{]|floor_gh_run[(][)][{]|\[ -n "\$GHA_RUN_NAMED" \] [|][|] export -n GHA_RUN)$' "$LIFTED")"
check "(fixture) the floor's loader and its two readers were lifted out of claude-sync" "[ '$lifted_heads' = 4 ]" "$(cat "$LIFTED")"

clone(){
  local name="$1" d="$WORK/$1"; shift
  mkdir -p "$d/payload/hooks/lib" "$d/home" "$d/repo"
  cp "$SCRIPT" "$d/claude-sync"
  [ "$#" -eq 0 ] || python3 "$HERE/../payload/hooks/lib/install-hook-libs.py" "$HERE/../payload/hooks/lib" "$d/payload/hooks/lib" "$@" >/dev/null \
    || echo "FAIL: the helpers $* could not be installed into $d" >&2
  printf '%s' "$d"
}
help_rc=""; help_said=""
run_help(){
  local d="$1"
  help_said="$(CLAUDE_HOME="$d/home" SYNC_REPO="$d/repo" bash "$d/claude-sync" help 2>&1 >/dev/null)"
  help_rc=$?
}
lifted=""
run_lifted(){
  local d="$1"
  : > "$d/calls"; mkdir -p "$d/allowance"
  lifted="$(SYNC_SELF_PAYLOAD="$d/payload" FLOOR_CALLS="$d/calls" FLOOR_ERR="$d/err" \
    GH_ALLOWANCE_STATE_DIR="$d/allowance" GHA_RUN=floor-helpers bash -u "$LIFTED" 2>&1)"
  lifted="$lifted calls=$(grep -c call "$d/calls") said=$(tr '\n' ' ' < "$d/err")"
}

d="$(clone both merged-prs.sh)"
check "(fixture) installing merged-prs.sh brings gh-allowance.sh with it" \
  "[ -f '$d/payload/hooks/lib/gh-allowance.sh' ] && [ -f '$d/payload/hooks/lib/merged-prs.sh' ]"
run_help "$d"
check "with both there claude-sync runs and says nothing about the floor" \
  "[ '$help_rc' = 0 ] && ! grep -q 'allowance floor' <<< \"\$help_said\"" "exit $help_rc: $help_said"
run_lifted "$d"
check "with both there the floor is loaded: an answer under it stops the next read before gh is asked" \
  "grep -q 'gha_gh=yes' <<< \"\$lifted\" && grep -q 'first=0' <<< \"\$lifted\" && grep -q 'second=75' <<< \"\$lifted\" && grep -q 'calls=1 ' <<< \"\$lifted\"" "$lifted"

d="$(clone only-allowance gh-allowance.sh)"
check "(fixture) the clone holds gh-allowance.sh and no merged-prs.sh" \
  "[ -f '$d/payload/hooks/lib/gh-allowance.sh' ] && [ ! -e '$d/payload/hooks/lib/merged-prs.sh' ]"
run_help "$d"
check "gh-allowance.sh without merged-prs.sh is said, with how to restore it" \
  "[ '$help_rc' = 0 ] && grep -q 'merged-prs.sh is missing' <<< \"\$help_said\" && grep -q 'asks GitHub nothing that the allowance floor' <<< \"\$help_said\" && grep -q 'git checkout -- payload/hooks/lib/merged-prs.sh' <<< \"\$help_said\"" "exit $help_rc: $help_said"
run_lifted "$d"
check "gh-allowance.sh without merged-prs.sh: a floor read is refused and gh is never asked" \
  "grep -q 'gha_gh=no' <<< \"\$lifted\" && grep -q 'first=1' <<< \"\$lifted\" && grep -q 'second=1' <<< \"\$lifted\" && grep -q 'calls=0 ' <<< \"\$lifted\" && grep -q 'this read of GitHub was not made' <<< \"\$lifted\"" "$lifted"

d="$(clone broken merged-prs.sh)"
printf '%s\n' 'return 1' > "$d/payload/hooks/lib/gh-allowance.sh"
run_help "$d"
check "gh-allowance.sh that fails to load through merged-prs.sh is said, with how to restore it" \
  "[ '$help_rc' = 0 ] && grep -q 'gh-allowance.sh is in .* but did not load through lib/merged-prs.sh' <<< \"\$help_said\" && grep -q 'git checkout -- payload/hooks/lib/merged-prs.sh payload/hooks/lib/gh-allowance.sh' <<< \"\$help_said\"" "exit $help_rc: $help_said"
run_lifted "$d"
check "gh-allowance.sh that fails to load: a floor read is refused and gh is never asked" \
  "grep -q 'gha_gh=no' <<< \"\$lifted\" && grep -q 'first=1' <<< \"\$lifted\" && grep -q 'calls=0 ' <<< \"\$lifted\" && grep -q 'did not load' <<< \"\$lifted\"" "$lifted"

d="$(clone neither)"
run_help "$d"
check "with neither there claude-sync runs and says nothing about the floor, as before #5757" \
  "[ '$help_rc' = 0 ] && ! grep -q 'allowance floor' <<< \"\$help_said\"" "exit $help_rc: $help_said"
run_lifted "$d"
check "with neither there each read goes to gh as it always did" \
  "grep -q 'gha_gh=no' <<< \"\$lifted\" && grep -q 'first=0' <<< \"\$lifted\" && grep -q 'second=0' <<< \"\$lifted\" && grep -q 'calls=2 ' <<< \"\$lifted\"" "$lifted"

SB="$WORK/sync"; mkdir -p "$SB/bin"
export SYNC_REPO_SLUG="acme/widgets" SYNC_SEND_ROUTE=direct SYNC_RECONCILE_RETRY=0 SYNC_OWN_PUSH_ASK_EVERY=0
export SYNC_WATCH_PID_FILE="$WORK/watch.pid" SYNC_LAUNCHAGENTS="$WORK/no-agents"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
unset CLAUDECODE
FS_CALLS="$SB/gh-calls"; : > "$FS_CALLS"
cat > "$SB/bin/gh" <<STUBSYNC
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$FS_CALLS"
case "\${FS_RATE:-}:\$*" in
  1:*check-runs*) echo "gh: API rate limit exceeded for user ID 1. (HTTP 403)" >&2; exit 1 ;;
esac
case "\$*" in
  *check-runs*) echo success ;;
  */status*) echo read ;;
  *) exit 1 ;;
esac
STUBSYNC
chmod +x "$SB/bin/gh"
FL="$SB/floor-lost"; mkdir -p "$FL/payload/hooks"
cp "$SCRIPT" "$FL/claude-sync"
cp -R "$HERE/../payload/hooks/lib" "$FL/payload/hooks/lib"
cp "$HERE/../payload/hooks/check-home-paths.sh" "$FL/payload/hooks/check-home-paths.sh"
printf '%s\n' 'return 1' > "$FL/payload/hooks/lib/gh-allowance.sh"
WB="$SB/bare.git"; git init -q --bare -b main "$WB"
git clone -q "$WB" "$SB/repoA" 2>/dev/null; git clone -q "$WB" "$SB/repoB" 2>/dev/null
for mac in A B; do mkdir -p "$SB/home$mac/skills"; echo '{"hooks":{}}' > "$SB/home$mac/settings.json"; done
mkdir -p "$SB/homeA/skills/base"
printf -- '---\nname: base\ndescription: a fixture skill for the suite\n---\nstart\n' > "$SB/homeA/skills/base/SKILL.md"
sync_as(){
  local script="$1" mac="$2" cmd="$3"; shift 3
  env SYNC_GH="$SB/bin/gh" CLAUDE_HOME="$SB/home$mac" SYNC_REPO="$SB/repo$mac" SYNC_HOSTNAME="mac-$mac" "$@" bash "$script" "$cmd" 2>&1
}
publish(){
  local text="$1" ra="$SB/repoA"
  git -C "$ra" fetch -q origin 2>/dev/null
  git -C "$ra" reset -q --hard origin/main
  mkdir -p "$ra/payload/skills/base"
  printf -- '---\nname: base\ndescription: a fixture skill for the suite\n---\n%s\n' "$text" > "$ra/payload/skills/base/SKILL.md"
  git -C "$ra" add payload/skills/base/SKILL.md
  git -C "$ra" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "set the base skill to $text"
  git -C "$WB" fetch -q "$ra" refs/heads/main:refs/heads/main 2>/dev/null
}
applied(){ grep -qx "$1" "$SB/homeB/skills/base/SKILL.md" 2>/dev/null; }
sync_as "$SCRIPT" A sync > /dev/null
sync_as "$SCRIPT" B sync > /dev/null
check "(fixture) the second Mac holds what the first one sent" "applied start"

publish one
: > "$FS_CALLS"
o="$(sync_as "$FL/claude-sync" B sync SYNC_IN_WATCH=1)"
check "a tick whose gh-allowance.sh did not load asks GitHub for no verdict and applies nothing" \
  "! grep -q check-runs '$FS_CALLS' && ! applied one" "$o"
check "and it names the helper that did not load and how to restore it, not gh's login" \
  "grep -q 'passed its tests: lib/gh-allowance.sh is in .* but did not load through lib/merged-prs.sh' <<< \"\$o\" && grep -q 'restore them with git checkout -- payload/hooks/lib/merged-prs.sh payload/hooks/lib/gh-allowance.sh' <<< \"\$o\" && grep -q 'Once they are restored' <<< \"\$o\" && ! grep -qi 'check that gh is installed' <<< \"\$o\" && ! grep -q 'Nothing needs fixing on this Mac' <<< \"\$o\"" "$o"
o="$(sync_as "$FL/claude-sync" B status)"
check "status names the helper that did not load as why the verdict and the clone behind main were not read" \
  "grep -q 'behind main.*did not load through lib/merged-prs.sh.*until they are restored' <<< \"\$o\" && grep -q 'The cause, as the last run to try read it: lib/gh-allowance.sh is in' <<< \"\$o\" && ! grep -qi 'check that gh is installed' <<< \"\$o\"" "$o"
: > "$FS_CALLS"
o="$(sync_as "$SCRIPT" B sync SYNC_IN_WATCH=1)"
check "the same tick from a claude-sync whose floor loads reads the verdict and applies the green head" \
  "grep -q check-runs '$FS_CALLS' && applied one" "$o"
publish two
o="$(sync_as "$SCRIPT" B sync SYNC_IN_WATCH=1 FS_RATE=1)"
check "a tick whose floor loads but whose verdict read is rate limited still tells the person Nothing needs fixing on this Mac" \
  "! applied two && grep -q 'rate limit' <<< \"\$o\" && grep -q 'Nothing needs fixing on this Mac' <<< \"\$o\"" "$o"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
