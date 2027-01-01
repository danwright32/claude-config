import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { knownAfter, loads, mayStillAsk, NOTHING_KNOWN, type Call, type Heard, type Known } from '../hooks/known.ts'
import { callEnds, callRuns, callStarts, coverPrompt, noteEdit, noteHint, noteAgentTurn, noteSite, noteTurnStart, typeInTab } from '../hooks/midturn.ts'

const call = (more: Partial<Call> = {}): Call => ({ isDialog: false, isRunning: false, agentId: null, at: 0, heardBy: 'old', ...more })
const after = (...heard: Heard[]): Known => heard.reduce(knownAfter, NOTHING_KNOWN)

test('a call may ask until it runs, and a question may until it ends (#6138)', () => {
  const asks: Heard = { kind: 'asks', id: 'u1', call: call() }
  expect(mayStillAsk(after(asks))).toBe(true)
  expect(mayStillAsk(after(asks, { kind: 'runs', id: 'u1' }))).toBe(false)
  expect(mayStillAsk(after({ kind: 'asks', id: 'u1', call: call({ isDialog: true }) }, { kind: 'runs', id: 'u1' }))).toBe(true)
  expect(after(asks, { kind: 'ends', id: 'u1' }).calls).toEqual({})
})

test("a new turn drops the main conversation's calls that an earlier copy never saw end, and keeps a subagent's (#6138)", () => {
  const was = after({ kind: 'asks', id: 'main', call: call() }, { kind: 'asks', id: 'agent', call: call({ agentId: 'a1' }) }, { kind: 'asks', id: 'mine', call: call({ heardBy: 'new' }) })
  expect(Object.keys(knownAfter(was, { kind: 'turn', id: 't2', copy: 'new' }).calls)).toEqual(['agent', 'mine'])
})

test("a subagent's turn that starts or ends drops the calls an earlier copy never saw end in it, and nobody else's (#6138)", () => {
  const was = after({ kind: 'asks', id: 'main', call: call() }, { kind: 'asks', id: 'its', call: call({ agentId: 'a1' }) }, { kind: 'asks', id: 'other', call: call({ agentId: 'a2' }) }, { kind: 'asks', id: 'mine', call: call({ agentId: 'a1', heardBy: 'new' }) })
  const now = knownAfter(was, { kind: 'agent', id: 'a1', copy: 'new' })
  expect(Object.keys(now.calls)).toEqual(['main', 'other', 'mine'])
  expect(knownAfter(now, { kind: 'agent', id: 'a1', copy: 'new' })).toBe(now)
})

test('an event that changes nothing leaves the record as it is, so nothing is written for it (#6138)', () => {
  const was = after({ kind: 'keys', site: 'p1', hasKeys: true })
  for (const e of [{ kind: 'keys', site: 'p1', hasKeys: true }, { kind: 'runs', id: 'none' }, { kind: 'ends', id: 'none' }, { kind: 'hint', isShell: false }] as Heard[]) expect(knownAfter(was, e)).toBe(was)
  expect(knownAfter(NOTHING_KNOWN, { kind: 'edited' })).toBe(NOTHING_KNOWN)
})

