import { expect, mock } from 'claude-code/testing'
import { never, test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import { type Claimed, draftAgainstRecordedOf, type Judged as Draft, type Unapproved } from '../hooks/announce.ts'
import type { IsItLiveAnnouncement } from '../types/index.d.ts'
import type { ModKitBandRow } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { type Command } from './mod-kit/hooks/commands.ts'
import { ghArgs, mergeHelperArgs } from './mod-kit/hooks/gh.ts'
import { githubRepo, linkRepo, repoName } from './mod-kit/hooks/repo.ts'
import { pipelineIn } from './mod-kit/hooks/writes.ts'

// The announcement for agents a merged change owes (claude-config#3667), in a session: kept in the
// store under a key of its own when the merge lands, drafted on the card's word once the change is
// out, judged by the draft's own answer, and said in every session until it is settled. Nothing here
// calls a real Slack tool: Slack's draft tool, GitHub, and the hooks' three command lines (the merge
// gate's reader, the one comparison of a draft with its wording, and the check that the wording is
// the one the pull request claimed) are the world beneath the mod.

type Part = { text?: string; color?: string; bold?: boolean; button?: string; label?: string }
type Row = { mod: string; id: string; slot: string; lines: Part[][] }
// mod-kit, standing in (a mod cannot import another mod's files): it keeps published rows and draws
// their text and buttons, and reads a command, a gh call and a link with copies of its own readers.
const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const ref = { plugin: 'mod-kit', key: 'band' } as never
      const rows = async () => (((await built.state.get(ref)) as { value?: Row[] }).value ?? [])
      const kit = async (what: string, input: unknown) => {
        const r = await built.process.run(['__modkit', what, JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return r.stdout === '' ? undefined : JSON.parse(r.stdout)
      }
      const modkit = {
        bandRow: async (row: ModKitBandRow) => {
          // Why the band refuses a row, when a test's world makes it (asked of the world, which this module cannot read).
          const fault = (await kit('bandFault', {})) as string
          if (fault) throw new Error(fault)
          // A row published again keeps its place, as mod-kit's own `put` keeps it (hooks/band.ts):
          // the button a second press lands on is where the first one was (#3847).
          const held = await rows()
          const at = held.findIndex(r => r.mod === row.mod && r.id === row.id)
          await built.state.set(ref, (at < 0 ? [...held, row] : held.map((r, i) => (i === at ? row : r))) as never)
        },
        clearBandRow: async ({ mod, id }: { mod: string; id: string }) => {
          await built.state.set(ref, (await rows()).filter(r => !(r.mod === mod && r.id === id)) as never)
        },
        card: async () => undefined,
        screen: async () => null,
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        isDans: async ({ origin }: { origin?: { kind?: string } }) => origin?.kind === 'composer' || origin?.kind === 'bridge',
        repo: async (input: unknown) => kit('repo', input),
        linkRepo: async (input: unknown) => kit('linkRepo', input),
        gh: async (input: unknown) => kit('gh', input),
        mergeHelper: async (input: unknown) => kit('mergeHelper', input),
        pipeline: async (input: unknown) => kit('pipeline', input),
      }
      // Only the members this mod calls on these paths: the rest of the kit is never reached here.
      return { ...built, modkit: modkit as never }
    })
    // For these tests only: raises modkit.press with whatever element a test names, so the mod's
    // own answer to a press of a button that is not drawn can be read. mod-kit's /press presses
    // only a button showing now.
    on('command.run', { command: 'raise-press' }, async ($, e) => ({ text: JSON.stringify(await $.modkit.press({ element: e.args, surface: 'terminal', how: 'typed' })) }))
    // As mod-kit does since Claude Code 2.1.323 (#2903): while it draws a row, every other row is
    // left out of the stacked band.
    on('ui.render', { component: 'AbovePromptList' } as never, (async (_$: unknown, e: { props: { rows: readonly { plugin: string }[] } }, next: (e: unknown) => Promise<unknown>) => {
      const ours = e.props.rows.filter(r => r.plugin === 'mod-kit')
      return next(ours.length === 0 || ours.length === e.props.rows.length ? e : { ...e, props: { ...e.props, rows: ours } })
    }) as never)
    on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
      const rows = ((await $.state.get({ plugin: 'mod-kit', key: 'band' } as never)) as { value?: Row[] }).value ?? []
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
                    <Text key={String(i)} color={p.color} bold={p.bold}>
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

const T0 = 1_800_000_000_000
const REPO = 'acme/widget'
const CH = 'C0123456789'
const HOME = '/tmp/announce-home'
const FOLDER = '/tmp/announce-home/widget'
const LABEL = 'changelog/announce'
const POST = '@here\n**Handing a call back**\n\nYou can now hand a call back to the queue.\n\n- Press Hand back\n- Pick a reason'
const normal = (text: string) => text.split('\n').filter(l => l.trim()).join('\n')
const hashOf = (text: string) => `sha-of-${normal(text).length}`

type Gh = { exitCode: number; stdout: string; stderr?: string }
/** A merged pull request as GitHub holds it: its labels and its description. */
type Pr = { labels?: string[]; body?: string; state?: string; mergedAt?: number }
/** What the merge gate's reader answers (hooks/lib/changelog-entry.js, `announcement`), in its own shape. */
type Owed = { state: 'owed' | 'none' | 'unknown'; channel: string; text: string; normalized: string; hash: string; why: string }
type World = {
  prs: Record<string, Pr>
  /** The reader's answer for a pull request, as its command line prints it; the default reads the label. */
  reader: (repo: string, pr: { labels: { name: string }[]; body: string }) => Gh
  /** When given, answers a `gh pr view` asking for labels and body first. */
  labelsRead?: (argv: string[]) => Gh | undefined
  /** The one judgement of a draft (hooks/lib/announce-compare.js, `draft`), as its command line prints it. */
  judge: (input: Judged) => Gh
  /**
   * Whether the wording about to be drafted is the wording the pull request merged on
   * (hooks/lib/announce-compare.js, `claimed`), as its command line prints it; the default says it is.
   */
  claim: (repo: string, pr: string, text: string) => Gh
  remote: string | null
  sweep: (known: Known) => Gh
  stored?: Record<string, unknown>
  /** When set, every read of the store fails with these words. */
  storeFails?: string
  /** When set, every write to the store fails with these words. */
  storeWriteFails?: string
  storeFailsAfter?: { key: string; why: string }
  /** When set, the band refuses every row with these words. */
  bandFails?: string
  /** When set, the session's timers never run: the clock moves and nothing scheduled fires. */
  timersNeverRun?: true
  /** With `timersNeverRun`: when set, every read of the clock fails with these words. */
  clockFails?: string
  /** What Slack's draft tool answers, or the refusal of a gate beneath the mod. */
  slackDraft: { text: string; isError?: true; deny?: string }
  dropsPrompt?: string | undefined
}

const answer = (o: Partial<Owed> & { state: Owed['state'] }): Gh => {
  const text = o.text ?? ''
  return { exitCode: 0, stdout: JSON.stringify({ channel: '', why: '', ...o, text, normalized: normal(text), hash: text ? hashOf(text) : '' }) + '\n' }
}
/** The reader as it answers a repository whose registry entry names the channel. */
const reads = (repo: string, pr: { labels: { name: string }[]; body: string }): Gh =>
  pr.labels.some(l => l.name === LABEL) ? answer({ state: 'owed', channel: CH, text: pr.body }) : answer({ state: 'none' })

/**
 * The judgement, standing in for the hooks' command line, whose own suite
 * (hooks/test-announce-compare.sh) proves the real one.
 */
type Judged = { texts: string[]; wanted?: number; message: string; answer: { text: string; isError?: boolean } }
const wordsOf = (s: string) => (s.toLowerCase().match(/[a-z0-9]+/g) ?? []).join(' ')
const NOT_KEPT = "Slack's answer holds no draft_id, which is what it answers when a draft is already waiting in that channel, and it keeps nothing then"
const judges = (i: Judged): Gh => {
  const named = /"error":"([a-z_]+)"/.exec(i.answer.text)?.[1]
  const id = /"draft_id":"([^"]+)"/.exec(i.answer.text)?.[1]
  const match = i.texts.findIndex(t => wordsOf(t) === wordsOf(i.message))
  const out =
    i.answer.isError || named
      ? { state: 'error', error: named ?? '', why: `Slack answered ${named}: the Slack account is not a member of that channel, so nothing was kept` }
      : !id
        ? { state: 'not-kept', why: NOT_KEPT }
        : match < 0
          ? { state: 'differs', draftId: id, why: i.texts.length > 1 && i.wanted === undefined ? `its words are those of none of the ${i.texts.length} wordings it was compared with` : 'the recorded wording has 21 words and the draft 21, and they first differ at word 20, where the recorded wording has "pick" and the draft has "choose"' }
          : { state: 'saved', draftId: id, match }
  return { exitCode: 0, stdout: JSON.stringify(out) + '\n' }
}

// A clock whose time a test moves and whose timers never run (#3847), as on a Mac too busy to have
// run them: what the mod decides by the time alone is read here, with no timer having tidied up.
const stillClock = (on: On, w: { clockFails?: string }) => {
  let now = T0
  on('clock.now', () => {
    if (w.clockFails) throw new Error(w.clockFails)
    return { value: now } as never
  })
  // The engine runs a timer's function once this hook answers, so it never answers: held by never(),
  // which ends it when its test ends, so it cannot finish inside a later test (claude-config#1778).
  on('clock.after', () => never() as never)
  return {
    advance: async (ms: number) => {
      now += ms
    },
    set: async (at: number) => {
      now = at
    },
    settle: async () => {},
  }
}

type Known = { held: string[]; unread: { id: string; why: string }[] }
type ReadRepo = { repo: string; why: string; pulls: { pr: number; merged: number; asked: Owed }[] }
const swept = (repos: ReadRepo[], why = '', more = 0): Gh => ({ exitCode: 0, stdout: JSON.stringify({ why, repos, more }) + '\n' })
const SWEEP = `${HOME}/.claude/hooks/lib/announce-sweep.js`
const SWEEP_KEY = 'announce-read'

const world = (on: On, init: Partial<World> = {}) => {
  const w: World = { prs: {}, reader: reads, judge: judges, claim: () => ({ exitCode: 0, stdout: '{"state":"approved"}\n' }), remote: `git@github.com:${REPO}.git`, sweep: () => swept([]), slackDraft: { text: '{"result":"Draft created","draft_id":"Dr0123ABC"}' }, ...init }
  repoReads = 0
  const toasts: string[] = []
  const copies: string[] = []
  const tools: string[] = []
  const runs: string[][] = []
  // How long each command line was given to answer, as the mod asked for it.
  const limits: { argv: string[]; ms: number | undefined }[] = []
  const clock = w.timersNeverRun ? stillClock(on, w) : mock.clock(on, { now: T0 })
  // The store every session shares, held where a test can read it and write under the mod.
  const store = new Map<string, unknown>(Object.entries(w.stored ?? {}))
  on('store.get', ($, e) => {
    if (w.storeFails) throw new Error(w.storeFails)
    return { value: store.get(e.key) } as never
  })
  on('store.set', ($, e) => {
    if (w.storeWriteFails) throw new Error(w.storeWriteFails)
    store.set(e.key, JSON.parse(JSON.stringify(e.value)))
    if (e.key === w.storeFailsAfter?.key) w.storeFails = w.storeFailsAfter.why
    return { value: undefined } as never
  })
  on('store.delete', ($, e) => {
    store.delete(e.key)
    return { value: undefined } as never
  })
  on('store.keys', () => ({ value: [...store.keys()] }) as never)
  const ok = (stdout: string) => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }) as never
  on('process.run', ($, e) => {
    if (e.argv[0] === '__modkit') {
      const input = JSON.parse(e.argv[2] as string) as { words: string[]; command: string; cwd: string; home?: string; link: string; root?: string | null; remote: string | null }
      const what = e.argv[1]
      if (what === 'bandFault') return ok(JSON.stringify(w.bandFails ?? ''))
      const read =
        what === 'gh' ? ghArgs(input.words) : what === 'mergeHelper' ? mergeHelperArgs(input as unknown as Command) : what === 'pipeline' ? pipelineIn(input.command, input.cwd, input.home ?? '') : what === 'linkRepo' ? linkRepo(input.link) : { github: githubRepo(input.remote), name: repoName(input) }
      return ok(read === undefined ? '' : JSON.stringify(read))
    }
    runs.push([...e.argv])
    limits.push({ argv: [...e.argv], ms: (e as { init?: { timeoutMs?: number } }).init?.timeoutMs })
    const a = e.argv.join(' ')
    const stdin = (e as { init?: { stdin?: string } }).init?.stdin
    let g: Gh = { exitCode: 1, stdout: '', stderr: 'unexpected' }
    if (a.startsWith('gh pr view')) {
      const n = e.argv[3] as string
      const at = e.argv.indexOf('--repo')
      const repo = at >= 0 ? (e.argv[at + 1] as string) : REPO
      const p = w.prs[`${repo}#${n}`]
      const fields = e.argv[e.argv.indexOf('--json') + 1] ?? ''
      const first = fields === 'labels,body,mergedAt' ? w.labelsRead?.([...e.argv]) : undefined
      if (first) g = first
      else if (!p) g = { exitCode: 1, stdout: '', stderr: 'no pull requests found' }
      else if (fields === 'labels,body,mergedAt') g = { exitCode: 0, stdout: JSON.stringify({ labels: (p.labels ?? []).map(name => ({ name })), body: p.body ?? '', mergedAt: new Date(p.mergedAt ?? T0).toISOString() }) }
      else g = { exitCode: 0, stdout: JSON.stringify({ number: Number(n), state: p.state ?? 'MERGED', mergedAt: new Date(T0 + 30_000).toISOString(), title: 'Hand a call back', url: `https://github.com/${repo}/pull/${n}` }) }
    } else if (a === 'gh auth status') g = { exitCode: 0, stdout: '', stderr: '  Logged in to github.com account dan (keyring)' }
    else if (a.startsWith('gh repo view')) g = { exitCode: 0, stdout: `${e.argv[3]}\n` }
    else if (e.argv[0] === 'node' && e.argv[1] === SWEEP) g = w.sweep(JSON.parse(stdin ?? 'null') as Known)
    else if (e.argv[0] === 'node' && e.argv[1] === `${HOME}/.claude/hooks/lib/changelog-entry.js` && e.argv[2] === 'announcement') g = w.reader(e.argv[3] as string, JSON.parse(stdin ?? 'null'))
    else if (e.argv.join(' ') === `node ${HOME}/.claude/hooks/lib/announce-compare.js draft`) g = w.judge(JSON.parse(stdin ?? 'null') as Judged)
    else if ((e.argv.length === 7 || (e.argv.length === 9 && e.argv[7] === '--within-ms')) && e.argv.slice(0, 4).join(' ') === `node ${HOME}/.claude/hooks/lib/announce-compare.js claimed --repo` && e.argv[5] === '--pr') g = w.claim(e.argv[4] as string, e.argv[6] as string, stdin ?? '')
    return { value: { exitCode: g.exitCode, stdout: g.stdout, stderr: g.stderr ?? '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  on('session.repo', () => {
    repoReads++
    return { value: { root: FOLDER, remote: w.remote, isOwn: false } } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }) as never)
  on('session.cwd', () => ({ value: FOLDER }) as never)
  on('env.get', ($, e) => ({ value: (e as unknown as { name: string }).name === 'HOME' ? HOME : undefined }) as never)
  on('tool.call', { tool: 'Bash' }, () => ({ result: { stdout: '', stderr: '', interrupted: false }, text: '' }) as never)
  on('classic.Stop', () => ({}) as never)
  on('prompt.submit', ($, e) => {
    delivered = e.context ?? []
    return (w.dropsPrompt === undefined ? { text: e.text } : { drop: w.dropsPrompt }) as never
  })
  on('tool.call', { tool: [DRAFT, DRAFT_OTHER] }, () => (w.slackDraft.deny ? { deny: w.slackDraft.deny } : w.slackDraft.isError ? { isError: true, result: w.slackDraft.text, text: w.slackDraft.text } : { result: w.slackDraft.text, text: w.slackDraft.text }) as never)
  on('ui.log', () => ({ value: undefined }) as never)
  on('tool.register', ($, e) => {
    tools.push(String((e as { name?: string }).name))
    return { value: undefined } as never
  })
  on('command.register', () => ({ value: undefined }) as never)
  on('ui.copy', ($, e) => {
    copies.push(String((e as { text?: string }).text))
    return { value: { isCopied: true } } as never
  })
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine band</Text>
  })
  return { w, toasts, copies, tools, runs, limits, clock, store, keys: () => [...store.keys()].filter(k => k !== SWEEP_KEY).sort() }
}

