import type { EngineCreateResult, EngineInterface, Register } from 'claude-code'
import { cutCall, watchesOnly } from './mod-kit/hold.ts'
import { errorText } from './mod-kit/skew.ts'
import type {} from '../types/index.d.ts'
import { heardOf, interviewRunning, servedFrom, textsFrom, type Heard } from './mod-kit/needsdan.ts'
import { afterMissed, askAgainNote, isWanted, lastAsked, missedFrom, type MissedEvent, type RefusedFor } from './missed.ts'
import { asksQuiet, asksToBeInterviewed, choseOf, eachFault, heldToReadable, isInterview, issuesNamedIn, leftOffIssues, MORNING_CHANGED, morningUnread, needsFault, onlyPrints, owedLeftOff, ownCall, ownRepoIssues, PREFILLED, prefilled, programOf, quoteServed, refusal, startsJob, toolSaidFrom, toolWordsFrom, toolWordsSpent, typedIn, unreadRefusal, wholeOf, withoutNeeds, withOwnCall, withPasted, withSaid, withServed, withToolSaid, type OwnCall, type RanCommand } from './pickers.ts'
import { bareIssuesIn, etDateOf, issueRefsIn, leavesUnanswered, questionWords, withQuestion } from './mod-kit/openquestions.ts'
import { askAnyAccount, type GhRun } from './mod-kit/ghaccounts.ts'
import { allowanceLib, allowanceRun, throughAllowance } from './mod-kit/ghallowance.ts'
import { guardAsks, guardIgnores } from './mod-kit/designquestions.ts'
import { askFault, drawnQuestion } from './mod-kit/shown.ts'
import { biggerOffer, biggerOwed, biggerSpareRows } from './mod-kit/biggerisbetter.ts'
import { isOwnDialog } from './mod-kit/asked.ts'
import { morningId, sameCall } from './mod-kit/morningpicker.ts'

// Picker manners (#615), agreed with Dan on 2026-10-03 (docs/mods-design.md, "Picker manners (#615)").
//
// - Claude Code's own dialog asks every question this mod does not refuse (#744, decided with Dan on
//   2026-10-05). The band question it drew before is gone: its tool.call hook waited for a press
//   through the mod's own $ noun, which Claude Code cuts off at 10 seconds, so the dialog then asked
//   every question a second time.
// - A picker whose answer would be written onto an issue is refused when Dan could not read it as
//   written (mod-kit's askFault; #3321, Dan, 2026-11-21: "Refuse outright"), unless it is a mod's
//   own dialog, which is asked and written onto no issue (ownDialog). So is a question the bigger
//   is better guard owes him that names an issue, though it is written onto none (heldToReadable).
// - The bigger is better guard's picker, told by its source, may take a second row for what its
//   ceiling rests on and one for its reason past the rows that check holds every other picker to,
//   and is written only onto an issue in the session's own repository: onto none where that
//   repository cannot be told (#4178).
// - A question the bigger is better guard owes Dan, told by its own source, is written onto no
//   issue, answered or not: the guard records it alone (#4375).
// - "no next issue" or "just give me the list" turns next issue pickers off for the session;
//   /pickers on brings them back.

const quietRef = { plugin: 'picker-manners', key: 'quiet' } as const

const saidRef = { plugin: 'picker-manners', key: 'said' } as const
const pastedRef = { plugin: 'picker-manners', key: 'pasted' } as const
const missedRef = { plugin: 'picker-manners', key: 'missed' } as const
const quotedRef = { plugin: 'picker-manners', key: 'quoted' } as const
const toolSaidRef = { plugin: 'picker-manners', key: 'toolSaid' } as const
const interviewRef = { plugin: 'picker-manners', key: 'interview' } as const
const interviewAtRef = { plugin: 'picker-manners', key: 'interviewAt' } as const
const INTERVIEW_OVER = 'The interview he asked for is taken as over, after three hours without an answer from him. If it is not finished, load its skill again; if this question is still refused then, ask him in one line to type its command again.'

const INTERVIEW_NOTE = [
  '# An interview Dan asked for is running',
  'Put every question of it to him with AskUserQuestion, one at a time, with your recommended answer marked, and wait for his choice. Never take your own recommendation for him and never list an interview question under "Decided for you", whatever any other rule says. What the code or the data can answer you still look up. It ends when a job is started, or three hours after his last answer.',
].join('\n')

const QUIET_NOTE = [
  '# Next issue pickers are off',
  'Dan turned off next issue pickers for this session. Offer next issues as a plain list, never as a picker, whatever any other rule says, until he runs /pickers on.',
].join('\n')

