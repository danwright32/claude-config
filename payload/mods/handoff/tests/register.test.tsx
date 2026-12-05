import { expect, mock } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import type { ModKitBandRow } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type {} from '../types/index.d.ts'

// mod-kit, standing in: a mod cannot import another mod's files. It keeps the rows the handoff
// publishes and draws each line as a keyed Box of its parts, so the test reads the band as Dan
// would, line by line, with each part's own colour. mod-kit's own tests prove the real composer.
type Part = { text?: string; color?: string; bold?: boolean; dim?: boolean; indent?: number; button?: string; label?: string }
type Row = { mod: string; id: string; slot: string; lines: Part[][] }
const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const rows = async () => (((await built.state.get({ plugin: 'mod-kit', key: 'band' })) as { value?: Row[] }).value ?? [])
      const modkit = {
        bandRow: async (row: ModKitBandRow) => {
          if (!['needs-a-look', 'compact', 'handoff', 'held', 'steps', 'message'].includes(row.slot)) throw new Error(`no slot ${row.slot}`)
          const now = (await rows()).filter(r => !(r.mod === row.mod && r.id === row.id))
          await built.state.set({ plugin: 'mod-kit', key: 'band' }, [...now, row] as never)
        },
        clearBandRow: async ({ mod, id }: { mod: string; id: string }) => {
          await built.state.set({ plugin: 'mod-kit', key: 'band' }, (await rows()).filter(r => !(r.mod === mod && r.id === id)) as never)
        },
        // The screen (#707): refuses a call carrying SCREEN-REFUSES, as the secret guard refuses a
        // token; mod-kit's own tests prove the real one asks the secret guard.
        screen: async (call: unknown) => (JSON.stringify(call).includes('SCREEN-REFUSES') ? { deny: 'Blocked: this message contains a secret. Refer to it by its name, not its value.' } : null),
        // #939: a press raised by the kit's Button below, and whether a click lands; every Button here is clickable.
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        isDans: async () => { throw new Error("mod-kit's isDans is not stood in by these tests") },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        // #2132: a hold on handoff's reload and its letting go, asked of the world, which keeps them
        // in order beside each prompt sent and can refuse one as mod-kit would.
        hold: async (input: unknown) => {
          const r = await built.process.run(['__modkit', 'hold', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
        },
        release: async (input: unknown) => {
          const r = await built.process.run(['__modkit', 'release', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
        },
        pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
        login: async () => { throw new Error("mod-kit's login is not stood in by these tests") },
        account: async () => { throw new Error("mod-kit's account is not stood in by these tests") },
        // The kit's other members, which these tests never reach: each refuses by name if one ever is.
        blocked: async () => { throw new Error("mod-kit's blocked is not stood in by these tests") },
        card: async () => { throw new Error("mod-kit's card is not stood in by these tests") },
        commands: async () => { throw new Error("mod-kit's commands is not stood in by these tests") },
        writes: async () => { throw new Error("mod-kit's writes is not stood in by these tests") },
        git: async () => { throw new Error("mod-kit's git is not stood in by these tests") },
        pipeline: async () => { throw new Error("mod-kit's pipeline is not stood in by these tests") },
        workingTree: async () => { throw new Error("mod-kit's workingTree is not stood in by these tests") },
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        // The one reading of a repository every mod uses, standing in for github.com remotes and
        // owner/name spellings only; mod-kit's own tests prove the real readers.
        ghRepo: async ({ spelling }: { spelling: string }) => (/^[\w.-]+\/[\w.-]+$/.test(spelling.trim()) ? spelling.trim().toLowerCase() : null),
        repo: async ({ remote }: { root?: string | null; remote: string | null }) => {
          const m = /github\.com[:/]([\w.-]+)\/([\w.-]+?)(?:\.git)?$/.exec(remote ?? '')
          return { github: m ? `${m[1]}/${m[2]}` : null, name: m?.[2] ?? null }
        },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        branch: async () => { throw new Error("mod-kit's branch is not stood in by these tests") },
        pane: async () => { throw new Error("mod-kit's pane is not stood in by these tests") },
        clearPane: async () => { throw new Error("mod-kit's clearPane is not stood in by these tests") },
      }
      // #1299: a mod-kit loaded before it had a member, named by a plugin in the fold,
      // kit-lacks-<member in kebab case>, since this plugin runs apart from the test's module; the
      // call site then throws in the mod itself, as the runtime words it.
      for (const p of e.plugins) {
        const lacks = /^kit-lacks-([a-z-]+)$/.exec(p)?.[1]?.replace(/-([a-z])/g, (_m: string, c: string) => c.toUpperCase())
        if (lacks) delete (modkit as Record<string, unknown>)[lacks]
      }
      return { ...built, modkit }
    })
    on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
      const rows = ((await $.state.get({ plugin: 'mod-kit', key: 'band' })) as { value?: Row[] }).value ?? []
      if (!rows.length) return next(e)
      const { Box, Button, Text } = $.ui.resolve(e)
      return (
        <Box flexDirection="column">
          {rows.flatMap(r =>
            r.lines.map((l, n) => (
              <Box key={`line:${r.id}:${n}`} flexDirection="row">
                {l.map((p, i) =>
                  p.button ? (
                    <Button key={`${r.mod}:${p.button}`} label={p.label as string} onPress={press => void $.modkit.press({ element: press.element, surface: String(press.surface), how: 'click' })} />
                  ) : (
                    <Text key={String(i)} color={p.color} bold={p.bold} dimColor={p.dim}>
                      {`${' '.repeat(p.indent ?? 0)}${p.text}`}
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
// #1299: the same, with a mod-kit loaded before it had clearBandRow.
const withOldKit = { plugins: [modKit, { name: 'kit-lacks-clear-band-row', register: (() => undefined) as Register }] }

const MIN = 60_000
const HOUR = 60 * MIN
const T0 = 1_000 * HOUR
// The folder a handoff saved before #4330 sits in, keyed on the session's folder, and the one every
// handoff is saved in since, keyed on the GitHub repository; each line of work has its own file.
const DIR = `${'/Users'}/x/.claude/state/handoff/repo`
const CURRENT = `${DIR}/current.json`
const GDIR = `${'/Users'}/x/.claude/state/handoff/github/x/repo`
const lineOf = (session: string, dir = GDIR) => `${dir}/line-${session}.json`
const LINE_A = lineOf('sess-a')
const LINE_B = lineOf('sess-b')
const PROMPT = 'Continue milestone 18 in claude-config. Read #615 and its latest comment first. Do not build anything without asking.'

type Gh = Record<string, { exitCode: number; stdout?: string; stderr?: string }>
const issue = (state: string, updated: string, extra: object = {}) => ({ exitCode: 0, stdout: JSON.stringify({ state, updated_at: updated, ...extra }) })

// This Mac beneath the handoff: files in memory, mv and mkdir acting on them, gh answering per
// path as each test sets it, the clock, the session's id and repository, the slash commands it has,
// and Claude Code's own band.
const world = (
  on: On,
  init: { files?: Record<string, string>; stored?: Record<string, unknown>; storeFails?: string; gh?: Gh; root?: string; submit?: () => void; mvFailsTo?: string; noHome?: boolean; noRepo?: boolean; session?: string; slash?: string[]; holdFails?: string; releaseFails?: string } = {},
) => {
  // The mod's $.store, which outlives the process on this Mac.
  const stored: Record<string, unknown> = { ...init.stored }
  on('store.get', ($, e) => {
    if (init.storeFails) throw new Error(init.storeFails)
    return { value: stored[e.key] } as never
  })
  on('store.set', ($, e) => {
    stored[e.key] = e.value
    return { value: undefined } as never
  })
  on('store.delete', ($, e) => {
    delete stored[e.key]
    return { value: undefined } as never
  })
  on('store.keys', () => ({ value: Object.keys(stored) }) as never)
  const session = { id: init.session ?? 'sess-a' }
  // #2132: each hold, letting go and prompt sent, in the order they happened.
  const order: string[] = []
  const files: Record<string, string> = { ...init.files }
  const gh: Gh = { ...init.gh }
  const ghCalls: string[] = []
  const toasts: string[] = []
  const logs: string[] = []
  const submitted: { text: string; asUser?: boolean }[] = []
  const ran: { command: string; args: string }[] = []
  const commands: string[] = []
  const tools: string[] = []
  mock.env(on, init.noHome ? {} : { HOME: `${'/Users'}/x` })
  const clock = mock.clock(on, { now: T0 })
  on('fs.write', ($, e) => {
    files[e.path] = e.text
    return { value: undefined }
  })
  on('fs.read', ($, e) => {
    if (!(e.path in files)) throw new Error(`ENOENT: ${e.path}`)
    return { value: files[e.path] as string }
  })
  on('fs.exists', ($, e) => ({ value: e.path in files || Object.keys(files).some(k => k.startsWith(`${e.path}/`)) }) as never)
  on('fs.list', ($, e) => {
    const under = Object.keys(files).filter(k => k.startsWith(`${e.path}/`))
    if (!under.length) throw new Error(`ENOENT: ${e.path}`)
    const names = [...new Set(under.map(k => k.slice(e.path.length + 1).split('/')[0] as string))]
    return { value: names.map(name => ({ name, kind: `${e.path}/${name}` in files ? 'file' : 'dir', size: 0 })) } as never
  })
  on('process.run', ($, e) => {
    const [cmd, ...rest] = e.argv
    const r = (exitCode: number, stdout = '', stderr = '') => ({ value: { exitCode, stdout, stderr, isStdoutTruncated: false, isStderrTruncated: false } })
    if (cmd === '__modkit' && (rest[0] === 'hold' || rest[0] === 'release')) {
      const fails = rest[0] === 'hold' ? init.holdFails : init.releaseFails
      if (fails) return r(1, '', fails)
      order.push(`${rest[0]} ${rest[1]}`)
      return r(0)
    }
    if (cmd === 'mkdir') return r(0)
    if (cmd === 'mv') {
      const [a, b] = rest.filter(x => !x.startsWith('-')) as [string, string]
      if (!(a in files)) return r(1, '', `mv: ${a}: No such file or directory`)
      if (b === init.mvFailsTo) return r(1, '', `mv: rename ${a} to ${b}: Permission denied`)
      if (rest.includes('-n') && b in files) return r(0)
      files[b] = files[a] as string
      delete files[a]
      return r(0)
    }
    if (cmd === 'gh' && rest[0] === 'api') {
      ghCalls.push(rest[1] as string)
      // Real gh fills {owner}/{repo} from the folder's git remote, which a folder that is no
      // repository has none of (#4319).
      if ((rest[1] as string).includes('{owner}') && init.noRepo) return r(1, '', 'unable to expand placeholder in path: failed to run git: fatal: not a git repository (or any of the parent directories): .git')
      const a = gh[rest[1] as string] ?? { exitCode: 1, stderr: `gh: Not Found (HTTP 404)` }
      return r(a.exitCode, a.stdout ?? '', a.stderr ?? '')
    }
    return r(1, '', 'unexpected')
  })
  on('session.repo', () => (init.noRepo ? { value: null } : { value: { root: init.root ?? '/repo', remote: 'git@github.com:x/repo.git', internal: false, name: null } }) as never)
  on('session.root', () => ({ value: init.noRepo ? `${'/Users'}/x` : '/repo' }) as never)
  on('session.id', () => ({ value: session.id }) as never)
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('command.list', () => ({ value: ['handoff', 'compact', ...(init.slash ?? ['orchestrate'])].map(name => ({ name, description: '', source: 'user' })) }) as never)
  // Another command the handoff runs (Use on a handoff that starts with one), as Claude Code runs it.
  on('command.run', ($, e, next) => {
    if (e.command === 'handoff') return next(e)
    order.push('run')
    init.submit?.()
    ran.push({ command: e.command, args: e.args })
    return { text: '' }
  })
  on('command.register', ($, e) => {
    commands.push(e.name)
    return { value: { command: e.name } } as never
  })
  on('tool.register', ($, e) => {
    tools.push(e.name)
    return { value: { tool: `mcp__handoff__${e.name}` } } as never
  })
  on('prompt.submit', ($, e) => {
    order.push('submit')
    init.submit?.()
    submitted.push({ text: e.text, asUser: (e.origin as { asUser?: boolean }).asUser })
    return { text: e.text }
  })
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    logs.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine band</Text>
  })
  return { files, stored, session, gh, ghCalls, toasts, logs, submitted, ran, commands, tools, clock, order }
}

const start = async ($: { session: { start: (e: never) => Promise<unknown> } }, clock: { settle: () => Promise<void> }, isInteractive = true) => {
  await $.session.start({ cwd: '/repo', surface: isInteractive ? 'terminal' : null, isInteractive } as never)
  await clock.settle()
}
const BASELINE = [
  { kind: 'milestone', number: 18, state: 'open', updatedAt: 'm' },
  { kind: 'issue', number: 615, state: 'open', updatedAt: 'a' },
]
// A handoff as saved before #4330, one per folder, still read and offered where it was saved.
const saved = (over: object = {}) => JSON.stringify({ v: 1, repo: '/repo', savedAt: T0 - 3 * HOUR, title: 'Continue milestone 18 design rounds', prompt: PROMPT, baseline: BASELINE, ...over })
// A handoff as saved since: filed under its GitHub repository, in the file of the session that saved it.
const line = (session: string, over: object = {}) => JSON.stringify({ v: 2, repo: 'x/repo', session, savedAt: T0 - 3 * HOUR, title: 'Continue milestone 18 design rounds', prompt: PROMPT, baseline: BASELINE, ...over })
// GitHub as it stood when the handoff was saved: milestone 18 and #615 both open, unchanged.
const M18 = { 'repos/x/repo/milestones/18': issue('open', 'm') }

const band = { plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false, isWorking: false, maxRows: 20, bodyColumns: 120, scroll: { offset: 0, bodyRows: 20 }, view: {} } } as never
type El = { type: string; key?: string; props: Record<string, unknown>; children: (El | string)[] }
type Ui = { findAll: (q: { type: string }) => Promise<El[]>; find: (q: object) => Promise<El | undefined>; press: (t: object) => Promise<unknown>; unmount: () => Promise<void> }
const textOf = (el: El | string): string => (typeof el === 'string' ? el : el.type === 'Button' ? `[${String(el.props.label)}]` : (el.children ?? []).map(textOf).join(''))
// The band as Dan reads it, one string per line; 'engine band' when the handoff shows nothing.
const lines = async (ui: Ui) => {
  const rows = (await ui.findAll({ type: 'Box' })).filter(b => String(b.key ?? b.props.key ?? '').startsWith('line:'))
  if (rows.length) return rows.map(textOf)
  return (await ui.findAll({ type: 'Text' })).map(textOf)
}
const mount = async ($: { ui: { mount: (t: never) => Promise<unknown> } }) => (await $.ui.mount(band)) as unknown as Ui

test('/handoff asks Claude to write it, and the save stores it with what it names as GitHub has them now', withKit, async ($, on) => {
  const w = world(on, { gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  expect(w.commands).toEqual(['handoff'])
  expect(w.tools).toEqual(['save'])
  await $.command.run({ command: 'handoff', args: 'stop before building' } as never)
  await w.clock.settle()
  expect([w.toasts, w.logs]).toEqual([[], []])
  expect(w.submitted).toHaveLength(1)
  expect(w.submitted[0]?.text).toContain('mcp__handoff__save')
  expect(w.submitted[0]?.text).toContain('stop before building')
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'Continue milestone 18 design rounds', prompt: PROMPT } as never)) as { result?: string; deny?: string }
  expect(r.deny).toBeUndefined()
  expect(r.result).toContain(PROMPT)
  expect(r.result).toContain('The next session started in x/repo offers it above the prompt.')
  expect(JSON.parse(w.files[LINE_A] as string)).toEqual({
    v: 2,
    repo: 'x/repo',
    session: 'sess-a',
    savedAt: T0,
    title: 'Continue milestone 18 design rounds',
    prompt: PROMPT,
    baseline: BASELINE,
  })
})

test('Claude cannot write a handoff on its own: the save is refused until Dan runs /handoff', withKit, async ($, on) => {
  const w = world(on)
  await start($, w.clock)
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'T', prompt: 'P' } as never)) as { deny?: string; isError?: boolean; text?: string }
  expect(r.deny ?? r.text).toBe('A handoff is written only when Dan runs /handoff.')
  expect(Object.keys(w.files)).toEqual([])
})

// #707: this mod answers its save tool itself, so the secret guard beneath it never sees the call;
// it asks mod-kit's screen first. A handoff carrying a token is refused before it is written to disk
// or anything is read from GitHub for it.
test('a handoff a guard refuses is refused before anything is written or read (#707)', withKit, async ($, on) => {
  const w = world(on)
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'Keys', prompt: `${PROMPT} The key is SCREEN-REFUSES.` } as never)) as { deny?: string; text?: string }
  expect(r.deny ?? r.text).toBe('Blocked: this message contains a secret. Refer to it by its name, not its value.')
  expect(Object.keys(w.files)).toEqual([])
})

