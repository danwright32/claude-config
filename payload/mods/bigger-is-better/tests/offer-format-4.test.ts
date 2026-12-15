import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { readStored1 } from '../hooks/offer-format-1.ts'
import { readStored2 } from '../hooks/offer-format-2.ts'
import { readOffer3, readStored3 } from '../hooks/offer-format-3.ts'
import { readAsking, readOffer4, readStored4 } from '../hooks/offer-format-4.ts'
import { askInput, pickerOf, storedOffer } from '../hooks/offer.ts'
import { HUNDRED, NONE, TWO, TWO_1, withPath } from './fixtures.ts'
import { FORMAT_3_DECLINED, FORMAT_3_PICKED } from './stored-format-3.ts'
import { FORMAT_4_ASKING, FORMAT_4_CHOSE, FORMAT_4_DECLINED, FORMAT_4_PICKED } from './stored-offer-format-4.ts'
import { KIT, ask, engine, start, world } from './world.ts'

// Format 4 of an offer is format 3 with the record of a dialog open on it beside the offer, while
// the offer waits. Invented throughout: a slow report page in a made up internal tool.

const shown = () => undefined
const ASKING = FORMAT_4_ASKING.asking

test('what an offer may hold under format 4 is what it may hold under format 3: each input is read to the same offer, or refused in the same words', () => {
  const long = 'word '.repeat(121).trim()
  for (const input of [
    TWO,
    NONE,
    HUNDRED,
    TWO_1,
    withPath(TWO, 'subject', undefined),
    withPath(TWO, 'asked.plan', long),
    withPath(TWO, 'now.number', undefined),
    withPath(TWO, 'bigger.removesPaths', [' src/legacy/query.ts ', 'src/legacy/range.ts']),
    withPath(TWO, 'asked.removesPaths', ['/w/app/src/legacy/query.ts']),
    withPath(NONE, 'subject', 'retrying the nightly export'),
    withPath(TWO, 'asked.gets.unit', 'seconds'),
    { asking: ASKING },
    undefined,
  ])
    expect(readOffer4(input, shown)).toEqual(readOffer3(input, shown))
  // The record of an open dialog lies beside a stored offer and is no field of the offer itself.
  expect(readOffer4({ ...TWO, asking: ASKING }, shown).problems).toEqual(['"asking" is not a field of an offer'])
})

test('an offer stored under format 4 is read back whole: one that waits with the record of the dialog open on it, and one answered with his answer and no record', () => {
  const asking = readStored4('f4asking', FORMAT_4_ASKING)
  expect('stored' in asking && asking.stored).toEqual(FORMAT_4_ASKING)
  const picked = readStored4('f4picked', FORMAT_4_PICKED)
  expect('stored' in picked && picked.stored).toEqual(FORMAT_4_PICKED)
  expect('stored' in picked && 'asking' in picked.stored).toBe(false)
  const declined = readStored4('f4declined', FORMAT_4_DECLINED)
  expect('stored' in declined && declined.stored).toEqual(FORMAT_4_DECLINED)
  expect(readStored4('other', FORMAT_4_PICKED)).toEqual({ unread: 'it carries the id f4picked' })
  expect(readStored4('f4picked', { ...FORMAT_4_PICKED, picked: undefined })).toEqual({ unread: 'it is marked picked and holds no pick this offer has' })
})

test('a record of an open dialog is read whole or the offer is not read: each part of it that is missing or of another kind unreads the offer', () => {
  const UNREAD = { unread: 'it says a dialog on it is open and its record of that does not read' }
  for (const asking of [
    { ...ASKING, session: '' },
    { ...ASKING, session: undefined },
    { ...ASKING, pid: '4100' },
    { ...ASKING, pid: 0 },
    { ...ASKING, pid: 4100.5 },
    { ...ASKING, started: ' ' },
    { ...ASKING, cwd: undefined },
    { ...ASKING, at: 'this morning' },
    { ...ASKING, at: undefined },
    'open',
    null,
    {},
  ]) {
    expect(readAsking(asking)).toBeUndefined()
    expect(readStored4('f4asking', { ...FORMAT_4_ASKING, asking })).toEqual(UNREAD)
  }
  // A session that names no folder still asks: the folder may be empty, and nothing else may.
  expect(readAsking({ ...ASKING, cwd: '' })).toEqual({ ...ASKING, cwd: '' })
  // Only what the record is made of is read back.
  expect(readAsking({ ...ASKING, extra: 'kept by nobody' })).toEqual(ASKING)
})

test('no format before the third reads an offer of format 4, and what format 3 wrote is still read by format 3, whole, with no record of a dialog', () => {
  expect(readStored1('f4picked', FORMAT_4_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  expect(readStored2('f4picked', FORMAT_4_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  const earlier = readStored3('f3picked', FORMAT_3_PICKED)
  expect('stored' in earlier && 'asking' in earlier.stored).toBe(false)
  expect('stored' in earlier && earlier.stored).toEqual(FORMAT_3_PICKED)
  const declined = readStored3('f3declined', FORMAT_3_DECLINED)
  expect('stored' in declined && declined.stored).toEqual(FORMAT_3_DECLINED)
})

test('the store hands back an offer of format 4 by its own reader, the record of an open dialog with it', async () => {
  const w = engine({ 'offer:f4asking': FORMAT_4_ASKING, 'offer:f4picked': FORMAT_4_PICKED, 'offer:f3picked': FORMAT_3_PICKED })
  expect(await storedOffer(w.$ as never, 'f4asking')).toEqual(FORMAT_4_ASKING as never)
  expect(await storedOffer(w.$ as never, 'f4picked')).toEqual(FORMAT_4_PICKED as never)
  expect(await storedOffer(w.$ as never, 'f3picked')).toEqual(FORMAT_3_PICKED as never)
})

for (const kept of [FORMAT_4_PICKED, FORMAT_4_DECLINED])
  test(`an offer that format 4 stored as ${kept.state} reads whole under this version, and its picker is refused naming the answer Dan gave`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    w.store[`offer:${kept.id}`] = JSON.parse(JSON.stringify(kept))
    const r = await ask($, askInput(kept.id, pickerOf(kept.offer as never)))
    expect(r.deny).toContain(`Offer ${kept.id} was already answered: Dan chose ${FORMAT_4_CHOSE[kept.id as keyof typeof FORMAT_4_CHOSE]}.`)
    expect(w.asked).toEqual([])
    expect(w.logs).toEqual([])
  })
