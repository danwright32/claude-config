// The seek for a bigger pick whose pull request merged with no result recorded, whichever way it
// merged: a command the merge hold judged, a script or an alias whose line never says merge, a
// merge through GitHub's API with its address filled in by the shell, or the website. The hold
// sees a command before it runs; this reads GitHub after, so it stops nothing and misses no route.
//
// One function does the seek, `picksMerged`, for the two callers that have picks to hand it: a
// session start (results.ts `resultsWaiting`), for the start folder's repository, and a look after
// a command (`mergedLooked`), for every repository a pick is kept for. A pick whose pass ended is
// written down from the pass. For one still passing GitHub is asked: about a branch, for its
// merged pull requests; about an issue, for the pull requests that close it. A pull request
// merged since the pick's claim is the job shipping, and the caller's `write` keeps it.
//
// What GitHub is asked is counted against two limits. A session start asks about SEEK_AT_START
// branches or issues. A look asks about SEEK_BUDGET, and one look in SEEK_EVERY_MS asks at all on
// this Mac, by the guard's clock: the look that writes its time into the store over the version it
// read. The ones asked longest ago go first, so a pick past the limit is reached by a later look.
//
// A caller can rely on: a read of GitHub that fails being said, and never taken for nothing
// merged (the pick is asked about again, and a failure is said again only after a read of it has
// worked), and so is a pull request gh lists without saying whether or when it merged; what the
// guard keeps of its looks, where it cannot be read, being said and costing a seek only the order
// it asks in; one outage of what it keeps of its looks being said in one line at a session start,
// and in one at a look, with what it costs; a merge found by a look being said to Dan once, in the
// session that is looking once he is there to read it, and never after a session start's list has
// said it; a merge a look found being said by that look where he is there, whether or not it could
// be kept as still to say; `mergedLooked` and `mergedSaid` never throwing; and a look where the
// guard keeps no pick costing no write.

import type { EngineInterface } from 'claude-code'
import { isCount, isTime } from './kept-values.ts'
import { askAnyAccount } from './mod-kit/ghaccounts.ts'
import { isFields } from './offer-format-4.ts'
import { absence } from './owed.ts'
import { clip, iso, placedIn, storeRead, storeWrite } from './passes.ts'
import { event } from './records.ts'
import { fault, ran, step, type Stepped } from './step.ts'
import { TRIES } from './versions.ts'

/** How many branches or issues a session start asks GitHub about. */
export const SEEK_AT_START = 3
/** How many branches or issues one look after a command asks GitHub about. */
export const SEEK_BUDGET = 6
/** How long after a look that asked GitHub the next one may ask, on this Mac. */
export const SEEK_EVERY_MS = 10 * 60 * 1000
const ASK_MS = 15_000
const DAY_MS = 24 * 60 * 60 * 1000
const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''

/** A bigger pick with no result on record: the job's subject, when it was claimed and last used, and the end of its pass once the guard saw it merge. */
export type Pick = { offer: string; subject: string; at: string; used: string; ended?: { at: string; pr?: number } }
/** How a caller keeps that a pick merged with no result: what it wrote, or undefined where it wrote nothing. */
export type Write<P, R> = (pick: P, main: string, pr: number | undefined, by: 'pass-ended' | 'github') => Promise<R | undefined>
/** Whether a failure of what the guard keeps of its looks has been said in this session start or this look. */
export type Outage = { said: boolean }
/** What a seek came to: each result written with its offer, what it asked of GitHub, and whether it said a failure of what the guard keeps of its looks. */
export type Seek<R> = { written: { offer: string; result: R }[]; asked: number; found: number; failed: number; waiting: number; outage: Outage }

// ---- What the store keeps of the looks ----

const SOUGHT_KEY = 'merged-sought'
/**
 * `at` is when a look last asked GitHub. `asked` is when each subject was last asked about.
 * `failing` holds the subjects whose last read failed and was said. `unsaid` holds the offers a
 * look wrote down as merged that Dan has not been said.
 */
type Sought = { v: 1; at: string | null; asked: Record<string, string>; failing: string[]; unsaid: string[] }
const EMPTY: Sought = { v: 1, at: null, asked: {}, failing: [], unsaid: [] }

