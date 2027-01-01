import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asideAfter, COMMAND, FIND_SCRIPT, isDamaged, isLeft, NOTHING_ASIDE, processOf, tabOf, TYPE_SCRIPT, withoutCommand, wordsAround, type Edit } from '../hooks/typing.ts'
import { callEnds, callStarts, noteTurnStart, typeInTab } from '../hooks/midturn.ts'

const TTY = '/dev/ttys004'
const stateOf = () => {
  const kept: Record<string, unknown> = {}
  return { get: async (ref: { key: string }) => ({ value: kept[ref.key], version: 0 }), set: async (ref: { key: string }, next: unknown) => ((kept[ref.key] = next), { isSet: true }) }
}
const edit = (e: Partial<Edit>): Edit => ({ text: '', cursor: 0, start: 0, end: 0, inputText: COMMAND, ...e })

test('the only words the script can type are /remote-control, with no name (#6015)', () => {
  const typed = [...TYPE_SCRIPT.matchAll(/do script (.*) in t$/gm)].map(m => m[1])
  expect(typed).toEqual([`(character id 19) & "/remote-control"`, `(character id 127) & "/remote-control"`, `"/remote-control"`])
  expect(FIND_SCRIPT).not.toContain('do script')
  for (const script of [FIND_SCRIPT, TYPE_SCRIPT]) {
    expect(script).not.toContain('activate')
    expect(script).not.toContain('frontmost')
  }
})

test("the tab's screen is read again before anything is typed into it (#6015)", () => {
  const recheck = TYPE_SCRIPT.indexOf('if tty of t is not (item 1 of argv) then return "moved"')
  expect(recheck > 0).toBe(true)
  expect(TYPE_SCRIPT.indexOf('do script') > recheck).toBe(true)
})

test('neither script starts Terminal when it is not open (#6015)', () => {
  for (const script of [FIND_SCRIPT, TYPE_SCRIPT]) expect(script.split('\n')[1]).toContain('if application "Terminal" is not running then return "closed"')
})

test("the session's screen is read from its own process (#6015)", () => {
  expect(processOf('26453 ttys005  Rs+ \n')).toEqual({ pid: '26453', tty: '/dev/ttys005', isInFront: true })
  expect(processOf('26453 ttys005  T\n')).toEqual({ pid: '26453', tty: '/dev/ttys005', isInFront: false })
  expect(processOf('26453 ??  S+\n')?.tty).toBe('')
  expect(processOf('')).toBe(null)
})

test('one tab with the session is used, and none, two or a closed Terminal are not (#6015)', () => {
  expect(tabOf('tab 300 1\nunread\n', TTY)).toEqual({ tty: TTY, window: '300', index: '1' })
  for (const [found, why] of [
    ['', 'no Terminal tab shows this session'],
    ['unread\nunread\n', 'no Terminal tab shows this session (2 windows could not be read)'],
    ['tab 300 1\ntab 301 2\n', "2 Terminal tabs show this session's screen"],
    ['closed', 'Terminal is not open'],
  ] as const) {
    const r = tabOf(found, TTY)
    expect(isLeft(r) && r.left).toBe(why)
  }
})

test('text is damaged when the command is joined to other words (#6015)', () => {
  expect(isDamaged('half typed/remote-control')).toBe(true)
  expect(isDamaged('half/remote-control typed')).toBe(true)
  expect(isDamaged('/remote-control')).toBe(false)
  expect(isDamaged('half typed')).toBe(false)
})

test("a person's words come back exactly, wherever the cursor was (#6015)", () => {
  expect(withoutCommand('half typed/remote-control', edit({ text: 'half typed', cursor: 10, start: 10, end: 10 }))).toEqual({ text: 'half typed', cursor: 10 })
  expect(withoutCommand('one\ntwo/remote-control', null)).toEqual({ text: 'one\ntwo', cursor: 7 })
  expect(withoutCommand('half/remote-control typed', edit({ text: 'half typed', cursor: 4, start: 4, end: 4 }))).toEqual({ text: 'half typed', cursor: 4 })
  expect(withoutCommand('pic [Image #1] /remote-control', edit({ text: 'pic [Image #1]', cursor: 14, start: 14, end: 14, inputText: ' /remote-control' }))).toEqual({ text: 'pic [Image #1]', cursor: 14 })
  expect(withoutCommand('half typed/remote-control and more', edit({ text: 'half typed', cursor: 10, start: 10, end: 10 })).text).toBe('half typed and more')
})

