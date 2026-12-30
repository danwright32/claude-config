#!/bin/bash
# The bigger is better guard's review (claude-config#4184): hooks/lib/bigger-is-better-review.mjs and
# the weekly line's hooks/lib/bigger-is-better-weekly.sh, run end to end under real node and a real
# shell on throwaway folders of invented lines, with a fixed clock. No check reads the real
# ~/.claude-bigger-is-better: every run names a folder of its own, or proves that a run naming none
# under a test run reads nothing. The counting itself is proved by the mod's tests/review.test.ts;
# this suite proves the reading, the printing, the exits, the week and the pairings file.
#   - The review prints each tally from a folder, counts a rotated events or errors file once, leaves out what
#     a day given with --since leaves out, and says a file it cannot read rather than counting it empty.
#   - A pairing with two picks prints as not yet measured and is not offered for exemption.
#   - The review and the weekly line write nothing into the folder they read.
#   - The committed pairings file reads, every entry in it carries the day Dan decided and its issue,
#     and a file whose entry has no day or no issue exempts nothing and is said.
#   - A clean week's line is nothing; a folder with no session start says the mod never started; the
#     line is said once and then not for a week; what cannot be built is said once a week.
#   - Every kind of line the review counts is written by some module of the mod, and the two it
#     prints as not measured are written by none. A kind counts as written where a module hands
#     it to the call that writes a line, never where its name is only an option value or a label.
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
  echo "FAIL: node is not installed, so the bigger is better guard's review could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-review.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
EXPECTED=33