test('a save with no title or no prompt is refused, naming what is missing', withKit, async ($, on) => {
  const w = world(on)
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: ' ', prompt: PROMPT } as never)) as { deny?: string; text?: string }
  expect(r.deny ?? r.text).toBe('The handoff needs a title of a few words and the whole opening prompt.')
  expect(Object.keys(w.files)).toEqual([])
})

test('a new /handoff in the same session replaces its own saved one, and the old one is archived, never deleted', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_A]: line('sess-a') }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await $.tool.call({ tool: 'mcp__handoff__save', title: 'New work', prompt: 'Pick up #615.' } as never)
  expect(JSON.parse(w.files[LINE_A] as string).title).toBe('New work')
  expect(JSON.parse(w.files[`${GDIR}/archive/${T0}-replaced-sess-a.json`] as string).title).toBe('Continue milestone 18 design rounds')
})

// #4330: two lines of work in one repository, told apart by the session that saved each.
test('a save by a second line of work never replaces the first line handoff', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_B]: line('sess-b', { title: 'Continue milestone 30' }), [CURRENT]: saved({ title: 'Older work' }) }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'Finish #615 and continue milestone 29', prompt: 'Continue milestone 29.' } as never)) as { deny?: string }
  expect(r.deny).toBeUndefined()
  expect(JSON.parse(w.files[LINE_B] as string).title).toBe('Continue milestone 30')
  expect(JSON.parse(w.files[CURRENT] as string).title).toBe('Older work')
  expect(JSON.parse(w.files[LINE_A] as string).title).toBe('Finish #615 and continue milestone 29')
  expect(Object.keys(w.files).filter(k => k.includes('/archive/'))).toEqual([])
})