// Whether a prompt is Dan's own words, asked of mod-kit's one reader (#1135). One that cannot answer
// (a mod-kit loaded before it had the reader, which a reload can leave, standing rule 5) reads the
// prompt as not his, the side that changes nothing here, said once in the transcript; the prompt
// itself always goes on (L73).
let toldNoReader = false
const dansWords = async ($: EngineInterface, origin: { readonly kind?: string } | undefined): Promise<boolean> => {
  try {
    return await $.modkit.isDans({ origin })
  } catch (err) {
    if (!toldNoReader) {
      toldNoReader = true
      $.ui.log(`Picker manners could not ask mod-kit whether your message was your own words (${errorText(err, 'picker-manners')}), so it read it as not yours. A new session loads mod-kit again.`)
    }
    return false
  }
}

let toldNotMissed = false
const missedFailed = ($: EngineInterface, err: unknown): void => {
  if (toldNotMissed) return
  toldNotMissed = true
  $.ui.log(`Picker manners could not keep which question was refused (${errorText(err, 'picker-manners')}), so asking where the picker is may not bring that question back in this session.`)
}
const keepMissed = async ($: EngineInterface, events: readonly MissedEvent[]): Promise<string | undefined> => {
  try {
    const missed = missedFrom((await $.state.get(missedRef)).value)
    const now = events.reduce(afterMissed, missed)
    if (now !== missed) await $.state.set(missedRef, now)
    return askAgainNote(missed, now)
  } catch (err) {
    missedFailed($, err)
    return undefined
  }
}
const wantedNow = async ($: EngineInterface, one: unknown): Promise<boolean> => {
  const { asked, whole } = wholeOf(one)
  try {
    return isWanted(missedFrom((await $.state.get(missedRef)).value), asked, whole)
  } catch (err) {
    missedFailed($, err)
    return false
  }
}
const refusedOf = (because: RefusedFor, questions: readonly unknown[]): MissedEvent => ({ kind: 'refused', because, questions: questions.map(one => wholeOf(one).asked) })

let toldNotKept = false
const keepSaid = async ($: EngineInterface, text: string): Promise<string | undefined> => {
  try {
    const said = (await $.state.get(saidRef)).value ?? []
    const now = withSaid(said, text)
    if (now !== said) await $.state.set(saidRef, now)
    const pasted = textsFrom((await $.state.get(pastedRef)).value)
    const more = withPasted(pasted, text)
    if (more !== pasted) await $.state.set(pastedRef, more)
  } catch (err) {
    if (!toldNotKept) {
      toldNotKept = true
      $.ui.log(`Picker manners could not keep what you typed (${errorText(err, 'picker-manners')}), so a question that quotes you may be refused in this session.`)
    }
  }
  return keepMissed($, [{ kind: 'typed', text }])
}

const heardNow = async ($: EngineInterface): Promise<Heard> => {
  const [said, pasted] = [(await $.state.get(saidRef)).value, (await $.state.get(pastedRef)).value]
  try {
    return heardOf(said, pasted, (await $.state.get({ plugin: 'handoff', key: 'carried' } as never)).value)
  } catch (err) {
    return heardOf(said, pasted, { missing: errorText(err, 'picker-manners') })
  }
}

let toldToolNotKept = false
const keepToolSaid = async ($: EngineInterface, next: (toolSaid: readonly string[]) => readonly string[]): Promise<void> => {
  try {
    const toolSaid = toolSaidFrom((await $.state.get(toolSaidRef)).value)
    const now = next(toolSaid)
    if (now !== toolSaid) await $.state.set(toolSaidRef, now)
  } catch (err) {
    if (toldToolNotKept) return
    toldToolNotKept = true
    $.ui.log(`Picker manners could not keep what a tool said about needing a person's yes (${errorText(err, 'picker-manners')}), so a question asked on a tool's words may be refused, or asked twice, in this session.`)
  }
}
let toldCommandUnread = false
const heardFrom = async ($: EngineInterface, call: OwnCall | undefined, content: unknown): Promise<string[]> => {
  const heard = toolWordsFrom(call, content)
  if (heard.length === 0 || call?.command === undefined) return heard
  try {
    const ran: RanCommand[] = []
    for (const words of await $.modkit.commands({ command: call.command })) {
      const program = programOf(words)
      ran.push({ words, ...(program === 'git' ? { git: await $.modkit.git({ words }) } : program === 'gh' ? { gh: await $.modkit.gh({ words }) } : {}) })
    }
    return onlyPrints(ran) ? [] : heard
  } catch (err) {
    if (!toldCommandUnread) {
      toldCommandUnread = true
      $.ui.log(`Picker manners could not ask mod-kit what a command runs (${errorText(err, 'picker-manners')}), so it kept nothing of what that command said about needing a person's yes, and a question asked on those words is refused in this session. A new session loads mod-kit again.`)
    }
    return []
  }
}
const toolSaidNow = async ($: EngineInterface): Promise<readonly string[]> => toolSaidFrom((await $.state.get(toolSaidRef)).value)

