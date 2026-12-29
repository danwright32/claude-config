import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { lineOf } from '../hooks/records.ts'
import { NOT_WRITTEN_YET, PAIRING_OFFER_BAR, dayStart, reviewLines, tally, weeklyLine, weeklySince, type Records, type Source } from '../hooks/review.ts'

// Invented records: a made up app checked out at /w/app, its branches and its sessions. Every
// expected line below is written out here and never taken from the code under test.

const MIN = 60 * 1000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
const NOW = Date.UTC(2026, 11, 20, 15, 0, 0)
const rec = (kind: string, at: number, session: string, rest: Record<string, unknown> = {}) => JSON.stringify(lineOf(kind, at, session, false, rest))
const read = (lines: string[]): Source => ({ state: 'read', texts: [lines.join('\n') + '\n'] })
const MISSING: Source = { state: 'missing' }

const A = { kindOfWork: 'new feature', whatItIsFor: 'customer screen' }
const B = { kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' }
const C = { kindOfWork: 'bug fix', whatItIsFor: 'background job' }
const X = 'branch:/w/app#12-faster-report'
const Y = 'branch:/w/app#13-export-rows'
const Z = 'branch:/w/app#14-rename-helper'
const W = 'branch:/w/app#15-tidy-imports'
const V = 'branch:/w/app#16-new-banner'
const U = 'branch:/w/app#17-night-job'
const picked = (at: number, session: string, offer: string, pair: object, pick: string, recommended: string) => rec('picked', at, session, { offer, ...pair, picked: pick, recommended, label: 'a label', question: 'a question' })
const would = (at: number, session: string, subject: string, ms: number, tool = 'Edit') => rec('would-have-held', at, session, { subject, tool, file: 'src/report.ts', why: 'no-pass', agent: null, ms })

const DECISIONS = [
  picked(NOW - 6 * DAY, 's0', 'oA4', A, 'bigger', 'bigger'),
  picked(NOW - 6 * DAY + MIN, 's0', 'oA1', A, 'asked', 'bigger'),
  picked(NOW - 6 * DAY + 2 * MIN, 's0', 'oA2', A, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 3 * MIN, 's0', 'oA5', A, 'bigger', 'asked'),
  picked(NOW - 6 * DAY + 4 * MIN, 's0', 'oB1', B, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 5 * MIN, 's0', 'oB2', B, 'asked', 'asked'),
  picked(NOW - 6 * DAY + 6 * MIN, 's0', 'oC1', C, 'none-bigger-confirmed', 'none-bigger'),
  rec('declined', NOW - 6 * DAY + 7 * MIN, 's0', { offer: 'oC2', ...C, label: 'Look for a bigger version', question: 'a question' }),
  // s1: held, then an offer, a pick and the claim.
  rec('offered', NOW - 5 * DAY + MIN, 's1', { offer: 'oA3', ...A, recommended: 'bigger' }),
  picked(NOW - 5 * DAY + 2 * MIN, 's1', 'oA3', A, 'bigger', 'bigger'),
  rec('claimed', NOW - 5 * DAY + 3 * MIN, 's1', { offer: 'oA3', subject: X, picked: 'bigger', ...A, lasting: true }),
  // s2: held, then a claim of the offer picked the day before.
  rec('claimed', NOW - 4 * DAY + MIN, 's2', { offer: 'oA4', subject: Y, picked: 'bigger', ...A, lasting: true }),
  // s3 and s4: held, then an exemption; the second one grew.
  rec('exempt', NOW - 3 * DAY + MIN, 's3', { reason: 'small mechanical edit', why: 'renaming one helper', ...B, subject: Z, lasting: true }),
  rec('exempt', NOW - 3 * DAY + MIN, 's4', { reason: 'small mechanical edit', why: 'tidying the imports', ...B, subject: W, lasting: true }),
  // s6: held, then a release, whose answer afterwards is no pick.
  rec('owed', NOW - 2 * DAY + MIN, 's6', { owed: 'q7', owedKind: 'released', offer: 'oR1', absent: 'away', subject: U, lasting: true }),
  rec('released', NOW - 2 * DAY + MIN, 's6', { offer: 'oR1', owed: 'q7', absent: 'away', read: 'scope-modes', ...B, subject: U, lasting: true }),
  rec('exempt', NOW - 2 * DAY, 's7', { reason: 'notes or docs only', why: 'the release notes', ...B, subject: 'branch:/w/app#18-notes', lasting: true }),
  rec('exempt', NOW - 2 * DAY, 's8', { reason: 'urgent patch', why: 'Sign in fails for every agent.', kindOfWork: 'bug fix', subject: 'branch:/w/app#hotfix-signin', lasting: true, owed: 'q4' }),
  rec('result', NOW - 3 * DAY, 's1', { offer: 'oA3', label: 'measured', verdict: 'met', shipped: false, ...A, subject: X }),
  rec('result', NOW - 3 * DAY, 's2', { offer: 'oA4', label: 'after-ship', verdict: 'pending', shipped: false, ...A, subject: Y }),
  rec('result', NOW - DAY, 's2', { offer: 'oA4', label: 'measured', verdict: 'short', shipped: true, ...A, subject: Y }),
  rec('owed', NOW - 3 * DAY, 's2', { owed: 'q1', owedKind: 'worded', about: 'the short result for 13-export-rows in app', subject: Y, lasting: true }),
  rec('owed', NOW - 3 * DAY, 's2', { owed: 'q2', owedKind: 'worded', about: 'another question', subject: Y, lasting: true }),
  rec('owed-answered', NOW - 3 * DAY + MIN, 's2', { owed: 'q2', owedKind: 'worded', chose: 'keep', label: 'Keep it', question: 'a question', subject: Y }),
  rec('owed', NOW - 2 * DAY, 's2', { owed: 'q3', owedKind: 'worded', about: 'a question taken back', subject: Y, lasting: true }),
  rec('owed', NOW - 2 * DAY, 's8', { owed: 'q4', owedKind: 'urgent', broken: 'Sign in fails for every agent.', subject: 'branch:/w/app#hotfix-signin', lasting: true }),
  rec('owed', NOW - HOUR, 's9', { owed: 'q5', owedKind: 'worded', about: 'a question asked an hour ago', subject: V, lasting: true }),
  rec('owed', NOW - 4 * DAY, 's9', { owed: 'q6', owedKind: 'urgent', broken: 'The nightly job stopped.', subject: U, lasting: true }),
  rec('owed-due', NOW - 3 * DAY, 's9', { owed: 'q6', by: 'merged', pr: 31, subject: U }),
]

const EVENTS = [
  ...['s0', 's1', 's2', 's3', 's4', 's5', 's6', 's7', 's8', 's9'].map((s, i) => rec('loaded', NOW - 6 * DAY - HOUR + i * MIN, s, { cwd: '/w/app' })),
  rec('refused', NOW - 5 * DAY - 2 * MIN, 's1', { offer: 'oA3', agent: null, problem: 'the bigger version states no ceiling' }),
  rec('refused', NOW - 5 * DAY - MIN, 's1', { offer: 'oA3', agent: null, problem: 'the size is not a number' }),
  would(NOW - 5 * DAY, 's1', X, 12),
  would(NOW - 5 * DAY + 30 * 1000, 's1', X, 14, 'Write'),
  would(NOW - 4 * DAY, 's2', Y, 30),
  would(NOW - 3 * DAY, 's3', Z, 8),
  would(NOW - 3 * DAY, 's4', W, 300),
  rec('exemption-crossed', NOW - 3 * DAY + 10 * MIN, 's4', { subject: W, reason: 'small mechanical edit', files: 4, lines: 51, bar: { files: 3, lines: 30 } }),
  would(NOW - 2 * DAY, 's5', V, 20),
  would(NOW - 2 * DAY, 's6', U, 16),
  rec('refused', NOW - 2 * DAY, 's9', { offer: 'oZ9', agent: null, problem: 'a label outside the list' }),
  rec('unseen-change', NOW - 2 * DAY, 's5', { subject: V, tool: 'Bash', why: 'no-pass', count: 3, made: 3, first: 'src/a.ts', files: ['src/a.ts'], agent: null, ms: 40 }),
  rec('unseen-change', NOW - DAY, 's5', { subject: V, tool: 'Bash', why: 'no-pass', count: 4, made: 4, first: 'src/b.ts', files: ['src/b.ts'], agent: null, ms: 50 }),
  rec('owed-withdrawn', NOW - DAY, 's2', { owed: 'q3', about: 'a question taken back', subject: Y }),
  rec('result-missing', NOW - 2 * DAY, 's2', { offer: 'oA4', by: 'pass-ended', subject: Y, pr: 40 }),
  rec('result-missing', NOW - DAY, 's0', { offer: 'oA5', by: 'github', subject: 'branch:/w/app#19-wide-table', pr: 41 }),
]

const ERRORS = [rec('error', NOW - 2 * DAY, 's3', { doing: 'write its loaded line', error: 'No space left on device' }), rec('error', NOW - DAY, 's4', { doing: 'read offer oA1', error: 'the store could not be read' })]

const RECORDS: Records = { decisions: read(DECISIONS), events: read(EVENTS), errors: read(ERRORS) }
const NONE_EXEMPT = { pairings: [] }
const printed = (records: Records = RECORDS, pairings: Parameters<typeof tally>[1] = NONE_EXEMPT, since?: number) => reviewLines(tally(records, pairings, { now: NOW, ...(since !== undefined ? { since } : {}) }))

test('the review says what it counted: each file by its lines, the days in US Eastern time, and the session starts', () => {
  const out = printed()
  expect(out[0]).toBe('Bigger is better review')
  expect(out[1]).toBe(`Counted: ${DECISIONS.length} decisions lines, ${EVENTS.length} events lines, 2 errors lines from 2026-12-14 to 2026-12-20 (days in US Eastern time), in 10 sessions.`)
  expect(out).toContain('The mod loaded in 10 session starts.')
})

test('with no hold line in the records holds print as zero: the guard refuses a first change with no pass and writes each one down, so no line is no hold', () => {
  expect(NOT_WRITTEN_YET).not.toContain('held')
  expect(printed()).toContain('  Held: 0.')
  expect(printed().some(l => l.includes('Held: not measured'))).toBe(false)
})

test('a change let through where it would have been held is counted by why it was let through, in its window, and printed by the review', () => {
  const through = (at: number, session: string, why: string) => rec('let-through', at, session, { subject: X, tool: 'Edit', file: 'src/report.ts', why, held: 'no-pass', agent: null })
  const events = read([
    rec('loaded', NOW - 9 * DAY, 's0', { cwd: '/w/app' }),
    through(NOW - 9 * DAY, 's0', 'asleep'),
    through(NOW - 3 * DAY, 's1', 'asleep'),
    through(NOW - 2 * DAY, 's2', 'asleep'),
    through(NOW - DAY, 's3', 'baseline-seeding'),
    through(NOW - HOUR, 's4', 'a reason of a later format'),
  ])
  const records: Records = { decisions: MISSING, events, errors: MISSING }
  expect(tally(records, NONE_EXEMPT, { now: NOW, since: NOW - 7 * DAY }).letThrough).toEqual({ asleep: 2, seeding: 1, other: 1 })
  expect(tally(records, NONE_EXEMPT, { now: NOW }).letThrough).toEqual({ asleep: 3, seeding: 1, other: 1 })
  expect(printed(records, NONE_EXEMPT, NOW - 7 * DAY)).toContain("  Let through where it would have held: 2 while the Mac was asleep, 1 while this Mac's baseline was being seeded, 1 for a reason this script does not know.")
  expect(printed()).toContain("  Let through where it would have held: 0 while the Mac was asleep, 0 while this Mac's baseline was being seeded.")
})

test('a session started with the off switch set is counted in its window, printed by the review, and named by the weekly line as something to look into', () => {
  const off = (at: number, session: string) => [rec('loaded', at, session, { cwd: '/w/app' }), rec('switched-off', at, session, { by: 'CLAUDE_BIGGER_IS_BETTER_OFF' })]
  const events = read([...off(NOW - 9 * DAY, 's0'), ...off(NOW - 2 * DAY, 's1'), ...off(NOW - DAY, 's2'), rec('loaded', NOW - HOUR, 's3', { cwd: '/w/app' })])
  const records: Records = { decisions: MISSING, events, errors: MISSING }
  expect(tally(records, NONE_EXEMPT, { now: NOW, since: NOW - 7 * DAY }).switchedOff).toBe(2)
  expect(tally(records, NONE_EXEMPT, { now: NOW }).switchedOff).toBe(3)
  expect(printed(records, NONE_EXEMPT, NOW - 7 * DAY)).toContain('Its refusal at the first change was switched off in 2 of those session starts (CLAUDE_BIGGER_IS_BETTER_OFF was set).')
  expect(printed().some(l => l.includes('switched off'))).toBe(false)
  expect(weeklyLine(records, NOW)).toBe(
    'Bigger is better guard, the last 7 days on this Mac: 2 session starts with its refusal at the first change switched off (CLAUDE_BIGGER_IS_BETTER_OFF was set). Ask this session to run the review and go through these with you: node --experimental-strip-types --no-warnings ~/.claude/hooks/lib/bigger-is-better-review.mjs',
  )
})

test('what followed each would have held line is counted by the session and subject it was written for, once however many tools were held', () => {
  const out = printed()
  const from = out.indexOf('  Would have held, recording only: 6.')
  expect(out.slice(from, from + 8)).toEqual([
    '  Would have held, recording only: 6.',
    '    then an offer and a pick before the claim (a catch): 1',
    '    then a claim of an offer picked earlier (a late claim): 1',
    '    then an exemption that stayed under its bar (a false hold): 1',
    '    then an exemption that crossed its bar: 1',
    '    then a release, an exempt pairing or a seeded pass: 1',
    '    then a claim whose pick is not in these records: 0',
    '    nothing followed in that session: 1',
  ])
})

test('once a hold line is written, holds are counted by the same joins as the would have held lines', () => {
  const held = (at: number, session: string, subject: string) => rec('held', at, session, { subject, tool: 'Edit', file: 'src/report.ts', why: 'no-pass', agent: null })
  const events = [...EVENTS, held(NOW - 5 * DAY, 's1', X), held(NOW - 4 * DAY, 's2', Y), held(NOW - 2 * DAY, 's5', V)]
  const out = printed({ ...RECORDS, events: read(events) })
  const from = out.indexOf('  Held: 3.')
  expect(out.slice(from, from + 8)).toEqual([
    '  Held: 3.',
    '    then an offer and a pick before the claim (a catch): 1',
    '    then a claim of an offer picked earlier (a late claim): 1',
    '    then an exemption that stayed under its bar (a false hold): 0',
    '    then an exemption that crossed its bar: 0',
    '    then a release, an exempt pairing or a seeded pass: 0',
    '    then a claim whose pick is not in these records: 0',
    '    nothing followed in that session: 1',
  ])
  expect(out.some(l => l.includes('not measured (nothing writes a hold line'))).toBe(false)
})

test('a claim whose offer has no pick in the records is counted apart, never as a catch', () => {
  const decisions = DECISIONS.filter(l => !l.includes('"kind":"picked"') || !l.includes('"offer":"oA3"'))
  const out = printed({ ...RECORDS, decisions: read(decisions) })
  expect(out).toContain('    then an offer and a pick before the claim (a catch): 0')
  expect(out).toContain('    then a claim whose pick is not in these records: 1')
})

test('a refused offer followed by an accepted one in its session is a catch at the offer, a run of refusals counted once, and a wrongly refused offer is not measured', () => {
  const out = printed()
  expect(out).toContain('  Offers refused: 3, in 2 runs. Followed by an accepted offer in that session (a catch): 1. Never followed: 1.')
  expect(out).toContain('  Offers wrongly refused: not measured (no line records one).')
})

const morePicks = (pair: object, name: string, picks: readonly string[]) => picks.map((pick, i) => picked(NOW - 7 * DAY + i * MIN, 's0', `${name}${i}`, pair, pick, pick === 'none-bigger-confirmed' ? 'none-bigger' : pick))
const EXEMPT_ASK = 'To have Dan asked whether to exempt it'
const exemptCall = (pair: { kindOfWork: string; whatItIsFor: string }) => `load mcp__bigger-is-better__pairing with ToolSearch, then call it with {"kindOfWork":"${pair.kindOfWork}","whatItIsFor":"${pair.whatItIsFor}","asking":"exempt"}`
const NONE_BIGGER = 'none-bigger-confirmed'

test('a pairing prints its picks, the recommendation against the pick, and what its bigger picks came to, the latest result of an offer standing', () => {
  const eight = [...DECISIONS, ...morePicks(A, 'oN', [NONE_BIGGER, NONE_BIGGER, NONE_BIGGER])]
  expect(printed({ ...RECORDS, decisions: read(eight) })).toContain(
    '  new feature, customer screen: 8 picks. Asked for 2, bigger 3, no bigger version confirmed 3. Followed the recommendation in 3 of 5 (bigger against it 1, asked for against it 1). Bigger picks: ceiling met 1, short 1, not judged 0, still pending 0, no result yet 1.',
  )
})

test('#4186: a pairing with fewer picks than the bar prints as not yet measured, and is not offered for exemption', () => {
  expect(PAIRING_OFFER_BAR).toEqual({ picks: 8, askedShare: 0.5 })
  const out = printed()
  expect(out).toContain('  new feature, customer screen: not yet measured (5 picks, under the bar of 8).')
  expect(out).toContain('  upkeep, config and tooling: not yet measured (2 picks, under the bar of 8).')
  expect(out).toContain('  bug fix, background job: not yet measured (1 pick, under the bar of 8). Refused a claim of no bigger version: 1.')
  expect(out.filter(l => l.includes(EXEMPT_ASK))).toEqual([])
  const seven = [...DECISIONS, ...morePicks(B, 'oM', ['asked', 'asked', 'asked', 'asked', 'asked'])]
  const under = printed({ ...RECORDS, decisions: read(seven) })
  expect(under).toContain('  upkeep, config and tooling: not yet measured (7 picks, under the bar of 8).')
  expect(under.filter(l => l.includes(EXEMPT_ASK))).toEqual([])
})

test('#4186: a pairing at the bar is offered for exemption only where at least half of its picks between two versions went to the version asked for', () => {
  const D = { kindOfWork: 'number goal', whatItIsFor: 'integration or data' }
  const decisions = [
    ...morePicks(A, 'oA', ['asked', 'asked', 'asked', 'asked', 'bigger', 'bigger', 'bigger', 'bigger']),
    ...morePicks(B, 'oB', ['asked', 'asked', 'asked', 'bigger', 'bigger', 'bigger', 'bigger', 'bigger', NONE_BIGGER]),
    ...morePicks(C, 'oC', [NONE_BIGGER, NONE_BIGGER, NONE_BIGGER, NONE_BIGGER, NONE_BIGGER, NONE_BIGGER, NONE_BIGGER, NONE_BIGGER]),
    ...morePicks(D, 'oD', ['asked', 'asked', 'asked', 'asked', 'asked', 'asked', NONE_BIGGER, 'bigger', 'bigger']),
  ]
  const out = printed({ ...RECORDS, decisions: read(decisions) })
  expect(out.filter(l => l.includes('not yet measured'))).toEqual([])
  expect(out.filter(l => l.includes(EXEMPT_ASK))).toEqual([
    `  number goal, integration or data has 9 picks, and 6 of the 8 between two versions went to the version asked for, at or over the bar. ${EXEMPT_ASK}: ${exemptCall(D)}`,
    `  new feature, customer screen has 8 picks, and 4 of the 8 between two versions went to the version asked for, at or over the bar. ${EXEMPT_ASK}: ${exemptCall(A)}`,
  ])
})

test('a release, its answer afterwards and a seeded pass are left out of the picks', () => {
  const before = tally(RECORDS, NONE_EXEMPT, { now: NOW }).pairs.map(p => [p.kindOfWork, p.whatItIsFor, p.asked, p.bigger, p.noneBigger])
  const more = [
    ...DECISIONS,
    rec('released', NOW - DAY, 's6', { offer: 'oR2', owed: 'q8', absent: 'asleep', read: 'scope-modes', ...B, subject: U, lasting: true }),
    rec('owed-answered', NOW - DAY + MIN, 's6', { owed: 'q7', owedKind: 'released', chose: 'bigger', label: 'Build the bigger one next', question: 'a question', subject: U, offer: 'oR1' }),
    rec('seeded', NOW - DAY, 's6', { ...B, subject: U, passes: 4 }),
  ]
  const after = tally({ ...RECORDS, decisions: read(more) }, NONE_EXEMPT, { now: NOW }).pairs.map(p => [p.kindOfWork, p.whatItIsFor, p.asked, p.bigger, p.noneBigger])
  expect(after).toEqual(before)
  expect(before).toEqual([
    ['new feature', 'customer screen', 2, 3, 0],
    ['upkeep', 'config and tooling', 2, 0, 0],
    ['bug fix', 'background job', 0, 0, 1],
  ])
  expect(printed({ ...RECORDS, decisions: read(more) })).toContain('  Left out of the picks: 2 releases, 1 seeded pass, 0 picks whose job was offered again.')
})

test('a release and a dispatched agent claim under it are one release, and an urgent patch handed to an agent is one patch', () => {
  const agent = 'branch:/w/app#worktree-agent-a1'
  const more = [
    ...DECISIONS,
    rec('released', NOW - 2 * DAY + 2 * MIN, 's6', { offer: 'oR1', absent: 'away', read: 'scope-modes', ...B, subject: agent, lasting: false, issue: 17, agent: 'a1' }),
    rec('exempt', NOW - 2 * DAY + MIN, 's8', { reason: 'urgent patch', why: 'Sign in fails for every agent.', kindOfWork: 'bug fix', subject: agent, lasting: false, owed: 'q4', issue: 18, agent: 'a1' }),
  ]
  const out = printed({ ...RECORDS, decisions: read(more) })
  expect(out).toContain('  Left out of the picks: 1 release, 0 seeded passes, 0 picks whose job was offered again.')
  expect(out).toContain('  By reason: small mechanical edit 2, notes or docs only 1, urgent patch 1.')
})

test('with no seeded line in the records seeded passes print as zero: the baseline writes a line for each pass it seeds, so no line is no seeded pass', () => {
  expect(NOT_WRITTEN_YET).not.toContain('seeded')
  expect(printed()).toContain('  Left out of the picks: 1 release, 0 seeded passes, 0 picks whose job was offered again.')
})

test('a pick written twice for one offer is one pick', () => {
  const twice = [...DECISIONS, picked(NOW - DAY, 's0', 'oB1', B, 'asked', 'asked')]
  expect(printed({ ...RECORDS, decisions: read(twice) })).toContain('  upkeep, config and tooling: not yet measured (2 picks, under the bar of 8).')
})

test('an answer labeled outside the two lists is in no pairing, and is said', () => {
  const odd = [...DECISIONS, picked(NOW - DAY, 's0', 'oQ1', { kindOfWork: 'the payroll export for a made up client', whatItIsFor: 'customer screen' }, 'asked', 'asked')]
  const out = printed({ ...RECORDS, decisions: read(odd) })
  expect(out).toContain('  1 answer carried a label outside the two lists, or no pick, and is in no pairing.')
  expect(out.join('\n')).not.toContain('payroll')
})

test('exemptions are counted by reason, with those that crossed their bar', () => {
  const out = printed()
  expect(out).toContain('  By reason: small mechanical edit 2, notes or docs only 1, urgent patch 1.')
  expect(out).toContain('  Crossed their bar: 1.')
})

test('an exemption whose reason is no short lower case label is counted as another reason, and its words are not printed', () => {
  const odd = read([rec('exempt', NOW - DAY, 's1', { reason: 'Sign in fails for /w/app, see 12-faster-report', why: 'the release notes', ...B, subject: Z, lasting: true })])
  const out = printed({ ...RECORDS, decisions: odd }).join('\n')
  expect(out).toContain('  By reason: another reason 1.')
  expect(out).not.toContain('Sign in fails')
})

test('with no entry in the pairings file the review says none is exempt', () => {
  expect(printed()).toContain('  None is exempt.')
})

test('each exempt pairing prints with the day Dan decided, its issue, the jobs it let through since that day, and the call that asks him again', () => {
  const paired = (at: number, pair: object) => rec('paired', at, 's5', { ...pair, decided: '2026-12-10', issue: 4300, subject: V, lasting: true })
  const decisions = [...DECISIONS, paired(Date.UTC(2026, 11, 8, 15), B), paired(NOW - 3 * DAY, B), paired(NOW - DAY, B), paired(NOW - DAY, C)]
  const out = printed({ ...RECORDS, decisions: read(decisions) }, { pairings: [{ kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', decided: '2026-12-10', issue: 4300 }] })
  expect(out).toContain(
    '  upkeep, config and tooling, decided 2026-12-10 (issue #4300): 2 jobs let through. To have Dan asked whether to switch it back: load mcp__bigger-is-better__pairing with ToolSearch, then call it with {"kindOfWork":"upkeep","whatItIsFor":"config and tooling","asking":"switch back"}',
  )
  expect(out).toContain('  2 jobs went through under an exemption that is no longer in the file.')
  expect(out).not.toContain('  None is exempt.')
})

test('a pairings file that does not read is said, and no pairing is printed as exempt', () => {
  const out = printed(RECORDS, { unread: 'entry 1 has no "decided", the day Dan decided it' })
  expect(out).toContain('  NOT READ: the pairings file does not read (entry 1 has no "decided", the day Dan decided it), so no pairing is exempt until it does.')
  expect(out).not.toContain('  None is exempt.')
})

test('changes seen afterwards, questions owed, merges with no result, judgement time and errors each print their count', () => {
  const out = printed()
  expect(out).toContain('  Changes seen only afterwards: 2 times, 7 files.')
  // The released job's question counts from the day it was kept: nothing else marks it due.
  expect(out).toContain('  Questions owed to Dan and unanswered: 4 (3 for over a day), and 1 not yet due.')
  expect(out).toContain('  Merges of a bigger pick with no result: 1.')
  expect(out).toContain('  Judgement time: 9 timed calls, median 20 ms, 9 in 10 within 300 ms, longest 300 ms. A call is timed only where it wrote a would have held line or a change seen afterwards.')
  expect(out).toContain("  Errors of the mod's own: 2.")
})

const answeredAt = (at: number, owed: string, rest: Record<string, unknown>) => rec('owed-answered', at, 's2', { owed, owedKind: 'worded', label: 'a label', question: 'a question', subject: Y, wording: 1, typed: 0, ...rest })
const typedLine = (at: number, owed: string, step?: string) => rec('owed-typed', at, 's2', { owed, owedKind: 'worded', subject: Y, ...(step !== undefined ? { step } : {}) })

test('R12: the review counts the answers the session recommended and how many Dan chose as recommended, and at the judge step each of its two answers apart', () => {
  const lines = [
    answeredAt(NOW - 3 * DAY, 'r1', { step: 'judge', chose: 'met', recommended: 'met' }),
    answeredAt(NOW - 3 * DAY, 'r2', { step: 'judge', chose: 'not-met', recommended: 'met' }),
    answeredAt(NOW - 2 * DAY, 'r3', { step: 'judge', chose: 'met', recommended: 'met' }),
    answeredAt(NOW - 2 * DAY, 'r4', { step: 'judge', chose: 'not-met', recommended: 'not-met' }),
    answeredAt(NOW - 2 * DAY, 'r5', { step: 'decide', chose: 'ship', recommended: 'keep-going' }),
    answeredAt(NOW - DAY, 'r6', { chose: 'keep-going', recommended: 'keep-going' }),
    // An answer to a question asked with no recommendation is in neither count.
    rec('owed-answered', NOW - DAY, 's2', { owed: 'q9', owedKind: 'urgent', chose: 'leave', label: 'Leave it at the patch', question: 'a question', subject: Y }),
    // One answered before the period is left out of a review since a day.
    answeredAt(NOW - 9 * DAY, 'r0', { step: 'judge', chose: 'met', recommended: 'met' }),
  ]
  const records: Records = { decisions: read(lines), events: MISSING, errors: MISSING }
  const t = tally(records, NONE_EXEMPT, { now: NOW, since: NOW - 7 * DAY })
  expect(t.recommended).toEqual({ answered: 6, followed: 4, judge: { met: 3, metFollowed: 2, notMet: 1, notMetFollowed: 1 } })
  const out = reviewLines(t)
  expect(out).toContain('  Answers the session recommended to Dan: 6 answered, 4 as recommended.')
  expect(out).toContain('  Where the guard could not judge a result: the session recommended "it met it" 3 times and Dan chose it 2 times, and "partly or no" 1 time and Dan chose it 1 time.')
  expect(tally(records, NONE_EXEMPT, { now: NOW }).recommended.judge.met).toBe(4)
})

test('R12: with no answer to a recommended question in the period the review says so, never a count of zero followed', () => {
  const out = printed()
  expect(out).toContain('  Answers the session recommended to Dan: none answered in this period.')
  expect(out.some(l => l.includes('Where the guard could not judge'))).toBe(false)
})

test('R6, R7: the review counts the times Dan typed in place of choosing and the questions he typed at, from lines that hold none of his words', () => {
  const lines = [typedLine(NOW - 2 * DAY, 'r1', 'judge'), typedLine(NOW - 2 * DAY + MIN, 'r1', 'judge'), typedLine(NOW - DAY, 'r5', 'decide'), typedLine(NOW - 9 * DAY, 'r0')]
  const records: Records = { decisions: read(lines), events: MISSING, errors: MISSING }
  const t = tally(records, NONE_EXEMPT, { now: NOW, since: NOW - 7 * DAY })
  expect(t.typed).toEqual({ times: 3, questions: 2 })
  expect(reviewLines(t)).toContain("  Dan typed in place of choosing: 3 times, at 2 questions. His words are kept in the guard's store on this Mac and in no record this review reads.")
  expect(printed()).toContain('  Dan typed in place of choosing: 0 times.')
})

test('R14: a question built from parts that is owed and left a day prints as unanswered for over a day, and typing at it does not answer it', () => {
  const owedLine = (at: number, owed: string) => rec('owed', at, 's2', { owed, owedKind: 'worded', about: 'the result for 13-export-rows in app the guard cannot judge', subject: Y, lasting: true, step: 'judge', offer: 'oX1' })
  const lines = [owedLine(NOW - DAY - MIN, 'r1'), typedLine(NOW - DAY, 'r1', 'judge'), owedLine(NOW - HOUR, 'r2'), owedLine(NOW - 2 * DAY, 'r3'), answeredAt(NOW - DAY, 'r3', { step: 'judge', chose: 'met', recommended: 'met' })]
  const records: Records = { decisions: read(lines), events: MISSING, errors: MISSING }
  expect(reviewLines(tally(records, NONE_EXEMPT, { now: NOW }))).toContain('  Questions owed to Dan and unanswered: 2 (1 for over a day), and 0 not yet due.')
  expect(weeklyLine(records, NOW)).toContain('1 question it owes you unanswered for over a day')
})

test('with no line carrying a time, judgement time prints as not measured', () => {
  const untimed = EVENTS.filter(l => !l.includes('"ms":'))
  expect(printed({ ...RECORDS, events: read(untimed) })).toContain('  Judgement time: not measured (no line in these records carries a time).')
})

test('a line that is not a record, or names no kind, time or session, is counted as unread and said', () => {
  const torn = [...EVENTS, '{"v":1,"kind":"loaded","at":"2026-12-19T1', JSON.stringify({ v: 1, at: new Date(NOW).toISOString(), session: 's1' }), JSON.stringify({ v: 1, kind: 'loaded', at: 'yesterday', session: 's1' })]
  const out = printed({ ...RECORDS, events: read(torn) })
  expect(out).toContain('3 lines of the events file did not read as a record and were left out.')
  expect(out).toContain('The mod loaded in 10 session starts.')
})

test('a line from a later format is counted for what this one knows, and said', () => {
  const later = [...EVENTS, JSON.stringify({ ...lineOf('loaded', NOW - HOUR, 's9', false, { cwd: '/w/app' }), v: 2, more: 'a field a later format adds' })]
  const out = printed({ ...RECORDS, events: read(later) })
  expect(out).toContain('1 line came from a later format than this script reads, and was counted for what it knows.')
  expect(out).toContain('The mod loaded in 11 session starts.')
})

test('a review since a day leaves out what was written before it, and still reads the pick behind a later claim', () => {
  const out = printed(RECORDS, NONE_EXEMPT, NOW - 4 * DAY - HOUR)
  expect(out[1]).toContain(', since 2026-12-16.')
  expect(out).toContain('  Would have held, recording only: 5.')
  expect(out).toContain('    then a claim of an offer picked earlier (a late claim): 1')
  expect(out).toContain('  No pick is recorded.')
  expect(out).toContain('  Offers refused: 1, in 1 run. Followed by an accepted offer in that session (a catch): 0. Never followed: 1.')
})

test('a day given to the review starts at midnight US Eastern, in winter and in summer, and a day that is none is no time', () => {
  expect(dayStart('2026-12-03')).toBe(Date.UTC(2026, 11, 3, 5))
  expect(dayStart('2026-07-04')).toBe(Date.UTC(2026, 6, 4, 4))
  expect(dayStart('2026-03-08')).toBe(Date.UTC(2026, 2, 8, 5))
  expect(dayStart('2026-11-01')).toBe(Date.UTC(2026, 10, 1, 4))
  for (const none of ['2026-02-30', '2026-13-01', 'yesterday', '', '2026-1-5', '2026-12-03T00:00']) expect(dayStart(none)).toBe(undefined)
})

test('with no record file at all the review says the mod has never started on this Mac', () => {
  expect(printed({ decisions: MISSING, events: MISSING, errors: MISSING })).toEqual(['Bigger is better review', 'No record file is in ~/.claude-bigger-is-better: the mod has never started on this Mac.'])
})

test('a file that cannot be read is said as not counted, never as zero lines', () => {
  const out = printed({ ...RECORDS, decisions: { state: 'unreadable', why: 'EACCES' } })
  expect(out).toContain('NOT COUNTED: the decisions file could not be read (EACCES), so every count that rests on it is missing below.')
})

test('the printed review holds no path, branch, session or words a record carried', () => {
  const all = printed(RECORDS, { pairings: [{ kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', decided: '2026-12-10', issue: 4300 }] }).join('\n')
  for (const held of ['/w/app', 'faster-report', 'hotfix', 'Sign in fails', 'renaming one helper', 'src/', 'oA3', 'q1', 'No space left', 'the size is not a number']) expect(all).not.toContain(held)
  expect(/\bs[0-9]\b/.test(all)).toBe(false)
})

// ---- The weekly line ----

const HEAD = 'Bigger is better guard, the last 7 days on this Mac: '
const TAIL = ' Ask this session to run the review and go through these with you: node --experimental-strip-types --no-warnings ~/.claude/hooks/lib/bigger-is-better-review.mjs'
const CLEAN: Records = {
  decisions: read([picked(NOW - DAY, 's1', 'oA1', A, 'asked', 'asked'), rec('owed', NOW - HOUR, 's1', { owed: 'q1', owedKind: 'worded', about: 'a question asked an hour ago', subject: X, lasting: true })]),
  events: read([rec('loaded', NOW - DAY, 's1', { cwd: '/w/app' }), would(NOW - DAY, 's1', X, 12)]),
  errors: MISSING,
}

test('R13: a clean week prints no weekly line', () => {
  expect(weeklyLine(CLEAN, NOW)).toBe(null)
})

test('R13: with no events file the weekly line says the mod never started', () => {
  expect(weeklyLine({ decisions: MISSING, events: MISSING, errors: MISSING }, NOW)).toBe(
    `${HEAD}the mod never started here: it has written no record of a session start, so nothing is offered or counted. Check it is installed with claude-sync status.${TAIL}`,
  )
})

test('R13: with no session start recorded in the week the weekly line says so, however many were recorded before', () => {
  const old: Records = { ...CLEAN, events: read([rec('loaded', NOW - 8 * DAY, 's1', { cwd: '/w/app' })]) }
  expect(weeklyLine(old, NOW)).toBe(`${HEAD}the mod has recorded no session start in 7 days. If a session was started here in that time, it is not loading: check it is installed with claude-sync status.${TAIL}`)
})

test('a source handed over as lines already read counts as its text does', () => {
  const lines = (list: string[]) => ({ state: 'read' as const, texts: [{ lines: list.map(l => JSON.parse(l) as Record<string, unknown>), unread: 0 }] })
  expect(reviewLines(tally({ decisions: lines(DECISIONS), events: lines(EVENTS), errors: lines(ERRORS) }, NONE_EXEMPT, { now: NOW }))).toEqual(printed())
})

test('the weekly line counts errors, questions unanswered for over a day, merges with no result and exemptions over their bar', () => {
  expect(weeklyLine(RECORDS, NOW)).toBe(
    `${HEAD}2 errors of its own, kept in ~/.claude-bigger-is-better/errors.jsonl; 3 questions it owes you unanswered for over a day; 1 merge of a bigger pick with no result recorded; 1 exemption that grew past its bar.${TAIL}`,
  )
})

test('#5606: where errors were read out of a file a rotation moved aside, the weekly line says that is where they may be', () => {
  const lines = [rec('error', NOW - DAY, 's1', { doing: 'write its loaded line', error: 'No space left on device' })]
  const errors: Source = { state: 'read', texts: [`${lines.join('\n')}\n`], hasMovedAside: true }
  expect(weeklyLine({ ...CLEAN, errors }, NOW)).toBe(`${HEAD}1 error of its own, kept in ~/.claude-bigger-is-better/errors.jsonl or, once that file was moved aside, in ~/.claude-bigger-is-better/rotated.${TAIL}`)
})

test('each cause speaks by itself, and an error older than the week does not', () => {
  const errors = (at: number) => read([rec('error', at, 's1', { doing: 'write its loaded line', error: 'No space left on device' })])
  expect(weeklyLine({ ...CLEAN, errors: errors(NOW - DAY) }, NOW)).toBe(`${HEAD}1 error of its own, kept in ~/.claude-bigger-is-better/errors.jsonl.${TAIL}`)
  expect(weeklyLine({ ...CLEAN, errors: errors(NOW - 8 * DAY) }, NOW)).toBe(null)
  const owedOld = read([rec('owed', NOW - 2 * DAY, 's1', { owed: 'q1', owedKind: 'worded', about: 'a question', subject: X, lasting: true })])
  expect(weeklyLine({ ...CLEAN, decisions: owedOld }, NOW)).toBe(`${HEAD}1 question it owes you unanswered for over a day.${TAIL}`)
  const crossed = read([rec('loaded', NOW - DAY, 's1', { cwd: '/w/app' }), rec('exemption-crossed', NOW - DAY, 's1', { subject: W, reason: 'small mechanical edit', files: 4, lines: 51 })])
  expect(weeklyLine({ ...CLEAN, events: crossed }, NOW)).toBe(`${HEAD}1 exemption that grew past its bar.${TAIL}`)
  const merged = read([rec('loaded', NOW - DAY, 's1', { cwd: '/w/app' }), rec('result-missing', NOW - DAY, 's1', { offer: 'oA5', by: 'github', subject: X, pr: 41 })])
  expect(weeklyLine({ ...CLEAN, events: merged }, NOW)).toBe(`${HEAD}1 merge of a bigger pick with no result recorded.${TAIL}`)
})

test('a weekly line later than a week after the last one covers the whole gap and says how many days, and a last one it cannot use leaves the week', () => {
  const errors = (at: number) => read([rec('error', at, 's1', { doing: 'write its loaded line', error: 'No space left on device' })])
  const gap = 'Bigger is better guard, the last 10 days on this Mac: '
  expect(weeklyLine({ ...CLEAN, errors: errors(NOW - 9 * DAY) }, NOW, NOW - 10 * DAY + HOUR)).toBe(`${gap}1 error of its own, kept in ~/.claude-bigger-is-better/errors.jsonl.${TAIL}`)
  expect(weeklyLine({ ...CLEAN, errors: errors(NOW - 11 * DAY) }, NOW, NOW - 10 * DAY + HOUR)).toBe(null)
  const quiet: Records = { ...CLEAN, events: read([rec('loaded', NOW - 11 * DAY, 's1', { cwd: '/w/app' })]) }
  expect(weeklyLine(quiet, NOW, NOW - 10 * DAY + HOUR)).toBe(`${gap}the mod has recorded no session start in 10 days. If a session was started here in that time, it is not loading: check it is installed with claude-sync status.${TAIL}`)
  expect(weeklyLine({ ...CLEAN, errors: errors(NOW - 6 * DAY) }, NOW, NOW - 2 * DAY)).toBe(`${HEAD}1 error of its own, kept in ~/.claude-bigger-is-better/errors.jsonl.${TAIL}`)
  for (const unusable of [NOW + DAY, Number.NaN, -1]) expect(weeklyLine({ ...CLEAN, errors: errors(NOW - 9 * DAY) }, NOW, unusable)).toBe(null)
  expect(weeklySince(NOW, NOW - 10 * DAY)).toBe(NOW - 10 * DAY)
  expect(weeklySince(NOW, NOW - DAY)).toBe(NOW - 7 * DAY)
  expect(weeklySince(NOW)).toBe(NOW - 7 * DAY)
})

test('R13: a record file that cannot be read is said in the weekly line, never read as a clean week', () => {
  expect(weeklyLine({ ...CLEAN, events: { state: 'unreadable', why: 'EACCES' } }, NOW)).toBe(`${HEAD}its events file could not be read (EACCES), so what rests on it is not counted.${TAIL}`)
  expect(weeklyLine({ ...CLEAN, errors: { state: 'unreadable', why: 'EIO' } }, NOW)).toBe(`${HEAD}its errors file could not be read (EIO), so what rests on it is not counted.${TAIL}`)
})

test('the weekly line holds no path, branch or session of a record', () => {
  const line = weeklyLine(RECORDS, NOW) ?? ''
  for (const held of ['/w/app', 'faster-report', 'hotfix', 'oA5', 'No space left']) expect(line).not.toContain(held)
})

test('#4744: a job offered again and answered again counts as one pick, while a second offer nobody answered, and two picks of two jobs, each leave both picks counted', () => {
  const offered = (at: number, offer: string, replaced?: string) => rec('offered', at, 'sx', { offer, ...A, recommended: 'bigger', ...(replaced !== undefined ? { replaced: [{ what: 'pick', offer: replaced }] } : {}) })
  const T = NOW - 2 * DAY
  const lines = [
    // One job, offered again and picked as asked the second time.
    offered(T, 'x1'),
    picked(T + MIN, 'sx', 'x1', A, 'bigger', 'bigger'),
    offered(T + 2 * MIN, 'x2', 'x1'),
    picked(T + 3 * MIN, 'sx', 'x2', A, 'asked', 'bigger'),
    // Two jobs, each picked bigger.
    offered(T + 4 * MIN, 'x3'),
    picked(T + 5 * MIN, 'sx', 'x3', A, 'bigger', 'bigger'),
    offered(T + 6 * MIN, 'x4'),
    picked(T + 7 * MIN, 'sx', 'x4', A, 'bigger', 'bigger'),
    // One job offered again, the second offer still waiting.
    offered(T + 8 * MIN, 'x5'),
    picked(T + 9 * MIN, 'sx', 'x5', A, 'bigger', 'bigger'),
    offered(T + 10 * MIN, 'x6', 'x5'),
    // One job offered again and the second offer closed with no pick.
    offered(T + 11 * MIN, 'x7'),
    picked(T + 12 * MIN, 'sx', 'x7', A, 'bigger', 'bigger'),
    offered(T + 13 * MIN, 'x8', 'x7'),
    rec('declined', T + 14 * MIN, 'sx', { offer: 'x8', ...A, label: 'Look for a bigger version', question: 'a question' }),
    // One job offered a third time before the second offer was answered: the last offer to name the
    // pick is the one the guard keeps for it, and that one still waits.
    offered(T + 15 * MIN, 'x9'),
    picked(T + 16 * MIN, 'sx', 'x9', A, 'bigger', 'bigger'),
    offered(T + 17 * MIN, 'x10', 'x9'),
    offered(T + 18 * MIN, 'x11', 'x9'),
    picked(T + 19 * MIN, 'sx', 'x10', A, 'asked', 'bigger'),
  ]
  const t = tally({ decisions: read(lines), events: MISSING, errors: MISSING }, NONE_EXEMPT, { now: NOW })
  expect(t.pairs.map(p => [p.kindOfWork, p.whatItIsFor, p.asked, p.bigger, p.noResult])).toEqual([['new feature', 'customer screen', 2, 4, 4]])
  expect(t.offeredAgain).toBe(2)
  expect(reviewLines(t)).toContain('  Left out of the picks: 0 releases, 0 seeded passes, 2 picks whose job was offered again.')
  // The same lines with nothing said to be replaced count every pick.
  const plain = lines.map(l => l.replace(/,"replaced":\[[^\]]*\]/, ''))
  const before = tally({ decisions: read(plain), events: MISSING, errors: MISSING }, NONE_EXEMPT, { now: NOW })
  expect(before.pairs.map(p => [p.asked, p.bigger])).toEqual([[2, 6]])
  expect(before.offeredAgain).toBe(0)
})

const CLEAN_EVENTS = [rec('loaded', NOW - DAY, 's1', { cwd: '/w/app' }), would(NOW - DAY, 's1', X, 12)]
const offersRead = (at: number, ms: number, offers: number) => rec('offers-read', at, 's1', { ms, offers, looked: 3 })

test("#4811: the weekly line names the week's slowest read of the stored offers, and goes out for one over half the limit", () => {
  const slow: Records = { ...CLEAN, events: read([...CLEAN_EVENTS, offersRead(NOW - 2 * DAY, 900, 318), offersRead(NOW - DAY, 6200, 320), offersRead(NOW - 9 * DAY, 9000, 300)]) }
  expect(weeklyLine(slow, NOW)).toBe(
    `${HEAD}its slowest read of the stored offers before a merge took 6200 ms over 320 offers, more than half the 10000 ms Claude Code gives a guard to answer before it refuses the merge.${TAIL}`,
  )
  // Under half the limit is nothing to look into on its own, and is named once the line goes out for something else.
  const quick: Records = { ...CLEAN, events: read([...CLEAN_EVENTS, offersRead(NOW - DAY, 900, 318), offersRead(NOW - 9 * DAY, 9000, 300)]) }
  expect(weeklyLine(quick, NOW)).toBe(null)
  expect(weeklyLine({ ...quick, errors: read([rec('error', NOW - DAY, 's3', { doing: 'x', error: 'y' })]) }, NOW)).toBe(
    `${HEAD}1 error of its own, kept in ~/.claude-bigger-is-better/errors.jsonl. Its slowest read of the stored offers before a merge took 900 ms over 318 offers.${TAIL}`,
  )
})

test('#4811: the review prints how many reads of the stored offers were timed and the slowest, and with none says not measured', () => {
  const timed = printed({ ...RECORDS, events: read([...EVENTS, offersRead(NOW - DAY, 900, 318), offersRead(NOW - 2 * DAY, 1400, 310)]) })
  expect(timed).toContain('  Reads of the stored offers before a merge: 2 timed, the slowest 1400 ms over 310 offers.')
  expect(printed()).toContain('  Reads of the stored offers before a merge: not measured (no merge was judged against stored offers in these records).')
})

const clearedOut = (at: number, chars: number, rest: Record<string, unknown> = {}) => rec('swept', at, 's1', { mode: 'start', offers: 4, chars, limit: 4_194_304, keys: 3746, short: false, ...rest })

test('#5555: the review prints how full the store was at its newest whole clearing out, however long ago, and with none says not measured', () => {
  const full = printed({ ...RECORDS, events: read([...EVENTS, clearedOut(NOW - 30 * DAY, 2_050_000), clearedOut(NOW - 3 * DAY, 3_725_388), clearedOut(NOW - DAY, 1_000, { short: true }), clearedOut(NOW - DAY, 9, { limit: 'x' })]) })
  expect(full).toContain("  The guard's store: 3,725,388 of the 4,194,304 characters it can hold (89%), read 3 days ago, when it last moved finished records out to its archive file.")
  expect(printed()).toContain("  The guard's store: not measured (no clearing out of it went through the whole store in these records).")
})

const notJudged = (at: number, session: string, rest: Record<string, unknown>) => rec('unjudged', at, session, { tool: 'Bash', agent: null, ...rest })
const LEFT_AT_END = (end: string, waited: number, call = 'c7') => ({ call, why: 'end-wait-ran-out', end, waited, files: [] })

test('#4333: the review counts the calls the watcher never judged, and apart those still unjudged when their turn or session ended', () => {
  const events = read([
    ...EVENTS,
    notJudged(NOW - 2 * DAY, 's5', { error: 'git could not say whether src/a.ts is ignored' }),
    notJudged(NOW - DAY, 's6', LEFT_AT_END('session', 1000)),
    notJudged(NOW - DAY + MIN, 's6', LEFT_AT_END('turn', 5000, 'c8')),
  ])
  expect(printed({ ...RECORDS, events })).toContain('  Calls the watcher never judged: 3, of them 2 still unjudged when their turn or session ended.')
  expect(printed()).toContain('  Calls the watcher never judged: 0.')
  // Counted from the day asked for, as every other line is.
  expect(printed({ ...RECORDS, events }, NONE_EXEMPT, NOW - DAY - HOUR)).toContain('  Calls the watcher never judged: 2, of them 2 still unjudged when their turn or session ended.')
})

test('#4333: a call that left more than one line is counted once, and a line naming no call counts by itself', () => {
  // What one slow call left in a real session: its line at the turn's end, then the line of its judgment failing.
  const twice = [notJudged(NOW - DAY, 's6', LEFT_AT_END('turn', 5000)), notJudged(NOW - DAY + MIN, 's6', { call: 'c7', root: '/w/app', error: 'git could not say which branch /w/app is on' })]
  expect(printed({ ...RECORDS, events: read([...EVENTS, ...twice]) })).toContain('  Calls the watcher never judged: 1, of them 1 still unjudged when their turn or session ended.')
  // The same id in another session is another call, and two lines with no id are two.
  const apart = [...twice, notJudged(NOW - DAY, 's7', LEFT_AT_END('session', 1000)), notJudged(NOW - DAY, 's7', { error: 'x' }), notJudged(NOW - DAY, 's7', { error: 'y' })]
  expect(printed({ ...RECORDS, events: read([...EVENTS, ...apart]) })).toContain('  Calls the watcher never judged: 4, of them 2 still unjudged when their turn or session ended.')
  expect(weeklyLine({ ...CLEAN, events: read([...CLEAN_EVENTS, ...twice]) }, NOW)).toBe(`${HEAD}1 call it watched and never judged.${TAIL}`)
})

test('#4333, R13: the weekly line counts the calls never judged in the week, speaks for one by itself, and leaves out one older than the week', () => {
  const week = (lines: string[]) => weeklyLine({ ...CLEAN, events: read([...CLEAN_EVENTS, ...lines]) }, NOW)
  expect(week([notJudged(NOW - DAY, 's1', LEFT_AT_END('session', 1000))])).toBe(`${HEAD}1 call it watched and never judged.${TAIL}`)
  expect(week([notJudged(NOW - DAY, 's1', LEFT_AT_END('turn', 5000)), notJudged(NOW - 2 * DAY, 's1', { error: 'git could not read the status of /w/app' }), notJudged(NOW - 8 * DAY, 's1', LEFT_AT_END('session', 1000))])).toBe(
    `${HEAD}2 calls it watched and never judged.${TAIL}`,
  )
  expect(week([notJudged(NOW - 8 * DAY, 's1', LEFT_AT_END('session', 1000))])).toBe(null)
})
