import type { StepsCard, StepsEmptied, StepsFinish, StepsStep } from '../types/index.d.ts'
import { asksTheSame, onlyAsks } from './asking.ts'

// The steps card's data (#614, docs/mods-design.md "Manual steps"): what a handover must carry, and
// the lines the card is drawn as. Pure, so the band (through mod-kit) and the side pane draw the
// same lines from one place.

/** What Claude says it found when it checked a step against the current state before handing it over. */
export const CHECKED = ['already-done', 'not-done', 'cannot-check'] as const
/**
 * What Claude says after Dan pressed Done: it checked it took, it cannot check (so on Dan's word), or
 * it did not take. Or, at any time, that a step cannot be done now and comes off the card (#872).
 */
export const VERDICTS = ['checked', 'per-you', 'not-done', 'withdrawn'] as const
export type StepsVerdict = (typeof VERDICTS)[number]

// How a finished step reads after its title. A Record over the type, so a new way of finishing
// cannot ship without its words (L113). Grey reads as old (#886: Dan took steps recorded a minute
// before for ones "done days ago"), so only a step finished before this card is grey: found done
// when it was pinned, or finished in an earlier session. One finished in this session is struck
// through in the terminal's own colour, with the time it finished. `earlier` is the words before
// "in an earlier session" and the time, and `after` any words after the time.
type Finish = { text: string; earlier: string; after?: string; color?: string; isUndone?: true }
const FINISH: Record<StepsFinish, Finish> = {
  already: { text: 'already done before this card', earlier: 'already done' },
  checked: { text: 'checked', earlier: 'checked', color: 'success' },
  // Recorded by Claude on Dan's word with no Done pressed: labelled so, never read as his press.
  'per-you': { text: 'done, per you, recorded', earlier: 'done, per you,' },
  // Removed, never done (#872): its title is not struck through, which is how a done step reads.
  // The time goes with being taken off, never after "not done", which would read as not done then.
  withdrawn: { text: 'taken off, not done', earlier: 'taken off', after: ', not done', isUndone: true },
}
// A per you verdict on a step whose Done Dan pressed: the card asked, so it says he pressed it.
const PRESSED: Finish = { text: 'done, you pressed Done', earlier: 'done, you pressed Done,' }
const finishOf = (s: StepsStep): Finish => (s.finished === 'per-you' && s.isPressed ? PRESSED : FINISH[s.finished ?? 'already'])

/** The moment a card is drawn, and the zone its times are read in (left out, this Mac's own). */
export type DrawnAt = { now: number; timeZone?: string }

// When a step finished, as a date and a clock time, so it stays true on a card nobody redraws (L589):
// a time alone would read as today on the next day. "on Oct 4 at 3:41 PM", with the year when it is
// not the year the card is drawn in. A zone Intl does not know is read as this Mac's own rather than
// refusing to draw the card.
export const finishedWhen = (at: number, drawn: DrawnAt): string => {
  const parts = (t: number, o: Intl.DateTimeFormatOptions) => {
    try {
      return new Intl.DateTimeFormat('en-US', { ...o, timeZone: drawn.timeZone }).format(t)
    } catch {
      return new Intl.DateTimeFormat('en-US', o).format(t)
    }
  }
  const time = parts(at, { hour: 'numeric', minute: '2-digit' })
  const sameYear = parts(at, { year: 'numeric' }) === parts(drawn.now, { year: 'numeric' })
  return `on ${parts(at, sameYear ? { month: 'short', day: 'numeric' } : { year: 'numeric', month: 'short', day: 'numeric' })} at ${time}`
}

const AMBER = 'warning'

type Refused = { refusal: string }
type Made = { card: StepsCard }

const str = (v: unknown): string | undefined => (typeof v === 'string' && v.trim() ? v.trim() : undefined)
// One line each, its spacing collapsed: a value or a title is cut at the band's edge, and a click path
// or a location wraps there (#734), as one line of text either way.
const oneLine = (s: string) => s.replace(/\s+/g, ' ').trim()

