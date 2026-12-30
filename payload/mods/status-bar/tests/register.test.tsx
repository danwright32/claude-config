import { expect, mock } from 'claude-code/testing'
import { never, test } from './mod-kit/tests/hang-ceiling.ts'
import { isDans } from './mod-kit/hooks/origin.ts'
import { register } from '../hooks/register.ts'
import type { On, Register } from 'claude-code'
import type { ModKitBandRow } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type {} from '../types/index.d.ts'

// mod-kit, standing in: a mod cannot import another mod's files. It keeps the rows the status bar
// publishes and draws them in the band in mod-kit's slot order, text and buttons, so the test reads
// what Dan would. mod-kit's own tests prove the real composer.
type Part = { text?: string; color?: string; bold?: boolean; dim?: boolean; button?: string; label?: string }
type Row = { mod: string; id: string; slot: string; lines: Part[][] }
const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    // Everything the stand-in uses is inside register: the kit loads it as a module of its own.
    const ORDER = ['needs-a-look', 'compact', 'steps', 'message']
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const rows = async () => (((await built.state.get({ plugin: 'mod-kit', key: 'band' })) as { value?: Row[] }).value ?? [])
      const modkit = {
        bandRow: async (row: ModKitBandRow) => {
          const now = (await rows()).filter(r => !(r.mod === row.mod && r.id === row.id))
          await built.state.set({ plugin: 'mod-kit', key: 'band' }, [...now, row] as never)
        },
        clearBandRow: async ({ mod, id }: { mod: string; id: string }) => {
          await built.state.set({ plugin: 'mod-kit', key: 'band' }, (await rows()).filter(r => !(r.mod === mod && r.id === id)) as never)
        },
        // The kit's other members, which these tests never reach: each refuses by name if one ever is.
        blocked: async () => { throw new Error("mod-kit's blocked is not stood in by these tests") },
        card: async () => { throw new Error("mod-kit's card is not stood in by these tests") },
        commands: async () => { throw new Error("mod-kit's commands is not stood in by these tests") },
        writes: async () => { throw new Error("mod-kit's writes is not stood in by these tests") },
        git: async () => { throw new Error("mod-kit's git is not stood in by these tests") },
        pipeline: async () => { throw new Error("mod-kit's pipeline is not stood in by these tests") },
        workingTree: async () => { throw new Error("mod-kit's workingTree is not stood in by these tests") },
        repo: async () => { throw new Error("mod-kit's repo is not stood in by these tests") },
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        ghRepo: async () => { throw new Error("mod-kit's ghRepo is not stood in by these tests") },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        branch: async () => { throw new Error("mod-kit's branch is not stood in by these tests") },
        pane: async () => { throw new Error("mod-kit's pane is not stood in by these tests") },
        clearPane: async () => { throw new Error("mod-kit's clearPane is not stood in by these tests") },
        // #2025: the compact tool asks the guards beneath through the screen; a test refuses by naming
        // the refusal under the key below, and otherwise nothing refuses.
        screen: async () => {
          // Not a key of mod-kit's own: a test answers it with a state.get hook beneath the plugins.
          const why = ((await built.state.get({ plugin: 'mod-kit', key: 'screenRefuses' } as never)) as { value?: string }).value
          return why ? { deny: why } : null
        },
        // #939: a press raised by the kit's Button below, and whether a click lands; every Button here is clickable.
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        // #2082: whether a prompt is Dan's own, asked of the world, which reads it with a byte for byte
        // copy of mod-kit's reader under tests/mod-kit (a plugin here runs in its own environment).
        isDans: async (input: unknown) => {
          const r = await built.process.run(['__modkit', 'isDans', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
          return JSON.parse(r.stdout) as boolean
        },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        // #2100: the hold a Compact takes on the status bar's reload, and its letting go, asked of the
        // world, which keeps them in order beside the compaction and can refuse one as mod-kit would.
        hold: async (input: unknown) => {
          const r = await built.process.run(['__modkit', 'hold', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
        },
        release: async (input: unknown) => {
          const r = await built.process.run(['__modkit', 'release', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
        },
        pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
        // #1205: the bottom of a login mod-kit raises; the status bar's own hook takes it in above this.
        login: async () => undefined,
        // #1205: mod-kit's one reader of the login file, as it reads: its fields, {} for none, null unreadable.
        account: async () => {
          const path = `${'/Users'}/x/.claude.json`
          try {
            if (!(await built.fs.exists(path))) return {}
            const o = (JSON.parse(await built.fs.read(path)) as { oauthAccount?: Record<string, unknown> }).oauthAccount
            const out: Record<string, string> = {}
            for (const k of ['accountUuid', 'organizationUuid', 'displayName', 'emailAddress', 'organizationName', 'organizationType']) {
              const v = o?.[k]
              if (typeof v === 'string') out[k] = v
            }
            return out
          } catch {
            return null
          }
        },
      }
      return { ...built, modkit }
    })
    // As mod-kit does since Claude Code 2.1.323 (#2903): while it draws a row, every other row is
    // left out of the stacked band.
    on('ui.render', { component: 'AbovePromptList' } as never, (async (_$: unknown, e: { props: { rows: readonly { plugin: string }[] } }, next: (e: unknown) => Promise<unknown>) => {
      const ours = e.props.rows.filter(r => r.plugin === 'mod-kit')
      return next(ours.length === 0 || ours.length === e.props.rows.length ? e : { ...e, props: { ...e.props, rows: ours } })
    }) as never)
    on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
      const rows = (((await $.state.get({ plugin: 'mod-kit', key: 'band' })) as { value?: Row[] }).value ?? []).sort((a, b) => ORDER.indexOf(a.slot) - ORDER.indexOf(b.slot))
      if (!rows.length) return next(e)
      const { Box, Button, Text } = $.ui.resolve(e)
      return (
        <Box flexDirection="column">
          {rows.flatMap(r =>
            r.lines.map((l, n) => (
              <Box key={`${r.id}${n}`} flexDirection="row">
                {l.map((p, i) =>
                  p.button ? (
                    <Button key={`${r.mod}:${p.button}`} label={p.label as string} onPress={press => void $.modkit.press({ element: press.element, surface: String(press.surface), how: 'click' })} />
                  ) : (
                    <Text key={String(i)} color={p.color} bold={p.bold} dimColor={p.dim}>
                      {p.text}
                    </Text>
                  ),
                )}
              </Box>
            )),
          )}
        </Box>
      )
    })
  },
}
const withKit = { plugins: [modKit] }

const SEC = 1_000
const MIN = 60 * SEC
const HOUR = 60 * MIN
const T0 = 1_000 * HOUR
const DIR = `${'/Users'}/x/.claude/state/status-bar`

// This Mac beneath the status bar: files in memory, git and gh answering as each test sets them,
// the clock, the session, and Claude Code's own band beneath mod-kit's.
type Run = { exitCode: number; stdout: string; stderr: string }
type World = {
  remotes: string
  unpushed: string
  // git's answers when a test needs them to fail: an exit and its words, or 'throws' for a git
  // that never answered (timed out, could not start).
  remote: Run | 'throws' | null
  revList: Run | 'throws' | null
  gh: { exitCode: number; stdout: string; stderr: string }
  // The polling policy's answers (hooks/lib/gh-poll.sh, #1482), in the lines its command prints:
  // a look taken or held, the next wait in seconds for a wait and whether the look changed, and
  // what a failed read's error text is to it. By default every look is taken at a minute's pace.
  poll: { take: Run | 'throws'; next: (wait: string, changed: string) => string; failed: Run }
  usage: number | undefined
  // usage()'s context size in tokens and its window, which the size Compact is offered at is read in (#1596).
  tokens: number | undefined
  window: number
  compact: () => unknown
  // The session taking a prompt a mod submits (#2082): the prompt that entered, a { drop }, or a throw.
  submit: (text: string) => unknown
  // A disk that will not take the facts file, or its folder: the reason, or empty when it will.
  writeFails: string
  mkdirFails: string
  // #2100: why mod-kit refuses a hold or a letting go, or empty when it takes them.
  holdFails: string
  releaseFails: string
  sessionId: string
}
const world = (on: On, init: Partial<World> = {}) => {
  const w: World = {
    remotes: 'origin\n',
    unpushed: '0\n',
    remote: null,
    revList: null,
    gh: { exitCode: 1, stdout: '', stderr: 'no pull requests found for branch "x"' },
    poll: { take: { exitCode: 0, stdout: 'ok\n', stderr: '' }, next: () => '60', failed: { exitCode: 0, stdout: 'other\n', stderr: '' } },
    usage: undefined,
    tokens: undefined,
    window: 200_000,
    compact: () => ({ messages: [{ role: 'assistant', text: 'summary', toolUses: [] }] }),
    submit: text => ({ text }),
    writeFails: '',
    mkdirFails: '',
    holdFails: '',
    releaseFails: '',
    sessionId: 's1',
    ...init,
  }
  // #2100: each hold taken, each letting go and each compaction, in the order they happened.
  const order: string[] = []
  // A Mac with no claude.ai login unless a test logs it in (#815).
  const files: Record<string, string> = { [`${'/Users'}/x/.claude.json`]: '{}' }
  const toasts: string[] = []
  const logs: string[] = []
  const debug: string[] = []
  const compacts: number[] = []
  // Each prompt the mod submitted to this session (#2082), and where the session then stood: how
  // many compactions had run by then.
  const prompts: { text: string; afterCompacts: number }[] = []
  const runs: string[][] = []
  const polls: { argv: string[]; env?: Record<string, string> }[] = []
  mock.env(on, { HOME: `${'/Users'}/x` })
  const clock = mock.clock(on, { now: T0 })
  on('fs.write', ($, e) => {
    // Refused with the disk's reason, which is how a failed write reaches the mod.
    if (w.writeFails) return { deny: w.writeFails } as never
    // A folder that could not be made has nothing to write into.
    if (w.mkdirFails) return { deny: `ENOENT: no such file or directory, open '${e.path}'` } as never
    files[e.path] = e.text
    return { value: undefined }
  })
  // The Mac's login file, which a test rewrites to log the Mac in to another account mid session.
  on('fs.exists', ($, e) => ({ value: e.path in files }) as never)
  on('fs.read', ($, e) => {
    const text = files[e.path]
    if (text === undefined) return { deny: `ENOENT: no such file or directory, open '${e.path}'` } as never
    return { value: text } as never
  })
  // When each file was last written, which the compact tool judges a handoff note by (#2025): a
  // file not named here was written at T0.
  const mtimes: Record<string, number> = {}
  on('fs.stat', ($, e) => {
    const text = files[e.path]
    if (text === undefined) return { deny: `ENOENT: no such file or directory, stat '${e.path}'` } as never
    return { value: { kind: 'file', size: text.length, mtimeMs: mtimes[e.path] ?? T0, isLink: false } } as never
  })
  // The tools the status bar offers the model (#2025), as Claude Code lists them.
  const tools: { name: string; description: string; inputSchema: unknown }[] = []
  on('tool.register', ($, e) => {
    tools.push({ name: e.name, description: e.description, inputSchema: e.inputSchema })
    return { value: { tool: `mcp__status-bar__${e.name}` } } as never
  })
  on('process.run', ($, e) => {
    runs.push([...e.argv])
    const [cmd, ...rest] = e.argv
    const r = (exitCode: number, stdout = '', stderr = '') => ({ value: { exitCode, stdout, stderr, isStdoutTruncated: false, isStderrTruncated: false } })
    const answer = (got: Run | 'throws') => {
      if (got === 'throws') throw new Error('git did not answer within 10 seconds')
      return r(got.exitCode, got.stdout, got.stderr)
    }
    if (cmd === 'bash' && rest[0] === `${'/Users'}/x/.claude/hooks/lib/gh-poll.sh`) {
      polls.push({ argv: [...e.argv], ...(e.init?.env ? { env: { ...e.init.env } } : {}) })
      if (rest[1] === 'take') return answer(w.poll.take)
      if (rest[1] === 'next') return r(0, `${w.poll.next(rest[2] as string, rest[3] as string)}\n`)
      if (rest[1] === 'failed') return answer(w.poll.failed)
      if (rest[1] === 'answered') return r(0, 'ok\n')
    }
    if (cmd === '__modkit' && rest[0] === 'isDans') {
      const origin = (JSON.parse(rest[1] as string) as { origin?: { kind?: string } }).origin
      // A mod-kit that cannot answer, as one mid reload might.
      if (origin?.kind === 'kit-unanswered') return r(1, '', 'mod-kit is not loaded')
      return r(0, JSON.stringify(isDans(origin)))
    }
    if (cmd === '__modkit' && (rest[0] === 'hold' || rest[0] === 'release')) {
      const fails = rest[0] === 'hold' ? w.holdFails : w.releaseFails
      if (fails) return r(1, '', fails)
      order.push(`${rest[0]} ${rest[1]}`)
      return r(0)
    }
    if (cmd === 'mkdir') return w.mkdirFails ? r(1, '', w.mkdirFails) : r(0)
    if (cmd === 'mv') {
      const [a, b] = rest.filter(x => !x.startsWith('-'))
      files[b as string] = files[a as string] as string
      delete files[a as string]
      return r(0)
    }
    if (cmd === 'rm') {
      for (const f of rest.filter(x => !x.startsWith('-'))) delete files[f]
      return r(0)
    }
    if (cmd === 'git' && rest.includes('remote')) return w.remote ? answer(w.remote) : r(0, w.remotes)
    if (cmd === 'git' && rest.includes('rev-list')) return w.revList ? answer(w.revList) : r(0, w.unpushed)
    if (cmd === 'gh') return r(w.gh.exitCode, w.gh.stdout, w.gh.stderr)
    return r(1, '', 'unexpected')
  })
  // Claude Code sending a model request: it answers at once with nothing.
  on('turn.step', async function* ($, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: 'end_turn', usage: null } as never
  })
  // A turn beginning, just before its first model request (#2726).
  on('turn.start', ($, e) => ({ turnId: e.turnId }) as never)
  on('session.id', () => ({ value: w.sessionId }) as never)
  on('session.root', () => ({ value: '/repo' }) as never)
  on('session.usage', () => ({ value: { startedAt: T0, context: { window: w.window, percent: w.usage, ...(w.tokens === undefined ? {} : { tokens: w.tokens }) }, rateLimits: [] } }) as never)
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.end', ($, e) => ({ sessionId: e.sessionId }) as never)
  on('session.measure', ($, e) => ({ changed: e.changed }) as never)
  on('session.compact', () => {
    compacts.push(1)
    order.push('compact')
    return w.compact() as never
  })
  on('turn.complete', ($, e) => ({ text: e.answer }) as never)
  // The rows a compaction keeps at its end (#2082), which a test raises itself.
  on('session.append', ($, e, next) => next(e))
  on('prompt.submit', ($, e) => {
    prompts.push({ text: e.text, afterCompacts: compacts.length })
    return w.submit(e.text) as never
  })
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    const l = e as { text?: string; to?: string }
    ;(l.to === 'debug' ? debug : logs).push(String(l.text))
    return { value: undefined } as never
  })
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine band</Text>
  })
  return { w, files, mtimes, tools, toasts, logs, debug, compacts, prompts, runs, polls, clock, order }
}

