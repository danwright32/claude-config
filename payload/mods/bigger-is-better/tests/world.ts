import { mock } from 'claude-code/testing'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import type { ModKit } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { PROCESS_SCRIPT } from '../hooks/asking.ts'
import { BASELINE_KEY, BASELINE_RULE, PROJECTS_FILE } from '../hooks/baseline.ts'
import { APPEND_SCRIPT, ARCHIVE_ENDED_SCRIPT, ARCHIVE_PRUNE_SCRIPT, MARKS_SCRIPT, PAGE_ABSENT, PAGE_OVER, PAGE_READ_SCRIPT, OFFER_LINES_SCRIPT, PAGE_SCRIPT, READ_SCRIPT, REAL_SCRIPT, ROTATE_SCRIPT, SEEN_SCRIPT } from '../hooks/records.ts'
import { SESSION_RECORDS_SCRIPT } from '../hooks/unguarded.ts'
import { HOW_FAR_SCRIPT } from '../hooks/design.ts'
import { FIND_SCRIPT } from '../hooks/programs.ts'
import { ASKS, PATH_HANDED } from '../hooks/unseen.ts'
import { TWO } from './fixtures.ts'
import { API_MERGE_FIXTURES } from './mod-kit/tests/api-merge-fixtures.ts'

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
        // The readers of a checkout and of a command, answered by a world that keeps checkouts
        // (treeWorld) and an unexpected run in one that keeps none.
        workingTree: async input => ask('workingTree', input),
        branch: async input => ask('branch', input),
        writes: async input => ask('writes', input),
        pipeline: async input => ask('pipeline', input),
        git: async input => (await ask('git', input)) ?? undefined,
        gh: async input => (await ask('gh', input)) ?? undefined,
        mergeHelper: async input => (await ask('mergeHelper', input)) ?? undefined,
        repo: async input => ask('repo', input),
        ghRepo: async input => ask('ghRepo', input),
        linkRepo: async input => ask('linkRepo', input),
        blocked: async input => {
          await ask('blocked', input)
        },
        // The kit's other members each refuse by name, so a test fails loudly should the mod ask one.
        card: nope('card'), commands: nope('commands'),
        goal: nope('goal'), pythonText: nope('pythonText'), login: nope('login'), account: nope('account'),
        bandRow: nope('bandRow'), clearBandRow: nope('clearBandRow'), pane: nope('pane'), clearPane: nope('clearPane'),
        press: nope('press'), clickable: nope('clickable'), isDans: nope('isDans'), hold: nope('hold'), release: nope('release'),
      }
      return { ...built, modkit }
    })
  },
}
export const KIT = { plugins: [kit] }

// Scope modes and is it live, standing in as mod-kit does: each member asks the world through a
// process a world that keeps checkouts answers (`__scope`, `__live`). A test run with KIT alone has
// neither mod loaded.
export const scope: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const ask = async (what: string, input: unknown = null) => {
        const r = await built.process.run(['__scope', what, JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return JSON.parse(r.stdout)
      }
      const scopeModes = { isAway: async () => ask('isAway'), isAsleep: async () => ask('isAsleep'), sleepNote: async (note: unknown) => ask('sleepNote', note) }
      return { ...built, scopeModes } as typeof built
    })
  },
}
export const live: { name: string; register: Register } = {
  name: 'is-it-live',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const isItLive = {
        verdict: async (q: unknown) => {
          const r = await built.process.run(['__live', 'verdict', JSON.stringify(q)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
          return JSON.parse(r.stdout)
        },
      }
      return { ...built, isItLive } as typeof built
    })
  },
}
export const KIT_SCOPE_LIVE = { plugins: [kit, scope, live] }

export const HOME = `${'/Users'}/dan`
export const DIR = `${HOME}/.claude-bigger-is-better`
// Where the Mac's project list is kept.
const PROJECTS = `${HOME}/${PROJECTS_FILE}`
const STANDING = `${HOME}/.claude/hooks/lib/standing-answers.json`
export const T0 = Date.UTC(2026, 11, 2, 15, 0, 0)
/** The day T0 falls on where these tests can be measured, which is the day they name outright. */
export const T0_DAY = '2026-12-02'
/**
 * Why the days these tests assert cannot be measured on a machine, from the day its own time zone
 * gives T0, or undefined where they can. The guard reads a day in the zone of the Mac it runs on,
 * and a test's engine has no process to set a zone on and passes no TZ from the command that
 * started it, so the zone here is the machine's, whatever a test does.
 */
export const zoneUnmeasured = (dayHere: string): string | undefined =>
  dayHere === T0_DAY
    ? undefined
    : `UNMEASURED, and no fault of the guard: these tests name the days they expect outright, for a machine whose own time zone puts their clock's start (${new Date(T0).toISOString()}) on ${T0_DAY}. This machine's zone puts it on ${dayHere}, and a test cannot set the zone, so each day they assert would read a day off. They were measured in US Eastern time.`
/**
 * Called once, before its tests, by a test file that names a day the guard read off the clock: on a
 * machine where those days cannot be measured the file fails here, saying so, in place of each such
 * test failing on a day that is one off.
 */
