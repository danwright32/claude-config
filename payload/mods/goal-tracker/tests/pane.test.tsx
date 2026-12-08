import { expect, mock } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import { GOAL_MARK, goalAt, goalReadEnd } from './mod-kit/hooks/goal.ts'
import { isDans } from './mod-kit/hooks/origin.ts'

// The /goals pane (Dan, 2026-10-04, docs/mods-design.md "Goals pane"): every open session on this
// Mac, two lines each, ordered waiting on you, failed, stalled, working, done, the state word alone
// coloured. A live pane that closes itself when Dan next sends a message.

// The registry stand-in: what it lists is whatever the test last put in the world, read through a
// process call (an inline plugin cannot reach this file's variables).
const deps: { name: string; register: Register } = {
  name: 'deps',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return {
        ...built,
        // mod-kit, standing in (#1135): whether a prompt is Dan's words is its one answer, asked of the
        // world, which reads with a byte for byte copy of mod-kit's reader under tests/mod-kit.
        modkit: {
          isDans: async (input: { origin: unknown }) => {
            const r = await built.process.run(['__modkit', 'isDans', JSON.stringify(input)])
            if (r.exitCode !== 0) throw new Error(r.stderr)
            return JSON.parse(r.stdout) as boolean
          },
          // #1252: a transcript's /goal, asked of the world, which reads with mod-kit's own copy.
          goal: async (input: { transcript: string }) => {
            const r = await built.process.run(['__modkit', 'goal', JSON.stringify(input)])
            if (r.exitCode !== 0) throw new Error(r.stderr)
            return JSON.parse(r.stdout)
          },
          typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
          hold: async () => { throw new Error("mod-kit's hold is not stood in by these tests") },
          release: async () => { throw new Error("mod-kit's release is not stood in by these tests") },
          pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
          login: async () => { throw new Error("mod-kit's login is not stood in by these tests") },
          account: async () => { throw new Error("mod-kit's account is not stood in by these tests") },
        } as never,
        sessions: {
          list: async () => {
            const r = await built.process.run(['__sessions'])
            if (r.exitCode !== 0) throw new Error(r.stderr)
            return JSON.parse(r.stdout)
          },
          noteEdit: async () => undefined,
          setExtra: async () => undefined,
        },
      }
    })
  },
}
const withDeps = { plugins: [deps] }
// A mod-kit loaded before it had the /goal reader (a reload can leave one, README "Mods"): the kit
// has no such member at all (lessons review of #1252). The stand-in above without it, the registry
// as above.
const depsWithoutGoal: { name: string; register: Register } = {
  name: 'deps',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return {
        ...built,
        modkit: {
          isDans: async (input: { origin: unknown }) => {
            const r = await built.process.run(['__modkit', 'isDans', JSON.stringify(input)])
            if (r.exitCode !== 0) throw new Error(r.stderr)
            return JSON.parse(r.stdout) as boolean
          },
        } as never,
        sessions: {
          list: async () => {
            const r = await built.process.run(['__sessions'])
            if (r.exitCode !== 0) throw new Error(r.stderr)
            return JSON.parse(r.stdout)
          },
          noteEdit: async () => undefined,
          setExtra: async () => undefined,
        },
      }
    })
  },
}
const MIN = 60_000