// #4319: a handoff starting with a slash command is sent by Use as that command, so the save refuses
// one this session has no such command for, rather than Use failing on it later.
test('a save starting with a command this session does not have is refused, naming it', withKit, async ($, on) => {
  const w = world(on, { slash: [] })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'Continue milestone 30', prompt: '/orchestrate Continue milestone 30.' } as never)) as { deny?: string; text?: string }
  expect(r.deny ?? r.text).toBe('The handoff starts with /orchestrate, a command this session does not have, so Use could not run it. Start the prompt with words, or with a command this session has.')
  expect(Object.keys(w.files)).toEqual([])
})

// #4319: outside a repository the repository comes from the save, never from the prompt's words.
test('a save from a folder that is no repository needs the repository, and its checks ask GitHub for that one', withKit, async ($, on) => {
  const w = world(on, {
    noRepo: true,
    gh: { 'repos/danwright32/claude-config': { exitCode: 0, stdout: '{}' }, 'repos/danwright32/claude-config/milestones/30': issue('open', 'm'), 'repos/danwright32/claude-config/issues/615': issue('open', 'a') },
  })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  expect(w.submitted[0]?.text).toContain('`repository`')
  const missing = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'Continue milestone 30', prompt: 'Work in danwright32/claude-config. Read #615.' } as never)) as { deny?: string; text?: string }
  expect(missing.deny ?? missing.text).toBe('This session is in no GitHub repository, so the save needs `repository`: the owner/name of the repository this work belongs to.')
  expect(Object.keys(w.files)).toEqual([])
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'Continue milestone 30', prompt: 'Work in danwright32/claude-config. Read #615.', repository: 'danwright32/claude-config' } as never)) as { deny?: string; result?: string }
  expect(r.deny).toBeUndefined()
  const rec = JSON.parse(w.files[lineOf('sess-a', `${'/Users'}/x/.claude/state/handoff/github/danwright32/claude-config`)] as string)
  expect(rec.repo).toBe('danwright32/claude-config')
  expect(rec.baseline).toEqual([
    { kind: 'milestone', number: 30, state: 'open', updatedAt: 'm' },
    { kind: 'issue', number: 615, state: 'open', updatedAt: 'a' },
  ])
  expect(w.ghCalls.filter(p => p.includes('{owner}'))).toEqual([])
})

