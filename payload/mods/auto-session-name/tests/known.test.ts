import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { knownAfter, loads, mayStillAsk, NOTHING_KNOWN, type Call, type Heard, type Known } from '../hooks/known.ts'
import { callEnds, callRuns, callStarts, coverPrompt, noteEdit, noteHint, noteSite, noteTurnStart, typeInTab } from '../hooks/midturn.ts'

const call = (more: Partial<Call> = {}): Call => ({ isDialog: false, isRunning: false, isMain: true, heardBy: 'old', ...more })
const after = (...heard: Heard[]): Known => heard.reduce(knownAfter, NOTHING_KNOWN)

test('a call may ask until it runs, and a question may until it ends (#6138)', () => {
  const asks: Heard = { kind: 'asks', id: 'u1', call: call() }
  expect(mayStillAsk(after(asks))).toBe(true)
  expect(mayStillAsk(after(asks, { kind: 'runs', id: 'u1' }))).toBe(false)
  expect(mayStillAsk(after({ kind: 'asks', id: 'u1', call: call({ isDialog: true }) }, { kind: 'runs', id: 'u1' }))).toBe(true)
  expect(after(asks, { kind: 'ends', id: 'u1' }).calls).toEqual({})
})

test("a new turn drops the main conversation's calls that an earlier copy never saw end, and keeps a subagent's (#6138)", () => {
  const was = after({ kind: 'asks', id: 'main', call: call() }, { kind: 'asks', id: 'agent', call: call({ isMain: false }) }, { kind: 'asks', id: 'mine', call: call({ heardBy: 'new' }) })
  expect(Object.keys(knownAfter(was, { kind: 'turn', id: 't2', copy: 'new' }).calls)).toEqual(['agent', 'mine'])
})

test('an event that changes nothing leaves the record as it is, so nothing is written for it (#6138)', () => {
  const was = after({ kind: 'keys', site: 'p1', hasKeys: true })
  for (const e of [{ kind: 'keys', site: 'p1', hasKeys: true }, { kind: 'runs', id: 'none' }, { kind: 'ends', id: 'none' }, { kind: 'hint', isShell: false }] as Heard[]) expect(knownAfter(was, e)).toBe(was)
  expect(knownAfter(NOTHING_KNOWN, { kind: 'edited' })).toBe(NOTHING_KNOWN)
})

const session = () => {
  const kept: Record<string, { value: unknown; version: number }> = {}
  const s = { typed: [] as string[], isBroken: false, writes: 0, misses: 0 }
  const refuse = () => {
    if (s.isBroken) throw new Error('state store unavailable')
  }
  let at = 0
  const box = async () => ({ isFilled: true, text: '', cursor: 0 })
  const $ = {
    state: {
      get: async (ref: { key: string }) => (refuse(), kept[ref.key] ?? { value: undefined, version: 0 }),
      set: async (ref: { key: string }, value: unknown, how?: { ifVersion?: number }) => {
        refuse()
        const version = kept[ref.key]?.version ?? 0
        if (s.misses-- > 0 || (how?.ifVersion !== undefined && how.ifVersion !== version)) return { isSet: false }
        s.writes += 1
        kept[ref.key] = { value, version: version + 1 }
        return { isSet: true }
      },
    },
    clock: { now: async () => at, sleep: async (ms: number) => void (at += ms), after: () => ({ cancel: () => {} }) },
    prompt: { read: box, fill: box },
    process: { run: async (argv: string[]) => (s.typed.push(argv.at(-1) as string), { exitCode: 0, stdout: 'closed', stderr: '' }) },
    ui: { log: () => {} },
  } as never
  return { $, s, kept, types: (running = 't') => typeInTab($, { tty: '/dev/ttys004', window: '1', index: '1' }, running, async () => '') }
}
const why = (typed: { outcome: string }) => ('why' in typed ? typed.why : typed.outcome)

for (const [what, takes, leaves, said] of [
  ['a question is open', () => callStarts('u1', 'AskUserQuestion'), () => callEnds('u1'), 'a call may still ask'],
  ['a call waits for a permission decision', () => callStarts('u1', 'Bash'), async () => callRuns('u1'), 'a call may still ask'],
  ['a pane has the keyboard', async () => noteSite('p1', true), async () => noteSite('p1', false), 'a pane or the band'],
  ['the history search is open', async () => coverPrompt(), async () => noteHint(false), 'the history search'],
  ['the history search is open, closed by typing on', async () => coverPrompt(), async () => noteEdit({ text: '', cursor: 0, start: 0, end: 0, inputText: 'a' } as never), 'the history search'],
] as [string, () => Promise<unknown>, () => Promise<unknown>, string][]) {
  test(`a copy loaded while ${what} knows it, and types once that is over (#6138)`, async () => {
    const at = session()
    await loads(at.$)
    await noteTurnStart('t')
    await takes()
    await loads(at.$)
    expect(why(await at.types())).toContain(said)
    expect(at.s.typed).toEqual([])
    await leaves()
    await at.types()
    expect(at.s.typed).toEqual(['empty'])
    await callEnds('u1')
  })
}

test('a copy loaded in a turn no copy heard start types nothing in it (#6138)', async () => {
  const at = session()
  await loads(at.$)
  await noteTurnStart('an earlier turn')
  await loads(at.$)
  expect(why(await at.types())).toContain('already running when this mod loaded')
  expect(at.s.typed).toEqual([])
})

test('a copy a newer one has replaced types nothing (#6138)', async () => {
  const at = session()
  await loads(at.$)
  await noteTurnStart('t')
  const known = at.kept.known as { value: Known; version: number }
  at.kept.known = { value: { ...known.value, copy: 'newer' }, version: known.version + 1 }
  expect(why(await at.types())).toContain('a newer copy')
  expect(at.s.typed).toEqual([])
})

test('what was heard while the state could not be written is kept until it can be, and nothing is typed before (#6138)', async () => {
  const at = session()
  await loads(at.$)
  await noteTurnStart('t')
  at.s.isBroken = true
  await callStarts('u1', 'AskUserQuestion')
  expect(why(await at.types())).toContain('could not be read')
  at.s.isBroken = false
  at.s.misses = 2
  expect(why(await at.types())).toContain('a call may still ask')
  expect(Object.keys((at.kept.known?.value as Known).calls)).toEqual(['u1'])
  await callEnds('u1')
  await at.types()
  expect(at.s.typed).toEqual(['empty'])
})
