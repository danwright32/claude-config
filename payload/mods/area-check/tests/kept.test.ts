import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { KEPT_LOOK_MS, keptName, keptText, readKept, type GrowthReading } from '../hooks/kept.ts'
import { DEADLINE_MS, GROWTH_READ_MS, RULE_VERSION, rankingKey } from '../hooks/rules.ts'
import { weeklyLine } from '../hooks/weekly.ts'
import { APP, DIR, ENGINE_KEEPS, ERRORS, KIT, SHA, SLACK, T0, TRACKED, editFor, growthReadLines, logsRun, refusal, world } from './world.ts'

const FILE = `${DIR}/growth/dan%2Fapp.json`
const NEXT = 'ffff00'
const BIG = `${APP}/src/big.ts`
const STRIPE = `${APP}/src/pay/stripe.ts`
const SLOW_LOG_MS = 9_100
const HOUR_MS = 3_600_000
const READ_AT = T0 - HOUR_MS

const reading = (over: Partial<GrowthReading> = {}): GrowthReading => ({
  key: rankingKey(over.repo ?? 'dan/app', over.sha ?? SHA, over.at ?? READ_AT),
  repo: 'dan/app',
  rev: 'origin/main',
  rule: RULE_VERSION,
  at: READ_AT,
  sha: SHA,
  ranked: { top: ['src/big.ts'], facts: { 'src/big.ts': { net: 640, size: 2400, fixes: 1, rank: 1 } } },
  tracked: TRACKED.split('\n'),
  ...over,
})
const changed = (change: (v: Record<string, unknown>) => void): string => {
  const v = JSON.parse(keptText(reading())) as Record<string, unknown>
  change(v)
  return JSON.stringify(v)
}
const readBack = (text: string | undefined): Partial<GrowthReading> => {
  const r = readKept(text ?? '', 'dan/app')
  return 'reading' in r ? r.reading : {}
}
const growthOf = (record: Record<string, unknown> | undefined) => (record?.growth ?? {}) as { unread?: string }

test('a growth reading comes back whole from the text it is kept as', () => {
  expect(readKept(keptText(reading()), 'dan/app')).toEqual({ reading: reading() })
  expect(keptName('dan/app')).toBe('dan%2Fapp.json')
  expect(keptName('../dan/app')).not.toContain('/')
})

test('a finished growth read is kept on disk with the repository and the commit it was read at', KIT, async ($, on) => {
  const w = world($, on)
  await editFor($ as never, w, SLACK, 'c1', 100)
  expect(Object.keys(w.ctl.kept)).toEqual([FILE])
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ repo: 'dan/app', sha: SHA, ranked: { top: ['src/big.ts'] }, tracked: TRACKED.split('\n') })
})

test("a new session's first edit is judged at once by the reading an earlier session kept", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.kept[FILE] = keptText(reading())
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c1', 100)
  expect(refusal(r)).toContain('Rough: grew 640 lines net in 90 days')
  const [first] = w.judged()
  expect(first).toMatchObject({ path: 'src/big.ts', decision: 'held', why: ['growth'], growth: { net: 640, crosses: true }, growthKept: new Date(READ_AT).toISOString() })
  expect(first?.growthHead).toBeUndefined()
  expect(first?.ms as number).toBeLessThan(1_000)
  expect(logsRun(w)).toBe(0)
})

test('a kept reading of an older commit judges only once the new read has outrun the edit, and the record and the hold name its commit', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.kept[FILE] = keptText(reading())
  w.ctl.sha = NEXT
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c1', DEADLINE_MS + 100)
  expect(refusal(r)).toContain('Rough: grew 640 lines net in 90 days')
  expect(refusal(r)).toContain(`read at commit ${SHA}, not the newest`)
  expect(w.judged()[0]).toMatchObject({ decision: 'held', head: NEXT, growthHead: SHA, growthKept: new Date(READ_AT).toISOString(), growth: { net: 640 } })
  expect(w.judged()[0]?.ms as number).toBeGreaterThanOrEqual(DEADLINE_MS)
  expect(logsRun(w)).toBe(1)
  await w.clock.advance(3_000)
  await editFor($ as never, w, SLACK, 'c2', 100)
  expect(w.judged()[1]).toMatchObject({ path: 'src/lib/slack.ts', head: NEXT, growth: { net: 8 } })
  expect(w.judged()[1]?.growthHead).toBeUndefined()
  expect(w.judged()[1]?.growthKept).toBeUndefined()
  expect(readBack(w.ctl.kept[FILE]).sha).toBe(NEXT)
})