export const daysMeasured = (): void => {
  // Read through Intl, another route than the guard's own reading of a day.
  const unmeasured = zoneUnmeasured(new Intl.DateTimeFormat('en-CA', { year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(T0)))
  if (unmeasured !== undefined) throw new Error(unmeasured)
}
export const OFFER_TOOL = 'mcp__bigger-is-better__offer'
/** The Claude Code a world says it is unless a test says another: one whose store answers with versions. */
export const RELEASE = '2.1.335'
/** A Claude Code whose store answers a versioned read with no version. */
export const OLD_RELEASE = '2.1.328'
/** What the offer tool's answer says before the call it hands the session. */
export const HANDED = 'exactly this input: '

export type Run = { exitCode: number; stdout: string; stderr: string }
/** The process a world's session runs in unless a test names another, as ps words one: its number and when it started. */
export const OWN_PROCESS = { pid: 4100, started: 'Wed Dec 2 14:00:00 2026' }
/**
 * ps failing, with these words on stderr: at every look, or only at the look at process `pid`, so
 * a test can fail the look at another session's process while the look at its own is answered.
 */
export type PsFails = string | { pid: number; says: string }
/**
 * What ps answers the guard's look at one process (hooks/asking.ts): the process, or exit 1 with
 * no start for one that is not running. `own` is the session's process, which is always running;
 * `running` are the others, by number, with when each started.
 */
const processLook = (argv: string[], own: { pid: number; started: string }, running: Record<number, string>, fails?: PsFails): Run => {
  const pid = argv[4] === undefined ? own.pid : Number(argv[4])
  if (fails !== undefined && (typeof fails === 'string' || fails.pid === pid)) return { exitCode: 2, stdout: `${pid}\n`, stderr: typeof fails === 'string' ? fails : fails.says }
  const started = pid === own.pid ? own.started : running[pid]
  // ps pads the start it prints, as the real one does.
  return started === undefined ? { exitCode: 1, stdout: `${pid}\n`, stderr: '' } : { exitCode: 0, stdout: `${pid}\n${started.replace(/ (\d) /, '  $1 ')}    \n`, stderr: '' }
}
/** A stored question or offer as the write that answers it leaves it: with no record of a dialog open on it, under the format it rests in. */
export const atRest = <T,>(kept: T): T => {
  const { asking: _asking, under, ...rest } = kept as Record<string, unknown>
  return (typeof under === 'number' ? { ...rest, v: under } : rest) as T
}
/** The bytes the engine keeps of what one process prints; a longer print comes back cut and marked. */
export const ENGINE_KEEPS = 4_194_304
/**
 * What the search of a file for the guard's mark prints for a file holding `text`, standing in for
 * MARKS_SCRIPT. tests/world.test.ts holds it to the cases the real script is held to.
 */
export const marksPrinted = (text: string, mark: string): string =>
  (text.replace(/\n/g, ' ').match(new RegExp(`<meta[^A-Za-z0-9_>][^>]*${mark}[^>]{0,200}>?`, 'gi')) ?? []).map(found => `${found}\n`).join('')
/**
 * Where a full path really is on a disk whose links are `links` (a link's full path, and what it
 * points at: a full path, or one from the link's own folder), standing in for REAL_SCRIPT.
 * tests/world.test.ts holds it to the cases the real script is held to.
 */
export const reallyAt = (path: string, links: Record<string, string>): string => {
  const parts = (p: string) => p.split('/').filter(part => part !== '' && part !== '.')
  let rest = parts(path)
  let at: string[] = []
  let followed = 0
  while (rest.length > 0) {
    const part = rest.shift() as string
    if (part === '..') {
      at.pop()
      continue
    }
    const to = links[`/${[...at, part].join('/')}`]
    if (to === undefined || followed >= 40) {
      at.push(part)
      continue
    }
    followed += 1
    if (to.startsWith('/')) at = []
    rest = [...parts(to), ...rest]
  }
  return `/${at.join('/')}`
}
/**
 * `dir` is what CLAUDE_BIGGER_IS_BETTER_DIR names for the run; unset, the files are kept under HOME. `env` is every other variable the run has set.
 * `unseeded` is a Mac whose baseline of jobs already under way was never seeded: without it the
 * world answers that it was, before the test began, so a session start seeds nothing.
 */
export type Init = { dir?: string; home?: string; env?: Record<string, string>; unseeded?: true }
/** What the store answers for the baseline's record on a Mac seeded before the test began, under the rule the guard has now and with nothing left unread. */
const SEEDED_BEFORE = { v: 1, at: '2026-12-01T12:00:00.000Z', session: 'before', done: true, jobs: 0, repositories: 0, rule: BASELINE_RULE, read: [], unread: [] }
type Sent = { questions?: { question: string; header: string; options: { label: string; description: string }[] }[]; metadata?: unknown }
type StoreAsk = { key: string; value?: unknown; isVersioned?: true; ifVersion?: number }
type ArchiveLine = { kind?: unknown; key?: unknown; value?: { ended?: unknown } }
const endedPassLine = (l: ArchiveLine): boolean => l.kind === 'archived' && typeof l.key === 'string' && l.key.startsWith('pass:') && l.value?.ended !== undefined
/**
 * What a world built on this one answers first, for the events both hear: the engine takes one
 * hook an event from a test, so this world asks these before answering itself. Each answers
 * undefined to leave the event to this world.
 */
export type Ahead = {
  session?: () => string | undefined
  call?: (e: { tool: string }) => unknown
  storeGet?: (e: StoreAsk) => unknown
  storeSet?: (e: StoreAsk) => unknown
  storeDelete?: (e: StoreAsk) => unknown
  run?: (argv: string[], cwd?: string, timeoutMs?: number) => unknown
  // The table this world keeps each key's version in, where the world built on it reads it too.
  versions?: Record<string, number>
}

export const world = ($: unknown, on: On, init: Init = {}, ahead: Ahead = {}) => {
  const home = init.home ?? HOME
  const store: Record<string, unknown> = {}
  const logs: string[] = []
  const debug: string[] = []
  const appended: Record<string, string> = {}
  const pages: Record<string, string> = {}
  const marksSought: string[] = []
  const ran: string[][] = []
  const offersSought: string[][] = []
  const asked: Sent[] = []
  const tools: { name: string; description: string; inputSchema: unknown; isDeferred: unknown }[] = []
  const typed: Record<string, unknown>[] = []
  const sentWhole: Record<string, unknown>[] = []
  const ctl: {
    answer?: string | 'afk'
    answers?: Record<string, unknown>
    askDenied?: string
    drawnAs?: string
    whileOpen?: () => void
    whileOpenAsync?: () => Promise<void>
    session?: string
    cwd?: string
    process?: { pid: number; started: string }
    running: Record<number, string>
    psFails?: PsFails
    onLook?: (pid: number) => void
    sessions?: unknown[]
    sessionsFail?: string
    seenFails?: string
    offerLinesFail?: string
    getFails?: boolean
    readOfAnyKindFailsAt?: number
    setFails?: boolean
    setLost?: boolean
    storeLimit?: number
    appendFails: string[]
    archivePruneFails?: string
    onArchivePrune?: () => void
    archiveSearchFails?: string
    rotateFails?: Record<string, string>
    rotated: Record<string, string>
    screenRefuses?: string
    typedFails?: boolean
    registerFails?: boolean
    stateFails?: boolean
    stateUnread?: string[]
    stateUnkept?: string[]
    stateGone?: string[]
    stateLate?: { key: string; nth: number; until: Promise<void> }
    stateWritten?: { key: string; change: (value: unknown) => unknown }
    stateRefused?: string[]
    stateRaced?: { key: string; value: unknown }
    stopBlock?: string
    recordsUnread?: boolean
    pageFails?: boolean
    links?: Record<string, string>
    realFails?: boolean
    tools?: string[] | null
    release?: string | null
    offerReadMs?: number
  } = { appendFails: [], rotated: {}, running: {} }
  const storeAsks = { gets: {} as Record<string, number>, keys: 0, writes: 0 }
  const stateSets: { key: string; value: unknown }[] = []
  const looked: number[] = []
  const clock = mock.clock(on, { now: T0 })
  on('env.get', ($, e) => ({ value: e.name === 'HOME' ? home || undefined : e.name === 'CLAUDE_BIGGER_IS_BETTER_DIR' ? init.dir : init.env?.[e.name] }) as never)
  on('session.id', () => ({ value: ahead.session?.() ?? ctl.session ?? 's1' }) as never)
  on('session.cwd', () => ({ value: ctl.cwd ?? '/w/app' }) as never)
  on('session.version', () => (ctl.release === null ? { deny: 'the release could not be read' } : { value: { version: ctl.release ?? RELEASE } }) as never)
  const versions = ahead.versions ?? {}
  const ver = (key: string) => (store[key] === undefined ? 0 : (versions[key] ??= 1))
  const copy = (v: unknown) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v)))
  const land = (key: string, value: unknown) => {
    const before = ver(key)
    store[key] = copy(value)
    versions[key] = before + 1
  }
  const isTheReadToRefuse = (): boolean => {
    if (ctl.readOfAnyKindFailsAt === undefined) return false
    ctl.readOfAnyKindFailsAt -= 1
    if (ctl.readOfAnyKindFailsAt > 0) return false
    ctl.readOfAnyKindFailsAt = undefined
    return true
  }
  on('store.get', ($, e) => {
    if (e.key === BASELINE_KEY && init.unseeded !== true && store[e.key] === undefined) return { value: copy(SEEDED_BEFORE), ...((e as StoreAsk).isVersioned ? { version: 1 } : {}) } as never
    storeAsks.gets[e.key] = (storeAsks.gets[e.key] ?? 0) + 1
    if (ctl.getFails || isTheReadToRefuse()) return { deny: 'the store could not be read' } as never
    const asked = e as StoreAsk
    const answer = ahead.storeGet?.(asked) ?? (asked.isVersioned ? { value: copy(store[e.key]), version: ver(e.key) } : { value: copy(store[e.key]) })
    if (ctl.offerReadMs !== undefined && e.key.startsWith('offer:')) return clock.advance(ctl.offerReadMs).then(() => answer) as never
    return answer as never
  })
  on('store.set', ($, e) => {
    storeAsks.writes += 1
    if (ctl.setFails) return { deny: 'the store could not be written' } as never
    if (ctl.storeLimit !== undefined) {
      const chars = JSON.stringify({ ...store, [e.key]: e.value }).length
      if (chars > ctl.storeLimit) return { deny: `$.store.set: the store would be ${chars} characters, over the ${ctl.storeLimit} limit` } as never
    }
    const first = ahead.storeSet?.(e)
    if (first !== undefined) return first as never
    const before = ver(e.key)
    const at = (e as StoreAsk).ifVersion
    if (at !== undefined && at !== before) return { value: { isSet: false, version: before } } as never
    if (!ctl.setLost) store[e.key] = copy(e.value)
    if (at !== undefined || before !== 0) versions[e.key] = before + 1
    return { value: at === undefined ? undefined : { isSet: true, version: before + 1 } } as never
  })
  on('store.keys', () => ((storeAsks.keys += 1), isTheReadToRefuse() ? { deny: 'the store could not be read' } : { value: Object.keys(store) }) as never)
  on('store.delete', ($, e) => {
    storeAsks.writes += 1
    const first = ahead.storeDelete?.(e)
    if (first !== undefined) return first as never
    const at = (e as StoreAsk).ifVersion
    if (at !== undefined && at !== ver(e.key)) return { value: { isDeleted: false, version: ver(e.key) } } as never
    delete store[e.key]
    delete versions[e.key]
    return { value: at === undefined ? undefined : { isDeleted: true } } as never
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
  on('tool.list', () =>
    (ctl.tools === null ? { deny: 'the tools could not be listed' } : { value: (ctl.tools ?? ['Bash', 'Read', 'AskUserQuestion', 'Artifact']).map(name => ({ name, description: '', mcp: name.startsWith('mcp__') })) }) as never,
  )
  on('state.set', async ($, e, onward) => {
    const next = async (kept: typeof e) => {
      const r = await onward(kept)
      if ((r as { value?: { isSet?: boolean } }).value?.isSet === true) stateSets.push({ key: kept.key, value: copy(kept.value) })
      return r
    }
    if (ctl.stateFails || ctl.stateUnkept?.includes(e.key)) return { deny: 'the state could not be kept' } as never
    const versioned = (e as { ifVersion?: number }).ifVersion
    if (versioned !== undefined && ctl.stateRefused?.includes(e.key)) return { value: { isSet: false, version: versioned } } as never
    const raced = ctl.stateRaced
    if (versioned !== undefined && raced !== undefined && raced.key === e.key) {
      ctl.stateRaced = undefined
      const { ifVersion: _atVersion, ...first } = e as typeof e & { ifVersion?: number }
      await next({ ...first, value: raced.value } as never)
      return next(e)
    }
    const rewrite = ctl.stateWritten
    if (rewrite === undefined || rewrite.key !== e.key) return next(e)
    ctl.stateWritten = undefined
    return next({ ...e, value: rewrite.change(e.value) } as never)
  })
  on('state.get', async ($, e, next) => {
    if (ctl.stateUnread?.includes(e.key)) return { deny: 'the state could not be read' } as never
    if (ctl.stateGone?.includes(e.key)) return { value: { value: undefined, version: 0 } } as never
    const late = ctl.stateLate
    if (late === undefined || late.key !== e.key) return next(e)
    late.nth -= 1
    if (late.nth !== 0) return next(e)
    ctl.stateLate = undefined
    const held = await next(e)
    await late.until
    return held
  })
  on('classic.Stop', () => (ctl.stopBlock !== undefined ? { block: ctl.stopBlock } : {}) as never)
  on('tool.call', async ($, e) => {
    const refused = ahead.call?.(e)
    if (refused !== undefined) return refused as never
    if (e.tool !== 'AskUserQuestion') return { result: 'ran beneath' } as never
    const sent = e as unknown as Sent
    asked.push(JSON.parse(JSON.stringify({ questions: sent.questions, metadata: sent.metadata })) as Sent)
    sentWhole.push(JSON.parse(JSON.stringify(e)) as Record<string, unknown>)
    if (ctl.askDenied !== undefined) return { deny: ctl.askDenied } as never
    ctl.whileOpen?.()
    await ctl.whileOpenAsync?.()
    const first = (sent.questions ?? [])[0]
    const q = first && ctl.drawnAs !== undefined ? { ...first, question: ctl.drawnAs } : first
    if (ctl.answer === 'afk') return { result: { questions: [q], answers: {}, afkTimeoutMs: 60_000 } } as never
    if (ctl.answers !== undefined) return { result: { questions: sent.questions, answers: ctl.answers } } as never
    return { result: { questions: [q], answers: q && ctl.answer !== undefined ? { [q.question]: ctl.answer } : {} } } as never
  })
  const ok = (stdout: string): Run => ({ exitCode: 0, stdout, stderr: '' })
  const utf8 = new TextEncoder()
  on('process.run', async ($, e) => {
    const argv = e.argv.map(String)
    const answer = (r: Run) => ({ value: { ...r, isStdoutTruncated: false, isStderrTruncated: false } }) as never
    const first = ahead.run?.(argv, e.init?.cwd, e.init?.timeoutMs)
    if (first !== undefined) return first as never
    if (argv[0] === '__modkit') {
      const input = JSON.parse(argv[2] as string) as Record<string, unknown>
      if (argv[1] === 'screen') return answer(ok(JSON.stringify(ctl.screenRefuses !== undefined && JSON.stringify(input).includes(ctl.screenRefuses) ? { deny: 'Blocked: this call carries a secret. Refer to it by its name, not its value.' } : null)))
      if (argv[1] === 'typedAnswer') {
        if (ctl.typedFails) return answer({ exitCode: 1, stdout: '', stderr: 'the toast could not be shown' })
        typed.push(input)
        const recorded = input.kept === true ? 'no answer was recorded' : 'it was not recorded'
        return answer(ok(JSON.stringify(`Dan typed "${String(input.typed)}" instead of choosing an answer, so ${recorded}, and ${String(input.still)}. Then ${String(input.again)}.`)))
      }
    }
    if (argv[0] === '/bin/sh' && argv[2] === PROCESS_SCRIPT) {
      const own = ctl.process ?? OWN_PROCESS
      looked.push(argv[4] === undefined ? own.pid : Number(argv[4]))
      if (argv[4] !== undefined) ctl.onLook?.(Number(argv[4]))
      return answer(processLook(argv, own, ctl.running, ctl.psFails))
    }
    if (argv[0] === '/bin/sh' && argv[2] === SESSION_RECORDS_SCRIPT) {
      if (ctl.sessionsFail !== undefined) return answer({ exitCode: 1, stdout: '', stderr: ctl.sessionsFail })
      return answer(ok((ctl.sessions ?? []).map(s => (typeof s === 'string' ? s : JSON.stringify(s)) + '\n').join('')))
    }
    if (argv[0] === '/bin/sh' && argv[2] === OFFER_LINES_SCRIPT) {
      if (ctl.offerLinesFail !== undefined) return answer({ exitCode: 1, stdout: '', stderr: ctl.offerLinesFail })
      offersSought.push(argv.slice(5))
      const marks = argv.slice(5).map(id => `"offer":"${id}"`)
      return answer(
        ok(
          (appended[argv[4] as string] ?? '')
            .split('\n')
            .filter(l => marks.some(mark => l.includes(mark)))
            .map(l => `${l}\n`)
            .join(''),
        ),
      )
    }
    if (argv[0] === '/bin/sh' && argv[2] === SEEN_SCRIPT) {
      if (ctl.seenFails !== undefined) return answer({ exitCode: 1, stdout: '', stderr: ctl.seenFails })
      const folder = argv[4] as string
      const texts = [appended[`${folder}/events.jsonl`] ?? '', ...Object.entries(ctl.rotated).filter(([name]) => name.startsWith(`${folder}/rotated/`)).map(([, text]) => text)]
      const head = /^\{"v":[0-9]+,"kind":"[^"]*","at":"[^"]*","session":"([^"]*)"/
      const wrote = new Set(texts.flatMap(text => text.split('\n').map(l => head.exec(l)?.[1])))
      return answer(ok(argv.slice(5).filter(s => wrote.has(s)).map(s => `${s}\n`).join('')))
    }
    ran.push(argv)
    if (argv[0] === '/bin/sh' && argv[2] === APPEND_SCRIPT) {
      const file = argv[5] as string
      if (!file.startsWith('/')) throw new Error(`an append to a path that is not absolute: ${file}`)
      if (ctl.appendFails.some(name => file.endsWith(`/${name}`))) return answer({ exitCode: 1, stdout: '', stderr: 'No space left on device' })
      appended[file] = (appended[file] ?? '') + (e.init?.stdin ?? '')
      return answer(ok(''))
    }
    if (argv[0] === '/bin/sh' && argv[2] === ROTATE_SCRIPT) {
      const fails = ctl.rotateFails?.[argv[7] as string]
      if (fails !== undefined) return answer({ exitCode: 1, stdout: '', stderr: fails })
      const file = `${argv[4]}/${argv[7]}`
      if (utf8.encode(appended[file] ?? '').length > Number(argv[6])) {
        ctl.rotated[`${argv[4]}/rotated/${argv[5]}.${argv[7]}`] = appended[file] as string
        appended[file] = ''
      }
      return answer(ok(''))
    }
    if (argv[0] === '/bin/sh' && argv[2] === ARCHIVE_PRUNE_SCRIPT) {
      ctl.onArchivePrune?.()
      if (ctl.archivePruneFails) return answer({ exitCode: 1, stdout: '', stderr: ctl.archivePruneFails })
      const file = `${argv[4]}/archive.jsonl`
      const untyped = (v: unknown): unknown =>
        Array.isArray(v) ? v.map(untyped) : typeof v === 'object' && v !== null ? Object.fromEntries(Object.entries(v).filter(([k, x]) => !(k === 'typed' && Array.isArray(x))).map(([k, x]) => [k, untyped(x)])) : v
      const was = (appended[file] ?? '').split('\n').filter(Boolean)
      const expired = (l: string) => String((JSON.parse(l) as { at?: unknown }).at ?? '~') < (argv[5] as string) && !endedPassLine(JSON.parse(l))
      const changed = was.filter(l => expired(l) || l.includes('"typed":[')).length
      if (changed > 0) appended[file] = was.filter(l => !expired(l)).map(l => `${JSON.stringify(untyped(JSON.parse(l)))}\n`).join('')
      return answer(ok(`${changed}\n`))
    }
    if (argv[0] === '/bin/sh' && argv[2] === ARCHIVE_ENDED_SCRIPT) {
      if (ctl.archiveSearchFails) return answer({ exitCode: 1, stdout: '', stderr: ctl.archiveSearchFails })
      const found = [`${argv[4]}.pruning`, argv[4] as string]
        .flatMap(file => (appended[file] ?? '').split('\n'))
        .filter(Boolean)
        .map(l => JSON.parse(l) as ArchiveLine)
        .filter(endedPassLine)
      return answer(ok(found.map(l => `${String(l.key)}\n`).join('')))
    }
    if (argv[0] === '/bin/sh' && argv[2] === PAGE_SCRIPT) {
      const file = argv[5] as string
      if (!file.startsWith('/') || file !== `${argv[4]}/${file.slice(file.lastIndexOf('/') + 1)}`) throw new Error(`a page written outside the folder the script makes: ${file}`)
      if (ctl.pageFails) return answer({ exitCode: 1, stdout: '', stderr: 'No space left on device' })
      pages[file] = e.init?.stdin ?? ''
      return answer(ok(''))
    }
    if (argv[0] === '/bin/sh' && argv[2] === MARKS_SCRIPT) {
      if (argv[5] !== String(PAGE_ABSENT)) throw new Error(`a search for the mark that names no exit for a file not there: ${argv.join(' ')}`)
      marksSought.push(argv[4] as string)
      if (ctl.recordsUnread) return answer({ exitCode: 2, stdout: '', stderr: 'Permission denied' })
      const file = pages[argv[4] as string]
      if (file === undefined) return answer({ exitCode: PAGE_ABSENT, stdout: '', stderr: '' })
      if (!/^[a-z-]+$/.test(argv[6] ?? '')) throw new Error(`a search for the mark that names no mark: ${argv.join(' ')}`)
      return answer(ok(marksPrinted(file, argv[6] as string)))
    }
    if (argv[0] === '/bin/sh' && argv[2] === REAL_SCRIPT) {
      const paths = argv.slice(4)
      if (paths.length === 0 || paths.some(p => !p.startsWith('/') || (p !== '/' && p.slice(1).split('/').some(part => part === '' || part === '.')))) throw new Error(`a read of where paths are that names none, or one that is no tidy full path: ${argv.join(' ')}`)
      if (ctl.realFails) return answer({ exitCode: 2, stdout: '', stderr: 'Permission denied' })
      return answer(ok(paths.map(p => `${reallyAt(p, ctl.links ?? {})}\n`).join('')))
    }
    if (argv[0] === '/bin/sh' && argv[2] === PAGE_READ_SCRIPT) {
      if (argv[5] !== String(PAGE_ABSENT)) throw new Error(`a page read that names no exit for a page not there: ${argv.join(' ')}`)
      const reads = Number(argv[6])
      if (!/^[1-9][0-9]*$/.test(argv[6] ?? '') || argv[7] !== String(PAGE_OVER)) throw new Error(`a page read that names no most to read, or no exit for a file over it: ${argv.join(' ')}`)
      if (reads > ENGINE_KEEPS) throw new Error(`a page read of up to ${reads} bytes, more than the ${ENGINE_KEEPS} the engine keeps of a print: ${argv.join(' ')}`)
      if (ctl.recordsUnread) return answer({ exitCode: 1, stdout: '', stderr: 'Permission denied' })
      const page = pages[argv[4] as string]
      if (page === undefined) return answer({ exitCode: PAGE_ABSENT, stdout: '', stderr: '' })
      const bytes = utf8.encode(page).length
      if (bytes >= reads) return answer({ exitCode: PAGE_OVER, stdout: '', stderr: '' })
      return answer(ok(page))
    }
    if (argv[0] === '/bin/sh' && argv[2] === READ_SCRIPT) {
      const file = argv[4] as string
      return ctl.recordsUnread ? answer({ exitCode: 1, stdout: '', stderr: 'Permission denied' }) : answer(ok(appended[file] ?? ''))
    }
    throw new Error(`unexpected run: ${argv.join(' ')}`)
  })
  const dir = init.dir ?? DIR
  const lines = (name: string, folder = dir) => (appended[`${folder}/${name}`] ?? '').split('\n').filter(Boolean).map(l => JSON.parse(l) as Record<string, unknown>)
  const decisions = () => lines('decisions.jsonl')
  const events = () => lines('events.jsonl')
  const errors = () => lines('errors.jsonl')
  const archive = () => lines('archive.jsonl')
  const written = () => Object.keys(appended).filter(f => appended[f])
  const seedEvents = (bytes: number) => {
    appended[`${dir}/events.jsonl`] = (JSON.stringify({ v: 1, kind: 'loaded' }) + '\n').repeat(Math.ceil(bytes / 24) + 1)
  }
  return { clock, ctl, store, storeAsks, stateSets, versions, land, logs, debug, appended, pages, marksSought, offersSought, ran, looked, asked, sentWhole, tools, typed, decisions, events, errors, archive, written, seedEvents, dir }
}

