import type { EngineInterface } from 'claude-code'
import type { IsItLiveAnnounceDone, IsItLiveAnnounceRead, IsItLiveAnnouncement } from '../types/index.d.ts'
import {
  ARMED_MS,
  type Asked,
  type Claimed,
  type FoundMerge,
  type Judged,
  type Kept,
  type KnownMerges,
  NO_WORDING,
  READ_KEY,
  OWED,
  DONE,
  type Pressed,
  type Said,
  type Standing,
  type Unapproved,
  alreadySettledOf,
  announceLetGoOf,
  announceRow,
  armedOf,
  armedUnreadOf,
  askedOf,
  cardUnapprovedOf,
  claimArgv,
  claimedOf,
  draftChangedOf,
  draftNotCheckedOf,
  draftUncheckedAgainstOf,
  draftUncheckedOf,
  draftUncomparableOf,
  draftUnmatchedOf,
  notCopiedOf,
  unapprovedOf,
  firstPromptOf,
  holdOf,
  listOf,
  foundLineOf,
  startLineOf,
  cardDraftOf,
  cardDraftedOf,
  cardUndraftableOf,
  cardUnreadOf,
  cardWaitsOf,
  doneKey,
  draftKey,
  draftOutcomeOf,
  draftable,
  entryFrom,
  hasRow,
  idOf,
  isHeld,
  isReadDue,
  judgeArgv,
  judgedOf,
  keptOf,
  knownOf,
  labelsOf,
  mergedAtOf,
  notArmedOf,
  notKeptOf,
  outKey,
  owedKey,
  pressUnreadOf,
  readOf,
  readerArgv,
  rowIdOf,
  settledOf,
  sinceOf,
  sweepArgv,
  sweptOf,
  unpinnedOf,
  unreadKeyOf,
  unreadMergesOf,
  unreadOf,
  unreadPromptOf,
  unsettledOf,
} from './announce.ts'
import { MOD, type State, isOut } from './card.ts'
import { errorText } from './mod-kit/skew.ts'
import { NEVER, UNASKED } from './threads.ts'

const msg = (err: unknown) => errorText(err, MOD)
const SAID: Said = { never: NEVER, unasked: UNASKED }

const askedRef = { plugin: 'is-it-live', key: 'announceAsked' } as const
const refusedRef = { plugin: 'is-it-live', key: 'announceRefused' } as const
const lineRef = { plugin: 'is-it-live', key: 'announceLine' } as const
const readSaidRef = { plugin: 'is-it-live', key: 'announceReadSaid' } as const
const pinnedRef = { plugin: 'is-it-live', key: 'announcePinned' } as const

// Every change to what this session asked for goes through here, so two at once both land.
async function changeAsked($: EngineInterface, change: (ids: string[]) => string[]): Promise<void> {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(askedRef)
    if ((await $.state.set(askedRef, change(held.value ?? []), { ifVersion: held.version })).isSet) return
  }
  throw new Error('the list of announcements this session asked a draft of kept changing under it')
}
// And every change to the rows it pinned. Its own copy of the loop above, not one function taking
// the reference: the engine reads a state reference where it is written, and refuses to load a
// module that hands $.state one it cannot read there.
async function changePinned($: EngineInterface, change: (ids: string[]) => string[]): Promise<void> {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(pinnedRef)
    if ((await $.state.set(pinnedRef, change(held.value ?? []), { ifVersion: held.version })).isSet) return
  }
  throw new Error('the list of announcements this session pinned a row for kept changing under it')
}

// #3847: the rows whose Not announcing is armed (types/index.d.ts says what is kept). Its own copy
// of the loop once more, for the reason given above.
const armedRef = { plugin: 'is-it-live', key: 'announceArmed' } as const
async function changeArmed($: EngineInterface, change: (armed: Record<string, number>) => Record<string, number>): Promise<void> {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(armedRef)
    if ((await $.state.set(armedRef, change(held.value ?? {}), { ifVersion: held.version })).isSet) return
  }
  throw new Error('the list of rows whose Not announcing is armed kept changing under it')
}
const without = (armed: Record<string, number>, row: string): Record<string, number> => Object.fromEntries(Object.entries(armed).filter(([k]) => k !== row))

