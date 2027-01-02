import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { rotationStamp } from '../hooks/prline.ts'
import { READER_TYPE } from '../hooks/rules.ts'
import {
  DAY_MS,
  ESCALATE_AGAIN_MS,
  ESCALATE_SESSIONS,
  ESCALATE_WINDOW_MS,
  FIRST_EDITS_FLOOR,
  LINE_EVERY_MS,
  claimStale,
  escalationKey,
  escalationNote,
  escalations,
  lineDue,
  parseLines,
  stampTime,
  weeklyLine,
  windowFiles,
  type Read,
} from '../hooks/weekly.ts'

// The weekly line in the issue review and the escalation of files sessions keep proceeding past
// (#1511). Pure: every clock is a number handed in (L524), every file a text handed in.

const NOW = Date.parse('2026-11-05T12:00:00.000Z')
const ago = (days: number) => new Date(NOW - days * DAY_MS).toISOString()
// Every fixture record is its own line, as real ones are (a call id, a duration): identical lines are read once.
let serial = 0
const line = (r: object) => JSON.stringify({ ...r, n: serial++ })
const loaded = (session: string, days = 1) => line({ v: 1, kind: 'loaded', at: ago(days), session, cwd: '/w/app', rule: 3 })
const judged = (o: { path?: string; repo?: string; decision?: 'quiet' | 'held'; applied?: string; state?: string; matches?: unknown[]; days?: number; session?: string } = {}) =>
  line({
    v: 2,
    kind: 'judged',
    at: ago(o.days ?? 1),
    session: o.session ?? 's1',
    agent: null,
    repo: o.repo ?? 'dan/app',
    path: o.path ?? 'src/a.ts',
    decision: o.decision ?? 'quiet',
    ...(o.applied ? { applied: o.applied } : {}),
    issues: { state: o.state ?? 'read', count: 3 },
    matches: o.matches ?? [],
    why: 'x',
  })
const decided = (o: { decision?: string; session?: string; agent?: string | null; path?: string; repo?: string; days?: number } = {}) =>
  line({ v: 3, kind: 'decided', at: ago(o.days ?? 1), session: o.session ?? 's1', agent: o.agent ?? null, repo: o.repo ?? 'dan/app', branch: 'b', mergeBase: null, path: o.path ?? 'src/a.ts', call: 'c', decision: o.decision ?? 'proceed', reason: 'r' })
const unread = (decision: 'held' | 'passed', days = 1) => line({ v: 1, kind: 'unread', at: ago(days), session: 's1', agent: null, repo: 'dan/app', word: 'sed', why: 'x', decision })
const unjudged = (days = 1) => line({ v: 1, kind: 'unjudged', at: ago(days), session: 's1', agent: null, path: 'src/a.ts', why: 'it has no origin remote' })
const err = (days = 1) => line({ v: 1, kind: 'error', at: ago(days), session: 's1', path: '/w/app/src/a.ts', error: 'boom' })

const read = (...lines: string[]): Read => ({ state: 'read', texts: [lines.join('\n') + '\n'] })
const none: Read = { state: 'missing' }
const TAIL = "Counts are this Mac's only: the other Mac keeps its own log."

test('the windows are a week for the line and thirty days and five sessions for an escalation', () => {
  expect(LINE_EVERY_MS).toBe(7 * DAY_MS)
  expect(ESCALATE_WINDOW_MS).toBe(30 * DAY_MS)
  expect(ESCALATE_AGAIN_MS).toBe(30 * DAY_MS)
  expect(ESCALATE_SESSIONS).toBe(5)
})

