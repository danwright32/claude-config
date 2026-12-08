import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { promptCut, register, stopCut } from '../hooks/register.ts'

// #3655: Claude Code skips a tool.call hook that throws, as it skips one cut at its 10 seconds, and
// with no catch the call then goes on with nothing of this mod's having judged it. Here
// mod-kit is not loaded, so its screen, which the hook asks before anything else, is not there
// and the hook throws before it answers.
// The registration's catch, built by mod-kit's hooks/hold.ts, answers in its place. What that catch
// answers case by case (a timeout, a failure, a call already passed on) is pinned in mod-kit's
// tests/hold.test.ts; a cut for time is measured live, since a test would wait ten real seconds.
const CASES: [string, Record<string, unknown>, string][] = [
  ['its own tool', { tool: 'mcp__job-watcher__keep_job', task_id: 'b1', name: 'dev server', reason: 'it serves the page under test' }, 'Blocked: the job watcher could not finish answering this call to its own tool (it failed), so the call was refused. What it had done by then stands, so check before sending the call again. If it keeps happening, tell Dan.'],
]

for (const [what, call, words] of CASES)
  test(`#3655: ${what} whose hook throws is refused in the mod's name, and nothing runs beneath`, async ($, on) => {
    const ran: string[] = []
    on('tool.call', async (_$, e) => (ran.push(String(e.tool)), { result: 'ran' }))
    const r = await $.tool.call({ ...call, tool_use_id: 't1' } as never)
    expect(r.deny).toBe(words)
    expect(ran).toEqual([])
  })