// Whether a row's Not announcing is armed now: by the clock, never by whether the timer that puts
// its label back has run, so a Mac too busy to run it cannot leave a button armed.
async function isArmed($: EngineInterface, row: string): Promise<boolean> {
  const until = ((await $.state.get(armedRef)).value ?? {})[row]
  return until !== undefined && (await $.clock.now()) < until
}

// Forgets that a row is armed, and answers whether anything was kept for it, in time or not: its
// label may still read Confirm. A failure is answered as kept, so the caller draws the label again.
async function disarm($: EngineInterface, row: string): Promise<boolean> {
  try {
    let kept = false
    await changeArmed($, armed => {
      kept = row in armed
      return kept ? without(armed, row) : armed
    })
    return kept
  } catch (err) {
    $.ui.log(`is-it-live: could not forget that Not announcing was armed on ${row}: ${msg(err)}`, { to: 'debug' })
    return true
  }
}

async function pinAnnouncement($: EngineInterface, s: Standing): Promise<string | undefined> {
  try {
    const id = idOf(s.a.repo, s.a.pr)
    await $.modkit.bandRow(announceRow(MOD, s, await isArmed($, rowIdOf(id))) as never)
    await changePinned($, ids => (ids.includes(id) ? ids : [...ids, id]))
    return undefined
  } catch (err) {
    return msg(err)
  }
}

// Takes a row down by its id, or answers why it could not. The row is forgotten only once it is down,
// and a row that is down is not armed.
async function takeDown($: EngineInterface, row: string): Promise<string | undefined> {
  try {
    await $.modkit.clearBandRow({ mod: MOD, id: row })
    await changePinned($, ids => ids.filter(id => rowIdOf(id) !== row))
    await disarm($, row)
    return undefined
  } catch (err) {
    return msg(err)
  }
}

// Arms a row's Not announcing (#3847), or answers why it could not: kept in this session's state,
// then drawn under its Confirm label, then timed. Armed only when all three happened, since a second
// press confirms the label and nothing else. What could not be finished is undone.
async function arm($: EngineInterface, s: Standing, row: string): Promise<string | undefined> {
  try {
    const until = (await $.clock.now()) + ARMED_MS
    await changeArmed($, armed => ({ ...armed, [row]: until }))
    const why = await pinAnnouncement($, s)
    if (why !== undefined) throw new Error(why)
    $.clock.after(ARMED_MS, () => void putBack($, row, until))
    return undefined
  } catch (err) {
    await disarm($, row)
    await drawAtRest($, s, row)
    return msg(err)
  }
}

// Draws a row again once its arming was forgotten, so its label reads Not announcing. One that
// cannot be drawn keeps the Confirm label over a button that is not armed, whose next press is a
// first press: the harmless side, noted in the debug log.
async function drawAtRest($: EngineInterface, s: Standing, row: string): Promise<void> {
  const why = await pinAnnouncement($, s)
  if (why !== undefined) $.ui.log(`is-it-live: the row ${row} could not be drawn again with Not announcing: ${why}`, { to: 'debug' })
}

// The armed time is up, or the session is starting again (`until` absent): the row goes back to Not
// announcing with nothing settled, or comes down where it was settled meanwhile. A row armed again
// since holds another time and is left alone. It says nothing: the label is the news.
async function putBack($: EngineInterface, row: string, until?: number): Promise<void> {
  try {
    let ours = false
    await changeArmed($, armed => {
      ours = row in armed && (until === undefined || armed[row] === until)
      return ours ? without(armed, row) : armed
    })
    if (!ours) return
    const found = await announcementOfRow($, row)
    const why = found && !found.isSettled ? await pinAnnouncement($, found.standing) : await takeDown($, row)
    if (why !== undefined) $.ui.log(`is-it-live: the row ${row} could not be put back once Not announcing was no longer armed: ${why}`, { to: 'debug' })
  } catch (err) {
    $.ui.log(`is-it-live: the row ${row} could not be put back once Not announcing was no longer armed: ${msg(err)}`, { to: 'debug' })
  }
}