type Listing = { open: unknown[]; closed: unknown[]; unreadable: string[]; selfId: string } | 'throws'
/** Each transcript's goal records, as the reader would find them, by path; a string is a read that fails with it. */
type Transcripts = Record<string, string[] | string>
const KIT_FAILS = 'the kit itself fails'
const world = (on: On, listing: { now: Listing }, openReason?: string, closeThrows?: boolean, transcripts: Transcripts = {}) => {
  // Waits on the condition itself (L290): resolved once the pane has been asked to draw again n times.
  const waits: { n: number; done: () => void }[] = []
  const untilInvalidated = (n: number) => new Promise<void>(done => (w.invalidated >= n ? done() : waits.push({ n, done })))
  const w = { opened: [] as unknown[], closed: [] as string[], commands: [] as string[], invalidated: 0, goalReads: [] as string[], untilInvalidated }
  on('process.run', async ($, e) => {
    // mod-kit's reader, as the stand-in above asks it: mod-kit's own copy (#1135).
    if (e.argv[0] === '__modkit' && e.argv[1] === 'isDans') {
      const { origin } = JSON.parse(String(e.argv[2])) as { origin: never }
      return { value: { exitCode: 0, stdout: JSON.stringify(isDans(origin)), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    // mod-kit's goal reader (#1252), its own copy, its perl read answered from the test's transcripts.
    if (e.argv[0] === '__modkit' && e.argv[1] === 'goal') {
      const { transcript } = JSON.parse(String(e.argv[2])) as { transcript: string }
      // A mod-kit that cannot answer at all (one loaded before it had the reader).
      if (transcripts[transcript] === KIT_FAILS) return { value: { exitCode: 1, stdout: '', stderr: '$.modkit.goal is not a function', isStdoutTruncated: false, isStderrTruncated: false } }
      const read = await goalAt(transcript, async argv => {
        if (argv[0] !== 'perl' || argv[5] !== GOAL_MARK) throw new Error(`not the goal read: ${argv.join(' ')}`)
        const path = argv[6] as string
        w.goalReads.push(path)
        const t = transcripts[path]
        if (typeof t === 'string') return { exitCode: 2, stdout: '', stderr: t }
        // A whole read ends with the line saying how far back it went (#4381).
        return { exitCode: 0, stdout: [...(t ?? []), goalReadEnd(4096, t && t.length ? 'goal' : 'start')].join('\n') + '\n', stderr: '' }
      })
      return { value: { exitCode: 0, stdout: JSON.stringify(read), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    if (e.argv[0] !== '__sessions') return { value: { exitCode: 1, stdout: '', stderr: 'unexpected', isStdoutTruncated: false, isStderrTruncated: false } }
    const l = listing.now
    return { value: l === 'throws' ? { exitCode: 1, stdout: '', stderr: 'the sessions folder could not be read', isStdoutTruncated: false, isStderrTruncated: false } : { exitCode: 0, stdout: JSON.stringify(l), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('command.register', ($, e) => {
    w.commands.push(e.name)
    return { value: undefined } as never
  })
  on('ui.open', ($, e) => {
    w.opened.push(e)
    return { value: openReason ? { isPlaced: false, reason: openReason } : { isPlaced: true } } as never
  })
  on('ui.close', ($, e) => {
    w.closed.push(e.id)
    if (closeThrows) throw new Error("the pane could not be closed")
    return { value: undefined } as never
  })
  on('ui.invalidate', () => {
    w.invalidated += 1
    for (const wait of waits.filter(x => w.invalidated >= x.n)) {
      waits.splice(waits.indexOf(wait), 1)
      wait.done()
    }
    return { value: undefined } as never
  })
  on('prompt.submit', ($, e) => ({ text: e.text }) as never)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  return w
}

const progress = (p: Record<string, unknown>) => ({ steps: [], done: 0, total: 0, current: null, startedAt: 0, lastStepAt: 0, lastActivityAt: 0, ...p })
const session = (id: string, project: string, p: Record<string, unknown> | undefined) => ({
  v: 1,
  sessionId: id,
  cwd: `${'/Users'}/dan/Apps/${project}`,
  repoRoot: `${'/Users'}/dan/Apps/${project}`,
  startedAt: 0,
  lastSeen: 0,
  closedAt: null,
  transcriptPath: null,
  edits: [],
  extra: p ? { progress: progress(p) } : {},
})
const FIVE = (now: number): Listing => ({
  open: [
    session('d', 'Downbeat', { total: 4, done: 4, request: 'Release notes', lastActivityAt: now }),
    session('k', 'claude-config', { total: 7, done: 4, goal: 'Mods design rounds', current: 'Writing the design doc', lastActivityAt: now }),
    session('s', 'PostRoll', { total: 6, done: 2, request: 'Caption retry', lastActivityAt: now - 14 * MIN }),
    session('f', 'Overture', { total: 3, done: 1, request: 'Gmail send fix', failed: 'Exit code 1', lastActivityAt: now }),
    session('w', 'Ovation', { total: 5, done: 3, request: 'Invoice export', waiting: { question: 'Which date format for the CSV?', since: now, kind: 'question' }, lastActivityAt: now }),
  ],
  closed: [session('gone', 'Old', { total: 1, done: 0, request: 'Long gone' })],
  unreadable: [],
  selfId: 'k',
})

const start = ($: { session: { start: (e: never) => Promise<unknown> } }) => $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
const goals = ($: { command: { run: (e: never) => Promise<unknown> } }) => $.command.run({ command: 'goals', args: '', origin: { kind: 'composer' }, presentation: { mode: 'main', columns: 120 } } as never)
const PANE_PROPS = { title: 'Goals', isFocused: false, bodyColumns: 100, placement: 'inline', scroll: { top: 0, bodyRows: 30, contentRows: 0 }, view: {} } as never
const mount = ($: { ui: { mount: (t: never) => Promise<unknown> } }) =>
  $.ui.mount({ plugin: 'goal-tracker', surface: 'terminal', component: 'Pane', requestId: 'goals', props: PANE_PROPS } as never) as Promise<{
    findAll: (q: { type?: string; key?: string; text?: string | RegExp }) => Promise<{ text: string; props: Record<string, unknown>; key: string | undefined }[]>
    find: (q: { type?: string; key?: string; text?: string | RegExp }) => Promise<{ text: string; props: Record<string, unknown> } | undefined>
    redraw: () => Promise<void>
    drawn: () => Promise<Node>
  }>

// The drawing read back as each session's two lines: a keyed Box per session holding the top line,
// then the second line's state word and dim sentence.
type Node = { type: string; props?: Record<string, unknown>; children?: (Node | string)[] }
const textOf = (n: Node | string | undefined): string => (n === undefined ? '' : typeof n === 'string' ? n : (n.children ?? []).map(textOf).join(''))
const rowsDrawn = async (ui: { drawn: () => Promise<Node> }) => {
  const tree = await ui.drawn()
  return (tree.children ?? [])
    .filter((c): c is Node => typeof c !== 'string' && String(c.props?.key ?? '').startsWith('session-'))
    .map(box => {
      const [top, second] = (box.children ?? []) as Node[]
      const [, state, sentence] = (second?.children ?? []) as Node[]
      return { top: textOf(top), state: textOf(state), colour: state?.props?.color, sentence: textOf(sentence), dim: sentence?.props?.dimColor }
    })
}

test('/goals is a command, and opens the goals pane', withDeps, async ($, on) => {
  mock.clock(on, { now: 0 })
  const w = world(on, { now: FIVE(0) })
  await start($)
  expect(w.commands).toContain('goals')
  await goals($)
  expect(w.opened).toEqual([expect.objectContaining({ id: 'goals', title: 'Goals' })])
})

test('every open session shows as two lines, in the settled order, the state word coloured', withDeps, async ($, on) => {
  mock.clock(on, { now: 72 * MIN })
  world(on, { now: FIVE(72 * MIN) })
  await start($)
  await goals($)
  const ui = await mount($)
  const rows = await rowsDrawn(ui)
  expect(rows.map(r => r.top)).toEqual(['Ovation  Invoice export', 'Overture  Gmail send fix', 'PostRoll  Caption retry', 'claude-config  Mods design rounds', 'Downbeat  Release notes'])
  expect(rows.map(r => [r.state, r.colour])).toEqual([
    ['waiting on you', 'warning'],
    ['failed', 'error'],
    ['stalled', 'warning'],
    ['working', 'suggestion'],
    ['done', 'success'],
  ])
  expect(rows.map(r => [r.sentence, r.dim])).toEqual([
    [', 3 of 5 steps, 1h 12m. "Which date format for the CSV?"', true],
    [', 1 of 3 steps, 1h 12m. Exit code 1 (3 failed calls in a row)', true],
    [', 2 of 6 steps, 1h 12m. nothing for 14m', true],
    [', 4 of 7 steps, 1h 12m. Writing the design doc', true],
    [', 4 of 4 steps, 1h 12m', true],
  ])
  expect(await ui.find({ text: /Long gone/ })).toBeUndefined()
})

// #1252: a /goal ends in its transcript, by /goal clear or by being met with none (33 of 45 ended
// goals measured on 2026-10-16), and the pane reads each session's transcript through mod-kit's one
// reader. The record lines are the shapes Claude Code writes, the conditions replaced.
const goalRecord = (a: Record<string, unknown>) => JSON.stringify({ type: 'attachment', uuid: 'u', attachment: { type: 'goal_status', ...a } })
const SET = (c: string) => goalRecord({ met: false, sentinel: true, condition: c })
const MET = (c: string) => goalRecord({ met: true, condition: c, reason: 'Every test passes.' })
test('a goal met without /goal clear is shown as ended, the session then showing its request; a transcript that cannot be read keeps the recorded goal', withDeps, async ($, on) => {
  const now = 10 * MIN
  const clock = mock.clock(on, { now })
  const withTranscript = (s: ReturnType<typeof session>, path: string | null) => ({ ...s, transcriptPath: path })
  const listing: Listing = {
    open: [
      withTranscript(session('k', 'claude-config', { total: 2, done: 1, goal: 'all tests in test/auth pass', request: 'Fix the auth tests', current: 'Running the suite', lastActivityAt: now }), '/t/k.jsonl'),
      withTranscript(session('d', 'Downbeat', { total: 2, done: 1, request: 'Release notes', current: 'Writing', lastActivityAt: now }), '/t/d.jsonl'),
      withTranscript(session('o', 'Overture', { total: 2, done: 1, goal: 'Gmail send fix', current: 'Sending', lastActivityAt: now }), '/t/o.jsonl'),
      session('p', 'PostRoll', { total: 2, done: 1, goal: 'Caption retry', current: 'Retrying', lastActivityAt: now }),
      withTranscript(session('v', 'Ovation', { total: 2, done: 1, goal: 'Invoice export', current: 'Exporting', lastActivityAt: now }), '/t/v.jsonl'),
    ],
    closed: [],
    unreadable: [],
    selfId: 'k',
  }
  const w = world(on, { now: listing }, undefined, undefined, {
    '/t/k.jsonl': [SET('all tests in test/auth pass'), MET('all tests in test/auth pass')],
    '/t/d.jsonl': [SET('ship the v2 release notes')],
    '/t/o.jsonl': 'grep: /t/o.jsonl: Permission denied',
    '/t/v.jsonl': KIT_FAILS,
  })
  const debug: string[] = []
  on('ui.log', ($, e) => {
    if (e.to === 'debug') debug.push(e.text)
    return { value: undefined } as never
  })
  await start($)
  await goals($)
  const ui = await mount($)
  const recorded = ['claude-config  all tests in test/auth pass', 'Downbeat  Release notes', 'Overture  Gmail send fix', 'PostRoll  Caption retry', 'Ovation  Invoice export']
  // A read can take a second on a 100 MB transcript (measured 2026-10-16), so a draw never waits on
  // one: the first shows what the tracker recorded, and each finished read draws the pane again.
  expect((await rowsDrawn(ui)).map(r => r.top)).toEqual(recorded)
  await w.untilInvalidated(4)
  await ui.redraw()
  expect((await rowsDrawn(ui)).map(r => r.top)).toEqual(['claude-config  Fix the auth tests', 'Downbeat  ship the v2 release notes', 'Overture  Gmail send fix', 'PostRoll  Caption retry', 'Ovation  Invoice export'])
  // Each read that fails is said in the debug log once.
  expect(debug.filter(t => t.includes('could not be read')).sort()).toEqual([
    'goal-tracker: the /goal of the session in /t/o.jsonl could not be read (grep: /t/o.jsonl: Permission denied), so the goals pane shows the goal it last recorded',
    'goal-tracker: the /goal of the session in /t/v.jsonl could not be read ($.modkit.goal is not a function), so the goals pane shows the goal it last recorded',
  ])
  // Each transcript the registry names is read once; a session with none is not asked about. Drawn
  // again inside a minute, nothing is read again; a minute on, each is read once more.
  expect([...w.goalReads].sort()).toEqual(['/t/d.jsonl', '/t/k.jsonl', '/t/o.jsonl'])
  await ui.redraw()
  await ui.redraw()
  expect(w.goalReads).toHaveLength(3)
  const before = w.invalidated
  await clock.advance(60_000)
  await ui.redraw()
  await w.untilInvalidated(before + 1 + 4)
  expect([...w.goalReads].sort()).toEqual(['/t/d.jsonl', '/t/d.jsonl', '/t/k.jsonl', '/t/k.jsonl', '/t/o.jsonl', '/t/o.jsonl'])
  expect(debug.filter(t => t.includes('could not be read'))).toHaveLength(2)
})

test('a mod-kit with no /goal reader still draws the pane, each session keeping the goal it recorded (#1252)', { plugins: [depsWithoutGoal] }, async ($, on) => {
  const now = 10 * MIN
  mock.clock(on, { now })
  const listing: Listing = {
    open: [{ ...session('k', 'claude-config', { total: 2, done: 1, goal: 'all tests in test/auth pass', request: 'Fix the auth tests', current: 'Running', lastActivityAt: now }), transcriptPath: '/t/k.jsonl' }],
    closed: [],
    unreadable: [],
    selfId: 'k',
  }
  const w = world(on, { now: listing }, undefined, undefined, { '/t/k.jsonl': [SET('all tests in test/auth pass'), MET('all tests in test/auth pass')] })
  const debug: string[] = []
  on('ui.log', ($, e) => {
    if (e.to === 'debug') debug.push(e.text)
    return { value: undefined } as never
  })
  await start($)
  await goals($)
  const ui = await mount($)
  await w.untilInvalidated(1)
  await ui.redraw()
  expect((await rowsDrawn(ui)).map(r => r.top)).toEqual(['claude-config  all tests in test/auth pass'])
  expect(debug.filter(t => t.includes('could not be read'))).toEqual([expect.stringMatching(/^goal-tracker: the \/goal of the session in \/t\/k\.jsonl could not be read \(.+\), so the goals pane shows the goal it last recorded$/)])
})

test('a session registry that cannot be read is said, never drawn as no sessions', withDeps, async ($, on) => {
  mock.clock(on, { now: 0 })
  world(on, { now: 'throws' })
  await start($)
  await goals($)
  const ui = await mount($)
  expect((await ui.find({ type: 'Text', text: /could not be read/ }))?.text).toBe('Session records could not be read: the sessions folder could not be read.')
})

// Lessons review of 8c094ae: a clock that cannot be read is said, never a pane that fails to draw.
test('a clock that cannot be read while drawing is said in the pane', withDeps, async ($, on) => {
  let broken = false
  on('clock.now', () => {
    if (broken) throw new Error('clock gone')
    return { value: 0 } as never
  })
  on('clock.every', () => ({ value: { cancel: () => undefined } }) as never)
  world(on, { now: FIVE(0) })
  await start($)
  await goals($)
  broken = true
  const ui = await mount($)
  expect((await ui.find({ type: 'Text', text: /could not/ }))?.text).toMatch(/^The goals pane could not read the clock: /)
})

test('records that cannot be read are counted beneath the sessions that can', withDeps, async ($, on) => {
  mock.clock(on, { now: 0 })
  const l = FIVE(0) as Exclude<Listing, 'throws'>
  world(on, { now: { ...l, unreadable: ['a.json', 'b.json'] } })
  await start($)
  await goals($)
  const ui = await mount($)
  expect((await rowsDrawn(ui)).length).toBe(5)
  expect((await ui.find({ type: 'Text', text: /could not be read/ }))?.text).toBe('2 session records could not be read.')
})

test('the pane follows the sessions as they move', withDeps, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const listing = { now: FIVE(0) }
  const w = world(on, listing)
  await start($)
  await goals($)
  const ui = await mount($)
  const before = w.invalidated
  listing.now = { open: [session('w', 'Ovation', { total: 5, done: 4, request: 'Invoice export' })], closed: [], unreadable: [], selfId: 'w' }
  await clock.advance(5_000)
  expect(w.invalidated).toBeGreaterThan(before)
  await ui.redraw()
  expect((await rowsDrawn(ui)).map(r => r.sentence)).toEqual([', 4 of 5 steps, 0m'])
})

test('the pane closes itself when Dan next sends a message, and stops following', withDeps, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { now: FIVE(0) })
  await start($)
  await goals($)
  await $.prompt.submit({ text: '/goals', origin: { kind: 'composer' }, wait: false } as never)
  expect(w.closed).toEqual([])
  await $.prompt.submit({ text: 'thanks, carry on', origin: { kind: 'composer' }, wait: false } as never)
  expect(w.closed).toEqual(['goals'])
  const after = w.invalidated
  await clock.advance(30_000)
  expect(w.invalidated).toBe(after)
})

// #1135: only what Dan types closes it, at the Mac or from his phone, as in every mod (Dan,
// 2026-10-13): a handoff's opening prompt he pressed Use on is not his message, nor is a task notification.
for (const [who, origin, counts] of [
  ['typed at the terminal', { kind: 'composer' }, true],
  ['sent from his phone through Remote Control', { kind: 'bridge' }, true],
  ["a handoff's opening prompt he pressed Use on", { kind: 'plugin', name: 'handoff', asUser: true }, false],
  ['a background task notification', { kind: 'task-notification' }, false],
] as [string, object, boolean][]) {
  test(`a message ${who} ${counts ? 'closes the pane' : 'leaves the pane open'}`, withDeps, async ($, on) => {
    mock.clock(on, { now: 0 })
    const w = world(on, { now: FIVE(0) })
    await start($)
    await goals($)
    await $.prompt.submit({ text: 'thanks, carry on', origin, wait: false } as never)
    expect(w.closed).toEqual(counts ? ['goals'] : [])
  })
}

test('a message while the pane is shut closes nothing', withDeps, async ($, on) => {
  mock.clock(on, { now: 0 })
  const w = world(on, { now: FIVE(0) })
  await start($)
  await $.prompt.submit({ text: 'hello', origin: { kind: 'composer' }, wait: false } as never)
  expect(w.closed).toEqual([])
})

test('a pane that waits for a wider window says so', withDeps, async ($, on) => {
  mock.clock(on, { now: 0 })
  world(on, { now: FIVE(0) }, 'the terminal is 90 columns, under 110')
  await start($)
  const r = (await goals($)) as { text?: string }
  expect(r.text).toBe('The goals pane is open but not shown: the terminal is 90 columns, under 110.')
})

// Lessons review of f0a8ff9: closing the pane never holds up Dan's message, and a clock that cannot
// be read at session start never stops /goals being set up.
test("a pane that cannot be closed never holds up Dan's message", withDeps, async ($, on) => {
  mock.clock(on, { now: 0 })
  const w = world(on, { now: FIVE(0) }, undefined, true)
  await start($)
  await goals($)
  const r = (await $.prompt.submit({ text: 'thanks', origin: { kind: 'composer' }, wait: false } as never)) as { text?: string }
  expect(r.text).toBe('thanks')
  expect(w.closed).toEqual(['goals'])
})

test('a clock that cannot be read at session start still sets up /goals', withDeps, async ($, on) => {
  on('clock.now', () => {
    throw new Error('clock gone')
  })
  on('clock.every', () => ({ value: { cancel: () => undefined } }) as never)
  const w = world(on, { now: FIVE(0) })
  await start($)
  expect(w.commands).toContain('goals')
})
