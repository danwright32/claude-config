import { mock, type Engine } from 'claude-code/testing'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { commandWrites, pipelineIn } from './mod-kit/hooks/writes.ts'
import { git as gitCommand, pipeline } from './mod-kit/hooks/commands.ts'
import { readBranch, type Run } from './mod-kit/hooks/branch.ts'
import { githubRepo, repoName } from './mod-kit/hooks/repo.ts'
import { type TypedAnswer, typedAnswerText, typedToast } from './mod-kit/hooks/typed.ts'
import { reasonOf, standInCore } from './mod-kit/tests/core.ts'
import { never } from './mod-kit/tests/hang-ceiling.ts'

// The stand-in Mac and Claude Code every test file of this mod runs the guard in: mod-kit standing
// in, the disk, git, the mod's store and Claude Code's question dialog. A test file imports what it
// needs from here, so each file drives the one world.

// mod-kit, standing in: a mod cannot import another mod's files. What a command writes is read by
// mod-kit's own reader, and where a checkout stands by its branch reader (#978) and the project's
// name by its repo reader (#951), each a byte for byte copy under tests/mod-kit that
// tools/check-mod-shared-parts.sh holds to mod-kit's, asked through the world (`__modkit`). The checkouts: /w/slate (the project's
// main working tree), /w/slate-wt (a linked worktree of it, where a subagent works), /w/slate-wt2
// (another linked worktree of it, another subagent's), and /w/other.
// A folder under /w/locked is one the disk cannot answer for.
export const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const ask = async (method: string, input: unknown) => {
        const r = await built.process.run(['__modkit', method, JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return JSON.parse(r.stdout)
      }
      // #2726: the first N reads of what a command writes fail as every hook in flight does when Claude
      // Code replaces its hooks worker after a missed heartbeat, in the engine's own words, N named by
      // a plugin in the fold, kit-stalls-<N>. A stand-in for one of the engine's own nouns that throws
      // never reaches the hook as written, so the failure is thrown here.
      let stalls = Number(e.plugins.map(p => /^kit-stalls-(\d+)$/.exec(p)?.[1]).find(n => n !== undefined) ?? 0)
      const modkit = {
        writes: async (input: { command: string; cwd: string; home: string }) => {
          if (stalls > 0) {
            stalls--
            throw new Error('no answer to a heartbeat within 5000ms: the hooks worker is wedged (a hook spinning without yielding)')
          }
          return ask('writes', input)
        },
        pipeline: async (input: { command: string }) => ask('pipeline', input),
        workingTree: async (input: { path: string }) => {
          if (input.path.startsWith('/w/locked/')) throw new Error('EACCES: /w/locked')
          return ask('workingTree', input)
        },
        branch: async (input: { path: string }) => ask('branch', input),
        repo: async (input: { root?: string | null; remote: string | null }) => ask('repo', input),
        blocked: async (b: unknown) => built.ui.log('CARD ' + JSON.stringify(b)),
        // The kit's other members, which these tests never reach: each refuses by name if one ever is.
        card: async () => { throw new Error("mod-kit's card is not stood in by these tests") },
        commands: async () => { throw new Error("mod-kit's commands is not stood in by these tests") },
        git: async (input: { words: string[]; env?: readonly string[] }) => ask('git', input),
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        ghRepo: async () => { throw new Error("mod-kit's ghRepo is not stood in by these tests") },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        bandRow: async () => { throw new Error("mod-kit's bandRow is not stood in by these tests") },
        clearBandRow: async () => { throw new Error("mod-kit's clearBandRow is not stood in by these tests") },
        pane: async () => { throw new Error("mod-kit's pane is not stood in by these tests") },
        clearPane: async () => { throw new Error("mod-kit's clearPane is not stood in by these tests") },
        screen: async () => { throw new Error("mod-kit's screen is not stood in by these tests") },
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        isDans: async () => { throw new Error("mod-kit's isDans is not stood in by these tests") },
        pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
        login: async () => { throw new Error("mod-kit's login is not stood in by these tests") },
        account: async () => { throw new Error("mod-kit's account is not stood in by these tests") },
        // #1145: a typed answer, said with the copy. One typed as BREAKS stands for a mod-kit loaded
        // before it had the member (a reload can leave one, standing rule 5).
        typedAnswer: async (input: { guard: string; typed: string; still: string; again: string }) => {
          if (input.typed === 'BREAKS') throw new TypeError('$.modkit.typedAnswer is not a function')
          const said = (await ask('typedAnswer', input)) as { toast: string; text: string }
          await built.ui.toast(said.toast)
          return said.text
        },
        hold: async () => { throw new Error("mod-kit's hold is not stood in by these tests") },
        release: async () => { throw new Error("mod-kit's release is not stood in by these tests") },
      }
      // #1299: a mod-kit loaded before it had a member, named by a plugin in the fold,
      // kit-lacks-<member in kebab case>, since this plugin runs apart from the test's module; the
      // call site then throws in the mod itself, as the runtime words it.
      for (const p of e.plugins) {
        const lacks = /^kit-lacks-([a-z-]+)$/.exec(p)?.[1]?.replace(/-([a-z])/g, (_m: string, c: string) => c.toUpperCase())
        if (lacks) delete (modkit as Record<string, unknown>)[lacks]
      }
      // #3673: the first N asks of one read go unanswered, in the words Claude Code fails a call to
      // another mod's noun in when it cuts it off, the read and N named by a plugin in the fold,
      // kit-silent-<member in kebab case>-<N>. Every ask of that read is noted with the world
      // (`__modkit asked`), answered or not, so a test can count them.
      for (const p of e.plugins) {
        const named = /^kit-silent-([a-z-]+)-(\d+)$/.exec(p)
        if (!named) continue
        const member = (named[1] as string).replace(/-([a-z])/g, (_m: string, c: string) => c.toUpperCase())
        let silences = Number(named[2])
        const kit = modkit as unknown as Record<string, (input: unknown) => Promise<unknown>>
        const answer = kit[member] as (input: unknown) => Promise<unknown>
        kit[member] = async (input: unknown) => {
          await built.process.run(['__modkit', 'asked', member])
          if (silences > 0) {
            silences--
            throw new Error(`$.modkit.${member}: mod-kit did not answer within 10000ms`)
          }
          return answer(input)
        }
      }
      return { ...built, modkit }
    })
  },
}
// A stand-in for Claude Code's built-in security default (#875), loaded in every test so none can
// pass on a hook that never runs: it sends every classic hook event past the tier mods load in.
export const secDefault: { name: string; tier: 'prepend'; register: Register } = {
  name: 'sec-default-stand-in',
  tier: 'prepend',
  register: on => {
    on('classic.*', ($, e, next) => next.to(e, 'append'))
  },
}
export const withKit = { plugins: [secDefault, modKit] }
// #2726: the same, with the first n reads of what a command writes failing as a lost hooks worker fails a hook.
export const withStalls = (n: number) => ({ plugins: [secDefault, modKit, { name: `kit-stalls-${n}`, register: (() => undefined) as Register }] })
// #1299: the same, with a mod-kit loaded before it had typedAnswer.
export const withOldKit = { plugins: [secDefault, modKit, { name: 'kit-lacks-typed-answer', register: (() => undefined) as Register }] }
// #3673: the same, with the first n asks of one of mod-kit's reads (named in kebab case) left unanswered.
export const withSilent = (member: string, n: number) => withSilents([member, n])
// #3673: the same for several reads at once, each as [read, n]; every ask of each is noted in `kitAsks`.
export const withSilents = (...reads: [string, number][]) => ({ plugins: [secDefault, modKit, ...reads.map(([member, n]) => ({ name: `kit-silent-${member}-${n}`, register: (() => undefined) as Register }))] })