async function sweepRows($: EngineInterface): Promise<void> {
  const pinned = (await $.state.get(pinnedRef)).value ?? []
  if (!pinned.length) return
  const owed = await announcementsOwed($)
  for (const id of pinned) {
    const s = owed.find(o => idOf(o.a.repo, o.a.pr) === id)
    const why = s ? await pinAnnouncement($, s) : await takeDown($, rowIdOf(id))
    if (why !== undefined) $.ui.log(`is-it-live: the row of an announcement for agents (${id}) could not be ${s ? 'drawn again' : 'taken down'}: ${why}`, { to: 'debug' })
  }
}

async function keptUnder($: EngineInterface, id: string): Promise<Kept> {
  return keptOf(await $.store.get(owedKey(id)), await $.store.get(doneKey(id)), await $.store.get(draftKey(id)))
}

export async function announcementKept($: EngineInterface, repo: string, pr: number): Promise<Kept> {
  return keptUnder($, idOf(repo, pr))
}

type KeptEntry = Kept & { entry: IsItLiveAnnouncement }

async function everyKept($: EngineInterface): Promise<KeptEntry[]> {
  const all: KeptEntry[] = []
  for (const k of await $.store.keys()) {
    if (!k.startsWith(OWED)) continue
    const kept = await keptUnder($, k.slice(OWED.length))
    if (kept.entry) all.push({ ...kept, entry: kept.entry })
  }
  return all.sort((a, b) => sinceOf(a.entry) - sinceOf(b.entry))
}

async function standingNow($: EngineInterface, kept: KeptEntry): Promise<Standing> {
  const out = (await $.store.get(outKey(idOf(kept.entry.repo, kept.entry.pr)))) as { at?: unknown } | null | undefined
  return {
    a: kept.entry,
    isOut: out !== undefined,
    ...(typeof out?.at === 'number' ? { outAt: out.at } : {}),
    ...(kept.draft ? { draft: kept.draft } : {}),
    ...(kept.isMarkedBeforeDraft ? { isMarkedBeforeDraft: kept.isMarkedBeforeDraft } : {}),
  }
}

/**
 * Whether GitHub should be asked about a merged pull request's announcement: not once it is settled,
 * and not while an entry that reads is kept. One kept with a why is asked for again, since what could
 * not be told then (a registry that would not read) may be told now.
 */
export async function announcementUnread($: EngineInterface, repo: string, pr: number): Promise<boolean> {
  const { entry, done } = await announcementKept($, repo, pr)
  return done === undefined && (entry === undefined || entry.why !== undefined)
}

/**
 * Keeps what a merged pull request owes, from GitHub's answer about its labels and description
 * (`read`, which register.ts asks as each account): the merge gate's reader is run on it, and an
 * answer of owed or unknown is written whole under the pull request's own key. Safe to run twice and
 * from two sessions at once: the same answer writes the same entry, first kept time aside, an entry
 * that reads is not replaced by one that does not (but for the instant said below, which the next
 * card mends), and that it was settled is another key, which
 * this never writes. What could not be told at all is said to Dan and handed back, never kept as
 * owed on a guess: the card asks again.
 */
export async function noteAnnouncement($: EngineInterface, repo: string, pr: number, read: { out: string } | { error: string }): Promise<Asked> {
  const labels = labelsOf(read)
  let asked: Asked
  if (labels.kind === 'none') asked = { kind: 'none' }
  else if (labels.kind === 'unread') asked = labels
  else {
    try {
      const r = await $.process.run(readerArgv((await $.env.get('HOME')) ?? '', repo), { stdin: labels.json, timeoutMs: 20_000 })
      asked = askedOf(r)
    } catch (err) {
      asked = { kind: 'unread', why: `the merge gate's reader could not be run: ${msg(err)}` }
    }
  }
  if (asked.kind === 'unread') $.ui.toast(unreadOf({ repo, pr }, asked.why))
  if (asked.kind !== 'owed' && asked.kind !== 'unknown') return asked
  // Read once the reader has answered, as near the write as the store allows (it has no way to
  // refuse a write made on a stale read): a whole entry another session kept while the reader ran is
  // kept. One written in the instant between this read and the write below can still be replaced by
  // an entry with a why, which the next card asks about again and mends.
  const at = await $.clock.now()
  const before = await announcementKept($, repo, pr)
  if (before.entry && before.entry.why === undefined) return asked
  // Nor is one written once it is settled: settled is never taken back, here or by any reader.
  if (before.done) return asked
  await $.store.set(owedKey(idOf(repo, pr)), entryFrom(repo, pr, asked, before.entry?.at ?? at, mergedAtOf(read) ?? before.entry?.mergedAt))
  return asked
}

