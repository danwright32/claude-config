import { expect, mock } from 'claude-code/testing'
import { yesNeededIn } from '../hooks/mod-kit/needsdan.ts'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { Mounted as KitMounted } from 'claude-code/testing'
import type { On, Register } from 'claude-code'
import type { ModKitBandRow, ModKitPane } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { DROPPED_AFTER_MS, EARLIER_SESSION } from '../hooks/card.ts'
import { PAGE_MARK } from '../hooks/page.ts'
import { ASKED_PANE, FOLLOW_MS, UNASKED_PANE } from '../hooks/place.ts'
import { PROSE_MARK, REFUSED_MARK } from '../hooks/turn.ts'
import { STEPS_DESCRIPTION, VERDICT_DESCRIPTION, VERDICT_INPUT } from '../hooks/register.tsx'
import type { StepsCard, StepsHeldRecord } from '../types/index.d.ts'

// mod-kit, standing in: a mod cannot import another mod's files, and the kit loads this stand in as
// a module of its own, so it keeps the rows and the pane in its own $.state and draws them in the
// band and the pane, text and buttons keyed as the real one keys them, so a test reads and presses
// what Dan would. It refuses every row and pane while KIT_REFUSE is set. mod-kit's own tests prove
// the real drawing, the same in both (#690).
// A line is its parts, or mod-kit's divider in their place (#1263), drawn here as one rule mark.
type Parts = Record<string, unknown>[]
type Row = { mod: string; id: string; slot: string; frame?: { kind: string; color?: string }; lines: (Parts | { divider: true })[] }
const DIVIDER = '\u2500'
// A row's lines of words, its dividers taken out.
const words = (row: Row | undefined): Parts[] => (row?.lines ?? []).filter((l): l is Parts => Array.isArray(l))
// A line as text: its runs, a button as its id in brackets, a divider as one rule mark.
const textOf = (l: Parts | { divider: true }) => (Array.isArray(l) ? l.map(p => (p.text as string) ?? `[${p.button as string}]`).join('') : DIVIDER)
const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    const bandRef = { plugin: 'mod-kit', key: 'band' } as const
    const paneRef = { plugin: 'mod-kit', key: 'panes' } as const
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const held = async () => ((await built.state.get(bandRef as never)) as { value?: Row[] }).value ?? []
      const heldPanes = async () => ((await built.state.get(paneRef as never)) as { value?: Row[] }).value ?? []
      const modkit = {
        bandRow: async (row: ModKitBandRow) => {
          const refuse = await built.env.get('KIT_REFUSE')
          if (refuse) throw new Error(refuse)
          await built.state.set(bandRef as never, [...(await held()).filter(r => !(r.mod === row.mod && r.id === row.id)), row] as never)
        },
        clearBandRow: async ({ mod, id }: { mod: string; id: string }) => {
          await built.state.set(bandRef as never, (await held()).filter(r => !(r.mod === mod && r.id === id)) as never)
        },
        pane: async (pane: ModKitPane) => {
          const refuse = (await built.env.get("KIT_REFUSE")) || (await built.env.get("KIT_REFUSE_PANE"))
          if (refuse) throw new Error(refuse)
          await built.state.set(paneRef as never, [...(await heldPanes()).filter(r => !(r.mod === pane.mod && r.id === pane.id)), pane] as never)
        },
        clearPane: async ({ mod, id }: { mod: string; id: string }) => {
          await built.state.set(paneRef as never, (await heldPanes()).filter(r => !(r.mod === mod && r.id === id)) as never)
        },
        // The screen (#707): refuses a call carrying SCREEN-REFUSES, as the secret guard refuses a
        // token; mod-kit's own tests prove the real one asks the secret guard.
        screen: async (call: unknown) => (JSON.stringify(call).includes('SCREEN-REFUSES') ? { deny: 'Blocked: this message contains a secret. Refer to it by its name, not its value.' } : null),
        // #939: a press raised by the kit's Button below, and whether a click lands; every Button here is clickable.
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        isDans: async ({ origin }: { origin?: { kind?: string } }) => {
          if (!(await built.env.get('KIT_DANS'))) throw new Error("mod-kit's isDans is not stood in by this test")
          return origin?.kind === 'composer' || origin?.kind === 'bridge'
        },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        // #2132: a hold on manual-steps' reload and its letting go, asked of the world, which keeps
        // them in order beside each prompt sent and can refuse one as mod-kit would.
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
        repo: async () => { throw new Error("mod-kit's repo is not stood in by these tests") },
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        ghRepo: async () => { throw new Error("mod-kit's ghRepo is not stood in by these tests") },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        branch: async () => { throw new Error("mod-kit's branch is not stood in by these tests") },
      }
      return { ...built, modkit }
    })
    // How a test reads the rows and panes it holds: a Bash call of "band" or "panes", answered here as JSON.
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const command = (e as { command?: string }).command
      if (command === 'panes') return { deny: JSON.stringify(((await $.state.get(paneRef as never)) as { value?: Row[] }).value ?? []) }
      if (command !== 'band') return { deny: 'not the band' }
      return { deny: JSON.stringify(((await $.state.get(bandRef as never)) as { value?: Row[] }).value ?? []) }
    })
    // Every mod's panes, as the real one hears them (#3285): the pane is manual steps', not mod-kit's.
    on('ui.render', { component: 'Pane', plugin: '*' } as { component: 'Pane' }, async ($, e, next) => {
      const pane = (((await $.state.get(paneRef as never)) as { value?: Row[] }).value ?? []).find(r => r.id === e.requestId)
      if (!pane) return next(e)
      const { Box, Button, Text } = $.ui.resolve(e)
      return (
        <Box flexDirection="column">
          {pane.lines.map((l, n) =>
            !Array.isArray(l) ? (
              <Text key={String(n)}>{'\u2500'}</Text>
            ) : (
            <Box key={String(n)} flexDirection="row">
              {l.map((p, i) =>
                p.button ? (
                  <Button key={`${pane.mod}:${p.button as string}`} label={p.label as string} onPress={press => void $.modkit.press({ element: press.element, surface: String(press.surface), how: 'click' })} />
                ) : (
                  <Text key={String(i)} bold={p.bold as boolean | undefined}>
                    {p.text as string}
                  </Text>
                ),
              )}
            </Box>
            ),
          )}
        </Box>
      )
    })
    on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
      const shown = ((await $.state.get(bandRef as never)) as { value?: Row[] }).value ?? []
      if (!shown.length) return next(e)
      const { Box, Button, Text } = $.ui.resolve(e)
      return (
        <Box flexDirection="column">
          {shown.flatMap(r =>
            r.lines.map((l, n) =>
              !Array.isArray(l) ? (
                <Text key={`${r.id}${n}`}>{'\u2500'}</Text>
              ) : (
              <Box key={`${r.id}${n}`} flexDirection="row">
                {l.map((p, i) =>
                  p.button ? (
                    <Button key={`${r.mod}:${p.button as string}`} label={p.label as string} onPress={press => void $.modkit.press({ element: press.element, surface: String(press.surface), how: 'click' })} />
                  ) : (
                    <Text key={String(i)}>{p.text as string}</Text>
                  ),
                )}
              </Box>
              ),
            ),
          )}
        </Box>
      )
    })
  },
}
const withKit = { plugins: [modKit] }

// The scope modes mod (#621), standing in: Dan is away while AWAY is set, and a hold is reported
// as a toast the test reads, as the real one keeps it for the held card.
const scopeModes: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const away = async () => (await built.env.get('AWAY')) === '1'
      const modes = {
        isAway: away,
        hold: async ({ label, prompt }: { label: string; prompt: string }) => {
          if ((await built.env.get('AWAY')) === 'broken') throw new Error('the held list could not be read')
          if (!(await away())) return { isHeld: false }
          built.ui.toast(`held: ${label} | ${prompt}`)
          return { isHeld: true }
        },
      }
      return { ...built, scopeModes: modes }
    })
  },
}
const withAway = { plugins: [modKit, scopeModes] }

const TOOL = 'mcp__manual-steps__steps'
const VERDICT = 'mcp__manual-steps__steps_done'
const ROOT = '/repo'

// Claude Code beneath the mod: the session, the plugin's store in memory, panes placed by Claude
// Code's own rule (asked, at any width; unasked, from 144 columns, or 110 for an id once asked,
// which it remembers), the prompt, the clipboard and toasts, each recorded. `wide` is a 160 column
// terminal, else 120, a laptop. `root` is where the session runs, `repoRoot` the repository's root
// (the main checkout's for a worktree), null outside one.
// `placesNoPanes` is a session whose attached surfaces place no panes at all, asked or not.
// `rootGone` is a session whose working folder has been removed under it (#4516).
// `opened` is how /usr/bin/open answers a press of Open: its exit code and what it printed, or an
// Error the engine raises in its place.
// `turn` is what the transcript reader prints for the turn (#1608): its records, or the reason the
// read failed (exit 1 and that on stderr), or 'truncated' for output the engine cut short.
// `columns` is the terminal's width when a test sets one, else 160 for `wide` and 120. A pane stays
// open until closed and, as Claude Code does, is drawn only while the terminal is at its floor, or
// at any width once asked for (#1752); `$.ui.panes()` lists them so, unless `panesFail`.
// `files` is the disk the mod reads a published page from (#1811); a path not in it is missing. The
// Artifact tool beneath publishes any page, and refuses one whose path holds REFUSED.
type World = { opened: { exitCode: number; stderr: string } | Error; rootGone: boolean; wide: boolean; columns?: number; copied: boolean; submitFails: boolean; drops?: string; storeFails: boolean; root: string; repoRoot: string | null; repoFails: boolean; isAsking: boolean; placesNoPanes: boolean; panesFail: boolean; turn: string | { fails: string } | 'truncated'; files: Record<string, string>; held: string[]; holdFails: string; sessionFails: boolean }
const world =(on: On, init: Partial<World> = {}, store: Record<string, unknown> = {}, env: Record<string, string> = {}) => {
  const w: World = { opened: { exitCode: 0, stderr: '' }, rootGone: false, wide: false, copied: true, submitFails: false, storeFails: false, root: ROOT, repoRoot: ROOT, repoFails: false, isAsking: false, placesNoPanes: false, panesFail: false, turn: '', files: {}, held: [], holdFails: '', sessionFails: false, ...init }
  const mem: Record<string, unknown> = { ...store }
  const asked = new Set<string>()
  // Each open pane, and whether it was opened asked, which Claude Code places at any width.
  const open = new Map<string, boolean>()
  const width = () => w.columns ?? (w.wide ? 160 : 120)
  const placedNow = (id: string) => !w.placesNoPanes && open.has(id) && (open.get(id) === true || width() >= (asked.has(id) ? 110 : 144))
  const lists = { count: 0 }
  const opens: { id: string; columns?: number }[] = []
  const opened: string[] = []
  const closed: string[] = []
  const prompts: string[] = []
  const toasts: string[] = []
  const copies: string[] = []
  const runs: { argv: readonly string[]; timeoutMs?: number; cwd?: string }[] = []
  const tools: string[] = []
  const commands: string[] = []
  const logs: string[] = []
  // Read at each call, so a test can change one part way through.
  on('env.get', ($, e) => ({ value: env[e.name] }) as never)
  on('store.get', ($, e) => ({ value: mem[e.key] }) as never)
  on('store.set', ($, e) => {
    if (w.storeFails) throw new Error('the store is over 4 MiB')
    mem[e.key] = JSON.parse(JSON.stringify(e.value))
    // #4593: RACE is another session's record written in the same moment as this session's own.
    if (env.RACE && e.key === 'held:s1') Object.assign(mem, JSON.parse(env.RACE) as Record<string, unknown>)
    return { value: undefined } as never
  })
  on('store.delete', ($, e) => {
    delete mem[e.key]
    return { value: undefined } as never
  })
  on('store.keys', () => ({ value: Object.keys(mem) }) as never)
  // SESSION_ID is the id after a /clear, read at each call as Claude Code answers it.
  on('session.id', () => {
    if (w.sessionFails) throw new Error('the session has no id yet')
    return { value: env.SESSION_ID ?? 's1' } as never
  })
  on('session.end', ($, e) => ({ sessionId: (e as { sessionId?: string }).sessionId }) as never)
  // A /clear or a /resume as Claude Code runs one finishes under the new id, NEXT_ID; the test ends
  // the old session first (clearSession), as Claude Code ends it inside the command.
  on('command.run', async ($, e) => {
    const c = (e as { command?: string }).command
    if (c === 'clear' || c === 'resume') env.SESSION_ID = env.NEXT_ID ?? 's1b'
    return { text: '' } as never
  })
  on('session.root', () => ({ value: w.root }) as never)
  on('session.cwd', () => ({ value: w.root }) as never)
  on('session.repo', () => {
    if (w.repoFails) throw new Error('git could not read the working copy')
    return { value: w.repoRoot === null ? null : { root: w.repoRoot, remote: null, internal: false, name: null } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.complete', ($, e) => ({ text: e.answer }))
  on('tool.register', ($, e) => {
    tools.push(String((e as { name?: string }).name))
    return { value: undefined } as never
  })
  on('command.register', ($, e) => {
    commands.push(String((e as { name?: string }).name))
    return { value: undefined } as never
  })
  on('ui.open', ($, e) => {
    opened.push(e.id)
    opens.push({ id: e.id, columns: e.columns })
    open.set(e.id, open.get(e.id) === true || (w.isAsking && !w.placesNoPanes))
    if (w.placesNoPanes) return { value: { isPlaced: false, reason: 'the attached surfaces place no panes' } } as never
    if (w.isAsking) asked.add(e.id)
    const floor = asked.has(e.id) ? 110 : 144
    if (placedNow(e.id)) return { value: { isPlaced: true } } as never
    return { value: { isPlaced: false, reason: `unasked panes need ${floor} columns; the terminal is ${width()}` } } as never
  })
  on('ui.close', ($, e) => {
    closed.push(e.id)
    open.delete(e.id)
    return { value: undefined } as never
  })
  on('ui.panes', () => {
    lists.count++
    // Refused rather than thrown: a hook that throws is skipped, and the engine beneath answers.
    if (w.panesFail) return { deny: 'the pane list could not be read' } as never
    return { value: [...open.keys()].map(id => ({ id, title: 'Manual steps', isShown: placedNow(id), isFocused: false, isPlaced: placedNow(id) })) } as never
  })
  on('prompt.submit', ($, e) => {
    w.held.push('submit')
    if (w.submitFails) throw new Error('the prompt queue is closed')
    if (w.drops !== undefined) return { drop: w.drops } as never
    prompts.push(e.text)
    return { text: e.text } as never
  })
  on('ui.copy', ($, e) => {
    copies.push(e.text)
    return { value: w.copied ? { isCopied: true } : { isCopied: false, reason: 'no-clipboard' } } as never
  })
  on('process.run', ($, e) => {
    if (e.argv[0] === '__modkit' && (e.argv[1] === 'hold' || e.argv[1] === 'release')) {
      if (e.argv[1] === 'hold' && w.holdFails) return { value: { exitCode: 1, stdout: '', stderr: w.holdFails, isStdoutTruncated: false, isStderrTruncated: false } } as never
      w.held.push(`${e.argv[1]} ${e.argv[2]}`)
      return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    runs.push({ argv: e.argv, timeoutMs: e.init?.timeoutMs, cwd: e.init?.cwd })
    // A process started from a folder that is gone fails before it runs, as Node's spawn does
    // (ENOENT, naming the program); with no cwd the engine starts it from the session's folder.
    const from = e.init?.cwd ?? w.root
    if (w.rootGone && (from === w.root || from.startsWith(`${w.root}/`) || !from.startsWith('/'))) throw new Error(`spawn ${e.argv[0]} ENOENT`)
    if (e.argv[0] === 'perl' && e.argv[4] === '--') {
      const t = w.turn
      if (t === 'truncated') return { value: { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: true, isStderrTruncated: false } } as never
      if (typeof t === 'object') return { value: { exitCode: 1, stdout: '', stderr: t.fails, isStdoutTruncated: false, isStderrTruncated: false } } as never
      return { value: { exitCode: 0, stdout: t, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
    }
    if (w.opened instanceof Error) throw w.opened
    return { value: { exitCode: w.opened.exitCode, stdout: '', stderr: w.opened.stderr, isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.log', ($, e) => {
    logs.push(e.text)
    return { value: undefined } as never
  })
  on('prompt.context', ($, e) => ({ blocks: e.blocks }))
  on('fs.read', ($, e) => {
    const text = w.files[e.path]
    if (text === undefined) throw Object.assign(new Error(`ENOENT: no such file, '${e.path}'`), { code: 'ENOENT' })
    return { value: text } as never
  })
  on('tool.call', { tool: 'Artifact' }, ($, e) => {
    if (String((e as { file_path?: string }).file_path ?? '').includes('REFUSED')) return { deny: 'Publishing was refused.' }
    return { result: 'Published to https://claude.ai/code/artifact/a1', text: 'Published' } as never
  })
  // The settings Stop hooks beneath the mods: they block nothing, unless STOP_BLOCK names a block.
  on('classic.Stop', () => (env.STOP_BLOCK ? { block: env.STOP_BLOCK } : {}) as never)
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine band</Text>
  })
  return { w, mem, opened, opens, closed, prompts, toasts, copies, runs, tools, commands, logs, placedNow, lists }
}

type Mounted = Pick<KitMounted<'terminal'>, 'press' | 'find' | 'unmount'>
type Engine = {
  session: { start: (e: never) => Promise<unknown> }
  tool: { call: (e: never) => Promise<unknown> }
  ui: { mount: (e: never) => Promise<Mounted> }
}
const start = ($: Engine) => $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true } as never)
const call = async ($: Engine, tool: string, input: object) => {
  const r = (await $.tool.call({ tool, tool_use_id: 't1', ...input } as never)) as { deny?: string; text?: string; result?: unknown }
  return r.deny !== undefined ? `refused: ${r.deny}` : String(r.result ?? r.text ?? '')
}
const step = (over: Record<string, unknown> = {}) => ({ title: 'Turn on the WAF rule', url: 'https://dash.cloudflare.com/waf', checked: 'not-done', ...over })
const hand = ($: Engine, steps: object[], heading = 'Cloudflare WAF') => call($, TOOL, { heading, steps })
// The card's row as the stand in mod-kit holds it now, and its lines as text.
const band = async ($: Engine) => {
  const out = (await $.tool.call({ tool: 'Bash', tool_use_id: 'b1', command: 'band' } as never)) as { deny?: string; text?: string }
  const rows = JSON.parse(out.deny ?? out.text ?? '[]') as Row[]
  return rows.find(r => r.mod === 'manual-steps' && r.id === 'steps')
}
// The card's pane as the stand in mod-kit holds it now, under whichever of its ids; never two.
const paneShown = async ($: Engine) => {
  const out = (await $.tool.call({ tool: 'Bash', tool_use_id: 'p1', command: 'panes' } as never)) as { deny?: string; text?: string }
  const mine = (JSON.parse(out.deny ?? out.text ?? '[]') as Row[]).filter(r => r.mod === 'manual-steps')
  expect(mine.length).toBeLessThanOrEqual(1)
  return mine[0]
}
// The card's pane as Dan sees it: held by mod-kit and drawn by Claude Code now. A pane opened unasked
// on a narrow terminal holds the card while it waits undrawn (#1752), which Dan does not see.
const paneDrawn = async ($: Engine, w: { placedNow: (id: string) => boolean }) => {
  const pane = await paneShown($)
  return pane && w.placedNow(pane.id) ? pane : undefined
}
const bandText = async ($: Engine) => ((await band($))?.lines ?? []).map(textOf)
// What the store keeps for the next session: this session's own record since #4593, or the
// project's key where a session's id could not be read or the card was kept before that.
const stored = (mem: Record<string, unknown>) => ((mem['held:s1'] as { card?: StepsCard } | undefined)?.card ?? mem[`card:${ROOT}`]) as StepsCard | undefined
const bandProps = { hasSurvey: false, isWorking: false, maxRows: 20, bodyColumns: 100, scroll: { offset: 0, bodyRows: 20 }, view: {} }
// Dan pressing a button the card shows in the band, as he would: on mod-kit's drawing.
// A button is keyed by what it does and its step's number (#1239): 'done-2' is step 2's Done.
const press = async ($: Engine, button: `${'done' | 'copy' | 'copy-link' | 'open-link'}-${number}`) => {
  const ui = await $.ui.mount({ plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: bandProps } as never)
  await ui.press({ key: `manual-steps:${button}` })
  await ui.unmount()
}
// Dan typing /steps: a pane it opens is asked for, which Claude Code places at any width.
const slashSteps = async ($: Engine, w: World) => {
  w.isAsking = true
  try {
    return ((await ($ as unknown as { command: { run: (e: object) => Promise<{ text?: string }> } }).command.run({ command: 'steps' })) as { text?: string }).text
  } finally {
    w.isAsking = false
  }
}
// What Claude reads beside Dan's next message.
const context = async ($: Engine) => (await ($ as unknown as { prompt: { context: (e: object) => Promise<{ blocks: { name: string; text: string }[] }> } }).prompt.context({ blocks: [] })).blocks
// A main loop turn starting with a prompt, and ending.
type Turns = { turn: { start: (e: object) => Promise<unknown>; complete: (e: object) => Promise<unknown> } }
const turnStart = ($: Engine, text: string, turnId: string) => ($ as unknown as Turns).turn.start({ text, turnId })
const turnEnd = ($: Engine, turnId: string, reason: 'answer' | 'aborted' = 'answer', agentId?: string) =>
  ($ as unknown as Turns).turn.complete({ answer: 'Checked it.', durationMs: 5, isAborted: reason === 'aborted', turnId, reason, ...(agentId ? { agentId } : {}) })

test('the tools and /steps exist only where a person is at the prompt', withKit, async ($, on) => {
  const w = world(on)
  await $.session.start({ cwd: ROOT, surface: null, isInteractive: false } as never)
  expect(w.tools).toEqual([])
  await start($)
  expect(w.tools.sort()).toEqual(['steps', 'steps_done'])
  expect(w.commands).toEqual(['steps'])
})

// #707: this mod answers its tools itself, so the secret guard beneath it never sees them; it asks
// mod-kit's screen first. A step whose value carries a token is refused before anything is pinned,
// drawn with Copy or kept for the next session, and so is a verdict carrying one.
test('steps a guard refuses are refused before anything is pinned, shown or kept (#707)', withKit, async ($, on) => {
  const w = world(on, { wide: true })
  await start($)
  const out = await hand($, [step({ value: 'sk_live_SCREEN-REFUSES' })])
  expect(out).toBe('refused: Blocked: this message contains a secret. Refer to it by its name, not its value.')
  expect(await band($)).toBeUndefined()
  expect(await paneShown($)).toBeUndefined()
  expect(w.opened).toEqual([])
  expect(stored(w.mem)).toBeUndefined()
  // A clean card pins as ever; a verdict on it carrying a token is refused and changes nothing.
  expect(await hand($, [step()])).toMatch(/^Pinned/)
  const v = await call($, VERDICT, { step: 1, checked: 'per-you', note: 'SCREEN-REFUSES' })
  expect(v).toBe('refused: Blocked: this message contains a secret. Refer to it by its name, not its value.')
  expect(stored(w.mem)?.steps[0]?.finished).toBeUndefined()
})

test('a step with no link or exact location is refused, and nothing is pinned', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  const out = await hand($, [step(), step({ title: 'Save it', url: undefined })])
  expect(out).toMatch(/^refused: Step 2 \(Save it\) has no link or exact location/)
  expect(await band($)).toBeUndefined()
  expect(w.opened).toEqual([])
  expect(stored(w.mem)).toBeUndefined()
})

test('at laptop width the card is the steps row of the band, with the amber left rule', withKit, async ($, on) => {
  const w = world(on, { wide: false })
  await start($)
  const out = await hand($, [step(), step({ title: 'Purge the cache' })])
  expect(out).toMatch(/step 1 of 2 is next/)
  // The pane was tried unasked and did not fit, so it is left open, waiting undrawn for a wider
  // window (#1752), and the card is not drawn there.
  expect(w.opened).toEqual([UNASKED_PANE])
  expect(w.closed).toEqual([])
  expect(await paneDrawn($, w)).toBeUndefined()
  expect(await band($)).toMatchObject({ slot: 'steps', frame: { kind: 'left-rule', color: 'warning' } })
  expect(await bandText($)).toEqual([
    'Cloudflare WAF  waiting on you',
    '1. Turn on the WAF rule  [done-1]', 'Where: [open-link-1]  [copy-link-1]', 'https://dash.cloudflare.com/waf',
    // #1263: mod-kit's divider between the steps.
    DIVIDER,
    '2. Purge the cache  [done-2]', 'Where: [open-link-2]  [copy-link-2]', 'https://dash.cloudflare.com/waf',
  ])
  expect((await band($))?.lines[4]).toEqual({ divider: true })
})

test('when the terminal is wide the card is the side pane, and the band stays clear', withKit, async ($, on) => {
  const w = world(on, { wide: true })
  await start($)
  await hand($, [step()])
  expect(w.closed).toEqual([])
  expect(await band($)).toBeUndefined()
  // Drawn by mod-kit with the band's own drawing, the amber left rule included (#690).
  expect(await paneShown($)).toMatchObject({ frame: { kind: 'left-rule', color: 'warning' } })
  expect(w.opened).toHaveLength(1)
  const ui = await $.ui.mount({ plugin: 'mod-kit', surface: 'terminal', component: 'Pane', requestId: w.opened[0], props: { bodyColumns: 50 } } as never)
  expect(await ui.find({ type: 'Text', text: 'Cloudflare WAF' })).toBeDefined()
  expect((await ui.find({ type: 'Text', text: '1. Turn on the WAF rule' }))?.props).toMatchObject({ bold: true })
  expect((await ui.find({ type: 'Button', key: 'manual-steps:done-1' }))?.props.label).toBe('Done')
  expect((await paneShown($))?.lines.length).toBe(4)
  // Done pressed in the pane does what Done in the band does.
  await ui.press({ key: 'manual-steps:done-1' })
  expect(w.prompts).toEqual(['step 1 done'])
  await ui.unmount()
  // The pane shows the change: the step waits on Claude, its Done gone.
  const after = ((await paneShown($))?.lines ?? []).map(textOf)
  expect(after[1]).toBe('1. Turn on the WAF rule  sent')
  // Claude's verdict ends the card, and the pane with it.
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
  expect(await paneShown($)).toBeUndefined()
  expect(w.closed).toEqual(w.opened)
})

// A pane mod-kit will not draw is never opened empty: the card goes to the band instead.
test('when mod-kit refuses the pane, the card is the steps row of the band and no pane opens', withKit, async ($, on) => {
  const w = world(on, { wide: true }, {}, { KIT_REFUSE_PANE: 'the pane is held by another mod' })
  await start($)
  expect(await hand($, [step()])).toMatch(/step 1 of 1 is next/)
  expect(w.opened).toEqual([])
  expect(await paneShown($)).toBeUndefined()
  expect(await bandText($)).toEqual(['Cloudflare WAF  waiting on you', '1. Turn on the WAF rule  [done-1]', 'Where: [open-link-1]  [copy-link-1]', 'https://dash.cloudflare.com/waf'])
})

test('steps found already done are marked so, and a card that is all done is not pinned', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  const out = await hand($, [step({ checked: 'already-done' }), step({ checked: 'already-done', title: 'Second' })])
  expect(out).toMatch(/all 2 steps were already done/i)
  expect(await band($)).toBeUndefined()
  expect(w.opened).toEqual([])
  await hand($, [step({ checked: 'already-done', title: 'Made the token' }), step({ title: 'Second' })])
  expect((await bandText($)).slice(0, 4)).toEqual(['Cloudflare WAF  waiting on you', '1. Made the token  already done before this card', DIVIDER, '2. Second  [done-2]'])
})

test('a step that does not say it was checked first is refused', withKit, async ($, on) => {
  world(on)
  await start($)
  expect(await hand($, [step({ checked: undefined })])).toMatch(/refused: .*checked to already-done, not-done or cannot-check/)
})

test('Done on a step Claude can check: "step 1 done" is sent, then Claude marks it checked, in green, and the next step opens', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  await press($, 'done-1')
  expect(w.prompts).toEqual(['step 1 done'])
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/step 2 of 2 is next/)
  expect(words(await band($))[1]?.[1]).toMatchObject({ text: expect.stringMatching(/^  checked on [A-Z][a-z]{2} \d{1,2} at \d{1,2}:\d{2} [AP]M$/), color: 'success' })
  expect((await bandText($)).slice(2, 4)).toEqual([DIVIDER, '2. Purge the cache  [done-2]'])
})

