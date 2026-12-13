import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { KEEP_DAYS } from '../hooks/passes.ts'
import { REPLACED_FORMAT, keepReplaced, readReplaced, replacedAt, replacedKey } from '../hooks/replaced.ts'
import { TRIES } from '../hooks/versions.ts'
import { HUNDRED, NONE, TWO } from './fixtures.ts'
import { APP, KIT, OLD_RELEASE, answered, answeredUnread, ask, engine, handed, offer, onBranch, said, start, treeWorld, type T$, type TW } from './world.ts'

// An invented app checked out on a branch, and a session that offers one job twice. Every expected
// sentence below is written out here and never taken from the code under test.

const CLAIM = 'mcp__bigger-is-better__claim'
const MIN = 60 * 1000
const DAY = 24 * 60 * MIN
const FILE = `${APP}/src/report.ts`
const FAILED = 'The bigger is better guard could not '

const app = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  return w
}
/** The job of the pick under `old` offered again under `by`, and Dan answering that he wants it as asked. */
const offeredAgain = async ($: T$, w: TW, old: string, by: string) => {
  const again = await offer($, { ...HUNDRED, replaces: old }, by)
  w.ctl.answer = 'As asked'
  const r = await ask($, handed(again))
  if (r.deny !== undefined) throw new Error(`the picker for offer ${by} was refused: ${r.deny}`)
}
const of = (lines: Record<string, unknown>[], kind: string) => lines.filter(l => l.kind === kind)
const offersKept = (w: TW) => Object.keys(w.store).filter(k => k.startsWith('offer:'))
const recordsKept = (w: TW) => Object.keys(w.store).filter(k => k.startsWith('replaced:'))
// What the offer tool answered before it took `replaces`, for an offer the main session makes.
const STORED = (id: string) =>
  `Offer ${id} is stored and waits on Dan's choice. The guard worded this picker from the offer and refuses any other text under its source, so send it as it is, with nothing added, and choose nothing for him. Ask him now: call AskUserQuestion with exactly this input: `
const O1 = 'the bigger version of making the report page faster (offer o1, picked 3 minutes ago)'
const REFUSED = (why: string) =>
  `The bigger is better guard refused this offer: ${why}. Nothing was stored. Name a bigger pick of this session that nothing was built under, or leave replaces out, and send the whole offer again.`
const AGAIN_HOW =
  "do not ask him with the call below: send the whole offer again with replaces set to that offer's id, and ask him with the call that answer hands you. The offer stored here then stays unanswered and holds nothing. The guard worded this picker"

test('the record of a pick offered again reads whole under its own offer and format, and says why anything else is no record', () => {
  const kept = { v: 1, offer: 'o1', by: 'o2', at: '2026-12-02T15:03:00.000Z', session: 's1' }
  expect(REPLACED_FORMAT).toBe(1)
  expect(replacedKey('o1')).toBe('replaced:o1')
  expect(readReplaced('o1', kept)).toEqual({ replaced: kept })
  expect(readReplaced('o1', 'o2')).toEqual({ unread: 'it is not a record' })
  expect(readReplaced('o1', { ...kept, v: 2 })).toEqual({ unread: 'it was written under format 2, and this version of the guard reads only format 1' })
  expect(readReplaced('o3', kept)).toEqual({ unread: 'it is the record of another offer' })
  expect(readReplaced('o1', { ...kept, by: 'o 2' })).toEqual({ unread: 'it names no offer that took the place of the pick' })
  expect(readReplaced('o1', { ...kept, by: 'o1' })).toEqual({ unread: 'it names no offer that took the place of the pick' })
  expect(readReplaced('o1', { ...kept, at: 'yesterday' })).toEqual({ unread: 'it holds no time' })
  expect(readReplaced('o1', { ...kept, session: '' })).toEqual({ unread: 'it names no session' })
})