// The labels the card draws before a step's place and its clicks (#872), bold and whole, so the
// author never writes them. A bare location line read to Dan as an unexplained fragment.
const WHERE = 'Where: '
const WHAT = 'What to do: '
// #1239: what a step needs from an earlier one, said on the step now that every step is open at once.
const NEEDS = 'Needs: '
// A label an author wrote anyway, taken off the front so the card never draws it twice: the card's
// own and the names an author reaches for instead, however cased or spaced.
const AUTHOR_LABEL = /^(?:where|location|what to do|then|clicks|needs)\s*:\s*/i
const unlabelled = (s: string | undefined) => (s === undefined ? undefined : str(s.replace(AUTHOR_LABEL, '')))
// A list number an author put before an action, taken off since the card numbers the list itself.
// Only one a space follows, so a number that is the action's own text ("1.5x zoom") stays whole.
const AUTHOR_NUMBER = /^\d+[.)]\s+/

/** The card a handover describes, or why it is refused, naming the step. */
export const cardFrom = (input: unknown): Made | Refused => {
  const o = (input && typeof input === 'object' ? input : {}) as { heading?: unknown; steps?: unknown }
  const heading = str(o.heading)
  if (!heading) return { refusal: 'The card needs a heading: what the steps are for, in a few words.' }
  if (!Array.isArray(o.steps) || o.steps.length === 0) return { refusal: 'There are no steps to pin.' }
  const steps: StepsStep[] = []
  for (const [i, raw] of o.steps.entries()) {
    const s = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>
    const n = i + 1
    const title = str(s.title)
    if (!title) return { refusal: `Step ${n} has no title.` }
    const name = `Step ${n} (${oneLine(title)})`
    const url = str(s.url)
    const location = unlabelled(str(s.location))
    if (!url && !location)
      return {
        refusal: `${name} has no link or exact location, so Dan would have to hunt for it. Give its url (https://...), or where there is no page, a place Dan can find: the app and the window, then the screen or section.`,
      }
    // The whole link, not only its start: a space or a control character anywhere is no address,
    // and a control character would reach the terminal's hyperlink as it is (#708).
    if (url && !/^https?:\/\/[^\s/\u0000-\u001f\u007f-\u009f]+[^\s\u0000-\u001f\u007f-\u009f]*$/.test(url))
      return { refusal: `${name}: its link ${JSON.stringify(url)} is not a web address; give the whole https:// link.` }
    const checked = s.checked
    if (typeof checked !== 'string' || !(CHECKED as readonly string[]).includes(checked))
      return {
        refusal: `${name} does not say whether you checked it against the current state first. Check it, then set checked to already-done, not-done or cannot-check.`,
      }
    const step: StepsStep = { title: oneLine(title) }
    if (url) step.url = url
    if (location) step.location = oneLine(location)
    // The clicks as one string, or as a list of actions the card numbers one per line (#872). A list
    // of one is that one action as a string, drawn as a string always was.
    if (Array.isArray(s.clicks)) {
      if (!s.clicks.every(a => typeof a === 'string'))
        return { refusal: `${name}: its clicks must be a list of actions, each one a string.` }
      const actions = (s.clicks as string[])
        .map((a, k) => (k === 0 ? unlabelled(str(a)) : str(a)))
        .map(a => (a === undefined ? undefined : str(a.replace(AUTHOR_NUMBER, ''))))
        .filter((a): a is string => a !== undefined)
        .map(oneLine)
      if (actions.length === 1) step.clicks = actions[0]
      else if (actions.length > 1) step.clicks = actions
    } else {
      const clicks = unlabelled(str(s.clicks))
      if (clicks) step.clicks = oneLine(clicks)
    }
    // The value is kept exactly as given, since Copy must paste what Claude handed over.
    if (typeof s.value === 'string' && s.value.trim()) step.value = s.value
    const needs = unlabelled(str(s.needs))
    if (needs) step.needs = oneLine(needs)
    if (checked === 'already-done') step.finished = 'already'
    steps.push(step)
  }
  return { card: { heading: oneLine(heading), steps } }
}

/**
 * `into` with the unfinished steps of `from` after its own, each titled with `from`'s heading. For a
 * card kept under a worktree's own folder before #708 beside one kept under the repository root:
 * both are held for Claude to re-check, so nothing is lost and nothing shows unchecked. A step
 * already there (its title and link) is not added again, whether it is there under its own title,
 * a step held under both keys (#734), or under the heading an earlier fold gave it, so folding
 * twice changes nothing.
 */
