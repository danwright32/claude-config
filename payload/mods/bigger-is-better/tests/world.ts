import { mock } from 'claude-code/testing'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import type { ModKit } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { APPEND_SCRIPT, READ_SCRIPT, ROTATE_SCRIPT } from '../hooks/records.ts'

// The world the bigger is better guard's tests run in: mod-kit standing in, the mod's store, the
// record files it appends to and the dialog, each answered here and each able to fail on request.

// mod-kit, standing in: a mod cannot import another mod's files. A plugin in a test runs apart from
// this file, so each member asks the world through a process the world answers (`__modkit`).
export const kit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const ask = async (what: string, input: unknown) => {
        const r = await built.process.run(['__modkit', what, JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return JSON.parse(r.stdout)
      }
      const nope = (member: string) => async (): Promise<never> => {
        throw new Error(`mod-kit's ${member} is not stood in by these tests`)
      }
      const modkit: ModKit = {
        screen: async call => ask('screen', call),
        typedAnswer: async input => ask('typedAnswer', input),
        // The kit's other members each refuse by name, so a test fails loudly should the mod ask one.
        blocked: nope('blocked'), card: nope('card'), commands: nope('commands'), writes: nope('writes'), git: nope('git'), gh: nope('gh'), mergeHelper: nope('mergeHelper'),
        goal: nope('goal'), ghRepo: nope('ghRepo'), linkRepo: nope('linkRepo'), pipeline: nope('pipeline'), pythonText: nope('pythonText'), login: nope('login'), account: nope('account'),
        workingTree: nope('workingTree'), repo: nope('repo'), branch: nope('branch'), bandRow: nope('bandRow'), clearBandRow: nope('clearBandRow'), pane: nope('pane'), clearPane: nope('clearPane'),
        press: nope('press'), clickable: nope('clickable'), isDans: nope('isDans'), hold: nope('hold'), release: nope('release'),
      }
      return { ...built, modkit }
    })
  },
}
export const KIT = { plugins: [kit] }

export const HOME = `${'/Users'}/dan`
export const DIR = `${HOME}/.claude-bigger-is-better`
export const T0 = Date.UTC(2026, 11, 2, 15, 0, 0)
export const OFFER_TOOL = 'mcp__bigger-is-better__offer'
/** What the offer tool's answer says before the call it hands the session. */
export const HANDED = 'exactly this input: '

export type Run = { exitCode: number; stdout: string; stderr: string }
/** `dir` is what CLAUDE_BIGGER_IS_BETTER_DIR names for the run; unset, the files are kept under HOME. */
export type Init = { dir?: string; home?: string }
type Sent = { questions?: { question: string; header: string; options: { label: string; description: string }[] }[]; metadata?: unknown }