export const HOME = `${'/Users'}/dan`
// The moment every test's clock starts at.
export const T0 = Date.UTC(2026, 9, 9, 15, 0, 0)
export const HEAD_OID = 'a'.repeat(40)
const BLOB_OID = 'b'.repeat(40)
const STATUS_OF_EVERY_FILE = 'status --porcelain=v2 --branch -z --untracked-files=all --no-renames'
export const STORE = `${HOME}/.claude/plugins/store/design-round-guard_inline-ab12cd34ef56.json`
// #2792: three throwaway copies of slate, each a checkout of its own, as the stand-in's walk finds
// them: in this session's notes folder, in its scratchpad, and in a folder shaped like the notes
// folder inside slate itself.
export const NOTES_FOLDER = `${HOME}/.claude/state/session-notes/-w-slate/s1`
export const COPY_IN_NOTES = `${NOTES_FOLDER}/review/slate-copy`
export const COPY_IN_SCRATCH = '/private/tmp/claude-501/-w-slate/s1/scratchpad/slate-copy'
export const COPY_IN_SLATE = '/w/slate/.claude/state/session-notes/-w-slate/s1/review/slate-copy'
export const COPIES = [COPY_IN_NOTES, COPY_IN_SCRATCH, COPY_IN_SLATE]
const CHECKOUTS = [...COPIES, '/w/slate-wt2', '/w/slate-wt', '/w/slate', '/w/other', '/w/tests/shop']
const checkoutOf = (path: string): string | undefined => CHECKOUTS.find(root => path === root || path.startsWith(`${root}/`))