test('the weekly line counts each kind of record in the last seven days, and ends naming the other Mac', () => {
  const log = read(
    loaded('s1'), loaded('s1', 2), loaded('s2'),
    judged(), judged({ decision: 'held' }), judged({ decision: 'held' }), judged({ decision: 'held', applied: 'Proceed anyway' }),
    judged({ state: 'unread' }), unread('held'), unread('passed'),
    decided(), decided({ decision: 'fold' }), decided({ decision: 'restructure' }), decided(),
    unjudged(), unjudged(),
    // Older than the week: none of these count.
    loaded('s9', 8), judged({ days: 8, decision: 'held' }), decided({ days: 8 }), unjudged(8),
  )
  expect(weeklyLine(log, read(err(), err(9)), NOW)).toBe(
    'Area check, this Mac, last 7 days: loaded in 2 sessions; 7 first writes judged, 3 held; decided 2 proceed, 1 fold, 1 restructure, and 1 let through by Dan\'s standing answer; 1 judged with the issue list unread; 2 not judged; 1 error. ' + TAIL,
  )
})

const UNREAD = { unread: 'not read within 7 seconds' }
const READ = { net: 8, size: null, fixes: 0, rank: null, crosses: false }
const firstEdits = (n: number, growth: object, at = 'a', days = 1) =>
  Array.from({ length: n }, (_, i) => line({ v: 2, kind: 'judged', at: ago(days), session: 's1', agent: null, repo: 'dan/app', path: `src/${at}${i}.ts`, decision: 'quiet', issues: { state: 'read', count: 3 }, matches: [], growth }))
const GROWTH_SAID = 'judged without knowing how fast the file is growing'

test('a week when most first edits were judged with growth unread says so in one sentence with the two counts (#4595)', () => {
  const said = weeklyLine(read(loaded('s1'), ...firstEdits(31, UNREAD), ...firstEdits(29, READ, 'b')), none, NOW)
  expect(said).toContain('0 errors. Most first edits were judged without knowing how fast the file is growing, 31 of 60 with each file counted once for a session or agent, so none of those 31 could be held for fast growth. ' + TAIL)
})

test('a week when half or fewer first edits were judged with growth unread says nothing about it (#4595)', () => {
  expect(weeklyLine(read(loaded('s1'), ...firstEdits(30, UNREAD), ...firstEdits(30, READ, 'b')), none, NOW)).not.toContain(GROWTH_SAID)
  expect(weeklyLine(read(loaded('s1'), ...firstEdits(60, READ)), none, NOW)).not.toContain(GROWTH_SAID)
})

test('under fifty first edits the week says nothing about the rate, and at fifty it does (#4595)', () => {
  expect(FIRST_EDITS_FLOOR).toBe(50)
  expect(weeklyLine(read(loaded('s1'), ...firstEdits(49, UNREAD)), none, NOW)).not.toContain(GROWTH_SAID)
  expect(weeklyLine(read(loaded('s1'), ...firstEdits(50, UNREAD)), none, NOW)).toContain('50 of 50')
})

test('a file judged again and again with growth unread is one first edit, by its first record, and another agent is another (#4595)', () => {
  const again = Array.from({ length: 100 }, () => line({ v: 2, kind: 'judged', at: ago(1), session: 's1', agent: null, repo: 'dan/app', path: 'src/a0.ts', decision: 'quiet', issues: { state: 'read', count: 3 }, matches: [], growth: UNREAD }))
  expect(weeklyLine(read(loaded('s1'), ...again, ...firstEdits(59, READ, 'b')), none, NOW)).not.toContain(GROWTH_SAID)
  const later = firstEdits(60, READ, 'a', 1)
  const first = firstEdits(60, UNREAD, 'a', 2)
  expect(weeklyLine(read(loaded('s1'), ...later, ...first), none, NOW)).toContain('60 of 60')
  const agents = Array.from({ length: 60 }, (_, i) => line({ v: 2, kind: 'judged', at: ago(1), session: 's1', agent: `a${i}`, repo: 'dan/app', path: 'src/a.ts', decision: 'quiet', growth: UNREAD }))
  expect(weeklyLine(read(loaded('s1'), ...agents), none, NOW)).toContain('60 of 60')
})

