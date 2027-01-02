import type { EngineInterface, Hook, Register } from 'claude-code'
import { cutOwn, watchesOnly } from './mod-kit/hold.ts'
import { cutPasses } from './mod-kit/cutpass.ts'
import type { ManualSteps, StepsCard, StepsHeldRecord, StepsPaneId, StepsStep } from '../types/index.d.ts'
import { holderOf, standsDown, type Holder, type OwnedStep } from './mod-kit/stepowner.ts'
import { cardFrom, cardLines, carriedIn, carriedNote, donePrompt, DROPPED_AFTER_MS, emptiedBy, finish, fold, held as heldFor, heldNote, heldSteps, isAskedByStep, keepAdded, keepFinished, keepsSame, keptOf, nextStep, openStep, isQuestionRow, QUESTION_HEADING, settled, stepsOnly, withStep, paneColumns, pinnedBy, pressed, putBack, sent, stepsReported, unheld, untoldSteps, VERDICTS, wholeTitle } from './card.ts'
import type { DrawnAt, StepsVerdict } from './card.ts'
import { ASKED_PANE, FOLLOW_MS, follow, PANES, UNASKED_PANE } from './place.ts'
import { clearTurnPages, notePinned, pagesAtStop, registerPages } from './pages.ts'
import { ASK_TOOL, PROSE_MARK, REFUSED_MARK, TURN_TIMEOUT_MS, refusalAsk, turnOf, turnRead, unreadStep, type TurnAt, type TurnPrinted } from './turn.ts'
import { answeredIn, clipped, isAbout, isSameQuestion, questionAtStop, questionHold } from './question.ts'
import { saysNoneNow, saysNothingFromRefusal, waitingPhrase } from './waiting.ts'
import { apartFromTyped, onCard, typedCommands } from './typed.ts'
import { errorText, missingOf, skewNews } from './mod-kit/skew.ts'
import { HOLD_MAX_MS, whileHeld } from './mod-kit/held.ts'
import { turnNow } from './mod-kit/turnnow.ts'
import { askFault } from './mod-kit/shown.ts'
import { NEEDS, heardOf, interviewRunning, servedFrom, textsFrom } from './mod-kit/needsdan.ts'
import { askingFault, onlyAsks, passedAs, passedOn, withoutKind, type Given } from './asking.ts'

// The manual steps card (#614), settled with Dan on 2026-10-03 (spec) and 2026-10-04 (design
// rounds, docs/mods-design.md "Manual steps"). Claude hands steps over through the `steps` tool,
// which refuses a step with no link or exact location and one Claude has not checked against the
// current state. The card is a side pane when the terminal is wide enough for a pane opened unasked
// (144 columns), else the steps row of the band, both drawn by mod-kit (the pane since #690), and it
// follows the window's width after the pin too (#1752, hooks/place.ts). Done sends "step N done"; Claude
// checks it took where it can and answers through `steps_done`. Unfinished steps are kept in $.store
// under the session whose card holds them, and once that session has closed they are held at the
// next session start in its project until Claude has re-checked them (#4593). A step belongs to the
// one open session whose card holds it: no other session is asked to pin it or shows it.

const MOD = 'manual-steps'
const PANE_TITLE = 'Manual steps'
const TOOL = 'mcp__manual-steps__steps'
const VERDICT_TOOL = 'mcp__manual-steps__steps_done'
const AMBER = 'warning'

const cardRef = { plugin: 'manual-steps', key: 'card' } as const
const placeRef = { plugin: 'manual-steps', key: 'place' } as const
const waitingRef = { plugin: 'manual-steps', key: 'waiting' } as const
// When Claude's verdict last finished the last open step of a card, for the goal box (#3864).
const emptiedRef = { plugin: 'manual-steps', key: 'emptied' } as const
// #4593: the session id this process last kept its record under, and when it last pinned a card.
const heldUnderRef = { plugin: 'manual-steps', key: 'heldUnder' } as const
const pinnedAtRef = { plugin: 'manual-steps', key: 'pinnedAt' } as const

// An error as words, a member another mod's loaded copy lacks said as the one sentence naming the
// skew and its remedy (#1281, mod-kit's hooks/skew.ts, of which hooks/mod-kit/skew.ts is the copy).
const message = (err: unknown) => errorText(err, MOD)
const isPane = (place: unknown): place is StepsPaneId => (PANES as readonly unknown[]).includes(place)

// The project a card belongs to: the repository's root, the main checkout's for a worktree, so a
// worktree session and the main checkout share one card; else the folder the session started in.
// `legacy` is where #614 kept it, the session's own folder, so a card a worktree session kept
// before #708 is still found. A repository that cannot be read throws to the caller, which says
// so: taken as no repository, a worktree's card would be kept under its own folder again.
const projectKeys = async ($: EngineInterface) => {
  const folder = (await $.session.root().catch(() => undefined)) ?? (await $.session.cwd())
  const repo = await $.session.repo()
  return { key: `card:${repo?.root ?? folder}`, legacy: `card:${folder}` }
}

// #4593: the store keeps what each session's card holds under that session's id, the record every
// reader of which session holds a step reads. Each entry is written by its own session alone, so
// two sessions writing at once never write the same entry; only the next session in the project
// takes one over, once its session has closed (carryIn). A session whose id cannot be read keeps
// its steps under the project's key, as every session did before (`card:` and readKept).
const HELD = 'held:'
const CARD = 'card:'
const isHeldRecord = (v: unknown): v is StepsHeldRecord => {
  const r = v as Partial<StepsHeldRecord> | null
  return !!r && typeof r === 'object' && typeof r.session === 'string' && !!r.session && typeof r.project === 'string' && !!r.card && Array.isArray(r.card.steps)
}

// Kept for the next session in this project: what card.ts's keptOf keeps of the card, removed once
// nothing is left to do. A failure here loses only the carry over, so it is said and the action
// stands (fail loud, not silent). True once what the store holds is the card as it is now. Run one
// at a time, each reading the card afresh, so a write of an older card never lands after a newer.
let persisting: Promise<unknown> = Promise.resolve()
const persist = ($: EngineInterface): Promise<boolean> => {
  const run = persisting.then(() => persistNow($))
  persisting = run.catch(() => undefined)
  return run
}
const persistNow = async ($: EngineInterface): Promise<boolean> => {
  const card = (await $.state.get(cardRef)).value
  const kept = keptOf(card)
  try {
    const { key } = await projectKeys($)
    const id = await sessionId($)
    if (id === undefined) {
      if (kept) await $.store.set(key, kept)
      else await $.store.delete(key)
      return true
    }
    // A card carried in and not yet checked holds no step for another session to stand down for:
    // the first session to check and pin a step keeps it.
    const isUnchecked = card?.isCarried === true && card.isPinnedAway !== true
    const pinnedAt = (await $.state.get(pinnedAtRef)).value ?? null
    const record: StepsHeldRecord | undefined = kept ? { v: 1, session: id, project: key.slice(CARD.length), card: kept, ...(isUnchecked ? { unchecked: true } : {}), ...(pinnedAt === null ? {} : { pinnedAt }) } : undefined
    if (record) await $.store.set(`${HELD}${id}`, record)
    else await $.store.delete(`${HELD}${id}`)
    // After a /clear or a /resume this process goes on under a new id while the registry reads the
    // old one as closed, so the record moves with the card: written under the new id first, then
    // the old one removed, so a failure between leaves it kept twice, never nowhere.
    const under = (await $.state.get(heldUnderRef)).value ?? null
    if (under !== null && under !== id) await $.store.delete(`${HELD}${under}`)
    if (under !== id) await $.state.set(heldUnderRef, id)
    return true
  } catch (err) {
    $.ui.toast(`The manual steps could not be saved for the next session: ${message(err)}.`)
    return false
  }
}

// Every record of the store, each session's own (#4593). One that does not read as a record is
// left where it is and read as nobody's.
const heldRecords = async ($: EngineInterface): Promise<StepsHeldRecord[]> => {
  const out: StepsHeldRecord[] = []
  for (const key of await $.store.keys()) {
    if (!key.startsWith(HELD)) continue
    const v: unknown = await $.store.get(key)
    if (isHeldRecord(v)) out.push(v)
  }
  return out
}

// A step as the record of who holds it knows it. One another mod added, or one for this session
// alone, is that mod's or this session's by design and never handed to another, so it holds nothing.
const ownedOf = (s: StepsStep): OwnedStep => ({ title: s.title, ...(s.url ? { url: s.url } : {}), ...(s.location ? { location: s.location } : {}), ...(s.value ? { value: s.value } : {}) })
const holdsOpen = (s: StepsStep): boolean => !!s && typeof s.title === 'string' && !s.finished && !s.isAdded && !s.isSessionOnly

type SessionsRead = { open: { sessionId: string }[]; unreadable: string[]; selfId: string }
/**
 * The session registry's list, the one reader of which sessions are open on this Mac. A folder it
 * could not list comes back as nobody open with why, not as a throw, and that is not knowing who is
 * open, so it throws here. An entry naming one record file is one session's record unread, which
 * the readers below keep as not closed.
 */
const sessionsNow = async ($: EngineInterface): Promise<SessionsRead> => {
  const list = await $.sessions.list()
  const unlisted = list.unreadable.filter(name => !name.endsWith('.json'))
  if (unlisted.length) throw new Error(`it could not read ${unlisted.join(' or ')}`)
  return list
}

/**
 * Every other session the registry reads as open, with the unfinished steps its card holds (#4593),
 * or why that could not be read. Never an empty list for one that could not be read, which would
 * read as nobody holding anything. A card only carried in, not yet checked, holds nothing here.
 * With `pinnedAt`, only a card pinned before that moment (or at it, by a session whose id sorts
 * first) is counted: of two sessions pinning one step at once, the earlier keeps it.
 */
const liveOwners = async ($: EngineInterface, pinnedAt?: number): Promise<{ self: string; holders: Holder[] } | { unread: string }> => {
  let list: SessionsRead
  try {
    list = await sessionsNow($)
  } catch (err) {
    return { unread: `the session registry could not be read (${message(err)})` }
  }
  let records: StepsHeldRecord[]
  try {
    records = await heldRecords($)
  } catch (err) {
    return { unread: `the steps each session keeps could not be read (${message(err)})` }
  }
  const open = new Set(list.open.map(r => r.sessionId))
  const isEarlier = (r: StepsHeldRecord) => pinnedAt === undefined || (r.pinnedAt ?? 0) < pinnedAt || ((r.pinnedAt ?? 0) === pinnedAt && r.session < list.selfId)
  const holders = records
    .filter(r => r.session !== list.selfId && open.has(r.session) && r.unchecked !== true && isEarlier(r))
    .map(r => ({ session: r.session, project: r.project, steps: r.card.steps.filter(holdsOpen).map(ownedOf) }))
    .filter(h => h.steps.length)
  return { self: list.selfId, holders }
}

