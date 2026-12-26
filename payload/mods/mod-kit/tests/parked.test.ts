import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { parkedIn } from '../hooks/parked.ts'

const HOME = `${'/Users'}/x`
const DIR = `${HOME}/.claude/sessions`

const io = (files: Record<string, unknown>, unreadable: string[] = []) => ({
  home: async (): Promise<string | undefined> => HOME,
  list: async (dir: string) => {
    expect(dir).toBe(DIR)
    return Object.keys(files).map(name => ({ name, kind: 'file' }))
  },
  read: async (path: string) => {
    const name = path.slice(DIR.length + 1)
    if (unreadable.includes(name)) throw new Error('EACCES')
    const v = files[name]
    return typeof v === 'string' ? v : JSON.stringify(v)
  },
})

test('a window showing a session resumed from the background is parked, and the session it shows is not', async () => {
  const files = {
    '7546.json': { pid: 7546, sessionId: 'front', kind: 'interactive', status: 'idle', parkedJobId: '3f804254' },
    '97148.json': { pid: 97148, sessionId: 'shown', kind: 'bg', status: 'busy', jobId: '6861bc97' },
    '1582.json': { pid: 1582, sessionId: 'plain', kind: 'interactive', status: 'busy' },
  }
  expect(await parkedIn(io(files))).toEqual({ ids: new Set(['front']) })
})

test('an empty, null or non text marker is not parked', async () => {
  const files = { '1.json': { sessionId: 'a', parkedJobId: '' }, '2.json': { sessionId: 'b', parkedJobId: null }, '3.json': { sessionId: 'c', parkedJobId: true } }
  expect(await parkedIn(io(files))).toEqual({ ids: new Set() })
})

test('a session also open in a process that is not parked is not parked, whichever is read first', async () => {
  const parked = { sessionId: 'a', parkedJobId: 'j1' }
  const plain = { sessionId: 'a' }
  expect(await parkedIn(io({ '1.json': parked, '2.json': plain }))).toEqual({ ids: new Set() })
  expect(await parkedIn(io({ '1.json': plain, '2.json': parked }))).toEqual({ ids: new Set() })
})

test('only the files named by a process id are read', async () => {
  const files = { '7546.abc.key': 'not json', 'notes.json': { sessionId: 'x', parkedJobId: 'j' }, '7546.json': { sessionId: 'front', parkedJobId: 'j' } }
  expect(await parkedIn(io(files, ['7546.abc.key']))).toEqual({ ids: new Set(['front']) })
})

test('files that cannot be read or are cut short are named, and the others still answer', async () => {
  const files = { '1.json': { sessionId: 'a', parkedJobId: 'j' }, '2.json': { sessionId: 'b' }, '3.json': '{cut sho' }
  expect(await parkedIn(io(files, ['2.json']))).toEqual({ ids: new Set(['a']), unread: `2.json, 3.json in ${DIR}` })
})

test('a folder that cannot be listed parks nobody and says why', async () => {
  const failing = {
    ...io({}),
    list: async () => {
      throw new Error('EACCES: permission denied')
    },
  }
  expect(await parkedIn(failing)).toEqual({ ids: new Set(), unread: `${DIR} (EACCES: permission denied)` })
})

test('a home folder that is not set or cannot be read parks nobody and says why', async () => {
  expect(await parkedIn({ ...io({}), home: async () => undefined })).toEqual({ ids: new Set(), unread: 'the sessions folder (HOME is not set)' })
  const refused = {
    ...io({}),
    home: async (): Promise<string | undefined> => {
      throw new Error('refused')
    },
  }
  expect(await parkedIn(refused)).toEqual({ ids: new Set(), unread: 'the sessions folder (refused)' })
})