export const fold = (into: StepsCard, from: StepsCard): StepsCard => {
  const keyOf = (title: string, s: StepsStep) => `${title}\n${s.url ?? s.location}`
  const has = new Set(into.steps.map(s => keyOf(s.title, s)))
  const extra = (Array.isArray(from.steps) ? from.steps : [])
    .filter(s => s && typeof s.title === 'string' && !s.finished)
    .filter(s => !has.has(keyOf(s.title, s)) && !has.has(keyOf(`${from.heading}: ${s.title}`, s)))
    .map(s => ({ ...s, title: `${from.heading}: ${s.title}` }))
  return extra.length ? { ...into, steps: [...into.steps, ...extra] } : into
}

/**
 * How long a sent step waits, with no main turn running, for the turn its "step N done" starts
 * before Done comes back (#734). Between one turn's end and the next turn's start the settings
 * hooks run: the Stop hooks (15 seconds at most each) and the UserPromptSubmit hooks (10 at most),
 * each event's in parallel, so about 25 seconds at worst. Two minutes is well past that, and short
 * enough that a dropped prompt does not leave Done gone for long.
 */
export const DROPPED_AFTER_MS = 2 * 60_000

export const nextStep = (card: StepsCard): number | undefined => {
  const i = card.steps.findIndex(s => !s.finished)
  return i < 0 ? undefined : i
}

export const QUESTION_HEADING = 'A question for you'

export const isQuestionRow = (s: StepsStep): boolean => s.isQuestion === true

export const wholeTitle = (s: StepsStep): string => s.wholeQuestion ?? s.title

export const openStep = (card: StepsCard): number | undefined => {
  const i = card.steps.findIndex(s => !s.finished && !isQuestionRow(s))
  return i < 0 ? undefined : i
}

export const stepsOnly = (card: StepsCard): StepsCard => ({ ...card, steps: card.steps.filter(s => !isQuestionRow(s)) })

export const settled = (card: StepsCard): StepsCard | null => {
  if (openStep(card) !== undefined) return card
  const steps = card.steps.filter(s => isQuestionRow(s) && !s.finished)
  return steps.length ? { heading: QUESTION_HEADING, steps } : null
}

export const isAskedByStep = (card: StepsCard | null, question: string): boolean => card !== null && card.steps.some(s => !isQuestionRow(s) && asksTheSame(s, question))

export const putBack = (prior: StepsCard | null, now: StepsCard | null): StepsCard | null => {
  if (!prior) return null
  const asked = new Set(now?.steps.filter(isQuestionRow).map(wholeTitle))
  const steps = prior.steps.filter(s => !isQuestionRow(s) || asked.has(wholeTitle(s)) || isAskedByStep(now, wholeTitle(s)))
  return nextStep({ ...prior, steps }) === undefined ? null : { ...prior, steps }
}

export const withStep = (card: StepsCard, added: StepsStep, heading: string): StepsCard => {
  if (isQuestionRow(added)) return { ...card, steps: [...card.steps, added] }
  const at = card.steps.findIndex(isQuestionRow)
  const steps = at < 0 ? [...card.steps, added] : [...card.steps.slice(0, at), added, ...card.steps.slice(at)]
  return { ...card, heading: openStep(card) === undefined ? heading : card.heading, steps }
}

/**
 * What the store keeps of `card` for the next session in this project, or null when nothing is
 * kept: no step for this session alone (#3770), neither mark of a held card, since the next
 * session has checked nothing (#3817), and nothing of a press still on its way to Claude, since the
 * turn that would answer it does not reach the next session. Null once no kept step is left to do.
 */
export const keptOf = (card: StepsCard | null | undefined): StepsCard | null => {
  if (!card) return null
  const { isCarried: _carried, isPinnedAway: _away, ...rest } = card
  const steps = rest.steps.filter(s => !s.isSessionOnly).map(({ isSent: _sent, heldAt: _held, toldAt: _told, passedOn: _quote, ...s }) => s)
  return steps.some(s => !s.finished) ? { ...rest, steps } : null
}

/**
 * Whether the store would keep the same of `a` as of `b`. The store's entry is shared by every
 * session started in the folder, so a change that keeps the same must write nothing (#3817). Two
 * cards that differ only in the order of a step's fields read as different, which costs one write.
 */
export const keepsSame = (a: StepsCard | null | undefined, b: StepsCard | null | undefined): boolean => JSON.stringify(keptOf(a)) === JSON.stringify(keptOf(b))

/**
 * The card with step `i` (0 based) marked as sent, or no longer sent. Sent marks it pressed too,
 * which only `forgetPress` takes back, for a Done that never reached Claude (#886).
 */