const start = async ($: { session: { start: (e: never) => Promise<unknown> } }, clock: { settle: () => Promise<void> }) => {
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
  await clock.settle()
}
const turn = ($: { turn: { complete: (e: never) => Promise<unknown> } }) =>
  $.turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer' } as never)
// A turn starting, main's unless a subagent's id is given: its first model request goes out with it.
// The bar hears a request by the turn's start and by the rows stored before the next one (#2726),
// never by the request itself, whose stream it no longer carries.
const step = async ($: unknown, clock: { settle: () => Promise<void> }, agentId?: string) => {
  await ($ as { turn: { start: (e: never) => Promise<unknown> } }).turn.start({ text: '', turnId: 't', ...(agentId ? { agentId } : {}) } as never)
  await clock.settle()
}
// One row stored in a conversation by the door Claude Code names, main's unless a subagent's id is
// given: a tool's result, a hook's context, a block of a response.
let keptCount = 0
const kept = async ($: unknown, clock: { settle: () => Promise<void> }, door: string, agentId?: string) => {
  const message = door === 'response'
    ? { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: 'ok' }] }
    : { type: 'user', role: 'user', content: [{ type: 'text', text: 'ok' }] }
  await ($ as { session: { append: (e: never) => Promise<unknown> } }).session.append({ door, origin: { kind: 'engine' }, uuid: `kept-${++keptCount}`, message, ...(agentId ? { agentId } : {}) } as never)
  await clock.settle()
}
// A model request after a tool call: the tool's result is stored, then the request goes out.
const toolResult = ($: unknown, clock: { settle: () => Promise<void> }, agentId?: string) => kept($, clock, 'tool-result', agentId)
const cacheIn = (files: Record<string, string>) => (JSON.parse(files[`${DIR}/s1.json`] as string) as { cacheExpiresAt: number | null }).cacheExpiresAt
const measure = ($: { session: { measure: (e: never) => Promise<unknown> } }, percent: number, size?: { tokens: number; window: number }) =>
  $.session.measure({ context: { window: size?.window ?? 200_000, percent, ...(size ? { tokens: size.tokens } : {}) }, rateLimits: [], changed: ['context'] } as never)
const COLD_SOON = 'cache goes cold in 4m: send any message to keep it warm'
const WARNED = 'The prompt cache goes cold in 5 minutes: send any message to keep it warm.'

const band = { plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false, isWorking: false, maxRows: 20, bodyColumns: 120, scroll: { offset: 0, bodyRows: 20 }, view: {} } } as never
type Ui = { findAll: (q: { type: string }) => Promise<{ text: string; children: unknown[] }[]>; find: (q: object) => Promise<{ props: Record<string, unknown> } | undefined> }
// The band as lines of text: each row's leaf Texts joined.
const shown = async (ui: Ui) => (await ui.findAll({ type: 'Text' })).filter(t => t.children.every(c => typeof c === 'string')).map(t => t.text).join('')

const PR_FAILING = JSON.stringify({ number: 636, state: 'OPEN', statusCheckRollup: [{ status: 'COMPLETED', conclusion: 'FAILURE' }] })
const PR_RUNNING = JSON.stringify({ number: 649, state: 'OPEN', statusCheckRollup: [{ status: 'IN_PROGRESS' }] })