// The steps kept for this project by an earlier session, with any #614 kept under the worktree's own
// folder moved to the repository root: on their own, or folded into the card already there, which
// Claude re-checks before anything shows. Written before the old entry is removed, so a failure
// between the two loses nothing, and the fold of a second run adds nothing.
const readKept = async ($: EngineInterface): Promise<StepsCard | undefined> => {
  const { key, legacy } = await projectKeys($)
  const kept = (await $.store.get(key)) as StepsCard | undefined
  if (legacy === key) return kept
  const old = (await $.store.get(legacy)) as StepsCard | undefined
  if (old === undefined) return kept
  const moved = kept === undefined ? old : fold(kept, old)
  await $.store.set(key, moved)
  await $.store.delete(legacy)
  return moved
}

// How long a record whose session ended in a /clear or a /resume is left for its process to move.
// The move comes once the command has run, else at the next turn, so this covers a pause before the
// next prompt; a process gone after its /clear leaves the record to the next session after it.
const MOVING_MS = 10 * 60_000
const isMoving = (r: StepsHeldRecord) => typeof r.movingAt === 'number' && Date.now() - r.movingAt < MOVING_MS

// What comes to this session at its own start, and what it then takes over in the store (#4593).
type Carry = { card: StepsCard; claimed: string[]; project?: { key: string; left: StepsCard | null } }

const carryIn = async ($: EngineInterface): Promise<Carry | undefined> => {
  const { key } = await projectKeys($)
  const project = key.slice(CARD.length)
  const old = await readKept($)
  const self = await sessionId($)
  let records: StepsHeldRecord[] = []
  try {
    records = (await heldRecords($)).filter(r => r.project === project && r.session !== self)
  } catch (err) {
    $.ui.log(`Manual steps could not read the steps other sessions keep, so none were carried into this one; they stay kept for a later session: ${message(err)}`)
  }
  if (!old && !records.length) return undefined
  let list: SessionsRead | undefined
  try {
    list = await sessionsNow($)
  } catch (err) {
    $.ui.log(`Manual steps could not tell which sessions are open, so no other session's steps were carried into this one; they stay kept for a later session: ${message(err)}`)
  }
  // Carried whole, the project's key is this session's to take over, as a pin took it over before.
  if (!list || self === undefined) return old ? { card: old, claimed: [], ...(self === undefined ? {} : { project: { key, left: null } }) } : undefined
  const { selfId, unreadable } = list
  const open = new Set(list.open.map(r => r.sessionId))
  const isClosed = (id: string) => id !== selfId && !open.has(id) && !unreadable.some(name => name.includes(id))
  const closed = records.filter(r => isClosed(r.session) && !isMoving(r))
  let card: StepsCard | undefined
  let left: Carry['project']
  if (old) {
    const isLive = (s: StepsStep) => typeof s.pinnedBy === 'string' && s.pinnedBy !== selfId && open.has(s.pinnedBy)
    const theirs = old.steps.filter(s => s && isLive(s))
    const ours = old.steps.filter(s => s && !isLive(s))
    if (ours.some(s => !s.finished)) card = { ...old, steps: ours }
    left = { key, left: theirs.some(s => !s.finished) ? { ...old, steps: theirs } : null }
  }
  for (const r of closed) card = card ? fold(card, r.card) : r.card
  return card ? { card, claimed: closed.map(r => `${HELD}${r.session}`), ...(left ? { project: left } : {}) } : undefined
}

/**
 * Takes over in the store what carryIn carried: once this session's own record holds the steps, the
 * closed sessions' records are removed and the project's key keeps only the steps of sessions still
 * open. In that order, so a failure between leaves a step kept twice, never nowhere. A step kept
 * twice is carried twice, and the steps tool then refuses it to whichever session pins it second.
 */
const handOver = async ($: EngineInterface, carry: Carry): Promise<void> => {
  if (!carry.claimed.length && !carry.project) return
  if (!(await persist($))) return
  try {
    for (const key of carry.claimed) await $.store.delete(key)
    if (carry.project?.left) await $.store.set(carry.project.key, carry.project.left)
    else if (carry.project) await $.store.delete(carry.project.key)
  } catch (err) {
    $.ui.log(`Manual steps carried the steps of a closed session into this one, but could not take its record out of the store, so a later session may be handed them too: ${message(err)}`)
  }
}

const carriedHere = async ($: EngineInterface): Promise<StepsCard | null> => {
  const card = (await $.state.get(cardRef)).value ?? null
  if (!card?.isCarried || card.isPinnedAway) return card
  const owners = await liveOwners($)
  if ('unread' in owners) return card
  const isTheirs = (s: StepsStep) => holdsOpen(s) && holderOf(owners.holders, ownedOf(s)) !== undefined
  if (!card.steps.some(isTheirs)) return card
  const kept = await change($, now => {
    if (!now?.isCarried || now.isPinnedAway) return { card: now, out: now }
    const next = settled({ ...now, steps: now.steps.filter(s => !isTheirs(s)) })
    return { card: next, out: next }
  })
  if (kept && !kept.isCarried) await refresh($)
  return kept
}

// This session's id, which a step records as the session that pinned it (#3770: the close this
// session card waits only for this session's own steps). One that cannot be read is said in the
// debug log and the step records none, never a made up one, so a reader counts it as not known.
const sessionId = async ($: EngineInterface): Promise<string | undefined> => {
  try {
    const id: unknown = await $.session.id()
    if (typeof id === 'string' && id) return id
    $.ui.log("Manual steps could not read this session's id (it came back empty), so the steps pinned now do not record their session")
  } catch (err) {
    $.ui.log(`Manual steps could not read this session's id, so the steps pinned now do not record their session: ${message(err)}`)
  }
  return undefined
}

// Read, change and write the card with ifVersion, again on a miss, so a Done pressed twice before
// the redraw, or a press racing Claude's verdict, both land on the card as it is (assume it runs twice).
// The store is written only when the change alters what is kept. A session whose id cannot be read
// keeps its steps under the project's key, which other sessions started in the folder write too,
// so a step for this session alone added or taken back would otherwise put this session's old copy
// over what another has kept since (#3817). `isPin` is the steps tool's pin, which is always
// written: it is what this session has just found left to do, whatever the store holds.
const change = async <T,>($: EngineInterface, fn: (card: StepsCard | null) => { card: StepsCard | null; out: T }, isPin = false): Promise<T> => {
  for (let attempt = 0; attempt < 10; attempt++) {
    const held = await $.state.get(cardRef)
    const before = held.value ?? null
    const r = fn(before)
    if (r.card === before) return r.out
    const set = await $.state.set(cardRef, r.card, { ifVersion: held.version })
    if (set.isSet) {
      if (isPin || !keepsSame(before, r.card)) await persist($)
      return r.out
    }
  }
  throw new Error('the steps card changed under every one of 10 attempts to update it')
}

// The moment now, on the engine's clock, which a test sets: when a step finished, and the moment a
// card is drawn, against which it says "at 3:41 PM" or "on Oct 4" (#886).
const now = async ($: EngineInterface): Promise<number> => {
  try {
    return await $.clock.now()
  } catch (err) {
    $.ui.log(`manual-steps: the clock could not be read, so the Mac's own time is used: ${message(err)}`, { to: 'debug' })
    return Date.now()
  }
}
// The zone is the session's TZ when it names one, which a test sets (L504); else this Mac's own.
const drawnAt = async ($: EngineInterface): Promise<DrawnAt> => {
  const zone = await $.env.get('TZ').catch(() => undefined)
  return { now: await now($), ...(typeof zone === 'string' && zone ? { timeZone: zone } : {}) }
}

const noteDrawn = async ($: EngineInterface, card: StepsCard): Promise<void> => {
  const titles = new Set(card.steps.filter(s => isQuestionRow(s) && !s.finished && s.isDrawn !== true).map(wholeTitle))
  if (!titles.size) return
  try {
    await change($, held => ({ card: held === null ? held : { ...held, steps: held.steps.map(s => (isQuestionRow(s) && titles.has(wholeTitle(s)) ? { ...s, isDrawn: true } : s)) }, out: undefined }))
  } catch (err) {
    $.ui.log(`Manual steps could not record that the steps card was drawn with a question to Dan on it, so a message from him does not take the question off: ${message(err)}`)
  }
}

const publishBand = async ($: EngineInterface, card: StepsCard): Promise<string | undefined> => {
  try {
    await $.modkit.bandRow({ mod: MOD, id: 'steps', slot: 'steps', frame: { kind: 'left-rule', color: AMBER }, lines: cardLines(card, await drawnAt($)) as never })
    await noteDrawn($, card)
    return undefined
  } catch (err) {
    $.ui.log(`manual-steps: the steps card could not be shown in the band: ${message(err)}`, { to: 'debug' })
    return message(err)
  }
}

/** Shows the card in the side pane `id`, drawn by mod-kit as the band draws it (#690); the reason when mod-kit refused it. */
const publishPane = async ($: EngineInterface, id: StepsPaneId, card: StepsCard, isPlaced = true): Promise<string | undefined> => {
  try {
    await $.modkit.pane({ mod: MOD, id, frame: { kind: 'left-rule', color: AMBER }, lines: cardLines(card, await drawnAt($)) as never })
    if (isPlaced) await noteDrawn($, card)
    return undefined
  } catch (err) {
    $.ui.log(`manual-steps: the steps card could not be shown in the pane: ${message(err)}`, { to: 'debug' })
    return message(err)
  }
}

const clearPane = async ($: EngineInterface, id: StepsPaneId) => {
  try {
    await $.modkit.clearPane({ mod: MOD, id })
  } catch (err) {
    $.ui.log(`manual-steps: the steps card could not be taken out of the pane: ${message(err)}`, { to: 'debug' })
  }
}