test('a kept reading of a commit that is not behind the branch is never used, and the edit says so', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.kept[FILE] = keptText(reading())
  w.ctl.sha = NEXT
  w.ctl.unrelated = [SHA]
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c1', DEADLINE_MS + 100)
  expect(r.result).toBe('done')
  expect(Object.keys(growthOf(w.judged()[0]))).toEqual(['unread'])
  expect(growthOf(w.judged()[0]).unread).toContain('the reading kept on this Mac could not be used (it was read at a commit this branch is not known to hold)')
})

test('a reading made earlier in the same session is not used once the branch no longer holds its commit', KIT, async ($, on) => {
  const w = world($, on)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  w.ctl.sha = NEXT
  w.ctl.unrelated = [SHA]
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(r.result).toBe('done')
  expect(Object.keys(growthOf(w.judged()[1]))).toEqual(['unread'])
})

const NOT_USED: [string, string, string][] = [
  ['a file cut short', keptText(reading()).slice(0, -20), 'it is not a whole growth reading'],
  ['an empty file', '', 'it is not a whole growth reading'],
  ['a file that is not JSON', 'not a reading\n', 'it is not a whole growth reading'],
  ['an empty object', '{}', 'it was not kept by this version'],
  ['a list', '[]', 'it is not a growth reading'],
  ['null', 'null', 'it is not a growth reading'],
  ['a file of another format', changed(v => { v.format = 0 }), 'it was not kept by this version'],
  ['a file written under an older rule version', changed(v => { v.rule = RULE_VERSION - 1 }), 'it was not kept by this version'],
  ['a file written under another bar', changed(v => { v.bar = '{}' }), 'it was not kept by this version'],
  ['a file with no growth facts', changed(v => { v.ranked = { top: [] } }), 'it is not a growth reading'],
  ['a file whose growth is not numbers', changed(v => { v.ranked = { top: [], facts: { 'src/big.ts': { net: '640', size: null, fixes: 0, rank: null } } } }), 'it is not a growth reading'],
  ['a file whose list names a file it has no growth for', changed(v => { v.ranked = { top: ['src/big.ts'], facts: {} } }), 'it is not a growth reading'],
  ['a file with no list of files', changed(v => { delete v.tracked }), 'it is not a growth reading'],
  ['a file with no time', changed(v => { v.at = null }), 'it is not a growth reading'],
  ['a reading of another repository', changed(v => { v.repo = 'dan/other' }), 'it is of another repository or commit than it says'],
  ['a reading naming two commits', changed(v => { v.sha = NEXT }), 'it is of another repository or commit than it says'],
  ['a reading over a day old', keptText(reading({ at: T0 - 25 * HOUR_MS })), 'it is over a day old, or of another default branch'],
  ['a reading of another default branch', keptText(reading({ rev: 'origin/master' })), 'it is over a day old, or of another default branch'],
]
for (const [what, text, why] of NOT_USED) {
  test(`${what} kept in place of a reading leaves growth unread with why, never no growth`, KIT, async ($, on) => {
    const w = world($, on)
    w.ctl.kept[FILE] = text
    w.ctl.logMs = SLOW_LOG_MS
    const r = await editFor($ as never, w, BIG, 'c1', DEADLINE_MS + 100)
    expect(r.result).toBe('done')
    expect(Object.keys(growthOf(w.judged()[0]))).toEqual(['unread'])
    expect(growthOf(w.judged()[0]).unread).toContain('not read within 7 seconds')
    expect(growthOf(w.judged()[0]).unread).toContain(`the reading kept on this Mac could not be used (${why}`)
    await w.clock.advance(3_000)
    expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: SHA, ranked: { facts: { 'src/big.ts': { net: 800 } } } })
  })
}

test('a kept reading that cannot be opened, and one that never answers, leave growth unread and the growth read still made', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.lookFails = 'Permission denied'
  w.ctl.logMs = SLOW_LOG_MS
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  expect(growthOf(w.judged()[0]).unread).toContain('the reading kept on this Mac could not be used (Permission denied)')
  await w.clock.advance(3_000)
  w.ctl.lookFails = undefined
  w.ctl.lookMs = 60_000
  w.ctl.sha = NEXT
  w.ctl.unrelated = [SHA]
  await editFor($ as never, w, SLACK, 'c2', DEADLINE_MS + 100)
  expect(growthOf(w.judged()[1]).unread).toContain(`still running after ${KEPT_LOOK_MS} ms`)
  await w.clock.advance(6_000)
  await editFor($ as never, w, BIG, 'c3', 100)
  expect(w.judged()[2]).toMatchObject({ path: 'src/big.ts', decision: 'held', head: NEXT, growth: { net: 800 } })
})