test('records of another week, and records that say nothing of growth, are not in the growth counts (#4595)', () => {
  const old = firstEdits(60, UNREAD, 'old', 8)
  expect(weeklyLine(read(loaded('s1'), ...old, ...firstEdits(50, READ)), none, NOW)).not.toContain(GROWTH_SAID)
  expect(weeklyLine(read(loaded('s1'), ...old, judged(), unread('held'), ...firstEdits(50, UNREAD)), none, NOW)).toContain('50 of 50')
})

const UNLISTED = { files: { state: 'unlisted', why: 'not read within 7 seconds' } }
const LISTED = { files: { state: 'listed', count: 2400 } }
const listEdits = (n: number, files: object, at = 'a', o: { days?: number; agent?: string; growth?: object } = {}) =>
  Array.from({ length: n }, (_, i) => line({ v: 2, kind: 'judged', at: ago(o.days ?? 1), session: 's1', agent: o.agent ?? null, repo: 'dan/app', path: `src/${at}${i}.ts`, decision: 'quiet', issues: { state: 'read', count: 3 }, matches: [], growth: o.growth ?? READ, ...files }))
const LIST_SAID = "judged without the list of the repository's files"
const weekOf = (...lines: string[]) => weeklyLine(read(loaded('s1'), ...lines), none, NOW)

test('a week when most first edits were judged with no list of files says so in one sentence with the two counts (#6152)', () => {
  expect(weekOf(...listEdits(31, UNLISTED), ...listEdits(29, LISTED, 'b'))).toContain(
    "0 errors. Most first edits were judged without the list of the repository's files, 31 of 60 with each file counted once for a session or agent, so none of those 31 could be held because an issue names another file in the same folder. " + TAIL,
  )
})

test('a week when half or fewer first edits were judged with no list of files says nothing about it (#6152)', () => {
  expect(weekOf(...listEdits(30, UNLISTED), ...listEdits(30, LISTED, 'b'))).not.toContain(LIST_SAID)
  expect(weekOf(...listEdits(60, LISTED))).not.toContain(LIST_SAID)
})

test('under fifty first edits that say whether the list was read, the week says nothing about the rate, and at fifty it does (#6152)', () => {
  expect(weekOf(...listEdits(49, UNLISTED))).not.toContain(LIST_SAID)
  expect(weekOf(...listEdits(50, UNLISTED))).toContain(`${LIST_SAID}, 50 of 50 `)
})

test('a record from before the list was recorded, or whose files says neither, is left out of the rate (#6152)', () => {
  const older = firstEdits(60, READ, 'old')
  expect(weekOf(...older)).not.toContain(LIST_SAID)
  expect(weekOf(...older, ...listEdits(49, UNLISTED))).not.toContain(LIST_SAID)
  expect(weekOf(...older, ...listEdits(50, UNLISTED))).toContain(`${LIST_SAID}, 50 of 50 `)
  const odd = [{ files: null }, { files: 'unlisted' }, { files: {} }, { files: { state: 'other' } }].flatMap((f, i) => listEdits(20, f, `odd${i}-`))
  expect(weekOf(...odd, ...listEdits(50, UNLISTED))).toContain(`${LIST_SAID}, 50 of 50 `)
})

test('a file judged again and again with no list is one first edit, by its first record in the week, and another agent is another (#6152)', () => {
  const again = Array.from({ length: 100 }, () => listEdits(1, UNLISTED)[0]!)
  expect(weekOf(...again, ...listEdits(59, LISTED, 'b'))).not.toContain(LIST_SAID)
  expect(weekOf(...listEdits(60, LISTED), ...listEdits(60, UNLISTED, 'a', { days: 2 }))).toContain(`${LIST_SAID}, 60 of 60 `)
  expect(weekOf(...Array.from({ length: 60 }, (_, i) => listEdits(1, UNLISTED, 'a', { agent: `a${i}` })[0]!))).toContain(`${LIST_SAID}, 60 of 60 `)
  expect(weekOf(...listEdits(60, UNLISTED, 'old', { days: 8 }), ...listEdits(50, LISTED))).not.toContain(LIST_SAID)
})