let repoReads = 0
const DRAFT = 'mcp__plugin_slack_slack__slack_send_message_draft'
const DRAFT_OTHER = 'mcp__claude_ai_Slack__slack_send_message_draft'
type Out = { deny?: string; result?: unknown; text?: string; context?: readonly string[]; isError?: boolean }
const call = async ($: unknown, tool: string, input: Record<string, unknown>) =>
  (await ($ as { tool: { call: (e: never) => Promise<unknown> } }).tool.call({ tool, tool_use_id: 't1', ...input } as never)) as Out
const bash = ($: unknown, command: string) => call($, 'Bash', { command })
const said = (o: Out) => (o.context ?? []).join('\n')
const start = async ($: unknown, isInteractive = true) => {
  await ($ as { session: { start: (x: never) => Promise<unknown> } }).session.start({ cwd: FOLDER, surface: 'terminal', isInteractive } as never)
}
const readerRuns = (runs: string[][]) => runs.filter(r => r[0] === 'node' && r[2] === 'announcement')
// The band above the prompt, as mod-kit draws it: its lines of text, and a press of one of its buttons.
const band = () => ({ plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false, isWorking: false, maxRows: 40, bodyColumns: 100, scroll: { offset: 0, bodyRows: 40 }, view: {} } }) as never
type Found = { text: string; children: unknown[]; props?: { label?: string; color?: string; bold?: boolean } }
type Mounted = { findAll: (q: { type: string }) => Promise<Found[]>; press: (t: object) => Promise<unknown>; unmount: () => Promise<void> }
const mount = async ($: unknown) => (await ($ as { ui: { mount: (x: never) => Promise<unknown> } }).ui.mount(band())) as Mounted
const shown = async ($: unknown) => {
  const ui = await mount($)
  const t = (await ui.findAll({ type: 'Text' })).filter(x => x.children.every(c => typeof c === 'string')).map(x => x.text)
  await ui.unmount()
  return t
}
const buttons = async ($: unknown) => {
  const ui = await mount($)
  const b = (await ui.findAll({ type: 'Button' })).map(x => x.props?.label)
  await ui.unmount()
  return b
}
const press = async ($: unknown, key: string) => {
  const ui = await mount($)
  await ui.press({ key })
  await ui.unmount()
}

const ANNOUNCED: Pr = { labels: [LABEL], body: POST }
const ENTRY = { repo: REPO, pr: 7, channel: CH, text: POST, hash: hashOf(POST), at: T0, mergedAt: T0 }

// ---- R4: what is owed is kept when the merge lands, under a key of its own ----

test('a merge of a change that owes an announcement keeps it under a store key of its own, with its channel, wording and hash, outside the cards (R4)', withKit, async ($, on) => {
  const { toasts, store, keys } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
  // One key per pull request, and no card: the list of cards keeps only the newest 50.
  expect(keys()).toEqual([`announce:${REPO}#7`])
  expect(toasts).toEqual([])
})

test('an answer the gate\'s reader gives as unknown is kept as owed with its why, never dropped (R4)', withKit, async ($, on) => {
  const why = `the entry for ${REPO} in this Mac's dev update registry names no announcements channel`
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED }, reader: (_r, pr) => answer({ state: 'unknown', text: pr.body, why }) })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  expect(store.get(`announce:${REPO}#7`)).toEqual({ ...ENTRY, channel: '', why })
})

test('a change with any other label owes nothing: nothing is kept and nothing is said', withKit, async ($, on) => {
  const { toasts, runs, keys } = world(on, { prs: { [`${REPO}#7`]: { labels: ['changelog/technical'], body: 'x' }, [`${REPO}#8`]: { labels: [], body: 'x' } } })
  await start($)
  const r = await bash($, 'gh pr merge 7 --squash')
  await bash($, 'gh pr merge 8 --squash')
  expect(keys()).toEqual([])
  expect(toasts).toEqual([])
  expect(said(r)).not.toContain('nnouncement')
  // A pull request carrying no label at all cannot carry that one, so the reader is not run for it.
  expect(readerRuns(runs).length).toBe(1)
})

test('the merge landing twice keeps the one entry as first kept, and an entry that reads is never asked for again', withKit, async ($, on) => {
  const { w, runs, clock, store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  await clock.advance(60_000)
  w.reader = () => answer({ state: 'unknown', why: 'the registry could not be read' })
  await bash($, 'gh pr merge 7 --squash')
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
  expect(readerRuns(runs).length).toBe(1)
})

test('an entry kept with a why is asked for again, and the answer that now reads replaces it', withKit, async ($, on) => {
  const { w, store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED }, reader: (_r, pr) => answer({ state: 'unknown', text: pr.body, why: 'the registry could not be read' }) })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  w.reader = reads
  await bash($, 'gh pr merge 7 --squash')
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
})

test('a reader or a GitHub that cannot be asked is said to Dan with why, and nothing is kept as owed on a guess', withKit, async ($, on) => {
  const { w, toasts, keys } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED }, reader: () => ({ exitCode: 1, stdout: '', stderr: 'node: cannot find module' }) })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  expect(keys()).toEqual([])
  expect(toasts).toEqual([`Is it live could not tell whether ${REPO} pull request 7 owes an announcement for agents (the merge gate's reader failed: node: cannot find module). It is asked again when its card is made.`])
  toasts.length = 0
  w.labelsRead = () => ({ exitCode: 1, stdout: '', stderr: 'HTTP 502' })
  await bash($, 'gh pr merge 7 --squash')
  expect(keys()).toEqual([])
  expect(toasts.join(' ')).toContain('GitHub could not be asked for its labels: HTTP 502')
  toasts.length = 0
  w.labelsRead = () => ({ exitCode: 0, stdout: '{"body":"x"}' })
  await bash($, 'gh pr merge 7 --squash')
  expect(toasts.join(' ')).toContain("GitHub's answer named no list of labels")
  toasts.length = 0
  w.labelsRead = undefined
  w.reader = () => ({ exitCode: 0, stdout: '{"state":"owed","channel":"","text":""}' })
  await bash($, 'gh pr merge 7 --squash')
  expect(keys()).toEqual([])
  expect(toasts.join(' ')).toContain('its answer was not one this reader knows')
})

// ---- the card's answer: the session saves the draft, once the change is out ----

const CARD = {
  repo: REPO,
  pr: 7,
  deploy: 'live',
  checked: 'Opened a call and saw Hand back.',
  changed: 'Agents can hand a call back to the queue. They pick a reason first.',
  see: { link: 'https://widget.example.com/calls', clicks: ['Open a call', 'Press Hand back'] },
}
const card = ($: unknown, more: Record<string, unknown> = {}) => call($, 'mcp__is-it-live__card', { ...CARD, ...more })
const draft = ($: unknown, input: Record<string, unknown> = {}, tool = DRAFT) => call($, tool, { channel_id: CH, message: POST, ...input })
const NAME = `${REPO} pull request 7`
const DONE_KEY = `announce-done:${REPO}#7`
const OUT_KEY = `announce-out:${REPO}#7`
const DRAFT_KEY = `announce-draft:${REPO}#7`
const DRAFTED_ROW = ['Announcement for agents', `${NAME}: a Slack draft of it waits in channel ${CH}, not marked sent.`]

test('a card saying the change is live tells the session to save the wording its pull request merged on as a draft in the channel, no thread, word for word', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  const r = await card($)
  expect(r.deny).toBeUndefined()
  const told = said(r)
  expect(told).toContain(`${NAME} owes an announcement for agents`)
  expect(told).toContain(`call slack_send_message_draft with channel_id "${CH}", no thread_ts`)
  // The wording itself, every line and blank line of it, between two marker lines.
  expect(told).toContain(`\n-----\n${POST}\n-----`)
  // The wording is what its pull request merged on, so nothing may reword it, and it is never sent.
  expect(told).toContain('Do not run /no-ai-tells on it')
  expect(told).toContain('Never call slack_send_message or slack_schedule_message.')
  expect(told).toContain('Never ask him with AskUserQuestion whether to save it')
  expect(store.get(OUT_KEY)).toEqual({ at: T0 })
  expect(store.get(DONE_KEY)).toBeUndefined()
})

test('a deploying card, or one that could not confirm live, drafts nothing and settles nothing: the live card still asks for the draft', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  for (const more of [{ deploy: 'deploying' }, { deploy: 'unreachable', checked: 'The site timed out.' }]) {
    const told = said(await card($, more))
    expect(told).toContain(`${NAME} owes an announcement for agents, which is drafted only once its change is live: nothing is drafted now.`)
    expect(told).not.toContain('slack_send_message_draft')
    expect(store.get(OUT_KEY)).toBeUndefined()
    expect(store.get(DONE_KEY)).toBeUndefined()
    expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
  }
  expect(said(await card($))).toContain(`call slack_send_message_draft with channel_id "${CH}"`)
})

test('a card finds the announcement of a merge this session never saw land, and one whose reader could not tell says why and asks for no draft', withKit, async ($, on) => {
  const why = `the entry for ${REPO} in this Mac's dev update registry names no announcements channel`
  const { w, store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED, [`${REPO}#8`]: ANNOUNCED } })
  await start($)
  expect(said(await card($))).toContain(`call slack_send_message_draft with channel_id "${CH}"`)
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
  w.reader = (_r, pr) => answer({ state: 'unknown', text: pr.body, why })
  const told = said(await card($, { pr: 8 }))
  expect(told).toContain(`${REPO} pull request 8 owes an announcement for agents that cannot be drafted from this Mac: ${why}.`)
  expect(told).not.toContain('slack_send_message_draft')
  expect(told).toContain('It stays listed in the band and in /live until he marks it sent or says it is not being announced.')
  expect(store.get(`announce-out:${REPO}#8`)).toEqual({ at: T0 })
})

test('a card for a change that owes none says nothing of one, and one whose labels could not be read says so', withKit, async ($, on) => {
  const { w, keys } = world(on, { prs: { [`${REPO}#7`]: { labels: ['changelog/technical'], body: 'x' } } })
  await start($)
  expect(said(await card($))).not.toContain('nnouncement')
  expect(keys().filter(k => k.startsWith('announce'))).toEqual([])
  w.labelsRead = () => ({ exitCode: 1, stdout: '', stderr: 'HTTP 502' })
  expect(said(await card($))).toContain(`Whether ${NAME} owes an announcement for agents could not be told (GitHub could not be asked for its labels: HTTP 502).`)
})

