import type { EngineInterface, On } from 'claude-code'
import { cutOwn, watchesOnly } from './mod-kit/hold.ts'
import type { IsItLiveOwed, IsItLiveThread } from '../types/index.d.ts'
import { announcementDrafted, announcementLine, announcementLineSaid } from './announcing.ts'
import { MOD } from './card.ts'
import { errorText } from './mod-kit/skew.ts'
import {
  type GoneError,
  type Landing,
  assignLandings,
  draftHoldOf,
  draftLetGoOf,
  draftOwedFrom,
  draftSaved,
  isSlackTool,
  nameOfThread,
  owedThreads,
  threadGone,
  threadGoneOf,
  threadKey,
  threadsIn,
} from './threads.ts'

// The draft reply to the Slack thread a session started from (#2436; threads.ts says why). What
// this file keeps, per session in $.state: the threads, the step a merge last landed at, each
// thread's step of its last draft, and whether the session said its merges are unrelated (#2653). register.ts calls markLanded when a merge lands and
// draftHold at its turn end, after the card's check has asked GitHub about the background merges.

const threadsRef = { plugin: 'is-it-live', key: 'threads' } as const
const stepRef = { plugin: 'is-it-live', key: 'step' } as const
const landedRef = { plugin: 'is-it-live', key: 'landed' } as const
const draftRefusedRef = { plugin: 'is-it-live', key: 'draftRefused' } as const
const promptsRef = { plugin: 'is-it-live', key: 'prompts' } as const
const unrelatedRef = { plugin: 'is-it-live', key: 'unrelated' } as const

// #2653, Dan, 2026-11-11: a session started from a Slack thread says ONCE, by calling this tool,
// that its merges have nothing to do with the thread, and no draft reply is then held for them. The
// session's own act, never inferred from a pull request's text; kept in session state, so a new
// session from the same thread is asked again. #2849, Dan, 2026-11-12: it clears a merge already
// landed too, since a session learns a merge is unrelated when the hold asks after it. It clears
// only the reply owed by the most recent link: one a pull request links a pasted thread for, or a
// card's message, is still owed.
const UNRELATED = 'unrelated_merges'
export const UNRELATED_TOOL = `mcp__${MOD}__${UNRELATED}`
const UNRELATED_DESCRIPTION =
  "Say, once, that this session's merges have nothing to do with the Slack threads it was given, so the turn end stops asking for a draft reply after them, those already merged included. A merge whose pull request links a thread pasted in the session, or a card's message for a thread, is still owed its draft, and a new session started from the thread is asked again. Call it only when the session's merges are unrelated to the threads."
const UNRELATED_SCHEMA = { type: 'object', properties: {}, additionalProperties: false }

/** #2653: registers the unrelated_merges tool, at session start. */
export async function registerUnrelated($: EngineInterface): Promise<void> {
  await $.tool.register({ name: UNRELATED, description: UNRELATED_DESCRIPTION, inputSchema: UNRELATED_SCHEMA })
}

// The answer to the tool: refused from a subagent (the main session's turn end is the one held) and
// where the session started from no thread, since only such a session is owed the reply by the most
// recent link that this clears; a second call says it was already said.
async function declareUnrelated($: EngineInterface, agentId: unknown): Promise<{ deny: string } | { result: string }> {
  if (agentId !== undefined) return { deny: "Not from a subagent: only the main session can say its merges are unrelated to the Slack threads it was given." }
  const started = ((await $.state.get(threadsRef)).value ?? []).filter(t => !t.mid)
  if (!started.length) return { deny: 'Nothing to say: this session started from no Slack thread, so no draft reply is asked after its merges.' }
  const names = started.map(nameOfThread).join(', ')
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(unrelatedRef)
    if (held.value !== undefined) return { result: `Already said: no draft reply is asked for this session's merges, except where a pull request links a thread pasted in it or a card asks a draft of its message.` }
    if ((await $.state.set(unrelatedRef, {}, { ifVersion: held.version })).isSet)
      return {
        result: `Noted: no draft reply is asked for this session's merges, those already merged included, except where a pull request links a thread pasted in it or a card asks a draft of its message. A new session started from ${names} is asked again.`,
      }
  }
  throw new Error('the record of what the session said kept changing under it')
}

// #2578: whether a thread recorded now comes once the session is under way, given how many prompts
// Dan had typed before it: any merge landed, or more than `before` of them.
async function underWay($: EngineInterface, typed: number, before: number): Promise<boolean> {
  return typed > before || (await $.state.get(landedRef)).value !== undefined
}