test('the record of a pick offered again is written over whatever was kept for that pick, tried again where another write got there first, and given up once every try loses', KIT, async ($, on) => {
  const w = await app($, on)
  const record = { offer: 'o1', by: 'o2', at: '2026-12-02T15:03:00.000Z', session: 's1' }
  const first = engine()
  await keepReplaced(first.$ as never, record)
  await keepReplaced(first.$ as never, { ...record, by: 'o3' })
  expect(first.store['replaced:o1']).toEqual({ v: 1, ...record, by: 'o3' })
  expect(await replacedAt(first.$ as never, 'o1')).toEqual({ replaced: { v: 1, ...record, by: 'o3' } })
  expect(await replacedAt(first.$ as never, 'o9')).toBeUndefined()
  first.store['replaced:o9'] = 'o2'
  expect(await replacedAt(first.$ as never, 'o9')).toEqual({ unread: 'it is not a record' })
  // Another offer's record lands first, once: the write is tried again over it and kept.
  await answered($, w, 'o1', HUNDRED)
  w.tctl.race = { key: 'replaced:o1', value: { v: 1, ...record, by: 'o8' } }
  expect((await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')).deny).toBeUndefined()
  expect(w.tctl.race).toBeUndefined()
  expect(w.store['replaced:o1']).toMatchObject({ by: 'o2' })
  // A store whose every write loses to another: the tries end and nothing is kept.
  const lost = engine()
  let tries = 0
  const losing = { ...lost.$, store: { ...lost.$.store, set: async () => ((tries += 1), { isSet: false, version: 9 }) } }
  await expect(keepReplaced(losing as never, record)).rejects.toThrow('the record was changed by another write each time it was tried')
  expect(tries).toBe(TRIES)
  expect(lost.store['replaced:o1']).toBeUndefined()
})

test('#4744: an offer that says it replaces a bigger pick nothing was built under is stored as any offer is, keeps a record of the pick it replaces, lists it on its decisions line, and Dan is shown a line', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  await w.clock.advance(3 * MIN)
  const r = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')
  expect(r.deny).toBeUndefined()
  // The stored offer is the format's own: the mark is kept beside it, never in it.
  expect(w.store['offer:o2']).toMatchObject({ v: 4, id: 'o2', state: 'pending' })
  expect(JSON.stringify(w.store['offer:o2'])).not.toContain('replaces')
  expect(w.store['replaced:o1']).toMatchObject({ v: 1, offer: 'o1', by: 'o2', session: 's1' })
  expect(readReplaced('o1', w.store['replaced:o1'])).toMatchObject({ replaced: { by: 'o2' } })
  expect(of(w.decisions(), 'offered').map(l => [l.offer, l.replaced])).toEqual([
    ['o1', undefined],
    ['o2', [{ what: 'pick', offer: 'o1' }]],
  ])
  expect(JSON.stringify(of(w.decisions(), 'offered')[1]?.fields)).not.toContain('replaces')
  expect(w.logs.filter(l => l.includes('in place of'))).toEqual([
    `The bigger is better guard took offer o2 as offered in place of your pick of ${O1}, which has no job claimed under it. Once you answer offer o2, that pick no longer counts as one nothing was built under.`,
  ])
  expect(said(r)).toContain(
    `Offer o2 is stored and waits on Dan's choice. It is offered in place of Dan's pick of ${O1}, which has no claim and no dispatch under it: once Dan answers this offer, that pick no longer counts as one nothing was built under, and he was shown a line saying so. The guard worded this picker`,
  )
  // The call it hands is the picker of the new offer, and Dan's answer to it is kept as any other.
  expect(handed(r).metadata.source).toBe('bigger-is-better:o2')
  w.ctl.answer = 'As asked'
  expect((await ask($, handed(r))).deny).toBeUndefined()
  expect(w.store['offer:o2']).toMatchObject({ state: 'picked', picked: { picked: 'asked' } })
})

test('#4744: an offer is refused, each time with why, when what it says it replaces is not a bigger pick of this session that nothing was built under, and nothing is stored', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  await answered($, w, 'o2', HUNDRED, 'As asked')
  await offer($, HUNDRED, 'o3')
  await answered($, w, 'o4', NONE, 'Look for a bigger version')
  await answered($, w, 'o5', NONE, 'Go ahead as asked')
  await answered($, w, 'o6', HUNDRED)
  expect((await w.call($, CLAIM, { offer: 'o6', path: FILE })).deny).toBeUndefined()
  w.store['offer:o7'] = { v: 4, id: 'o7', state: 'picked' }
  const before = offersKept(w)
  const cases: [unknown, string, string][] = [
    [7, 'not-an-id', '"replaces" is not the id of an offer'],
    ['', 'not-an-id', '"replaces" is not the id of an offer'],
    ['o 1', 'not-an-id', '"replaces" is not the id of an offer'],
    ['o9', 'not-stored', 'no offer is stored under o9'],
    ['o7', 'unread', 'offer o7 is stored and does not read as an offer'],
    ['o3', 'pending', "offer o3 still waits on Dan's choice, so it holds no pick"],
    ['o4', 'no-pick', 'offer o4 was closed with no pick'],
    ['o2', 'not-bigger', 'Dan did not pick the bigger version of offer o2, so nothing waits to be built under it'],
    ['o5', 'not-bigger', 'Dan did not pick the bigger version of offer o5, so nothing waits to be built under it'],
    ['o6', 'named', 'a claim or a dispatch is on record under offer o6, or a record of its claims the guard cannot read, so its pick is not one nothing was built under'],
  ]
  for (const [replaces, , why] of cases) {
    const r = await offer($, { ...TWO, replaces }, 'n1')
    expect(`${String(replaces)}: ${r.deny ?? 'stored'}`).toBe(`${String(replaces)}: ${REFUSED(why)}`)
  }
  expect(offersKept(w)).toEqual(before)
  expect(recordsKept(w)).toEqual([])
  expect(of(w.decisions(), 'offered').map(l => l.offer)).not.toContain('n1')
  const refusals = of(w.events(), 'refused').filter(l => l.offer === 'n1')
  expect(refusals.map(l => l.why)).toEqual(cases.map(([, code]) => `replaces-${code}`))
  expect(refusals.map(l => l.problem)).toEqual(cases.map(([, , why]) => REFUSED(why)))
  // A pick Dan gave in an earlier session is not this session's to offer again.
  w.tctl.session = 's2'
  await start($, w)
  expect((await offer($, { ...TWO, replaces: 'o1' }, 'n2')).deny).toBe(REFUSED('Dan answered offer o1 in another session, and only that session can say its job is offered again'))
  expect(of(w.events(), 'refused').filter(l => l.offer === 'n2').map(l => l.why)).toEqual(['replaces-another-session'])
  expect(offersKept(w)).toEqual(before)
})