test('no reading kept is not a fault, so the edit says only that growth was not read in time', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  expect(growthOf(w.judged()[0]).unread).toBe('not read within 7 seconds')
})

test('a reading that cannot be written, as on a full disk, still judges its own session, and the failure is kept', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.keepFails = 'No space left on device'
  const r = await editFor($ as never, w, BIG, 'c1', 100)
  expect(refusal(r)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.ctl.kept).toEqual({})
  expect(w.records(ERRORS).map(e => e.error)).toEqual(['the growth reading could not be kept: No space left on device'])
  expect(w.logs.join('\n')).toContain('could not keep its growth reading for later sessions')
})

const bytesOf = (text: string | undefined) => new TextEncoder().encode(text ?? '').length
const padded = (pad: number) => `${TRACKED}\n${'p'.repeat(pad)}`

test('a reading of exactly the bytes a read gives back is kept, and one a byte longer is refused with its size named', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tracked = padded(1)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  const most = ENGINE_KEEPS - bytesOf(w.ctl.kept[FILE]) + 1
  w.ctl.sha = NEXT
  w.ctl.tracked = padded(most)
  await editFor($ as never, w, SLACK, 'c2', 100)
  expect(bytesOf(w.ctl.kept[FILE])).toBe(ENGINE_KEEPS)
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: NEXT })
  expect(w.records(ERRORS)).toEqual([])
  w.ctl.sha = 'eeee00'
  w.ctl.tracked = padded(most + 1)
  const r = await editFor($ as never, w, BIG, 'c3', 100)
  expect(refusal(r)).toContain('Rough: grew 800 lines net in 90 days')
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: NEXT })
  expect(w.records(ERRORS).map(e => e.error)).toEqual([`the growth reading could not be kept: it is ${ENGINE_KEEPS + 1} bytes, over the ${ENGINE_KEEPS} that can be read back`])
  expect(w.logs.join('\n')).toContain('could not keep its growth reading for later sessions')
})

const LOG_END = '\n900\t100\tsrc/big.ts'
const logOf = (bytes: number) => `\x1e${'x'.repeat(bytes - 1 - LOG_END.length)}${LOG_END}`
const cutPrint = (git: string) => `git ${git} printed more than the ${ENGINE_KEEPS} bytes a read gives back`

test('a print of history that was cut short is never read as the whole history: growth is unread, and nothing is kept from it', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.numstat = logOf(ENGINE_KEEPS)
  const whole = await editFor($ as never, w, BIG, 'c1', 100)
  expect(refusal(whole)).toContain('Rough: grew 800 lines net in 90 days')
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: SHA, ranked: { facts: { 'src/big.ts': { net: 800 } } } })
  expect(w.records(ERRORS)).toEqual([])
  w.ctl.sha = NEXT
  w.ctl.numstat = logOf(ENGINE_KEEPS + 1)
  const r = await editFor($ as never, w, STRIPE, 'c2', 100)
  expect(r.result).toBe('done')
  expect(w.judged()[1]).toMatchObject({ path: 'src/pay/stripe.ts', decision: 'quiet', head: NEXT, growth: { unread: cutPrint('log') } })
  expect(Object.keys(growthOf(w.judged()[1]))).toEqual(['unread'])
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: SHA })
  expect(w.records(ERRORS)).toEqual([])
})

test('a hold made while the print of history is cut says its growth could not be read, in the words for any growth not read', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.numstat = logOf(ENGINE_KEEPS + 1)
  const r = await editFor($ as never, w, SLACK, 'c1', 100)
  expect(refusal(r)).toContain('The area check held this Edit')
  expect(refusal(r)).toContain(`Its growth could not be read (${cutPrint('log')}).`)
  expect(refusal(r)).not.toContain('Rough:')
  expect(w.judged()[0]).toMatchObject({ path: 'src/lib/slack.ts', decision: 'held', why: ['issues'], growth: { unread: cutPrint('log') } })
})