test('nothing needing a look: the band is left to Claude Code', { plugins: [modKit] }, async ($, on) => {
  const { clock } = world(on)
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

test('a failing PR and unpushed commits make the amber line, most urgent first', withKit, async ($, on) => {
  const { clock } = world(on, { unpushed: '2\n', gh: { exitCode: 0, stdout: PR_FAILING, stderr: '' } })
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('PR #636 checks failing | 2 unpushed commits')
  expect((await ui.find({ type: 'Text', text: 'PR #636 checks failing' }))?.props).toMatchObject({ color: 'warning' })
  await ui.unmount()
})

test('a refresh that fails keeps the PR as last read, with its age, never blank (L682)', withKit, async ($, on) => {
  const { w, clock } = world(on, { gh: { exitCode: 0, stdout: PR_RUNNING, stderr: '' } })
  await start($, clock)
  w.gh = { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' }
  await clock.advance(12 * MIN)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('PR #649 checks running, as of 12m ago')
  // Once a refresh succeeds again the age goes.
  w.gh = { exitCode: 0, stdout: PR_RUNNING, stderr: '' }
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('PR #649 checks running')
  await ui.unmount()
})

test('a branch with no PR, or one whose checks pass, shows no PR item', withKit, async ($, on) => {
  const { w, clock } = world(on, { gh: { exitCode: 0, stdout: PR_FAILING, stderr: '' } })
  await start($, clock)
  w.gh = { exitCode: 1, stdout: '', stderr: 'no pull requests found for branch "x"' }
  // Checks that have finished are asked about again after the idle wait, not the next minute (#1014).
  await clock.advance(10 * MIN)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('engine band')
  w.gh = { exitCode: 0, stdout: JSON.stringify({ number: 1, state: 'OPEN', statusCheckRollup: [{ status: 'COMPLETED', conclusion: 'SUCCESS' }] }), stderr: '' }
  await clock.advance(10 * MIN)
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

// How often GitHub is asked about the branch's PR (#1014). Every ask spends from the GraphQL
// allowance every session on the Mac shares, and an open session asked once a minute whether or not
// anything could have changed: an idle session sitting on main spent 60 points an hour saying nothing.
const ghAsks = (runs: string[][]) => runs.filter(r => r[0] === 'gh').length

test('with no PR on the branch, GitHub is asked again after ten minutes, not every minute (#1014)', withKit, async ($, on) => {
  const { clock, runs } = world(on)
  await start($, clock)
  expect(ghAsks(runs)).toBe(1)
  await clock.advance(9 * MIN)
  expect(ghAsks(runs)).toBe(1)
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(2)
})

test('a PR whose checks are running is still read every minute, so the band follows them (#1014)', withKit, async ($, on) => {
  const { w, clock, runs } = world(on, { gh: { exitCode: 0, stdout: PR_RUNNING, stderr: '' } })
  await start($, clock)
  await clock.advance(3 * MIN)
  expect(ghAsks(runs)).toBe(4)
  // Once they finish, the next ask waits the idle ten minutes.
  w.gh = { exitCode: 0, stdout: PR_FAILING, stderr: '' }
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(5)
  await clock.advance(9 * MIN)
  expect(ghAsks(runs)).toBe(5)
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(6)
})

test('an ask GitHub does not answer is tried again the next minute, not after the idle wait (#1014)', withKit, async ($, on) => {
  const { w, clock, runs } = world(on, { gh: { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' } })
  await start($, clock)
  expect(ghAsks(runs)).toBe(1)
  w.gh = { exitCode: 0, stdout: PR_FAILING, stderr: '' }
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(2)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('PR #636 checks failing')
  await ui.unmount()
  // Answered, it waits the idle ten minutes again.
  await clock.advance(9 * MIN)
  expect(ghAsks(runs)).toBe(2)
})

test("a turn's end asks about the PR at once, whatever the wait, since the turn may have pushed or opened one (#1014)", withKit, async ($, on) => {
  const { w, clock, runs } = world(on)
  await start($, clock)
  await clock.advance(2 * MIN)
  expect(ghAsks(runs)).toBe(1)
  w.gh = { exitCode: 0, stdout: PR_FAILING, stderr: '' }
  await turn($)
  await clock.settle()
  expect(ghAsks(runs)).toBe(2)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('PR #636 checks failing')
  await ui.unmount()
})

// The one polling policy (hooks/lib/gh-poll.sh, #1482). On 2026-10-22 GitHub's burst limit refused
// every session on the account for about 40 minutes while one session's loops polled at once. The
// status bar's read of a PR whose checks run is one of those loops, so it asks the library, through
// mod-kit's ghpoll.ts, whether a look may be made and how long to wait after one, as the session.
const PR_ONE_DONE = JSON.stringify({ number: 649, state: 'OPEN', statusCheckRollup: [{ status: 'IN_PROGRESS' }, { status: 'COMPLETED', conclusion: 'SUCCESS' }] })
const OK = { exitCode: 0, stdout: 'ok\n', stderr: '' }
const nexts = (polls: { argv: string[] }[]) => polls.filter(p => p.argv[2] === 'next').map(p => p.argv.slice(3))

test('while checks run and nothing on the PR changes, it is read as the polling policy spaces it, and a change brings it back to a minute (#1482)', withKit, async ($, on) => {
  const { w, clock, runs, polls } = world(on, { gh: { exitCode: 0, stdout: PR_RUNNING, stderr: '' } })
  w.poll.next = (_wait, changed) => (changed === '1' ? '60' : '120')
  await start($, clock)
  expect(ghAsks(runs)).toBe(1)
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(2)
  // Unchanged: the policy said two minutes.
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(2)
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(3)
  // A check finishes: a change, so the next read comes a minute after it.
  w.gh = { exitCode: 0, stdout: PR_ONE_DONE, stderr: '' }
  await clock.advance(2 * MIN)
  expect(ghAsks(runs)).toBe(4)
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(5)
  expect(nexts(polls).slice(0, 4)).toEqual([['60', '1'], ['60', '0'], ['120', '0'], ['120', '1']])
})

test("a look the policy holds, for a rate limit or the session's cap, is not made, a turn end's included, and is made once free (#1482)", withKit, async ($, on) => {
  const { w, clock, runs } = world(on)
  w.poll.take = { exitCode: 0, stdout: 'wait\tpause\t300\tGitHub said to wait 300s (Retry-After)\n', stderr: '' }
  await start($, clock)
  expect(ghAsks(runs)).toBe(0)
  await turn($)
  await clock.settle()
  expect(ghAsks(runs)).toBe(0)
  w.poll.take = OK
  await clock.advance(MIN)
  expect(ghAsks(runs)).toBe(1)
})

test("each look is the session's: the policy is asked as this session, and an answer and a refusal are both handed back (#1482)", withKit, async ($, on) => {
  const limited = 'gh: API rate limit exceeded for user ID 241846707. (HTTP 403)'
  const { w, clock, polls } = world(on, { gh: { exitCode: 1, stdout: '', stderr: limited } })
  w.poll.failed = { exitCode: 0, stdout: 'paused\t60\ta burst limit\n', stderr: '' }
  await start($, clock)
  expect(polls[0]?.argv).toEqual(['bash', `${'/Users'}/x/.claude/hooks/lib/gh-poll.sh`, 'take', String(T0 / SEC)])
  expect(polls[0]?.env).toEqual({ CLAUDE_CODE_SESSION_ID: 's1' })
  expect(polls.find(p => p.argv[2] === 'failed')?.argv.slice(3)).toEqual([String(T0 / SEC), limited])
  w.gh = { exitCode: 0, stdout: PR_FAILING, stderr: '' }
  await clock.advance(MIN)
  expect(polls.some(p => p.argv[2] === 'answered')).toBe(true)
})

test('a polling policy that cannot be asked never stops the read, and is said once in the debug log (#1482)', withKit, async ($, on) => {
  const { w, clock, runs, debug } = world(on)
  w.poll.take = { exitCode: 127, stdout: '', stderr: `bash: ${'/Users'}/x/.claude/hooks/lib/gh-poll.sh: No such file or directory` }
  await start($, clock)
  expect(ghAsks(runs)).toBe(1)
  await clock.advance(10 * MIN)
  expect(ghAsks(runs)).toBe(2)
  expect(debug.filter(l => l.includes('gh-poll.sh')).length).toBe(1)
})

test('a repository with no remote has nothing to push to, so no unpushed item', withKit, async ($, on) => {
  const { clock, runs } = world(on, { remotes: '', unpushed: '40\n' })
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('engine band')
  expect(runs.some(r => r.includes('rev-list'))).toBe(false)
  await ui.unmount()
})

test('context above 70% brings the Compact row, which compacts when pressed, and goes once context falls', withKit, async ($, on) => {
  const { clock, compacts, toasts } = world(on)
  await start($, clock)
  await measure($, 74)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('context 74% ')
  expect((await ui.find({ type: 'Button', key: 'status-bar:compact' }))?.props).toMatchObject({ label: 'Compact' })
  await (ui as unknown as { press: (t: object) => Promise<unknown> }).press({ key: 'status-bar:compact' })
  // The press is taken at once and the compact runs just after, outside a noun's 10 s (#939).
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual([])
  await measure($, 20)
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

// #939, Dan 2026-10-08: "ctx 71% [ Compact ]" did nothing when clicked in Apple Terminal. Where a
// click cannot land mod-kit draws a button's instead text, so Compact says what to type, the
// command that does the same.
test('the Compact button carries "type: /compact" for where a click cannot land', withKit, async ($, on) => {
  const { clock } = world(on)
  const published: string[] = []
  on('state.set', async ($, e, next) => {
    const w = e as unknown as { plugin?: string; key?: string; value?: unknown }
    if (w.plugin === 'mod-kit' && w.key === 'band') published.push(JSON.stringify(w.value))
    return next(e)
  })
  await start($, clock)
  await measure($, 74)
  const rows = JSON.parse(published[published.length - 1] ?? '[]') as { lines: Record<string, unknown>[][] }[]
  const button = rows.flatMap(r => r.lines.flat()).find(p => p.button === 'compact')
  expect(button).toEqual({ button: 'compact', label: 'Compact', instead: [{ text: 'type: ', dim: true }, { text: '/compact' }] })
})

test('a Compact that does not run says why in a toast, rather than nothing', withKit, async ($, on) => {
  const { clock, toasts, w } = world(on, { compact: () => ({ skip: 'Not enough messages to compact.' }) })
  await start($, clock)
  await measure($, 90)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(toasts).toEqual(['Compact did not run: Not enough messages to compact.'])
  w.compact = () => {
    throw new Error('compaction failed')
  }
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  // A compaction that throws is still said, with whatever reason reached the mod.
  expect(toasts).toHaveLength(2)
  expect(toasts[1]).toMatch(/^Compact did not run: \S/)
  await ui.unmount()
})

// #2100: a reload of the status bar while its Compact runs would drop the wait for its end, so the
// Compact holds mod-kit's reload of it back for as long as it runs, and lets go once it is over,
// whether it ran, was skipped or threw.
const HELD = `hold ${JSON.stringify({ mod: 'status-bar', id: 'compact', what: 'the Compact it started', ms: 10 * 60_000 })}`
const LET_GO = `release ${JSON.stringify({ mod: 'status-bar', id: 'compact' })}`
test('a Compact holds back a reload of the status bar while it runs, and lets go once it is over, run, skipped or thrown (#2100)', withKit, async ($, on) => {
  const { clock, order, w } = world(on)
  await start($, clock)
  await measure($, 90)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(order).toEqual([HELD, 'compact', LET_GO])
  w.compact = () => ({ skip: 'Not enough messages to compact.' })
  await measure($, 90)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  w.compact = () => {
    throw new Error('compaction failed')
  }
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(order).toEqual([HELD, 'compact', LET_GO, HELD, 'compact', LET_GO, HELD, 'compact', LET_GO])
  await ui.unmount()
})

test('a hold or a letting go mod-kit refuses is said in the debug log, and the Compact still runs as before (#2100)', withKit, async ($, on) => {
  const { clock, compacts, toasts, debug, order, w } = world(on, { holdFails: 'mod-kit is not loaded' })
  await start($, clock)
  await measure($, 90)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual([])
  expect(debug.filter(d => d.includes('mod-kit is not loaded'))).toEqual([
    // #2132: said in the words of mod-kit's held.ts, the one way every mod holds a reload back.
    'status-bar: could not hold back a reload while it waits on the Compact it started, so one now would drop that wait (mod-kit is not loaded)',
  ])
  w.holdFails = ''
  w.releaseFails = 'mod-kit is not loaded'
  await measure($, 90)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(2)
  expect(toasts).toEqual([])
  // A hold never taken is not let go of; the one taken at the second press could not be.
  expect(order).toEqual(['compact', HELD, 'compact'])
  expect(debug.filter(d => d.includes('let go'))).toEqual([
    'status-bar: could not let go of its hold on a reload while it waited on the Compact it started; it lapses by itself within 10 minutes (mod-kit is not loaded)',
  ])
  await ui.unmount()
})

// #1278, Dan 2026-10-16: "the compact mod can't be clicked unless the session is totally stopped. it
// errors if claude is saying something." Claude Code refuses a compaction while a turn runs (its
// types: $.session.compact "rejects while a turn runs"), so a press then is queued, shown on the
// row with Cancel, and run once the turn ends; a queued one that then fails still says so.
const busy = (w: { compact: () => unknown }) => {
  w.compact = () => {
    throw new Error('a turn is running')
  }
}
test('Compact pressed while Claude is working is queued, shown, and runs when the turn ends (#1278)', withKit, async ($, on) => {
  const { clock, compacts, toasts, w } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await step($, clock)
  const idle = w.compact
  busy(w)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(0)
  expect(toasts).toEqual([])
  expect(await shown(ui as never)).toBe('context 80% Compact queued, runs when this reply ends ')
  expect((await ui.find({ type: 'Button', key: 'status-bar:compact-cancel' }))?.props).toMatchObject({ label: 'Cancel' })
  w.compact = idle
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual([])
  await ui.unmount()
})

// #2025: a session past the context line (#1960) writes its handoff note, then queues the same
// Compact the row queues, since a model cannot type /compact itself; in an unattended /goal run
// nothing else would compact until Dan came back. Main session only, and only once the note is there.
// #2490: in the session's notes folder, which a restart of the Mac cannot clear, never the scratchpad.
const NOTE = `${'/Users'}/x/.claude/state/session-notes/-repo/s1/handoff.md`
// Where the note was kept before #2490, which a session mid stretch may still pass once.
const LEGACY = '/private/tmp/claude-501/-repo/s1/scratchpad/handoff.md'
type Called = { deny?: string; text?: string; result?: unknown; isError?: boolean }
const queueCompact = ($: unknown, input: Record<string, unknown> = {}) =>
  ($ as { tool: { call: (i: never) => Promise<Called> } }).tool.call({ tool: 'mcp__status-bar__queue_compact', note: NOTE, ...input } as never)
const refusal = (r: Called) => r.deny ?? (r.isError ? r.text : undefined)

test('the compact tool is offered to the model, naming where the handoff note must be (#2025)', withKit, async ($, on) => {
  const { clock, tools } = world(on)
  await start($, clock)
  const tool = tools.find(t => t.name === 'queue_compact')
  expect(tool?.description).toContain('handoff.md')
  // #2490: the notes folder, said with why: the scratchpad is emptied by a restart.
  expect(tool?.description).toContain('.claude/state/session-notes/')
  expect(tool?.description).toContain('restart')
})

// #2490: on 2026-11-09 a restart of the work MacBook emptied /private/tmp and a session's handoff
// note with it. A session that wrote its note in the scratchpad before the switch has it carried into
// its notes folder once, never lost, and is then carried on from the copy a restart cannot clear.
test('a note still in the scratchpad is copied into the notes folder once, and the session carries on from the copy (#2490)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  files[LEGACY] = 'Next: push the branch.'
  mtimes[LEGACY] = clock.now()
  const r = await queueCompact($, { note: LEGACY })
  expect(refusal(r)).toBeUndefined()
  expect(files[NOTE]).toBe('Next: push the branch.')
  expect(files[LEGACY]).toBe('Next: push the branch.')
  expect(String(r.result)).toContain(`${NOTE} holds what you decided`)
  expect(String(r.result)).toContain(`copied from ${LEGACY}`)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  await compactEnds($)
  await clock.advance(10 * SEC)
  expect(prompts[0]?.text).toContain(`Read your handoff note at ${NOTE}`)
})

test('a scratchpad note is never copied over a note already in the notes folder (#2490)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  files[LEGACY] = 'Old decisions.'
  mtimes[LEGACY] = clock.now()
  files[NOTE] = 'Newer decisions.'
  mtimes[NOTE] = clock.now()
  const why = refusal(await queueCompact($, { note: LEGACY }))
  expect(why).toContain(NOTE)
  expect(why).toContain(LEGACY)
  expect(files[NOTE]).toBe('Newer decisions.')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

test('a notes folder that cannot be made refuses the copy with its reason, and nothing is queued (#2490)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, w } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  files[LEGACY] = 'Next: push the branch.'
  mtimes[LEGACY] = clock.now()
  w.mkdirFails = `mkdir: ${'/Users'}/x/.claude/state: Permission denied`
  const why = refusal(await queueCompact($, { note: LEGACY }))
  expect(why).toContain('Permission denied')
  expect(files[NOTE]).toBeUndefined()
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

test("a note in another session's notes folder is refused, naming this session's (#2490)", withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  await step($, clock)
  const other = `${'/Users'}/x/.claude/state/session-notes/-repo/s2/handoff.md`
  files[other] = 'Someone else.'
  mtimes[other] = clock.now()
  const why = refusal(await queueCompact($, { note: other }))
  expect(why).toContain('/s1/')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

test('a note path climbing out of the notes folder with . or .. is refused (#2490)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  for (const key of ['..', '.']) {
    const out = `${'/Users'}/x/.claude/state/session-notes/${key}/s1/handoff.md`
    files[out] = 'Outside.'
    mtimes[out] = clock.now()
    expect(refusal(await queueCompact($, { note: out }))).toContain(`not ${out}`)
  }
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

test('with no handoff note the compact tool refuses, and nothing is queued or run (#2025)', withKit, async ($, on) => {
  const { clock, compacts } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  await step($, clock)
  const r = await queueCompact($)
  expect(refusal(r)).toContain(`No handoff note at ${NOTE}`)
  expect(await shown(ui as never)).not.toContain('Compact queued')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
  await ui.unmount()
})

test('a subagent is refused even with the note written: it hands back instead (#2025)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  await step($, clock)
  files[NOTE] = 'Decisions so far.'
  mtimes[NOTE] = T0
  const r = await queueCompact($, { agentId: 'sub-1' })
  expect(refusal(r)).toContain('hand back')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

test('with the note written, the compact tool queues the Compact, shown on the row, run when the reply ends (#2025)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, toasts } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  await step($, clock)
  await clock.advance(MIN)
  files[NOTE] = 'Decisions so far.'
  mtimes[NOTE] = T0 + MIN
  const r = await queueCompact($)
  expect(refusal(r)).toBeUndefined()
  expect(String(r.result)).toContain('Compact queued')
  expect(await shown(ui as never)).toBe('context 80% Compact queued, runs when this reply ends ')
  expect(compacts).toHaveLength(0)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual([])
  await ui.unmount()
})

test("a guard's refusal through mod-kit's screen is the compact tool's answer, and nothing is queued (#2025)", withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  on('state.get', ($, e, next) => ((e as { key?: string }).key === 'screenRefuses' ? ({ value: { value: 'a guard refused this call' } } as never) : next(e)))
  await start($, clock)
  await step($, clock)
  files[NOTE] = 'Decisions so far.'
  mtimes[NOTE] = T0
  expect(refusal(await queueCompact($))).toBe('a guard refused this call')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

// #2082, Slate 2026-11-02: a compact the session queued ran at the reply's end, and then nothing
// happened until Dan typed ("the compact hook seems to stop all of your progress"). So once that
// compact has run, the session is sent one prompt to read its handoff note and carry on; the
// button's Compact is Dan's, pressed with him there, and sends none.
type TestClock = { now: () => number; advance: (ms: number) => Promise<void>; settle: () => Promise<void> }
const queueWithNote = async ($: unknown, clock: TestClock, files: Record<string, string>, mtimes: Record<string, number>) => {
  await step($, clock)
  await clock.advance(SEC)
  files[NOTE] = 'Next: push the branch, open the PR.'
  mtimes[NOTE] = clock.now()
  const r = await queueCompact($)
  expect(refusal(r)).toBeUndefined()
}
const CARRY_ON = `Read your handoff note at ${NOTE}`

test('a compact the session queued that runs is followed by one prompt to read the handoff note and carry on (#2082)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts, toasts } = world(on)
  await start($, clock)
  await queueWithNote($, clock, files, mtimes)
  expect(prompts).toEqual([])
  // The turn's end raised twice over, as a reload or a second listener could: one compact, one prompt.
  await Promise.all([turn($), turn($)])
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(prompts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(CARRY_ON)
  expect(prompts[0]?.text).toContain('next steps')
  // Sent once the compaction had run, so it lands in the conversation that carries on from the summary.
  expect(prompts[0]?.afterCompacts).toBe(1)
  expect(toasts).toEqual([])
  // The reply that prompt starts ends too, with nothing queued: no second compact, no second prompt.
  await step($, clock)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(prompts).toHaveLength(1)
})

test('a compact the session queued that is skipped or throws sends no prompt, and says why in a toast as before (#2082)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts, toasts, w } = world(on)
  await start($, clock)
  w.compact = () => ({ skip: 'Not enough messages to compact.' })
  await queueWithNote($, clock, files, mtimes)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual(['Compact did not run: Not enough messages to compact.'])
  busy(w)
  await queueWithNote($, clock, files, mtimes)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(2)
  expect(toasts).toHaveLength(2)
  expect(toasts[1]).toMatch(/^Compact did not run: \S/)
  expect(prompts).toEqual([])
})

test("the button's Compact, run at once or queued for the reply's end, sends no prompt (#2082)", withKit, async ($, on) => {
  const { clock, compacts, prompts, w } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(1)
  // A compaction takes the context reading with it (#1421), so the row comes back with the next one.
  await measure($, 80)
  await step($, clock)
  const idle = w.compact
  busy(w)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  w.compact = idle
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(2)
  expect(prompts).toEqual([])
  await ui.unmount()
})

test('a compact the session queued that Dan cancelled, or a /clear dropped, sends no prompt, nor does his next press (#2082)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await queueWithNote($, clock, files, mtimes)
  await press({ key: 'status-bar:compact-cancel' })
  await clock.settle()
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
  // A press afterwards is Dan's own Compact, not the one the session queued.
  await step($, clock)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  await queueWithNote($, clock, files, mtimes)
  await $.session.end({ sessionId: 's1', reason: 'clear' } as never)
  await clock.settle()
  await measure($, 80)
  await step($, clock)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(2)
  expect(prompts).toEqual([])
  await ui.unmount()
})

test('the prompt to carry on is kept across a reload of the mod in the middle of the turn (#2082, as #1703)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts } = world(on)
  await start($, clock)
  await queueWithNote($, clock, files, mtimes)
  await start($, clock)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(prompts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(CARRY_ON)
})

test('a prompt to carry on that the session refuses, or that fails, is said in a toast, so Dan knows the work has stopped (#2082)', withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  await start($, clock)
  w.submit = () => ({ drop: 'held by a guard' })
  await queueWithNote($, clock, files, mtimes)
  await turn($)
  await clock.settle()
  expect(prompts).toHaveLength(1)
  expect(toasts).toEqual(['Compacted, but the session could not be told to carry on (held by a guard): type "carry on" to start it again.'])
  w.submit = () => {
    throw new Error('the session has ended')
  }
  await queueWithNote($, clock, files, mtimes)
  await turn($)
  await clock.settle()
  expect(prompts).toHaveLength(2)
  expect(toasts).toHaveLength(2)
  expect(toasts[1]).toMatch(/^Compacted, but the session could not be told to carry on \(\S/)
})

// #2082 reopened, 2026-11-02 at 7:40 PM ET: the session queued a Compact, and mod-kit's reload at
// the reply's end touched this mod, which Claude Code reloaded 31 s into the 45 s compaction. A
// reload cancels every wait of the copy it replaces (its types: "a hot reload of the plugin cancels
// its pending waits with the old environment"), so the copy that started the Compact never heard it
// finish: no prompt to carry on, and no toast. Modelled here as a Compact that never answers the copy
// that started it, a second session.start over the same $.state, then the rows Claude Code keeps at
// every compaction's end (its boundary notice and its summary, by the compaction door of
// session.append), which reach whichever copy is running then. Not the PostCompact or compact
// SessionStart settings hooks: Claude Code's security default sends every classic event past the
// tier mods load in (#875, tools/check-mods.sh), so they reach a mod only while the managed settings
// file is in place.
const appendRow = async ($: unknown, row: Record<string, unknown>) => {
  try {
    await ($ as { session: { append: (e: never) => Promise<unknown> } }).session.append(row as never)
  } catch (err) {
    if (!/no implementation for session.append/.test(String(err))) throw err
  }
}
let rowCount = 0
const boundaryKept = ($: unknown, extra: Record<string, unknown> = {}) =>
  appendRow($, {
    door: 'compaction',
    origin: { kind: 'engine' },
    uuid: `boundary-${++rowCount}`,
    message: { type: 'system', name: 'compact_boundary', content: [{ type: 'text', text: 'Conversation compacted' }] },
    ...extra,
  })
const summaryKept = ($: unknown, extra: Record<string, unknown> = {}) =>
  appendRow($, {
    door: 'compaction',
    origin: { kind: 'engine' },
    uuid: `summary-${++rowCount}`,
    message: { type: 'user', role: 'user', isMeta: true, content: [{ type: 'text', text: 'summary' }] },
    ...extra,
  })
const compactEnds = async ($: unknown, extra: Record<string, unknown> = {}) => {
  await boundaryKept($, extra)
  await summaryKept($, extra)
}
const reloadDuringCompact = async ($: unknown, clock: TestClock, w: World, files: Record<string, string>, mtimes: Record<string, number>) => {
  await start($ as never, clock)
  await queueWithNote($, clock, files, mtimes)
  w.compact = () => never()
  await turn($ as never)
  await clock.settle()
  await start($ as never, clock)
}

test('a reload in the middle of the compaction the session queued still sends one prompt to carry on, once it has finished (#2082)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts, toasts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  expect(compacts).toHaveLength(1)
  // A reload with no compaction finished sends nothing, however long it waits for one.
  await clock.advance(MIN)
  expect(prompts).toEqual([])
  // Nor does a subagent's compaction ending meanwhile, which compacts only its own conversation.
  await compactEnds($, { agentId: 'a1' })
  await clock.advance(MIN)
  expect(prompts).toEqual([])
  expect(cacheIn(files)).not.toBeNull()
  await compactEnds($)
  await clock.advance(10 * SEC)
  expect(prompts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(CARRY_ON)
  expect(toasts).toEqual([])
  // The copy running when it ended also resets the cache clock, which the copy it replaced cannot.
  expect(cacheIn(files)).toBeNull()
  // Neither a row the compaction keeps after it nor a later reload sends it again.
  await summaryKept($)
  await start($, clock)
  await clock.advance(20 * MIN)
  expect(prompts).toHaveLength(1)
  expect(toasts).toEqual([])
})

test('the prompt to carry on is sent exactly once across two reloads around the end of the compaction (#2082)', withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await compactEnds($)
  // A second reload before the first copy sent it: the copy running now sends it, and only once.
  await start($, clock)
  await clock.settle()
  expect(prompts).toHaveLength(1)
  await summaryKept($)
  await compactEnds($)
  await clock.advance(20 * MIN)
  expect(prompts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(CARRY_ON)
  expect(toasts).toEqual([])
})

test("either row a compaction keeps at its end is enough on its own (#2082)", withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await summaryKept($)
  await clock.advance(10 * SEC)
  expect(prompts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(CARRY_ON)
})

test("a compaction's boundary row alone is enough too (#2082)", withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await boundaryKept($)
  await clock.advance(10 * SEC)
  expect(prompts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(CARRY_ON)
})

test('a prompt to carry on that the session refuses after a reload is still said in a toast (#2082)', withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  w.submit = () => ({ drop: 'held by a guard' })
  await reloadDuringCompact($, clock, w, files, mtimes)
  await compactEnds($)
  await clock.advance(10 * SEC)
  expect(prompts).toHaveLength(1)
  expect(toasts).toEqual(['Compacted, but the session could not be told to carry on (held by a guard): type "carry on" to start it again.'])
})

test('a compaction the session queued that is never heard to finish is said after ten minutes, and sends nothing after (#2082)', withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await clock.advance(9 * MIN)
  expect(toasts).toEqual([])
  await clock.advance(MIN)
  expect(toasts).toEqual(['The Compact the session queued did not say it finished within 10 minutes, so the session was not told to carry on: type "carry on" to start it again.'])
  await compactEnds($)
  await clock.advance(MIN)
  expect(prompts).toEqual([])
  expect(toasts).toHaveLength(1)
})

// A prompt entering the session from where prompt.submit's origin says it came: Dan's Enter at the
// terminal ('composer'), his phone or the web ('bridge'), a subagent's hand-back ('task-notification').
const submitFrom = ($: unknown, kind: string, text: string, extra: Record<string, unknown> = {}) =>
  ($ as { prompt: { submit: (e: never) => Promise<unknown> } }).prompt.submit({ text, origin: { kind }, wait: false, ...extra } as never)
const carryOns = (prompts: { text: string }[]) => prompts.filter(p => p.text.includes(CARRY_ON))

test('a prompt Dan types once the session has started its Compact takes the place of the prompt to carry on (#2082)', withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await compactEnds($)
  await submitFrom($, 'composer', 'Leave the PR for now.')
  await step($, clock)
  await turn($)
  await clock.advance(20 * MIN)
  expect(carryOns(prompts)).toEqual([])
  expect(toasts).toEqual([])
})

test('a prompt Dan sends from his phone, or types while the compaction still runs, takes its place too; a slash command does not (#2082)', withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  // A command such as /context starts no turn of the work, so the prompt is still sent.
  await submitFrom($, 'composer', '/context', { command: { name: 'context', args: '' } })
  await compactEnds($)
  await clock.advance(10 * SEC)
  expect(carryOns(prompts)).toHaveLength(1)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await submitFrom($, 'bridge', 'Stop there.')
  await compactEnds($)
  await clock.advance(20 * MIN)
  expect(carryOns(prompts)).toHaveLength(1)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await submitFrom($, 'composer', 'Wait for me.')
  await clock.advance(MIN)
  await compactEnds($)
  await clock.advance(20 * MIN)
  expect(carryOns(prompts)).toHaveLength(1)
  expect(toasts).toEqual([])
})

// Live, 2026-11-02 at 9:40 PM ET: after a self queued Compact, a subagent's hand-back turn and a Stop
// hook's review turn both ran before the prompt to carry on. A turn neither of them Dan's must not
// drop it, or after a reload it is lost with no prompt and no toast.
test("a subagent's hand-back and a Stop hook's review turn before the prompt is sent do not take its place (#2082)", withKit, async ($, on) => {
  const { clock, files, mtimes, prompts, toasts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await compactEnds($)
  await clock.advance(2 * SEC)
  // The hand-back: a background task's notice, then the turn it starts.
  await submitFrom($, 'task-notification', '<task-notification>agent a1 finished</task-notification>')
  await step($, clock)
  await turn($)
  // The Stop hook's review: the turn carries on with no prompt of its own.
  await step($, clock)
  await turn($)
  await clock.advance(10 * SEC)
  expect(carryOns(prompts)).toHaveLength(1)
  await clock.advance(20 * MIN)
  expect(carryOns(prompts)).toHaveLength(1)
  expect(toasts).toEqual([])
})

test("a prompt mod-kit cannot say is Dan's leaves the prompt to carry on in place, and says why in the debug log (#2082)", withKit, async ($, on) => {
  const { clock, debug, files, mtimes, prompts, w } = world(on)
  await reloadDuringCompact($, clock, w, files, mtimes)
  await compactEnds($)
  await submitFrom($, 'kit-unanswered', 'Who sent this?')
  await clock.advance(10 * SEC)
  expect(carryOns(prompts)).toHaveLength(1)
  expect(debug.some(l => l.startsWith("status-bar: could not tell whether a prompt was Dan's own: ") && l.includes('mod-kit is not loaded'))).toBe(true)
})

test("a compaction's end sends nothing for the button's Compact, an automatic one in the middle of a turn, or a subagent's (#2082)", withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  await compactEnds($)
  await clock.advance(MIN)
  expect(prompts).toEqual([])
  // Queued but its turn still running: an automatic compaction then is not the one queued.
  await queueWithNote($, clock, files, mtimes)
  await compactEnds($)
  await compactEnds($, { agentId: 'a1' })
  await clock.advance(MIN)
  expect(prompts).toEqual([])
  // The queued one still runs at the turn's end, and is followed by its one prompt.
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(2)
  expect(prompts).toHaveLength(1)
  await compactEnds($)
  await clock.advance(MIN)
  expect(prompts).toHaveLength(1)
  await ui.unmount()
})

test('a note from before the last compaction, over an hour old, empty, or outside the notes folder is refused (#2025, #2490)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  files[NOTE] = 'Decisions from the last stretch.'
  mtimes[NOTE] = T0
  await clock.advance(MIN)
  await $.session.compact(compactEvent('auto'))
  await clock.settle()
  const ran = compacts.length
  await step($, clock)
  expect(refusal(await queueCompact($))).toContain('before this conversation was last compacted')
  await clock.advance(2 * HOUR)
  mtimes[NOTE] = T0 + 30 * MIN
  expect(refusal(await queueCompact($))).toContain('more than an hour ago')
  files[NOTE] = ''
  mtimes[NOTE] = T0 + 2 * HOUR
  expect(refusal(await queueCompact($))).toContain('is empty')
  files['/repo/handoff.md'] = 'Decisions.'
  mtimes['/repo/handoff.md'] = T0 + 2 * HOUR
  expect(refusal(await queueCompact($, { note: '/repo/handoff.md' }))).toContain('notes folder')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(ran)
})

// #2071: measured in a claude-config session's transcript (2026-11-02), a session called the tool with
// its note's path under handoff, the word the tool's own text uses for it, and was refused with a
// sentence that named no parameter, so it read the refusal as a fault in the path and the Compact
// was never queued. The path is judged exactly as before, under either name.
test('the note passed as handoff is taken and queued, and the carry on prompt names it (#2071)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  files[NOTE] = 'Next: push the branch.'
  mtimes[NOTE] = clock.now()
  const r = await queueCompact($, { note: undefined, handoff: NOTE })
  expect(refusal(r)).toBeUndefined()
  expect(String(r.result)).toContain(`${NOTE} holds what you decided`)
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(prompts[0]?.text).toContain(`Read your handoff note at ${NOTE}`)
})

test('a note passed as handoff is the one a reload in the middle of the compaction still names (#2071, #2082)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes, prompts, w } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  files[NOTE] = 'Next: push the branch.'
  mtimes[NOTE] = clock.now()
  // Passed padded, under handoff: the record a reload reads back holds the path as checked.
  expect(refusal(await queueCompact($, { note: undefined, handoff: ` ${NOTE} ` }))).toBeUndefined()
  w.compact = () => never()
  await turn($)
  await clock.settle()
  await start($, clock)
  expect(compacts).toHaveLength(1)
  await compactEnds($)
  await clock.advance(10 * SEC)
  expect(prompts).toHaveLength(1)
  // Trimmed as checked: a padded path would leave a doubled space either side of it.
  expect(prompts[0]?.text).toContain(`Read your handoff note at ${NOTE} and carry on`)
})

test('a scratchpad note is carried with or without /private in front (#2071, #2490)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(SEC)
  const bare = LEGACY.replace(/^\/private/, '')
  files[bare] = 'Next: push the branch.'
  mtimes[bare] = clock.now()
  expect(refusal(await queueCompact($, { note: bare }))).toBeUndefined()
  expect(files[NOTE]).toBe('Next: push the branch.')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
})

test('a call with no note names the parameter and what it was given; a wrong path under handoff is still refused (#2071)', withKit, async ($, on) => {
  const { clock, compacts, files, mtimes } = world(on)
  await start($, clock)
  await step($, clock)
  const none = refusal(await queueCompact($, { note: undefined, path: NOTE }))
  expect(none).toContain('as note')
  expect(none).toContain('this call passed path, and no note')
  // A blank note is no note, never reported as one passed.
  expect(refusal(await queueCompact($, { note: '  ' }))).not.toContain('passed note')
  files['/repo/handoff.md'] = 'Decisions.'
  mtimes['/repo/handoff.md'] = clock.now()
  expect(refusal(await queueCompact($, { note: undefined, handoff: '/repo/handoff.md' }))).toContain('not /repo/handoff.md')
  expect(refusal(await queueCompact($, { note: undefined, handoff: 'scratchpad/handoff.md' }))).toContain('not scratchpad/handoff.md')
  // Two different paths in one call: neither is guessed at.
  files[NOTE] = 'Decisions.'
  mtimes[NOTE] = clock.now()
  expect(refusal(await queueCompact($, { handoff: '/repo/handoff.md' }))).toContain('once')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
})

test('the parameter description names the note path in the notes folder (#2071, #2490)', withKit, async ($, on) => {
  const { clock, tools } = world(on)
  await start($, clock)
  const tool = tools.find(t => t.name === 'queue_compact')
  expect(tool).toBeDefined()
  const note = (tool?.inputSchema as { properties: { note: { description: string } } }).properties.note
  expect(note.description).toContain('.claude/state/session-notes/<project>/<session>/handoff.md')
  expect(note.description).not.toContain('scratchpad')
})

// #1703: a hot reload of the mod (a second session.start in one process, over the same $.state) in
// the middle of a turn. The turn is still running, so a Compact pressed after it is queued as before,
// and one queued before it still runs when the turn ends.
test('a reload in the middle of a turn keeps it running: a Compact pressed after it is queued, never refused (#1703)', withKit, async ($, on) => {
  const { clock, compacts, toasts, w } = world(on)
  await start($, clock)
  await measure($, 80)
  await step($, clock)
  await start($, clock)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  busy(w)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(0)
  expect(toasts).toEqual([])
  expect(await shown(ui as never)).toBe('context 80% Compact queued, runs when this reply ends ')
  await ui.unmount()
})

// Push review of PR for #1703: a turn's start whose write failed is written again at the next request,
// so a reload after it still finds the turn running.
test("a turn's start whose write failed is written again at its next request, so a reload still finds it running (#1703)", withKit, async ($, on) => {
  const { clock, compacts, toasts, w } = world(on)
  let refused = false
  on('state.set', async ($, e, next) => {
    if (!refused && (e as { key?: string }).key === 'turnRunning') {
      refused = true
      return { deny: 'state store unavailable' } as never
    }
    return next(e)
  })
  await start($, clock)
  await measure($, 80)
  await step($, clock)
  expect(refused).toBe(true)
  await toolResult($, clock)
  await start($, clock)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  busy(w)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(0)
  expect(toasts).toEqual([])
  await ui.unmount()
})

test('a Compact queued before a reload still runs when the turn ends (#1703)', withKit, async ($, on) => {
  const { clock, compacts, toasts, w } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await step($, clock)
  const idle = w.compact
  busy(w)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  await start($, clock)
  w.compact = idle
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual([])
  await ui.unmount()
})

test('a Compact whose queueing cannot be kept for a reload still runs when the turn ends (#1703)', withKit, async ($, on) => {
  const { clock, compacts, toasts, w } = world(on)
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'compactQueued' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await step($, clock)
  const idle = w.compact
  busy(w)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  w.compact = idle
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(toasts).toEqual([])
  await ui.unmount()
})

test('a band that cannot be redrawn after a Compact press or its Cancel is logged, never left unhandled (#1278 lessons review)', withKit, async ($, on) => {
  const { clock, debug, w } = world(on)
  let unreadable = false
  on('state.get', ($, e, next) => (unreadable ? ({ deny: 'the state store is unreadable' } as never) : next(e)))
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await step($, clock)
  busy(w)
  const said = () => debug.filter(l => l.startsWith('status-bar: the band could not be updated: '))
  // The band's own state cannot be read, so drawing the queued row fails.
  unreadable = true
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(said()).toHaveLength(1)
  // Drawn once it can be read, then its Cancel fails to redraw the same way.
  unreadable = false
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  unreadable = true
  await press({ key: 'status-bar:compact-cancel' })
  await clock.settle()
  expect(said()).toHaveLength(2)
  await ui.unmount()
})

test('a queued Compact that fails once the turn ends says so; one cancelled does not run (#1278)', withKit, async ($, on) => {
  const { clock, compacts, toasts, w } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  const press = (ui as unknown as { press: (t: object) => Promise<unknown> }).press
  await step($, clock)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  w.compact = () => ({ skip: 'Not enough messages to compact.' })
  await turn($)
  await clock.settle()
  expect(toasts).toEqual(['Compact did not run: Not enough messages to compact.'])
  // Cancelled before the turn ends: nothing runs, and the row offers Compact again.
  await step($, clock)
  await press({ key: 'status-bar:compact' })
  await clock.settle()
  await press({ key: 'status-bar:compact-cancel' })
  await clock.settle()
  expect(await shown(ui as never)).toBe('context 80% ')
  const before = compacts.length
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(before)
  await ui.unmount()
})

test('a /clear drops a queued Compact: the conversation it was for is gone (#1278)', withKit, async ($, on) => {
  const { clock, compacts } = world(on)
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  await step($, clock)
  await (ui as unknown as { press: (t: object) => Promise<unknown> }).press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(await shown(ui as never)).toContain('Compact queued')
  await ($ as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'clear' } as never)
  await clock.settle()
  // Taken off the band at once, never left claiming a compact that will not run (lessons review).
  expect(await shown(ui as never)).not.toContain('Compact queued')
  await turn($)
  await clock.settle()
  expect(compacts).toHaveLength(0)
  await ui.unmount()
})

test('the amber line and the Compact row show together, amber line on top', withKit, async ($, on) => {
  const { clock } = world(on, { unpushed: '1\n' })
  await start($, clock)
  await measure($, 80)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('1 unpushed commitcontext 80% ')
  await ui.unmount()
})

test('a request starts the hour of cache: the status line file says when it goes cold', withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  expect(JSON.parse(files[`${DIR}/s1.json`] as string)).toEqual({ v: 1, sessionId: 's1', cacheExpiresAt: null, account: {} })
  await step($, clock)
  expect(JSON.parse(files[`${DIR}/s1.json`] as string)).toEqual({ v: 1, sessionId: 's1', cacheExpiresAt: T0 + HOUR, account: {} })
})

// #697: the spec's "1 hour prompt cache measured from the last request". Every request of a turn
// keeps the cache warm, so each one restarts the hour; a subagent's requests carry its own
// conversation, not this one, and the turn's end makes no request of its own.
// #2726: heard from the turn's start and each main tool result, the moments just before a request
// goes out (measured 6 to 19 ms before it), never from the request's own stream.
test('each main request restarts the hour; a subagent request and the turn ending do not move it', withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(30 * MIN)
  await toolResult($, clock)
  expect(cacheIn(files)).toBe(T0 + 30 * MIN + HOUR)
  await clock.advance(10 * MIN)
  await step($, clock, 'sub-1')
  await toolResult($, clock, 'sub-1')
  expect(cacheIn(files)).toBe(T0 + 30 * MIN + HOUR)
  await turn($)
  await clock.settle()
  expect(cacheIn(files)).toBe(T0 + 30 * MIN + HOUR)
})

