// The first change feature: a change made with no pass is refused ahead of its call.
//
// One hook hears every call, since the engine takes from a mod one hook with no matcher for an
// event: a call of a tool known to write (WRITES) is judged ahead of its run, and every call is
// handed to the watcher once it is answered (watcher.ts `heard`). It places the files the call names
// as the watcher does and judges them with the watcher's own judgment (watcher.ts `placedPaths`
// and `verdictOn`), so the refusal and the record cannot judge one change two ways. A file with no
// pass, with a pass that has ended, or that a notes or docs exemption does not cover is refused:
// the call does not run, the refusal says the ways through, a `held` events line is written once a
// session for a subject, a reason and a tool, and mod-kit's blocked card is drawn for the call. The
// card is how a guard that asked Dan about the same call knows it never ran, and gives his answer
// back.
//
// A push is refused the same way from a linked worktree an agent's change was let through in on
// no branch, or one on no branch now, while that checkout has no pass (`pushHolds`): what is let
// through there is built under no pass, and is not pushed under none. Only a push the guard can
// read is: one a script runs, or one that names those commits from another checkout, is not seen.
//
// What it lets through, each on purpose:
// - a change the watcher judges nowhere (watcher.ts `NotJudged`), which the watcher writes down;
// - a tool that names a path and is not in WRITES, and a change no word of a command names: the
//   watcher judges both once the call has returned;
// - a call it cannot judge. That is the guard's own failure, said once the call has returned
//   (watcher.ts `failedAhead`) and never turned into a refusal;
// - a session while the Mac is asleep, with a `let-through` line once a session for a subject, a
//   reason and a tool;
// - a change held for the lack of a pass alone while this Mac's baseline is being seeded
//   (baseline.ts `seedingNow`), with a `let-through` line the same way;
// - every call of a session started with OFF_ENV set, which its start writes down and says. The
//   variable is read once for a session, where it starts. A session started from that one (a
//   `claude` its Bash runs) inherits the variable and is off too, under a line of its own.
//
// A hook Claude Code cut refuses the call, through mod-kit's shared catch.
//
// A caller can rely on: nothing here writing a pass, counting a write under an exemption or
// marking a pass used. Those stay the watcher's, once the call has run.

import type { EngineInterface, On } from 'claude-code'
import { isReviewerBranch } from './agents.ts'
import { seedingNow } from './baseline.ts'
import { CARD_GUARD, GUARD, GUARD_SAID, loadFirst, type OffersTool } from './feature.ts'
import { cutCall } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_TOOL } from './offer.ts'
import { RELEASE_TOOL, scopeSays } from './owed.ts'
import { CLAIM_TOOL, EXEMPT_TOOL, PASS_IDLE_DAYS, passFor, subjectAt, type Subject, type Unpassed } from './passes.ts'
import { event, headlessOf, newlyGone, type GoneList } from './records.ts'
import { OFF_ENV } from './review.ts'
import { fault, step } from './step.ts'
import { gitFolder } from './unseen.ts'
import { a, builtOnNoBranch, commandWrites, failedAhead, heard, inTemp, keepBuiltOnNoBranch, namedPaths, placedPaths, readable, verdictOn } from './watcher.ts'

/** The tools known to write the files their input names. A call of any other tool is never refused here. */
export const WRITES: ReadonlySet<string> = new Set(['Edit', 'Write', 'NotebookEdit', 'MultiEdit', 'Bash'])
// The kinds the review counts (review.ts HOLD_KIND, OFF_KIND and LET_THROUGH_KIND) are written out
// where their lines are written: tests/test-bigger-is-better-review.sh reads a kind as written from
// its quoted name.

// `push-unpassed` holds a push and names no file. `built` says whether the store holds that an
// agent's change was let through in the checkout it pushes from.
type Why = Unpassed | 'not-docs' | 'push-unpassed'
type Hold = { subject: Subject; file: string; why: Why; built?: boolean }

const toolOf = (e: unknown): string => {
  const tool = (e as { tool?: unknown }).tool
  return typeof tool === 'string' ? tool : ''
}

// ---- The off switch ----

/** What Dan is told at the start of a session the off switch is set in. */
export const OFF_SAID = `${GUARD_SAID} is switched off for this session, because ${OFF_ENV} is set: it refuses no first change here, and still writes down what it would have held.`

// What a session's start read of the off switch, kept for that session: the variable set or
// taken away later switches nothing on or off in it. `session` is whose reading it is. The hook's
// catch, which cannot ask, reads `isOff`: unread, the switch counts as not set, so a hook cut
// before any reading refuses.
let kept: { session: string; isOff: boolean } | undefined