const CUT_PRINTS: [string, (w: ReturnType<typeof world>) => void, string][] = [
  ['the list of files', w => { w.ctl.tracked = padded(ENGINE_KEEPS) }, 'ls-tree'],
  ['the line counts', w => { w.ctl.lines = `origin/main:src/big.ts:2400\n${'p'.repeat(ENGINE_KEEPS)}` }, 'grep'],
  ["the default branch's commit", w => { w.ctl.sha = 'a'.repeat(ENGINE_KEEPS) }, 'rev-parse'],
]
for (const [what, cut, git] of CUT_PRINTS) {
  test(`${what} cut short leaves growth unread too, naming the print that was cut, and no reading is made or kept`, KIT, async ($, on) => {
    const w = world($, on)
    cut(w)
    const r = await editFor($ as never, w, BIG, 'c1', 100)
    expect(r.result).toBe('done')
    expect(w.judged()[0]).toMatchObject({ path: 'src/big.ts', decision: 'quiet', growth: { unread: cutPrint(git) } })
    expect(Object.keys(growthOf(w.judged()[0]))).toEqual(['unread'])
    expect(w.ctl.kept).toEqual({})
    expect(w.records(ERRORS)).toEqual([])
  })
}

test('a merge base whose print was cut is recorded as not read, never as a commit', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.bases.HEAD = 'b'.repeat(ENGINE_KEEPS)
  const r = await editFor($ as never, w, SLACK, 'c1', 100)
  expect(refusal(r)).toContain('The area check held this Edit')
  expect(w.judged()[0]).toMatchObject({ path: 'src/lib/slack.ts', decision: 'held', mergeBase: null, growth: { net: 8 } })
})

test('a reading an earlier session kept still judges while the print of history is cut, at its own commit and at the next', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.kept[FILE] = keptText(reading())
  w.ctl.numstat = logOf(ENGINE_KEEPS + 1)
  const same = await editFor($ as never, w, BIG, 'c1', 100)
  expect(refusal(same)).toContain('Rough: grew 640 lines net in 90 days')
  expect(w.judged()[0]).toMatchObject({ head: SHA, growthKept: new Date(READ_AT).toISOString(), growth: { net: 640 } })
  expect(logsRun(w)).toBe(0)
  w.ctl.sha = NEXT
  w.ctl.logMs = SLOW_LOG_MS
  await editFor($ as never, w, SLACK, 'c2', DEADLINE_MS + 100)
  expect(w.judged()[1]).toMatchObject({ path: 'src/lib/slack.ts', head: NEXT, growthHead: SHA, growthKept: new Date(READ_AT).toISOString() })
  await w.clock.advance(3_000)
  await editFor($ as never, w, STRIPE, 'c3', 100)
  expect(w.judged()[2]).toMatchObject({ path: 'src/pay/stripe.ts', head: NEXT, growth: { unread: cutPrint('log') } })
  expect(logsRun(w)).toBe(1)
  w.ctl.sha = 'eeee00'
  await editFor($ as never, w, STRIPE, 'c4', DEADLINE_MS + 100)
  expect(w.judged()[3]).toMatchObject({ path: 'src/pay/stripe.ts', head: 'eeee00', growthHead: SHA, growthReadFailed: cutPrint('log') })
  expect(Object.keys(growthOf(w.judged()[3]))).not.toContain('unread')
  expect(logsRun(w)).toBe(2)
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: SHA })
})

test('a print of history cut once is not read again for that commit that day, and a new commit or a new day is read again', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.numstat = logOf(ENGINE_KEEPS + 1)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  expect(growthOf(w.judged()[0]).unread).toBe(cutPrint('log'))
  const gitReads = growthReadLines(w).length
  const again = await editFor($ as never, w, SLACK, 'c2', 100)
  expect(refusal(again)).toContain(`Its growth could not be read (${cutPrint('log')}).`)
  expect(w.judged()[1]).toMatchObject({ path: 'src/lib/slack.ts', head: SHA, growth: { unread: cutPrint('log') } })
  expect(growthReadLines(w).length).toBe(gitReads)
  expect(logsRun(w)).toBe(1)
  w.ctl.sha = NEXT
  await editFor($ as never, w, BIG, 'c3', 100)
  expect(w.judged()[2]).toMatchObject({ path: 'src/big.ts', head: NEXT, growth: { unread: cutPrint('log') } })
  expect(logsRun(w)).toBe(2)
  await editFor($ as never, w, BIG, 'c4', 100)
  expect(logsRun(w)).toBe(2)
  await w.clock.advance(24 * HOUR_MS)
  await editFor($ as never, w, BIG, 'c5', 100)
  expect(w.judged()[4]).toMatchObject({ path: 'src/big.ts', head: NEXT, growth: { unread: cutPrint('log') } })
  expect(logsRun(w)).toBe(3)
})