export async function announcementsOwed($: EngineInterface): Promise<Standing[]> {
  const out: Standing[] = []
  for (const kept of await everyKept($)) if (!kept.done) out.push(await standingNow($, kept))
  return out
}

// Whether the wording kept for an announcement is the wording its pull request merged on, by the
// hooks' one check (announce.ts says why it is asked). A check that could not be run is unchecked,
// never approved.
async function claimed($: EngineInterface, a: IsItLiveAnnouncement): Promise<Claimed> {
  try {
    return claimedOf(await $.process.run(claimArgv((await $.env.get('HOME')) ?? '', a.repo, a.pr), { stdin: a.text, timeoutMs: 30_000 }))
  } catch (err) {
    return { state: 'unchecked', why: `the check could not be run: ${msg(err)}` }
  }
}

// The same check, asked from a press. Claude Code cuts a press off at 10 seconds whatever it is
// waiting on (#744), so the check gets 6 of them here, leaving the rest for the store reads before
// it and the copy after, and is itself told to wait no more than 4 on the record, so a slow one
// answers with its own reason before this limit ends it (L842). One that does not answer in time is
// unread or unchecked: Copy then copies nothing and says why, writes nothing, and the next press
// asks again. The check reads one file on this Mac, so it answers in well under a second unless the
// Mac is starved.
async function claimedAtPress($: EngineInterface, a: IsItLiveAnnouncement): Promise<Claimed> {
  try {
    return claimedOf(await $.process.run(claimArgv((await $.env.get('HOME')) ?? '', a.repo, a.pr, 4_000), { stdin: a.text, timeoutMs: 6_000 }))
  } catch (err) {
    return { state: 'unchecked', why: `the check could not be run: ${msg(err)}` }
  }
}

async function keepUnapproved($: EngineInterface, a: IsItLiveAnnouncement, c: Unapproved): Promise<IsItLiveAnnouncement> {
  const kept: IsItLiveAnnouncement = { ...a, why: unapprovedOf(c) }
  await $.store.set(owedKey(idOf(a.repo, a.pr)), kept)
  return kept
}

async function settle($: EngineInterface, a: { repo: string; pr: number }, how: 'sent' | 'not-announcing'): Promise<void> {
  await $.store.set(doneKey(idOf(a.repo, a.pr)), { how, at: await $.clock.now() } satisfies IsItLiveAnnounceDone)
}

export async function announcementAtCard($: EngineInterface, repo: string, pr: number, state: State, asked: Asked | undefined): Promise<string[]> {
  try {
    const before = await announcementKept($, repo, pr)
    const { entry, done } = before
    if (done) return []
    if (!entry) return asked?.kind === 'unread' ? [cardUnreadOf({ repo, pr }, asked.why)] : []
    if (!isOut(state)) return [before.draft ? cardDraftedOf(entry) : cardWaitsOf(entry)]
    if (!(await standingNow($, { ...before, entry })).isOut) await $.store.set(outKey(idOf(repo, pr)), { at: await $.clock.now() })
    let kept = entry
    let refused: Unapproved | undefined
    if (draftable(entry)) {
      const c = await claimed($, entry)
      if (c.state !== 'approved') {
        refused = c
        kept = await keepUnapproved($, entry, c)
      }
    }
    const unpinned = await pinAnnouncement($, await standingNow($, { ...before, entry: kept }))
    const notes = unpinned === undefined ? [] : [unpinnedOf(kept, unpinned)]
    if (before.draft) return [cardDraftedOf(kept), ...notes]
    if (refused) return [cardUnapprovedOf(kept, refused, unpinned === undefined), ...notes]
    if (!draftable(kept)) return [cardUndraftableOf(kept, unpinned === undefined), ...notes]
    await changeAsked($, ids => (ids.includes(idOf(repo, pr)) ? ids : [...ids, idOf(repo, pr)]))
    return [cardDraftOf(kept, SAID), ...notes]
  } catch (err) {
    return [cardUnreadOf({ repo, pr }, `what is kept for it could not be read or written: ${msg(err)}`)]
  }
}