test('the list and the growth are counted apart, and a week short of both says both, never a path or why (#6152)', () => {
  const both = weekOf(...listEdits(60, UNLISTED, 'a', { growth: UNREAD }))
  expect(both).toContain(GROWTH_SAID)
  expect(both).toContain(LIST_SAID)
  expect(both).not.toContain('src/')
  expect(both).not.toContain('7 seconds')
  expect(weekOf(...listEdits(60, LISTED, 'a', { growth: UNREAD }))).not.toContain(LIST_SAID)
  expect(weekOf(...listEdits(60, UNLISTED))).not.toContain(GROWTH_SAID)
})

test('a missing errors file is no errors, an unreadable one is said, never zero (L90)', () => {
  const log = read(loaded('s1'))
  expect(weeklyLine(log, none, NOW)).toContain('; 0 errors. ')
  const said = weeklyLine(log, { state: 'unreadable', code: 'EACCES' }, NOW)
  expect(said).toContain('errors not counted, the errors file could not be read (EACCES)')
  expect(said).not.toContain('0 errors')
})

test('lines of the errors file that cannot be read are said beside the count, never dropped (L90)', () => {
  const log = read(loaded('s1'))
  const partly = weeklyLine(log, read(err(), 'garbage', '{"half":'), NOW)
  expect(partly).toContain('; 1 error, and 2 lines of the errors file could not be read. ')
  const wholly = weeklyLine(log, read('garbage', '{"half":'), NOW)
  expect(wholly).toContain('errors not counted, none of the errors file\'s 2 lines could be read')
  expect(wholly).not.toContain('0 errors')
})

test('a log that does not exist, cannot be read, or holds no readable line says so instead of zeros (L90)', () => {
  expect(weeklyLine(none, none, NOW)).toBe('Area check, this Mac, last 7 days: no load record, the log does not exist, so the mod has never started here. ' + TAIL)
  expect(weeklyLine({ state: 'unreadable', code: 'EACCES' }, none, NOW)).toBe('Area check, this Mac, last 7 days: no counts, the log could not be read (EACCES). ' + TAIL)
  expect(weeklyLine({ state: 'read', texts: ['not json\n{"half":\n'] }, none, NOW)).toBe('Area check, this Mac, last 7 days: no counts, none of its 2 lines could be read. ' + TAIL)
})

test('no load record in the week is said as the mod not starting, not as zero firings', () => {
  expect(weeklyLine(read(loaded('s1', 9)), none, NOW)).toBe(
    'Area check, this Mac, last 7 days: no load record in 7 days, so the mod did not start here; that is not zero firings. ' + TAIL,
  )
  // Anything else recorded in the week is still counted after it.
  expect(weeklyLine(read(judged({ decision: 'held' })), none, NOW)).toContain('that is not zero firings; 1 first write judged, 1 held;')
})

test('lines that cannot be read are counted and named, and an at that is not a time is one of them (L50)', () => {
  const out = weeklyLine(read(loaded('s1'), 'garbage', line({ kind: 'loaded', at: 'soon', session: 's2' })), none, NOW)
  expect(out).toContain('loaded in 1 session;')
  expect(out).toContain('2 lines of the log could not be read and were skipped')
})

test('the same line in two files (a crash between rotation steps) is counted once', () => {
  const j = judged({ decision: 'held' })
  const { records, malformed } = parseLines([`${loaded('s1')}\n${j}\n`, `${j}\n`])
  expect(records.length).toBe(2)
  expect(malformed).toBe(0)
})

test('the weekly line carries counts only, never a path from a work repository', () => {
  const out = weeklyLine(read(loaded('s1'), judged({ path: 'secret/work/thing.ts', repo: 'acme/private', decision: 'held' }), err()), read(err()), NOW)
  expect(out).not.toContain('secret/work')
  expect(out).not.toContain('acme')
  expect(out).not.toContain('/w/app')
})