test('a letter typed in the same instant is kept, before the command, after it or under the backspace (#6015)', () => {
  expect(wordsAround(edit({ inputText: 'x/remote-control' })).text).toBe('x')
  expect(wordsAround(edit({ inputText: '/remote-controly' })).text).toBe('y')
  expect(wordsAround(edit({ text: 'x', cursor: 1, start: 0, end: 1 })).text).toBe('x')
  expect(wordsAround(edit({})).text).toBe('')
})

test('an emptied box counts as a message set aside until it was a message sent, or that text comes back (#6015)', () => {
  const held = asideAfter(NOTHING_ASIDE, { kind: 'cleared', text: 'message A', at: 100_000 })
  expect(held.isHeld).toBe(true)
  expect(asideAfter(held, { kind: 'sent', at: 100_300 }).isHeld).toBe(false)
  expect(asideAfter(held, { kind: 'sent', at: 160_000 }).isHeld).toBe(true)
  expect(asideAfter(held, { kind: 'restored', text: 'message A', at: 160_000 }).isHeld).toBe(false)
  for (const text of ['', 'message B', 'message A [Image #1]']) expect(asideAfter(held, { kind: 'restored', text, at: 160_000 }).isHeld).toBe(true)
})

test('a message set aside whose text was not seen stays set aside whatever fills the box (#6015)', () => {
  for (const unseen of [null, '']) {
    const held = asideAfter(NOTHING_ASIDE, { kind: 'cleared', text: unseen, at: 100_000 })
    for (const text of ['', 'message A']) expect(asideAfter(held, { kind: 'restored', text, at: 160_000 }).isHeld).toBe(true)
  }
})

test('sending a message leaves an earlier one set aside, with its own text (#6015)', () => {
  const held = asideAfter(NOTHING_ASIDE, { kind: 'cleared', text: 'message A', at: 100_000 })
  const sent = asideAfter(asideAfter(held, { kind: 'cleared', text: 'yes', at: 101_000 }), { kind: 'sent', at: 101_005 })
  expect(sent.isHeld).toBe(true)
  expect(asideAfter(sent, { kind: 'restored', text: 'yes', at: 102_000 }).isHeld).toBe(true)
  expect(asideAfter(sent, { kind: 'restored', text: 'message A', at: 102_000 }).isHeld).toBe(false)
})

test('a slow prompt box does not stretch the wait for a message set aside (#6015)', async () => {
  let at = 0
  let saidAt = 0
  let holdEnds = () => {}
  const box = async () => {
    at += 400
    return { isFilled: true, text: at < 2_000 ? 'half typed' : '', cursor: 0 }
  }
  const $ = {
    clock: { now: async () => at, sleep: async (ms: number) => void (at += ms), after: (_: number, open: () => void) => void (holdEnds = open) },
    prompt: { read: box, fill: box },
    process: { run: async () => ({ exitCode: 0, stdout: 'typed', stderr: '' }) },
    state: stateOf(),
    ui: { log: (_: string, how?: unknown) => void (how || (saidAt = at)) },
  }
  await noteTurnStart('t')
  await typeInTab($ as never, { tty: TTY, window: '1', index: '1' }, 't', async () => '')
  for (let i = 0; i < 2_000 && !saidAt; i += 1) await null
  holdEnds()
  expect(saidAt > 0).toBe(true)
  expect(saidAt < 18_000).toBe(true)
})

test('a timer that fails leaves no call held (#6015)', async () => {
  const $ = { state: stateOf(), clock: { now: async () => 0, sleep: async () => undefined, after: () => { throw new Error('no timers') } } }
  await noteTurnStart('t')
  const typed = await typeInTab($ as never, { tty: TTY, window: '1', index: '1' }, 't', async () => '')
  expect(typed.outcome).toBe('not typed')
  expect('why' in typed && typed.why).toContain('no timers')
  await callStarts('u1', 'Bash')
  callEnds('u1')
})