export const sent = (card: StepsCard, i: number, isSent: boolean, forgetPress = false): StepsCard => ({
  ...card,
  steps: card.steps.map((s, k) => {
    if (k !== i) return s
    // Held for no turn, either way: a press holds it afresh when a turn runs, and a step answered
    // "not done" keeps none from the press before (#2437).
    const { heldAt: _held, toldAt: _told, ...open } = s
    if (isSent) return { ...open, isSent, isPressed: true }
    if (!forgetPress) return { ...open, isSent }
    const { isPressed: _pressed, ...rest } = open
    return { ...rest, isSent }
  }),
})

/** The steps (0 based) sent while a main turn ran and still unrecorded: held for that turn (#2437). */
export const heldSteps = (card: StepsCard | null): number[] =>
  (card?.steps ?? []).flatMap((s, k) => (s.isSent && !s.finished && s.heldAt !== undefined ? [k] : []))

/** The held steps whose note has not yet ridden on a tool result. */
export const untoldSteps = (card: StepsCard | null): number[] => heldSteps(card).filter(k => card?.steps[k]?.toldAt === undefined)

/** The card with each of `steps` (0 based) marked as held for the running turn, or told it, at `at`. */
export const held = (card: StepsCard, steps: number[], field: 'heldAt' | 'toldAt', at: number): StepsCard => ({
  ...card,
  steps: card.steps.map((s, k) => (steps.includes(k) ? { ...s, [field]: at } : s)),
})

/** The card with each of `steps` (0 based) no longer held, so its Done goes as a prompt (#2437). */
export const unheld = (card: StepsCard, steps: number[]): StepsCard => ({
  ...card,
  steps: card.steps.map((s, k) => {
    if (!steps.includes(k)) return s
    const { heldAt: _held, toldAt: _told, ...rest } = s
    return rest
  }),
})

/**
 * What a running turn is told, on its next tool result, of a Done Dan pressed on step `i` (0 based):
 * check it right away, as a "step N done" asks, since he waits at the card for the next step.
 */
export const heldNote = (card: StepsCard, i: number): string =>
  `Dan pressed Done on step ${i + 1} of the manual steps card ("${card.steps[i]?.title ?? ''}") while you were working. Check that it took where you can and call steps_done for step ${i + 1} now, then carry on with what you were doing. A "${donePrompt(i)}" message follows when this turn ends only if the step is still not recorded.`

/**
 * The card after Claude's verdict on step `n` (1 based), finished at `at` (epoch milliseconds), or
 * why it cannot be applied. Only the open step takes checked, per-you or not-done (#886): "step 2
 * done" with step 1 open was recorded as both, and the card claimed an install Dan never did, so a
 * verdict on any other step is refused and Claude is told to ask which he means. Steps are recorded
 * in order (#1239): a later step whose Done Dan pressed, with an earlier one unfinished, is refused
 * too, telling Claude to ask whether every earlier step is done and on a yes to record each in
 * order, the open step first. withdrawn takes any unfinished step off, since it claims nothing was
 * done.
 */
export const finish = (card: StepsCard, n: number, verdict: StepsVerdict, at?: number): Made | Refused => {
  if (!(VERDICTS as readonly string[]).includes(verdict)) return { refusal: `"${String(verdict)}" is not one of ${VERDICTS.join(', ')}.` }
  const step = Number.isInteger(n) ? card.steps[n - 1] : undefined
  if (!step) return { refusal: `There is no step ${n}; the card has ${card.steps.length}.` }
  if (isQuestionRow(step))
    return { refusal: `Step ${n} is a question to Dan, not a step, so nothing is recorded on it. It leaves the card when Dan answers it, in a message or in a picker that asks it.` }
  if (step.finished) return { refusal: `Step ${n} is already finished (${finishOf(step).text}).` }
  const open = openStep(card)
  if (verdict !== 'withdrawn' && open !== undefined && open !== n - 1) {
    const o = card.steps[open]
    // #1239: Done can be pressed on any step, but steps are recorded in order (Dan, 2026-10-15). A
    // press on a later step is his, so the question is whether the earlier ones are done too.
    if (step.isSent || step.isPressed)
      return {
        refusal: `Dan pressed Done on step ${n} (${step.title}) while step ${open + 1} (${o?.title ?? ''}) is not finished. Record nothing yet: ask Dan whether every step before step ${n} is done. If he says yes, record them in order, step ${open + 1} first, then each after it up to step ${n}. If he says no, record nothing; step ${n} waits until every step before it is done.`,
      }
    return {
      refusal: `Step ${n} (${step.title}) is not the open step; step ${open + 1} (${o?.title ?? ''}) is. Do not guess which step Dan means, and do not record the steps before it to reach it. Ask Dan which step he means, then record only the open step; a step further on can be recorded once every step before it is finished.`,
    }
  }
  const next: StepsStep =
    // not-done answers the press, so it is forgotten: a later verdict on Dan's words never says he
    // pressed Done, and a new press marks it again.
    verdict === 'not-done'
      ? (({ isPressed: _pressed, ...rest }) => ({ ...rest, isSent: false }))(step)
      : { ...step, isSent: false, finished: verdict, ...(at === undefined ? {} : { finishedAt: at }) }
  return { card: { ...card, steps: card.steps.map((s, k) => (k === n - 1 ? next : s)) } }
}