test('the line is due once a week: a missing, invalid or future stamp is due, 6.9 days is not, 7 days is', () => {
  expect(lineDue(null, NOW)).toBe(true)
  expect(lineDue('soon', NOW)).toBe(true)
  expect(lineDue(String(NOW + DAY_MS), NOW)).toBe(true)
  expect(lineDue(String(NOW - 6.9 * DAY_MS), NOW)).toBe(false)
  expect(lineDue(String(NOW - 7 * DAY_MS), NOW)).toBe(true)
})

test('a rotated file name gives back the time rotationStamp wrote into it', () => {
  const at = Date.parse('2026-10-30T08:15:42.123Z')
  expect(stampTime(`${rotationStamp(at, 'abc-123')}.jsonl`)).toBe(at)
  expect(stampTime(`${rotationStamp(at, 'abc_1.2')}.rotating`)).toBe(at)
  expect(stampTime('nonsense.jsonl')).toBe(null)
})

test('the files read are every .rotating file and the archives rotated inside the window, never the decision copies', () => {
  const old = rotationStamp(NOW - 40 * DAY_MS, 's')
  const recent = rotationStamp(NOW - 3 * DAY_MS, 's')
  const names = [`${old}.jsonl`, `${old}.decisions.jsonl`, `${recent}.jsonl`, `${recent}.decisions.jsonl`, `${old}.rotating`, 'odd.jsonl', `${recent}.decisions.9.tmp`]
  expect(windowFiles(names, NOW - 30 * DAY_MS).sort()).toEqual([`${old}.rotating`, `${recent}.jsonl`, 'odd.jsonl'].sort())
})

const fiveSessions = (o: { days?: number } = {}) => ['a', 'b', 'c', 'd', 'e'].map(s => decided({ session: s, days: o.days }))
const recs = (...lines: string[]) => parseLines([lines.join('\n')]).records

test('a file proceeded past in five sessions in thirty days, with no issue naming it, escalates; four does not', () => {
  const five = escalations(recs(judged({ decision: 'held' }), ...fiveSessions()), 'Dan/App', NOW)
  expect(five).toEqual([{ repo: 'dan/app', path: 'src/a.ts', sessions: 5 }])
  expect(escalations(recs(judged(), ...fiveSessions().slice(1)), 'dan/app', NOW)).toEqual([])
})

test('four agents in one session count as one session', () => {
  const r = recs(judged(), ...['a', 'b', 'c', 'd'].map(s => decided({ session: s })), ...[1, 2, 3, 4].map(n => decided({ session: 'x', agent: `ag${n}` })))
  expect(escalations(r, 'dan/app', NOW)).toEqual([{ repo: 'dan/app', path: 'src/a.ts', sessions: 5 }])
  const four = recs(judged(), ...['a', 'b', 'c'].map(s => decided({ session: s })), ...[1, 2, 3, 4].map(n => decided({ session: 'x', agent: `ag${n}` })))
  expect(escalations(four, 'dan/app', NOW)).toEqual([])
})

test('an issue naming the file, or an issue list read unread or truncated, stops the escalation', () => {
  expect(escalations(recs(judged({ matches: [{ n: 7 }] }), ...fiveSessions()), 'dan/app', NOW)).toEqual([])
  expect(escalations(recs(judged({ state: 'unread' }), ...fiveSessions()), 'dan/app', NOW)).toEqual([])
  expect(escalations(recs(judged({ state: 'truncated' }), ...fiveSessions()), 'dan/app', NOW)).toEqual([])
  // No judged record in the window: nothing says no issue names it.
  expect(escalations(recs(...fiveSessions()), 'dan/app', NOW)).toEqual([])
  // The newest judgement decides: an older match no longer stops it.
  expect(escalations(recs(judged({ matches: [{ n: 7 }], days: 9 }), judged({ days: 2 }), ...fiveSessions()), 'dan/app', NOW).length).toBe(1)
})