// #939 review: where Done cannot be clicked the card says what to type, which must be the very prompt
// a press sends, read from the press itself rather than from a second literal.
test('the words Done says to type are the prompt a Done press sends', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  const done = words(await band($))[1]?.find(p => p.button === 'done-1') as { instead?: { text: string }[] } | undefined
  const typed = (done?.instead ?? []).map(r => r.text).join('')
  await press($, 'done-1')
  expect(typed).toBe(`type: ${w.prompts[0]}`)
})

test('Done on a step Claude cannot check reads "done, you pressed Done" with its time; the last one finished takes the card away', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step({ checked: 'cannot-check' }), step({ title: 'Purge the cache' })])
  await press($, 'done-1')
  expect(w.prompts).toEqual(['step 1 done'])
  await call($, VERDICT, { step: 1, checked: 'per-you' })
  expect(words(await band($))[1]?.[1]).toEqual({ text: expect.stringMatching(/^  done, you pressed Done on [A-Z][a-z]{2} \d{1,2} at \d{1,2}:\d{2} [AP]M$/) })
  expect(stored(w.mem)?.steps[0]?.finished).toBe('per-you')
  expect(await call($, VERDICT, { step: 2, checked: 'per-you' })).toMatch(/every step is finished/i)
  expect(await band($)).toBeUndefined()
  expect(stored(w.mem)).toBeUndefined()
})

test('a step Claude found did not take opens again, with Done', withKit, async ($, on) => {
  world(on)
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  await call($, VERDICT, { step: 1, checked: 'not-done' })
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('a Done that cannot reach Claude opens the step again and says so', withKit, async ($, on) => {
  const w = world(on, { submitFails: true })
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  // A hook beneath that fails is skipped, so Claude Code answers that nothing took the prompt.
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toMatch(/^Could not tell Claude step 1 is done: .+\. Press Done again\.$/)
  expect(w.prompts).toEqual([])
})

// #2132: the prompt a Done sends waits until the session is idle, and mod-kit's reload of
// manual-steps in that time would drop it, so it holds that reload back until sent or refused.
const DONE_HELD = `hold ${JSON.stringify({ mod: 'manual-steps', id: 'done', what: "the prompt telling Claude a step is done", ms: 60 * 60_000 })}`
const DONE_LET_GO = `release ${JSON.stringify({ mod: 'manual-steps', id: 'done' })}`
test('a Done holds back a reload of manual-steps while its prompt waits, and lets go sent or refused (#2132)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  expect(w.w.held).toEqual([DONE_HELD, 'submit', DONE_LET_GO])
  await call($, VERDICT, { step: 1, checked: 'not-done' })
  w.w.submitFails = true
  await press($, 'done-1')
  expect(w.w.held).toEqual([DONE_HELD, 'submit', DONE_LET_GO, DONE_HELD, 'submit', DONE_LET_GO])
  expect(w.toasts).toHaveLength(1)
})

test('a hold mod-kit refuses is said in the debug log, and the Done is sent as before (#2132)', withKit, async ($, on) => {
  const w = world(on, { holdFails: 'mod-kit is not loaded' })
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  expect(w.w.held).toEqual(['submit'])
  expect(w.prompts).toHaveLength(1)
  expect(w.logs).toContain('manual-steps: could not hold back a reload while it waits on the prompt telling Claude a step is done, so one now would drop that wait (mod-kit is not loaded)')
})

test('a verdict with no card, or on a step that is not there, is refused by name', withKit, async ($, on) => {
  world(on)
  await start($)
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/refused: No steps are pinned/)
  await hand($, [step()])
  expect(await call($, VERDICT, { step: 4, checked: 'checked' })).toMatch(/refused: There is no step 4/)
})

test('Copy puts the value on the clipboard, and says when it could not', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step({ value: 'ip.src eq 1.2.3.4' })])
  await press($, 'copy-1')
  expect(w.copies).toEqual(['ip.src eq 1.2.3.4'])
  expect(w.toasts).toEqual(['Copied the value for step 1.'])
  w.w.copied = false
  await press($, 'copy-1')
  expect(w.toasts[1]).toBe('Could not copy the value for step 1 (no-clipboard).')
})

// #708: Claude Code draws no hyperlinks on Apple Terminal, where a long link is plain text cut at
// the edge, so Copy link is what takes the whole address on every terminal.
test('Copy link puts its step\'s whole link on the clipboard, and says when it could not', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  const url = `https://dash.cloudflare.com/${'a'.repeat(200)}/security/waf`
  await hand($, [step({ url, value: 'ip.src eq 1.2.3.4' })])
  await press($, 'copy-link-1')
  expect(w.copies).toEqual([url])
  expect(w.toasts).toEqual(['Copied the link for step 1.'])
  w.w.copied = false
  await press($, 'copy-link-1')
  expect(w.toasts[1]).toBe('Could not copy the link for step 1 (no-clipboard).')
  // Copy beside the value still copies the value.
  w.w.copied = true
  await press($, 'copy-1')
  expect(w.copies[2]).toBe('ip.src eq 1.2.3.4')
})

// #1215, Dan 2026-10-15: "is there any reason it couldn't just have a button to open it in my default
// web browser?" Open hands its step's link to macOS's open, as one argument with no shell between,
// so the link is only ever an address, and says what happened either way.
test('Open opens its step\'s link in the default browser, and says so', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  const url = `https://dash.cloudflare.com/${'a'.repeat(200)}/security/waf?x=1&y=$(id)`
  await hand($, [step({ url }), step({ title: 'Purge the cache', url: 'https://dash.cloudflare.com/cache' })])
  await press($, 'open-link-1')
  expect(w.runs.map(r => r.argv)).toEqual([['/usr/bin/open', url]])
  // Bounded well inside the 10 s a press has, so a hung open is said rather than waited on.
  expect(w.runs[0]?.timeoutMs).toBeLessThanOrEqual(5000)
  expect(w.toasts).toEqual(['Opened the link for step 1 in your browser.'])
  // Opening is not doing the step: the card still waits on it.
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('Open says why when the link could not be opened, never that it was', withKit, async ($, on) => {
  const w = world(on, { opened: { exitCode: 1, stderr: 'LSOpenURLsWithRole() failed with error -10814\n' } })
  await start($)
  await hand($, [step()])
  await press($, 'open-link-1')
  expect(w.toasts).toEqual(['Could not open the link for step 1 (LSOpenURLsWithRole() failed with error -10814). Copy link still has it.'])
  w.w.opened = { exitCode: 1, stderr: '' }
  await press($, 'open-link-1')
  expect(w.toasts[1]).toBe('Could not open the link for step 1 (open exited 1). Copy link still has it.')
  // An open the engine could not run at all (a timeout, a refusal): the engine words the reason, and
  // the toast still says it failed rather than that it opened.
  w.w.opened = new Error('the process timed out after 5000 ms')
  await press($, 'open-link-1')
  expect(w.toasts[2]).toMatch(/^Could not open the link for step 1 \(.+\)\. Copy link still has it\.$/)
  expect(w.toasts.some(t => t.startsWith('Opened'))).toBe(false)
})

// #4516: the session's working folder was a worktree the sweep removed, and every press of Open
// failed, since a process cannot be started from a folder that is gone. open is started from the
// home folder, which always exists.
test('Open still opens the link when the session\'s working folder has been removed', withKit, async ($, on) => {
  const w = world(on, { rootGone: true }, {}, { HOME: '/fixture/home' })
  await start($)
  await hand($, [step({ url: 'https://dash.cloudflare.com/cache' })])
  await press($, 'open-link-1')
  expect(w.runs.map(r => r.argv)).toEqual([['/usr/bin/open', 'https://dash.cloudflare.com/cache']])
  expect(w.runs[0]?.cwd).toBe('/fixture/home')
  expect(w.toasts).toEqual(['Opened the link for step 1 in your browser.'])
})

test('Open starts from / when the home folder cannot be read, never the session\'s folder', withKit, async ($, on) => {
  const w = world(on, { rootGone: true })
  await start($)
  await hand($, [step({ url: 'https://dash.cloudflare.com/cache' })])
  await press($, 'open-link-1')
  expect(w.runs[0]?.cwd).toBe('/')
  expect(w.toasts).toEqual(['Opened the link for step 1 in your browser.'])
})

test('a step with no link shows no Open, and nothing is run', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step({ url: undefined, location: 'Salesforce desktop app, Setup' })])
  expect((await bandText($)).some(l => l.includes('[open-link'))).toBe(false)
  expect(w.runs).toEqual([])
})

test('when mod-kit refuses the row, the handover says the card could not be shown', withKit, async ($, on) => {
  world(on, {}, {}, { KIT_REFUSE: 'mod-kit is not loaded' })
  await start($)
  expect(await hand($, [step()])).toMatch(/could not be shown: mod-kit is not loaded/)
})

test('a store that cannot be written is said, and the card still shows', withKit, async ($, on) => {
  const w = world(on, { storeFails: true })
  await start($)
  expect(await hand($, [step()])).toMatch(/step 1 of 1 is next/)
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toMatch(/^The manual steps could not be saved for the next session: .+\.$/)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('unfinished steps carry over: the next session in the project holds them until Claude re-checks them', withKit, async ($, on) => {
  const card: StepsCard = {
    heading: 'Cloudflare WAF',
    steps: [
      { title: 'Made the token', url: 'https://a.example', finished: 'checked' },
      { title: 'Purge the cache', url: 'https://b.example' },
    ],
  }
  const w = world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  // Held, not shown, until re-checked.
  expect(await band($)).toBeUndefined()
  expect(w.opened).toEqual([])
  const ctx = (await ($ as unknown as { prompt: { context: (e: object) => Promise<{ blocks: { name: string; text: string }[] }> } }).prompt.context({ blocks: [] })).blocks
  const note = ctx.find(b => b.name === 'manualSteps')?.text ?? ''
  expect(note).toMatch(/carried over/)
  expect(note).toMatch(/step 2: Purge the cache \(https:\/\/b\.example\)/)
  expect(note).not.toMatch(/Made the token/)
  // Done cannot be recorded on steps nobody has re-checked.
  expect(await call($, VERDICT, { step: 2, checked: 'checked' })).toMatch(/refused: No steps are pinned/)
  // Re-pinned by Claude after checking: shown, the note no longer sent, the store holding the new card.
  await hand($, [step({ title: 'Purge the cache', url: 'https://b.example' })])
  expect((await bandText($))[1]).toBe('1. Purge the cache  [done-1]')
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Purge the cache'])
  const after = (await ($ as unknown as { prompt: { context: (e: object) => Promise<{ blocks: { name: string }[] }> } }).prompt.context({ blocks: [] })).blocks
  expect(after.find(b => b.name === 'manualSteps')).toBeUndefined()
})

test('a finished card is not carried over', withKit, async ($, on) => {
  const card: StepsCard = { heading: 'x', steps: [{ title: 'Done already', url: 'https://a.example', finished: 'checked' }] }
  world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  const ctx = (await ($ as unknown as { prompt: { context: (e: object) => Promise<{ blocks: { name: string }[] }> } }).prompt.context({ blocks: [] })).blocks
  expect(ctx.find(b => b.name === 'manualSteps')).toBeUndefined()
})

test('a handover is kept per project for the next session, and /steps shows it again', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  expect(stored(w.mem)?.heading).toBe('Cloudflare WAF')
  expect(await band($)).toBeDefined()
  // Asked, the pane is placed at any width (this terminal is 120), and the band row gives way to it.
  expect(await slashSteps($, w.w)).toBe('The steps card is open.')
  expect(w.opened).toHaveLength(2)
  expect(await band($)).toBeUndefined()
  expect((await paneShown($))?.lines.length).toBe(4)
})

// Dan closing the pane by hand (the card then moves to the band) is not covered here: the test
// kit's engine carries no ui.close to raise with a person's origin (2.1.289), so only a live
// session shows it.

test('while Dan is away the steps are held for the held card, not shown on the Mac, and kept', withAway, async ($, on) => {
  const w = world(on, { wide: true }, {}, { AWAY: '1' })
  await start($)
  const out = await hand($, [step(), step({ title: 'Purge the cache' })])
  expect(out).toMatch(/Dan is away/)
  expect(w.opened).toEqual([])
  expect(await band($)).toBeUndefined()
  expect(w.toasts).toHaveLength(1)
  expect(w.toasts[0]).toMatch(/^held: Cloudflare WAF \| .*check each against the current state/)
  // Kept for the next session too, in case Dan comes home in another one.
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Turn on the WAF rule', 'Purge the cache'])
})

test('at home, with the scope modes mod loaded, the card shows as usual', withAway, async ($, on) => {
  const w = world(on, { wide: false })
  await start($)
  expect(await hand($, [step()])).toMatch(/step 1 of 1 is next/)
  expect(w.toasts).toEqual([])
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('when the scope modes mod cannot answer, the card is shown rather than lost', withAway, async ($, on) => {
  world(on, { wide: false }, {}, { AWAY: 'broken' })
  await start($)
  expect(await hand($, [step()])).toMatch(/step 1 of 1 is next/)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('/steps with nothing pinned says so', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  expect(await slashSteps($, w.w)).toBe('No manual steps are pinned for this project.')
})

// #708: the gaps the milestone audit found.

test('the carried note names a way out that clears: every step re-pinned as already-done empties the store, and no note comes back', withKit, async ($, on) => {
  const card: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  const w = world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')?.text).toMatch(/already-done/)
  // Claude checks, finds it done, and does what the note asks.
  expect(await hand($, [step({ title: 'Purge the cache', url: 'https://b.example', checked: 'already-done' })])).toMatch(/already done, so nothing was pinned/)
  expect(stored(w.mem)).toBeUndefined()
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  // The next session in the project has nothing carried.
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(await slashSteps($, w.w)).toBe('No manual steps are pinned for this project.')
})

test('a kept card whose only step asks Dan and never passed is cleared by what the note says, and does not come back (#6161)', withKit, async ($, on) => {
  const asks = { title: 'Decide whether I may merge the harbor nightly copy fix', location: 'this Claude Code session' }
  const w = world(on, {}, { [`card:${ROOT}`]: { heading: 'Harbor nightly copy', steps: [asks] } })
  await start($)
  const line = (await context($)).find(b => b.name === 'manualSteps')?.text.split('\n').find(l => l.includes('only asks Dan'))
  expect(line).toMatch(/Otherwise[^\n]*"Decided for you"[^\n]*leave it off the card, or where that leaves no step to pin, pin it alone with "checked" already-done/)
  expect(await hand($, [{ ...asks, checked: 'already-done' }])).toMatch(/already done, so nothing was pinned/)
  expect(stored(w.mem)).toBeUndefined()
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
})

test('a kept step that asks Dan and never passed is gone once the other kept steps are pinned without it (#6161)', withKit, async ($, on) => {
  const purge = { title: 'Purge the cache', url: 'https://b.example' }
  const w = world(on, {}, { [`card:${ROOT}`]: { heading: 'Harbor nightly copy', steps: [{ title: 'Decide whether I may merge the harbor nightly copy fix', location: 'this Claude Code session' }, purge] } })
  await start($)
  await hand($, [{ ...purge, checked: 'not-done' }])
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Purge the cache'])
  expect(w.mem[`card:${ROOT}`]).toBeUndefined()
})

test('steps are kept under the repository root, so a worktree session and the main checkout share one card', withKit, async ($, on) => {
  const w = world(on, { root: `${ROOT}/.claude/worktrees/a1`, repoRoot: ROOT })
  await start($)
  await hand($, [step()])
  // #4593: kept as this session's own record, naming the repository root as its project.
  expect(Object.keys(w.mem)).toEqual(['held:s1'])
  expect((w.mem['held:s1'] as { project: string }).project).toBe(ROOT)
  expect(stored(w.mem)?.heading).toBe('Cloudflare WAF')
})

test('a card kept by the main checkout is carried into a worktree session of the same repository', withKit, async ($, on) => {
  const card: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  world(on, { root: `${ROOT}/.claude/worktrees/a1`, repoRoot: ROOT }, { [`card:${ROOT}`]: card })
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')?.text).toMatch(/step 1: Purge the cache/)
})

// Not knowing the repository is not the same as being outside one: kept under the worktree's own
// folder, the card would be lost to the main checkout, the defect #708 fixed.
test('a repository that cannot be read keeps nothing under the folder, and says the steps were not saved', withKit, async ($, on) => {
  const w = world(on, { root: `${ROOT}/.claude/worktrees/a1`, repoRoot: ROOT, repoFails: true })
  await start($)
  expect(await hand($, [step()])).toMatch(/step 1 of 1 is next/)
  expect(Object.keys(w.mem)).toEqual([])
  expect(w.toasts).toHaveLength(1)
  // The kit skips a hook beneath that throws and answers that nothing implements the call, so the
  // reason is the engine's, not this world's.
  expect(w.toasts[0]).toMatch(/^The manual steps could not be saved for the next session: .+\.$/)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('outside a repository the steps are kept under the folder', withKit, async ($, on) => {
  const w = world(on, { root: '/notes', repoRoot: null })
  await start($)
  await hand($, [step()])
  expect(Object.keys(w.mem)).toEqual(['held:s1'])
  expect((w.mem['held:s1'] as { project: string }).project).toBe('/notes')
})

test('a card a worktree session kept under the worktree before #708 is found, and moved to the repository root', withKit, async ($, on) => {
  const tree = `${ROOT}/.claude/worktrees/a1`
  const card: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  const w = world(on, { root: tree, repoRoot: ROOT }, { [`card:${tree}`]: card })
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')?.text).toMatch(/step 1: Purge the cache/)
  // Carried in, it is this session's own record now (#4593), and nothing is left under either key.
  expect(Object.keys(w.mem)).toEqual(['held:s1'])
  expect(stored(w.mem)?.heading).toBe('Cloudflare WAF')
})

// #708 lessons review: with a card under the root too, the worktree's own was never read again.
test('a card kept under the worktree beside one under the root is folded into the held card for Claude to re-check, never lost', withKit, async ($, on) => {
  const tree = `${ROOT}/.claude/worktrees/a1`
  const atRoot: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  const inTree: StepsCard = {
    heading: 'DNS',
    steps: [
      { title: 'Made the record', url: 'https://c.example', finished: 'checked' },
      { title: 'Add the CNAME', url: 'https://d.example' },
    ],
  }
  const w = world(on, { root: tree, repoRoot: ROOT }, { [`card:${ROOT}`]: atRoot, [`card:${tree}`]: inTree })
  await start($)
  const note = (await context($)).find(b => b.name === 'manualSteps')?.text ?? ''
  expect(note).toMatch(/step 1: Purge the cache \(https:\/\/b\.example\)/)
  expect(note).toMatch(/step 2: DNS: Add the CNAME \(https:\/\/d\.example\)/)
  expect(note).not.toMatch(/Made the record/)
  expect(Object.keys(w.mem)).toEqual(['held:s1'])
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Purge the cache', 'DNS: Add the CNAME'])
})

test('a reload mid session keeps the live card live: verdicts land, and no carried note is sent', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  await press($, 'done-1')
  // The mod reloaded: Claude Code runs session.start again and keeps $.state.
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/step 2 of 2 is next/)
  expect((await bandText($)).slice(2, 4)).toEqual([DIVIDER, '2. Purge the cache  [done-2]'])
  expect(w.toasts).toEqual([])
})

test('a Done Claude never answers comes back when the turn it started ends, and says so', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  // "sent" is never kept for another session: that turn will not answer there.
  expect(stored(w.mem)?.steps[0]?.isSent).toBeUndefined()
  await turnStart($, 'step 1 done', 'T2')
  await turnEnd($, 'T2')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.toasts).toEqual(['Claude did not say whether step 1 took. Press Done to ask again.'])
  // A verdict Claude gives later still lands.
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
})

test('an interrupted turn brings Done back too', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  await turnStart($, 'step 1 done', 'T2')
  await turnEnd($, 'T2', 'aborted')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.toasts).toHaveLength(1)
})

test('only the end of the turn "step N done" started counts: one already running, or a subagent\'s, leaves it sent', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  await start($)
  await hand($, [step()])
  // Done pressed while Claude was busy: held for the running turn, and sent as its prompt once that
  // turn ends without recording it (#2437).
  await turnStart($, 'fix the tests', 'T1')
  await press($, 'done-1')
  await turnEnd($, 'T1')
  await clock.settle()
  expect(w.prompts).toEqual(['step 1 done'])
  await turnEnd($, 'T9', 'answer', 'agent-1')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  // Its own turn runs, and Claude answers in it: nothing comes back and nothing is said.
  await turnStart($, 'step 1 done', 'T2')
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
  await turnEnd($, 'T2')
  expect(await band($)).toBeUndefined()
  expect(w.toasts).toEqual([])
})

// #734: a "step N done" prompt queued behind a running turn and then dropped (Esc drops the queue)
// starts no turn, so the guard above never arms. Once nothing has run for DROPPED_AFTER_MS with the
// step still sent and its turn never started, Done comes back with the same toast. The clock is the
// test's: nothing here waits for real.
const RELEASED = 'Claude did not say whether step 1 took. Press Done to ask again.'
test('a Done whose prompt is dropped behind a running turn comes back once nothing has run for a while, and says so (#734)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'fix the tests', 'T1')
  await press($, 'done-1')
  // Claude works on past the bound: a Done held for a running turn is never taken for dropped.
  await clock.advance(DROPPED_AFTER_MS * 3)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent, Claude reads it at its next step')
  // Esc: the running turn ends interrupted, and the held Done is not sent after it (#2437), as a
  // queued prompt goes with Esc.
  await turnEnd($, 'T1', 'aborted')
  await clock.advance(DROPPED_AFTER_MS - 1)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  expect(w.toasts).toEqual([])
  expect(w.prompts).toEqual([])
  await clock.advance(1)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.toasts).toEqual([RELEASED])
  // A verdict Claude gives later still lands.
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
})

// #1703: a hot reload of the mod (a second session.start in one process, over the same $.state) in
// the middle of a turn: the turn is still running, so a Done pressed then is held for it (#2482),
// and never comes back while that turn runs.
test('a reload in the middle of a turn keeps it running, so a Done pressed then is never released while it runs (#1703)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'fix the tests', 'T1')
  await start($)
  await press($, 'done-1')
  await clock.advance(DROPPED_AFTER_MS * 3)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent, Claude reads it at its next step')
  expect(w.toasts).toEqual([])
})

// Push review of PR for #1703: a turn's end whose write fails leaves the ended turn in $.state; this
// module saw it end, so a Done dropped behind it still comes back.
test("a turn's end that cannot be recorded never strands a Done dropped behind it (#1703)", withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  on('state.set', async ($, e, next) => {
    const s = e as { key?: string; value?: unknown }
    return s.key === 'runningTurn' && s.value === null ? ({ deny: 'state store unavailable' } as never) : next(e)
  })
  await start($)
  await hand($, [step()])
  await turnStart($, 'fix the tests', 'T1')
  await press($, 'done-1')
  await turnEnd($, 'T1', 'aborted')
  await clock.advance(DROPPED_AFTER_MS)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.toasts).toEqual([RELEASED])
})

test('a running turn that cannot be recorded never stops its Done being judged at its end (#1703)', withKit, async ($, on) => {
  mock.clock(on, { now: 0 })
  const w = world(on)
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'runningTurn' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  await turnStart($, 'step 1 done', 'T1')
  // The turn ends with no verdict from Claude: its Done comes back at once, with the toast.
  await turnEnd($, 'T1')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.toasts).toEqual([RELEASED])
})

test('a Done pressed with nothing running whose prompt starts no turn comes back too (#734)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  await start($)
  await hand($, [step()])
  // The prompt went in, but a prompt hook refused it, so no turn began.
  await press($, 'done-1')
  await clock.advance(DROPPED_AFTER_MS)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.toasts).toEqual([RELEASED])
})

// The queued prompt's turn starts only after the settings hooks that end a turn and begin the next
// have run, which can take seconds; it is never released in that gap, nor while its turn runs, and
// the fallback armed at the press does not fire early just after the turn it waited behind ended.
test('a queued Done whose turn starts after the turn ahead of it ends is never released by the fallback (#734)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'fix the tests', 'T1')
  await press($, 'done-1')
  await clock.advance(DROPPED_AFTER_MS - 1_000)
  await turnEnd($, 'T1')
  // Past the press's own bound, a few seconds after the turn ahead ended: still waiting.
  await clock.advance(30_000)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  await turnStart($, 'step 1 done', 'T2')
  await clock.advance(DROPPED_AFTER_MS * 2)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
  await turnEnd($, 'T2')
  expect(w.toasts).toEqual([])
})

test('/steps does not lower the width a card opened unasked needs: the next one at laptop width is still the band', withKit, async ($, on) => {
  const w = world(on, { wide: false })
  await start($)
  await hand($, [step()])
  expect(await band($)).toBeDefined()
  expect(await slashSteps($, w.w)).toBe('The steps card is open.')
  // The pane /steps opens is not the one a new card tries unasked.
  expect(new Set(w.opened).size).toBe(2)
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
  // A later card, unasked, at 120 columns: the band, as at any laptop width.
  await hand($, [step({ title: 'Purge the cache' })])
  expect((await bandText($))[1]).toBe('1. Purge the cache  [done-1]')
  expect(await paneDrawn($, w)).toBeUndefined()
})

test('/steps with the card in the pane opened unasked moves it to its own pane and closes the other, so there are never two', withKit, async ($, on) => {
  const w = world(on, { wide: true })
  await start($)
  await hand($, [step()])
  const unasked = w.opened[0]
  expect(await slashSteps($, w.w)).toBe('The steps card is open.')
  const askedId = w.opened[1]
  expect(askedId).not.toBe(unasked)
  expect(w.closed).toEqual([unasked])
  expect(await paneShown($)).toMatchObject({ id: askedId })
  // Done from the pane /steps opened, and the last verdict closes that pane.
  const ui = await $.ui.mount({ plugin: 'mod-kit', surface: 'terminal', component: 'Pane', requestId: askedId, props: { bodyColumns: 50 } } as never)
  await ui.press({ key: 'manual-steps:done-1' })
  await ui.unmount()
  expect(w.prompts).toEqual(['step 1 done'])
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect(w.closed).toEqual([unasked, askedId])
  expect(await paneShown($)).toBeUndefined()
})

// #708 lessons review: the band took the card while the pane opened unasked still showed it.
test('/steps where its pane cannot be placed moves the card to the band and closes the pane that held it', withKit, async ($, on) => {
  const w = world(on, { wide: true })
  await start($)
  await hand($, [step()])
  const unasked = w.opened[0]
  expect(await paneShown($)).toBeDefined()
  w.w.placesNoPanes = true
  expect(await slashSteps($, w.w)).toBe('The steps card is in the band above the prompt.')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.closed).toContain(unasked)
  expect(await paneShown($)).toBeUndefined()
})

test('a new card mod-kit will not draw in the open pane goes to the band, and the pane with the old card closes', withKit, async ($, on) => {
  const env: Record<string, string> = {}
  const w = world(on, { wide: true }, {}, env)
  await start($)
  await hand($, [step()])
  expect(await paneShown($)).toBeDefined()
  env.KIT_REFUSE_PANE = 'the pane is held by another mod'
  expect(await hand($, [step({ title: 'Purge the cache' })])).toMatch(/step 1 of 1 is next/)
  expect((await bandText($))[1]).toBe('1. Purge the cache  [done-1]')
  expect(w.closed).toContain(w.opened[0])
  expect(await paneShown($)).toBeUndefined()
})

test('a card pinned while /steps has the pane open replaces the card in that pane, opening nothing more', withKit, async ($, on) => {
  const w = world(on, { wide: false })
  await start($)
  await hand($, [step()])
  await slashSteps($, w.w)
  const opens = w.opened.length
  await hand($, [step({ title: 'Purge the cache' })])
  expect(w.opened).toHaveLength(opens)
  expect(await band($)).toBeUndefined()
  expect(words(await paneShown($))[1]?.[0]).toMatchObject({ text: '1. Purge the cache' })
})