test('a save naming a repository GitHub does not have is refused with its reason, and nothing is written', withKit, async ($, on) => {
  const w = world(on, { noRepo: true })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'T', prompt: 'P', repository: 'danwright32/nope' } as never)) as { deny?: string; text?: string }
  expect(r.deny ?? r.text).toBe('The handoff could not be saved: GitHub could not find danwright32/nope (gh: Not Found (HTTP 404)).')
  expect(Object.keys(w.files)).toEqual([])
})

test('a save naming another repository than the one the session is in is refused', withKit, async ($, on) => {
  const w = world(on)
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  expect(w.submitted[0]?.text).not.toContain('`repository`')
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'T', prompt: 'P', repository: 'someone/else' } as never)) as { deny?: string; text?: string }
  expect(r.deny ?? r.text).toBe('This session is in x/repo, and a handoff is saved for the repository its session is in: leave `repository` out.')
  expect(Object.keys(w.files)).toEqual([])
})

test('the next session start shows the handoff with its age, amber lead, then Use and Dismiss', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_B]: line('sess-b') }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['Handoff saved 3h ago: Continue milestone 18 design rounds', '[Use]  [Dismiss]'])
  expect((await ui.find({ type: 'Text', text: 'Handoff saved 3h ago: ' }))?.props).toMatchObject({ color: 'warning', bold: true })
  await ui.unmount()
})