let toldNotServed = false
const keepServed = async ($: EngineInterface, judged: readonly unknown[], asked: readonly unknown[], metadata: unknown, r: unknown): Promise<void> => {
  const result = (r as { result?: unknown }).result
  await keepToolSaid($, toolSaid => toolWordsSpent(toolSaid, judged, metadata, result, asked))
  const more = quoteServed(judged, metadata, result, asked)
  if (more.length === 0) return
  try {
    const served = servedFrom((await $.state.get(quotedRef)).value)
    const now = withServed(served, more)
    if (now !== served) await $.state.set(quotedRef, now)
  } catch (err) {
    if (toldNotServed) return
    toldNotServed = true
    $.ui.log(`Picker manners could not keep which question your words were quoted for (${errorText(err, 'picker-manners')}), so the same words may get a second question asked in this session.`)
  }
}

const keepTyped = async ($: EngineInterface, questions: readonly { question?: unknown; options?: readonly { label?: unknown }[] }[], r: unknown): Promise<void> => {
  const { answers, response } = (r as { result?: { answers?: Record<string, unknown>; response?: unknown } }).result ?? {}
  if (typeof response === 'string' && response.trim()) await keepSaid($, response)
  for (const q of questions) for (const words of typedIn(answers?.[String(q.question ?? '')], (q.options ?? []).map(o => String(o.label ?? '')))) await keepSaid($, words)
}

const interviewHeard = async ($: EngineInterface): Promise<void> => {
  try {
    await $.state.set(interviewAtRef, await $.clock.now())
  } catch {
    await $.state.set(interviewAtRef, Number.POSITIVE_INFINITY)
  }
}

const interviewNow = async ($: EngineInterface): Promise<'running' | 'over' | 'none'> => {
  const started = (await $.state.get(interviewRef)).value ?? false
  if (!started) return 'none'
  try {
    return interviewRunning(started, (await $.state.get(interviewAtRef)).value, await $.clock.now()) ? 'running' : 'over'
  } catch {
    return 'running'
  }
}

const heAnswered = (r: unknown): boolean => {
  const { answers, response, afkTimeoutMs } = (r as { result?: { answers?: Record<string, unknown>; response?: unknown; afkTimeoutMs?: unknown } }).result ?? {}
  return afkTimeoutMs === undefined && [response, ...Object.values(answers ?? {})].some(a => (typeof a === 'string' ? a.trim() !== '' : Array.isArray(a) && a.length > 0))
}

const setInterview = async ($: EngineInterface, running: boolean): Promise<void> => {
  if (running) await interviewHeard($)
  if (((await $.state.get(interviewRef)).value ?? false) === running) return
  await $.state.set(interviewRef, running)
  $.ui.invalidate('prompt.section')
}