// #1752, 2026-10-26: a PostRoll card pinned at 121 columns stayed in the band after Dan widened the
// window, since where a card goes was decided only at the pin. Now the pane a new card opens unasked
// waits open, holding the card, and Claude Code's own list says when it is drawn: the card then goes
// where it would have gone had the window been that wide when it was pinned, and leaves the other.
test('a card pinned at laptop width moves to the side pane once the window is widened to 144 columns, and leaves the band (#1752)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { wide: false })
  await start($)
  await hand($, [step()])
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  // Wider, but still under the floor for a pane opened unasked: the band, as before.
  w.w.columns = 143
  await clock.advance(FOLLOW_MS * 3)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(await paneDrawn($, w)).toBeUndefined()
  w.w.columns = 144
  await clock.advance(FOLLOW_MS)
  expect(await band($)).toBeUndefined()
  expect(await paneDrawn($, w)).toMatchObject({ id: UNASKED_PANE, frame: { kind: 'left-rule', color: 'warning' } })
  // Claude Code drew the pane it had waiting: nothing was opened again, and nothing closed.
  expect(w.opened).toEqual([UNASKED_PANE])
  expect(w.closed).toEqual([])
  // Done in the pane does what it did in the band.
  const ui = await $.ui.mount({ plugin: 'mod-kit', surface: 'terminal', component: 'Pane', requestId: UNASKED_PANE, props: { bodyColumns: 50 } } as never)
  await ui.press({ key: 'manual-steps:done-1' })
  await ui.unmount()
  expect(w.prompts).toEqual(['step 1 done'])
})

test('a card in the side pane goes to the band if the window is narrowed under 144 columns, and back once it is widened (#1752)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { wide: true })
  await start($)
  await hand($, [step()])
  expect(await paneDrawn($, w)).toBeDefined()
  w.w.wide = false
  await clock.advance(FOLLOW_MS)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(await paneDrawn($, w)).toBeUndefined()
  // The pane waits open for the window to widen again, rather than being closed.
  expect(w.closed).toEqual([])
  w.w.wide = true
  await clock.advance(FOLLOW_MS)
  expect(await band($)).toBeUndefined()
  expect(await paneDrawn($, w)).toMatchObject({ id: UNASKED_PANE })
  expect(w.opened).toEqual([UNASKED_PANE])
})

test('the pane a band card waits in holds the card as it is now, so it is current the moment the window widens (#1752)', withKit, async ($, on) => {
  mock.clock(on, { now: 0 })
  world(on, { wide: false })
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  await press($, 'done-1')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  sent')
  expect(((await paneShown($))?.lines ?? []).map(textOf)[1]).toBe('1. Turn on the WAF rule  sent')
})

test('a card Dan moved with /steps stays in its own pane however the window changes, and the pane it waited in closes (#1752)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { wide: false })
  await start($)
  await hand($, [step()])
  expect(await slashSteps($, w.w)).toBe('The steps card is open.')
  expect(w.closed).toEqual([UNASKED_PANE])
  expect(await paneDrawn($, w)).toMatchObject({ id: ASKED_PANE })
  w.w.wide = true
  await clock.advance(FOLLOW_MS)
  w.w.wide = false
  await clock.advance(FOLLOW_MS)
  expect(await paneDrawn($, w)).toMatchObject({ id: ASKED_PANE })
  expect(await band($)).toBeUndefined()
  expect(w.opened).toEqual([UNASKED_PANE, ASKED_PANE])
})

test('a card /steps put in the band, when no pane could be placed, is not moved back once one can be (#1752)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { wide: true })
  await start($)
  await hand($, [step()])
  w.w.placesNoPanes = true
  expect(await slashSteps($, w.w)).toBe('The steps card is in the band above the prompt.')
  w.w.placesNoPanes = false
  await clock.advance(FOLLOW_MS * 3)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(await paneShown($)).toBeUndefined()
})

test('the pane list is read only while a card is shown: never before one is pinned, nor once it is finished (#1752)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { wide: false })
  await start($)
  await clock.advance(FOLLOW_MS * 3)
  expect(w.lists.count).toBe(0)
  await hand($, [step()])
  await clock.advance(FOLLOW_MS * 3)
  expect(w.lists.count).toBeGreaterThan(0)
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/every step is finished/i)
  // The pane the card waited in goes with it.
  expect(w.closed).toContain(UNASKED_PANE)
  const read = w.lists.count
  await clock.advance(FOLLOW_MS * 5)
  expect(w.lists.count).toBe(read)
})

test('a pane list that cannot be read leaves the card where it is, says why in the debug log, and is read again (#1752)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on, { wide: false })
  await start($)
  await hand($, [step()])
  w.w.panesFail = true
  w.w.wide = true
  await clock.advance(FOLLOW_MS)
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(w.logs.some(l => /manual-steps: could not read whether the steps pane is drawn.*the pane list could not be read/.test(l))).toBe(true)
  w.w.panesFail = false
  await clock.advance(FOLLOW_MS)
  expect(await band($)).toBeUndefined()
  expect(await paneDrawn($, w)).toMatchObject({ id: UNASKED_PANE })
})

test('the pane asks for a dock as wide as the card\'s lines, so a click path is not cut, up to 80 columns', withKit, async ($, on) => {
  const w = world(on, { wide: true })
  await start($)
  const clicks = 'Websites, example.com, Security, WAF, Custom rules, Create rule'
  // Each card finished before the next, so each opens the pane afresh.
  const pinFresh = async (over: Record<string, unknown>) => {
    await hand($, [step(over)])
    await call($, VERDICT, { step: 1, checked: 'checked' })
  }
  await pinFresh({ clicks })
  // The rule and its gap, the indent under the title, the bold label (#872), then the click path.
  expect(w.opens[0]?.columns).toBe(2 + 3 + 'What to do: '.length + clicks.length)
  // A link is not measured: it opens whole however much of it shows. The widest line left is the
  // title with the words drawn where Done cannot be clicked (#939).
  await pinFresh({ url: `https://dash.cloudflare.com/${'a'.repeat(150)}` })
  expect(w.opens[1]?.columns).toBe(2 + '1. Turn on the WAF rule  type: step 1 done'.length)
  await pinFresh({ clicks: 'x'.repeat(200) })
  expect(w.opens[2]?.columns).toBe(80)
  expect(w.opens).toHaveLength(3)
})

// ---- #863: a step handed over in prose is put on the card ----

// The turn's end as Claude Code raises it: Claude's final message, and whether a Stop hook already
// blocked this chain of turn ends.
const turnStop = async ($: Engine, said: string, isActive = false) =>
  (await ($ as unknown as { classic: { Stop: (e: object) => Promise<unknown> } }).classic.Stop({
    hook_event_name: 'Stop',
    session_id: 's1',
    transcript_path: '/t',
    cwd: ROOT,
    stop_hook_active: isActive,
    last_assistant_message: said,
  })) as { block?: string }
const PROSE_STEP = "The one thing still waiting on you is the migration command from my earlier message. #3415 merges after that, and it's the last piece of the goal."

test('a step left waiting on Dan in prose, with no card, blocks the turn end once and asks for the steps tool (#863)', withKit, async ($, on) => {
  world(on)
  await start($)
  const r = await turnStop($, PROSE_STEP)
  expect(r.block).toMatch(/"waiting on you"/)
  expect(r.block).toMatch(/mcp__manual-steps__steps\b/)
  expect(r.block).toMatch(/check it against the current state/i)
  // The same chain's next turn end is never blocked again, so it cannot loop.
  expect((await turnStop($, PROSE_STEP, true)).block).toBeUndefined()
})

test('with an unfinished step on the card, the same words pass (#863)', withKit, async ($, on) => {
  world(on)
  await start($)
  await hand($, [step()])
  expect((await turnStop($, PROSE_STEP)).block).toBeUndefined()
  // Once every step is finished the card is gone, and the words block again.
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect((await turnStop($, PROSE_STEP)).block).toMatch(/steps tool/)
})

test('ordinary prose at the turn end passes (#863)', withKit, async ($, on) => {
  world(on)
  await start($)
  expect((await turnStop($, 'Merged #812 and the deploy is live. Nothing else is waiting on you.')).block).toBeUndefined()
  expect((await turnStop($, 'The tests pass and the PR is up.')).block).toBeUndefined()
})

test('steps carried from an earlier session and not yet re-checked are not a card Dan can see, so the words block (#863)', withKit, async ($, on) => {
  const card: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  expect((await turnStop($, PROSE_STEP)).block).toMatch(/steps tool/)
})

test('a -p run or the SDK, where nobody is at the prompt and there is no steps tool, is never blocked (#863)', withKit, async ($, on) => {
  world(on)
  await $.session.start({ cwd: ROOT, surface: null, isInteractive: false } as never)
  expect((await turnStop($, PROSE_STEP)).block).toBeUndefined()
})

test('a block another Stop hook gives is kept beside this one (#863)', withKit, async ($, on) => {
  world(on, {}, {}, { STOP_BLOCK: 'Winding down is not finished: PR #12 is not merged yet.' })
  await start($)
  const r = await turnStop($, PROSE_STEP)
  expect(r.block).toMatch(/^Winding down is not finished: PR #12 is not merged yet\./)
  expect(r.block).toMatch(/steps tool/)
})

// ---- #3652: a slash command handed to Dan to type goes on the card as a step of its own ----

// The 2026-11-25 hand off, as the issue tells it: two steps on the card, and the command to type next
// in the reply, with its brief in a code block, on no step of the card.
const TYPED_STEP = 'The file share and the draft are on the card.\n\nYour next move after those is to start `/plan-council` with this brief:\n\n```\n/plan-council Plan the import of last season\'s galleries\n```'
const SHARE = step({ title: 'Share the gallery file', url: 'https://drive.example/f' })
const DRAFT = step({ title: 'Send the draft to the venue', url: 'https://mail.example/d' })

test('a slash command left for Dan to type blocks the turn end though the card holds two other steps (#3652)', withKit, async ($, on) => {
  world(on)
  await start($)
  await hand($, [SHARE, DRAFT])
  const r = await turnStop($, TYPED_STEP)
  expect(r.block).toMatch(/`\/plan-council`/)
  expect(r.block).toMatch(/paste it where you type your messages to me/)
  expect(r.block).toMatch(/mcp__manual-steps__steps\b/)
  // Pinning replaces the card, so the block says to keep the unfinished steps on it.
  expect(r.block).toMatch(/unfinished steps/)
  // Once a turn, so it cannot loop.
  expect((await turnStop($, TYPED_STEP, true)).block).toBeUndefined()
})

test('a command to type that the prose check already knows is still blocked while the card holds only other steps (#3652)', withKit, async ($, on) => {
  world(on)
  await start($)
  const said = 'Type `/plan-council` with the brief below.'
  // With no card both checks find it: the command's, and the prose one ("type" before a code span,
  // #863), which is all that held it before #3652. It is one step, so it gets one ask, the command's:
  // two asks gave Dan about 1,200 characters and two different locations for it (review of 3677).
  const bare = (await turnStop($, said)).block ?? ''
  expect(bare).toMatch(/a command to type himself \(`\/plan-council`\)/)
  expect(bare).not.toMatch(/no steps card holds it/)
  expect(bare.split(PROSE_MARK).length - 1).toBe(1)
  // Once a card of other steps is pinned the prose check passes, and only the command's ask holds it.
  await hand($, [SHARE, DRAFT])
  const pinned = (await turnStop($, said)).block ?? ''
  expect(pinned).toMatch(/`\/plan-council`/)
  expect(pinned).not.toMatch(/no steps card holds it/)
})

test('with no card, a command to type and another step left in prose are two steps and get an ask each (#3652)', withKit, async ($, on) => {
  world(on)
  await start($)
  const said = `Type \`/plan-council\` with the brief below.\n\n${PROSE_STEP}`
  const both = (await turnStop($, said)).block ?? ''
  expect(both).toMatch(/a command to type himself \(`\/plan-council`\)/)
  expect(both).toMatch(/\("waiting on you"\), and no steps card holds it/)
  // The command's own words are not what the prose ask names.
  expect(both).not.toMatch(/\("Type"\)/)
})

test('with no card at all, the command to type blocks the turn end (#3652)', withKit, async ($, on) => {
  world(on)
  await start($)
  expect((await turnStop($, TYPED_STEP)).block).toMatch(/`\/plan-council`/)
})

test('once an unfinished step on the card holds the command, the same reply passes (#3652)', withKit, async ($, on) => {
  world(on)
  await start($)
  const typed = { title: 'Start the planning panel', location: 'paste it where you type your messages to me', value: "/plan-council Plan the import of last season's galleries", checked: 'not-done' }
  await hand($, [typed, SHARE, DRAFT])
  expect((await turnStop($, TYPED_STEP)).block).toBeUndefined()
  // A finished step no longer holds it. Only the command's step is finished here, and the card still
  // shows the other two unfinished, so it is the finished step, not a closed card, that is tested
  // (review of 3677: with all three finished the card was gone, which is the no card case again).
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect((await turnStop($, TYPED_STEP)).block).toMatch(/a command to type himself \(`\/plan-council`\)/)
})

test('a reply that only names a slash command, or offers one, passes (#3652)', withKit, async ($, on) => {
  world(on)
  await start($)
  await hand($, [SHARE])
  expect((await turnStop($, 'For a feature this size, `/plan-lite` is the lighter planner; `/plan-council` runs a whole panel.')).block).toBeUndefined()
  expect((await turnStop($, 'If you want a fuller plan, you could start `/plan-council` on it later.')).block).toBeUndefined()
  expect((await turnStop($, "I'll run `/next-issue` once this merges.")).block).toBeUndefined()
})

// ---- #1608: every message of the turn is read, not only the last ----

// The turn as the transcript reader prints it: Dan's prompt, then Claude's messages, each record
// carrying the prompt's promptId as Claude Code writes it, Stop hook feedback included.
const prompt = (isOurs = false) => JSON.stringify({ type: 'user', promptId: 'p1', isOurs })
const wrote = (text: string) => JSON.stringify({ type: 'assistant', message: { content: [{ type: 'text', text }] } })
const DOWNBEAT_STEP = "One thing is still yours to do. In Settings, Venues, Carnegie Hall, click the × next to jbentley, then type ... and click Add. Tell me when it's done"
const DOWNBEAT_REFLECTION = 'The only thing still open is the Settings swap I described above'

// #1955: the two Pivot hand offs of 2026-10-30, each asking Dan to edit a local file and report back.
test('a file edit handed to Dan in prose blocks the turn end, and a file Claude edited itself does not (#1955)', withKit, async ($, on) => {
  world(on)
  await start($)
  expect((await turnStop($, 'Put allow or forbid in the third column and save, then tell me.')).block).toMatch(/mcp__manual-steps__steps\b/)
  const list = "1. On each word's line, after the number, type one of two words ...\n2. Save the file (Cmd+S).\n3. Tell me it's done."
  expect((await turnStop($, list)).block).toMatch(/mcp__manual-steps__steps\b/)
  expect((await turnStop($, 'I edited config.json and saved it; the tests pass.')).block).toBeUndefined()
})

test('a step in an earlier message of the turn blocks, though the last message is a reflection that names no step (#1608)', withKit, async ($, on) => {
  const reflection = 'I am least sure about the venue cache. Nothing else to add.'
  world(on, { turn: [prompt(), wrote(DOWNBEAT_STEP), prompt(), wrote(reflection)].join('\n') })
  await start($)
  // The reflection is written after another Stop hook blocked, so this chain of turn ends is active.
  const r = await turnStop($, reflection, true)
  expect(r.block).toMatch(/mcp__manual-steps__steps\b/)
})

test('the 2026-10-23 Downbeat turn blocks: the step second to last, the reflection last (#1608)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), wrote(DOWNBEAT_STEP), prompt(), wrote(DOWNBEAT_REFLECTION)].join('\n') })
  await start($)
  expect((await turnStop($, DOWNBEAT_REFLECTION, true)).block).toMatch(/steps tool/)
})

test('once this mod has blocked in a turn, it never blocks that turn again, so it cannot loop (#1608)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), wrote(DOWNBEAT_STEP), prompt(true), wrote('Nothing is left for Dan to do now.')].join('\n') })
  await start($)
  expect((await turnStop($, 'Nothing is left for Dan to do now.', true)).block).toBeUndefined()
})

// In a live session the turn is read from its transcript, and then only the mark stops a second hold:
// `stop_hook_active` is not consulted (review of 3677). The transcript reader calls a record this
// mod's own when its text holds one of the marks, so the ask's own words are what is tested here.
test('the ask for a command to type carries the once a turn mark, so a turn that holds it is never held again (#3652)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(TYPED_STEP)].join('\n') })
  await start($)
  const first = (await turnStop($, TYPED_STEP)).block ?? ''
  expect(first).toMatch(/`\/plan-council`/)
  expect(first.startsWith(PROSE_MARK)).toBe(true)
  // The feedback record as Claude Code writes it, judged as the reader judges it (hooks/turn.ts).
  const feedback = JSON.stringify({ type: 'user', promptId: 'p1', message: { role: 'user', content: `Stop hook feedback:\n${first}` } })
  const isOurs = [PROSE_MARK, PAGE_MARK].some(mark => feedback.includes(mark))
  expect(isOurs).toBe(true)
  w.turn = [prompt(), wrote(TYPED_STEP), prompt(isOurs), wrote('It is not on the card yet.')].join('\n')
  expect((await turnStop($, 'It is not on the card yet.')).block).toBeUndefined()
  // The control: a turn whose feedback record is another hook's is held, so the mark is what stops it.
  w.turn = [prompt(), wrote(TYPED_STEP), prompt(false), wrote('It is not on the card yet.')].join('\n')
  expect((await turnStop($, 'It is not on the card yet.')).block).toMatch(/`\/plan-council`/)
})

test('a step said in the turn before this one is not judged again (#1608)', withKit, async ($, on) => {
  const earlier = JSON.stringify({ type: 'user', promptId: 'p0', isOurs: false })
  world(on, { turn: [earlier, wrote(DOWNBEAT_STEP), prompt(), wrote('Merged #12 and the deploy is live.')].join('\n') })
  await start($)
  expect((await turnStop($, 'Merged #12 and the deploy is live.')).block).toBeUndefined()
})

test('a transcript that cannot be read is said in the log, and the last message alone is still judged (#1608)', withKit, async ($, on) => {
  const w = world(on, { turn: { fails: '/t: No such file or directory' } })
  await start($)
  expect((await turnStop($, PROSE_STEP)).block).toMatch(/steps tool/)
  expect(w.logs.some(l => /could not read this turn/.test(l) && l.includes('No such file or directory'))).toBe(true)
  // As before #1608, with nothing read the chain's next turn end is not blocked again.
  expect((await turnStop($, PROSE_STEP, true)).block).toBeUndefined()
})

// #3860: a read that did not finish is no longer passed in silence, since a refused call in the
// part never read would pass with it. The turn end is told once that the turn went unread.
test('output the engine cut short is said in the log and to the turn end, rather than read as the whole turn (#1608, #3860)', withKit, async ($, on) => {
  const w = world(on, { turn: 'truncated' })
  await start($)
  expect((await turnStop($, 'The tests pass.')).block).toMatch(/^Manual steps could not read this whole turn, /)
  expect(w.logs.some(l => /more than could be read whole/.test(l))).toBe(true)
})

// ---- #1811: a page of steps for Dan is published with a card, or with a plain word that none are his now ----

// Slate's "Regal changes for Marcia" (2026-10-27) in small: numbered things to do at a screen, ticks
// and Copy buttons. The report is shaped after the overnight reports: numbered facts and nothing to do.
const STEPS_PAGE = '<html><body><h1>Regal changes</h1><ol><li>Open the <b>Booking</b> journey.</li><li>Click the No exit of node 3.</li></ol><label><input type="checkbox"> Done</label><button class="cp">Copy</button></body></html>'
const REPORT_PAGE = '<html><body><h1>Overnight report</h1><ol><li>Merged #812.</li><li>#813 waits on CI.</li></ol></body></html>'
const PAGE = '/s/regal-changes.html'
const REPORT = '/s/overnight.html'
const publish = ($: Engine, file_path: string, extra: object = {}) => $.tool.call({ tool: 'Artifact', tool_use_id: 'a1', file_path, ...extra } as never)
const PUBLISHED = 'The page is up for Dan to work through.'

test('a page of steps published with no card is refused once, naming the page, the steps tool and the sentence that answers it (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  const r = await turnStop($, PUBLISHED)
  expect(r.block).toMatch(/^You published a page that gives Dan steps/)
  expect(r.block).toContain('regal-changes.html')
  expect(r.block).toMatch(/mcp__manual-steps__steps\b/)
  expect(r.block).toContain('None of these steps are yours to do now')
  // The same chain's next turn end is never refused again, whatever Claude did, so it cannot trap the turn.
  expect((await turnStop($, PUBLISHED, true)).block).toBeUndefined()
  // Nor is the turn after it, which published nothing.
  expect((await turnStop($, 'Merged #12.')).block).toBeUndefined()
})

test('a second end in the same turn passes when the transcript shows the page refusal already given (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE }, turn: [prompt(), wrote(PUBLISHED), prompt(true), wrote('Done.')].join('\n') })
  await start($)
  await publish($, PAGE)
  expect((await turnStop($, 'Done.', true)).block).toBeUndefined()
})

test('the same page published with a card pinned in the same turn passes, the card before the page or after it (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  await hand($, [step()])
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  await hand($, [step({ title: 'Purge the cache' })])
  await publish($, PAGE)
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
})

test('a report Dan only reads passes, and so does a published page whose steps are all already done on the card (#1811)', withKit, async ($, on) => {
  world(on, { files: { [REPORT]: REPORT_PAGE, [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, REPORT)
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  // The steps tool found every step done and pinned nothing: Claude checked, so the page is answered.
  await publish($, PAGE)
  await hand($, [step({ checked: 'already-done' })])
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
})

test('saying plainly that none of the steps are Dan\'s to do now passes, in the last message or an earlier one (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  expect((await turnStop($, 'The page is up. None of these steps are yours to do now: they wait on #3415 merging.')).block).toBeUndefined()
})

test('the plain sentence in an earlier message of the turn passes, read from the transcript (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE }, turn: [prompt(), wrote('None of these steps are yours to do now.'), prompt(), wrote('Done.')].join('\n') })
  await start($)
  await publish($, PAGE)
  expect((await turnStop($, 'Done.')).block).toBeUndefined()
})

test('the plain sentence also answers a step left in prose, so one acknowledgement satisfies both (#1811, L330)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), wrote(DOWNBEAT_STEP), prompt(), wrote('None of these steps are yours to do now.')].join('\n') })
  await start($)
  expect((await turnStop($, 'None of these steps are yours to do now.')).block).toBeUndefined()
})

test('a page republished while the card pinned for it still shows passes; once the card is finished it is asked again (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  expect((await turnStop($, PUBLISHED)).block).toMatch(/^You published a page/)
  // The refusal is answered in the chain's next step by pinning the card, which covers the page.
  await hand($, [step()])
  expect((await turnStop($, 'Pinned.', true)).block).toBeUndefined()
  // A later turn fixes a typo on the page and publishes it again: the card for it still shows.
  await publish($, PAGE)
  expect((await turnStop($, 'Fixed the typo.')).block).toBeUndefined()
  // Every step finished, the card is gone, and the page published again is asked about again.
  await call($, VERDICT, { step: 1, checked: 'checked' })
  await publish($, PAGE)
  expect((await turnStop($, PUBLISHED)).block).toMatch(/^You published a page/)
})

test('another card pinned later does not cover a page it was not pinned for (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE, '/s/other.html': STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  await hand($, [step()])
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  await publish($, '/s/other.html')
  expect((await turnStop($, PUBLISHED)).block).toContain('other.html')
})

test('only a publish that went through is judged: a read, a list, an asset upload and a refused publish are not (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE, '/s/REFUSED.html': STEPS_PAGE } })
  await start($)
  await publish($, PAGE, { action: 'read', url: 'https://claude.ai/code/artifact/a1' })
  await publish($, PAGE, { action: 'publish', url: 'https://claude.ai/code/artifact/a1', asset: true })
  await $.tool.call({ tool: 'Artifact', tool_use_id: 'a2', action: 'list' } as never)
  await publish($, '/s/REFUSED.html')
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
})

test('a page published in a turn that never reached its end is not judged in the next turn (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  // Esc: the turn ends with no Stop, and Dan's next prompt starts another.
  await turnStart($, 'something else', 'T2')
  expect((await turnStop($, 'Done.')).block).toBeUndefined()
})

test('a page that cannot be read is said in the log and refuses nothing (#1811)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await publish($, '/s/gone.html')
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  expect(w.logs.some(l => /could not read the page/.test(l) && l.includes('/s/gone.html'))).toBe(true)
})

test('a page published with a relative path is read from the session\'s folder (#1811)', withKit, async ($, on) => {
  world(on, { files: { [`${ROOT}/docs/steps.html`]: STEPS_PAGE } })
  await start($)
  await publish($, 'docs/steps.html')
  expect((await turnStop($, PUBLISHED)).block).toContain('steps.html')
})

test('a step in prose and a page of steps in one turn are one refusal, beside a block from beneath (#1811)', withKit, async ($, on) => {
  world(on, { files: { [PAGE]: STEPS_PAGE } }, {}, { STOP_BLOCK: 'Winding down is not finished.' })
  await start($)
  await publish($, PAGE)
  const r = await turnStop($, PROSE_STEP)
  expect(r.block).toMatch(/^Winding down is not finished\./)
  expect(r.block).toContain('Your reply leaves Dan a step in prose')
  expect(r.block).toContain('You published a page that gives Dan steps')
})

test('a -p run or the SDK never judges a published page (#1811)', withKit, async ($, on) => {
  const w = world(on, { files: { [PAGE]: STEPS_PAGE } })
  await $.session.start({ cwd: ROOT, surface: null, isInteractive: false } as never)
  await publish($, PAGE)
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  expect(w.logs).toEqual([])
})

test('the band says the card is waiting on Dan while any step is his to do, and clears once none is (#863, #1239)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  expect((await bandText($)).slice(0, 2)).toEqual(['Cloudflare WAF  waiting on you', '1. Turn on the WAF rule  [done-1]'])
  // Step 1 sent, step 2 is still Dan's to do, so the card still waits on him (#1239).
  await press($, 'done-1')
  expect(w.prompts).toEqual(['step 1 done'])
  expect((await bandText($))[0]).toBe('Cloudflare WAF  waiting on you')
  // Both sent: the card waits on Claude, not on Dan.
  await press($, 'done-2')
  expect((await bandText($))[0]).toBe('Cloudflare WAF')
  // A step not done is Dan's again.
  await call($, VERDICT, { step: 1, checked: 'not-done' })
  expect((await bandText($))[0]).toBe('Cloudflare WAF  waiting on you')
  await call($, VERDICT, { step: 1, checked: 'withdrawn' })
  await call($, VERDICT, { step: 2, checked: 'checked' })
  expect(await band($)).toBeUndefined()
})

// #872, Dan: "step 5 can't be done right now. you should only show me what can be done". The steps
// tool says a step goes on the card only when Dan can do it now, and a step pinned anyway comes off
// through steps_done as withdrawn, shown as taken off rather than done.
test('the steps tool asks only for steps Dan can do now; one waiting on something else stays in the issue', () => {
  expect(STEPS_DESCRIPTION).toMatch(/only a step Dan can do now/)
  expect(STEPS_DESCRIPTION).toMatch(/waiting on something else .*stays in the issue/)
  expect((VERDICT_INPUT.properties.checked as { enum: string[] }).enum).toContain('withdrawn')
})

test('steps_done withdrawn takes a pinned step off the card as not done, and the card moves on', withKit, async ($, on) => {
  world(on)
  await start($)
  await hand($, [step(), step({ title: 'Watch the next merge' })])
  expect(await call($, VERDICT, { step: 2, checked: 'withdrawn' })).toMatch(/^Step 2 recorded/)
  expect(await bandText($)).toEqual([
    'Cloudflare WAF  waiting on you',
    '1. Turn on the WAF rule  [done-1]',
    'Where: [open-link-1]  [copy-link-1]', 'https://dash.cloudflare.com/waf',
    DIVIDER,
    expect.stringMatching(/^2\. Watch the next merge  taken off on [A-Z][a-z]{2} \d{1,2} at \d{1,2}:\d{2} [AP]M, not done$/),
  ])
  expect(await call($, VERDICT, { step: 1, checked: 'withdrawn' })).toMatch(/card is gone/)
  expect(await band($)).toBeUndefined()
})