test('a growth read that failed any other way is read again by the next edit: only a cut print is remembered', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = GROWTH_READ_MS + 20_000
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  await w.clock.advance(GROWTH_READ_MS)
  expect(logsRun(w)).toBe(1)
  await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(growthOf(w.judged()[1]).unread).toContain(`the read before it failed (git log was still running after ${GROWTH_READ_MS} ms)`)
  expect(logsRun(w)).toBe(2)
  w.ctl.logMs = undefined
  await w.clock.advance(GROWTH_READ_MS)
  const r = await editFor($ as never, w, BIG, 'c3', 100)
  expect(refusal(r)).toContain('Rough: grew 800 lines net in 90 days')
  expect(logsRun(w)).toBe(3)
})

const MAIL = `${APP}/src/lib/mail.ts`
const SMS = `${APP}/src/lib/sms.ts`
const beside = (w: ReturnType<typeof world>) => {
  w.files[MAIL] = 'x'
  w.files[SMS] = 'x'
}
const LIST_READ_WHOLE: [string, (w: ReturnType<typeof world>) => void, string][] = [
  ['the print of history', w => { w.ctl.numstat = logOf(ENGINE_KEEPS + 1) }, 'log'],
  ['the line counts', w => { w.ctl.lines = `origin/main:src/big.ts:2400\n${'p'.repeat(ENGINE_KEEPS)}` }, 'grep'],
]
for (const [what, cut, git] of LIST_READ_WHOLE) {
  test(`an edit beside a file an issue names is still held while ${what} is cut, at the first edit and at a later one that reads nothing`, KIT, async ($, on) => {
    const w = world($, on)
    cut(w)
    beside(w)
    const first = await editFor($ as never, w, MAIL, 'c1', 100)
    expect(refusal(first)).toContain('The area check held this Edit')
    expect(refusal(first)).toContain(`Its growth could not be read (${cutPrint(git)}).`)
    expect(w.judged()[0]).toMatchObject({ path: 'src/lib/mail.ts', decision: 'held', why: ['issues'], matches: [{ n: 41, how: 'folder' }], growth: { unread: cutPrint(git) } })
    const gitReads = growthReadLines(w).length
    const later = await editFor($ as never, w, SMS, 'c2', 100)
    expect(refusal(later)).toContain('The area check held this Edit')
    expect(w.judged()[1]).toMatchObject({ path: 'src/lib/sms.ts', decision: 'held', why: ['issues'], matches: [{ n: 41, how: 'folder' }], growth: { unread: cutPrint(git) } })
    expect(growthReadLines(w).length).toBe(gitReads)
  })
}

test('with the list of files itself cut, only the hold through a neighboring file is lost: the file an issue names is still held', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tracked = padded(ENGINE_KEEPS)
  beside(w)
  const neighbor = await editFor($ as never, w, MAIL, 'c1', 100)
  expect(neighbor.result).toBe('done')
  expect(w.judged()[0]).toMatchObject({ path: 'src/lib/mail.ts', decision: 'quiet', matches: [], growth: { unread: cutPrint('ls-tree') } })
  const named = await editFor($ as never, w, SLACK, 'c2', 100)
  expect(refusal(named)).toContain('The area check held this Edit')
  expect(w.judged()[1]).toMatchObject({ path: 'src/lib/slack.ts', decision: 'held', why: ['issues'], matches: [{ n: 41, how: 'path' }] })
})

test('an edit that joins the read a session start began, which then ends cut, is unread from that read and starts no second one', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.numstat = logOf(ENGINE_KEEPS + 1)
  w.ctl.logMs = 2_000
  beside(w)
  await $.session.start({ cwd: APP, surface: 'terminal', isInteractive: true } as never)
  await w.clock.advance(500)
  expect(logsRun(w)).toBe(1)
  const r = await editFor($ as never, w, MAIL, 'c1', 6_000)
  expect(refusal(r)).toContain(`Its growth could not be read (${cutPrint('log')}).`)
  expect(w.judged()[0]).toMatchObject({ path: 'src/lib/mail.ts', decision: 'held', matches: [{ n: 41, how: 'folder' }], growth: { unread: cutPrint('log') } })
  expect(w.judged()[0]?.ms as number).toBeLessThan(2_000)
  expect(logsRun(w)).toBe(1)
})