const msg = (err: unknown) => errorText(err, MOD)

// Every function here that is handed $ is a function declaration, the one form the engine follows
// $ into past an import.

// The next step, taken once even when two hooks take one at the same moment.
async function nextStep($: EngineInterface): Promise<number> {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(stepRef)
    const n = (held.value ?? 0) + 1
    if ((await $.state.set(stepRef, n, { ifVersion: held.version })).isSet) return n
  }
  throw new Error('the step count kept changing under it')
}

// Every change to the threads goes through here, so two at once both land.
async function changeThreads($: EngineInterface, change: (ts: IsItLiveThread[]) => IsItLiveThread[]): Promise<void> {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(threadsRef)
    if ((await $.state.set(threadsRef, change(held.value ?? []), { ifVersion: held.version })).isSet) return
  }
  throw new Error('the thread list kept changing under it')
}

/** Merges of this session have landed: each owes a draft from here to the threads assignLandings
 * finds for it (#2578, #2849). Two merges landing at once can write their steps in either order, so
 * the landed step only ever rises, or a draft settled between them would count for the later merge
 * too (lessons review of 25bcf07). */
export async function markLanded($: EngineInterface, landings: Landing[] = []): Promise<void> {
  const n = await nextStep($)
  if (landings.length) await changeThreads($, ts => assignLandings(ts, landings, n))
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(landedRef)
    if ((held.value ?? 0) >= n) return
    if ((await $.state.set(landedRef, n, { ifVersion: held.version })).isSet) return
  }
  throw new Error('the landed step kept changing under it')
}

/** #2578: a merge (`pr`, named as the hold names it) is for the thread pasted mid session that `key` names. */
export type Relation = { key: string; pr: string }

// A merge for a thread pasted mid session owes it a reply from step n; a later one only rises.
async function relate($: EngineInterface, related: Relation[], n: number): Promise<void> {
  if (!related.length) return
  await changeThreads($, ts =>
    ts.map(x => {
      const prs = related.filter(r => x.mid && r.key === threadKey(x)).map(r => r.pr)
      return prs.length ? { ...x, related: Math.max(x.related ?? 0, n), prs: [...new Set([...(x.prs ?? []), ...prs])] } : x
    }),
  )
}

/** #2578: the threads pasted mid session, which only a merge for them owes a reply. */
export async function pastedThreads($: EngineInterface): Promise<IsItLiveThread[]> {
  return (await recordedThreads($)).filter(t => t.mid)
}

/** #2849: every thread the session recorded, started from or pasted mid session. */
export async function recordedThreads($: EngineInterface): Promise<IsItLiveThread[]> {
  return (await $.state.get(threadsRef)).value ?? []
}

/** #2578: a card naming a thread pasted mid session as where its Slack draft goes makes its PR a merge for it. */
export async function relateCard($: EngineInterface, t: { channel: string; ts: string }, pr: string): Promise<void> {
  const key = threadKey(t)
  if (!(await pastedThreads($)).some(x => threadKey(x) === key)) return
  await relate($, [{ key, pr }], await nextStep($))
}

/** #2630: a card asked a draft of its message for a recorded thread, so the hold for that thread
 * names that message, the one Dan was shown, rather than asking for a second reply. A later card's
 * message for the thread replaces it, as its draft would. */
export async function noteCard($: EngineInterface, t: { channel: string; ts: string }, card: { pr: string; name: string; message: string }): Promise<void> {
  const key = threadKey(t)
  await changeThreads($, ts => ts.map(x => (threadKey(x) === key ? { ...x, card } : x)))
}

// A draft saved settles the thread, and the card message it was owed is no longer owed.
async function settle($: EngineInterface, t: { channel: string; ts: string }): Promise<void> {
  const step = await nextStep($)
  await changeThreads($, ts => ts.map(x => (threadKey(x) === threadKey(t) ? (({ prs: _done, card: _saved, ...rest }) => ({ ...rest, settled: step }))(x) : x)))
}

// #2787: Slack said a recorded thread no longer exists, so no draft is owed to it again. The reply
// kept is the one the draft call carried, else the card's message for the thread; the first answer
// saying so is the one kept.
async function markGone($: EngineInterface, t: { channel: string; ts: string }, error: GoneError, message: unknown): Promise<void> {
  await changeThreads($, ts =>
    ts.map(x => {
      if (threadKey(x) !== threadKey(t) || x.gone !== undefined) return x
      const said = typeof message === 'string' && message.trim() ? message : x.card?.message
      return { ...x, gone: { error, ...(said ? { message: said } : {}) } }
    }),
  )
}

