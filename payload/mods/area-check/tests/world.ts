import { mock } from 'claude-code/testing'
import { reasonOf, standInCore } from './mod-kit/tests/core.ts'
import { pipeline, type Command } from './mod-kit/hooks/commands.ts'
import { ghArgs, mergeHelperArgs } from './mod-kit/hooks/gh.ts'
import { commandWrites, pipelineIn } from './mod-kit/hooks/writes.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { DEADLINE_MS, DECIDE_TOOL } from '../hooks/rules.ts'
import { READ_SCRIPT, ROTATE_SCRIPT } from '../hooks/prline.ts'
import { KEEP_SCRIPT, KEPT_NONE, LOOK_SCRIPT } from '../hooks/kept.ts'

// The world the area check's tests run in, shared by every test file: mod-kit, the session
// registry and scope modes standing in, and the commands the mod runs answered here.

// mod-kit and the session registry, standing in. A plugin in a test runs apart from this file, so
// each member asks the world through a process the world answers (`__modkit`, `__sessions`).
export const deps: { name: string; register: Register } = {
  name: 'deps',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const ask = async (what: string, input: unknown) => {
        const r = await built.process.run(['__modkit', what, JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return JSON.parse(r.stdout)
      }
      const nope = (m: string) => async () => { throw new Error(`mod-kit's ${m} is not stood in by these tests`) }
      return {
        ...built,
        modkit: {
          branch: async (input: unknown) => ask('branch', input),
          repo: async (input: unknown) => ask('repo', input),
          goal: async (input: unknown) => ask('goal', input),
          screen: async () => null, blocked: async (input: unknown) => ask('blocked', input), card: nope('card'), commands: nope('commands'), git: nope('git'), gh: async (input: unknown) => ask('gh', input),
          writes: async (input: unknown) => ask('writes', input), pipeline: async (input: unknown) => ask('pipeline', input), workingTree: nope('workingTree'), ghRepo: nope('ghRepo'), linkRepo: nope('linkRepo'),
          mergeHelper: async (command: unknown) => ask('mergeHelper', command), bandRow: nope('bandRow'), clearBandRow: nope('clearBandRow'), pane: nope('pane'), clearPane: nope('clearPane'),
          press: async () => ({ isAnswered: false }), clickable: async () => true, isDans: nope('isDans'), typedAnswer: async (input: unknown) => ask('typedAnswer', input),
          pythonText: nope('pythonText'), login: nope('login'), account: nope('account'), hold: nope('hold'), release: nope('release'),
        },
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
// Scope modes, standing in: asleep and away are the world's to set (`__scope`).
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
      return {
        ...built,
        scopeModes: {
          isAsleep: async () => ask('isAsleep'),
          sleepNote: async (note: unknown) => ask('sleepNote', note),
          hold: async (h: unknown) => ask('hold', h),
        },
      }
    })
  },
}
export const KIT = { plugins: [deps, scope] }

export const HOME = `${'/Users'}/dan`
export const DIR = `${HOME}/.claude-area-check`
export const LOG = `${DIR}/log.jsonl`
export const ERRORS = `${HOME}/.claude-area-check/errors.jsonl`
export const T0 = Date.UTC(2026, 9, 22, 15, 0, 0)
export const APP = '/w/app'
export const SHA = 'a1b2c3'

// 90 days of the app's default branch, newest first: big.ts grew fast; slack.ts barely.
export const NUMSTAT = ['\x1efix: stop the crash (#3)', '900\t100\tsrc/big.ts', '\x1eSmall change', '10\t2\tsrc/lib/slack.ts'].join('\n')
// The texts a run of tools/check-mods.sh reads (#3022), written out here as git is handed them, never
// taken from the code under test; tests/test-area-check-check-mods-read-only.sh holds the code's own
// list to the script.
export const NAMED_TEXTS = 'tools/check-mods.sh tools/lib/pinned-compiler.sh payload/hooks/lib/kept-output.sh payload/hooks/lib/load-average.sh payload/hooks/lib/whole-number.sh'
// And the texts a run of tools/check-mod-shared-parts.sh reads (#3082): the script and the python
// program it runs. tests/test-area-check-shared-parts-read-only.sh holds the code's own list to it.
export const SCAN_TEXTS = 'tools/check-mod-shared-parts.sh tools/lib/ts_source.py'
export const TRACKED = ['src/big.ts', 'src/lib/slack.ts', 'src/pay/stripe.ts', 'docs/x.md', 'README.md'].join('\n')
export const ENGINE_KEEPS = 4_194_304
export type Issue = { number: number; title: string; body: string; labels: { name: string }[] }
export const ISSUES: Issue[] = [
  { number: 41, title: 'Split the slack client', body: 'src/lib/slack.ts:10-80 does three jobs', labels: [{ name: 'tech-debt' }, { name: 'priority-p2' }] },
  { number: 42, title: 'An idea', body: 'stripe.ts could be faster', labels: [{ name: 'enhancement' }] },
]