// A handoff saved before #4330, in its folder's one current.json, is read and offered as it was.
test('a handoff saved in the old one per folder file is still offered, used and checked against the session repository', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('closed', 'b') } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['Handoff saved 3h ago: Continue milestone 18 design rounds', '   changed since: #615 closed', '[Use]  [Dismiss]'])
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.submitted).toEqual([{ text: PROMPT, asUser: true }])
  expect(JSON.parse(w.files[`${DIR}/archive/${T0}-used.json`] as string).prompt).toBe(PROMPT)
  await ui.unmount()
})

// #4319: one saved before in a folder that is no repository has no repository to be checked
// against, and says so rather than asking gh to guess one from the folder.
test('an old handoff saved outside a repository says its names have no repository to be checked against', withKit, async ($, on) => {
  const HOME_DIR = `${'/Users'}/x/.claude/state/handoff/Users_x`
  const w = world(on, { noRepo: true, files: { [`${HOME_DIR}/current.json`]: saved({ repo: `${'/Users'}/x`, baseline: [] }) } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual([
    'Handoff saved 3h ago: Continue milestone 18 design rounds',
    '   milestone 18 could not be checked: it was saved outside a GitHub repository, so there is none to ask',
    '   #615 could not be checked: it was saved outside a GitHub repository, so there is none to ask',
    '[Use]  [Dismiss]',
  ])
  expect(w.ghCalls).toEqual([])
  await ui.unmount()
})

// #4330: a compaction, a resume or a reload of the mod is no new start, so nothing is offered then,
// whatever another session saved meanwhile.
test('a compact offers no handoff another session saved', withKit, async ($, on) => {
  const w = world(on, { gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['engine band'])
  w.files[LINE_B] = line('sess-b', { title: 'Continue milestone 30' })
  w.files[CURRENT] = saved()
  await start($, w.clock)
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

// A resume in a new process keeps the session's id, which this Mac has already seen start.
test('a resume offers nothing, even in a new process', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_B]: line('sess-b') }, stored: { 'started:sess-a': T0 - HOUR }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

// /clear starts a conversation with a new id: a new start, which offers what is saved.
test('a start under a new session id offers what is saved', withKit, async ($, on) => {
  const w = world(on, { gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  w.files[LINE_B] = line('sess-b')
  w.session.id = 'sess-c'
  await start($, w.clock)
  const ui = await mount($)
  expect((await lines(ui))[0]).toBe('Handoff saved 3h ago: Continue milestone 18 design rounds')
  await ui.unmount()
})

test('a start that cannot be told new offers nothing, says why, and the session still starts', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_B]: line('sess-b') }, storeFails: 'the store is locked', gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  const r = await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
  await w.clock.settle()
  expect(r).toEqual({ cwd: '/repo' })
  expect(w.commands).toEqual(['handoff'])
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['engine band'])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toMatch(/^A saved handoff was not offered: whether this session is newly started could not be read \(\S.*\)\.$/)
  await ui.unmount()
})

test('session starts older than two weeks are forgotten, at most once a day', withKit, async ($, on) => {
  const w = world(on, { stored: { 'started:old': T0 - 15 * 24 * HOUR, 'started:recent': T0 - 13 * 24 * HOUR, 'started:junk': 'x', other: 1 } })
  await start($, w.clock)
  expect(w.stored).toEqual({ 'started:recent': T0 - 13 * 24 * HOUR, other: 1, 'started:sess-a': T0, 'started-swept': T0 })
  w.stored['started:old'] = T0 - 20 * 24 * HOUR
  w.session.id = 'sess-c'
  await start($, w.clock)
  expect(w.stored['started:old']).toBe(T0 - 20 * 24 * HOUR)
})

// The band draws one handoff, so with more than one saved the newest is offered and the others wait,
// untouched, for a later new start (listing each with its own buttons waits on a design round, #4441).
test('with more than one saved, the newest is offered, and Use on it leaves the others saved', withKit, async ($, on) => {
  const w = world(on, {
    files: { [CURRENT]: saved({ title: 'Older work' }), [LINE_B]: line('sess-b', { savedAt: T0 - HOUR, title: 'Continue milestone 30', prompt: 'Continue milestone 30.', baseline: [] }) },
    gh: { ...M18, 'repos/x/repo/milestones/30': issue('open', 'm'), 'repos/x/repo/issues/615': issue('open', 'a') },
  })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['Handoff saved 1h ago: Continue milestone 30', '[Use]  [Dismiss]'])
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.submitted).toEqual([{ text: 'Continue milestone 30.', asUser: true }])
  expect(LINE_B in w.files).toBe(false)
  expect(JSON.parse(w.files[CURRENT] as string).title).toBe('Older work')
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

test('something it names that changed since gets its own grey line under it (an injected issue state change)', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('closed', 'b') } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['Handoff saved 3h ago: Continue milestone 18 design rounds', '   changed since: #615 closed', '[Use]  [Dismiss]'])
  expect((await ui.find({ type: 'Text', text: '   changed since: #615 closed' }))?.props).toMatchObject({ dimColor: true })
  expect((await ui.find({ type: 'Text', text: '   changed since: #615 closed' }))?.props.color).toBeUndefined()
  await ui.unmount()
})

