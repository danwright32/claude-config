#!/bin/bash
# Every key the bigger is better guard writes to its store has a removal rule (claude-config#5555).
# The store holds a fixed number of characters and refuses every write once it is full, so a kind of
# record with no rule fills it for good. The keys are read out of the mod's own source, never from a
# list kept here, and the rules from payload/mods/bigger-is-better/hooks/settled.ts itself.
#   - Every text in the hooks that could be a store key (a constant holding "word:" or "word:word",
#     a constant named as a key, the head of a template that begins "word:") falls under a rule of
#     the table, or is one of the few named here as what a pass is for, which is hashed into a key
#     and is never one itself.
#   - Every rule of the table is for a key the hooks still spell, so the table holds no rule for a
#     record nothing writes, but for one marked as retired.
#   - No hook calls the store's own write or removal but store-calls.ts, and only versions.ts and
#     settled.ts import its unchecked writers, so no write can go round the check of the table.
#   - A write to a key with no rule throws before the store is asked.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the bigger is better guard's store keys could not be read"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-store-keys.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=5

cat >"$TMP/run.mjs" <<'JS'
import { readdirSync, readFileSync } from 'node:fs'
const [hooks] = process.argv.slice(2)
const S = await import(`${hooks}/settled.ts`)
const V = await import(`${hooks}/versions.ts`)
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
let n = 0
const files = readdirSync(hooks).filter(f => f.endsWith('.ts')).sort()
const source = Object.fromEntries(files.map(f => [f, readFileSync(`${hooks}/${f}`, 'utf8')]))

// What a pass is for, spelled with a colon as a key is: each is hashed into the key of its pass.
const SUBJECTS = { 'issue:': 'the subject of a pass for an issue', 'tree:': 'the subject of a result kept for a checkout', 'pairing:': 'the subject of a pass a pairing gave' }
const found = new Map()
const note = (text, file) => found.set(text, [...(found.get(text) ?? []), file])
for (const [file, text] of Object.entries(source)) {
  for (const m of text.matchAll(/const [A-Za-z_]+ = '([A-Za-z][A-Za-z-]*:[A-Za-z-]*)'/g)) note(m[1], file)
  for (const m of text.matchAll(/const [A-Z_]+_KEY = '([^']+)'/g)) note(m[1], file)
  for (const m of text.matchAll(/`([A-Za-z][A-Za-z-]*:)\$\{/g)) note(m[1], file)
}
{
  n++
  const bare = [...found].filter(([text]) => S.ruleOf(text) === undefined && !(text in SUBJECTS)).map(([text, at]) => `${text} (${[...new Set(at)].join(', ')})`)
  say('every text in the hooks that could be a store key falls under a removal rule in settled.ts', found.size >= 15 && bare.length === 0, `found=${found.size} with no rule: ${bare.join(' | ')}`)
}
{
  n++
  const idle = Object.keys(SUBJECTS).filter(s => !found.has(s) || S.ruleOf(s) !== undefined)
  say('each text named here as what a pass is for is still spelled in the hooks and is under no rule', idle.length === 0, idle.join(' | '))
}
{
  n++
  const dead = S.REMOVAL_RULES.filter(r => r.kind !== 'retired' && !found.has(r.key)).map(r => r.key)
  const said = S.REMOVAL_RULES.filter(r => typeof r.when !== 'string' || r.when.length < 20 || !['archived when settled', 'archived with its offer', 'never', 'removed'].includes(r.removal)).map(r => r.key)
  say('every rule of the table is for a key the hooks still spell, and says how and when a record under it leaves', S.REMOVAL_RULES.length >= 15 && dead.length === 0 && said.length === 0, `rules=${S.REMOVAL_RULES.length} spelled nowhere: ${dead.join(' | ')} says too little: ${said.join(' | ')}`)
}
{
  n++
  const raw = Object.entries(source).filter(([file, text]) => file !== 'store-calls.ts' && /\$\.store\.(set|delete)\(/.test(text)).map(([file]) => file)
  const unchecked = Object.entries(source)
    .filter(([file, text]) => !['versions.ts', 'settled.ts', 'store-calls.ts'].includes(file) && [...text.matchAll(/import \{([^}]*)\} from '\.\/store-calls\.ts'/g)].some(m => /\b(wrote|wroteAt)\b/.test(m[1])))
    .map(([file]) => file)
  const calls = (source['store-calls.ts'].match(/\$\.store\.(set|delete)\(/g) ?? []).length
  say("no hook calls the store's own write or removal but store-calls.ts, and only versions.ts and settled.ts import its unchecked writers", calls >= 2 && raw.length === 0 && unchecked.length === 0, `calls in store-calls.ts=${calls} raw in: ${raw.join(', ')} unchecked writers imported by: ${unchecked.join(', ')}`)
}
{
  n++
  let asked = 0
  const $ = { store: { set: async () => { asked++; return {} } }, clock: { now: async () => 0 }, session: { id: async () => 's1' }, state: { get: async () => ({ value: undefined }), set: async () => undefined } }
  const thrown = async (write) => { try { await write(); return '' } catch (err) { return String(err?.message ?? err) } }
  const put = await thrown(() => V.put($, 'mystery:1', { v: 1 }))
  const set = await thrown(() => V.setAt($, 'mystery', { v: 1 }, 0))
  const known = await thrown(() => V.put($, 'offer:o1', { v: 1 }))
  say('a write to a key with no removal rule throws before the store is asked, and a write to a key with one reaches the store', put.includes('has no removal rule') && set.includes('has no removal rule') && known === '' && asked === 1, `put=${put.slice(0, 120)} set=${set.slice(0, 120)} known=${known.slice(0, 160)} asked=${asked}`)
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods/bigger-is-better/hooks" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the store keys were read under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure.
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