async function recorded($: EngineInterface, t: { channel: string; ts: string }): Promise<IsItLiveThread | undefined> {
  return ((await $.state.get(threadsRef)).value ?? []).find(x => threadKey(x) === threadKey(t))
}

// Whether a merge of this session is still in flight: a merge the helper makes in the background,
// which GitHub has not yet said merged or closed (the card's own record of it), whose task the job
// watcher still lists as running. A helper that ended without merging is no longer in flight. With
// no job list to read, or no task named, a wait still open is taken as in flight, so the draft is
// asked for after it settles rather than before the last merge.
async function inFlight($: EngineInterface, owed: IsItLiveOwed[]): Promise<boolean> {
  const waits = owed.filter(o => o.how === 'waiting')
  if (!waits.length) return false
  let running: Set<unknown>
  try {
    // The noun is called in place, as the engine requires, never held in a variable. A job watcher
    // not loaded throws here too, and is read as a list that cannot be read.
    const list: unknown = await ($ as unknown as { jobs: { list: () => Promise<unknown> } }).jobs.list()
    if (!Array.isArray(list)) throw new Error(`the job watcher answered ${list === null ? 'null' : typeof list}, not a list`)
    running = new Set(list.map(j => (j as { id?: unknown }).id))
  } catch (err) {
    $.ui.log(`is-it-live: could not read the job list, so a merge still waiting counts as in flight: ${msg(err)}`, { to: 'debug' })
    return true
  }
  return waits.some(w => w.task === undefined || running.has(w.task))
}

// #2787: at the first turn end after Slack said a recorded thread no longer exists, Dan is told so
// once, with the reply that could not be saved there, and the hold asks nothing more of it (owedThreads
// leaves it out). Taken for Dan on 2026-11-12, as the issue recommended: no draft DM is offered in its
// place. Marked told before the toast, so two turn ends at once say it once.
async function tellGone($: EngineInterface): Promise<void> {
  const untold = ((await $.state.get(threadsRef)).value ?? []).filter(t => t.gone !== undefined && t.gone.told !== true)
  if (!untold.length) return
  const keys = new Set(untold.map(threadKey))
  let told: IsItLiveThread[] = []
  await changeThreads($, ts => {
    told = ts.filter(x => keys.has(threadKey(x)) && x.gone !== undefined && x.gone.told !== true)
    return ts.map(x => (told.includes(x) && x.gone ? { ...x, gone: { ...x.gone, told: true as const } } : x))
  })
  for (const t of told) if (t.gone) $.ui.toast(threadGoneOf({ ...t, gone: t.gone }))
}

/**
 * The hold a turn end carries for threads owed a draft, or undefined. Held once per thread and
 * merge in a chain of turn ends, as the card's hold is, so a draft that cannot be saved never traps
 * the turn: the next end in the chain goes ahead, said.
 */
export async function draftHold($: EngineInterface, e: { stop_hook_active?: boolean }, owed: IsItLiveOwed[]): Promise<string | undefined> {
  await tellGone($)
  const unrelated = (await $.state.get(unrelatedRef)).value
  const due = owedThreads((await $.state.get(threadsRef)).value ?? [], (await $.state.get(landedRef)).value, unrelated)
  if (!due.length || (await inFlight($, owed))) return undefined
  const landed = (await $.state.get(landedRef)).value
  const keyOf = (t: IsItLiveThread) => `${threadKey(t)}@${draftOwedFrom(t, landed, unrelated)}`
  const held = (await $.state.get(draftRefusedRef)).value
  const before = e.stop_hook_active && held ? held : { keys: [], told: [] }
  const fresh = due.filter(t => !before.keys.includes(keyOf(t)))
  if (!fresh.length) {
    const untold = due.filter(t => !before.told.includes(keyOf(t)))
    if (untold.length) {
      $.ui.toast(draftLetGoOf(untold))
      await $.state.set(draftRefusedRef, { keys: before.keys, told: [...before.told, ...untold.map(keyOf)] })
    }
    return undefined
  }
  await $.state.set(draftRefusedRef, { keys: [...before.keys, ...fresh.map(keyOf)], told: before.told })
  return draftHoldOf(due, UNRELATED_TOOL)
}