// #2726, Dan 2026-11-11: the status bar keeps no turn.step hook. Claude Code loses pieces of a
// streamed tool call's input when it replaces its hooks worker while a turn.step hook carries the
// stream, so a hook that only relays it is a risk to every call of every agent for nothing.
test('status-bar registers no turn.step hook, so no model stream passes through the hooks worker for it (#2726)', async () => {
  const events: string[] = []
  // The stand in answers what on() answers, a registration that takes a catch (#3655).
  register(((event: string) => (events.push(event), { catch: () => undefined })) as never, {} as never)
  expect(events).toContain('turn.start')
  expect(events).not.toContain('turn.step')
})

test('a model request heard only as itself moves nothing: the clock follows the turn start and tool results (#2726)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  const s = ($ as { turn: { step: (e: never) => AsyncIterable<unknown> } }).turn.step({ turnId: 't', index: 0, model: 'opus', messageCount: 2 } as never)
  for await (const _chunk of s) {
    // The response arriving; nothing to read.
  }
  await clock.settle()
  expect(cacheIn(files)).toBe(null)
})

// #2726: a Stop hook that sends the turn on stores its context, and the request it starts follows
// with no tool result before it (measured: 12 ms after the row). The row alone cannot say a request
// follows, since a Stop hook that lets the turn end stores one too, so it is taken only once a
// response to that request is stored, at the row's own time.
test("a Stop hook's context restarts the hour at its own time once a response follows it, never when the turn ends after it (#2726)", withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  await step($, clock)
  await clock.advance(10 * MIN)
  await kept($, clock, 'hook-context')
  await clock.advance(MIN)
  expect(cacheIn(files)).toBe(T0 + HOUR)
  await kept($, clock, 'response')
  expect(cacheIn(files)).toBe(T0 + 10 * MIN + HOUR)
  // A response with no context before it, and the rows that precede no request, move nothing.
  await clock.advance(MIN)
  await kept($, clock, 'response')
  await kept($, clock, 'attachment')
  await kept($, clock, 'notice')
  await kept($, clock, 'prompt')
  expect(cacheIn(files)).toBe(T0 + 10 * MIN + HOUR)
  // The Stop hook that lets the turn end: its context, then the turn's end, and no request.
  await kept($, clock, 'hook-context')
  await turn($)
  await clock.settle()
  expect(cacheIn(files)).toBe(T0 + 10 * MIN + HOUR)
  // The next turn starts the hour itself, and that context is not taken by its responses.
  await clock.advance(20 * MIN)
  await step($, clock)
  await clock.advance(MIN)
  await kept($, clock, 'response')
  expect(cacheIn(files)).toBe(T0 + 32 * MIN + HOUR)
  // A subagent's context and responses are its own conversation's.
  await kept($, clock, 'hook-context', 'sub-1')
  await clock.advance(MIN)
  await kept($, clock, 'response', 'sub-1')
  expect(cacheIn(files)).toBe(T0 + 32 * MIN + HOUR)
})

