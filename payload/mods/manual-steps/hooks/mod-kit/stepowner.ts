// Which live session's steps card holds a step (#4593), the one reader every surface that asks a
// session for a card, or pins one, goes through. A step belongs to the session whose card holds
// it, and only that session is asked to pin it or shows it.
//
// The record itself is manual steps': each session keeps the steps its card holds in that mod's
// store under its own id, and the manual steps noun's `owners` answers with those of every other
// session the session registry reads as open. This file is the pure part every reader shares: when
// two steps are the same step, when a reply hands a step to another session, and whether a step on
// a card was pinned here. Kept as a copy at hooks/mod-kit/stepowner.ts in each mod that reads it,
// byte for byte, which tools/check-mod-shared-parts.sh holds to this one.

/** A step as a card holds it, as far as telling two steps apart needs. */
export type OwnedStep = { title: string; url?: string; location?: string; value?: string }

/** One live session other than the asking one, and the unfinished steps its card holds. */
export type Holder = { session: string; project: string; steps: OwnedStep[] }

const words = (s: string): string =>
  s
    .replace(/[‘’]/g, "'")
    .replace(/[“”]/g, '"')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim()

// A link as written and as pasted again differ in the case of its host and a closing slash, never
// in what page it opens.
const link = (url: string): string => words(url).replace(/\/+(?=$|[?#])/, '')

const placeOf = (s: OwnedStep): string => (typeof s.url === 'string' && s.url ? link(s.url) : words(s.location ?? ''))

/**
 * Whether `a` and `b` are the same step: the same title at the same place (its link, else its
 * location), which is how a card already knows a step it keeps (manual steps' card.ts), or the same
 * link with the same value to paste, which no two different steps share. One link alone is not
 * enough: a settings page holds many settings, and two sessions may each send Dan to one of them.
 */
export const sameStep = (a: OwnedStep, b: OwnedStep): boolean => {
  if (words(a.title) === words(b.title) && placeOf(a) === placeOf(b)) return true
  if (!a.url || !b.url || link(a.url) !== link(b.url)) return false
  return typeof a.value === 'string' && typeof b.value === 'string' && a.value.trim() !== '' && a.value.trim() === b.value.trim()
}

/** The live session whose card holds `step`, or undefined when none of `holders` does. */
export const holderOf = (holders: readonly Holder[], step: OwnedStep): Holder | undefined => holders.find(h => h.steps.some(s => sameStep(s, step)))

// Who a reply can name as another session: never "this session", which is the one asking.
const SESSION = String.raw`(?:(?:another|the other|other|a different|a second|that|the orchestrating|the orchestrator|the main|the parent)\s+(?:claude\s+)?session|session\s+[0-9a-f]{8})`
const POSSESSIVE = String.raw`(?:'s)?`
// The ways a reply hands a step over: a card of that session's, a step held, owned or pinned by it,
// or it holding the step.
const HANDED = new RegExp(
  [
    String.raw`${SESSION}${POSSESSIVE}\s+(?:steps\s+)?card`,
    String.raw`(?:owned|held|pinned|handled|tracked|kept|covered)\s+(?:by|in|on)\s+${SESSION}`,
    String.raw`${SESSION}\s+(?:owns|holds|has\s+(?:it|that|this|the step)\s+pinned|has\s+pinned|pinned|is\s+handling|will\s+(?:verify|check|handle|pin))`,
  ].join('|'),
  'gi',
)
// A hand over said in the negative hands nothing: before the session is named ("it is not on
// another session's card"), or after it in the same clause ("the other session's card does not
// hold it").
const NEGATED = /\b(?:no|not|never|nor|isn't|aren't|wasn't|without)\s+(?:\w+\s+){0,2}$/i
const DENIED = /^[^.;!?\n]{0,40}?\b(?:does not|doesn't|did not|didn't|do not|don't|has not|hasn't|is not|isn't|holds no|has no|lacks)\b/i

/** Whether `text` hands a step to another session: names that session's card, or that session as its owner. */
export const handedElsewhere = (text: string): boolean => {
  const plain = words(text)
  for (const m of plain.matchAll(HANDED)) {
    const at = m.index ?? 0
    if (NEGATED.test(plain.slice(Math.max(0, at - 24), at))) continue
    if (DENIED.test(plain.slice(at + m[0].length))) continue
    return true
  }
  return false
}

// Every link written in `text`, whole: a link that only begins another (a settings page and one of
// its sections) is not written there. Closing punctuation is the sentence's, not the link's.
const linksIn = (plain: string): string[] => (plain.match(/https?:\/\/[^\s<>()"'`]+/g) ?? []).map(u => link(u.replace(/[.,;:!?]+$/, '')))

/**
 * The first step of `holders` that `text` names, with its session, by the rule sameStep keeps: its
 * whole title together with its place (its whole link, else its location), or its whole link
 * together with its value to paste. A title, or a link, alone is not that step.
 */
export const namedElsewhere = (holders: readonly Holder[], text: string): { holder: Holder; step: OwnedStep } | undefined => {
  const plain = words(text)
  const links = linksIn(plain)
  for (const holder of holders)
    for (const step of holder.steps) {
      const atLink = !!step.url && links.includes(link(step.url))
      const place = step.url ? atLink : !!step.location && plain.includes(words(step.location))
      if (place && plain.includes(words(step.title))) return { holder, step }
      const value = typeof step.value === 'string' ? words(step.value) : ''
      if (atLink && value && plain.includes(value)) return { holder, step }
    }
  return undefined
}

/** The paragraph of `text` holding `phrase` (the whole text when the phrase is not found). */
export const paragraphOf = (text: string, phrase: string): string => {
  const at = text.indexOf(phrase)
  if (at < 0) return text
  const start = text.lastIndexOf('\n\n', at)
  const end = text.indexOf('\n\n', at + phrase.length)
  return text.slice(start < 0 ? 0 : start, end < 0 ? text.length : end)
}

/**
 * Why a step this reply leaves in prose (at `phrase`) is not this session's to pin, or null when it
 * is: the paragraph holding it hands it to another session, or names a step one of `holders`' cards
 * holds. Only that paragraph is read, so a step of this session's own elsewhere in the reply still
 * draws its ask.
 */
export const standsDown = (holders: readonly Holder[], text: string, phrase: string): string | null => {
  const paragraph = paragraphOf(text, phrase)
  if (handedElsewhere(paragraph)) return 'the reply hands it to another session'
  const hit = namedElsewhere(holders, paragraph)
  return hit ? `session ${hit.holder.session}'s card holds "${hit.step.title}"` : null
}

/**
 * Whether a step on this session's card was pinned here: `own` when it records this session,
 * `other` when it records another (one carried in from a closed session), `unknown` when it records
 * none or this session's id is not known, which a reader must never take for either.
 */
export const pinnedHere = (step: { pinnedBy?: unknown }, session: unknown): 'own' | 'other' | 'unknown' => {
  if (typeof session !== 'string' || !session) return 'unknown'
  if (typeof step.pinnedBy !== 'string' || !step.pinnedBy) return 'unknown'
  return step.pinnedBy === session ? 'own' : 'other'
}