export type Dialog = { answer?: string; afk?: boolean }
export type Asked = { questions: { question: string; header: string; options: { label: string; description?: string }[]; multiSelect: boolean }[]; metadata?: Record<string, unknown> }
// `blobs`: what git holds, by the checkout and the `<from>:<path>` that reads it (#1158).
// `env`: the variables Claude Code runs with beside HOME (CLAUDE_CODE_TMPDIR, #1191).
// `fifos`: paths there that are no regular file (a fifo, a link to a device). A read of one, or of
// any device, never answers, as the real one does (#1765), and resolves `readAttempted`.
// `stdinLinks`: links to /dev/stdin, read as `fifos` are, whose stat with links followed THROWS
// EBADF, as Claude Code 2.1.312's does (#1814, measured headless).
export type Init = { cwd?: string; files?: Record<string, string>; fifos?: string[]; stdinLinks?: string[]; agents?: string[]; blobs?: Record<string, string>; env?: Record<string, string> }
export const ok = (stdout: string) => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }) as never
export const STORE_LIMIT = 4 * 1024 * 1024

// The Mac and Claude Code beneath the mod: each checkout's branch (a test may change it, or make it
// unreadable), git's answers, the disk, the mod's store, Claude Code's own question dialog (answered
// as `dialog` says), every call that ran, every card drawn and every git command asked.
export const world = (engine: Engine, on: On, init: Init = {}) => {
  const files: Record<string, string> = { ...(init.files ?? {}) }
  const branches: Record<string, string> = { '/w/slate': '978-design-round-guard', '/w/slate-wt': '978-design-round-guard', '/w/slate-wt2': '978-design-round-guard', '/w/other': '55-other', '/w/tests/shop': '77-shop', ...Object.fromEntries(COPIES.map(c => [c, 'main'])) }
  const store: Record<string, unknown> = {}
  // `shell`: what a Bash command writes when it runs, by path (#1296); `writeFails`: the paths
  // $.fs.write refuses; `afterWrite`: run once a write lands (another writer arriving, say);
  // `rmFails`: rm reports failure; `readFailsAfterRun`: a path that cannot be read once a command ran.
  const ctl: {
    storeGetFails: boolean
    storeSetFails: boolean
    settingsRefuse: boolean
    existsFails?: boolean
    listFails?: boolean
    storeSetFailKey?: string
    hold?: Promise<void>
    reached?: () => void
    gitBlob?: 'throws' | 'truncated'
    shell?: Record<string, string>
    writeFails?: (path: string) => boolean
    afterWrite?: (path: string) => void
    rmFails?: boolean
    // #1933: the paths a Bash command takes away when it runs; the files git has never tracked (every
    // other path is tracked, put on the disk or not); and git's ls-files failing to run.
    gone?: string[]
    untracked?: string[]
    lsFilesFails?: boolean
    readFailsAfterRun?: string
    unreadable?: string
    branchFails?: boolean
    // #3279: the checkout holds no record of which branch is the remote's default.
    noDefault?: boolean
    // design_file.py --sealed (#1524): the texts it reads as a settled design exactly as sealed, and
    // whether it cannot be run at all.
    sealed?: string[]
    sealFails?: boolean
    sealSilent?: boolean
    status?: 'fails' | 'throws' | 'truncated'
    statusAfterRun?: 'fails'
    heads?: Record<string, string>
    headsAfterRun?: Record<string, string>
    runWaits?: (command: string) => Promise<void> | undefined
    backgroundTaskId?: string
    bashAnswers?: Record<string, unknown>
    // #3620: what mod-kit's write reader answers, changed before the guard is given it (a mark
    // taken off a word, or put there as something other than the reader's own `true`).
    reading?: (reading: ReturnType<typeof commandWrites>) => unknown
    kitFails?: (read: 'writes' | 'pipeline', command: string) => string | undefined
    // #3990: git answered as real git answered in a real repository. A test file cannot run a
    // process, so tests/test-design-round-merge-routes.sh asks real git each question the guard
    // puts and hands the answers in: `says` holds each by its whole command line (the words as
    // JSON), and a question with no answer there is noted in `unanswered` and fails as git does.
    // While set, every git process the guard or the branch reader runs is answered from it alone.
    real?: { says: Record<string, { code: number; out: string; err: string }>; unanswered: string[] }
    // #4591: told each time the guard asks the engine for the time or anything of the disk, by the
    // noun asked. Between two such calls the guard runs plain code, which holds the hooks worker.
    engineCall?: (noun: string) => void
  } = { storeGetFails: false, storeSetFails: false, settingsRefuse: false }
  // Each time the guard asked design_file.py whether a text is sealed: how it ran it, and the text.
  const sealChecks: { argv: string[]; stdin: string }[] = []
  const writes: string[] = []
  const removed: string[] = []
  const blobs: Record<string, string> = { ...(init.blobs ?? {}) }
  // What git answers the questions the guard asks before a move (#3279), by the checkout and the
  // words after it (`/w/slate rev-parse --verify --quiet main^{commit}`): what it prints, or `fails`
  // with what it says. A question a test did not answer is a name git does not know: silent, exit 1,
  // for rev-parse and config, nothing listed for for-each-ref, and exit 128 for the rest.
  const gitSays: Record<string, string | { fails: string; code?: number } | 'throws' | 'truncated'> = {}
  const ran: { tool: string; input: Record<string, unknown> }[] = []
  const asked: Asked[] = []
  const dialog: Dialog = {}
  const cards: Record<string, unknown>[] = []
  const gitRuns: string[] = []
  // Each ask of the read a kit-silent plugin names (#3673), by the read's name, in the order asked.
  const kitAsks: string[] = []
  const reads: string[] = []
  const storeGets: string[] = []
  const toasts: string[] = []
  // Every line the guard writes to its log, and where to (#2288).
  const logged: { text: string; to?: string }[] = []
  const at ={ cwd: init.cwd ?? '/w/slate', session: 's1' }
  // The mock clock's hooks, each telling `ctl.engineCall` before it answers.
  const heard = ((name: string, ...rest: unknown[]) => {
    const hook = rest[rest.length - 1] as (...a: unknown[]) => unknown
    const told = (...a: unknown[]) => {
      ctl.engineCall?.(name)
      return hook(...a)
    }
    Object.defineProperty(told, 'length', { value: hook.length })
    return (on as unknown as (name: string, ...rest: unknown[]) => unknown)(name, ...rest.slice(0, -1), told)
  }) as On
  const clock = mock.clock(heard, { now: T0 })
  on('env.get', ($, e) => ({ value: e.name === 'HOME' ? HOME : init.env?.[e.name] }) as never)
  on('session.cwd', () => ({ value: at.cwd }) as never)
  on('session.id', () => ({ value: at.session }) as never)
  on('agent.list', () => ({ value: (init.agents ?? []).map(id => ({ id, description: 'a task', agentType: 'general-purpose' })) }) as never)
  // #3990: what real git answered a command line (ctl.real), or that nothing was recorded for it.
  const realSays = (argv: readonly string[]): { exitCode: number; stdout: string; stderr: string } => {
    gitRuns.push(argv.join(' '))
    const key = JSON.stringify(argv)
    const said = ctl.real?.says[key]
    if (said === undefined) {
      ctl.real?.unanswered.push(key)
      return { exitCode: 128, stdout: '', stderr: 'fatal: no answer from real git was recorded for this question\n' }
    }
    return { exitCode: said.code, stdout: said.out, stderr: said.err }
  }
  // git, as mod-kit's branch reader asks it in a checkout.
  const git: Run = async argv => {
    if (ctl.real) return realSays(argv.map(String))
    if (argv[0] !== 'git' || argv[1] !== '-C') throw new Error(`unexpected command: ${argv.join(' ')}`)
    gitRuns.push(argv.join(' '))
    const tree = String(argv[2])
    const sub = argv.slice(3).join(' ')
    const branch = branches[tree]
    if (sub === 'branch --show-current') {
      if (branch === undefined || branch === 'UNREADABLE') return { exitCode: 128, stdout: '', stderr: 'fatal: not a git repository' }
      return { exitCode: 0, stdout: `${branch}\n`, stderr: '' }
    }
    if (sub === 'worktree list --porcelain') return { exitCode: 0, stdout: `worktree ${tree === '/w/slate-wt' || tree === '/w/slate-wt2' ? '/w/slate' : tree}\nHEAD abc\nbranch refs/heads/main\n\n`, stderr: '' }
    // git's own words and exit code where a clone never recorded it, measured with git 2.51.1 for #3279.
    if (sub === 'symbolic-ref --short refs/remotes/origin/HEAD') return ctl.noDefault ? { exitCode: 128, stdout: '', stderr: 'fatal: ref refs/remotes/origin/HEAD is not a symbolic ref\n' } : { exitCode: 0, stdout: 'origin/main\n', stderr: '' }
    throw new Error(`unexpected git: ${argv.join(' ')}`)
  }
  on('process.run', async ($, e) => {
    const [cmd, ...args] = e.argv.map(String)
    if (ctl.real && (cmd === 'git' || (cmd === '/usr/bin/env' && args.includes('git')))) return { value: { ...realSays(e.argv.map(String)), isStdoutTruncated: false, isStderrTruncated: false } } as never
    // git reading what a checkout or restore puts back (#1158): `git -C <tree> cat-file blob <from>:<path>`.
    if (cmd === 'git' && args[0] === '-C' && args[2] === 'cat-file' && args[3] === 'blob' && args.length === 5) {
      gitRuns.push(e.argv.join(' '))
      if (ctl.gitBlob === 'throws') throw new Error('spawn git ENOENT')
      const text = blobs[`${args[1]} ${args[4]}`]
      if (text === undefined) {
        // A path the index holds, but not at the stage asked for (a file a merge left unmerged has
        // none at stage 0), in git's own words, measured on a real conflict for #2704.
        const staged = /^:(?:([0-3]):)?(.*)$/.exec(String(args[4]))
        const held = staged ? ['1', '2', '3', '0'].find(n => blobs[`${args[1]} :${n === '0' ? '' : `${n}:`}${staged[2]}`] !== undefined) : undefined
        const stderr = staged && held !== undefined ? `fatal: path '${staged[2]}' is in the index, but not at stage ${staged[1] ?? '0'}\nhint: Did you mean ':${held}:${staged[2]}'?\n` : `fatal: path '${args[4]}' does not exist\n`
        return { value: { exitCode: 128, stdout: '', stderr, isStdoutTruncated: false, isStderrTruncated: false } } as never
      }
      return { value: { exitCode: 0, stdout: text, stderr: '', isStdoutTruncated: ctl.gitBlob === 'truncated', isStderrTruncated: false } } as never
    }
    // #3337: asked with a repository or working folder named apart, those options stand between the
    // folder and the question (`git -C <folder> --git-dir=<repository> --work-tree=<folder> <question>`),
    // and the answer is kept under the same words.
    const question = cmd === 'git' && args[0] === '-C' ? String(args.slice(2).find(a => !/^--(?:git-dir|work-tree)=/.test(a))) : ''
    // #3990: a question put again reading only stored history (`/usr/bin/env
    // GIT_GRAFT_FILE=/dev/null/none git --no-replace-objects -C <tree> <question>`) is answered
    // under `<tree> stored <question>`, and where a test gave no such answer, as the checkout
    // itself answers: a checkout with no graft and no replaced commit reads the same both ways.
    if (cmd === '/usr/bin/env' && args[0] === 'GIT_GRAFT_FILE=/dev/null/none' && args[1] === 'git' && args[2] === '--no-replace-objects' && args[3] === '-C' && args[5] === 'merge-base') {
      gitRuns.push(e.argv.join(' '))
      const said = gitSays[`${args[4]} stored ${args.slice(5).join(' ')}`] ?? gitSays[`${args[4]} ${args.slice(5).join(' ')}`]
      if (said === 'throws') throw new Error('spawn /usr/bin/env ENOENT')
      if (typeof said === 'string' && said !== 'truncated') return ok(said)
      return { value: { exitCode: typeof said === 'object' ? (said.code ?? 128) : 128, stdout: '', stderr: typeof said === 'object' ? `${said.fails}\n` : 'fatal: bad revision\n', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    // `config` is `git config --get alias.<word>` (#3990), which says nothing and exits 1 where
    // git's settings hold no such alias (measured with git 2.51.1), and the same of a merge
    // program or `merge.default` where the settings hold none. `check-attr` is asked only where
    // a test gave the checkout a merge program, so a test answers it.
    if (['rev-parse', 'diff', 'log', 'for-each-ref', 'ls-tree', 'merge-base', 'rev-list', 'config', 'check-attr'].includes(question)) {
      gitRuns.push(e.argv.join(' '))
      const said = gitSays[`${args[1]} ${args.slice(2).join(' ')}`]
      if (said === 'throws') throw new Error('spawn git ENOENT')
      if (said === 'truncated') return { value: { exitCode: 0, stdout: 'M\0', stderr: '', isStdoutTruncated: true, isStderrTruncated: false } } as never
      if (typeof said === 'string') return ok(said)
      if (said !== undefined) return { value: { exitCode: said.code ?? 128, stdout: '', stderr: `${said.fails}\n`, isStdoutTruncated: false, isStderrTruncated: false } } as never
      if (question === 'for-each-ref') return ok('')
      const quiet = question === 'rev-parse' || question === 'config'
      return { value: { exitCode: quiet ? 1 : 128, stdout: '', stderr: quiet ? '' : 'fatal: bad revision\n', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    if (cmd === '__modkit' && args[0] === 'asked') {
      kitAsks.push(String(args[1]))
      return ok('')
    }
    if (cmd === '__modkit' && args[0] === 'writes') {
      const input = JSON.parse(String(args[1])) as { command: string; cwd: string; home: string }
      const fails = ctl.kitFails?.('writes', input.command)
      if (fails !== undefined) return { value: { exitCode: 1, stdout: '', stderr: fails, isStdoutTruncated: false, isStderrTruncated: false } } as never
      const reading = commandWrites(input.command, input.cwd, input.home)
      return ok(JSON.stringify(ctl.reading ? ctl.reading(reading) : reading))
    }
    // Given the folder the call starts in, each command with the folder it runs in (#2000), as mod-kit's own pipeline gives it.
    if (cmd === '__modkit' && args[0] === 'pipeline') {
      // With the commands that only set a value where the caller asks for them (#3093), as mod-kit's
      // own handler passes that on: without it a reading that asks for them here was given none (#3416).
      const input = JSON.parse(String(args[1])) as { command: string; cwd?: string; home?: string; assignments?: boolean }
      const fails = ctl.kitFails?.('pipeline', input.command)
      if (fails !== undefined) return { value: { exitCode: 1, stdout: '', stderr: fails, isStdoutTruncated: false, isStderrTruncated: false } } as never
      const opts = input.assignments === true ? { assignments: true } : {}
      return ok(JSON.stringify(input.cwd === undefined ? pipeline(input.command, opts) : pipelineIn(input.command, input.cwd, input.home ?? '', opts)))
    }
    // mod-kit's git reader (#1158), read here with its copy; JSON has no undefined, so none is null.
    // The settings the command runs with go with its words (#3337), as mod-kit's own member takes them.
    if (cmd === '__modkit' && args[0] === 'git') {
      const input = JSON.parse(String(args[1])) as { words: string[]; env?: string[] }
      return ok(JSON.stringify(gitCommand(input.words, input.env) ?? null))
    }
    // mod-kit's typed answer wording (#1145), read here with its copy.
    if (cmd === '__modkit' && args[0] === 'typedAnswer') {
      const input = JSON.parse(String(args[1])) as TypedAnswer
      return ok(JSON.stringify({ toast: typedToast(input.guard), text: typedAnswerText(input) }))
    }
    if (cmd === '__modkit' && args[0] === 'workingTree') {
      const { path } = JSON.parse(String(args[1])) as { path: string }
      return ok(JSON.stringify(checkoutOf(path) ?? null))
    }
    if (cmd === '__modkit' && args[0] === 'branch') {
      if (ctl.branchFails) return { value: { exitCode: 1, stdout: '', stderr: 'mod-kit: the branch reader failed', isStdoutTruncated: false, isStderrTruncated: false } } as never
      const { path } = JSON.parse(String(args[1])) as { path: string }
      const root = checkoutOf(path)
      return ok(JSON.stringify(root === undefined ? null : await readBranch(root, git)))
    }
    if (cmd === '__modkit' && args[0] === 'repo') {
      const input = JSON.parse(String(args[1])) as { root?: string | null; remote: string | null }
      return ok(JSON.stringify({ github: githubRepo(input.remote), name: repoName(input) }))
    }
    // The design rounds skill's check that a settled design is exactly as make-settled.py sealed it
    // (#1524). Its rule is proven against make-settled.py's own output in the skill's suite
    // (tests/settled_tests.py); here it reads as sealed only the texts the test names, so any other
    // text, an edited frame included, is not.
    if (cmd === 'python3' && args[args.length - 1] === '--sealed') {
      const stdin = String((e as { init?: { stdin?: string } }).init?.stdin ?? '')
      sealChecks.push({ argv: e.argv.map(String), stdin })
      if (ctl.sealFails) throw new Error('spawn python3 ENOENT')
      if (ctl.sealSilent) return ok('')
      if (ctl.sealed?.includes(stdin)) return ok('sealed\n')
      return { value: { exitCode: 1, stdout: 'not sealed: it has changed since make-settled.py sealed it\n', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    // Every file under a folder a write reaches whole (#2395): `git -C <tree> ls-files -z --cached
    // --others --exclude-standard -- :(top,literal)<folder>`, which names each file the test put under
    // it, tracked or not, and every file in the checkout for an empty folder (its top).
    if (cmd === 'git' && args[0] === '-C' && args[2] === 'ls-files' && args.length === 9 && args[4] === '--cached') {
      gitRuns.push(e.argv.join(' '))
      if (ctl.lsFilesFails) throw new Error('spawn git ENOENT')
      const rel = String(args[8]).replace(/^:\(top,literal\)/, '')
      const under = rel ? `${args[1]}/${rel}/` : `${args[1]}/`
      return ok(Object.keys(files).filter(f => f.startsWith(under)).map(f => `${f.slice(String(args[1]).length + 1)}\0`).join(''))
    }
    // Whether git tracks files (#1933): `git -C <tree> ls-files -z -- :(literal,icase)<path>...`, one
    // pathspec per file (#3022 asks for every file in one run), which names each tracked one and
    // nothing for any other.
    if (cmd === 'git' && args[0] === '-C' && args[2] === 'ls-files' && args[3] === '-z' && args[4] === '--' && args.length >= 6) {
      gitRuns.push(e.argv.join(' '))
      if (ctl.lsFilesFails) throw new Error('spawn git ENOENT')
      let out = ''
      for (const spec of args.slice(5)) {
        const rel = String(spec).replace(/^:\(literal,icase\)/, '')
        const path = `${args[1]}/${rel}`.toLowerCase()
        // A path a test never put on the disk is tracked too (#2991): git's index answers for a file
        // whatever the disk holds, and a test naming a project file means one the project has.
        if (!(ctl.untracked ?? []).some(f => f.toLowerCase() === path)) out += `${rel}\0`
      }
      return ok(out)
    }
    if (cmd === 'git' && args[0] === '--no-optional-locks' && args[1] === '-C' && args.slice(3).join(' ') === STATUS_OF_EVERY_FILE) {
      gitRuns.push(e.argv.join(' '))
      const tree = String(args[2])
      if (ctl.status === 'throws') throw new Error('spawn git ENOENT')
      if (ctl.status === 'fails') return { value: { exitCode: 128, stdout: '', stderr: 'fatal: not a git repository\n', isStdoutTruncated: false, isStderrTruncated: false } } as never
      const head = ctl.heads?.[tree] ?? HEAD_OID
      const held = `${tree} ${head}:`
      const under = CHECKOUTS.filter(root => root.startsWith(`${tree}/`))
      const inside = under.filter(root => !under.some(outer => root.startsWith(`${outer}/`)))
      const rows = [`# branch.oid ${head}`, '# branch.head main']
      const own = Object.keys(files).filter(f => f.startsWith(`${tree}/`) && !inside.some(root => f.startsWith(`${root}/`)))
      for (const f of [...own, ...inside.map(root => `${root}/`)].sort()) {
        const rel = f.slice(tree.length + 1)
        const was = blobs[`${held}${rel}`]
        if (was === undefined) rows.push(`? ${rel}`)
        else if (was !== files[f]) rows.push(`1 .M N... 100644 100644 100644 ${BLOB_OID} ${BLOB_OID} ${rel}`)
      }
      for (const key of Object.keys(blobs).sort()) if (key.startsWith(held) && files[`${tree}/${key.slice(held.length)}`] === undefined) rows.push(`1 .D N... 100644 100644 000000 ${BLOB_OID} ${BLOB_OID} ${key.slice(held.length)}`)
      return { value: { exitCode: 0, stdout: `${rows.join('\0')}\0`, stderr: '', isStdoutTruncated: ctl.status === 'truncated', isStderrTruncated: false } } as never
    }
    // Taking away a file a shell write made (#1296): `rm -f -- <path>`.
    if (cmd === 'rm'&& args[0] === '-f' && args[1] === '--' && args.length === 3) {
      if (ctl.rmFails) return { value: { exitCode: 1, stdout: '', stderr: `rm: ${args[2]}: Operation not permitted\n`, isStdoutTruncated: false, isStderrTruncated: false } } as never
      removed.push(String(args[2]))
      delete files[String(args[2])]
      return ok('')
    }
    throw new Error(`unexpected command: ${e.argv.join(' ')}`)
  })
  on('fs.write', ($, e) => {
    if (ctl.writeFails?.(e.path)) throw new Error(`EACCES: ${e.path}`)
    files[e.path] = e.text
    writes.push(e.path)
    ctl.afterWrite?.(e.path)
    return { value: undefined } as never
  })
  // A file is there when the test put it there, and a folder when a file the test put is under it.
  const isOther = (path: string) => path.startsWith('/dev/') || (init.fifos ?? []).includes(path) || (init.stdinLinks ?? []).includes(path)
  const opened: string[] = []
  let attempted: () => void = () => undefined
  const readAttempted = new Promise<'read attempted'>(resolve => {
    attempted = () => resolve('read attempted')
  })
  on('fs.exists', ($, e) => {
    ctl.engineCall?.('fs.exists')
    if (ctl.existsFails) throw new Error(`EIO: ${e.path}`)
    return { value: files[e.path] !== undefined || isOther(e.path) || Object.keys(files).some(f => f.startsWith(`${e.path}/`)) } as never
  })
  // What is at a path: a file the test put, a folder above one, or something else (#1765).
  on('fs.stat', ($, e) => {
    if ((init.stdinLinks ?? []).includes(e.path) && e.resolve) throw new Error(`EBADF: bad file descriptor, stat '${e.path}'`)
    if (isOther(e.path)) return { value: { kind: 'other', size: 0, mtimeMs: T0, isLink: false } } as never
    if (files[e.path] !== undefined) return { value: { kind: 'file', size: 1, mtimeMs: T0, isLink: false } } as never
    if (Object.keys(files).some(f => f.startsWith(`${e.path}/`))) return { value: { kind: 'dir', size: 0, mtimeMs: T0, isLink: false } } as never
    throw new Error(`ENOENT: ${e.path}`)
  })
  // A folder's entries: the files the test put directly in it (#1275, a mod's hooks folder).
  on('fs.list', ($, e) => {
    ctl.engineCall?.('fs.list')
    if (ctl.listFails) throw new Error(`EACCES: ${e.path}`)
    const dir = `${e.path.replace(/\/$/, '')}/`
    const names = Object.keys(files).filter(f => f.startsWith(dir) && !f.slice(dir.length).includes('/'))
    // And each folder a file the test put is under (the session's scratchpad's parents, #1296).
    const dirs = [...new Set(Object.keys(files).filter(f => f.startsWith(dir) && f.slice(dir.length).includes('/')).map(f => f.slice(dir.length).split('/')[0] as string))]
    return {
      value: [
        ...names.map(f => ({ name: f.slice(dir.length), kind: 'file' as const, size: 1, mtimeMs: T0, isLink: false })),
        ...dirs.map(name => ({ name, kind: 'dir' as const, size: 0, mtimeMs: T0, isLink: false })),
      ],
    } as never
  })
  on('fs.read', async ($, e) => {
    ctl.engineCall?.('fs.read')
    reads.push(e.path)
    if (isOther(e.path)) {
      opened.push(e.path)
      attempted()
      return { value: await never<string>() } as never
    }
    if (ctl.unreadable === e.path) throw new Error(`EIO: ${e.path}`)
    const t = files[e.path]
    if (t === undefined) throw new Error(`ENOENT: ${e.path}`)
    // A file that exists and cannot be read.
    if (t === 'UNREADABLE') throw new Error(`EACCES: ${e.path}`)
    return { value: t } as never
  })
  on('store.get', ($, e) => {
    storeGets.push(e.key)
    if (ctl.storeGetFails) throw new Error('the store could not be read')
    return { value: store[e.key] } as never
  })
  on('store.set', ($, e) => {
    if (ctl.storeSetFails || (ctl.storeSetFailKey !== undefined && e.key.includes(ctl.storeSetFailKey))) throw new Error('disk full')
    if (JSON.stringify({ ...store, [e.key]: e.value }).length > STORE_LIMIT) throw new Error('the store would be over 4 MiB of JSON text in all')
    store[e.key] = e.value
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    const text = String((e as { text?: string }).text ?? '')
    logged.push({ text, to: (e as { to?: string }).to })
    if (text.startsWith('CARD ')) cards.push(JSON.parse(text.slice(5)))
    return { value: undefined } as never
  })
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text ?? ''))
    return { value: undefined } as never
  })
  on('session.end', ($, e) => ({ sessionId: e.sessionId }) as never)
  // Core, standing in (mod-kit's tests/core.ts): the tool.check chain decides whether the call may
  // run, then it runs, or Dan is shown the dialog and his answer handed back as the dialog does.
  // Beneath every mod's tool.check hook, Claude Code's settings hooks and permission check allow
  // every call, unless the test has them refuse one (the payload write gate, say).
  const core = standInCore(engine, on, () => (ctl.settingsRefuse ? { decision: 'deny', reason: 'Blocked by a settings hook.' } : { decision: 'allow' }))
  on('tool.call', async ($, e) => {
    const c = await core(e)
    if ('refused' in c) return c.refused as never
    const { tool, input } = c.call
    if (tool === 'AskUserQuestion') {
      const a = input as unknown as Asked
      asked.push(a)
      const q = a.questions[0]?.question ?? ''
      const result = { questions: a.questions, answers: dialog.answer === undefined ? {} : { [q]: dialog.answer }, ...(dialog.afk ? { afkTimeoutMs: 60_000 } : {}) }
      return { result, text: `User has answered: ${dialog.answer ?? ''}` } as never
    }
    // A call the test holds open mid run, so another can arrive while it is still under way.
    if (ctl.hold && String(input.file_path ?? '').includes('HOLD')) {
      ctl.reached?.()
      await ctl.hold
    }
    if (tool === 'Bash') await ctl.runWaits?.(String(input.command ?? ''))
    ran.push({ tool: String(tool), input })
    if (tool === 'Bash') for (const [path, text] of Object.entries(ctl.shell ?? {})) files[path] = text
    if (tool === 'Bash') for (const path of ctl.gone ?? []) delete files[path]
    if (tool === 'Bash' && ctl.readFailsAfterRun) ctl.unreadable = ctl.readFailsAfterRun
    if (tool === 'Bash' && ctl.headsAfterRun) ctl.heads = { ...ctl.heads, ...ctl.headsAfterRun }
    if (tool === 'Bash' && ctl.statusAfterRun) ctl.status = ctl.statusAfterRun
    if (tool === 'Bash' && ctl.backgroundTaskId !== undefined) return { result: { backgroundTaskId: ctl.backgroundTaskId }, text: `Command running in background with ID: ${ctl.backgroundTaskId}. Output is being written to: /tmp/out.` } as never
    if (tool === 'Bash' && ctl.bashAnswers !== undefined) return ctl.bashAnswers as never
    return { result: 'written', text: 'written' } as never
  })
  return { files, branches, store, ctl, ran, asked, dialog, cards, gitRuns, kitAsks, at, reads, clock, storeGets, toasts, logged, blobs, gitSays, writes, removed, sealChecks, opened, readAttempted }
}
export type W = ReturnType<typeof world>

export type Caller = { tool: { call: (e: never) => Promise<unknown> } }
export type Result = { deny?: string; text?: string; isError?: boolean; context?: readonly string[] }
let calls = 0
// The id the newest call was made under, as a refusal's picker names it.
export const lastCallId = () => `t${calls}`
export const call = async ($: Caller, input: Record<string, unknown>) => (await $.tool.call({ tool_use_id: `t${++calls}`, ...input } as never)) as Result
// This mod's own reason, in whichever form Claude Code wraps a refusal (#1484).
export const refusalOf = (r: Result) => (r.deny !== undefined || r.isError ? reasonOf(r, 'design-round-guard') : '')
export const contextOf = (r: Result) => (r.context ?? []).join('\n')