/**
 * `card`, just pinned, with each step found already done keeping how and when it finished on `prior`,
 * the card it replaces (#886): pinned again, a step finished a minute ago, or days ago in an earlier
 * session, would otherwise read as "already done" with no time. Matched by title and link or location.
 * A step from a held card (carried from an earlier session) is marked as finished in one.
 */
export const keepFinished = (card: StepsCard, prior: StepsCard | null | undefined): StepsCard => {
  if (!prior || !Array.isArray(prior.steps)) return card
  const keyOf = (s: StepsStep) => `${s.title}\n${s.url ?? s.location}`
  const was = new Map(prior.steps.filter(s => s && s.finished && s.finished !== 'withdrawn').map(s => [keyOf(s), s]))
  const steps = card.steps.map(s => {
    const p = s.finished === 'already' ? was.get(keyOf(s)) : undefined
    if (!p?.finished) return s
    const kept: StepsStep = { ...s, finished: p.finished }
    if (p.finishedAt !== undefined) kept.finishedAt = p.finishedAt
    if (p.isPressed) kept.isPressed = true
    if (p.isEarlier || prior.isCarried) kept.isEarlier = true
    return kept
  })
  return { ...card, steps }
}

/**
 * What a carried step's `pinnedBy` holds when the store kept it before a step recorded its session
 * (#3770): the session carrying it in knows only that it did not pin it. Never a session's id.
 */
export const EARLIER_SESSION = 'an earlier session'

/**
 * `card`, just pinned through the steps tool by `session`, with each step saying which session
 * pinned it (#3770): the session `prior` records for the same step still unfinished there (its
 * title and link or location), so a step carried from an earlier session and pinned again after
 * Claude's check stays that session's; else this one. With no session id to give, a step not on
 * `prior` records none, and a reader counts it as not known.
 */
export const pinnedBy = (card: StepsCard, prior: StepsCard | null | undefined, session: string | undefined): StepsCard => {
  const keyOf = (s: StepsStep) => `${s.title}\n${s.url ?? s.location}`
  const was = new Map((prior && Array.isArray(prior.steps) ? prior.steps : []).filter(s => s && !s.finished && typeof s.pinnedBy === 'string' && s.pinnedBy).map(s => [keyOf(s), s.pinnedBy as string]))
  const steps = card.steps.map(s => {
    const by = was.get(keyOf(s)) ?? session
    return by ? { ...s, pinnedBy: by } : s
  })
  return { ...card, steps }
}

/**
 * A card read from the store at a session's own start (#3770): a step that records no session was
 * kept before steps recorded one, and is marked as an earlier session's. Only then, never at a
 * reload: a step with no session on a card already in a running session may be that session's own.
 */
export const carriedIn = (card: StepsCard): StepsCard => ({
  ...card,
  steps: card.steps.map(s => (s && typeof s === 'object' && !(typeof s.pinnedBy === 'string' && s.pinnedBy) ? { ...s, pinnedBy: EARLIER_SESSION } : s)),
})

export const emptiedBy = (card: StepsCard, session: string | undefined, at: number): StepsEmptied => {
  const isDoneHere = (s: StepsStep) => (s.finished === 'checked' || s.finished === 'per-you') && !s.isEarlier && !s.isAdded
  const isOwn = (s: StepsStep) => !s.pinnedBy || (s.pinnedBy !== EARLIER_SESSION && (session === undefined || s.pinnedBy === session))
  return { at, done: card.steps.filter(s => isDoneHere(s) && isOwn(s)).length }
}