// The side pane `id` with the card in it, published before the pane opens so it never opens empty.
// True once placed, when it takes over from the band or the other pane, and closes that pane: the
// one the card was in, or the unasked one a band card waited in (#1752). One mod-kit refused to draw
// is not opened. One Claude Code did not place is closed, unless `keepWaiting`: the unasked pane a
// new card tried is left open, undrawn and holding the card, for Claude Code to draw once the window
// is wide enough, and the follower below then moves the card out of the band (#1752). Docked, it
// asks to be as wide as the card's lines (#708).
const openPane = async ($: EngineInterface, id: StepsPaneId, card: StepsCard, keepWaiting = false): Promise<boolean> => {
  if (await publishPane($, id, card, false)) return false
  const opened = await $.ui
    .open({ id, title: PANE_TITLE, columns: paneColumns(card, await drawnAt($)) })
    .catch(() => ({ isPlaced: false as const, reason: 'no pane' }))
  if (opened.isPlaced) {
    await noteDrawn($, card)
    const was = (await $.state.get(placeRef)).value ?? null
    await $.state.set(placeRef, id)
    for (const other of PANES) {
      if (other === id || !(was === other || (was === 'band' && other === UNASKED_PANE))) continue
      await $.ui.close({ id: other }).catch(() => undefined)
      await clearPane($, other)
    }
    await clearBand($)
    return true
  }
  if (keepWaiting) return false
  await $.ui.close({ id }).catch(() => undefined)
  await clearPane($, id)
  return false
}

const clearBand = async ($: EngineInterface) => {
  try {
    await $.modkit.clearBandRow({ mod: MOD, id: 'steps' })
  } catch (err) {
    $.ui.log(`manual-steps: the steps card could not be taken out of the band: ${message(err)}`, { to: 'debug' })
  }
}

// A new card: in the pane already showing one, else the side pane when a pane opened unasked fits
// (Claude Code places one from 144 columns), else the band, with that pane left waiting and the
// window's width followed from then on (#1752). A pane mod-kit will not draw the new card in is
// closed, so it cannot go on showing the old one beside the band.
const placeNew = async ($: EngineInterface, card: StepsCard): Promise<string | undefined> => {
  const place = (await $.state.get(placeRef)).value ?? null
  if (isPane(place)) {
    if (!(await publishPane($, place, card))) return undefined
    await leavePane($)
  }
  const placed = await openPane($, UNASKED_PANE, card, true)
  watch($)
  if (placed) return undefined
  await $.state.set(placeRef, 'band')
  return publishBand($, card)
}

// #1752: where the card is follows the window's width, read from Claude Code's own pane list once a
// second while a card is shown (hooks/place.ts says why it is read rather than heard). The timer is
// this module's own, which a reload cancels, so session.start starts it again; `isFollowing` keeps
// one reading from starting while the last is still answering.
let follower: { cancel: () => void } | undefined
let isFollowing = false
const stopFollowing = () => {
  follower?.cancel()
  follower = undefined
}
const watch = ($: EngineInterface) => {
  if (follower) return
  try {
    follower = $.clock.every(FOLLOW_MS, () => {
      void followOnce($).catch(err => $.ui.log(`manual-steps: could not follow the window's width: ${message(err)}`, { to: 'debug' }))
    })
  } catch (err) {
    $.ui.log(`manual-steps: could not start following the window's width, so the card stays where it is placed: ${message(err)}`, { to: 'debug' })
  }
}
const followOnce = async ($: EngineInterface) => {
  if (isFollowing) return
  isFollowing = true
  try {
    const card = (await $.state.get(cardRef)).value ?? null
    const shown = card !== null && !card.isCarried && nextStep(card) !== undefined
    const place = shown ? ((await $.state.get(placeRef)).value ?? null) : null
    let rows: Awaited<ReturnType<EngineInterface['ui']['panes']>>
    try {
      rows = await $.ui.panes()
    } catch (err) {
      $.ui.log(`manual-steps: could not read whether the steps pane is drawn, so the card stays where it is: ${message(err)}`, { to: 'debug' })
      return
    }
    const move = follow(place, rows.find(p => p.id === UNASKED_PANE))
    if (move === 'stop') return stopFollowing()
    if (!card || move === 'stay') return
    if (move === 'to-pane') {
      // Published again first, so the pane holds the card as it is now; one mod-kit refuses leaves
      // the card in the band, said in the debug log by publishPane.
      if (await publishPane($, UNASKED_PANE, card)) return
      await $.state.set(placeRef, UNASKED_PANE)
      await clearBand($)
      return
    }
    await $.state.set(placeRef, 'band')
    const failed = await publishBand($, card)
    if (failed) $.ui.toast(`The steps card could not be moved to the band: ${failed}.`)
  } finally {
    isFollowing = false
  }
}

// Out of whichever pane holds the card, as it goes to the band, so it never shows in both.
const leavePane = async ($: EngineInterface) => {
  const place = (await $.state.get(placeRef)).value ?? null
  if (!isPane(place)) return
  await $.state.set(placeRef, null)
  await $.ui.close({ id: place }).catch(() => undefined)
  await clearPane($, place)
}

// Takes the card away: out of the band and the pane, and the unasked pane a band card waited in
// closed with it (#1752).
const hide = async ($: EngineInterface) => {
  stopFollowing()
  const place = (await $.state.get(placeRef)).value ?? null
  await $.state.set(placeRef, null)
  await clearBand($)
  if (isPane(place)) await $.ui.close({ id: place }).catch(() => undefined)
  if (place === 'band') await $.ui.close({ id: UNASKED_PANE }).catch(() => undefined)
  for (const id of PANES) await clearPane($, id)
}

// Whether the unasked pane is open, waiting undrawn for a band card (#1752); a list that cannot be
// read is taken as not, which only leaves the waiting pane a step behind until the follower moves it.
const isWaiting = async ($: EngineInterface) => {
  try {
    return (await $.ui.panes()).some(p => p.id === UNASKED_PANE)
  } catch (err) {
    $.ui.log(`manual-steps: could not read whether a steps pane waits, so it was not updated: ${message(err)}`, { to: 'debug' })
    return false
  }
}

// Published again wherever it is shown, and to the pane a band card waits in, so that pane holds
// the card as it is now the moment Claude Code draws it (#1752). The reason when it could not be.
const publishWhere = async ($: EngineInterface, place: 'band' | StepsPaneId, card: StepsCard): Promise<string | undefined> => {
  if (isPane(place)) return publishPane($, place, card)
  const failed = await publishBand($, card)
  if (await isWaiting($)) await publishPane($, UNASKED_PANE, card, false)
  return failed
}

// After the card changed: published again wherever it is shown.
const refresh = async ($: EngineInterface) => {
  const card = (await $.state.get(cardRef)).value ?? null
  if (!card || nextStep(card) === undefined) return hide($)
  const place = (await $.state.get(placeRef)).value ?? null
  const isUnplacedQuestion = place === null && !card.isCarried && openStep(card) === undefined
  if (place === null && !isUnplacedQuestion) return
  const failed = place === null ? await placeNew($, card) : await publishWhere($, place, card)
  if (failed) $.ui.toast(`The steps card could not be updated: ${failed}.`)
}

// Step `n` (0 based) open again with its Done, when it is still waiting on Claude. True when it was.
// `forgetPress` for a Done that never reached Claude, so a later verdict does not say he pressed it.
const unsend = ($: EngineInterface, n: number, forgetPress = false) =>
  change($, card => (card && card.steps[n]?.isSent ? { card: sent(card, n, false, forgetPress), out: true } : { card, out: false }))

// Done back on step `n` (0 based) when Claude never said whether it took, and the toast saying so.
// One wording whichever way it was found (#708, #734).
const giveDoneBack = async ($: EngineInterface, n: number) => {
  if (!(await unsend($, n))) return
  await refresh($)
  // #1239: a later step pressed while an earlier one is unfinished is recorded only once the steps
  // before it are, so its Done comes back saying that rather than that Claude went quiet.
  const card = (await $.state.get(cardRef)).value ?? null
  const open = card ? openStep(card) : undefined
  $.ui.toast(
    open !== undefined && open < n
      ? `Step ${n + 1} is not recorded until every step before it is done. Press its Done again once they are.`
      : `Claude did not say whether step ${n + 1} took. Press Done to ask again.`,
  )
}

// #734: a "step N done" prompt queued behind a running turn and then dropped (Esc drops the queue),
// or one a prompt hook refused, starts no turn, so the turn.complete guard below never arms and
// the step would stay sent for the session. So once no main turn has run for DROPPED_AFTER_MS with
// the step still sent and its turn never started, Done comes back. Since #2482 a Done pressed during
// a running turn that could be read is held for that turn, not queued, so the queued case here is a
// running turn that could not be read; a held Done an Esc stopped is left sent and comes back here
// too. Armed at the press and again at
// each main turn's end; only the latest arming may act, so the one armed at the press cannot fire
// seconds after the turn it waited behind ended, while the settings hooks still run.
// The main turn running now is in $.state (#1703): a reload in the middle of a turn read it as none,
// and a Done pressed then came back while the turn it waited behind still ran. Which arming is the
// latest describes this module's own timer, which a reload cancels, so it stays here.
const runningTurnRef = { plugin: 'manual-steps', key: 'runningTurn' } as const
// Read through mod-kit's one reader of the running turn (hooks/mod-kit/turnnow.ts, #2461): this
// module's latest turn event decides over $.state while it holds one, so an end whose write failed
// strands nothing here (push review of PR for #1703); only a fresh module reads $.state alone.
const turn = turnNow(MOD)
const turnStore = ($: EngineInterface) => ({
  get: async () => (await $.state.get(runningTurnRef)).value,
  set: async (id: string | null) => void (await $.state.set(runningTurnRef, id)),
  log: (line: string) => $.ui.log(line, { to: 'debug' }),
})
const setRunningTurn = ($: EngineInterface, turnId: string | null) => (turnId === null ? turn.ended(turnStore($)) : turn.started(turnStore($), turnId))
const runningTurnOf = ($: EngineInterface): Promise<string | null> => turn.running(turnStore($))
let armed = 0
let fallback: { cancel: () => void } | undefined
const armFallback = ($: EngineInterface) => {
  const mine = ++armed
  fallback?.cancel()
  try {
    fallback = $.clock.after(DROPPED_AFTER_MS, () => {
      void giveBackDropped($, mine).catch(err => $.ui.log(`manual-steps: could not bring back a Done whose prompt was dropped: ${message(err)}`, { to: 'debug' }))
    })
  } catch (err) {
    $.ui.log(`manual-steps: could not arm the fallback that brings back a Done whose prompt was dropped: ${message(err)}`, { to: 'debug' })
  }
}
const giveBackDropped = async ($: EngineInterface, mine: number) => {
  if (mine !== armed) return
  // A turn running, or one that cannot be read, holds the Done: the next turn's end arms this again.
  if ((await runningTurnOf($)) !== null) return
  const card = (await $.state.get(cardRef)).value ?? null
  // Several steps can be sent at once (#1239): each whose turn never started comes back.
  const waiting = (await $.state.get(waitingRef)).value?.step
  for (const [i, s] of (card?.steps ?? []).entries()) {
    // Its turn started: the end of that turn decides, below.
    if (s.isSent && waiting !== i + 1) await giveDoneBack($, i)
  }
}