type Called = { deny?: unknown; isError?: unknown; text?: unknown; result?: unknown; context?: readonly string[] }
const answerText = (o: Called): string => (typeof o.text === 'string' ? o.text : typeof o.result === 'string' ? o.result : JSON.stringify(o.result ?? ''))

async function judge($: EngineInterface, compared: IsItLiveAnnouncement[], owed: number, message: unknown, done: Called): Promise<Judged> {
  try {
    const stdin = JSON.stringify({ texts: compared.map(a => a.text), ...(owed === 1 ? { wanted: 0 } : {}), message, answer: { text: answerText(done), isError: done.isError === true } })
    return judgedOf(await $.process.run(judgeArgv((await $.env.get('HOME')) ?? ''), { stdin, timeoutMs: 20_000 }), compared.length)
  } catch (err) {
    return { state: 'unjudged', why: `the judgement could not be run: ${msg(err)}` }
  }
}

async function pinIfDue($: EngineInterface, a: IsItLiveAnnouncement): Promise<boolean> {
  const s = await standingNow($, { ...(await announcementKept($, a.repo, a.pr)), entry: a })
  return hasRow(s, await $.clock.now()) && (await pinAnnouncement($, s)) === undefined
}

async function keepDraft($: EngineInterface, a: IsItLiveAnnouncement, at: number, draftId: string): Promise<void> {
  await $.store.set(draftKey(idOf(a.repo, a.pr)), { at, draftId })
}

async function keepChecked($: EngineInterface, a: IsItLiveAnnouncement): Promise<IsItLiveAnnouncement> {
  if (a.why === undefined) return a
  const { why: _mended, ...checked } = a
  await $.store.set(owedKey(idOf(a.repo, a.pr)), checked)
  return checked
}

const comparedWith = (kept: KeptEntry[], channel: string): { undrafted: KeptEntry[]; all: KeptEntry[] } => {
  const there = kept.filter(k => k.entry.channel === channel && k.entry.text.trim() !== '')
  const undrafted = there.filter(k => !k.done && !k.draft)
  return { undrafted, all: [...undrafted, ...there.filter(k => !k.done && k.draft), ...there.filter(k => k.done?.how === 'sent' && !k.draft)] }
}

export async function announcementDrafted<T extends Called>($: EngineInterface, call: { channel: string; message: unknown }, done: T): Promise<T> {
  if (done.deny !== undefined) return done
  const tell = (toast: string, context: string): T => {
    $.ui.toast(toast)
    return { ...done, context: [...(done.context ?? []), context] }
  }
  let savedAs: IsItLiveAnnouncement | undefined
  try {
    const answeredAt = await $.clock.now()
    const { undrafted, all } = comparedWith(await everyKept($), call.channel)
    if (!all.length) return done
    const j = await judge($, all.map(k => k.entry), undrafted.length, call.message, done)
    if (j.state !== 'saved') {
      const [one, ...others] = undrafted
      if (!one) {
        if (j.state !== 'unjudged') return done
        const unchecked = draftUncheckedAgainstOf(all.map(k => k.entry), call.channel, j.why)
        return tell(unchecked.toast, unchecked.context)
      }
      let owed = one.entry
      if (!others.length && j.state === 'differs' && owed.why !== undefined) {
        const c = await claimed($, owed)
        if (c.state !== 'approved') {
          await pinIfDue($, await keepUnapproved($, owed, c))
          const uncomparable = draftUncomparableOf(owed, c, NEVER)
          return tell(uncomparable.toast, uncomparable.context)
        }
        owed = await keepChecked($, owed)
      }
      const said = others.length ? draftUnmatchedOf(undrafted.map(k => k.entry), call.channel, j, NEVER) : draftOutcomeOf(owed, j, NEVER, await pinIfDue($, owed))
      return tell(said.toast, said.context)
    }
    const k = all[j.match] as KeptEntry
    const c = await claimed($, k.entry)
    if (c.state === 'changed') {
      if (!k.done) await pinIfDue($, await keepUnapproved($, k.entry, c))
      const said = draftChangedOf(k.entry, k.done !== undefined)
      return tell(said.toast, said.context)
    }
    const a = c.state === 'approved' ? await keepChecked($, k.entry) : await keepUnapproved($, k.entry, c)
    await keepDraft($, a, answeredAt, j.draftId)
    savedAs = a
    const row = await pinIfDue($, a)
    const said = c.state === 'approved' ? draftOutcomeOf(a, j, NEVER, row) : draftUncheckedOf(a, c)
    return tell(said.toast, said.context)
  } catch (err) {
    const why = draftNotCheckedOf(call.channel, savedAs, msg(err))
    return tell(why, `${why} Tell Dan that.`)
  }
}

