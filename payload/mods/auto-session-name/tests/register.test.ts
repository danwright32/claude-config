import { expect, mock } from 'claude-code/testing'
import { never, test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { githubRepo, repoName } from './mod-kit/hooks/repo.ts'
import { isDans } from './mod-kit/hooks/origin.ts'
import { keysGoElsewhere } from '../hooks/midturn.ts'
import type { Known } from '../hooks/known.ts'
import { plainWhy } from '../hooks/heldback.ts'
import { register } from '../hooks/register.ts'
import { losesImage } from '../hooks/typing.ts'

const MIN = 60_000
const MENU_MS = 11_000
const T0 = 1_000 * MIN

type Msg = { role: 'user' | 'assistant'; text: string; toolUses: never[] }
type Reply = string | { failed: 'api-error' | 'empty-reply' | 'aborted' } | 'throws'
type Rename = 'set' | 'refused' | 'refused-for-mod' | 'unknown' | 'throws'
// The repository the session runs in, as $.session.repo() answers it: none by default, so the
// tests about naming itself see the name alone; 'throws' is a repository that cannot be read.
type Repo = { root: string; remote: string | null } | null | 'throws'
type LiveRecord = { sessionId?: string; bridgeSessionId?: string; name?: string; nameSource?: string; status?: string }
type Connect = 'opens' | 'disconnects' | 'slow' | 'late' | 'silent' | 'canceled' | 'refused' | 'throws'
type Account = { accountUuid: string; organizationUuid: string }
type Opts = { replies?: Reply[]; rename?: Rename; messages?: Msg[]; messagesThrow?: boolean; holdHaiku?: Promise<void>; holdRename?: Promise<void>; repo?: Repo; kitFails?: boolean; dropsPrompts?: boolean; live?: LiveRecord | 'junk'; account?: Account; store?: Record<string, unknown>; storeFails?: boolean | string; reasonsWait?: Promise<void>; accountFailsAt?: number; label?: string; labelFails?: boolean; connect?: Connect | Connect[]; terminal?: Partial<Terminal> }
type Step = 'process' | 'find' | 'box' | 'again'
type Fails = 'missing' | 'refused' | 'hangs' | 'late'
type Terminal = {
  app: string
  found: string
  process: string
  box: { text: string; cursor: number }
  hasDialog: boolean
  editor: string
  isConfigUnread: boolean
  fails: Partial<Record<'find' | 'type', Fails>>
  atStep: Partial<Record<Step, () => void | Promise<unknown>>>
  onType: (how: string) => Promise<void>
  typeAnswer?: string
  isUnplaced?: boolean
  panes: number
  finds: number
  isAsked?: boolean
  models: number
  onCheck?: () => Promise<void>
  onBox?: () => Promise<void>
  onNow?: () => void
  onTool?: (tool: string) => Promise<void>
  onAsk?: () => Promise<void>
  typed: string[]
}

const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const never = (member: string) => async () => { throw new Error(`mod-kit's ${member} is not stood in by these tests`) }
      const modkit = {
        repo: async (input: { root?: string | null; remote: string | null }) => {
          const r = await built.process.run(['__modkit', 'repo', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
          return JSON.parse(r.stdout) as { github: string | null; name: string | null }
        },
        blocked: never('blocked'),
        card: never('card'),
        commands: never('commands'),
        writes: never('writes'),
        git: never('git'),
        gh: never('gh'),
        mergeHelper: never('mergeHelper'),
        goal: never('goal'),
        ghRepo: never('ghRepo'),
        linkRepo: never('linkRepo'),
        pipeline: never('pipeline'),
        workingTree: never('workingTree'),
        branch: never('branch'),
        bandRow: never('bandRow'),
        clearBandRow: never('clearBandRow'),
        pane: never('pane'),
        clearPane: never('clearPane'),
        screen: never('screen'),
        press: never('press'),
        clickable: never('clickable'),
        // #1135: whether a prompt is Dan's words, read by the world with mod-kit's own copy.
        isDans: async (input: { origin: unknown }) => {
          // A mod-kit loaded before it had the reader (a reload can leave one, standing rule 5).
          if ((input as { origin?: { breaks?: true } }).origin?.breaks) throw new TypeError('$.modkit.isDans is not a function')
          const r = await built.process.run(['__modkit', 'isDans', JSON.stringify(input)])
          if (r.exitCode !== 0) throw new Error(r.stderr)
          return JSON.parse(r.stdout) as boolean
        },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        hold: async () => { throw new Error("mod-kit's hold is not stood in by these tests") },
        release: async () => { throw new Error("mod-kit's release is not stood in by these tests") },
        pythonText: async () => { throw new Error("mod-kit's pythonText is not stood in by these tests") },
        login: async () => undefined,
        account: async () => {
          const r = await built.process.run(['__modkit', 'account'])
          return JSON.parse(r.stdout) as Account
        },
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
  },
}
const switcher: { name: string; register: Register } = {
  name: 'switcher',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      await $.modkit.login({ account: JSON.parse(String((e as { command?: string }).command)) as never })
      return { deny: 'raised' }
    })
  },
}
const withKit = { plugins: [modKit] }
const withSwitch = { plugins: [modKit, switcher] }
// #1299: the same, with a mod-kit loaded before it had isDans.
const withOldKit = { plugins: [modKit, { name: 'kit-lacks-is-dans', register: (() => undefined) as Register }] }

const WORK: Account = { accountUuid: 'work', organizationUuid: 'org' }
const OTHER: Account = { accountUuid: 'other', organizationUuid: 'org' }
const HOME = `${'/Users'}/x`
const LABEL = 'CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX'
const RECORDS = `${HOME}/.claude/sessions`

const exchange = (): Msg[] => [
  { role: 'user', text: 'Build the auto session name mod from issue 635', toolUses: [] },
  { role: 'assistant', text: 'Reading the issue and the mod API first.', toolUses: [] },
]

