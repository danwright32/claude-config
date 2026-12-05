import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { readOffer2, readStored2 } from '../hooks/offer-format-2.ts'
import { readStored1 } from '../hooks/offer-format-1.ts'
import { NONE, TWO, TWO_2, withPath } from './fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_2_DECLINED, FORMAT_2_PICKED } from './stored-format-2.ts'

// Format 2 of an offer is format 1 with what the picker's table of two versions and the page that
// explains them are drawn from. Invented throughout: a slow report page in a made up internal tool.

const shown = () => undefined
const problems = (input: unknown): string[] => readOffer2(input, shown).problems

test('an offer of two versions is read whole, with what each version gets, its change, its plan and what could break', () => {
  const { offer, problems: none } = readOffer2(TWO_2, shown)
  expect(none).toEqual([])
  expect(offer).toEqual(TWO_2)
  // Texts are trimmed, the new ones included.
  const spaced = withPath(withPath(TWO_2, 'subject', '  making the report page faster  '), 'asked.gets.text', ' the page loads in 3.1 seconds ')
  expect(readOffer2(spaced, shown).offer).toEqual(TWO_2)
})

test('each fact the table and the page are drawn from is asked for by its own name when it is missing', () => {
  for (const path of ['subject', 'asked.gets', 'asked.gets.text', 'asked.plan', 'asked.breaks', 'asked.noticedBy', 'bigger.plan', 'bigger.breaks', 'bigger.noticedBy']) {
    const said = problems(withPath(TWO_2, path, undefined))
    expect(said.length).toBe(1)
    expect(said[0]).toContain(`it is missing "${path}" (`)
  }
  // An offer as format 1 took it holds none of them, and every one is named.
  const old = problems(TWO)
  for (const path of ['subject', 'asked.gets', 'asked.plan', 'asked.breaks', 'asked.noticedBy', 'bigger.plan', 'bigger.breaks', 'bigger.noticedBy']) expect(old.some(p => p.startsWith(`it is missing "${path}" (`))).toBe(true)
  expect(old.length).toBe(8)
})

test('the figure both versions start from and each change from it may be left out', () => {
  const noFigureNow = withPath(withPath(TWO_2, 'now', undefined), 'asked.gets', { text: 'the page loads in 3.1 seconds' })
  for (const input of [withPath(TWO_2, 'asked.change', undefined), withPath(TWO_2, 'bigger.change', undefined), noFigureNow]) {
    const { offer, problems: none } = readOffer2(input, shown)
    expect(none).toEqual([])
    expect(offer).toEqual(input)
  }
  expect('now' in noFigureNow).toBe(false)
  const worded = withPath(withPath(withPath(TWO_2, 'now', { text: 'slow enough to notice' }), 'asked.gets', { text: 'a shorter wait' }), 'bigger.promises', { text: 'the report opens without a visible wait' })
  expect(problems(worded)).toEqual([])
})

test('the numbers a picture of before and after is drawn from come together or not at all, in the unit of the promise', () => {
  expect(problems(withPath(TWO_2, 'now.number', undefined))).toEqual(['"asked.gets.number" is given and "now.number" is not: the figure now and what the version Dan asked for gets are numbers together, or neither is'])
  expect(problems(withPath(TWO_2, 'asked.gets.number', undefined))).toEqual(['"now.number" is given and "asked.gets.number" is not: the figure now and what the version Dan asked for gets are numbers together, or neither is'])
  expect(problems(withPath(TWO_2, 'now', undefined))).toEqual(['"asked.gets.number" is given and "now" is not: the figure now and what the version Dan asked for gets are numbers together, or neither is'])
  const noPromise = withPath(TWO_2, 'bigger.promises', { text: 'the report opens without a visible wait' })
  expect(problems(noPromise)).toEqual(['"now.number" and "asked.gets.number" are given and "bigger.promises.number" is not: they are in the unit of the number the bigger version promises'])
  for (const bad of ['3.4', Number.NaN, Number.POSITIVE_INFINITY, null]) {
    expect(problems(withPath(TWO_2, 'now.number', bad))[0]).toContain('"now.number" is ')
    expect(problems(withPath(TWO_2, 'asked.gets.number', bad))[0]).toContain('"asked.gets.number" is ')
  }
})

