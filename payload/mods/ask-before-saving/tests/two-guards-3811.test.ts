import { expect, mock, type Engine } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { askEnv, asking } from './asking.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { APPROVAL_MS } from '../hooks/rules.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { pipeline } from './mod-kit/hooks/commands.ts'
import { isDans } from './mod-kit/hooks/origin.ts'
import { pythonText } from './mod-kit/hooks/code.ts'
import { blockedCard } from './mod-kit/hooks/card.ts'
import { reasonOf, standInCore } from './mod-kit/tests/core.ts'

// Two guards holding one call (#3811). Dan answers For good for a shell command, the command is sent
// again unchanged, and a second guard stops that send before it runs. His answer must still be there
// when the second guard is settled and the command is sent a third time: one command, one question.
//
// The second guard stands in for the area check, which holds the main session's call at tool.check
// after the guards beneath have passed it, and draws mod-kit's blocked card under the call's id
// before it refuses. It is seated above this mod's check (the order the two mods load in) and
// beneath it. Either way this mod's check has passed the call on its answer by then, and the
// refusal reaches this mod's tool.call hook as Claude Code reports a check's: an errored result
// with no deny, which is also what a command that ran and failed looks like.
//
// The harness is a cut of register.test.tsx's (that file's comments say why each part is there).

const HOME = `${'/Users'}/dan`
const CWD = `${'/Users'}/dan/Apps/slate`
const FILE = '~/Apps/slate/CLAUDE.md'
const ASKS = 'Ask him now with AskUserQuestion'
const HELD = 'Held by the area check: payload/notes.md is over its growth bar. Decide, then send the same call again unchanged.'

const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const ask = async (member: string, input: unknown) => {
        const r = await built.process.run(['__modkit', member, JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return JSON.parse(r.stdout)
      }
      const modkit = {
        writes: async (input: { command: string; cwd: string; home: string }) => ask('writes', input),
        pipeline: async (input: { command: string }) => ask('pipeline', input),
        pythonText: async (input: { code: string }) => ask('pythonText', input),
        isDans: async (input: { origin: unknown }) => (await ask('isDans', input)) as boolean,
        workingTree: async () => null,
        press: async () => ({ isAnswered: false }),
        clickable: async () => true,
        // A guard's blocked card, kept as mod-kit keeps it, made by mod-kit's own copy of the card,
        // which the world holds: a plugin runs apart from this file and reaches none of its imports.
        blocked: async (input: { toolUseId: string; guard: string; reason: string }) => {
          await built.state.set({ plugin: 'mod-kit', key: 'cards', id: input.toolUseId }, await ask('blockedCard', input))
        },
        // A card any mod draws for a result row, kept the same way.
        card: async (input: { toolUseId: string; title: { text: string }[]; lines: { text: string }[][] }) => {
          await built.state.set({ plugin: 'mod-kit', key: 'cards', id: input.toolUseId }, input)
        },
        // The kit's other members, which this test never reaches: each refuses by name if one ever is.
        repo: async () => { throw new Error("mod-kit's repo is not stood in by these tests") },
        gh: async () => { throw new Error("mod-kit's gh is not stood in by these tests") },
        mergeHelper: async () => { throw new Error("mod-kit's mergeHelper is not stood in by these tests") },
        goal: async () => { throw new Error("mod-kit's goal is not stood in by these tests") },
        ghRepo: async () => { throw new Error("mod-kit's ghRepo is not stood in by these tests") },
        linkRepo: async () => { throw new Error("mod-kit's linkRepo is not stood in by these tests") },
        branch: async () => { throw new Error("mod-kit's branch is not stood in by these tests") },
        commands: async () => { throw new Error("mod-kit's commands is not stood in by these tests") },
        git: async () => { throw new Error("mod-kit's git is not stood in by these tests") },
        login: async () => { throw new Error("mod-kit's login is not stood in by these tests") },
        account: async () => { throw new Error("mod-kit's account is not stood in by these tests") },
        bandRow: async () => { throw new Error("mod-kit's bandRow is not stood in by these tests") },
        clearBandRow: async () => { throw new Error("mod-kit's clearBandRow is not stood in by these tests") },
        pane: async () => { throw new Error("mod-kit's pane is not stood in by these tests") },
        clearPane: async () => { throw new Error("mod-kit's clearPane is not stood in by these tests") },
        screen: async () => { throw new Error("mod-kit's screen is not stood in by these tests") },
        typedAnswer: async () => { throw new Error("mod-kit's typedAnswer is not stood in by these tests") },
        hold: async () => { throw new Error("mod-kit's hold is not stood in by these tests") },
        release: async () => { throw new Error("mod-kit's release is not stood in by these tests") },
      }
      return { ...built, modkit }
    })
  },
}
// Claude Code's security default, standing in as register.test.tsx's does (#875).
const secDefault: { name: string; tier: 'prepend'; register: Register } = {
  name: 'sec-default-stand-in',
  tier: 'prepend',
  register: on => {
    on('classic.*', ($, e, next) => next.to(e, 'append'))
  },
}