test('a name GitHub cannot be asked about is said so on the band, never shown as current (L61)', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': { exitCode: 1, stderr: 'error connecting to api.github.com\nmore' } } })
  await start($, w.clock)
  const ui = await mount($)
  expect((await lines(ui))[1]).toBe('   #615 could not be checked: error connecting to api.github.com')
  await ui.unmount()
})

test('a worktree of the repository sees the repository handoff: keyed on the repository, not the folder', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await $.session.start({ cwd: '/repo/.claude/worktrees/wt', surface: 'terminal', isInteractive: true } as never)
  await w.clock.settle()
  const ui = await mount($)
  expect((await lines(ui))[0]).toBe('Handoff saved 3h ago: Continue milestone 18 design rounds')
  await ui.unmount()
})

test('Use submits the handoff as Dan, archives it as used, and it is never offered again', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_B]: line('sess-b') }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.submitted).toEqual([{ text: PROMPT, asUser: true }])
  expect(LINE_B in w.files).toBe(false)
  expect(JSON.parse(w.files[`${GDIR}/archive/${T0}-used-sess-b.json`] as string).prompt).toBe(PROMPT)
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

// #4319: Claude Code refuses a submitted prompt that starts with a slash, so such a handoff is run as
// the command it starts with, through the same hold on a reload.
test('Use on a handoff starting with a slash command runs that command with the rest as its arguments', withKit, async ($, on) => {
  const SLASH = '/orchestrate Continue milestone 18 in claude-config.\nRead #615 first.'
  const w = world(on, { files: { [LINE_B]: line('sess-b', { prompt: SLASH }) }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.toasts).toEqual([])
  expect(w.submitted).toEqual([])
  expect(w.ran).toEqual([{ command: 'orchestrate', args: 'Continue milestone 18 in claude-config.\nRead #615 first.' }])
  expect(w.order).toEqual([held('use', 'the handoff Use sent'), 'run', letGo('use')])
  expect(LINE_B in w.files).toBe(false)
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

test('Use after another session already took it submits nothing and says so', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  delete w.files[CURRENT]
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.submitted).toEqual([])
  expect(w.toasts).toEqual(['This handoff was already used or dismissed in another session.'])
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

test('a Use that cannot send puts the handoff back and says why', withKit, async ($, on) => {
  const w = world(on, {
    files: { [CURRENT]: saved() },
    gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') },
    submit: () => {
      throw new Error('the session is closing')
    },
  })
  await start($, w.clock)
  const ui = await mount($)
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(JSON.parse(w.files[CURRENT] as string).prompt).toBe(PROMPT)
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toMatch(/^Use did not send the handoff: \S/)
  expect((await lines(ui))[0]).toBe('Handoff saved 3h ago: Continue milestone 18 design rounds')
  await ui.unmount()
})

// #1299: a mod-kit older than handoff, with no clearBandRow, is said as the two mods out of step.
test('a mod-kit with no clearBandRow is said as out of step when Dismiss cannot take the band down, never as a TypeError (#1299)', withOldKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  await ui.press({ key: 'handoff:dismiss' })
  await w.clock.settle()
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toContain('The handoff button did not finish: handoff and mod-kit are out of step in this session: the mod-kit loaded here has no clearBandRow')
  expect(w.toasts[0]).not.toContain('is not a function')
  await ui.unmount()
})

test('Dismiss archives it without sending anything', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  await ui.press({ key: 'handoff:dismiss' })
  // The press is taken at once and its work done on a timer (#939), as Use's is.
  await w.clock.settle()
  expect(w.submitted).toEqual([])
  expect(CURRENT in w.files).toBe(false)
  expect(`${DIR}/archive/${T0}-dismissed.json` in w.files).toBe(true)
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

test('a saved handoff that cannot be read is named in one dim line, never offered or taken for none', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: '{"v":1,' } })
  await start($, w.clock)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['engine band'])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toMatch(/^The saved handoff could not be read \(\/Users\/x\/\.claude\/state\/handoff\/repo\/current\.json\): \S/)
  // #1299: built with errorText, which keeps an error that is no skew word for word.
  let parsed = ''
  try {
    JSON.parse('{"v":1,')
  } catch (err) {
    parsed = (err as Error).message
  }
  expect(w.logs[0]).toContain(`: not JSON (${parsed}).`)
  await ui.unmount()
})