export function registerDrafts(on: On): void {
  // #2653: the tool a session says its merges are unrelated with (registered by
  // registerUnrelated from register.ts's session.start, the one an event may have), answered here.
  on('tool.call', { tool: UNRELATED_TOOL }, async ($, e) => declareUnrelated($, e.agentId)).catch(($, e, next) => cutOwn('the is it live mod', next))

  // A thread Dan links to in his own words is where the session started (mod-kit's isDans: only
  // what he types, never a notification or another plugin's prompt), when in his first prompt and
  // before any merge; one linked later is recorded as pasted mid session (#2578). His prompts are
  // counted as far as the second, so isDans is asked of no later prompt without a link.
  on('prompt.submit', async ($, e, next) => {
    const line = await announcementLine($)
    const r = await next(line === '' ? e : { ...e, context: [...(e.context ?? []), line] })
    if (r.drop !== undefined) return r
    if (line !== '') await announcementLineSaid($)
    try {
      const found = threadsIn(String(e.text ?? ''))
      const typed = (await $.state.get(promptsRef)).value ?? 0
      if (!found.length && typed >= 2) return r
      if (!(await $.modkit.isDans({ origin: e.origin }))) return r
      if (typed < 2) await $.state.set(promptsRef, typed + 1)
      if (!found.length) return r
      const mid = (await underWay($, typed, 0)) ? { mid: true as const } : {}
      const at = await $.clock.now()
      // #2849: one step for the prompt, so links pasted together are equally recent.
      const step = await nextStep($)
      await changeThreads($, ts => [...ts, ...found.filter(t => !ts.some(x => threadKey(x) === threadKey(t))).map(t => ({ ...t, from: 'link' as const, at, step, ...mid }))])
    } catch (err) {
      $.ui.log(`is-it-live: could not record the Slack thread Dan linked to: ${msg(err)}`, { to: 'debug' })
    }
    return r
  })

  // Passed down first, so every guard beneath still judges the call; only one that went through counts.
  on('tool.call', async ($, e, next) => {
    const tool = String(e.tool)
    const reads = isSlackTool(tool, 'slack_read_thread')
    if (!reads && !isSlackTool(tool, 'slack_send_message_draft')) return next(e)
    const input = e as unknown as { channel_id?: unknown; message_ts?: unknown; thread_ts?: unknown; message?: unknown }
    const done = await next(e)
    try {
      // #2787: Slack saying a recorded thread no longer exists, to a draft or a read by anyone in
      // the session, means no draft can ever be saved there, so the hold stands down for it.
      const gone = threadGone(done)
      if (gone !== undefined) {
        const ts = reads ? input.message_ts : input.thread_ts
        if (typeof input.channel_id === 'string' && typeof ts === 'string') await markGone($, { channel: input.channel_id, ts }, gone, reads ? undefined : input.message)
        return done
      }
      if (reads) {
        // The thread the main session reads when it has none is its starting point; a later one,
        // or one a subagent reads, is research. Read once the session is under way (after Dan's
        // second prompt, or a merge), it is recorded as pasted mid session (#2578).
        if (e.agentId !== undefined || done.deny !== undefined || done.isError === true) return done
        if (typeof input.channel_id !== 'string' || typeof input.message_ts !== 'string') return done
        const t = { channel: input.channel_id, ts: input.message_ts }
        const mid = (await underWay($, (await $.state.get(promptsRef)).value ?? 0, 1)) ? { mid: true as const } : {}
        const at = await $.clock.now()
        const step = await nextStep($)
        await changeThreads($, ts => (ts.length ? ts : [{ ...t, from: 'read', at, step, ...mid }]))
        return done
      }
      // #3667, the channel case: a draft to a channel with no thread, by anyone in the session, is
      // judged as the draft of the announcement for agents that channel is owed (announcing.ts). It
      // counts only when Slack's answer holds a draft_id and the draft is the approved wording, which
      // draftSaved below does not ask: it reads any answer naming no error as saved.
      if (typeof input.channel_id === 'string' && (input.thread_ts === undefined || input.thread_ts === null || input.thread_ts === '')) {
        return await announcementDrafted($, { channel: input.channel_id, message: input.message }, done)
      }
      // A draft saved to a recorded thread, by anyone in the session, settles it.
      if (typeof input.channel_id !== 'string' || typeof input.thread_ts !== 'string' || !draftSaved(done)) return done
      const t = { channel: input.channel_id, ts: input.thread_ts }
      if (await recorded($, t)) await settle($, t)
    } catch (err) {
      $.ui.log(`is-it-live: could not record a Slack thread call: ${msg(err)}`, { to: 'debug' })
    }
    return done
  }).catch(watchesOnly)
}