export const keepAdded = (card: StepsCard, prior: StepsCard | null | undefined): StepsCard => {
  if (!prior || !Array.isArray(prior.steps)) return card
  const titles = new Set(card.steps.map(wholeTitle))
  const kept = prior.steps.filter(s => s && s.isAdded && !s.finished && !titles.has(wholeTitle(s)) && !(isQuestionRow(s) && isAskedByStep(card, wholeTitle(s)))).map(({ isSent: _sent, ...s }) => s)
  return kept.length ? { ...card, steps: [...card.steps, ...kept.filter(s => !isQuestionRow(s)), ...kept.filter(isQuestionRow)] } : card
}

// A finished step's line (#886): its title, then how and when it finished. Grey, struck through, only
// for a step finished before this card: found already done (when, unknown), or in an earlier session
// (the card itself held from one, or a step pinned again from it). One finished in this session is
// struck through in the terminal's own colour. A withdrawn step is never struck through (#872).
const finishedLine = (s: StepsStep, label: string, isCarried: boolean, drawn: DrawnAt): CardPart[] => {
  const f = finishOf(s)
  const when = s.finishedAt === undefined ? '' : ` ${finishedWhen(s.finishedAt, drawn)}`
  const isOld = s.finished === 'already' || s.isEarlier === true || isCarried
  // Taken off, it reads as removed rather than done in either session: dimmed, never struck (#872).
  if (f.isUndone) {
    if (!isOld && !when) return [{ text: label, dim: true }, { text: `  ${f.text}`, dim: true }]
    return [{ text: label, dim: true }, { text: `  ${f.earlier}${isOld ? ' in an earlier session' : ''}${when}${f.after ?? ''}`, dim: true }]
  }
  const title: CardPart = { text: label, ...(isOld ? { dim: true } : {}), strikethrough: true }
  if (s.finished === 'already' && !s.isEarlier && !isCarried) return [title, { text: `  ${f.text}`, dim: true }]
  if (isOld) return [title, { text: `  ${f.earlier} in an earlier session${when}`, dim: true }]
  return [title, { text: `  ${f.text}${when}`, ...(f.color ? { color: f.color } : {}) }]
}

/** A run of text in a card line, in mod-kit's band row shape (plain data); `href` makes it a link. */
export type CardText = { text: string; href?: string; color?: string; bold?: boolean; dim?: boolean; strikethrough?: boolean; indent?: number; wrap?: true; whole?: true }
/**
 * One part of a card line. A button always says what mod-kit draws in its place where a click may
 * not reach it (#939): Apple Terminal, whose tab reports clicks only while View > Allow Mouse
 * Reporting is ticked, and a terminal's main screen. Required here, so no button can ship without it.
 */
export type CardPart = CardText | { button: CardButton; label: string; instead: CardText[] }
/**
 * One line of the card: its parts, or mod-kit's divider in their place (#1263), which mod-kit draws
 * as a thin grey line across the card, sized to the width it is drawn at.
 */
export type CardLine = CardPart[] | { divider: true }

/** What a card button does. */
export const BUTTONS = ['done', 'copy', 'copy-link', 'open-link'] as const
export type CardAction = (typeof BUTTONS)[number]
/**
 * A button's id: what it does and its step's number (#1239), since every unfinished step is open
 * with its own buttons and mod-kit keys each by `<mod>:<id>`, which must not repeat on one card.
 */
export type CardButton = `${CardAction}-${number}`
export const buttonId = (action: CardAction, i: number): CardButton => `${action}-${i + 1}`

/**
 * The action and step (0 based) a pressed element names: `manual-steps:done-3` is step 3's Done. A
 * bare id (`manual-steps:done`), drawn before #1239 and still on a screen not yet redrawn, names the
 * open step, which `open` gives. Undefined for an element that is not one of the card's buttons.
 */
export const pressed = (element: string, open: number | undefined): { action: CardAction; step: number | undefined } | undefined => {
  const m = /^manual-steps:(done|copy|copy-link|open-link)(?:-([1-9]\d*))?$/.exec(element)
  if (!m) return undefined
  return { action: m[1] as CardAction, step: m[2] === undefined ? open : Number(m[2]) - 1 }
}

/** The prompt Done sends for step `i` (0 based), and the words the card says to type where it cannot be clicked. */
export const donePrompt = (i: number): string => `step ${i + 1} done`