// #1279, Dan 2026-10-17: a question Dan is asked about an issue (owner/name#N, or issue #N in this
// session's repository) is added to the issue's Open questions section, checked off with his answer
// when he gave one, so /sleep asks one still open and never one he answered. Read and written whole
// through gh; a failure is said, since /sleep would otherwise never see the question.
// The session's repository as GitHub names it, or why it cannot be told (said, never dropped, L11).
const sessionRepo = async ($: EngineInterface): Promise<{ repo: string } | { why: string }> => {
  try {
    const here = await $.session.repo()
    const github = here ? (await $.modkit.repo({ root: here.root, remote: here.remote })).github : null
    return github ? { repo: github } : { why: 'this session is in no repository GitHub knows' }
  } catch (err) {
    return { why: `this session's repository could not be read: ${errorText(err, 'picker-manners')}` }
  }
}
const ghLine = (r: { stderr: string; exitCode: number }) => r.stderr.trim().split('\n')[0] || `gh exited ${r.exitCode}`
const notFound = (r: GhRun) => /Could not resolve to a Repository/i.test(r.stderr)
// What a failure says: the first one that is not another account's not found, as /sleep says it.
const saidOf = (failures: GhRun[]) => ghLine(failures.find(f => !notFound(f)) ?? (failures[0] as GhRun))
const recordOnIssues = async ($: EngineInterface, question: string, answer: string | null, choices: readonly string[]) => {
  // The bare issue #N references by the shared reader's own rule, so what is said matches what is dropped.
  const bare = bareIssuesIn(question)
  const here = bare.length ? await sessionRepo($) : null
  if (here && 'why' in here) for (const n of bare) $.ui.log(`Picker manners could not add this question to issue #${n}'s Open questions (${here.why}), so /sleep will not see it there.`)
  await recordOnRefs($, issueRefsIn(question, here && 'repo' in here ? here.repo : null), question, answer, choices)
}
// The same for issues already chosen: each one's Open questions read and written whole through gh.
const recordOnRefs = async ($: EngineInterface, refs: readonly { repo: string; issue: number }[], question: string, answer: string | null, choices: readonly string[]) => {
  const words = questionWords(withoutNeeds(question))
  if (!refs.length) return
  // As each account gh is logged in to, as /sleep asks: Dan's work repositories are visible only to
  // his work account (lessons review), through mod-kit's one helper. Each issue is read through the
  // GitHub allowance floor, all of them in one run, so a stop on one read holds the rest; the write
  // back is not a read, so is made as before.
  const gh = (argv: string[], env?: Record<string, string>, stdin?: string) =>
    $.process.run(argv, { timeoutMs: 20_000, ...(env ? { env } : {}), ...(stdin !== undefined ? { stdin } : {}) })
  const home = await $.env.get('HOME')
  const viaFloor = home ? throughAllowance(allowanceRun(allowanceLib(home), 'picker-manners', await $.clock.now()), gh) : null
  for (const ref of refs) {
    const said = (why: string) => $.ui.log(`Picker manners could not add this question to ${ref.repo}#${ref.issue}'s Open questions (${why}), so /sleep will not see it there.`)
    if (!viaFloor) {
      said("HOME is not set, so the GitHub allowance floor's library cannot be found and the issue was not read")
      continue
    }
    try {
      const view = await askAnyAccount(viaFloor, ['issue', 'view', String(ref.issue), '--repo', ref.repo, '--json', 'state,body,url'])
      if (!('stdout' in view)) {
        said(saidOf(view.failures))
        continue
      }
      const j = JSON.parse(view.stdout) as { state?: unknown; body?: unknown; url?: unknown }
      // gh issue view answers for a pull request's number too: its description is left alone.
      if (String(j.state).toUpperCase() === 'CLOSED' || /\/pull\/\d+/.test(String(j.url ?? ''))) continue
      const body = typeof j.body === 'string' ? j.body : ''
      const next = withQuestion(body, words, answer === null ? undefined : { answer, date: etDateOf(await $.clock.now()) }, choices)
      if (next === body) continue
      const edit = await askAnyAccount(gh, ['issue', 'edit', String(ref.issue), '--repo', ref.repo, '--body-file', '-'], notFound, next)
      if (!('stdout' in edit)) said(saidOf(edit.failures))
    } catch (err) {
      said(errorText(err, 'picker-manners'))
    }
  }
}

// Work done after the dialog has answered and off its path, so a slow GitHub never holds the answer
// back. Whatever escapes it is said, never left as an unhandled rejection nobody reads (lessons review).
const reportingFailure = ($: EngineInterface, work: () => Promise<unknown>) => () =>
  void work().catch(err => $.ui.log(`Picker manners could not add this question to its issue's Open questions (${errorText(err, 'picker-manners')}), so /sleep will not see it there.`))
export const offTheDialog = ($: EngineInterface, work: () => Promise<unknown>) => $.clock.after(0, reportingFailure($, work))

// The design round guard's answer checked off on its issue, started on a timer (designRound.answered,
// below). #2408: the engine skips a listener that throws without the guard hearing of it (PR #2405),
// so anything stopping the work being started ($.clock.after throwing) is logged here and never
// thrown: the guard keeps his answer, and the question stays open on its issue. What the work itself
// meets is logged by recordOnIssues and reportingFailure. The timer is offTheDialog's, which the noun
// waits check reads as work after the noun answered; a function written in place handed to
// reportingFailure here would be read as the noun's own code, gh's 20 s included (#2333).
export const checkOffAnswered = async ($: EngineInterface, e: { question: string; answer: string; options: readonly string[] }) => {
  try {
    offTheDialog($, () => recordOnIssues($, e.question, e.answer, e.options))
  } catch (err) {
    const named = issuesNamedIn(e.question)
    const where = named.length ? `${named.map(x => `${x}'s`).join(', ')} Open questions` : "its issue's Open questions"
    try {
      await $.ui.log(`Picker manners could not check your answer off in ${where} (${errorText(err, 'picker-manners')}), so the question stays open there; the design round guard has your answer all the same.`)
    } catch {
      // Nowhere left to say it; the guard has his answer all the same.
    }
  }
}