export type Run = { exitCode: number; stdout: string; stderr: string }
// areaDir: the folder CLAUDE_AREA_CHECK_DIR names for the run (#2906), which the log is then kept in.
export type Init = { branch?: string; goal?: string; issues?: Issue[]; areaDir?: string }
export type Engine = Parameters<typeof standInCore>[0]
export const world = ($: unknown, on: On, init: Init = {}) => {
  const dir = init.areaDir ?? DIR
  const log = `${dir}/log.jsonl`
  const files: Record<string, string> = { [`${APP}/src/lib/slack.ts`]: 'x', [`${APP}/src/big.ts`]: 'x', [`${APP}/src/pay/stripe.ts`]: 'x', [`${APP}/docs/x.md`]: 'x' }
  const store: Record<string, unknown> = {}
  const ran: string[] = []
  const logs: string[] = []
  const appended: Record<string, string> = {}
  const passed: string[] = []
  const limits: [string, number][] = []
  const cards: Record<string, unknown>[] = []
  const asked: { question: string; options: { label: string }[] }[] = []
  const notes: Record<string, unknown>[] = []
  const holds: Record<string, unknown>[] = []
  const tools: string[] = []
  const toolDescriptions: Record<string, string> = {}
  const ctl: {
    answer?: string | 'afk'
    asleep?: boolean
    /** scope-modes' sleepNote throws, as it does when sleep_note refuses the note. */
    noteFails?: boolean
    away?: boolean
    issues: Issue[]
    gh: (env?: Record<string, string>) => Run | 'slow'
    // mod-kit's branch reader failing: for every ask, or with a number for that many asks and no
    // more, in `branchError`'s words where set (#4469). `branchSays` is what it answers where a
    // test needs a checkout it could not read.
    branchThrows?: boolean | number
    branchError?: string
    branchSays?: unknown
    logFails?: boolean
    pathsFails?: boolean
    refuse?: boolean
    slowLogOnce?: boolean
    logMs?: number
    historyFails?: string
    listMs?: number
    listFails?: string
    logsRunning: number
    logsPeak: number
    kept: Record<string, string>
    keepFails?: string
    lookFails?: string
    lookMs?: number
    unrelated: string[]
    isShallow?: boolean
    logLimits: (number | undefined)[]
    // mod-kit's shell reader failing (#2142), and the default branch's 90 days in place of NUMSTAT.
    writesThrows?: boolean
    // mod-kit's shell reader answering from a table of recorded answers, by command, in place of
    // this mod's copy of it (#3323: the reader as it stood on main before a change to it). A command
    // the table lacks fails to be read, so a test can never compare against no answer at all.
    writesAs?: Record<string, unknown>
    // mod-kit's pipeline reader failing, and the session's folder failing to be read (#2173): the one
    // inside the pull request check, the other before it, so the hook itself fails.
    pipelineThrows?: boolean
    cwdThrows?: boolean
    // mod-kit's readers as a copy loaded before #3093 gives them: no setting carried on a command or
    // on a run, nothing said of what a command is run behind, and a command that only sets a value
    // left out whatever is asked.
    oldReader?: boolean
    // The session's folder failing on its Nth ask only (#3126), and how many times it has been asked.
    cwdThrowsOn?: number
    cwdAsked: number
    numstat?: string
    sha: string
    goal: string | null
    // The log as the read finds it (#1510): missing, unreadable, or its lines beside those the mod wrote.
    log?: 'missing' | 'unreadable'
    // The engine cut the read of the log short (process.run's isStdoutTruncated).
    logTruncated?: boolean
    seeded: string[]
    // The rotated files (#2143), by their names in rotated/: <stamp>.decisions.jsonl and <stamp>.rotating.
    rotated: Record<string, string[]>
    // One of them the read cannot open, by its name.
    rotatedUnreadable?: string
    // The rotation failing, with these words on stderr.
    rotateFails?: string
    // The merge base each ref has with origin/main; a ref absent here cannot be read.
    bases: Record<string, string>
    // GitHub's answer to gh pr view, by its words after `gh pr view`.
    prView: (args: string[]) => Run
    unreadableFiles: string[]
    // The folders on the disk (#2321), which fs.exists finds and fs.stat calls `dir`; a path in
    // statFails exists but its stat is refused. `tracked` stands in for TRACKED, the default branch's files.
    folders: string[]
    statFails: string[]
    // A link on the disk and the path it leads to (#2407 lessons review): fs.stat answers what it leads
    // to, and with resolve its realPath there. A path in existsFails throws when asked whether it exists.
    links: Record<string, string>
    existsFails: string[]
    tracked?: string
    // The line counts git grep -c answers on the default branch, in place of big.ts's alone.
    lines?: string
    // The GitHub repository /w/app is a clone of, in place of dan/app (#3022), and what git exits
    // with when asked whether a named script's texts changed since the checkout left origin/main
    // (0 unchanged, 1 changed, anything else git failing). Asked only where `github` is set.
    // `namedDiff` answers for tools/check-mods.sh's texts and `scanDiff` for
    // tools/check-mod-shared-parts.sh's (#3082), so one script's change is seen not to hold the other.
    github?: string
    namedDiff?: number
    scanDiff?: number
    agents: Record<string, string>
    agentsFail?: string
  } = {
    cwdAsked: 0,
    agents: { a1: 'general-purpose' },
    folders: [APP, `${APP}/src`, `${APP}/src/lib`, `${APP}/src/pay`, `${APP}/docs`, `${APP}/lib`],
    statFails: [],
    links: {},
    existsFails: [],
    seeded: [],
    rotated: {},
    bases: { HEAD: 'mb123' },
    prView: () => ({ exitCode: 1, stdout: '', stderr: 'no pull requests found' }),
    unreadableFiles: [],
    issues: init.issues ?? ISSUES,
    gh: () => ({ exitCode: 0, stdout: JSON.stringify(ctl.issues), stderr: '' }),
    sha: SHA,
    logsRunning: 0,
    logsPeak: 0,
    kept: {},
    unrelated: [],
    logLimits: [],
    goal: init.goal ?? null,
  }
  const clock = mock.clock(on, { now: T0 })
  on('env.get', ($, e) => ({ value: e.name === 'HOME' ? HOME : e.name === 'CLAUDE_AREA_CHECK_DIR' ? init.areaDir : undefined }) as never)
  on('session.id', () => ({ value: 's1' }) as never)
  on('session.cwd', () => {
    ctl.cwdAsked += 1
    if (ctl.cwdThrows || ctl.cwdAsked === ctl.cwdThrowsOn) throw new Error('the session folder could not be read')
    return { value: APP } as never
  })
  on('session.repo', () => ({ value: { root: APP, remote: 'git@github.com:dan/app.git' } }) as never)
  on('agent.list', () => {
    if (ctl.agentsFail) return { deny: ctl.agentsFail } as never
    return { value: Object.entries(ctl.agents).map(([id, type]) => ({ id, type, description: 'a task', status: 'running' })) } as never
  })
  on('fs.exists', ($, e) => {
    if (ctl.existsFails.includes(e.path)) return { deny: `EACCES: permission denied, access '${e.path}'` } as never
    return { value: files[e.path] !== undefined || ctl.folders.includes(e.path) || ctl.statFails.includes(e.path) || ctl.links[e.path] !== undefined } as never
  })
  // What a path leads to, as $.fs.stat answers: `dir` or `file`, rejecting ENOENT for a missing path;
  // with resolve, realPath, where it lands, a link's target or the path itself.
  on('fs.stat', ($, e) => {
    const { path: asked, resolve } = e as unknown as { path: string; resolve?: boolean }
    const p = ctl.links[asked] ?? asked
    const isLink = ctl.links[asked] !== undefined
    const real = resolve ? { realPath: p } : {}
    if (ctl.statFails.includes(p)) return { deny: `EACCES: permission denied, stat '${p}'` } as never
    if (ctl.folders.includes(p)) return { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink, ...real } } as never
    if (files[p] !== undefined) return { value: { kind: 'file', size: 1, mtimeMs: 0, isLink, ...real } } as never
    return { deny: `ENOENT: no such file or directory, stat '${p}'` } as never
  })
  on('fs.read', ($, e) => {
    if (ctl.unreadableFiles.includes(e.path)) return { deny: `EACCES: permission denied, open '${e.path}'` } as never
    const t = files[e.path]
    if (t === undefined) return { deny: `ENOENT: no such file or directory, open '${e.path}'` } as never
    return { value: t } as never
  })
  // Claude Code refuses a store key over 256 characters on get, set and delete, and never on keys
  // (#2246, read from the 2.1.318 binary: `e.key.length>256` throws "the key is N characters, over
  // the 256 limit"), so the world refuses one too, or a key too long to keep passes every test here.
  const tooLong = (key: string) => (key.length > 256 ? ({ deny: `$.store: the key is ${key.length} characters, over the 256 limit` } as never) : undefined)
  on('store.get', ($, e) => tooLong(e.key) ?? ({ value: store[e.key] } as never))
  on('store.set', ($, e) => {
    const refused = tooLong(e.key)
    if (refused) return refused
    store[e.key] = e.value
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    logs.push(String((e as { text?: string }).text ?? ''))
    return { value: undefined } as never
  })
  on('store.keys', () => ({ value: Object.keys(store) }) as never)
  on('store.delete', ($, e) => {
    const refused = tooLong(e.key)
    if (refused) return refused
    delete store[e.key]
    return { value: undefined } as never
  })
  on('tool.register', ($, e) => {
    tools.push(e.name)
    toolDescriptions[e.name] = String((e as { description?: string }).description ?? '')
    return { value: { tool: `mcp__area-check__${e.name}` } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('prompt.submit', ($, e) => {
    delivered = e.context ?? []
    return { text: e.text } as never
  })
  // Core, standing in (mod-kit's tests/core.ts): the tool.check chain over every plugin decides
  // whether the call may run; beneath every plugin's hook a settings hook may refuse it.
  const core = standInCore($ as Engine, on, () => (ctl.refuse ? { decision: 'deny', reason: 'refused beneath' } : { decision: 'allow' }))
  on('tool.call', async ($, e) => {
    const c = await core(e)
    if ('refused' in c) return c.refused as never
    if (e.tool === 'AskUserQuestion') {
      const q = ((e as unknown as { questions: { question: string; options: { label: string }[] }[] }).questions ?? [])[0]
      if (q) asked.push(q)
      if (ctl.answer === 'afk') return { result: { questions: [q], answers: {}, afkTimeoutMs: 60_000 } } as never
      return { result: { questions: [q], answers: q && ctl.answer ? { [q.question]: ctl.answer } : {} } } as never
    }
    const x = e as { file_path?: string; command?: string }
    passed.push(`${e.tool} ${String(x.file_path ?? x.command ?? '')}`)
    return { result: 'done' } as never
  })
  const ok = (stdout: string): Run => ({ exitCode: 0, stdout, stderr: '' })
  on('process.run', async ($, e) => {
    const argv = e.argv.map(String)
    const stdin = e.init?.stdin ?? ''
    const env = e.init?.env
    const timeoutMs = e.init?.timeoutMs
    const answer = (r: Run) => {
      const bytes = r.stdout.length * 3 > ENGINE_KEEPS ? new TextEncoder().encode(r.stdout) : undefined
      const cut = bytes !== undefined && bytes.length > ENGINE_KEEPS
      const stdout = cut ? new TextDecoder().decode(bytes.slice(0, ENGINE_KEEPS)) : r.stdout
      return { value: { ...r, stdout, isStdoutTruncated: cut, isStderrTruncated: false } } as never
    }
    const line = argv.join(' ')
    if (argv[0] === '__modkit') {
      const input = JSON.parse(argv[2] as string)
      // mod-kit's command readers, standing in: their byte for byte copies, as is it live keeps.
      if (argv[1] === 'pipeline' && ctl.pipelineThrows) return answer({ exitCode: 1, stdout: '', stderr: 'the pipeline could not be read' })
      if (argv[1] === 'gh' || argv[1] === 'mergeHelper' || argv[1] === 'pipeline') {
        // The commands that only set a value, where asked for, as mod-kit's own handler gives them (#3093).
        const opts = input.assignments === true && !ctl.oldReader ? { assignments: true } : {}
        const piped = (): Command[] => {
          const cs: Command[] = input.cwd !== undefined ? pipelineIn(input.command, input.cwd, input.home ?? '', opts) : pipeline(input.command, opts)
          return ctl.oldReader ? cs.map(({ env: _env, behind: _behind, ...c }) => c) : cs
        }
        const read = argv[1] === 'gh' ? ghArgs(input.words) : argv[1] === 'mergeHelper' ? mergeHelperArgs(input as Command) : piped()
        return answer(ok(read === undefined ? 'null' : JSON.stringify(read)))
      }
      // What a Bash call writes (#2142), from the same copy of mod-kit's reader.
      if (argv[1] === 'writes') {
        if (ctl.writesThrows) return answer({ exitCode: 1, stdout: '', stderr: 'the command could not be read' })
        const recorded = ctl.writesAs?.[input.command]
        if (ctl.writesAs && recorded === undefined) return answer({ exitCode: 1, stdout: '', stderr: `no recorded answer for ${input.command}` })
        if (recorded !== undefined) return answer(ok(JSON.stringify(recorded)))
        const w = commandWrites(input.command, input.cwd, input.home ?? '')
        return answer(ok(JSON.stringify(ctl.oldReader && w.runs ? { ...w, runs: w.runs.map(({ env: _env, ...r }) => r) } : w)))
      }
      if (argv[1] === 'branch') {
        if (ctl.branchThrows) {
          if (typeof ctl.branchThrows === 'number') ctl.branchThrows -= 1
          return answer({ exitCode: 1, stdout: '', stderr: ctl.branchError ?? 'git could not be asked' })
        }
        if (ctl.branchSays !== undefined) return answer(ok(JSON.stringify(ctl.branchSays)))
        if (input.path !== APP && !String(input.path).startsWith(APP + '/')) return answer(ok('null'))
        const branch = init.branch ?? '12-feature'
        const issues = [...branch.matchAll(/(?:^|[/_.-])(\d+)(?=$|[/_.-])/g)].map(m => Number(m[1]))
        return answer(ok(JSON.stringify({ root: APP, main: APP, branch, defaultBranch: 'main', isDefault: false, issues })))
      }
      if (argv[1] === 'repo') return answer(ok(JSON.stringify({ github: String(input.remote).includes('github.com') ? (ctl.github ?? 'dan/app') : null, name: 'app' })))
      if (argv[1] === 'blocked') {
        cards.push(input)
        return answer(ok('null'))
      }
      if (argv[1] === 'typedAnswer') return answer(ok(JSON.stringify(`Dan typed "${input.typed}" instead of choosing, so nothing is recorded.`)))
      if (argv[1] === 'goal') return answer(ok(JSON.stringify(ctl.goal ? { state: 'set', condition: ctl.goal } : { state: 'none' })))
    }
    if (argv[0] === '__scope') {
      const input = JSON.parse(argv[2] as string)
      if (argv[1] === 'isAsleep') return answer(ok(JSON.stringify(!!ctl.asleep)))
      if (argv[1] === 'sleepNote') {
        if (!ctl.asleep) return answer(ok(JSON.stringify({ isNoted: false })))
        if (ctl.noteFails) return answer({ exitCode: 1, stdout: '', stderr: 'sleep_note: not written: a question about an issue is asked before bed, so it was not written' })
        notes.push(input)
        return answer(ok(JSON.stringify({ isNoted: true })))
      }
      if (argv[1] === 'hold') {
        holds.push(input)
        if (!ctl.away) return answer(ok(JSON.stringify({ isHeld: false })))
        return answer(ok(JSON.stringify({ isHeld: true, card: { guard: 'Away', reason: `Held for when you are back: ${input.label}.`, safeWay: 'later' }, deny: `Held: Dan is away, so "${input.label}" waits.` })))
      }
    }
    if (argv[0] === '__sessions') return answer(ok(JSON.stringify({ open: [{ sessionId: 's1', transcriptPath: '/t/s1.jsonl' }], closed: [], unreadable: [], selfId: 's1' })))
    ran.push(line)
    if (typeof timeoutMs === 'number') limits.push([line, timeoutMs])
    // The read of one branch's decisions (#2143): the decision files, any .rotating file, then the
    // log, filtered as READ_SCRIPT's awk filters them (the repo suite proves the real script).
    if (argv[0] === '/bin/sh' && argv[2] === READ_SCRIPT && argv[4] === dir) {
      const [repo, branch, m1, m2] = [argv[5] as string, argv[6] as string, argv[7] as string, argv[8] as string]
      const names = Object.keys(ctl.rotated)
      const rotated = [...names.filter(n => n.endsWith('.decisions.jsonl')).sort(), ...names.filter(n => n.endsWith('.rotating')).sort()]
      if (ctl.log === 'missing' && !rotated.length) return answer({ exitCode: 2, stdout: '', stderr: `${dir}/log.jsonl: No such file or directory` })
      if (ctl.rotatedUnreadable) return answer({ exitCode: 2, stdout: '', stderr: `${dir}/rotated/${ctl.rotatedUnreadable}: Permission denied` })
      if (ctl.log === 'unreadable') return answer({ exitCode: 2, stdout: '', stderr: `${log}: Permission denied` })
      const lines = [...rotated.flatMap(n => ctl.rotated[n] as string[]), ...(ctl.log === 'missing' ? [] : [...(appended[log] ?? '').split('\n'), ...ctl.seeded])]
      const out: string[] = []
      let n = 0
      for (const l of lines) {
        if (!l || !(l.includes(m1) || l.includes(m2))) continue
        if (!l.endsWith('}')) {
          out.push(`cut ${l}`)
          continue
        }
        if (!l.toLowerCase().includes(repo)) continue
        n++
        if (branch !== '' && l.includes(branch)) out.push(`line ${l}`)
      }
      const text = [...out, `repo ${n}`].join('\n') + '\n'
      if (ctl.logTruncated) return { value: { exitCode: 0, stdout: text.slice(0, 100), stderr: '', isStdoutTruncated: true, isStderrTruncated: false } } as never
      return answer(ok(text))
    }
    // The rotation at session start (#2143): the log moved whole into rotated/<stamp>.rotating once
    // over argv[6] bytes. Settling is not faked; tests/test-area-check-log-rotation.sh proves it.
    if (argv[0] === '/bin/sh' && argv[2] === ROTATE_SCRIPT && argv[4] === dir) {
      if (ctl.rotateFails) return answer({ exitCode: 1, stdout: '', stderr: ctl.rotateFails })
      const lines = [...(appended[log] ?? '').split('\n').filter(Boolean), ...ctl.seeded]
      const utf8 = new TextEncoder()
      const bytes = lines.reduce((s, l) => s + utf8.encode(l).length + 1, 0)
      if (bytes > Number(argv[6])) {
        ctl.rotated[`${argv[5]}.rotating`] = lines
        appended[log] = ''
        ctl.seeded.splice(0)
      }
      return answer(ok(''))
    }
    if (argv[0] === '/bin/sh' && argv[2] === LOOK_SCRIPT) {
      if (ctl.lookMs !== undefined) {
        const ms = Math.min(ctl.lookMs, timeoutMs ?? Infinity)
        await clock.sleep(ms)
        if (ms < ctl.lookMs) return { deny: `sh was still running after ${ms} ms` } as never
      }
      if (ctl.lookFails) return answer({ exitCode: 1, stdout: '', stderr: ctl.lookFails })
      const text = ctl.kept[argv[4] as string]
      return answer(text === undefined ? { exitCode: KEPT_NONE, stdout: '', stderr: '' } : ok(text))
    }
    if (argv[0] === '/bin/sh' && argv[2] === KEEP_SCRIPT) {
      if (ctl.keepFails) return answer({ exitCode: 1, stdout: '', stderr: ctl.keepFails })
      if (new TextEncoder().encode(stdin).length !== Number(argv[6])) return answer({ exitCode: 1, stdout: '', stderr: 'the bytes that arrived are not the bytes it was told of' })
      ctl.kept[`${argv[4]}/${argv[5]}`] = stdin
      return answer(ok(''))
    }
    if (argv[0] === '/bin/sh') {
      if (ctl.logFails && argv[argv.length - 1] === log) return answer({ exitCode: 1, stdout: '', stderr: 'No space left on device' })
      const file = argv[argv.length - 1] as string
      appended[file] = (appended[file] ?? '') + stdin
      return answer(ok(''))
    }
    if (argv[0] === 'git' && argv[1] === '-C' && argv[2] === APP) {
      const sub = argv.slice(3).join(' ')
      if (sub === 'remote get-url origin') return answer(ok('git@github.com:dan/app.git\n'))
      if (sub === 'rev-parse --verify origin/main^{commit}') return answer(ok(`${ctl.sha}\n`))
      if (ctl.github && sub === `diff --quiet --merge-base origin/main -- ${NAMED_TEXTS}`) return answer({ exitCode: ctl.namedDiff ?? 0, stdout: '', stderr: '' })
      if (ctl.github && sub === `diff --quiet --merge-base origin/main -- ${SCAN_TEXTS}`) return answer({ exitCode: ctl.scanDiff ?? 0, stdout: '', stderr: '' })
      if (argv[3] === 'merge-base' && argv[5] === 'origin/main') {
        const base = ctl.bases[argv[4] as string]
        return answer(base ? ok(`${base}\n`) : { exitCode: 128, stdout: '', stderr: `fatal: Not a valid object name ${argv[4]}` })
      }
      if (argv[3] === 'merge-base' && argv[4] === '--is-ancestor') return answer({ exitCode: ctl.unrelated.includes(argv[5] as string) ? 1 : 0, stdout: '', stderr: '' })
      if (sub === 'rev-parse --is-shallow-repository') return answer(ok(`${ctl.isShallow ?? false}\n`))
      const isGrowthLog = GROWTH_LOG.test(sub)
      if (isGrowthLog && ctl.historyFails) return answer({ exitCode: 128, stdout: '', stderr: ctl.historyFails })
      if (isGrowthLog && ctl.logMs !== undefined) {
        const answered = ctl.numstat ?? NUMSTAT
        ctl.logLimits.push(timeoutMs)
        ctl.logsRunning += 1
        ctl.logsPeak = Math.max(ctl.logsPeak, ctl.logsRunning)
        try {
          if (timeoutMs !== undefined && timeoutMs < ctl.logMs) {
            await clock.sleep(timeoutMs)
            return { deny: `git log was still running after ${timeoutMs} ms` } as never
          }
          await clock.sleep(ctl.logMs)
          return answer(ok(answered))
        } finally {
          ctl.logsRunning -= 1
        }
      }
      if (isGrowthLog) {
        if (ctl.slowLogOnce) {
          ctl.slowLogOnce = false
          await clock.sleep(DEADLINE_MS + 500)
        }
        return answer(ok(ctl.numstat ?? NUMSTAT))
      }
      if (argv[3] === 'ls-tree') {
        if (ctl.listMs !== undefined) {
          const ms = Math.min(ctl.listMs, timeoutMs ?? Infinity)
          await clock.sleep(ms)
          if (ms < ctl.listMs) return { deny: `git ls-tree was still running after ${ms} ms` } as never
        }
        if (ctl.listFails) return answer({ exitCode: 128, stdout: '', stderr: ctl.listFails })
        return answer(ok((ctl.tracked ?? TRACKED) + '\n'))
      }
      if (argv[3] === 'grep') return answer(ok((ctl.lines ?? 'origin/main:src/big.ts:2400\n').replace(/^origin\/main:/gm, `${argv[6]}:`)))
    }
    if (argv[0] === 'gh' && argv[1] === 'issue' && argv[2] === 'list') {
      const r = ctl.gh(env)
      if (r === 'slow') {
        await clock.sleep(DEADLINE_MS + 1000)
        return answer({ exitCode: 1, stdout: '', stderr: 'unreachable' })
      }
      return answer(r)
    }
    if (line === 'gh auth status') return answer(ok('github.com\n  Logged in to github.com account dan-personal (keyring)\n  Logged in to github.com account dan-work (keyring)\n'))
    if (argv[0] === 'gh' && argv[1] === 'auth' && argv[2] === 'token') return answer(ok(`tok-${argv[4]}\n`))
    if (argv[0] === 'python3' && argv[argv.length - 1] === '--paths') {
      if (ctl.pathsFails) return answer({ exitCode: 2, stdout: '', stderr: 'match-open-issues --paths: stdin is not JSON' })
      const rows = JSON.parse(stdin) as { number: number; body: string }[]
      const out: Record<string, string[]> = {}
      for (const r of rows) out[String(r.number)] = [...r.body.matchAll(/[A-Za-z0-9_/.-]+\.ts\b/g)].map(m => m[0])
      return answer(ok(JSON.stringify(out)))
    }
    if (argv[0] === 'gh' && argv[1] === 'pr' && argv[2] === 'view') return answer(ctl.prView(argv.slice(3)))
    throw new Error(`unexpected run: ${line}`)
  })
  const records = (file = log) => (appended[file] ?? '').split('\n').filter(Boolean).map(l => JSON.parse(l) as Record<string, unknown>)
  const judged = () => records().filter(r => r.kind === 'judged')
  // Every file the mod appended to, by its path (#2906).
  const written = () => Object.keys(appended).filter(f => appended[f])
  return { clock, ctl, ran, logs, passed, limits, store, files, records, judged, written, cards, asked, notes, holds, tools, toolDescriptions }
}

const GROWTH_LOG = /^log \S+ --since=90\.days --numstat -M --format=%x1e%s$/
export const growthReadLines = (w: ReturnType<typeof world>) => w.ran.filter(l => [' --since=90.days --numstat ', ' ls-tree ', ' grep -c '].some(s => l.includes(s)))
export const logsRun = (w: ReturnType<typeof world>) => w.ran.filter(l => l.includes(' --since=90.days --numstat ')).length
export const editFor = async ($: { tool: { call: (e: never) => Promise<unknown> } }, w: ReturnType<typeof world>, path: string, id: string, ms: number) => {
  const p = $.tool.call({ tool: 'Edit', tool_use_id: id, file_path: path, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(ms)
  return (await p) as R
}
export type T$ ={ tool: { call: (e: never) => Promise<unknown> }; session: { start: (e: never) => Promise<unknown> }; prompt: { submit: (e: never) => Promise<unknown> } }
export type R = { result?: unknown; deny?: string; isError?: boolean; text?: string; context?: string[] }
export const edit = async ($: T$, w: ReturnType<typeof world>, path: string, extra: object = {}, id = 'c1') => {
  const r = await $.tool.call({ tool: 'Edit', tool_use_id: id, file_path: path, old_string: 'a', new_string: 'b', ...extra } as never)
  await w.clock.settle()
  return r as R
}
export const ghLists = (w: ReturnType<typeof world>) => w.ran.filter(l => l.startsWith('gh issue list')).length
// The area check's own words, in whichever form Claude Code wraps a refusal (#1484).
export const refusal = (r: unknown) => reasonOf(r, 'area-check')
export const decide = async ($: T$, input: object, extra: object = {}) => (await $.tool.call({ tool: DECIDE_TOOL, tool_use_id: 'd1', ...input, ...extra } as never)) as R
export const askDan = async ($: T$, call: string, extra: object = {}) =>
  (await $.tool.call({
    tool: 'AskUserQuestion',
    tool_use_id: 'q1',
    questions: [{ question: 'Restructure it?', header: 'Area', options: [{ label: 'Yes', description: '' }, { label: 'No', description: '' }], multiSelect: false }],
    metadata: { source: `area-check:${call}` },
    ...extra,
  } as never)) as R
let delivered: readonly string[] = []
export const besideTyped = async ($: T$, text: string): Promise<string> => {
  delivered = []
  await $.prompt.submit({ text, origin: { kind: 'composer' }, wait: false } as never)
  return delivered.join(' ')
}
export const said = (r: R) => [...(r.context ?? []), typeof r.result === 'string' ? r.result : '', r.text ?? ''].join(' ')
export const REASON = 'This only renames a local variable inside one function.'
export const SLACK = `${APP}/src/lib/slack.ts`
// The question about that file under its fixed length key (#2246): the SHA-256 of "dan/app\nsrc/lib/slack.ts",
// measured with shasum rather than with the code under test, and the key it was kept under before
// (no longer read, #2256: a test fixture for proving that).
export const QKEY = 'question:41ea88a6f2f85188ac883b6c67f9c59a2728aeddb0cdeb7020eeb21976ac7aee'
export const OLD_QKEY = 'question:dan/app\nsrc/lib/slack.ts'

// A Bash call as Claude sends it, its result settled.
export const bash = async ($: T$, w: ReturnType<typeof world>, command: string, extra: object = {}, id = 'b1') => {
  const r = await $.tool.call({ tool: 'Bash', tool_use_id: id, command, ...extra } as never)
  await w.clock.settle()
  return r as R
}
// A decision as the log keeps it (#1510): version 3, with the branch and merge base it was taken on
// (version 2 records carry neither, and the pull request line leaves them out).
export const decidedLine = (d: { path: string; decision: string; reason?: string; issue?: number; by?: 'dan'; branch?: string; mergeBase?: string | null; repo?: string }) =>
  JSON.stringify({
    v: 3, kind: 'decided', at: '2026-10-22T15:00:00.000Z', session: 's0', agent: null,
    repo: d.repo ?? 'dan/app', branch: d.branch ?? '12-feature', mergeBase: d.mergeBase === undefined ? 'mb123' : d.mergeBase,
    path: d.path, call: 'c0', decision: d.decision,
    ...(d.reason !== undefined ? { reason: d.reason } : {}), ...(d.issue !== undefined ? { issue: d.issue } : {}), ...(d.by ? { by: d.by } : {}),
  })
