#!/usr/bin/env bash
# Holds the prompt cache length both Macs share: payload/settings.shared.json sets promptCacheTtl to
# 1h, a pull writes it into settings.json, and nothing else about the cache can travel that way
# (claude-config#4409).
#
# WHY. Claude Code's prompt caching page (read 2026-12-04, not measured here) says the main
# conversation stays on the 1 hour cache only inside the plan's included usage, and drops to
# 5 minutes on usage credits unless promptCacheTtl (or the variable
# CLAUDE_CODE_PROMPT_CACHE_TTL) asks for 1h. A session paused for more than 5 minutes then pays to
# write its whole conversation again. A variable on a headless launch ranks above the setting, so
# launches that set 5m keep it; Claude Code older than 2.1.242 ignores the key.
#
# THE RULES. The shared file's promptCacheTtl is "1h", "5m" or null, and null deletes the key from
# settings.json, the one way back since a shared top level key is otherwise never deleted. Any other
# value refuses the whole file. subagentPromptCacheTtl is refused by name, since a subagent stays on
# the 5 minute cache.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }

SCRIPT="$ROOT/claude-sync"
SETTINGS="$ROOT/payload/settings.shared.json"
SHARED_JSON="$(cat "$SETTINGS")"

# ---- The repository's own shared file ----
[ "$(jq -c '.promptCacheTtl' "$SETTINGS" 2>/dev/null)" = '"1h"' ] && ok \
  || bad "payload/settings.shared.json sets promptCacheTtl to $(jq -c '.promptCacheTtl' "$SETTINGS" 2>/dev/null), not \"1h\", so neither Mac's main conversation is pinned to the 1 hour cache"
jq -e 'has("subagentPromptCacheTtl")' "$SETTINGS" >/dev/null 2>&1 \
  && bad "payload/settings.shared.json carries subagentPromptCacheTtl, which would move every subagent onto the 1 hour cache" || ok

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.cachettl.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-shared-prompt-cache-ttl: refusing to run: the throwaway directory came back as '$WORK'." >&2
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$((fail + 1))"
    exit 1 ;;
esac
trap 'rm -rf "$WORK"' EXIT
# Every file seam claude-sync honours, pointed inside WORK, as tests/test-claude-sync.sh does, so
# nothing here can reach this Mac's own config, log, notifier, GitHub or Claude Code.
export SYNC_CLONE_REGISTRY="$WORK/no-such-directory/clone-registry" SYNC_ZSHRC="$WORK/zshrc-guard"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root" SYNC_NO_SEND_TESTS=1 SYNC_NO_HOOK_TESTS=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here" SYNC_WATCH_PID_FILE="$WORK/watch-pid-guard"
export SYNC_HOLD_FILE="$WORK/hold-guard" SYNC_RETIRED_FILE="$WORK/retired-guard" SYNC_LOG_FILE="$WORK/sync-log-guard"
export SYNC_GH="$WORK/no-such-gh-here" SYNC_CLAUDE_BIN="$WORK/no-such-claude-here"
export SYNC_LAUNCHAGENTS="$WORK/launchagents-guard" SYNC_MANAGED_SETTINGS="$WORK/managed-settings-guard.json"
export SYNC_PS_FIXTURE="$WORK/ps-guard" SYNC_NO_NOTIFY=1
mkdir -p "$SYNC_SCRATCH_ROOT"; printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"; : > "$SYNC_PS_FIXTURE"

OWN='{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash x.sh"}]}]},"model":"opus","env":{"MY_OWN":"1"}}'
fixture(){ # $1 name  $2 shared settings JSON  $3 the Mac's settings.json -> sets R (repo) and H (home)
  R="$WORK/$1-repo"; H="$WORK/$1-home"
  git init -q "$R"; mkdir -p "$R/payload" "$H"
  printf '%s\n' "$2" > "$R/payload/settings.shared.json"
  printf '%s\n' "$3" > "$H/settings.json"
}
pull(){ CLAUDE_HOME="$H" SYNC_REPO="$R" SYNC_NO_GIT=1 bash "$SCRIPT" pull 2>&1 || true; }
ttl(){ jq -c 'if has("promptCacheTtl") then .promptCacheTtl else "ABSENT" end' "$H/settings.json" 2>/dev/null; }
without_ttl(){ jq -cS 'del(.promptCacheTtl)' "$1" 2>/dev/null; }
printf '%s\n' "$OWN" > "$WORK/own.json"

# test: the repository's shared file lands promptCacheTtl 1h in settings.json and leaves the Mac's own settings
fixture real "$SHARED_JSON" "$OWN"
out="$(pull)"
[ "$(ttl)" = '"1h"' ] && ok \
  || bad "the shared promptCacheTtl lands in settings.json: after a pull it is $(ttl); the pull said: $(grep -i -e 'settings.shared.json' -e 'promptCacheTtl' <<< "$out")"