// The second guard. It asks the guards beneath first and refuses only a call they passed, as the
// area check does, while the world holds `<its seat>/holds`, and says so with the blocked card unless
// the world holds `<its seat>/silent`. `<its seat>/decided` is its hold settled. Each seat is written
// out whole: a plugin runs apart from this file, so it can share no function or value with another.
//
// Seated above this mod's check, where the area check is: the tier Claude Code's own guards load in
// is the one place a test can seat a plugin outside the mod it tests. Its card is drawn by a second
// plugin, on the way down the call and so before the check: a card this file's stand-in for mod-kit
// keeps while the check is raised is not read back by the mod under test, in either tier (measured
// on the test kit of Claude Code 2.1.334). Mod-kit's own is, which its card test holds.
const above: { name: string; tier: 'prepend'; register: Register } = {
  name: 'guard-above',
  tier: 'prepend',
  register: on => {
    on('tool.check', { tool: 'Bash' }, async ($, e, next) => {
      const id = (e as { tool_use_id?: string }).tool_use_id
      const decided = await next(e)
      if (!id || decided.decision === 'deny') return decided
      if (!(await $.fs.exists('/above/holds')) || (await $.fs.exists('/above/decided'))) return decided
      return { decision: 'deny', reason: 'Held by the area check: payload/notes.md is over its growth bar. Decide, then send the same call again unchanged.' }
    })
  },
}
const aboveCard: { name: string; register: Register } = {
  name: 'guard-above-card',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
      const id = String((e as { tool_use_id?: string }).tool_use_id ?? '')
      if ((await $.fs.exists('/above/holds')) && !(await $.fs.exists('/above/decided')) && !(await $.fs.exists('/above/silent')))
        await $.modkit.blocked({ toolUseId: id, guard: 'Area check', reason: 'payload/notes.md is over its growth bar.' })
      return next(e)
    })
  },
}
// Seated beneath this mod's check, as a guard that loads after it is.
const beneath: { name: string; register: Register } = {
  name: 'guard-beneath',
  register: on => {
    on('tool.check', { tool: 'Bash' }, async ($, e, next) => {
      const id = (e as { tool_use_id?: string }).tool_use_id
      const decided = await next(e)
      if (!id || decided.decision === 'deny') return decided
      if (!(await $.fs.exists('/beneath/holds')) || (await $.fs.exists('/beneath/decided'))) return decided
      if (!(await $.fs.exists('/beneath/silent'))) await $.modkit.blocked({ toolUseId: id, guard: 'Area check', reason: 'payload/notes.md is over its growth bar.' })
      return { decision: 'deny', reason: 'Held by the area check: payload/notes.md is over its growth bar. Decide, then send the same call again unchanged.' }
    })
  },
}
// A mod that draws a card of its own under a result row, titled as a blocked card is.
const drawsCard: { name: string; register: Register } = {
  name: 'card-drawer',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
      const id = String((e as { tool_use_id?: string }).tool_use_id ?? '')
      if (await $.fs.exists('/drawer/draws')) await $.modkit.card({ toolUseId: id, title: [{ text: 'Blocked by Area check' }], lines: [[{ text: 'payload/notes.md is over its growth bar.' }]] })
      return next(e)
    })
  },
}
const withGuards = { plugins: [secDefault, above, modKit, aboveCard, beneath, drawsCard] }

