import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { cutStops, promptCutRefusal, stopCutRefusal, type CutStopStore } from '../hooks/cutstops.ts'

// #3655: the record behind "refused once, never at two turn ends running", with no engine: a store
// in memory stands for the session's state, and each row plays the hook's lines and its catch in
// the order a cut puts them in. Claude Code does not stop a hook it cuts, so the hook's lines run
// on after its catch has answered, and nothing they do then may undo that answer.
const memory = () => {
  const kept = { value: undefined as unknown, version: 0 }
  const m = {
    writes: 0,
    isBroken: false,
    // While set, the next read waits here, as a read does on a busy Mac.
    gate: undefined as Promise<void> | undefined,
    count: () => kept.value,
    put: (value: unknown) => {
      kept.value = value
      kept.version += 1
    },
    store: {
      get: async () => {
        const held = { value: kept.value, version: kept.version }
        const gate = m.gate
        m.gate = undefined
        if (gate) {
          await gate
          return { value: kept.value, version: kept.version }
        }
        return held
      },
      set: async (value: number, ifVersion: number) => {
        if (m.isBroken) throw new Error('state store unavailable')
        if (ifVersion !== kept.version) return { isSet: false }
        m.writes += 1
        kept.value = value
        kept.version += 1
        return { isSet: true }
      },
    } satisfies CutStopStore,
  }
  return m
}
// A turn end whose hook failed before it answered: what its catch counts it as.
const cut = async (c: ReturnType<typeof cutStops>, m: ReturnType<typeof memory>) => {
  c.answers()
  return c.counts(m.store)
}
// A turn end the hook judged by itself, start to answer.
const judged = async (c: ReturnType<typeof cutStops>, m: ReturnType<typeof memory>) => {
  const run = c.begins()
  await c.sees(m.store, run)
  await c.judged(m.store, run)
}

describe('#3655: turn ends refused unchecked are counted so that one is refused and never two running', () => {
  test('the first is refused, the next goes ahead, and the one after that is refused as a first', async () => {
    const c = cutStops()
    const m = memory()
    expect(await cut(c, m)).toBe('refused')
    expect(await cut(c, m)).toBe('went ahead')
    expect(await cut(c, m)).toBe('refused')
    expect(m.count()).toBe(3)
  })

  test('a turn end the hook judges ends the run, so a failed one after it is refused as a first', async () => {
    const c = cutStops()
    const m = memory()
    expect(await cut(c, m)).toBe('refused')
    await judged(c, m)
    expect(m.count()).toBe(2)
    expect(await cut(c, m)).toBe('refused')
    expect(await cut(c, m)).toBe('went ahead')
  })

  test('a turn end the hook judges with no run to end writes nothing', async () => {
    const c = cutStops()
    const m = memory()
    await judged(c, m)
    await judged(c, m)
    expect(m.writes).toBe(0)
    expect(m.count()).toBeUndefined()
  })

  test("a cut hook's lines that run on after its catch refused take nothing from that refusal: the next failed turn end goes ahead", async () => {
    const c = cutStops()
    const m = memory()
    const run = c.begins()
    await c.sees(m.store, run)
    expect(await cut(c, m)).toBe('refused')
    await c.judged(m.store, run)
    expect(m.count()).toBe(1)
    expect(await cut(c, m)).toBe('went ahead')
  })

  test("a cut hook's lines that run on after its catch let the turn end go ahead do not start the count again", async () => {
    const c = cutStops()
    const m = memory()
    expect(await cut(c, m)).toBe('refused')
    const run = c.begins()
    await c.sees(m.store, run)
    expect(await cut(c, m)).toBe('went ahead')
    await c.judged(m.store, run)
    expect(m.count()).toBe(2)
    expect(await cut(c, m)).toBe('refused')
  })

  test('a hook starved of its first read, which then shows it the mark its own catch set, leaves that mark', async () => {
    const c = cutStops()
    const m = memory()
    let open = () => {}
    m.gate = new Promise<void>(done => (open = done))
    const run = c.begins()
    const seeing = c.sees(m.store, run)
    expect(await cut(c, m)).toBe('refused')
    open()
    await seeing
    expect(run.seen).toBe(1)
    await c.judged(m.store, run)
    expect(m.count()).toBe(1)
    expect(await cut(c, m)).toBe('went ahead')
  })

  test('a hook about to end a run when its catch starts leaves the mark, so the catch lets the turn end go ahead and never refuses twice running', async () => {
    const c = cutStops()
    const m = memory()
    expect(await cut(c, m)).toBe('refused')
    const run = c.begins()
    await c.sees(m.store, run)
    // The catch starts, and has said so, before the hook's lines reach their end.
    c.answers()
    await c.judged(m.store, run)
    expect(m.count()).toBe(1)
    expect(await c.counts(m.store)).toBe('went ahead')
  })

  test('a hook that hung through two later turn ends finds the count moved and writes nothing, though it reads as a mark again', async () => {
    const c = cutStops()
    const m = memory()
    expect(await cut(c, m)).toBe('refused')
    const hung = c.begins()
    await c.sees(m.store, hung)
    // Another copy of the module answered these two, so nothing told this run directly.
    const other = cutStops()
    expect(await cut(other, m)).toBe('went ahead')
    expect(await cut(other, m)).toBe('refused')
    expect(m.count()).toBe(3)
    await c.judged(m.store, hung)
    expect(m.count()).toBe(3)
  })

  test('a count that cannot be written is said by throwing, so the caller lets the turn end go ahead rather than refuse one it cannot count', async () => {
    const c = cutStops()
    const m = memory()
    m.isBroken = true
    c.answers()
    await expect(c.counts(m.store)).rejects.toThrow('state store unavailable')
  })

  test('a stored value that is not a count is unreadable, never read as no turn end refused', async () => {
    const c = cutStops()
    const m = memory()
    m.put('yes')
    c.answers()
    await expect(c.counts(m.store)).rejects.toThrow('is not a count')
    const run = c.begins()
    await expect(c.sees(m.store, run)).rejects.toThrow('is not a count')
    expect(run.seen).toBeUndefined()
    // Unread, the hook's lines take no mark off.
    m.put(1)
    await c.judged(m.store, run)
    expect(m.count()).toBe(1)
  })
})