test('a tool result after a Stop hook context drops it, so a later response keeps the tool result time (#2726)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  await step($, clock)
  await kept($, clock, 'hook-context')
  await clock.advance(MIN)
  await toolResult($, clock)
  await clock.advance(MIN)
  await kept($, clock, 'response')
  expect(cacheIn(files)).toBe(T0 + MIN + HOUR)
})

test('while a turn runs no cache toast or cache row, however long since its last request; idle, both come on time', withKit, async ($, on) => {
  const { toasts, clock, w } = world(on)
  w.usage = 30
  await start($, clock)
  const ui = await $.ui.mount(band)
  // A first turn, then ten minutes later a second whose first request is followed by a tool that
  // runs for 56 minutes before the next one: the cache is within 5 minutes of its hour meanwhile.
  await step($, clock)
  await turn($)
  await clock.advance(10 * MIN)
  await step($, clock)
  await clock.advance(56 * MIN)
  expect(toasts).toEqual([])
  expect(await shown(ui as never)).toBe('engine band')
  await toolResult($, clock)
  await turn($)
  await clock.advance(55 * MIN)
  expect(toasts).toEqual([WARNED])
  expect(await shown(ui as never)).toBe('cache goes cold in 5m: send any message to keep it warm')
  await ui.unmount()
})