async function pinOwed($: EngineInterface, all: Standing[]): Promise<{ rows: number; unpinned: { a: IsItLiveAnnouncement; why: string }[] }> {
  const now = await $.clock.now()
  const unpinned: { a: IsItLiveAnnouncement; why: string }[] = []
  let rows = 0
  for (const s of all) {
    if (!hasRow(s, now)) continue
    const why = await pinAnnouncement($, s)
    if (why === undefined) rows++
    else unpinned.push({ a: s.a, why })
  }
  return { rows, unpinned }
}

export async function announcementList($: EngineInterface): Promise<string> {
  let listed: string
  try {
    const all = await announcementsOwed($)
    const { unpinned } = await pinOwed($, all)
    await sweepRows($)
    listed = listOf(all, await $.clock.now()) + unpinned.map(u => `\n\n${unpinnedOf(u.a, u.why, true)}`).join('')
  } catch (err) {
    listed = `\n\nThe announcements for agents not marked sent could not be read (${msg(err)}).`
  }
  try {
    const unread = unreadMergesOf(readOf(await $.store.get(READ_KEY)), await $.clock.now())
    return unread === undefined ? listed : `${listed}\n\n${unread}`
  } catch (err) {
    return `${listed}\n\nWhether merged changes were read on GitHub for announcements for agents could not be told (${msg(err)}).`
  }
}

export async function announcementsAtStart($: EngineInterface, isInteractive: boolean): Promise<void> {
  try {
    for (const row of Object.keys((await $.state.get(armedRef)).value ?? {})) await putBack($, row)
  } catch (err) {
    $.ui.log(`is-it-live: could not read which rows had Not announcing armed at this session's start: ${msg(err)}`, { to: 'debug' })
  }
  if (!isInteractive) return
  try {
    const now = await $.clock.now()
    const read = readOf(await $.store.get(READ_KEY))
    const unread = unreadMergesOf(read, now)
    await $.state.set(readSaidRef, unreadKeyOf(read?.last))
    const owed = await announcementsOwed($)
    await sayOwed($, owed, owed.length, unread)
    if (isReadDue(read, now)) $.clock.after(0, () => void readMerged($).catch(err => $.ui.toast(`Is it live could not read merged changes on GitHub for announcements for agents: ${msg(err)}`)))
  } catch (err) {
    $.ui.toast(`Is it live could not read which announcements for agents are not marked sent: ${msg(err)}`)
  }
}

async function sayOwed($: EngineInterface, named: Standing[], total: number, unread: string | undefined): Promise<void> {
  const { rows, unpinned } = await pinOwed($, named)
  for (const u of unpinned) $.ui.toast(unpinnedOf(u.a, u.why))
  const now = await $.clock.now()
  const line = named.length === total ? startLineOf(named, rows, now) : foundLineOf(named, total, rows, now)
  const said = [line, unread].filter(x => x !== undefined).join(' ')
  if (!said) return
  await $.state.set(lineRef, line === undefined ? unreadPromptOf(said) : firstPromptOf(said))
  $.ui.toast(said)
}

const SWEEP_MS = 10 * 60_000