const OPENS_A_REPORT = /^steps?\s/i
const BETWEEN_REPORTS = /\s*[\n,;.]\s*(?:and\s+)?(?=steps?\s)|\s+and\s+(?=steps?\s)/i
const REPORT = /^steps?\s+(\d+(?:(?:\s*,\s*and\s+|\s*,\s*|\s+and\s+)\d+)*)\s+(?:is\s+|are\s+)?done[.!]*$/i

export const stepsReported = (text: string): number[] => {
  const said = text.trim()
  if (!OPENS_A_REPORT.test(said)) return []
  const reports = said.split(BETWEEN_REPORTS).map(part => REPORT.exec(part)?.[1])
  return reports.every(named => named !== undefined) ? reports.flatMap(named => (named?.match(/\d+/g) ?? []).map(Number)) : []
}

// What Done says where it cannot be clicked: the very prompt a press sends, so Claude reads a typed
// one and a pressed one alike (#939).
const typeDone = (i: number): CardText[] => [{ text: 'type: ', dim: true }, { text: donePrompt(i) }]

// A sent step's words (#2437): pressed while a turn ran, it says whether Claude has read it yet, so
// a Done waiting for the turn's next step never reads as ignored.
const sentWords = (s: StepsCard['steps'][number]): string => {
  if (s.heldAt === undefined) return 'sent'
  return s.toldAt === undefined ? 'sent, Claude reads it at its next step' : 'sent, Claude has it'
}

/**
 * The card's lines: the amber heading, "waiting on you" after it while any step is Dan's to do,
 * then each step on its own line. Every unfinished step is open (#1239), bold in the terminal's own
 * text colour, with its own Done (or "sent" once pressed) and, indented under it, what it needs from
 * an earlier step after a bold "Needs:", its link or location after a bold "Where:", its clicks
 * after a bold "What to do:" (several actions numbered one per line under it), and any value with
 * Copy (#872). Each button is keyed by its step's number. A finished one is dimmed and struck
 * through, then how it finished. The link is a link part, which mod-kit draws as Claude
 * Code's Link, so it opens and copies whole where the terminal draws hyperlinks, with Open (to the
 * default browser, #1215) and Copy link beside its label. Where a click may not land (Apple
 * Terminal, the main screen) mod-kit draws each button's instead text: Done the words to type,
 * Open, Copy link and Copy nothing, the link and the value wrapping whole beside them to be
 * selected (#939). A divider stands between each step and the next (#1263), so where one step's
 * lines end and the next step's title starts reads at a glance now every step is open at once; none
 * under the heading, none after the last step.
 */
export const cardLines = (card: StepsCard, drawn: DrawnAt = { now: Date.now() }): CardLine[] => {
  // While any unfinished step is Dan's to do, the heading says it waits on him (#863), on the card's
  // own line rather than a row of its own beside the card, so the band and the pane state it once.
  // Every one sent, it waits on Claude, and each step line says so.
  // A step with no Done (#3770) is not one he is asked to report back on, so it says nothing of waiting.
  const isDans = card.steps.some(s => !s.finished && !s.isSent && !s.isNoDone)
  const lines: CardLine[] = [[{ text: card.heading, color: AMBER }, ...(isDans ? [{ text: '  waiting on you', dim: true }] : [])]]
  card.steps.forEach((s, i) => {
    // #1263: between this step and the one before it, finished or not.
    if (i > 0) lines.push({ divider: true })
    const label = `${i + 1}. ${s.title}`
    if (s.finished) {
      lines.push(finishedLine(s, label, card.isCarried === true, drawn))
      return
    }
    // #1239: every unfinished step is open, so Dan can work ahead while Claude has yet to read a Done.
    // #3770: a step with no Done is drawn with its title alone.
    lines.push([{ text: label, bold: true }, ...(s.isNoDone ? [] : s.isSent ? [{ text: `  ${sentWords(s)}`, dim: true }] : [{ text: '  ' }, { button: buttonId('done', i), label: 'Done', instead: typeDone(i) }])])
    // Under the title, where its text starts.
    const indent = String(i + 1).length + 2
    // Each led by its label, bold and drawn whole, so a long link cut at the edge or a long location
    // wrapping beside it never takes the label with it (#872).
    const lead = (text: string): CardPart => ({ text, bold: true, whole: true, indent })
    // What it needs from an earlier step first, so Dan sees it before he starts (#1239).
    if (s.needs) lines.push([lead(NEEDS), { text: s.needs, wrap: true }])
    // The link on a line of its own under the label, nothing beside it, wrapping whole under its own
    // first character, so a terminal can select every character of it where Copy link cannot be
    // pressed (#939: a Google Sheets link was cut at the edge). Open and Copy link sit beside the
    // label, Open first since opening is what the link is for (#1215); where a click cannot reach
    // them both draw nothing, and the link under them is there to select.
    if (s.url) lines.push([lead(WHERE), { button: buttonId('open-link', i), label: 'Open', instead: [] }, { text: '  ' }, { button: buttonId('copy-link', i), label: 'Copy link', instead: [] }], [{ text: s.url, href: s.url, wrap: true, indent }])
    // A long location or click path wraps under its step rather than being cut at the edge (#734):
    // mod-kit's left rule reaches down every row it takes. It wraps beside its label, so the rows it
    // continues on sit under its own first word.
    else if (s.location) lines.push([lead(WHERE), { text: s.location, wrap: true }])
    if (typeof s.clicks === 'string') lines.push([lead(WHAT), { text: s.clicks, wrap: true }])
    else if (Array.isArray(s.clicks) && s.clicks.length) {
      // Several actions: the label on its own line, then each action numbered under it, its number
      // drawn whole and the action wrapping beside it (#872).
      lines.push([lead(WHAT)])
      const width = String(s.clicks.length).length
      s.clicks.forEach((a, k) => lines.push([{ text: `${String(k + 1).padStart(width)}. `, whole: true, indent: indent + 2 }, { text: a, wrap: true }]))
    }
    if (s.value) lines.push([{ text: oneLine(s.value), indent, wrap: true }, { text: '  ' }, { button: buttonId('copy', i), label: 'Copy', instead: [] }])
  })
  return lines
}