test('5 minutes before the cache goes cold: one toast and the cache row, gone once it is cold', withKit, async ($, on) => {
  const { toasts, clock, w } = world(on)
  w.usage = 30
  await start($, clock)
  await step($, clock)
  await turn($)
  await clock.advance(54 * MIN)
  expect(toasts).toEqual([])
  await clock.advance(MIN)
  expect(toasts).toEqual([WARNED])
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('cache goes cold in 5m: send any message to keep it warm')
  // 30% of 200,000 is too small for compacting to save anything: no Compact is offered (#1596).
  expect(await ui.find({ type: 'Button', key: 'status-bar:compact' })).toBeUndefined()
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe(COLD_SOON)
  await clock.advance(MIN)
  expect(toasts).toHaveLength(1)
  await clock.advance(4 * MIN)
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

// #1596, Dan 2026-10-23, of "ctx 18% [ Compact ]": "Doesn't the cache refresh when I send a message.
// That's what it should tell me to do." The row tells him to, so what it promises is held here: the
// message's request is a main request like any other, the clock the row and the status line read
// starts its hour again, and the row goes for that hour.
test('the message the cache row asks for starts its hour again, and the row goes for that hour (#1596)', withKit, async ($, on) => {
  const { files, clock } = world(on, { usage: 18 })
  await start($, clock)
  const ui = await $.ui.mount(band)
  await step($, clock)
  await turn($)
  await clock.advance(56 * MIN)
  expect(await shown(ui as never)).toBe(COLD_SOON)
  // Dan sends a message: a new turn, whose first request goes out at once.
  await step($, clock)
  expect(cacheIn(files)).toBe(T0 + 56 * MIN + HOUR)
  expect(await shown(ui as never)).toBe('engine band')
  await turn($)
  await clock.settle()
  expect(await shown(ui as never)).toBe('engine band')
  await clock.advance(54 * MIN)
  expect(await shown(ui as never)).toBe('engine band')
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('cache goes cold in 5m: send any message to keep it warm')
  await ui.unmount()
})

// #1596: Compact is offered for the cache only once compacting costs less than the cold re-read it
// avoids, which is a size in tokens, read from the measure; a share of the window says nothing alone.
test('the cache row offers Compact for a context large enough to save by compacting, and both reasons show on their own lines (#1596)', withKit, async ($, on) => {
  const { clock } = world(on)
  await start($, clock)
  await measure($, 18, { tokens: 36_000, window: 200_000 })
  const ui = await $.ui.mount(band)
  await step($, clock)
  await turn($)
  await clock.advance(56 * MIN)
  expect(await shown(ui as never)).toBe(COLD_SOON)
  expect(await ui.find({ type: 'Button', key: 'status-bar:compact' })).toBeUndefined()
  await measure($, 18, { tokens: 180_000, window: 1_000_000 })
  expect(await shown(ui as never)).toBe(`${COLD_SOON}, or `)
  expect((await ui.find({ type: 'Button', key: 'status-bar:compact' }))?.props).toMatchObject({ label: 'Compact' })
  await measure($, 82, { tokens: 164_000, window: 200_000 })
  expect(await shown(ui as never)).toBe(`context 82% ${COLD_SOON}`)
  expect(await ui.findAll({ type: 'Button' })).toHaveLength(1)
  await ui.unmount()
})

test('a session with no screen (claude -p) reads nothing and writes nothing: nobody sees a status line there', withKit, async ($, on) => {
  const { clock, runs, files } = world(on, { unpushed: '2\n' })
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: false } as never)
  await clock.advance(5 * MIN)
  expect(runs.filter(r => r[0] === 'git' || r[0] === 'gh')).toEqual([])
  expect(Object.keys(files).filter(f => f !== `${'/Users'}/x/.claude.json`)).toEqual([])
})

test('a clean end deletes the session file, so no stale cache is read for it', withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  await $.session.end({ sessionId: 's1', reason: 'exit' } as never)
  expect(files[`${DIR}/s1.json`]).toBeUndefined()
})

test('a clean end deletes what the usage credits line kept for the session, and no other session\'s (#4348)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  await start($, clock)
  files[`${DIR}/s1.credits.json`] = '{}'
  files[`${DIR}/s2.credits.json`] = '{}'
  await $.session.end({ sessionId: 's1', reason: 'exit' } as never)
  expect(files[`${DIR}/s1.credits.json`]).toBeUndefined()
  expect(files[`${DIR}/s2.credits.json`]).toBe('{}')
})

test('a changed session id deletes both files kept under the old one, and no other session\'s (#4348)', withKit, async ($, on) => {
  const { w, files, clock } = world(on)
  await start($, clock)
  files[`${DIR}/s1.credits.json`] = '{}'
  files[`${DIR}/s3.credits.json`] = '{}'
  w.sessionId = 's2'
  await clock.advance(MIN)
  expect(files[`${DIR}/s2.json`]).toBeDefined()
  expect(files[`${DIR}/s1.json`]).toBeUndefined()
  expect(files[`${DIR}/s1.credits.json`]).toBeUndefined()
  expect(files[`${DIR}/s3.credits.json`]).toBe('{}')
})

// The scope modes mod (#616) and away and home (#621), standing in: Bash commands become calls.
const modes: { name: string; register: Register } = {
  name: 'modes',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const arg = String((e as { command?: string }).command)
      try {
        if (arg.includes('+')) await $.statusbar.setModes({ modes: arg.split('+') as never })
        else await $.statusbar.setMode({ mode: (arg === 'off' ? null : arg) as never })
      } catch (err) {
        return { deny: `refused: ${String((err as Error).message ?? err)}` }
      }
      return { deny: 'done' }
    })
  },
}
const call = async ($: { tool: { call: (e: never) => Promise<unknown> } }, command: string) => {
  const r = (await $.tool.call({ tool: 'Bash', command } as never)) as { deny?: string; text?: string }
  return r.deny ?? r.text ?? ''
}

test('a scope mode leads the amber line in bold, shows alone, and clears', { plugins: [modKit, modes] }, async ($, on) => {
  const { clock } = world(on, { unpushed: '2\n' })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  expect(await call($, 'NO BUILD')).toBe('done')
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('NO BUILD | 2 unpushed commits')
  expect((await ui.find({ type: 'Text', text: 'NO BUILD' }))?.props).toMatchObject({ color: 'warning', bold: true })
  expect(await call($, 'off')).toBe('done')
  expect(await shown(ui as never)).toBe('2 unpushed commits')
  expect(await call($, 'LUNCH')).toMatch(/refused: .*"LUNCH"/)
  await ui.unmount()
})