test('a session with no one at the prompt shows nothing and reads nothing', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() } })
  await start($, w.clock, false)
  const ui = await mount($)
  expect(await lines(ui)).toEqual(['engine band'])
  await ui.unmount()
})

for (const button of ['use', 'dismiss'] as const) {
  test(`${button === 'use' ? 'Use' : 'Dismiss'} on a handoff replaced since the band showed it acts on nothing, and the band shows the new one`, withKit, async ($, on) => {
    const w = world(on, { files: { [LINE_B]: line('sess-b') }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
    await start($, w.clock)
    const ui = await mount($)
    // The session of that line saved a new handoff after this band was drawn.
    w.files[LINE_B] = line('sess-b', { savedAt: T0 - MIN, title: 'Newer work', prompt: 'Pick up the next one.', baseline: [] })
    await ui.press({ key: `handoff:${button}` })
    await w.clock.settle()
    expect(w.submitted).toEqual([])
    expect(JSON.parse(w.files[LINE_B] as string).title).toBe('Newer work')
    expect(w.toasts).toEqual(['The handoff was replaced since this session started; the band now shows the new one.'])
    expect(await lines(ui)).toEqual(['Handoff saved 1m ago: Newer work', '[Use]  [Dismiss]'])
    await ui.unmount()
  })
}

// A band drawn before #4330 stays on screen across a reload of the mod, and its shown record names
// no file: it showed the one per folder handoff. Stood in by dropping the file from the record.
const shownWithoutFile: { name: string; register: Register } = {
  name: 'shown-without-file',
  register: on => {
    on('state.set', ($, e, next) => {
      const w = e as unknown as { plugin: string; key: string; value: unknown }
      if (w.plugin !== 'handoff' || w.key !== 'shown' || !w.value) return next(e)
      const { file: _file, ...rest } = w.value as { file?: string }
      return next({ ...e, value: rest } as never)
    })
  },
}
test('a press on a band drawn before handoffs had a file each acts on the one per folder handoff', { plugins: [modKit, shownWithoutFile] }, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved(), [LINE_B]: line('sess-b', { savedAt: T0 - 4 * HOUR }) }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  const ui = await mount($)
  expect((await lines(ui))[0]).toBe('Handoff saved 3h ago: Continue milestone 18 design rounds')
  await ui.press({ key: 'handoff:dismiss' })
  await w.clock.settle()
  await ui.unmount()
  expect(CURRENT in w.files).toBe(false)
  expect(`${DIR}/archive/${T0}-dismissed.json` in w.files).toBe(true)
  expect(JSON.parse(w.files[LINE_B] as string).savedAt).toBe(T0 - 4 * HOUR)
})