export type W = ReturnType<typeof world>
export type T$ = { tool: { call: (e: never) => Promise<unknown> }; session: { start: (e: never) => Promise<unknown> } }
export type R = { result?: unknown; deny?: string; isError?: boolean; text?: string; context?: string[] }

/** A session start, with what it does off the call's path settled. */
export const start = async ($: T$, w: W, isInteractive = true) => {
  await $.session.start({ cwd: '/w/app', surface: 'cli', isInteractive } as never)
  await w.clock.settle()
}
const namesACost = (cost: unknown): boolean => typeof cost === 'string' && cost.trim().replace(/\.$/, '').toLowerCase() !== 'none'
const unkindedCostAsNewSpending = (version: unknown): unknown =>
  typeof version === 'object' && version !== null && !('recurringCostKind' in version) && namesACost((version as { recurringCost?: unknown }).recurringCost) ? { ...version, recurringCostKind: 'new spending' } : version
const unkindedCostsAsNewSpending = (input: object): object => ({
  ...input,
  ...('asked' in input ? { asked: unkindedCostAsNewSpending(input.asked) } : {}),
  ...('bigger' in input ? { bigger: unkindedCostAsNewSpending(input.bigger) } : {}),
})
export const offer = async ($: T$, input: object, id = 'o1', extra: object = {}) => (await $.tool.call({ tool: OFFER_TOOL, tool_use_id: id, ...unkindedCostsAsNewSpending(input), ...extra } as never)) as R
/** The call an accepted offer hands the session, read out of the tool's answer as a session reads it. */
export const handed = (r: R): { questions: Record<string, unknown>[]; metadata: { source: string } } => {
  const text = typeof r.result === 'string' ? r.result : ''
  const at = text.indexOf(HANDED)
  if (at === -1) throw new Error(`the offer tool handed no call: ${JSON.stringify(r)}`)
  return JSON.parse(text.slice(at + HANDED.length))
}
/** The picker as Claude sends it: the call it was handed, or another. */
export const ask = async ($: T$, input: object, extra: object = {}) => (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q1', ...input, ...extra } as never)) as R
/** An offer Dan answered in the dialog, under `id`: the two version offer with the bigger one chosen, unless told otherwise. */
export const answered = async ($: T$, w: W, id: string, input: object = TWO, answer = 'Bigger (Recommended)') => {
  w.ctl.answer = answer
  const r = await ask($, handed(await offer($, input, id)))
  if (r.deny !== undefined) throw new Error(`the picker for offer ${id} was refused: ${r.deny}`)
}
// A load of the mod keeps the first release it reads, and an offer and a pick are each written over
// a version of what the store holds. So a test that puts its world on another release afterwards
// has them made while the release cannot be read: the load has then read none, and reads the one
// the test sets.
const unread = async <T>(w: W, made: () => Promise<T>): Promise<T> => {
  const release = w.ctl.release
  w.ctl.release = null
  try {
    return await made()
  } finally {
    w.ctl.release = release
  }
}
/** An offer as Claude sends it, made while the mod could not read which Claude Code it runs on. */
export const offeredUnread = async ($: T$, w: W, input: object, id = 'o1', extra: object = {}) => unread(w, () => offer($, input, id, extra))
/** An offer Dan answered while the mod could not read which Claude Code it runs on. */
export const answeredUnread = async ($: T$, w: W, id: string, input: object = TWO, answer = 'Bigger (Recommended)') => unread(w, () => answered($, w, id, input, answer))
/** Everything a call's answer says to Claude. */
export const said = (r: R) => [...(r.context ?? []), typeof r.result === 'string' ? r.result : '', r.deny ?? '', r.text ?? ''].join(' ')

/**
 * An engine for a hook's catch taken as registered and asked directly. No test can make the engine
 * cut a hook, so a test that needs a cut one asks the catch itself, with a `next` it wrote, and the
 * catch works on this: the store, the three record files, the clock and what Dan is shown, each
 * held here and able to fail on request.
 */
export const engine = (store: Record<string, unknown> = {}, state: Record<string, unknown> = {}) => {
  const logs: string[] = []
  const files: Record<string, string> = {}
  const ctl: { readFails?: boolean; appendFails: string[]; getFails?: boolean; process?: { pid: number; started: string }; running: Record<number, string>; psFails?: PsFails } = { appendFails: [], running: {} }
  const run = (r: Partial<Run>) => ({ exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false, ...r })
  // The version each key is held at, counted as the world's store counts it.
  const versions: Record<string, number> = {}
  const ver = (key: string) => (store[key] === undefined ? 0 : (versions[key] ??= 1))
  const gets: string[] = []
  const put: (() => unknown)[] = []
  const later = async () => {
    for (const run of put.splice(0)) await run()
  }
  const $ = {
    env: { get: async (name: string) => (name === 'HOME' ? HOME : undefined) },
    clock: { now: async () => T0, after: (_ms: number, run: () => unknown) => void put.push(run) },
    session: { id: async () => 's1' },
    state: {
      get: async (ref?: { key?: string }) => ({ value: state[ref?.key ?? ''] ?? false }),
      set: async (ref: { key: string }, value: unknown) => {
        state[ref.key] = JSON.parse(JSON.stringify(value))
        return { isSet: true }
      },
    },
    ui: { log: async (text: string, to?: { to?: string }) => void (to?.to === 'debug' || logs.push(text)) },
    store: {
      get: async (key: string, asked?: { isVersioned?: true }) => {
        gets.push(key)
        if (ctl.getFails) throw new Error('the store could not be read')
        const value: unknown = store[key] === undefined ? undefined : JSON.parse(JSON.stringify(store[key]))
        return asked?.isVersioned ? { value, version: ver(key) } : value
      },
      // A write sent on a version lands only over that version, and answers whether it did.
      set: async (key: string, value: unknown, asked?: { ifVersion?: number }) => {
        const before = ver(key)
        if (asked?.ifVersion !== undefined && asked.ifVersion !== before) return { isSet: false, version: before }
        store[key] = JSON.parse(JSON.stringify(value))
        versions[key] = before + 1
        return asked?.ifVersion === undefined ? undefined : { isSet: true, version: before + 1 }
      },
      keys: async () => Object.keys(store),
      // A removal sent on a version lands only over that version, and answers whether it did.
      delete: async (key: string, asked?: { ifVersion?: number }) => {
        const before = ver(key)
        if (asked?.ifVersion !== undefined && asked.ifVersion !== before) return { isDeleted: false, version: before }
        delete store[key]
        delete versions[key]
        return asked?.ifVersion === undefined ? undefined : { isDeleted: true, version: 0 }
      },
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
        if (argv[0] === '/bin/sh' && argv[2] === PROCESS_SCRIPT) return run(processLook(argv, ctl.process ?? OWN_PROCESS, ctl.running, ctl.psFails))
        throw new Error(`unexpected run: ${argv.join(' ')}`)
      },
    },
  }
  const lines = (name: string) => (files[`${DIR}/${name}`] ?? '').split('\n').filter(Boolean).map(l => JSON.parse(l) as Record<string, unknown>)
  return { $, ctl, store, logs, files, gets, later, decisions: () => lines('decisions.jsonl'), events: () => lines('events.jsonl'), errors: () => lines('errors.jsonl') }
}