// Done on step `i` (0 based), any unfinished step not already sent (#1239).
// #2437: a Done pressed while a main turn runs is not queued behind it, since a running turn never
// takes in a mod's prompt (measured on Claude Code 2.1.319): it is held, told to the turn on its next
// tool result (the tool.call hook below), and sent as "step N done" at the turn's end only if the
// step is still unrecorded. A turn that cannot be read is read as none, so the Done goes as a prompt
// as before and is never lost.
const pressDone = async ($: EngineInterface, i: number) => {
  let running: string | null = null
  try {
    running = await runningTurnOf($)
  } catch (err) {
    $.ui.log(`manual-steps: could not read whether a turn is running, so the Done goes as a prompt: ${message(err)}`, { to: 'debug' })
  }
  const at = running === null ? 0 : await now($)
  const n = await change($, card => {
    const s = card?.steps[i]
    if (!card || !s || s.finished || s.isSent || isQuestionRow(s)) return { card, out: undefined }
    const marked = sent(card, i, true)
    return { card: running === null ? marked : heldFor(marked, [i], 'heldAt', at), out: i }
  })
  if (n === undefined) return
  await refresh($)
  if (running === null) await sendDone($, n)
}

// "step N done" for step `n` (0 based), which waits until the session is idle.
const sendDone = async ($: EngineInterface, n: number) => {
  try {
    // #2132: the prompt waits until the session is idle, and mod-kit's reload of manual-steps in
    // that time would drop it, so the reload is held back until it is sent, for at most an hour.
    const held = {
      mod: MOD,
      id: 'done',
      what: 'the prompt telling Claude a step is done',
      ms: HOLD_MAX_MS,
      hold: (input: { mod: string; id: string; what: string; ms: number }) => $.modkit.hold(input),
      release: (input: { mod: string; id: string }) => $.modkit.release(input),
      log: (line: string) => $.ui.log(line, { to: 'debug' }),
    }
    await whileHeld(held, () => $.prompt.submit({ text: donePrompt(n), asUser: true }))
  } catch (err) {
    await unsend($, n, true)
    await refresh($)
    $.ui.toast(`Could not tell Claude step ${n + 1} is done: ${message(err)}. Press Done again.`)
    return
  }
  armFallback($)
}

// At a main turn's end (#2437): each Done held for that turn and still unrecorded goes as its
// prompt now the session is idle, so a turn that read the note but never called steps_done, or
// made no tool call after the press, still answers it. A step the turn recorded is not sent again.
const sendHeld = async ($: EngineInterface) => {
  const steps = await change($, card => {
    const ks = heldSteps(card)
    return card && ks.length ? { card: unheld(card, ks), out: ks } : { card, out: [] as number[] }
  })
  if (!steps.length) return
  await refresh($)
  for (const k of steps) await sendDone($, k)
}

// What each Copy on a step copies, and what its toast calls it.
const COPIES = { value: 'value', url: 'link' } as const

// The text of `field` on unfinished step `i` (0 based), the step whose button was pressed (#1239).
const fieldOf = async ($: EngineInterface, i: number, field: keyof typeof COPIES) => {
  const s = ((await $.state.get(cardRef)).value ?? null)?.steps[i]
  return s && !s.finished ? s[field] : undefined
}

const pressCopy = async ($: EngineInterface, i: number, field: keyof typeof COPIES, surface: string | undefined) => {
  const text = await fieldOf($, i, field)
  if (!text) return
  const what = COPIES[field]
  try {
    const r = await $.ui.copy({ text, surface: surface as never })
    $.ui.toast(r.isCopied ? `Copied the ${what} for step ${i + 1}.` : `Could not copy the ${what} for step ${i + 1} (${r.reason}).`)
  } catch (err) {
    $.ui.toast(`Could not copy the ${what} for step ${i + 1} (${message(err)}).`)
  }
}

// Open (#1215): the pressed step's link to macOS's open, which hands it to the default browser. The link
// is one argument with no shell between, and was refused at handover unless it is a whole http or
// https address with no space or control character (card.ts), so open only ever gets a web address. Bounded well inside the
// 10 s a press has, and said either way: opening is not doing the step, so the card stays as it was.
// open is started from the home folder, or / without one, never the session's working folder: that
// folder can be removed under a running session (a swept worktree), and a process cannot be started
// from a folder that is gone, so every press would fail (#4516).
const OPEN_TIMEOUT_MS = 5000
const pressOpen = async ($: EngineInterface, i: number) => {
  const url = await fieldOf($, i, 'url')
  if (!url) return
  const failed = (why: string) => $.ui.toast(`Could not open the link for step ${i + 1} (${why}). Copy link still has it.`)
  try {
    const home = await $.env.get('HOME').catch(() => undefined)
    const cwd = typeof home === 'string' && home.startsWith('/') ? home : '/'
    const r = await $.process.run(['/usr/bin/open', url], { cwd, timeoutMs: OPEN_TIMEOUT_MS })
    if (r.exitCode === 0) $.ui.toast(`Opened the link for step ${i + 1} in your browser.`)
    else failed(r.stderr.trim().split('\n')[0] || `open exited ${r.exitCode}`)
  } catch (err) {
    failed(message(err))
  }
}

/** The scope modes mod's noun (#621) as its contract has it; it may not be loaded at all. */
type ScopeModes = { hold: (input: { label: string; prompt: string }) => Promise<{ isHeld: boolean }> }

// Whether the card was held because Dan is away. The engine needs the noun called in place, so its
// absence (the scope modes mod not loaded, which is home) arrives as a TypeError, as the status
// bar reads the job watcher's. One that is loaded and fails to answer is said, and the card is
// shown, since a card shown while away costs less than steps nobody sees.
const holdWhileAway = async ($: EngineInterface, card: StepsCard): Promise<boolean> => {
  try {
    const r = await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.hold({
      label: card.heading,
      prompt: `Pin the manual steps for "${card.heading}" again with the manual-steps steps tool: check each against the current state first.`,
    })
    return r?.isHeld === true
  } catch (err) {
    // Absent is home; a scope modes whose loaded copy lacks hold is home too, told to Dan once (#1281).
    const news = skewNews(err, MOD)
    if (news) $.ui.toast(news)
    if (!missingOf(err)) $.ui.log(`Manual steps could not ask whether Dan is away, so the card is shown: ${message(err)}`)
    return false
  }
}

/** The goal tracker's noun (#1245) as its contract has it; it may not be loaded at all. */
type GoalTracker = { waitingOnYou: (input: { message: string }) => Promise<{ isSent: boolean; reason?: string }> }

// #1245: a card pinned while Dan is not looking at the terminal sat unseen, so a pin with a step he
// can do now tells him through the goal tracker's notifier, the one that pages him for a session
// waiting on him and stays silent while the Mac is asleep. Never on a card held while he is away or
// one already done, neither of which reaches here. Why it was not sent, said to Claude, who can then
// tell Dan in the reply; undefined once it was.
const tellDan = async ($: EngineInterface, card: StepsCard): Promise<string | undefined> => {
  const n = openStep(card)
  const s = n === undefined ? undefined : card.steps[n]
  if (n === undefined || !s) return undefined
  const text = `"${card.heading}" is pinned. Next, step ${n + 1} of ${stepsOnly(card).steps.length}: ${s.title}`
  try {
    const r = await ($ as unknown as { goalTracker: GoalTracker }).goalTracker.waitingOnYou({ message: text })
    return r?.isSent === true ? undefined : r?.reason || 'the goal tracker did not say why'
  } catch (err) {
    // The noun missing is a TypeError in this mod's own code; one that failed inside the goal
    // tracker reaches here rewrapped by the engine, and is said as it is.
    // Read by the one reader (#1281): a goal tracker whose loaded copy lacks the member is said as
    // the skew's own sentence.
    return missingOf(err)?.kind === 'noun' ? 'the goal tracker mod, which sends the notifications, is not loaded' : message(err)
  }
}

const left = (card: StepsCard) => {
  const n = openStep(card)
  return n === undefined ? 'every step is finished' : `step ${n + 1} of ${stepsOnly(card).steps.length} is next`
}

const STEP_SCHEMA = {
  type: 'object',
  properties: {
    title: { type: 'string', description: 'What to do, in a few words.' },
    url: { type: 'string', description: 'The direct https:// link to the page the step is done on.' },
    location: {
      type: 'string',
      description:
        'Only where there is no page: a place Dan can find by looking, naming the app and the window, then the screen or section (for example "Terminal, a new window" or "System Settings, Privacy and Security"). For something he types to you in this session, write "paste it where you type your messages to me". The card draws the "Where:" label itself, so do not write it.',
    },
    // #872: a list, one action per item, drawn as a numbered sub list; a plain string still works.
    clicks: {
      anyOf: [{ type: 'array', items: { type: 'string' }, minItems: 1 }, { type: 'string' }],
      description:
        'What Dan does there, as a list with one action per item, in order (["Open Terminal", "Paste the command and press Return", "Type /exit"]); the card numbers them under "What to do:". Never join several actions into one sentence. Do not write the label or the numbers.',
    },
    value: { type: 'string', description: 'A value to paste, given a Copy button.' },
    // #1239: every step is open at once, so one that uses an earlier step's result says so.
    needs: {
      type: 'string',
      description:
        'Only when this step uses something an earlier step makes: what, in a few words, naming that step (for example "the password made in step 1"). The card draws the "Needs:" label itself, so do not write it. On a step that only asks Dan for a yes or a decision, give here instead the kind of reason it needs him, as a picker\'s metadata "needs" does, which is judged and never drawn: one of '
        + `${Object.keys(NEEDS).join(', ')}.`,
    },
    quote: {
      type: 'string',
      description: 'Only on a step that asks, where its needs is he-asked or tool-asked: the words that prove it, as a picker takes them, copied from what Dan typed or from what the tool returned.',
    },
    checked: {
      type: 'string',
      enum: ['already-done', 'not-done', 'cannot-check'],
      description: 'What you found when you checked this step against the current state before handing it over.',
    },
  },
  required: ['title', 'checked'],
}