describe('#3655: what is read when a guard was cut', () => {
  const NEXT = 'If scope modes cannot check your next turn end either, that one goes ahead unchecked; if it can, it is judged as any turn end is.'
  test('a turn end refused unchecked says so, that it is no finding, what to do in the mode the session is in, and that the next one is not held the same way', () => {
    expect(stopCutRefusal('winding down', 'it ran out of time')).toBe(
      `Blocked: scope modes could not check whether this turn may end (it ran out of time), so the turn's end was refused, once. This is not a finding that anything is unfinished. Winding down is on: look for yourself at what is left (each open pull request, its CI and its deploy), keep watching CI and the deploy, fix only what blocks a merge or deploy, and file anything else. ${NEXT}`,
    )
    expect(stopCutRefusal('overnight', 'it failed')).toBe(
      `Blocked: scope modes could not check whether this turn may end (it failed), so the turn's end was refused, once. This is not a finding that anything is unfinished. Sleep mode is on and this session is one of the night's workers: carry on with the overnight work where it stopped, checking the claim and the branch before redoing anything. ${NEXT}`,
    )
    expect(stopCutRefusal('unread', 'it failed')).toBe(
      `Blocked: scope modes could not check whether this turn may end (it failed), so the turn's end was refused, once. This is not a finding that anything is unfinished. Whether this session is winding down or working overnight could not be read either: if it is winding down, keep watching CI and the deploy; if it is one of the night's workers, carry on with the overnight work; if it is neither, end the turn again. ${NEXT}`,
    )
  })

  test('a prompt denied unjudged says who denied it and why, that it is no judgment of the call, and what to do', () => {
    expect(promptCutRefusal('Bash', 'it ran out of time')).toBe(
      'Refused (scope modes, at the permission prompt): Dan is asleep, and scope modes could not judge this prompt for Bash (it ran out of time), so it was denied unjudged rather than left waiting until morning. This is not a judgment of what the call does: send the same call again, once. If it is denied this way again, leave it, say so on the issue for the morning, and go on with work that does not need it.',
    )
  })
})
