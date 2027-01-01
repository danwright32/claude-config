import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On } from 'claude-code'
import type {} from '../types/index.d.ts'
import { register } from '../hooks/register.ts'
import { asleepRecord, bash, BOOT, call, closingChecks, command, CURRENT, type Opts, SESSION, start, stop, T0, type $T, withDeps, world } from './engine-harness.tsx'

// #3655: scope modes' hooks at a turn's end, a permission prompt and a refused permission, when
// Claude Code cut them for time or they threw before they had answered. With no catch each was
// skipped: the turn ended while winding down was unfinished or the night's worker had work left, a
// worker's prompt waited until morning, and a retry the hook takes off stood.
// No test can make the engine cut a hook for time. A turn end is driven through the engine with a
// read the hook needs refused, so the hook throws and the engine itself asks the catch. The hooks
// at a prompt and at a refused permission guard every read they make, and a test's own handle on
// the engine carries none of the reads a hook makes, so their catches are taken from the mod's own
// registration and asked directly, over a stand in for the engine that the hooks' own lines are
// seen to read as they read the harness.
// The order a real cut puts a hook's lines and its catch in is played in tests/cutstops.test.ts.

type Keyed = { plugin?: string; key?: string }
type Registered = (_$: unknown, e: unknown, next: unknown) => unknown
const registered = (event: string) => {
  const found: { hook?: Registered; caught?: Registered } = {}
  const record = (name: string, ...rest: unknown[]) => {
    if (name === event) found.hook = rest[rest.length - 1] as Registered
    return { catch: (caught: Registered) => void (name === event && (found.caught = caught)) }
  }
  register(record as never, undefined as never)
  return found
}
// What a catch is handed as `next`: whether the hook had asked the hooks beneath, why it failed,
// how much of the catch's own time is left, and the hooks beneath themselves, counted.
const nextOf = (called: boolean, beneath: () => object, kind = 'timeout') => {
  const next = Object.assign(
    async () => {
      next.asked += 1
      return beneath()
    },
    { called, asked: 0, error: { kind }, budget: { remainingMs: 1000 } },
  )
  return next
}
const ours = (e: Keyed, key: string) => e.plugin === 'scope-modes' && e.key === key
const NEXT_ONE = 'If scope modes cannot check your next turn end either, that one goes ahead unchecked; if it can, it is judged as any turn end is.'
const REFUSED_ONCE = "Blocked: scope modes could not check whether this turn may end (it failed), so the turn's end was refused, once. This is not a finding that anything is unfinished."
const WINDING = `${REFUSED_ONCE} Winding down is on: look for yourself at what is left (each open pull request, its CI and its deploy), keep watching CI and the deploy, fix only what blocks a merge or deploy, and file anything else. ${NEXT_ONE}`
const OVERNIGHT = `${REFUSED_ONCE} Sleep mode is on and this session is one of the night's workers: carry on with the overnight work where it stopped, checking the claim and the branch before redoing anything. ${NEXT_ONE}`
const UNREAD = `${REFUSED_ONCE} Whether this session is winding down or working overnight could not be read either: if it is winding down, keep watching CI and the deploy; if it is one of the night's workers, carry on with the overnight work; if it is neither, end the turn again. ${NEXT_ONE}`
const WENT_AHEAD = "Scope modes could not check this turn's end (it failed), at two turn ends running, so the second went ahead unchecked. What was left of winding down or of the night's work was not read."
const unchecked = (w: { logs: string[] }) => w.logs.filter(l => l.includes('went ahead unchecked'))
const worker = { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } }

// ---- A turn's end ----

// A started session whose read of what winding down finishes fails while `broken` is set, so the
// hook at a turn's end throws before it answers, as a cut hook has not answered; whose next
// `modeFails` reads of the mode fail the same way; and whose count of turn ends refused unchecked
// cannot be written while `unwritable` is. A test's hooks are registered before its first call.
const session = async ($: $T, on: On, o: Opts = {}) => {
  const made = world(on, o)
  const store = { broken: false, unwritable: false, modeFails: 0 }
  on('state.get', async (_$, e, next) => {
    if (store.broken && ours(e as Keyed, 'target')) return { deny: 'the state store broke' } as never
    if (ours(e as Keyed, 'scope') && store.modeFails-- > 0) return { deny: 'the state store broke' } as never
    return next(e)
  })
  on('state.set', async (_$, e, next) => (store.unwritable && ours(e as Keyed, 'cutStops') ? ({ deny: 'the state store broke' } as never) : next(e)))
  await start($, made.clock)
  return { ...made, store }
}
const PR_OPEN = { pr: { number: 12, state: 'OPEN', url: 'https://github.com/o/r/pull/12', closingIssuesReferences: [{ number: 616 }] }, issues: { 616: 'OPEN' } }

