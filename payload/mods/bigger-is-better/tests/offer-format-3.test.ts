import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { readOffer3, readStored3 } from '../hooks/offer-format-3.ts'
import { readStored1 } from '../hooks/offer-format-1.ts'
import { HUNDRED, NONE, TWO_1, TWO, withPath } from './fixtures.ts'
import { readStored2 } from '../hooks/offer-format-2.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_2_PICKED } from './stored-format-2.ts'
import { FORMAT_3_DECLINED, FORMAT_3_PICKED } from './stored-format-3.ts'

// Format 3 of an offer is format 2 with what the picker's table of two versions and the page that
// explains them are drawn from. Invented throughout: a slow report page in a made up internal tool.

const shown = () => undefined
// An offer as it is read: each version with its list of the files it deletes, empty where the input named none.
const read = (input: unknown): unknown => {
  const offer = JSON.parse(JSON.stringify(input)) as { asked: { removesPaths?: string[] }; bigger?: { removesPaths?: string[] } }
  for (const version of [offer.asked, offer.bigger]) if (version !== undefined) version.removesPaths ??= []
  return offer
}
const problems = (input: unknown): string[] => readOffer3(input, shown).problems

test('an offer of two versions is read whole, with what each version gets, its change, its plan and what could break', () => {
  const { offer, problems: none } = readOffer3(TWO, shown)
  expect(none).toEqual([])
  expect(offer).toEqual(read(TWO))
  // Texts are trimmed, the new ones included.
  const spaced = withPath(withPath(TWO, 'subject', '  making the report page faster  '), 'asked.gets.text', ' Loads in 3.1 s ')
  expect(readOffer3(spaced, shown).offer).toEqual(read(TWO))
})

test('each fact the table and the page are drawn from is asked for by its own name when it is missing', () => {
  for (const path of ['subject', 'asked.gets', 'asked.gets.text', 'asked.plan', 'asked.breaks', 'asked.noticedBy', 'bigger.plan', 'bigger.breaks', 'bigger.noticedBy']) {
    const said = problems(withPath(TWO, path, undefined))
    expect(said.length).toBe(1)
    expect(said[0]).toContain(`it is missing "${path}" (`)
  }
  // An offer as format 1 took it holds none of them, and every one is named.
  const old = problems(TWO_1)
  for (const path of ['subject', 'asked.gets', 'asked.plan', 'asked.breaks', 'asked.noticedBy', 'bigger.plan', 'bigger.breaks', 'bigger.noticedBy']) expect(old.some(p => p.startsWith(`it is missing "${path}" (`))).toBe(true)
  expect(old.length).toBe(8)
})

test('the figure both versions start from and each change from it may be left out', () => {
  const noFigureNow = withPath(withPath(TWO, 'now', undefined), 'asked.gets', { text: 'the page loads in 3.1 seconds' })
  for (const input of [withPath(TWO, 'asked.change', undefined), withPath(TWO, 'bigger.change', undefined), noFigureNow]) {
    const { offer, problems: none } = readOffer3(input, shown)
    expect(none).toEqual([])
    expect(offer).toEqual(read(input))
  }
  expect('now' in noFigureNow).toBe(false)
  const worded = withPath(withPath(withPath(TWO, 'now', { text: 'slow enough to notice' }), 'asked.gets', { text: 'a shorter wait' }), 'bigger.promises', { text: 'the report opens without a visible wait' })
  expect(problems(worded)).toEqual([])
})

test('the numbers a picture of before and after is drawn from come together or not at all, in the unit of the promise', () => {
  expect(problems(withPath(TWO, 'now.number', undefined))).toEqual(['"asked.gets.number" is given and "now.number" is not: the figure now and what the version Dan asked for gets are numbers together, or neither is'])
  expect(problems(withPath(TWO, 'asked.gets.number', undefined))).toEqual(['"now.number" is given and "asked.gets.number" is not: the figure now and what the version Dan asked for gets are numbers together, or neither is'])
  expect(problems(withPath(TWO, 'now', undefined))).toEqual(['"asked.gets.number" is given and "now" is not: the figure now and what the version Dan asked for gets are numbers together, or neither is'])
  const noPromise = withPath(TWO, 'bigger.promises', { text: 'the report opens without a visible wait' })
  expect(problems(noPromise)).toEqual(['"now.number" and "asked.gets.number" are given and "bigger.promises.number" is not: they are in the unit of the number the bigger version promises'])
  for (const bad of ['3.4', Number.NaN, Number.POSITIVE_INFINITY, null]) {
    expect(problems(withPath(TWO, 'now.number', bad))[0]).toContain('"now.number" is ')
    expect(problems(withPath(TWO, 'asked.gets.number', bad))[0]).toContain('"asked.gets.number" is ')
  }
})

test('a text only the page shows is held to a length of its own, and one Dan could not read as written is refused by its name', () => {
  const long = 'word '.repeat(121).trim()
  expect(Array.from(long).length).toBe(604)
  expect(problems(withPath(TWO, 'asked.plan', long))).toEqual(['"asked.plan" is 604 characters, and it is held to 600'])
  expect(problems(withPath(TWO, 'bigger.plan', 'word '.repeat(120).trim()))).toEqual([])
  for (const path of ['subject', 'asked.breaks', 'asked.noticedBy', 'bigger.breaks', 'bigger.noticedBy']) expect(problems(withPath(TWO, path, 'x'.repeat(161)))).toEqual([`"${path}" is 161 characters, and it is held to 160`])
  const unseen = (text: string) => (text.includes('hidden') ? 'it holds a character he cannot see' : undefined)
  for (const path of ['subject', 'now.text', 'asked.gets.text', 'asked.change', 'asked.plan', 'asked.breaks', 'asked.noticedBy', 'bigger.change', 'bigger.plan', 'bigger.breaks', 'bigger.noticedBy'])
    expect(readOffer3(withPath(TWO, path, 'a hidden mark'), unseen).problems).toEqual([`"${path}" would not reach Dan as written (it holds a character he cannot see)`])
  expect(problems(withPath(TWO, 'asked.plan', 'one line\nand another'))).toEqual(['"asked.plan" holds a line break, and each fact is one line of the picker'])
  expect(problems(withPath(TWO, 'asked.gets', 'the page loads in 3.1 seconds'))[0]).toContain('"asked.gets" is "the page loads in 3.1 seconds", and it must be the figure in words as "text"')
  expect(problems(withPath(TWO, 'asked.gets.unit', 'seconds'))).toEqual(['"asked.gets.unit" is not a field of an offer'])
})