test('a draft Slack kept, holding the recorded wording, is kept as where the draft is and never as sent, and no later card asks for a second one (R2)', withKit, async ($, on) => {
  const { store, toasts, clock } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  await card($)
  toasts.length = 0
  await clock.advance(5_000)
  const r = await draft($)
  expect(store.get(DRAFT_KEY)).toEqual({ at: T0 + 5_000, draftId: 'Dr0123ABC' })
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain(`The announcement for agents for ${NAME} is saved as a Slack draft in channel ${CH}, word for word the wording recorded at its merge`)
  expect(said(r)).toContain('nothing was sent')
  expect(toasts).toEqual([`Announcement for agents drafted in Slack: ${NAME}. It waits in your Drafts for you to send, and stays listed until you mark it sent.`])
  expect(await shown($)).toEqual(DRAFTED_ROW)
  const again = said(await card($))
  expect(again).toContain(`a Slack draft of it already waits in channel ${CH}`)
  expect(again).not.toContain('call slack_send_message_draft')
  expect(await live($)).toContain(`- ${NAME}: found live moments ago, and a Slack draft saved moments ago waits in channel ${CH}.`)
  toasts.length = 0
  expect((await draft($, { message: 'Lunch is at noon.' })).context ?? []).toEqual([])
  expect(toasts).toEqual([])
})

test('an announcement marked sent before any draft of it existed is listed again once its draft is saved, in every session (R1)', withKit, async ($, on) => {
  const why = 'the wording recorded at its merge could not be read (the check gave no answer)'
  const { w, store, toasts, clock } = world(on, { stored: { ...OWED_AND_OUT, [`announce:${REPO}#7`]: { ...ENTRY, why } } })
  w.claim = () => ({ exitCode: 1, stdout: '', stderr: 'spawnSync python3 ENOBUFS' })
  await start($)
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'sent', at: T0 })
  expect(toasts[toasts.length - 1]).toContain('No Slack draft of it was saved from this Mac')
  expect(await live($)).not.toContain('nnouncement')
  await clock.advance(7 * 60_000)
  const r = await draft($)
  expect(store.get(DRAFT_KEY)).toEqual({ at: T0 + 7 * 60_000, draftId: 'Dr0123ABC' })
  expect(said(r)).toContain(NAME)
  await clock.advance(24 * DAY)
  toasts.length = 0
  await start($)
  expect(toasts[0]).toContain(`An announcement for agents is not marked sent: ${NAME}, found live 24 days ago, and a Slack draft saved 24 days ago waits in channel ${CH}`)
  expect(toasts[0]).toContain('it was marked sent before that draft was saved')
  await press($, `${BUTTON}sent-${ID}`)
  toasts.length = 0
  await start($)
  expect(toasts).toEqual([])
  expect(await shown($)).toEqual(['engine band'])
})

test('a draft of other words, or one of an announcement he is not making, brings nothing settled back', withKit, async ($, on) => {
  const { store, toasts } = world(on, { stored: { ...OWED_AND_OUT, [DONE_KEY]: { how: 'sent', at: T0 - 1 } } })
  await start($)
  expect((await draft($, { message: 'Lunch is at noon.' })).context ?? []).toEqual([])
  expect(store.get(DRAFT_KEY)).toBeUndefined()
  store.set(DONE_KEY, { how: 'not-announcing', at: T0 - 1 })
  expect((await draft($)).context ?? []).toEqual([])
  expect(await live($)).not.toContain('nnouncement')
  expect(toasts).toEqual([])
})

test('a draft that differs from the recorded wording is said as that, to Dan and the session, and the announcement stays owed (R8)', withKit, async ($, on) => {
  const { store, toasts } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  await card($)
  toasts.length = 0
  const r = await draft($, { message: POST.replace('Pick a reason', 'Choose a reason') })
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain(`The draft in Slack differs from the recorded wording of the announcement for agents for ${NAME}`)
  expect(said(r)).toContain('they first differ at word 20')
  expect(said(r)).toContain('It is not counted as its draft, and the announcement is still owed.')
  expect(said(r)).toContain('he can put the recorded wording in its place (Copy on the "Announcement for agents" row in the band copies it) or delete it')
  expect(said(r)).not.toContain('is saved as a Slack draft')
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(`The draft in Slack differs from the recorded wording of the announcement for agents for ${NAME}`)
  // Still owed: the next card asks for it again.
  expect(said(await card($))).toContain(`call slack_send_message_draft with channel_id "${CH}"`)
})

test('an answer holding no draft_id keeps the announcement owed and says a draft is already waiting in that channel, never to delete it (R8)', withKit, async ($, on) => {
  const { store, toasts } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED }, slackDraft: { text: '{"result":"Draft created"}' } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  await card($)
  toasts.length = 0
  const r = await draft($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain(`No draft of the announcement for agents for ${NAME} was saved: ${NOT_KEPT}.`)
  expect(said(r)).toContain(`a draft is already waiting in channel ${CH}`)
  expect(said(r)).toContain('if it is, he can send it and press Mark sent on the "Announcement for agents" row in the band, and if it is something else')
  expect(said(r)).toContain('Do not tell him to delete it')
  expect(toasts).toEqual([`No Slack draft was saved for the announcement for agents for ${NAME}: a draft is already waiting in that channel. It is still owed.`])
})