// The two tools' words, exported so a test can hold them to what Dan asked of them (#872).
export const STEPS_DESCRIPTION =
  'Pin manual steps for Dan as a card he works through, instead of listing them in your reply. The card is for what he does himself, never for asking his permission: where you would ask whether you may do something, or which way to go, do what you recommend and list it under "Decided for you". A step that only asks him for a yes or a decision is refused, with nothing pinned, unless its needs is a kind of reason that is true of it, by the same check a picker gets, with the words as its quote for he-asked and tool-asked. Put on the card only a step Dan can do now; a step waiting on something else (a merge, a deploy, a later session) stays in the issue, not on the card. Check every step against the current state first (the hand-off rule). Each step needs its direct link, or where there is no page a location Dan can find (the app and the window), plus its actions as a list, one action per item, and any value to paste. Every step is shown open at once, each with its own Done, so Dan can work ahead: where a step uses something an earlier step makes, say so in its needs. The card labels them "Where:", "What to do:" and "Needs:" and numbers the actions, so write no labels or numbers. Pinning replaces the card. When Dan presses Done you receive "step N done": check it took where you can and call steps_done.'
export const VERDICT_DESCRIPTION =
  'Record whether the open manual step took, after Dan pressed Done ("step N done") or said he did it: checked when you verified it, per-you when it cannot be checked, not-done when you checked and it did not take (the step opens again). Only the open step (the first one not finished) takes checked, per-you or not-done. When Dan says a step other than the open one is done, do not guess which he means and do not record the steps before it to reach it: a call naming any other step is refused, so ask Dan which step he means, then record only the open one. Steps are recorded in order. When Dan pressed Done on a later step while an earlier one is unfinished, that call is refused too: ask Dan whether every earlier step is done; on a yes record each in order, the open step first, and on a no record nothing. The card shows when each step finished, and tells a step Dan pressed Done on from one you recorded per you. withdrawn takes any unfinished step off the card undone, at any time, when it cannot be done now; the card shows it as taken off, not done.'
export const VERDICT_INPUT = {
  type: 'object',
  properties: { step: { type: 'integer', minimum: 1 }, checked: { type: 'string', enum: [...VERDICTS] } },
  required: ['step', 'checked'],
}

// #863: a step handed to Dan in prose scrolls away unseen, so a message of Claude's saying one waits
// on him (any message of the turn since #1608), with no unfinished step on the card he can see,
// sends Claude back to pin it. Once a turn, so it can never loop, and only where the steps tool exists.
let interactive = false

// #4593: why the step a reply leaves at `at` (a phrase, or a command to type) is not this session's
// to pin, or null when it is. The paragraph holding it hands it to another session, or names a step
// another open session's card holds; a typed command is judged by the hand over alone, since typing
// one acts on the session it is typed in. With the record unreadable only the hand over is read.
const notOurs = async ($: EngineInterface, said: readonly string[], at: string, isTyped = false): Promise<string | null> => {
  const text = said.find(t => t.includes(at)) ?? said.join('\n\n')
  const handed = standsDown([], text, at)
  if (handed || isTyped) return handed
  const owners = await liveOwners($)
  if ('unread' in owners) {
    $.ui.log(`Manual steps could not tell whether another session's card holds the step left in prose, so it was judged as this session's: ${owners.unread}`, { to: 'debug' })
    return null
  }
  return standsDown(owners.holders, text, at)
}

// #4593: the steps tool's refusal of steps another open session's card already holds, naming each
// with its session, or undefined when none is; with `pinnedAt`, only a card pinned before that
// moment counts (liveOwners). Unread, the record refuses nothing: the pin goes ahead and the debug
// log says why it was not checked.
const heldElsewhere = async ($: EngineInterface, card: StepsCard, pinnedAt?: number): Promise<string | undefined> => {
  const open = card.steps.filter(s => !s.finished)
  if (!open.length) return undefined
  const owners = await liveOwners($, pinnedAt)
  if ('unread' in owners) {
    $.ui.log(`Manual steps could not tell whether another session's card holds the steps pinned now, so they were pinned without that check: ${owners.unread}`, { to: 'debug' })
    return undefined
  }
  const taken = open.flatMap(s => {
    const h = holderOf(owners.holders, ownedOf(s))
    return h ? [`"${s.title}" (session ${h.session})`] : []
  })
  if (!taken.length) return undefined
  const one = taken.length === 1
  return `${one ? 'This step is' : 'These steps are'} already on the steps card of another session open on this Mac, which shows ${one ? 'it' : 'them'} to Dan and checks ${one ? 'it' : 'them'}: ${taken.join(', ')}. A step belongs to the one session whose card holds it, so nothing was pinned. Pin any other steps without ${one ? 'it' : 'them'}, and say in one line which session's card holds ${one ? 'it' : 'them'}.`
}

const judgeAsking = async ($: EngineInterface, steps: readonly StepsStep[], given: unknown): Promise<{ refusal: string } | { steps: StepsStep[] }> => {
  const prior = (await $.state.get(cardRef)).value?.steps ?? []
  const asks = (s: StepsStep): boolean => s.finished === undefined && onlyAsks(s)
  const reasons: readonly Given[] = Array.isArray(given) ? given : []
  const marked = (isJudged: boolean): { steps: StepsStep[] } => ({
    steps: steps.map((s, i) => {
      const was = asks(s) ? passedAs(s, prior) : undefined
      if (was === undefined && !(isJudged && asks(s))) return withoutKind(s)
      const on = was === undefined ? passedOn(reasons[i] ?? {}) : was.passedOn
      return withoutKind({ ...s, isAskPassed: true, ...(on === undefined ? {} : { passedOn: on }) })
    }),
  })
  if (!steps.some(s => asks(s) && passedAs(s, prior) === undefined)) return marked(false)
  try {
    const interview = (await $.state.get({ plugin: 'picker-manners', key: 'interview' } as never)).value as unknown
    const lastAnswerAt = (await $.state.get({ plugin: 'picker-manners', key: 'interviewAt' } as never)).value as unknown
    if (interviewRunning(interview, lastAnswerAt, await now($))) return marked(false)
    const said = (await $.state.get({ plugin: 'picker-manners', key: 'said' } as never)).value as unknown
    const pasted = (await $.state.get({ plugin: 'picker-manners', key: 'pasted' } as never)).value as unknown
    const quoted = (await $.state.get({ plugin: 'picker-manners', key: 'quoted' } as never)).value as unknown
    const toolSaid = (await $.state.get({ plugin: 'picker-manners', key: 'toolSaid' } as never)).value as unknown
    const carried = await $.state.get({ plugin: 'handoff', key: 'carried' } as never).then(({ value }) => value as unknown, (err: unknown) => ({ missing: message(err) }))
    const refusal = askingFault(steps, reasons, { heard: heardOf(said, pasted, carried), served: servedFrom(quoted), toolSaid: textsFrom(toolSaid) }, prior)
    return refusal === undefined ? marked(true) : { refusal }
  } catch (err) {
    $.ui.log(`Manual steps pinned a step that only asks Dan without judging its reason, because what he said could not be read: ${message(err)}`)
    return marked(false)
  }
}

const lostRace = async ($: EngineInterface, card: StepsCard, prior: StepsCard | null, pinnedAt: number, before: number | null): Promise<string | undefined> => {
  const lost = await heldElsewhere($, card, pinnedAt)
  if (!lost) return undefined
  await $.state.set(pinnedAtRef, before)
  await change($, held => ({ card: putBack(prior, held), out: undefined }), true)
  await refresh($)
  return lost
}

// #4593: after a /clear or a /resume the process goes on under a new id with no session start, so
// the record follows the id: looked for once the command has run, and at each turn for an id that
// changed with no command seen.
const followId = async ($: EngineInterface): Promise<void> => {
  const under = (await $.state.get(heldUnderRef)).value ?? null
  if (under === null) return
  const id = await sessionId($)
  if (id !== undefined && id !== under) await persist($)
}

// #4593: the moment a session ends in a /clear or a /resume, its record is marked as moving, so a
// session started in the project before the move (followId) does not take it over. In the order
// of every write of the record, so a write queued before it is not undone.
const markMoving = ($: EngineInterface, ended: string): Promise<unknown> => {
  const run = persisting.then(async () => {
    if ((await $.state.get(heldUnderRef)).value !== ended) return
    const r: unknown = await $.store.get(`${HELD}${ended}`)
    if (isHeldRecord(r)) await $.store.set(`${HELD}${ended}`, { ...r, movingAt: Date.now() })
  })
  persisting = run.catch(err => $.ui.log(`Manual steps could not mark its steps as moving to the new conversation, so a session started before they move may take them over: ${message(err)}`))
  return persisting
}

const proseStep = (phrase: string) =>
  `${PROSE_MARK} ("${phrase}"), and no steps card holds it, so he may never see it once the reply scrolls away. Check it against the current state, then put it on the card with the ${TOOL} tool: its direct link or a location Dan can find, its actions one per item, and any value to paste. Then say in one line that it is on the card. Only a step he can do now goes on the card; one waiting on something else stays in the issue. If nothing is actually left for Dan to do now, say so in one line instead.`

// #3652: a slash command handed to Dan to type is a step like any other, and only an unfinished step
// naming it answers for it, since a card of other steps closes once those are done and reads as all
// done. It begins with PROSE_MARK, so the turn holding it is not asked this again (turn.ts).
const typedStep = (commands: readonly string[]) => {
  const named = commands.map(c => `\`${c}\``).join(', ')
  return `${PROSE_MARK}: a command to type himself (${named}), and no unfinished step on the steps card holds it, so once he finishes the card's other steps it is forgotten. If he is to type it now, put it on the card with the ${TOOL} tool as a step of its own: location "paste it where you type your messages to me", and the whole command he types as its value. Pinning replaces the card, so pin it again with its unfinished steps and this one. Then say in one line that it is on the card. If he is not to type it now (you only named it, or offered it as an option), say so in one line instead.`
}

// #3842: a call the permission check refused may leave what it was for to Dan, and on 2026-11-27 a
// session told him so in eight replies and pinned nothing. So a turn holding such a refusal, with no
// call of the steps tool after it, is sent back once to pin the step or to say in one line that
// nothing from it is his. Judged on the refusal in the session's own record (hooks/turn.ts), never
// on what the reply says. It begins with REFUSED_MARK, so the turn holding it is blocked again only
// for a call refused after it.
// Kept to about 40 words (Dan, 2026-11-27: "Merge with a shorter hold"): a hold is printed to him as
// well as to Claude, and of the 79 turns it would have held on the work MacBook in 30 days, 70 left
// him nothing. It was 127 words. How a step is written and that pinning replaces the card are the
// steps tool's own description to say, and it does.
const refusedStep = (calls: number) =>
  `${REFUSED_MARK}${calls > 1 ? ` (${calls} calls)` : ''}. A refusal is final. If it left Dan something to do, put that on the steps card (${TOOL}). If not, say exactly: "Nothing from the refusal is yours to do."`

