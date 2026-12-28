#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
_suite_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_suite_root/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$_suite_root/tests/claude-sync-suite-alone.sh" || {
  echo "FAIL: $(basename "$0"): tests/claude-sync-suite-alone.sh is missing, so this suite cannot run its checks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
HERE="$_suite_root/tests"
SCRIPT="$_suite_root/claude-sync"
export SCRIPT
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_CLONE_REGISTRY="$WORK/clone-registry"; : > "$SYNC_CLONE_REGISTRY"
export SYNC_ZSHRC="$WORK/zshrc" SYNC_HOLD_FILE="$WORK/hold" SYNC_RETIRED_FILE="$WORK/retired"
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_NOTIFY=1
export SYNC_REPO_SLUG="acme/widgets" SYNC_SEND_ROUTE=direct SYNC_RECONCILE_RETRY=0 SYNC_OWN_PUSH_ASK_EVERY=0
export SYNC_WATCH_PID_FILE="$WORK/watch.pid" SYNC_LAUNCHAGENTS="$WORK/no-agents"

section "== claude-sync keeps the GitHub allowance floor only when its helper loads, and says so when it does not (claude-config#5757) =="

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
  sed -n '/^FLOOR_RESTORE=/p;/^FLOOR_UNLOADED=/p;/^floor_lib(){/,/^}/p;/^floor_lost(){/,/^}/p;/^floor_gh(){/,/^}/p;/^floor_gh_run(){/,/^}/p' "$SCRIPT" 2>/dev/null
  printf '%s\n' \
    'floor_gh 0 api repos/acme/widgets/commits/abc/status >/dev/null 2>"$FLOOR_ERR"; echo "first=$?"' \
    'floor_gh 0 api repos/acme/widgets/commits/def/status >/dev/null 2>>"$FLOOR_ERR"; echo "second=$?"' \
    'if declare -F gha_gh >/dev/null; then echo "loaded_here=yes"; else echo "loaded_here=no"; fi' \
    'if [ -n "${FLOOR_SWAP:-}" ]; then' \
    '  cp "$FLOOR_SWAP" "$SYNC_SELF_PAYLOAD/hooks/lib/gh-allowance.sh"' \
    '  floor_gh 0 api repos/acme/widgets/commits/fed/status >/dev/null 2>>"$FLOOR_ERR"; echo "swapped=$?"' \
    'fi'
} > "$LIFTED"
lifted_heads="$(grep -c -E '^(FLOOR_RESTORE=.*|FLOOR_UNLOADED=.*|floor_lib[(][)][{]|floor_lost[(][)][{]|floor_gh[(][)][{]|floor_gh_run[(][)][{])$' "$LIFTED")"
check "(fixture) the floor's loader, its cause and its two readers were lifted out of claude-sync" "[ '$lifted_heads' = 6 ]" "$(cat "$LIFTED")"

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
  help_said="$(CLAUDE_HOME="$d/home" SYNC_REPO="$d/repo" bash "$d/claude-sync" help 2>&1)"
  help_rc=$?
}
lifted=""
run_lifted(){
  local d="$1" swap="${2:-}"
  : > "$d/calls"; mkdir -p "$d/allowance"
  lifted="$(SYNC_SELF_PAYLOAD="$d/payload" FLOOR_CALLS="$d/calls" FLOOR_ERR="$d/err" FLOOR_SWAP="$swap" \
    GH_ALLOWANCE_STATE_DIR="$d/allowance" GHA_RUN=floor-helpers bash -u "$LIFTED" 2>&1)"
  lifted="$(tr '\n' ' ' <<< "$lifted") calls=$(grep -c call "$d/calls") said=$(tr '\n' ' ' < "$d/err")"
}
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\n" "$*" >> "$OC_GH_LOG"' \
  '[ -n "${OC_GH_ANSWER:-}" ] || exit 1' 'printf "%s\n" "$OC_GH_ANSWER"' \
  '[ -z "${OC_GH_BREAK:-}" ] || printf "%s\n" "return 1" > "$OC_GH_BREAK"' > "$WORK/fake-gh"