// The engine beneath the mod: the clock, the session, Haiku and the built-in /rename. Every Haiku
// prompt, every rename asked of the engine and every transcript line is recorded.
const world = (on: On, o: Opts = {}) => {
  const w = {
    prompts: [] as string[],
    renames: [] as { args: string; origin: unknown }[],
    connects: [] as string[],
    connected: () => {},
    disconnect: async () => {},
    turnEnd: undefined as (() => unknown) | undefined,
    turnStart: undefined as (() => unknown) | undefined,
    dropped: -Infinity,
    menus: 0,
    logs: [] as string[],
    debug: [] as string[],
    messages: o.messages ?? exchange(),
    agents: [] as { id: string; status: string }[],
    repo: o.repo ?? null,
    repoReads: 0,
    live: o.live as LiveRecord | 'junk' | undefined,
    account: o.account ?? WORK,
    accountReads: 0,
    isAccountUnreadable: false,
    id: 's1',
    leftBehind: { sessionId: 'someone-else', bridgeSessionId: 'entry-of-another' } as Record<string, string>,
    store: o.store ?? ({} as Record<string, unknown>),
    // Whether the opening messages were sent through prompt.submit yet (start does it once).
    isOpened: false,
    label: o.label as string | undefined,
    labelSets: 0,
    terminal: {
      app: o.terminal ? 'Apple_Terminal' : 'other',
      found: 'tab 300 1\nunread\n',
      process: '41 ttys004  S+\n',
      box: { text: '', cursor: 0 },
      hasDialog: false,
      editor: 'normal',
      isConfigUnread: false,
      fails: {},
      atStep: {},
      onType: async () => {},
      finds: 0,
      panes: 0,
      models: 0,
      typed: [],
      ...o.terminal,
    } as Terminal,
  }
  const answers = (stdout: string, exitCode = 0, stderr = exitCode ? 'Not authorized to send Apple events to Terminal. (-1743)' : '') => ({ value: { exitCode, stdout, stderr, isStdoutTruncated: false, isStderrTruncated: false } }) as never
  const step = (at: Step) => w.terminal.atStep[at]?.()
  const failing = (how: Fails) => {
    if (how === 'refused') return answers('', 1)
    if (how === 'late') return answers('', 1, 'execution error: Terminal got an error: AppleEvent timed out. (-1712)')
    return { deny: how === 'missing' ? 'no such file: /usr/bin/osascript' : 'timed out after 6000 ms' } as never
  }
  const onWithNow = ((event: string, hook: (...given: unknown[]) => unknown) =>
    on(event as never, (event === 'clock.now' ? (...given: unknown[]) => (w.terminal.onNow?.(), hook(...given)) : hook) as never)) as On
  const clock = mock.clock(onWithNow, { now: T0 })
  on('env.get', ($, e) => ({ value: e.name === 'HOME' ? HOME : e.name === 'TERM_PROGRAM' ? w.terminal.app : e.name === LABEL ? w.label : undefined }) as never)
  on('env.set', ($, e) => {
    if (e.name !== LABEL) return { deny: `these tests do not stand in ${e.name}` } as never
    w.labelSets += 1
    if (o.labelFails) return { value: { deny: 'your organization holds it' } } as never
    w.label = e.value
    return { value: {} } as never
  })
  on('fs.list', ($, e) => {
    if (e.path !== RECORDS || w.live === undefined) return { deny: `ENOENT: no such folder, '${e.path}'` } as never
    return { value: ['7.json', '7.abc.key', '41.json'].map(name => ({ name, kind: 'file', size: 1, mtimeMs: name === '41.json' ? 5 : 1 })) } as never
  })
  on('fs.read', ($, e) => {
    if (e.path === `${RECORDS}/7.json`) return { value: JSON.stringify(w.leftBehind) } as never
    if (e.path !== `${RECORDS}/41.json` || w.live === undefined) return { deny: `ENOENT: no such file, '${e.path}'` } as never
    return { value: w.live === 'junk' ? '{"sessionId":' : JSON.stringify({ sessionId: w.id, ...w.live }) } as never
  })
  on('store.get', ($, e) => (o.storeFails === true || (o.storeFails && e.key.startsWith(o.storeFails)) ? { deny: 'the store is locked' } : { value: w.store[e.key] }) as never)
  on('store.set', async ($, e) => {
    if (e.key.startsWith('held:')) await o.reasonsWait
    w.store[e.key] = e.value
    return { value: undefined } as never
  })
  on('store.keys', () => ({ value: Object.keys(w.store) }) as never)
  on('store.delete', ($, e) => {
    delete w.store[e.key]
    return { value: undefined } as never
  })
  on('session.id', () => ({ value: w.id }) as never)
  on('session.end', ($, e) => ({ sessionId: e.sessionId }) as never)
  // Read from w on each call, so a test can move the session to another repository part way.
  on('session.repo', () => {
    w.repoReads++
    if (w.repo === 'throws') return { deny: 'git could not read the working copy' } as never
    return { value: w.repo && { ...w.repo, internal: false, name: null } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  // mod-kit's repository reader, as the stand-in above asks it: mod-kit's own copy (#951).
  on('process.run', async ($, e) => {
    if (e.argv[0] === '/bin/sh') {
      step('process')
      return answers(w.terminal.process)
    }
    if (e.argv[0] === '/usr/bin/osascript') {
      const isTyping = String(e.argv[2]).includes('do script')
      const how = w.terminal.fails[isTyping ? 'type' : 'find']
      if (!isTyping) {
        w.terminal.finds += 1
        await step('find')
        return how ? failing(how) : answers(w.terminal.found)
      }
      expect(e.argv.slice(3, 6)).toEqual(['/dev/ttys004', '300', '1'])
      w.terminal.typed.push(e.argv[6] as string)
      if (how) return failing(how)
      await w.terminal.onType(e.argv[6] as string)
      return answers(w.terminal.typeAnswer ?? 'typed\n')
    }
    if (e.argv[0] === '__modkit' && e.argv[1] === 'account') {
      w.accountReads += 1
      if (w.isAccountUnreadable || w.accountReads === o.accountFailsAt) return { deny: 'the login file is busy' } as never
      return { value: { exitCode: 0, stdout: JSON.stringify(w.account), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    if (e.argv[0] === '__modkit' && e.argv[1] === 'isDans') {
      const { origin } = JSON.parse(e.argv[2] as string) as { origin: never }
      return { value: { exitCode: 0, stdout: JSON.stringify(isDans(origin)), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    if (e.argv[0] !== '__modkit' || o.kitFails) return { value: { exitCode: 1, stdout: '', stderr: 'mod-kit is not loaded', isStdoutTruncated: false, isStderrTruncated: false } } as never
    const input = JSON.parse(e.argv[2] as string) as { root?: string | null; remote: string | null }
    return { value: { exitCode: 0, stdout: JSON.stringify({ github: githubRepo(input.remote), name: repoName(input) }), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('agent.list', () => ({ value: w.agents }) as never)
  on('session.messages', ($, e) => {
    if ((e as { agentId?: string }).agentId) return { deny: 'no saved transcript' } as never
    if (o.messagesThrow) return { deny: 'transcript unavailable' } as never
    return { value: w.messages } as never
  })
  let replies = 0
  on('model.complete', async ($, e) => {
    if (o.holdHaiku) await o.holdHaiku
    w.prompts.push((e as unknown as { prompt: string }).prompt)
    const r = o.replies?.[replies++] ?? 'Auto session name mod'
    if (r === 'throws') return { deny: 'model blocked by policy' } as never
    if (typeof r === 'string') return { value: { isAnswered: true, text: r, usage: {} } } as never
    return { value: { isAnswered: false, reason: r.failed, status: r.failed === 'api-error' ? 529 : undefined, error: 'overloaded', usage: {} } } as never
  })
  on('command.run', { command: 'rename' }, async ($, e) => {
    w.renames.push({ args: e.args, origin: e.origin })
    if (o.holdRename && (e.origin as { kind?: string } | undefined)?.kind === 'plugin') await o.holdRename
    const fromMod = (e.origin as { kind?: string } | undefined)?.kind === 'plugin'
    const how = o.rename === 'refused-for-mod' ? (fromMod ? 'refused' : 'set') : (o.rename ?? 'set')
    // A hook that throws is skipped, so nothing answers and $.command.run rejects.
    if (how === 'throws') throw new Error('rename is not available to plugins')
    if (how === 'refused') return { text: 'Cannot rename: This session is a teammate. Teammate names are set by the team leader.' }
    if (how === 'unknown') return {}
    return { text: `Session renamed to: ${e.args}` }
  })
  on('command.run', { command: 'remote-control' }, async ($, e) => {
    w.connects.push(e.args)
    if (clock.now() - w.dropped < MENU_MS) {
      w.menus += 1
      w.live = { ...(w.live as LiveRecord), status: 'waiting' }
      return never()
    }
    const how = Array.isArray(o.connect) ? (o.connect[w.connects.length - 1] ?? 'opens') : (o.connect ?? 'opens')
    if (how === 'throws') throw new Error('remote-control is not available to plugins')
    if (how === 'canceled') return { text: '' }
    if (how === 'disconnects') {
      await w.disconnect()
      return { text: '' }
    }
    if (how === 'late') await new Promise<void>(done => (w.connected = done))
    if (how === 'silent' || how === 'late') return {}
    if (how === 'refused') return { text: 'Remote Control is turned off by your organization.' }
    w.live = { ...(w.live as LiveRecord), bridgeSessionId: `named-${w.connects.length}` }
    if (how === 'slow') await new Promise<void>(done => (w.connected = done))
    return {}
  })
  on('session.append', ($, e, next) => next(e))
  on('config.list', () => (w.terminal.isConfigUnread ? { deny: 'the settings are busy' } : { value: [{ key: 'editor', value: w.terminal.editor }] }) as never)
  on('prompt.read', () => ({ value: w.terminal.box }) as never)
  on('prompt.fill', async ($, e) => {
    if (e.text === '') await w.terminal.onBox?.()
    if (e.text === '') step(w.terminal.isAsked ? 'again' : 'box')
    w.terminal.isAsked = e.text === '' && !w.terminal.isAsked
    if (w.terminal.hasDialog) return { isFilled: false, refusal: 'dialog', text: '', cursor: 0 } as never
    const { text, cursor } = w.terminal.box
    if (e.mode === 'append') w.terminal.box = { text: text + e.text, cursor: text.length + e.text.length }
    else if (e.mode === 'insert') w.terminal.box = { text: text.slice(0, cursor) + e.text + text.slice(cursor), cursor: e.cursor ?? cursor + e.text.length }
    else w.terminal.box = { text: e.text, cursor: e.cursor ?? e.text.length }
    return { isFilled: true, ...w.terminal.box } as never
  })
  on('prompt.edit', ($, e) => ({ text: e.text.slice(0, e.start) + e.inputText + e.text.slice(e.end), cursor: e.start + e.inputText.length }) as never)
  on('prompt.change', ($, e) => ({ text: e.text }) as never)
  on('tool.check', async () => {
    await w.terminal.onCheck?.()
    return { decision: w.terminal.onAsk ? 'ask' : 'allow' } as never
  })
  on('classic.PermissionRequest', async () => {
    await w.terminal.onAsk?.()
    return { decision: { behavior: 'allow' } } as never
  })
  on('tool.run' as 'tool.call', async ($, e) => {
    await w.terminal.onTool?.(e.tool)
    return { result: 'ok' } as never
  })
  on('command.run', { command: 'model' }, () => {
    w.terminal.models += 1
    return {}
  })
  on('classic.UserPromptSubmit', () => ({}))
  // The engine beneath prompt.submit: the prompt enters as it arrived, unless the test drops it.
  on('prompt.submit', ($, e) => (o.dropsPrompts ? { drop: 'held by a guard' } : { text: e.text }) as never)
  on('classic.SessionStart', () => ({}))
  on('turn.complete', ($, e) => (w.turnEnd ? w.turnEnd() : { text: e.answer }) as never)
  on('turn.start', ($, e) => (w.turnStart ? w.turnStart() : { turnId: e.turnId }) as never)
  on('ui.log', ($, e) => {
    ;(e.to === 'debug' ? w.debug : w.logs).push(e.text)
    return { value: undefined }
  })
  on('ui.render', ($, e) => h($.ui.resolve(e).Text, null, 'drawn') as never)
  on('ui.open', () => {
    w.terminal.panes += 1
    return { value: w.terminal.isUnplaced ? { isPlaced: false, reason: 'too narrow' } : { isPlaced: true } } as never
  })
  on('ui.close', () => ({ value: undefined }) as never)
  // The same object, never a copy: a test's change to w.repo must reach the stand-in above.
  return Object.assign(w, { clock })
}

type T = {
  session: { start: (e: never) => Promise<unknown> }
  turn: { complete: (e: never) => Promise<unknown>; start: (e: never) => Promise<unknown> }
  classic: { UserPromptSubmit: (e: never) => Promise<unknown>; SessionStart: (e: never) => Promise<unknown> }
  command: { run: (e: never) => Promise<unknown> }
  prompt: { submit: (e: never) => Promise<unknown> }
}
type Appends = { session: { append: (e: never) => Promise<unknown> } }
type World = ReturnType<typeof world>
type Origin = { kind: string; name?: string; asUser?: true }
const TYPED: Origin = { kind: 'composer' }
const onlyImages = (text: string) => text.trim().length > 0 && text.replace(/\[Image #\d+\]/g, '').trim() === ''
// A message reaching the session through prompt.submit, as the engine raises it, marked with where
// it came from (#1123): Dan's Enter by default. An image only message carries its attachment, as
// the engine's does.
const send = ($: T, text: string, origin: Origin = TYPED) =>
  $.prompt.submit({ text, origin, wait: false, ...(onlyImages(text) ? { attachments: [{ type: 'image', mediaType: 'image/png' }] } : {}) } as never)
// Dan sends a message and it enters the transcript.
const sends = async ($: T, w: World, text: string, origin: Origin = TYPED) => {
  w.messages.push({ role: 'user', text, toolUses: [] })
  await send($, text, origin)
}
// The session starts; the first time, the user messages the world opened with are sent as Dan's,
// as he typed them before the mark.
const start = async ($: T, w: World, isInteractive = true) => {
  const r = await $.session.start({ cwd: '/repo', surface: isInteractive ? 'terminal' : null, isInteractive } as never)
  if (!w.isOpened) {
    w.isOpened = true
    for (const m of w.messages) if (m.role === 'user') await send($, m.text)
  }
  return r
}
const turnEnds = ($: T, agentId?: string) =>
  $.turn.complete({ answer: 'done', durationMs: 10, isAborted: false, turnId: 't', reason: 'answer', ...(agentId ? { agentId } : {}) } as never)
// A main turn starts, as the engine raises it for the main loop only (#2461).
const turnStarts = ($: T, turnId = 't') => $.turn.start({ text: 'Build it', turnId } as never)
const prompt = ($: T, fields: Record<string, unknown> = {}) =>
  $.classic.UserPromptSubmit({ prompt: 'next thing', source: 'user', ...fields } as never) as Promise<{ sessionTitle?: string }>

test('an unnamed session is named once, ten minutes after it starts, silently', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await w.clock.advance(10 * MIN - 1)
  expect(w.prompts.length).toBe(0)
  await w.clock.advance(1)
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toContain('Build the auto session name mod from issue 635')
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  expect(w.logs).toEqual([])
  // Nothing more for the rest of the session: no refresh, no second Haiku call.
  await turnEnds($)
  await w.clock.advance(60 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.length).toBe(1)
})

test('a session with nothing asked at ten minutes is named after its first exchange', withKit, async ($, on) => {
  const w = world(on, { messages: [] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.prompts.length).toBe(0)
  expect(w.renames.length).toBe(0)
  expect(w.logs).toEqual([])
  // The person asks; the turn is still running, so only the request is there.
  await sends($, w, (exchange()[0] as Msg).text)
  await turnEnds($, undefined).catch(() => undefined)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  w.messages.push(exchange()[1] as Msg)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
})

// An opening that is only an image reaches the mod as its placeholder alone, '[Image #1]' (the shape
// measured from real transcripts, #1067; see tests/name.test.ts). Dan, on #1085 (2026-10-12): wait
// for his own words; if he has typed nothing after 3 turns, name from Claude's first reply that
// describes the image. Never from the placeholder, nor from a reply that only asks what to do.
const image = (n: number): Msg => ({ role: 'user', text: `[Image #${n}]`, toolUses: [] })
const said = (text: string): Msg => ({ role: 'assistant', text, toolUses: [] })

test('a session opened with only an image and a reply that asks about it waits for Dan, then is named from his words', withKit, async ($, on) => {
  const w = world(on, { messages: [image(1), said('What would you like me to do with this image?')], replies: ['Invoice table overflow fix'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await turnEnds($)
  await w.clock.settle()
  // Only the image and a question about it: nothing to name from, and no failure.
  expect(w.prompts.length).toBe(0)
  expect(w.logs).toEqual([])
  await sends($, w, 'Fix the overflow in the invoice table')
  w.messages.push(said('Looking at the table styles.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toContain('Opening request:\nFix the overflow in the invoice table')
  expect(w.prompts[0]).not.toContain('[Image #1]')
  expect(w.renames.map(r => r.args)).toEqual(['Invoice table overflow fix'])
})

test('a session where Dan never types is named after three turns from the first reply that describes an image', withKit, async ($, on) => {
  const DESCRIBES = 'The screenshot shows the invoice table overflowing its card.'
  const w = world(on, { messages: [image(1), said(DESCRIBES)], replies: ['Invoice table overflow'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  await sends($, w, image(2).text)
  w.messages.push(said('What should I do with this one?'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  await sends($, w, image(3).text)
  w.messages.push(said('Want me to compare them?'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toContain(DESCRIBES)
  expect(w.prompts[0]).not.toContain('What should I do with this one?')
  expect(w.prompts[0]).not.toContain('[Image #')
  expect(w.renames.map(r => r.args)).toEqual(['Invoice table overflow'])
  expect(w.logs).toEqual([])
})

// #1123: only Dan's own words open a session's name, as the engine marks where each message came
// from (prompt.submit's origin). A background task's notice, or a message another plugin sends, is
// not his, so a session he opened with only an image still waits for him (#1085).
const NOTICE = '<task-notification> <summary>Background command "Run the suite" completed (exit code 0)</summary> </task-notification>'
const PLUGIN_SAYS = 'The scope-modes plugin sent a message: Dan is up: sleep mode is off. Summarise the night for him.'

test("a task notification is not Dan's words: an image only session waits for his, and is named from them", withKit, async ($, on) => {
  const w = world(on, { messages: [image(1), said('What would you like me to do with this image?')], replies: ['Invoice table overflow fix'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await sends($, w, NOTICE, { kind: 'task-notification' })
  w.messages.push(said('The suite finished with every test passing.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  expect(w.logs).toEqual([])
  await sends($, w, 'Fix the overflow in the invoice table')
  w.messages.push(said('Looking at the table styles.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toContain('Opening request:\nFix the overflow in the invoice table')
  expect(w.prompts[0]).not.toContain('task-notification')
  expect(w.renames.map(r => r.args)).toEqual(['Invoice table overflow fix'])
})

test("a message another plugin sends is not Dan's words, even one sent as a person's", withKit, async ($, on) => {
  const w = world(on, { messages: [image(1), said('What would you like me to do with this image?')] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await sends($, w, PLUGIN_SAYS, { kind: 'plugin', name: 'scope-modes' })
  w.messages.push(said('Overnight two pull requests merged.'))
  await turnEnds($)
  await sends($, w, 'Carry on with the export', { kind: 'plugin', name: 'some-plugin', asUser: true })
  w.messages.push(said('Carrying on with the export.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  expect(w.renames.length).toBe(0)
})

test("injected messages count as none of Dan's image turns, nor reach Haiku as the person's", withKit, async ($, on) => {
  const DESCRIBES = 'The screenshot shows the invoice table overflowing its card.'
  const w = world(on, { messages: [image(1), said(DESCRIBES)], replies: ['Invoice table overflow'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  // Two more turns that are not Dan's: still one image turn of his, so nothing is named.
  await sends($, w, NOTICE, { kind: 'task-notification' })
  w.messages.push(said('The suite passed.'))
  await turnEnds($)
  await sends($, w, PLUGIN_SAYS, { kind: 'plugin', name: 'scope-modes' })
  w.messages.push(said('Nothing changed overnight.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  await sends($, w, image(2).text)
  w.messages.push(said('Want me to compare them?'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  await sends($, w, image(3).text)
  w.messages.push(said('Should I fix both?'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toContain(DESCRIBES)
  expect(w.prompts[0]).not.toContain('Person: <task-notification>')
  expect(w.prompts[0]).not.toContain('Person: The scope-modes plugin')
})

// #1135: only what Dan types is his words, at the Mac or from his phone, as in every mod (Dan,
// 2026-10-13). #1123 had counted a handoff's opening prompt he pressed Use on too; it no longer does,
// nor does a task notification.
for (const [who, origin, counts] of [
  ['typed at the terminal', { kind: 'composer' }, true],
  ['from his phone through Remote Control', { kind: 'bridge' }, true],
  ["a handoff's opening prompt he pressed Use on", { kind: 'plugin', name: 'handoff', asUser: true }, false],
  ['a background task notification', { kind: 'task-notification' }, false],
] as [string, Origin, boolean][]) {
  test(`a message ${who} ${counts ? 'opens the name as typed words do' : "is not Dan's words and opens no name"}`, withKit, async ($, on) => {
    const w = world(on, { messages: [], replies: ['Gmail send fix'] })
    await start($, w)
    await w.clock.advance(10 * MIN)
    await sends($, w, 'Carry on with the Gmail send fix', origin)
    w.messages.push(said('Reading the notes.'))
    await turnEnds($)
    await w.clock.settle()
    if (counts) {
      expect(w.prompts.length).toBe(1)
      expect(w.prompts[0]).toContain('Opening request:\nCarry on with the Gmail send fix')
      expect(w.renames.map(r => r.args)).toEqual(['Gmail send fix'])
    } else {
      expect(w.prompts.length).toBe(0)
      expect(w.renames.length).toBe(0)
    }
  })
}

test("a reader mod-kit cannot answer reads a message as not Dan's words, so it opens no name, said once", withKit, async ($, on) => {
  const w = world(on, { messages: [], replies: ['Gmail send fix'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  for (let i = 0; i < 2; i++) await sends($, w, 'Carry on with the Gmail send fix', { kind: 'composer', breaks: true } as never)
  w.messages.push(said('Reading the notes.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  expect(w.logs.filter(l => l.includes('could not ask mod-kit whether your message was your own words')).length).toBe(1)
})

// #1299: a mod-kit older than auto session name, with no isDans: the note says the two mods are out of
// step, in the one sentence, never the raw TypeError.
test('a mod-kit with no isDans is said as out of step, never as a TypeError (#1299)', withOldKit, async ($, on) => {
  const w = world(on, { messages: [], replies: ['Gmail send fix'] })
  await start($, w)
  await sends($, w, 'Carry on with the Gmail send fix', { kind: 'composer' } as never)
  const note = w.logs.find(l => l.includes('could not ask mod-kit whether your message was your own words')) ?? ''
  expect(note).toContain('auto-session-name and mod-kit are out of step in this session: the mod-kit loaded here has no isDans')
  expect(note).not.toContain('is not a function')
})

// Dan, 2026-10-13 (#1135): a slash command he typed WITH arguments is his words for naming. Measured
// the same day on Claude Code 2.1.296, a typed slash command never reaches prompt.submit: it arrives
// at command.run with his origin (composer) and its arguments, so it is read there. One with no
// arguments says nothing to name the session by, and a plugin's command is never his.
for (const [who, args, origin, counts] of [
  ['typed with arguments', 'complete all open issues', { kind: 'composer' }, true],
  ['sent from his phone with arguments', 'complete all open issues', { kind: 'bridge' }, true],
  ['typed with no arguments', '', { kind: 'composer' }, false],
  ['run by a plugin, with arguments', 'complete all open issues', { kind: 'plugin', name: 'some-plugin' }, false],
] as [string, string, Origin, boolean][]) {
  test(`a slash command ${who} ${counts ? 'opens the name' : 'opens no name'}`, withKit, async ($, on) => {
    const w = world(on, { messages: [], replies: ['Complete open issues'] })
    on('command.run', { command: 'goal' }, () => ({ text: 'Goal set.' }))
    await start($, w)
    await w.clock.advance(10 * MIN)
    w.messages.push({ role: 'user', text: `/goal ${args}`.trim(), toolUses: [] })
    await $.command.run({ command: 'goal', args, origin, presentation: { isFullscreen: false, columns: 120 } } as never)
    w.messages.push(said('Working through the open issues now.'))
    await turnEnds($)
    await w.clock.settle()
    if (counts) {
      expect(w.prompts.length).toBe(1)
      expect(w.prompts[0]).toContain('Opening request:\n/goal complete all open issues')
      expect(w.renames.map(r => r.args)).toEqual(['Complete open issues'])
    } else {
      expect(w.prompts.length).toBe(0)
      expect(w.renames.length).toBe(0)
    }
  })
}

test('a first exchange before ten minutes does not name it early', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  await w.clock.advance(10 * MIN)
  expect(w.renames.length).toBe(1)
})

test('a subagent finishing its turn is not an idle point of the session', withKit, async ($, on) => {
  const w = world(on, { messages: [] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await sends($, w, (exchange()[0] as Msg).text)
  w.messages.push(exchange()[1] as Msg)
  await turnEnds($, 'agent-1')
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
})

test('a session resumed with a name is left alone', withKit, async ($, on) => {
  const w = world(on)
  await $.classic.SessionStart({ source: 'resume', session_title: 'Invoice rework' } as never)
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.prompts.length).toBe(0)
  expect(w.renames.length).toBe(0)
  expect(w.logs).toEqual([])
})

test('a name Dan sets with /rename during the ten minutes wins', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await w.clock.advance(4 * MIN)
  await $.command.run({ command: 'rename', args: 'My own name' } as never)
  await w.clock.advance(6 * MIN)
  expect(w.prompts.length).toBe(0)
  expect(w.renames.map(r => r.args)).toEqual(['My own name'])
})

test('a name seen on a message during the ten minutes wins too', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await prompt($, { session_title: 'Named elsewhere' })
  await w.clock.advance(10 * MIN)
  expect(w.prompts.length).toBe(0)
  expect(w.renames.length).toBe(0)
})

test('a rename Dan makes while Haiku is answering wins over the name it returns', withKit, async ($, on) => {
  let release = () => undefined as void
  const w = world(on, { holdHaiku: new Promise<void>(r => (release = r)) })
  await start($, w)
  const due = w.clock.advance(10 * MIN)
  await w.clock.settle()
  await $.command.run({ command: 'rename', args: 'Mine' } as never)
  release()
  await due
  await w.clock.settle()
  expect(w.renames.map(r => r.args)).toEqual(['Mine'])
})

test('a reload of the mod does not name twice, nor restart the ten minutes', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await w.clock.advance(6 * MIN)
  // A hot reload fires session.start again; the ten minutes still count from the first start.
  await start($, w)
  await w.clock.advance(4 * MIN)
  expect(w.renames.length).toBe(1)
  await start($, w)
  await w.clock.advance(20 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.length).toBe(1)
})

test('a claude -p run is never named', withKit, async ($, on) => {
  const w = world(on)
  await start($, w, false)
  await w.clock.advance(10 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  expect(w.renames.length).toBe(0)
})

test('a quoted reply with a dash is cleaned before it is used', withKit, async ($, on) => {
  const w = world(on, { replies: ['"Status bar - band layout."\nExtra words'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['Status bar band layout'])
  expect(w.logs).toEqual([])
})

test('an empty reply is refused with one line, and retried once at the next idle point', withKit, async ($, on) => {
  const w = world(on, { replies: ['  ', 'Second try name'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.length).toBe(0)
  expect(w.logs).toEqual(["Auto session name couldn't name this session: Haiku's reply was empty. It will try once more when the session is next idle."])
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(2)
  expect(w.renames.map(r => r.args)).toEqual(['Second try name'])
  expect(w.logs.length).toBe(1)
})

test('a reply too long to be a name is refused', withKit, async ($, on) => {
  const w = world(on, { replies: ['This is a very long name that goes on well past six words', 'Short one'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.length).toBe(0)
  expect(w.logs[0]).toContain("Haiku's reply was too long to be a name")
})

test('a failed call gives one line and exactly one retry, then gives up with a second line', withKit, async ($, on) => {
  const w = world(on, { replies: [{ failed: 'api-error' }, { failed: 'aborted' }, 'Never asked'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.logs).toEqual(["Auto session name couldn't name this session: Haiku returned an error (529). It will try once more when the session is next idle."])
  await turnEnds($)
  await w.clock.settle()
  expect(w.logs[1]).toBe("Auto session name couldn't name this session: Haiku did not answer within 30 seconds. It won't try again, so /rename names it.")
  // No retry loop beyond that one.
  await turnEnds($)
  await w.clock.advance(60 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(2)
  expect(w.renames.length).toBe(0)
  expect(w.logs.length).toBe(2)
})

test('a model call the engine refuses is a failure that gives its reason', withKit, async ($, on) => {
  const w = world(on, { replies: ['throws'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.logs[0]).toContain('the call to Haiku was refused (model blocked by policy)')
})

test('an unreadable conversation is a failure that names it', withKit, async ($, on) => {
  const w = world(on, { messagesThrow: true })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.prompts.length).toBe(0)
  expect(w.logs[0]).toContain('the conversation could not be read (transcript unavailable)')
})

test('when /rename refuses a plugin, the name is set by sessionTitle on the next message', withKit, async ($, on) => {
  const w = world(on, { rename: 'refused' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.length).toBe(1)
  expect(w.logs).toEqual([])
  const r = await prompt($)
  expect(r.sessionTitle).toBe('Auto session name mod')
  // Only once.
  const again = await prompt($, { session_title: 'Auto session name mod' })
  expect(again.sessionTitle).toBeUndefined()
})

test('when /rename rejects the call outright, the fallback route still names it', withKit, async ($, on) => {
  const w = world(on, { rename: 'throws' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect((await prompt($)).sessionTitle).toBe('Auto session name mod')
  expect(w.debug.join('\n')).toContain('/rename answered refused (no implementation for command.run)')
})

test('when /rename says nothing, the next message checks the name took before setting it again', withKit, async ($, on) => {
  const w = world(on, { rename: 'unknown' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect((await prompt($, { session_title: 'Auto session name mod' })).sessionTitle).toBeUndefined()
})

test('a fallback name waiting for the next message gives way to a rename Dan makes first', withKit, async ($, on) => {
  const w = world(on, { rename: 'refused-for-mod' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await $.command.run({ command: 'rename', args: 'Mine' } as never)
  expect((await prompt($)).sessionTitle).toBeUndefined()
})

test('a fallback name gives way to a different name already on the next message', withKit, async ($, on) => {
  const w = world(on, { rename: 'refused' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect((await prompt($, { session_title: 'Set some other way' })).sessionTitle).toBeUndefined()
})

test('a claude -p prompt never carries a fallback name', withKit, async ($, on) => {
  const w = world(on, { rename: 'refused' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect((await prompt($, { source: 'sdk' })).sessionTitle).toBeUndefined()
  expect((await prompt($)).sessionTitle).toBe('Auto session name mod')
})

test('a name that shows up on a message while Haiku is answering wins over the name it returns', withKit, async ($, on) => {
  let release = () => undefined as void
  const w = world(on, { holdHaiku: new Promise<void>(r => (release = r)) })
  await start($, w)
  const due = w.clock.advance(10 * MIN)
  await w.clock.settle()
  await prompt($, { session_title: 'Named elsewhere' })
  release()
  await due
  await w.clock.settle()
  expect(w.renames.length).toBe(0)
})

// Reports each wait the mod asks for as a debug line, since the test's own clock already answers
// clock.after and an event takes one test hook.
const waitSpy: { name: string; register: Register } = {
  name: 'wait-spy',
  register: on => {
    on('clock.after', ($, e, next) => {
      $.ui.log(`WAIT ${(e as unknown as { ms: number }).ms}`, { to: 'debug' })
      return next(e)
    })
  },
}

test('a reload waits only for what is left of the ten minutes', { plugins: [modKit, waitSpy] }, async ($, on) => {
  const w = world(on)
  await start($, w)
  await w.clock.advance(6 * MIN)
  await start($, w)
  expect(w.debug.filter(l => l.startsWith('WAIT '))).toEqual([`WAIT ${10 * MIN}`, `WAIT ${4 * MIN}`])
})

test('two timers due at once (a reload while the first still runs) make one Haiku call', withKit, async ($, on) => {
  let release = () => undefined as void
  const w = world(on, { holdHaiku: new Promise<void>(r => (release = r)) })
  await start($, w)
  await w.clock.advance(6 * MIN)
  await start($, w)
  const due = w.clock.advance(4 * MIN)
  await w.clock.settle()
  release()
  await due
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.length).toBe(1)
})

// Lessons review of #657: work started off a hook (the ten minute timer, a turn's end) must not lose
// a failure to an unhandled rejection, and bookkeeping around Dan's own /rename must never break it.
const failingState = (on: On) => {
  const s = { failing: false }
  on('state.set', async ($, e, next) => (s.failing ? ({ deny: 'state store unavailable' } as never) : next(e)))
  return s
}

test('a state write that fails at the ten minute mark is said in one line, not lost', withKit, async ($, on) => {
  const s = failingState(on)
  const w = world(on)
  await start($, w)
  await w.clock.settle()
  s.failing = true
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain("couldn't name this session")
  expect(w.logs[0]).toContain('state store unavailable')
  expect(w.logs[0]).toContain('try again when the session is next idle')
})

test('a state write that fails after a turn ends is said in one line, not lost', withKit, async ($, on) => {
  const s = failingState(on)
  const w = world(on, { messages: [] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  s.failing = true
  await turnEnds($)
  await w.clock.settle()
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('state store unavailable')
  expect(w.logs[0]).toContain('try again when the session is next idle')
  // A store that stays broken is said once, not on every turn.
  await turnEnds($)
  await w.clock.settle()
  expect(w.logs.length).toBe(1)
})

test("Dan's message still enters when noting it for the name fails, and a line says so", withKit, async ($, on) => {
  const s = failingState(on)
  const w = world(on, { messages: [] })
  await start($, w)
  s.failing = true
  const r = (await send($, 'Fix the export')) as { text?: string }
  expect(r.text).toBe('Fix the export')
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain("couldn't note your message")
  expect(w.logs[0]).toContain('state store unavailable')
})

test("a message dropped on its way in is not noted as Dan's", withKit, async ($, on) => {
  const w = world(on, { messages: [], dropsPrompts: true })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await send($, 'Fix the export')
  w.messages.push(said('Nothing arrived.'))
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(0)
  expect(w.logs).toEqual([])
})

test("Dan's own /rename still answers when the bookkeeping write around it fails", withKit, async ($, on) => {
  const s = failingState(on)
  const w = world(on)
  await start($, w)
  s.failing = true
  const r = (await $.command.run({ command: 'rename', args: 'Mine', origin: { kind: 'user' } } as never)) as { text?: string }
  expect(r.text).toBe('Session renamed to: Mine')
})

// Lessons review of #657: only a /rename that took counts as Dan naming the session himself.
test("a /rename of Dan's that is refused leaves the session to be named", withKit, async ($, on) => {
  const w = world(on, { rename: 'refused' })
  await start($, w)
  await $.command.run({ command: 'rename', args: 'x', origin: { kind: 'user' } } as never).catch(() => undefined)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
})

test("a /rename of Dan's that throws leaves the session to be named", withKit, async ($, on) => {
  const w = world(on, { rename: 'throws' })
  await start($, w)
  await $.command.run({ command: 'rename', args: 'x', origin: { kind: 'user' } } as never).catch(() => undefined)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
})

// Lessons review of #657: an attempt whose claim went stale and was taken over must not record its
// failure over the attempt that took over.
test('a failure from an attempt that lost its claim changes nothing for the one that took over', withKit, async ($, on) => {
  let release = () => {}
  const held = new Promise<void>(r => { release = r })
  const w = world(on, { replies: ['', 'Taken over name'], holdHaiku: held })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await w.clock.advance(3 * MIN + 1)
  await turnEnds($)
  await w.clock.settle()
  release()
  await w.clock.settle()
  expect(w.logs).toEqual([])
  expect(w.renames.map(r => r.args)).toEqual(['Taken over name'])
})

// #701: a /rename asked while idle can still wait behind a turn Dan starts in that instant, long
// after the claim's few minutes (a running turn at the mark queues none at all since #2461, tested
// below). The attempt keeps its claim fresh while it waits, so the turn's end finds it held: one
// Haiku call and one name, as the spec allows.
test('a /rename waiting through a long turn keeps its claim: one Haiku call and one rename', withKit, async ($, on) => {
  let release = () => {}
  const held = new Promise<void>(r => { release = r })
  const w = world(on, { holdRename: held, replies: ['Name A', 'Name B'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  // The turn that /rename waits behind goes on for four more minutes, then ends.
  await w.clock.advance(4 * MIN)
  await turnEnds($)
  await w.clock.settle()
  release()
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.map(r => r.args)).toEqual(['Name A'])
  expect(w.logs).toEqual([])
})

// Lessons review of #657: the final write after /rename answers also belongs only to the attempt
// still holding the claim. A claim goes stale only when its attempt stops keeping it fresh (a reload
// drops the attempt's timers; here its writes fail for the while), and the attempt that takes over
// uses the name already made rather than asking Haiku again (#701).
test('an attempt whose claim went stale during /rename does not overwrite the record, and the name is not asked for twice', withKit, async ($, on) => {
  const writes: { outcome?: string }[] = []
  const s = { failing: false }
  on('state.set', async ($, e, next) => {
    if (s.failing) return { deny: 'state store unavailable' } as never
    const r = await next(e)
    // A hook sees the result in its envelope; only a write that landed counts, and only the
    // record's (the running turn's id is kept beside it, #2461).
    if ((r as { value?: { isSet?: boolean } }).value?.isSet && e.value !== null && typeof e.value === 'object') writes.push(e.value as { outcome?: string })
    return r
  })
  let release = () => {}
  const held = new Promise<void>(r => { release = r })
  const w = world(on, { holdRename: held, replies: ['Name A', 'Name B'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  // The first attempt waits in /rename and cannot keep its claim fresh, so it goes stale.
  s.failing = true
  await w.clock.advance(3 * MIN + 1)
  s.failing = false
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.map(r => r.args)).toEqual(['Name A', 'Name A'])
  release()
  await w.clock.settle()
  expect(writes.filter(v => v.outcome === 'named').length).toBe(1)
  expect(w.logs).toEqual([])
})

// #701: the failure line at the ten minute mark promises another try at the next idle point, so a
// write that failed there must not leave the session waiting for a mark that never comes again.
test('a session whose ten minute write failed is named at the next idle point once the store recovers', withKit, async ($, on) => {
  const s = failingState(on)
  const w = world(on)
  await start($, w)
  await w.clock.settle()
  s.failing = true
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.logs.length).toBe(1)
  expect(w.prompts.length).toBe(0)
  s.failing = false
  await turnEnds($)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  expect(w.logs.length).toBe(1)
})

const CONFIG_WORKTREE = { root: `${'/Users'}/x/Apps/claude-config/.claude/worktrees/agent-1`, remote: 'git@github.com:danwright32/claude-config.git' }
const OVERTURE = { root: `${'/Users'}/x/Apps/Overture`, remote: 'https://github.com/danwright32/Overture.git' }

test('the name is prefixed with the repository the session runs in, a worktree naming its parent', withKit, async ($, on) => {
  const w = world(on, { repo: CONFIG_WORKTREE })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['(claude-config) Auto session name mod'])
  expect(w.logs).toEqual([])
})

test('the repository is read when the name is set, so a session that moved is named for where it is', withKit, async ($, on) => {
  const w = world(on, { repo: CONFIG_WORKTREE })
  await start($, w)
  await w.clock.advance(5 * MIN)
  w.repo = OVERTURE
  await w.clock.advance(5 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['(overture) Auto session name mod'])
})

test('the fallback route carries the prefix too', withKit, async ($, on) => {
  const w = world(on, { repo: OVERTURE, rename: 'refused' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect((await prompt($)).sessionTitle).toBe('(overture) Auto session name mod')
})

test("a reply already carrying this repository's prefix is not doubled", withKit, async ($, on) => {
  const w = world(on, { repo: OVERTURE, replies: ['(overture) Fix export'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['(overture) Fix export'])
})

test("a reply leading with a bracket of its own keeps it, after this repository's prefix", withKit, async ($, on) => {
  const w = world(on, { repo: OVERTURE, replies: ['(v2) Fix export'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['(overture) (v2) Fix export'])
})

test('a session in no repository is named without a prefix', withKit, async ($, on) => {
  const w = world(on, { repo: null })
  await start($, w)
  await w.clock.advance(10 * MIN)
  // The repository was asked, and answered none.
  expect(w.repoReads).toBeGreaterThan(0)
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  expect(w.logs).toEqual([])
})

// #948 review: the line saying the prefix is missing is said once the name is asked for, so a
// failed write of the record after it does not take the line with it.
test('the missing repository is still said when the last write of the record fails', withKit, async ($, on) => {
  const s = failingState(on)
  let release = () => {}
  const held = new Promise<void>(r => { release = r })
  const w = world(on, { repo: 'throws', holdRename: held })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  s.failing = true
  release()
  await w.clock.settle()
  expect(w.logs).toContain('Auto session name named this session without its repository in front: the repository could not be read (git could not read the working copy).')
})

// #951: the repository's name is mod-kit's reading; a reader that fails is a name read as missing,
// said as such, never a session in no repository.
test("mod-kit's reader failing still names the session, without the prefix, and says so", withKit, async ($, on) => {
  const w = world(on, { repo: OVERTURE, kitFails: true })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  expect(w.logs).toEqual(['Auto session name named this session without its repository in front: the repository could not be read (mod-kit is not loaded).'])
})

test('a repository that cannot be read still names the session, without the prefix, and says so', withKit, async ($, on) => {
  const w = world(on, { repo: 'throws' })
  await start($, w)
  await w.clock.advance(10 * MIN)
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  expect(w.logs).toEqual(['Auto session name named this session without its repository in front: the repository could not be read (git could not read the working copy).'])
})

// #2461: a mod's /rename waits until the session is idle, and a running turn never takes it in
// (measured on Claude Code 2.1.319: a plugin's queued command runs only after the turn ends). Under a
// long /goal turn it waited for hours. So the name is made at the mark, nothing is queued while a
// turn runs, and the name lands on Dan's next message (a message typed mid turn is taken in at the
// turn's next tool call, and its UserPromptSubmit sessionTitle took, measured the same day) or at
// the turn's end, whichever comes first.
test('a session busy past ten minutes queues no /rename, and the next message names it (#2461)', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await turnStarts($)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.renames.length).toBe(0)
  expect((await prompt($)).sessionTitle).toBe('Auto session name mod')
  // The turn's end then finds it named: nothing queued, Haiku not asked again.
  await turnEnds($)
  await w.clock.settle()
  expect(w.renames.length).toBe(0)
  expect(w.prompts.length).toBe(1)
  expect((await prompt($, { session_title: 'Auto session name mod' })).sessionTitle).toBeUndefined()
  expect(w.logs).toEqual([])
})

test('a session busy past ten minutes with no message from Dan is named at the turn end (#2461)', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await turnStarts($)
  await w.clock.advance(10 * MIN)
  await w.clock.advance(60 * MIN)
  expect(w.renames.length).toBe(0)
  await turnEnds($)
  await w.clock.settle()
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
  expect(w.prompts.length).toBe(1)
  // Named, so the next message carries no second name.
  expect((await prompt($, { session_title: 'Auto session name mod' })).sessionTitle).toBeUndefined()
})

test('a hand rename made while the name waits behind a running turn is never replaced (#2461)', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await turnStarts($)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  await $.command.run({ command: 'rename', args: 'Mine' } as never)
  await turnEnds($)
  await w.clock.settle()
  expect(w.renames.map(r => r.args)).toEqual(['Mine'])
  expect((await prompt($, { session_title: 'Mine' })).sessionTitle).toBeUndefined()
})

test('the next message carries the name with its repository in front while a turn runs (#2461)', withKit, async ($, on) => {
  const w = world(on, { repo: { root: '/repo', remote: 'git@github.com:danwright32/claude-config.git' } })
  await start($, w)
  await turnStarts($)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  const r = await prompt($)
  expect(r.sessionTitle).toContain('Auto session name mod')
  expect(r.sessionTitle).not.toBe('Auto session name mod')
  await turnEnds($)
  await w.clock.settle()
  expect(w.renames.length).toBe(0)
})

test('a subagent turn ending does not end the main turn, so nothing is queued (#2461)', withKit, async ($, on) => {
  const w = world(on)
  await start($, w)
  await turnStarts($)
  await w.clock.advance(10 * MIN)
  await turnEnds($, 'agent-1')
  await w.clock.settle()
  expect(w.renames.length).toBe(0)
  await turnEnds($)
  await w.clock.settle()
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
})

const LOOKS = 60_000
const named = async ($: T, w: World) => {
  await start($, w)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  w.live = { ...(w.live as LiveRecord), name: w.renames.at(-1)?.args ?? '', nameSource: 'user' }
}
const looks = async (w: World) => {
  await w.clock.advance(LOOKS)
  await w.clock.settle()
}
const opens = (w: World, entry: string, more: LiveRecord = {}) => {
  w.live = { ...(w.live as LiveRecord), bridgeSessionId: entry, ...more }
}
const args = (w: World) => w.renames.map(r => r.args)

test('a switch sets the name again on the new entry, spaced differently, with no Haiku call (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await looks(w)
  expect(w.label).toBe('First name')
  w.account = OTHER
  w.live = { name: 'First name', nameSource: 'user' }
  await looks(w)
  expect(args(w)).toEqual(['First name'])
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
  expect(w.label).toBe('First name')
  expect(w.prompts.length).toBe(1)
  expect(w.logs).toEqual([])
})

test('R1: a name Dan typed is set again on the new entry word for word, with no Haiku call (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, repo: { root: '/repo', remote: 'git@github.com:danwright32/claude-config.git' } })
  await start($, w)
  await $.command.run({ command: 'rename', args: 'My own words' } as never)
  opens(w, 'e1', { name: 'My own words', nameSource: 'user' })
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['My own words', 'My  own words'])
  expect(w.prompts.length).toBe(0)
})

test('R2: one entry is named once however often the mod reloads, and a second new entry is named too (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  opens(w, 'e2', { name: 'First  name' })
  await start($, w)
  await looks(w)
  await start($, w)
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
  w.account = WORK
  opens(w, 'e3')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name', 'First name'])
  expect(w.prompts.length).toBe(1)
})

test('R4: a new entry seen during a turn is named when the turn ends (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await turnStarts($)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name'])
  await turnEnds($)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a new entry seen during a turn is named by the next message, which still shows the old spacing (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await turnStarts($)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBe('First  name')
  await turnEnds($)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name'])
})

test('a message sent before the mod has looked at the new entry carries the name itself (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBe('First  name')
  opens(w, 'e2', { name: 'First  name' })
  expect((await prompt($, { session_title: 'First  name' })).sessionTitle).toBeUndefined()
  await looks(w)
  await turnEnds($)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name'])
})

test('a message that cannot read the new entry still goes through (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  w.isAccountUnreadable = true
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBeUndefined()
  expect(w.debug.join('\n')).toContain('the login file is busy')
  w.isAccountUnreadable = false
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a reconnect on the account switched to sets the name again, as that entry is new there too (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  opens(w, 'e2', { name: 'First  name' })
  await looks(w)
  opens(w, 'e3')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name', 'First name'])
})

test('the label follows every name the session shows, and is dropped with it (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  expect(w.label).toBe('First name')
  opens(w, 'e1', { name: 'Named from the phone', nameSource: 'user' })
  await looks(w)
  expect(w.label).toBe('Named from the phone')
  const sets = w.labelSets
  await looks(w)
  expect(w.labelSets).toBe(sets)
  w.id = 's2'
  opens(w, 'e1', { name: 'repo-7f', nameSource: 'derived' })
  await looks(w)
  expect(w.label).toBeUndefined()
})

test('a session started inside another one drops the name it was handed (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'repo-7f', nameSource: 'derived' }, label: 'The outer session' })
  await start($, w)
  await looks(w)
  expect(w.label).toBeUndefined()
})

test('an inherited name that cannot be dropped is said as what it is (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'repo-7f', nameSource: 'derived' }, label: 'The outer session', labelFails: true })
  await start($, w)
  await looks(w)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('could not drop the name of the session this one was started from')
})

test('a name refused after an inherited one could not be dropped is said too, each once (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'repo-7f', nameSource: 'derived' }, label: 'The outer session', labelFails: true })
  await start($, w)
  await looks(w)
  w.live = { bridgeSessionId: 'e1', name: 'Kitchen shelf paint order', nameSource: 'user' }
  await looks(w)
  await looks(w)
  expect(w.logs.length).toBe(2)
  expect(w.logs[1]).toContain("could not give Claude Code this session's name")
})

test('a claude -p run leaves the label alone (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'x', nameSource: 'user' }, label: 'The outer session' })
  await start($, w, false)
  await looks(w)
  expect(w.labelSets).toBe(0)
})

test('a label Claude Code refuses is said once, and the new entry is left to its own title (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, labelFails: true, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await looks(w)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('your organization holds it')
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name'])
})

test('a session resumed under another account is not renamed, so its first message can title the entry (#5752)', withKit, async ($, on) => {
  const w = world(on, {
    live: { bridgeSessionId: 'e9', name: 'Kept', nameSource: 'user' },
    account: OTHER,
    store: { 'session:s1': { account: 'work:org' } },
  })
  await $.classic.SessionStart({ source: 'resume', session_title: 'Kept' } as never)
  await start($, w)
  await looks(w)
  expect((await prompt($, { session_title: 'Kept' })).sessionTitle).toBeUndefined()
  expect(args(w)).toEqual([])
  expect(w.prompts.length).toBe(0)
  expect(w.store['session:s1']).toEqual({ account: 'other:org' })
  w.account = WORK
  opens(w, 'e10')
  await looks(w)
  expect(args(w)).toEqual(['Kept.'])
})

test('a rename Dan makes while the name waits to be set again wins over it (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await looks(w)
  await turnStarts($)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  await $.command.run({ command: 'rename', args: 'Mine' } as never)
  await turnEnds($)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name', 'Mine'])
  expect((await prompt($, { session_title: 'Mine' })).sessionTitle).toBeUndefined()
})

test('a reconnect on the same account sets the name again too, since the conversation can belong to another one (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' } })
  await named($, w)
  await looks(w)
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['Auto session name mod', 'Auto  session name mod'])
  expect(w.prompts.length).toBe(1)
})

test('an entry whose session lost its name gets the known name back, with no Haiku call (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'repo-7f', nameSource: 'derived' } })
  await $.classic.SessionStart({ source: 'resume', session_title: '(garden) seed order' } as never)
  await start($, w)
  await looks(w)
  expect(args(w)).toEqual(['(garden) seed order'])
  expect(w.prompts.length).toBe(0)
})

const switches = async ($: unknown, w: World, to: Account) => {
  w.account = to
  await ($ as { tool: { call: (e: never) => Promise<unknown> } }).tool.call({ tool: 'Bash', command: JSON.stringify(to) } as never)
  await w.clock.settle()
}

for (const [how, live] of [['cannot be read', 'junk'], ['never names an entry', {}]] as const) {
  test(`a session record that ${how} still gets the session named at the switch, said once (#5752)`, withSwitch, async ($, on) => {
    const w = world(on, { live, replies: ['First name', 'Second name', 'Third name'] })
    await start($, w)
    await w.clock.advance(10 * MIN)
    await prompt($, { session_title: 'First name' })
    await switches($, w, OTHER)
    await looks(w)
    expect(args(w)).toEqual(['First name', 'First  name'])
    await prompt($, { session_title: 'First  name' })
    await switches($, w, WORK)
    await looks(w)
    expect(args(w)).toEqual(['First name', 'First  name', 'First name'])
    expect(w.logs.length).toBe(1)
    expect(w.logs[0]).toContain('Remote Control entry')
    expect(w.logs[0]).toContain('that is the title Claude Code gives a session from another account, and /rename does not change it there')
  })
}

test('a switch while Remote Control is reconnecting waits for the entry, and names it once (#5752)', withSwitch, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name', 'Third name'] })
  await named($, w)
  await looks(w)
  w.live = { name: 'First name', nameSource: 'user' }
  await switches($, w, OTHER)
  await looks(w)
  await looks(w)
  expect(args(w)).toEqual(['First name'])
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
  expect(w.logs).toEqual([])
})

test('a claude -p run never looks for an entry (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'x', nameSource: 'derived' } })
  await $.classic.SessionStart({ source: 'resume', session_title: 'Kept' } as never)
  await start($, w, false)
  await looks(w)
  expect(w.renames.length).toBe(0)
})

test('an entry seen once and gone again is not acted on, only one still there at the next look (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await w.clock.advance(15_000)
  await w.clock.settle()
  opens(w, 'e3')
  await w.clock.advance(15_000)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name'])
  await w.clock.advance(15_000)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('only the newest 2,000 sessions are remembered (#5752)', withKit, async ($, on) => {
  const old = Object.fromEntries(Array.from({ length: 2_000 }, (_, i) => [`session:old-${i}`, { account: 'work:org' }]))
  const w = world(on, { live: { bridgeSessionId: 'e1' }, store: { other: 1, ...old } })
  await start($, w)
  await looks(w)
  const kept = Object.keys(w.store)
  expect(kept.length).toBe(2_001)
  expect(kept).toContain('other')
  expect(kept).toContain('session:s1')
  expect(kept.includes('session:old-0')).toBe(false)
})

test('a /rename that answers nothing is confirmed by the session record, so an idle session is still named at the next switch (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, rename: 'unknown', replies: ['First name', 'Second name'] })
  await named($, w)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
  opens(w, 'e2', { name: 'First  name' })
  await looks(w)
  expect((await prompt($, { session_title: 'First  name' })).sessionTitle).toBeUndefined()
})

test('R1: a name Dan just typed is not reworded when the session record cannot be read at the switch (#5752)', withSwitch, async ($, on) => {
  const w = world(on, { live: 'junk', replies: ['First name', 'Second name'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await prompt($, { session_title: 'First name' })
  await $.command.run({ command: 'rename', args: 'My own words' } as never)
  await switches($, w, OTHER)
  await looks(w)
  expect(args(w)).toEqual(['First name', 'My own words', 'My  own words'])
  expect(w.prompts.length).toBe(1)
})

test('R1: a rename of Dan whose words are not known is left as it is when the record cannot be read (#5752)', withSwitch, async ($, on) => {
  const w = world(on, { live: 'junk', replies: ['First name', 'Second name'] })
  await start($, w)
  await $.command.run({ command: 'rename', args: '' } as never)
  await switches($, w, OTHER)
  await looks(w)
  expect(args(w)).toEqual([''])
  expect(w.prompts.length).toBe(0)
})

test('an idle session named by the mod gets that name back when a reconnect loses it (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  opens(w, 'e2', { name: 'repo-7f', nameSource: 'derived' })
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First name'])
  expect(w.prompts.length).toBe(1)
})

test('a message that shows no title does not lose the name a reconnect would need (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await prompt($, {})
  opens(w, 'e2', { name: 'repo-7f', nameSource: 'derived' })
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First name'])
})

for (const rename of ['refused-for-mod', 'unknown'] as const) {
  test(`a name set again and answered ${rename} waits for the next message while the record shows the old spacing (#5752)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, rename })
    await start($, w)
    await $.command.run({ command: 'rename', args: 'My own words' } as never)
    opens(w, 'e1', { name: 'My own words', nameSource: 'user' })
    await looks(w)
    w.account = OTHER
    opens(w, 'e2')
    await looks(w)
    await looks(w)
    expect((await prompt($, { session_title: 'My own words' })).sessionTitle).toBe('My  own words')
    expect((await prompt($, { session_title: 'My  own words' })).sessionTitle).toBeUndefined()
  })
}

test('a switch is still named when an earlier name was never confirmed (#5752)', withSwitch, async ($, on) => {
  const w = world(on, { live: 'junk', rename: 'unknown', replies: ['First name', 'Second name'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  await switches($, w, OTHER)
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a switch that lands while a name is being set is named once that is done (#5752)', withSwitch, async ($, on) => {
  let release = () => {}
  const held = new Promise<void>(r => (release = r))
  const w = world(on, { live: 'junk', holdRename: held, replies: ['First name', 'Second name'] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await switches($, w, OTHER)
  await looks(w)
  expect(args(w)).toEqual(['First name'])
  release()
  await w.clock.settle()
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a look that keeps failing is said once in the transcript (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, storeFails: true })
  await start($, w)
  await looks(w)
  await looks(w)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('the store is locked')
  expect(w.logs[0]).toContain('/rename sets the name on this Mac, and in the list of the account this session belongs to')
})

test("a title Claude Code gave labels the session and is set again at a switch (#5752)", withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'Auto title', nameSource: 'auto' } })
  await $.classic.SessionStart({ source: 'resume', session_title: 'Auto title' } as never)
  await start($, w)
  await prompt($, { session_title: 'Auto title' })
  await looks(w)
  expect(w.label).toBe('Auto title')
  await turnStarts($)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect((await prompt($, { session_title: 'Auto title' })).sessionTitle).toBe('Auto  title')
})

test('a switch whose one check fails is checked again and still named (#5752)', withSwitch, async ($, on) => {
  const w = world(on, { live: 'junk', replies: ['First name', 'Second name'], accountFailsAt: 2 })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await prompt($, { session_title: 'First name' })
  await switches($, w, OTHER)
  await looks(w)
  expect(w.accountReads).toBe(3)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('after /clear the new session is not named by itself, and is named at the next new entry under another account (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  w.id = 's2'
  opens(w, 'e1', { name: 'repo-7f', nameSource: 'derived' })
  await send($, 'Something new to work on')
  await looks(w)
  await w.clock.advance(20 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(args(w)).toEqual(['First name'])
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'Second name'])
})

test('R3: a fresh name that fails at a switch costs one Haiku call and is not tried again (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', { failed: 'api-error' }, 'Third name'] })
  await named($, w)
  w.id = 's2'
  opens(w, 'e1', { name: 'repo-7f', nameSource: 'derived' })
  await send($, 'Something new to work on')
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  for (let k = 0; k < 2; k++) {
    await turnEnds($)
    await w.clock.settle()
  }
  await looks(w)
  expect(w.prompts.length).toBe(2)
  expect(args(w)).toEqual(['First name'])
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain("It won't try again")
})

test('after /clear a name Dan typed is still kept word for word at the next new entry under another account (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  w.id = 's2'
  opens(w, 'e1', { name: 'My own words', nameSource: 'user' })
  await $.classic.SessionStart({ source: 'clear', session_title: 'My own words' } as never)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'My  own words'])
  expect(w.prompts.length).toBe(1)
})

test('the account is remembered from the start, so a resume under another one counts as a switch (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: {} })
  await start($, w)
  await looks(w)
  expect(w.store['session:s1']).toEqual({ account: 'work:org' })
})

test('the name the record shows is noted, so it comes back when a reconnect loses it (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  opens(w, 'e1', { name: 'Named from the phone', nameSource: 'user' })
  await looks(w)
  opens(w, 'e2', { name: 'repo-7f', nameSource: 'derived' })
  await looks(w)
  expect(args(w)).toEqual(['First name', 'Named from the phone'])
})

test('a record left by a killed run of the same session is passed over for the live one (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'Kept', nameSource: 'user' } })
  w.leftBehind = { sessionId: 's1', bridgeSessionId: 'dead', name: 'repo-7f', nameSource: 'derived' }
  await $.classic.SessionStart({ source: 'resume', session_title: 'Kept' } as never)
  await start($, w)
  await looks(w)
  expect(args(w)).toEqual([])
})

test('after /clear a name Dan types before the next look is kept word for word (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  w.id = 's2'
  w.live = { bridgeSessionId: 'e1' }
  await $.command.run({ command: 'rename', args: 'Typed at once', origin: TYPED } as never)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'Typed at once', 'Typed  at once'])
  expect(w.prompts.length).toBe(1)
})

test('a conversation resumed inside the running session is still looked after (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await $.session.end({ sessionId: 's1', reason: 'resume' } as never)
  w.id = 's2'
  opens(w, 'e1', { name: 'An older talk', nameSource: 'user' })
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'An  older talk'])
  expect(w.store['session:s2']).toEqual({ account: 'other:org' })
})

test('a session that ends is not looked at again (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name', 'Second name'] })
  await named($, w)
  await looks(w)
  await $.session.end({ sessionId: 's1', reason: 'prompt_input_exit' } as never)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name'])
})

test('a rename from the phone in the first ten minutes stops the first naming (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await start($, w)
  await w.clock.advance(5 * MIN)
  opens(w, 'e1', { name: 'Named from the phone', nameSource: 'user' })
  await w.clock.advance(10 * MIN)
  await turnEnds($)
  await w.clock.settle()
  expect(args(w)).toEqual([])
  expect(w.prompts.length).toBe(0)
})

test('a rename from the phone while Haiku is answering wins over the name it returns (#5752)', withKit, async ($, on) => {
  let answer = () => {}
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], holdHaiku: new Promise<void>(done => { answer = done }) })
  await start($, w)
  await w.clock.advance(10 * MIN)
  opens(w, 'e1', { name: 'Named from the phone', nameSource: 'user' })
  answer()
  await w.clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(args(w)).toEqual([])
})

test('a rename from the phone replaces the same words still waiting to be set again (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1', name: 'Kept', nameSource: 'user' }, rename: 'unknown' })
  await $.classic.SessionStart({ source: 'resume', session_title: 'Kept' } as never)
  await start($, w)
  await looks(w)
  opens(w, 'e2', { name: 'repo-7f', nameSource: 'derived' })
  await looks(w)
  opens(w, 'e2', { name: 'Named from the phone', nameSource: 'user' })
  await looks(w)
  opens(w, 'e3', { name: 'repo-7f', nameSource: 'derived' })
  await looks(w)
  expect(args(w)).toEqual(['Kept', 'Named from the phone'])
})

test('a record left by a killed run gives way once the live one names the session (#5752)', withKit, async ($, on) => {
  const w = world(on, { live: { sessionId: 'not-yet' } })
  w.leftBehind = { sessionId: 's1', bridgeSessionId: 'dead', name: 'Kept', nameSource: 'user' }
  await $.classic.SessionStart({ source: 'resume', session_title: 'Kept' } as never)
  await start($, w)
  await looks(w)
  w.live = { bridgeSessionId: 'e2', name: 'repo-7f', nameSource: 'derived' }
  await looks(w)
  expect(args(w)).toEqual(['Kept'])
})

test('a switch where the conversation cannot be read and there is no name says nothing is set (#5772)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, messagesThrow: true })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await turnEnds($)
  await looks(w)
  w.account = OTHER
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual([])
  expect(w.debug.join('\n')).toContain('the conversation could not be read (transcript unavailable), and there is no current name to set again')
})

const LOOK = 15_000
const oneLook = async (w: World) => {
  await w.clock.advance(LOOK)
  await w.clock.settle()
}
const drops = (w: World) => {
  w.dropped = w.clock.now()
  w.live = { ...(w.live as LiveRecord), bridgeSessionId: undefined }
}
const DISCONNECTED = '<local-command-stdout>Remote Control disconnected.</local-command-stdout>'
const says = ($: T, text: string, more: Record<string, unknown> = {}) =>
  ($ as unknown as Appends).session.append({
    door: 'command',
    origin: { kind: 'engine' },
    uuid: 'u1',
    message: { type: 'system', name: 'local_command', role: 'user', content: [{ type: 'text', text }] },
    ...more,
  } as never)
const disconnects = async ($: T, w: World) => {
  drops(w)
  await says($, DISCONNECTED)
}
const switchesAway = (w: World) => {
  w.account = OTHER
  drops(w)
}

test('a session the switch disconnected is connected again under its exact name, once, and not renamed (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(args(w)).toEqual(['First name'])
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBeUndefined()
  expect(w.logs).toEqual([])
})

test('a message sent right after the connection by name does not rename it (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await oneLook(w)
  await oneLook(w)
  expect(w.connects).toEqual(['First name'])
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBeUndefined()
  await looks(w)
  expect(args(w)).toEqual(['First name'])
})

test('a message sent while the connection by name is still opening does not rename it (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'slow' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await oneLook(w)
  await oneLook(w)
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBeUndefined()
  w.connected()
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(args(w)).toEqual(['First name'])
})

test('a name an earlier entry left with two spaces is connected with one (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  w.live = { ...(w.live as LiveRecord), name: '(shelf)  First name' }
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual(['(shelf) First name'])
})

test('each switch connects the session by name again (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  w.account = WORK
  drops(w)
  await looks(w)
  expect(w.connects).toEqual(['First name', 'First name'])
  expect(args(w)).toEqual(['First name'])
})

test('a later entry under the same account, which Claude Code opens itself, is named again (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  opens(w, 'e9')
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a switch away and back during a turn is still a switch, not a disconnect by hand (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await turnStarts($)
  switchesAway(w)
  await looks(w)
  w.account = WORK
  await looks(w)
  expect(w.connects).toEqual([])
  await turnEnds($)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(args(w)).toEqual(['First name'])
})

test('a session Dan disconnects right after it was connected by name stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  for (let i = 0; i < 3; i += 1) {
    await w.clock.advance(15_000)
    await w.clock.settle()
  }
  await disconnects($, w)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
})

test('after a refusal, a later switch is tried at its first settled look, not held to the wait for another try (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'refused' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  w.account = WORK
  await looks(w)
  w.account = OTHER
  await looks(w)
  expect(w.connects.length).toBe(3)
})

test('a connection by name that never opens an entry is said once, after the last try, and the next entry is named as before (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'silent' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects.length).toBe(1)
  expect(w.logs).toEqual([])
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(3)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('no connection opened')
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('an answer that comes just before a look is given time to open its entry (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'late' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await oneLook(w)
  await oneLook(w)
  expect(w.connects.length).toBe(1)
  await w.clock.advance(14_000)
  w.connected()
  await w.clock.settle()
  await w.clock.advance(1_000)
  await w.clock.settle()
  expect(w.connects.length).toBe(1)
  expect(w.debug.join('\n')).not.toContain('try 1 to connect by name failed')
  await oneLook(w)
  expect(w.debug.join('\n')).toContain('try 1 to connect by name failed (no connection opened)')
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a command that never answers is given up on, and the next entry is named as before (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'late' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  await w.clock.advance(2 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(1)
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(3)
  expect(w.logs.length).toBe(1)
  opens(w, 'e2')
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a session Dan disconnected before the switch stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await disconnects($, w)
  await looks(w)
  w.account = OTHER
  await looks(w)
  await looks(w)
  expect(w.connects).toEqual([])
})

test('a session Dan disconnected and connected again is connected by name at the switch (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await disconnects($, w)
  await looks(w)
  opens(w, 'e2')
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
})

test('an entry that comes back by itself is not a disconnect by hand (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  drops(w)
  await oneLook(w)
  opens(w, 'e1')
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
})

test('one look that finds the entry gone before the login file has changed is not a disconnect by hand (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  drops(w)
  await w.clock.advance(15_000)
  await w.clock.settle()
  w.account = OTHER
  await looks(w)
  expect(w.connects).toEqual(['First name'])
})

test('a session that was never connected is not connected by a switch (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: {}, replies: ['First name'] })
  await start($, w)
  await w.clock.settle()
  w.live = { ...(w.live as LiveRecord), name: 'First name', nameSource: 'user' }
  w.account = OTHER
  await looks(w)
  expect(w.connects).toEqual([])
})

test('a session with no name yet is left to Claude Code at a switch (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, messages: [] })
  await start($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual([])
})

test('outside Terminal, a switch during a turn waits for the turn to end, so the command never sits in a queue (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await turnStarts($)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual([])
  await turnEnds($)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
})

for (const [how, said] of [
  ['canceled', ''],
  ['refused', 'Remote Control is turned off by your organization.'],
  ['throws', 'no implementation for command.run'],
] as const) {
  test(`a connection by name that ends as ${how} each time is tried three times, and the next entry is named as before (#5821)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: how })
    await named($, w)
    await looks(w)
    switchesAway(w)
    await w.clock.advance(60 * MIN)
    await w.clock.settle()
    expect(w.connects.length).toBe(3)
    opens(w, 'e2')
    await looks(w)
    expect(args(w)).toEqual(['First name', 'First  name'])
    expect(w.logs.length).toBe(said ? 1 : 0)
    if (said) {
      expect(w.logs[0]).toContain('could not connect this session to the Claude app under its exact name')
      expect(w.logs[0]).toContain(said)
    }
  })
}

for (const before of [1_000, 7_000, 14_000]) {
  test(`a drop ${before / 1000}s before a look is left to settle, since /remote-control only opens a menu before that, and is connected within 45s (#5821)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
    await named($, w)
    await looks(w)
    await w.clock.advance(LOOK - before)
    switchesAway(w)
    await w.clock.advance(45_000)
    await w.clock.settle()
    expect(w.menus).toBe(0)
    expect(w.connects).toEqual(['First name'])
    expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  })
}

test('a try that does not connect is tried again, and says nothing once one does (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['silent', 'throws', 'opens'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects.length).toBe(1)
  await looks(w)
  expect(w.connects.length).toBe(2)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.connects).toEqual(['First name', 'First name', 'First name'])
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-3')
  expect(w.logs).toEqual([])
  expect(args(w)).toEqual(['First name'])
})

test('no try is made while the session has a dialog open, so none queues behind it (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  w.live = { ...(w.live as LiveRecord), status: 'waiting' }
  await w.clock.advance(20 * MIN)
  await w.clock.settle()
  expect(w.connects).toEqual([])
  w.live = { ...(w.live as LiveRecord), status: 'idle' }
  await oneLook(w)
  expect(w.connects).toEqual(['First name'])
  expect(w.logs).toEqual([])
})

test('a session Dan disconnects after a second try connected it stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['silent', 'opens'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  await looks(w)
  expect(w.connects.length).toBe(2)
  await oneLook(w)
  await oneLook(w)
  await disconnects($, w)
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(2)
})

test('a second switch right after a connection by name waits for its own drop to settle (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await oneLook(w)
  await oneLook(w)
  expect(w.connects.length).toBe(1)
  await w.clock.advance(10_000)
  w.account = WORK
  drops(w)
  await w.clock.advance(45_000)
  await w.clock.settle()
  expect(w.menus).toBe(0)
  expect(w.connects.length).toBe(2)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-2')
})

test('an answer to an earlier try that comes late does not settle the later one (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['late', 'silent', 'opens'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await w.clock.advance(5 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(2)
  w.connected()
  await w.clock.settle()
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(3)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-3')
  expect(w.logs).toEqual([])
})

test('an earlier try answering while the next one is open does not give the session a fourth try (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['late', 'silent', 'silent', 'silent'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 2) await oneLook(w)
  w.connected()
  await w.clock.settle()
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(3)
  expect(w.logs.length).toBe(1)
})

test('a last try that answers after it was given up on is not said twice (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['silent', 'silent', 'late'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(3)
  expect(w.logs.length).toBe(1)
  w.connected()
  await w.clock.settle()
  await looks(w)
  expect(w.logs.length).toBe(1)
})

test('a session disconnected by hand after one look saw it connected by name stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await oneLook(w)
  await disconnects($, w)
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects).toEqual(['First name'])
  expect(w.logs).toEqual([])
  w.account = WORK
  await looks(w)
  expect(w.connects.length).toBe(1)
})

test('a try that connects after it was given up on keeps the exact name (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['late'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await w.clock.advance(3 * MIN + LOOK)
  await w.clock.settle()
  opens(w, 'e2')
  w.connected()
  await w.clock.settle()
  await looks(w)
  expect(w.connects.length).toBe(1)
  expect(args(w)).toEqual(['First name'])
  expect(w.logs).toEqual([])
})

test('an entry Claude Code opens after one connected by name was lost at once is named again (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await oneLook(w)
  drops(w)
  await oneLook(w)
  opens(w, 'e9')
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(args(w)).toEqual(['First name', 'First  name'])
})

test('a session that connected after a failed try and was then disconnected by hand stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'silent' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await oneLook(w)
  opens(w, 'e2')
  await oneLook(w)
  await disconnects($, w)
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(1)
})

test('the account a session was connected under by name is remembered at the first look that sees it (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await oneLook(w)
  drops(w)
  await looks(w)
  expect(w.store['session:s1']).toEqual({ account: 'other:org' })
})

test('outside Terminal, a session that loses its connection at the first message after a switch is connected again when the turn ends (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  drops(w)
  await turnStarts($)
  await looks(w)
  expect(w.connects.length).toBe(1)
  await turnEnds($)
  await looks(w)
  expect(w.connects).toEqual(['First name', 'First name'])
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-2')
  expect(w.menus).toBe(0)
  expect(w.logs).toEqual([])
})

const otherModFails = () => {
  throw new Error('another mod failed')
}
for (const [how, turnEnd] of [
  ['never finishes', () => never()],
  ['fails', otherModFails],
] as const)
  test(`a session is connected again after a turn when another mod's work at its end ${how} (#5821)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
    await named($, w)
    await looks(w)
    await turnStarts($)
    switchesAway(w)
    await looks(w)
    expect(w.connects).toEqual([])
    w.turnEnd = turnEnd
    void turnEnds($).catch(() => {})
    await looks(w)
    expect(w.connects).toEqual(['First name'])
    expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  })

for (const [how, turnStart] of [
  ['never finishes', () => never()],
  ['fails', otherModFails],
] as const)
  test(`a session outside Terminal is not connected during a turn when another mod's work at its start ${how} (#5821)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
    await named($, w)
    await looks(w)
    w.turnStart = turnStart
    void turnStarts($).catch(() => {})
    switchesAway(w)
    await looks(w)
    expect(w.connects).toEqual([])
    await turnEnds($)
    await looks(w)
    expect(w.connects).toEqual(['First name'])
  })

test('a session waiting for its first name gets it at the end of a turn where another mod fails (#5821)', withKit, async ($, on) => {
  const w = world(on, { messages: [] })
  await start($, w)
  await w.clock.advance(10 * MIN)
  await sends($, w, (exchange()[0] as Msg).text)
  w.messages.push(exchange()[1] as Msg)
  w.turnEnd = otherModFails
  await turnEnds($).catch(() => undefined)
  await w.clock.settle()
  expect(w.renames.map(r => r.args)).toEqual(['Auto session name mod'])
})

test('a subagent ending its work does not end the main turn (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await turnStarts($)
  switchesAway(w)
  await turnEnds($, 'agent-1')
  await looks(w)
  expect(w.connects).toEqual([])
})

test('a connection lost with no switch and no disconnect by hand is connected again (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  drops(w)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(w.menus).toBe(0)
})

test('a session disconnected by hand before any look saw it connected by name stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await disconnects($, w)
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(1)
  expect(w.logs).toEqual([])
})

test('a look that still finds the entry just after a disconnect by hand does not forget it (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  await w.clock.advance(LOOK - 1_000)
  await says($, DISCONNECTED)
  await w.clock.advance(1_000)
  await w.clock.settle()
  drops(w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual([])
})

for (const [what, text, more] of [
  ['the switch says it disconnected the session', '<local-command-stdout>Remote Control disconnected \u2014 signed-in claude.ai account changed</local-command-stdout>', {}],
  ['a message quotes the line', DISCONNECTED, { door: 'prompt', origin: { kind: 'composer' }, message: { type: 'user', role: 'user', content: [{ type: 'text', text: DISCONNECTED }] } }],
  ['the line is a row no command wrote', DISCONNECTED, { door: 'resume' }],
  ['a subagent has the line', DISCONNECTED, { agentId: 'a1' }],
] as const) {
  test(`a lost connection is not by hand when ${what} (#5821)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
    await named($, w)
    await looks(w)
    drops(w)
    await says($, text, more)
    await looks(w)
    expect(w.connects).toEqual(['First name'])
  })
}

test('a connection that keeps being lost soon after it opens is opened three times, then said once (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  drops(w)
  for (let i = 0; i < 120; i += 1) {
    const before = w.connects.length
    await oneLook(w)
    if (w.connects.length === before && (w.live as LiveRecord).bridgeSessionId) {
      await oneLook(w)
      drops(w)
    }
  }
  expect(w.connects.length).toBe(3)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('the connection was lost soon after the last of 3 tries')
})

test('a connection lost long after it opened starts its tries afresh (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  for (let i = 1; i <= 5; i += 1) {
    drops(w)
    await looks(w)
    expect(w.connects.length).toBe(i)
    await w.clock.advance(10 * MIN)
    await w.clock.settle()
  }
  expect(w.logs).toEqual([])
})

test('each switch away and back starts the tries afresh, however soon after a connection (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  const first = w.account
  switchesAway(w)
  await looks(w)
  expect(w.connects.length).toBe(1)
  for (let i = 2; i <= 5; i += 1) {
    w.account = first
    drops(w)
    await oneLook(w)
    w.account = OTHER
    await looks(w)
    expect(w.connects.length).toBe(i)
  }
  expect(w.logs).toEqual([])
})

test('a session connected by hand after the tries ran out starts them afresh (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  drops(w)
  for (let i = 0; i < 60; i += 1) {
    const before = w.connects.length
    await oneLook(w)
    if (w.connects.length === before && (w.live as LiveRecord).bridgeSessionId) {
      await oneLook(w)
      drops(w)
    }
  }
  expect(w.connects.length).toBe(3)
  opens(w, 'by-hand')
  await looks(w)
  drops(w)
  await looks(w)
  expect(w.connects.length).toBe(4)
  expect(w.logs.length).toBe(1)
})

test('a connection taken up by a message before any look saw it still counts its try (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  drops(w)
  for (let i = 0; i < 120; i += 1) {
    const before = w.connects.length
    await oneLook(w)
    if (w.connects.length > before) {
      await $.classic.UserPromptSubmit({ prompt: 'Carry on' } as never)
      drops(w)
    }
  }
  expect(w.connects.length).toBe(3)
  expect(w.logs.length).toBe(1)
  expect(w.menus).toBe(0)
})

test('an entry Claude Code opens and loses between two looks starts the wait again (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await oneLook(w)
  opens(w, 'by-itself')
  await oneLook(w)
  await w.clock.advance(LOOK - 5_000)
  drops(w)
  await w.clock.advance(5_000)
  await w.clock.settle()
  expect(w.menus).toBe(0)
  await looks(w)
  expect(w.menus).toBe(0)
  expect(w.connects).toEqual(['First name'])
})

test('a connection made by hand after a disconnect by hand is not taken for the one connected by name (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await disconnects($, w)
  const before = w.renames.length
  opens(w, 'by-hand')
  await looks(w)
  expect(w.renames.length).toBe(before + 1)
  drops(w)
  await looks(w)
  expect(w.connects.length).toBe(2)
})

const runsRemoteControl = ($: T) => $.command.run({ command: 'remote-control', args: '', origin: { kind: 'composer' } } as never)

test('a session turned off by hand and on again is connected again when that connection is lost before any look (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (w.connects.length < 1) await oneLook(w)
  await disconnects($, w)
  await w.clock.advance(MENU_MS)
  await runsRemoteControl($)
  drops(w)
  await w.clock.advance(MIN)
  await w.clock.settle()
  expect(w.connects).toEqual(['First name', 'First name', 'First name'])
  expect(w.logs).toEqual([])
})

test('a session turned off through /remote-control itself stays disconnected (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'disconnects' })
  await named($, w)
  await looks(w)
  w.disconnect = () => disconnects($, w)
  await runsRemoteControl($)
  expect((w.live as LiveRecord).bridgeSessionId).toBeUndefined()
  await w.clock.advance(30 * MIN)
  await w.clock.settle()
  expect(w.connects).toEqual([''])
})

test('a connection that comes back by itself after the tries ran out is connected again when it is lost later (#5821)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: ['canceled', 'canceled', 'canceled', 'opens'] })
  await named($, w)
  await looks(w)
  drops(w)
  await w.clock.advance(20 * MIN)
  await w.clock.settle()
  expect(w.connects.length).toBe(3)
  opens(w, 'e1')
  await w.clock.advance(20 * MIN)
  await w.clock.settle()
  drops(w)
  await looks(w)
  expect(w.connects.length).toBe(4)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-4')
})

type InTurn = {
  tool: { call: (e: never) => Promise<unknown>; run: (e: never) => Promise<unknown> }
  prompt: { edit: (e: never) => Promise<unknown>; change: (e: never) => Promise<unknown>; submit: (e: never) => Promise<{ drop?: string }> }
  command: { run: (e: never) => Promise<{ text?: string }> }
}
type Drawn = { unmount: () => Promise<void> }
const draws = async ($: T, component: string, props: object, more: object = {}) => {
  const ui = ($ as unknown as { ui: { mount: (e: never) => Promise<Drawn> } }).ui
  await (await ui.mount({ plugin: 'auto-session-name', component, surface: 'terminal', props, ...more } as never)).unmount()
}
const drawsHint = ($: T, props: object = {}) => draws($, 'PromptHint', { isDraft: false, isWorking: true, hint: '', ...props })
const paneMod: { name: string; register: Register } = {
  name: 'another-mod',
  register: on => {
    on('session.append', { door: 'command' }, async ($, e, next) => {
      const [, act, more] = /^pane (\w+) ?(.*)$/.exec(JSON.stringify(e.message).match(/pane \w+ ?[a-z]*/)?.[0] ?? '') ?? []
      if (act === 'opens') await $.ui.open({ id: 'question', title: 'Question', ...(more === 'plainly' ? {} : { focus: true as const }) })
      if (act === 'closes') await $.ui.close({ id: 'question' })
      return next(e)
    })
  },
}
const withPane = { plugins: [modKit, paneMod] }
const opensPane = ($: T, how = '') => says($, `pane opens ${how}`)
const closesPane = ($: T) => says($, 'pane closes')
const drawsPane = ($: T, isFocused: boolean, surface = 'terminal') => draws($, 'Pane', { title: 'Question', isFocused }, { plugin: 'another-mod', requestId: 'question', surface })
const SECOND = 1_000
const RECONNECT = '/remote-control'
const edits = ($: T, w: World, inputText: string, more: Record<string, unknown> = {}) => {
  const { text, cursor } = w.terminal.box
  return ($ as unknown as InTurn).prompt.edit({ origin: TYPED, text, cursor, start: cursor, end: cursor, inputText, ...more } as never)
}
const changes = ($: T, kind: string, text = '') => ($ as unknown as InTurn).prompt.change({ text, cursor: text.length, origin: { kind } } as never)
const runs = ($: T, command: string, args = '') => ($ as unknown as InTurn).command.run({ command, args, origin: TYPED } as never)
const takesTyping = ($: T, w: World) => {
  w.terminal.onType = async how => {
    const kept = w.terminal.box
    if (how === 'draft') {
      w.terminal.box = { text: '', cursor: 0 }
      await changes($, 'clear')
    }
    await edits($, w, RECONNECT)
    await runs($, 'remote-control')
    if (how === 'draft') {
      w.terminal.box = { text: kept.text, cursor: kept.text.length }
      await changes($, 'engine', kept.text)
    }
  }
}
const isBusy = async ($: T, on: On, terminal: Partial<Terminal> = {}, more: Opts = {}) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal, ...more })
  takesTyping($, w)
  await named($, w)
  await looks(w)
  await turnStarts($)
  switchesAway(w)
  return w
}

test('a switch during a turn connects the session at once, by typing /remote-control with no name, and it runs under the session\'s name (#6015, #6143)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await looks(w)
  expect(w.terminal.typed).toEqual(['empty'])
  expect(w.connects).toEqual(['First name'])
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  await w.clock.advance(20 * MIN)
  expect(w.terminal.typed.length).toBe(1)
  expect(args(w)).toEqual(['First name'])
  await turnEnds($)
  await looks(w)
  expect(args(w)).toEqual(['First name', 'First  name'])
  expect(w.connects.length).toBe(1)
  expect(w.logs).toEqual([])
})

test('a half typed message is set aside first and is back afterwards (#6015)', withKit, async ($, on) => {
  const draft = { text: 'one\ntwo [Image #1] three', cursor: 5 }
  const w = await isBusy($, on, { box: draft })
  await looks(w)
  expect(w.terminal.typed).toEqual(['draft'])
  expect(w.terminal.box).toEqual(draft)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  expect(w.logs).toEqual([])
})

test('a half typed message that came back is left alone once Dan types on in it (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 4 } })
  const typing = w.terminal.onType
  w.terminal.onType = async how => {
    await typing(how)
    w.terminal.box = { text: 'half typed on', cursor: 13 }
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft'])
  expect(w.terminal.box).toEqual({ text: 'half typed on', cursor: 13 })
  expect(w.logs).toEqual([])
})

test('an idle session is connected as before, and nothing is typed (#6015)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal: {} })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(w.terminal.finds).toBe(0)
  expect(w.terminal.typed).toEqual([])
})

for (const [what, terminal, why] of [
  ['another terminal app', { app: 'vscode' }, 'it is not in a Terminal window'],
  ['no screen of its own', { process: '41 ??  S\n' }, 'its process has no Terminal screen'],
  ['a screen no tab shows', { found: 'unread\n' }, 'no Terminal tab shows this session (1 windows could not be read)'],
  ['a screen two tabs show', { found: 'tab 300 1\ntab 301 1\n' }, "2 Terminal tabs show this session's screen"],
  ['another process on its screen', { process: '7 ttys004  S+\n' }, 'the process on that screen is not this session'],
  ['its process suspended', { process: '41 ttys004  T\n' }, 'its process is not in front on its screen'],
  ['vim keys', { editor: 'vim' }, 'its prompt box takes vim keys'],
  ['osascript missing', { fails: { find: 'missing' } }, 'no such file'],
  ['Terminal refusing the script', { fails: { find: 'refused' } }, 'Not authorized'],
  ['a script that hangs', { fails: { find: 'hangs' } }, 'timed out'],
] as [string, Partial<Terminal>, string][]) {
  test(`a session with ${what} waits for its turn to end, and the reason is recorded (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on, terminal)
    await w.clock.advance(60 * MIN)
    await w.clock.settle()
    expect(w.terminal.typed).toEqual([])
    expect(w.terminal.finds <= 3).toBe(true)
    expect(w.debug.filter(l => l.includes('It is tried again')).length).toBe(2)
    expect(w.debug.filter(l => l.includes('Nothing more is typed')).length).toBe(1)
    expect(w.debug.join('\n')).toContain(why)
    await turnEnds($)
    await looks(w)
    expect(w.connects).toEqual(['First name'])
    expect(w.logs).toEqual([])
  })
}

for (const at of ['process', 'find', 'box', 'again'] as Step[]) {
  test(`a question that opens at the ${at} step stops the typing, and the next look tries again (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    w.terminal.atStep[at] = () => {
      w.terminal.hasDialog = true
      w.live = { ...(w.live as LiveRecord), status: 'waiting' }
    }
    await w.clock.advance(10 * MIN)
    await w.clock.settle()
    expect(w.terminal.typed).toEqual([])
    w.terminal.atStep = {}
    w.terminal.hasDialog = false
    w.live = { ...(w.live as LiveRecord), status: 'busy' }
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['empty'])
    expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  })
}

const losesEach = async (w: World, minutes: number, afterLooks: number) => {
  let seen = 0
  for (let i = 0; i < minutes * 4; i += 1) {
    await oneLook(w)
    seen = (w.live as LiveRecord).bridgeSessionId ? seen + 1 : 0
    if (seen < afterLooks) continue
    drops(w)
    seen = 0
  }
}
for (const [when, afterLooks] of [
  ['at once', 1],
  ['after a minute', 4],
  ['after 4 minutes', 16],
] as const) {
  test(`connections typed in one long turn that are each lost ${when} are typed three times in all (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    await losesEach(w, 3 * 60, afterLooks)
    expect(w.terminal.typed.length).toBe(3)
    expect((w.live as LiveRecord).bridgeSessionId).toBe(undefined)
    expect(w.debug.filter(l => l.includes('lost soon after')).length).toBe(3)
  })
}

test('a switch to yet another account in the same turn has its own three tries (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await losesEach(w, 30, 1)
  expect(w.terminal.typed.length).toBe(3)
  w.account = { accountUuid: 'third', organizationUuid: 'org' }
  await losesEach(w, 60, 1)
  expect(w.terminal.typed.length).toBe(6)
})

test('typed connections that each last more than 5 minutes are typed again each time (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await losesEach(w, 60, 24)
  expect(w.terminal.typed.length > 4).toBe(true)
})

test('after a typing script that ran out of time, letters that arrive late are still looked for (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { fails: { type: 'late' }, box: { text: 'half typed', cursor: 10 } })
  await untilTyped(w)
  await fills($, w, 'history', 'an old message')
  await w.clock.advance(20 * SECOND)
  await w.clock.settle()
  expect(w.terminal.box.text).toBe('half typed')
  expect(w.logs.length).toBe(1)
})

test('an entry the session opens itself gives a used up turn no more typing when it is lost soon too (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await losesEach(w, 30, 1)
  expect(w.terminal.typed.length).toBe(3)
  opens(w, 'its-own')
  await losesEach(w, 60, 2)
  expect(w.terminal.typed.length).toBe(3)
})

for (const [how, connect] of [
  ['no try by name', null],
  ['a try by name that failed', 'canceled'],
  ['a try by name not answered yet', 'late'],
  ['a try by name that opened nothing yet', 'silent'],
] as const) {
  test(`after ${how}, entries the session opens itself give one turn no more than three typings (#6015)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal: {}, connect: [connect ?? 'opens'] })
    takesTyping($, w)
    await named($, w)
    await looks(w)
    if (!connect) await turnStarts($)
    switchesAway(w)
    while (connect && w.connects.length < 1) await oneLook(w)
    if (connect) await turnStarts($)
    const typed: number[] = []
    await losesEach(w, 30, 2)
    typed.push(w.terminal.typed.length)
    for (let i = 0; i < 3; i += 1) {
      opens(w, `its-own-${i}`)
      await losesEach(w, 30, 2)
      typed.push(w.terminal.typed.length)
    }
    expect(typed).toEqual([3, 3, 3, 3])
  })
}

test('an entry the session opens itself while a try by name is unanswered gives no more typing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, {}, { connect: ['opens', 'opens', 'opens', 'late'] })
  await losesEach(w, 30, 1)
  expect(w.terminal.typed.length).toBe(3)
  await turnEnds($)
  while (w.connects.length < 4) await oneLook(w)
  await turnStarts($)
  opens(w, 'its-own')
  await losesEach(w, 60, 2)
  expect(w.terminal.typed.length).toBe(3)
})

test('a connection that keeps being replaced within 5 minutes is not a steady one (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  for (let run = 0; run < 6; run += 1) {
    await losesEach(w, 8, 1_000)
    for (let i = 0; i < 6; i += 1) {
      opens(w, `replaced-${run}-${i}`)
      for (let looked = 0; looked < 4; looked += 1) await oneLook(w)
    }
    drops(w)
  }
  expect(w.terminal.typed.length).toBe(3)
})

test('a connection by name between two turns gives the next turn its own typing tries (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await losesEach(w, 30, 1)
  expect(w.terminal.typed.length).toBe(3)
  await turnEnds($)
  while (!(w.live as LiveRecord).bridgeSessionId) await oneLook(w)
  await oneLook(w)
  await turnStarts($)
  drops(w)
  await w.clock.advance(3 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed.length).toBe(4)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-5')
})

test('a typed connection still missing when the turn has ended is not said to be tried while the turn runs (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, {}, { connect: ['silent', 'opens'] })
  await looks(w)
  expect(w.terminal.typed.length).toBe(1)
  await turnEnds($)
  await w.clock.advance(3 * MIN)
  await w.clock.settle()
  const said = w.debug.filter(l => l.includes('no connection opened'))
  expect(said.length).toBe(1)
  expect(said[0]).not.toContain('turn')
})

test('a session record that cannot be read is said to be unreadable, not to be of another session (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  w.terminal.atStep.process = () => {
    w.live = undefined
  }
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  expect(w.debug.join('\n')).toContain('its session record could not be read (')
  expect(w.debug.join('\n')).not.toContain('is not this session')
})

for (const [what, type] of [
  ['could not be started', 'missing'],
  ['Terminal refused', 'refused'],
] as const) {
  test(`after a typing script that ${what}, what Dan does at the prompt is his own (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on, { fails: { type }, box: { text: 'half typed', cursor: 10 } })
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['draft'])
    await fills($, w, 'clear', '')
    await fills($, w, 'history', 'an old message')
    await w.clock.advance(20 * SECOND)
    await w.clock.settle()
    expect(w.terminal.box.text).toBe('an old message')
    expect(w.logs).toEqual([])
  })
}

test('a dialog only the second look at the box shows stops the typing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  w.terminal.atStep.again = () => {
    w.terminal.hasDialog = true
  }
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
})

const holds = ($: T, w: World, tool: string, id: string, isAllowed: Promise<void>, done: Promise<void>, agentId?: string) => {
  w.terminal.onCheck = () => isAllowed
  w.terminal.onTool = () => done
  return ($ as unknown as InTurn).tool.call({ tool, tool_use_id: id, ...(agentId ? { agentId } : {}) } as never)
}
const untilTyped = async (w: World) => {
  for (let s = 0; s < 60 && !w.terminal.typed.length; s++) {
    await w.clock.advance(SECOND)
    await w.clock.settle()
  }
}
const gate = () => {
  let open = () => {}
  const wait = new Promise<void>(done => (open = done))
  return { wait, open }
}

test('nothing is typed while a call may still ask Dan, and it is once the call runs (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isAllowed = gate()
  const isDone = gate()
  const call = holds($, w, 'Bash', 'u1', isAllowed.wait, isDone.wait)
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  isAllowed.open()
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
  isDone.open()
  await call
})

test('a permission decision that takes minutes stops the typing the whole time, and it types once the call runs (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isDecided = gate()
  const isDone = gate()
  w.terminal.onAsk = () => isDecided.wait
  const call = holds($, w, 'Bash', 'u1', Promise.resolve(), isDone.wait)
  await w.clock.advance(5 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
  isDecided.open()
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
  isDone.open()
  await call
})

const countHeld = async ($: T, w: World) => {
  let held = 0
  for (let s = 0; s < 45; s++) {
    let isRun = false
    void ($ as unknown as InTurn).tool.call({ tool: 'Read', tool_use_id: `r${s}` } as never).then(() => (isRun = true))
    await w.clock.settle()
    if (!isRun) held += 1
    await w.clock.advance(SECOND)
    await w.clock.settle()
  }
  return held
}
for (const [what, tool] of [['a connected tool runs', 'mcp__lab__ping'], ['a call waits for a permission decision', 'Bash']] as const) {
  test(`other calls are not held up while ${what} (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    const isDone = gate()
    if (tool === 'Bash') w.terminal.onAsk = () => isDone.wait
    else w.terminal.onTool = async t => (t === tool ? isDone.wait : undefined)
    const call = ($ as unknown as InTurn).tool.call({ tool, tool_use_id: 'u1' } as never)
    await w.clock.settle()
    w.terminal.onAsk = undefined
    expect(await countHeld($, w)).toBe(0)
    expect(w.terminal.typed).toEqual([])
    isDone.open()
    await call
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['empty'])
  })
}

test('nothing is typed while a question is being asked, even before it is drawn (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isDone = gate()
  const call = holds($, w, 'AskUserQuestion', 'u1', Promise.resolve(), isDone.wait)
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  isDone.open()
  await call
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
})

test('a question asked while it types waits until the command has run (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const order: string[] = []
  w.terminal.onTool = async () => void order.push('question')
  let question: Promise<unknown> | undefined
  w.terminal.onType = async () => {
    question = ($ as unknown as InTurn).tool.call({ tool: 'AskUserQuestion', tool_use_id: 'u9' } as never)
    await w.clock.settle()
    order.push('command')
    await runs($, 'remote-control')
  }
  await untilTyped(w)
  await question
  expect(order).toEqual(['command', 'question'])
})

test('a check that hangs holds a question for 8 seconds at most, and then nothing is typed (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let isAsked = false
  let isReached = false
  let release = () => {}
  const hangs = new Promise<void>(resolve => (release = resolve))
  w.terminal.onBox = () => {
    isReached = true
    return hangs
  }
  for (let i = 0; i < 60 && !isReached; i++) await w.clock.advance(SECOND)
  expect(isReached).toBe(true)
  void ($ as unknown as InTurn).tool.call({ tool: 'AskUserQuestion', tool_use_id: 'u9' } as never).then(() => (isAsked = true))
  await w.clock.advance(6 * SECOND)
  await w.clock.settle()
  expect(isAsked).toBe(false)
  await w.clock.advance(3 * SECOND)
  await w.clock.settle()
  expect(isAsked).toBe(true)
  release()
  await w.clock.advance(SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
})

test('nothing is typed when the checks leave too little of the hold for the typing to land (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isSlow = gate()
  let isReached = false
  w.terminal.onBox = () => {
    isReached = true
    return isSlow.wait
  }
  for (let s = 0; s < 60 && !isReached; s++) await w.clock.advance(SECOND)
  await w.clock.advance(4 * SECOND)
  isSlow.open()
  await w.clock.advance(SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
})

test('a slash command waits while it types, and the typed one does not (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const typing = w.terminal.onType
  let model: Promise<unknown> | undefined
  let before = -1
  w.terminal.onType = async how => {
    model = runs($, 'model')
    await w.clock.settle()
    before = w.terminal.models
    await typing(how)
  }
  await untilTyped(w)
  await model
  expect(before).toBe(0)
  expect(w.terminal.models).toBe(1)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
})

test('a /remote-control Dan runs himself during the checks does not wait (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let own: Promise<unknown> | undefined
  let isDone = false
  w.terminal.onBox = async () => {
    own ??= runs($, 'remote-control').then(() => (isDone = true))
  }
  for (let s = 0; s < 60 && !own; s++) await w.clock.advance(SECOND)
  await w.clock.settle()
  expect(isDone).toBe(true)
})

const asks = ($: T) => {
  const question = { isAsked: false }
  void ($ as unknown as InTurn).tool.call({ tool: 'AskUserQuestion', tool_use_id: 'u9' } as never).then(() => (question.isAsked = true))
  return question
}
test('typing whose script ran out of time holds a question to the end of the 8 seconds (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { fails: { type: 'hangs' } })
  await untilTyped(w)
  expect(w.terminal.typed.length).toBe(1)
  const question = asks($)
  await w.clock.advance(6 * SECOND)
  await w.clock.settle()
  expect(question.isAsked).toBe(false)
  await w.clock.advance(3 * SECOND)
  await w.clock.settle()
  expect(question.isAsked).toBe(true)
})

test('typing turned away because another tab took its place holds no question (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { typeAnswer: 'moved\n' })
  w.terminal.onType = async () => {}
  await untilTyped(w)
  expect(w.terminal.typed.length).toBe(1)
  const question = asks($)
  await w.clock.settle()
  expect(question.isAsked).toBe(true)
})

test('a typed command that runs late ends the hold at once (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { fails: { type: 'hangs' } })
  await untilTyped(w)
  const question = asks($)
  await w.clock.advance(3 * SECOND)
  await w.clock.settle()
  expect(question.isAsked).toBe(false)
  await runs($, 'remote-control')
  await w.clock.settle()
  expect(question.isAsked).toBe(true)
})

test('a command that never runs holds a question for 8 seconds at most, and is tried again a minute later (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let isAsked = false
  w.terminal.onType = async () => {
    void ($ as unknown as InTurn).tool.call({ tool: 'AskUserQuestion', tool_use_id: 'u9' } as never).then(() => (isAsked = true))
  }
  await untilTyped(w)
  expect(w.terminal.typed.length).toBe(1)
  expect(isAsked).toBe(false)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(isAsked).toBe(false)
  await w.clock.advance(4 * SECOND)
  await w.clock.settle()
  expect(isAsked).toBe(true)
  await w.clock.advance(20 * SECOND)
  expect(w.terminal.typed.length).toBe(1)
  await w.clock.advance(60 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed.length).toBe(3)
  await turnEnds($)
  await looks(w)
  expect(w.connects).toEqual(['First name'])
  expect(w.logs).toEqual([])
})

for (const how of ['missing', 'refused', 'hangs'] as const) {
  test(`typing that ends as ${how} leaves the session to be connected when its turn ends (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on, { fails: { type: how } })
    await w.clock.advance(60 * MIN)
    await w.clock.settle()
    expect(w.terminal.typed.length).toBe(3)
    await turnEnds($)
    await looks(w)
    expect(w.connects).toEqual(['First name'])
  })
}

test('nothing is typed while a connected tool runs, since it can open a question of its own (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isDone = gate()
  const call = holds($, w, 'mcp__lab__ping', 'u1', Promise.resolve(), isDone.wait)
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  isDone.open()
  await call
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
})

test('a call that starts just before the wait begins stops the typing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const mayRun = gate()
  let call: Promise<unknown> | undefined
  w.terminal.atStep.find = () => {
    w.terminal.onNow = () => void (call ??= holds($, w, 'Bash', 'u1', mayRun.wait, Promise.resolve()))
  }
  for (let s = 0; s < 60 && !call; s++) await w.clock.advance(SECOND)
  expect(!!call).toBe(true)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
  mayRun.open()
  await call
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
})

test('a message Dan sent does not count as one set aside (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await changes($, 'clear')
  await send($, 'carry on')
  w.terminal.box = { text: 'half typed', cursor: 10 }
  await looks(w)
  expect(w.terminal.typed).toEqual(['draft'])
})

test('a slash command Dan ran does not count as a message set aside (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await changes($, 'clear')
  await runs($, 'model')
  w.terminal.box = { text: 'half typed', cursor: 10 }
  await looks(w)
  expect(w.terminal.typed).toEqual(['draft'])
})

const types = async ($: T, w: World, text: string) => {
  await edits($, w, text)
  w.terminal.box = { text: w.terminal.box.text + text, cursor: w.terminal.box.cursor + text.length }
}
const fills = async ($: T, w: World, kind: string, text: string) => {
  w.terminal.box = { text, cursor: text.length }
  await changes($, kind, text)
}
const asideThen = async ($: T, w: World, next: () => Promise<void>) => {
  await types($, w, 'message A')
  await fills($, w, 'clear', '')
  await w.clock.advance(3 * SECOND)
  await next()
  await w.clock.advance(MIN)
  await w.clock.settle()
}
for (const [what, next] of [
  ['a half typed one', ($, w) => types($, w, 'message B')],
  ['one with a pasted image', async ($, w) => {
    await types($, w, 'message B ')
    await fills($, w, 'engine', 'message B [Image #1]')
  }],
  ['an image pasted in the empty box', ($, w) => fills($, w, 'engine', '[Image #1]')],
  ['a dictated or completed one', ($, w) => fills($, w, 'engine', 'dictated words')],
] as [string, ($: T, w: World) => Promise<void>][]) {
  test(`a message set aside is never replaced by ${what} (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    await asideThen($, w, () => next($, w))
    expect(w.terminal.typed).toEqual([])
    w.terminal.box = { text: '', cursor: 0 }
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['empty'])
  })
}

test('a message set aside with the next key already in the box still counts (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  await fills($, w, 'clear', 'x')
  await w.clock.advance(MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
})

test('a message set aside that has come back can be set aside again (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await asideThen($, w, () => fills($, w, 'engine', 'message A'))
  expect(w.terminal.typed).toEqual(['draft'])
})

test('a message set aside just before another is sent still counts until it comes back (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  await fills($, w, 'clear', '')
  await types($, w, 'yes')
  await fills($, w, 'clear', '')
  await send($, 'yes')
  w.terminal.box = { text: 'message B', cursor: 9 }
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  await fills($, w, 'engine', 'message A')
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['draft'])
})

test('a message sent from the phone says nothing about one set aside at the keyboard (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  await fills($, w, 'clear', '')
  await send($, 'from the phone', { kind: 'bridge' })
  w.terminal.box = { text: 'message B', cursor: 9 }
  await looks(w)
  await oneLook(w)
  expect(w.terminal.typed).toEqual([])
})

test('looking for a dialog leaves the cursor of a half typed message where it is (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await asideThen($, w, async () => void (w.terminal.box = { text: 'message B', cursor: 4 }))
  await oneLook(w)
  await oneLook(w)
  expect(w.terminal.typed).toEqual([])
  expect(w.terminal.box).toEqual({ text: 'message B', cursor: 4 })
})

test('words typed in the same instant as a message is set aside leave that message counted (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    await fills($, w, 'clear', '')
    await edits($, w, `x${RECONNECT}`)
    await ($ as unknown as InTurn).prompt.submit({ text: `x${RECONNECT}`, origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', `x${RECONNECT}`)
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft'])
  expect(w.terminal.box.text).toBe('x')
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('set your half typed message aside')
  expect(w.logs[0]).toContain('Ctrl+S')
  await w.clock.advance(5 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft'])
})

const LATE = `x${RECONNECT}`
const collides = ($: T, w: World, how: { letter: 'before the box is seen empty' | 'after'; back?: string; words?: string }) => {
  const words = how.words ?? 'x'
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    if (how.letter === 'after') await changes($, 'clear')
    await types($, w, words)
    if (how.letter !== 'after') await changes($, 'clear')
    await edits($, w, RECONNECT)
    await ($ as unknown as InTurn).prompt.submit({ text: `${words}${RECONNECT}`, origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', how.back ?? `${words}${RECONNECT}`)
  }
}
const settles = async (w: World, ms: number) => {
  await w.clock.advance(ms)
  await w.clock.settle()
}

for (const letter of ['before the box is seen empty', 'after'] as const) {
  test(`a message set aside just before a letter, read ${letter}, is said to be aside, and typing goes on once it is back (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    await types($, w, 'message A')
    collides($, w, { letter })
    await untilTyped(w)
    await settles(w, 5 * SECOND)
    expect(w.terminal.box.text).toBe('x')
    expect(w.logs.length).toBe(1)
    expect(w.logs[0]).toContain('set your half typed message aside')
    await ($ as unknown as InTurn).prompt.submit({ text: 'x', origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', 'message A')
    takesTyping($, w)
    await settles(w, 3 * MIN)
    expect(w.terminal.typed).toEqual(['draft', 'draft'])
    expect(w.logs.length).toBe(1)
  })
}

test('a short message set aside is not taken for back because the words typed next hold its letters (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'a')
  collides($, w, { letter: 'after', words: 'cat' })
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toBe('cat')
  expect(w.logs.length).toBe(1)
})

test('a message set aside that is back beside the words typed next is not called missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  collides($, w, { letter: 'after', back: 'message A' })
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toBe('xmessage A')
  expect(w.logs).toEqual([])
})

test('a message the command was joined to, never set aside, is not called missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await ($ as unknown as InTurn).prompt.submit({ text: `message A${RECONNECT}`, origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', `message A${RECONNECT}`)
  }
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toBe('message A')
  expect(w.logs).toEqual([])
  takesTyping($, w)
  await settles(w, 3 * MIN)
  expect(w.terminal.typed).toEqual(['draft', 'draft'])
})

test('letters typed while a message the command was joined to is on its way back do not make it one set aside (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await ($ as unknown as InTurn).prompt.submit({ text: `message A${RECONNECT}`, origin: TYPED, wait: false } as never)
    await types($, w, 'y')
    await fills($, w, 'engine', `message A${RECONNECT}`)
  }
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toContain('message A')
  expect(w.logs).toEqual([])
})

test('a message sent just before the letter that met the command is not called missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await ($ as unknown as InTurn).prompt.submit({ text: 'message A', origin: TYPED, wait: false } as never)
    await types($, w, 'x')
    await edits($, w, RECONNECT)
    await ($ as unknown as InTurn).prompt.submit({ text: LATE, origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', LATE)
  }
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toBe('x')
  expect(w.logs).toEqual([])
})

test('a message set aside, then other words sent before the command, is still said to be aside (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await types($, w, 'yes')
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await ($ as unknown as InTurn).prompt.submit({ text: 'yes', origin: TYPED, wait: false } as never)
    await edits($, w, RECONNECT)
    await runs($, 'remote-control')
  }
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('set your half typed message aside')
})

test('words typed after a message was set aside come back from a history search as they were, and the message is said to be aside (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await types($, w, 'x')
    await fills($, w, 'history', 'an old message')
  }
  await untilTyped(w)
  await settles(w, 20 * SECOND)
  expect(w.terminal.box.text).toBe('x')
  expect(w.logs.length).toBe(2)
  expect(w.logs[1]).toContain('set your half typed message aside')
})

test('a message set aside that came back before the command met it is not called missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await types($, w, 'yes')
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await ($ as unknown as InTurn).prompt.submit({ text: 'yes', origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', 'message A')
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await ($ as unknown as InTurn).prompt.submit({ text: `message A${RECONNECT}`, origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', `message A${RECONNECT}`)
  }
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toBe('message A')
  expect(w.logs).toEqual([])
})

test('other words put back in the box are not taken for the message set aside (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await types($, w, 'message A')
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await types($, w, 'yes')
    await fills($, w, 'engine', 'yes')
    await types($, w, '!')
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await ($ as unknown as InTurn).prompt.submit({ text: `yes!${RECONNECT}`, origin: TYPED, wait: false } as never)
    await fills($, w, 'engine', `yes!${RECONNECT}`)
  }
  await untilTyped(w)
  await settles(w, 5 * SECOND)
  expect(w.terminal.box.text).toBe('yes!')
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('set your half typed message aside')
})

test('a backspace goes first only in an empty ! mode (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await drawsHint($, { isShellMode: true })
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['backspace'])
  drops(w)
  await drawsHint($)
  await settles(w, 3 * MIN)
  expect(w.terminal.typed).toEqual(['backspace', 'empty'])
})

for (const [command, args, back] of [
  ['mod/remote-control', '', '/mod'],
  ['remote-controlx', '', 'x'],
] as const) {
  test(`/${command}, the command run into the name of one, does not run (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    let said: { text?: string } | undefined
    w.terminal.onType = async () => {
      said = await runs($, command, args)
    }
    await untilTyped(w)
    await settles(w, 5 * SECOND)
    expect(said?.text).toContain('did not run')
    expect(w.terminal.box.text).toBe(back)
  })
}

const failsToRead = (on: On) => {
  const turnRecord = { isUnreadable: false }
  on('state.get', async ($, e, next) => (turnRecord.isUnreadable && (e as { key?: string }).key === 'runningTurn' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  return turnRecord
}

test('nothing is typed while whether a turn is running cannot be read (#6015)', withKit, async ($, on) => {
  const turnRecord = failsToRead(on)
  const w = await isBusy($, on)
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
  turnRecord.isUnreadable = true
  await settles(w, 10 * MIN)
  expect(w.terminal.typed).toEqual([])
  expect(w.connects).toEqual([])
})

test('nothing is typed when whether the turn still runs cannot be read after the looks (#6015)', withKit, async ($, on) => {
  const turnRecord = failsToRead(on)
  const w = await isBusy($, on)
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
  w.terminal.atStep.again = () => {
    turnRecord.isUnreadable = true
  }
  await settles(w, 10 * MIN)
  expect(w.terminal.typed).toEqual([])
  expect(w.debug.join('\n')).toContain('could not be read')
})

test('a half typed ! command is never set aside, since Claude Code does not bring one back (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'echo half', cursor: 9 } })
  await drawsHint($, { isDraft: true, isShellMode: true })
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  expect(w.terminal.box).toEqual({ text: 'echo half', cursor: 9 })
  await w.clock.advance(SECOND)
  const question = asks($)
  await w.clock.settle()
  expect(question.isAsked).toBe(true)
  w.terminal.box = { text: '', cursor: 0 }
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['backspace'])
})

test('a half typed message is set aside once ! mode is left (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  await drawsHint($, { isDraft: true, isShellMode: true })
  await drawsHint($, { isDraft: true })
  await looks(w)
  expect(w.terminal.typed).toEqual(['draft'])
})

test('words typed in the same instant are not sent, and are put back as they were (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let sent: { drop?: string } | undefined
  w.terminal.onType = async () => {
    w.terminal.box = { text: 'half typed', cursor: 4 }
    await edits($, w, RECONNECT)
    const damaged = `half${RECONNECT} typed`
    w.terminal.box = { text: '', cursor: 0 }
    sent = await ($ as unknown as InTurn).prompt.submit({ text: damaged, origin: TYPED, wait: false } as never)
    w.terminal.box = { text: damaged, cursor: damaged.length }
  }
  await looks(w)
  await w.clock.advance(2 * SECOND)
  await w.clock.settle()
  expect(sent?.drop).toContain('not sent')
  expect(w.terminal.box).toEqual({ text: 'half typed', cursor: 4 })
  takesTyping($, w)
  await w.clock.advance(2 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['empty', 'draft'])
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
})

test('a slash command typed in the same instant does not run, and is put back (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  w.terminal.onType = async () => {
    w.terminal.box = { text: '/model haiku', cursor: 12 }
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await runs($, 'model', `haiku${RECONNECT}`)
  }
  await looks(w)
  await w.clock.advance(2 * SECOND)
  await w.clock.settle()
  expect(w.terminal.models).toBe(0)
  expect(w.terminal.box.text).toBe('/model haiku')
})

test("a message that names the command is Dan's own at any other time (#6015)", withKit, async ($, on) => {
  const w = await isBusy($, on)
  await looks(w)
  const r = await ($ as unknown as InTurn).prompt.submit({ text: 'what does /remote-control do', origin: TYPED, wait: false } as never)
  expect(r.drop).toBe(undefined)
})

test('a half typed message that does not come back is said, with how to get it (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await runs($, 'remote-control')
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('Ctrl+S')
  w.terminal.box = { text: 'message B', cursor: 9 }
  drops(w)
  takesTyping($, w)
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft'])
  await fills($, w, 'engine', 'half typed')
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft', 'draft'])
})

test('a turn that ends before the typing leaves the session to the usual way (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let ended: Promise<unknown> | undefined
  w.terminal.atStep.find = () => (ended ??= turnEnds($))
  await looks(w)
  expect(w.terminal.typed).toEqual([])
  await oneLook(w)
  expect(w.connects).toEqual(['First name'])
})

test('a turn that ends while it types still connects the session, once (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const types = w.terminal.onType
  w.terminal.onType = async how => {
    await turnEnds($)
    await types(how)
  }
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['empty'])
  expect(w.connects).toEqual(['First name'])
})

test('a session disconnected by hand while its tab is looked for is not connected (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let said: Promise<unknown> | undefined
  w.terminal.atStep.find = () => void (said ??= says($, DISCONNECTED))
  await looks(w)
  await said
  await w.clock.advance(20 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
  expect(w.connects).toEqual([])
})

test('a session that connects itself while its tab is looked for is not typed into, since that would open a menu (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  w.terminal.atStep.find = () => opens(w, 'e2')
  await looks(w)
  expect(w.terminal.typed).toEqual([])
})

test('a typed connection that never opens an entry is tried again a minute later (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, {}, { connect: ['silent', 'opens'] })
  await looks(w)
  expect(w.terminal.typed.length).toBe(1)
  await oneLook(w)
  expect(w.terminal.typed.length).toBe(1)
  await w.clock.advance(2 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed.length).toBe(2)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-2')
})

type Hook = { event: string; matcher: Record<string, unknown>; run: (e: object) => Promise<unknown> }
const hooksOf = (): Hook[] => {
  const hooks: Hook[] = []
  const on = (event: string, ...rest: unknown[]) => {
    const handler = rest.at(-1) as ($: object, e: object, next: (e: object) => Promise<object>) => Promise<unknown>
    hooks.push({ event, matcher: (rest.length > 1 ? rest[0] : {}) as Record<string, unknown>, run: e => handler({}, e, async () => ({})) })
    return { catch: () => undefined }
  }
  register(on as never, {} as never)
  return hooks
}
const hookOf = (event: string, component?: string) => {
  const found = hooksOf().filter(h => h.event === event && (!component || h.matcher.component === component))
  expect(found.length).toBe(1)
  return found[0] as Hook
}
const typesAtThePrompt = () => hookOf('prompt.edit').run({ text: '', cursor: 0, start: 0, end: 0, inputText: '', origin: TYPED })
const drawsTheHint = (surface = 'terminal') => hookOf('ui.render', 'PromptHint').run({ surface, props: { isDraft: false, isWorking: true, hint: '' } })

for (const [what, action] of [
  ['the history search', 'history:search'],
  ['the transcript view', 'app:toggleTranscript'],
  ['the external editor', 'chat:externalEditor'],
] as const) {
  test(`the key that opens ${what} is known to take the keyboard until the prompt has it again (#6015)`, async () => {
    const key = hookOf('ui.key')
    expect(key.matcher.component).toBe('Prompt')
    expect(key.matcher.action).toContain(action)
    for (const leaves of [() => drawsTheHint(), typesAtThePrompt]) {
      expect(keysGoElsewhere()).toBe('')
      await key.run({ component: 'Prompt', action })
      expect(keysGoElsewhere()).toContain('search')
      await drawsTheHint('mobile')
      expect(keysGoElsewhere()).toContain('search')
      await leaves()
    }
    expect(keysGoElsewhere()).toBe('')
  })
}

for (const [component, requestId] of [['Pane', 'question'], ['AbovePrompt', 'above-prompt']] as const) {
  test(`a ${component} of any mod that is given the keyboard is known to have it until Dan types at the prompt (#6015)`, async () => {
    const focus = hookOf('ui.focus')
    expect(focus.matcher).toEqual({ plugin: '*' })
    await focus.run({ component, requestId })
    expect(keysGoElsewhere()).toContain('pane')
    await drawsTheHint()
    expect(keysGoElsewhere()).toContain('pane')
    await typesAtThePrompt()
    expect(keysGoElsewhere()).toBe('')
  })
}

const untilStopped = async (w: World) => {
  await w.clock.advance(5 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual([])
}
for (const [what, takes] of [
  ['opened with the keyboard', $ => opensPane($)],
  ['drawn with the keyboard', $ => drawsPane($, true)],
] as [string, ($: T) => Promise<unknown>][]) {
  for (const [how, leaves] of [
    ['it closes', $ => closesPane($)],
    ['it is drawn without the keyboard', $ => drawsPane($, false)],
    ['Dan types at the prompt', ($, w) => edits($, w, '')],
  ] as [string, ($: T, w: World) => Promise<unknown>][]) {
    test(`nothing is typed while a pane is ${what}, and it is once ${how} (#6015)`, withPane, async ($, on) => {
      const w = await isBusy($, on)
      await takes($)
      await drawsPane($, false, 'mobile')
      await untilStopped(w)
      await leaves($, w)
      await untilTyped(w)
      expect(w.terminal.typed).toEqual(['empty'])
    })
  }
}

for (const [what, draw, isKept] of [
  ['a pane with the keyboard', $ => drawsPane($, true), known => known.keyHolders.includes('question')],
  ['the prompt in shell mode', $ => drawsHint($, { isShellMode: true }), known => known.isShellMode],
] as [string, ($: T) => Promise<unknown>, (known: Known) => boolean][]) {
  test(`what drawing ${what} tells is kept for a copy loaded later, though nothing can be written while it is drawn (#6138)`, withKit, async ($, on) => {
    let isDrawing = false
    let kept: Known | undefined
    on('state.set', async ($, e, next) => {
      if (isDrawing) return { deny: 'refused while a ui.render hook draws' } as never
      if (e.key === 'known') kept = e.value as Known
      return next(e)
    })
    const w = await isBusy($, on)
    isDrawing = true
    await draw($)
    isDrawing = false
    await w.clock.advance(1)
    await w.clock.settle()
    expect(!!kept && isKept(kept)).toBe(true)
  })
}

test('a pane that takes the keyboard after the last look stops the typing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  let taking: Promise<unknown> | undefined
  w.terminal.atStep.again = () => (taking ??= drawsPane($, true))
  await looks(w)
  await taking
  expect(!!taking).toBe(true)
  expect(w.terminal.typed).toEqual([])
})

for (const [what, open] of [
  ['without asking for the keyboard', $ => opensPane($, 'plainly')],
  ['but not placed', ($, w) => {
    w.terminal.isUnplaced = true
    return opensPane($)
  }],
] as [string, ($: T, w: World) => Promise<unknown>][]) {
  test(`a pane opened ${what} stops nothing (#6015)`, withPane, async ($, on) => {
    const w = await isBusy($, on)
    await open($, w)
    expect(w.terminal.panes).toBe(1)
    await looks(w)
    expect(w.terminal.typed).toEqual(['empty'])
  })
}

test('a pane that would take the keyboard opens once the command has run (#6015)', withPane, async ($, on) => {
  const w = await isBusy($, on)
  const typing = w.terminal.onType
  let before = -1
  let opening: Promise<unknown> | undefined
  w.terminal.onType = async how => {
    opening = opensPane($)
    await w.clock.settle()
    before = w.terminal.panes
    await typing(how)
  }
  await untilTyped(w)
  await opening
  expect(before).toBe(0)
  expect(w.terminal.panes).toBe(1)
})

const recalls = ($: T, w: World, more: () => Promise<unknown> = async () => undefined) => {
  w.terminal.onType = async () => {
    await fills($, w, 'history', 'an old message')
    await more()
  }
}
const afterTyping = async (w: World) => {
  await looks(w)
  await w.clock.advance(15 * SECOND)
  await w.clock.settle()
}
for (const [what, box, isImageLost] of [
  ['an empty box', { text: '', cursor: 0 }, false],
  ['a half typed message', { text: 'half typed', cursor: 4 }, false],
  ['a half typed message with an image', { text: 'see [Image #1] here', cursor: 3 }, true],
] as const) {
  test(`an old message the typing brought up over ${what} is taken out again, and that is said (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on, { box: { ...box } })
    recalls($, w)
    await afterTyping(w)
    expect(w.terminal.box).toEqual({ ...box })
    expect(w.logs.length).toBe(1)
    expect(w.logs[0]).toContain('history search')
    expect(w.logs[0]?.includes('image')).toBe(isImageLost)
  })
}

test('an old message Dan has changed since is left to him, with the words it replaced (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 4 } })
  recalls($, w, async () => void (w.terminal.box = { text: 'an old message, changed', cursor: 23 }))
  await afterTyping(w)
  expect(w.terminal.box.text).toBe('an old message, changed')
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('half typed')
})

test('an old message Dan brings up himself while nothing is typed is left alone (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await fills($, w, 'history', 'an old message')
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.terminal.box.text).toBe('an old message')
  expect(w.logs).toEqual([])
})

const leavesTheGap = async ($: T, on: On, inTheGap: ($: T, w: World) => Promise<unknown>) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  const typing = w.terminal.onType
  w.terminal.onType = async how => {
    w.terminal.onType = typing
    await inTheGap($, w)
    if (w.terminal.box.text) await typing(how)
    else {
      await edits($, w, RECONNECT)
      await runs($, 'remote-control')
    }
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft'])
  expect(w.logs).toEqual([])
  drops(w)
  w.terminal.box = { text: 'message B', cursor: 9 }
  await w.clock.advance(10 * MIN)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft', 'draft'])
}
test('a half typed message Dan sent in the gap is not said to be missing (#6015)', withKit, async ($, on) => {
  await leavesTheGap($, on, async ($, w) => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    await send($, 'half typed')
  })
})

test('a slash command Dan ran in the gap is not said to be missing (#6015)', withKit, async ($, on) => {
  await leavesTheGap($, on, async ($, w) => {
    w.terminal.box = { text: '', cursor: 0 }
    await changes($, 'clear')
    void runs($, 'model')
    await w.clock.settle()
  })
})

test('a half typed message Dan edited in the middle in the gap is not said to be missing (#6015)', withKit, async ($, on) => {
  await leavesTheGap($, on, async ($, w) => {
    await edits($, w, 'er', { cursor: 4, start: 4, end: 4 })
    w.terminal.box = { text: 'halfer typed', cursor: 6 }
  })
})

test('a half typed message that came back and was then changed is not said to be missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  const typing = w.terminal.onType
  w.terminal.onType = async how => {
    await typing(how)
    w.terminal.box = { text: 'something else', cursor: 14 }
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.logs).toEqual([])
})

test('a half typed message seen back only as Dan types on in it is not said to be missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  w.terminal.onType = async () => {
    w.terminal.box = { text: '', cursor: 0 }
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await runs($, 'remote-control')
    w.terminal.box = { text: 'half typed', cursor: 10 }
    await edits($, w, '!')
    w.terminal.box = { text: 'something else', cursor: 14 }
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.terminal.typed).toEqual(['draft'])
  expect(w.logs).toEqual([])
})

test('a half typed message only seen before it was set aside is still said to be missing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  w.terminal.onType = async () => {
    await fills($, w, 'completion', 'half typed')
    w.terminal.box = { text: '', cursor: 0 }
    await edits($, w, RECONNECT)
    w.terminal.box = { text: '', cursor: 0 }
    await runs($, 'remote-control')
  }
  await looks(w)
  await w.clock.advance(5 * SECOND)
  await w.clock.settle()
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain('Ctrl+S')
})

test('an old message brought up once the letters have reached the box is left alone (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  w.terminal.onType = async () => {
    await edits($, w, RECONNECT)
    await fills($, w, 'history', 'an old message')
  }
  await afterTyping(w)
  expect(w.terminal.box.text).toBe('an old message')
  expect(w.logs).toEqual([])
})

test('words typed on just before a search takes the letters come back whole (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on, { box: { text: 'half typed', cursor: 10 } })
  w.terminal.onType = async () => {
    await edits($, w, ' and more')
    await fills($, w, 'history', 'an old message')
  }
  await afterTyping(w)
  expect(w.terminal.box.text).toBe('half typed and more')
  expect(w.logs.length).toBe(1)
})

test('an image is lost only when the box no longer holds its mark (#6015)', () => {
  expect(losesImage('see [Image #1]', '')).toBe(true)
  expect(losesImage('see [Image #1]', 'see [Image #2]')).toBe(true)
  expect(losesImage('see [Image #1]', 'now [Image #1]')).toBe(false)
  expect(losesImage('no image', '')).toBe(false)
})

test('an old message Dan brings up once the command has run is left alone (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const typing = w.terminal.onType
  w.terminal.onType = async how => {
    await typing(how)
    await fills($, w, 'history', 'an old message')
  }
  await afterTyping(w)
  expect(w.terminal.box.text).toBe('an old message')
  expect(w.logs).toEqual([])
})

for (const [what, happens] of [
  ['connects itself', ($, w) => opens(w, 'e2')],
  ['is disconnected by hand', $ => says($, DISCONNECTED)],
  ['ends its turn', $ => turnEnds($)],
] as [string, ($: T, w: World) => unknown][]) {
  test(`a session that ${what} after the last look is not typed into (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    let happened: unknown
    w.terminal.atStep.again = () => void (happened ??= happens($, w))
    for (let s = 0; s < 60 && happened === undefined && !w.terminal.typed.length && (w.live as LiveRecord).bridgeSessionId !== 'e2'; s++) await w.clock.advance(SECOND)
    await happened
    await w.clock.settle()
    expect(w.terminal.typed).toEqual([])
  })
}

test('nothing is typed in a turn that was already running when this mod loaded, where no copy of it heard the turn start (#6015)', withKit, async ($, on) => {
  let isOldTurn = false
  on('state.get', async ($, e, next) => {
    const r = (await next(e)) as { value: object }
    return isOldTurn && e.key === 'runningTurn' ? ({ ...r, value: { ...r.value, value: 'an-old-turn' } } as never) : (r as never)
  })
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal: {} })
  takesTyping($, w)
  await named($, w)
  await looks(w)
  isOldTurn = true
  switchesAway(w)
  await untilStopped(w)
  expect(w.terminal.finds > 0).toBe(true)
  await turnStarts($)
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
})

for (const [what, command, isImageLost] of [
  ['with its image gone', '/model see [Image #1]', true],
  ['with nothing gone', '/model haiku', false],
] as const) {
  test(`words put back in an emptied box are said to have lost their image only when they had one, here ${what} (#6015)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    w.terminal.onType = async () => {
      w.terminal.box = { text: command, cursor: command.length }
      await edits($, w, RECONNECT)
      w.terminal.box = { text: '', cursor: 0 }
      await runs($, 'model', `${command.slice(7)}${RECONNECT}`)
    }
    await afterTyping(w)
    expect(w.terminal.box.text).toBe(command)
    expect(w.logs.length).toBe(isImageLost ? 1 : 0)
    if (isImageLost) expect(w.logs[0]).toContain('image')
  })
}

test('words put back where their image still is say nothing (#6015)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  w.terminal.onType = async () => {
    const damaged = `see [Image #1]${RECONNECT}`
    w.terminal.box = { text: 'see [Image #1]', cursor: 14 }
    await edits($, w, RECONNECT)
    await ($ as unknown as InTurn).prompt.submit({ text: damaged, origin: TYPED, wait: false } as never)
    w.terminal.box = { text: damaged, cursor: damaged.length }
  }
  await afterTyping(w)
  expect(w.terminal.box.text).toBe('see [Image #1]')
  expect(w.logs).toEqual([])
})

const queues = (on: On, wait: { asked: number; idle: Promise<void>; isConnected: () => boolean }) => {
  on('command.run', { command: 'remote-control' }, async ($, e, next) => {
    if (e.origin.kind === 'plugin') {
      wait.asked += 1
      await wait.idle
      if (wait.isConnected()) return { text: '' }
    }
    return next(e)
  })
}
const reloads = ($: T) => $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)

for (const [what, before, live, given, ran] of [
  ['a session that was never connected', {}, {}, '', 'First name'],
  ['a session that lost its connection', { bridgeSessionId: 'e1' }, { bridgeSessionId: undefined }, '', 'First name'],
  ['a connected session, where it opens the menu', {}, { bridgeSessionId: 'e1' }, '', ''],
  ['a session, with a name given', {}, {}, 'Another name', 'Another name'],
] as const) {
  test(`/remote-control typed in ${what} runs with ${ran ? `"${ran}"` : 'nothing after it'} (#6143)`, withKit, async ($, on) => {
    const w = world(on, { live: before, replies: ['First name'] })
    await named($, w)
    await looks(w)
    w.live = { ...(w.live as LiveRecord), ...live }
    await runs($, 'remote-control', given)
    expect(w.connects).toEqual([ran])
    expect(w.logs).toEqual([])
  })
}

test('/remote-control typed in a session with no name yet runs as typed (#6143)', withKit, async ($, on) => {
  const w = world(on, { live: {}, replies: ['First name'] })
  await start($, w)
  await looks(w)
  await runs($, 'remote-control')
  expect(w.connects).toEqual([''])
})

test('/remote-control typed where the session record cannot be read runs as typed (#6143)', withKit, async ($, on) => {
  const w = world(on, { live: {}, replies: ['First name'] })
  await named($, w)
  await looks(w)
  w.live = 'junk'
  await runs($, 'remote-control')
  expect(w.connects).toEqual([''])
})

test('/remote-control typed where the state store fails still runs (#6143)', withKit, async ($, on) => {
  const broken = { is: false }
  on('state.get', async ($, e, next) => (broken.is ? ({ deny: 'state store unavailable' } as never) : next(e)))
  const w = world(on, { live: {}, replies: ['First name'] })
  await named($, w)
  await looks(w)
  broken.is = true
  await runs($, 'remote-control')
  expect(w.connects).toEqual([''])
})

const asksByName = async ($: T, on: On, more: Opts = {}) => {
  const idle = gate()
  const wait = { asked: 0, idle: idle.wait, isConnected: () => false }
  queues(on, wait)
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal: {}, ...more })
  wait.isConnected = () => !!(w.live as LiveRecord).bridgeSessionId
  takesTyping($, w)
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (wait.asked < 1) await oneLook(w)
  await turnStarts($)
  return { w, idle, wait }
}

test('a turn that starts while a request by name waits does not stop the typing, and the request does not run a second time (#6138)', withKit, async ($, on) => {
  const { w, idle, wait } = await asksByName($, on)
  await looks(w)
  expect(w.terminal.typed).toEqual(['empty'])
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  await turnEnds($)
  idle.open()
  await settles(w, 20 * MIN)
  expect(wait.asked).toBe(1)
  expect(w.connects).toEqual(['First name'])
  expect(w.menus).toBe(0)
  expect(w.terminal.typed.length).toBe(1)
  expect(args(w)).toEqual(['First name', 'First  name'])
  expect(w.logs).toEqual([])
})

test('a session disconnected by hand while its request by name waits behind the turn is noted where mod-kit reads it, and is not asked for again (#6138)', withKit, async ($, on) => {
  let noted: { sessionId?: string; offByHandAt?: number | null } = {}
  on('state.set', ($, e, next) => {
    if (e.plugin === 'auto-session-name' && e.key === 'record') noted = e.value as typeof noted
    return next(e)
  })
  const { w, wait } = await asksByName($, on)
  await looks(w)
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
  await disconnects($, w)
  expect({ sessionId: noted.sessionId, isOff: !!noted.offByHandAt }).toEqual({ sessionId: 's1', isOff: true })
  await turnEnds($)
  await settles(w, 20 * MIN)
  expect(wait.asked).toBe(1)
  expect(w.connects).toEqual(['First name'])
  expect(reasons(w).at(-1)?.why).toBe('it was disconnected by hand')
})

const tries = (w: World) => ((w.store['held:s1'] ?? []) as { why: string }[]).map(r => r.why).filter(why => /^(asked|typed)/.test(why))

for (const [what, happens] of [
  ['is seen connected before the turn ends', async ($, w) => (await looks(w), await turnEnds($))],
  ['is seen connected only after the turn ended and the request was canceled', async ($, w) => (await untilTyped(w), await turnEnds($))],
] as [string, ($: T, w: World) => Promise<unknown>][]) {
  test(`a session typed into while a request by name waits, which ${what}, counts one typed try and none by name (#6138)`, withKit, async ($, on) => {
    const { w, idle } = await asksByName($, on)
    await happens($, w)
    idle.open()
    await looks(w)
    expect(args(w)).toEqual(['First name', 'First  name'])
    drops(w)
    await turnStarts($, 't2')
    await settles(w, 3 * MIN)
    expect(w.terminal.typed.length).toBe(2)
    const sofar = ['asked by name (try 1)', 'typed /remote-control (try 1)', 'typed /remote-control (try 2)']
    expect(tries(w)).toEqual(sofar)
    drops(w)
    await turnEnds($)
    await settles(w, 2 * LOOK)
    expect(tries(w)).toEqual([...sofar, 'asked by name (try 1)'])
  })
}

test('a request by name canceled because the typing connected the session is no failed try when that connection is lost (#6138)', withKit, async ($, on) => {
  const { w, idle } = await asksByName($, on)
  await untilTyped(w)
  await turnEnds($)
  idle.open()
  await looks(w)
  drops(w)
  await settles(w, 2 * MIN)
  expect(tries(w)).toEqual(['asked by name (try 1)', 'typed /remote-control (try 1)', 'asked by name (try 1)'])
})

test('a message sent right after the typing, before the entry was seen, carries the name again though a request by name waits (#6138)', withKit, async ($, on) => {
  const { w } = await asksByName($, on)
  await untilTyped(w)
  expect((await prompt($, { session_title: 'First name' })).sessionTitle).toBe('First  name')
})

for (const connect of ['opens', 'slow'] as const) {
  test(`a request by name that ${connect === 'slow' ? 'is still opening' : 'opened'} the entry after a typed try failed is what connected it (#6138)`, withKit, async ($, on) => {
    const w = await isBusy($, on, { app: 'vscode' }, { connect })
    await looks(w)
    await turnEnds($)
    await looks(w)
    w.connected()
    await looks(w)
    expect(w.connects).toEqual(['First name'])
    expect(args(w)).toEqual(['First name'])
    drops(w)
    await settles(w, 2 * MIN)
    w.connected()
    await looks(w)
    expect(args(w)).toEqual(['First name'])
    expect(tries(w)).toEqual(['asked by name (try 1)', 'asked by name (try 2)'])
  })
}

test('a request by name that waited behind a turn nothing could be typed in connects the session once it ends (#6138)', withKit, async ($, on) => {
  const { w, idle, wait } = await asksByName($, on, { terminal: { app: 'vscode' } })
  await looks(w)
  expect(w.connects).toEqual([])
  await turnEnds($)
  idle.open()
  await settles(w, 20 * MIN)
  expect(wait.asked).toBe(1)
  expect(w.connects).toEqual(['First name'])
})

test('a request by name asked a moment before the turn began is given time to connect before anything is typed (#6138)', withKit, async ($, on) => {
  const { w } = await asksByName($, on)
  await reloads($)
  await w.clock.settle()
  await settles(w, 5 * SECOND)
  expect(w.terminal.typed).toEqual([])
  await looks(w)
  expect(w.terminal.typed).toEqual(['empty'])
})

test('a mod loaded again during a turn still types in that turn (#6138)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  await reloads($)
  await looks(w)
  expect(w.terminal.typed).toEqual(['empty'])
  expect((w.live as LiveRecord).bridgeSessionId).toBe('named-1')
})

for (const [what, tool] of [
  ['a question', 'AskUserQuestion'],
  ['a connected tool', 'mcp__lab__ping'],
] as const) {
  test(`after a reload nothing is typed while ${what} asked before it is under way, and it is once that ends (#6138)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    const isDone = gate()
    const call = holds($, w, tool, 'u1', Promise.resolve(), isDone.wait)
    await w.clock.settle()
    await reloads($)
    await untilStopped(w)
    isDone.open()
    await call
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['empty'])
  })
}

test('after a reload nothing is typed while a call asked before it waits for a permission decision, and it is once the call runs (#6138)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isAllowed = gate()
  const isDone = gate()
  const call = holds($, w, 'Bash', 'u1', isAllowed.wait, isDone.wait)
  await w.clock.settle()
  await reloads($)
  await untilStopped(w)
  isAllowed.open()
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
  isDone.open()
  await call
})

for (const [what, ends] of [
  ['ends its turn', $ => turnEnds($, 'a1')],
  ['starts its next turn', $ => $.turn.start({ text: 'Go on', turnId: 'a1-2', agentId: 'a1' } as never)],
  ['is listed as completed', async ($, w) => void (w.agents = [{ id: 'a1', status: 'completed' }])],
] as [string, ($: T, w: World) => Promise<unknown>][]) {
  test(`after a reload that lost the end of a subagent's call, nothing is typed while its agent waits, and it is once the agent ${what} (#6138)`, withKit, async ($, on) => {
    const w = await isBusy($, on)
    const never = gate()
    w.agents = [{ id: 'a1', status: 'running' }]
    const call = holds($, w, 'Bash', 'u1', never.wait, never.wait, 'a1')
    await w.clock.settle()
    await reloads($)
    await untilStopped(w)
    await ends($, w)
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['empty'])
    never.open()
    await call
  })
}