/** The widest a docked pane asks to be: past it, the transcript beside it gets too narrow. */
export const MAX_PANE_COLUMNS = 80
// The left rule and the gap after it.
const RULE = 2

/**
 * How wide the side pane asks to be while docked: its widest line, so a click path or an exact
 * location is not cut at the dock's edge (#708), up to MAX_PANE_COLUMNS. A link is not measured,
 * since it opens and copies whole however much of it shows; a button is its label in brackets, or
 * its instead text where that is wider (#939). A divider is not measured either, since it fills
 * whatever width the pane is drawn at (#1263).
 */
export const paneColumns = (card: StepsCard, drawn: DrawnAt = { now: Date.now() }): number => {
  const width = (l: CardLine) =>
    !Array.isArray(l) ? 0 : l.reduce((sum, p) => sum + ('button' in p ? Math.max(p.label.length + 2, p.instead.reduce((w, r) => w + r.text.length, 0)) : p.href ? 0 : (p.indent ?? 0) + p.text.length), 0)
  return Math.min(MAX_PANE_COLUMNS, RULE + Math.max(...cardLines(card, drawn).map(width)))
}

const askingNote = (step: StepsStep, n: number): string[] => {
  if (!onlyAsks(step)) return []
  const { title, url, location, clicks, value } = step
  return [
    step.isAskPassed
      ? `  step ${n} only asks Dan, and it passed when it was pinned: pinned again with exactly these fields, and "checked" beside them, no reason is asked for. ${JSON.stringify({ title, url, location, clicks, value })}`
      : `  step ${n} only asks Dan, and nothing kept says it passed: pin it again only with a true reason as its "needs", and its "quote" where that kind takes one. Otherwise do what you recommend, list it under "Decided for you", and leave it off the card, or where that leaves no step to pin, pin it alone with "checked" already-done, which needs no reason and clears it.`,
  ]
}

export const carriedNote = (card: StepsCard): string | null => {
  const left = card.steps.map((s, i) => ({ s, n: i + 1 })).filter(x => !x.s.finished && !isQuestionRow(x.s))
  if (left.length === 0) return null
  return [
    `Manual steps carried over from an earlier session in this project, not yet shown to Dan: "${card.heading}".`,
    ...left.flatMap(({ s, n }) => [`- step ${n}: ${s.title} (${s.url ?? s.location})`, ...askingNote(s, n)]),
    'Before they are shown, check each against the current state, then pin them again with the manual-steps steps tool, checked set for each: already-done for one you find done. Do that even when every one is done, since that is what clears the kept steps; otherwise they come back at every session start here.',
  ].join('\n')
}