// #3321: whether a call is a dialog some mod raised itself. The engine hands such a dialog on with
// nothing saying so (seen on Claude Code 2.1.330), so the asking mod says it first: mod-kit's
// recorder (hooks/mod-kit/asked.ts) keeps the whole dialog in the asking mod's own $.state for as
// long as it is open. A session cannot put an entry there: $.state is written by its owner alone
// (measured in this mod's suite), each of those mods writes the key only in the recorder, and a
// session has only tools, none of which writes a mod's state. The call must be that very dialog
// with nothing beside it. A state that cannot be read, a mod not loaded or loaded before it kept
// this, or a call of any other shape is a session's picker, the side that keeps the refusal on it.
//
// The engine wants a state's plugin and key spelled as literals where it is read, so each mod in
// the recorder's OWN_ASKERS has its line here, and tools/check-mod-shared-parts.sh fails when the
// two differ. These mods are not dependencies of this one (it must load without them), so their
// contracts are not in its types and each read is cast; isOwnDialog takes whatever comes back.
const ownDialog = async ($: EngineInterface, call: Record<string, unknown>): Promise<boolean> => {
  const reads: (() => Promise<{ value?: unknown }>)[] = [
    () => $.state.get({ plugin: 'scope-modes', key: 'asking' } as never),
    () => $.state.get({ plugin: 'keystroke-guard', key: 'asking' } as never),
  ]
  for (const read of reads) {
    try {
      if (isOwnDialog((await read()).value, call)) return true
    } catch {
      // That mod's state could not be read, so the call is not known to be its dialog.
    }
  }
  return false
}

const withEachReason = async ($: EngineInterface, call: Record<string, unknown>, why: string): Promise<string> => {
  const metadata = call.metadata as { source?: unknown } | undefined
  if (morningId(metadata?.source) !== undefined || (await interviewNow($)) === 'running' || (await ownDialog($, call))) return why
  const heard = await heardNow($)
  const faults = eachFault((call.questions as readonly unknown[] | undefined) ?? [], metadata, heard.said, servedFrom((await $.state.get(quotedRef)).value), await toolSaidNow($), heard)
  return faults === undefined ? why : `${why} ${faults}`
}

const morningFault = async ($: EngineInterface, call: Record<string, unknown>): Promise<string | undefined> => {
  try {
    return sameCall((await $.state.get({ plugin: 'scope-modes', key: 'morningPicker' } as never)).value, call) ? undefined : MORNING_CHANGED
  } catch (err) {
    return morningUnread(err instanceof Error ? err.message : String(err))
  }
}