// ---- Checkouts, passes and the watcher ----
//
// What a feature that judges a change stands on: checkouts with a HEAD, git and gh as processes,
// mod-kit's readers of a command, and a store whose writes are versioned. Each is answered ahead of
// the world above, which is handed whatever is not asked of these.

/**
 * A checkout as the tests keep it. `gitdir` is set for a linked worktree, whose `.git` is a file. `commits` holds when each commit on its branch was made.
 * `rebasing` is the branch a rebase in progress is rebasing, on a checkout whose HEAD holds a commit: mod-kit answers that branch, with `issues` as its issues.
 * `reftable` is a checkout whose refs are kept in tables: its HEAD file holds a fixed stand-in whatever `head` says the checkout is on.
 * `made` is when git made a linked worktree, in milliseconds, MADE where a test gives none: one made again at the same path has another.
 */
export type Tree = { main: string; head: string; gitdir?: string; made?: number; defaultBranch: string | null; issues: number[]; ignored: string[]; status: string; remote: string | null; commits?: string[]; rebasing?: string; reftable?: true; onMain?: true; fromMain?: string[]; mergesOfMain?: string[] }

/** When git made a linked worktree a test gives no time for. */
export const MADE = 1_797_000_000_000

/** What the HEAD file of a reftable checkout holds, on any branch. */
export const STAND_IN = 'ref: refs/heads/.invalid\n'