test('an error from Slack, or a judgement that cannot be made, each has its own sentence and keeps the announcement owed', withKit, async ($, on) => {
  const { w, store, toasts } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED }, slackDraft: { text: '{"ok":false,"error":"not_in_channel"}', isError: true } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  await card($)
  toasts.length = 0
  let r = await draft($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain(`No draft of the announcement for agents for ${NAME} was saved: Slack answered not_in_channel: the Slack account is not a member of that channel, so nothing was kept.`)
  expect(toasts[0]).toContain('Slack answered not_in_channel')
  toasts.length = 0
  w.slackDraft = { text: '{"result":"Draft created","draft_id":"Dr0123ABC"}' }
  w.judge = () => ({ exitCode: 2, stdout: '', stderr: 'The draft could not be judged: the recorded wording has no words. Usage: announce-compare.js draft' })
  r = await draft($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain(`Whether the draft just made in channel ${CH} is the announcement for agents for ${NAME} could not be checked`)
  expect(toasts[0]).toContain('could not be checked')
  toasts.length = 0
  w.judge = () => ({ exitCode: 0, stdout: '{"state":"saved"}' })
  r = await draft($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain('its answer was not one this reader knows')
})

test('a draft that is not the announcement is left alone: another channel, a thread reply, a refused call, or nothing owed', withKit, async ($, on) => {
  const { w, store, toasts, runs } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  expect((await draft($)).context ?? []).toEqual([])
  await bash($, 'gh pr merge 7 --squash')
  await card($)
  toasts.length = 0
  runs.length = 0
  expect((await draft($, { channel_id: 'C0999999999' })).context ?? []).toEqual([])
  expect((await draft($, { thread_ts: '1730900000.123456' })).context ?? []).toEqual([])
  w.slackDraft = { text: '', deny: 'Blocked by a gate beneath.' }
  expect((await draft($)).context ?? []).toEqual([])
  expect(runs.filter(r => r.join(' ').includes('announce-compare.js'))).toEqual([])
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([])
  // The other connector's draft tool is the same tool.
  w.slackDraft = { text: '{"result":"Draft created","draft_id":"Dr9"}' }
  await draft($, {}, DRAFT_OTHER)
  expect(store.get(DRAFT_KEY)).toEqual({ at: T0, draftId: 'Dr9' })
  expect(store.get(DONE_KEY)).toBeUndefined()
})

// ---- R4: said in every session until it is settled ----

const DAY = 86_400_000
const live = async ($: unknown) =>
  String(((await ($ as { command: { run: (x: never) => Promise<unknown> } }).command.run({ command: 'live', args: '', origin: { kind: 'human' }, presentation: {} } as never)) as { text?: string }).text)
let delivered: readonly string[] = []
const says = async ($: unknown, text: string): Promise<readonly string[]> => {
  delivered = []
  await ($ as { prompt: { submit: (e: never) => Promise<unknown> } }).prompt.submit({ text, origin: { kind: 'composer' }, wait: false } as never)
  return delivered
}
const turnEnd = async ($: unknown, isActive = false) =>
  (await ($ as { classic: { Stop: (e: object) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', session_id: 's1', transcript_path: '/t', cwd: FOLDER, stop_hook_active: isActive, last_assistant_message: 'Done.' })) as { block?: string }
// What another session left in the store: the entry, and that a card said its change is out.
const OWED_AND_OUT = { [`announce:${REPO}#7`]: ENTRY, [OUT_KEY]: { at: T0 } }

const ROW = ['Announcement for agents', `${NAME}: not yet a Slack draft in channel ${CH}.`]
const ALL_THREE = ['Copy', 'Mark sent', 'Not announcing']

test('every session says it in one line, to Dan and in its first prompt, with its age, and pins its row, though no card is kept for it (R1)', withKit, async ($, on) => {
  const { toasts } = world(on, { stored: OWED_AND_OUT })
  await start($)
  const LINE = `An announcement for agents is not marked sent: ${NAME}, found live moments ago, not yet a Slack draft in channel ${CH}. /live lists it, and its row in the band has Copy, Mark sent and Not announcing.`
  expect(toasts).toEqual([LINE])
  expect(await shown($)).toEqual(ROW)
  expect(await buttons($)).toEqual(ALL_THREE)
  const first = await says($, 'Morning')
  expect(first.length).toBe(1)
  expect(first[0]).toContain(LINE)
  expect(first[0]).toContain('call the is it live card for that pull request with deploy "live"')
  expect(await says($, 'And then?')).toEqual([])
  // A session that only heard of it holds no turn end for it: the session that carded it live does.
  expect((await turnEnd($)).block).toBeUndefined()
})

test('the line for the first prompt waits for the next one where that prompt was dropped (#6182)', withKit, async ($, on) => {
  const { w } = world(on, { stored: OWED_AND_OUT, dropsPrompt: 'a hook beneath dropped it' })
  await start($)
  await says($, 'Morning')
  w.dropsPrompt = undefined
  expect((await says($, 'Morning again')).join(' ')).toContain('An announcement for agents is not marked sent')
  expect(await says($, 'And then?')).toEqual([])
})

test('a session in any other folder is told the same, a folder with no repository included, and no repository is read at its start (R1)', withKit, async ($, on) => {
  const { w, toasts } = world(on, { stored: OWED_AND_OUT, remote: 'git@github.com:acme/other.git' })
  await start($)
  expect(repoReads).toBe(0)
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(NAME)
  expect((await says($, 'Morning')).join(' ')).toContain(NAME)
  expect(await live($)).toContain(`- ${NAME}: found live moments ago, not yet a Slack draft in channel ${CH}.`)
  w.remote = null
  toasts.length = 0
  await start($)
  expect(toasts[0]).toContain(NAME)
  expect(await live($)).toContain(`This folder has no GitHub repository, so it has no cards.\n\nAnnouncements for agents not marked sent, oldest first:\n- ${NAME}:`)
  expect(await shown($)).toEqual(ROW)
})

test('a session nobody is at the prompt of says nothing and reads nothing, and one with nothing owed starts with nothing said (R3)', withKit, async ($, on) => {
  const { toasts, runs, clock, store } = world(on, { stored: OWED_AND_OUT })
  await start($, false)
  await clock.advance(1)
  await clock.settle()
  expect(toasts).toEqual([])
  expect(await says($, 'Morning')).toEqual([])
  expect(runs.filter(r => r[1] === SWEEP)).toEqual([])
  store.clear()
  await start($)
  await clock.advance(1)
  await clock.settle()
  expect(runs.filter(r => r[1] === SWEEP).length).toBe(1)
  expect(toasts).toEqual([])
  expect(await says($, 'Morning')).toEqual([])
})

test('a draft kept as the settling of one before drafts stopped settling is listed as a draft that waits (R2)', withKit, async ($, on) => {
  const { toasts } = world(on, { stored: { ...OWED_AND_OUT, [OUT_KEY]: { at: T0 - 24 * DAY }, [DONE_KEY]: { how: 'drafted', at: T0 - 20 * DAY, draftId: 'Dr1' } } })
  await start($)
  expect(toasts).toEqual([`An announcement for agents is not marked sent: ${NAME}, found live 24 days ago, and a Slack draft saved 20 days ago waits in channel ${CH}. /live lists it, and its row in the band has Copy, Mark sent and Not announcing.`])
  expect(await shown($)).toEqual(DRAFTED_ROW)
})

test('an announcement marked sent or not being announced is not said at start, in the first prompt or in /live, in any session (R1)', withKit, async ($, on) => {
  const { toasts, store } = world(on, { stored: OWED_AND_OUT })
  for (const done of [{ how: 'sent', at: T0 }, { how: 'not-announcing', at: T0 }]) {
    store.set(DONE_KEY, done)
    await start($)
    expect(toasts).toEqual([])
    expect(await says($, 'Morning')).toEqual([])
    expect(await live($)).not.toContain('nnouncement')
    expect(await shown($)).toEqual(['engine band'])
  }
  // A record under that key that does not read settles nothing.
  store.set(DONE_KEY, { how: 'maybe', at: T0 })
  expect(await live($)).toContain(`- ${NAME}: found live moments ago, not yet a Slack draft in channel ${CH}.`)
  expect(await shown($)).toEqual(ROW)
})

test('one merged that no card has found out yet, one that cannot be drafted here, and several at once are each said as what they are', withKit, async ($, on) => {
  const why = 'this Mac names no announcements channel for it'
  const { toasts } = world(on, {
    stored: {
      [`announce:${REPO}#7`]: ENTRY,
      [`announce:${REPO}#9`]: { ...ENTRY, pr: 9, channel: '', why, mergedAt: T0 + 1 },
      [`announce-out:${REPO}#9`]: { at: T0 + 1 },
      [`announce:${REPO}#12`]: { ...ENTRY, pr: 12, mergedAt: T0 + 2 },
      [`announce-out:${REPO}#12`]: { at: T0 + 2 },
    },
  })
  await start($)
  expect(toasts).toEqual([
    `3 announcements for agents are not marked sent, oldest first. ${REPO} pull request 7: merged moments ago, and no card has said it is live yet, so nothing is drafted. ${REPO} pull request 9: found live moments ago, cannot be drafted from this Mac (${why}). ${REPO} pull request 12: found live moments ago, not yet a Slack draft in channel ${CH}. /live lists them, and 2 of them have a row in the band.`,
  ])
  // A row for each one a card found live, oldest first, and none for the one no card has found live.
  const ROWS = ['Announcement for agents', `${REPO} pull request 9: cannot be drafted from this Mac (${why}).`, 'Announcement for agents', `${REPO} pull request 12: not yet a Slack draft in channel ${CH}.`]
  expect(await shown($)).toEqual(ROWS)
  expect(await buttons($)).toEqual([...ALL_THREE, ...ALL_THREE])
  expect(await live($)).toContain(
    [
      'Announcements for agents not marked sent, oldest first:',
      `- ${REPO} pull request 7: merged moments ago, and no card has said it is live yet, so nothing is drafted.`,
      `- ${REPO} pull request 9: found live moments ago, cannot be drafted from this Mac (${why}).`,
      `- ${REPO} pull request 12: found live moments ago, not yet a Slack draft in channel ${CH}.`,
    ].join('\n'),
  )
})

test('one merged a day ago that no card ever found live has its row too, so he can settle it', withKit, async ($, on) => {
  const { store } = world(on, { stored: { [`announce:${REPO}#7`]: { ...ENTRY, mergedAt: T0 - DAY } } })
  await start($)
  expect(await shown($)).toEqual(['Announcement for agents', `${NAME}: merged, and no card has said it is live yet, so nothing is drafted.`])
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'sent', at: T0 })
})

test('/live says nothing of announcements when none is owed, lists one after its card, and stops once another session settled it', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  expect(await live($)).not.toContain('nnouncement')
  await card($)
  // After the cards, under a heading of its own.
  expect(await live($)).toBe(`- Live: Hand a call back (#7)\n\nAnnouncements for agents not marked sent, oldest first:\n- ${NAME}: found live moments ago, not yet a Slack draft in channel ${CH}.`)
  store.set(DONE_KEY, { how: 'sent', at: T0 })
  expect(await live($)).not.toContain('nnouncement')
})

test('a store that cannot be read is said as that at a session start, never as nothing owed', withKit, async ($, on) => {
  const { toasts } = world(on, { stored: OWED_AND_OUT, storeFails: 'the store is locked' })
  await start($)
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain('Is it live could not read which announcements for agents are not marked sent: ')
})

test('the turn end of the session that carded it live is refused once, then let go and said, and never once the draft is saved', withKit, async ($, on) => {
  const { toasts } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  // A deploying card settles the card's own hold and asks no draft, so nothing is held for one yet.
  await card($, { deploy: 'deploying' })
  expect((await turnEnd($)).block).toBeUndefined()
  await card($)
  toasts.length = 0
  const held = (await turnEnd($)).block ?? ''
  expect(held).toContain(`The announcement for agents for ${NAME} is not yet a Slack draft.`)
  expect(held).toContain(`call slack_send_message_draft with channel_id "${CH}", no thread_ts`)
  expect(held).toContain(`\n-----\n${POST}\n-----`)
  expect((await turnEnd($, true)).block).toBeUndefined()
  expect(toasts).toEqual([`Is it live let the turn end with the announcement for agents for ${NAME} not yet a Slack draft. It is still owed, and stays in the band and in /live.`])
  // A new chain of turn ends holds it once more, and a saved draft ends that.
  expect((await turnEnd($)).block ?? '').toContain('is not yet a Slack draft')
  await draft($)
  expect((await turnEnd($)).block).toBeUndefined()
})

test('another session settling it ends this session\'s hold, and a session that asked for no draft holds nothing', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  expect((await turnEnd($)).block).toBeUndefined()
  await card($)
  store.set(DONE_KEY, { how: 'sent', at: T0 })
  expect((await turnEnd($)).block).toBeUndefined()
})

// ---- R4: the row in the band, whose buttons are how Dan settles one without a draft ----

const BUTTON = 'is-it-live:announce-'
const ID = 'acme-widget-7'
// A press raised with any element, drawn or not, through the stand-in's own command.
const typed = async ($: unknown, element: string) =>
  JSON.parse(String(((await ($ as { command: { run: (x: never) => Promise<unknown> } }).command.run({ command: 'raise-press', args: element, origin: { kind: 'human' }, presentation: {} } as never)) as { text?: string }).text)) as { isAnswered: boolean }

test('the live card pins an Announcement for agents row with Copy, Mark sent and Not announcing, and the saved draft leaves it up, saying where the draft waits', withKit, async ($, on) => {
  const { copies } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  // A change that is not out yet has no row: nothing can be sent about it.
  await card($, { deploy: 'deploying' })
  expect(await shown($)).toEqual(['engine band'])
  await card($)
  expect(await shown($)).toEqual(ROW)
  // The heading is drawn in the violet of the message row beside it, in bold.
  const ui = await mount($)
  const heading = (await ui.findAll({ type: 'Text' })).find(t => t.text === 'Announcement for agents')
  await ui.unmount()
  expect(heading?.props?.color).toBe('magenta')
  expect(heading?.props?.bold).toBe(true)
  expect(await buttons($)).toEqual(ALL_THREE)
  // Copy copies the recorded wording, exactly, and leaves the announcement owed and its row up.
  await press($, `${BUTTON}copy-${ID}`)
  expect(copies).toEqual([POST])
  expect(await shown($)).toEqual(ROW)
  await draft($)
  expect(await shown($)).toEqual(DRAFTED_ROW)
  expect(await buttons($)).toEqual(ALL_THREE)
})

// #3847: Not announcing takes two presses. The first changes its label to this and settles nothing,
// and for this long a second press settles it. The time is written out here, not read from the mod,
// so a change to it is a change somebody made on purpose.
const ARMED_MS = 10_000
const confirmOf = (pr: number) => `Confirm: not announcing #${pr}`
const ARMED = [...ALL_THREE.slice(0, 2), confirmOf(7)]
const armedSaid = (pr: number) =>
  `Nothing is settled: the announcement for agents for ${REPO} pull request ${pr} is still owed. A second press, on ${confirmOf(pr)} within 10 seconds, ends it for every session and cannot be undone. Left alone, the button goes back to Not announcing.`
const NOT_ANNOUNCED = `Not announcing: the announcement for agents for ${NAME} is no longer asked for.`

test('Mark sent in one press, and Not announcing in two, each settle it for every session, take the row down, and say what was recorded (R4)', withKit, async ($, on) => {
  const { store, toasts, clock } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED, [`${REPO}#8`]: ANNOUNCED } })
  await start($)
  await card($)
  await card($, { pr: 8 })
  toasts.length = 0
  await clock.advance(1_000)
  // Mark sent keeps its one press: it records that he posted it, which loses nothing.
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'sent', at: T0 + 1_000 })
  expect(toasts).toEqual([`Marked sent: the announcement for agents for ${NAME}. It is no longer asked for. No Slack draft of it was saved from this Mac, so if it was never posted, saving its draft lists it again.`])
  expect(await shown($)).toEqual(['Announcement for agents', `${REPO} pull request 8: not yet a Slack draft in channel ${CH}.`])
  toasts.length = 0
  await press($, `${BUTTON}none-acme-widget-8`)
  await press($, `${BUTTON}none-acme-widget-8`)
  expect(store.get(`announce-done:${REPO}#8`)).toEqual({ how: 'not-announcing', at: T0 + 1_000 })
  expect(toasts).toEqual([armedSaid(8), `Not announcing: the announcement for agents for ${REPO} pull request 8 is no longer asked for.`])
  expect(await shown($)).toEqual(['engine band'])
  // Settled is settled in every session: no card, turn end, /live or session start asks again.
  expect(said(await card($))).not.toContain('nnouncement')
  expect((await turnEnd($)).block ?? '').not.toContain('nnouncement')
  expect(await live($)).not.toContain('nnouncement')
  toasts.length = 0
  await start($)
  expect(toasts).toEqual([])
  expect(await shown($)).toEqual(['engine band'])
})

test('only a press of the row\'s own button marks one sent or not being announced: nothing a session can call does, and a press naming another row settles nothing (R4)', withKit, async ($, on) => {
  const { store, tools, toasts } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  // The two tools this mod gives a session: neither takes a settlement.
  expect(tools).toEqual(['card', 'unrelated_merges'])
  await bash($, 'gh pr merge 7 --squash')
  await card($, { deploy: 'deploying' })
  await card($)
  await card($)
  await draft($, { message: POST.replace('Pick a reason', 'Choose a reason') })
  await turnEnd($)
  await turnEnd($, true)
  await live($)
  await says($, 'Mark the announcement sent')
  await start($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(await shown($)).toEqual(ROW)
  // A press that names a row no announcement is kept for, or no button of these rows, settles nothing.
  toasts.length = 0
  expect(await typed($, `${BUTTON}sent-acme-widget-8`)).toEqual({ isAnswered: true })
  expect(toasts).toEqual(['No announcement for agents is kept for that row, so it was taken down and nothing was recorded.'])
  expect(await typed($, `${BUTTON}drafted-${ID}`)).toEqual({ isAnswered: false })
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect([...store.keys()].filter(k => k.startsWith('announce-done:'))).toEqual([])
  expect(await shown($)).toEqual(ROW)
  // Nor did any of it arm the button (#3847): it still reads Not announcing, and his one press now
  // is a first press, which settles nothing.
  expect(await buttons($)).toEqual(ALL_THREE)
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(await buttons($)).toEqual(ARMED)
  // While it is armed, nothing a session can call is the second press: each leaves it owed, and
  // armed for no longer than his own press made it.
  await card($)
  await draft($, { message: POST.replace('Pick a reason', 'Choose a reason') })
  await bash($, 'gh pr merge 7 --squash')
  await turnEnd($)
  await turnEnd($, true)
  await live($)
  await says($, 'Confirm: not announcing #7')
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect([...store.keys()].filter(k => k.startsWith('announce-done:'))).toEqual([])
  expect(await buttons($)).toEqual(ARMED)
  // His second press of the row's own button is what settles it.
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 })
})

// ---- #3847: Not announcing settles only on a second press ----

test('one press of Not announcing settles nothing: its label reads Confirm: not announcing #7 and Dan is told so, and a second press settles it and takes the row down (#3847)', withKit, async ($, on) => {
  const { store, toasts, keys, clock } = world(on, { stored: OWED_AND_OUT })
  await start($)
  const before = keys()
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(7)])
  expect(await shown($)).toEqual(ROW)
  expect(await buttons($)).toEqual(ARMED)
  // Armed is this session's own: nothing is written to the store every session shares, so no other
  // session's row is armed by it.
  expect(keys()).toEqual(before)
  // The second press, a moment before the time is up, settles it as one press used to.
  await clock.advance(ARMED_MS - 1)
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 + ARMED_MS - 1 })
  expect(toasts).toEqual([NOT_ANNOUNCED])
  expect(await shown($)).toEqual(['engine band'])
  // The time it was armed for passing afterwards brings nothing back.
  await clock.advance(ARMED_MS)
  await clock.settle()
  expect(await shown($)).toEqual(['engine band'])
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 + ARMED_MS - 1 })
})

test('left alone for the armed time the button goes back to Not announcing with nothing settled, and the next press only arms it again (#3847)', withKit, async ($, on) => {
  const { store, toasts, clock } = world(on, { stored: OWED_AND_OUT })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  expect(await buttons($)).toEqual(ARMED)
  toasts.length = 0
  await clock.advance(ARMED_MS)
  await clock.settle()
  expect(await buttons($)).toEqual(ALL_THREE)
  expect(await shown($)).toEqual(ROW)
  expect(store.get(DONE_KEY)).toBeUndefined()
  // Going back is said by the label alone.
  expect(toasts).toEqual([])
  // A press now is a first press again, however many came before it.
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(7)])
  expect(await buttons($)).toEqual(ARMED)
  // An earlier arming's time running out does not cut a later one short. Copy disarms it 4 seconds
  // in and the next press arms it again: when the earlier arming's timer runs, 6 seconds on, the
  // button is still armed, and it stays armed for the whole of its own 10 seconds.
  await clock.advance(4_000)
  await clock.settle()
  await press($, `${BUTTON}copy-${ID}`)
  expect(await buttons($)).toEqual(ALL_THREE)
  await press($, `${BUTTON}none-${ID}`)
  await clock.advance(6_000)
  await clock.settle()
  expect(await buttons($)).toEqual(ARMED)
  await clock.advance(ARMED_MS - 6_000 - 1)
  await clock.settle()
  expect(await buttons($)).toEqual(ARMED)
  await clock.advance(1)
  await clock.settle()
  expect(await buttons($)).toEqual(ALL_THREE)
  expect(store.get(DONE_KEY)).toBeUndefined()
})