for (const [what, takes, leaves] of [
  ['a pane that took the keyboard before it has it', $ => opensPane($), $ => closesPane($)],
] as [string, ($: T) => Promise<unknown>, ($: T, w: World) => Promise<unknown>][]) {
  test(`after a reload nothing is typed while ${what} (#6138)`, withPane, async ($, on) => {
    const w = await isBusy($, on)
    await takes($)
    await reloads($)
    await untilStopped(w)
    await leaves($, w)
    await untilTyped(w)
    expect(w.terminal.typed).toEqual(['empty'])
  })
}

test('after a reload nothing is typed when what was running cannot be read (#6138)', withKit, async ($, on) => {
  const broken = { is: false }
  on('state.get', async ($, e, next) => (broken.is && (e as { key?: string }).key === 'known' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  const w = await isBusy($, on)
  broken.is = true
  await reloads($)
  await untilStopped(w)
  expect(w.debug.join('\n')).toContain('what is running could not be read')
})

for (const seconds of [5, 20, 40, 65, 95, 110, 170, 250]) {
  test(`a connection by name lost ${seconds}s after it opened, just before a long turn, is back within the first wait (#6138)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal: {} })
    takesTyping($, w)
    await named($, w)
    await looks(w)
    switchesAway(w)
    while (w.connects.length < 1) await oneLook(w)
    await settles(w, seconds * SECOND)
    drops(w)
    await settles(w, 6 * SECOND)
    if (w.connects.length === 1) await turnStarts($)
    await settles(w, 20 * SECOND)
    await reloads($)
    await settles(w, Math.max(0, 60 - seconds) * SECOND + 3 * LOOK)
    expect((w.live as LiveRecord).bridgeSessionId).toBe('named-2')
  })
}

type HeldBack = { at: number; turn: string | null; why: string }
const reasons = (w: World, id = 's1') => (w.store[`held:${id}`] ?? []) as HeldBack[]

test('each reason a reconnect is held back is recorded once, with its time and the turn, and nothing is said (#6025)', withKit, async ($, on) => {
  const w = await isBusy($, on)
  const isDone = gate()
  const call = holds($, w, 'AskUserQuestion', 'u1', Promise.resolve(), isDone.wait)
  await settles(w, 2 * MIN)
  await reloads($)
  await settles(w, 2 * MIN)
  isDone.open()
  await call
  await settles(w, 2 * MIN)
  expect(reasons(w).map(r => r.why)).toEqual([
    'the connection was lost a moment ago',
    'a call may still ask a question',
    'typed /remote-control (try 1)',
    'connected',
  ])
  expect(reasons(w).map(r => r.turn)).toEqual(['t', 't', 't', 't'])
  const times = reasons(w).map(r => r.at)
  expect(times).toEqual([...times].sort((a, b) => a - b))
  expect((times[0] as number) >= w.dropped && (times[2] as number) - (times[1] as number) >= 3 * MIN).toBe(true)
  expect(w.logs).toEqual([])
})

for (const [why, happens] of [
  ['it was disconnected by hand', ($, w) => disconnects($, w)],
  ['a dialog is open', async ($, w) => void (drops(w), (w.live = { ...(w.live as LiveRecord), status: 'waiting' }))],
  ['its session record could not be read', async ($, w) => void (w.live = 'junk')],
  ['the account signed in could not be read', async ($, w) => void (drops(w), (w.isAccountUnreadable = true))],
] as [string, ($: T, w: World) => Promise<void>][]) {
  test(`a session held back because ${why} has that recorded, with no turn running (#6025)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
    await named($, w)
    await looks(w)
    await happens($, w)
    await looks(w)
    await looks(w)
    expect(reasons(w).at(-1)?.why).toBe(why)
    expect(reasons(w).at(-1)?.turn).toBe(null)
    expect(w.connects).toEqual([])
  })
}

test('a request by name behind a turn is no failed try however long nothing can be typed in that turn (#6138)', withKit, async ($, on) => {
  const { w } = await asksByName($, on)
  const isDone = gate()
  const call = holds($, w, 'AskUserQuestion', 'u1', Promise.resolve(), isDone.wait)
  await settles(w, 10 * MIN)
  expect(w.terminal.typed).toEqual([])
  expect(tries(w)).toEqual(['asked by name (try 1)'])
  isDone.open()
  await call
  await untilTyped(w)
  expect(w.terminal.typed).toEqual(['empty'])
  expect(tries(w)).toEqual(['asked by name (try 1)', 'typed /remote-control (try 1)'])
  expect(reasons(w).some(r => /failed/.test(r.why))).toBe(false)
})

test('a request by name that still opens nothing once its turn is over fails three minutes after that turn ended (#6138)', withKit, async ($, on) => {
  const { w } = await asksByName($, on, { terminal: { app: 'vscode' } })
  const hasFailed = () => reasons(w).some(r => r.why.startsWith('try 1 by name failed'))
  await settles(w, 10 * MIN)
  await turnEnds($)
  await settles(w, 2 * MIN)
  expect(hasFailed()).toBe(false)
  await settles(w, 2 * MIN)
  expect(hasFailed()).toBe(true)
})

test('a request by name behind a turn is no failed try while whether that turn runs cannot be read (#6138)', withKit, async ($, on) => {
  const turnRecord = failsToRead(on)
  const { w } = await asksByName($, on)
  await reloads($)
  turnRecord.isUnreadable = true
  await settles(w, 10 * MIN)
  expect(w.terminal.typed).toEqual([])
  expect(reasons(w).some(r => /by name failed/.test(r.why))).toBe(false)
})

test('a copy loaded just after a long turn gives the request that waited behind it three minutes of its own (#6138)', withKit, async ($, on) => {
  const { w } = await asksByName($, on, { terminal: { app: 'vscode' } })
  const hasFailed = () => reasons(w).some(r => r.why.startsWith('try 1 by name failed'))
  await settles(w, 10 * MIN)
  await turnEnds($)
  await reloads($)
  await settles(w, 2 * MIN)
  expect(hasFailed()).toBe(false)
  await settles(w, 2 * MIN)
  expect(hasFailed()).toBe(true)
})

for (const [what, terminal] of [
  ['nothing could be typed in', { app: 'vscode' }],
  ['whose Terminal tab could not be looked for', { isConfigUnread: true }],
] as [string, Partial<Terminal>][]) {
  test(`a request by name that opens the entry before it answers is what connected a session ${what} (#6138)`, withKit, async ($, on) => {
    const { w, idle } = await asksByName($, on, { terminal, connect: 'slow' })
    await looks(w)
    await turnEnds($)
    idle.open()
    await looks(w)
    w.connected()
    await looks(w)
    expect(w.connects).toEqual(['First name'])
    expect(args(w)).toEqual(['First name'])
    drops(w)
    await settles(w, 2 * MIN)
    w.connected()
    await looks(w)
    expect(args(w)).toEqual(['First name'])
    expect(tries(w)).toEqual(['asked by name (try 1)', 'asked by name (try 2)'])
  })
}

for (const [what, terminal] of [
  ['could type nothing', { app: 'vscode' }],
  ['may have typed', { fails: { type: 'late' } }],
] as [string, Partial<Terminal>][]) {
  test(`a request by name that opens its entry only after it counted as failed keeps its count, though an earlier try ${what} (#6138)`, withKit, async ($, on) => {
    const w = await isBusy($, on, terminal, { connect: ['silent', 'opens'] })
    w.terminal.onType = async () => {}
    await looks(w)
    await turnEnds($)
    while (!w.debug.join('\n').includes('try 1 to connect by name failed')) await oneLook(w)
    opens(w, 'e2')
    await looks(w)
    drops(w)
    await settles(w, 2 * MIN)
    expect(tries(w).filter(why => why.startsWith('asked'))).toEqual(['asked by name (try 1)', 'asked by name (try 2)'])
  })
}

test('a request by name that opens nothing with no turn running fails after three minutes (#6138)', withKit, async ($, on) => {
  const stuck = gate()
  const wait = { asked: 0, idle: stuck.wait, isConnected: () => false }
  queues(on, wait)
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'] })
  const hasFailed = () => reasons(w).some(r => r.why.startsWith('try 1 by name failed'))
  await named($, w)
  await looks(w)
  switchesAway(w)
  while (wait.asked < 1) await oneLook(w)
  await settles(w, 2 * MIN)
  expect(hasFailed()).toBe(false)
  await settles(w, 2 * MIN)
  expect(hasFailed()).toBe(true)
})

test('a typed connection that opened late and was soon lost is held back for that loss, not for why the typing failed (#6025)', withKit, async ($, on) => {
  const w = await isBusy($, on, { fails: { type: 'late' } })
  w.terminal.onType = async () => {}
  await looks(w)
  expect(reasons(w).at(-1)?.why).toContain('AppleEvent timed out')
  opens(w, 'e2')
  await oneLook(w)
  drops(w)
  await settles(w, 2 * LOOK)
  expect(reasons(w).at(-1)?.why).toContain('the connection was lost soon after it opened')
})

for (const [what, look] of [
  ['is still looking for the tab', async () => {}],
  ['was given up before it typed', async w => {
    for (let i = 0; i < 60 && !reasons(w).at(-1)?.why.startsWith('try 1 by typing failed'); i += 1) await oneLook(w)
    expect(reasons(w).at(-1)?.why).toContain('try 1 by typing failed (no connection opened)')
  }],
] as [string, (w: World) => Promise<void>][]) {
  test(`a request by name that opens its entry while a typing try ${what} keeps its count (#6138)`, withKit, async ($, on) => {
    const { w, idle } = await asksByName($, on)
    const stuck = gate()
    let isLooking = false
    w.terminal.atStep.find = () => {
      isLooking = true
      return stuck.wait
    }
    for (let i = 0; i < 20 && !isLooking; i += 1) await oneLook(w)
    expect(isLooking).toBe(true)
    await look(w)
    opens(w, 'e2')
    await oneLook(w)
    w.terminal.atStep = {}
    stuck.open()
    await turnEnds($)
    idle.open()
    await settles(w, 30 * SECOND)
    expect(w.terminal.typed).toEqual([])
    drops(w)
    await settles(w, 2 * MIN)
    expect(tries(w).filter(why => why.startsWith('asked'))).toEqual(['asked by name (try 1)', 'asked by name (try 2)'])
  })
}

test('a connection made by hand after a try that typed nothing is not read as typed, so a slow one by name after it is not credited to the typing (#6138)', withKit, async ($, on) => {
  const w = await isBusy($, on, { app: 'vscode' }, { connect: ['slow'] })
  for (let i = 0; i < 20 && !reasons(w).at(-1)?.why.startsWith('try 1 by typing failed'); i += 1) await oneLook(w)
  expect(reasons(w).at(-1)?.why).toContain('try 1 by typing failed')
  const lostTyping = () => w.debug.filter(l => l.includes('by typing') && l.includes('lost soon after it opened')).length
  opens(w, 'by-hand')
  await oneLook(w)
  drops(w)
  await turnEnds($)
  for (let i = 0; i < 20 && w.connects.length < 1; i += 1) await oneLook(w)
  expect(w.connects).toEqual(['First name'])
  await oneLook(w)
  const before = lostTyping()
  drops(w)
  await settles(w, MIN)
  expect(w.terminal.typed).toEqual([])
  expect(lostTyping()).toBe(before)
})

for (const [what, blocks, why] of [
  ['typed nothing', w => void (w.terminal.hasDialog = true), 'a dialog is open'],
  ['failed before it typed', w => void (w.terminal.app = 'vscode'), 'try 2 by typing failed'],
] as [string, (w: World) => void, string][]) {
  test(`a try that ${what} leaves what an earlier one may have typed on record, so its late connection is still credited to the typing (#6138)`, withKit, async ($, on) => {
    const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], terminal: { fails: { type: 'late' } }, connect: ['late'] })
    const untilHeld = async (start: string) => {
      for (let i = 0; i < 60 && !reasons(w).at(-1)?.why.startsWith(start); i += 1) await oneLook(w)
      expect(reasons(w).at(-1)?.why).toContain(start)
    }
    takesTyping($, w)
    w.terminal.onType = async () => {}
    await named($, w)
    await looks(w)
    switchesAway(w)
    while (w.connects.length < 1) await oneLook(w)
    await turnStarts($)
    await untilHeld('try 1 by typing failed')
    blocks(w)
    await untilHeld(why)
    opens(w, 'e2')
    await oneLook(w)
    drops(w)
    await settles(w, 2 * LOOK)
    expect(reasons(w).at(-1)?.why).toContain('by typing failed (the connection was lost soon after it opened)')
  })
}