// #886: "step 2 done" on a three step card with step 1 open was recorded as steps 1 and 2, and the
// card said Dan installed a checker he never touched. Only the open step takes a verdict.
test('"step 2 done" with step 1 open is refused with the ask, and nothing is recorded (#886)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step({ title: 'Pull' }), step({ title: 'Install the checker' }), step({ title: 'Run the check' })])
  for (const checked of ['per-you', 'checked'])
    expect(await call($, VERDICT, { step: 2, checked })).toMatch(/^refused: Step 2 \(Install the checker\) is not the open step; step 1 \(Pull\) is\. .*Ask Dan which step he means/)
  expect(stored(w.mem)?.steps.map(s => s.finished ?? null)).toEqual([null, null, null])
  expect((await bandText($))[1]).toBe('1. Pull  [done-1]')
  // The open one takes it.
  expect(await call($, VERDICT, { step: 1, checked: 'per-you' })).toMatch(/^Step 1 recorded; step 2 of 3 is next/)
})

// #886: steps Claude recorded on Dan's word turned grey, and he read them as done days ago.
test('a step recorded per you, with no Done pressed, is labelled so with its time, and is not grey (#886)', withKit, async ($, on) => {
  mock.clock(on, { now: Date.UTC(2026, 9, 7, 16, 0) })
  const w = world(on, {}, {}, { TZ: 'America/New_York' })
  await start($)
  await hand($, [step({ checked: 'cannot-check' }), step({ title: 'Purge the cache' })])
  await call($, VERDICT, { step: 1, checked: 'per-you' })
  const how = words(await band($))[1]
  expect(how?.[0]).toEqual({ text: '1. Turn on the WAF rule', strikethrough: true })
  expect(how?.[1]).toEqual({ text: '  done, per you, recorded on Oct 7 at 12:00 PM' })
  expect(stored(w.mem)?.steps[0]).toMatchObject({ finished: 'per-you', finishedAt: Date.UTC(2026, 9, 7, 16, 0) })
})

test('a step finished in an earlier session shows its age and is grey, on the held card and once pinned again (#886)', withKit, async ($, on) => {
  const NOW = Date.UTC(2026, 9, 7, 16, 0)
  mock.clock(on, { now: NOW })
  const card: StepsCard = {
    heading: 'Chrome sign out',
    steps: [
      { title: 'Sign out', url: 'https://a.example', finished: 'per-you', finishedAt: NOW - 3 * 86_400_000 },
      { title: 'Sign in again', url: 'https://b.example' },
    ],
  }
  // Tokyo, nine hours ahead: Oct 4 at 16:00 there is Oct 5 at 1:00 AM, so the zone is the one set.
  const w = world(on, {}, { [`card:${ROOT}`]: card }, { TZ: 'Asia/Tokyo' })
  await start($)
  await slashSteps($, w.w)
  const held = words(await paneShown($)).map(l => l.map(p => (p.text as string) ?? '').join(''))
  expect(held?.[1]).toBe('1. Sign out  done, per you, in an earlier session on Oct 5 at 1:00 AM')
  expect(words(await paneShown($))[1]?.[1]).toMatchObject({ dim: true })
  // The pane draws the same divider between the steps as the band (#1263).
  expect((await paneShown($))?.lines[2]).toEqual({ divider: true })
  await hand($, [step({ title: 'Sign out', url: 'https://a.example', checked: 'already-done' }), step({ title: 'Sign in again', url: 'https://b.example' })], 'Chrome sign out')
  const shown = words((await paneShown($)) ?? (await band($)))
  expect(shown[1]?.map(p => p.text).join('')).toBe('1. Sign out  done, per you, in an earlier session on Oct 5 at 1:00 AM')
})

// ---- A step another mod hands the card (#1107) ----
// Scope modes pins sleep mode's morning reminder through this noun at /sleep, and takes it off by its
// title once the morning review has happened, whichever step is open then.
// Another mod calling the noun, standing in as scope modes does: a call to AddStep or FinishStep asks
// the noun from its own hook, where every mod's noun is reachable, and answers with what it said, or
// with what it threw.
const caller: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('tool.call', async ($, e, next) => {
      const tool = String(e.tool)
      // The card as manual steps holds it in the session's state, which no surface draws while held.
      if (tool === 'HeldCard') {
        const card = (await $.state.get({ plugin: 'manual-steps', key: 'card' } as never)).value ?? null
        return { result: card, text: JSON.stringify(card) } as never
      }
      if (tool !== 'AddStep' && tool !== 'FinishStep' && tool !== 'WithdrawStep') return next(e)
      const input = (e as unknown as { input: object }).input
      try {
        const r = tool === 'AddStep' ? await $.manualSteps.add(input as never) : tool === 'FinishStep' ? await $.manualSteps.finish(input as never) : await $.manualSteps.withdraw(input as never)
        return { result: r, text: JSON.stringify(r) } as never
      } catch (err) {
        return { deny: `threw: ${String((err as Error)?.message ?? err)}` }
      }
    })
    on('command.run', { command: 'press' }, async ($, e) => ({ text: String((await $.modkit.press({ element: String(e.args), surface: 'terminal', how: 'command' } as never)).isAnswered) }))
  },
}
const withCaller = { plugins: [modKit, caller] }
const MORNING = { title: "When you are up: review the night's proposed issues (2026-10-12)", location: "This Mac, in the session where you say I'm up or type /wake", clicks: ["Say I'm up, or type /wake", 'Answer the pickers'] }
const askNoun = async ($: Engine, tool: string, input: object) => {
  const r = (await $.tool.call({ tool, tool_use_id: 'n1', input } as never)) as { deny?: string; text?: string }
  if (r.deny !== undefined) throw new Error(r.deny)
  return JSON.parse(r.text ?? 'null') as unknown
}
const addStep = ($: Engine, s: object = MORNING) => askNoun($, 'AddStep', { heading: 'The morning after sleep mode', step: s })
const finishStep = ($: Engine, title = MORNING.title) => askNoun($, 'FinishStep', { title })

test('another mod adds a step: a card of its own when none is pinned, shown as a new card is and kept for the next session (#1107)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  expect(await addStep($)).toEqual({ isShown: true })
  const text = await bandText($)
  expect(text[0]).toMatch(/^The morning after sleep mode/)
  expect(text[1]).toBe(`1. ${MORNING.title}  [done-1]`)
  expect(stored(w.mem)?.steps).toEqual([{ title: MORNING.title, location: MORNING.location, clicks: MORNING.clicks, isAdded: true, pinnedBy: 's1' }])
})

test('a step added to a card already pinned goes at its end, under its heading, and never twice (#1107)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  expect(await addStep($)).toEqual({ isShown: true })
  expect(await addStep($)).toEqual({ isShown: true })
  expect(stored(w.mem)?.heading).toBe('Cloudflare WAF')
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Turn on the WAF rule', MORNING.title])
})

// #1239 lessons review: every step shows at once, so a step another mod adds can say what it needs too.
test('a step another mod adds can say what it needs from an earlier one, drawn as the steps tool draws it (#1239)', withCaller, async ($, on) => {
  world(on)
  await start($)
  await hand($, [step()])
  expect(await addStep($, { ...MORNING, needs: 'the review the night left' })).toEqual({ isShown: true })
  const text = await bandText($)
  expect(text[text.findIndex(t => t.startsWith(`2. ${MORNING.title}`)) + 1]).toBe('Needs: the review the night left')
})

test('finish takes the step off by its title, whichever step is open, said as checked; one not there finishes nothing (#1107)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  await addStep($)
  expect(await finishStep($)).toEqual({ isFinished: true })
  expect(stored(w.mem)?.steps[1]).toMatchObject({ title: MORNING.title, finished: 'checked' })
  // The open step is still the first, with its Done.
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  expect(await finishStep($)).toEqual({ isFinished: false })
  expect(await finishStep($, 'No such step')).toEqual({ isFinished: false })
  // The last unfinished step taken off takes the card with it.
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toBe('Every step is finished, so the card is gone.')
  expect(stored(w.mem)).toBeUndefined()
})

test('a later pin through the steps tool keeps a step another mod added, at its end, unless it names it (#1107 lessons review)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await addStep($)
  // Pinning replaces the card, but the reminder is not Claude's to drop.
  await hand($, [step()])
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Turn on the WAF rule', MORNING.title])
  expect(stored(w.mem)?.heading).toBe('Cloudflare WAF')
  // Pinned again naming it, it is not listed twice.
  await hand($, [step(), step({ title: MORNING.title, url: undefined, location: MORNING.location })])
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Turn on the WAF rule', MORNING.title])
  // Taken off, it is not brought back by the next pin.
  await finishStep($)
  await hand($, [step({ title: 'Purge the cache' })])
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Purge the cache'])
})

test('the only step taken off takes the card away (#1107)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await addStep($)
  expect(await finishStep($)).toEqual({ isFinished: true })
  expect(await band($)).toBeUndefined()
  expect(stored(w.mem)).toBeUndefined()
})

// #3770: the close this session card, pinned by the goal box through the noun. Its one step is for
// this session alone (never kept for the next, where the session it names is gone), has no Done
// (closing the session is the step, and a press would start a turn), and is taken off as withdrawn,
// never as done, the moment the session works again.
const CLOSE = { title: 'Close this session if you have nothing more for it', location: 'The Terminal tab showing this session', clicks: ['Type /exit and press Return', 'Or close the tab'], sessionOnly: true, noDone: true }
const addClose = ($: Engine, s: object = CLOSE) => askNoun($, 'AddStep', { heading: 'Nothing is running or waiting in this session', step: s })
const withdrawStep = ($: Engine, title = CLOSE.title) => askNoun($, 'WithdrawStep', { title })

test('a session only step is shown with no Done and no "waiting on you", and is never kept for the next session (#3770)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  expect(await addClose($)).toEqual({ isShown: true })
  const text = await bandText($)
  expect(text[0]).toBe('Nothing is running or waiting in this session')
  expect(text[1]).toBe(`1. ${CLOSE.title}`)
  expect(text.join('\n')).not.toMatch(/done-1|waiting on you/)
  expect(text.join('\n')).toMatch(/Type \/exit and press Return/)
  // Nothing written for the next session in this project.
  expect(stored(w.mem)).toBeUndefined()
  // Beside a step that is kept, only that one is kept.
  await addStep($)
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual([MORNING.title])
})

test('withdraw takes a step off as withdrawn, never as done; the only one takes the card away; one not there withdraws nothing (#3770)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await addClose($)
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  expect(await band($)).toBeUndefined()
  expect(await withdrawStep($)).toEqual({ isWithdrawn: false })
  // On a card with another step, it stays drawn as taken off, not done.
  await hand($, [step()])
  await addClose($)
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  const text = await bandText($)
  expect(text.find(t => t.startsWith(`2. ${CLOSE.title}`))).toMatch(/taken off\b.*, not done$/)
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Turn on the WAF rule'])
})

// #3770, reopened: the close this session card waits only for steps this session itself pinned
// (Dan, 2026-11-26: "Only that session's own steps"), so each step records the session that pinned
// it, and the store keeps that for the sessions that carry the step in later.
const owners = (mem: Record<string, unknown>) => stored(mem)?.steps.map(s => [s.title, s.pinnedBy])

test('a step pinned through the steps tool, and one another mod adds, each record this session as the one that pinned it, in the store too (#3770)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  await addStep($)
  expect(owners(w.mem)).toEqual([
    ['Turn on the WAF rule', 's1'],
    [MORNING.title, 's1'],
  ])
  // Pinned again by the same session, with a new step beside it: each is still this session's.
  await hand($, [step(), step({ title: 'Purge the cache', url: 'https://b.example' })])
  expect(owners(w.mem)).toEqual([
    ['Turn on the WAF rule', 's1'],
    ['Purge the cache', 's1'],
    [MORNING.title, 's1'],
  ])
})

test("steps carried in from an earlier session keep the session that pinned them, and one kept before a step recorded it is marked as an earlier session's; pinned again here after the check each keeps its first session, and only a new step is this session's (#3770)", withCaller, async ($, on) => {
  const card: StepsCard = {
    heading: 'Kept',
    steps: [
      { title: 'Rotate the key', url: 'https://a.example', pinnedBy: 's0' },
      { title: 'Renew the certificate', url: 'https://b.example' },
    ],
  }
  const w = world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  // Held, with a step another mod adds here beside them: the store shows whose each is.
  expect(await addStep($)).toMatchObject({ isShown: false })
  expect(owners(w.mem)).toEqual([
    ['Rotate the key', 's0'],
    ['Renew the certificate', 'an earlier session'],
    [MORNING.title, 's1'],
  ])
  // Checked and pinned again by this session, as the carried note asks, with one new step.
  await hand($, [step({ title: 'Rotate the key', url: 'https://a.example' }), step({ title: 'Renew the certificate', url: 'https://b.example' }), step({ title: 'Purge the cache', url: 'https://c.example' })], 'Kept')
  expect(owners(w.mem)).toEqual([
    ['Rotate the key', 's0'],
    ['Renew the certificate', 'an earlier session'],
    ['Purge the cache', 's1'],
    [MORNING.title, 's1'],
  ])
})

test('a session whose id cannot be read records no session on the steps it pins, never a made up one (#3770)', withCaller, async ($, on) => {
  const w = world(on, { sessionFails: true })
  await start($)
  await hand($, [step()])
  await addStep($)
  expect(owners(w.mem)).toEqual([
    ['Turn on the WAF rule', undefined],
    [MORNING.title, undefined],
  ])
  expect(w.logs.join('\n')).toMatch(/could not read this session's id/)
})

test('a card carried from an earlier session takes the step but stays held, and says so (#1107)', withCaller, async ($, on) => {
  const card: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  const w = world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  expect(await addStep($)).toEqual({ isShown: false, held: 'unchecked', reason: 'the steps carried from an earlier session are held until Claude checks them again' })
  expect(await band($)).toBeUndefined()
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Purge the cache', MORNING.title])
  // Taken off a held card too, so a review done elsewhere never leaves it behind.
  expect(await finishStep($)).toEqual({ isFinished: true })
  expect(stored(w.mem)?.steps.map(s => [s.title, s.finished])).toEqual([
    ['Purge the cache', undefined],
    [MORNING.title, 'checked'],
  ])
})

// #3817: what the goal box does to a held card, driven through the noun as it drives it. At each
// quiet turn end it adds its close step, is answered held, and takes the step back; then the
// session pins the carried steps. The close card can follow only for steps that stay the earlier
// session's, which they do when pinned under the title and the link or location they were kept
// with. One pinned under another title, or with a link where it was kept with a location, becomes
// this session's own step, which the goal box counts as one Dan still has to do. Its prompt tells
// the session to keep them (tests/test-close-card-carried-reason.sh holds the two together).
test("a held card the goal box adds its close step to and takes it back from, twice, and the session then pins: a step pinned as it was kept stays the earlier session's, one reworded or given a link for its location becomes this session's, and no taken back step comes along (#3817)", withCaller, async ($, on) => {
  const card: StepsCard = {
    heading: 'Kept',
    steps: [
      { title: 'Rotate the key', url: 'https://a.example', pinnedBy: 's0' },
      { title: 'Renew the certificate', location: 'The certificates page', pinnedBy: 's0' },
      { title: 'Purge the cache', url: 'https://c.example', pinnedBy: 's0' },
    ],
  }
  const w = world(on, {}, { [`card:${ROOT}`]: card })
  await start($)
  for (let i = 0; i < 2; i++) {
    expect(await addClose($)).toEqual({ isShown: false, held: 'unchecked', reason: 'the steps carried from an earlier session are held until Claude checks them again' })
    expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  }
  expect(await band($)).toBeUndefined()
  // The close step is for this session alone, so the kept steps are still the three carried in.
  const kept = [
    ['Rotate the key', 's0'],
    ['Renew the certificate', 's0'],
    ['Purge the cache', 's0'],
  ]
  expect(owners(w.mem)).toEqual(kept)
  await hand($, [step({ title: 'Rotate the key', url: 'https://a.example' }), step({ title: 'Renew the certificate', url: 'https://certs.example' }), step({ title: 'Purge the CDN cache', url: 'https://c.example' })], 'Kept')
  expect(owners(w.mem)).toEqual([
    ['Rotate the key', 's0'],
    ['Renew the certificate', 's1'],
    ['Purge the CDN cache', 's1'],
  ])
  // Shown now, with neither of the two close steps taken back while it was held.
  expect((await bandText($)).join('\n')).not.toContain(CLOSE.title)
  expect(await addClose($)).toEqual({ isShown: true })
})

// #3817 (Dan, 2026-11-27, by picker: "Ask only if unchecked"). A card is held for one of two
// reasons: its steps were carried from an earlier session and nobody has checked them, or this
// session pinned it while Dan was away. A mod adding a step is told which by a value, `held`,
// beside the reason's words, so the goal box asks the session to check only in the first case.
// Scope modes stands in for both of its parts here: Dan away or home, and the caller of the noun.
// Each stand in above takes its name, so the two cannot be loaded together, and a stand in is
// loaded from its own register alone, so the hooks of both are written out again in this one.
const awayCaller: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const hold = async ({ label, prompt }: { label: string; prompt: string }) => {
        if ((await built.env.get('AWAY')) !== '1') return { isHeld: false }
        built.ui.toast(`held: ${label} | ${prompt}`)
        return { isHeld: true }
      }
      return { ...built, scopeModes: { hold } }
    })
    on('tool.call', async ($, e, next) => {
      const tool = String(e.tool)
      if (tool !== 'AddStep' && tool !== 'WithdrawStep') return next(e)
      const input = (e as unknown as { input: object }).input
      try {
        const r = tool === 'AddStep' ? await $.manualSteps.add(input as never) : await $.manualSteps.withdraw(input as never)
        return { result: r, text: JSON.stringify(r) } as never
      } catch (err) {
        return { deny: `threw: ${String((err as Error)?.message ?? err)}` }
      }
    })
  },
}
const withAwayCaller = { plugins: [modKit, awayCaller] }
const KEPT: StepsCard = {
  heading: 'Kept',
  steps: [
    { title: 'Rotate the key', url: 'https://a.example', pinnedBy: 's0' },
    { title: 'Renew the certificate', location: 'The certificates page', pinnedBy: 's0' },
  ],
}
// The session's check: each kept step pinned under the title and the link or location it had.
const pinKept = ($: Engine) =>
  hand($, [{ title: 'Rotate the key', url: 'https://a.example', checked: 'not-done' }, { title: 'Renew the certificate', location: 'The certificates page', checked: 'not-done' }], 'Kept')
type Added = { isShown: boolean; held?: string; reason?: string }

test('carried steps nobody has checked and a card held because Dan is away answer an added step by two values and in two sentences: unchecked until this session pins the carried steps, away from then for as long as the card is held, and shown once he is home and they are pinned again (#3817)', withAwayCaller, async ($, on) => {
  const env: Record<string, string> = { AWAY: '1' }
  const w = world(on, {}, { [`card:${ROOT}`]: KEPT }, env)
  await start($)
  const unchecked = (await addClose($)) as Added
  expect(unchecked).toEqual({ isShown: false, held: 'unchecked', reason: 'the steps carried from an earlier session are held until Claude checks them again' })
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  // The session checks the carried steps and pins them as they were kept. Dan is away, so the
  // card is held for him.
  expect(await pinKept($)).toMatch(/Dan is away/)
  const away = (await addClose($)) as Added
  expect(away).toEqual({ isShown: false, held: 'away', reason: 'the steps this session pinned while Dan was away or asleep are held until they are pinned again once he is home and awake' })
  // Two answers, never one: a caller that acts on the first must not act on the second.
  expect(away.held).not.toBe(unchecked.held)
  expect(away.reason).not.toBe(unchecked.reason)
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  // Added again, as at the quiet end of his next request: nothing has changed, so the same answer.
  expect(await addClose($)).toEqual(away)
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  expect(await band($)).toBeUndefined()
  // They stay the earlier session's steps, and the store keeps no mark of this session's check.
  expect(owners(w.mem)).toEqual([
    ['Rotate the key', 's0'],
    ['Renew the certificate', 's0'],
  ])
  expect(stored(w.mem)).not.toHaveProperty('isPinnedAway')
  expect(stored(w.mem)).not.toHaveProperty('isCarried')
  // Home again and pinned once more: the card shows, and a step added to it shows with it.
  env.AWAY = ''
  expect(await pinKept($)).toMatch(/step 1 of 2 is next/)
  expect(await addClose($)).toEqual({ isShown: true })
})

test('whether this session has checked its carried steps is never read from the store: a kept card carrying the mark is unchecked at the next session start (#3817)', withAwayCaller, async ($, on) => {
  world(on, {}, { [`card:${ROOT}`]: { ...KEPT, isPinnedAway: true } }, { AWAY: '1' })
  await start($)
  expect(await addClose($)).toMatchObject({ isShown: false, held: 'unchecked' })
})

// #3817: the store's entry is the folder's, shared by every session started in it, and a session
// holds only the copy it read at its start. A change that alters nothing of what is kept must write
// nothing, or that old copy replaces what another session has kept since.
const FOLDER = `card:${ROOT}`
const THEIRS: StepsCard = {
  heading: 'Kept',
  steps: [
    { title: 'Renew the certificate', location: 'The certificates page', pinnedBy: 's0' },
    { title: 'Purge the cache', url: 'https://c.example', pinnedBy: 's2' },
  ],
}

test('a held card the goal box adds its close step to and takes it back from, twice, writes nothing to the store: a step another session in this folder has marked done since stays done, and a step it added stays kept (#3817)', withCaller, async ($, on) => {
  const w = world(on, {}, { [FOLDER]: KEPT })
  await start($)
  // Another session in this folder checks the same kept steps: one found done, and one new step.
  w.mem[FOLDER] = THEIRS
  for (let i = 0; i < 2; i++) {
    expect(await addClose($)).toMatchObject({ isShown: false, held: 'unchecked' })
    expect(w.mem[FOLDER]).toEqual(THEIRS)
    expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
    expect(w.mem[FOLDER]).toEqual(THEIRS)
  }
})

test('a step for this session alone, shown and then taken back in a session with no steps of its own, leaves what another session kept for this folder in the store (#3817)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  w.mem[FOLDER] = THEIRS
  expect(await addClose($)).toEqual({ isShown: true })
  expect(w.mem[FOLDER]).toEqual(THEIRS)
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  expect(w.mem[FOLDER]).toEqual(THEIRS)
})

test('steps pinned through the steps tool are always kept, the same steps pinned a second time included, since a pin is what this session found left to do (#3817)', withCaller, async ($, on) => {
  const w = world(on)
  await start($)
  await pinKept($)
  const pinned = stored(w.mem)
  expect(pinned?.steps.map(s => s.title)).toEqual(['Rotate the key', 'Renew the certificate'])
  // Another session found them all done, which removes the folder's entry.
  delete w.mem[FOLDER]
  await pinKept($)
  expect(stored(w.mem)).toEqual(pinned)
})

test('a close step taken back from a held card leaves the card as it was, however many times it is added and taken back (#3817)', withCaller, async ($, on) => {
  world(on, {}, { [FOLDER]: KEPT })
  await start($)
  const before = await askNoun($, 'HeldCard', {})
  for (let i = 0; i < 3; i++) {
    await addClose($)
    expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  }
  expect(await askNoun($, 'HeldCard', {})).toEqual(before)
  expect((before as StepsCard).steps.map(s => s.title)).toEqual(['Rotate the key', 'Renew the certificate'])
})

test('steps this session pins for the first time while Dan is away are held for him too, and a step added says away, never unchecked (#3817)', withAwayCaller, async ($, on) => {
  world(on, {}, {}, { AWAY: '1' })
  await start($)
  expect(await hand($, [step()])).toMatch(/Dan is away/)
  expect(await addStep($)).toMatchObject({ isShown: false, held: 'away' })
})

test('nothing is added where nobody is at the prompt, and a step with no place is refused loudly (#1107)', withCaller, async ($, on) => {
  world(on)
  await $.session.start({ cwd: ROOT, surface: null, isInteractive: false } as never)
  expect(await addStep($)).toEqual({ isShown: false, reason: 'this session has nobody at its prompt' })
  await start($)
  const thrown = await addStep($, { title: 'Somewhere' }).then(() => 'did not throw', (err: unknown) => String(err))
  expect(thrown).toMatch(/Step 1 \(Somewhere\) has no link or exact location/)
})

test('steps_done says only the open step takes a verdict, and to ask Dan which step he means (#886)', () => {
  expect(VERDICT_DESCRIPTION).toMatch(/only the open step/i)
  expect(VERDICT_DESCRIPTION).toMatch(/ask Dan which step he means/)
})

// ---- A pinned card tells Dan off screen (#1245) ----
// On 2026-10-16 a card was pinned after a deploy finished and Dan did not know it was up. The goal
// tracker, standing in: its noun is the one notifier for a session waiting on Dan, silent while the
// Mac is asleep (its own suite proves that). Here each notification is a toast the test reads;
// GOAL_NOTIFY=unsent answers as the real one does while asleep, and =throws as one that broke.
const goalTracker: { name: string; register: Register } = {
  name: 'goal-tracker',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return {
        ...built,
        goalTracker: {
          waitingOnYou: async ({ message }: { message: string }) => {
            const how = await built.env.get('GOAL_NOTIFY')
            if (how === 'throws') throw new Error('the notifier could not be reached')
            if (how === 'unsent') return { isSent: false as const, reason: 'the Mac is asleep (sleep mode)' }
            built.ui.toast(`notified: ${message}`)
            return { isSent: true as const }
          },
        },
      }
    })
  },
}
const notified = (toasts: string[]) => toasts.filter(t => t.startsWith('notified: ')).map(t => t.slice('notified: '.length))

test('a pin with a step Dan can do now notifies him once, naming the card and its next step (#1245)', { plugins: [modKit, goalTracker] }, async ($, on) => {
  const w = world(on)
  await start($)
  const out = await hand($, [step({ checked: 'already-done', title: 'Made the token' }), step({ title: 'Save it' })])
  expect(out).toBe('Pinned "Cloudflare WAF": step 2 of 2 is next.')
  expect(notified(w.toasts)).toEqual(['"Cloudflare WAF" is pinned. Next, step 2 of 2: Save it'])
})

test('a pin whose every step is already done notifies nothing (#1245)', { plugins: [modKit, goalTracker] }, async ($, on) => {
  const w = world(on)
  await start($)
  expect(await hand($, [step({ checked: 'already-done' })])).toMatch(/already done, so nothing was pinned/)
  expect(notified(w.toasts)).toEqual([])
})

// #1281: a scope modes loaded in this session whose copy lacks hold (a mod reloaded before the one it
// depends on keeps the older copy, measured on 2.1.302) holds nothing, so the card is shown as at
// home, and Dan is told once, by the one sentence naming the skew and its remedy.
const olderScopeModes: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, scopeModes: { isAway: async () => false } }
    })
  },
}
test('a scope modes whose loaded copy lacks hold shows the card, and Dan is told the skew once (#1281)', { plugins: [modKit, olderScopeModes] }, async ($, on) => {
  const w = world(on)
  await start($)
  expect(await hand($, [step()])).not.toMatch(/Dan is away/)
  await hand($, [step()])
  expect(w.toasts.filter(t => t.includes('out of step'))).toEqual([
    'manual-steps and scope-modes are out of step in this session: the scope-modes loaded here has no hold, which manual-steps needs, so a mod was updated after this session loaded it. A new session loads them together.',
  ])
})

test('steps held while Dan is away notify nothing on the Mac (#1245, #621)', { plugins: [modKit, scopeModes, goalTracker] }, async ($, on) => {
  const w = world(on, {}, {}, { AWAY: '1' })
  await start($)
  expect(await hand($, [step()])).toMatch(/Dan is away/)
  expect(notified(w.toasts)).toEqual([])
})