[ "$(jq -c '[.model, .env.MY_OWN]' "$H/settings.json" 2>/dev/null)" = '["opus","1"]' ] && ok \
  || bad "the shared promptCacheTtl lands without touching the Mac's own settings: model or env.MY_OWN changed"
named(){ grep -q -E "shared settings: ([^)]*, )?promptCacheTtl$1[,)]" <<< "$2"; }
named '' "$out" && ok || bad "the shared promptCacheTtl lands and the pull names it as written; the pull said: $(grep -i 'shared settings' <<< "$out")"
sum="$(cksum < "$H/settings.json")"
out2="$(pull)"
[ "$(cksum < "$H/settings.json")" = "$sum" ] && ok || bad "a second pull with promptCacheTtl already 1h rewrote settings.json"
named '' "$out2" && bad "a second pull claims to have written promptCacheTtl again" || ok

# test: 5m lands as 5m, over a Mac's own 1h
fixture five '{"promptCacheTtl": "5m"}' '{"model":"opus","promptCacheTtl":"1h"}'
pull >/dev/null
[ "$(ttl)" = '"5m"' ] && ok || bad "a shared promptCacheTtl of 5m lands as 5m: settings.json holds $(ttl)"

# test: a value other than 1h, 5m or null refuses the whole file, naming promptCacheTtl
for c in 'hour:"1 hour"' 'upper:"1H"' 'minutes:"60m"' 'tenm:"10m"' 'empty:""' 'number:3600' 'bool:true' 'list:["1h"]' 'object:{"ttl":"1h"}'; do
  name="${c%%:*}"; val="${c#*:}"
  fixture "bad-$name" "{\"ultracode\": true, \"promptCacheTtl\": $val}" "$OWN"
  sum="$(cksum < "$H/settings.json")"
  out="$(pull)"
  [ "$(cksum < "$H/settings.json")" = "$sum" ] && ok \
    || bad "a bad promptCacheTtl refuses the whole file: $val ($name) was written, or ultracode with it"
  grep -q -E 'refused settings\.shared\.json because .*promptCacheTtl is ' <<< "$out" && ok \
    || bad "a bad promptCacheTtl is refused by name: the refusal of $val ($name) does not say promptCacheTtl is wrong; the pull said: $(grep -i 'settings.shared.json' <<< "$out")"
done

# test: null removes promptCacheTtl from settings.json and nothing else
fixture remove '{"promptCacheTtl": null}' '{"model":"opus","promptCacheTtl":"1h","env":{"MY_OWN":"1"}}'
printf '%s\n' '{"model":"opus","promptCacheTtl":"1h","env":{"MY_OWN":"1"}}' > "$WORK/before.json"
out="$(pull)"
[ "$(ttl)" = '"ABSENT"' ] && ok \
  || bad "a shared promptCacheTtl of null removes the key from settings.json: it still holds $(ttl); the pull said: $(grep -i -e 'settings.shared.json' -e 'promptCacheTtl' <<< "$out")"
[ "$(without_ttl "$H/settings.json")" = "$(without_ttl "$WORK/before.json")" ] && ok \
  || bad "a shared promptCacheTtl of null changes nothing in settings.json but that key"
named ' removed' "$out" && ok || bad "a shared promptCacheTtl of null is named as removed by the pull"
# null where the key is already absent leaves the file byte for byte.
fixture removeabsent '{"promptCacheTtl": null}' "$OWN"
sum="$(cksum < "$H/settings.json")"
pull >/dev/null
[ "$(cksum < "$H/settings.json")" = "$sum" ] && ok \
  || bad "a shared promptCacheTtl of null rewrote a settings.json that never held the key"

# test: subagentPromptCacheTtl is refused by name, whatever its value, and nothing is written
for c in 'five:"5m"' 'hour:"1h"' 'null:null'; do
  name="${c%%:*}"; v="${c#*:}"
  fixture "sub-$name" "{\"ultracode\": true, \"promptCacheTtl\": \"1h\", \"subagentPromptCacheTtl\": $v}" "$OWN"
  sum="$(cksum < "$H/settings.json")"
  out="$(pull)"
  [ "$(cksum < "$H/settings.json")" = "$sum" ] && ok \
    || bad "subagentPromptCacheTtl refuses the whole file: with it at $v settings.json was written"
  grep -q -E 'subagentPromptCacheTtl is never shared' <<< "$out" && ok \
    || bad "subagentPromptCacheTtl is refused by name, saying it is never shared: with it at $v the pull said: $(grep -i 'settings.shared.json' <<< "$out")"
done

echo "test-shared-prompt-cache-ttl: $pass passed, $fail failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