// A step another mod hands the card (#1107), answered by the hooks on the noun's events below, which
// have the whole engine; the noun's own methods answer only when those hooks failed, and say so.
const NOUN_UNANSWERED = "the manual steps mod's own hook did not answer"
// A held card's two answers (#3817), each a value with a reason of its own. A caller acts on the
// value: the goal box asks the session to check its carried steps for the first and never for the
// second, and says both values and both sentences again in its own files, held to these by
// tests/test-close-card-carried-reason.sh.
const HELD_UNCHECKED = 'unchecked'
const HELD_AWAY = 'away'
const CARRIED_HELD = 'the steps carried from an earlier session are held until Claude checks them again'
const AWAY_HELD = 'the steps this session pinned while Dan was away or asleep are held until they are pinned again once he is home and awake'
// Which hold a card is under, or shown. The mark of a pin made while Dan was away or asleep is read
// only on a held card: it is this session's record that it has checked and pinned the steps the
// card holds.
const holdOf = (card: StepsCard) => (!card.isCarried ? ('shown' as const) : card.isPinnedAway === true ? HELD_AWAY : HELD_UNCHECKED)

type Pinned = { value: Awaited<ReturnType<ManualSteps['add']>>; deny?: undefined } | { deny: string; value?: undefined }

const isSameRow = (one: StepsStep, other: StepsStep): boolean =>
  isQuestionRow(one) && isQuestionRow(other) ? isSameQuestion(wholeTitle(one), wholeTitle(other)) : wholeTitle(one) === wholeTitle(other)

const pinStep = async ($: EngineInterface, e: Parameters<ManualSteps['add']>[0], mark: Pick<StepsStep, 'isQuestion' | 'wholeQuestion'> = {}): Promise<Pinned> => {
  if (!interactive) return { value: { isShown: false, reason: 'this session has nobody at its prompt' } }
  const made = cardFrom({ heading: e.heading, steps: [{ ...e.step, checked: 'not-done' }] })
  if ('refusal' in made) return { deny: made.refusal }
  const by = await sessionId($)
  const added = {
    ...(made.card.steps[0] as StepsCard['steps'][number]),
    isAdded: true,
    ...(by ? { pinnedBy: by } : {}),
    ...(e.step.sessionOnly === true ? { isSessionOnly: true } : {}),
    ...(e.step.noDone === true ? { isNoDone: true } : {}),
    ...mark,
  }
  const how = await change($, card => {
    if (!card || nextStep(card) === undefined) return { card: { ...made.card, steps: [added] }, out: 'shown' as const }
    if (card.steps.some(s => !s.finished && isSameRow(s, added))) return { card, out: holdOf(card) }
    return { card: withStep(card, added, made.card.heading), out: holdOf(card) }
  })
  if (how === HELD_UNCHECKED) return { value: { isShown: false, held: HELD_UNCHECKED, reason: CARRIED_HELD } }
  if (how === HELD_AWAY) return { value: { isShown: false, held: HELD_AWAY, reason: AWAY_HELD } }
  const card = (await $.state.get(cardRef)).value ?? null
  if (!card) return { value: { isShown: false, reason: 'the card was taken away as it was added' } }
  const place = (await $.state.get(placeRef)).value ?? null
  const failed = place === null ? await placeNew($, card) : await publishWhere($, place, card)
  return { value: failed ? { isShown: false, reason: `the card could not be shown (${failed})` } : { isShown: true } }
}

const addStep: Hook<'manualSteps.add'> = ($, e) => pinStep($, e)

const askedRef = { plugin: 'manual-steps', key: 'asked' } as const
const QUESTION_PLACE = 'This session, at the prompt: type your answer'
const QUESTION_TITLE_MAX = 300

const pinQuestion = async ($: EngineInterface, question: string): Promise<void> => {
  const shown = (await $.state.get(cardRef)).value ?? null
  if (shown !== null && holdOf(shown) === 'shown' && isAskedByStep(shown, question)) {
    $.ui.log(`Manual steps left a question to Dan off the card because a step on the card already asks it: "${clipped(question, QUESTION_TITLE_MAX)}"`)
    return
  }
  const step = { title: clipped(question, QUESTION_TITLE_MAX), location: QUESTION_PLACE, sessionOnly: true, noDone: true }
  const pinned = await pinStep($, { heading: QUESTION_HEADING, step }, { isQuestion: true, wholeQuestion: question })
  if (pinned.deny === undefined && pinned.value.isShown) return
  const why = pinned.deny ?? pinned.value.reason ?? 'the card gave no reason'
  const isKeptUnseen = pinned.deny === undefined && pinned.value.held !== undefined
  $.ui.log(
    isKeptUnseen
      ? `Manual steps keeps the question this turn was held for, or ended on, on a steps card that is not shown yet, so Dan has not seen it there: ${why}`
      : `Manual steps could not show Dan the question this turn was held for, or ended on: ${why}`,
  )
}

type Asks = (row: StepsStep) => boolean

const anyQuestion: Asks = () => true

const isDrawnRow: Asks = row => row.isDrawn === true

const isAskedBy = (step: StepsStep, asks: Asks): boolean => isQuestionRow(step) && !step.finished && asks(step)

const holdsQuestion = (card: StepsCard | null, asks: Asks = anyQuestion): boolean => card !== null && card.steps.some(s => isAskedBy(s, asks))

const dropQuestions = async ($: EngineInterface, asks: Asks = anyQuestion): Promise<void> => {
  if (!holdsQuestion((await $.state.get(cardRef)).value ?? null, asks)) return
  const isDropped = await change($, card => {
    if (!card || !holdsQuestion(card, asks)) return { card, out: false }
    const next = { ...card, steps: card.steps.filter(s => !isAskedBy(s, asks)) }
    return { card: nextStep(next) === undefined ? null : next, out: true }
  })
  if (isDropped) await refresh($)
}

const isAsleep = async ($: EngineInterface): Promise<boolean> => {
  try {
    return (await ($ as unknown as { scopeModes: { isAsleep: () => Promise<boolean> } }).scopeModes.isAsleep()) === true
  } catch (err) {
    if (missingOf(err)) return false
    throw err
  }
}

const LET_GO_BY = {
  line: 'let a question go as not one for Dan',
  picker: 'took a question to Dan as asked in a picker he answered or closed',
  list: 'took a question to Dan as decided under "Decided for you"',
} as const

const questionAsk = async ($: EngineInterface, printed: TurnPrinted, last: string | null, isChained: boolean): Promise<string | null> => {
  let found: string | null = null
  try {
    if (printed.state !== 'printed') return null
    const asked = (await $.state.get(askedRef)).value ?? null
    const end = questionAtStop(printed.out, last, promptId => {
      if (promptId === null) return isChained ? { question: null } : null
      return asked !== null && promptId === asked.promptId ? { question: asked.question } : null
    })
    if (end.does !== 'hold' && end.letGo !== undefined) $.ui.log(`Manual steps ${LET_GO_BY[end.letGo.by]}: "${clipped(end.letGo.question, QUESTION_TITLE_MAX)}"`)
    if (end.does === 'nothing') return null
    const questions = end.does === 'pin' && end.held !== undefined ? [end.held, end.question] : [end.question]
    found = questions.map(question => clipped(question, QUESTION_TITLE_MAX)).join('" and "')
    if (await isAsleep($)) {
      $.ui.log(`Manual steps left a question to Dan ${end.does === 'pin' ? 'unpinned' : 'unheld'} because this session is in sleep mode: "${found}"`)
      return null
    }
    if (end.does === 'pin') {
      const answered = asked !== null && asked.isAnswered === true && asked.promptId === end.promptId ? asked.question : null
      const leftOut = questions.filter(question => answered !== null && isSameQuestion(answered, question))
      const unanswered = questions.filter(question => !leftOut.includes(question))
      for (const question of leftOut)
        $.ui.log(
          `Manual steps ${unanswered.length ? 'left a question to Dan unpinned' : 'pinned no question to Dan'} because he sent a message after the turn was held for it: "${clipped(question, QUESTION_TITLE_MAX)}"`,
        )
      for (const question of unanswered) await pinQuestion($, question)
      return null
    }
    await $.state.set(askedRef, { promptId: end.promptId, question: end.question })
    return questionHold(end.question)
  } catch (err) {
    $.ui.log(`Manual steps could not check this turn's end for a question to Dan, so the turn ends unchecked${found === null ? '' : `, on "${found}"`}: ${message(err)}`)
    return null
  }
}

const finishStep: Hook<'manualSteps.finish'> = async ($, e) => {
  const at = await now($)
  const isFinished = await change($, card => {
    const i = card ? card.steps.findIndex(s => !s.finished && !isQuestionRow(s) && s.title === e.title) : -1
    if (!card || i < 0) return { card, out: false }
    const next = { ...card, steps: card.steps.map((s, k) => (k === i ? { ...s, isSent: false, finished: 'checked' as const, finishedAt: at } : s)) }
    return { card: settled(next), out: true }
  })
  if (isFinished) await refresh($)
  return { value: { isFinished } }
}

// #3770: a step another mod takes back, because what it asked for no longer holds: off the card as
// withdrawn (drawn "taken off, not done"), never as done, and the card goes when nothing is left.
// A step for this session alone on a held card leaves it outright: a held card is drawn nowhere and
// such a step is kept nowhere, so a withdrawn copy would only pile up, one for each time a mod adds
// its step to the held card and takes it back (#3817).
const withdrawStep: Hook<'manualSteps.withdraw'> = async ($, e) => {
  const at = await now($)
  const isWithdrawn = await change($, card => {
    const i = card ? card.steps.findIndex(s => !s.finished && !isQuestionRow(s) && s.title === e.title) : -1
    if (!card || i < 0) return { card, out: false }
    const isDropped = card.isCarried === true && card.steps[i]?.isSessionOnly === true
    const next = { ...card, steps: isDropped ? card.steps.filter((_, k) => k !== i) : card.steps.map((s, k) => (k === i ? { ...s, isSent: false, finished: 'withdrawn' as const, finishedAt: at } : s)) }
    return { card: settled(next), out: true }
  })
  if (isWithdrawn) await refresh($)
  return { value: { isWithdrawn } }
}

/**
 * Keeps that Claude's verdict finished the last open step of `card` (#3864), for a mod that acts on
 * a card worked through: the goal box asks the session about its box then. Only a verdict through
 * steps_done is kept. A step another mod finishes or takes off through the noun is that mod's own
 * housekeeping, and the close this session card goes that way. The step is recorded by now, so a
 * record that cannot be kept is said in the debug log and never fails the verdict.
 */