// #3655: a subagent's stop. The hook at a subagent's end is cut and skipped the same way, and with
// no catch the subagent then stopped with nothing having checked what it left running. Its catch
// refuses the stop once, and lets the agent's next stop go ahead, so a check that keeps failing
// never holds an agent for good.
// No test can make that hook fail before it answers: each of its engine calls is guarded, the
// engine hands it the stop as plain data, so a stop cannot carry a reading that throws, and a
// test's own `$` may not make the watcher's engine calls for it. So what its catch answers
// (stopCut) is asked here directly, over a store in memory that also answers the engine's reads and
// writes of the same fact: the stops the hook does judge go through the hook itself, at
// classic.SubagentStop, and both sides read one record of which agents were refused unchecked.
// That the catch is on the registration is tools/check-mod-guard-catch.sh's to hold, and a real
// cut is measured live.
type Stopped = { block?: string }
type Keyed = { plugin?: string; key?: string; value?: unknown; ifVersion?: number }
type Hooks = (event: string, hook: (_$: never, e: Keyed, next: (e: never) => Promise<unknown>) => unknown) => unknown
const ours = (e: Keyed, key: string) => e.plugin === 'job-watcher' && e.key === key
const stops = (register: unknown) => {
  const on = register as Hooks
  const kept = new Map<string, { value: unknown; version: number }>()
  const get = (key: string) => kept.get(key) ?? { value: undefined, version: 0 }
  const set = (key: string, value: unknown, ifVersion?: number) => {
    const now = get(key)
    if (ifVersion !== undefined && ifVersion !== now.version) return { isSet: false, version: now.version }
    kept.set(key, { value, version: now.version + 1 })
    return { isSet: true, version: now.version + 1 }
  }
  const heard: string[] = []
  // Only the read that reaches the gate first waits at it: the hook's, never its catch's after it.
  const waited = async (key: unknown) => {
    if (key !== w.gateAt || !w.gate) return
    const gate = w.gate
    w.gate = undefined
    w.reached()
    await gate
  }
  const w = {
    beneath: 0,
    starters: {} as Record<string, string>,
    unwritable: false,
    // While set, the hook waits at `gateAt`: its read of who started what, with its first lines
    // run, or its very first read, which is then answered only once the wait is over.
    gate: undefined as Promise<void> | undefined,
    gateAt: 'startedBy' as 'startedBy' | 'cutStops' | 'stopRefusals',
    reached: () => {},
    notices: () => ((get('notices').value ?? []) as { text: string }[]).map(n => n.text),
    // Those of the notices that start a turn of this conversation when it is idle.
    waking: () => ((get('notices').value ?? []) as { text: string; wake?: boolean }[]).filter(n => n.wake === true).map(n => n.text),
    // What the hook itself queued for this conversation, as the engine was asked to store it.
    heard: () => [...heard],
    refusals: () => get('stopRefusals').value ?? {},
    // What stopCut asks of the engine, and what the hook does where a row runs it as registered,
    // answered from the store above.
    $: {
      state: {
        get: async (at: Keyed) => {
          await waited(at.key)
          return at.key === 'startedBy' ? { value: w.starters, version: 1 } : get(String(at.key))
        },
        set: async (at: Keyed, value: unknown, o?: { ifVersion?: number }) => {
          if (w.unwritable && at.key === 'cutStops') throw new Error('state store unavailable')
          return set(String(at.key), value, o?.ifVersion)
        },
      },
      agent: { list: async () => [] },
      ui: { log: async () => undefined },
    },
  }
  on('classic.SubagentStop', () => {
    w.beneath += 1
    return {}
  })
  const shared = (e: Keyed) => (['cutStops', 'stopRefusals'] as const).find(key => ours(e, key))
  on('state.get', async (_$, e, next) => {
    if (e.plugin === 'job-watcher') await waited(e.key)
    if (ours(e, 'startedBy')) return { value: { value: w.starters, version: 1 } }
    const key = shared(e)
    return key ? { value: get(key) } : next(e as never)
  })
  on('state.set', async (_$, e, next) => {
    const key = shared(e)
    if (key) return { value: set(key, e.value, e.ifVersion) }
    if (ours(e, 'notices')) heard.splice(0, heard.length, ...((e.value ?? []) as { text: string }[]).map(n => n.text))
    return next(e as never)
  })
  return w
}
// A stop the hook had not answered when it failed: what the catch answers for it.
const failed = async (w: ReturnType<typeof stops>, agent: string, cut = 'throw') => ((await stopCut(w.$ as never, { agent_id: agent }, { kind: cut })) ?? {}) as Stopped
// A stop the hook judges.
const judged = async ($: unknown, agent: string, tasks: unknown[]) =>
  (await ($ as { classic: { SubagentStop: (e: never) => Promise<unknown> } }).classic.SubagentStop({ hook_event_name: 'SubagentStop', agent_id: agent, agent_type: 'general-purpose', stop_hook_active: false, background_tasks: tasks } as never)) as Stopped
const shell = (id: string, command: string) => ({ id, type: 'shell', status: 'running', description: command, command })
// A stop whose hook has run its first lines and waits, as a hook Claude Code cut does: the engine
// does not stop a hook it cuts, so the catch answers while the hook's own lines are still to run.
// `finish` lets them run to their end, after whatever the test had the catch answer meanwhile.
const slowed = async ($: unknown, w: ReturnType<typeof stops>, agent: string, tasks: unknown[], at: 'startedBy' | 'stopRefusals' = 'startedBy') => {
  let open = () => {}
  const reached = new Promise<void>(done => (w.reached = done))
  w.gateAt = at
  w.gate = new Promise<void>(done => (open = done))
  const late = judged($, agent, tasks)
  await reached
  return {
    finish: async () => {
      w.gate = undefined
      w.reached = () => {}
      open()
      await late
    },
  }
}
const stopCutWords = (why: string) =>
  `Blocked: the job watcher could not check what background work you still hold (${why}), so this stop was refused, once. This is not a finding that you hold any. Look for yourself: wait in the foreground for any background command, Monitor or agent you started that is still running, or stop it with TaskStop, then hand back your report. If the watcher cannot check your next stop either, that stop goes ahead unchecked; if it can, it is judged as any stop is.`