test('#3655: winding down, a turn end whose hook throws is refused once in words saying scope modes could not check, the next goes ahead and is said, and the one after is refused as a first', withDeps, async ($, on) => {
  const { w, store } = await session($ as never, on)
  await command($ as never, 'winddown')
  store.broken = true
  const beneath = w.beneathStops
  expect((await stop($ as never)).block).toBe(WINDING)
  // A refused turn end is not passed on: no turn ended, so the hooks beneath are asked at the one that does.
  expect(w.beneathStops).toBe(beneath)
  expect(unchecked(w)).toEqual([])
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.beneathStops).toBe(beneath + 1)
  expect(unchecked(w)).toEqual([WENT_AHEAD])
  // Once is once a run of failed turn ends, not once a session: the one that went ahead ended the run.
  expect((await stop($ as never)).block).toBe(WINDING)
})

test("#3655: a turn end the hook judges between two it could not ends the run, so each of those two is refused, and the judged one is refused in the hook's own words", withDeps, async ($, on) => {
  const { w, store } = await session($ as never, on, { gh: PR_OPEN })
  expect(await call($ as never, bash('git push -u origin scope-modes-616', 'own'))).toBe('ran')
  await command($ as never, 'winddown')
  store.broken = true
  expect((await stop($ as never)).block).toBe(WINDING)
  store.broken = false
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: /)
  store.broken = true
  expect((await stop($ as never)).block).toBe(WINDING)
  expect(unchecked(w)).toEqual([])
})

test('#3655: in a session neither winding down nor working overnight, a turn end whose hook throws is not refused: it ends as the hooks beneath decide, and nothing is counted against a later one', withDeps, async ($, on) => {
  const { w, store } = await session($ as never, on)
  // The hook's own read of the mode fails once; the catch's read of it, after, answers.
  store.modeFails = 1
  const beneath = w.beneathStops
  expect((await stop($ as never)).block).toBeUndefined()
  // The read did fail, and the mode was read again after it: the hook threw and its catch was asked.
  expect(store.modeFails).toBeLessThan(0)
  expect(w.beneathStops).toBe(beneath + 1)
  expect(unchecked(w)).toEqual([])
  // Nothing was counted: winding down, the first turn end the hook cannot check is refused.
  await command($ as never, 'winddown')
  store.broken = true
  expect((await stop($ as never)).block).toBe(WINDING)
})

test('#3655: where the mode cannot be read either, the turn end is refused once, in words saying so, and the next goes ahead', withDeps, async ($, on) => {
  const { w, store } = await session($ as never, on)
  store.modeFails = Infinity
  expect((await stop($ as never)).block).toBe(UNREAD)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(unchecked(w)).toEqual([WENT_AHEAD])
})

test("#3655: overnight, a worker's turn end whose hook throws is refused once, in words that keep it on the night's work, and the next goes ahead", withDeps, async ($, on) => {
  const { w } = await session($ as never, on, worker)
  // At each turn end the first two reads of this session's id fail: the look for its awake mark,
  // which reads a failure as still asleep, then the driver's own read, which throws. The catch's
  // reads of it, after, answer.
  let fails = 0
  Object.defineProperty(w, 'idThrows', { get: () => fails-- > 0 })
  fails = 2
  expect((await stop($ as never)).block).toBe(OVERNIGHT)
  fails = 2
  expect((await stop($ as never)).block).toBeUndefined()
  expect(unchecked(w)).toEqual([WENT_AHEAD])
})

test('#3655: a turn end refused unchecked that cannot be counted goes ahead and is said, since a refusal that cannot be counted could hold the session for good', withDeps, async ($, on) => {
  const { w, store } = await session($ as never, on)
  await command($ as never, 'winddown')
  store.broken = true
  store.unwritable = true
  expect((await stop($ as never)).block).toBeUndefined()
  expect(unchecked(w)).toEqual([
    "Scope modes could not check this turn's end (it failed), and could not record that (the state store broke), so it went ahead unchecked. What was left of winding down or of the night's work was not read.",
  ])
})

test('#3655: a turn end the hook had passed on when it failed is passed on again by its catch, never refused', async () => {
  const { caught } = registered('classic.Stop')
  // Fails here while the registration carries no catch.
  expect(typeof caught).toBe('function')
  const next = nextOf(true, () => ({ block: 'a block from beneath' }))
  expect(await caught!(undefined, { hook_event_name: 'Stop', stop_hook_active: false }, next)).toEqual({ block: 'a block from beneath' })
  expect(next.asked).toBe(1)
})