// The switch read for this session and kept. Where it is set, a line in the events file, which
// the weekly line counts, and one said to Dan, each once a session and ahead of the keeping, so no
// call is let through by a switch nothing has said.
async function readOff($: EngineInterface): Promise<boolean> {
  const session = await $.session.id()
  // The engine takes the name of a variable only as a literal: OFF_ENV, spelled out.
  const value = await $.env.get('CLAUDE_BIGGER_IS_BETTER_OFF')
  const isOff = value !== undefined && value !== '' && value !== '0'
  if (isOff && (await firstThisSession($, 'off-said'))) {
    await event($, 'switched-off', { by: OFF_ENV })
    await $.ui.log(OFF_SAID)
  }
  kept = { session, isOff }
  return isOff
}

// A session this load of the mod heard no start of has no reading kept, and reads the switch at
// its first change.
async function switchedOff($: EngineInterface): Promise<boolean> {
  return kept !== undefined && kept.session === (await $.session.id()) ? kept.isOff : readOff($)
}

/**
 * The feature's part of a session start: the off switch read for the session, and where it is
 * set, a line in the events file and one said to Dan. Never throws.
 */
export async function offSaid($: EngineInterface): Promise<void> {
  await step($, 'read whether it is switched off for this session', 'whether it refuses a first change here was not said at the start', async () => {
    await readOff($)
  })
}

/**
 * Whether a call is one this feature judges ahead of its run, which is what its hook's catch
 * refuses when the hook was cut. `isOff` is what the session's start read of the off switch,
 * undefined where it was never read.
 */
export const judgesAhead = (e: unknown, isOff: boolean | undefined): boolean => isOff !== true && WRITES.has(toolOf(e))

// ---- What a refusal says ----

const HELD_IS: Record<Why, (hold: Hold) => string> = {
  'no-pass': h => `${h.file} is in ${h.subject.shown}, which has no pass`,
  // A pass ends at its pull request's merge, and one written for an exempt pairing once the pairing leaves the file.
  'pass-ended': h => `${h.file} is in ${h.subject.shown}, whose pass has ended (its pull request merged, or its pairing is no longer exempt), so a change there now is a new job`,
  'pass-idle': h => `${h.file} is in ${h.subject.shown}, whose pass ended after ${PASS_IDLE_DAYS} days without use, so a change there now is a new job`,
  'not-docs': h => `${h.file} is in ${h.subject.shown}, which is exempt for notes or docs only, and this file is neither`,
  'push-unpassed': h =>
    h.built === true
      ? `this pushes from ${h.subject.shown}, where an agent's changes were let through with no pass while it was a linked worktree on no branch, and it still has no pass`
      : `this pushes from ${h.subject.shown}, a linked worktree on no branch that has no pass: an agent's changes there are let through unjudged, so nothing is pushed from it with no pass`,
}
const CARD_IS: Record<Why, (hold: Hold) => string> = {
  'no-pass': h => `This would change ${h.file}, and ${h.subject.shown} has no pass.`,
  'pass-ended': h => `This would change ${h.file}, and the pass of ${h.subject.shown} has ended.`,
  'pass-idle': h => `This would change ${h.file}, and the pass of ${h.subject.shown} ended after ${PASS_IDLE_DAYS} days without use.`,
  'not-docs': h => `This would change ${h.file}, and ${h.subject.shown} is exempt for notes or docs only.`,
  'push-unpassed': h => `This would push what was built in ${h.subject.shown}, which has no pass.`,
}
const MAIN_WAYS =
  `Before the first change of a job Dan sees both versions and picks one. Do one of these, then send this call again: make the offer with ${OFFER_TOOL} and, once he has picked, claim it with ${CLAIM_TOOL}; ` +
  `claim an offer Dan already answered in this session with ${CLAIM_TOOL}; or, for a small mechanical edit or for notes and docs only, declare it with ${loadFirst(EXEMPT_TOOL)}.`
const NOBODY_THERE = `Nobody is at the prompt in this session, so an offer made here gets no pick: release it with ${loadFirst(RELEASE_TOOL)}, which passes the version asked for and keeps the bigger one as a question for Dan.`
const AGENT_WAYS =
  `Only the main session can ask Dan which version to build. Call ${CLAIM_TOOL} with "issue", the issue number the picked version part of your brief gives, and "path", the folder of your worktree, then send this call again. ` +
  'Where that claim is refused, or your brief names no picked version, build nothing and hand both versions of the job back in your report: the one asked for and a bigger one, each with its size, its risk and its ceiling.'

