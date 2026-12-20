#!/bin/bash
# Tests for tools/check-mod-registry-caller.sh (claude-config#4476): no mod can read a list from the
# session registry that names no session as the caller's. Each way of undoing that is built as a
# fixture and seen to fail (L1); then the real mods are checked, and must hold at least one reader,
# so a tree the tool cannot find readers in never passes as nothing to check (L98). The last case
# puts the registry's old contract back over a copy of the real mods and expects every real reader
# named, which is what the tool said of the tree before #4476.
# Run at the opening check whenever a branch changes a file under payload/mods, which this suite
# reads whole without naming the file changed (lib/pr-opening-check.sh, claude-config#5482).
OPENING_CHECK_WHEN_CHANGED="payload/mods/"
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
CHECK="$ROOT/tools/check-mod-registry-caller.sh"
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-mod-registry-caller.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

GOOD_CONTRACT='selfId: string'
GOOD_REGISTRY='const out: SessionsList = { open: [], closed: [], unreadable: [], selfId }'
GOOD_READER='export const others = async ($: EngineInterface) => { const list = await $.sessions.list(); return list.open.filter(o => o.sessionId !== list.selfId) }'

# A mods folder with the registry and one reader. Its arguments, in order: the folder, the contract's
# selfId line, the line of the registry's code that gives selfId, the reader's code.
mods(){
  mkdir -p "$1/session-registry/.claude-plugin" "$1/session-registry/types" "$1/session-registry/hooks" "$1/reader/.claude-plugin" "$1/reader/hooks"
  printf '{ "name": "session-registry" }\n' > "$1/session-registry/.claude-plugin/plugin.json"
  printf '{ "name": "reader" }\n' > "$1/reader/.claude-plugin/plugin.json"
  {
    printf 'export type SessionsList = {\n  open: { sessionId: string }[]\n'
    printf '  /** Once declared as selfId: string | null, which let a list name no session. */\n'
    printf '  %s\n}\n' "$2"
  } > "$1/session-registry/types/index.d.ts"
  {
    printf '// The list once gave selfId: rec?.sessionId ?? null from a module with no record.\n'
    printf 'const selfId = await asker()\n%s\n' "$3"
  } > "$1/session-registry/hooks/register.ts"
  printf '%s\n' "$4" > "$1/reader/hooks/register.ts"
}
run(){ out="$(bash "$CHECK" "$1" 2>&1)"; code=$?; }
# $1 = name  $2 = the exit code expected  $3 = a pattern its output must hold
expect(){
  if [ "$code" -eq "$2" ] && printf '%s' "$out" | grep -q -E -- "$3"; then check "$1" ok; else check "$1" "exit $code: $out"; fi
}

mods "$TMP/good" "$GOOD_CONTRACT" "$GOOD_REGISTRY" "$GOOD_READER"
run "$TMP/good"
expect "a registry that always names the caller passes, its reader counted" 0 '1 mods read selfId at 1 places \(reader\)'

mods "$TMP/nullable" 'selfId: string | null' "$GOOD_REGISTRY" "$GOOD_READER"
run "$TMP/nullable"
expect "a contract that lets selfId be null fails" 1 "session-registry/types/index.d.ts:4: the registry's contract declares .selfId: string \| null."
expect "and every reader is named as able to read no id" 1 'reader/hooks/register.ts:1: reader can read a selfId that names no session'

mods "$TMP/optional" 'selfId?: string' "$GOOD_REGISTRY" "$GOOD_READER"
run "$TMP/optional"
expect "a contract that makes selfId optional fails" 1 "the registry's contract declares .selfId\?: string."

mods "$TMP/undeclared" 'self: string' "$GOOD_REGISTRY" "$GOOD_READER"
run "$TMP/undeclared"
expect "a contract with no selfId fails" 1 "the registry's contract declares selfId 0 times"

mods "$TMP/gives-null" "$GOOD_CONTRACT" 'const out = { open: [], selfId: rec?.sessionId ?? null }' "$GOOD_READER"
run "$TMP/gives-null"
expect "the registry giving selfId as a value that can be absent fails, by file and line" 1 'session-registry/hooks/register.ts:3: the registry gives selfId on a line with'

mods "$TMP/forced" "$GOOD_CONTRACT" 'const out = { open: [], selfId: rec!.sessionId }' "$GOOD_READER"
run "$TMP/forced"
expect "the registry forcing selfId past the type check fails" 1 'session-registry/hooks/register.ts:3: the registry gives selfId on a line with .!.'

mods "$TMP/cast" "$GOOD_CONTRACT" 'const out = { open: [], selfId: rec.sessionId as string }' "$GOOD_READER"
run "$TMP/cast"
expect "the registry casting selfId fails" 1 'the registry gives selfId on a line with .as.'