export const APP = '/w/app'
/**
 * A run with the refusal at the first change switched off, for a test of what the guard writes down
 * about a change that ran with no pass: with the refusal on, that change never runs.
 */
export const REFUSAL_OFF: Init = { env: { CLAUDE_BIGGER_IS_BETTER_OFF: '1' } }
/** A checkout of an invented app on a branch naming issue 12. */
export const onBranch = (branch: string, issues: number[] = [], over: Partial<Tree> = {}): Tree => ({
  main: APP,
  head: `ref: refs/heads/${branch}\n`,
  defaultBranch: 'main',
  issues,
  ignored: [],
  status: '',
  remote: 'git@github.com:sam/app.git',
  ...over,
})

type Asked = { command?: string; path?: string; words?: string[]; root?: string | null; remote?: string | null; link?: string; spelling?: string; assignments?: boolean }

// mod-kit's own readings the world gives where a test sets none. The line a guard asks about before
// taking the reader's word that a command sets no value, the merge helper's file, read as a run of
// it wherever it is the program, and a command made only of assignments.
const KNOWN_SETS = 'A=1; B=2 env true'
const HELPER_RUN = /(?:^|\/)merge-when-ready\.sh$/
const RUNS_HELPER = { sub: 'pr', act: 'merge', flags: [], positionals: [], unreadable: false }
const setsOnly = (words: readonly string[]): boolean => words.length > 0 && words.every(w => /^[A-Za-z_][A-Za-z0-9_]*\+?=/.test(w))

/** A program that never returns: its words, the limit it was started with, and from and to on the test clock. */
export type Hung = { argv: string[]; from: number; limit: number; to?: number }