// ---- A permission prompt, and a refused permission ----

// What those two hooks and their catches ask of the engine: the sleep record on disk, this boot,
// the clock and this session's id, answered here as tests/engine-harness.tsx answers them to the
// engine. The first rows of each part hand it to the hooks' own lines, so a stand in that read
// differently from the harness would show there, before any catch is asked through it.
const HOME = CURRENT.slice(0, CURRENT.indexOf('/.claude/'))
const WORKER = asleepRecord({ workers: ['s1'] })
// A null record is no record on disk: Dan is awake.
const engine = (record: string | null = WORKER) => {
  const made = {
    record,
    idThrows: false,
    logs: [] as string[],
    $: {
      env: { get: async (name: string) => (name === 'HOME' ? HOME : undefined) },
      fs: {
        exists: async (path: string) => path === CURRENT && made.record !== null,
        read: async (path: string) => {
          if (path !== CURRENT || made.record === null) throw new Error(`ENOENT: no such file, '${path}'`)
          return made.record
        },
      },
      clock: { now: async () => T0 },
      process: {
        run: async (argv: string[]) => ({ exitCode: 0, stdout: argv[2] === 'kern.boottime' ? `{ sec = ${BOOT}, usec = 5 } Tue Oct  6 09:00:00 2026\n` : `${SESSION}\n`, stderr: '', isStdoutTruncated: false, isStderrTruncated: false }),
      },
      session: {
        id: async () => {
          if (made.idThrows) throw new Error('the session id could not be read')
          return 's1'
        },
        cwd: async () => '/repo',
      },
      ui: { log: async (text: string) => void made.logs.push(text), toast: async () => undefined },
    },
  }
  return made
}
type Decided = { decision?: { behavior: string; message?: string } } | undefined
const PUSH = { tool_name: 'Bash', tool_input: { command: 'git push -u origin sleep-834' } }
const QUESTION = { tool_name: 'AskUserQuestion', tool_input: { questions: [] } }
const PROMPT_CUT =
  'Refused (scope modes, at the permission prompt): Dan is asleep, and scope modes could not judge this prompt for Bash (it ran out of time), so it was denied unjudged rather than left waiting until morning. This is not a judgment of what the call does: send the same call again, once. If it is denied this way again, leave it, say so on the issue for the morning, and go on with work that does not need it.'
const promptCut = async (made: ReturnType<typeof engine>, e: object, called = false, beneath: () => object = () => ({}), kind = 'timeout') => {
  const { caught } = registered('classic.PermissionRequest')
  // Fails here while the registration carries no catch.
  expect(typeof caught).toBe('function')
  const next = nextOf(called, beneath, kind)
  return { answer: (await caught!(made.$, e, next)) as Decided, next }
}

test("#3655: the stand in engine reads to the prompt hook's own lines as the harness does: asleep it refuses a worker's question for Dan, and awake or for another session it passes the prompt on", async () => {
  const { hook } = registered('classic.PermissionRequest')
  const made = engine()
  const asleep = nextOf(false, () => ({}))
  expect(((await hook!(made.$, QUESTION, asleep)) as Decided)?.decision).toEqual({ behavior: 'deny', message: 'Refused: Dan is asleep, so nothing is asked overnight. Leave the question on the issue for the morning and skip this issue.' })
  expect(asleep.asked).toBe(0)
  for (const record of [null, asleepRecord({ workers: ['s9'] })]) {
    made.record = record
    const next = nextOf(false, () => ({}))
    expect(await hook!(made.$, QUESTION, next)).toEqual({})
    expect(next.asked).toBe(1)
  }
})

test("#3655: overnight, a worker's prompt its hook could not answer is denied in words saying scope modes could not judge it, and nothing beneath is asked", async () => {
  const made = engine()
  const { answer, next } = await promptCut(made, PUSH)
  expect(answer).toEqual({ decision: { behavior: 'deny', message: PROMPT_CUT } })
  expect(next.asked).toBe(0)
  expect(made.logs).toEqual(['scope-modes: a permission prompt for Bash was denied unjudged overnight (the hook was cut or threw, #3655)'])
  // A hook that threw says it failed, and the denial stands when the line to the log cannot be written.
  made.$.ui.log = async () => {
    throw new Error('the log is closed')
  }
  expect((await promptCut(made, PUSH, false, () => ({}), 'throw')).answer?.decision?.message).toBe(PROMPT_CUT.replace('it ran out of time', 'it failed'))
})