test('a notification that was not sent leaves the card pinned and tells Claude why (#1245)', { plugins: [modKit, goalTracker] }, async ($, on) => {
  const env: Record<string, string> = { GOAL_NOTIFY: 'unsent' }
  world(on, {}, {}, env)
  await start($)
  expect(await hand($, [step()])).toBe('Pinned "Cloudflare WAF": step 1 of 1 is next. Dan was not notified: the Mac is asleep (sleep mode).')
  expect((await bandText($))[1]).toBe('1. Turn on the WAF rule  [done-1]')
  env.GOAL_NOTIFY = 'throws'
  expect(await hand($, [step()])).toMatch(/^Pinned "Cloudflare WAF": step 1 of 1 is next\. Dan was not notified: .*the notifier could not be reached/)
})

test('without the goal tracker loaded the card is pinned and Claude is told Dan was not notified (#1245)', withKit, async ($, on) => {
  world(on)
  await start($)
  expect(await hand($, [step()])).toBe('Pinned "Cloudflare WAF": step 1 of 1 is next. Dan was not notified: the goal tracker mod, which sends the notifications, is not loaded.')
})

// ---- Every step open at once, each with its own Done (#1239) ----
// On 2026-10-15 Dan pressed Done on step 1 of three and the session took five minutes to read it;
// steps 2 and 3 showed only their titles, with no Done, so he could not get ahead on them. His words:
// "we should have all steps open so I can complete them while I'm waiting if needed and each should
// have it's own done button".
const three = () => [
  step({ title: 'Make the password', url: undefined, location: '1Password, the Private vault' }),
  step({ title: 'Create the user', url: 'https://supabase.com/dashboard/project/x/auth/users', needs: 'the password made in step 1' }),
  step({ title: 'Give the Worker the password', url: 'https://dash.cloudflare.com/workers/x/settings', needs: 'the password made in step 1' }),
]
const stepLines = async ($: Engine) => (await bandText($)).filter(t => /^\d\. /.test(t))

test('a card with three steps shows all three open, each with Done, before any is pressed (#1239)', withKit, async ($, on) => {
  world(on)
  await start($)
  await hand($, three(), 'Partners page monitor')
  expect(await bandText($)).toEqual([
    'Partners page monitor  waiting on you',
    '1. Make the password  [done-1]',
    'Where: 1Password, the Private vault',
    DIVIDER,
    '2. Create the user  [done-2]',
    'Needs: the password made in step 1',
    'Where: [open-link-2]  [copy-link-2]',
    'https://supabase.com/dashboard/project/x/auth/users',
    DIVIDER,
    '3. Give the Worker the password  [done-3]',
    'Needs: the password made in step 1',
    'Where: [open-link-3]  [copy-link-3]',
    'https://dash.cloudflare.com/workers/x/settings',
  ])
})

test('Done on step 3 while step 2 is unfinished marks step 3 sent, and Claude is told to ask whether every earlier step is done before recording any (#1239)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, three())
  await press($, 'done-1')
  await press($, 'done-3')
  expect(w.prompts).toEqual(['step 1 done', 'step 3 done'])
  expect(await stepLines($)).toEqual(['1. Make the password  sent', '2. Create the user  [done-2]', '3. Give the Worker the password  sent'])
  expect(await call($, VERDICT, { step: 1, checked: 'per-you' })).toMatch(/^Step 1 recorded; step 2 of 3 is next/)
  // Step 3's verdict, with step 2 not finished: refused, with the ask, and nothing recorded.
  expect(await call($, VERDICT, { step: 3, checked: 'per-you' })).toMatch(
    /^refused: Dan pressed Done on step 3 \(Give the Worker the password\) while step 2 \(Create the user\) is not finished\. Record nothing yet: ask Dan whether every step before step 3 is done/,
  )
  expect(stored(w.mem)?.steps.map(s => s.finished ?? null)).toEqual(['per-you', null, null])
  // Dan says yes: recorded in order, the pressed one still reading as his press.
  expect(await call($, VERDICT, { step: 2, checked: 'per-you' })).toMatch(/^Step 2 recorded; step 3 of 3 is next/)
  expect(await call($, VERDICT, { step: 3, checked: 'per-you' })).toMatch(/every step is finished/i)
})

test('two steps sent at once each wait on Claude, and each Done comes back on its own when its turn ends unanswered (#1239)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, three())
  await press($, 'done-1')
  await press($, 'done-2')
  expect(w.prompts).toEqual(['step 1 done', 'step 2 done'])
  // A sent step draws no Done, so it cannot be sent twice.
  expect((await stepLines($))[1]).toBe('2. Create the user  sent')
  // Step 3 is still Dan's to do, so the card still waits on him.
  expect((await bandText($))[0]).toBe('Cloudflare WAF  waiting on you')
  await turnStart($, 'step 1 done', 'T1')
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/step 2 of 3 is next/)
  await turnEnd($, 'T1')
  // Step 2's turn ends with no verdict: its Done comes back, said once.
  await turnStart($, 'step 2 done', 'T2')
  await turnEnd($, 'T2')
  expect((await stepLines($))[1]).toBe('2. Create the user  [done-2]')
  expect(w.toasts).toEqual(['Claude did not say whether step 2 took. Press Done to ask again.'])
})

test('Done on a later step whose turn ends unrecorded, with an earlier step unfinished, comes back saying it waits for that step (#1239)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, three())
  await press($, 'done-3')
  await turnStart($, 'step 3 done', 'T3')
  expect(await call($, VERDICT, { step: 3, checked: 'per-you' })).toMatch(/^refused: Dan pressed Done on step 3/)
  await turnEnd($, 'T3')
  expect((await stepLines($))[2]).toBe('3. Give the Worker the password  [done-3]')
  expect(w.toasts).toEqual(['Step 3 is not recorded until every step before it is done. Press its Done again once they are.'])
})

test('Copy, Copy link and Open on a later step act on that step, not the first (#1239)', withKit, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache', url: 'https://dash.cloudflare.com/cache', value: 'everything' })])
  await press($, 'copy-link-2')
  await press($, 'copy-2')
  await press($, 'open-link-2')
  expect(w.copies).toEqual(['https://dash.cloudflare.com/cache', 'everything'])
  expect(w.runs.map(r => r.argv)).toEqual([['/usr/bin/open', 'https://dash.cloudflare.com/cache']])
  expect(w.toasts).toEqual(['Copied the link for step 2.', 'Copied the value for step 2.', 'Opened the link for step 2 in your browser.'])
})

test('the tools say every step is open with its own Done, ask what a step needs from an earlier one, and record in order (#1239)', () => {
  expect(STEPS_DESCRIPTION).toMatch(/needs/)
  expect(VERDICT_DESCRIPTION).toMatch(/ask Dan whether every earlier step is done/i)
})

// #2437: a mod's $.prompt.submit waits until the session is idle, and a running turn never takes it
// in (measured on Claude Code 2.1.319: a plugin's queued prompt ran only after the turn ended, while
// a tool.call hook's context reached the turn's very next request). Under a long /goal turn a Done
// waited an hour. So a Done pressed mid turn rides on the turn's next tool result instead, and the
// "step N done" prompt is sent at the turn's end only when the turn never recorded the step.
type ToolCalls = { tool: { call: (e: object) => Promise<{ context?: readonly string[]; deny?: string }> } }
// The engine's Read beneath the mod (the kit stand-in answers Bash itself), registered with the world, before the test first calls $.
const busyWorld = (on: On) => {
  const w = world(on)
  on('tool.call', { tool: 'Read' }, () => ({ result: 'ok' }) as never)
  // A held Done goes off the turn end's hook, on the clock, so a test settles it.
  return { ...w, clock: mock.clock(on, { now: 0 }) }
}
let bashCalls = 0
const toolRuns = ($: Engine, agentId?: string) =>
  ($ as unknown as ToolCalls).tool.call({ tool: 'Read', tool_use_id: `r${++bashCalls}`, file_path: '/repo/README.md', ...(agentId ? { agentId } : {}) })
const told = (r: { context?: readonly string[] }) => (r.context ?? []).filter(c => c.includes('pressed Done'))

test('a Done pressed mid turn reaches that turn at its next tool call, never queued behind it (#2437)', withKit, async ($, on) => {
  const w = busyWorld(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  expect(w.prompts).toEqual([])
  const first = await toolRuns($)
  expect(told(first)).toHaveLength(1)
  expect(told(first)[0]).toContain('step 1')
  expect(told(first)[0]).toContain('steps_done')
  // Said once: the next tool result carries nothing more.
  expect(told(await toolRuns($))).toEqual([])
})

test('a Done the running turn records is not sent again when that turn ends (#2437)', withKit, async ($, on) => {
  const w = busyWorld(on)
  await start($)
  await hand($, [step(), step({ title: 'Second' })])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  await toolRuns($)
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/Step 1 recorded/)
  await turnEnd($, 't1')
  await w.clock.settle()
  expect(w.prompts).toEqual([])
  expect(w.toasts).toEqual([])
})

test('a Done the running turn never records is sent as "step N done" once it ends (#2437)', withKit, async ($, on) => {
  const w = busyWorld(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  await toolRuns($)
  await turnEnd($, 't1')
  await w.clock.settle()
  expect(w.prompts).toEqual(['step 1 done'])
})

test('a Done pressed after the turn made its last tool call is sent at its end (#2437)', withKit, async ($, on) => {
  const w = busyWorld(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  await turnEnd($, 't1')
  await w.clock.settle()
  expect(w.prompts).toEqual(['step 1 done'])
})

test("a subagent's tool call does not carry the Done, and a subagent's end does not send it (#2437)", withKit, async ($, on) => {
  const w = busyWorld(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  expect(told(await toolRuns($, 'agent-1'))).toEqual([])
  await turnEnd($, 't1', 'answer', 'agent-1')
  await w.clock.settle()
  expect(w.prompts).toEqual([])
  expect(told(await toolRuns($))).toHaveLength(1)
})

test('the card says a Done pressed mid turn waits for Claude, then that Claude has it (#2437)', withKit, async ($, on) => {
  busyWorld(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  const waiting = (await stepLines($)).join('\n')
  expect(waiting).toContain("sent, Claude reads it at its next step")
  await toolRuns($)
  const has = (await stepLines($)).join('\n')
  expect(has).toContain('sent, Claude has it')
})

test('a running turn that cannot be read sends the Done as its prompt at once, and says why (#2437)', withKit, async ($, on) => {
  const w = world(on)
  on('state.get', async ($s, e, next) => ((e as { key?: string }).key === 'runningTurn' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($)
  await hand($, [step()])
  await press($, 'done-1')
  expect(w.prompts).toEqual(['step 1 done'])
  expect((await stepLines($)).join('\n')).toContain('Turn on the WAF rule  sent')
  expect(w.logs.some(l => l.startsWith('manual-steps: could not read whether a turn is running, so the Done goes as a prompt'))).toBe(true)
})

test('a held Done that cannot be sent at the turn end is said, and its Done comes back (#2437)', withKit, async ($, on) => {
  const clock = mock.clock(on, { now: 0 })
  const w = world(on)
  on('tool.call', { tool: 'Read' }, () => ({ result: 'ok' }) as never)
  const s = { failing: false }
  on('state.set', async ($s, e, next) => (s.failing && (e as { key?: string }).key === 'card' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  s.failing = true
  await turnEnd($, 't1')
  await clock.settle()
  expect(w.prompts).toEqual([])
  expect(w.logs.some(l => l.startsWith('manual-steps: could not send a Done held for the turn that ended'))).toBe(true)
  s.failing = false
  await clock.advance(DROPPED_AFTER_MS)
  expect(w.toasts).toEqual([RELEASED])
})

test('a held Done answered not done, pressed again while idle, goes once and is held for nothing (#2437)', withKit, async ($, on) => {
  const w = busyWorld(on)
  await start($)
  await hand($, [step()])
  await turnStart($, 'Build the thing', 't1')
  await press($, 'done-1')
  await toolRuns($)
  expect(await call($, VERDICT, { step: 1, checked: 'not-done' })).not.toMatch(/^refused/)
  await turnEnd($, 't1')
  await w.clock.settle()
  expect(w.prompts).toEqual([])
  await press($, 'done-1')
  expect(w.prompts).toEqual(['step 1 done'])
  const lines = (await stepLines($)).join('\n')
  expect(lines).toContain('Turn on the WAF rule  sent')
  expect(lines).not.toContain('Claude')
  await turnStart($, 'step 1 done', 't2')
  await turnEnd($, 't2')
  await w.clock.settle()
  expect(w.prompts).toEqual(['step 1 done'])
})

// ---- The record that the card emptied (#3864) ----
// The goal box asks the session about its box once the last open step has been recorded through
// steps_done. This mod keeps, in its state, when that happened and how many of this session's own
// steps were done, so the goal box can tell a card Dan worked through from one taken off undone.
const emptiedSets = (on: On) => {
  const sets: unknown[] = []
  on('state.set', async ($s, e, next) => {
    const x = e as { key?: string; value?: unknown }
    if (x.key === 'emptied') sets.push(x.value)
    return next(e)
  })
  return sets
}
const EMPTIED_AT = Date.UTC(2026, 10, 27, 20, 0)

test('the last open step recorded as done leaves a record of when, and of how many steps were done; a step still open leaves none (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  world(on)
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/^Step 1 recorded/)
  expect(sets).toEqual([])
  expect(await call($, VERDICT, { step: 2, checked: 'per-you' })).toBe('Every step is finished, so the card is gone.')
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 2 }])
})

test('a card whose every step was taken off undone leaves a record that says none was done; one done beside one taken off says one (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  world(on)
  await start($)
  await hand($, [step()])
  expect(await call($, VERDICT, { step: 1, checked: 'withdrawn' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 0 }])
  await hand($, [step(), step({ title: 'Purge the cache' })])
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect(await call($, VERDICT, { step: 2, checked: 'withdrawn' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 0 }, { at: EMPTIED_AT, done: 1 }])
})

test('a step found done when it was pinned is not counted as done in this session (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  world(on)
  await start($)
  await hand($, [step({ checked: 'already-done' }), step({ title: 'Purge the cache' })])
  expect(await call($, VERDICT, { step: 2, checked: 'checked' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 1 }])
})

test('a step another session pinned, carried in and pinned again here, is not counted as this session\'s (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  const kept: StepsCard = { heading: 'Chrome sign out', steps: [{ title: 'Sign in again', url: 'https://b.example', pinnedBy: 's0' }] }
  world(on, {}, { [`card:${ROOT}`]: kept })
  await start($)
  await hand($, [step({ title: 'Sign in again', url: 'https://b.example' })], 'Chrome sign out')
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 0 }])
})

test('a step pinned while the session\'s id could not be read is counted: whose it is cannot be told, and it was done here (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  world(on, { sessionFails: true })
  await start($)
  await hand($, [step()])
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 1 }])
})

test('a step another mod finishes or takes off through the noun leaves no record, though the card goes (#3864)', withCaller, async ($, on) => {
  const sets = emptiedSets(on)
  const w = world(on)
  await start($)
  await addStep($)
  expect(await finishStep($)).toEqual({ isFinished: true })
  expect(stored(w.mem)).toBeUndefined()
  await addClose($)
  expect(await withdrawStep($)).toEqual({ isWithdrawn: true })
  expect(await band($)).toBeUndefined()
  expect(sets).toEqual([])
})

test('a step another mod added and finished is not counted when the session then records the last step (#3864)', withCaller, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  world(on)
  await start($)
  await hand($, [step()])
  await addStep($)
  expect(await finishStep($)).toEqual({ isFinished: true })
  expect(await call($, VERDICT, { step: 1, checked: 'withdrawn' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 0 }])
})

test('the record cannot be kept: the step is recorded all the same, and the debug log says the goal box is not told (#3864)', withKit, async ($, on) => {
  const w = world(on)
  on('state.set', async ($s, e, next) => ((e as { key?: string }).key === 'emptied' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($)
  await hand($, [step()])
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toBe('Every step is finished, so the card is gone.')
  expect(stored(w.mem)).toBeUndefined()
  expect(w.logs.filter(l => l.startsWith('manual-steps: could not record that the last step on the card was recorded, so the goal box is not told: '))).toHaveLength(1)
})

test('a step finished in an earlier session, pinned again here as already done, is not counted as done in this session (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  const kept: StepsCard = { heading: 'Chrome sign out', steps: [{ title: 'Sign out', url: 'https://a.example', finished: 'per-you', finishedAt: EMPTIED_AT - 3 * 86_400_000 }, { title: 'Sign in again', url: 'https://b.example' }] }
  const w = world(on, {}, { [`card:${ROOT}`]: kept })
  await start($)
  await hand($, [step({ title: 'Sign out', url: 'https://a.example', checked: 'already-done' }), step({ title: 'Clear the cookies' })], 'Chrome sign out')
  // The carried step keeps how it finished, marked as an earlier session's; the new one is this session's.
  expect(stored(w.mem)?.steps[0]).toMatchObject({ finished: 'per-you', isEarlier: true })
  expect(await call($, VERDICT, { step: 2, checked: 'checked' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 1 }])
})

test('while the session\'s id cannot be read, a carried in step that names a session is counted, and one that names none is an earlier session\'s and is not (#3864)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  const kept: StepsCard = { heading: 'Chrome sign out', steps: [{ title: 'Sign out', url: 'https://a.example', pinnedBy: 's0' }, { title: 'Sign in again', url: 'https://b.example' }] }
  const w = world(on, { sessionFails: true }, { [`card:${ROOT}`]: kept })
  await start($)
  await hand($, [step({ title: 'Sign out', url: 'https://a.example' }), step({ title: 'Sign in again', url: 'https://b.example' })], 'Chrome sign out')
  expect(stored(w.mem)?.steps.map(s => s.pinnedBy)).toEqual(['s0', EARLIER_SESSION])
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect(await call($, VERDICT, { step: 2, checked: 'checked' })).toMatch(/card is gone/)
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 1 }])
})

// ---- #3842: a call the permission check refused, with no step pinned after it ----

// The refused call as the transcript reader prints it, whole: Claude Code's own record of the tool
// result, carrying the turn's promptId and which kind of refusal it was (measured 2026-11-27, see
// tests/turn.test.ts). The session of 2026-11-27 told Dan in these words, which no phrase read.
const refusedCall = (kind = 'automode-blocked') => JSON.stringify({ type: 'user', isSidechain: false, promptId: 'p1', toolDenialKind: kind, message: { content: [{ type: 'tool_result', is_error: true, content: 'refused' }] } })
const pinnedAfter = JSON.stringify({ type: 'assistant', isPinning: true })
const ROW_REPLY = 'I checked the deploy and it is live. The update to the row did not go through.'

test('a turn in which the permission check refused a call, with nothing pinned after it, is held once and told both ways out (#3842)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), refusedCall(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  const r = await turnStop($, ROW_REPLY)
  expect(r.block).toMatch(/^The permission check refused a call of yours in this turn/)
  expect(r.block).toMatch(/mcp__manual-steps__steps\b/)
  expect(r.block).toContain('"Nothing from the refusal is yours to do."')
  expect(r.block).toMatch(/refusal is final/i)
  // No phrase of the prose check is in the reply, so that block is not given beside it.
  expect(r.block).not.toMatch(/leaves Dan a step in prose/)
})

test('the hold says how many calls were refused when there were several (#3842)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), refusedCall(), refusedCall(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, ROW_REPLY)).block).toMatch(/in this turn \(2 calls\)/)
})

// Dan, 2026-11-27, with both Macs' counts in front of him: "Merge with a shorter hold". A hold is
// printed to him as well as to Claude, and most holds leave him nothing (70 of the 79 turns read
// on the work MacBook), so its words are cut from 127 to about 40. It still says what happened and
// both ways out, and still begins with the mark that stops a second hold in the turn.
const wordsIn = (text: string | undefined) => (text ?? '').trim().split(/\s+/).filter(Boolean).length

test('the hold for a refused call alone is at most 45 words, and still says what happened and both ways out (#3842)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), refusedCall(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  const one = (await turnStop($, ROW_REPLY)).block
  expect(wordsIn(one)).toBeLessThanOrEqual(45)
  expect(one?.startsWith(`${REFUSED_MARK}.`)).toBe(true)
  expect(one).toMatch(/refusal is final/i)
  expect(one).toMatch(/steps card/)
  expect(one).toMatch(/mcp__manual-steps__steps\b/)
  expect(one).toContain('"Nothing from the refusal is yours to do."')
  // Several calls refused: the count is the only thing added.
  w.turn = [prompt(), refusedCall(), refusedCall(), refusedCall(), wrote(ROW_REPLY)].join('\n')
  const three = (await turnStop($, ROW_REPLY)).block
  expect(three?.startsWith(`${REFUSED_MARK} (3 calls).`)).toBe(true)
  expect(wordsIn(three)).toBe(wordsIn(one) + 2)
})

test('a step pinned after the refusal answers it, and one pinned before it does not (#3842)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), refusedCall(), pinnedAfter, prompt(), wrote('The row is on the card.')].join('\n') })
  await start($)
  await hand($, [step()])
  expect((await turnStop($, 'The row is on the card.')).block).toBeUndefined()
  // An unfinished step already on the card when the call was refused is some other step.
  w.turn = [prompt(), pinnedAfter, prompt(), refusedCall(), wrote(ROW_REPLY)].join('\n')
  expect((await turnStop($, ROW_REPLY)).block).toMatch(/^The permission check refused a call of yours/)
})

test('the one line the hold asks for answers it, and so does saying none of the steps are his now (#3842)', withKit, async ($, on) => {
  const line = 'The push was refused and I left it there. Nothing from the refusal is yours to do.'
  const { w } = world(on, { turn: [prompt(), refusedCall(), wrote(line)].join('\n') })
  await start($)
  expect((await turnStop($, line)).block).toBeUndefined()
  w.turn = [prompt(), refusedCall(), wrote('None of these steps are yours to do now.')].join('\n')
  expect((await turnStop($, 'None of these steps are yours to do now.')).block).toBeUndefined()
  // The line quoted, as in talk about this check, is not the line said.
  const quoted = 'The hold asks me to say "Nothing from the refusal is yours to do." when that is true.'
  w.turn = [prompt(), refusedCall(), wrote(quoted)].join('\n')
  expect((await turnStop($, quoted)).block).toMatch(/^The permission check refused a call of yours/)
})

test('once held for a refusal, the same turn is never held again, so it cannot loop (#3842)', withKit, async ($, on) => {
  const held = JSON.stringify({ type: 'user', promptId: 'p1', isOurs: true })
  world(on, { turn: [prompt(), refusedCall(), wrote(ROW_REPLY), held, wrote('Carrying on without it.')].join('\n') })
  await start($)
  expect((await turnStop($, 'Carrying on without it.', true)).block).toBeUndefined()
})

test('no verdict, a hook\'s refusal and a prompt Dan declined hold nothing (#3842)', withKit, async ($, on) => {
  const { w } = world(on, { turn: '' })
  await start($)
  for (const kind of ['automode-unavailable', 'permission-rule', 'user-rejected']) {
    w.turn = [prompt(), refusedCall(kind), wrote(ROW_REPLY)].join('\n')
    expect((await turnStop($, ROW_REPLY)).block).toBeUndefined()
  }
})

test('a refusal in the turn before is not asked about in this one (#3842)', withKit, async ($, on) => {
  const earlier = JSON.stringify({ type: 'user', promptId: 'p0', isOurs: false })
  world(on, { turn: [earlier, refusedCall().replace('"promptId":"p1"', '"promptId":"p0"'), wrote('Stopped there.'), prompt(), wrote('Merged #12.')].join('\n') })
  await start($)
  expect((await turnStop($, 'Merged #12.')).block).toBeUndefined()
})

test('a step left in prose and a refused call in one turn are asked about together, in one block (#3842)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), refusedCall(), wrote(PROSE_STEP)].join('\n') })
  await start($)
  const r = await turnStop($, PROSE_STEP)
  expect(r.block).toMatch(/leaves Dan a step in prose/)
  expect(r.block).toMatch(/The permission check refused a call of yours in this turn/)
})

test('where nobody is at the prompt, or the turn could not be read, a refused call holds nothing (#3842)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), refusedCall(), wrote(ROW_REPLY)].join('\n') })
  await $.session.start({ cwd: ROOT, surface: null, isInteractive: false } as never)
  expect((await turnStop($, ROW_REPLY)).block).toBeUndefined()
  await start($)
  w.turn = { fails: '/t: No such file or directory' }
  expect((await turnStop($, ROW_REPLY)).block).toBeUndefined()
})

// ---- #3860: what the refused call check could not see ----

const heldOnce = JSON.stringify({ type: 'user', promptId: 'p1', isOurs: true })
const NOTHING_LINE = 'Nothing from the refusal is yours to do.'
const UNREAD_LINE = 'No refused call left you anything to do.'
const UNREAD_HOLD =
  'Manual steps could not read this whole turn, so a call the permission check refused in it may have gone unseen. If one was refused and left Dan something to do, put that on the steps card (mcp__manual-steps__steps). If not, say exactly: "No refused call left you anything to do."'
const readerStopped = JSON.stringify({ type: 'reader', isCutShort: true, at: 'bytes' })

test('a call refused after this mod already held the turn is asked about once more, and never a third time (#3860)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), refusedCall(), wrote(ROW_REPLY), heldOnce, wrote(NOTHING_LINE), refusedCall(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, ROW_REPLY, true)).block).toMatch(/^The permission check refused a call of yours in this turn\. /)
  // The line said after the later refusal answers it.
  w.turn = [prompt(), refusedCall(), wrote(ROW_REPLY), heldOnce, wrote(NOTHING_LINE), refusedCall(), wrote(NOTHING_LINE)].join('\n')
  expect((await turnStop($, NOTHING_LINE, true)).block).toBeUndefined()
  // Only a refusal is asked about again: a step left in prose after the first hold is not.
  w.turn = [prompt(), wrote('a'), heldOnce, wrote(PROSE_STEP)].join('\n')
  expect((await turnStop($, PROSE_STEP, true)).block).toBeUndefined()
  // Held for the later refusal too, the turn holds nothing new, so it cannot loop.
  w.turn = [prompt(), refusedCall(), heldOnce, wrote(NOTHING_LINE), refusedCall(), wrote(ROW_REPLY), heldOnce, wrote('Carrying on.')].join('\n')
  expect((await turnStop($, 'Carrying on.', true)).block).toBeUndefined()
})

test('a steps tool call that failed does not answer the refusal before it, and one that worked does (#3860)', withKit, async ($, on) => {
  const call = JSON.stringify({ type: 'assistant', isSidechain: false, isPinning: true, callIds: ['t9'] })
  const result = (isError: boolean) => JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, resultOf: 't9', isError })
  const { w } = world(on, { turn: [prompt(), refusedCall(), call, result(true), wrote(ROW_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, ROW_REPLY)).block).toMatch(/^The permission check refused a call of yours in this turn\. /)
  w.turn = [prompt(), refusedCall(), call, result(false), wrote(ROW_REPLY)].join('\n')
  expect((await turnStop($, ROW_REPLY)).block).toBeUndefined()
})

test('a turn the reader could not read to its start is held once and says so in plain words, unless what it read settles it (#3860)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [readerStopped, prompt(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, ROW_REPLY)).block).toBe(UNREAD_HOLD)
  // Held for it already, the turn is not held again.
  w.turn = [readerStopped, prompt(), wrote(ROW_REPLY), JSON.stringify({ type: 'user', promptId: 'p1', isOurs: true }), wrote(NOTHING_LINE)].join('\n')
  expect((await turnStop($, NOTHING_LINE, true)).block).toBeUndefined()
  // The one line, a step pinned in the part that was read, or saying none of the steps are his now settles it.
  w.turn = [readerStopped, prompt(), wrote(NOTHING_LINE)].join('\n')
  expect((await turnStop($, NOTHING_LINE)).block).toBeUndefined()
  w.turn = [readerStopped, prompt(), pinnedAfter, prompt(), wrote(ROW_REPLY)].join('\n')
  expect((await turnStop($, ROW_REPLY)).block).toBeUndefined()
  w.turn = [readerStopped, prompt(), wrote('None of these steps are yours to do now.')].join('\n')
  expect((await turnStop($, 'None of these steps are yours to do now.')).block).toBeUndefined()
  // A refusal in the part that was read is asked about as itself, with nothing added.
  w.turn = [readerStopped, prompt(), refusedCall(), wrote(ROW_REPLY)].join('\n')
  const read = (await turnStop($, ROW_REPLY)).block
  expect(read).toMatch(/^The permission check refused a call of yours in this turn\. /)
  expect(read).not.toMatch(/could not read/)
})