export const treeWorld = ($: unknown, on: On, init: Init = {}) => {
  const trees: Record<string, Tree> = {}
  const versions: Record<string, number> = {}
  const tctl: {
    session?: string
    kitFails: string[]
    unreadable: string[]
    unplaced?: string[]
    writes: Record<string, unknown>
    pipeline: Record<string, unknown>
    setsLeftOut?: boolean
    helper: Record<string, unknown>
    prs: Record<string, Record<string, unknown> | string>
    gitFails?: boolean
    headFails: string[]
    race?: { key: string; value: unknown }
    denied?: string
    writesLeft?: number
    writeFailsAt?: number
    deleteFails?: boolean
    raceAtDelete?: { key: string; value: unknown; always?: true }
    raceAtRead?: { key: string; value: unknown; skip?: number; landsAt?: string }
    noVersions?: boolean
    readFailsAt?: number
    readsLeft?: number
    plainUnread?: string[]
    over?: { value: unknown }
    faultsOn?: string
    designs?: Record<string, Run>
    designRan?: string[][]
    place?: 'away'
    asleep?: boolean
    scopeFails?: boolean
    awayFails?: boolean
    notes: Record<string, unknown>[]
    verdicts: Record<string, string>
    lost?: string
    lists: Record<string, Record<string, unknown>[] | string>
    listExit?: number
    closers?: Record<string, Record<string, unknown>[] | string>
    mergedHeads?: (string | { branch: string; at: number })[] | string
    openHeads?: string[]
    mergedAnswer?: string
    mergedFailsAfter?: number
    remotesFail?: boolean
    remoteUrlFails?: boolean
    notKnown?: string[]
    readerMarksNone?: boolean
    statusFails?: string
    statusCut?: boolean
    statusOutOfTime?: boolean
    hangs?: (argv: readonly string[]) => boolean
    takes?: (argv: readonly string[]) => number
    pairings?: string
    pairingsFails?: string
    outside?: string[]
    gone?: string[]
    existsFails?: string[]
    statFails?: string[]
    notOnPath?: string[]
    bashFinds?: Record<string, string>
    statusFailsIn?: string[]
    worktreesFail?: boolean
    revListOutOfTime?: boolean
    changedAt?: Record<string, number>
    mergesLand?: boolean
    goneOnMerge?: string[]
    prsHere?: Record<string, string>
    prsOnMerge?: Record<string, Record<string, unknown> | string>
    aheadOf?: Record<string, (string | { branch: string; tip: number | string })[] | string>
    heads?: Record<string, string[]>
    contained?: Record<string, string[]>
    reflogFirst?: Record<string, number | null | string>
    sshHosts?: Record<string, string | null>
    projects?: string
    standing?: string
  } = { kitFails: [], unreadable: [], writes: {}, pipeline: {}, helper: {}, prs: {}, headFails: [], notes: [], verdicts: {}, lists: {} }
  const isGone = (path: string) => (tctl.gone ?? []).some(g => path === g || path.startsWith(`${g}/`))
  const merged = (command: string): string | undefined => {
    const named = /\bgh pr merge ([0-9]+)\b/.exec(command)?.[1]
    if (named !== undefined || !/\bgh pr merge\b/.test(command)) return named
    const ran = tctl.pipeline[command] as { words?: string[]; folder?: string }[] | undefined
    return tctl.prsHere?.[ran?.find(c => c.words?.[0] === 'gh')?.folder ?? '/w/app']
  }
  const pairingReads: string[] = []
  const drawn: Record<string, unknown>[] = []
  const reached: string[] = []
  const counts = { branch: 0, head: 0, headPlace: 0, ignore: 0, status: 0, revList: 0, gh: [] as string[][], storeGets: 0, atVersion: 0, found: [] as string[], byPath: [] as string[] }
  const limits: { argv: string[]; timeoutMs: number | undefined }[] = []
  const hung: Hung[] = []
  const reads = { asked: [] as string[], status: [] as string[][], branch: [] as string[] }
  const askedAnswer = (command: string) => {
    const program = (/^'((?:[^']|'\\'')*)'/.exec(command.split('\n')[1] ?? '')?.[1] ?? '').replace(/'\\''/g, "'")
    reads.asked.push(program)
    const run = (script: string) => ({ what: 'a program the write reader does not know', script, tool: true, unknown: true, args: [{ word: PATH_HANDED, path: PATH_HANDED }] })
    return { files: [], changes: [], unnamed: [], runs: [...(tctl.readerMarksNone ? [] : [run(ASKS)]), ...((tctl.notKnown ?? []).includes(program) ? [run(program)] : [])] }
  }
  const asZ = (status: string) =>
    status.includes('\0')
      ? status
      : status
          .split('\n')
          .filter(l => l.length > 3)
          .map(l => {
            const bare = (p: string) => (p.startsWith('"') && p.endsWith('"') ? p.slice(1, -1) : p)
            const [from, to] = l.slice(3).split(' -> ')
            return to === undefined ? `${l.slice(0, 3)}${bare(from as string)}\0` : `${l.slice(0, 3)}${bare(to)}\0${bare(from as string)}\0`
          })
          .join('')
  let store: Record<string, unknown> = {}
  let ctl: W['ctl'] | undefined
  const rootOf = (path: string) =>
    Object.keys(trees)
      .filter(r => path === r || path.startsWith(`${r}/`))
      .sort((a, b) => b.length - a.length)[0]
  const ver = (key: string) => (store[key] === undefined ? 0 : (versions[key] ??= 1))
  const copy = (v: unknown) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v)))
  const ok = (stdout: string): Run => ({ exitCode: 0, stdout, stderr: '' })
  const answer = (r: Run) => ({ value: { ...r, isStdoutTruncated: false, isStderrTruncated: false } }) as never

  const isOutside = (path: string) => (tctl.outside ?? []).some(o => path === o || path.startsWith(`${o}/`))
  on('fs.exists', ($, e) =>
    (tctl.existsFails?.includes(e.path)
      ? { deny: `EIO: i/o error, stat '${e.path}'` }
      : { value: !isGone(e.path) && (e.path === '/' || e.path === HOME || rootOf(e.path) !== undefined || isOutside(e.path) || (e.path === PROJECTS && tctl.projects !== undefined) || (e.path === STANDING && tctl.standing !== undefined)) }) as never,
  )
  on('fs.stat', ($, e) => {
    if (tctl.statFails?.includes(e.path)) return { deny: `EACCES: permission denied, stat '${e.path}'` } as never
    for (const t of Object.values(trees)) if (t.gitdir !== undefined && e.path === `${t.gitdir}/commondir`) return { value: { kind: 'file', size: 6, mtimeMs: t.made ?? MADE, isLink: false } } as never
    const changed = tctl.changedAt?.[e.path]
    if (changed !== undefined) return { value: { kind: 'file', size: 6, mtimeMs: changed, isLink: false } } as never
    return { deny: `ENOENT: no such file or directory, stat '${e.path}'` } as never
  })
  on('fs.read', ($, e) => {
    if (e.path === STANDING && tctl.standing !== undefined) return { value: tctl.standing } as never
    if (e.path === PROJECTS && tctl.projects !== undefined) return { value: tctl.projects } as never
    if (e.path.endsWith('/pairings.json')) {
      pairingReads.push(e.path)
      return (tctl.pairingsFails !== undefined ? { deny: tctl.pairingsFails } : { value: tctl.pairings ?? '{"v":1,"pairings":[]}' }) as never
    }
    counts.head += 1
    if (tctl.headFails.includes(e.path)) return { deny: `EACCES: permission denied, open '${e.path}'` } as never
    for (const [root, t] of Object.entries(trees)) {
      const held = t.reftable === true ? STAND_IN : t.head
      if (e.path === `${root}/.git/HEAD`) return t.gitdir === undefined ? ({ value: held } as never) : ({ deny: `ENOTDIR: not a directory, open '${e.path}'` } as never)
      if (t.gitdir !== undefined && e.path === `${t.gitdir}/HEAD`) return { value: held } as never
    }
    return { deny: `ENOENT: no such file or directory, open '${e.path}'` } as never
  })
  const faulted = (key: string) => tctl.faultsOn === undefined || key.startsWith(tctl.faultsOn)
  const storeGet = (e: { key: string; isVersioned?: true }) => {
    counts.storeGets += 1
    if (!e.isVersioned) return tctl.plainUnread?.includes(e.key) ? { deny: 'the store could not be read' } : undefined
    counts.atVersion += 1
    if (tctl.readFailsAt !== undefined && faulted(e.key)) {
      tctl.readFailsAt -= 1
      if (tctl.readFailsAt === 0) {
        tctl.readFailsAt = undefined
        return { deny: 'the store could not be read' }
      }
    }
    if (tctl.readsLeft !== undefined && faulted(e.key)) {
      if (tctl.readsLeft === 0) return { deny: 'the store could not be read' }
      tctl.readsLeft -= 1
    }
    if (tctl.raceAtRead !== undefined && tctl.raceAtRead.key === e.key && (tctl.raceAtRead.skip ?? 0) > 0) tctl.raceAtRead.skip = (tctl.raceAtRead.skip ?? 0) - 1
    else if (tctl.raceAtRead !== undefined && tctl.raceAtRead.key === e.key) {
      const landsAt = tctl.raceAtRead.landsAt ?? e.key
      const first = ver(landsAt)
      store[landsAt] = copy(tctl.raceAtRead.value)
      versions[landsAt] = first + 1
      tctl.raceAtRead = undefined
    }
    return tctl.noVersions ? { value: copy(store[e.key]) } : { value: copy(store[e.key]), version: ver(e.key) }
  }
  const storeSet = (e: { key: string; value?: unknown; ifVersion?: number }) => {
    if (e.ifVersion === undefined) return undefined
    counts.atVersion += 1
    if (tctl.writeFailsAt !== undefined && faulted(e.key)) {
      tctl.writeFailsAt -= 1
      if (tctl.writeFailsAt === 0) {
        tctl.writeFailsAt = undefined
        return { deny: 'the store could not be written' }
      }
    }
    if (tctl.writesLeft !== undefined && faulted(e.key)) {
      if (tctl.writesLeft === 0) return { deny: 'the store could not be written' }
      tctl.writesLeft -= 1
    }
    if (tctl.race !== undefined && tctl.race.key === e.key) {
      const first = ver(e.key)
      store[e.key] = copy(tctl.race.value)
      versions[e.key] = first + 1
      tctl.race = undefined
    }
    if (ver(e.key) !== e.ifVersion) return { value: { isSet: false, version: ver(e.key) } }
    if (tctl.lost !== undefined && e.key.startsWith(tctl.lost)) {
      versions[e.key] = ver(e.key) + 1
      return { value: { isSet: true, version: versions[e.key] } }
    }
    const before = ver(e.key)
    if (!ctl?.setLost) store[e.key] = copy(e.value)
    versions[e.key] = before + 1
    if (tctl.over !== undefined && faulted(e.key)) {
      store[e.key] = copy(tctl.over.value)
      versions[e.key] = before + 2
      tctl.over = undefined
    }
    return { value: { isSet: true, version: before + 1 } }
  }
  const storeDelete = (e: { key: string; ifVersion?: number }) => {
    if (e.ifVersion === undefined) return undefined
    counts.atVersion += 1
    if (tctl.deleteFails && faulted(e.key)) return { deny: 'the store could not remove the entry' }
    if (tctl.raceAtDelete !== undefined && tctl.raceAtDelete.key === e.key) {
      const first = ver(e.key)
      store[e.key] = copy(tctl.raceAtDelete.value)
      versions[e.key] = first + 1
      if (tctl.raceAtDelete.always !== true) tctl.raceAtDelete = undefined
    }
    if (ver(e.key) !== e.ifVersion) return { value: { isDeleted: false, version: ver(e.key) } }
    delete store[e.key]
    delete versions[e.key]
    return { value: { isDeleted: true, version: 0 } }
  }
  const programs: string[][] = []
  const runNow = (named: string[], cwd?: string, timeoutMs?: number) => {
    if (!['__modkit', '__scope', '__live'].includes(named[0] as string)) programs.push(named)
    if (cwd !== undefined && isGone(cwd)) return { deny: `ENOENT: no such file or directory, posix_spawn '${named[0]}'` } as never
    if (named[0] === 'git' || named[0] === 'gh' || named[0] === 'ssh') limits.push({ argv: named, timeoutMs })
    if (tctl.hangs?.(named) === true) {
      const limit = timeoutMs ?? 30_000
      const one: Hung = { argv: named, from: w.clock.now(), limit }
      hung.push(one)
      return w.clock.sleep(limit).then(() => {
        one.to = w.clock.now()
        return { deny: `$.process.run(${named[0]}) aborted: still running after ${limit}ms` }
      }) as never
    }
    if ((tctl.notOnPath ?? []).includes(named[0] as string)) return { deny: `ENOENT: no such file or directory, posix_spawn '${named[0]}'` } as never
    if (named[0] === '/bin/sh' && named[2] === FIND_SCRIPT) {
      counts.found.push(named[5] as string)
      const at = tctl.bashFinds?.[named[5] as string]
      return answer(at === undefined ? { exitCode: 1, stdout: '', stderr: '' } : ok(`${at}\n`))
    }
    const byPath = Object.entries(tctl.bashFinds ?? {}).find(([, at]) => at === named[0])?.[0]
    if (byPath !== undefined) counts.byPath.push(named[0] as string)
    const argv = byPath === undefined ? named : [byPath, ...named.slice(1)]
    if (argv[0] === '__modkit' && !['screen', 'typedAnswer'].includes(argv[1] as string)) {
      const what = argv[1] as string
      const input = JSON.parse(argv[2] as string) as Asked
      if (tctl.kitFails.includes(what)) return answer({ exitCode: 1, stdout: '', stderr: `mod-kit could not read it (${what})` })
      const words = input.words ?? []
      if (what === 'workingTree') return answer(ok(JSON.stringify(rootOf(input.path ?? '') ?? null)))
      if (what === 'branch') {
        counts.branch += 1
        reads.branch.push(input.path ?? '')
        const root = rootOf(input.path ?? '')
        const t = root === undefined ? undefined : trees[root]
        if (root === undefined || t === undefined) return answer(ok('null'))
        if ((tctl.unplaced ?? []).includes(root)) return answer(ok(JSON.stringify({ root, main: null, unreadable: 'git could not list its worktrees: fatal: unable to read the worktree list' })))
        if (tctl.unreadable.includes(root)) return answer(ok(JSON.stringify({ root, main: t.main, unreadable: 'git could not read the branch' })))
        const branch = /^ref: refs\/heads\/(.+)\n$/.exec(t.head)?.[1] ?? t.rebasing
        if (branch === undefined) return answer(ok(JSON.stringify({ root, main: t.main, unreadable: 'a detached head names no branch', isDetached: true })))
        return answer(ok(JSON.stringify({ root, main: t.main, branch, defaultBranch: t.defaultBranch, isDefault: branch === (t.defaultBranch ?? 'main'), issues: t.issues })))
      }
      if (what === 'writes' && (input.command ?? '').startsWith(`${ASKS} `) && tctl.writes[input.command ?? ''] === undefined) return answer(ok(JSON.stringify(askedAnswer(input.command ?? ''))))
      if (what === 'writes') return answer(ok(JSON.stringify(tctl.writes[input.command ?? ''] ?? { files: [], changes: [], unnamed: [] })))
      if (what === 'pipeline') {
        const command = input.command ?? ''
        const sets = input.assignments === true && tctl.setsLeftOut !== true
        const read = (tctl.pipeline[command] ?? (command === KNOWN_SETS ? [{ words: ['A=1'] }, { words: ['true'], env: ['B=2'], behind: ['env'] }] : [{ words: command.split(' ') }])) as { words?: string[] }[]
        return answer(ok(JSON.stringify(sets ? read : read.filter(c => !setsOnly(c.words ?? [])))))
      }
      if (what === 'git') {
        if (words[0] !== 'git') return answer(ok('null'))
        const at = words[1] === '-C' ? 3 : 1
        return answer(ok(JSON.stringify({ sub: words[at], args: words.slice(at + 1), dir: words[1] === '-C' ? words[2] : undefined })))
      }
      if (what === 'gh') {
        if (words[0] !== 'gh') return answer(ok('null'))
        if (words[1] === 'api') {
          const row = API_MERGE_FIXTURES.find(f => f.words.join('\n') === words.join('\n'))
          return row === undefined ? answer({ exitCode: 1, stdout: '', stderr: `no reading of ${words.join(' ')} is in mod-kit's api-merge-fixtures.ts` }) : answer(ok(JSON.stringify(row.gh)))
        }
        const repoAt = words.findIndex(w => w === '--repo' || w === '-R' || w.startsWith('--repo='))
        const joined = repoAt !== -1 && (words[repoAt] as string).includes('=')
        const named = repoAt === -1 ? undefined : joined ? (words[repoAt] as string).slice('--repo='.length) : words[repoAt + 1]
        const plain = words.filter((_, i) => repoAt === -1 || (i !== repoAt && (joined || i !== repoAt + 1)))
        return answer(ok(JSON.stringify({ sub: plain[1], act: plain[2], flags: [], positionals: plain.slice(3).filter(w => !w.startsWith('-')), ...(named === undefined ? {} : { named }), unreadable: false })))
      }
      if (what === 'blocked') {
        drawn.push(input as Record<string, unknown>)
        return answer(ok('null'))
      }
      if (what === 'mergeHelper') return answer(ok(JSON.stringify(tctl.helper[words.join(' ')] ?? (words.length === 1 && HELPER_RUN.test(words[0] as string) ? RUNS_HELPER : null))))
      if (what === 'repo') return answer(ok(JSON.stringify({ github: /github\.com[:/](.+?)(\.git)?$/.exec(input.remote ?? '')?.[1] ?? null, name: 'app' })))
      if (what === 'ghRepo') {
        const parts = (input.spelling ?? '').split('/').filter(Boolean)
        const named = parts[0]?.toLowerCase() === 'github.com' ? parts.slice(1) : parts
        return answer(ok(JSON.stringify(named.length === 2 ? named.join('/').toLowerCase() : null)))
      }
      if (what === 'linkRepo') {
        const [scheme, , host, owner, name] = (input.link ?? '').split('/')
        return answer(ok(JSON.stringify(scheme === 'https:' && host === 'github.com' && owner && name ? `${owner}/${name}` : null)))
      }
      return answer({ exitCode: 1, stdout: '', stderr: `mod-kit's ${what} is not stood in by these tests` })
    }
    if (argv[0] === 'git') {
      if (tctl.gitFails) return answer({ exitCode: 128, stdout: '', stderr: 'fatal: not a git repository' })
      const dir = argv[argv.indexOf('-C') + 1] as string
      const t = trees[rootOf(dir) ?? '']
      if (t === undefined) return answer({ exitCode: 128, stdout: '', stderr: 'fatal: not a git repository' })
      if (argv.includes('rev-parse') && argv[argv.length - 2] === '--git-path' && argv[argv.length - 1] === 'HEAD') {
        counts.headPlace += 1
        return answer(ok(`${t.gitdir === undefined ? '.git' : t.gitdir}/HEAD\n`))
      }
      if (argv.includes('check-ignore')) {
        counts.ignore += 1
        const path = argv[argv.length - 1] as string
        return answer({ exitCode: t.ignored.some(i => path.includes(i)) ? 0 : 1, stdout: '', stderr: '' })
      }
      if (argv.includes('status') && argv.includes('-z')) {
        counts.status += 1
        reads.status.push(argv)
        if (tctl.statusOutOfTime === true) throw new Error('$.process.run(git) aborted: still running after 10000ms')
        if (tctl.statusFails !== undefined) return answer({ exitCode: 128, stdout: '', stderr: tctl.statusFails })
        if ((tctl.statusFailsIn ?? []).includes(rootOf(dir) ?? '')) return answer({ exitCode: 128, stdout: '', stderr: 'fatal: index file corrupt' })
        return { value: { ...ok(asZ(t.status)), isStdoutTruncated: tctl.statusCut === true, isStderrTruncated: false } } as never
      }
      if (argv.includes('get-url') && tctl.remoteUrlFails) return answer({ exitCode: 128, stdout: '', stderr: 'fatal: unable to read the config file' })
      if (argv.includes('get-url')) return t.remote === null ? answer({ exitCode: 2, stdout: '', stderr: "error: No such remote 'origin'" }) : answer(ok(`${t.remote}\n`))
      if (argv[argv.length - 1] === 'remote') return tctl.remotesFail ? answer({ exitCode: 128, stdout: '', stderr: 'fatal: unable to read the config file' }) : answer(ok(t.remote === null ? '' : 'origin\n'))
      const beside = Object.entries(trees).filter(([, o]) => o.main === t.main)
      if (argv.includes('worktree') && argv.includes('list')) {
        if (tctl.worktreesFail) return answer({ exitCode: 128, stdout: '', stderr: 'fatal: unable to read the worktree list' })
        return answer(ok(beside.map(([root, o]) => `worktree ${root}\nHEAD 0000000000000000000000000000000000000000\n${o.head.startsWith('ref: ') ? `branch ${o.head.slice(5).trim()}` : 'detached'}\n`).join('\n')))
      }
      if (argv.includes('rev-list')) {
        counts.revList += 1
        if (tctl.revListOutOfTime === true) throw new Error('$.process.run(git) aborted: still running after 10000ms')
        const ref = argv[argv.indexOf('--') - 1] as string
        const since = Date.parse((argv.find(a => a.startsWith('--since=')) ?? '').slice('--since='.length))
        const on = beside.find(([, o]) => o.head.trim() === `ref: ${ref}`)
        if (on === undefined || Number.isNaN(since)) return answer({ exitCode: 128, stdout: '', stderr: `fatal: bad revision '${ref}'` })
        const { commits = [], fromMain = [], mergesOfMain = [], onMain } = on[1]
        const without = argv.find(a => a.startsWith('^'))
        if (without !== undefined && without !== `^refs/remotes/origin/${on[1].defaultBranch}`) return answer({ exitCode: 128, stdout: '', stderr: `fatal: bad revision '${without}'` })
        const apart = without !== undefined
        const held = [...(apart && onMain ? [] : commits), ...(apart ? [] : fromMain), ...(argv.includes('--no-merges') ? [] : mergesOfMain)]
        return answer(ok(held.some(at => Date.parse(at) >= since) ? '1111111111111111111111111111111111111111\n' : ''))
      }
      if (argv.includes('for-each-ref')) {
        const listed = tctl.aheadOf?.[t.main] ?? []
        if (typeof listed === 'string') return answer({ exitCode: 128, stdout: '', stderr: listed })
        const format = (argv.find(a => a.startsWith('--format=')) ?? '').slice('--format='.length)
        const line = (b: string | { branch: string; tip: number | string }) => {
          const { branch, tip } = typeof b === 'string' ? { branch: b, tip: T0 } : b
          const seconds = typeof tip === 'number' ? String(Math.floor(tip / 1000)) : tip
          return `${format.replace('%(committerdate:unix)', seconds).replace('%(refname:short)', branch)}\n`
        }
        return answer(ok(listed.map(line).join('')))
      }
      if (argv.includes('merge-base')) {
        const [ref, head] = argv.slice(-2) as [string, string]
        const within = tctl.contained?.[head]
        if (!argv.includes('--is-ancestor') || within === undefined || !beside.some(([, o]) => o.head.trim() === `ref: ${ref}`)) return answer({ exitCode: 128, stdout: '', stderr: `fatal: Not a valid commit name ${within === undefined ? head : ref}` })
        return answer({ exitCode: within.includes(ref.replace('refs/heads/', '')) ? 0 : 1, stdout: '', stderr: '' })
      }
      if (argv.includes('show-ref')) {
        const ahead = tctl.aheadOf?.[t.main]
        const heads = tctl.heads?.[t.main] ?? (Array.isArray(ahead) ? ahead.map(b => (typeof b === 'string' ? b : b.branch)) : [])
        return answer({ exitCode: heads.includes((argv[argv.length - 1] as string).replace('refs/heads/', '')) ? 0 : 1, stdout: '', stderr: '' })
      }
      if (argv.includes('reflog')) {
        const branch = (argv[argv.length - 1] as string).replace('refs/heads/', '')
        const ahead = tctl.aheadOf?.[t.main]
        const row = Array.isArray(ahead) ? ahead.find(b => (typeof b === 'string' ? b : b.branch) === branch) : undefined
        const tip = row !== undefined && typeof row !== 'string' && typeof row.tip === 'number' ? row.tip : T0
        const first = tctl.reflogFirst?.[branch]
        if (typeof first === 'string') return answer({ exitCode: 128, stdout: '', stderr: first })
        if (first === null) return answer(ok(''))
        if (argv.includes('--format=%gd %gs')) {
          const on = beside.find(([, o]) => o.head.trim() === `ref: refs/heads/${branch}`)?.[1]
          const moves = [...(on?.commits ?? []).map(at => [at, 'commit: work']), ...(on?.fromMain ?? []).map(at => [at, 'merge origin/main: Fast-forward'])] as [string, string][]
          return answer(ok([...moves.map(([at, did]) => `${branch}@{${Math.floor(Date.parse(at) / 1000)}} ${did}\n`), `${branch}@{${Math.floor(T0 / 1000)}} branch: Created from main\n`].join('')))
        }
        const entry = (at: number) => `${branch}@{${Math.floor(at / 1000)}}\n`
        return answer(ok(first === undefined ? entry(tip) : first < tip ? `${entry(tip)}${entry(first)}` : entry(first)))
      }
      throw new Error(`unexpected git: ${argv.join(' ')}`)
    }
    if (argv[0] === 'ssh' && argv[1] === '-G') {
      const host = argv[argv.length - 1] as string
      const told = tctl.sshHosts?.[host]
      if (told === null) return answer({ exitCode: 255, stdout: '', stderr: '~/.ssh/config: terminating, 1 bad configuration options' })
      return answer(ok(`host ${host}\nuser sam\n${told === '' ? '' : `hostname ${told ?? host}\n`}port 22\n`))
    }
    if (argv[0] === '__scope') {
      if (tctl.scopeFails) return answer({ exitCode: 1, stdout: '', stderr: 'scope modes could not answer' })
      if (argv[1] === 'isAsleep') return answer(ok(JSON.stringify(tctl.asleep === true)))
      if (argv[1] === 'isAway' && tctl.awayFails) return answer({ exitCode: 1, stdout: '', stderr: 'scope modes could not say whether Dan is away' })
      if (argv[1] === 'isAway') return answer(ok(JSON.stringify(tctl.place === 'away' || tctl.asleep === true)))
      if (argv[1] === 'sleepNote') {
        if (tctl.asleep === true) tctl.notes.push(JSON.parse(argv[2] as string) as Record<string, unknown>)
        return answer(ok(JSON.stringify({ isNoted: tctl.asleep === true })))
      }
    }
    if (argv[0] === '__live') {
      const q = JSON.parse(argv[2] as string) as { repo?: string; pr?: number }
      const state = tctl.verdicts[`${q.repo}#${q.pr}`]
      return answer(ok(JSON.stringify(state === undefined ? null : { state, at: T0 })))
    }
    if (argv[0] === 'gh' && argv[1] === 'pr' && argv[2] === 'list') {
      counts.gh.push(argv)
      const head = argv.indexOf('--head')
      const listed = tctl.lists[head === -1 ? '*' : (argv[head + 1] as string)] ?? []
      return typeof listed === 'string' ? answer({ exitCode: tctl.listExit ?? 1, stdout: '', stderr: listed }) : answer(ok(JSON.stringify(listed)))
    }
    if (argv[0] === 'gh' && argv[1] === 'api' && argv[2] === 'graphql' && argv.some(a => a.includes('headRefName'))) {
      counts.gh.push(argv)
      const merged = tctl.mergedHeads ?? []
      const before = counts.gh.filter(a => a[2] === 'graphql' && a.some(x => x.includes('headRefName'))).length - 1
      if (typeof merged === 'string' || (tctl.mergedFailsAfter !== undefined && before >= tctl.mergedFailsAfter)) return answer({ exitCode: 1, stdout: '', stderr: typeof merged === 'string' ? merged : 'gh: HTTP 502' })
      if (tctl.mergedAnswer !== undefined) return answer(ok(tctl.mergedAnswer))
      const openList = tctl.lists['*']
      const open = [...(tctl.openHeads ?? []), ...(Array.isArray(openList) ? openList.map(row => row.headRefName) : [])]
      const named = argv.flatMap((a, i) => {
        const field = argv[i - 1] === '-f' ? /^b(\d+)=(.*)$/s.exec(a) : null
        if (field === null) return []
        const branch = field[2] as string
        const held = merged.find(m => (typeof m === 'string' ? m : m.branch) === branch)
        const at = held === undefined || typeof held === 'string' ? T0 : held.at
        return [
          [`b${field[1]}`, { totalCount: held === undefined ? 0 : 1, nodes: held === undefined ? [] : [{ mergedAt: new Date(at).toISOString().replace('.000Z', 'Z') }] }] as const,
          [`o${field[1]}`, { totalCount: open.includes(branch) ? 1 : 0 }] as const,
        ]
      })
      return answer(ok(JSON.stringify({ data: { repository: Object.fromEntries(named) } })))
    }
    if (argv[0] === 'gh' && argv[1] === 'api' && argv[2] === 'graphql' && argv.some(a => a.includes('closedByPullRequestsReferences'))) {
      counts.gh.push(argv)
      const issue = (argv.find(a => a.startsWith('issue=')) ?? '').slice('issue='.length)
      const listed = tctl.closers?.[issue] ?? []
      if (typeof listed === 'string') return answer({ exitCode: 1, stdout: '', stderr: listed })
      return answer(ok(JSON.stringify({ data: { repository: { issue: { closedByPullRequestsReferences: { totalCount: listed.length, nodes: listed } } } } })))
    }
    if (argv[0] === 'gh') {
      counts.gh.push(argv)
      if (argv[1] === 'auth') return answer(ok(''))
      const json = argv.indexOf('--json')
      const named = argv.slice(3, json).filter((w, i, all) => !w.startsWith('-') && all[i - 1] !== '--repo')[0] ?? ''
      const key = named === '' && tctl.prsHere !== undefined ? tctl.prsHere[cwd ?? ''] : named
      const origin = /github\.com[:/](.+?)(\.git)?$/.exec(trees[rootOf(cwd ?? '') ?? '']?.remote ?? '')?.[1]
      const repo = argv.includes('--repo') ? argv[argv.indexOf('--repo') + 1] : origin
      const inRepo = repo === undefined ? undefined : `${repo.toLowerCase()}#${key}`
      const pr = key === undefined ? undefined : inRepo !== undefined && inRepo in tctl.prs ? tctl.prs[inRepo] : tctl.prs[key]
      if (pr === undefined || typeof pr === 'string') return answer({ exitCode: 1, stdout: '', stderr: pr ?? 'no pull requests found' })
      return answer(ok(JSON.stringify(pr)))
    }
    if (argv[0] === '/bin/sh' && argv[2] === HOW_FAR_SCRIPT) {
      tctl.designRan?.push(argv)
      return answer(tctl.designs?.[argv[5] as string] ?? { exitCode: 3, stdout: '', stderr: '' })
    }
    return undefined
  }
  const run = (named: string[], cwd?: string, timeoutMs?: number) => {
    const takes = tctl.takes?.(named) ?? 0
    return takes > 0 ? (w.clock.sleep(takes).then(() => runNow(named, cwd, timeoutMs)) as never) : runNow(named, cwd, timeoutMs)
  }
  const w = world($, on, init, {
    session: () => tctl.session,
    call: e => {
      reached.push(e.tool)
      if (tctl.denied !== undefined && e.tool !== 'AskUserQuestion') return { deny: tctl.denied }
      const command = e.tool === 'Bash' ? String((e as unknown as { command?: unknown }).command ?? '') : ''
      const merging = merged(command)
      const pr = merging === undefined ? undefined : tctl.prs[merging]
      if (tctl.mergesLand === true && merging !== undefined && pr !== undefined && typeof pr !== 'string' && !/--auto\b/.test(command)) tctl.prs[merging] = { ...pr, state: 'MERGED' }
      if (merging !== undefined && tctl.goneOnMerge !== undefined) tctl.gone = [...(tctl.gone ?? []), ...tctl.goneOnMerge]
      if (/\bgh pr merge\b/.test(command) && tctl.prsOnMerge !== undefined) Object.assign(tctl.prs, tctl.prsOnMerge)
      return undefined
    },
    storeGet,
    storeSet,
    storeDelete,
    run,
    versions,
  })
  store = w.store
  ctl = w.ctl
  const call = async ($t: T$, tool: string, input: object, extra: object = {}) => {
    const r = (await $t.tool.call({ tool, tool_use_id: 'c1', ...input, ...extra } as never)) as R
    await w.clock.settle()
    return r
  }
  const kept = (prefix: string) => Object.entries(w.store).filter(([k]) => k.startsWith(prefix)).map(([, v]) => v as Record<string, unknown>)
  return { ...w, trees, tctl, counts, reads, versions, call, kept, drawn, reached, pairingReads, limits, hung, programs }
}
export type TW = ReturnType<typeof treeWorld>