test('a store that never answers a reason does not hold up the reconnect (#6025)', withKit, async ($, on) => {
  const stuck = gate()
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], reasonsWait: stuck.wait })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await settles(w, 2 * MIN)
  expect(w.connects).toEqual(['First name'])
  stuck.open()
  await settles(w, MIN)
  expect(reasons(w).map(r => r.why)).toContain('asked by name (try 1)')
})

test('tries by name that fail are recorded with the wait after each, up to the last (#6025)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], connect: 'refused' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await settles(w, 30 * MIN)
  expect(reasons(w).map(r => r.why)).toEqual([
    'the connection was lost a moment ago',
    'asked by name (try 1)',
    'try 1 by name failed, and it waits to try again',
    'asked by name (try 2)',
    'try 2 by name failed, and it waits to try again',
    'asked by name (try 3)',
    'try 3 by name failed, and it was the last',
  ])
})

test('the reasons kept are the newest 30 of a session and those of the 100 sessions with the newest reasons, whatever order the store lists them in (#6025)', withKit, async ($, on) => {
  const old = Array.from({ length: 30 }, (_, i) => ({ at: i, turn: null, why: `old ${i}` }))
  const store: Record<string, unknown> = Object.fromEntries(Array.from({ length: 120 }, (_, i) => [`held:old-${i}`, [...old, { at: 1_000 - i, turn: null, why: 'last' }]]))
  store['held:junk'] = 'not a list'
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], store })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  const kept = Object.keys(w.store).filter(k => k.startsWith('held:'))
  expect(kept.length).toBe(100)
  expect(kept.sort()).toEqual(['held:s1', ...Array.from({ length: 99 }, (_, i) => `held:old-${i}`)].sort())
  w.store['held:s1'] = old
  w.account = WORK
  drops(w)
  await looks(w)
  expect(reasons(w).length).toBe(30)
  expect(reasons(w)[0]?.why).not.toBe('old 0')
})