const words = (v: unknown): v is string[] => Array.isArray(v) && v.every(s => typeof s === 'string')
const soughtRead = (v: unknown): Sought | undefined => {
  if (!isFields(v) || v.v !== 1 || (v.at !== null && !isTime(v.at)) || !isFields(v.asked) || !words(v.failing) || !words(v.unsaid)) return undefined
  const asked: Record<string, string> = {}
  for (const [subject, at] of Object.entries(v.asked)) {
    if (!isTime(at)) return undefined
    asked[subject] = at
  }
  return { v: 1, at: v.at, asked, failing: v.failing, unsaid: v.unsaid }
}

// The record with the version it is held at. One that does not read is said and started again:
// it holds nothing that cannot be made again, and left as it was it would stop every look.
async function soughtAt($: EngineInterface): Promise<{ sought: Sought; version: number }> {
  for (let i = 0; i < TRIES; i++) {
    const held = await storeRead($, SOUGHT_KEY)
    if (held.value === undefined || held.value === null) return { sought: EMPTY, version: held.version }
    const sought = soughtRead(held.value)
    if (sought !== undefined) return { sought, version: held.version }
    if (await storeWrite($, SOUGHT_KEY, EMPTY, held.version))
      await fault(
        $,
        'read what it keeps of its looks for merged picks',
        'that record is started again: GitHub may be asked again sooner than ten minutes after the last look, and a merge found and not yet said is listed at the next session start in its repository',
        new Error('what the store holds does not read as that record'),
      )
  }
  throw new Error('what it keeps of its looks for merged picks was changed by another write each time it was read')
}

// One change to the record, written over the version it was read at. `change` answers undefined to leave it as it is.
async function soughtChanged($: EngineInterface, change: (s: Sought) => Sought | undefined): Promise<void> {
  for (let i = 0; i < TRIES; i++) {
    const held = await soughtAt($)
    const next = change(held.sought)
    if (next === undefined || (await storeWrite($, SOUGHT_KEY, next, held.version))) return
  }
  throw new Error('what it keeps of its looks for merged picks was changed by another write each time it was tried')
}

// One step on the record. An outage of the store fails each such step of a session start or of a
// look in turn, so the first to fail is said, with what the outage costs from there on, and one
// that fails after it is not said again.
async function recordStep<T>($: EngineInterface, outage: Outage, doing: string, so: string, work: () => Promise<T>): Promise<Stepped<T>> {
  if (outage.said)
    return work().then(
      value => ({ value }),
      (err: unknown) => ({ said: '', err }),
    )
  const s = await step($, doing, so, work)
  if ('said' in s) outage.said = true
  return s
}

// What an outage costs past the step it is said at: the steps after that one fail unsaid.
const RESAID = 'a look after a command may say once more a pick this start lists as merged'
const AT_NEXT_START = 'listed at the next session start in its repository and said by no look'
const UNKEPT = `a merge this look finds with nobody there to read it may be ${AT_NEXT_START}`
const SAID_LATER = 'each is said by a later look, or listed at the next session start in its repository'

// ---- What GitHub is asked ----

type Merged = { number: number; at: number }
const sinceOnly = (merged: readonly Merged[], sinceMs: number): Merged[] => merged.filter(m => m.at >= sinceMs).sort((a, b) => a.at - b.at)
// One pull request of gh's answer: its merge, or none where it says it has not merged. One that
// does not say whether or when it merged throws: left out, it would read as not merged.
const mergesOf = (p: unknown, merged: (p: Record<string, unknown>) => unknown): Merged[] => {
  const is = isFields(p) ? merged(p) : undefined
  if (is === false) return []
  if (!isFields(p) || is !== true || !isCount(p.number) || !isTime(p.mergedAt)) throw new Error('gh listed a pull request without saying whether or when it merged')
  return [{ number: p.number, at: Date.parse(p.mergedAt) }]
}
// What gh answers a question asked in `main`, as any account it is logged in to. Throws where none answers.
async function answered($: EngineInterface, main: string, args: string[]): Promise<unknown> {
  const r = await askAnyAccount((argv, env) => ran($, argv, { cwd: main, timeoutMs: ASK_MS, ...(env ? { env } : {}) }), args)
  if ('failures' in r) throw new Error(clip(firstLine(r.failures[0]?.stderr ?? '') || 'gh gave no reason'))
  return JSON.parse(r.stdout)
}