test('two modes at once both lead the line, in the order given; a bad or repeated one is refused', { plugins: [modKit, modes] }, async ($, on) => {
  const { clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  expect(await call($, 'WINDING DOWN+AWAY')).toBe('done')
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('WINDING DOWN | AWAY')
  expect(await call($, 'AWAY+LUNCH')).toMatch(/refused: .*"LUNCH"/)
  expect(await call($, 'AWAY+AWAY')).toMatch(/refused: .*twice/)
  expect(await shown(ui as never)).toBe('WINDING DOWN | AWAY')
  await ui.unmount()
})

// Sleep mode (#840): asleep is machine wide and leads the line while its record holds.
test('ASLEEP is a mode and leads the line beside a scope mode', { plugins: [modKit, modes] }, async ($, on) => {
  const { clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  expect(await call($, 'ASLEEP+WINDING DOWN')).toBe('done')
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('ASLEEP | WINDING DOWN')
  expect((await ui.find({ type: 'Text', text: 'ASLEEP' }))?.props).toMatchObject({ color: 'warning', bold: true })
  await ui.unmount()
})

// One session out of the night (#4437): the Mac still sleeps, and that session's band says it does not.
test('AWAKE HERE is a mode and leads the line beside a scope mode', { plugins: [modKit, modes] }, async ($, on) => {
  const { clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  await start($, clock)
  expect(await call($, 'AWAKE HERE+NO BUILD')).toBe('done')
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('AWAKE HERE | NO BUILD')
  expect((await ui.find({ type: 'Text', text: 'AWAKE HERE' }))?.props).toMatchObject({ color: 'warning', bold: true })
  await ui.unmount()
})

// The job watcher (#611), standing in: its noun as its contract will be. Each stand in holds its
// answer inside register, since the kit loads a test plugin as a module of its own.
const watcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const list = async () => [
        { label: 'npm test', runMs: 60_000, kept: false, stuck: false, state: 'running', owner: null },
        { label: 'dev server', runMs: 2 * 3_600_000 + 14 * 60_000, kept: true, stuck: false, state: 'running', owner: null },
        { label: 'PR 776 rerun wait', runMs: 12 * 60_000, kept: true, stuck: false, state: 'waiting', owner: 'fix CI' },
      ]
      const agents = async () => [{ name: 'fix CI', quietMs: 34 * 60_000 }]
      return { ...built, jobs: { list, agents } }
    })
  },
}
// A watcher from before #784 and #759: no state, no owner, and no agents to ask.
const olderWatcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const list = async () => [{ label: 'npm test', runMs: 60_000, kept: false, stuck: true }]
      return { ...built, jobs: { list } }
    })
  },
}
// #1583: a watcher listing one quiet background command of this conversation's own.
const quietWatcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const list = async () => [
        { label: 'merge helper for #2733', runMs: 20 * 60_000, kept: true, stuck: true, state: 'stalled', owner: null, ownerId: null, stall: 'silent', quietMs: 12 * 60_000 },
      ]
      const agents = async () => []
      return { ...built, jobs: { list, agents } }
    })
  },
}
const brokenWatcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const list = async () => {
        throw new Error('registry unreadable')
      }
      return { ...built, jobs: { list } }
    })
  },
}

test('running and kept jobs from the job watcher join the line', { plugins: [modKit, watcher] }, async ($, on) => {
  const { clock } = world(on)
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('agent fix CI quiet 34m, left to Claude | 1 job running | dev server running 2h 14m | agent fix CI: PR 776 rerun wait waiting 12m')
  await ui.unmount()
})

test('a job watcher from before agents were watched still shows its jobs, with no error (#784)', { plugins: [modKit, olderWatcher] }, async ($, on) => {
  const { clock, logs, debug } = world(on)
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('npm test not progressing, ask Claude to check')
  expect([...logs, ...debug.filter(l => /status-bar/.test(l))]).toEqual([])
  await ui.unmount()
})

// #1583, settled with Dan: nothing is asked of him while Claude works, so a quiet background command
// is not in the band then; once Claude's turn has ended and it is still quiet, it asks him to ask
// Claude to check. Read from the turn the bar already follows: this conversation's own turn start
// starts it, its turn's end ends it.
test('a quiet background command shows only once Claude has stopped, and goes again when a turn runs (#1583)', { plugins: [modKit, quietWatcher] }, async ($, on) => {
  const { clock } = world(on)
  await start($, clock)
  const ui = await $.ui.mount(band)
  await step($, clock)
  expect(await shown(ui as never)).toBe('engine band')
  await turn($ as never)
  await clock.settle()
  expect(await shown(ui as never)).toBe('merge helper for #2733 quiet 12m, ask Claude to check')
  // A subagent's request is not Claude's turn starting again.
  await step($, clock, 'a1')
  expect(await shown(ui as never)).toBe('merge helper for #2733 quiet 12m, ask Claude to check')
  await step($, clock)
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

test('no job watcher loaded is no job item, and no error', withKit, async ($, on) => {
  const { clock, logs, toasts } = world(on, { unpushed: '1\n' })
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('1 unpushed commit')
  expect([...logs, ...toasts]).toEqual([])
  await ui.unmount()
})

// #1281: a job watcher loaded in this session whose copy lacks list (measured on 2.1.302: a mod
// reloaded before the one it depends on keeps the older copy). No job item, and Dan is told once,
// by the one sentence naming the skew and its remedy, however often the band reads the jobs.
const listlessWatcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, jobs: { agents: async () => [] } }
    })
  },
}
test('a job watcher whose loaded copy lacks list shows no job item and is told once (#1281)', { plugins: [modKit, listlessWatcher] }, async ($, on) => {
  const { clock, toasts } = world(on, { unpushed: '1\n' })
  await start($, clock)
  await clock.advance(MIN)
  await clock.advance(MIN)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('1 unpushed commit')
  expect(toasts.filter(t => t.includes('out of step'))).toEqual([
    'status-bar and job-watcher are out of step in this session: the job-watcher loaded here has no list, which status-bar needs, so a mod was updated after this session loaded it. A new session loads them together.',
  ])
  await ui.unmount()
})

// #1727: a job watcher that fails to answer was shown as no jobs (L10); the band now says the list
// could not be read, in #1583's plain style, and like a quiet command only once Claude has stopped.
const UNREADABLE = 'job list unreadable, ask Claude to check'
test('a job watcher that fails to answer is named once in the debug log, said on the band, and the rest still shows', { plugins: [modKit, brokenWatcher] }, async ($, on) => {
  const { clock, debug } = world(on, { unpushed: '1\n' })
  await start($, clock)
  await clock.advance(MIN)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe(`${UNREADABLE} | 1 unpushed commit`)
  expect(debug.filter(l => /jobs could not be read.*registry unreadable/.test(l))).toHaveLength(1)
  await ui.unmount()
})

test('a job list that cannot be read is said once Claude has stopped, not while it works (#1727)', { plugins: [modKit, brokenWatcher] }, async ($, on) => {
  const { clock } = world(on)
  await start($, clock)
  const ui = await $.ui.mount(band)
  await step($, clock)
  expect(await shown(ui as never)).toBe('engine band')
  await turn($ as never)
  await clock.settle()
  expect(await shown(ui as never)).toBe(UNREADABLE)
  await step($, clock)
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

// A loaded watcher whose list answers something that is not a list is no more readable than one that
// throws (push review of #1727): never read as no jobs.
const shapelessWatcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, jobs: { list: async () => ({ jobs: [] }), agents: async () => [] } }
    })
  },
}
test('a job list answered as something other than a list is said as unreadable, and named in the debug log (#1727)', { plugins: [modKit, shapelessWatcher] }, async ($, on) => {
  const { clock, debug } = world(on)
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe(UNREADABLE)
  expect(debug.filter(l => /jobs could not be read.*not a list/.test(l))).toHaveLength(1)
  await ui.unmount()
})

// A watcher whose list fails the first time it is asked, then answers with no jobs at all.
const flakyWatcher: { name: string; register: Register } = {
  name: 'job-watcher',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      let asked = 0
      const list = async () => {
        asked++
        if (asked === 1) throw new Error('registry unreadable')
        return []
      }
      return { ...built, jobs: { list, agents: async () => [] } }
    })
  },
}
test('a job list read and empty shows nothing, and a list read again after a failure takes the line away (#1727)', { plugins: [modKit, flakyWatcher] }, async ($, on) => {
  const { clock } = world(on)
  // The session's first reading fails: no turn has run, so it is said at once.
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe(UNREADABLE)
  // The turn's end reads the list again (the minute's tick is armed once a process, so a later test
  // cannot count on it): read and empty, it is no job and no line.
  await step($, clock)
  await turn($ as never)
  await clock.settle()
  expect(await shown(ui as never)).toBe('engine band')
  await ui.unmount()
})

// #697: pressing Compact replaces the conversation, so the hour of cache it was counting down
// belongs to a conversation that is gone: the clock starts again from nothing, as after a /clear,
// and the Compact row's cache line goes with it.
test('a Compact that runs resets the cache clock: the row it showed for goes, and the status line shows no cache', withKit, async ($, on) => {
  // A context large enough that compacting it saves something, so the cache row offers Compact (#1596).
  const { files, clock, w, toasts } = world(on, { usage: 16, tokens: 160_000, window: 1_000_000 })
  await start($, clock)
  await step($, clock)
  await turn($)
  await clock.advance(56 * MIN)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe(`${COLD_SOON}, or `)
  expect((await ui.find({ type: 'Button', key: 'status-bar:compact' }))?.props).toMatchObject({ label: 'Compact' })
  await (ui as unknown as { press: (t: object) => Promise<unknown> }).press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(await shown(ui as never)).toBe('engine band')
  expect(cacheIn(files)).toBeNull()
  // The next request starts a fresh hour.
  await step($, clock)
  expect(cacheIn(files)).toBe(T0 + 56 * MIN + HOUR)
  expect(toasts).toEqual([WARNED])
  await ui.unmount()
})

const compactEvent = (trigger: string, extra: Record<string, unknown> = {}) =>
  ({ trigger, messages: [{ role: 'user', text: 'keep going', toolUses: [] }], ...extra }) as never

test('a compaction from anywhere else resets it too; one that is skipped, a subagent one or a precompute does not', withKit, async ($, on) => {
  const { files, clock, w } = world(on)
  await start($, clock)
  await step($, clock)
  // A subagent compacting its own transcript, and the engine working one out ahead of time, leave
  // this conversation as it is.
  await $.session.compact(compactEvent('auto', { agentId: 'sub-1' }))
  await $.session.compact(compactEvent('precompute'))
  await clock.settle()
  expect(cacheIn(files)).toBe(T0 + HOUR)
  w.compact = () => ({ skip: 'Not enough messages to compact.' })
  await $.session.compact(compactEvent('manual'))
  await clock.settle()
  expect(cacheIn(files)).toBe(T0 + HOUR)
  w.compact = () => ({ messages: [{ role: 'assistant', text: 'summary', toolUses: [] }] })
  await $.session.compact(compactEvent('manual'))
  await clock.settle()
  expect(cacheIn(files)).toBeNull()
})

// #2726: a Stop hook's context held from before a compaction belongs to the conversation it replaced.
test("a compaction drops a Stop hook context still held, so the response after it starts no hour from the old conversation (#2726)", withKit, async ($, on) => {
  const { files, clock, w } = world(on)
  await start($, clock)
  await step($, clock)
  await kept($, clock, 'hook-context')
  w.compact = () => ({ messages: [{ role: 'assistant', text: 'summary', toolUses: [] }] })
  await $.session.compact(compactEvent('manual'))
  await clock.settle()
  expect(cacheIn(files)).toBeNull()
  await kept($, clock, 'response')
  expect(cacheIn(files)).toBeNull()
})

test('a /clear drops a Stop hook context still held too (#2726)', withKit, async ($, on) => {
  const { clock, files } = world(on)
  await start($, clock)
  await step($, clock)
  await kept($, clock, 'hook-context')
  await ($ as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'clear' } as never)
  await clock.settle()
  await kept($, clock, 'response')
  // The /clear removes the file; a held context taken now would write it back with an hour in it.
  expect(files[`${DIR}/s1.json`] === undefined ? null : cacheIn(files)).toBeNull()
})

// #1421, Dan 2026-10-20: the band read "ctx 75% [ Compact ]" half an hour after the conversation had
// been compacted automatically, and pressing it toasted "Compact did not run: Not enough messages to
// compact." The reading was the conversation's from before the compaction, and no request had come
// since to replace it. A compaction that runs takes the reading with it, and a usage() that still
// answers the old figure is not believed until a measure brings a new one.
test('a compaction that runs takes the context reading with it until a new one is measured (#1421)', withKit, async ($, on) => {
  const { clock, w } = world(on)
  w.usage = 75
  await start($, clock)
  await measure($, 75)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('context 75% ')
  await $.session.compact(compactEvent('auto'))
  await clock.settle()
  expect(await shown(ui as never)).toBe('engine band')
  // No request follows, and the periodic reading still hears 75 from usage().
  await clock.advance(MIN)
  expect(await ui.find({ type: 'Button', key: 'status-bar:compact' })).toBeUndefined()
  expect(await shown(ui as never)).toBe('engine band')
  // The first request after the compaction measures the small conversation.
  w.usage = 9
  await measure($, 9)
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('engine band')
  // And a conversation grown full again is offered Compact again.
  w.usage = 75
  await measure($, 75)
  expect(await shown(ui as never)).toBe('context 75% ')
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('context 75% ')
  await ui.unmount()
})