test('#4744: an offer that names a pick to replace and is no offer itself is refused for its own fault, and keeps no record of the pick', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  const r = await offer($, { kindOfWork: 'bug fix', replaces: 'o1' }, 'o2')
  expect(r.deny).toContain('The bigger is better guard refused this offer: ')
  expect(r.deny).not.toContain('replaces')
  expect(w.store['offer:o2']).toBeUndefined()
  expect(recordsKept(w)).toEqual([])
})

test('#4744: a pick already replaced by an offer Dan answered cannot be replaced again, while one whose second offer still waits can be', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  const second = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')
  // The second offer was never answered, so a third may take the place of the same pick.
  const third = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o3')
  expect(third.deny).toBeUndefined()
  expect(w.store['replaced:o1']).toMatchObject({ by: 'o3' })
  w.ctl.answer = 'As asked'
  expect((await ask($, handed(third))).deny).toBeUndefined()
  expect((await offer($, { ...HUNDRED, replaces: 'o1' }, 'o4')).deny).toBe(REFUSED('offer o3 already took the place of that pick, and Dan has answered it'))
  expect(w.store['replaced:o1']).toMatchObject({ by: 'o3' })
  expect(handed(second).metadata.source).toBe('bigger-is-better:o2')
})

test('#4744: where the record of the replacement cannot be kept, the offer still stands, its decisions line lists nothing as replaced, and the answer says the pick still counts', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  // The store keeps the offer and refuses every write of the record.
  w.tctl.faultsOn = 'replaced:'
  w.tctl.writesLeft = 0
  const r = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')
  w.tctl.writesLeft = undefined
  expect(r.deny).toBeUndefined()
  expect(w.store['offer:o2']).toMatchObject({ state: 'pending' })
  expect(recordsKept(w)).toEqual([])
  expect(of(w.decisions(), 'offered').map(l => [l.offer, l.replaced])).toEqual([
    ['o1', undefined],
    ['o2', undefined],
  ])
  expect(said(r)).toContain(`${FAILED}record that offer o2 takes the place of the pick under offer o1 (the store could not be written), so that pick still counts as one nothing was built under`)
  expect(said(r)).toContain("Dan's pick under offer o1 still counts as one nothing was built under: tell him so in one line. The guard worded this picker")
  expect(w.logs.filter(l => l.includes('in place of'))).toEqual([])
  expect(handed(r).metadata.source).toBe('bigger-is-better:o2')
})