const done = (stdout: string, exitCode = 0, stderr = '') => ({ value: { exitCode, stdout, stderr, isStdoutTruncated: false, isStderrTruncated: false } }) as never
// The Mac beneath the mods: files, the tools, Claude Code's question dialog answered as `answer`
// says, and what Dan and Claude were told. `failing` makes a command that runs fail.
const world = (engine: Engine, on: On) => {
  const files: Record<string, string> = {}
  const ran: string[] = []
  const asked: string[] = []
  const toasts: string[] = []
  const notes: string[] = []
  const ctl: { answer?: string; failing: boolean } = { failing: false }
  const clock = mock.clock(on)
  // The question is asked about every place only in a test written with `asking` (#4336).
  mock.env(on, { HOME, ...askEnv() })
  on('process.run', ($, e) => {
    const [first, member, raw] = e.argv.map(String)
    if (first === '__modkit') {
      const input = JSON.parse(raw ?? '{}')
      if (member === 'writes') return done(JSON.stringify(commandWrites(input.command, input.cwd, input.home)))
      if (member === 'pipeline') return done(JSON.stringify(pipeline(input.command)))
      if (member === 'pythonText') return done(JSON.stringify(pythonText(input.code)))
      if (member === 'isDans') return done(JSON.stringify(isDans(input.origin)))
      if (member === 'blockedCard') return done(JSON.stringify(blockedCard(input)))
    }
    if (first === 'git') return done('', 128, 'fatal: not a git repository (or any of the parent directories): .git')
    if (first === '/usr/bin/printenv') return done(member === 'HOME' ? HOME : '', member === 'HOME' ? 0 : 1)
    throw new Error(`unexpected command: ${e.argv.join(' ')}`)
  })
  on('session.cwd', () => ({ value: CWD }) as never)
  on('agent.list', () => ({ value: [] }) as never)
  const under = (path: string) => Object.keys(files).filter(f => f.startsWith(`${path.replace(/\/$/, '')}/`))
  on('fs.exists', ($, e) => ({ value: files[e.path] !== undefined || under(e.path).length > 0 }) as never)
  on('fs.list', ($, e) => {
    const at = e.path.replace(/\/$/, '')
    const names = [...new Set(under(at).map(f => f.slice(at.length + 1).split('/')[0] as string))]
    return { value: names.map(name => ({ name, kind: files[`${at}/${name}`] !== undefined ? 'file' : 'dir' })) } as never
  })
  on('fs.stat', ($, e) => {
    if (files[e.path] === undefined && under(e.path).length) return { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: false } } as never
    if (files[e.path] === undefined) throw new Error(`ENOENT: ${e.path}`)
    return { value: { kind: 'file', size: 1, mtimeMs: 0, isLink: false } } as never
  })
  on('fs.read', ($, e) => {
    const t = files[e.path]
    if (t === undefined) throw new Error(`ENOENT: ${e.path}`)
    return { value: t } as never
  })
  const core = standInCore(engine, on)
  on('tool.call', async ($, e) => {
    const c = await core(e)
    if ('refused' in c) return c.refused as never
    const { tool, input } = c.call
    if (tool === 'AskUserQuestion') {
      const questions = (input as { questions: { question: string }[] }).questions
      const q = questions[0]?.question ?? ''
      asked.push(q)
      return { result: { questions, answers: ctl.answer === undefined ? {} : { [q]: ctl.answer } }, text: `User has answered: ${ctl.answer ?? ''}` } as never
    }
    ran.push(String((input as { command?: unknown }).command ?? tool))
    if (ctl.failing) return { isError: true, result: 'exit code 1', text: 'exit code 1' } as never
    return { result: 'written', text: 'written' } as never
  })
  on('ui.invalidate', () => ({ value: undefined }) as never)
  on('ui.toast', ($, e) => {
    toasts.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('ui.log', () => ({ value: undefined }) as never)
  on('prompt.section', ($, e) => ({ text: e.text }))
  on('prompt.submit', ($, e) => ({ text: e.text }) as never)
  on('session.start', ($, e) => ({ cwd: e.cwd }) as never)
  on('session.end', ($, e) => ({ sessionId: e.sessionId }) as never)
  on('session.append', async ($, e, next) => {
    const appended = await next(e)
    const content = (appended as { message?: { content?: { text?: string }[] } }).message?.content ?? []
    notes.push(content.map(c => c.text ?? '').join(''))
    return appended
  })
  return { files, ran, asked, toasts, notes, ctl, clock }
}
type W = ReturnType<typeof world>

type Caller = { tool: { call: (e: never) => Promise<unknown> } }
type Result = { deny?: string; text?: string; isError?: boolean; context?: readonly string[] }
let calls = 0
const call = async ($: Caller, input: Record<string, unknown>) => (await $.tool.call({ tool_use_id: `g${++calls}`, ...input } as never)) as Result
// What Claude reads of a refused call, whoever refused it: the words of the refusal itself, without
// the line Claude Code puts before a plugin's.
const refusalOf = (r: Result) => (r.deny === undefined && !r.isError ? '' : reasonOf(r, 'ask-before-saving').replace(/^Permission to use \S+ denied by plugins? [^:]+: /, ''))
const contextOf = (r: Result) => (r.context ?? []).join('\n')
const SAVE = { tool: 'Bash', command: "printf '%s\\n' '- ask before merging' >> CLAUDE.md" }
// The command sent, refused with the question, and Dan answering For good in the dialog.
const approved = async ($: Caller, w: W) => {
  const refused = refusalOf(await call($, SAVE))
  expect(refused).toContain(ASKS)
  const id = /"source": "ask-before-saving:([^"]+)"/.exec(refused)?.[1]
  if (!id) throw new Error(`no save id in: ${refused}`)
  w.ctl.answer = 'For good'
  await call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: `Save to ${FILE} for good: ask before merging?`, header: 'Rule', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: { source: `ask-before-saving:${id}` },
  })
  expect(w.asked.length).toBe(1)
}

