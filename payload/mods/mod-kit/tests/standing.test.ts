import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { STANDING_CHOICES, standingAnswer, standingFile, standingIn, type StandingFiles } from '../hooks/standing.ts'

const ENTRY = { said: 'always take what you recommend', on: '2026-12-22' }
const KEPT = JSON.stringify({ databases: {}, choices: { versions: ENTRY } })
const files = (over: Partial<StandingFiles> = {}): StandingFiles => ({ home: async () => '/Users/sam', exists: async () => true, read: async () => KEPT, ...over })

test('a choice Dan gave a standing answer for is read with his words and the day', async () => {
  expect(standingIn(KEPT, 'versions')).toEqual(ENTRY)
  expect(await standingAnswer(files(), 'versions')).toEqual(ENTRY)
})

test('a choice with no entry has no standing answer', () => {
  for (const choice of STANDING_CHOICES.filter(c => c !== 'versions')) expect(standingIn(KEPT, choice)).toBeUndefined()
})

for (const [what, text] of [
  ['text that is no JSON', '{'],
  ['no choices', '{"databases":{}}'],
  ['choices that are a list', '{"choices":["versions"]}'],
  ['an entry with no words of his', JSON.stringify({ choices: { versions: { on: '2026-12-22' } } })],
  ['an entry whose words are blank', JSON.stringify({ choices: { versions: { said: ' ', on: '2026-12-22' } } })],
  ['an entry with no day', JSON.stringify({ choices: { versions: { said: 'yes' } } })],
  ['an entry whose day is no day', JSON.stringify({ choices: { versions: { said: 'yes', on: 'today' } } })],
] as const)
  test(`a file holding ${what} gives no standing answer`, () => {
    expect(standingIn(text, 'versions')).toBeUndefined()
  })

test('the file is read from the installed hooks folder of the home folder', async () => {
  const read: string[] = []
  await standingAnswer(files({ read: async p => (read.push(p), KEPT) }), 'versions')
  expect(read).toEqual(['/Users/sam/.claude/hooks/lib/standing-answers.json'])
  expect(standingFile('/Users/sam')).toBe('/Users/sam/.claude/hooks/lib/standing-answers.json')
})

test('a missing file, a read that fails and an unknown home folder each give no standing answer', async () => {
  expect(await standingAnswer(files({ exists: async () => false }), 'versions')).toBeUndefined()
  expect(await standingAnswer(files({ read: () => Promise.reject(new Error('EIO')) }), 'versions')).toBeUndefined()
  expect(await standingAnswer(files({ exists: () => Promise.reject(new Error('EIO')) }), 'versions')).toBeUndefined()
  expect(await standingAnswer(files({ home: async () => undefined }), 'versions')).toBeUndefined()
})