test('#4744: an offer made while this session holds bigger picks nothing names is told which, and how to say it replaces one; with none held, and for an agent, the answer is the one it always was', KIT, async ($, on) => {
  const w = await app($, on)
  const first = await offer($, HUNDRED, 'o1')
  expect(first.result).toBe(`${STORED('o1')}${JSON.stringify(handed(first))}`)
  w.ctl.answer = 'Bigger (Recommended)'
  expect((await ask($, handed(first))).deny).toBeUndefined()
  await w.clock.advance(3 * MIN)
  const second = await offer($, TWO, 'o2')
  expect(second.result).toBe(
    `Offer o2 is stored and waits on Dan's choice. This session holds Dan's pick of ${O1} with no claim and no dispatch under it. If this offer is that job offered again, ${AGAIN_HOW} from the offer and refuses any other text under its source, so send it as it is, with nothing added, and choose nothing for him. Ask him now: call AskUserQuestion with exactly this input: ${JSON.stringify(handed(second))}`,
  )
  // An agent cannot know which job an earlier pick of the session was, so it is told nothing of them.
  const agents = await offer($, TWO, 'o3', { agentId: 'a1' })
  expect(agents.result).not.toContain('This session holds')
  expect(agents.result).toContain("Offer o3 is stored and waits on Dan's choice. Only the main session asks Dan: hand the id o3 back in your report with both versions, and start no work on either.")
  // Two more picks nothing names: each is listed, the newest first.
  await answered($, w, 'o4', { ...HUNDRED, subject: 'exporting rows faster' })
  await w.clock.advance(MIN)
  await answered($, w, 'o5', { ...HUNDRED, subject: 'tidying the imports' })
  const fourth = await offer($, TWO, 'o6')
  expect(said(fourth)).toContain(
    `This session holds 3 of Dan's picks of a bigger version with no claim and no dispatch under them: the bigger version of tidying the imports (offer o5, picked just now); the bigger version of exporting rows faster (offer o4, picked 1 minute ago); the bigger version of making the report page faster (offer o1, picked 4 minutes ago). If this offer is one of those jobs offered again, ${AGAIN_HOW}`,
  )
  // Once each is claimed or replaced, an offer says nothing of them.
  expect((await w.call($, CLAIM, { offer: 'o5', path: FILE })).deny).toBeUndefined()
  await offeredAgain($, w, 'o1', 'o7')
  await offeredAgain($, w, 'o4', 'o8')
  const last = await offer($, TWO, 'o9')
  expect(last.result).toBe(`${STORED('o9')}${JSON.stringify(handed(last))}`)
})

test("#4744: more picks than an answer lists are counted, and a failure to read them leaves the offer standing and is said as the guard's own", KIT, async ($, on) => {
  const w = await app($, on)
  for (const n of [1, 2, 3, 4, 5, 6, 7]) {
    await w.clock.advance(MIN)
    await answered($, w, `p${n}`, { ...HUNDRED, subject: `job ${n}` })
  }
  const r = await offer($, TWO, 'o1')
  expect(said(r)).toContain("This session holds 7 of Dan's picks of a bigger version with no claim and no dispatch under them: the bigger version of job 7 (offer p7, picked just now); the bigger version of job 6 (offer p6, picked 1 minute ago); ")
  expect(said(r)).toContain('the bigger version of job 3 (offer p3, picked 4 minutes ago); and 2 more. If this offer is one of those jobs offered again')
  expect(said(r)).not.toContain('offer p2')
  // A pass the store will not hand over fails the reading of what names each pick.
  expect((await w.call($, CLAIM, { offer: 'p7', path: FILE })).deny).toBeUndefined()
  w.tctl.plainUnread = Object.keys(w.store).filter(k => k.startsWith('pass:'))
  const blind = await offer($, TWO, 'o2')
  w.tctl.plainUnread = []
  expect(blind.deny).toBeUndefined()
  expect(blind.result).toBe(`${STORED('o2')}${JSON.stringify(handed(blind))}`)
  expect(w.logs.filter(l => l.startsWith(`${FAILED}read this session's bigger picks that nothing names`))).toHaveLength(1)
})

test('#4744: the record of a replaced pick is cleared out with the offer it was kept for, and stays while that offer does', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  await offeredAgain($, w, 'o1', 'o2')
  await w.clock.advance(DAY)
  await start($, w)
  expect(recordsKept(w)).toEqual(['replaced:o1'])
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  await start($, w)
  expect(offersKept(w)).toEqual([])
  expect(recordsKept(w)).toEqual([])
  expect(of(w.events(), 'swept').at(-1)).toMatchObject({ offers: 2, offeredAgain: 1 })
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'

// Reading the pick an offer replaces asks the store for its record of that pick at a version, so
// on an old release that read is what fails. A load of the mod keeps the first release it reads,
// so the pick is made while the release cannot be read, and the old release is read after it.
test('R28: on a Claude Code too old for the guard, an offer naming a bigger pick to replace is refused in the one line Dan is shown, with no advice to send it again, and the one after it in a few words', KIT, async ($, on) => {
  const w = await app($, on)
  await answeredUnread($, w, 'o1', HUNDRED)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger' } })
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  const before = offersKept(w)
  expect((await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')).deny).toBe(TOO_OLD)
  const after = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o3')
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(after.result).toBeUndefined()
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(w.events().filter(e => e.kind === 'too-old')).toHaveLength(1)
  expect(offersKept(w)).toEqual(before)
  expect(recordsKept(w)).toEqual([])
})