export const world = ($: unknown, on: On, init: Init = {}) => {
  const home = init.home ?? HOME
  const store: Record<string, unknown> = {}
  const logs: string[] = []
  const debug: string[] = []
  const appended: Record<string, string> = {}
  const ran: string[][] = []
  const asked: Sent[] = []
  const tools: { name: string; description: string; inputSchema: unknown; isDeferred: unknown }[] = []
  const typed: Record<string, unknown>[] = []
  // Every picker the dialog was asked, whole, as it arrived beneath the mod.
  const sentWhole: Record<string, unknown>[] = []
  const ctl: {
    // Dan's answer in the dialog: a label, words he typed, the dialog closing by itself, or nothing.
    answer?: string | 'afk'
    // The dialog refused beneath this mod, as another guard or Dan's Esc refuses it.
    askDenied?: string
    // The dialog answering for other words than it was sent, as a hook beneath that reworded the question would make it.
    drawnAs?: string
    // The store failing: every read, or every write from now on.
    getFails?: boolean
    setFails?: boolean
    // A write the store takes and does not keep, as a store another process replaced would.
    setLost?: boolean
    // The record files that cannot be appended to, by name (decisions.jsonl, events.jsonl, errors.jsonl).
    appendFails: string[]
    // The rotation failing, with these words on stderr; and the files a rotation moved, by name.
    rotateFails?: string
    rotated: Record<string, string>
    // mod-kit's screen refusing a call that carries these words, and its typed answer member failing.
    screenRefuses?: string
    typedFails?: boolean
    // The engine refusing to register the tool.
    registerFails?: boolean
    // The engine refusing to keep the mod's state.
    stateFails?: boolean
  } = { appendFails: [], rotated: {} }
  const clock = mock.clock(on, { now: T0 })
  on('env.get', ($, e) => ({ value: e.name === 'HOME' ? home || undefined : e.name === 'CLAUDE_BIGGER_IS_BETTER_DIR' ? init.dir : undefined }) as never)
  on('session.id', () => ({ value: 's1' }) as never)
  on('session.cwd', () => ({ value: '/w/app' }) as never)
  on('store.get', ($, e) => (ctl.getFails ? ({ deny: 'the store could not be read' } as never) : ({ value: store[e.key] === undefined ? undefined : JSON.parse(JSON.stringify(store[e.key])) } as never)))
  on('store.set', ($, e) => {
    if (ctl.setFails) return { deny: 'the store could not be written' } as never
    if (!ctl.setLost) store[e.key] = JSON.parse(JSON.stringify(e.value))
    return { value: undefined } as never
  })
  on('store.keys', () => ({ value: Object.keys(store) }) as never)
  on('store.delete', ($, e) => {
    delete store[e.key]
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    const x = e as { text?: string; to?: string }
    ;(x.to === 'debug' ? debug : logs).push(String(x.text ?? ''))
    return { value: undefined } as never
  })
  on('tool.register', ($, e) => {
    if (ctl.registerFails) return { deny: 'the tool could not be registered' } as never
    const x = e as unknown as { name: string; description?: string; inputSchema?: unknown; isDeferred?: unknown }
    tools.push({ name: x.name, description: String(x.description ?? ''), inputSchema: x.inputSchema, isDeferred: x.isDeferred })
    return { value: { tool: `mcp__bigger-is-better__${x.name}` } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('state.set', ($, e, next) => (ctl.stateFails ? ({ deny: 'the state could not be kept' } as never) : next(e)))
  on('tool.call', async ($, e) => {
    if (e.tool !== 'AskUserQuestion') return { result: 'ran beneath' } as never
    const sent = e as unknown as Sent
    asked.push(JSON.parse(JSON.stringify({ questions: sent.questions, metadata: sent.metadata })) as Sent)
    sentWhole.push(JSON.parse(JSON.stringify(e)) as Record<string, unknown>)
    if (ctl.askDenied !== undefined) return { deny: ctl.askDenied } as never
    const first = (sent.questions ?? [])[0]
    const q = first && ctl.drawnAs !== undefined ? { ...first, question: ctl.drawnAs } : first
    if (ctl.answer === 'afk') return { result: { questions: [q], answers: {}, afkTimeoutMs: 60_000 } } as never
    return { result: { questions: [q], answers: q && ctl.answer !== undefined ? { [q.question]: ctl.answer } : {} } } as never
  })
  const ok = (stdout: string): Run => ({ exitCode: 0, stdout, stderr: '' })
  const utf8 = new TextEncoder()
  on('process.run', async ($, e) => {
    const argv = e.argv.map(String)
    const answer = (r: Run) => ({ value: { ...r, isStdoutTruncated: false, isStderrTruncated: false } }) as never
    if (argv[0] === '__modkit') {
      const input = JSON.parse(argv[2] as string) as Record<string, unknown>
      if (argv[1] === 'screen') return answer(ok(JSON.stringify(ctl.screenRefuses !== undefined && JSON.stringify(input).includes(ctl.screenRefuses) ? { deny: 'Blocked: this call carries a secret. Refer to it by its name, not its value.' } : null)))
      if (argv[1] === 'typedAnswer') {
        if (ctl.typedFails) return answer({ exitCode: 1, stdout: '', stderr: 'the toast could not be shown' })
        typed.push(input)
        return answer(ok(JSON.stringify(`Dan typed "${String(input.typed)}" instead of choosing an answer, so it was not recorded, and ${String(input.still)}. Then ${String(input.again)}.`)))
      }
    }
    ran.push(argv)
    if (argv[0] === '/bin/sh' && argv[2] === APPEND_SCRIPT) {
      const file = argv[5] as string
      // The folder is made by the script, so a path that is not absolute is one the real shell would
      // resolve against wherever the engine runs: the mod must never hand one over.
      if (!file.startsWith('/')) throw new Error(`an append to a path that is not absolute: ${file}`)
      if (ctl.appendFails.some(name => file.endsWith(`/${name}`))) return answer({ exitCode: 1, stdout: '', stderr: 'No space left on device' })
      appended[file] = (appended[file] ?? '') + (e.init?.stdin ?? '')
      return answer(ok(''))
    }
    // The rotation at session start: the events file moved whole once over argv[6] bytes. The real
    // script is proved against a real shell by tests/test-bigger-is-better-records.sh.
    if (argv[0] === '/bin/sh' && argv[2] === ROTATE_SCRIPT) {
      if (ctl.rotateFails) return answer({ exitCode: 1, stdout: '', stderr: ctl.rotateFails })
      const file = `${argv[4]}/events.jsonl`
      if (utf8.encode(appended[file] ?? '').length > Number(argv[6])) {
        ctl.rotated[`${argv[4]}/rotated/${argv[5]}.events.jsonl`] = appended[file] as string
        appended[file] = ''
      }
      return answer(ok(''))
    }
    throw new Error(`unexpected run: ${argv.join(' ')}`)
  })
  const dir = init.dir ?? DIR
  const lines = (name: string, folder = dir) => (appended[`${folder}/${name}`] ?? '').split('\n').filter(Boolean).map(l => JSON.parse(l) as Record<string, unknown>)
  const decisions = () => lines('decisions.jsonl')
  const events = () => lines('events.jsonl')
  const errors = () => lines('errors.jsonl')
  /** Every file the mod appended to, by its path. */
  const written = () => Object.keys(appended).filter(f => appended[f])
  /** Fills the events file past a size, as weeks of sessions would. */
  const seedEvents = (bytes: number) => {
    appended[`${dir}/events.jsonl`] = (JSON.stringify({ v: 1, kind: 'loaded' }) + '\n').repeat(Math.ceil(bytes / 24) + 1)
  }
  return { clock, ctl, store, logs, debug, appended, ran, asked, sentWhole, tools, typed, decisions, events, errors, written, seedEvents, dir }
}

export type W = ReturnType<typeof world>
export type T$ = { tool: { call: (e: never) => Promise<unknown> }; session: { start: (e: never) => Promise<unknown> } }
export type R = { result?: unknown; deny?: string; isError?: boolean; text?: string; context?: string[] }

/** A session start, with what it does off the call's path settled. */
export const start = async ($: T$, w: W, isInteractive = true) => {
  await $.session.start({ cwd: '/w/app', surface: 'cli', isInteractive } as never)
  await w.clock.settle()
}
/** An offer as Claude sends it. */
export const offer = async ($: T$, input: object, id = 'o1', extra: object = {}) => (await $.tool.call({ tool: OFFER_TOOL, tool_use_id: id, ...input, ...extra } as never)) as R
/** The call an accepted offer hands the session, read out of the tool's answer as a session reads it. */
export const handed = (r: R): { questions: Record<string, unknown>[]; metadata: { source: string } } => {
  const text = typeof r.result === 'string' ? r.result : ''
  const at = text.indexOf(HANDED)
  if (at === -1) throw new Error(`the offer tool handed no call: ${JSON.stringify(r)}`)
  return JSON.parse(text.slice(at + HANDED.length))
}
/** The picker as Claude sends it: the call it was handed, or another. */
export const ask = async ($: T$, input: object, extra: object = {}) => (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q1', ...input, ...extra } as never)) as R
/** Everything a call's answer says to Claude. */
export const said = (r: R) => [...(r.context ?? []), typeof r.result === 'string' ? r.result : '', r.deny ?? '', r.text ?? ''].join(' ')

/**
 * An engine for a hook's catch taken as registered and asked directly. No test can make the engine
 * cut a hook, so a test that needs a cut one asks the catch itself, with a `next` it wrote, and the
 * catch works on this: the store, the three record files, the clock and what Dan is shown, each
 * held here and able to fail on request.
 */
export const engine = (store: Record<string, unknown> = {}) => {
  const logs: string[] = []
  const files: Record<string, string> = {}
  const ctl: { readFails?: boolean; appendFails: string[]; getFails?: boolean } = { appendFails: [] }
  const run = (r: Partial<Run>) => ({ exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false, ...r })
  const $ = {
    env: { get: async (name: string) => (name === 'HOME' ? HOME : undefined) },
    clock: { now: async () => T0 },
    session: { id: async () => 's1' },
    state: { get: async () => ({ value: false }) },
    ui: { log: async (text: string, to?: { to?: string }) => void (to?.to === 'debug' || logs.push(text)) },
    store: {
      get: async (key: string) => {
        if (ctl.getFails) throw new Error('the store could not be read')
        return store[key] === undefined ? undefined : JSON.parse(JSON.stringify(store[key]))
      },
      set: async (key: string, value: unknown) => void (store[key] = JSON.parse(JSON.stringify(value))),
    },
    process: {
      run: async (argv: string[], init?: { stdin?: string }) => {
        if (argv[0] === '/bin/sh' && argv[2] === APPEND_SCRIPT) {
          const file = argv[5] as string
          if (ctl.appendFails.some(name => file.endsWith(`/${name}`))) return run({ exitCode: 1, stderr: 'No space left on device' })
          files[file] = (files[file] ?? '') + (init?.stdin ?? '')
          return run({})
        }
        if (argv[0] === '/bin/sh' && argv[2] === READ_SCRIPT) return ctl.readFails ? run({ exitCode: 1, stderr: 'Permission denied' }) : run({ stdout: files[argv[4] as string] ?? '' })
        throw new Error(`unexpected run: ${argv.join(' ')}`)
      },
    },
  }
  const lines = (name: string) => (files[`${DIR}/${name}`] ?? '').split('\n').filter(Boolean).map(l => JSON.parse(l) as Record<string, unknown>)
  return { $, ctl, store, logs, files, decisions: () => lines('decisions.jsonl'), events: () => lines('events.jsonl'), errors: () => lines('errors.jsonl') }
}