test('#3655: awake, in a session that is not a worker, or with a record that cannot be read, the catch answers nothing, so the prompt is left as it was, for Dan', async () => {
  const made = engine(null)
  expect((await promptCut(made, PUSH)).answer).toBeUndefined()
  for (const record of [asleepRecord({ workers: ['s9'] }), '{"v":1', asleepRecord({ workers: ['s1'], until: T0 - 1 })]) {
    made.record = record
    expect((await promptCut(made, PUSH)).answer).toBeUndefined()
  }
  made.record = WORKER
  made.idThrows = true
  expect((await promptCut(made, PUSH)).answer).toBeUndefined()
  expect(made.logs).toEqual([])
  // The same record with the id read again is a worker's, so the rows above were not read off a catch that never denies.
  made.idThrows = false
  expect((await promptCut(made, PUSH)).answer?.decision?.behavior).toBe('deny')
})

test('#3655: a prompt the hook had passed on when it failed is passed on again by its catch: what the hooks beneath answered, with no approval added', async () => {
  const made = engine()
  const silent = await promptCut(made, PUSH, true)
  expect(silent.answer).toEqual({})
  expect(silent.next.asked).toBe(1)
  const denied = await promptCut(made, PUSH, true, () => ({ decision: { behavior: 'deny', message: 'a rule said no' } }))
  expect(denied.answer).toEqual({ decision: { behavior: 'deny', message: 'a rule said no' } })
})

test('#3655: a hook cut at a permission prompt cannot answer yes: whatever the session, the tool and the point it failed at, its catch never approves', async () => {
  const RECORDS: [string, string | null, boolean][] = [
    ['a worker asleep', WORKER, false],
    ['asleep, not a worker', asleepRecord({ workers: ['s9'] }), false],
    ['awake', null, false],
    ['a record that cannot be read', '{"v":1', false],
    ['a worker whose id cannot be read', WORKER, true],
  ]
  const PROMPTS = [PUSH, { tool_name: 'Edit', tool_input: { file_path: '/repo/a.ts' } }, QUESTION, { tool_name: 'Bash', tool_input: {} }, {}]
  const answers: string[] = []
  for (const [what, record, idThrows] of RECORDS) {
    const made = engine(record)
    made.idThrows = idThrows
    for (const prompt of PROMPTS)
      for (const called of [false, true])
        for (const kind of ['timeout', 'throw']) {
          const { answer } = await promptCut(made, prompt, called, () => ({}), kind)
          answers.push(`${what}, ${called ? 'passed on' : 'not passed on'}: ${answer?.decision?.behavior ?? 'no decision'}`)
        }
  }
  expect(answers).toHaveLength(100)
  expect(answers.filter(a => !a.endsWith(': deny') && !a.endsWith(': no decision'))).toEqual([])
  // The one answer that is a decision is the denial of a worker's prompt not yet passed on: 5 prompts, 2 ways to fail.
  expect(answers.filter(a => a.endsWith(': deny'))).toEqual(Array.from({ length: 10 }, () => 'a worker asleep, not passed on: deny'))
})

const REFUSED = { tool_name: 'Bash', tool_input: { command: 'git clean -fd' }, tool_use_id: 't1', reason: '[Irreversible Local Destruction]' }
const BENEATH = () => ({ retry: true, systemMessage: 'kept' })
const deniedCut = async (made: ReturnType<typeof engine>, called: boolean, beneath: () => object) => {
  const { caught } = registered('classic.PermissionDenied')
  // Fails here while the registration carries no catch.
  expect(typeof caught).toBe('function')
  const next = nextOf(called, beneath)
  return { answer: (await caught!(made.$, REFUSED, next)) as Record<string, unknown> | undefined, next }
}

test("#3655: the stand in engine reads to the refused permission hook's own lines as the harness does: asleep they take the retry off, and awake they leave it", async () => {
  const { hook } = registered('classic.PermissionDenied')
  expect(await hook!(engine().$, REFUSED, nextOf(false, BENEATH))).toEqual({ systemMessage: 'kept' })
  expect(await hook!(engine(null).$, REFUSED, nextOf(false, BENEATH))).toEqual({ retry: true, systemMessage: 'kept' })
})

test('#3655: asleep, a refused call whose hook was cut is still not run again: the retry the hooks beneath asked for is taken off, and the rest of their answer is kept', async () => {
  for (const called of [false, true]) {
    const { answer, next } = await deniedCut(engine(), called, BENEATH)
    expect(answer).toEqual({ systemMessage: 'kept' })
    expect(next.asked).toBe(1)
  }
})

