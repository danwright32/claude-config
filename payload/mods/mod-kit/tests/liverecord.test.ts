import { expect, mock } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import { liveOf, liveRecord } from '../hooks/liverecord.ts'

const HOME = `${'/Users'}/x`
const DIR = `${HOME}/.claude/sessions`
const record = (more: object) => JSON.stringify({ sessionId: 's1', ...more })
const io = (files: Record<string, string>) => ({
  home: async (): Promise<string | undefined> => HOME,
  id: async () => 's1',
  list: async (dir: string) => {
    if (dir !== DIR) throw new Error('no such folder')
    return Object.keys(files).map((name, i) => ({ name, mtimeMs: i }))
  },
  read: async (path: string) => files[path.slice(DIR.length + 1)] ?? '',
})

test("only this session's own whole record is read, and a missing entry is none (#5752)", async () => {
  const text = record({ bridgeSessionId: 'e1', name: 'A name', nameSource: 'user' })
  expect(liveOf(text, 's1')).toEqual({ entry: 'e1', name: 'A name', source: 'user', isWaiting: false })
  expect(liveOf(text, 's2')).toBeNull()
  expect(liveOf(text.slice(0, 20), 's1')).toBeNull()
  expect(liveOf('null', 's1')).toBeNull()
  expect(liveOf(record({}), 's1')).toEqual({ entry: null, name: '', source: '', isWaiting: false })
})

test('a session with a dialog open reads as waiting (#5821)', async () => {
  expect(liveOf(record({ status: 'waiting' }), 's1')?.isWaiting).toBe(true)
  for (const status of ['idle', 'busy', 'shell', 7]) expect(liveOf(record({ status }), 's1')?.isWaiting).toBe(false)
})

test('the newest record of this session is found among the others (#5821)', async () => {
  const files = {
    '1.json': record({ bridgeSessionId: 'old' }),
    '2.json': record({ bridgeSessionId: 'new' }),
    '3.json': JSON.stringify({ sessionId: 's2', bridgeSessionId: 'other' }),
    '4.key': record({ bridgeSessionId: 'junk' }),
  }
  expect((await liveRecord(io(files)))?.entry).toBe('new')
  expect(await liveRecord(io({}))).toBeNull()
  expect(await liveRecord({ ...io(files), home: async () => undefined })).toBeNull()
})

const asker: { name: string; register: Register } = {
  name: 'asker',
  register: on => {
    on('turn.complete', async ($, e, next) => {
      $.ui.log(`asked ${JSON.stringify(await $.command.run({ command: 'remote-control', args: 'A name' }))}`)
      return next(e)
    })
  },
}
const withAsker = { plugins: [asker] }
const world = (on: On, live: string) => {
  const ran: string[] = []
  const said: string[] = []
  mock.env(on, { HOME })
  on('session.id', () => ({ value: 's1' }) as never)
  on('fs.exists', () => ({ value: false }) as never)
  on('fs.list', () => ({ value: [{ name: '7.json', kind: 'file', size: 1, mtimeMs: 1 }] }) as never)
  on('fs.read', () => ({ value: live }) as never)
  on('command.register', ($, e) => ({ value: { command: e.name } }) as never)
  on('command.run', ($, e) => {
    ran.push(e.args)
    return {}
  })
  on('turn.complete', ($, e) => ({ text: e.answer }))
  on('ui.log', ($, e) => {
    said.push(e.text)
    return { value: undefined } as never
  })
  return { ran, said }
}
type S = { turn: { complete: (e: object) => Promise<unknown> }; command: { run: (e: object) => Promise<{ text?: string }> } }
const fromMod = async ($: unknown, said: string[]) => {
  await ($ as S).turn.complete({ answer: 'done', durationMs: 10, isAborted: false, turnId: 't', reason: 'answer' })
  return JSON.parse(said.find(line => line.startsWith('asked '))?.slice(6) ?? '{"text":"nothing answered"}') as { text?: string }
}

test("a mod's /remote-control reaches a session that is not connected (#5821)", withAsker, async ($, on) => {
  const { ran, said } = world(on, record({}))
  expect((await fromMod($, said)).text).toBeUndefined()
  expect(ran).toEqual(['A name'])
})

test("a mod's /remote-control never reaches a connected session, where it would only open a menu (#5821)", withAsker, async ($, on) => {
  const { ran, said } = world(on, record({ bridgeSessionId: 'e1' }))
  expect((await fromMod($, said)).text).toBe('')
  expect(ran).toEqual([])
})

test("a mod's /remote-control is held where the session's record cannot be read (#5821)", withAsker, async ($, on) => {
  const { ran, said } = world(on, 'junk')
  expect((await fromMod($, said)).text).toBe('')
  expect(ran).toEqual([])
})

const noted = (on: On, value: object | null) =>
  on('state.get', async ($, e, next) => {
    if (`${e.plugin} ${e.key}` !== 'auto-session-name record') return next(e)
    return (value ? { value: { value, version: 1 } } : { deny: 'the state is locked' }) as never
  })

for (const [what, value, reaches] of [
  ['was disconnected by hand', { sessionId: 's1', offByHandAt: 5 }, false],
  ['was not disconnected by hand', { sessionId: 's1', offByHandAt: null }, true],
  ['has a note another session left', { sessionId: 's2', offByHandAt: 5 }, true],
] as const) {
  test(`a mod's /remote-control that waited behind a turn ${reaches ? 'reaches' : 'never reaches'} a session that ${what} (#6138)`, withAsker, async ($, on) => {
    const { ran, said } = world(on, record({}))
    noted(on, value)
    expect((await fromMod($, said)).text).toBe(reaches ? undefined : '')
    expect(ran).toEqual(reaches ? ['A name'] : [])
  })
}

test("a mod's /remote-control is held where whether the session was disconnected by hand cannot be read (#6138)", withAsker, async ($, on) => {
  const { ran, said } = world(on, record({}))
  noted(on, null)
  expect((await fromMod($, said)).text).toBe('')
  expect(ran).toEqual([])
})

test("Dan's own /remote-control runs in a session that was disconnected by hand (#6138)", async ($, on) => {
  const { ran } = world(on, record({}))
  noted(on, { sessionId: 's1', offByHandAt: 5 })
  await ($ as unknown as S).command.run({ command: 'remote-control', args: '', origin: { kind: 'composer' }, presentation: {} })
  expect(ran).toEqual([''])
})

test("Dan's own /remote-control always runs (#5821)", async ($, on) => {
  const { ran } = world(on, record({ bridgeSessionId: 'e1' }))
  await ($ as unknown as S).command.run({ command: 'remote-control', args: '', origin: { kind: 'composer' }, presentation: {} })
  expect(ran).toEqual([''])
})