/** What a session is told where its call was refused: the first file held, how many more checkouts are, and the ways through for who is asking. */
export const heldSaid = (tool: string, holds: readonly Hold[], who: { isAgent: boolean; isHeadless: boolean }): string => {
  const first = holds[0] as Hold
  const more = holds.length - 1
  const others = more > 0 ? ` It changes ${more} more ${more === 1 ? 'checkout' : 'checkouts'} the guard would hold too.` : ''
  const ways = who.isAgent ? AGENT_WAYS : who.isHeadless ? `${MAIN_WAYS} ${NOBODY_THERE}` : MAIN_WAYS
  return `Held by ${GUARD}: ${HELD_IS[first.why](first)}, so this ${tool} call did not run.${others} ${ways}`
}

/** The blocked card of a refused change, in Dan's words. */
export const heldCard = (hold: Hold, isAgent: boolean): { reason: string; safeWay: string } => ({
  reason: CARD_IS[hold.why](hold),
  safeWay: isAgent ? 'The agent claims under the pick you made for its job, or hands both versions back.' : 'Claude offers both versions and builds the one you pick.',
})

// ---- The lines written once a session ----

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const linesRef = { plugin: 'bigger-is-better', key: 'firstChange' } as const

// Whether a line keyed `key` is new to this session, which then holds it. Kept apart from what the
// watcher keeps: that is read and written back by one judgment at a time, and this hook runs beside
// it. Where the list cannot be kept the line is written again, since a line written twice costs
// less than one never written. The list is kept under `lines`, and handed to the shared once a
// session helper in the shape it reads, under `folders`.
async function firstThisSession($: EngineInterface, key: string): Promise<boolean> {
  try {
    const list: GoneList = {
      read: async () => {
        const held = await $.state.get(linesRef)
        const kept = typeof held.value === 'object' && held.value !== null ? (held.value as { session?: unknown; lines?: unknown }) : {}
        return { value: { session: kept.session, folders: kept.lines }, version: held.version }
      },
      write: (kept, version) => $.state.set(linesRef, { session: kept.session, lines: kept.folders }, { ifVersion: version }),
    }
    return await newlyGone(list, await $.session.id(), key)
  } catch {
    return true
  }
}

// ---- A push of what was built with no pass ----

// A command that holds no such word runs no push the guard can read, and is asked no further.
const MAY_PUSH = /\bpush\b/

// The pushes of a command that are held, each checkout once: a push from a linked worktree that an
// agent's change was let through in on no branch, or that is on no branch now, while the checkout
// has no pass. A change let through there is built under no pass, and the push is the one step
// between it and a default branch that the guard reads ahead of its run. It throws where a push
// cannot be placed, which is the guard's own failure and never a verdict.
async function pushHolds($: EngineInterface, command: string, cwd: string, home: string, agent: string | null): Promise<Hold[]> {
  const holds: Hold[] = []
  for (const c of await $.modkit.pipeline({ command, cwd, home })) {
    const git = await $.modkit.git({ words: c.words, ...(c.env !== undefined ? { env: c.env } : {}) })
    if (git === undefined || git.sub !== 'push') continue
    if (git.gitDir !== undefined || git.workTree !== undefined) throw new Error('a git push names its repository apart from the folder it runs in')
    // More than one -C leads to `chained`, which is null where it cannot be worked out.
    const pointed = git.chained === undefined ? git.dir : git.chained
    const dir = pointed === null ? null : gitFolder({ dir: pointed }, c, cwd)
    if (dir === null) throw new Error('mod-kit could not follow the folder a git push runs in')
    const subject = await subjectAt($, dir)
    if (subject === null || subject.root === subject.main || inTemp(subject.main) || isReviewerBranch(subject.branch)) continue
    const built = await builtOnNoBranch($, subject)
    if ((subject.branch !== null && !built) || holds.some(h => h.subject.key === subject.key)) continue
    if ('none' in (await passFor($, subject, agent))) holds.push({ subject, file: '', why: 'push-unpassed', built })
  }
  return holds
}

// ---- One call, ahead of its run ----

type Ahead = { deny: string } | { failed: unknown } | undefined

