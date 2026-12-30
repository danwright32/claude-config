#!/bin/bash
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
check(){
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the area check's kept reading could not be tested"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-area-check-kept-reading.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
EXPECTED=10

cat >"$TMP/run.mjs" <<'JS'
import { spawn, spawnSync } from 'node:child_process'
import * as fs from 'node:fs'
const { chmodSync, existsSync, mkdirSync, readFileSync, utimesSync, writeFileSync } = fs
const readdirSync = (d) => (existsSync(d) ? fs.readdirSync(d) : [])
const [root, base] = process.argv.slice(2)
const { KEEP_SCRIPT, KEPT_NONE, KEPT_SWEEP_MINUTES, LOOK_SCRIPT, keptName, keptText, readKept } = await import(`${root}/payload/mods/area-check/hooks/kept.ts`)
const { RULE_VERSION, rankingKey } = await import(`${root}/payload/mods/area-check/hooks/rules.ts`)
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${String(evidence).replace(/\s+/g, ' ').slice(0, 600)}`)
const unmeasured = (name, why) => console.log(`UNMEASURED\t${name}\t${why}`)
let n = 0
let k = 0
const REPO = 'dan/app'
const NAME = keptName(REPO)
const at = Date.now()
const reading = (sha, files = 3) => {
  const names = Array.from({ length: files }, (_, i) => `src/é${i}.ts`)
  return { key: rankingKey(REPO, sha, at), repo: REPO, rev: 'origin/main', rule: RULE_VERSION, at, sha, ranked: { top: [names[0]], facts: Object.fromEntries(names.map(f => [f, { net: 400, size: 1600, fixes: 0, rank: null }])) }, tracked: names }
}
const folder = () => `${base}/k${k++}/growth`
const bytes = (text) => Buffer.byteLength(text)
const keep = (d, text, want = bytes(text), script = KEEP_SCRIPT, name = NAME) =>
  spawnSync('/bin/sh', ['-c', script, 'area-check', d, name, String(want), String(KEPT_SWEEP_MINUTES)], { encoding: 'utf8', input: text })
const look = (d, name = NAME) => spawnSync('/bin/sh', ['-c', LOOK_SCRIPT, 'area-check', `${d}/${name}`], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
const shaOf = (d) => readKept(look(d).stdout, REPO).reading?.sha

{
  n++
  const d = folder()
  const none = look(d)
  const text = keptText(reading('aaaa11'))
  const r = keep(d, text)
  const back = look(d)
  say('a reading is written in a folder made for it, comes back byte for byte, and nothing kept is told apart from a failure', none.status === KEPT_NONE && r.status === 0 && back.status === 0 && back.stdout === text && readdirSync(d).join() === NAME, `${none.status} ${r.status} ${r.stderr} ${back.status}`)

  n++
  const newer = keptText(reading('bbbb22'))
  const r2 = keep(d, newer)
  say('a newer reading takes the place of the one before it', r2.status === 0 && shaOf(d) === 'bbbb22' && readdirSync(d).length === 1, `${r2.status} ${r2.stderr} ${readdirSync(d)}`)

  n++
  const cut = keptText(reading('cccc33'))
  const r3 = keep(d, cut.slice(0, 80), bytes(cut))
  say('a write cut short leaves the reading before it as it was, says so, and leaves nothing beside it', r3.status !== 0 && r3.stderr.includes('80 of its') && shaOf(d) === 'bbbb22' && readdirSync(d).length === 1, `${r3.status} ${r3.stderr} ${readdirSync(d)}`)

  n++
  const big = keptText(reading('dddd44', 4000))
  const r4 = keep(d, big, bytes(big), `ulimit -f 8\n${KEEP_SCRIPT}`)
  say('a write the disk has no room for leaves the reading before it as it was', r4.status !== 0 && shaOf(d) === 'bbbb22' && readdirSync(d).length === 1, `${r4.status} ${r4.stderr} ${readdirSync(d)}`)
}
{
  n++
  const d = folder()
  const texts = Array.from({ length: 12 }, (_, i) => keptText(reading(`${String(i).padStart(2, '0')}abcd`, 3000)))
  keep(d, texts[0])
  let torn = 0
  let looks = 0
  const all = texts.map(text => new Promise(done => {
    const c = spawn('/bin/sh', ['-c', KEEP_SCRIPT, 'area-check', d, NAME, String(bytes(text)), String(KEPT_SWEEP_MINUTES)], { stdio: ['pipe', 'ignore', 'pipe'] })
    c.on('close', done)
    c.stdin.on('error', () => {})
    c.stdin.end(text)
  }))
  let running = true
  const ended = Promise.all(all).then(codes => { running = false; return codes })
  while (running) {
    looks++
    if (!texts.includes(look(d).stdout)) torn++
    await new Promise(r => setImmediate(r))
  }
  const codes = await ended
  say('twelve sessions writing at once leave one whole reading, and no look between sees part of one', codes.every(c => c === 0) && torn === 0 && looks > 0 && texts.includes(look(d).stdout) && readdirSync(d).length === 1, `codes ${codes} torn ${torn} of ${looks} ${readdirSync(d)}`)
}
{
  n++
  const d = folder()
  mkdirSync(d, { recursive: true })
  const old = new Date(Date.now() - (KEPT_SWEEP_MINUTES + 60) * 60_000)
  const recent = new Date(Date.now() - (KEPT_SWEEP_MINUTES - 60) * 60_000)
  for (const [name, when] of [['gone%2Fone.json', old], ['gone%2Fone.json.123.tmp', old], ['live%2Fone.json', recent], ['notes.txt', old]]) {
    writeFileSync(`${d}/${name}`, 'x')
    utimesSync(`${d}/${name}`, when, when)
  }
  writeFileSync(`${d}/../log.jsonl`, 'x')
  utimesSync(`${d}/../log.jsonl`, old, old)
  const r = keep(d, keptText(reading('aaaa11')))
  say('a write removes readings and leftovers two days old, and nothing else', r.status === 0 && readdirSync(d).sort().join() === [NAME, 'live%2Fone.json', 'notes.txt'].sort().join() && existsSync(`${d}/../log.jsonl`), `${r.status} ${r.stderr} ${readdirSync(d)}`)
}
{
  n++
  const d = folder()
  mkdirSync(`${d}/${NAME}`, { recursive: true })
  const l = look(d)
  const r = keep(d, keptText(reading('aaaa11')))
  say('a folder in the place of the reading is a failure for the look and for the write', l.status === 1 && l.stderr.includes('not a file') && r.status !== 0 && readdirSync(`${d}/${NAME}`).length === 0 && readdirSync(d).length === 1, `${l.status} ${l.stderr} ${r.status} ${r.stderr}`)
}
{
  const d = folder()
  keep(d, keptText(reading('aaaa11')))
  const isRoot = typeof process.getuid === 'function' && process.getuid() === 0
  n++
  if (isRoot) unmeasured('a reading that cannot be opened is a failure, never nothing kept', 'running as root, which reads any file')
  else {
    if (!existsSync(d)) mkdirSync(d, { recursive: true })
    if (!existsSync(`${d}/${NAME}`)) writeFileSync(`${d}/${NAME}`, '')
    chmodSync(`${d}/${NAME}`, 0)
    const l = look(d)
    chmodSync(`${d}/${NAME}`, 0o644)
    say('a reading that cannot be opened is a failure, never nothing kept', l.status !== 0 && l.status !== KEPT_NONE && l.stderr.includes('Permission denied'), `${l.status} ${l.stderr}`)
  }
  n++
  if (isRoot) unmeasured('a folder that cannot be written fails the write and keeps the reading before it', 'running as root, which writes any folder')
  else {
    chmodSync(d, 0o555)
    const r = keep(d, keptText(reading('bbbb22')))
    chmodSync(d, 0o755)
    say('a folder that cannot be written fails the write and keeps the reading before it', r.status !== 0 && shaOf(d) === 'aaaa11', `${r.status} ${r.stderr}`)
  }
}
{
  n++
  const sync = readFileSync(`${root}/claude-sync`, 'utf8')
  const { DIR_SHOWN } = await import(`${root}/payload/mods/area-check/hooks/prline.ts`)
  say('the folder the readings are kept in is outside ~/.claude and named nowhere in the sync', DIR_SHOWN === '~/.claude-area-check' && !sync.includes('.claude-area-check'), DIR_SHOWN)
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT" "$TMP" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the kept reading checks ran under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
      UNMEASURED) seen=$((seen + 1)); echo "SUITE-PART-UNMEASURED $name: $evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