const session = () => {
  const kept: Record<string, { value: unknown; version: number }> = {}
  const s = { typed: [] as string[], isBroken: false, writes: 0, misses: 0, agents: [] as { id: string; status: string }[] | null, rows: {} as Record<string, unknown[]>, unreadable: '', isClockBroken: false, passes: (ms: number) => void (at += ms) }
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
    clock: { now: async () => { if (s.isClockBroken) throw new Error('the clock is gone'); return at }, sleep: async (ms: number) => void (at += ms), after: () => ({ cancel: () => {} }) },
    prompt: { read: box, fill: box },
    agent: {
      list: async () => {
        if (!s.agents) throw new Error('no list')
        return s.agents
      },
    },
    session: {
      messages: async (of: { agentId?: string } = {}) => {
        if (of.agentId && of.agentId === s.unreadable) throw new Error('no transcript')
        return s.rows[of.agentId ?? 'main'] ?? { deny: 'not one of this session' }
      },
    },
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

type Session = ReturnType<typeof session>
const HOUR = 60 * 60_000
const asked = (text?: string) => [{ role: 'assistant', text: '', toolUses: [{ tool_use_id: 'u1', tool: 'Bash', input: {}, ...(text === undefined ? {} : { text }) }] }]
const losesTheEnd = async (tool: string, agentId?: string): Promise<Session> => {
  const at = session()
  await loads(at.$)
  await noteTurnStart('t')
  await callStarts('u1', tool, agentId ? { id: agentId, at: 0 } : undefined)
  if (agentId) at.s.agents = [{ id: agentId, status: 'running' }]
  at.s.rows[agentId ?? 'main'] = asked()
  await loads(at.$)
  return at
}

for (const [what, happens] of [
  ['its agent ends its turn', async () => noteAgentTurn('a1')],
  ['its agent is listed as completed', async at => void (at.s.agents = [{ id: 'a1', status: 'completed' }])],
  ['its agent is listed as killed', async at => void (at.s.agents = [{ id: 'a1', status: 'killed' }])],
  ['its agent is listed as idle', async at => void (at.s.agents = [{ id: 'a1', status: 'idle' }])],
  ["its agent's transcript holds its result, though the agent works on", async at => void (at.s.rows.a1 = asked('done'))],
  ['its agent is no longer listed nor readable, and an hour has passed', async at => (at.s.passes(HOUR + 1), (at.s.agents = []), void delete at.s.rows.a1)],
  ['its agent is no longer listed, and an hour has passed with no result in its transcript', async at => (at.s.passes(HOUR + 1), void (at.s.agents = []))],
] as [string, (at: Session) => Promise<void>][]) {
  test(`a subagent's call whose end was lost with an earlier copy stops the typing until ${what} (#6138)`, async () => {
    const at = await losesTheEnd('Bash', 'a1')
    expect(why(await at.types())).toContain('a call may still ask')
    await happens(at)
    await at.types()
    expect(at.s.typed).toEqual(['empty'])
    expect((at.kept.known?.value as Known).calls).toEqual({})
  })
}

for (const [what, happens] of [
  ['its agent still waits for a permission decision, hours later', at => at.s.passes(5 * HOUR)],
  ['its agent waits on a plan', at => void (at.s.agents = [{ id: 'a1', status: 'waiting' }])],
  ['the agents cannot be listed', at => (at.s.passes(5 * HOUR), void (at.s.agents = null))],
  ['its agent is not listed nor readable, within the hour', at => (at.s.passes(HOUR - 10_000), (at.s.agents = []), void delete at.s.rows.a1)],
  ['another agent has ended', at => void at.s.agents?.push({ id: 'a2', status: 'completed' })],
  ['another agent ends its turn', () => noteAgentTurn('a2')],
] as [string, (at: Session) => unknown][]) {
  test(`a subagent's call an earlier copy heard stops the typing while ${what} (#6138)`, async () => {
    const at = await losesTheEnd('Bash', 'a1')
    await happens(at)
    expect(why(await at.types())).toContain('a call may still ask')
    expect(at.s.typed).toEqual([])
    await noteAgentTurn('a1')
  })
}

for (const tool of ['Bash', 'AskUserQuestion']) {
  test(`a ${tool} call of the main conversation whose end was lost with an earlier copy stops the typing until the transcript holds its result (#6138)`, async () => {
    const at = await losesTheEnd(tool)
    at.s.passes(5 * HOUR)
    expect(why(await at.types())).toContain('a call may still ask')
    at.s.rows.main = asked('done')
    await at.types()
    expect(at.s.typed).toEqual(['empty'])
  })
}

for (const [what, breaks] of [
  ["another call's transcript cannot be read", at => void (at.s.unreadable = 'a1')],
  ['the agents cannot be listed', at => void (at.s.agents = null)],
] as [string, (at: Session) => void][]) {
  test(`a lost call whose result is in the transcript is over though ${what} (#6138)`, async () => {
    const at = session()
    await loads(at.$)
    await noteTurnStart('t')
    await callStarts('u0', 'Bash', { id: 'a1', at: 0 })
    await callStarts('u1', 'Bash')
    at.s.agents = [{ id: 'a1', status: 'running' }]
    at.s.rows.a1 = asked()
    at.s.rows.main = asked('done')
    await loads(at.$)
    breaks(at)
    expect(why(await at.types())).toContain('a call may still ask')
    expect(Object.keys((at.kept.known?.value as Known).calls)).toEqual(['u0'])
    await noteAgentTurn('a1')
  })
}

test('a fault before anything is typed is no failed try (#6138)', async () => {
  const at = await losesTheEnd('Bash')
  at.s.isClockBroken = true
  expect(await at.types()).toEqual({ outcome: 'not typed', why: 'the clock is gone' })
  expect(at.s.typed).toEqual([])
  await callEnds('u1')
})

test('a copy loaded in a turn no copy heard start types nothing in it (#6138)', async () => {
  const at = session()
  await loads(at.$)
  await noteTurnStart('an earlier turn')
  await loads(at.$)
  expect(why(await at.types())).toBe('no copy of this mod heard this turn start, so its calls are not known')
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