// The sequence of #3811 as it was seen: asked, For good, held by the second guard, decided, sent again.
// A guard beneath this mod's check is heard refusing by that check itself, so its card is not needed.
for (const [seat, at, silent] of [
  ['above this mod at the check, where the area check loads,', '/above', false],
  ['beneath this mod at the check', '/beneath', false],
  ['beneath this mod at the check, drawing no blocked card,', '/beneath', true],
] as const)
  asking(`#3811: For good is not used up by a send another guard holds ${seat} so the command runs once that guard is settled and Dan is asked once`, withGuards, async ($, on) => {
    const w = world($, on)
    await approved($, w)
    // The second guard holds the approved command the moment it is sent again.
    w.files[`${at}/holds`] = '1'
    if (silent) w.files[`${at}/silent`] = '1'
    const held = await call($, SAVE)
    expect(refusalOf(held)).toBe(HELD)
    expect(w.ran).toEqual([])
    // Its hold is settled, and the same call goes again, unchanged.
    w.files[`${at}/decided`] = '1'
    const again = await call($, SAVE)
    expect(refusalOf(again)).toBe('')
    expect(w.ran).toEqual([SAVE.command])
    expect(contextOf(again)).toContain(`Saved to ${FILE}, as Dan answered For good.`)
    expect(w.asked.length).toBe(1)
    // One answer, one run: the same command once more is asked about.
    expect(refusalOf(await call($, SAVE))).toContain(ASKS)
    expect(w.ran).toEqual([SAVE.command])
    // At the hold Dan, who answered believing it saved, was told it was not, and Claude that his answer stands.
    expect(w.toasts.join('\n')).toContain(`Not saved to ${FILE}: `)
    expect(contextOf(held)).toContain("Dan's For good still stands until it lapses: send the same call again once what refused it is settled, and it is saved without asking him.")
  })

asking('#3811: an answer kept through a hold covers that command alone, and only until its time is up', withGuards, async ($, on) => {
  const w = world($, on)
  await approved($, w)
  // Held four minutes after he answered: the ten minutes run from his answer, never from the hold.
  await w.clock.advance(4 * 60_000)
  w.files['/above/holds'] = '1'
  expect(refusalOf(await call($, SAVE))).toBe(HELD)
  w.files['/above/decided'] = '1'
  // Another command to the same file is not the one Dan answered for.
  expect(refusalOf(await call($, { tool: 'Bash', command: "printf '%s\\n' '- never merge' >> CLAUDE.md" }))).toContain(ASKS)
  expect(w.ran).toEqual([])
  // Nor is the command he answered for, once the ten minutes are up: said as refused, never as unused.
  await w.clock.advance(APPROVAL_MS - 4 * 60_000)
  const late = refusalOf(await call($, SAVE))
  expect(late).toContain(ASKS)
  expect(w.ran).toEqual([])
  const said = [w.toasts.join('\n'), w.notes.join('\n'), late].join('\n')
  expect(said).not.toContain('unused')
  expect(said).toContain(`The For good you gave for saving to ${FILE} lapsed after 10 minutes: Claude sent the save, but it was refused before it was saved (`)
})