chmod +x "$WORK/fake-gh"
LIFTED_OC="$WORK/lifted-notice.sh"
{
  printf 'sync_gh(){ printf %%s "%s"; }\n' "$WORK/fake-gh"
  printf '%s\n' 'repo_slug(){ printf acme/widgets; }'
  sed -n '/^FLOOR_RESTORE=/p;/^FLOOR_UNLOADED=/p;/^floor_lib(){/,/^}/p;/^floor_lost(){/,/^}/p;/^OC_MERGED=""; OC_MERGED_READ=0$/p;/^other_clone_branch_notice(){/,/^}/p' "$SCRIPT" 2>/dev/null
  printf '%s\n' 'other_clone_branch_notice /work/other topic abc123 2 origin/main'
} > "$LIFTED_OC"
notice_heads="$(grep -c -E '^(FLOOR_RESTORE=.*|FLOOR_UNLOADED=.*|floor_lib[(][)][{]|floor_lost[(][)][{]|OC_MERGED=""; OC_MERGED_READ=0|other_clone_branch_notice[(][)][{].*)$' "$LIFTED_OC")"
check "(fixture) the other clone notice and the floor's loader were lifted out of claude-sync" "[ '$notice_heads' = 6 ]" "$(cat "$LIFTED_OC")"
notice=""; gh_calls=""
run_notice(){
  local d="$1"
  mkdir -p "$d/notice-allowance"; : > "$d/gh-calls"
  notice="$(SYNC_SELF_PAYLOAD="$d/payload" GH_ALLOWANCE_STATE_DIR="$d/notice-allowance" GHA_RUN=floor-helpers \
    OC_GH_LOG="$d/gh-calls" bash -u "$LIFTED_OC" 2>&1)"
  gh_calls="$(grep -c . "$d/gh-calls")"
}

d="$(clone both merged-prs.sh gh-allowance.sh)"
check "(fixture) the clone holds both helpers" \
  "[ -f '$d/payload/hooks/lib/gh-allowance.sh' ] && [ -f '$d/payload/hooks/lib/merged-prs.sh' ]"
run_help "$d"
check "with both there claude-sync help runs and says nothing about a helper that did not load" \
  "[ '$help_rc' = 0 ] && line_has \"\$help_said\" 'claude-sync' 'two-way sync of selected' && out_lacks \"\$help_said\" 'but did not (both )?load|is missing from'" "exit $help_rc: $help_said"
run_lifted "$d"
check "with both there the floor holds: an answer under it stops the next read before gh is asked" \
  "line_has \"\$lifted\" 'first=0' 'second=75' 'calls=1 '"
check "and each read loads the helper for itself, never into claude-sync's own shell" \
  "line_has \"\$lifted\" 'second=75' 'loaded_here=no'"
run_notice "$d"
check "the control: with both loaded and gh failing, the other clone notice says only that the read failed" \
  "line_has \"\$notice\" 'behind origin/main' 'whether its PR has merged could not be read' && out_lacks \"\$notice\" 'but did not (both )?load|is missing from'"
check "and the fake gh records the read it was asked for" "[ '$gh_calls' = 1 ]" "calls: $gh_calls"

d="$(clone landing-then-broken merged-prs.sh gh-allowance.sh)"
OC_GH_ANSWER="$(printf 'topic\tabc123\t77')" OC_GH_BREAK="$d/payload/hooks/lib/merged-prs.sh" run_notice "$d"
check "merged-prs.sh broken after the merged list was read: the notice keeps the caveat and names the helper, not a bare rebase" \
  "[ '$gh_calls' = 1 ] && line_has \"\$notice\" 'behind origin/main' 'It may be finished' 'are in .* but did not both load' 'Restore them with git checkout -- payload/hooks/lib/gh-allowance.sh payload/hooks/lib/merged-prs.sh'"

BROKEN="$WORK/broken-allowance.sh"; printf '%s\n' 'return 1' > "$BROKEN"
d="$(clone both-then-broken merged-prs.sh gh-allowance.sh)"
run_lifted "$d" "$BROKEN"
check "a helper broken on disk after a good read refuses the very next read in the same process" \
  "line_has \"\$lifted\" 'first=0' 'swapped=78' 'calls=1 ' 'gh-allowance.sh is in .* but did not load, so this read of GitHub was not made'"

d="$(clone only-allowance gh-allowance.sh)"
check "(fixture) the clone holds gh-allowance.sh and no merged-prs.sh" \
  "[ -f '$d/payload/hooks/lib/gh-allowance.sh' ] && [ ! -e '$d/payload/hooks/lib/merged-prs.sh' ]"
run_lifted "$d"
check "gh-allowance.sh without merged-prs.sh still keeps the floor, since only the merged list needs merged-prs.sh" \
  "line_has \"\$lifted\" 'first=0' 'second=75' 'calls=1 '"
run_notice "$d"
check "and the other clone notice names merged-prs.sh as missing and how to restore it" \
  "line_has \"\$notice\" 'behind origin/main' 'was not read, because lib/merged-prs.sh is missing from' 'Restore them with git checkout -- payload/hooks/lib/gh-allowance.sh payload/hooks/lib/merged-prs.sh'"