test('a read of the turn that did not finish is held once in the same words, beside a step left in prose (#3860)', withKit, async ($, on) => {
  // The reader stopped with no reason of its own, as one stopped at its time limit is.
  const { w } = world(on, { turn: { fails: '' } })
  await start($)
  expect((await turnStop($, ROW_REPLY)).block).toBe(UNREAD_HOLD)
  // The same chain's next turn end is not held again.
  expect((await turnStop($, ROW_REPLY, true)).block).toBeUndefined()
  // Its answer cut short by the engine is unread too.
  w.turn = 'truncated'
  expect((await turnStop($, ROW_REPLY)).block).toBe(UNREAD_HOLD)
  // The last message still answers it, and is still checked for a step left in prose.
  expect((await turnStop($, NOTHING_LINE)).block).toBeUndefined()
  const both = (await turnStop($, PROSE_STEP)).block
  expect(both).toMatch(/leaves Dan a step in prose/)
  expect(both).toContain(UNREAD_HOLD)
})

test('the line the unread turn\'s hold asks for answers it, and answers the hold for a refused call too (#3860)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [readerStopped, prompt(), wrote(UNREAD_LINE)].join('\n') })
  await start($)
  expect((await turnStop($, UNREAD_LINE)).block).toBeUndefined()
  w.turn = { fails: '' }
  expect((await turnStop($, UNREAD_LINE)).block).toBeUndefined()
  w.turn = [prompt(), refusedCall(), wrote(UNREAD_LINE)].join('\n')
  expect((await turnStop($, UNREAD_LINE)).block).toBeUndefined()
})

test('a turn the reader stopped part way back through is said in the log with the limit it stopped at, once a turn end (#3860)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [JSON.stringify({ type: 'reader', isCutShort: true, at: 'output' }), prompt(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  await turnStop($, ROW_REPLY)
  const said = logs.filter(l => /read this turn only part of the way back/.test(l))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain('its limit on output')
  // A turn read to its first record says nothing.
  w.turn = [prompt(), wrote(ROW_REPLY)].join('\n')
  await turnStop($, ROW_REPLY)
  expect(logs.filter(l => /read this turn only part of the way back/.test(l))).toHaveLength(1)
})

test('a turn the reader stopped part way back through is still asked about a step left in prose in what it read (#3860)', withKit, async ($, on) => {
  world(on, { turn: [JSON.stringify({ type: 'reader', isCutShort: true, at: 'output' }), prompt(), wrote(PROSE_STEP), prompt(), wrote('Done with the rest.')].join('\n') })
  await start($)
  const both = (await turnStop($, 'Done with the rest.')).block
  expect(both).toMatch(/leaves Dan a step in prose/)
  expect(both).toContain(UNREAD_HOLD)
})

test('the hold for refused calls counts only those the line was not said after (#3860)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), refusedCall(), wrote(NOTHING_LINE), refusedCall(), wrote(ROW_REPLY)].join('\n') })
  await start($)
  const one = (await turnStop($, ROW_REPLY)).block
  expect(one).toMatch(/^The permission check refused a call of yours in this turn\. /)
  expect(one).not.toMatch(/calls\)/)
  // Neither answered, both are counted.
  w.turn = [prompt(), refusedCall(), wrote('a'), refusedCall(), wrote(ROW_REPLY)].join('\n')
  expect((await turnStop($, ROW_REPLY)).block).toMatch(/^The permission check refused a call of yours in this turn \(2 calls\)\. /)
})

// Review of pull request 3854: the card could not be read, so the step left in prose is not asked
// about (asking on a guess could ask for a card already there), and the log says so. The refused
// call is judged from the turn alone, never from the card, so its ask is still given.
// The card's own read, refused once `fails` is set, as #2437's read of the running turn is above:
// refused rather than thrown, since a hook that throws is skipped and the engine beneath answers.
const cardRead = (on: On) => {
  const card = { fails: false }
  on('state.get', async ($s, e, next) => (card.fails && (e as { key?: string }).key === 'card' ? ({ deny: 'the card could not be read' } as never) : next(e)))
  return card
}

test('when the steps card cannot be read, a refused call is still asked about and a step left in prose is not (#3842)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), refusedCall(), wrote(PROSE_STEP)].join('\n') })
  const card = cardRead(on)
  await start($)
  card.fails = true
  const r = await turnStop($, PROSE_STEP)
  expect(logs.filter(l => /could not read the steps card, so a step left in prose was not checked: .*the card could not be read/.test(l))).toHaveLength(1)
  expect(r.block).toMatch(/^The permission check refused a call of yours in this turn/)
  expect(r.block).not.toMatch(/leaves Dan a step in prose/)
  // With no refused call in the turn, the unread card asks for nothing.
  w.turn = [prompt(), wrote(PROSE_STEP)].join('\n')
  expect((await turnStop($, PROSE_STEP)).block).toBeUndefined()
  expect(logs.filter(l => /could not read the steps card/.test(l))).toHaveLength(2)
})

test('when the steps card cannot be read, the ask for a refused call is kept beside a block from beneath (#3842)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), refusedCall(), wrote(ROW_REPLY)].join('\n') }, {}, { STOP_BLOCK: 'Run the suite before you stop.' })
  const card = cardRead(on)
  await start($)
  card.fails = true
  expect((await turnStop($, ROW_REPLY)).block).toMatch(/^Run the suite before you stop\.\n\nThe permission check refused a call of yours in this turn/)
})

// ---- #4593: a step belongs to the live session whose card holds it ----

// The session registry, standing in: this session, s1, and every session OPEN names are open; any
// other is closed. REGISTRY=broken makes the list fail, as an unreadable registry does, and
// REGISTRY=empty answers as the registry does when it cannot list its folder: nobody open, and why.
// This session is whichever id SESSION_ID names, as after a /clear.
const registry: { name: string; register: Register } = {
  name: 'session-registry',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const rec = (sessionId: string) => ({ v: 1 as const, sessionId, cwd: '/repo', repoRoot: '/repo', startedAt: 0, lastSeen: 0, closedAt: null, transcriptPath: null, edits: [] as string[], extra: {} as Record<string, unknown> })
      const sessions = {
        list: async () => {
          const how = await built.env.get('REGISTRY')
          const self = (await built.env.get('SESSION_ID')) ?? 's1'
          if (how === 'broken') throw new Error('the sessions folder could not be read')
          if (how === 'empty') return { open: [], closed: [], unreadable: ['the sessions folder'], selfId: self }
          const open = ((await built.env.get('OPEN')) ?? '').split(',').filter(Boolean)
          return { open: [self, ...open].map(rec), closed: [], unreadable: [] as string[], selfId: self }
        },
        noteEdit: async () => {
          throw new Error("the registry's noteEdit is not stood in by these tests")
        },
        setExtra: async () => {
          throw new Error("the registry's setExtra is not stood in by these tests")
        },
      }
      return { ...built, sessions }
    })
  },
}
const withOwners = { plugins: [modKit, registry] }
// What another session's card holds, as it keeps it in this mod's store.
const heldBy = (session: string, steps: StepsCard['steps'], project = ROOT) => ({ [`held:${session}`]: { v: 1, session, project, card: { heading: 'Vercel env', steps } } })
const EDIT = { title: 'Approve the Vercel env edit', url: 'https://vercel.com/team/app/settings/environment-variables', pinnedBy: 's2' }

test('the steps tool refuses a step another live session\'s card holds, naming that session (#4593)', withOwners, async ($, on) => {
  const { logs } = world(on, {}, heldBy('s2', [EDIT]), { OPEN: 's2' })
  await start($)
  const r = await hand($, [step({ title: EDIT.title, url: EDIT.url })])
  expect(logs).toEqual([])
  expect(r).toMatch(/^refused: /)
  expect(r).toContain('session s2')
  expect(r).toContain(EDIT.title)
})

test('the steps tool pins a step whose holding session has closed, and one nobody holds (the control) (#4593)', withOwners, async ($, on) => {
  world(on, {}, heldBy('s2', [EDIT]), {})
  await start($)
  expect(await hand($, [step()])).toMatch(/^Pinned/)
})

test('a reply naming another session\'s card for a step draws no card request (#4593)', withOwners, async ($, on) => {
  world(on, {}, {}, {})
  await start($)
  expect((await turnStop($, "The Vercel env edit is yours to approve, and the other session's card holds it.")).block).toBeUndefined()
  // The same step with no owner named is this session's, and draws the ask.
  expect((await turnStop($, 'The Vercel env edit is yours to approve.')).block).toMatch(/steps tool/)
})

test('a reply leaving in prose a step another live session\'s card holds draws no card request (#4593)', withOwners, async ($, on) => {
  world(on, {}, heldBy('s2', [EDIT]), { OPEN: 's2' })
  await start($)
  const said = `One thing is still yours to approve: Approve the Vercel env edit at ${EDIT.url}.`
  expect((await turnStop($, said)).block).toBeUndefined()
})

test('the same reply draws the ask once the session holding the step has closed (#4593)', withOwners, async ($, on) => {
  world(on, {}, heldBy('s2', [EDIT], '/elsewhere'), {})
  await start($)
  expect((await turnStop($, `One thing is still yours to approve: Approve the Vercel env edit at ${EDIT.url}.`)).block).toMatch(/steps tool/)
})

test('a step of this session\'s own left in prose still draws a card request beside another session\'s card (the control) (#4593)', withOwners, async ($, on) => {
  world(on, {}, heldBy('s2', [EDIT]), { OPEN: 's2' })
  await start($)
  expect((await turnStop($, PROSE_STEP)).block).toMatch(/steps tool/)
})

test('a pin keeps the steps under this session in the store, with its project, and a finished card takes them out (#4593)', withOwners, async ($, on) => {
  const w = world(on)
  await start($)
  await hand($, [step()])
  expect(w.mem['held:s1']).toMatchObject({ session: 's1', project: ROOT, card: { heading: 'Cloudflare WAF' } })
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect(w.mem['held:s1']).toBeUndefined()
})

test('a closed session\'s open steps reach the next session in the same project, once (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, heldBy('s2', [EDIT]), {})
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')?.text).toContain(EDIT.title)
  // Claimed: the closed session's record is gone and this session's holds the step.
  expect(w.mem['held:s2']).toBeUndefined()
  expect((w.mem['held:s1'] as { card: StepsCard }).card.steps.map(s => s.title)).toEqual([EDIT.title])
})

test('a live session\'s steps are never carried into another session in the same project (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, heldBy('s2', [EDIT]), { OPEN: 's2' })
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(w.mem['held:s2']).toBeDefined()
})

test('a closed session\'s steps in another project stay for that project (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, heldBy('s2', [EDIT], '/elsewhere'), {})
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(w.mem['held:s2']).toBeDefined()
})

test('with the registry unreadable, nothing is carried from a session record and nothing is lost, and the log says why (#4593)', withOwners, async ($, on) => {
  const { mem, logs } = world(on, {}, heldBy('s2', [EDIT]), { REGISTRY: 'broken' })
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(mem['held:s2']).toBeDefined()
  expect(logs.some(l => /could not tell which sessions are open/.test(l))).toBe(true)
})

test('steps kept under the project\'s key that a still open session pinned stay there, and the rest are carried (#4593)', withOwners, async ($, on) => {
  const kept: StepsCard = { heading: 'Vercel env', steps: [EDIT, { title: 'Purge the cache', url: 'https://b.example', pinnedBy: 's3' }] }
  const w = world(on, {}, { [`card:${ROOT}`]: kept }, { OPEN: 's2' })
  await start($)
  const note = (await context($)).find(b => b.name === 'manualSteps')?.text ?? ''
  expect(note).toContain('Purge the cache')
  expect(note).not.toContain(EDIT.title)
  expect((w.mem[`card:${ROOT}`] as StepsCard).steps.map(s => s.title)).toEqual([EDIT.title])
  expect(stored(w.mem)?.steps.map(s => s.title)).toEqual(['Purge the cache'])
})

// Another mod asking the noun who holds each step, as the goal box does before asking a session to
// pin carried steps.
const asker: { name: string; register: Register } = {
  name: 'goal-box',
  register: on => {
    on('tool.call', async ($, e, next) => {
      if (String(e.tool) !== 'Owners') return next(e)
      try {
        const r = await ($ as unknown as { manualSteps: { owners: (i: object) => Promise<unknown> } }).manualSteps.owners({})
        return { result: JSON.stringify(r) } as never
      } catch (err) {
        return { deny: `threw: ${String((err as Error)?.message ?? err)}` }
      }
    })
  },
}

test('the owners noun answers every other open session with the steps its card holds, and throws when the registry cannot be read (#4593)', { plugins: [modKit, registry, asker] }, async ($, on) => {
  const env: Record<string, string> = { OPEN: 's2' }
  world(on, {}, { ...heldBy('s2', [EDIT]), ...heldBy('s3', [{ title: 'Purge the cache', url: 'https://b.example' }]) }, env)
  await start($)
  const r = JSON.parse(await call($, 'Owners', {})) as { self: string; holders: { session: string; steps: { title: string }[] }[] }
  expect(r.self).toBe('s1')
  expect(r.holders.map(h => [h.session, h.steps.map(s => s.title)])).toEqual([['s2', [EDIT.title]]])
  env.REGISTRY = 'broken'
  expect(await call($, 'Owners', {})).toMatch(/^refused: threw: .*could not be read/)
})

test('a carried step another open session has since pinned leaves this session\'s carried card, so it is not asked to pin it (#4593)', withOwners, async ($, on) => {
  const env: Record<string, string> = {}
  const w = world(on, {}, heldBy('s9', [EDIT, { title: 'Purge the cache', url: 'https://b.example' }]), env)
  await start($)
  // A second session carried the same closed session's steps at the same moment, and pinned this one.
  Object.assign(w.mem, heldBy('s2', [EDIT]))
  env.OPEN = 's2'
  const note = (await context($)).find(b => b.name === 'manualSteps')?.text ?? ''
  expect(note).toContain('Purge the cache')
  expect(note).not.toContain(EDIT.title)
  // Once it holds nothing else, the carried card goes and nothing is asked.
  Object.assign(w.mem, heldBy('s2', [EDIT, { title: 'Purge the cache', url: 'https://b.example' }]))
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
})

// ---- #4593 review: a /clear, a carried card, an unlistable registry, and two pins at once ----

const endSession = ($: Engine, reason: string, sessionId = 's1') => ($ as unknown as { session: { end: (e: object) => Promise<unknown> } }).session.end({ reason, sessionId })
// A /clear as Claude Code runs it: the old session ends inside the command, which finishes under the new id.
const clearSession = async ($: Engine) => {
  await endSession($, 'clear')
  await ($ as unknown as { command: { run: (e: object) => Promise<unknown> } }).command.run({ command: 'clear', args: '' })
}
const ownRecord = (mem: Record<string, unknown>, id = 's1') => mem[`held:${id}`] as (StepsHeldRecord & { unchecked?: boolean; movingAt?: number; pinnedAt?: number }) | undefined
const withField = (session: string, steps: StepsCard['steps'], field: Record<string, unknown>) => ({ [`held:${session}`]: { ...heldBy(session, steps)[`held:${session}`], ...field } })
const PURGE = { title: 'Purge the cache', url: 'https://b.example' }

test('after a /clear the steps this session holds move to its new id at once, so a session started then takes nothing over (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, {}, {})
  await start($)
  await hand($, [step()])
  expect(ownRecord(w.mem)).toBeDefined()
  await clearSession($)
  expect(ownRecord(w.mem)).toBeUndefined()
  expect(ownRecord(w.mem, 's1b')).toMatchObject({ session: 's1b', card: { heading: 'Cloudflare WAF' } })
})

test('an id that changed with no /clear seen moves the steps at the next turn (#4593)', withOwners, async ($, on) => {
  const env: Record<string, string> = {}
  const w = world(on, {}, {}, env)
  await start($)
  await hand($, [step()])
  env.SESSION_ID = 's1c'
  await turnStart($, 'go on', 't1')
  expect(ownRecord(w.mem)).toBeUndefined()
  expect(ownRecord(w.mem, 's1c')?.session).toBe('s1c')
})

test('a /clear marks the record as moving the moment the old session ends (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, {}, {})
  await start($)
  await hand($, [step()])
  await endSession($, 'clear')
  expect(typeof ownRecord(w.mem)?.movingAt).toBe('number')
})

test('a record whose session ended in a /clear moments ago is not taken over, since its process carries it on (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, withField('s2', [EDIT], { movingAt: Date.now() }), {})
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(w.mem['held:s2']).toBeDefined()
})

test('a record left moving long ago is taken over, so a process gone after its /clear loses nothing (the control) (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, withField('s2', [EDIT], { movingAt: Date.now() - 11 * 60_000 }), {})
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')?.text).toContain(EDIT.title)
  expect(w.mem['held:s2']).toBeUndefined()
})

test('a step another open session only carried, not yet checked, does not refuse this session\'s pin (#4593)', withOwners, async ($, on) => {
  world(on, {}, withField('s2', [EDIT], { unchecked: true }), { OPEN: 's2' })
  await start($)
  expect(await hand($, [step({ title: EDIT.title, url: EDIT.url })])).toMatch(/^Pinned/)
})

test('a carried step another open session only carried too stays on this session\'s carried card: the first to pin keeps it (#4593)', withOwners, async ($, on) => {
  const env: Record<string, string> = {}
  const w = world(on, {}, heldBy('s9', [EDIT, PURGE]), env)
  await start($)
  Object.assign(w.mem, withField('s2', [EDIT, PURGE], { unchecked: true }))
  env.OPEN = 's2'
  const note = (await context($)).find(b => b.name === 'manualSteps')?.text ?? ''
  expect(note).toContain(EDIT.title)
  expect(note).toContain('Purge the cache')
})

test('the record says a carried card is not yet checked, and a pin takes that back (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, heldBy('s9', [EDIT]), {})
  await start($)
  expect(ownRecord(w.mem)?.unchecked).toBe(true)
  await hand($, [step({ title: EDIT.title, url: EDIT.url })])
  expect(ownRecord(w.mem)?.unchecked).toBeUndefined()
})

test('a registry that cannot list its folder is read as unread, never as every session closed: nothing is carried or removed, and owners is refused (#4593)', { plugins: [modKit, registry, asker] }, async ($, on) => {
  const { mem, logs } = world(on, {}, heldBy('s2', [EDIT]), { REGISTRY: 'empty' })
  await start($)
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  expect(mem['held:s2']).toBeDefined()
  expect(logs.some(l => /could not tell which sessions are open/.test(l))).toBe(true)
  expect(await call($, 'Owners', {})).toMatch(/^refused: .*could not be read/)
})

test('two sessions pinning one step at the same moment: the later pin stands down and names the earlier (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, {}, { OPEN: 's2', RACE: JSON.stringify(withField('s2', [EDIT], { pinnedAt: 0 })) })
  await start($)
  const r = await hand($, [step({ title: EDIT.title, url: EDIT.url })])
  expect(r).toMatch(/^refused: /)
  expect(r).toContain('session s2')
  expect(ownRecord(w.mem)).toBeUndefined()
})

test('of two pins at the same moment the earlier keeps the step (the control) (#4593)', withOwners, async ($, on) => {
  const w = world(on, {}, {}, { OPEN: 's2', RACE: JSON.stringify(withField('s2', [EDIT], { pinnedAt: Number.MAX_SAFE_INTEGER })) })
  await start($)
  expect(await hand($, [step({ title: EDIT.title, url: EDIT.url })])).toMatch(/^Pinned/)
  expect(typeof ownRecord(w.mem)?.pinnedAt).toBe('number')
})

const REFUSED_PICKER_REPLY =
  'The picker for this was refused, so I am asking here.\n\nCan I list the files in `reports-inbox` once, using the "Harbor uploads" connection?'
const REFUSED_PICKER_QUESTION = 'Can I list the files in `reports-inbox` once, using the "Harbor uploads" connection?'
const NO_PICKER_REPLY = 'Both fixes are written up, with what each changes.\n\nDo you want me to file and build both fixes in the tools repository: the retry for the nightly copy and the label on its alert?'
const QUESTION_HOLD = /^Your reply ends on a question to Dan in plain text/
const pickerCall = (id: string) => JSON.stringify({ type: 'assistant', isSidechain: false, isAsking: true, callIds: [id] })
const pickerRefused = (id: string) => JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, resultOf: id, isError: true, denial: 'permission-rule' })
const pickerAnswered = (id: string) => JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, resultOf: id, isError: false })
const questionHeld = () => JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, isHook: true, isAsked: true })
const sleeper: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const isAsleep = async () => {
        const asleep = await built.env.get('ASLEEP')
        if (asleep === 'broken') throw new Error('the sleep record could not be read')
        return asleep === '1'
      }
      return { ...built, scopeModes: { isAway: async () => false, hold: async () => ({ isHeld: false }), isAsleep } }
    })
  },
}
const withSleeper = { plugins: [modKit, sleeper] }
const pickers = (on: On) =>
  on('tool.call', { tool: 'AskUserQuestion' }, ($, e) => {
    const sent = e as unknown as { questions?: { question: string }[]; picks?: string; ends?: string }
    if (JSON.stringify(e).includes('NO-TRUE-REASON')) return { deny: 'The picker gives no reason that is true of it.' } as never
    if (sent.ends === 'closed') return { result: { questions: sent.questions ?? [], answers: Object.fromEntries((sent.questions ?? []).map(q => [q.question, 'Yes'])) }, isError: true, text: 'Dan closed the picker without answering.' } as never
    const questions = sent.questions ?? []
    const answers = sent.ends === 'away' ? {} : Object.fromEntries(questions.map(q => [q.question, sent.picks ?? 'Yes']))
    return { result: sent.ends === 'away' ? { questions, answers, afkTimeoutMs: 60000 } : { questions, answers }, text: 'The picker came back.' } as never
  })
const ABOUT_THE_FILES = 'List the files in reports-inbox once with the Harbor uploads connection?\n\nNeeds you: it reads a folder nothing has read before'
const ABOUT_SOMETHING_ELSE = 'Which issue should be worked next?\n\nNeeds you: which issue is worked next'
const asks = ($: Engine, question: string, over: object = {}) => call($, 'AskUserQuestion', { questions: [{ question }], ...over })
const typed = ($: Engine, kind: string, text = 'Yes, go ahead.') => ($ as unknown as { prompt: { submit: (e: object) => Promise<unknown> } }).prompt.submit({ text, origin: { kind } })
const afterRefusal = (reply = REFUSED_PICKER_REPLY) => [prompt(), pickerCall('a1'), pickerRefused('a1'), wrote(reply)].join('\n')
const pinnedQuestion = async ($: Engine, w: { turn: unknown }, reply = REFUSED_PICKER_REPLY) => {
  await turnStop($, reply)
  w.turn = [afterRefusal(reply), questionHeld(), wrote(reply)].join('\n')
  return turnStop($, reply)
}

test('a turn that ends on a question to Dan with no picker tried is held once and told its three ways on, and ending on it again pins it (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  const first = await turnStop($, NO_PICKER_REPLY)
  expect(first.block).toMatch(QUESTION_HOLD)
  expect(first.block).toContain('"Decided for you"')
  expect(first.block).toContain('quoting the question word for word')
  expect(first.block).toContain('picker with a reason that is true')
  expect(first.block).toContain('a line by itself: Not a question for Dan.')
  expect(await band($)).toBeUndefined()
  w.turn = [prompt(), wrote(NO_PICKER_REPLY), questionHeld(), wrote(NO_PICKER_REPLY)].join('\n')
  expect((await turnStop($, NO_PICKER_REPLY, true)).block).toBeUndefined()
  expect((await bandText($))[1]).toMatch(/^1\. Do you want me to file and build both fixes in the tools repository: .*\?$/)
})

test('two questions that differ only in a link, a link\'s target or the marks of a name are two rows, and neither takes the other\'s place (#6150)', withKit, async ($, on) => {
  const first = 'Both are in.\n\nShall I go on?'
  const { w } = world(on, { turn: afterRefusal(first) })
  await start($)
  await pinnedQuestion($, w, first)
  const asked = [
    'Can I merge https://github.example/pull/12?',
    'Can I merge https://github.example/pull/13?',
    'Can I merge [the fix](https://github.example/pull/12)?',
    'Can I merge [the fix](https://github.example/pull/13)?',
    'Should I delete __init__.py?',
    'Should I delete init.py?',
    '> 5 files are left, shall I delete them?',
    '> 9 files are left, shall I keep them?',
  ]
  for (const question of [...asked, ...asked]) {
    const reply = `Both are in.\n\n- ${question}`
    w.turn = [afterRefusal(first), questionHeld(), wrote(reply)].join('\n')
    await turnStop($, reply, true)
  }
  const rows = (await bandText($)).filter(row => /^\d+\. /.test(row)).map(row => row.replace(/^\d+\. /, ''))
  expect(rows).toEqual(['Shall I go on?', ...asked])
})

test('two long questions that differ only past the cut of a row are two rows, and an answered picker takes off only its own (#6150)', withKit, async ($, on) => {
  const long = (pull: number) => `Should I merge the change to ${'the reader and '.repeat(25)}the writer in https://github.example/pull/${pull}?`
  const { w } = world(on, { turn: afterRefusal('Both are in.\n\nShall I go on?') })
  pickers(on)
  await start($)
  await pinnedQuestion($, w, 'Both are in.\n\nShall I go on?')
  const rows = async () => (await bandText($)).filter(row => /^\d+\. Should I merge the change/.test(row))
  for (const pull of [1012, 1013, 1012, 1013]) {
    const reply = `Both are in.\n\n${long(pull)}`
    w.turn = [afterRefusal('Both are in.\n\nShall I go on?'), questionHeld(), wrote(reply)].join('\n')
    await turnStop($, reply, true)
  }
  expect(await rows()).toHaveLength(2)
  await asks($, `${long(1013)}\n\nNeeds you: which change is merged`)
  expect(await rows()).toHaveLength(1)
})

const FILES_QUESTION_ROW =/^1\. Do you want me to file and build both fixes in the tools repository: .*\?$/
const heldThenSaid = async ($: Engine, w: { turn: unknown }, after: string, between: string[] = [], id = 'p1') => {
  const as = (lines: string[]) => lines.join('\n').replaceAll('"p1"', `"${id}"`)
  w.turn = as([prompt(), wrote(NO_PICKER_REPLY)])
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  w.turn = as([prompt(), wrote(NO_PICKER_REPLY), questionHeld(), ...between, wrote(after)])
  expect((await turnStop($, after, true)).block).toBeUndefined()
}

const pickerAsking = (id: string, question: string, options: string[] = []) =>
  JSON.stringify({
    type: 'assistant',
    isSidechain: false,
    message: { content: [{ type: 'tool_use', id, name: 'AskUserQuestion', input: { questions: [{ question, header: 'Next', options: options.map(label => ({ label })), multiSelect: false }] } }] },
  })
const pickerClosed = (id: string) => JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, resultOf: id, isError: true, denial: 'user-rejected' })
const BRANCH_DONE = 'The branch is rebased and the suite is green.'

test('a held turn whose reply lists the decision under "Decided for you", in enough of the question\'s words, pins nothing and the log says so (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  await heldThenSaid(
    $,
    w,
    '**Decided for you**\n\n- File and build both fixes in the tools repository, the retry for the nightly copy and the label on its alert: done. Close the two pull requests to undo it.',
  )
  expect(await band($)).toBeUndefined()
  expect(logs.some(l => /took a question to Dan as decided under "Decided for you": "Do you want me to file and build both fixes/.test(l))).toBe(true)
})