test('a kept reading longer than a read gives back leaves growth unread as too large to read, never as not whole', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.kept[FILE] = keptText(reading({ tracked: padded(ENGINE_KEEPS).split('\n') }))
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c1', DEADLINE_MS + 100)
  expect(r.result).toBe('done')
  expect(Object.keys(growthOf(w.judged()[0]))).toEqual(['unread'])
  expect(growthOf(w.judged()[0]).unread).toContain(`the reading kept on this Mac could not be used (it is too large to read, over the ${ENGINE_KEEPS} bytes a read gives back)`)
  expect(growthOf(w.judged()[0]).unread).not.toContain('not a whole growth reading')
  await w.clock.advance(3_000)
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: SHA, ranked: { facts: { 'src/big.ts': { net: 800 } } } })
})

test('every part of a growth read is read at one commit, however far the branch moves meanwhile', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  const p = $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: STRIPE, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(1_000)
  w.ctl.sha = NEXT
  await w.clock.advance(SLOW_LOG_MS)
  await p
  const lines = growthReadLines(w)
  expect(lines.length).toBe(3)
  expect(lines.filter(l => !l.includes(` ${SHA}`))).toEqual([])
  expect(lines.filter(l => l.includes('origin/main'))).toEqual([])
  expect(readBack(w.ctl.kept[FILE])).toMatchObject({ sha: SHA, ranked: { facts: { 'src/big.ts': { size: 2400 } } } })
})

test('a clone holding only part of the history keeps no reading for other sessions', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.isShallow = true
  const r = await editFor($ as never, w, BIG, 'c1', 100)
  expect(refusal(r)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.ctl.kept).toEqual({})
  expect(w.records(ERRORS)).toEqual([])
})

test('a reading another session kept at the new head is used without a second read of history', KIT, async ($, on) => {
  const w = world($, on)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  expect(logsRun(w)).toBe(1)
  w.ctl.sha = NEXT
  w.ctl.logMs = SLOW_LOG_MS
  w.ctl.kept[FILE] = keptText(reading({ sha: NEXT, at: T0 }))
  await editFor($ as never, w, BIG, 'c2', 100)
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'held', head: NEXT, growth: { net: 640 } })
  expect(logsRun(w)).toBe(1)
})

test('a reading that ended while an edit waited stands in for that edit when the branch has moved past it', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = 5_000
  const a = $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: STRIPE, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(1_000)
  w.ctl.sha = NEXT
  const b = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  await a
  expect(refusal(b)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.judged().at(-1)).toMatchObject({ path: 'src/big.ts', decision: 'held', head: NEXT, growthHead: SHA })
  await w.clock.advance(5_000)
})

test("a kept reading older than the session's own never takes its place", KIT, async ($, on) => {
  const w = world($, on)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  w.ctl.sha = NEXT
  w.ctl.logMs = SLOW_LOG_MS
  w.ctl.kept[FILE] = keptText(reading({ sha: 'eeee00' }))
  await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'held', growthHead: SHA, growth: { net: 800 } })
})

test('the weekly review counts growth unread from the records the check itself writes', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  await w.clock.advance(3_000)
  await editFor($ as never, w, SLACK, 'c2', 100)
  const [unread, read] = w.judged()
  const as = (record: unknown, n: number, at: string) => Array.from({ length: n }, (_, i) => JSON.stringify({ ...(record as object), path: `src/${at}${i}.ts` }))
  const week = (...lines: string[]) => weeklyLine({ state: 'read', texts: [lines.join('\n')] }, { state: 'missing' }, T0 + HOUR_MS)
  expect(week(...as(unread, 31, 'a'), ...as(read, 29, 'b'))).toContain('31 of 60')
  expect(week(...as(unread, 29, 'a'), ...as(read, 31, 'b'))).not.toContain('growing')
})

const RUN_DIR =`${APP}/run-area`
test('a run given a folder of its own keeps its reading there', { ...KIT }, async ($, on) => {
  const w = world($, on, { areaDir: RUN_DIR })
  await editFor($ as never, w, SLACK, 'c1', 100)
  expect(Object.keys(w.ctl.kept)).toEqual([`${RUN_DIR}/growth/dan%2Fapp.json`])
})