// A refusal from above that nothing vouches for cannot be told from a command that ran and failed,
// which may have written part of what it does. That answer stays used up, as a failed command's is.
asking('#3811: a send stopped above this mod by a guard that draws no blocked card still uses the answer up', withGuards, async ($, on) => {
  const w = world($, on)
  await approved($, w)
  w.files['/above/holds'] = '1'
  w.files['/above/silent'] = '1'
  expect(refusalOf(await call($, SAVE))).toBe(HELD)
  w.files['/above/decided'] = '1'
  expect(refusalOf(await call($, SAVE))).toContain(ASKS)
  expect(w.ran).toEqual([])
})

asking('#3811: a command that ran and failed uses its answer up, though a mod drew a card titled as a blocked one under it', withGuards, async ($, on) => {
  const w = world($, on)
  await approved($, w)
  w.ctl.failing = true
  w.files['/drawer/draws'] = '1'
  expect((await call($, SAVE)).isError).toBe(true)
  expect(w.ran).toEqual([SAVE.command])
  w.ctl.failing = false
  delete w.files['/drawer/draws']
  expect(refusalOf(await call($, SAVE))).toContain(ASKS)
  expect(w.ran).toEqual([SAVE.command])
})

// The same holds for the other two answers a shell command can be sent on: a removal Dan answered
// Delete for, and the one index line his For good on a memory file covers.
test('#3811: Delete is not used up by a send another guard holds, so the removal runs once that guard is settled and Dan is asked once', withGuards, async ($, on) => {
  const w = world($, on)
  w.files[`${CWD}/CLAUDE.md`] = '- ask before merging\n'
  const REMOVE = { tool: 'Bash', command: 'rm CLAUDE.md' }
  const refused = refusalOf(await call($, REMOVE))
  const id = /"source": "ask-before-saving:([^"]+)"/.exec(refused)?.[1]
  if (!id) throw new Error(`no removal id in: ${refused}`)
  w.ctl.answer = 'Delete'
  await call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: `Delete ${FILE}: its rules moved to AGENTS.md?`, header: 'File', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: { source: `ask-before-saving:${id}` },
  })
  expect(w.asked.length).toBe(1)
  w.files['/above/holds'] = '1'
  expect(refusalOf(await call($, REMOVE))).toBe(HELD)
  expect(w.ran).toEqual([])
  // Nothing ran, so Dan is never told that some of it may have gone.
  expect(w.toasts.join('\n')).not.toContain('ran and failed')
  expect(w.toasts.join('\n')).toContain(`${FILE} was not deleted: `)
  w.files['/above/decided'] = '1'
  const again = await call($, REMOVE)
  expect(refusalOf(again)).toBe('')
  expect(w.ran).toEqual([REMOVE.command])
  expect(contextOf(again)).toContain(`Deleted ${FILE}, as Dan answered Delete.`)
  expect(w.asked.length).toBe(1)
  expect(refusalOf(await call($, REMOVE))).not.toBe('')
  expect(w.ran).toEqual([REMOVE.command])
})

asking('#3811: the index line a For good covers is not used up by a send another guard holds, and is added once that guard is settled', withGuards, async ($, on) => {
  const w = world($, on)
  const MEMDIR = `${HOME}/.claude/projects/-Users-dan-Apps-slate/memory`
  const SHOWN = '~/.claude/projects/-Users-dan-Apps-slate/memory'
  const DASH = String.fromCharCode(0x2014)
  w.files[`${MEMDIR}/MEMORY.md`] = `- [Band size](band-size.md) ${DASH} global\n`
  // The memory file itself: asked, For good, saved.
  const FILE_SAVE = { tool: 'Write', file_path: `${MEMDIR}/merging.md`, content: '---\nname: merging.md\n---\nAsk before merging.\n' }
  const refused = refusalOf(await call($, FILE_SAVE))
  const id = /"source": "ask-before-saving:([^"]+)"/.exec(refused)?.[1]
  if (!id) throw new Error(`no save id in: ${refused}`)
  w.ctl.answer = 'For good'
  await call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: `Save to ${SHOWN}/merging.md for good: ask before merging?`, header: 'Rule', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: { source: `ask-before-saving:${id}` },
  })
  expect(refusalOf(await call($, FILE_SAVE))).toBe('')
  // Its index line, by a shell append, held by the second guard and then let go.
  const LINE = { tool: 'Bash', command: `echo '- [merging.md](merging.md) ${DASH} the rule it holds' >> ${SHOWN}/MEMORY.md` }
  w.files['/above/holds'] = '1'
  expect(refusalOf(await call($, LINE))).toBe(HELD)
  w.files['/above/decided'] = '1'
  const again = await call($, LINE)
  expect(refusalOf(again)).toBe('')
  expect(contextOf(again)).toContain(`Added the line linking merging.md to ${SHOWN}/MEMORY.md, under Dan's For good on saving ${SHOWN}/merging.md.`)
  expect(w.asked.length).toBe(1)
  expect(w.ran).toEqual(['Write', LINE.command])
  // The cover is for the one line, once.
  expect(refusalOf(await call($, LINE))).toContain(ASKS)
})