async function readMerged($: EngineInterface): Promise<void> {
  const started = await $.clock.now()
  const before = readOf(await $.store.get(READ_KEY))
  if (!isReadDue(before, started)) return
  const under = { started, since: before?.since ?? started, ...(before?.last ? { last: before.last } : {}) } satisfies IsItLiveAnnounceRead
  await $.store.set(READ_KEY, under)
  const { found, failed, more } = await sweepMerged($)
  const fresh: string[] = []
  for (const m of found) if (await keepFound($, m, started)) fresh.push(idOf(m.repo, m.pr))
  const at = await $.clock.now()
  const read = { started, last: { at, failed, ...(more ? { more } : {}) } } satisfies IsItLiveAnnounceRead
  await $.store.set(READ_KEY, read)
  const unreadKey = unreadKeyOf(read.last)
  const isNews = unreadKey !== '' && (await $.state.get(readSaidRef)).value !== unreadKey
  if (isNews) await $.state.set(readSaidRef, unreadKey)
  const isLineWaiting = Boolean((await $.state.get(lineRef)).value)
  const owed = await announcementsOwed($)
  const news = owed.filter(s => fresh.includes(idOf(s.a.repo, s.a.pr)))
  if (!news.length && !isNews) return
  await sayOwed($, isLineWaiting ? owed : news, owed.length, isNews || isLineWaiting ? unreadMergesOf(read, at) : undefined)
}

async function knownMerges($: EngineInterface): Promise<KnownMerges> {
  const ids = (await $.store.keys()).flatMap(k => (k.startsWith(OWED) ? [k.slice(OWED.length)] : k.startsWith(DONE) ? [k.slice(DONE.length)] : []))
  const kept: (Kept & { id: string })[] = []
  for (const id of new Set(ids)) kept.push({ id, ...(await keptUnder($, id)) })
  return knownOf(kept)
}

async function sweepMerged($: EngineInterface): Promise<ReturnType<typeof sweptOf>> {
  try {
    const stdin = JSON.stringify(await knownMerges($))
    return sweptOf(await $.process.run(sweepArgv((await $.env.get('HOME')) ?? ''), { stdin, timeoutMs: SWEEP_MS }))
  } catch (err) {
    return { found: [], failed: [{ repo: '', why: `the reader could not be run: ${msg(err)}` }], more: 0 }
  }
}

async function keepFound($: EngineInterface, m: FoundMerge, now: number): Promise<boolean> {
  const before = await announcementKept($, m.repo, m.pr)
  if (isHeld(before)) return false
  await $.store.set(owedKey(idOf(m.repo, m.pr)), entryFrom(m.repo, m.pr, m.asked, before.entry?.at ?? now, m.merged))
  return before.entry === undefined
}

export async function announcementHold($: EngineInterface, e: { stop_hook_active?: boolean }): Promise<string | undefined> {
  await sweepRows($)
  const asked = (await $.state.get(askedRef)).value ?? []
  if (!asked.length) return undefined
  const keyOf = (s: Standing) => idOf(s.a.repo, s.a.pr)
  const due = (await announcementsOwed($)).filter(s => draftable(s.a) && !s.draft && asked.includes(idOf(s.a.repo, s.a.pr)))
  if (due.length !== asked.length) await changeAsked($, ids => ids.filter(id => due.some(s => keyOf(s) === id)))
  if (!due.length) return undefined
  const held = (await $.state.get(refusedRef)).value
  const before = e.stop_hook_active && held ? held : { keys: [], told: [] }
  const fresh = due.filter(s => !before.keys.includes(keyOf(s)))
  if (!fresh.length) {
    const untold = due.filter(s => !before.told.includes(keyOf(s)))
    if (untold.length) {
      let rows = true
      for (const s of untold) if ((await pinAnnouncement($, s)) !== undefined) rows = false
      $.ui.toast(announceLetGoOf(untold.map(s => s.a), rows))
      await $.state.set(refusedRef, { keys: before.keys, told: [...before.told, ...untold.map(keyOf)] })
    }
    return undefined
  }
  await $.state.set(refusedRef, { keys: [...before.keys, ...fresh.map(keyOf)], told: before.told })
  return holdOf(due.map(s => s.a), SAID)
}