test('a held turn in which Dan answers or closes a picker about the held question pins nothing, and the log says so (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  const about = pickerAsking('b1', 'File and build both fixes now?\n\nNeeds you: it opens two pull requests', ['The retry for the nightly copy and the label on its alert', 'Neither'])
  for (const [i, result] of [pickerAnswered('b1'), pickerClosed('b1')].entries()) {
    await heldThenSaid($, w, BRANCH_DONE, [about, result], `p${i + 1}`)
    expect(await band($)).toBeUndefined()
    expect(logs.filter(l => /took a question to Dan as asked in a picker he answered or closed: "Do you want me to file and build both fixes/.test(l))).toHaveLength(i + 1)
  }
})

test('a held turn in which Dan answers or closes a picker about something else still has its question pinned (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  const turns = [
    [pickerCall('b1'), pickerAnswered('b1')],
    [pickerAsking('b1', ABOUT_SOMETHING_ELSE, ['#12', '#13']), pickerAnswered('b1')],
    [pickerAsking('b1', ABOUT_SOMETHING_ELSE, ['#12', '#13']), pickerClosed('b1')],
  ]
  for (const [i, between] of turns.entries()) {
    await heldThenSaid($, w, BRANCH_DONE, between, `p${i + 1}`)
    expect((await bandText($))[1]).toMatch(FILES_QUESTION_ROW)
    await typed($, 'composer')
    expect(await band($)).toBeUndefined()
  }
  expect(logs.filter(l => /took a question to Dan/.test(l))).toEqual([])
})

const shortHeld = async ($: Engine, w: { turn: unknown }, asked: string, after: string, between: string[] = [], id = 'p1') => {
  const as = (lines: string[]) => lines.join('\n').replaceAll('"p1"', `"${id}"`)
  w.turn = as([prompt(), wrote(asked)])
  expect((await turnStop($, asked)).block).toMatch(QUESTION_HOLD)
  w.turn = as([prompt(), wrote(asked), questionHeld(), ...between, wrote(after)])
  expect((await turnStop($, after, true)).block).toBeUndefined()
}
const MERGE_PR = 'The branch is green.\n\nShould I merge the pull request now?'
const MERGE_NOW = 'The review is still running.\n\nDo you want me to merge #6073 now or wait for the review?'
const MERGE_IT = 'The branch is green.\n\nShould I merge it?'

test('a short held question stays pinned after a picker or a list about the same work that shares only some of its words (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(MERGE_PR)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  const turns: [string, string, string[], RegExp][] = [
    [MERGE_PR, 'Reviewed.', [pickerAsking('b1', 'Which pull request should be reviewed first?', ['#12', '#13']), pickerAnswered('b1')], /^1\. Should I merge the pull request now\?/],
    [MERGE_PR, '**Decided for you**\n- Opened a pull request for the reader fix, as a draft.', [], /^1\. Should I merge the pull request now\?/],
    [MERGE_NOW, 'Taken.', [pickerAsking('b1', 'Round 3 of the #6073 review: which version should the builder take?', ['Asked', 'Bigger']), pickerAnswered('b1')], /^1\. Do you want me to merge #6073 now or wait for the review\?/],
    [MERGE_NOW, '**Decided for you**\n- Filed #6090 from the #6073 review at p3: the reader drops a cut title.', [], /^1\. Do you want me to merge #6073 now or wait for the review\?/],
  ]
  for (const [i, [asked, after, between, row]] of turns.entries()) {
    await shortHeld($, w, asked, after, between, `p${i + 1}`)
    expect((await bandText($))[1]).toMatch(row)
    await typed($, 'composer')
    expect(await band($)).toBeUndefined()
  }
  expect(logs.filter(l => /took a question to Dan/.test(l))).toEqual([])
})

test('a held question of one word stays pinned after a picker or a list that only uses that word (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(MERGE_IT)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  const turns: [string, string, string[], RegExp][] = [
    ['The plan is written.\n\nProceed?', 'Taken.', [pickerAsking('b1', 'Which issue should we proceed with next?', ['#12', '#13']), pickerAnswered('b1')], /^1\. Proceed\?/],
    ['The branch is green.\n\nMerge?', 'Done.\n\n**Decided for you**\n- Filed #6090 to merge the two readers. Close it to undo.', [], /^1\. Merge\?/],
  ]
  for (const [i, [asked, after, between, row]] of turns.entries()) {
    await shortHeld($, w, asked, after, between, `p${i + 1}`)
    expect((await bandText($))[1]).toMatch(row)
    await typed($, 'composer')
    expect(await band($)).toBeUndefined()
  }
  expect(logs.filter(l => /took a question to Dan/.test(l))).toEqual([])
})

test('a held question too short to be told by its words is let go by a picker or a list that quotes it word for word (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(MERGE_IT)].join('\n') })
  await start($)
  await shortHeld($, w, MERGE_IT, 'Merged.', [pickerAsking('b1', 'Should I merge it?', ['Merge', 'Leave it']), pickerAnswered('b1')])
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => /took a question to Dan as asked in a picker he answered or closed: "Should I merge it\?"/.test(l))).toHaveLength(1)
  await shortHeld($, w, MERGE_IT, 'Merged.\n\n**Decided for you**\n- "Should I merge it?": merged it. Revert the merge commit to undo.', [], 'p2')
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => /took a question to Dan as decided under "Decided for you": "Should I merge it\?"/.test(l))).toHaveLength(1)
})

test('a hold the record shows, with the reply before it out of the reader\'s reach, pins the question the session kept (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  const wait = 'I will wait for your answer on filing both fixes before I go on.'
  w.turn = [prompt(), questionHeld(), wrote(wait)].join('\n')
  expect((await turnStop($, wait, true)).block).toBeUndefined()
  expect((await bandText($))[1]).toMatch(FILES_QUESTION_ROW)
})

test('the fixed line written with no full stop, or as a list item, still lets the question go (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  for (const [i, line] of ['Not a question for Dan', '- Not a question for Dan.'].entries()) {
    await heldThenSaid($, w, `That was me thinking aloud.\n\n${line}`, [], `p${i + 1}`)
    expect(await band($)).toBeUndefined()
    expect(logs.filter(l => /let a question go as not one for Dan: "Do you want me to file and build both fixes/.test(l))).toHaveLength(i + 1)
  }
})

test('a held turn that ends on no question has the question it was held for pinned, whatever its reply says (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  const replies = [
    'I will wait for your answer on filing both fixes before I go on.',
    'Reflection: nothing to add this turn.',
    '**Decided for you**\n\n- Opened issue #12 at p3 in the Backlog milestone. Close it to undo.',
    'Reflection done.\n\n**Decided for you**\n- Filed #6101 at p3 in the hooks milestone: the reader stops early on a long record.',
    '**Decided for you**\n\nI filed and built both fixes. Close the two pull requests to undo it.',
  ]
  for (const [i, after] of replies.entries()) {
    await heldThenSaid($, w, after, [], `p${i + 1}`)
    expect((await bandText($))[1]).toMatch(FILES_QUESTION_ROW)
    await typed($, 'composer')
    expect(await band($)).toBeUndefined()
  }
})

test('a held turn that says in the fixed line that it was no question for Dan pins nothing, and the log names the question let go (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  await heldThenSaid($, w, 'That was a line from the draft, quoted badly.\n\nNot a question for Dan.')
  expect(await band($)).toBeUndefined()
  expect(logs.some(l => /let a question go as not one for Dan: "Do you want me to file and build both fixes/.test(l))).toBe(true)
})

test('a held turn whose picker closed while Dan was away, came back empty or failed its input check has its question pinned (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  const result = (more: object) => JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, resultOf: 'a2', ...more })
  for (const [i, more] of [{ isError: false, isAway: true }, { isError: false, isEmpty: true }, { isError: true }].entries()) {
    await heldThenSaid($, w, 'The picker closed with no answer, so the question above stands.', [pickerCall('a2'), result(more)], `p${i + 1}`)
    expect((await bandText($))[1]).toMatch(FILES_QUESTION_ROW)
    await typed($, 'composer')
    expect(await band($)).toBeUndefined()
  }
})

test('a question whose picker closed while Dan was away is held, where one he answered is not (#6073)', withKit, async ($, on) => {
  const away = JSON.stringify({ type: 'user', promptId: 'p1', isOurs: false, resultOf: 'a1', isError: false, isAway: true })
  world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY), pickerCall('a1'), away].join('\n') })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
})

test('the picker was refused and the question asked in plain text: held once, and ending on it again pins it on the steps card (#6073)', withKit, async ($, on) => {
  const { w, mem } = world(on, { turn: afterRefusal() })
  await start($)
  expect((await turnStop($, REFUSED_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  expect(await band($)).toBeUndefined()
  w.turn = [afterRefusal(), questionHeld(), wrote(REFUSED_PICKER_REPLY)].join('\n')
  expect((await turnStop($, REFUSED_PICKER_REPLY, true)).block).toBeUndefined()
  const text = await bandText($)
  expect(text[1]).toBe(`1. ${REFUSED_PICKER_QUESTION}`)
  expect(stored(mem)).toBeUndefined()
})

test('a picker refused only after the hold pins the question the turn was held for (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  const after = 'The picker was refused as well, so the question above stands.'
  w.turn = [prompt(), wrote(NO_PICKER_REPLY), questionHeld(), pickerCall('a2'), pickerRefused('a2'), wrote(after)].join('\n')
  expect((await turnStop($, after, true)).block).toBeUndefined()
  expect((await bandText($))[1]).toMatch(/^1\. Do you want me to file and build both fixes in the tools repository: .*\?$/)
})

test('a pinned question is one row, however many times the turn ends on it (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  await start($)
  await pinnedQuestion($, w)
  await turnStop($, REFUSED_PICKER_REPLY, true)
  expect((await bandText($)).filter(l => l.includes(REFUSED_PICKER_QUESTION))).toHaveLength(1)
})

test('a pinned question asked again with a word in bold is the same row (#6150)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  await start($)
  await pinnedQuestion($, w)
  await turnStop($, REFUSED_PICKER_REPLY.replace(' once,', ' **once**,'), true)
  expect((await bandText($)).filter(l => l.includes('Can I list the files'))).toHaveLength(1)
})

test('a pinned question is drawn as the row any step added to the card is drawn (#6073)', withCaller, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await pinnedQuestion($, w)
  const asQuestion = await bandText($)
  await typed($, 'composer')
  expect(await band($)).toBeUndefined()
  await addStep($, { title: REFUSED_PICKER_QUESTION, location: 'This session, at the prompt: type your answer', sessionOnly: true, noDone: true })
  expect((await bandText($)).slice(1)).toEqual(asQuestion.slice(1))
})

test("a pinned question goes when Dan answers by a message, and stays through a prompt that is not his (#6073)", withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await pinnedQuestion($, w)
  await typed($, 'task-notification', 'A background job finished.')
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
  await typed($, 'composer')
  expect(await band($)).toBeUndefined()
})

test('a pinned question leaves the other steps of the card where they were when Dan answers (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await hand($, [step()])
  await pinnedQuestion($, w)
  expect((await bandText($)).some(l => l.includes(REFUSED_PICKER_QUESTION))).toBe(true)
  await typed($, 'composer')
  const text = await bandText($)
  expect(text.some(l => l.includes(REFUSED_PICKER_QUESTION))).toBe(false)
  expect(text[1]).toBe('1. Turn on the WAF rule  [done-1]')
})

test('a pinned question goes when Dan answers a picker that asks it (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  pickers(on)
  await start($)
  await pinnedQuestion($, w)
  await asks($, ABOUT_THE_FILES)
  expect(await band($)).toBeUndefined()
})

test('a pinned question stays through a picker about something else that Dan answers (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  pickers(on)
  await start($)
  await pinnedQuestion($, w)
  await asks($, ABOUT_SOMETHING_ELSE)
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
})

test('a pinned question stays through a picker that asks it and that Dan closed, gave no answer to, or was away for (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  pickers(on)
  await start($)
  await pinnedQuestion($, w)
  await asks($, ABOUT_THE_FILES, { ends: 'closed' })
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
  await asks($, ABOUT_THE_FILES, { picks: '  ' })
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
  await asks($, ABOUT_THE_FILES, { ends: 'away' })
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
})

test('a pinned question stays through an answered picker that asks it in text Dan could not read whole (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  pickers(on)
  await start($)
  await pinnedQuestion($, w)
  await asks($, `${ABOUT_THE_FILES}\n\n${'It reads names, sizes and dates only. '.repeat(80)}`)
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
  await asks($, ABOUT_THE_FILES)
  expect(await band($)).toBeUndefined()
})

test('a pinned question stays through a refused picker and a subagent picker that ask it (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  pickers(on)
  await start($)
  await pinnedQuestion($, w)
  expect(await asks($, ABOUT_THE_FILES, { reason: 'NO-TRUE-REASON' })).toMatch(/^refused: /)
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
  await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 't9', agentId: 'agent-1', questions: [{ question: ABOUT_THE_FILES }] } as never)
  expect((await bandText($))[1]).toContain(REFUSED_PICKER_QUESTION)
})

test('of two pinned questions, an answered picker takes off only the one it asks (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  pickers(on)
  await start($)
  await pinnedQuestion($, w)
  await pinnedQuestion($, w, NO_PICKER_REPLY)
  expect((await bandText($)).join('\n')).toContain(REFUSED_PICKER_QUESTION)
  await asks($, ABOUT_THE_FILES)
  const left = (await bandText($)).join('\n')
  expect(left).not.toContain(REFUSED_PICKER_QUESTION)
  expect(left).toContain('Do you want me to file and build both fixes')
})

test('a question whose picker Dan answered after it was written is not held (#6073)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY), pickerCall('a1'), pickerAnswered('a1')].join('\n') })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toBeUndefined()
})

test('a reply that ends on a statement, an offer or a quoted question is not held (#6073)', withKit, async ($, on) => {
  const { w } = world(on)
  await start($)
  for (const reply of ['Both fixes are filed and built.', 'Both fixes are filed. Say so if you want the label changed too.', 'The vendor asked:\n\n> Can you confirm which paths the rule covers?']) {
    w.turn = [prompt(), wrote(reply)].join('\n')
    expect((await turnStop($, reply)).block).toBeUndefined()
  }
})

test('a session with nobody at its prompt is never held for a question (#6073)', withKit, async ($, on) => {
  world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await $.session.start({ cwd: ROOT, surface: null, isInteractive: false } as never)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toBeUndefined()
})

test('a session in sleep mode is neither held for a question nor pinned one, and awake it is held (#6073)', withSleeper, async ($, on) => {
  const { w, logs } = world(on, { turn: afterRefusal() }, {}, { ASLEEP: '1' })
  await start($)
  expect((await turnStop($, REFUSED_PICKER_REPLY)).block).toBeUndefined()
  expect(logs.filter(l => l.includes(`left a question to Dan unheld because this session is in sleep mode: "${REFUSED_PICKER_QUESTION}"`))).toHaveLength(1)
  w.turn = [afterRefusal(), questionHeld(), wrote(REFUSED_PICKER_REPLY)].join('\n')
  expect((await turnStop($, REFUSED_PICKER_REPLY, true)).block).toBeUndefined()
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => l.includes('unpinned because this session is in sleep mode'))).toHaveLength(1)
})

test('a session in sleep mode whose turn ends on no question says nothing in the log (#6073)', withSleeper, async ($, on) => {
  const { logs } = world(on, { turn: [prompt(), wrote('All three rules are saved.')].join('\n') }, {}, { ASLEEP: '1' })
  await start($)
  expect((await turnStop($, 'All three rules are saved.')).block).toBeUndefined()
  expect(logs.filter(l => l.includes('sleep mode'))).toEqual([])
})

test('awake, with the scope modes mod loaded, the question is held (#6073)', withSleeper, async ($, on) => {
  world(on, { turn: afterRefusal() }, {}, { ASLEEP: '0' })
  await start($)
  expect((await turnStop($, REFUSED_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
})

test('the question check failing lets the turn end and says so in the log (#6073)', withSleeper, async ($, on) => {
  const { logs } = world(on, { turn: afterRefusal() }, {}, { ASLEEP: 'broken' })
  await start($)
  expect((await turnStop($, REFUSED_PICKER_REPLY)).block).toBeUndefined()
  expect(logs.some(l => /could not check this turn's end for a question to Dan, so the turn ends unchecked, on "Can I list the files.*": .*the sleep record could not be read/.test(l))).toBe(true)
})

test('a turn that could not be read is not held for a question, and the log says it went unchecked (#6073)', withKit, async ($, on) => {
  const { logs } = world(on, { turn: { fails: '/t: No such file or directory' } })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toBeUndefined()
  expect(logs.some(l => /could not read this turn/.test(l) && /not checked for a question to Dan/.test(l))).toBe(true)
})

test('a question hold and a step left in prose are asked about together, and neither stands in for the other (#6073)', withKit, async ($, on) => {
  const both = `${PROSE_STEP}\n\nShall I merge #3415 once you have run it?`
  const { w } = world(on, { turn: [prompt(), wrote(both)].join('\n') })
  await start($)
  const first = (await turnStop($, both)).block ?? ''
  expect(first).toMatch(/steps tool/)
  expect(first).toContain('Your reply ends on a question to Dan in plain text')
  w.turn = [prompt(), wrote('Working.'), questionHeld(), wrote(PROSE_STEP)].join('\n')
  expect((await turnStop($, PROSE_STEP, true)).block).toMatch(/steps tool/)
  w.turn = [prompt(), wrote(PROSE_STEP), prompt(true), wrote(NO_PICKER_REPLY)].join('\n').replaceAll('"p1"', '"p2"')
  expect((await turnStop($, NO_PICKER_REPLY, true)).block).toMatch(QUESTION_HOLD)
})

test('a question that could not be shown on the card is said in the log (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: afterRefusal() }, {}, { KIT_REFUSE: 'the band is closed' })
  await start($)
  await pinnedQuestion($, w)
  expect(logs.some(l => l.includes('could not show Dan the question this turn was held for, or ended on: the card could not be shown (the band is closed)'))).toBe(true)
})

test('a turn held for a question is not held again where its record never shows the hold, and the next prompt is judged afresh (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  expect((await turnStop($, NO_PICKER_REPLY, true)).block).toBeUndefined()
  expect((await turnStop($, NO_PICKER_REPLY)).block).toBeUndefined()
  w.turn = [prompt(), wrote(NO_PICKER_REPLY), prompt().replace('"p1"', '"p2"'), wrote(NO_PICKER_REPLY)].join('\n')
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
})

test('a turn read with no prompt in it is held for a question only outside a chain a Stop hook already started, where it is pinned (#6073)', withKit, async ($, on) => {
  world(on, { turn: wrote(NO_PICKER_REPLY) })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  expect(await band($)).toBeUndefined()
  expect((await turnStop($, NO_PICKER_REPLY, true)).block).toBeUndefined()
  expect((await bandText($))[1]).toContain('Do you want me to file and build both fixes')
})

const QUESTION_ROW = `1. ${REFUSED_PICKER_QUESTION}`
const onBand = async ($: Engine, text: string) => (await bandText($)).some(l => l.includes(text))
const nextPrompt = (lines: string[]) => lines.join('\n').replaceAll('"p1"', '"p2"')

test('a pinned question has no Done and says nothing of waiting, and steps_done on it is refused and leaves it pinned (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  await start($)
  await pinnedQuestion($, w)
  expect((await bandText($)).slice(0, 2)).toEqual(['A question for you', QUESTION_ROW])
  for (const checked of ['per-you', 'checked', 'withdrawn'])
    expect(await call($, VERDICT, { step: 1, checked })).toBe(
      'refused: Step 1 is a question to Dan, not a step, so nothing is recorded on it. It leaves the card when Dan answers it, in a message or in a picker that asks it.',
    )
  expect((await bandText($)).slice(0, 2)).toEqual(['A question for you', QUESTION_ROW])
})

test('a held turn that ends on another question has both pinned, the one it was held for first (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') })
  await start($)
  const other = 'Both are filed.\n\nShall I also turn the nightly copy off until the retry ships?'
  await heldThenSaid($, w, other)
  const rows = (await bandText($)).filter(l => /^\d\. /.test(l))
  expect(rows).toHaveLength(2)
  expect(rows[0]).toMatch(/^1\. Do you want me to file and build both fixes/)
  expect(rows[1]).toBe('2. Shall I also turn the nightly copy off until the retry ships?')
})

test('a question pinned on a card carried in and not yet checked waits unseen through a message from Dan, and goes only once the card was drawn with it on (#6073)', withKit, async ($, on) => {
  const carried: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  const { w, logs } = world(on, { turn: afterRefusal() }, { [`card:${ROOT}`]: carried }, { KIT_DANS: '1' })
  await start($)
  await pinnedQuestion($, w)
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => l.includes('keeps the question this turn was held for, or ended on, on a steps card that is not shown yet, so Dan has not seen it there'))).toHaveLength(1)
  await typed($, 'composer')
  expect(await hand($, [step({ title: 'Purge the cache', url: 'https://b.example' })])).toMatch(/^Pinned/)
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(true)
  await typed($, 'composer')
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(false)
  expect(await onBand($, 'Purge the cache')).toBe(true)
})

test('a held question and a different one sharing its words, that the turn then ends on, are two rows, the held one first, and his next message takes both off (#6073)', withKit, async ($, on) => {
  const { w } = world(on, {}, {}, { KIT_DANS: '1' })
  await start($)
  const held = 'Shall I delete the old backups and rotate the keys?'
  const ended = 'Shall I rotate the keys now?'
  w.turn = [prompt(), wrote(`Both are ready.\n\n${held}`)].join('\n')
  expect((await turnStop($, `Both are ready.\n\n${held}`)).block).toMatch(QUESTION_HOLD)
  w.turn = [prompt(), wrote(`Both are ready.\n\n${held}`), questionHeld(), wrote(`Still ready.\n\n${ended}`)].join('\n')
  expect((await turnStop($, `Still ready.\n\n${ended}`, true)).block).toBeUndefined()
  expect((await bandText($)).filter(l => /^\d+\. /.test(l))).toEqual([`1. ${held}`, `2. ${ended}`])
  await typed($, 'composer')
  expect(await band($)).toBeUndefined()
})

test('a carried card holding a step and a pinned question asks for the step alone, and the question stays a question once the step is pinned again (#6073)', withKit, async ($, on) => {
  const carried: StepsCard = { heading: 'Cloudflare WAF', steps: [{ title: 'Purge the cache', url: 'https://b.example' }] }
  const { w } = world(on, { turn: afterRefusal() }, { [`card:${ROOT}`]: carried }, { KIT_DANS: '1' })
  await start($)
  await pinnedQuestion($, w)
  const note = (await context($)).find(b => b.name === 'manualSteps')?.text ?? ''
  expect(note.split('\n').filter(l => l.startsWith('- '))).toEqual(['- step 1: Purge the cache (https://b.example)'])
  expect(note).not.toContain(REFUSED_PICKER_QUESTION)
  expect(await hand($, [step({ title: 'Purge the cache', url: 'https://b.example' })])).toMatch(/^Pinned/)
  expect(await call($, VERDICT, { step: 2, checked: 'per-you' })).toMatch(/is a question to Dan, not a step/)
  await typed($, 'composer')
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(false)
  expect(await onBand($, 'Purge the cache')).toBe(true)
})

test('a carried card left with only a pinned question, its steps now another session\'s, shows the question and asks for nothing (#6073)', withOwners, async ($, on) => {
  const env: Record<string, string> = {}
  const w = world(on, { turn: afterRefusal() }, heldBy('s9', [EDIT]), env)
  await start($)
  await pinnedQuestion($, w.w)
  expect(await band($)).toBeUndefined()
  Object.assign(w.mem, heldBy('s2', [EDIT]))
  env.OPEN = 's2'
  expect((await context($)).find(b => b.name === 'manualSteps')).toBeUndefined()
  const lines = await bandText($)
  expect(lines[0]).toContain('A question for you')
  expect(lines.filter(l => /^\d+\. /.test(l))).toEqual([`1. ${REFUSED_PICKER_QUESTION}`])
})

test('a message that only reports a step done leaves a pinned question on the card, and one that says more takes it off (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await hand($, [step(), step({ title: 'Purge the cache' })])
  await pinnedQuestion($, w)
  for (const report of ['step 1 done', 'Step 2 done.', 'steps 1 and 2 are done']) {
    await typed($, 'composer', report)
    expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(true)
  }
  await typed($, 'composer', 'step 2 done, and yes, list them')
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(false)
  expect(await onBand($, 'Purge the cache')).toBe(true)
})

for (const { said, isPinned, title } of [
  { said: 'step 2 done', isPinned: true, title: 'a message that only reports a step done is no answer to a held question, which is still pinned' },
  { said: 'step 2 done, and yes, file both', isPinned: false, title: 'a message that reports a step done and says more answers a held question, which is not pinned' },
])
  test(`${title} (#6073)`, withKit, async ($, on) => {
    const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') }, {}, { KIT_DANS: '1' })
    await start($)
    await hand($, [step(), step({ title: 'Purge the cache' })])
    await turnStop($, NO_PICKER_REPLY)
    await typed($, 'composer', said)
    w.turn = [prompt(), wrote(NO_PICKER_REPLY), questionHeld(), wrote('Step 2 is recorded.')].join('\n')
    expect((await turnStop($, 'Step 2 is recorded.', true)).block).toBeUndefined()
    expect(await onBand($, 'Do you want me to file and build both fixes')).toBe(isPinned)
  })

const answeredWhile = ($: Engine, on: On, key: string) => {
  const seen = { isArmed: false, answers: 0 }
  on('state.set', async ($s, e, next) => {
    const r = await next(e)
    if (!seen.isArmed || (e as { key?: string }).key !== key) return r
    seen.isArmed = false
    await typed($, 'composer', 'Yes, list them')
    seen.answers++
    return r
  })
  return seen
}

test('a question Dan answers while the last step is being recorded does not come back (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  const race = answeredWhile($, on, 'card')
  await start($)
  await hand($, [step()])
  await pinnedQuestion($, w)
  race.isArmed = true
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect(race.answers).toBe(1)
  expect(await band($)).toBeUndefined()
})

test('a question Dan answers while the steps are being pinned again does not come back (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  const race = answeredWhile($, on, 'pinnedAt')
  await start($)
  await hand($, [step()])
  await pinnedQuestion($, w)
  race.isArmed = true
  expect(await hand($, [step(), step({ title: 'Purge the cache' })])).toMatch(/^Pinned/)
  expect(race.answers).toBe(1)
  expect((await bandText($)).filter(l => /^\d+\. /.test(l)).map(l => l.slice(0, 20))).toEqual(['1. Turn on the WAF r', '2. Purge the cache  '])
})

test('a question Dan answers while a pin stands down for another session does not come back with the card it puts back (#6073)', withOwners, async ($, on) => {
  const env: Record<string, string> = { OPEN: 's2', KIT_DANS: '1' }
  const { w } = world(on, { turn: afterRefusal() }, {}, env)
  const race = answeredWhile($, on, 'card')
  await start($)
  await hand($, [step({ title: 'Purge the cache' })])
  await pinnedQuestion($, w)
  env.RACE = JSON.stringify(withField('s2', [EDIT], { pinnedAt: 0 }))
  race.isArmed = true
  expect(await hand($, [step({ title: EDIT.title, url: EDIT.url })])).toMatch(/^refused: /)
  expect(race.answers).toBe(1)
  expect(await onBand($, 'Purge the cache')).toBe(true)
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(false)
})

const awayAwake: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const isAway = async () => (await built.env.get('AWAY')) === '1'
      return { ...built, scopeModes: { isAway, hold: async () => ({ isHeld: await isAway() }), isAsleep: async () => false } }
    })
  },
}

test('a question pinned on a card held while Dan was away waits unseen through a message from him, and goes only once the card was drawn with it on (#6073)', { plugins: [modKit, awayAwake] }, async ($, on) => {
  const env: Record<string, string> = { AWAY: '1', KIT_DANS: '1' }
  const { w, logs } = world(on, { turn: afterRefusal() }, {}, env)
  await start($)
  expect(await hand($, [step()])).toMatch(/Dan is away/)
  await pinnedQuestion($, w)
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => l.includes('on a steps card that is not shown yet, so Dan has not seen it there'))).toHaveLength(1)
  await typed($, 'bridge')
  env.AWAY = ''
  expect(await hand($, [step()])).toMatch(/^Pinned/)
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(true)
  await typed($, 'composer')
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(false)
})

test('a pinned question does not stand in for a step left in prose: the step is still asked for (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  await start($)
  await pinnedQuestion($, w)
  w.turn = nextPrompt([prompt(), wrote(PROSE_STEP)])
  expect((await turnStop($, PROSE_STEP)).block).toMatch(/steps tool/)
})

