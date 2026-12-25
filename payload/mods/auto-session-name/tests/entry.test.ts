import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { accountKey, liveOf, planFor, titleOf } from '../hooks/entry.ts'

const seen = { entry: 'e1', account: 'a:o' }
const live = (name: string, source: string) => ({ entry: 'e2', name, source })

test("only this session's own whole record is read, and a missing entry is none", async () => {
  const record = JSON.stringify({ sessionId: 's1', bridgeSessionId: 'e1', name: 'A name', nameSource: 'user' })
  expect(liveOf(record, 's1')).toEqual({ entry: 'e1', name: 'A name', source: 'user' })
  expect(liveOf(record, 's2')).toBeNull()
  expect(liveOf(record.slice(0, 20), 's1')).toBeNull()
  expect(liveOf('null', 's1')).toBeNull()
  expect(liveOf(JSON.stringify({ sessionId: 's1' }), 's1')).toEqual({ entry: null, name: '', source: '' })
})

test('an account is known by its account and organization, and unknown or signed out has no key', async () => {
  expect(accountKey({ accountUuid: 'a', organizationUuid: 'o' })).toBe('a:o')
  expect(accountKey({})).toBe('')
  expect(accountKey(null)).toBe('')
})

test('a placeholder or automatic title is not a name somebody set', async () => {
  expect(titleOf(live('Set by hand', 'user'), 'old')).toBe('Set by hand')
  expect(titleOf(live('repo-7f', 'derived'), 'Known')).toBe('Known')
  expect(titleOf(live('Pineapple probe', 'auto'), 'Pineapple probe')).toBe('')
  expect(titleOf(null, 'Known')).toBe('Known')
})

test('what a new entry gets', async () => {
  const at = (o: Partial<Parameters<typeof planFor>[0]>) => planFor({ live: live('Mod name', 'user'), seen, account: 'b:o', known: 'Mod name', made: ['Mod name'], isWaiting: false, isByHand: false, ...o })
  expect(at({})).toBe('fresh')
  expect(at({ made: ['Another'] })).toBe('again')
  expect(at({ made: [] })).toBe('again')
  expect(at({ live: null, known: '', isByHand: true })).toBe('none')
  expect(at({ isByHand: true })).toBe('again')
  expect(at({ live: live('Auto title', 'auto'), known: '' })).toBe('fresh')
  expect(at({ live: live('mac-orbit', 'derived'), known: '', isWaiting: true })).toBe('none')
  expect(at({ account: 'a:o' })).toBe('none')
  expect(at({ account: 'a:o', live: live('repo-7f', 'derived') })).toBe('again')
  expect(at({ account: 'a:o', live: live('repo-7f', 'derived'), known: '' })).toBe('none')
})
