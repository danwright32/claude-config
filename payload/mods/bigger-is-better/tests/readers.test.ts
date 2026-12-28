import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import '../hooks/register.ts'
import { readClaimed } from '../hooks/claimed.ts'
import { readHanded } from '../hooks/handed.ts'
import { pageState } from '../hooks/page-state.ts'
import { readReplaced } from '../hooks/replaced.ts'
import { kindsWithNoReader } from '../hooks/settled.ts'

test('once the entry file has loaded, every kind of record the clearing out judges has a reader, so none is held in the store for want of one', () => {
  expect(kindsWithNoReader()).toEqual([])
})

const TYPED = 'the customer called Ada Example'

test('no reader quotes the format a stored value names unless it is a whole number, since the reason reaches the errors file and may hold what Dan typed (#5579)', async () => {
  const page = async (v: unknown): Promise<string> => {
    const engine = { store: { get: async () => ({ v, offer: 'o1' }) } } as unknown as Parameters<typeof pageState>[0]
    return pageState(engine, 'o1').then(() => 'it read', (err: Error) => err.message)
  }
  const reason = (read: object): string => ('unread' in read ? String(read.unread) : 'it read')
  const readers: Record<string, (v: unknown) => Promise<string>> = {
    handed: async v => reason(readHanded('main:/app', { v })),
    replaced: async v => reason(readReplaced('o1', { v })),
    claimed: async v => reason(readClaimed('o1', { v })),
    page,
  }
  for (const [name, why] of Object.entries(readers)) {
    for (const v of [TYPED, { said: TYPED }, [TYPED], 1.5, undefined]) {
      const said = await why(v)
      expect({ name, quoted: said.includes('Ada'), said: said.endsWith('it names no format it was written under') }).toEqual({ name, quoted: false, said: true })
    }
    expect({ name, said: (await why(7)).endsWith('it was written under format 7, and this version of the guard reads only format 1') }).toEqual({ name, said: true })
  }
})