test('a pinned question that names a slash command does not cover that command handed to Dan to type (#6073)', withKit, async ($, on) => {
  const asksIt = 'The brief is written.\n\nShall I start /plan-council on the import of the galleries for you?'
  const { w } = world(on, { turn: [prompt(), wrote(asksIt)].join('\n') })
  await start($)
  expect((await turnStop($, asksIt)).block).toMatch(QUESTION_HOLD)
  w.turn = [prompt(), wrote(asksIt), questionHeld(), wrote(asksIt)].join('\n')
  await turnStop($, asksIt, true)
  expect(await onBand($, '/plan-council')).toBe(true)
  w.turn = nextPrompt([prompt(), wrote(TYPED_STEP)])
  expect((await turnStop($, TYPED_STEP)).block).toMatch(/`\/plan-council`/)
})

test('a card left with only a pinned question does not cover a page of steps published again (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal(), files: { [PAGE]: STEPS_PAGE } })
  await start($)
  await publish($, PAGE)
  await hand($, [step()])
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  await publish($, PAGE)
  expect((await turnStop($, PUBLISHED)).block).toBeUndefined()
  await pinnedQuestion($, w)
  await call($, VERDICT, { step: 1, checked: 'checked' })
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(true)
  await publish($, PAGE)
  w.turn = nextPrompt([prompt(), wrote(PUBLISHED)])
  expect((await turnStop($, PUBLISHED)).block).toMatch(/^You published a page that gives Dan steps/)
})

test('the last step recorded beside a pinned question tells the goal box, and leaves the question under its own heading (#6073)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const sets = emptiedSets(on)
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await hand($, [step()])
  await pinnedQuestion($, w)
  expect((await bandText($))[0]).toBe('Cloudflare WAF  waiting on you')
  expect(await call($, VERDICT, { step: 1, checked: 'checked' })).toBe('Every step is finished. The question to Dan stays pinned until he answers it.')
  expect(sets).toEqual([{ at: EMPTIED_AT, done: 1 }])
  expect((await bandText($)).slice(0, 2)).toEqual(['A question for you', QUESTION_ROW])
  await typed($, 'composer')
  expect(await band($)).toBeUndefined()
  expect(sets).toHaveLength(1)
})

test('a step another mod adds after a pinned question goes before it under its own heading, and is recorded as the open step (#6073)', withCaller, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() })
  await start($)
  await pinnedQuestion($, w)
  expect(await addStep($)).toEqual({ isShown: true })
  const text = await bandText($)
  expect(text[0]).toBe('The morning after sleep mode  waiting on you')
  expect(text[1]).toBe(`1. ${MORNING.title}  [done-1]`)
  expect(text.filter(l => l.includes(REFUSED_PICKER_QUESTION))).toEqual([`2. ${REFUSED_PICKER_QUESTION}`])
  expect(await call($, VERDICT, { step: 1, checked: 'per-you' })).toBe('Every step is finished. The question to Dan stays pinned until he answers it.')
  expect((await bandText($)).slice(0, 2)).toEqual(['A question for you', QUESTION_ROW])
})

test('a message from Dan after the hold and before the turn ends again means no pin, and the log says so (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  await typed($, 'composer')
  w.turn = [prompt(), wrote(NO_PICKER_REPLY), questionHeld(), wrote(NO_PICKER_REPLY)].join('\n')
  expect((await turnStop($, NO_PICKER_REPLY, true)).block).toBeUndefined()
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => l.includes('pinned no question to Dan because he sent a message after the turn was held for it: "Do you want me to file and build both fixes'))).toHaveLength(1)
})

const answeredThenEndedOn = async ($: Engine, w: { turn: unknown }, held: string, ended: string) => {
  const first = `The checks are green.\n\n${held}`
  const second = `That is done.\n\n${ended}`
  w.turn = [prompt(), wrote(first)].join('\n')
  expect((await turnStop($, first)).block).toMatch(QUESTION_HOLD)
  await typed($, 'composer')
  w.turn = [prompt(), wrote(first), questionHeld(), wrote(second)].join('\n')
  expect((await turnStop($, second, true)).block).toBeUndefined()
}
const questionRows = async ($: Engine) => (await bandText($)).filter(l => /^\d+\. /.test(l))

for (const [about, held, ended] of [
  ['about something else', 'Should I merge the pull request now?', 'Should I delete the branch now?'],
  ['about the same pull request, asking another thing', 'Should I merge the pull request now?', 'Should I close the pull request now?'],
  ['about the same work, sharing most of its words', 'Should the pull request for the nightly copy retry be merged before the release?', 'Should the pull request for the nightly copy retry be split before the release?'],
  ['about a file whose name differs only in its marks', 'Should I delete __init__.py now?', 'Should I delete init.py now?'],
  ['that asks for more than the one he answered','Should I merge the pull request now?', 'Should I merge the pull request now and delete the branch?'],
] as const)
  test(`after a message from Dan answers a held question, a question ${about}, that the turn then ends on is pinned, and the log names only the one left out (#6073)`, withKit, async ($, on) => {
    const { w, logs } = world(on, {}, {}, { KIT_DANS: '1' })
    await start($)
    await answeredThenEndedOn($, w, held, ended)
    expect(await questionRows($)).toEqual([`1. ${ended}`])
    const left = logs.filter(l => l.includes('because he sent a message after the turn was held for it'))
    expect(left.every(l => l.includes(`"${held}"`) && !l.includes(ended))).toBe(true)
  })

test('after a message from Dan answers a held question, a turn that ends on another has the held one left out and named in the log, and the other pinned (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, {}, {}, { KIT_DANS: '1' })
  await start($)
  await answeredThenEndedOn($, w, 'Should I merge the pull request now?', 'Should I delete the branch now?')
  expect(await questionRows($)).toEqual(['1. Should I delete the branch now?'])
  expect(logs.filter(l => l.includes('because he sent a message after the turn was held for it'))).toEqual([
    'Manual steps left a question to Dan unpinned because he sent a message after the turn was held for it: "Should I merge the pull request now?"',
  ])
})

test('after a message from Dan answers a held question, the same question asked again with other opening words is not pinned (#6073)', withKit, async ($, on) => {
  const { w, logs } = world(on, {}, {}, { KIT_DANS: '1' })
  await start($)
  await answeredThenEndedOn($, w, 'Should I merge the pull request now?', 'Do you want me to **merge the pull request now**?')
  expect(await band($)).toBeUndefined()
  expect(logs.filter(l => l.includes('because he sent a message after the turn was held for it'))).toHaveLength(1)
})

test('a prompt that is not Dan\'s, a slash command of his, or a message of his that a hook dropped, after the hold, leaves the pin to be made (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: [prompt(), wrote(NO_PICKER_REPLY)].join('\n') }, {}, { KIT_DANS: '1' })
  await start($)
  expect((await turnStop($, NO_PICKER_REPLY)).block).toMatch(QUESTION_HOLD)
  await typed($, 'task-notification', 'A background job finished.')
  await ($ as unknown as { prompt: { submit: (e: object) => Promise<unknown> } }).prompt.submit({ text: '/context', command: 'context', origin: { kind: 'composer' } })
  w.drops = 'a hook beneath dropped it'
  await typed($, 'composer')
  w.turn = [prompt(), wrote(NO_PICKER_REPLY), questionHeld(), wrote(NO_PICKER_REPLY)].join('\n')
  expect((await turnStop($, NO_PICKER_REPLY, true)).block).toBeUndefined()
  expect(await onBand($, 'Do you want me to file and build both fixes')).toBe(true)
})

test('a pinned question stays through a slash command of Dan\'s and through a message of his that a hook dropped (#6073)', withKit, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await pinnedQuestion($, w)
  await ($ as unknown as { prompt: { submit: (e: object) => Promise<unknown> } }).prompt.submit({ text: '/context', command: 'context', origin: { kind: 'composer' } })
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(true)
  w.drops = 'a hook beneath dropped it'
  await typed($, 'composer')
  expect(await onBand($, REFUSED_PICKER_QUESTION)).toBe(true)
  w.drops = undefined
  await typed($, 'composer')
  expect(await band($)).toBeUndefined()
})

const pressButton = async ($: Engine, element: string) =>
  (await ($ as unknown as { command: { run: (e: object) => Promise<{ text?: string }> } }).command.run({ command: 'press', args: element })).text

test('a Done press on a pinned question, or another mod finishing or withdrawing it by its title, changes nothing and sends Claude nothing (#6073)', withCaller, async ($, on) => {
  const { w, prompts, toasts } = world(on, { turn: afterRefusal() })
  await start($)
  await pinnedQuestion($, w)
  const before = await bandText($)
  expect(before[1]).toBe(QUESTION_ROW)
  for (const element of ['manual-steps:done-1', 'manual-steps:done']) expect(await pressButton($, element)).toBe('true')
  expect(await finishStep($, REFUSED_PICKER_QUESTION)).toEqual({ isFinished: false })
  expect(await askNoun($, 'WithdrawStep', { title: REFUSED_PICKER_QUESTION })).toEqual({ isWithdrawn: false })
  expect({ prompts, held: w.held, toasts }).toEqual({ prompts: [], held: [], toasts: [] })
  expect(await bandText($)).toEqual(before)
  await addStep($)
  await pressButton($, 'manual-steps:done-1')
  expect(w.held[0]).toContain('the prompt telling Claude a step is done')
})

test('a step keeps its number when a pinned question leaves the card, whether it was pinned before the question or after it (#6073)', withCaller, async ($, on) => {
  const { w } = world(on, { turn: afterRefusal() }, {}, { KIT_DANS: '1' })
  await start($)
  await hand($, [step()])
  await pinnedQuestion($, w)
  await addStep($, { title: MORNING.title, location: MORNING.location })
  const numbered = async () => (await bandText($)).filter(l => /^\d+\. /.test(l)).map(l => l.replace(/  \[done-\d+\]$/, ''))
  expect(await numbered()).toEqual(['1. Turn on the WAF rule', `2. ${MORNING.title}`, `3. ${REFUSED_PICKER_QUESTION}`])
  await typed($, 'composer')
  expect(await numbered()).toEqual(['1. Turn on the WAF rule', `2. ${MORNING.title}`])
})

const pickerKeeps = (on: On, kept: Record<string, unknown>, fails?: string) =>
  on('state.get', ($, e, next) => {
    const ref = e as unknown as { plugin?: string; key: string }
    if (ref.plugin !== 'picker-manners' && ref.plugin !== 'handoff') return next(e)
    if (fails !== undefined) return { deny: fails } as never
    return { value: { value: kept[ref.key], version: 1 } } as never
  })
const ASKING_STEP = {
  title: 'Decide whether I may retry two saves that timed out (needed before about 4:00 PM ET)',
  location: 'This session, where you type your messages to me',
  clicks: ['Paste the line below to say yes, or type no', "Yes covers two things, both on this Mac: downloading the failed import's logs, and the harbor agent's edit of three files"],
  value: "Yes, retry the log download and the harbor agent's three file edit, up to five tries each",
  checked: 'not-done',
}
const ASKED_AGAIN = "May I send the failed import's log download and the harbor agent's three file edit again unchanged, with up to five tries each?"
const ONE_CLICK = { ...ASKING_STEP, clicks: ASKING_STEP.clicks.join('. ') }
const MERGE_STEP = { title: 'May I merge the harbor import now?', location: 'paste it where you type your messages to me', checked: 'not-done' }
const MERGE_ASKED = 'Should I merge the harbor import now?'

test('a step that only asks Dan for a yes is refused with nothing pinned, and the card already there stays as it was (#6161)', withKit, async ($, on) => {
  const { mem } = world(on)
  pickerKeeps(on, {})
  await start($)
  expect(await hand($, [step()])).toMatch(/^Pinned/)
  const before = await bandText($)
  const said = await hand($, [step({ title: 'Purge the cache' }), ASKING_STEP])
  expect(said).toMatch(/^refused: Nothing was pinned: step 2 \("Decide whether I may retry/)
  expect(said).toContain('"Decided for you"')
  expect(await bandText($)).toEqual(before)
  expect(stored(mem)?.steps.map(s => s.title)).toEqual(['Turn on the WAF rule'])
})

test('a step that asks is pinned with a reason that is true, read from what Dan said to the picker mod, and its kind is not drawn (#6161)', withKit, async ($, on) => {
  world(on)
  pickerKeeps(on, { said: ['Please ask me before the harbor import is merged.'] })
  await start($)
  expect(await hand($, [{ ...MERGE_STEP, needs: 'he-asked', quote: 'ask me before the quarry import is merged' }])).toMatch(/^refused: [\s\S]*"he-asked" is not true of this step/)
  expect(await hand($, [{ ...MERGE_STEP, needs: 'he-asked', quote: 'ask me before the harbor import is merged' }])).toMatch(/^Pinned/)
  const text = (await bandText($)).join('\n')
  expect(text).toContain(MERGE_STEP.title)
  expect(text).not.toMatch(/Needs:|he-asked/)
})

test('the words a tool said and a quote another question took are read from the picker mod too (#6161)', withKit, async ($, on) => {
  world(on)
  pickerKeeps(on, {
    said: ['Please ask me before the harbor import is merged.'],
    quoted: [{ quote: 'ask me before the harbor import is merged', question: 'merge the harbor import on monday' }],
    toolSaid: ['the held harbor import merge needs more before it is merged a person has to say yes first'],
  })
  await start($)
  expect(await hand($, [{ ...MERGE_STEP, needs: 'he-asked', quote: 'ask me before the harbor import is merged' }])).toMatch(/taken by another one/)
  expect(await hand($, [{ ...MERGE_STEP, title: 'May I merge the harbor import that is held?', needs: 'tool-asked', quote: 'a person has to say yes first' }])).toMatch(/^Pinned/)
})

test('a step that asks is pinned while an interview Dan asked for is running (#6161)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  world(on)
  pickerKeeps(on, { interview: true, interviewAt: EMPTIED_AT - 1_000 })
  await start($)
  expect(await hand($, [MERGE_STEP])).toMatch(/^Pinned/)
})

test('a step that asks is pinned where what Dan said cannot be read, and the log says it went unjudged (#6161)', withKit, async ($, on) => {
  const { logs } = world(on)
  pickerKeeps(on, {}, 'the state could not be read')
  await start($)
  expect(await hand($, [MERGE_STEP])).toMatch(/^Pinned/)
  expect(logs.filter(l => l.includes('pinned a step that only asks Dan without judging its reason'))).toHaveLength(1)
})

test('steps Dan does himself are pinned with no reason asked for, a database approval among them, and what one needs from another is drawn (#6161)', withKit, async ($, on) => {
  world(on, { wide: true })
  pickerKeeps(on, {})
  await start($)
  const approval = { title: 'Approve the file retention check going live', location: 'paste it where you type your messages to me', clicks: ['Paste the approval', 'Press Return'], value: 'I approve applying migration 20300101000800_file_retention.sql to the production database with supabase db push', checked: 'not-done' }
  expect(await hand($, [step({ needs: 'the password made in step 1' }), approval])).toMatch(/^Pinned/)
  const text = ((await paneShown($))?.lines ?? []).map(textOf).join('\n')
  expect(text).toContain('Needs: the password made in step 1')
  expect(text).toContain(approval.title)
})

const endsOn = async ($: Engine, w: { turn: unknown }, question: string) => {
  const reply = `Both are ready.\n\n${question}`
  w.turn = [afterRefusal(reply), questionHeld(), wrote(reply)].join('\n')
  return turnStop($, reply)
}
const numberedRows = async ($: Engine) => (await bandText($)).filter(l => /^\d+\. /.test(l)).map(l => l.replace(/  \[done-\d+\]$/, ''))

test('a question a step on the card already asks is not pinned again as a row, and the log says so (#6161)', withKit, async ($, on) => {
  const { w, logs } = world(on)
  pickerKeeps(on, {})
  await start($)
  expect(await hand($, [{ ...MERGE_STEP, needs: 'design' }])).toMatch(/^Pinned/)
  await endsOn($, w, MERGE_ASKED)
  expect(await numberedRows($)).toEqual([`1. ${MERGE_STEP.title}`])
  expect(logs.filter(l => l.includes('because a step on the card already asks it'))).toHaveLength(1)
})

for (const [about, step, asked] of [
  ['for production beside a step that asks for staging', { ...MERGE_STEP, title: 'Decide whether I may delete the old harbor nightly staging branch' }, 'Should I delete the old harbor nightly production branch?'],
  ['for staging beside a step that asks for production', { ...MERGE_STEP, title: 'Decide whether I may delete the old harbor nightly production branch' }, 'Should I delete the old harbor nightly staging branch?'],
  ['that asks what a step asks in other words', ONE_CLICK, ASKED_AGAIN],
] as const)
  test(`a question ${about} is on the card too, whichever came first (#6161)`, withKit, async ($, on) => {
    const { w } = world(on)
    pickerKeeps(on, {})
    await start($)
    expect(await hand($, [{ ...step, needs: 'spending' }])).toMatch(/^Pinned/)
    await endsOn($, w, asked)
    expect(await numberedRows($)).toEqual([`1. ${step.title}`, `2. ${asked}`])
    expect(await hand($, [{ ...step, needs: 'spending' }])).toMatch(/^Pinned/)
    expect(await numberedRows($)).toEqual([`1. ${step.title}`, `2. ${asked}`])
  })

test('a question about another thing is pinned beside a step that asks (#6161)', withKit, async ($, on) => {
  const { w } = world(on)
  pickerKeeps(on, {})
  await start($)
  expect(await hand($, [{ ...MERGE_STEP, title: 'May I merge pull request 12?', needs: 'design' }])).toMatch(/^Pinned/)
  await endsOn($, w, 'May I merge pull request 13?')
  expect(await numberedRows($)).toEqual(['1. May I merge pull request 12?', '2. May I merge pull request 13?'])
})

test('a question is pinned where the step that asks it is on a card Dan is not shown yet (#6161)', withKit, async ($, on) => {
  const carried: StepsCard = { heading: 'Harbor', steps: [{ title: 'May I merge pull request 12?', location: 'this session' }] }
  const { w, logs } = world(on, {}, { [`card:${ROOT}`]: carried })
  pickerKeeps(on, {})
  await start($)
  await endsOn($, w, 'May I merge pull request 12?')
  expect(logs.filter(l => l.includes('because a step on the card already asks it'))).toEqual([])
  expect(logs.filter(l => l.includes('on a steps card that is not shown yet'))).toHaveLength(1)
})

test('a step that asks what a question row asks takes that row\'s place, and a row that asks another thing stays (#6161)', withKit, async ($, on) => {
  const { w } = world(on)
  pickerKeeps(on, {})
  await start($)
  await endsOn($, w, MERGE_ASKED)
  w.turn = nextPrompt([prompt()])
  await endsOn($, w, 'May I merge pull request 13?')
  expect(await numberedRows($)).toEqual([`1. ${MERGE_ASKED}`, '2. May I merge pull request 13?'])
  expect(await hand($, [{ ...MERGE_STEP, needs: 'design' }])).toMatch(/^Pinned/)
  expect(await numberedRows($)).toEqual([`1. ${MERGE_STEP.title}`, '2. May I merge pull request 13?'])
})

const contextNote = async ($: Engine) => {
  const { blocks } = await ($ as unknown as { prompt: { context: (e: object) => Promise<{ blocks: { name: string; text: string }[] }> } }).prompt.context({ blocks: [] })
  return blocks.find(b => b.name === 'manualSteps')?.text ?? ''
}
const MERGE_CARRIED = { title: MERGE_STEP.title, location: MERGE_STEP.location, clicks: ['Paste the line below to say yes', 'Or type no'], value: 'Yes, merge the harbor import' }
const KEPT_CARD = (...steps: object[]) => ({ [`card:${ROOT}`]: { heading: 'Harbor import', steps } as unknown as StepsCard })

test('a step that asks is kept with a mark that it passed (#6161)', withKit, async ($, on) => {
  const { mem } = world(on)
  pickerKeeps(on, { said: ['Please ask me before the harbor import is merged.'] })
  await start($)
  expect(await hand($, [step(), { ...MERGE_STEP, needs: 'he-asked', quote: 'ask me before the harbor import is merged' }])).toMatch(/^Pinned/)
  expect(stored(mem)?.steps.map(s => s.isAskPassed)).toEqual([undefined, true])
})

test('a step that asks and went unjudged is kept with no such mark (#6161)', withKit, async ($, on) => {
  const { mem } = world(on)
  pickerKeeps(on, {}, 'the state could not be read')
  await start($)
  expect(await hand($, [MERGE_STEP])).toMatch(/^Pinned/)
  expect(stored(mem)?.steps.map(s => s.isAskPassed)).toEqual([undefined])
})

test('a carried step that asks and was judged is pinned again unchanged with no reason, which the note says with its fields, and keeps its mark (#6161)', withKit, async ($, on) => {
  const { mem } = world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true }, { title: 'Purge the cache', url: 'https://b.example' }))
  pickerKeeps(on, {})
  await start($)
  const note = await contextNote($)
  expect(note).toContain(JSON.stringify(MERGE_CARRIED))
  expect(note).toContain('no reason is asked for')
  const fields = JSON.parse(/\{"title".*\}/.exec(note)?.[0] ?? '{}') as object
  expect(await hand($, [{ ...fields, checked: 'not-done' }, step({ title: 'Purge the cache', url: 'https://b.example' })])).toMatch(/^Pinned/)
  expect(stored(mem)?.steps.map(s => s.isAskPassed)).toEqual([true, undefined])
  expect(await hand($, [{ ...fields, checked: 'not-done' }])).toMatch(/^Pinned/)
})

test('beside a step that passed, a new one that asks is the only one named as needing a reason (#6161)', withKit, async ($, on) => {
  world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true }))
  pickerKeeps(on, {})
  await start($)
  const said = await hand($, [{ ...MERGE_CARRIED, checked: 'not-done' }, ASKING_STEP])
  expect(said).toMatch(/^refused: Nothing was pinned: step 2 \("Decide whether I may retry/)
  expect(said).not.toContain('Step 1:')
  expect(said).toContain('Then pin the other step without it.')
})

test('a carried step that asks is judged afresh once any of its words change, or where nothing kept says it was judged, and a session cannot say so itself (#6161)', withKit, async ($, on) => {
  const { mem } = world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true }, { ...ASKING_STEP, checked: undefined }))
  pickerKeeps(on, {})
  await start($)
  const before = stored(mem)
  for (const change of [{ title: 'May I merge the quarry import now?' }, { value: 'Yes, merge the harbor import and delete its branch' }, { clicks: ['Paste the line below to say yes'] }, { location: 'This session' }])
    expect([change, await hand($, [{ ...MERGE_CARRIED, checked: 'not-done', ...change }])]).toEqual([change, expect.stringMatching(/^refused: Nothing was pinned/)])
  expect(await hand($, [{ ...ASKING_STEP, isAskPassed: true }])).toMatch(/^refused: Nothing was pinned/)
  expect(stored(mem)).toEqual(before)
})

test('the note names a carried step that asks and was never judged, and what it needs (#6161)', withKit, async ($, on) => {
  world(on, {}, KEPT_CARD({ ...ASKING_STEP, checked: undefined }, { title: 'Purge the cache', url: 'https://b.example' }))
  pickerKeeps(on, {})
  await start($)
  const note = await contextNote($)
  expect(note.split('\n').filter(l => l.includes('only asks Dan'))).toHaveLength(1)
  expect(note).toMatch(/step 1 only asks Dan[^\n]*true reason[^\n]*"Decided for you"/)
})

test('a step that asks and is finished on the card is judged afresh when pinned again (#6161)', withKit, async ($, on) => {
  world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true, finished: 'per-you' }, { title: 'Purge the cache', url: 'https://b.example' }))
  pickerKeeps(on, {})
  await start($)
  expect(await hand($, [{ ...MERGE_CARRIED, checked: 'not-done' }])).toMatch(/^refused: Nothing was pinned/)
})

test('the words of a refused steps call are no proof that a tool needs his yes (#6161)', withKit, async ($, on) => {
  const kept: Record<string, unknown> = {}
  world(on)
  pickerKeeps(on, kept)
  await start($)
  const said = await hand($, [MERGE_STEP])
  expect(said).toContain("it will not go on without a person's own yes")
  kept.toolSaid = yesNeededIn(said)
  expect(kept.toolSaid).toEqual([])
  const step = { ...MERGE_STEP, title: 'May I merge the import that deletes the record of a real customer?' }
  expect(await hand($, [{ ...step, needs: 'tool-asked', quote: "it will not go on without a person's own yes" }])).toMatch(/^refused: [\s\S]*"tool-asked" is not true of this step/)
})

test('a step pinned while an interview runs is kept with no mark and is judged when pinned again after it, and one that passed before keeps its mark (#6161)', withKit, async ($, on) => {
  mock.clock(on, { now: EMPTIED_AT })
  const { mem } = world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true }))
  const kept: Record<string, unknown> = { interview: true, interviewAt: EMPTIED_AT - 1_000 }
  pickerKeeps(on, kept)
  await start($)
  expect(await hand($, [{ ...MERGE_CARRIED, checked: 'not-done' }, ASKING_STEP])).toMatch(/^Pinned/)
  expect(stored(mem)?.steps.map(s => s.isAskPassed)).toEqual([true, undefined])
  kept.interview = false
  expect(await hand($, [{ ...MERGE_CARRIED, checked: 'not-done' }, ASKING_STEP])).toMatch(/^refused: Nothing was pinned: step 2 /)
  expect(await hand($, [{ ...MERGE_CARRIED, checked: 'not-done' }])).toMatch(/^Pinned/)
})

test('a quote that let one step through is not free again for another step because the first is pinned again (#6161)', withKit, async ($, on) => {
  const quote = 'ask me before the harbor import is merged'
  world(on)
  pickerKeeps(on, { said: ['Please ask me before the harbor import is merged.'] })
  await start($)
  expect(await hand($, [{ ...MERGE_STEP, needs: 'he-asked', quote }])).toMatch(/^Pinned/)
  const other = { ...MERGE_STEP, title: 'May I delete the harbor import that was merged?', needs: 'he-asked', quote }
  expect(await hand($, [MERGE_STEP, other])).toMatch(/^refused: Nothing was pinned: step 2 [\s\S]*taken by another one/)
  expect(await hand($, [{ ...MERGE_STEP, title: 'May I merge the harbor import today?', needs: 'he-asked', quote }])).toMatch(/^Pinned/)
})

test('the words a step passed on are never in the store, whosever they are, and its mark is (#6161)', withKit, async ($, on) => {
  const { mem } = world(on)
  const tool = 'a person has to say yes first before the harbor release check starts'
  pickerKeeps(on, { said: ['Please ask me before the harbor import is merged.'], toolSaid: [`release check ${tool}`] })
  await start($)
  const release = { ...MERGE_STEP, title: 'May I start the harbor release check?' }
  const given = [{ ...MERGE_STEP, needs: 'he-asked', quote: 'ask me before the harbor import is merged' }, { ...release, needs: 'tool-asked', quote: tool }]
  expect(await hand($, given)).toMatch(/^Pinned/)
  expect(stored(mem)?.steps.map(s => s.isAskPassed)).toEqual([true, true])
  expect(JSON.stringify(mem)).not.toMatch(/passedOn|before the harbor import is merged|has to say yes first|he-asked|tool-asked/)
})

test('in a later session the words a carried step passed on let no other step through (#6161)', withKit, async ($, on) => {
  world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true }))
  pickerKeeps(on, {})
  await start($)
  const other = { ...MERGE_CARRIED, title: 'May I delete the harbor import that was merged?', checked: 'not-done', needs: 'he-asked', quote: 'ask me before the harbor import is merged' }
  expect(await hand($, [{ ...MERGE_CARRIED, checked: 'not-done' }, other])).toMatch(/^refused: Nothing was pinned: step 2 /)
})

test('the note gives a step that passed every field pinning it again takes, the check of its state among them (#6161)', withKit, async ($, on) => {
  world(on, {}, KEPT_CARD({ ...MERGE_CARRIED, isAskPassed: true }))
  pickerKeeps(on, {})
  await start($)
  expect((await contextNote($)).split('\n').find(l => l.includes('only asks Dan'))).toContain('"checked"')
})