// ---- A night's keep or build bigger questions ----

/** A turn's end, with whatever the watcher does once it has returned settled. */
export const end = async ($: T$, w: TW) => {
  const r = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)) as { block?: string }
  await w.clock.settle()
  return r
}

/** A call of the batch tool, which words the keep or build bigger questions waiting as one. */
export const batched = async ($: T$, input: object, id = 'b1', extra: object = {}) => (await $.tool.call({ tool: 'mcp__bigger-is-better__batch', tool_use_id: id, ...input, ...extra } as never)) as R

type KeptBatch = { rows: Record<string, unknown>[]; question: { question: string; header: string; multiSelect: boolean; options: { label: string; description: string }[] } }
export const batchInFormat1 = (kept: unknown, question: string) => {
  const b = kept as KeptBatch
  const options = b.question.options.map(o => ({ label: o.label.replace('leave each as it stands', 'keep each as built'), description: o.description.replace(/^.*?You get: /, 'You get: ') }))
  return { ...b, v: 1, rows: b.rows.map(({ reached: _, ...r }) => r), question: { ...b.question, question, options } }
}

/** A night that built `n` jobs as asked, each with a bigger version kept: one released through the tools, the rest kept as that one was. */
export const night = async ($: T$, on: On, n: number) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  w.tctl.asleep = true
  const offered = await offer($, TWO, 'o1')
  if (offered.deny !== undefined) throw new Error(`the night's offer was refused: ${offered.deny}`)
  const released = (await $.tool.call({ tool: 'mcp__bigger-is-better__release', tool_use_id: 't1', offer: 'o1', path: `${APP}/src/report.ts` } as never)) as R
  if (released.deny !== undefined) throw new Error(`the night's release was refused: ${released.deny}`)
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: [new Date(T0).toISOString()] })
  w.tctl.asleep = false
  await end($, w)
  const first = w.store['owed:t1'] as { parts: { about: { what: string } } }
  const made = w.store['offer:o1'] as { offer: Record<string, unknown> }
  const file = `${w.dir}/decisions.jsonl`
  const line = w.decisions().find(l => l.kind === 'offered' && l.offer === 'o1')
  for (let k = 2; k <= n; k++) {
    w.appended[file] = `${w.appended[file] ?? ''}${JSON.stringify({ ...line, offer: `o${k}` })}\n`
    w.store[`offer:o${k}`] = { ...made, id: `o${k}`, offer: { ...made.offer, subject: `making report ${k} faster` } }
    w.store[`owed:t${k}`] = { ...first, id: `t${k}`, offer: `o${k}`, parts: { ...first.parts, about: { ...first.parts.about, what: `The bigger version of making report ${k} faster` } } }
  }
  return w
}