test('an offer of two versions with every one of its fields at fault has each field named, and none counted as a fault not named', () => {
  type Fields = Record<string, unknown>
  const isFields = (v: unknown): v is Fields => typeof v === 'object' && v !== null && !Array.isArray(v)
  const fieldsOf = (v: unknown, at: string): string[] => (isFields(v) ? Object.keys(v).flatMap(k => fieldsOf(v[k], at === '' ? k : `${at}.${k}`)) : [at])
  // A number where words, a list or a label belong, and a word where a number belongs.
  const wrong = (v: unknown): unknown => (isFields(v) ? Object.fromEntries(Object.keys(v).map(k => [k, wrong(v[k])])) : typeof v === 'number' ? 'x' : 7)
  const whole = withPath(withPath(HUNDRED, 'asked.removesPaths', []), 'bigger.removesPaths', [])
  const fields = fieldsOf(whole, '')
  // The fields an offer may leave out are in it, so a fault in each is counted too.
  for (const path of ['now.number', 'asked.gets.number', 'asked.change', 'asked.removesPaths', 'bigger.change', 'bigger.removesPaths', 'bigger.promises.number', 'bigger.promises.unit', 'bigger.promises.direction'])
    expect(fields).toContain(path)
  const said = problems(wrong(whole))
  expect(fields.filter(path => !said.some(p => p.startsWith(`"${path}" is `)))).toEqual([])
  expect(said.filter(p => p.includes('not named here'))).toEqual([])
  expect(said.length).toBe(fields.length)
})

test('an offer of no bigger version holds what it held under format 2, and none of what two versions are explained by', () => {
  const { offer, problems: none } = readOffer3(NONE, shown)
  expect(none).toEqual([])
  expect(offer).toEqual(read(NONE))
  expect(problems(withPath(NONE, 'subject', 'retrying the nightly export'))).toEqual(['"subject" does not belong on an offer of no bigger version, where there is nothing to choose between'])
  expect(problems(withPath(NONE, 'now', { text: 'one failure a week' }))).toEqual(['"now" does not belong on an offer of no bigger version, where there is nothing to choose between'])
  expect(problems(withPath(NONE, 'asked.plan', 'It tries once more.'))).toEqual(['"asked.plan" is not a field of an offer'])
})

test('each version of an offer of either kind carries the paths of the files it deletes, as format 2 took them', () => {
  const paths = ['src/legacy/query.ts', 'src/legacy/range.ts']
  expect(readOffer3(withPath(TWO, 'bigger.removesPaths', [' src/legacy/query.ts ', 'src/legacy/range.ts']), shown).offer).toMatchObject({ asked: { removesPaths: [] }, bigger: { removesPaths: paths } })
  expect(readOffer3(withPath(NONE, 'asked.removesPaths', ['src/export/retry.ts']), shown).offer).toMatchObject({ asked: { removesPaths: ['src/export/retry.ts'] } })
  expect(problems(withPath(TWO, 'asked.removesPaths', ['/w/app/src/legacy/query.ts']))[0]).toContain('"asked.removesPaths" holds "/w/app/src/legacy/query.ts", which is not one file\'s path from the root of the repository')
  expect(problems(withPath(TWO, 'bigger.removesPaths', 'src/legacy/query.ts'))[0]).toContain('"bigger.removesPaths" is "src/legacy/query.ts", and it must be a list')
})

test('an offer stored under format 3 is read back with its answer, and each format reads only its own', () => {
  const picked = readStored3('f3picked', FORMAT_3_PICKED)
  expect('stored' in picked && picked.stored).toEqual(FORMAT_3_PICKED)
  const declined = readStored3('f3declined', FORMAT_3_DECLINED)
  expect('stored' in declined && declined.stored).toEqual(FORMAT_3_DECLINED)
  expect(readStored3('other', FORMAT_3_PICKED)).toEqual({ unread: 'it carries the id f3picked' })
  expect(readStored3('f3picked', { ...FORMAT_3_PICKED, picked: undefined })).toEqual({ unread: 'it is marked picked and holds no pick this offer has' })
  expect(readStored3('f3picked', { ...FORMAT_3_PICKED, state: 'declined', declined: { at: FORMAT_3_PICKED.at, session: 's1' } })).toEqual({ unread: 'it is marked declined, which only an offer of no bigger version can be' })
  // An offer an earlier format wrote holds none of what format 3 asks of two versions, and no earlier format knows any of it.
  expect(readStored3('f1picked', FORMAT_1_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  expect(readStored3('f2picked', FORMAT_2_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  expect(readStored1('f3picked', FORMAT_3_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  expect(readStored2('f3picked', FORMAT_3_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  // What format 2 wrote is still read by format 2, whole.
  const earlier = readStored2('f2picked', FORMAT_2_PICKED)
  expect('stored' in earlier && earlier.stored).toEqual(FORMAT_2_PICKED)
})
