#!/bin/bash
# The bigger is better guard's look at a session's process (claude-config#4582), run by a REAL
# /bin/sh and a real ps, with the script imported from payload/mods/bigger-is-better/hooks/asking.ts
# itself, never a copy. The mod's own tests run with no shell, so they answer for this script with
# a fake (processLook in tests/world.ts); this suite holds the script to what that fake assumes.
#   - With no process named, it names its own parent, the program that started it, and that
#     process's start, and exits 0: that parent is the session's process when a hook runs it
#     (payload/mods/bigger-is-better/tests/measured-4582.txt).
#   - For a process that is running, it names that process and its start, and exits 0; the start
#     is the same on every look, and the same whatever zone and locale the caller has.
#   - For a process that has ended, it names that process, prints no start and nothing on stderr,
#     and exits 1, which is what the guard reads as the dialog no longer counting.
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
  echo "FAIL: node is not installed, so the bigger is better guard's process look could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
if [ ! -x /bin/ps ]; then
  echo "FAIL: /bin/ps is not there, and the guard's process look runs it by that path"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-asking.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=5

cat >"$TMP/run.mjs" <<'JS'
import { spawn, spawnSync } from 'node:child_process'
const [askingPath] = process.argv.slice(2)
const { PROCESS_SCRIPT } = await import(askingPath)
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
let n = 0
// The look as the guard runs it, with the same argv: the script, the name $0 takes, then the process.
const look = (pid, env) => spawnSync('/bin/sh', ['-c', PROCESS_SCRIPT, 'bigger-is-better', ...(pid === undefined ? [] : [String(pid)])], { encoding: 'utf8', ...(env === undefined ? {} : { env }) })
const lines = (r) => r.stdout.split('\n')
const startOf = (r) => lines(r).slice(1).join(' ').replace(/\s+/g, ' ').trim()
const shown = (r) => `exit=${r.status} stdout=${JSON.stringify(r.stdout)} stderr=${JSON.stringify(r.stderr)}`
// A start as ps words one in the C locale: day, month, date, time, year.
const START = /^[A-Z][a-z]{2} [A-Z][a-z]{2} \d{1,2} \d{2}:\d{2}:\d{2} \d{4}$/

{
  // spawnSync starts /bin/sh as a child of this node process, so its parent is process.pid.
  n++
  const r = look()
  say('with no process named, the look names its own parent and that process start, and exits 0',
    r.status === 0 && lines(r)[0] === String(process.pid) && START.test(startOf(r)) && r.stderr === '',
    `node=${process.pid} ${shown(r)}`)
}
const child = spawn('/bin/sleep', ['30'], { stdio: 'ignore' })
try {
  {
    n++
    const a = look(child.pid)
    const b = look(child.pid)
    say('for a process that is running, the look names it and its start, exits 0, and gives the same start on a second look',
      a.status === 0 && lines(a)[0] === String(child.pid) && START.test(startOf(a)) && a.stderr === '' && startOf(b) === startOf(a),
      `pid=${child.pid} first: ${shown(a)} second: ${shown(b)}`)
  }
  {
    // Two sessions started from shells with different zones and locales must word one start alike.
    n++
    const plain = look(child.pid)
    const other = look(child.pid, { ...process.env, TZ: 'Asia/Tokyo', LC_ALL: 'fr_FR.UTF-8', LANG: 'fr_FR.UTF-8' })
    say('the start the look gives does not change with the zone and the locale of whoever runs it',
      plain.status === 0 && other.status === 0 && startOf(other) === startOf(plain),
      `plain: ${shown(plain)} other: ${shown(other)}`)
  }
} finally {
  child.kill('SIGKILL')
}
{
  // A process this run started and waited for has ended, and no other can have its number yet
  // unless the system wrapped round its numbers in these few milliseconds.
  n++
  const ended = spawnSync('/usr/bin/true')
  const r = look(ended.pid)
  say('for a process that has ended, the look names it, prints no start and nothing on stderr, and exits 1',
    ended.status === 0 && r.status === 1 && r.stdout === `${ended.pid}\n` && r.stderr === '',
    `pid=${ended.pid} ${shown(r)}`)
}
{
  // The killed sleep, once reaped, reads as ended too: the case a session that died with its
  // dialog up leaves behind.
  n++
  await new Promise(resolve => (child.exitCode !== null || child.signalCode !== null ? resolve() : child.once('exit', resolve)))
  const r = look(child.pid)
  say('a running process that is then killed reads as ended on the next look',
    r.status === 1 && r.stdout === `${child.pid}\n` && r.stderr === '',
    `pid=${child.pid} ${shown(r)}`)
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods/bigger-is-better/hooks/asking.ts" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the process look ran under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