test('a session resumed after a connected one has its own connection recorded (#6025)', withKit, async ($, on) => {
  const held = [{ at: 0, turn: null, why: 'a dialog is open' }]
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], store: { 'held:s1': held, 'held:s2': held } })
  await named($, w)
  await looks(w)
  expect(reasons(w).map(r => r.why)).toEqual(['a dialog is open', 'connected'])
  w.id = 's2'
  opens(w, 'e1', { name: 'repo-7f', nameSource: 'derived' })
  await send($, 'Something new to work on')
  await looks(w)
  expect(reasons(w, 's2').map(r => r.why)).toEqual(['a dialog is open', 'connected'])
})

test('a reason never holds the name of a home folder (#6025)', () => {
  const home = `${'/Users'}/someone`
  expect(plainWhy(`its record could not be read (${home}/.claude/sessions/1.json)`)).toBe('its record could not be read (~/.claude/sessions/1.json)')
  expect(plainWhy('x'.repeat(500)).length).toBe(200)
})

test('a store that fails stops no reconnect and says nothing (#6025)', withKit, async ($, on) => {
  const w = world(on, { live: { bridgeSessionId: 'e1' }, replies: ['First name'], storeFails: 'held:' })
  await named($, w)
  await looks(w)
  switchesAway(w)
  await looks(w)
  expect(w.debug.join('\n')).toContain('could not record why this session is not connected again')
  expect(w.connects).toEqual(['First name'])
  expect(w.logs).toEqual([])
})