// The pull requests of `branch` merged since `sinceMs`, earliest first, as GitHub lists them. Throws where it cannot be asked.
export async function branchMerged($: EngineInterface, main: string, branch: string, sinceMs: number): Promise<Merged[]> {
  const listed = await answered($, main, ['pr', 'list', '--head', branch, '--state', 'merged', '--json', 'number,mergedAt', '--limit', '20'])
  if (!Array.isArray(listed)) throw new Error("gh's answer does not read as a list of pull requests")
  return sinceOnly(
    listed.flatMap((p: unknown) => mergesOf(p, () => true)),
    sinceMs,
  )
}

// gh fills {owner} and {repo} in from the repository of the folder it runs in.
const CLOSERS = 'query($owner:String!,$name:String!,$issue:Int!){repository(owner:$owner,name:$name){issue(number:$issue){closedByPullRequestsReferences(first:50,includeClosedPrs:true){totalCount nodes{number merged mergedAt}}}}}'

// The pull requests GitHub lists as closing `issue` that merged since `sinceMs`, earliest first. Throws where it cannot be asked.
async function issueMerged($: EngineInterface, main: string, issue: number, sinceMs: number): Promise<Merged[]> {
  const answer = await answered($, main, ['api', 'graphql', '-F', 'owner={owner}', '-F', 'name={repo}', '-F', `issue=${issue}`, '-f', `query=${CLOSERS}`])
  const repository = isFields(answer) && isFields(answer.data) ? answer.data.repository : undefined
  const closers = isFields(repository) && isFields(repository.issue) ? repository.issue.closedByPullRequestsReferences : undefined
  if (!isFields(closers) || !Array.isArray(closers.nodes) || !isCount(closers.totalCount)) throw new Error("gh's answer does not read as the pull requests that close an issue")
  // One left out could be the merge, so a list cut short is no answer.
  if (closers.totalCount > closers.nodes.length) throw new Error(`GitHub lists ${closers.totalCount} pull requests as closing the issue and gave ${closers.nodes.length} of them`)
  return sinceOnly(
    closers.nodes.flatMap((p: unknown) => mergesOf(p, x => x.merged)),
    sinceMs,
  )
}

// ---- The seek ----

type Due<P> = { subject: string; main: string; branch: string | null; issue: number | null; shown: string; picks: P[] }

/** When the earliest of `picks` was claimed. Throws where one does not say when: every merge would compare as before its claim, and the pick would read as not merged. */
export const earliestClaim = (picks: readonly { at: string }[]): number => {
  const at = Math.min(...picks.map(p => Date.parse(p.at)))
  if (Number.isNaN(at)) throw new Error('a pick for it does not say when it was claimed')
  return at
}

/**
 * The seek, for the picks handed in that stand in one of `mains`: each whose pass ended is kept as
 * merged from the pass, and of the rest up to `asks` branches or issues are asked about, the ones
 * asked longest ago first, a branch ahead of an issue, then the ones worked on last. A subject
 * claimed under several picks is asked about once, from its earliest claim, and each pick takes
 * the first merge since its own. A look (`mid`) leaves out a subject asked about within
 * SEEK_EVERY_MS, and says a failure only where the last read of that subject did not fail.
 */