test('a text only the page shows is held to a length of its own, and one Dan could not read as written is refused by its name', () => {
  const long = 'word '.repeat(121).trim()
  expect(Array.from(long).length).toBe(604)
  expect(problems(withPath(TWO_2, 'asked.plan', long))).toEqual(['"asked.plan" is 604 characters, and it is held to 600'])
  expect(problems(withPath(TWO_2, 'bigger.plan', 'word '.repeat(120).trim()))).toEqual([])
  for (const path of ['subject', 'asked.breaks', 'asked.noticedBy', 'bigger.breaks', 'bigger.noticedBy']) expect(problems(withPath(TWO_2, path, 'x'.repeat(161)))).toEqual([`"${path}" is 161 characters, and it is held to 160`])
  const unseen = (text: string) => (text.includes('hidden') ? 'it holds a character he cannot see' : undefined)
  for (const path of ['subject', 'now.text', 'asked.gets.text', 'asked.change', 'asked.plan', 'asked.breaks', 'asked.noticedBy', 'bigger.change', 'bigger.plan', 'bigger.breaks', 'bigger.noticedBy'])
    expect(readOffer2(withPath(TWO_2, path, 'a hidden mark'), unseen).problems).toEqual([`"${path}" would not reach Dan as written (it holds a character he cannot see)`])
  expect(problems(withPath(TWO_2, 'asked.plan', 'one line\nand another'))).toEqual(['"asked.plan" holds a line break, and each fact is one line of the picker'])
  expect(problems(withPath(TWO_2, 'asked.gets', 'the page loads in 3.1 seconds'))[0]).toContain('"asked.gets" is "the page loads in 3.1 seconds", and it must be the figure in words as "text"')
  expect(problems(withPath(TWO_2, 'asked.gets.unit', 'seconds'))).toEqual(['"asked.gets.unit" is not a field of an offer'])
})

test('an offer of no bigger version holds what it held under format 1, and none of what two versions are explained by', () => {
  const { offer, problems: none } = readOffer2(NONE, shown)
  expect(none).toEqual([])
  expect(offer).toEqual(NONE)
  expect(problems(withPath(NONE, 'subject', 'retrying the nightly export'))).toEqual(['"subject" does not belong on an offer of no bigger version, where there is nothing to choose between'])
  expect(problems(withPath(NONE, 'now', { text: 'one failure a week' }))).toEqual(['"now" does not belong on an offer of no bigger version, where there is nothing to choose between'])
  expect(problems(withPath(NONE, 'asked.plan', 'It tries once more.'))).toEqual(['"asked.plan" is not a field of an offer'])
})

test('an offer stored under format 2 is read back with its answer, and each format reads only its own', () => {
  const picked = readStored2('f2picked', FORMAT_2_PICKED)
  expect('stored' in picked && picked.stored).toEqual(FORMAT_2_PICKED)
  const declined = readStored2('f2declined', FORMAT_2_DECLINED)
  expect('stored' in declined && declined.stored).toEqual(FORMAT_2_DECLINED)
  expect(readStored2('other', FORMAT_2_PICKED)).toEqual({ unread: 'it carries the id f2picked' })
  expect(readStored2('f2picked', { ...FORMAT_2_PICKED, picked: undefined })).toEqual({ unread: 'it is marked picked and holds no pick this offer has' })
  expect(readStored2('f2picked', { ...FORMAT_2_PICKED, state: 'declined', declined: { at: FORMAT_2_PICKED.at, session: 's1' } })).toEqual({ unread: 'it is marked declined, which only an offer of no bigger version can be' })
  // An offer format 1 wrote holds none of what format 2 asks of two versions, and format 1 knows none of it.
  expect(readStored2('f1picked', FORMAT_1_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
  expect(readStored1('f2picked', FORMAT_2_PICKED)).toEqual({ unread: 'its fields are not those of an offer' })
})