const noteEmptied = async ($: EngineInterface, card: StepsCard, at: number): Promise<void> => {
  let session: string | undefined
  try {
    const id: unknown = await $.session.id()
    if (typeof id === 'string' && id) session = id
  } catch (err) {
    $.ui.log(`manual-steps: could not read this session's id, so a step done on the card counts as this session's unless it is marked as an earlier session's: ${message(err)}`, { to: 'debug' })
  }
  try {
    await $.state.set(emptiedRef, emptiedBy(card, session, at))
  } catch (err) {
    $.ui.log(`manual-steps: could not record that the last step on the card was recorded, so the goal box is not told: ${message(err)}`, { to: 'debug' })
  }
}

const stepsAsk = async ($: EngineInterface, e: Parameters<Hook<'classic.Stop'>>[1], r: Awaited<ReturnType<typeof pagesAtStop>>, turn: TurnAt, last: string | null): Promise<Awaited<ReturnType<typeof pagesAtStop>>> => {
  if (turn.state === 'unreadable')
    $.ui.log(`Manual steps could not read this turn from its transcript, so only its last message was checked for a step left in prose, and it was not checked for a question to Dan: ${turn.why}`)
  // Said at every turn end it happens at, held or not, so how often the reader falls short can be counted.
  else if (turn.isCutShort) $.ui.log(`Manual steps read this turn only part of the way back to its first record: the transcript reader stopped at its limit on ${turn.stoppedAt ?? 'something it did not name'}`)
  const isTurnRead = turn.state === 'read' && turn.promptId !== null
  const isHeld = isTurnRead ? turn.isOurs : e.stop_hook_active
  const texts = turn.state === 'read' ? turn.texts : []
  // The transcript may not yet hold the last message when the turn ends, so it is added unless it is there.
  const said = last !== null && texts.at(-1) !== last ? [...texts, last] : texts
  // #3842: the calls of this turn the permission check refused with no step pinned after them, read
  // from the turn itself, unless Claude said in one line that nothing from them is Dan's to do.
  // #3860: asked about even in a turn this mod already held, when the call was refused after that
  // hold; and a turn that could not be read to its start is said to be unread (hooks/turn.ts).
  const about = refusalAsk(turn, said, isHeld, t => saysNothingFromRefusal(t) || saysNoneNow(t))
  const refused = about.ask === 'refused' ? refusedStep(about.calls) : about.ask === 'unread' ? unreadStep() : null
  // #1811: Claude saying plainly that none of the steps are Dan's to do now answers this check as it
  // answers the page check, one acknowledgement read by both rules that ask for it (L330). Said
  // before a call was refused, it does not answer for that call.
  if (isHeld || saysNoneNow(said)) return refused ? { ...r, block: r.block ? `${r.block}\n\n${refused}` : refused } : r
  const phrase = said.map(waitingPhrase).find(p => p !== null) ?? null
  // #3652: a slash command handed to Dan to type, judged against the card's steps, not its presence.
  const commands = [...new Set(said.flatMap(typedCommands))]
  if (!phrase && commands.length === 0 && !refused) return r
  let card: StepsCard | null
  try {
    card = (await $.state.get(cardRef)).value ?? null
  } catch (err) {
    // Unread, it is not taken as no card: blocking on a guess would send Claude to pin a card
    // that may already be there. Said, so a check that stops working is seen (fail loud).
    $.ui.log(`Manual steps could not read the steps card, so a step left in prose was not checked: ${message(err)}`)
    // #3842: a refused call is judged without the card, so it is still asked about.
    return refused ? { ...r, block: r.block ? `${r.block}\n\n${refused}` : refused } : r
  }
  const shown = card && !card.isCarried ? stepsOnly(card) : null
  // #4593: a step or a command the reply hands to another session, or one another open session's
  // card holds, is that session's: no ask here.
  const missing: string[] = []
  for (const c of commands.filter(c => !onCard(shown, c))) {
    const why = await notOurs($, said, c, true)
    if (why) $.ui.log(`Manual steps did not ask for ${c} to be pinned: ${why}`, { to: 'debug' })
    else missing.push(c)
  }
  // One step gets one ask (review of pull request 3677): a phrase found only in the words that hand
  // a held command over is that command's step, which the command's ask already covers. A phrase
  // anywhere else in the turn is another step, and keeps its own ask.
  const found = missing.length ? (said.map(t => waitingPhrase(apartFromTyped(t, missing))).find(p => p !== null) ?? null) : phrase
  const asked = found && !(shown && nextStep(shown) !== undefined) ? found : null
  const why = asked ? await notOurs($, said, asked) : null
  if (why) $.ui.log(`Manual steps did not ask for the step left in prose ("${asked}") to be pinned: ${why}`, { to: 'debug' })
  const other = why ? null : asked
  // #3842: a refused call keeps its own ask too: a card pinned before a call was refused holds some
  // other step than the one the refusal left.
  const asks = [missing.length ? typedStep(missing) : null, other ? proseStep(other) : null, refused].filter(a => a !== null)
  if (!asks.length) return r
  const ours = asks.join('\n\n')
  return { ...r, block: r.block ? `${r.block}\n\n${ours}` : ours }
}