export async function picksMerged<P extends Pick, R>($: EngineInterface, picks: readonly P[], mains: readonly string[], write: Write<P, R>, look: { asks: number; mid: boolean }): Promise<Seek<R>> {
  const now = await $.clock.now()
  const done = new Set<string>()
  const seek: Seek<R> = { written: [], asked: 0, found: 0, failed: 0, waiting: 0, outage: { said: false } }
  const keep = async (p: P, main: string, pr: number | undefined, by: 'pass-ended' | 'github') => {
    done.add(p.offer)
    const result = await write(p, main, pr, by)
    if (result !== undefined) seek.written.push({ offer: p.offer, result })
  }
  const placed = picks.flatMap(p => {
    for (const main of mains) {
      const at = placedIn(p.subject, main)
      if (at !== undefined) return [{ p, main, at }]
    }
    return []
  })
  for (const { p, main } of placed) if (p.ended !== undefined && !done.has(p.offer)) await keep(p, main, p.ended.pr, 'pass-ended')
  const due = new Map<string, Due<P>>()
  for (const { p, main, at } of placed) {
    if (p.ended !== undefined || done.has(p.offer)) continue
    const held = due.get(p.subject)
    if (held !== undefined) held.picks.push(p)
    else due.set(p.subject, { subject: p.subject, main, ...at, picks: [p] })
  }
  if (!due.size) return seek
  // A record that cannot be read costs the order the picks are asked about in, and no more.
  const read = await recordStep(
    $,
    seek.outage,
    'read when it last asked GitHub about the bigger picks',
    look.mid
      ? `they are asked about as if none had been asked about before: one asked about at the last look may be asked about again, a read of GitHub that failed before may be said again, and ${UNKEPT}`
      : `they are asked about as if none had been asked about before: the same ones may be asked about again before the others, and ${RESAID}`,
    () => soughtAt($),
  )
  const before = 'said' in read ? EMPTY : read.value.sought
  const last = (d: Due<P>) => Date.parse(before.asked[d.subject] ?? '') || 0
  const used = (d: Due<P>) => Math.max(...d.picks.map(p => Date.parse(p.used)))
  const order = [...due.values()].filter(d => !look.mid || now - last(d) >= SEEK_EVERY_MS).sort((a, b) => last(a) - last(b) || Number(a.branch === null) - Number(b.branch === null) || used(b) - used(a))
  const failed: string[] = []
  const worked: string[] = []
  const asked: Record<string, string> = {}
  for (const d of order) {
    if (d.picks.every(p => done.has(p.offer))) continue
    if (seek.asked >= look.asks) {
      seek.waiting += 1
      continue
    }
    seek.asked += 1
    asked[d.subject] = iso(now)
    const ask = async () => {
      const since = earliestClaim(d.picks)
      return d.branch !== null ? branchMerged($, d.main, d.branch, since) : issueMerged($, d.main, d.issue ?? 0, since)
    }
    // The failure reaches the step as it was thrown, so a gone folder is still said as one.
    const s: Stepped<Merged[]> =
      look.mid && before.failing.includes(d.subject)
        ? await ask().then(
            value => ({ value }),
            (err: unknown) => ({ said: '', err }),
          )
        : await step($, `ask GitHub whether the bigger pick for ${d.shown} merged with no result`, look.mid ? 'it is asked again at a later look, and nothing is written down for it until GitHub answers' : 'it is not listed at this start', ask)
    if ('said' in s) {
      failed.push(d.subject)
      continue
    }
    worked.push(d.subject)
    for (const p of d.picks) {
      // Each pick takes the first merge since its own claim, as it would asked alone.
      const pr = s.value.find(m => m.at >= Date.parse(p.at))?.number
      if (pr === undefined || done.has(p.offer)) continue
      seek.found += 1
      await keep(p, d.main, pr, 'github')
    }
  }
  seek.failed = failed.length
  if (seek.asked)
    await recordStep($, seek.outage, 'keep when it asked GitHub about the bigger picks', `the same ones may be asked about again before the others, and ${look.mid ? UNKEPT : RESAID}`, () =>
      soughtChanged($, s => {
        // A subject not asked about for a day is no longer anybody's: its pick has a result, or its checkout is gone.
        const kept = Object.fromEntries(Object.entries({ ...s.asked, ...asked }).filter(([, at]) => now - Date.parse(at) < DAY_MS))
        return { ...s, asked: kept, failing: [...new Set([...s.failing.filter(f => f in kept && !worked.includes(f)), ...failed])] }
      }),
    )
  return seek
}

// ---- A look after a command ----

const lookRef = { plugin: 'bigger-is-better', key: 'merged' } as const

/** What a look is handed: the picks with no result and the main working trees they are kept for, how one found merged is kept, and the lines that say the ones named. */
export type Open<P, R> = { picks: () => Promise<{ picks: P[]; mains: string[] }>; write: Write<P, R>; lines: (offers: readonly string[]) => Promise<string[]> }