mods "$TMP/private-type" "$GOOD_CONTRACT" "$GOOD_REGISTRY" 'type Mine = { open: unknown[]; selfId: string | null }
export const me = (list: Mine) => list.selfId'
run "$TMP/private-type"
expect "a reader typing selfId as nullable for itself fails" 1 'reader/hooks/register.ts:1: reader declares selfId in a type of its own'

mods "$TMP/private-optional" "$GOOD_CONTRACT" "$GOOD_REGISTRY" 'type Mine = { selfId?: string }
export const me = (list: Mine) => list.selfId'
run "$TMP/private-optional"
expect "a reader typing selfId as optional for itself fails" 1 'reader/hooks/register.ts:1: reader declares selfId in a type of its own'

mods "$TMP/through-cast" "$GOOD_CONTRACT" "$GOOD_REGISTRY" 'type Reg = { list: () => Promise<{ selfId: string }> }
export const me = async ($: unknown) => (await ($ as unknown as { sessions: Reg }).sessions.list()).selfId'
run "$TMP/through-cast"
expect "a reader reaching sessions through a cast fails" 1 'reader/hooks/register.ts:2: reader reads selfId and reaches sessions through a cast'

# A reader's contract of its own is read too, not only its hooks.
mods "$TMP/own-contract" "$GOOD_CONTRACT" "$GOOD_REGISTRY" "$GOOD_READER"
mkdir -p "$TMP/own-contract/reader/types"
printf 'export type Seen = { selfId: string | undefined }\n' > "$TMP/own-contract/reader/types/index.d.ts"
run "$TMP/own-contract"
expect "a reader's own contract declaring selfId as absent fails" 1 'reader/types/index.d.ts:1: reader declares selfId in a type of its own'

# What it leaves alone: a comment or a text that names the old shape, and a test's stand in.
mods "$TMP/said-only" "$GOOD_CONTRACT" "$GOOD_REGISTRY" "// selfId: string | null was the old contract
const told = 'selfId: null'
$GOOD_READER"
mkdir -p "$TMP/said-only/reader/tests"
printf 'const world = { selfId: null as string | null }\n' > "$TMP/said-only/reader/tests/register.test.ts"
run "$TMP/said-only"
expect "a comment, a text and a test naming the old shape are left alone" 0 '1 mods read selfId at 1 places'

mods "$TMP/no-reader" "$GOOD_CONTRACT" "$GOOD_REGISTRY" 'export const nothing = 1'
run "$TMP/no-reader"
expect "a tree in which no mod reads selfId is nothing checked, never a pass" 2 'no mod in .* reads selfId'

mods "$TMP/no-contract" "$GOOD_CONTRACT" "$GOOD_REGISTRY" "$GOOD_READER"
rm "$TMP/no-contract/session-registry/types/index.d.ts"
run "$TMP/no-contract"
expect "a registry with no contract is its own exit code" 2 'is missing, so there is no registry contract'

run "$TMP/absent"
expect "a missing folder is its own exit code" 2 'is not a folder'

# The real mods: at least one reader, and none able to read a list that names no session.
run "$ROOT/payload/mods"
expect "no real mod can read a list that names no session" 0 '^check-mod-registry-caller: [1-9][0-9]* mods read selfId at [1-9][0-9]* places'
real_readers="$(printf '%s' "$out" | sed -n 's/.*places (\(.*\)), and none.*/\1/p' | tr -d ' ' | tr ',' '\n')"

# The contract as it was before #4476, over a copy of the real mods (their tests left out): every
# real reader is then named, one finding each at least.
if command -v rsync >/dev/null 2>&1 && rsync -a --exclude tests --exclude node_modules "$ROOT/payload/mods/" "$TMP/real/" 2>/dev/null; then
  sed -i.bak 's/^  selfId: string$/  selfId: string | null/' "$TMP/real/session-registry/types/index.d.ts"
  run "$TMP/real"
  expect "the old contract over the real mods fails" 1 "the registry's contract declares .selfId: string \| null."
  missing=""
  for m in $real_readers; do
    printf '%s' "$out" | grep -q -E "^check-mod-registry-caller: $m/[^ ]*: $m can read a selfId that names no session" || missing="$missing $m"
  done
  [ -n "$real_readers" ] && [ -z "$missing" ] && check "and names every real reader" ok || check "and names every real reader" "readers '$real_readers', not named:$missing: $out"
else
  check "the old contract over the real mods fails" "the real mods could not be copied with rsync, so this was not measured"
fi

[ -x "$CHECK" ] && check "tools/check-mod-registry-caller.sh is executable" ok || check "tools/check-mod-registry-caller.sh is executable" "not executable"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