type Found = { entry: IsItLiveAnnouncement; standing: Standing; isSettled: boolean }

async function announcementOfRow($: EngineInterface, row: string): Promise<Found | undefined> {
  const matching = (await everyKept($)).filter(k => rowIdOf(idOf(k.entry.repo, k.entry.pr)) === row)
  const kept = matching.find(k => !k.done) ?? matching[0]
  return kept ? { entry: kept.entry, standing: await standingNow($, kept), isSettled: kept.done !== undefined } : undefined
}

export async function announcementPressed($: EngineInterface, p: { verb: Pressed; row: string }, surface: unknown): Promise<void> {
  let found: Found | undefined
  try {
    found = await announcementOfRow($, p.row)
  } catch (err) {
    $.ui.toast(pressUnreadOf(msg(err)))
    return
  }
  if (!found || found.isSettled) {
    const stuck = await takeDown($, p.row)
    $.ui.toast(found ? alreadySettledOf(stuck) : notKeptOf(stuck))
    return
  }
  const a = found.entry
  const standing = found.standing
  if (p.verb === 'none') {
    // Read before anything is forgotten: whether this press is the second one. What cannot be read
    // is not a confirmation.
    let confirming: boolean
    try {
      confirming = await isArmed($, p.row)
    } catch (err) {
      $.ui.toast(armedUnreadOf(a, msg(err)))
      return
    }
    if (!confirming) {
      const why = await arm($, standing, p.row)
      // Armed, the sentence stays up for as long as the button is, so it is on screen while it is true.
      if (why === undefined) $.ui.toast(armedOf(a), { timeoutMs: ARMED_MS })
      else $.ui.toast(notArmedOf(a, why))
      return
    }
  }
  // Any press past here ends the arming: Copy and Mark sent disarm it, and a confirming press whose
  // record cannot be written must be made twice again. The label goes back wherever the row stays
  // up: after Copy, and after a write that failed.
  const wasArmed = await disarm($, p.row)
  if (p.verb === 'copy') {
    if (wasArmed) await drawAtRest($, standing, p.row)
    if (!a.text.trim()) {
      $.ui.toast(NO_WORDING)
      return
    }
    const c = await claimedAtPress($, a)
    if (c.state !== 'approved') {
      $.ui.toast(notCopiedOf(a, c))
      return
    }
    try {
      const r = await $.ui.copy({ text: a.text, surface: surface as never })
      if (!r.isCopied) $.ui.toast(`Not copied: ${r.reason}`)
    } catch (err) {
      $.ui.toast(`Not copied: ${msg(err)}`)
    }
    return
  }
  const how = p.verb === 'sent' ? 'sent' : 'not-announcing'
  try {
    await settle($, a, how)
  } catch (err) {
    // Read back, so what Dan is told is what the store holds, not what the failed write intended.
    let owed: boolean | undefined
    try {
      owed = (await announcementKept($, a.repo, a.pr)).done === undefined
    } catch {
      owed = undefined
    }
    // Settled all the same means another write settled it, perhaps another way: said as that.
    if (owed !== false && wasArmed) await drawAtRest($, standing, p.row)
    $.ui.toast(owed === false ? alreadySettledOf(await takeDown($, p.row)) : unsettledOf(a, msg(err), owed))
    return
  }
  $.ui.toast(settledOf(a, how, standing.draft !== undefined, await takeDown($, p.row)))
}

export async function announcementLine($: EngineInterface): Promise<string> {
  try {
    return (await $.state.get(lineRef)).value ?? ''
  } catch (err) {
    $.ui.log(`is-it-live: could not read the line about announcements still owed, so the session was not handed it: ${msg(err)}`, { to: 'debug' })
    return ''
  }
}

export async function announcementLineSaid($: EngineInterface): Promise<void> {
  try {
    await $.state.set(lineRef, '')
  } catch (err) {
    $.ui.log(`is-it-live: the session was handed the line about announcements still owed, but it could not be cleared, so the next prompt carries it again: ${msg(err)}`, { to: 'debug' })
  }
}