// The merges a look wrote down and nobody has said, said where Dan is there to read them. The
// ones on the record come off it before they are said, over the version read, so two sessions
// looking at once say them once between them. `unkept` are the ones this look found and could not
// put on the record: no other look can read them, so they are said first and whatever the record does.
async function unsaidSaid($: EngineInterface, lines: Open<never, never>['lines'], unkept: readonly string[], outage: Outage): Promise<void> {
  const here = async () => {
    const there = await absence($)
    return there.absent === null && there.headless === false
  }
  const say = async (offers: readonly string[], said: readonly string[]) => {
    for (const line of said) await $.ui.log(line)
    if (said.length) await event($, 'result-missing-said', { offers: [...offers] })
  }
  if (unkept.length && (await here())) await say(unkept, await lines(unkept))
  const read = await recordStep($, outage, 'read the merged picks it keeps as still to say', SAID_LATER, () => soughtAt($))
  if ('said' in read) return
  const held = read.value
  const offers = held.sought.unsaid
  if (!offers.length || !(await here())) return
  const said = await lines(offers)
  const taken = await recordStep($, outage, 'keep that it is saying the merged picks it kept as still to say', SAID_LATER, () => storeWrite($, SOUGHT_KEY, { ...held.sought, unsaid: [] }, held.version))
  if ('said' in taken || !taken.value) return
  await say(offers, said)
}

/**
 * A look for bigger picks merged with no result, once a command has returned. A session looks
 * once in SEEK_EVERY_MS, and of the sessions on this Mac one in SEEK_EVERY_MS asks GitHub. What it
 * finds is kept as still to say, and said in this session where Dan is there; what it finds and
 * cannot keep is said then too. Never throws.
 */
export async function mergedLooked<P extends Pick, R>($: EngineInterface, open: Open<P, R>): Promise<void> {
  await step($, 'look for bigger picks whose pull request merged with no result', 'one that merged is found by a later look, or at the next session start in its repository', async () => {
    const now = await $.clock.now()
    const state: unknown = (await $.state.get(lookRef)).value
    const looked = isFields(state) && typeof state.looked === 'number' ? state.looked : undefined
    if (looked !== undefined && now - looked < SEEK_EVERY_MS) return
    await $.state.set(lookRef, { looked: now })
    const { picks, mains } = await open.picks()
    let outage: Outage = { said: false }
    const unkept: string[] = []
    if (picks.length) {
      const held = await soughtAt($)
      const due = held.sought.at === null || now - Date.parse(held.sought.at) >= SEEK_EVERY_MS
      // A write another session got in first is that session's look.
      if (due && (await storeWrite($, SOUGHT_KEY, { ...held.sought, at: iso(now) }, held.version))) {
        const seek = await picksMerged($, picks, mains, open.write, { asks: SEEK_BUDGET, mid: true })
        outage = seek.outage
        const offers = seek.written.map(w => w.offer)
        // The seek has written these down, so a later look finds none of them: one this write does not keep is said by this look or by none.
        if (offers.length) {
          const kept = await recordStep($, outage, 'keep that the merged picks it found are still to say', `each is said now where Dan is there to read it, and otherwise ${AT_NEXT_START}`, () =>
            soughtChanged($, s => ({ ...s, unsaid: [...new Set([...s.unsaid, ...offers])] })),
          )
          if ('said' in kept) unkept.push(...offers)
        }
        if (seek.asked) await event($, 'merged-sought', { asked: seek.asked, budget: SEEK_BUDGET, found: seek.found, failed: seek.failed, waiting: seek.waiting })
      }
    }
    await unsaidSaid($, open.lines, unkept, outage)
  })
}

/**
 * A session start's list has said the picks of `offers` merged with no result, so no look says
 * them after it. `outage` is the seek's of that start: a failure here after one it said is not
 * said again. Never throws.
 */
export async function mergedSaid($: EngineInterface, offers: readonly string[], outage: Outage): Promise<void> {
  await recordStep($, outage, 'keep that this start said the picks merged with no result', 'a look after a command may say one of them once more', () =>
    soughtChanged($, s => (s.unsaid.some(o => offers.includes(o)) ? { ...s, unsaid: s.unsaid.filter(o => !offers.includes(o)) } : undefined)),
  )
}