d="$(clone only-merged merged-prs.sh)"
check "(fixture) the clone holds merged-prs.sh and no gh-allowance.sh" \
  "[ -f '$d/payload/hooks/lib/merged-prs.sh' ] && [ ! -e '$d/payload/hooks/lib/gh-allowance.sh' ]"
run_notice "$d"
check "merged-prs.sh without gh-allowance.sh: the other clone notice asks GitHub nothing and names the missing helper" \
  "[ '$gh_calls' = 0 ] && line_has \"\$notice\" 'behind origin/main' 'was not read, because lib/gh-allowance.sh is missing from'" "calls: $gh_calls"

d="$(clone broken merged-prs.sh gh-allowance.sh)"
cp "$BROKEN" "$d/payload/hooks/lib/gh-allowance.sh"
run_help "$d"
check "a run that reads nothing from GitHub says nothing about a helper that would not load" \
  "[ '$help_rc' = 0 ] && line_has \"\$help_said\" 'claude-sync' 'two-way sync of selected' && out_lacks \"\$help_said\" 'but did not (both )?load|is missing from'" "exit $help_rc: $help_said"
run_notice "$d"
check "the other clone notice names the helper that did not load and how to restore it" \
  "line_has \"\$notice\" 'behind origin/main' 'was not read, because lib/gh-allowance.sh and lib/merged-prs.sh are in .* but did not both load' 'Restore them with git checkout -- payload/hooks/lib/gh-allowance.sh payload/hooks/lib/merged-prs.sh'"
run_lifted "$d" "$HERE/../payload/hooks/lib/gh-allowance.sh"
check "gh-allowance.sh that fails to load: a floor read is refused and gh is never asked" \
  "line_has \"\$lifted\" 'first=78' 'second=78' 'gh-allowance.sh is in .* but did not load, so this read of GitHub was not made'"
check "and once it is fixed on disk the next read in the same process keeps the floor and asks gh" \
  "line_has \"\$lifted\" 'second=78' 'swapped=0' 'calls=1 '"

d="$(clone neither)"
run_help "$d"
check "with neither there claude-sync help runs and says nothing about a helper that did not load, as before #5757" \
  "[ '$help_rc' = 0 ] && line_has \"\$help_said\" 'claude-sync' 'two-way sync of selected' && out_lacks \"\$help_said\" 'but did not (both )?load|is missing from'" "exit $help_rc: $help_said"
run_lifted "$d"
check "with neither there each read goes to gh as it always did" \
  "line_has \"\$lifted\" 'first=0' 'second=0' 'calls=2 '"

SB="$WORK/sync"; mkdir -p "$SB/bin"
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
  "line_has \"\$o\" 'passed its tests: lib/gh-allowance.sh is in .* but did not load,' 'restore them with git checkout -- payload/hooks/lib/gh-allowance.sh payload/hooks/lib/merged-prs.sh' 'Once they are restored' && out_lacks \"\$o\" 'check that gh is installed' i && out_lacks \"\$o\" 'Nothing needs fixing on this Mac'"
check "and its cost trend alarm read names the helper too, never that a later sync asks again" \
  "line_has \"\$o\" 'cost trend alarm is red on the shared commit' 'could not be read: lib/gh-allowance.sh is in .* but did not load' 'no sync reads it until they are restored with git checkout' && out_lacks \"\$o\" 'A later sync asks again'"
o="$(sync_as "$FL/claude-sync" B status)"
check "status names the helper that did not load as why the clone behind main was not read" \
  "line_has \"\$o\" 'behind main' 'gh-allowance.sh is in .* but did not load' 'until they are restored' && out_lacks \"\$o\" 'check that gh is installed' i"
check "and as the cause of the verdict it could not read" \
  "line_has \"\$o\" 'The cause, as the last run to try read it' 'lib/gh-allowance.sh is in .* but did not load'"
: > "$FS_CALLS"
o="$(sync_as "$SCRIPT" B sync SYNC_IN_WATCH=1)"
check "the same tick from a claude-sync whose floor loads reads the verdict and applies the green head" \
  "grep -q check-runs '$FS_CALLS' && applied one" "$o"
publish two
o="$(sync_as "$SCRIPT" B sync SYNC_IN_WATCH=1 FS_RATE=1)"
check "a tick whose floor loads but whose verdict read is rate limited still tells the person Nothing needs fixing on this Mac" \
  "! applied two && line_has \"\$o\" 'rate limit' 'Nothing needs fixing on this Mac'"

suite_alone_result