test('only proceed counts, never fold, restructure or Dan\'s standing answer, and only inside thirty days, only for this repo', () => {
  const folds = ['a', 'b', 'c', 'd', 'e'].map(s => decided({ session: s, decision: 'fold' }))
  expect(escalations(recs(judged(), ...folds), 'dan/app', NOW)).toEqual([])
  const applied = ['a', 'b', 'c', 'd', 'e'].map(s => judged({ session: s, decision: 'held', applied: 'Proceed anyway' }))
  expect(escalations(recs(...applied), 'dan/app', NOW)).toEqual([])
  expect(escalations(recs(judged(), ...fiveSessions({ days: 31 })), 'dan/app', NOW)).toEqual([])
  expect(escalations(recs(judged(), ...fiveSessions()), 'dan/other', NOW)).toEqual([])
})

test('a claim is stale after thirty days, and a claim that cannot be read is stale', () => {
  expect(claimStale(JSON.stringify({ at: NOW - 29 * DAY_MS }), NOW)).toBe(false)
  expect(claimStale(JSON.stringify({ at: NOW - 30 * DAY_MS }), NOW)).toBe(true)
  expect(claimStale('{', NOW)).toBe(true)
  expect(claimStale(JSON.stringify({ at: 'x' }), NOW)).toBe(true)
})

test('a claim stamped in the future is stale, so a skewed clock costs one extra note, never silence', () => {
  expect(claimStale(JSON.stringify({ at: NOW + DAY_MS }), NOW)).toBe(true)
  expect(claimStale(JSON.stringify({ at: NOW }), NOW)).toBe(false)
})

test('the key is the repository lowercased and the path, and the note names the count and the file', () => {
  expect(escalationKey({ repo: 'Dan/App', path: 'src/a.ts', sessions: 5 })).toBe('dan/app\nsrc/a.ts')
  const note = escalationNote({ repo: 'dan/app', path: 'src/a.ts', sessions: 6 })
  expect(note).toContain('src/a.ts')
  expect(note).toContain('6 sessions')
  expect(note).toContain('30 days')
  expect(note.length).toBeLessThan(500)
})

test("a reader's proceed for one call, which clears nothing on the file, does not count toward escalating it (#5706)", () => {
  const once = ['a', 'b', 'c', 'd', 'e'].map(s => line({ v: 3, kind: 'decided', at: ago(1), session: s, agent: 'r1', agentType: 'reader', once: true, repo: 'dan/app', branch: 'b', mergeBase: null, path: 'src/a.ts', call: 'c', decision: 'proceed', reason: 'r' }))
  expect(escalations(recs(judged({ decision: 'held' }), ...once), 'dan/app', NOW)).toEqual([])
  expect(escalations(recs(judged({ decision: 'held' }), ...once.slice(1), decided({ session: 'e' })), 'dan/app', NOW)).toEqual([])
  expect(escalations(recs(judged({ decision: 'held' }), ...once, ...fiveSessions()), 'dan/app', NOW)).toEqual([{ repo: 'dan/app', path: 'src/a.ts', sessions: 5 }])
})

test("a one call proceed counts toward escalating a file unless the agent was read as a reader: one whose type could not be read may be a builder (#5706)", () => {
  const once = (who: object) => ['a', 'b', 'c', 'd', 'e'].map(s => line({ v: 3, kind: 'decided', at: ago(1), session: s, agent: 'u1', ...who, once: true, repo: 'dan/app', branch: 'b', mergeBase: null, path: 'src/a.ts', call: 'c', decision: 'proceed', reason: 'r' }))
  const unread = once({ agentType: null, agentTypeUnread: 'Claude Code lists no type for this agent' })
  expect(escalations(recs(judged({ decision: 'held' }), ...unread), 'dan/app', NOW)).toEqual([{ repo: 'dan/app', path: 'src/a.ts', sessions: 5 }])
  expect(escalations(recs(judged({ decision: 'held' }), ...once({})), 'dan/app', NOW)).toEqual([{ repo: 'dan/app', path: 'src/a.ts', sessions: 5 }])
  expect(escalations(recs(judged({ decision: 'held' }), ...once({ agentType: READER_TYPE })), 'dan/app', NOW)).toEqual([])
})