test('pressing Compact takes the context reading with it too: the row does not come back from usage() (#1421)', withKit, async ($, on) => {
  const { clock, compacts, w } = world(on)
  w.usage = 75
  await start($, clock)
  await measure($, 75)
  const ui = await $.ui.mount(band)
  await (ui as unknown as { press: (t: object) => Promise<unknown> }).press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(compacts).toHaveLength(1)
  expect(await shown(ui as never)).toBe('engine band')
  await clock.advance(MIN)
  expect(await ui.find({ type: 'Button', key: 'status-bar:compact' })).toBeUndefined()
  w.usage = 9
  await measure($, 9)
  expect(await shown(ui as never)).toBe('engine band')
  w.usage = 75
  await measure($, 75)
  expect(await shown(ui as never)).toBe('context 75% ')
  await ui.unmount()
})

test('a /clear takes the context reading with it too, as a compaction does (#1421)', withKit, async ($, on) => {
  const { clock, w } = world(on)
  w.usage = 75
  await start($, clock)
  await measure($, 75)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('context 75% ')
  await ($ as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'clear' } as never)
  await clock.settle()
  expect(await shown(ui as never)).toBe('engine band')
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('engine band')
  w.usage = 80
  await measure($, 80)
  expect(await shown(ui as never)).toBe('context 80% ')
  await ui.unmount()
})

test('a compaction that is skipped, a subagent one or a precompute leaves the context reading and its row (#1421)', withKit, async ($, on) => {
  const { clock, toasts, w } = world(on)
  w.usage = 75
  await start($, clock)
  await measure($, 75)
  const ui = await $.ui.mount(band)
  await $.session.compact(compactEvent('auto', { agentId: 'sub-1' }))
  await $.session.compact(compactEvent('precompute'))
  w.compact = () => ({ skip: 'Not enough messages to compact.' })
  await $.session.compact(compactEvent('manual'))
  await (ui as unknown as { press: (t: object) => Promise<unknown> }).press({ key: 'status-bar:compact' })
  await clock.settle()
  expect(toasts).toEqual(['Compact did not run: Not enough messages to compact.'])
  expect(await shown(ui as never)).toBe('context 75% ')
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('context 75% ')
  await ui.unmount()
})

// #697: an unpushed count that cannot be read is never a zero (L215). The commits keep their place
// with the age of the last reading, as a PR whose refresh failed does, and the failure is said once
// in the debug log. A folder that is no repository, or one with no commits yet, has nothing to push.
test('an unpushed count git cannot give keeps the last reading with its age, said once in the debug log', withKit, async ($, on) => {
  const { clock, w, debug, logs } = world(on, { unpushed: '2\n' })
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('2 unpushed commits')
  w.revList = { exitCode: 128, stdout: '', stderr: 'fatal: unable to read refs' }
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('2 unpushed commits, as of 1m ago')
  w.revList = 'throws'
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('2 unpushed commits, as of 2m ago')
  w.remote = 'throws'
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('2 unpushed commits, as of 3m ago')
  expect(debug.filter(l => /could not read the unpushed commits/.test(l))).toHaveLength(1)
  expect(debug.find(l => /could not read the unpushed commits/.test(l))).toContain('unable to read refs')
  expect(logs).toEqual([])
  // Readable again: the age goes, and a later failure is said again.
  w.revList = null
  w.remote = null
  w.unpushed = '1\n'
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('1 unpushed commit')
  await ui.unmount()
})

test('an unpushed count never read at all shows no item, and is said in the debug log', withKit, async ($, on) => {
  const { clock, debug } = world(on, { revList: { exitCode: 1, stdout: '', stderr: 'fatal: bad object HEAD' } })
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('engine band')
  expect(debug.filter(l => /could not read the unpushed commits.*bad object HEAD/.test(l))).toHaveLength(1)
  await ui.unmount()
})

test('a folder that is no repository, or a repository with no commits yet, has nothing to push and is no failure', withKit, async ($, on) => {
  const { clock, w, debug } = world(on, {
    unpushed: '3\n',
    remote: { exitCode: 128, stdout: '', stderr: 'fatal: not a git repository (or any of the parent directories): .git' },
  })
  await start($, clock)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('engine band')
  w.remote = null
  w.revList = { exitCode: 128, stdout: '', stderr: "fatal: ambiguous argument 'HEAD': unknown revision or path not in the working tree." }
  await clock.advance(MIN)
  expect(await shown(ui as never)).toBe('engine band')
  expect(debug.filter(l => /unpushed/.test(l))).toEqual([])
  await ui.unmount()
})

// #815: the status line names the session's own account, the one its limits belong to, read from the
// Mac's login file at session start and carried in the facts file. #1235: a login made in another
// session (or by a Switch) moves this session too, since Claude Code keeps one credential per Mac,
// so mod-kit reads the file again at each prompt and each re-read of the context and raises the
// change as modkit.login (its own tests cover when; the raised login is taken in below); a request
// in between never reads it.
const LOGIN_FILE = `${'/Users'}/x/.claude.json`
const loginAs = (files: Record<string, string>, id: string, name: string, org: string) => {
  files[LOGIN_FILE] = JSON.stringify({ oauthAccount: { accountUuid: id, organizationUuid: `org-${id}`, displayName: name, emailAddress: `${id}@example.com`, organizationName: org }, other: 'kept out' })
}
const accountIn = (files: Record<string, string>) => (JSON.parse(files[`${DIR}/s1.json`] as string) as { account: unknown }).account

test("the facts file names the session's own account, read at its start, and keeps it through a request when the Mac logs in elsewhere (#815)", withKit, async ($, on) => {
  const { files, clock } = world(on)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  const mine = { accountUuid: 'acct-1', organizationUuid: 'org-acct-1', displayName: 'Dan', emailAddress: 'acct-1@example.com', organizationName: 'Pennie' }
  expect(accountIn(files)).toEqual(mine)
  // Another session switches the Mac's login; a request reads no login file, so it keeps the account.
  loginAs(files, 'acct-2', 'Dan', 'Personal')
  await step($, clock)
  expect(cacheIn(files)).toBe(T0 + HOUR)
  expect(accountIn(files)).toEqual(mine)
})
test("the facts file carries the login's organizationType, so the status line can name the plan (#1156)", withKit, async ($, on) => {
  const { files, clock } = world(on)
  files[LOGIN_FILE] = JSON.stringify({ oauthAccount: { accountUuid: 'acct-1', organizationUuid: 'org-1', displayName: 'Dan', organizationName: 'Pennie', organizationType: 'claude_team', billingType: 'kept out' } })
  await start($, clock)
  expect(accountIn(files)).toEqual({ accountUuid: 'acct-1', organizationUuid: 'org-1', displayName: 'Dan', organizationName: 'Pennie', organizationType: 'claude_team' })
})

test('a second session start in the same session, as a reload of the mod brings, keeps the account first read (#815)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  loginAs(files, 'acct-2', 'Dan', 'Personal')
  await start($, clock)
  expect((accountIn(files) as { accountUuid: string }).accountUuid).toBe('acct-1')
})

// #1200: a /login in THIS session changes this session's account at once. mod-kit follows the
// /login and raises modkit.login with the account the login file names (#1205; its own tests cover
// when it raises); here it is raised as mod-kit would.
// A mod raising the login as mod-kit would, since only a loaded mod can call $.modkit: the account
// arrives as a Bash command's text.
const raiser: { name: string; register: Register } = {
  name: 'raiser',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      await $.modkit.login({ account: JSON.parse(String((e as { command?: string }).command)) as never })
      return { deny: 'raised' }
    })
  },
}
const withRaiser = { plugins: [modKit, raiser] }
const raiseLogin = async ($: unknown, clock: { settle: () => Promise<void> }, account: Record<string, string> | null) => {
  await ($ as { tool: { call: (e: never) => Promise<unknown> } }).tool.call({ tool: 'Bash', command: JSON.stringify(account) } as never)
  await clock.settle()
}
const accountId = (files: Record<string, string>) => (accountIn(files) as { accountUuid: string }).accountUuid
const acct2 = { accountUuid: 'acct-2', organizationUuid: 'org-acct-2', displayName: 'Dan', emailAddress: 'acct-2@example.com', organizationName: 'Personal' }

test('a login raised in this session names the account it logged in to (#1200, #1205)', withRaiser, async ($, on) => {
  const { files, clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  await raiseLogin($, clock, acct2)
  expect(accountIn(files)).toEqual(acct2)
  // Later another session switches the Mac: a request raises nothing, so the account stays until the
  // next prompt (#1235, above).
  loginAs(files, 'acct-3', 'Dan', 'Elsewhere')
  await step($, clock)
  expect(accountId(files)).toBe('acct-2')
})

test('a login raised with a login file that could not be read is unknown, never the account from before it (#1200)', withRaiser, async ($, on) => {
  const { files, clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  await raiseLogin($, clock, null)
  expect(accountIn(files)).toBeNull()
})

test('a login raised with no claude.ai login is no account (#1200)', withRaiser, async ($, on) => {
  const { files, clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  await raiseLogin($, clock, {})
  expect(accountIn(files)).toEqual({})
})

test('a login raised once the session has ended leaves no facts file behind (#1200)', withRaiser, async ($, on) => {
  const { files, clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  await ($ as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'exit' } as never)
  await clock.settle()
  await raiseLogin($, clock, acct2)
  expect(files[`${DIR}/s1.json`]).toBeUndefined()
})

test('a login raised after a /clear is still taken in, since the session carries on (#1200)', withRaiser, async ($, on) => {
  const { files, clock } = world(on)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  loginAs(files, 'acct-1', 'Dan', 'Pennie')
  await start($, clock)
  await ($ as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'clear' } as never)
  await clock.settle()
  await raiseLogin($, clock, acct2)
  expect(accountId(files)).toBe('acct-2')
})

test('a Mac with no login file at all is no account, not an unknown one (#815)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  delete files[LOGIN_FILE]
  await start($, clock)
  expect(accountIn(files)).toEqual({})
})

test('a login file that cannot be read at session start is recorded as unknown, never as no login (#815)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  files[LOGIN_FILE] = 'not json'
  await start($, clock)
  expect(accountIn(files)).toBeNull()
})

test('a Mac with no claude.ai login at session start (an API key) is recorded as no account (#815)', withKit, async ($, on) => {
  const { files, clock } = world(on)
  files[LOGIN_FILE] = '{}'
  await start($, clock)
  expect(accountIn(files)).toEqual({})
})

// #697: the facts file is the status line's only source for the cache. One that cannot be written
// (a full or unwritable disk) is said once, in the guards' note style, and nothing else stops: the
// refresh is still armed at session start, the band still updates and a turn still ends.
test('a facts file that cannot be written is said once, and the band and turns go on', withKit, async ($, on) => {
  const { clock, w, logs } = world(on, { writeFails: 'ENOSPC: no space left on device', unpushed: '0\n' })
  await start($, clock)
  expect(logs.filter(l => /Status bar couldn't save the cache time/.test(l))).toHaveLength(1)
  expect(logs[0]).toContain('no space left on device')
  // The one minute refresh was armed: a commit made since shows at the next tick.
  w.unpushed = '1\n'
  await clock.advance(MIN)
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('1 unpushed commit')
  await step($, clock)
  const ended = (await turn($)) as { text?: string }
  expect(ended.text).toBe('done')
  expect(logs.filter(l => /Status bar couldn't save the cache time/.test(l))).toHaveLength(1)
  await ui.unmount()
})

test('a facts folder that cannot be made is said, and the rest still runs', withKit, async ($, on) => {
  const { clock, w, logs, files } = world(on, { mkdirFails: `mkdir: ${'/Users'}/x/.claude/state: Permission denied`, unpushed: '2\n' })
  await start($, clock)
  expect(logs.filter(l => /Status bar couldn't save the cache time.*Permission denied/.test(l))).toHaveLength(1)
  expect(Object.keys(files).filter(f => f !== `${'/Users'}/x/.claude.json`)).toEqual([])
  const ui = await $.ui.mount(band)
  expect(await shown(ui as never)).toBe('2 unpushed commits')
  w.mkdirFails = ''
  await ui.unmount()
})
