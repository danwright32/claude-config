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
// What it lets through, each on purpose:
// - a change the watcher judges nowhere (watcher.ts `NotJudged`), which the watcher writes down;
// - a tool that names a path and is not in WRITES, and a change no word of a command names: the
//   watcher judges both once the call has returned;
// - a call it cannot judge. That is the guard's own failure, said once the call has returned
//   (watcher.ts `failedAhead`) and never turned into a refusal;
// - a session while the Mac is asleep, with a `let-through` line once a session for a subject, a
//   reason and a tool;
// - every call of a session started with OFF_ENV set, which its start writes down and says.
//
// A hook Claude Code cut refuses the call, through mod-kit's shared catch.
//
// A caller can rely on: nothing here writing a pass, counting a write under an exemption or
// marking a pass used. Those stay the watcher's, once the call has run.

import type { EngineInterface, On } from 'claude-code'
import { CARD_GUARD, GUARD, GUARD_SAID, loadFirst, type OffersTool } from './feature.ts'
import { cutCall } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_TOOL } from './offer.ts'
import { RELEASE_TOOL, scopeSays } from './owed.ts'
import { CLAIM_TOOL, EXEMPT_TOOL, type Subject } from './passes.ts'
import { event, headlessOf, newlyGone, type GoneList } from './records.ts'
import { OFF_ENV } from './review.ts'
import { fault, step } from './step.ts'
import { a, commandWrites, failedAhead, heard, namedPaths, placedPaths, readable, verdictOn } from './watcher.ts'

/** The tools known to write the files their input names. A call of any other tool is never refused here. */
export const WRITES: ReadonlySet<string> = new Set(['Edit', 'Write', 'NotebookEdit', 'MultiEdit', 'Bash'])
/** The kind of the line written where a change that would have been refused was let through, with why. */
export const LET_THROUGH_KIND = 'let-through'
// The kinds the review counts (review.ts HOLD_KIND and OFF_KIND) are written out where their lines
// are written: tests/test-bigger-is-better-review.sh reads a kind as written from its quoted name.

type Why = 'no-pass' | 'pass-ended' | 'not-docs'
type Hold = { subject: Subject; file: string; why: Why }

const toolOf = (e: unknown): string => {
  const tool = (e as { tool?: unknown }).tool
  return typeof tool === 'string' ? tool : ''
}

// ---- The off switch ----

/** What Dan is told at the start of a session the off switch is set in. */
export const OFF_SAID = `${GUARD_SAID} is switched off for this session, because ${OFF_ENV} is set: it refuses no first change here, and still writes down what it would have held.`

// What the session's environment last said of the off switch, kept for the hook's catch, which
// cannot ask. Unread, the switch counts as not set, so a hook cut before any reading refuses.
let off: boolean | undefined

async function switchedOff($: EngineInterface): Promise<boolean> {
  // The engine takes the name of a variable only as a literal: OFF_ENV, spelled out.
  const value = await $.env.get('CLAUDE_BIGGER_IS_BETTER_OFF')
  off = value !== undefined && value !== '' && value !== '0'
  return off
}

/**
 * The feature's part of a session start: where the off switch is set, a line in the events file,
 * which the weekly line counts, and one said to Dan. Never throws.
 */
export async function offSaid($: EngineInterface): Promise<void> {
  await step($, 'read whether it is switched off for this session', 'whether it refuses a first change here was not said at the start', async () => {
    if (!(await switchedOff($))) return
    await event($, 'switched-off', { by: OFF_ENV })
    await $.ui.log(OFF_SAID)
  })
}

/**
 * Whether a call is one this feature judges ahead of its run, which is what its hook's catch
 * refuses when the hook was cut. `isOff` is what the session's environment last said of the off
 * switch, undefined where it was never read.
 */
export const judgesAhead = (e: unknown, isOff: boolean | undefined): boolean => isOff !== true && WRITES.has(toolOf(e))

// ---- What a refusal says ----

const FILE_IS: Record<Why, (shown: string) => string> = {
  'no-pass': shown => `is in ${shown}, which has no pass`,
  // A pass ends at its pull request's merge, and one written for an exempt pairing once the pairing leaves the file.
  'pass-ended': shown => `is in ${shown}, whose pass has ended (its pull request merged, or its pairing is no longer exempt), so a change there now is a new job`,
  'not-docs': shown => `is in ${shown}, which is exempt for notes or docs only, and this file is neither`,
}
const CARD_WHY: Record<Why, (shown: string) => string> = {
  'no-pass': shown => `${shown} has no pass`,
  'pass-ended': shown => `the pass of ${shown} has ended`,
  'not-docs': shown => `${shown} is exempt for notes or docs only`,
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
  return `Held by ${GUARD}: ${first.file} ${FILE_IS[first.why](first.subject.shown)}, so this ${tool} call did not run.${others} ${ways}`
}

/** The blocked card of a refused change, in Dan's words. */
export const heldCard = (hold: Hold, isAgent: boolean): { reason: string; safeWay: string } => ({
  reason: `This would change ${hold.file}, and ${CARD_WHY[hold.why](hold.subject.shown)}.`,
  safeWay: isAgent ? 'The agent claims under the pick you made for its job, or hands both versions back.' : 'Claude offers both versions and builds the one you pick.',
})

// ---- The lines written once a session ----

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const linesRef = { plugin: 'bigger-is-better', key: 'firstChange' } as const

// Whether a line keyed `key` is new to this session, which then holds it. Kept apart from what the
// watcher keeps: that is read and written back by one judgment at a time, and this hook runs beside
// it. Where the list cannot be kept the line is written again, since a line written twice costs
// less than one never written.
async function firstThisSession($: EngineInterface, key: string): Promise<boolean> {
  try {
    const list: GoneList = { read: () => $.state.get(linesRef), write: (kept, version) => $.state.set(linesRef, kept, { ifVersion: version }) }
    return await newlyGone(list, await $.session.id(), key)
  } catch {
    return true
  }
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
    if (tool === 'Bash') {
      if (typeof input.command !== 'string' || !input.command.trim()) return undefined
      paths = (await commandWrites($, input.command, cwd, (await $.env.get('HOME')) ?? '')).named
    } else paths = namedPaths(input, cwd)
    if (!paths.length) return undefined
    const began = await $.clock.now()
    const holds: Hold[] = []
    for (const placed of await placedPaths($, paths)) {
      const v = await verdictOn($, placed, agent)
      if ('none' in v) holds.push({ subject: placed.subject, file: placed.files[0] as string, why: v.none })
      else if ('pass' in v && v.notDocs !== undefined) holds.push({ subject: placed.subject, file: v.notDocs, why: 'not-docs' })
    }
    const first = holds[0]
    if (first === undefined) return undefined
    // No night has yet been seen to release a job by itself, so a session asleep is not refused:
    // refused, its workers would stop until the morning. The watcher still writes what it would
    // have held once the call has run.
    if ((await scopeSays($, 'isAsleep')) === true) {
      for (const h of holds) if (await firstThisSession($, `${LET_THROUGH_KIND}\n${h.subject.key}\n${h.why}\n${tool}`)) await event($, LET_THROUGH_KIND, { subject: h.subject.key, tool, file: h.file, why: 'asleep', held: h.why, agent })
      return undefined
    }
    const ms = (await $.clock.now()) - began
    for (const h of holds) if (await firstThisSession($, `${h.subject.key}\n${h.why}\n${tool}`)) await event($, 'held', { subject: h.subject.key, tool, file: h.file, why: h.why, agent, ms })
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
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => judgesAhead(e, off) }))
}