test('a press of Not announcing where whether it was armed cannot be read settles nothing, and says that rather than that the label could not change (#3847)', withKit, async ($, on) => {
  // Armed is decided by the clock, so a clock that will not read leaves it unread.
  const { store, toasts, w } = world(on, { stored: OWED_AND_OUT, timersNeverRun: true })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  w.clockFails = 'the clock would not read'
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  // The reason is the engine's own words for a clock that did not answer, so only the sentence is held.
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(`Nothing is settled: the announcement for agents for ${NAME} is still owed. Whether Not announcing was armed could not be read (`)
  expect(toasts[0]).toContain('), so this press was not counted.')
  // Read again, the press that was not counted has changed nothing: the button is still armed.
  w.clockFails = undefined
  expect(await buttons($)).toEqual(ARMED)
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 })
})

test('a second press that comes once the time is up settles nothing, even where the label has not gone back yet (#3847)', withKit, async ($, on) => {
  // The timer that puts the label back never runs here: the clock alone moves.
  const { store, toasts, clock } = world(on, { stored: OWED_AND_OUT, timersNeverRun: true })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  await clock.set(T0 + ARMED_MS)
  expect(await buttons($)).toEqual(ARMED)
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(7)])
  expect(await buttons($)).toEqual(ARMED)
})

test('Copy pressed while Not announcing is armed disarms it and still copies, and Mark sent pressed while it is armed records sent (#3847)', withKit, async ($, on) => {
  const { store, toasts, copies, clock } = world(on, { stored: { ...OWED_AND_OUT, [`announce:${REPO}#8`]: { ...ENTRY, pr: 8 }, [`announce-out:${REPO}#8`]: { at: T0 } } })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  expect(await buttons($)).toEqual([...ARMED, ...ALL_THREE])
  toasts.length = 0
  await press($, `${BUTTON}copy-${ID}`)
  expect(copies).toEqual([POST])
  expect(toasts).toEqual([])
  expect(await buttons($)).toEqual([...ALL_THREE, ...ALL_THREE])
  // Disarmed: the press after Copy is a first press, inside the time the earlier one armed it for.
  await clock.advance(1_000)
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(7)])
  // Armed is one row's: the other row's button is not armed by it, and its one press settles nothing.
  expect(await buttons($)).toEqual([...ARMED, ...ALL_THREE])
  toasts.length = 0
  await press($, `${BUTTON}none-acme-widget-8`)
  expect(store.get(`announce-done:${REPO}#8`)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(8)])
  // Mark sent while armed records that he posted it, never that it is not being announced.
  toasts.length = 0
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'sent', at: T0 + 1_000 })
  expect(toasts).toEqual([`Marked sent: the announcement for agents for ${NAME}. It is no longer asked for. No Slack draft of it was saved from this Mac, so if it was never posted, saving its draft lists it again.`])
  expect(await buttons($)).toEqual([...ALL_THREE.slice(0, 2), confirmOf(8)])
})

test('Mark sent whose record cannot be written while Not announcing is armed leaves the row up and disarmed (#3847)', withKit, async ($, on) => {
  const { store, toasts, w } = world(on, { stored: OWED_AND_OUT })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  w.storeWriteFails = 'the store is read only'
  toasts.length = 0
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain('It is still listed in /live, and its row stays in the band.')
  expect(await buttons($)).toEqual(ALL_THREE)
  w.storeWriteFails = undefined
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(await buttons($)).toEqual(ARMED)
})

test('a confirming press whose record cannot be written is said, and the button goes back to Not announcing, so settling it takes two presses again (#3847)', withKit, async ($, on) => {
  const { store, toasts, w } = world(on, { stored: OWED_AND_OUT })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  w.storeWriteFails = 'the store is read only'
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(`Is it live could not record that for the announcement for agents for ${NAME} (`)
  expect(await shown($)).toEqual(ROW)
  expect(await buttons($)).toEqual(ALL_THREE)
  w.storeWriteFails = undefined
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(7)])
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 })
})

test('a band that will not draw the Confirm label leaves the button unarmed, says so, and a second press settles nothing (#3847)', withKit, async ($, on) => {
  const { store, toasts, w } = world(on, { stored: OWED_AND_OUT })
  await start($)
  w.bandFails = 'the band is full'
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  await press($, `${BUTTON}none-${ID}`)
  const UNARMED = `Nothing is settled: the announcement for agents for ${NAME} is still owed. Not announcing could not be armed (the band is full), so its next press is a first press again.`
  expect(toasts).toEqual([UNARMED, UNARMED])
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(await buttons($)).toEqual(ALL_THREE)
  w.bandFails = undefined
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(toasts).toEqual([armedSaid(7)])
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(await buttons($)).toEqual(ARMED)
})

test('a row pinned again while Not announcing is armed keeps the Confirm label, and a session start forgets the arming (#3847)', withKit, async ($, on) => {
  const { store, toasts } = world(on, { stored: OWED_AND_OUT, prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  // /live pins every owed row again: the label it draws is the armed one, never a Not announcing
  // that one press would settle.
  await live($)
  expect(await buttons($)).toEqual(ARMED)
  // A session starting again has no button armed: its one press settles nothing.
  await start($)
  expect(await buttons($)).toEqual(ALL_THREE)
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts).toEqual([armedSaid(7)])
})

test('an announcement another session settles while this one is armed is not written over by the second press, and its row comes down (#3847)', withKit, async ($, on) => {
  const { store, toasts, clock } = world(on, { stored: OWED_AND_OUT })
  await start($)
  await press($, `${BUTTON}none-${ID}`)
  store.set(DONE_KEY, { how: 'sent', at: T0 })
  toasts.length = 0
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'sent', at: T0 })
  expect(toasts).toEqual(['That announcement for agents is already settled, so its row was taken down.'])
  expect(await shown($)).toEqual(['engine band'])
  await clock.advance(ARMED_MS)
  await clock.settle()
  expect(await shown($)).toEqual(['engine band'])
})

test('a row whose announcement another session settled says so when pressed, and comes down at the next turn end or /live', withKit, async ($, on) => {
  const { store, toasts, copies } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED, [`${REPO}#8`]: ANNOUNCED, [`${REPO}#9`]: ANNOUNCED } })
  await start($)
  await card($)
  store.set(DONE_KEY, { how: 'not-announcing', at: T0 })
  toasts.length = 0
  await press($, `${BUTTON}copy-${ID}`)
  expect(copies).toEqual([])
  expect(toasts).toEqual(['That announcement for agents is already settled, so its row was taken down.'])
  expect(await shown($)).toEqual(['engine band'])
  // Settled is never taken back by a press that arrives late.
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 })
  await card($, { pr: 8 })
  expect((await shown($)).length).toBe(2)
  store.set(`announce-done:${REPO}#8`, { how: 'sent', at: T0 })
  expect((await turnEnd($)).block).toBeUndefined()
  expect(await shown($)).toEqual(['engine band'])
  await card($, { pr: 9 })
  expect((await shown($)).length).toBe(2)
  store.set(`announce-done:${REPO}#9`, { how: 'not-announcing', at: T0 })
  expect(await live($)).not.toContain('nnouncement')
  expect(await shown($)).toEqual(['engine band'])
})

test('a row whose draft another session saved says so after the next turn end', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await card($)
  expect(await shown($)).toEqual(ROW)
  store.set(DRAFT_KEY, { at: T0, draftId: 'Dr1' })
  expect(await shown($)).toEqual(ROW)
  expect((await turnEnd($)).block).toBeUndefined()
  expect(await shown($)).toEqual(DRAFTED_ROW)
})

test('a row whose draft another session saved says so after the next /live', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await card($)
  expect(await shown($)).toEqual(ROW)
  store.set(DRAFT_KEY, { at: T0, draftId: 'Dr1' })
  expect(await shown($)).toEqual(ROW)
  await live($)
  expect(await shown($)).toEqual(DRAFTED_ROW)
})

test('an announcement whose wording was not read has no Copy, and its session start line names only the buttons its row has', withKit, async ($, on) => {
  const why = 'the description holds no post under its heading'
  const { toasts } = world(on, { stored: { [`announce:${REPO}#7`]: { ...ENTRY, text: '', hash: '', channel: '', why }, [OUT_KEY]: { at: T0 } } })
  await start($)
  expect(toasts).toEqual([`An announcement for agents is not marked sent: ${NAME}, found live moments ago, cannot be drafted from this Mac (${why}). /live lists it, and its row in the band has Mark sent and Not announcing.`])
  expect(await shown($)).toEqual(['Announcement for agents', `${NAME}: cannot be drafted from this Mac (${why}).`])
  expect(await buttons($)).toEqual(['Mark sent', 'Not announcing'])
  // Typed, the button that is not drawn copies nothing and says why.
  toasts.length = 0
  await typed($, `${BUTTON}copy-${ID}`)
  expect(toasts).toEqual(['Not copied: no wording was read for that announcement for agents.'])
})

test('a band that refuses the row is said where it happened, and no sentence then names a row', withKit, async ($, on) => {
  const { toasts, w } = world(on, { stored: OWED_AND_OUT, prs: { [`${REPO}#7`]: ANNOUNCED }, bandFails: 'the band is full' })
  await start($)
  const UNPINNED = `The announcement for agents for ${NAME} could not be pinned in the band (the band is full)`
  expect(toasts).toEqual([`${UNPINNED}; /live lists it and tries to pin it again.`, `An announcement for agents is not marked sent: ${NAME}, found live moments ago, not yet a Slack draft in channel ${CH}. /live lists it.`])
  expect(said(await card($))).toContain(`${UNPINNED}; /live lists it and tries to pin it again.`)
  expect(await live($)).toContain(`\n\n${UNPINNED}.`)
  toasts.length = 0
  await turnEnd($)
  await turnEnd($, true)
  expect(toasts).toEqual([`Is it live let the turn end with the announcement for agents for ${NAME} not yet a Slack draft. It is still owed, and /live lists it.`])
  const r = await draft($, { message: POST.replace('Pick a reason', 'Choose a reason') })
  expect(said(r)).toContain('he can put the recorded wording in its place or delete it')
  expect(said(r)).not.toContain('row in the band')
  // Once the band takes rows again, /live pins it.
  w.bandFails = undefined
  expect(await live($)).not.toContain('could not be pinned')
  expect(await shown($)).toEqual(ROW)
})