test('#3655: awake, or with a record that cannot be read, a refused call whose hook was cut is left as the hooks beneath answered it, retry and all, as the hook leaves it', async () => {
  for (const record of [null, '{"v":1', asleepRecord({ until: T0 - 1 })]) expect((await deniedCut(engine(record), false, BENEATH)).answer).toEqual({ retry: true, systemMessage: 'kept' })
})

test('#3655: where the hooks beneath cannot be asked, the catch at a refused permission answers with no retry, never with nothing', async () => {
  const { answer } = await deniedCut(engine(), false, () => {
    throw new Error('beneath failed')
  })
  expect(answer).toEqual({})
})

test('#3655: a catch at a refused permission that starts with too little of its own time left asks nothing beneath and answers with no retry, since a catch cut in its turn would leave the retry standing', async () => {
  const { caught } = registered('classic.PermissionDenied')
  const next = nextOf(false, BENEATH)
  next.budget.remainingMs = 499
  expect(await caught!(engine().$, REFUSED, next)).toEqual({})
  expect(next.asked).toBe(0)
  // With the time it reserves still left, the same catch asks them.
  next.budget.remainingMs = 500
  expect(await caught!(engine().$, REFUSED, next)).toEqual({ systemMessage: 'kept' })
  expect(next.asked).toBe(1)
})

const CONFIRMS = { hook_event_name: 'Elicitation', mcp_server_name: 'claude.ai Supabase', message: 'Confirm DROP of 2 functions.', mode: 'form' }
const DECLINES = { block: 'Declined: Dan is asleep (sleep mode), so no confirmation a connected service asks for is answered tonight.' }

test("#5968: the stand in engine reads to the confirmation hook's own lines as the harness does: asleep a worker's is declined and nothing beneath is asked, and awake or for another session it is passed on", async () => {
  const { hook } = registered('classic.Elicitation')
  const made = engine()
  const asleep = nextOf(false, () => ({}))
  expect(await hook!(made.$, CONFIRMS, asleep)).toEqual(DECLINES)
  expect(asleep.asked).toBe(0)
  for (const record of [null, asleepRecord({ workers: ['s9'] }), '{"v":1', asleepRecord({ workers: ['s1'], until: T0 - 1 })]) {
    made.record = record
    const next = nextOf(false, () => ({}))
    expect(await hook!(made.$, CONFIRMS, next)).toEqual({})
    expect(next.asked).toBe(1)
  }
})

test('#5968: once the hook knows Dan is asleep, a failure of what it does after that still declines', async () => {
  const { hook } = registered('classic.Elicitation')
  const unplaced = engine()
  unplaced.$.session.cwd = async () => {
    throw new Error('the folder could not be read')
  }
  const next = nextOf(false, () => ({}))
  expect(await hook!(unplaced.$, CONFIRMS, next)).toEqual(DECLINES)
  expect(next.asked).toBe(0)
  const unwritten = engine()
  const run = unwritten.$.process.run
  unwritten.$.process.run = async (argv: string[]) => {
    if (argv[0] === 'python3') throw new Error('python3 could not be started')
    return run(argv)
  }
  expect(await hook!(unwritten.$, CONFIRMS, nextOf(false, () => ({})))).toEqual(DECLINES)
  expect(await hook!(engine().$, { ...CONFIRMS, mcp_server_name: 7 }, nextOf(false, () => ({})))).toEqual(DECLINES)
})

test("#5968: a confirmation hook cut for time or thrown out declines for the night's worker, answers nothing for any other session, and passes on what it had already passed on", async () => {
  const { caught } = registered('classic.Elicitation')
  expect(typeof caught).toBe('function')
  for (const kind of ['timeout', 'throw']) {
    const next = nextOf(false, () => ({}), kind)
    expect(await caught!(engine().$, CONFIRMS, next)).toEqual(DECLINES)
    expect(next.asked).toBe(0)
  }
  for (const record of [null, asleepRecord({ workers: ['s9'] }), '{"v":1', asleepRecord({ workers: ['s1'], until: T0 - 1 })]) {
    const next = nextOf(false, () => ({}))
    expect({ record, answer: await caught!(engine(record).$, CONFIRMS, next) }).toEqual({ record, answer: undefined })
    expect(next.asked).toBe(0)
  }
  const unread = engine()
  unread.idThrows = true
  expect(await caught!(unread.$, CONFIRMS, nextOf(false, () => ({})))).toBeUndefined()
  const passed = nextOf(true, () => ({ block: 'an answer from beneath' }))
  expect(await caught!(engine().$, CONFIRMS, passed)).toEqual({ block: 'an answer from beneath' })
  expect(passed.asked).toBe(1)
})

closingChecks({ holds: [] })
