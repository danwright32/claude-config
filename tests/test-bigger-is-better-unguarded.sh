#!/bin/bash
# The two shell calls behind the bigger is better guard's naming of the sessions it is not loaded in
# (claude-config#4185), run by a REAL /bin/sh on throwaway folders, each imported from the mod's own
# hooks (records.ts and unguarded.ts), never a copy. The mod's own tests run with no shell, so they
# answer for these calls with a fake (tests/world.ts); this suite holds the calls to what that fake
# assumes.
#   - The read of the sessions' records prints each record on a line of its own, though Claude Code
#     writes one with no line end, prints nothing for a folder that is not there or holds none, and
#     fails on a record it cannot read.
#   - The search of the events files names a session that has a line of its own there, written as
#     the mod writes one, in the file being written to or in one a rotation moved aside. It names
#     none that only another session's line mentions, and none with no line at all. A file it
#     cannot read fails the call, so a session whose lines were not read never passes for one that
#     wrote none.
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
  echo "FAIL: node is not installed, so the bigger is better guard's calls could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-unguarded.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
EXPECTED=9

cat >"$TMP/run.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { mkdirSync, writeFileSync, chmodSync } from 'node:fs'
const [recordsPath, unguardedPath, base] = process.argv.slice(2)
const R = await import(recordsPath)
const U = await import(unguardedPath)
let n = 0
const say = (name, ok, evidence) => {
  n += 1
  console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
}
const unmeasured = (name, why) => {
  n += 1
  console.log(`UNMEASURED\t${name}\t${why}`)
}
const run = argv => spawnSync(argv[0], argv.slice(1), { encoding: 'utf8' })
const shown = r => `exit=${r.status} out=${JSON.stringify(r.stdout)} err=${JSON.stringify(r.stderr)}`
const isRoot = process.getuid?.() === 0
const at = Date.UTC(2026, 11, 2, 15, 0, 0)
// A line as the mod writes one, by its own lineOf.
const line = (session, rest = {}) => JSON.stringify(R.lineOf('loaded', at, session, false, rest)) + '\n'

// ---- The records of the sessions open on a Mac ----
const records = argvDir => run(['/bin/sh', '-c', U.SESSION_RECORDS_SCRIPT, 'bigger-is-better', argvDir])
{
  const d = `${base}/sessions`
  mkdirSync(d, { recursive: true })
  // Claude Code writes a record on one line with no line end; a key file sits beside each.
  writeFileSync(`${d}/500.json`, JSON.stringify({ pid: 500, sessionId: 'old-1', procStart: 'Mon Nov 30 14:05:00 2026', kind: 'interactive' }))
  writeFileSync(`${d}/501.json`, JSON.stringify({ pid: 501, sessionId: 'kept-2', procStart: 'Tue Dec  1 09:00:00 2026', kind: 'interactive' }) + '\n')
  writeFileSync(`${d}/500.abc.key`, 'not a record')
  const r = records(d)
  const read = U.sessionsIn(R.linesIn(r.stdout).lines)
  say('the read of the sessions records prints each record on a line of its own, whether or not its file ends in one, and leaves every other file out',
    r.status === 0 && r.stdout.split('\n').filter(Boolean).length === 2 && read.unread === 0 && read.sessions.map(s => `${s.id}:${s.pid}:${s.started}`).join(' ') === 'old-1:500:Mon Nov 30 14:05:00 2026 kept-2:501:Tue Dec 1 09:00:00 2026',
    shown(r))
  const none = records(`${base}/no-such-folder`)
  mkdirSync(`${base}/empty`, { recursive: true })
  const empty = records(`${base}/empty`)
  say('a folder that is not there, and one that holds no record, each print nothing and exit 0', none.status === 0 && none.stdout === '' && empty.status === 0 && empty.stdout === '', `${shown(none)} ${shown(empty)}`)
  if (isRoot) unmeasured('a record that cannot be read fails the read', 'the suite runs as root, which reads every file')
  else {
    chmodSync(`${d}/501.json`, 0o000)
    const r2 = records(d)
    say('a record that cannot be read fails the read', r2.status !== 0, shown(r2))
    chmodSync(`${d}/501.json`, 0o600)
  }
}

// ---- Which sessions the events files hold a line of ----
{
  const d = `${base}/record`
  mkdirSync(`${d}/rotated`, { recursive: true })
  const seen = sessions => run(R.seenArgv(d, sessions))
  const names = r => r.stdout.split('\n').filter(Boolean).join(' ')
  const before = seen(['old-1'])
  say('with no events file at all the search names no session and exits 0', before.status === 0 && before.stdout === '', shown(before))
  writeFileSync(`${d}/events.jsonl`, line('here-1') + line('other-9', { named: [{ id: 'old-1' }], asking: { session: 'old-1' } }) + 'not json\n')
  writeFileSync(`${d}/rotated/2026-12-01T10-00-00-000Z-kept-2.events.jsonl`, line('kept-2') + line('here-1'))
  const r = seen(['old-1', 'here-1', 'kept-2', 'never-3'])
  say('a session with a line of its own in the file being written to is named', r.status === 0 && names(r).split(' ').includes('here-1'), shown(r))
  say('a session whose only line is in a file a rotation moved aside is named', r.status === 0 && names(r).split(' ').includes('kept-2'), shown(r))
  say('a session that only another session\'s line mentions, and one with no line, are not named, and each session is named once', r.status === 0 && names(r) === 'here-1 kept-2', shown(r))
  const part = seen(['here'])
  say('a session whose id only begins another session\'s id is not named', part.status === 0 && part.stdout === '', shown(part))
  if (isRoot) unmeasured('an events file that cannot be read fails the search', 'the suite runs as root, which reads every file')
  else {
    chmodSync(`${d}/rotated/2026-12-01T10-00-00-000Z-kept-2.events.jsonl`, 0o000)
    const r2 = seen(['kept-2'])
    say('an events file that cannot be read fails the search, and names no session', r2.status !== 0 && r2.stdout === '', shown(r2))
    chmodSync(`${d}/rotated/2026-12-01T10-00-00-000Z-kept-2.events.jsonl`, 0o600)
  }
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods/bigger-is-better/hooks/records.ts" "$ROOT/payload/mods/bigger-is-better/hooks/unguarded.ts" "$TMP" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the calls ran under node" "exit=$rc out=$out"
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
  # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