// The call judged before it runs: a refusal, nothing where it may run, or what stopped the
// judgment, as a value for the hook to hand on. Never throws.
async function judgedAhead($: EngineInterface, tool: string, id: string | null, x: Record<string, unknown>): Promise<Ahead> {
  try {
    if (await switchedOff($)) return undefined
    const input = toolArgs(x)
    const agent = typeof x.agentId === 'string' ? x.agentId : null
    const cwd = await $.session.cwd()
    let paths: string[]
    let command: { text: string; home: string } | undefined
    if (tool === 'Bash') {
      if (typeof input.command !== 'string' || !input.command.trim()) return undefined
      command = { text: input.command, home: (await $.env.get('HOME')) ?? '' }
      paths = (await commandWrites($, command.text, cwd, command.home)).named
    } else paths = namedPaths(input, cwd)
    const began = await $.clock.now()
    const holds: Hold[] = []
    for (const placed of paths.length ? await placedPaths($, paths) : []) {
      const v = await verdictOn($, placed, agent)
      if ('notJudged' in v) {
        if (v.notJudged === 'worktree-on-no-branch') await keepBuiltOnNoBranch($, placed.subject, agent)
      } else if ('none' in v) holds.push({ subject: placed.subject, file: placed.files[0] as string, why: v.none })
      else if (v.notDocs !== undefined) holds.push({ subject: placed.subject, file: v.notDocs, why: 'not-docs' })
    }
    // A push that cannot be placed is the guard's own failure, said only where nothing else holds the call.
    let unplaced: { err: unknown } | undefined
    if (command !== undefined && MAY_PUSH.test(command.text)) {
      try {
        holds.push(...(await pushHolds($, command.text, cwd, command.home, agent)))
      } catch (err) {
        unplaced = { err }
      }
    }
    const first = holds[0]
    if (first === undefined) return unplaced === undefined ? undefined : { failed: unplaced.err }
    // What would be refused and is let through, written once a session for a reason, a subject, what held it and a tool.
    const letThrough = async (why: 'asleep' | 'baseline-seeding'): Promise<undefined> => {
      for (const h of holds)
        if (await firstThisSession($, `let-through\n${why}\n${h.subject.key}\n${h.why}\n${tool}`))
          await event($, 'let-through', { subject: h.subject.key, tool, ...(h.why === 'push-unpassed' ? {} : { file: h.file }), why, held: h.why, agent })
      return undefined
    }
    // No night has yet been seen to release a job by itself, so a session asleep is not refused:
    // refused, its workers would stop until the morning. The watcher still writes what it would
    // have held once the call has run.
    const asleep = await scopeSays($, 'isAsleep')
    if (asleep === true) return letThrough('asleep')
    // Scope modes loaded and not answering leaves it unknown whether the session is asleep, so the
    // call is one the hook cannot judge. Scope modes not loaded reads as awake.
    if (asleep === 'unread') return { failed: new Error('scope modes could not say whether the Mac is asleep, so whether to refuse this call is not known') }
    // While this Mac's baseline is being seeded a job already under way has no pass yet, so a
    // change held for nothing but the lack of one is let through: refused, work in flight on the
    // day would be told to make an offer for a job that gets its pass moments later.
    if (holds.every(h => h.why === 'no-pass') && (await seedingNow($))) return letThrough('baseline-seeding')
    const ms = (await $.clock.now()) - began
    for (const h of holds)
      if (await firstThisSession($, `${h.subject.key}\n${h.why}\n${tool}`)) await event($, 'held', { subject: h.subject.key, tool, ...(h.why === 'push-unpassed' ? { built: h.built === true } : { file: h.file }), why: h.why, agent, ms })
    if (id !== null) await step($, 'draw the card for a change it held', 'the change is held and shows as a plain refusal', () => $.modkit.blocked({ toolUseId: id, guard: CARD_GUARD, ...heldCard(first, agent !== null) }))
    return { deny: heldSaid(tool, holds, { isAgent: agent !== null, isHeadless: (await headlessOf($)) === true }) }
  } catch (err) {
    return { failed: err }
  }
}

/**
 * The first change feature: the mod's one hook on every call. Ahead of the call it refuses one of a
 * tool known to write where a file it names has no pass, and once the call is answered it hands it
 * to the watcher.
 */
export const firstChange = (on: On, _tool: OffersTool) => {
  on('tool.call', async ($, e, next) => {
    const tool = toolOf(e)
    if (WRITES.has(tool)) {
      const x = e as unknown as Record<string, unknown>
      const id = typeof x.tool_use_id === 'string' ? x.tool_use_id : null
      const ahead = await judgedAhead($, tool, id, x)
      if (ahead !== undefined && 'deny' in ahead) return { deny: ahead.deny }
      if (ahead !== undefined) {
        // The call runs, and the judgment once it has returned says this failure. A call with no id
        // cannot be found again there, so its failure is said here.
        if (id !== null) failedAhead(id, ahead.failed)
        else {
          await event($, 'unjudged', { tool, call: id, agent: typeof x.agentId === 'string' ? x.agentId : null, when: 'ahead', error: readable(ahead.failed) })
          await fault($, `judge ${a(tool)} ${tool} call before it ran`, 'the call was let through, and whether that change had a pass is not known', ahead.failed)
        }
      }
    }
    const r = await next(e)
    heard($, e, r.deny !== undefined)
    return r
    // A cut hook refuses a call of a tool this feature judges. Any other call it only watches, so
    // there the catch answers nothing and the call goes on.
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => judgesAhead(e, kept?.isOff) }))
}