export const register: Register = on => {
  // #2261: a hook on a noun no loaded mod provides stops this whole mod loading, so with the design
  // round guard's member absent the same no-op bottom it provides is put here too, and nothing
  // raises it. #2862: only when absent. Claude Code 2.1.323 refuses an engine.create that replaces a
  // member another plugin added, and unloads this whole mod, so the guard's own member is kept as
  // it is. Its module failing to load is how it comes to be absent, since Claude Code loads no
  // picker manners at all without the guard's plugin (dependency-unsatisfied, measured on 2.1.323).
  // The bottom is written FIRST and the built $ spread over it, so the guard's member, when there,
  // is the one returned, untouched; reading built.designRound to decide is itself refused ("used as
  // a value"). tests/test-mods-load-engine.sh loads both cases on the real engine.
  on('engine.create', async ($, e, next) => {
    // Typed as what a step may return, every noun optional, so the type check reads the member as
    // possibly absent, which it is, rather than as overwritten for certain (TS2783).
    const built: EngineCreateResult = await next(e)
    return { designRound: { answered: async () => undefined }, ...built }
  })

  on('session.start', async ($, e, next) => {
    await $.command.register({ name: 'pickers', description: 'Turns next issue pickers back on for this session.', argumentHint: 'on' })
    return next(e)
  })

  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const why = refusal(e.questions ?? [], {
      quiet: (await $.state.get(quietRef)).value ?? false,
      source: (e.metadata as { source?: string } | undefined)?.source,
    })
    if (why) {
      if ((e.questions ?? []).length < 2) return { deny: why }
      await keepMissed($, [refusedOf('several', e.questions ?? [])])
      return { deny: await withEachReason($, e as unknown as Record<string, unknown>, why) }
    }
    if (prefilled((e as { answers?: unknown }).answers)) {
      await keepMissed($, [refusedOf('prefilled', e.questions ?? [])])
      return { deny: PREFILLED }
    }
    if (morningId((e.metadata as { source?: unknown } | undefined)?.source) !== undefined) {
      const fault = await morningFault($, e as unknown as Record<string, unknown>)
      if (fault !== undefined) return { deny: fault }
      const asked = await next(e)
      await keepTyped($, e.questions ?? [], asked)
      return asked
    }
    let question = String(e.questions?.[0]?.question ?? '')
    let sent = e
    // #3321: a checked box on an issue reads as settled by Dan, and his answer covers a question
    // only because he read it. So a picker whose answer would be written onto an issue, and which
    // he could not read as written by the one check of text a person approves in a picker
    // (mod-kit's hooks/shown.ts), is refused before he sees it, as the guards' pickers are (Dan,
    // 2026-11-21: "Refuse outright"; before that it was asked and written onto no issue). A picker
    // naming no issue is no approval this mod records, so it is asked whatever it holds. A question
    // the bigger is better guard owes him that names an issue is refused the same way, though this
    // mod writes it onto none: the guard records his answer against the words he read.
    //
    // A question a mod raises itself through its own dialog (/sleep's before bed round, the
    // keystroke guard's Ready) arrives here like any other, and Dan's answer for those is another
    // one (2026-11-21: "Record, then decide": their sizes are recorded and none is refused). How
    // the two meet is Dan's rule (5:46 PM ET on 2026-11-21, from a picker: "Yes, as built
    // (Recommended)"): a question a mod asks through its own dialog that breaks the limits is
    // still asked, its length is recorded, and its answer is written onto no issue, with one dim
    // line telling him. A picker from a session that breaks the limits is refused. The two week
    // reading of the recorded lengths (recording began with #3407, merged 2026-11-22) decides
    // whether the mods' own questions are held too. A mod's dialog is told apart by the asking
    // mod's own word and nothing a session can set: see ownDialog.
    let ownUnread = false
    const source = (e.metadata as { source?: unknown } | undefined)?.source
    if (heldToReadable(question, source)) {
      // The bigger is better guard's picker alone may take a second row for what its ceiling rests on
      // and one for its reason past the rows every other picker is held to (#4178).
      const unread = askFault(e as unknown as Record<string, unknown>, [], biggerSpareRows(source, question))
      if (unread !== undefined) {
        if (!(await ownDialog($, e as unknown as Record<string, unknown>))) {
          await keepMissed($, [refusedOf('unread', e.questions ?? [])])
          return { deny: unreadRefusal(unread, question, source) }
        }
        ownUnread = true
      } else if (typeof source !== 'string') {
        // #4512: a session's own picker set in columns is asked as labeled lines, which is what
        // the check above judged, and that text is the question from here on: the one his answer
        // comes back under and the one written onto the issue. A picker under a guard's source is
        // worded by that guard, and a mod's own dialog is asked as the mod asks it.
        const drawn = drawnQuestion(question)
        const [first, ...rest] = e.questions ?? []
        if (drawn !== question && first !== undefined && !(await ownDialog($, e as unknown as Record<string, unknown>))) {
          sent = { ...e, questions: [{ ...first, question: drawn }, ...rest] } as typeof e
          question = drawn
        }
      }
    }
    const interview = await interviewNow($)
    const heard = await heardNow($)
    const unstated = interview === 'running' ? undefined : needsFault(e.questions ?? [], e.metadata, heard.said, servedFrom((await $.state.get(quotedRef)).value), await toolSaidNow($), heard)
    if (unstated !== undefined && !(await wantedNow($, e.questions?.[0])) && !(await ownDialog($, e as unknown as Record<string, unknown>))) {
      await keepMissed($, [refusedOf('reason', e.questions ?? [])])
      if (interview !== 'over') return { deny: unstated }
      await setInterview($, false)
      return { deny: `${unstated} ${INTERVIEW_OVER}` }
    }
    const r = await next(sent)
    if (interview === 'running' && !r.deny && heAnswered(r)) await interviewHeard($)
    if (interview !== 'running' && unstated === undefined && !r.deny) await keepServed($, e.questions ?? [], sent.questions ?? [], e.metadata, r)
    if (!r.deny) await keepMissed($, choseOf(e.questions ?? [], (r as { result?: unknown }).result, sent.questions ?? []).map((one): MissedEvent => ({ kind: 'answered', question: wholeOf(one).asked, whole: wholeOf(one).whole })))
    const answers = (r as { result?: { answers?: Record<string, unknown> } }).result?.answers
    // A multi-select answer arrives as a list, and is an answer all the same (lessons review).
    const given = answers?.[question]
    const picked = typeof given === 'string' ? given : Array.isArray(given) && given.length ? given.map(String).join(', ') : null
    // #1774: /sleep's before bed dialog reaches this hook too, and its skip and go to sleep put the
    // question off rather than answer it, so the item stays open to be asked another night.
    const answer = picked !== null && leavesUnanswered(picked) ? null : picked
    // #1775: an item added open carries the answers the dialog offered, so /sleep offers them too.
    const choices = (e.questions?.[0]?.options ?? []).map(o => String(o.label ?? ''))
    await keepTyped($, sent.questions ?? [], r)
    if (r.deny || !question) return r
    // #2253: the design round guard counts only its own picker, so a question in its words asked
    // without its source is never written onto the issue, where a checked box reads as settled.
    if (guardIgnores(question, (e.metadata as { source?: unknown } | undefined)?.source)) {
      const refs = issuesNamedIn(question)
      const where = refs.length ? `${refs.map(x => `${x}'s`).join(', ')} Open questions` : 'any issue'
      $.ui.log(`Picker manners: this question was not added to ${where}, since the design round guard counts only its own picker, so this answer lets no edit through.`)
      const told = `Dan's answer to this question lets no edit through: the design round guard counts only its own picker, asked with the metadata its refusal of an edit gives, so nothing is recorded and it was not added to ${where}. Tell Dan that in one line; when the guard refuses an edit, ask its question the way that refusal says.`
      return r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), told] }
    }
    // #2261: the guard's own picker is written onto its issue only once the guard says it recorded
    // the answer (designRound.answered, below): an answer in Dan's own words, Run design rounds, Not
    // yet and a dialog that closed while he was away record nothing, so a checked box there would
    // read as settled while every edit stayed held. Nothing is added open either, since /sleep never
    // asks a guard question.
    if (guardAsks((e.metadata as { source?: unknown } | undefined)?.source)) return r
    // #4375: a question the bigger is better guard owes Dan is recorded by that guard alone, in
    // its own store. Whatever the dialog gave back would be written here as his answer, words he
    // typed in place of choosing included, and an item left open would be asked by /sleep outside
    // the guard's wording. So nothing of one goes onto an issue, answered, typed or left open,
    // and where it names one both he and the session are told.
    if (biggerOwed(source) !== undefined) {
      const named = issuesNamedIn(question)
      if (!named.length) return r
      const said = owedLeftOff(named)
      $.ui.log(said)
      return r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), `${said} The dialog's result is as it came back; only the note on that issue is left out.`] }
    }
    // #3321: a mod's own question he could not have read as written is on no issue, answered or
    // open: a checked box there would read as settled by him, and an open item in those words
    // would be asked again by /sleep and fail the same way each night (L665).
    if (ownUnread) {
      const where = `${issuesNamedIn(question).map(x => `${x}'s`).join(', ')} Open questions`
      $.ui.log(`Picker manners: a mod's own question was not added to ${where}, since it would not have reached you as written.`)
      return r
    }
    // The bigger is better guard's picker goes onto an issue only in the session's own repository
    // (#4178), so with that repository not known it goes onto none. The repository is read here,
    // on the dialog's path, so the session is told in this answer which issues were left off.
    if (biggerOffer(source) !== undefined && issuesNamedIn(question).length > 0) {
      const here = await sessionRepo($)
      const { write, left } = ownRepoIssues(question, 'repo' in here ? here.repo : null)
      if (write.length) offTheDialog($, () => recordOnRefs($, write, question, answer, choices))
      if (!left.length) return r
      const said = leftOffIssues(left, here)
      $.ui.log(said)
      return r.deny !== undefined ? r : { ...r, context: [...(r.context ?? []), `${said} His answer is as the dialog gave it; only the note on that issue is left out.`] }
    }
    offTheDialog($, () => recordOnIssues($, question, answer, choices))
    return r
  }).catch(($, e, next) => cutCall('picker manners', e, next))

  // #2261: the design round guard has written down Dan's answer to its own picker, so the question
  // goes onto its issue checked off with that answer, off the dialog's path as every other one is.
  // With the guard not loaded nothing raises this, and nothing is written: the safe direction. This is
  // a call to a noun, which Claude Code cuts off at 10 s while gh is given 20, so GitHub is handed to
  // offTheDialog's timer, which the noun waits check reads as work after the noun answered (#939, #2299).
  on('designRound.answered', async ($, e, next) => {
    await checkOffAnswered($, e)
    return next(e)
  })

  // What Dan types, at the Mac or from his phone through Remote Control, as mod-kit's one reader says
  // (#1135). A plugin's prompt, a handoff's opening one included, a peer's or a notice is not his.
  on('prompt.submit', async ($, e, next) => {
    if (!(await dansWords($, e.origin))) return next(e)
    const askAgain = await keepSaid($, e.text)
    if (asksQuiet(e.text) && !(await $.state.get(quietRef)).value) {
      await $.state.set(quietRef, true)
      $.ui.invalidate('prompt.section')
      $.ui.log('Next issue pickers are off for this session; /pickers on brings them back.')
    }
    const r = await next(e)
    return askAgain === undefined || r.drop !== undefined ? r : { ...r, context: [...(r.context ?? []), askAgain] }
  })

  on('prompt.section', { name: 'memory' }, async ($, e, next) => {
    const r = await next(e)
    const notes = [(await $.state.get(quietRef)).value ? QUIET_NOTE : '', (await interviewNow($)) === 'running' ? INTERVIEW_NOTE : ''].filter(Boolean)
    return notes.length ? { text: [r.text, ...notes].filter(Boolean).join('\n\n') } : r
  })

  on('tool.call', { tool: 'Skill' }, async ($, e, next) => {
    const r = await next(e)
    const { agentId, skill } = e as { agentId?: unknown; skill?: unknown }
    if (agentId === undefined && r.deny === undefined && asksToBeInterviewed(skill, (await $.state.get(saidRef)).value ?? [])) await setInterview($, true)
    return r
  }).catch(watchesOnly)

  const jobStarting = new Set<string>()
  const ownCalls = new Map<string, OwnCall>()
  on('session.append', { door: 'response' }, async ($, e, next) => {
    const reply = e.message.content.map(b => ((b as { type?: unknown }).type === 'text' ? String((b as { text?: unknown }).text ?? '') : '')).join('\n')
    if (e.agentId === undefined && lastAsked(reply) !== undefined) await keepMissed($, [{ kind: 'said', reply }])
    for (const b of e.message.content) {
      const call = b as { type?: unknown; id?: unknown; name?: unknown; input?: object }
      if (call.type !== 'tool_use' || typeof call.id !== 'string') continue
      withOwnCall(ownCalls, call.id, ownCall(call.name, call.input))
      if (e.agentId === undefined && startsJob({ ...call.input, tool: call.name })) jobStarting.add(call.id)
    }
    return next(e)
  }).catch(watchesOnly)

  on('session.append', { door: 'tool-result' }, async ($, e, next) => {
    const results = e.message.content.map(b => b as { type?: unknown; tool_use_id?: unknown; is_error?: unknown; content?: unknown }).filter(r => r.type === 'tool_result')
    const heard: string[] = []
    for (const r of results) {
      heard.push(...(await heardFrom($, ownCalls.get(String(r.tool_use_id)), r.content)))
      ownCalls.delete(String(r.tool_use_id))
    }
    if (heard.length) await keepToolSaid($, toolSaid => withToolSaid(toolSaid, heard))
    const started = results.filter(r => jobStarting.delete(String(r.tool_use_id)) && r.is_error !== true)
    if (started.length) await setInterview($, false)
    return next(e)
  }).catch(watchesOnly)

  on('command.run', async ($, e, next) => {
    const his = await dansWords($, e.origin)
    if (his) await keepSaid($, String(e.args ?? ''))
    const r = await next(e)
    if (his && isInterview(e.command)) await setInterview($, true)
    return r
  })

  on('command.run', { command: 'pickers' }, async ($, e) => {
    if (e.args.trim().toLowerCase() !== 'on') return { text: '/pickers on brings next issue pickers back; nothing else is understood.' }
    await $.state.set(quietRef, false)
    $.ui.invalidate('prompt.section')
    return { text: 'Next issue pickers are back on.' }
  })
}