test('a draft judged before any card said the change is live names no row, since none is pinned', withKit, async ($, on) => {
  const { store } = world(on, { stored: { [`announce:${REPO}#7`]: ENTRY }, slackDraft: { text: '{"result":"Draft created"}' } })
  await start($)
  expect(await shown($)).toEqual(['engine band'])
  const r = await draft($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain('if it is, he can send it, and if it is something else')
  expect(said(r)).not.toContain('row in the band')
  expect(await shown($)).toEqual(['engine band'])
})

test('a press whose record cannot be written is said, and the row stays for another press', withKit, async ($, on) => {
  const { store, toasts, w } = world(on, { stored: OWED_AND_OUT })
  await start($)
  toasts.length = 0
  w.storeWriteFails = 'the store is read only'
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(`Is it live could not record that for the announcement for agents for ${NAME} (`)
  expect(toasts[0]).toContain('It is still listed in /live, and its row stays in the band.')
  expect(await shown($)).toEqual(ROW)
  w.storeWriteFails = undefined
  await press($, `${BUTTON}sent-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'sent', at: T0 })
  expect(await shown($)).toEqual(['engine band'])
})

// ---- R8: only the wording the pull request merged on is ever drafted ----
// A description can be edited after the merge by a command no hook judges, so before any draft is
// asked for, counted or copied, the wording kept is checked against the hash the pull request
// claimed at the merge gate (hooks/lib/announce-compare.js, `claimed`).

const CHANGED: Gh = { exitCode: 0, stdout: '{"state":"changed","why":"the wording its description holds now is not the wording it merged on"}\n' }
const NO_CLAIM = "this Mac's record of the announcements that merged names no wording that pull request 7 of acme/widget merged on"
// What the check prints when its listing of the record fails (#4723), as hooks/lib/announce-compare.js
// printed it with a python3 that exits 1: the card names where the record is kept.
const LIST_FAILED =
  "this Mac's record of the announcements that merged could not be listed (announce-approval.py list exited 1); this Mac keeps the wording each one merged on, by its hash, in /private/tmp/someone/.claude/state/announce-approvals/record.jsonl"
const WAS_CHANGED = 'the wording in its pull request is not the wording recorded at its merge'
const claimRuns = (runs: string[][]) => runs.filter(r => r[0] === 'node' && r[2] === 'claimed')

test('wording edited after the merge is never asked for as a draft: the card says so in one sentence, and it stays owed until the pull request holds the recorded wording again (R8)', withKit, async ($, on) => {
  const asked: { repo: string; pr: string; text: string }[] = []
  const { w, store, runs } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  w.claim = (repo, pr, text) => {
    asked.push({ repo, pr, text })
    return CHANGED
  }
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  const told = said(await card($))
  // The check is asked about this pull request, with the wording about to be drafted and nothing else.
  expect(asked).toEqual([{ repo: REPO, pr: '7', text: POST }])
  expect(claimRuns(runs)[0]).toEqual(['node', `${HOME}/.claude/hooks/lib/announce-compare.js`, 'claimed', '--repo', REPO, '--pr', '7'])
  expect(told).toContain(`${NAME} owes an announcement for agents, and it is not drafted: ${WAS_CHANGED}.`)
  expect(told).toContain('unless Dan says to')
  // No draft is asked for, and the changed wording is not handed to the session at all.
  expect(told).not.toContain('slack_send_message_draft with channel_id')
  expect(told).not.toContain('Handing a call back')
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(await shown($)).toEqual(['Announcement for agents', `${NAME}: cannot be drafted from this Mac (${WAS_CHANGED}).`])
  expect(await live($)).toContain(`- ${NAME}: found live moments ago, cannot be drafted from this Mac (${WAS_CHANGED}).`)
  // The turn end holds nothing for a draft that was never asked for.
  expect((await turnEnd($)).block ?? '').not.toContain('nnouncement')
  // Once the check passes for what the pull request holds, the next card reads it again and asks.
  const before = readerRuns(runs).length
  w.claim = () => ({ exitCode: 0, stdout: '{"state":"approved"}\n' })
  expect(said(await card($))).toContain(`call slack_send_message_draft with channel_id "${CH}"`)
  expect(readerRuns(runs).length).toBe(before + 1)
  expect(await shown($)).toEqual(ROW)
})

test('a record of the merged wording that cannot be read, or a check that cannot be run, drafts nothing and says which, never taking silence for the wording it merged on (R8)', withKit, async ($, on) => {
  const { w, store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  const answers: [Gh, string][] = [
    [{ exitCode: 0, stdout: JSON.stringify({ state: 'unread', why: NO_CLAIM }) }, NO_CLAIM],
    [{ exitCode: 0, stdout: JSON.stringify({ state: 'unread', why: LIST_FAILED }) }, LIST_FAILED],
    [{ exitCode: 2, stdout: '', stderr: 'The wording could not be checked: the repository was not given as owner/name. Usage: announce-compare.js claimed' }, 'The wording could not be checked: the repository was not given as owner/name. Usage: announce-compare.js claimed'],
    [{ exitCode: 0, stdout: 'not json' }, 'its answer was not JSON'],
    [{ exitCode: 0, stdout: '{"state":"approved","why":"x"}{' }, 'its answer was not JSON'],
    [{ exitCode: 0, stdout: '{"state":"fine"}' }, 'its answer was not one this reader knows'],
    [{ exitCode: 0, stdout: '{"state":"changed"}' }, 'its answer was not one this reader knows'],
  ]
  for (const [g, why] of answers) {
    w.claim = () => g
    const told = said(await card($))
    expect(told).toContain(`${NAME} owes an announcement for agents, and it is not drafted: the wording recorded at its merge could not be compared with (${why}).`)
    expect(told).toContain('unless Dan says to')
    expect(told).not.toContain('slack_send_message_draft with channel_id')
    expect(told).not.toContain('Handing a call back')
    expect(store.get(DONE_KEY)).toBeUndefined()
  }
})

test('a draft of wording edited after the merge is not counted, whoever made it, and Copy hands none of it over (R8)', withKit, async ($, on) => {
  // Owed and live, and no card in this session checked it: a session drafts it on its own.
  const { w, store, toasts, copies } = world(on, { stored: OWED_AND_OUT })
  w.claim = () => CHANGED
  await start($)
  toasts.length = 0
  const r = await draft($)
  expect(store.get(DONE_KEY)).toBeUndefined()
  expect(said(r)).toContain(`A Slack draft was just made in channel ${CH}, and it is not counted as the announcement for agents for ${NAME}: ${WAS_CHANGED}.`)
  expect(said(r)).toContain('should not send it as it stands')
  expect(said(r)).not.toContain('is saved as a Slack draft')
  expect(toasts).toEqual([`A Slack draft in channel ${CH} is not counted as the announcement for agents for ${NAME}: ${WAS_CHANGED}. It is still owed.`])
  expect(store.get(DRAFT_KEY)).toBeUndefined()
  expect(await shown($)).toEqual(['Announcement for agents', `${NAME}: cannot be drafted from this Mac (${WAS_CHANGED}).`])
  // Copy is still on the row, and copies nothing that is not the recorded wording.
  toasts.length = 0
  await press($, `${BUTTON}copy-${ID}`)
  expect(copies).toEqual([])
  expect(toasts).toEqual([`Not copied: the wording kept for ${NAME} is not known to be the wording recorded at its merge (${WAS_CHANGED}).`])
  // Mark sent and Not announcing still settle it: they hand no wording to anyone. Not announcing
  // takes its two presses here as anywhere (#3847).
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toBeUndefined()
  await press($, `${BUTTON}none-${ID}`)
  expect(store.get(DONE_KEY)).toEqual({ how: 'not-announcing', at: T0 })
})

test('a draft this session was asked for, whose wording was edited before it was saved, is not recorded, and the turn end does not ask for that wording again (R8)', withKit, async ($, on) => {
  const { w, store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  expect(said(await card($))).toContain('call slack_send_message_draft')
  w.claim = () => CHANGED
  expect(said(await draft($))).toContain('The announcement is still owed.')
  expect(store.get(DRAFT_KEY)).toBeUndefined()
  expect((await turnEnd($)).block ?? '').not.toContain('nnouncement')
  expect(await live($)).toContain(`cannot be drafted from this Mac (${WAS_CHANGED})`)
  w.claim = () => ({ exitCode: 0, stdout: '{"state":"approved"}\n' })
  expect(said(await card($))).toContain('call slack_send_message_draft')
})

test('a draft of edited wording for one marked sent changes nothing, and says it stays marked sent (R8)', withKit, async ($, on) => {
  const { w, store } = world(on, { stored: { ...OWED_AND_OUT, [DONE_KEY]: { how: 'sent', at: T0 - 1 } } })
  w.claim = () => CHANGED
  await start($)
  const told = said(await draft($))
  expect(told).toContain('The announcement stays marked sent.')
  expect(told).not.toContain('still owed')
  expect(store.get(DRAFT_KEY)).toBeUndefined()
  expect(await live($)).not.toContain('nnouncement')
  expect(await shown($)).toEqual(['engine band'])
})

test('a draft whose wording could not be checked is recorded and said as kept, with why, and is not asked for again (R2)', withKit, async ($, on) => {
  const answers: [Gh, string][] = [
    [{ exitCode: 1, stdout: '', stderr: 'spawnSync python3 ENOBUFS' }, 'spawnSync python3 ENOBUFS'],
    [{ exitCode: 0, stdout: JSON.stringify({ state: 'unread', why: NO_CLAIM }) }, NO_CLAIM],
  ]
  const { w, store, toasts } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  for (const [g, why] of answers) {
    w.claim = () => ({ exitCode: 0, stdout: '{"state":"approved"}\n' })
    store.delete(DRAFT_KEY)
    expect(said(await card($))).toContain('call slack_send_message_draft')
    w.claim = () => g
    toasts.length = 0
    const told = said(await draft($))
    expect(store.get(DRAFT_KEY)).toEqual({ at: T0, draftId: 'Dr0123ABC' })
    expect(told).toContain(`is kept as the announcement for agents for ${NAME}, and its wording could not be checked`)
    expect(told).toContain(why)
    expect(told).not.toContain('not counted')
    expect(told).not.toContain('should not send it')
    expect(toasts.length).toBe(1)
    expect(toasts[0]).toContain(why)
    expect((await turnEnd($)).block ?? '').not.toContain('nnouncement')
    expect(await shown($)).toEqual(['Announcement for agents', `${NAME}: a Slack draft of it waits in channel ${CH}, not marked sent (check its wording before sending: the wording recorded at its merge could not be compared with (${why})).`])
  }
})

test('a draft that is not the one owed is said even where the announcement was kept with a why, and a good draft is not marked by one that is not it', withKit, async ($, on) => {
  const { w, store } = world(on, { stored: { ...OWED_AND_OUT, [`announce:${REPO}#7`]: { ...ENTRY, why: 'the check gave no answer' } } })
  await start($)
  expect(said(await draft($, { message: 'Lunch is at noon.' }))).toContain(`The draft in Slack differs from the recorded wording of the announcement for agents for ${NAME}`)
  await draft($)
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
  w.claim = () => ({ exitCode: 1, stdout: '', stderr: 'spawnSync python3 ENOBUFS' })
  expect((await draft($, { message: 'Lunch is at noon.' })).context ?? []).toEqual([])
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
})

const MANY = 60
const postOf = (n: number) => `@here\n**Change ${n}**\n\nChange number ${n} is out.`
const manyOwed = () =>
  Object.fromEntries(Array.from({ length: MANY }, (_, i) => i + 1).map(n => [`announce:${REPO}#${n}`, { ...ENTRY, pr: n, text: postOf(n), hash: hashOf(postOf(n)), at: T0 - (MANY - n) * 1_000, mergedAt: T0 - (MANY - n) * 1_000 }]))
const compareRuns = (runs: string[][]) => runs.filter(r => (r[1] ?? '').endsWith('announce-compare.js')).map(r => r[2])

test('with sixty announcements owed in a channel, a draft is judged against them in one run, checked once for the one it holds, and said once', withKit, async ($, on) => {
  const { store, runs, toasts } = world(on, { stored: manyOwed() })
  await start($)
  runs.length = 0
  toasts.length = 0
  const r = await draft($, { message: postOf(45) })
  expect(compareRuns(runs)).toEqual(['draft', 'claimed'])
  expect(toasts.length).toBe(1)
  expect(r.context?.length).toBe(1)
  expect(said(r)).toContain(`The announcement for agents for ${REPO} pull request 45 is saved as a Slack draft`)
  expect([...store.keys()].filter(k => k.startsWith('announce-draft:'))).toEqual([`announce-draft:${REPO}#45`])
})

test('with sixty owed, a draft that is none of them gives one notice, naming the three oldest and the count of the rest, whatever became of it', withKit, async ($, on) => {
  const { w, store, runs, toasts } = world(on, { stored: manyOwed() })
  await start($)
  const keptNow = () => JSON.stringify([...store].filter(([k]) => k !== SWEEP_KEY))
  const kept = keptNow()
  const NAMES = `(${REPO} pull request 1, ${REPO} pull request 2, ${REPO} pull request 3 and 57 more)`
  const made = w.slackDraft
  const cases: [Partial<World>, string][] = [
    [{}, `holds none of the wordings kept here for the 60 announcements for agents owed there ${NAMES}, so it is not counted as the draft of any of them.`],
    [{ slackDraft: { text: '{"result":"Draft created"}' } }, `No draft was saved in Slack channel ${CH} for any of the 60 announcements for agents owed there ${NAMES}: ${NOT_KEPT}.`],
    [{ slackDraft: { text: '{"ok":false,"error":"not_in_channel"}', isError: true } }, 'Slack answered not_in_channel'],
    [{ slackDraft: made, judge: () => ({ exitCode: 2, stdout: '', stderr: 'it broke' }) }, `is one of the 60 announcements for agents owed there ${NAMES} could not be checked (it broke)`],
    [{ judge: () => ({ exitCode: 0, stdout: '{"state":"saved","draftId":"Dr1","match":60}' }) }, 'its answer was not one this reader knows'],
  ]
  for (const [change, words] of cases) {
    Object.assign(w, change)
    runs.length = 0
    toasts.length = 0
    const r = await draft($, { message: 'Lunch is at noon.' })
    expect(compareRuns(runs)).toEqual(['draft'])
    expect(toasts.length).toBe(1)
    expect(toasts[0]).toContain('and 57 more')
    expect(r.context?.length).toBe(1)
    expect(said(r)).toContain(words)
    expect(said(r)).toContain('Each is still owed, and /live lists them.')
    expect(said(r).length).toBeLessThan(1_200)
    expect(keptNow()).toBe(kept)
  }
})

test('with one owed beside others already drafted or marked sent, a draft that is none of them still says where it parts from the one owed', withKit, async ($, on) => {
  const { toasts } = world(on, {
    stored: {
      [`announce:${REPO}#5`]: { ...ENTRY, pr: 5, text: postOf(5), at: T0 - 10, mergedAt: T0 - 10 },
      [`announce-done:${REPO}#5`]: { how: 'sent', at: T0 - 9 },
      [`announce:${REPO}#6`]: { ...ENTRY, pr: 6, text: postOf(6), at: T0 - 9, mergedAt: T0 - 9 },
      [`announce-draft:${REPO}#6`]: { at: T0 - 5, draftId: 'Dr6' },
      ...OWED_AND_OUT,
    },
  })
  await start($)
  toasts.length = 0
  const told = said(await draft($, { message: POST.replace('Pick', 'Choose') }))
  expect(toasts.length).toBe(1)
  expect(told).toContain(`The draft in Slack differs from the recorded wording of the announcement for agents for ${NAME}`)
  expect(told).toContain('they first differ at word 20')
})

const settledOrDrafted = (many: number) =>
  Object.fromEntries(
    Array.from({ length: many }, (_, i) => i + 1).flatMap((n): [string, unknown][] => [
      [`announce:${REPO}#${n}`, { ...ENTRY, pr: n, text: postOf(n), hash: hashOf(postOf(n)), at: T0 - (many - n) * 1_000, mergedAt: T0 - (many - n) * 1_000 }],
      n % 2 ? [`announce-done:${REPO}#${n}`, { how: 'sent', at: T0 }] : [`announce-draft:${REPO}#${n}`, { at: T0, draftId: `Dr${n}` }],
    ]),
  )
const BREAKS = () => ({ exitCode: 2, stdout: '', stderr: 'the judgement ran out of time' })

test('a draft saved after Mark sent that could not be checked is said once, with why and the announcement it was held against (R1)', withKit, async ($, on) => {
  const { store, toasts } = world(on, { stored: { ...OWED_AND_OUT, [DONE_KEY]: { how: 'sent', at: T0 - 1 } }, judge: BREAKS })
  await start($)
  toasts.length = 0
  const r = await draft($)
  expect(toasts).toEqual([`A Slack draft in channel ${CH} could not be checked against the announcement for agents for ${NAME}, already marked sent or drafted (the judgement ran out of time). Nothing kept about it changed.`])
  expect(r.context?.length).toBe(1)
  expect(said(r)).toContain(`could not be checked against the announcement for agents for ${NAME}, already marked sent or drafted (the judgement ran out of time).`)
  expect(said(r)).toContain('One marked sent is not listed again because of this draft, even if this draft is its wording.')
  expect(said(r)).not.toContain('still owed')
  expect(store.get(DRAFT_KEY)).toBeUndefined()
})

test('a draft that could not be checked against many marked sent or drafted names three and counts the rest', withKit, async ($, on) => {
  const { toasts } = world(on, { stored: settledOrDrafted(10), judge: BREAKS })
  await start($)
  toasts.length = 0
  const r = await draft($, { message: postOf(1) })
  expect(toasts.length).toBe(1)
  expect(r.context?.length).toBe(1)
  for (const words of [toasts[0], said(r)]) {
    expect(words).toContain(`the 10 announcements for agents there already marked sent or drafted (${REPO} pull request 2, ${REPO} pull request 4, ${REPO} pull request 6 and 7 more)`)
    expect(words).toContain('the judgement ran out of time')
  }
})

test('with nothing left to draft, a draft of other words, one Slack did not keep and one it refused are each passed over in silence', withKit, async ($, on) => {
  const { w, toasts } = world(on, { stored: settledOrDrafted(4) })
  await start($)
  const made = w.slackDraft
  const answers: World['slackDraft'][] = [made, { text: '{"result":"Draft created"}' }, { text: '{"ok":false,"error":"not_in_channel"}', isError: true }]
  for (const slackDraft of answers) {
    w.slackDraft = slackDraft
    toasts.length = 0
    expect((await draft($, { message: 'Lunch is at noon.' })).context ?? []).toEqual([])
    expect(toasts).toEqual([])
  }
})

test('a draft beside kept wording that is not known to be the recorded wording is never said to differ from it, nor is Copy offered (R8)', withKit, async ($, on) => {
  const { w, store, toasts } = world(on, { stored: { ...OWED_AND_OUT, [`announce:${REPO}#7`]: { ...ENTRY, why: WAS_CHANGED } } })
  await start($)
  const UNREAD = 'the wording recorded at its merge could not be compared with (the check gave no answer)'
  const cases: [Gh, string][] = [
    [CHANGED, WAS_CHANGED],
    [{ exitCode: 0, stdout: '{"state":"unread","why":"the check gave no answer"}\n' }, UNREAD],
  ]
  for (const [claim, why] of cases) {
    w.claim = () => claim
    toasts.length = 0
    const r = await draft($, { message: 'Lunch is at noon.' })
    expect(toasts).toEqual([`A Slack draft in channel ${CH} could not be compared with the recorded wording of the announcement for agents for ${NAME}: ${why}. It is still owed.`])
    expect(r.context?.length).toBe(1)
    expect(said(r)).toContain(`could not be compared with the recorded wording of the announcement for agents for ${NAME}: ${why}.`)
    expect(said(r)).toContain('the announcement is still owed')
    expect(said(r)).not.toContain('differs from the recorded wording')
    expect(said(r)).not.toContain('Copy')
    expect(store.get(`announce:${REPO}#7`)).toEqual({ ...ENTRY, why })
    expect(store.get(DRAFT_KEY)).toBeUndefined()
  }
})

test('a draft that is none of several owed is said to hold none of the wordings kept here, checked or not, and nothing of the recorded wording', withKit, async ($, on) => {
  const stored: Record<string, unknown> = manyOwed()
  for (const n of [2, 4, 6, 8, 10]) stored[`announce:${REPO}#${n}`] = { ...(stored[`announce:${REPO}#${n}`] as object), why: WAS_CHANGED }
  const { runs, toasts } = world(on, { stored })
  await start($)
  runs.length = 0
  toasts.length = 0
  const told = said(await draft($, { message: 'Lunch is at noon.' }))
  expect(compareRuns(runs)).toEqual(['draft'])
  for (const words of [toasts[0], told]) {
    expect(words).toContain(`The draft in Slack channel ${CH} holds none of the wordings kept here for the 60 announcements for agents owed there (${REPO} pull request 1, ${REPO} pull request 2, ${REPO} pull request 3 and 57 more), so it is not counted as the draft of any of them.`)
    expect(words).not.toContain('recorded')
  }
})

test('a draft holding the wording of two announcements is kept for the one with no draft yet', withKit, async ($, on) => {
  const { store } = world(on, {
    stored: {
      [`announce:${REPO}#5`]: { ...ENTRY, pr: 5, at: T0 - 10, mergedAt: T0 - 10 },
      [`announce-done:${REPO}#5`]: { how: 'sent', at: T0 - 9 },
      [`announce:${REPO}#6`]: { ...ENTRY, pr: 6, at: T0 - 9, mergedAt: T0 - 9 },
      [`announce-draft:${REPO}#6`]: { at: T0 - 5, draftId: 'Dr6' },
      ...OWED_AND_OUT,
    },
  })
  await start($)
  await draft($)
  expect(store.get(DRAFT_KEY)).toEqual({ at: T0, draftId: 'Dr0123ABC' })
  expect(store.get(`announce-draft:${REPO}#6`)).toEqual({ at: T0 - 5, draftId: 'Dr6' })
  expect(store.get(`announce-draft:${REPO}#5`)).toBeUndefined()
})

test('a failure after a draft was kept says it is kept, never that it is the draft of none', withKit, async ($, on) => {
  const { store } = world(on, { stored: OWED_AND_OUT, storeFailsAfter: { key: DRAFT_KEY, why: 'the store is locked' } })
  await start($)
  const told = said(await draft($))
  expect(store.get(DRAFT_KEY)).toEqual({ at: T0, draftId: 'Dr0123ABC' })
  expect(told).toContain(`is kept as the announcement for agents for ${NAME}`)
  expect(told).toContain('could not finish what follows a draft')
  expect(told).not.toContain('not kept as the draft of any')
})

test('a card that is not live says a draft already waits where one does', withKit, async ($, on) => {
  world(on, { prs: { [`${REPO}#7`]: ANNOUNCED }, stored: { ...OWED_AND_OUT, [DRAFT_KEY]: { at: T0, draftId: 'Dr1' } } })
  await start($)
  const told = said(await card($, { deploy: 'deploying' }))
  expect(told).toContain(`a Slack draft of it already waits in channel ${CH}`)
  expect(told).not.toContain('nothing is drafted now')
})

test('a change first carded long after it merged is aged from its merge, and one kept with no merge time is said as first seen', withKit, async ($, on) => {
  const { mergedAt: _unknown, ...noMergeTime } = ENTRY
  const { store } = world(on, { prs: { [`${REPO}#7`]: { ...ANNOUNCED, mergedAt: T0 - 7 * DAY } }, stored: { [`announce:${REPO}#8`]: { ...noMergeTime, pr: 8, at: T0 - 2 * DAY } } })
  await start($)
  await card($, { deploy: 'deploying' })
  expect(store.get(`announce:${REPO}#7`)).toEqual({ ...ENTRY, mergedAt: T0 - 7 * DAY })
  const listed = await live($)
  expect(listed).toContain(`- ${NAME}: merged 7 days ago, and no card has said it is live yet, so nothing is drafted.\n- ${REPO} pull request 8: first seen 2 days ago, and no card has said it is live yet, so nothing is drafted.`)
  expect(await shown($)).toContain(`${NAME}: merged, and no card has said it is live yet, so nothing is drafted.`)
})

test('Mark sent says a saved draft lists it again only where a draft of it could be told from another', withKit, async ($, on) => {
  const { toasts } = world(on, { stored: { ...OWED_AND_OUT, [`announce:${REPO}#7`]: { ...ENTRY, channel: '', why: 'no channel is named' } } })
  await start($)
  toasts.length = 0
  await press($, `${BUTTON}sent-${ID}`)
  expect(toasts).toEqual([`Marked sent: the announcement for agents for ${NAME}. It is no longer asked for.`])
})

test('a press of Copy gives its check of the wording less than the 10 seconds Claude Code gives a press, so the press is never cut off waiting on it (#744)', withKit, async ($, on) => {
  const { w, store, toasts, copies, limits } = world(on, { stored: OWED_AND_OUT })
  await start($)
  limits.length = 0
  toasts.length = 0
  await press($, `${BUTTON}copy-${ID}`)
  expect(copies).toEqual([POST])
  const asked = limits.filter(l => l.argv[2] === 'claimed')
  const given = asked.map(l => l.ms)
  expect(given.length).toBe(1)
  expect(given[0]).toBeLessThan(10_000)
  // And the check is told to give up before the press's own limit does, so a slow one answers with its reason (L842).
  expect(asked[0]?.argv.slice(7)).toEqual(['--within-ms', '4000'])
  expect(Number(asked[0]?.argv[8])).toBeLessThan(given[0] ?? 0)
  // A check that did not answer in that time copies nothing, says why, and leaves what is kept as it was.
  const kept = JSON.stringify(store.get(`announce:${REPO}#7`))
  copies.length = 0
  toasts.length = 0
  w.claim = () => {
    throw new Error('timed out after 6000ms')
  }
  await press($, `${BUTTON}copy-${ID}`)
  expect(copies).toEqual([])
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain('Not copied:')
  expect(toasts[0]).toContain('the check could not be run:')
  expect(JSON.stringify(store.get(`announce:${REPO}#7`))).toBe(kept)
  expect(store.get(DONE_KEY)).toBeUndefined()
})

const reading = async (clock: { advance: (ms: number) => Promise<unknown>; settle: () => Promise<unknown> }) => {
  await clock.advance(1)
  await clock.settle()
}
const merged = (pr: number, at: number, asked: Partial<Owed> & { state: Owed['state'] } = { state: 'owed', channel: CH, text: POST }) => ({ pr, merged: at, asked: JSON.parse(answer(asked).stdout) as Owed })
const sweepRuns = (runs: string[][]) => runs.filter(r => r[1] === SWEEP)
const HOUR = 3_600_000
const MAY_MISS = 'so an announcement for agents may be missing here'

test('a merge no session here saw is found on GitHub after a session starts, kept with its merge time, said, and carried by the next prompt (R1)', withKit, async ($, on) => {
  const { w, store, toasts, clock, runs } = world(on, { sweep: () => swept([{ repo: REPO, why: '', pulls: [merged(7, T0 - 3 * DAY), merged(8, T0, { state: 'none' })] }]) })
  await start($)
  expect(toasts).toEqual([])
  await reading(clock)
  expect(store.get(`announce:${REPO}#7`)).toEqual({ ...ENTRY, at: T0, mergedAt: T0 - 3 * DAY })
  expect(store.get(`announce:${REPO}#8`)).toBeUndefined()
  expect(toasts).toEqual([`An announcement for agents is not marked sent: ${NAME}, merged 3 days ago, and no card has said it is live yet, so nothing is drafted. /live lists it, and its row in the band has Copy, Mark sent and Not announcing.`])
  expect((await says($, 'Morning')).join(' ')).toContain(`${NAME}, merged 3 days ago`)
  expect(sweepRuns(runs)).toEqual([['node', SWEEP]])
  w.sweep = () => swept([{ repo: REPO, why: '', pulls: [merged(7, T0 - 3 * DAY)] }])
  await press($, `${BUTTON}sent-${ID}`)
  await clock.advance(7 * HOUR)
  toasts.length = 0
  await start($)
  await reading(clock)
  expect(sweepRuns(runs).length).toBe(2)
  expect(toasts).toEqual([])
  expect(await live($)).not.toContain('nnouncement')
})

const foundUnchecked = async ($: unknown, on: On, claim: Gh) => {
  const w = world(on, { sweep: () => swept([{ repo: REPO, why: '', pulls: [merged(7, T0 - 3 * DAY)] }]) })
  w.w.claim = () => claim
  await start($)
  await reading(w.clock)
  expect(w.store.get(`announce:${REPO}#7`)).toEqual({ ...ENTRY, at: T0, mergedAt: T0 - 3 * DAY })
  w.runs.length = 0
  w.toasts.length = 0
  return w
}
const notCompared = (why: string) => `the wording recorded at its merge could not be compared with (${why})`
const NEVER_CHECKED: [string, Gh, string][] = [
  ['whose description was edited after the merge', CHANGED, WAS_CHANGED],
  ['with no recorded line', { exitCode: 0, stdout: JSON.stringify({ state: 'unread', why: NO_CLAIM }) }, notCompared(NO_CLAIM)],
  ['whose check fails', { exitCode: 1, stdout: '', stderr: 'spawnSync python3 ENOBUFS' }, notCompared('spawnSync python3 ENOBUFS')],
]
for (const [which, claim, why] of NEVER_CHECKED)
  test(`a draft beside a merge the read found, never checked, ${which}, is said to be one that could not be compared with the recorded wording (R8)`, withKit, async ($, on) => {
    const { runs, toasts } = await foundUnchecked($, on, claim)
    const told = said(await draft($, { message: 'Lunch is at noon.' }))
    expect(toasts).toEqual([`A Slack draft in channel ${CH} could not be compared with the recorded wording of the announcement for agents for ${NAME}: ${why}. It is still owed.`])
    expect(told).toContain(`could not be compared with the recorded wording of the announcement for agents for ${NAME}: ${why}.`)
    expect(told).not.toContain('differs from the recorded wording')
    expect(told).not.toContain('Copy')
    expect(compareRuns(runs)).toEqual(['draft', 'claimed'])
  })

test('a draft beside a merge the read found, whose wording the check made then finds to be the recorded wording, is said to differ from the recorded wording and where the two part (R8)', withKit, async ($, on) => {
  const { runs } = await foundUnchecked($, on, { exitCode: 0, stdout: '{"state":"approved"}\n' })
  const told = said(await draft($, { message: POST.replace('Pick', 'Choose') }))
  expect(told).toContain(`The draft in Slack differs from the recorded wording of the announcement for agents for ${NAME}`)
  expect(told).toContain('they first differ at word 20, where the recorded wording has "pick"')
  expect(compareRuns(runs)).toEqual(['draft', 'claimed'])
})

export const wordsItOnlyOnAnApprovedCheck = (a: IsItLiveAnnouncement, unapproved: Unapproved, any: Claimed, differs: Extract<Draft, { state: 'differs' }>): unknown[] => [
  // @ts-expect-error the check's verdict is required
  draftAgainstRecordedOf(a, differs, 'never', true),
  // @ts-expect-error a verdict that is not approved is refused
  draftAgainstRecordedOf(a, unapproved, differs, 'never', true),
  // @ts-expect-error a verdict nobody has looked at is refused
  draftAgainstRecordedOf(a, any, differs, 'never', true),
  // @ts-expect-error a verdict written by hand, which no check gave, is refused
  draftAgainstRecordedOf(a, { state: 'approved' }, differs, 'never', true),
]

test('a saved draft whose wording could not be checked keeps its warning, and its words, until a check finds them to be the recorded wording, whatever a later card reads', withKit, async ($, on) => {
  const why = 'the wording recorded at its merge could not be compared with (spawnSync python3 ENOBUFS)'
  const { w, store } = world(on, { prs: { [`${REPO}#7`]: { ...ANNOUNCED, body: ANNOUNCED.body + ' Edited.' } }, stored: { ...OWED_AND_OUT, [`announce:${REPO}#7`]: { ...ENTRY, why }, [DRAFT_KEY]: { at: T0, draftId: 'Dr1' } } })
  w.claim = () => ({ exitCode: 1, stdout: '', stderr: 'spawnSync python3 ENOBUFS' })
  await start($)
  for (const deploy of ['deploying', 'live']) {
    expect(said(await card($, { deploy }))).toContain(`(its wording is to be checked before it is sent: ${why})`)
    expect(await live($)).toContain(`check its wording before sending: ${why}`)
    expect(store.get(`announce:${REPO}#7`)).toEqual({ ...ENTRY, why })
  }
  w.claim = () => ({ exitCode: 0, stdout: '{"state":"approved"}\n' })
  expect(said(await card($, { deploy: 'deploying' }))).not.toContain('to be checked before it is sent')
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
})

test('the turn end asks again only for the wording this session checked, never for wording read since', withKit, async ($, on) => {
  const { store } = world(on, { prs: { [`${REPO}#7`]: ANNOUNCED } })
  await start($)
  await bash($, 'gh pr merge 7 --squash')
  expect(said(await card($))).toContain('call slack_send_message_draft')
  store.set(`announce:${REPO}#7`, { ...ENTRY, text: postOf(7), hash: hashOf(postOf(7)) })
  expect((await turnEnd($)).block ?? '').not.toContain('nnouncement')
})

test('the read never writes over one whose channel was read, one whose wording was edited after the merge, or one settled, and mends one kept with no channel', withKit, async ($, on) => {
  const edited = { ...ENTRY, pr: 8, why: WAS_CHANGED }
  const unread = { ...ENTRY, pr: 9, channel: '', why: 'the registry could not be read' }
  const { store, clock } = world(on, {
    stored: { ...OWED_AND_OUT, [`announce:${REPO}#8`]: edited, [`announce:${REPO}#9`]: unread, [`announce-done:${REPO}#10`]: { how: 'not-announcing', at: T0 } },
    sweep: () => swept([{ repo: REPO, why: '', pulls: [7, 8, 9, 10].map(n => merged(n, T0 - DAY, { state: 'owed', channel: CH, text: POST + ' Edited.' })) }]),
  })
  await start($)
  await reading(clock)
  expect(store.get(`announce:${REPO}#7`)).toEqual(ENTRY)
  expect(store.get(`announce:${REPO}#8`)).toEqual(edited)
  expect(store.get(`announce:${REPO}#9`)).toMatchObject({ channel: CH, text: POST + ' Edited.', at: T0, mergedAt: T0 - DAY })
  expect(store.get(`announce:${REPO}#10`)).toBeUndefined()
})

test('GitHub is read at most once in six hours, half an hour after a read that failed, and never twice within fifteen minutes', withKit, async ($, on) => {
  const { w, runs, clock } = world(on)
  const startsRead = async (after: number) => {
    await clock.advance(after)
    const before = sweepRuns(runs).length
    await start($)
    await reading(clock)
    return sweepRuns(runs).length - before
  }
  expect(await startsRead(0)).toBe(1)
  expect(await startsRead(5 * HOUR)).toBe(0)
  w.sweep = () => swept([{ repo: REPO, why: 'HTTP 502', pulls: [] }])
  expect(await startsRead(HOUR)).toBe(1)
  expect(await startsRead(20 * 60_000)).toBe(0)
  expect(await startsRead(10 * 60_000)).toBe(1)
})

test('a read that failed says which repository and why, when it fails, at each start until one works, and in /live, never as nothing owed (R3)', withKit, async ($, on) => {
  const { w, toasts, clock } = world(on, { sweep: () => swept([{ repo: REPO, why: 'gh api failed: HTTP 502', pulls: [] }, { repo: 'acme/other', why: '', pulls: [] }]) })
  await start($)
  await reading(clock)
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(`${REPO} (gh api failed: HTTP 502)`)
  expect(toasts[0]).toContain(MAY_MISS)
  expect(toasts[0]).not.toContain('acme/other')
  expect(await live($)).toContain(`${REPO} (gh api failed: HTTP 502)`)
  toasts.length = 0
  await clock.advance(5 * 60_000)
  await start($)
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(MAY_MISS)
  expect((await says($, 'Morning')).join(' ')).toContain(MAY_MISS)
  await clock.advance(HOUR)
  toasts.length = 0
  await start($)
  await reading(clock)
  expect(toasts.length).toBe(1)
  w.sweep = () => swept([{ repo: REPO, why: '', pulls: [] }])
  await clock.advance(HOUR)
  await start($)
  await reading(clock)
  toasts.length = 0
  await start($)
  expect(toasts).toEqual([])
  expect(await live($)).not.toContain('nnouncement')
})

test('a registry that is not there, a reader that fails, and an answer that does not read are each a read that failed (R3)', withKit, async ($, on) => {
  const { w, toasts, clock } = world(on)
  const answers: [Gh, string][] = [
    [swept([], 'The dev update registry is not at /x'), 'The dev update registry is not at /x'],
    [{ exitCode: 1, stdout: '', stderr: 'node: cannot find module' }, 'node: cannot find module'],
    [{ exitCode: 0, stdout: 'not json' }, 'its answer was not JSON'],
    [{ exitCode: 0, stdout: '{"why":""}' }, 'its answer was not one this reader knows'],
    [{ exitCode: 0, stdout: '{"why":"","repos":[{"repo":"acme/widget","why":"","pulls":[{"pr":7,"merged":"soon","asked":{}}]}]}' }, 'its answer was not one this reader knows'],
  ]
  for (const [g, why] of answers) {
    w.sweep = () => g
    await clock.advance(7 * HOUR)
    await start($)
    toasts.length = 0
    await reading(clock)
    expect(await live($)).toContain(why)
    expect(await live($)).toContain(MAY_MISS)
  }
})

test('reads that start and never finish for a day are said, and one cut short by a session ending is not (R3)', withKit, async ($, on) => {
  const { toasts, store } = world(on, { stored: { [SWEEP_KEY]: { started: T0 - HOUR, since: T0 - HOUR } }, timersNeverRun: true })
  await start($)
  expect(toasts).toEqual([])
  store.set(SWEEP_KEY, { started: T0 - HOUR, since: T0 - 2 * DAY, last: { at: T0 - 3 * DAY, failed: [] } })
  await start($)
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain('2 days ago')
  expect(toasts[0]).toContain(MAY_MISS)
})

test('the reader is told what is kept or settled already, and what is kept unread with its why, so it gives only what is missing', withKit, async ($, on) => {
  const asked: Known[] = []
  const { clock } = world(on, {
    stored: { ...OWED_AND_OUT, [`announce:${REPO}#9`]: { ...ENTRY, pr: 9, channel: '', why: 'the registry could not be read' }, [`announce-done:${REPO}#10`]: { how: 'not-announcing', at: T0 }, [`announce:${REPO}#11`]: { odd: true } },
    sweep: known => {
      asked.push(known)
      return swept([{ repo: REPO, why: '', pulls: [] }])
    },
  })
  await start($)
  await reading(clock)
  expect(asked).toEqual([{ held: [`${REPO}#7`, `${REPO}#10`], unread: [{ id: `${REPO}#9`, why: 'the registry could not be read' }] }])
})

test('a read that could not give every merge keeps what it gave, says more remain, and the next one goes on half an hour later (R3)', withKit, async ($, on) => {
  const asked: Known[] = []
  const { w, toasts, clock, store } = world(on, { sweep: () => swept([{ repo: REPO, why: '', pulls: [merged(7, T0 - 3 * DAY)] }], '', 2) })
  await start($)
  await reading(clock)
  expect(store.get(`announce:${REPO}#7`)).toMatchObject({ channel: CH, mergedAt: T0 - 3 * DAY })
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toContain(`${NAME}, merged 3 days ago`)
  expect(toasts[0]).toContain('2 merged changes to announce were left for the next read')
  expect(toasts[0]).toContain(MAY_MISS)
  expect(await live($)).toContain('2 merged changes to announce were left for the next read')
  w.sweep = known => {
    asked.push(known)
    return swept([{ repo: REPO, why: '', pulls: [merged(8, T0 - 2 * DAY), merged(9, T0 - DAY)] }])
  }
  await clock.advance(31 * 60_000)
  await start($)
  await reading(clock)
  expect(asked).toEqual([{ held: [`${REPO}#7`], unread: [] }])
  expect(store.get(`announce:${REPO}#9`)).toMatchObject({ mergedAt: T0 - DAY })
  expect(await live($)).not.toContain(MAY_MISS)
})

test('a first prompt still waiting keeps saying a read failed when a later read fails the same way and finds more (R3)', withKit, async ($, on) => {
  const failed = { repo: 'acme/other', why: 'HTTP 502', pulls: [] }
  const { clock } = world(on, {
    stored: { [SWEEP_KEY]: { started: T0 - HOUR, last: { at: T0 - HOUR, failed: [{ repo: 'acme/other', why: 'HTTP 502' }] } } },
    sweep: () => swept([failed, { repo: REPO, why: '', pulls: [merged(7, T0 - 3 * DAY)] }]),
  })
  await start($)
  await reading(clock)
  const first = (await says($, 'Morning')).join(' ')
  expect(first).toContain(`${NAME}, merged 3 days ago`)
  expect(first).toContain('acme/other (HTTP 502)')
  expect(first).toContain(MAY_MISS)
})

test('a read that finds more once the first prompt has gone says how many it found and how many are not marked sent in all (R3)', withKit, async ($, on) => {
  const owed = (pr: number) => [`announce:${REPO}#${pr}`, { ...ENTRY, pr, mergedAt: T0 - 9 * DAY + pr }] as const
  const { w, clock, toasts } = world(on, {
    stored: Object.fromEntries([owed(1), owed(2), owed(3)]),
    sweep: () => swept([{ repo: REPO, why: '', pulls: [merged(8, T0 - 3 * DAY), merged(9, T0 - 2 * DAY)] }]),
  })
  await start($)
  expect(toasts[0]).toContain('3 announcements for agents are not marked sent')
  await says($, 'Morning')
  toasts.length = 0
  await reading(clock)
  expect(toasts.length).toBe(1)
  expect(toasts[0]).toBe(
    `2 announcements for agents were just found on GitHub, so 5 are now not marked sent. Just found, oldest first: ${REPO} pull request 8: merged 3 days ago, and no card has said it is live yet, so nothing is drafted. ${REPO} pull request 9: merged 2 days ago, and no card has said it is live yet, so nothing is drafted. /live lists all 5, and each of those just found has a row in the band.`,
  )
  expect((await says($, 'And now')).join(' ')).toContain('so 5 are now not marked sent')
  w.sweep = () => swept([{ repo: REPO, why: '', pulls: [merged(10, T0 - DAY)] }])
  toasts.length = 0
  await clock.advance(7 * HOUR)
  await start($)
  await says($, 'Later')
  toasts.length = 0
  await reading(clock)
  expect(toasts[0]).toContain(`1 announcement for agents was just found on GitHub, so 6 are now not marked sent. Just found: ${REPO} pull request 10: merged 1 day ago`)
})