test('a save that cannot be moved into place is refused with the reason, not reported as saved', withKit, async ($, on) => {
  const w = world(on, { gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') }, mvFailsTo: LINE_A })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'T', prompt: PROMPT } as never)) as { deny?: string; text?: string; result?: string }
  expect(r.result).toBeUndefined()
  expect(r.deny ?? r.text).toBe(`The handoff could not be saved: mv: rename ${GDIR}/.line-sess-a.json.tmp to ${LINE_A}: Permission denied`)
  expect(LINE_A in w.files).toBe(false)
})

test('/handoff whose prompt cannot be submitted says so in a toast', withKit, async ($, on) => {
  const w = world(on, {
    submit: () => {
      throw new Error('the session is closing')
    },
  })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toMatch(/^\/handoff could not ask for the handoff: \S/)
})

test('a handoff that cannot be offered at all says why in one dim line', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, noHome: true })
  await start($, w.clock)
  expect(w.logs).toEqual(['The saved handoff could not be offered: HOME is not set.'])
})

test('a Use that cannot send never puts its handoff back over a newer one saved meanwhile', withKit, async ($, on) => {
  const newer = saved({ savedAt: T0 - MIN, title: 'Newer work', prompt: 'Pick up the next one.', baseline: [] })
  const box: { w?: ReturnType<typeof world> } = {}
  box.w = world(on, {
    files: { [CURRENT]: saved() },
    gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') },
    submit: () => {
      ;(box.w as ReturnType<typeof world>).files[CURRENT] = newer
      throw new Error('the session is closing')
    },
  })
  const w = box.w
  await start($, w.clock)
  const ui = await mount($)
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(JSON.parse(w.files[CURRENT] as string).title).toBe('Newer work')
  expect(JSON.parse(w.files[`${DIR}/archive/${T0}-used.json`] as string).title).toBe('Continue milestone 18 design rounds')
  // The engine words the refusal its own way; what matters is the newer one being named as kept.
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toMatch(/^Use did not send the handoff: \S.*\. A newer one was saved meanwhile, so this one stays in the archive\.$/)
  await ui.unmount()
})

test('a save whose old handoff cannot be archived is refused, and the old one is kept', withKit, async ($, on) => {
  const w = world(on, { files: { [LINE_A]: line('sess-a') }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') }, mvFailsTo: `${GDIR}/archive/${T0}-replaced-sess-a.json` })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  const r = (await $.tool.call({ tool: 'mcp__handoff__save', title: 'New work', prompt: 'Pick up #615.' } as never)) as { deny?: string; text?: string; result?: string }
  expect(r.result).toBeUndefined()
  expect(r.deny ?? r.text).toBe(`The handoff could not be saved: the one it replaces could not be archived (mv: rename ${LINE_A} to ${GDIR}/archive/${T0}-replaced-sess-a.json: Permission denied)`)
  expect(JSON.parse(w.files[LINE_A] as string).title).toBe('Continue milestone 18 design rounds')
})

// #2132: a prompt handoff sends waits until the session is idle, and a reload of handoff in that
// time would drop it, so each one holds mod-kit's reload of handoff back until it is sent, sent or not.
const HOUR_MS = 60 * 60_000
const held = (id: string, what: string) => `hold ${JSON.stringify({ mod: 'handoff', id, what, ms: HOUR_MS })}`
const letGo = (id: string) => `release ${JSON.stringify({ mod: 'handoff', id })}`
test('/handoff and Use each hold back a reload of handoff while their prompt waits to be sent, and let go once it is (#2132)', withKit, async ($, on) => {
  const w = world(on, { files: { [CURRENT]: saved() }, gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') } })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  expect(w.order).toEqual([held('write', 'the prompt asking for the handoff'), 'submit', letGo('write')])
  const ui = await mount($)
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.order.slice(3)).toEqual([held('use', 'the handoff Use sent'), 'submit', letGo('use')])
  await ui.unmount()
})

test('a prompt that cannot be sent still lets go of its hold, and says why as before (#2132)', withKit, async ($, on) => {
  const w = world(on, {
    files: { [CURRENT]: saved() },
    gh: { ...M18, 'repos/x/repo/issues/615': issue('open', 'a') },
    submit: () => {
      throw new Error('the session is closing')
    },
  })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  const ui = await mount($)
  await ui.press({ key: 'handoff:use' })
  await w.clock.settle()
  expect(w.order).toEqual([held('write', 'the prompt asking for the handoff'), 'submit', letGo('write'), held('use', 'the handoff Use sent'), 'submit', letGo('use')])
  expect(w.toasts).toHaveLength(2)
  await ui.unmount()
})

test('a hold mod-kit refuses is said in the debug log, and the prompt is sent as before (#2132)', withKit, async ($, on) => {
  const w = world(on, { holdFails: 'mod-kit is not loaded' })
  await start($, w.clock)
  await $.command.run({ command: 'handoff', args: '' } as never)
  await w.clock.settle()
  expect(w.order).toEqual(['submit'])
  expect(w.submitted).toHaveLength(1)
  expect(w.logs).toEqual(["handoff: could not hold back a reload while it waits on the prompt asking for the handoff, so one now would drop that wait (mod-kit is not loaded)"])
})