cat >"$TMP/run.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { appendFileSync, chmodSync, cpSync, existsSync, mkdirSync, readFileSync, readdirSync, statSync, utimesSync, writeFileSync } from 'node:fs'
const [root, base] = process.argv.slice(2)
const MOD = `${root}/payload/mods/bigger-is-better`
const { ROTATE_BYTES, ROTATE_SCRIPT, lineOf, rotationStamp } = await import(`${MOD}/hooks/records.ts`)
const { COUNTED_KINDS, COUNTED_VERDICTS, NOT_WRITTEN_YET, PAIRING_OFFER_BAR, WEEKLY_STAMP, reviewLines, tally, weeklyLine } = await import(`${MOD}/hooks/review.ts`)
const { readPairings } = await import(`${MOD}/hooks/pairings-format-1.ts`)
const REVIEW = `${root}/payload/hooks/lib/bigger-is-better-review.mjs`
const WEEKLY = `${root}/payload/hooks/lib/bigger-is-better-weekly.sh`
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${String(evidence).replace(/\s+/g, ' ').slice(0, 900)}`)
const unmeasured = (name, why) => console.log(`UNMEASURED\t${name}\t${why}`)
let n = 0
let k = 0
const MIN = 60 * 1000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
const NOW = Date.UTC(2026, 11, 20, 15, 0, 0)
const rec = (kind, at, session, rest = {}) => JSON.stringify(lineOf(kind, at, session, false, rest))
const A = { kindOfWork: 'new feature', whatItIsFor: 'customer screen' }
const B = { kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' }
const C = { kindOfWork: 'bug fix', whatItIsFor: 'background job' }
const X = 'branch:/w/app#12-faster-report'
const W = 'branch:/w/app#15-tidy-imports'
const picked = (at, session, offer, pair, pick, recommended) => rec('picked', at, session, { offer, ...pair, picked: pick, recommended, label: 'a label', question: 'a question' })

const DECISIONS = [
  picked(NOW - 6 * DAY, 's0', 'oA1', A, 'asked', 'asked'),
  picked(NOW - 6 * DAY + MIN, 's0', 'oA2', A, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 2 * MIN, 's0', 'oA3', A, 'asked', 'bigger'),
  picked(NOW - 6 * DAY + 3 * MIN, 's0', 'oA4', A, 'bigger', 'bigger'),
  picked(NOW - 6 * DAY + 4 * MIN, 's0', 'oB1', B, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 5 * MIN, 's0', 'oB2', B, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 6 * MIN, 's0', 'oA6', A, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 7 * MIN, 's0', 'oA7', A, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 8 * MIN, 's0', 'oA8', A, 'asked', 'asked'),
  rec('offered', NOW - 5 * DAY + MIN, 's1', { offer: 'oA5', ...A, recommended: 'bigger' }),
  picked(NOW - 5 * DAY + 2 * MIN, 's1', 'oA5', A, 'bigger', 'bigger'),
  rec('claimed', NOW - 5 * DAY + 3 * MIN, 's1', { offer: 'oA5', subject: X, picked: 'bigger', ...A, lasting: true }),
  rec('result', NOW - 3 * DAY, 's1', { offer: 'oA5', label: 'measured', verdict: 'met', shipped: false, ...A, subject: X }),
  rec('exempt', NOW - 3 * DAY + MIN, 's2', { reason: 'small mechanical edit', why: 'tidying the imports', ...B, subject: W, lasting: true }),
  rec('owed', NOW - 2 * DAY, 's2', { owed: 'q1', owedKind: 'worded', about: 'a question two days old', subject: W, lasting: true }),
  rec('paired', NOW - 2 * DAY, 's2', { ...C, decided: '2026-12-10', issue: 4999, subject: 'branch:/w/app#16-night-job', lasting: true }),
]
const EVENTS = [
  ...['s0', 's1', 's2'].map((s, i) => rec('loaded', NOW - 6 * DAY - HOUR + i * MIN, s, { cwd: '/w/app' })),
  rec('refused', NOW - 5 * DAY - MIN, 's1', { offer: 'oA5', agent: null, problem: 'the bigger version states no ceiling' }),
  rec('would-have-held', NOW - 5 * DAY, 's1', { subject: X, tool: 'Edit', file: 'src/report.ts', why: 'no-pass', agent: null, ms: 12 }),
  rec('would-have-held', NOW - 3 * DAY, 's2', { subject: W, tool: 'Edit', file: 'src/imports.ts', why: 'no-pass', agent: null, ms: 30 }),
  rec('exemption-crossed', NOW - 3 * DAY + 10 * MIN, 's2', { subject: W, reason: 'small mechanical edit', files: 4, lines: 51, bar: { files: 3, lines: 30 } }),
  rec('unseen-change', NOW - 2 * DAY, 's2', { subject: W, tool: 'Bash', why: 'no-pass', count: 3, made: 3, first: 'src/a.ts', files: ['src/a.ts'], agent: null, ms: 40 }),
  rec('result-missing', NOW - DAY, 's0', { offer: 'oA4', by: 'github', subject: 'branch:/w/app#19-wide-table', pr: 41 }),
]
const ERRORS = [rec('error', NOW - 2 * DAY, 's2', { doing: 'write its loaded line', error: 'No space left on device' })]
const CLEAN_DECISIONS = [picked(NOW - DAY, 's1', 'oA1', A, 'asked', 'asked')]
const CLEAN_EVENTS = [rec('loaded', NOW - DAY, 's1', { cwd: '/w/app' })]
const text = lines => (lines.length ? lines.join('\n') + '\n' : '')
const read = lines => ({ state: 'read', texts: [text(lines)] })

const folder = (o = {}) => {
  const d = `${base}/r${k++}`
  mkdirSync(d, { recursive: true })
  if (o.decisions !== null) writeFileSync(`${d}/decisions.jsonl`, text(o.decisions ?? DECISIONS))
  if (o.events !== null) writeFileSync(`${d}/events.jsonl`, text(o.events ?? EVENTS))
  if (o.errors !== null) writeFileSync(`${d}/errors.jsonl`, text(o.errors ?? ERRORS))
  return d
}
// The environment of one run: nothing of the suite runner's that would decide the folder for it.
const envOf = (extra) => {
  const env = { ...process.env, ...extra }
  for (const name of Object.keys(env)) if (env[name] === undefined) delete env[name]
  return env
}
const BARE = { CLAUDE_SUITE_RUN_ID: undefined, CLAUDE_ISSUE_SPOOL_DIR: undefined, CLAUDE_BIGGER_IS_BETTER_DIR: undefined, CLAUDE_BIGGER_IS_BETTER_NOW: String(NOW) }
const review = (d, args = [], extra = {}, script = REVIEW) =>
  spawnSync('node', ['--experimental-strip-types', '--no-warnings', script, ...args], { encoding: 'utf8', env: envOf({ ...BARE, CLAUDE_BIGGER_IS_BETTER_DIR: d, ...extra }) })
const weekly = (d, what, now = NOW, extra = {}) =>
  spawnSync('/bin/bash', [WEEKLY, what], { encoding: 'utf8', env: envOf({ ...BARE, CLAUDE_BIGGER_IS_BETTER_DIR: d, CLAUDE_BIGGER_IS_BETTER_NOW: String(now), ...extra }) })
const shown = r => `exit=${r.status} out=${r.stdout} err=${r.stderr}`
const listing = d => {
  const out = []
  const walk = at => {
    for (const e of readdirSync(at, { withFileTypes: true }).sort((a, b) => (a.name < b.name ? -1 : 1))) {
      const f = `${at}/${e.name}`
      const s = statSync(f)
      out.push(`${f.slice(d.length)} ${e.isDirectory() ? 'dir' : `${s.size} ${s.mtimeMs}`}`)
      if (e.isDirectory()) walk(f)
    }
  }
  if (existsSync(d)) walk(d)
  return out.join('\n')
}
const restricts = file => {
  chmodSync(file, 0o000)
  try {
    readFileSync(file)
    return false
  } catch {
    return true
  }
}
const NONE = { pairings: [] }

// ---- The review ----
{
  const d = folder()
  const before = listing(d)
  const r = review(d)
  const want = reviewLines(tally({ decisions: read(DECISIONS), events: read(EVENTS), errors: read(ERRORS) }, NONE, { now: NOW })).join('\n') + '\n'
  n++; say('the review of a folder prints what the mod counts from the same lines, and exits 0', r.status === 0 && r.stdout === want, `${shown(r)} want=${want}`)
  const each = [
    'The mod loaded in 3 session starts.',
    '  Held: 0.',
    '  Would have held, recording only: 2.',
    '    then an offer and a pick before the claim (a catch): 1',
    '    then a claim of an offer picked earlier (a late claim): 0',
    '    then an exemption that stayed under its bar (a false hold): 0',
    '    then an exemption that crossed its bar: 1',
    '  Offers refused: 1, in 1 run. Followed by an accepted offer in that session (a catch): 1. Never followed: 0.',
    '  Offers wrongly refused: not measured (no line records one).',
    '  new feature, customer screen: 8 picks. Asked for 6, bigger 2, no bigger version confirmed 0. Followed the recommendation in 7 of 8 (bigger against it 0, asked for against it 1). Bigger picks: ceiling met 1, short 0, not judged 0, still pending 0, no result yet 1.',
    '  Left out of the picks: 0 releases, 0 seeded passes, 0 picks whose job was offered again.',
    '  By reason: small mechanical edit 1.',
    '  Crossed their bar: 1.',
    '  None is exempt.',
    '  1 job went through under an exemption that is no longer in the file.',
    '  Changes seen only afterwards: 1 time, 3 files.',
    '  Questions owed to Dan and unanswered: 1 (1 for over a day), and 0 not yet due.',
    '  Merges of a bigger pick with no result: 1.',
    '  Judgement time: 3 timed calls, median 30 ms, 9 in 10 within 40 ms, longest 40 ms. A call is timed only where it wrote a would have held line or a change seen afterwards.',
    "  Errors of the mod's own: 1.",
  ]
  const printed = r.stdout.split('\n')
  const absent = each.filter(l => !printed.includes(l))
  n++; say('the review prints each tally the phase names, by its own line', absent.length === 0, `not printed: ${absent.join(' | ')} in ${r.stdout}`)
  const two = `  upkeep, config and tooling: not yet measured (2 picks, under the bar of ${PAIRING_OFFER_BAR.picks}).`
  n++; say('a pairing with two picks prints as not yet measured', printed.includes(two), r.stdout)
  const offered = printed.filter(l => l.includes('"asking":"exempt"'))
  n++; say('and only a pairing at or over the bar is offered for exemption', offered.length === 1 && offered[0].includes('"kindOfWork":"new feature"') && !r.stdout.includes('"kindOfWork":"upkeep"'), offered.join(' | ') || r.stdout)
  const names = ['/w/app', 'faster-report', 'tidy-imports', 'tidying', 'No space left', 'a question two days old', 'src/', 'oA5']
  n++; say('the printed review holds no path, branch, offer or words a record carried', r.status === 0 && r.stdout.includes('Picks by pairing') && names.every(x => !r.stdout.includes(x)), `${names.filter(x => r.stdout.includes(x)).join(' ')} ${shown(r)}`)
  const w = weekly(d, 'line')
  n++; say('the review and the weekly line write nothing into the folder they read', listing(d) === before && w.status === 0 && w.stdout !== '', `before=${before} after=${listing(d)} weekly=${shown(w)}`)
}
{
  // A real rotation moves the events file aside; lines written afterwards land in a new one.
  const d = folder()
  const moved = spawnSync('/bin/sh', ['-c', ROTATE_SCRIPT, 'bigger-is-better', d, rotationStamp(NOW - 4 * DAY, 's1'), '10', 'events.jsonl'], { encoding: 'utf8' })
  appendFileSync(`${d}/events.jsonl`, text([rec('loaded', NOW - HOUR, 's3', { cwd: '/w/app' })]))
  const r = review(d)
  const rotated = existsSync(`${d}/rotated`) ? readdirSync(`${d}/rotated`) : []
  n++; say('events a rotation moved aside are counted with the ones written since, each once', moved.status === 0 && rotated.length === 1 && r.status === 0 && r.stdout.includes('The mod loaded in 4 session starts.') && r.stdout.includes(`${EVENTS.length + 1} events lines`), `rotation=${shown(moved)} rotated=${rotated} ${shown(r)}`)

  // Since a day: older lines are left out, and a file rotated before that day is not opened.
  const since = review(d, ['--since', '2026-12-18'])
  n++; say('a review since a day leaves out what was written before it', since.status === 0 && since.stdout.includes(', since 2026-12-18.') && since.stdout.includes('The mod loaded in 1 session start.'), shown(since))
  if (!restricts(`${d}/rotated/${rotated[0]}`)) {
    unmeasured('a rotated file that cannot be read is said', 'chmod does not restrict this user')
    unmeasured('a review since a day does not open a file rotated before it', 'chmod does not restrict this user')
    n += 2
  } else {
    const all = review(d)
    n++; say('a rotated file that cannot be read is said and the review exits 1, never counting it as empty', all.status === 1 && all.stdout.includes('NOT COUNTED: the events file could not be read (EACCES)'), shown(all))
    const later = review(d, ['--since', '2026-12-18'])
    n++; say('a review since a day does not open a file rotated before it', later.status === 0 && !later.stdout.includes('NOT COUNTED'), shown(later))
  }
}
{
  const failed = at => rec('error', at, 's2', { doing: 'write its loaded line', error: 'No space left on device' })
  const d = folder({ decisions: CLEAN_DECISIONS, events: CLEAN_EVENTS, errors: [failed(NOW - 9 * DAY), failed(NOW - 3 * DAY), failed(NOW - 2 * DAY)] })
  const before = weekly(d, 'line')
  const moved = spawnSync('/bin/sh', ['-c', ROTATE_SCRIPT, 'bigger-is-better', d, rotationStamp(NOW - DAY, 's1'), '10', 'errors.jsonl'], { encoding: 'utf8' })
  const rotated = existsSync(`${d}/rotated`) ? readdirSync(`${d}/rotated`) : []
  const after = weekly(d, 'line')
  appendFileSync(`${d}/errors.jsonl`, text([failed(NOW - HOUR)]))
  const next = weekly(d, 'line')
  const counts = [before, after, next].map(r => /this Mac: (\d+) errors? of its own/.exec(r.stdout)?.[1])
  n++; say('#5606: the weekly line counts the errors of its week the same before and after a rotation moves their file aside, and the next error on top', moved.status === 0 && rotated.length === 1 && rotated[0].endsWith('.errors.jsonl') && !before.stdout.includes('rotated') && after.stdout.includes('kept in ~/.claude-bigger-is-better/errors.jsonl or, once that file was moved aside, in ~/.claude-bigger-is-better/rotated.') && counts.join() === '2,2,3', `counts=${counts} rotation=${shown(moved)} rotated=${rotated} before=${shown(before)} after=${shown(after)} next=${shown(next)}`)
  const r = review(d)
  n++; say('#5606: the whole review counts every error, the ones in a file moved aside included, each once', r.status === 0 && r.stdout.includes("  Errors of the mod's own: 4.") && r.stdout.includes('The mod loaded in 1 session start.'), shown(r))
  if (rotated.length !== 1 || !restricts(`${d}/rotated/${rotated[0]}`)) unmeasured('#5606: a rotated errors file that cannot be read is said', 'there is none, or chmod does not restrict this user')
  else {
    const unread = weekly(d, 'line')
    say('#5606: a rotated errors file that cannot be read is said by the weekly line, never counted as empty', unread.stdout.includes('its errors file could not be read (EACCES)') && !unread.stdout.includes('of its own'), shown(unread))
  }
  n++
}
{
  const d = folder()
  if (!restricts(`${d}/decisions.jsonl`)) {
    unmeasured('a decisions file that cannot be read is said', 'chmod does not restrict this user')
    n++
  } else {
    const r = review(d)
    const w = weekly(d, 'line')
    n++; say('a decisions file that cannot be read is said by the review, with exit 1, and by the weekly line', r.status === 1 && r.stdout.includes('NOT COUNTED: the decisions file could not be read (EACCES)') && w.stdout.includes('its decisions file could not be read (EACCES)'), `${shown(r)} weekly=${shown(w)}`)
  }
}
{
  const r = review(`${base}/nothing-here`)
  n++; say('with no record file at all the review says the mod has never started', r.status === 0 && r.stdout === 'Bigger is better review\nNo record file is in ~/.claude-bigger-is-better: the mod has never started on this Mac.\n', shown(r))
  const d = folder()
  const refused = [review(d, ['--since', 'last week']), review(d, ['--everything']), review(d, [], { CLAUDE_BIGGER_IS_BETTER_NOW: 'soon' }), review('records')]
  n++; say('a day that is none, an argument it does not know, a clock that is no number and a folder that is no absolute path each exit 2 and print no tally', refused.every(r => r.status === 2 && r.stdout === '' && r.stderr.trim() !== ''), refused.map(shown).join(' || '))
}
{
  // Under a test run with no folder named, HOME's folder is never read.
  const home = `${base}/home${k++}`
  mkdirSync(`${home}/.claude-bigger-is-better`, { recursive: true })
  writeFileSync(`${home}/.claude-bigger-is-better/events.jsonl`, text(EVENTS))
  const held = { HOME: home, CLAUDE_BIGGER_IS_BETTER_DIR: undefined, CLAUDE_SUITE_RUN_ID: 'a-suite-run' }
  const r = review(undefined, [], held)
  const w = weekly(undefined, 'line', NOW, held)
  const s = weekly(undefined, 'sent', NOW, held)
  n++; say('under a test run with no folder named, the review refuses and the weekly line says and writes nothing', r.status === 2 && r.stdout === '' && w.status === 0 && w.stdout === '' && s.status === 0 && !existsSync(`${home}/.claude-bigger-is-better/${WEEKLY_STAMP}`), `${shown(r)} weekly=${shown(w)} sent=${shown(s)}`)
  const spool = weekly(undefined, 'line', NOW, { HOME: home, CLAUDE_BIGGER_IS_BETTER_DIR: undefined, CLAUDE_ISSUE_SPOOL_DIR: `${base}/spool` })
  n++; say('and the same with the issue spool pointed at a throwaway folder', spool.status === 0 && spool.stdout === '', shown(spool))
  // With neither, the folder beside HOME's .claude is the one read, and the one stamped.
  const bare = { HOME: home, CLAUDE_BIGGER_IS_BETTER_DIR: undefined }
  const first = weekly(undefined, 'line', NOW, bare)
  const sent = weekly(undefined, 'sent', NOW, bare)
  const again = weekly(undefined, 'line', NOW + HOUR, bare)
  const stamp = existsSync(`${home}/.claude-bigger-is-better/${WEEKLY_STAMP}`) ? readFileSync(`${home}/.claude-bigger-is-better/${WEEKLY_STAMP}`, 'utf8') : null
  n++; say('with no folder named and no test run, the shell and the script read and stamp the same folder under HOME', first.stdout.includes('1 exemption that grew past its bar') && sent.status === 0 && stamp === String(NOW) && again.status === 0 && again.stdout === '', `first=${shown(first)} sent=${shown(sent)} stamp=${stamp} again=${shown(again)}`)
}

// ---- The pairings file ----
const dated = list => list.filter(p => !/^\d{4}-\d{2}-\d{2}$/.test(String(p.decided)) || !Number.isInteger(p.issue) || p.issue < 1)
const tree = pairings => {
  const t = `${base}/tree${k++}`
  mkdirSync(`${t}/payload/hooks/lib`, { recursive: true })
  mkdirSync(`${t}/payload/mods/bigger-is-better`, { recursive: true })
  mkdirSync(`${t}/payload/mods/area-check`, { recursive: true })
  cpSync(REVIEW, `${t}/payload/hooks/lib/bigger-is-better-review.mjs`)
  cpSync(`${MOD}/hooks`, `${t}/payload/mods/bigger-is-better/hooks`, { recursive: true, dereference: true })
  cpSync(`${root}/payload/mods/area-check/hooks`, `${t}/payload/mods/area-check/hooks`, { recursive: true, dereference: true })
  writeFileSync(`${t}/payload/mods/bigger-is-better/pairings.json`, pairings)
  return `${t}/payload/hooks/lib/bigger-is-better-review.mjs`
}
{
  const committed = readPairings(readFileSync(`${MOD}/pairings.json`, 'utf8'))
  n++; say('R12: the committed pairings file reads, and every entry in it carries the day Dan decided and its issue', 'pairings' in committed && dated(committed.pairings).length === 0, JSON.stringify(committed))
  const entry = { ...C, decided: '2026-12-10', issue: 4999 }
  const fileOf = (...entries) => JSON.stringify({ v: 1, pairings: entries })
  const { decided: _d, ...noDay } = entry
  const { issue: _i, ...noIssue } = entry
  const faults = [readPairings(fileOf(noDay)), readPairings(fileOf(noIssue)), readPairings(fileOf(entry, { ...entry, kindOfWork: 'upkeep', decided: 'last week' }))]
  n++; say('R12: a pairings file whose entry has no day, no issue, or a day that is none does not read at all', faults.every(f => 'unread' in f) && 'pairings' in readPairings(fileOf(entry)), JSON.stringify(faults))
  const d = folder()
  const good = review(d, [], {}, tree(fileOf(entry)))
  const line = '  bug fix, background job, decided 2026-12-10 (issue #4999): 1 job let through. To have Dan asked whether to switch it back: load mcp__bigger-is-better__pairing with ToolSearch, then call it with {"kindOfWork":"bug fix","whatItIsFor":"background job","asking":"switch back"}'
  n++; say('R12: the review prints each exempt pairing with its day, its issue, the jobs it let through and the call that asks Dan again', good.status === 0 && good.stdout.split('\n').includes(line) && !good.stdout.includes('None is exempt'), shown(good))
  const bad = review(d, [], {}, tree(fileOf(noDay)))
  n++; say('R12, R13: with an entry that has no day the review says the file does not read, prints no pairing as exempt, and exits 1', bad.status === 1 && bad.stdout.includes('  NOT READ: the pairings file does not read (') && !bad.stdout.includes('let through. To have Dan asked'), shown(bad))
}

// ---- The weekly line ----
{
  const clean = folder({ decisions: CLEAN_DECISIONS, events: CLEAN_EVENTS, errors: null })
  const r = weekly(clean, 'line')
  n++; say('R13: a clean week prints no weekly line', r.status === 0 && r.stdout === '' && r.stderr === '', shown(r))
  const never = [weekly(`${base}/nothing-here`, 'line'), weekly(folder({ decisions: CLEAN_DECISIONS, events: null, errors: null }), 'line')]
  n++; say('R13: with no record of a session start, in no folder or in a folder with no events file, the weekly line says the mod never started', never.every(r => r.status === 0 && r.stdout.startsWith('Bigger is better guard, the last 7 days on this Mac: the mod never started here:')), never.map(shown).join(' || '))

  const d = folder()
  const want = weeklyLine({ decisions: read(DECISIONS), events: read(EVENTS), errors: read(ERRORS) }, NOW)
  const first = weekly(d, 'line')
  n++; say('the weekly line names errors, questions unanswered, merges with no result and exemptions over their bar, as the mod words them', first.status === 0 && first.stdout.trim() === want && want.includes('1 error of its own') && want.includes('1 question it owes you unanswered for over a day') && want.includes('1 merge of a bigger pick with no result recorded') && want.includes('1 exemption that grew past its bar'), `${shown(first)} want=${want}`)
  const unsent = weekly(d, 'line', NOW + HOUR)
  const sent = weekly(d, 'sent', NOW + HOUR)
  const stamp = existsSync(`${d}/${WEEKLY_STAMP}`) ? readFileSync(`${d}/${WEEKLY_STAMP}`, 'utf8') : null
  const within = weekly(d, 'line', NOW + 6 * DAY)
  n++; say('a line not yet sent is said again, and once it is sent nothing is said for a week', unsent.stdout === first.stdout && sent.status === 0 && stamp === String(NOW + HOUR) && within.status === 0 && within.stdout === '', `unsent=${shown(unsent)} sent=${shown(sent)} stamp=${stamp} within=${shown(within)}`)
  appendFileSync(`${d}/errors.jsonl`, text([rec('error', NOW + 2 * DAY, 's4', { doing: 'write its loaded line', error: 'No space left on device' })]))
  appendFileSync(`${d}/events.jsonl`, text([rec('loaded', NOW + 2 * DAY, 's4', { cwd: '/w/app' })]))
  const later = weekly(d, 'line', NOW + 10 * DAY + HOUR)
  n++; say('the next line covers everything since the last one went out, however long ago', later.status === 0 && later.stdout.startsWith('Bigger is better guard, the last 10 days on this Mac: 1 error of its own'), shown(later))
}
{
  // What cannot be built is said, once a week: a clock that is no number makes the script exit 2.
  const d = folder()
  const said = weekly(d, 'line', 'soon')
  const sent = weekly(d, 'sent', 'soon')
  const quiet = weekly(d, 'line', 'soon')
  const old = (Date.now() - 8 * DAY) / 1000
  if (existsSync(`${d}/${WEEKLY_STAMP}`)) utimesSync(`${d}/${WEEKLY_STAMP}`, old, old)
  const back = weekly(d, 'line', 'soon')
  const words = "The bigger is better guard's weekly line could not be built (its runner exited 2"
  n++; say('R13: a line that cannot be built is said with why, not again within the week, and again after it', said.status === 0 && said.stdout.startsWith(words) && sent.status === 0 && quiet.stdout === '' && back.stdout.startsWith(words), `said=${shown(said)} sent=${shown(sent)} quiet=${shown(quiet)} back=${shown(back)}`)
  const system = spawnSync('/bin/sh', ['-c', 'command -v node'], { encoding: 'utf8', env: { PATH: '/usr/bin:/bin' } })
  if (system.status === 0) {
    unmeasured('R13: with no node the weekly line says so', 'node is in /usr/bin or /bin here, so a PATH without it cannot be made')
    n++
  } else {
    const none = weekly(folder(), 'line', NOW, { PATH: '/usr/bin:/bin' })
    n++; say('R13: with no node the weekly line says it could not be built', none.status === 0 && none.stdout.startsWith("The bigger is better guard's weekly line could not be built (node is not installed)"), shown(none))
  }
}

// ---- What the review counts from ----
{
  const hooks = readdirSync(`${MOD}/hooks`).filter(f => f.endsWith('.ts') && f !== 'review.ts')
  const sources = hooks.map(f => readFileSync(`${MOD}/hooks/${f}`, 'utf8'))
  // The kinds a module hands to a call that writes a line, `event($, kind, ...)`,
  // `lineFor($, kind, ...)` or `logged($, file, kind, ...)`: each quoted name in that argument.
  const writtenIn = texts => {
    const named = new Set()
    for (const s of texts)
      for (const m of s.matchAll(/(?<![\w$.])(?:(?:event|lineFor)\(\s*\$\s*,|logged\(\s*\$\s*,\s*[^,]+,)\s*([^,]*?)\s*,/g))
        for (const q of m[1].matchAll(/'([^']+)'/g)) named.add(q[1])
    return kind => named.has(kind)
  }
  const written = writtenIn(sources)
  // A kind's name used as an option value, a label or a refusal's reason is no line of that kind.
  const planted = writtenIn(["await refused($, 'result', 'claimed', 'No.')\nconst x = { kind: 'error' }\nawait event($, 'loaded', { cwd })"])
  n++; say(
    'a kind is counted as written only where a module hands it to the call that writes a line, never where its name is an option value, a label or a reason',
    planted('loaded') && !planted('result') && !planted('claimed') && !planted('error'),
    `read as written: loaded=${planted('loaded')} result=${planted('result')} claimed=${planted('claimed')} error=${planted('error')}`,
  )
  const kinds = [...COUNTED_KINDS.decisions, ...COUNTED_KINDS.events, ...COUNTED_KINDS.errors]
  const orphans = kinds.filter(kind => !NOT_WRITTEN_YET.includes(kind) && !written(kind))
  const early = NOT_WRITTEN_YET.filter(written)
  const results = readFileSync(`${MOD}/hooks/results.ts`, 'utf8')
  const verdicts = COUNTED_VERDICTS.filter(v => !results.includes(`'${v}'`))
  n++; say(
    'every kind of line the review counts is named by a module that writes lines, the kinds it prints as not measured by none, and every verdict it counts by the results module',
    kinds.length > 0 && orphans.length === 0 && early.length === 0 && verdicts.length === 0,
    `counted and written nowhere: [${orphans}] printed as not measured and now written, so take it out of NOT_WRITTEN_YET: [${early}] verdicts results.ts does not name: [${verdicts}]`,
  )
}

// ---- An events file at the size the mod rotates at ----
{
  const one = rec('would-have-held', NOW - DAY, 's1', { subject: X, tool: 'Edit', file: 'src/report.ts', why: 'no-pass', agent: null, ms: 12 })
  const count = Math.ceil(ROTATE_BYTES / (one.length + 1))
  const d = folder({ events: [rec('loaded', NOW - DAY, 's1', { cwd: '/w/app' }), ...Array(count).fill(one)] })
  const size = statSync(`${d}/events.jsonl`).size
  const timed = fn => {
    const t = process.hrtime.bigint()
    const r = fn()
    return { r, ms: Number((process.hrtime.bigint() - t) / 1000000n) }
  }
  const full = timed(() => review(d))
  const line = timed(() => weekly(d, 'line'))
  console.log(`NOTE\tan events file of ${size} bytes and ${count + 1} lines: the review took ${full.ms} ms and the weekly line ${line.ms} ms`)
  n++; say('an events file at the size the mod rotates at is read whole, every line counted, in under 30 seconds each for the review and the weekly line', size >= ROTATE_BYTES && full.r.status === 0 && full.r.stdout.includes(`${count + 1} events lines`) && line.r.status === 0 && full.ms < 30000 && line.ms < 30000, `size=${size} review=${full.ms}ms ${full.r.status} weekly=${line.ms}ms ${shown(line.r)} head=${full.r.stdout.slice(0, 300)}`)
}

console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT" "$TMP" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the review checks ran under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
      UNMEASURED) seen=$((seen + 1)); echo "SUITE-PART-UNMEASURED $name: $evidence" ;;
      NOTE) echo "SUITE-NOTE $name" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