const WENT_AHEAD =
  'The background job watcher could not check what agent "a background agent" (a1) left running when it stopped (it ran out of time), at two stops running, so the second went ahead unchecked. If it may have left background work running, ask it, or stop the work with TaskStop.'
const STOP_CUT = stopCutWords('it failed')
const HELD = 'You still hold background work you started: mon1 (gh run watch 99).'

test("#3655: a subagent's stop the hook could not answer is refused once, in words saying the watcher could not check, and its next one goes ahead, said to this conversation", async ($, on) => {
  const w = stops(on)
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
  expect(w.notices()).toEqual([])
  expect((await failed(w,'a1')).block).toBeUndefined()
  expect(w.notices()).toEqual([
    'The background job watcher could not check what agent "a background agent" (a1) left running when it stopped (it failed), at two stops running, so the second went ahead unchecked. If it may have left background work running, ask it, or stop the work with TaskStop.',
  ])
  // Once is once a run of failed stops, not once a session: the stop that went ahead ended the run.
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
})

test('#3655: a stop cut for time says it ran out of time, and one with no agent named is never refused', async ($, on) => {
  const w = stops(on)
  expect((await failed(w,'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  expect((await failed(w,'')).block).toBeUndefined()
  expect((await failed(w,'')).block).toBeUndefined()
})

test('#3655: once is kept for each agent, so two subagents whose stops fail at the same time are each refused once', async ($, on) => {
  const w = stops(on)
  const [one, two] = await Promise.all([failed(w,'a1'), failed(w,'a2')])
  expect(one.block).toBe(STOP_CUT)
  expect(two.block).toBe(STOP_CUT)
  // The first agent's next stop going ahead takes nothing from the second's.
  expect((await failed(w,'a1')).block).toBeUndefined()
  expect((await failed(w,'a2')).block).toBeUndefined()
})

test('#3655: a subagent refused once for a failed check, that works on and stops holding real work, is refused for the work, never waved through as its second stop', async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
  expect((await judged($, 'a1', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  expect(w.beneath).toBe(0)
  // That stop was checked, so the run of failed stops ended there: the next failed one is refused.
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
})

test('#3655: a stop the hook can judge is judged as before: held for work the agent started, let go with none, and never refused for a failed check', async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  expect((await judged($, 'a1', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  expect((await judged($, 'a1', [])).block).toBeUndefined()
  expect((await judged($, 'a2', [shell('mon1', 'gh run watch 99')])).block).toBeUndefined()
  expect(w.beneath).toBe(2)
  // What the hook under test queued, read where it writes it: the engine's store, never the
  // test's own, which only a catch asked directly writes to.
  expect(w.heard()).toEqual([])
})

test('#3655: a stop the hook judges where the agent has no mark leaves none, whether it let the stop go or held it for work, so a failed stop after it is refused once and only the one after that goes ahead', async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a2' }
  expect((await judged($, 'a1', [])).block).toBeUndefined()
  expect((await judged($, 'a2', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  expect((await failed(w, 'a1')).block).toBe(STOP_CUT)
  expect((await failed(w, 'a2')).block).toBe(STOP_CUT)
  expect(w.notices()).toEqual([])
  expect((await failed(w, 'a1')).block).toBeUndefined()
  expect(w.notices().length).toBe(1)
})

// Claude Code does not stop a hook it cuts: the hook's own lines run on after the catch answered.
// Whatever they find, they came too late to answer that stop, so they leave the catch's record of
// it alone and count nothing against the agent.
test("#3655: a cut hook's lines that run on and find work held take nothing from the catch's refusal: the agent's next stop, which the hook can judge, is refused for the work in the hook's words", async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  const first = await slowed($, w, 'a1', [shell('mon1', 'gh run watch 99')])
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  await first.finish()
  // The late lines refused nobody, so they count no refusal, say nothing and pass nothing down.
  expect(w.refusals()).toEqual({})
  expect(w.heard()).toEqual([])
  expect(w.beneath).toBe(0)
  expect((await judged($, 'a1', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  expect(w.refusals()).toEqual({ a1: 1 })
  // That stop was checked, so the run of unchecked stops ended there.
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  expect(w.notices()).toEqual([])
})

// In the rows that ask the catch directly, the catch runs in the test's copy of the module and the
// hook in the engine's, so the hook's lines have the stored count alone to go by, as they do when a
// reload leaves the two in different copies. They then know their stop was answered, never how, so
// they say nothing. The rows where the engine itself cuts the hook are further down.
test("#3655: a cut hook's lines that run on and find work held never make the catch refuse twice running: the next stop, cut again, goes ahead and is said, and those lines again count and pass on nothing", async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  const first = await slowed($, w, 'a1', [shell('mon1', 'gh run watch 99')])
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  await first.finish()
  const second = await slowed($, w, 'a1', [shell('mon1', 'gh run watch 99')])
  expect((await failed(w, 'a1', 'timeout')).block).toBeUndefined()
  expect(w.notices()).toEqual([WENT_AHEAD])
  await second.finish()
  expect(w.heard()).toEqual([])
  expect(w.refusals()).toEqual({})
  expect(w.beneath).toBe(0)
  // The stop that went ahead ended the run: a later stop of the same agent, cut, is refused.
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
})

test("#3655: a cut hook's lines that run on and find nothing held leave the catch's refusal standing and pass nothing down: the next stop, cut again, goes ahead and is said", async ($, on) => {
  const w = stops(on)
  const first = await slowed($, w, 'a1', [])
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  await first.finish()
  expect(w.heard()).toEqual([])
  expect(w.beneath).toBe(0)
  const second = await slowed($, w, 'a1', [])
  expect((await failed(w, 'a1', 'timeout')).block).toBeUndefined()
  expect(w.notices()).toEqual([WENT_AHEAD])
  await second.finish()
  expect(w.heard()).toEqual([])
  expect(w.beneath).toBe(0)
})

test("#3655: a cut hook's lines still running when the agent's next stop is judged take nothing from that stop either", async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  const first = await slowed($, w, 'a1', [shell('mon1', 'gh run watch 99')])
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  // The agent's next stop is judged while the first stop's lines still wait.
  w.gate = undefined
  expect((await judged($, 'a1', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  await first.finish()
  expect(w.refusals()).toEqual({ a1: 1 })
  expect(w.heard()).toEqual([])
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
})

// The hook and its catch as registered. No test can make the engine cut this hook (time it spends
// waiting on the engine is not counted against it), so these rows take the hook at a subagent's
// end and its catch from `register` itself, in the test's own copy of the module, and run them as
// Claude Code does at a cut: the hook is started and held at a read, the catch is asked while it
// waits, and the hook's lines then run to their end. Hook and catch share one copy of the module
// here, as they do in Claude Code, so the catch can tell the hook's run that its stop was answered.
// Held at its first read, the hook learns the count only after its catch has written it, and the
// count alone then reads to it as a mark that was there when it began.
type Registered = (_$: unknown, e: unknown, next: unknown) => Promise<unknown>
const registered = (event: string) => {
  const found: { hook?: Registered; caught?: Registered } = {}
  const record = (name: string, ...rest: unknown[]) => {
    if (name === event) found.hook = rest[rest.length - 1] as Registered
    return { catch: (caught: Registered) => void (name === event && (found.caught = caught)) }
  }
  register(record as never, undefined as never)
  return found as Required<typeof found>
}
const cutAsRegistered = async (w: ReturnType<typeof stops>, agent: string, tasks: unknown[], at: 'startedBy' | 'cutStops') => {
  const { hook, caught } = registered('classic.SubagentStop')
  const e = { hook_event_name: 'SubagentStop', agent_id: agent, agent_type: 'general-purpose', stop_hook_active: false, background_tasks: tasks }
  const next = Object.assign(
    async () => {
      next.called = true
      w.beneath += 1
      return {}
    },
    { called: false, error: { kind: 'timeout' } },
  )
  let open = () => {}
  const reached = new Promise<void>(done => (w.reached = done))
  w.gateAt = at
  w.gate = new Promise<void>(done => (open = done))
  const late = hook(w.$, e, next)
  await reached
  const answer = ((await caught(w.$, e, next)) ?? {}) as Stopped
  return {
    answer,
    finish: async () => {
      w.gate = undefined
      w.reached = () => {}
      open()
      await late
    },
  }
}
const STILL_HELD =
  'The background job watcher finished checking agent "a background agent" (a1) after its stop had gone ahead unchecked: it ended still holding background work it started: mon1 (gh run watch 99). It will not report on that work now: wait on it here, or stop each with TaskStop.'

for (const at of ['cutStops', 'startedBy'] as const)
  test(`#3655: a hook cut while it waits on its read of ${at} is refused once by its catch, its lines run on and take nothing from that, and the next stop, cut again, goes ahead with the work those lines find named`, async ($, on) => {
    const w = stops(on)
    w.starters = { mon1: 'a1' }
    const first = await cutAsRegistered(w, 'a1', [shell('mon1', 'gh run watch 99')], at)
    expect(first.answer.block).toBe(stopCutWords('it ran out of time'))
    await first.finish()
    expect(w.refusals()).toEqual({})
    expect(w.notices()).toEqual([])
    const second = await cutAsRegistered(w, 'a1', [shell('mon1', 'gh run watch 99')], at)
    // Never a second refusal running: the stop goes ahead, and is said.
    expect(second.answer.block).toBeUndefined()
    expect(w.notices()).toEqual([WENT_AHEAD])
    await second.finish()
    expect(w.notices()).toEqual([WENT_AHEAD, STILL_HELD])
    expect(w.refusals()).toEqual({})
    expect(w.beneath).toBe(0)
    // The stop that went ahead ended the run: a later stop of the same agent, cut, is refused.
    expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  })

test('#3655: a hook cut twice running whose lines, finishing late, find nothing held says after the second that the agent held nothing', async ($, on) => {
  const w = stops(on)
  const first = await cutAsRegistered(w, 'a1', [], 'cutStops')
  expect(first.answer.block).toBe(stopCutWords('it ran out of time'))
  await first.finish()
  expect(w.notices()).toEqual([])
  const second = await cutAsRegistered(w, 'a1', [], 'cutStops')
  expect(second.answer.block).toBeUndefined()
  await second.finish()
  expect(w.notices()).toEqual([WENT_AHEAD, 'The background job watcher finished checking agent "a background agent" (a1) after its stop had gone ahead unchecked: it held no background work it started.'])
  expect(w.beneath).toBe(0)
})

// The hook's last look at whether its stop was answered and its own write of the mark are two
// steps, and a catch can answer between them. The write itself is then what must hold: it compares
// the count it read as it started, and asks the hook's run whether a catch has started, in the
// same change of the stored value.
test("#3655: a hook that hung through one stop going ahead and a later one being refused takes nothing from that later refusal, though the count it finds is a mark again", async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  // Held after its last look at whether its stop was answered, at its read of the refusal count.
  const hung = await slowed($, w, 'a1', [shell('mon1', 'gh run watch 99')], 'stopRefusals')
  // The catch is asked directly, in another copy of the module than the hook's, so the hung run is
  // told nothing: the count is all its write has to go by.
  expect((await failed(w, 'a1', 'timeout')).block).toBeUndefined()
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  await hung.finish()
  // That refusal stands: the agent's next stop, cut again, goes ahead.
  expect((await failed(w, 'a1', 'timeout')).block).toBeUndefined()
})

test("#3655: a hook about to take a mark off when its catch starts leaves it, so the catch, reading the mark after, lets the stop go ahead and never refuses twice running", async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  expect((await failed(w, 'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  const { hook, caught } = registered('classic.SubagentStop')
  const e = { hook_event_name: 'SubagentStop', agent_id: 'a1', background_tasks: [shell('mon1', 'gh run watch 99')] }
  const next = Object.assign(async () => ({}), { called: false, error: { kind: 'timeout' } })
  let openHook = () => {}
  const hookWaits = new Promise<void>(done => (w.reached = done))
  w.gateAt = 'stopRefusals'
  w.gate = new Promise<void>(done => (openHook = done))
  const late = hook(w.$, e, next)
  await hookWaits
  // The catch starts, and waits at its own read of the count while the hook's lines finish.
  let openCatch = () => {}
  const catchWaits = new Promise<void>(done => (w.reached = done))
  w.gateAt = 'cutStops'
  w.gate = new Promise<void>(done => (openCatch = done))
  const answer = caught(w.$, e, next)
  await catchWaits
  openHook()
  await late
  openCatch()
  expect((((await answer) ?? {}) as Stopped).block).toBeUndefined()
  expect(w.notices()).toContain(WENT_AHEAD)
})

// The agent is gone when these are said, with nobody having checked what it left, so they are not
// left for this conversation's next tool call, which may never come: they wake it when it is idle.
// The all clear asks nothing of it and waits its turn.
test('#3655: the notice that a stop went ahead unchecked wakes this conversation, as does work the late check then finds held, and an all clear does not', async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  await (await cutAsRegistered(w, 'a1', [shell('mon1', 'gh run watch 99')], 'cutStops')).finish()
  await (await cutAsRegistered(w, 'a1', [shell('mon1', 'gh run watch 99')], 'cutStops')).finish()
  expect(w.waking()).toEqual([WENT_AHEAD, STILL_HELD])
  await (await cutAsRegistered(w, 'a2', [], 'cutStops')).finish()
  await (await cutAsRegistered(w, 'a2', [], 'cutStops')).finish()
  expect(w.notices().length).toBe(4)
  expect(w.waking()).toEqual([WENT_AHEAD, STILL_HELD, WENT_AHEAD.replace('(a1)', '(a2)')])
  // One that cannot be recorded goes ahead at once, and wakes it too.
  w.unwritable = true
  expect((await failed(w, 'a3')).block).toBeUndefined()
  expect(w.waking().length).toBe(4)
})

test("#3655: a hook cut once whose next stop it can judge refuses that stop for the work, in its own words, and a cut after that is refused as a first", async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  const first = await cutAsRegistered(w, 'a1', [shell('mon1', 'gh run watch 99')], 'cutStops')
  expect(first.answer.block).toBe(stopCutWords('it ran out of time'))
  await first.finish()
  const { hook } = registered('classic.SubagentStop')
  const next = Object.assign(async () => ({}), { called: false })
  const second = (await hook(w.$, { hook_event_name: 'SubagentStop', agent_id: 'a1', background_tasks: [shell('mon1', 'gh run watch 99')] }, next)) as Stopped
  expect(second.block).toContain(HELD)
  expect(w.refusals()).toEqual({ a1: 1 })
  expect(w.notices()).toEqual([])
  const third = await cutAsRegistered(w, 'a1', [shell('mon1', 'gh run watch 99')], 'cutStops')
  expect(third.answer.block).toBe(stopCutWords('it ran out of time'))
  await third.finish()
})

test('#3655: a subagent refused once for a failed check whose next stop the hook judges clean is let go by the hook, and that ends the run: a later failed stop is refused as a first', async ($, on) => {
  const w = stops(on)
  expect((await failed(w, 'a1')).block).toBe(STOP_CUT)
  expect((await judged($, 'a1', [])).block).toBeUndefined()
  expect(w.beneath).toBe(1)
  expect((await failed(w, 'a1')).block).toBe(STOP_CUT)
  expect(w.notices()).toEqual([])
})

// What each catch does with `next.called`, asked of the catch as registered: a stop or a prompt the
// hook had already passed on when it failed was let through by the hook's own judgement, so the
// catch passes it on again and answers what is beneath, and refuses nothing.
const passedOn = (answer: unknown, called: boolean) => {
  const next = Object.assign(
    async () => {
      next.times += 1
      return answer
    },
    { called, times: 0, error: { kind: 'timeout' } },
  )
  return next
}

test('#3655: a stop the hook had passed on when it failed is passed on again by its catch, never refused and never recorded', async ($, on) => {
  const w = stops(on)
  const { caught } = registered('classic.SubagentStop')
  const next = passedOn({ beneath: 'its answer' }, true)
  expect(await caught(w.$, { hook_event_name: 'SubagentStop', agent_id: 'a1' }, next)).toEqual({ beneath: 'its answer' })
  expect(next.times).toBe(1)
  expect(w.notices()).toEqual([])
  // Nothing was recorded against the agent, so its next failed stop is refused as a first.
  expect((await failed(w, 'a1')).block).toBe(STOP_CUT)
  // The same catch, for a stop the hook had not passed on, refuses and passes nothing on.
  const unanswered = passedOn({}, false)
  expect(((await caught(w.$, { hook_event_name: 'SubagentStop', agent_id: 'a2' }, unanswered)) as Stopped).block).toBe(stopCutWords('it ran out of time'))
  expect(unanswered.times).toBe(0)
})

test('#3655: a failed stop that cannot be recorded goes ahead and is said, since a refusal that cannot be counted could hold the agent for good', async ($, on) => {
  const w = stops(on)
  w.unwritable = true
  expect((await failed(w,'a1')).block).toBeUndefined()
  expect(w.notices()).toEqual([
    'The background job watcher could not check what agent "a background agent" (a1) left running when it stopped (it failed), and could not record that (state store unavailable), so the stop went ahead unchecked. If it may have left background work running, ask it, or stop the work with TaskStop.',
  ])
})

// #3655: a permission prompt. The hook there denies a subagent's git command that reads standard
// input's device path, since nobody can answer the prompt it raises (#1765). Cut or thrown with no
// catch it was skipped, and that prompt was left waiting. Its catch denies a subagent's prompt for
// a command naming that path, which is the only kind the hook judges, and leaves every other
// prompt as it was: this conversation's is Dan's to answer, and nothing is ever allowed here.
// This hook fails in the engine only on the path that judges, where `fails` names the engine call
// refused beneath it. On the path that passes a prompt on, its one engine call is a line to the
// debug log, and the engine drops a log line that fails rather than throwing it into the hook. So
// what the catch answers for a prompt the hook passes on (promptCut) is asked directly, as stopCut
// is, and that the catch is on the registration is tools/check-mod-guard-catch.sh's to hold.
type Asked = { decision?: { behavior: string; message?: string } }
const HUNG_COMMIT = "git -C /private/tmp/wt commit -q -F /dev/stdin <<'EOF'\nHold the guard\nEOF"
const PROMPT_CUT =
  "REFUSED (job-watcher, at the permission prompt): the job watcher could not check agent a1's command (it failed). It names standard input's device path, and a subagent's git command that reads that path is left waiting on a prompt nobody can answer, so this prompt was denied unjudged rather than left waiting. For a git commit, write the message to a file and pass -F <file>, or use -F - (claude-config#1765). Any other command naming that path can be sent again as it is."
const prompts = (register: unknown, fails: 'env.get' | 'ui.log') => {
  const on = register as Hooks
  const w = { beneath: 0 }
  on('classic.PermissionRequest', () => {
    w.beneath += 1
    return {}
  })
  on(fails, () => ({ deny: 'the engine call failed' }))
  return w
}
const asks = async ($: unknown, tool_name: string, tool_input: Record<string, unknown>, agent?: string) =>
  (await ($ as { classic: { PermissionRequest: (e: never) => Promise<unknown> } }).classic.PermissionRequest({ hook_event_name: 'PermissionRequest', session_id: 's1', transcript_path: '/tmp/s1.jsonl', cwd: '/repo', tool_name, tool_input, ...(agent ? { agent_id: agent } : {}) } as never)) as Asked

test("#3655: a subagent's prompt for a command naming standard input's device path, whose hook throws, is denied in words saying why, and nothing beneath is asked", async ($, on) => {
  const w = prompts(on, 'env.get')
  expect((await asks($, 'Bash', { command: HUNG_COMMIT }, 'a1')).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT })
  expect(w.beneath).toBe(0)
})

test('#3655: a line to the debug log that fails does not make the hook throw, so a prompt it passes on is still passed on by the hook itself', async ($, on) => {
  const w = prompts(on, 'ui.log')
  expect((await asks($, 'Bash', { command: HUNG_COMMIT })).decision).toBeUndefined()
  expect((await asks($, 'Bash', { command: 'npm test' }, 'a1')).decision).toBeUndefined()
  expect(w.beneath).toBe(2)
})

// A prompt the hook had not answered when it failed: what the catch answers for it.
const quietLog = async () => undefined
const cutPrompt = async (tool_name: string, tool_input: Record<string, unknown>, agent?: string, log: () => Promise<undefined> = quietLog) =>
  ((await promptCut({ ui: { log } } as never, { tool_name, tool_input, ...(agent ? { agent_id: agent } : {}) }, { kind: 'throw' })) ?? {}) as Asked

test("#3655: this conversation's prompt the hook could not answer gets no answer from the catch, so it is left as it was, for Dan to answer", async () => {
  expect((await cutPrompt('Bash', { command: HUNG_COMMIT })).decision).toBeUndefined()
  expect((await cutPrompt('Write', { file_path: '/dev/stdin', content: 'x' })).decision).toBeUndefined()
})

test("#3655: a subagent's prompt the hook never judges (another tool, a command not naming the path) gets no answer from the catch, as the hook passes it on", async () => {
  expect((await cutPrompt('Write', { file_path: '/dev/stdin', content: 'x' }, 'a1')).decision).toBeUndefined()
  expect((await cutPrompt('Bash', { command: 'npm test' }, 'a1')).decision).toBeUndefined()
  // Asked the same way, the one kind the hook judges is denied, so the catch asked here is the one that answers.
  expect((await cutPrompt('Bash', { command: HUNG_COMMIT }, 'a1')).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT })
})

test("#3655: the denial stands when the catch's own line to the debug log throws", async () => {
  const brokenLog = async () => {
    throw new Error('the debug log is unavailable')
  }
  expect((await cutPrompt('Bash', { command: HUNG_COMMIT }, 'a1', brokenLog)).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT })
})

test('#3655: a prompt the hook had passed on when it failed is passed on again by its catch, never denied, though it is of the kind the catch denies', async () => {
  const { caught } = registered('classic.PermissionRequest')
  const asked = { hook_event_name: 'PermissionRequest', tool_name: 'Bash', tool_input: { command: HUNG_COMMIT }, agent_id: 'a1' }
  const $ = { ui: { log: quietLog } }
  const next = passedOn({ beneath: 'its answer' }, true)
  expect(await caught($, asked, next)).toEqual({ beneath: 'its answer' })
  expect(next.times).toBe(1)
  // The same catch, for the same prompt not passed on, denies it and passes nothing on.
  const unanswered = passedOn({}, false)
  expect(((await caught($, asked, unanswered)) as Asked).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT.replace('(it failed)', '(it ran out of time)') })
  expect(unanswered.times).toBe(0)
})
