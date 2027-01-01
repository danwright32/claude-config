import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { accountKey, isInPlace, labelAfter, labelText, planFor, respaced, takesAnswer, titleOf, type Try } from '../hooks/entry.ts'

const seen = { entry: 'e1', account: 'a:o' }
const live = (name: string, source: string) => ({ entry: 'e2', name, source, isWaiting: false })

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
  const at = (o: Partial<Parameters<typeof planFor>[0]>) => planFor({ live: live('A name', 'user'), seen, account: 'b:o', known: 'A name', isLabeled: true, isWaiting: false, isByHand: false, ...o })
  expect(at({})).toBe('again')
  expect(at({ isLabeled: false })).toBe('none')
  expect(at({ isByHand: true })).toBe('again')
  expect(at({ live: null, known: '', isByHand: true })).toBe('none')
  expect(at({ live: live('Auto title', 'auto'), known: '' })).toBe('again')
  expect(at({ live: live('Auto title', 'auto'), known: '', isLabeled: false })).toBe('none')
  expect(at({ live: live('Auto title', 'auto'), known: '', isWaiting: true })).toBe('none')
  expect(at({ live: live('mac-orbit', 'derived'), known: '', isWaiting: true })).toBe('none')
  expect(at({ live: live('mac-orbit', 'derived'), known: '', isLabeled: false })).toBe('fresh')
  expect(at({ account: 'a:o' })).toBe('again')
  expect(at({ account: 'a:o', isLabeled: false })).toBe('none')
  expect(at({ account: 'a:o', live: live('repo-7f', 'derived') })).toBe('again')
  expect(at({ account: 'a:o', live: live('repo-7f', 'derived'), isLabeled: false })).toBe('again')
  expect(at({ account: 'a:o', live: live('repo-7f', 'derived'), known: '' })).toBe('none')
})

test('a name respaced differs from itself, reads the same, and comes back', async () => {
  for (const name of ['(garden) seed order', 'Seed order']) {
    expect(respaced(name) === name).toBe(false)
    expect(labelText(respaced(name))).toBe(name)
    expect(respaced(respaced(name))).toBe(name)
  }
  expect(respaced('Seeds')).toBe('Seeds.')
  expect(respaced('Seeds.')).toBe('Seeds')
  expect(respaced('.')).toBe('..')
})

test('a label counts for an entry only when it was there before the entry', async () => {
  const first = labelAfter(null, 'A name', 'e1')
  expect(isInPlace(first, 'e1')).toBe(false)
  expect(isInPlace(first, 'e2')).toBe(true)
  expect(isInPlace(labelAfter(first, 'Another', 'e2'), 'e2')).toBe(true)
  expect(isInPlace(labelAfter(first, '', 'e2'), 'e3')).toBe(false)
  expect(isInPlace(labelAfter(labelAfter(first, '', 'e2'), 'Late', 'e3'), 'e3')).toBe(false)
  expect(isInPlace(null, 'e2')).toBe(false)
  expect(isInPlace(first, null)).toBe(true)
})

test('an answer settles only the try it belongs to, and never one already seen connected (#5821)', async () => {
  const second: Try = { account: 'b:o', outcome: 'asked', at: 0, count: 2 }
  expect(takesAnswer(second, second, 'connected')).toBe(true)
  expect(takesAnswer(second, second, 'failed')).toBe(true)
  expect(takesAnswer(second, { ...second, count: 1 }, 'connected')).toBe(false)
  expect(takesAnswer(second, { ...second, account: 'a:o' }, 'connected')).toBe(false)
  expect(takesAnswer({ ...second, at: 9 }, second, 'failed')).toBe(false)
  expect(takesAnswer({ ...second, at: 9 }, second, 'connected')).toBe(false)
  expect(takesAnswer({ ...second, outcome: 'opened' }, second, 'connected')).toBe(false)
  expect(takesAnswer({ ...second, outcome: 'opened' }, second, 'failed')).toBe(false)
  expect(takesAnswer({ ...second, outcome: 'failed' }, second, 'failed')).toBe(false)
  expect(takesAnswer({ ...second, outcome: 'failed' }, second, 'connected')).toBe(true)
  expect(takesAnswer(null, second, 'connected')).toBe(false)
})