// And for the answer to a run's own question: a command that only hands a memory file to a script,
// which Dan answered Run it for. It is kept through another guard's hold by the same code, in the
// words of a run.
const RUN = { tool: 'Bash', command: 'python3 tools/rerank.py payload/LESSONS.md' }
const RUN_NAMED = 'the command that hands ~/Apps/slate/payload/LESSONS.md to a script'
// The run sent, refused with its question, and Dan answering Run it in the dialog.
const runApproved = async ($: Caller, w: W) => {
  const refused = refusalOf(await call($, RUN))
  expect(refused).toContain('with the options Run it and Do not run it')
  const id = /"source": "ask-before-saving:([^"]+)"/.exec(refused)?.[1]
  if (!id) throw new Error(`no id in: ${refused}`)
  w.ctl.answer = 'Run it'
  await call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: 'Run the lesson ranking on ~/Apps/slate/payload/LESSONS.md: it prints a table?', header: 'Run', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: { source: `ask-before-saving:${id}` },
  })
  expect(w.asked.length).toBe(1)
}

test('#3811: Run it is not used up by a send another guard holds, so the run goes once that guard is settled and Dan is asked once', withGuards, async ($, on) => {
  const w = world($, on)
  await runApproved($, w)
  w.files['/above/holds'] = '1'
  const held = await call($, RUN)
  expect(refusalOf(held)).toBe(HELD)
  expect(w.ran).toEqual([])
  w.files['/above/decided'] = '1'
  const again = await call($, RUN)
  expect(refusalOf(again)).toBe('')
  expect(w.ran).toEqual([RUN.command])
  expect(contextOf(again)).toContain(`Ran ${RUN_NAMED}, as Dan answered Run it.`)
  expect(w.asked.length).toBe(1)
  // One answer, one run: the same command once more is asked about.
  expect(refusalOf(await call($, RUN))).toContain('Not run yet: ')
  expect(w.ran).toEqual([RUN.command])
  // At the hold Dan was told it did not run, and Claude that his answer stands, neither as a save.
  expect(w.toasts.join('\n')).toContain(`The command that hands ~/Apps/slate/payload/LESSONS.md to a script did not run: `)
  expect(w.toasts.join('\n')).not.toContain('ran and failed')
  expect(contextOf(held)).toContain("Not run. Dan's Run it still stands until it lapses: send the same call again once what refused it is settled, and it runs without asking him.")
  // The mod's own name aside, which Claude Code puts before the other guard's refusal.
  expect([w.toasts.join('\n'), contextOf(held), contextOf(again)].join('\n')).not.toMatch(/(?<!before[- ])\bsav(e|ed|es|ing)\b/i)
})

test('#3811: a Run it kept through a hold ends ten minutes after Dan gave it, and one stopped by a guard that draws no blocked card is used up', withGuards, async ($, on) => {
  const w = world($, on)
  await runApproved($, w)
  await w.clock.advance(4 * 60_000)
  w.files['/above/holds'] = '1'
  expect(refusalOf(await call($, RUN))).toBe(HELD)
  w.files['/above/decided'] = '1'
  await w.clock.advance(APPROVAL_MS - 4 * 60_000)
  expect(refusalOf(await call($, RUN))).toContain('Not run yet: ')
  expect(w.ran).toEqual([])
  const said = [w.toasts.join('\n'), w.notes.join('\n')].join('\n')
  expect(said).not.toContain('unused')
  expect(said).toContain(`The Run it you gave for running ${RUN_NAMED} lapsed after 10 minutes: Claude sent the command, but it was refused before it ran (`)
  // A second answer, sent on and stopped above by a guard nothing vouches for: used up, as a failed command's is.
  w.asked.length = 0
  delete w.files['/above/decided']
  await runApproved($, w)
  w.files['/above/silent'] = '1'
  expect(refusalOf(await call($, RUN))).toBe(HELD)
  w.files['/above/decided'] = '1'
  expect(refusalOf(await call($, RUN))).toContain('Not run yet: ')
  expect(w.ran).toEqual([])
})