export const register: Register = on => {
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    const manualSteps: ManualSteps = {
      add: async () => {
        throw new Error(NOUN_UNANSWERED)
      },
      finish: async () => {
        throw new Error(NOUN_UNANSWERED)
      },
      withdraw: async () => {
        throw new Error(NOUN_UNANSWERED)
      },
      owners: async () => {
        throw new Error(NOUN_UNANSWERED)
      },
    }
    return { ...built, manualSteps }
  })
  on('manualSteps.add', addStep)
  on('manualSteps.finish', finishStep)
  on('manualSteps.withdraw', withdrawStep)
  // #4593: the record of which open session's card holds each step, for a mod about to ask a session
  // to pin one. Unread, it is refused with why rather than answering that nobody holds anything:
  // refused, since a hook that throws is skipped and the caller would hear only that it did not answer.
  on('manualSteps.owners', async $ => {
    const owners = await liveOwners($)
    if ('unread' in owners) return { deny: `which session's card holds each step could not be read: ${owners.unread}` }
    return { value: owners }
  })

  on('session.end', async ($, e, next) => {
    if (e.reason === 'clear' || e.reason === 'resume') await markMoving($, e.sessionId)
    return next(e)
  })
  on('command.run', { command: ['clear', 'resume'] }, async ($, e, next) => {
    const r = await next(e)
    await followId($)
    return r
  })

  on('session.start', async ($, e, next) => {
    interactive = e.isInteractive === true
    // This module's own bookkeeping starts afresh, as a reload's fresh module has it (#1703): the
    // running turn is then read from $.state.
    turn.forget()
    // Steps are for a person at the prompt; a -p run or the SDK has nobody to do them.
    if (!e.isInteractive) return next(e)
    await $.tool.register({
      name: 'steps',
      description: STEPS_DESCRIPTION,
      inputSchema: {
        type: 'object',
        properties: { heading: { type: 'string', description: 'What the steps are for, in a few words.' }, steps: { type: 'array', items: STEP_SCHEMA, minItems: 1 } },
        required: ['heading', 'steps'],
      },
    })
    await $.tool.register({
      name: 'steps_done',
      description: VERDICT_DESCRIPTION,
      inputSchema: VERDICT_INPUT,
    })
    await $.command.register({ name: 'steps', description: 'Show the manual steps card again' })
    // Carried over from an earlier session here: held, not shown, until Claude has re-checked them
    // and pinned them again (the context note below asks for that). Only at a session's own start:
    // a reload of the mod runs this again with $.state kept, and the card already in it is the one
    // Dan is working through, not one to hold (#708).
    try {
      const held = await $.state.get(cardRef)
      if (held.version === 0) {
        const carry = await carryIn($)
        const kept = carry?.card
        if (carry && kept && Array.isArray(kept.steps) && nextStep(kept) !== undefined) {
          // #3770: a kept step that records no session is marked as an earlier session's, here only.
          // #3817: nothing kept says this session has checked them, so any such mark is dropped.
          const { isPinnedAway: _away, ...unchecked } = carriedIn(kept)
          const set = await $.state.set(cardRef, { ...unchecked, isCarried: true }, { ifVersion: 0 })
          if (set.isSet) {
            await $.state.set(placeRef, null)
            await handOver($, carry)
          }
        }
      }
    } catch (err) {
      $.ui.log(`Manual steps could not read the steps kept from an earlier session: ${message(err)}`)
    }
    // A reload keeps the card where it is shown but not this module's timer (#1752): followed again.
    const shownAt = (await $.state.get(placeRef)).value ?? null
    if (shownAt === 'band' || shownAt === UNASKED_PANE) watch($)
    return next(e)
  })

  on('prompt.context', async ($, e, next) => {
    const card = await carriedHere($)
    const text = card?.isCarried ? carriedNote(card) : null
    if (text === null) return next(e)
    return next({ ...e, blocks: [...e.blocks, { name: 'manualSteps', text }] })
  })

  // The turn "step N done" started, noted so its end can be judged. A turn already running when
  // Done was pressed is not it: that Done is held for the running turn (#2482), and goes as a prompt
  // only at that turn's end, or at once when the running turn could not be read.
  on('turn.start', async ($, e, next) => {
    const r = await next(e)
    // Only the main loop raises turn.start; a subagent's run raises none.
    await setRunningTurn($, e.turnId)
    await followId($)
    // #1811: a page published in a turn that ended with no turn end is not judged in this one.
    if (interactive) await clearTurnPages($)
    const card = (await $.state.get(cardRef)).value ?? null
    const step = stepsReported(e.text).find(n => card?.steps[n - 1]?.isSent)
    if (step !== undefined) await $.state.set(waitingRef, { turnId: e.turnId, step })
    return r
  })

  // That turn ended, answered, interrupted or failed, with the step still waiting on Claude: its
  // Done comes back and a toast says why, so a Done is never stuck on "sent" (#708). A verdict
  // Claude gives later still lands, since a step need not be waiting to take one.
  on('turn.complete', async ($, e, next) => {
    const r = await next(e)
    if (e.agentId !== undefined) return r
    await setRunningTurn($, null)
    // #2437: Dones held for this turn go as prompts, off the hook, so no prompt is ever sent from
    // inside a hook the turn's end is waiting on. A turn Dan stopped (Esc) sends none, as Esc drops a
    // queued prompt: they stay sent, and the fallback below gives their Done back (#734).
    if (heldSteps((await $.state.get(cardRef)).value ?? null).length) {
      if (e.reason === 'aborted') {
        await change($, card => (card ? { card: unheld(card, heldSteps(card)), out: undefined } : { card, out: undefined }))
        await refresh($)
      } else $.clock.after(0, () => void sendHeld($).catch(err => $.ui.log(`manual-steps: could not send a Done held for the turn that ended: ${message(err)}`, { to: 'debug' })))
    }
    const waiting = (await $.state.get(waitingRef)).value ?? null
    if (!waiting || waiting.turnId !== e.turnId) {
      // A step still sent whose turn has not started may be queued behind this one, or dropped
      // with it: the fallback above waits from now (#734).
      if ((await $.state.get(cardRef)).value?.steps.some(s => s.isSent)) armFallback($)
      return r
    }
    await $.state.set(waitingRef, null)
    await giveDoneBack($, waiting.step - 1)
    // Another step sent beside it (#1239) may be queued behind this turn, or dropped with it.
    if ((await $.state.get(cardRef)).value?.steps.some(s => s.isSent)) armFallback($)
    return r
  })

  // Both tools are answered here and never passed down, so the guards beneath (the secret guard) are
  // asked through mod-kit's screen before a value is drawn with Copy or kept (#707).
  // #2437: a Done pressed mid turn rides on the main turn's next tool result as context, which
  // reaches the turn's very next request (measured on Claude Code 2.1.319), once per press. A
  // subagent's call is not the main turn's, and a refusal carries no context, so the next one does.
  on('tool.call', async ($, e, next) => {
    const r = await next(e)
    if (e.agentId !== undefined || r.deny !== undefined || !interactive) return r
    if (!untoldSteps((await $.state.get(cardRef)).value ?? null).length) return r
    const at = await now($)
    const notes = await change($, card => {
      const ks = untoldSteps(card)
      return card && ks.length ? { card: heldFor(card, ks, 'toldAt', at), out: ks.map(k => heldNote(card, k)) } : { card, out: [] as string[] }
    })
    if (!notes.length) return r
    await refresh($)
    return { ...r, context: [...(r.context ?? []), ...notes] }
  }).catch(watchesOnly)

  on('tool.call', { tool: ASK_TOOL }, async ($, e, next) => {
    const r = await next(e)
    if (e.agentId !== undefined || r.deny !== undefined || r.isError === true || !interactive) return r
    if (askFault(e as unknown as Record<string, unknown>) !== undefined) return r
    const answered = answeredIn(r.result)
    if (answered.length) await dropQuestions($, row => answered.some(asked => isAbout(wholeTitle(row), asked)))
    return r
  }).catch(watchesOnly)

  on('prompt.submit', async ($, e, next) => {
    const r = await next(e)
    if (!interactive || r.drop !== undefined || e.command !== undefined) return r
    if (stepsReported(e.text).length > 0) return r
    const asked = (await $.state.get(askedRef)).value ?? null
    const isHeldFor = asked !== null && asked.isAnswered !== true
    const isShownOne = holdsQuestion((await $.state.get(cardRef)).value ?? null, isDrawnRow)
    if (!isHeldFor && !isShownOne) return r
    if (!(await $.modkit.isDans({ origin: e.origin }))) return r
    if (isHeldFor) await $.state.set(askedRef, { ...asked, isAnswered: true })
    if (isShownOne) await dropQuestions($, isDrawnRow)
    return r
  }).catch(watchesOnly)

  on('tool.call', { tool: TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    const read = cardFrom(e)
    if ('refusal' in read) return { deny: read.refusal }
    const judged = await judgeAsking($, read.card.steps, (e as { steps?: unknown }).steps)
    if ('refusal' in judged) return { deny: judged.refusal }
    const made = { card: { ...read.card, steps: judged.steps } }
    // #4593: a step belongs to the one session whose card holds it, which checks it and shows it.
    const taken = await heldElsewhere($, made.card)
    if (taken) return { deny: taken }
    // #1811: called and not refused, it answers a page of steps published this turn (hooks/pages.ts).
    await notePinned($)
    const prior = (await $.state.get(cardRef)).value ?? null
    const session = await sessionId($)
    const pinnedOver = (held: StepsCard | null): StepsCard => keepAdded(keepFinished(pinnedBy(made.card, held, session), held), held)
    const card = pinnedOver(prior)
    if (openStep(card) === undefined) {
      const rest = await change($, held => {
        const left = settled(pinnedOver(held))
        return { card: left, out: left }
      })
      if (rest === null) await hide($)
      else await refresh($)
      const n = stepsOnly(card).steps.length
      return { result: `${n === 1 ? 'The one step was' : `All ${n} steps were`} already done, so nothing was pinned.` }
    }
    // While Dan is away (#621) the steps are held for the held card he sees on coming home, not
    // shown on the Mac; kept in the store all the same. Pressing the held row asks Claude to check
    // them again and pin them. Scope modes holds them while he is asleep too. Marked as pinned by
    // this session under that hold (#3817), so a mod adding a step is told the card waits for him
    // and not for a check.
    const before = (await $.state.get(pinnedAtRef)).value ?? null
    const pinnedAt = Date.now()
    await $.state.set(pinnedAtRef, pinnedAt)
    const held = await holdWhileAway($, card)
    if (held) {
      await change($, shown => ({ card: { ...pinnedOver(shown), isCarried: true, isPinnedAway: true }, out: undefined }), true)
      const lost = await lostRace($, card, prior, pinnedAt, before)
      if (lost) return { deny: lost }
      await hide($)
      return { result: `Dan is away, so "${card.heading}" was held for when he is home rather than shown.` }
    }
    const pinned = await change(
      $,
      held => {
        const over = pinnedOver(held)
        return { card: over, out: over }
      },
      true,
    )
    const lost = await lostRace($, card, prior, pinnedAt, before)
    if (lost) return { deny: lost }
    const failed = await placeNew($, pinned)
    if (failed) return { result: `The steps card could not be shown: ${failed}. Give Dan the steps in your reply instead.` }
    const unsent = await tellDan($, card)
    return { result: `Pinned "${card.heading}": ${left(card)}.${unsent ? ` Dan was not notified: ${unsent}.` : ''}` }
  }).catch(($, e, next) => cutOwn('the manual steps mod', next))

  on('tool.call', { tool: VERDICT_TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    const input = e as unknown as { step?: unknown; checked?: unknown }
    const at = await now($)
    const out = await change<{ refusal: string } | { card: StepsCard; rest: StepsCard | null }>($, card => {
      if (!card || card.isCarried) return { card, out: { refusal: 'No steps are pinned; pin them with the steps tool first.' } }
      const r = finish(card, Number(input.step), input.checked as StepsVerdict, at)
      if ('refusal' in r) return { card, out: r }
      const rest = settled(r.card)
      return { card: rest, out: { card: r.card, rest } }
    })
    if ('refusal' in out) return { deny: out.refusal }
    const done = openStep(out.card) === undefined
    if (done) await noteEmptied($, out.card, at)
    await refresh($)
    if (!done) return { result: `Step ${String(input.step)} recorded; ${left(out.card)}.` }
    return { result: out.rest === null ? 'Every step is finished, so the card is gone.' : 'Every step is finished. The question to Dan stays pinned until he answers it.' }
  }).catch(($, e, next) => cutOwn('the manual steps mod', next))

  // The card's buttons, pressed by a click or by /press (#939): mod-kit raises both as modkit.press.
  // Copy link takes the whole address where the terminal draws no hyperlinks (#708). Where a click
  // may not land, mod-kit draws no Open or Copy link and the link wraps whole to be selected. Open
  // hands the link to the default browser (#1215).
  on('modkit.press', async ($, e, next) => {
    // Each button names its step (#1239); a bare one, drawn before, names the open step.
    const card = (await $.state.get(cardRef)).value ?? null
    const p = pressed(e.element, card ? openStep(card) : undefined)
    if (!p) return next(e)
    // Done, Copy and Open each finish well inside a noun's 10 s (#744): a state change, then a prompt
    // sent, a copy or a bounded open, so the press is answered once its work is done.
    const i = p.step
    if (i !== undefined) {
      if (p.action === 'open-link') await pressOpen($, i)
      else if (p.action === 'copy') await pressCopy($, i, 'value', e.surface)
      else if (p.action === 'copy-link') await pressCopy($, i, 'url', e.surface)
      else await pressDone($, i)
    }
    return { value: { isAnswered: true } }
  })

  on('command.run', { command: 'steps' }, async $ => {
    const card = (await $.state.get(cardRef)).value ?? null
    if (!card || nextStep(card) === undefined) return { text: 'No manual steps are pinned for this project.' }
    // Asked, so the pane is placed at any width; under its own id, so asking does not lower the
    // width a later card opened unasked needs.
    if (await openPane($, ASKED_PANE, card)) return { text: 'The steps card is open.' }
    await leavePane($)
    await $.state.set(placeRef, 'band')
    const failed = await publishBand($, card)
    return { text: failed ? `The steps card could not be shown: ${failed}.` : 'The steps card is in the band above the prompt.' }
  })

  on('classic.Stop', async ($, e, next) => {
    const r = await pagesAtStop($, e, next, interactive)
    if (!interactive) return r
    const last = typeof e.last_assistant_message === 'string' ? e.last_assistant_message : null
    const printed = await turnRead(typeof e.transcript_path === 'string' ? e.transcript_path : '', argv => $.process.run(argv, { timeoutMs: TURN_TIMEOUT_MS }))
    const steps = await stepsAsk($, e, r, turnOf(printed), last)
    const question = await questionAsk($, printed, last, e.stop_hook_active === true)
    return question ? { ...steps, block: steps.block ? `${steps.block}\n\n${question}` : question } : steps
  }).catch(() => cutPasses('a turn end is sent back only for a step, a typed command, a refused call or a question to Dan this hook read in the turn, and sending one back unread would cost a turn on a guess'))

  // #1811: each page published is judged for steps (hooks/pages.ts); the turn's end above starts from
  // pagesAtStop, which refuses a page of steps nothing answered, beside the prose step.
  registerPages(on, () => interactive)

  // Dan closing either pane does not finish the steps: the card stays pinned, in the band. One hook
  // answering for every id in PANES, so a pane id added there cannot be left without it.
  on('ui.close', closedByHand)
}

const closedByHand: Hook<'ui.close'> = async ($, e, next) => {
  const r = await next(e)
  if (e.origin.kind !== 'person' || !isPane(e.id)) return r
  await clearPane($, e.id)
  const card = (await $.state.get(cardRef)).value ?? null
  if (card && !card.isCarried && nextStep(card) !== undefined) {
    await $.state.set(placeRef, 'band')
    const failed = await publishBand($, card)
    if (failed) $.ui.toast(`The steps card could not be moved to the band: ${failed}.`)
  } else await $.state.set(placeRef, null)
  return r
}
