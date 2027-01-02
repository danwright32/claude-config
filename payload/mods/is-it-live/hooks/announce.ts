import type { IsItLiveAnnounceDone, IsItLiveAnnounceDraft, IsItLiveAnnounceRead, IsItLiveAnnouncement } from '../types/index.d.ts'

const fold = (repo: string) => repo.toLowerCase()

/** An announcement's id: its repository in lowercase (GitHub's names are one name in any case) and its pull request. */
export const idOf = (repo: string, pr: number): string => `${fold(repo)}#${pr}`

export const OWED = 'announce:'
export const OUT = 'announce-out:'
export const DONE = 'announce-done:'
export const DRAFT = 'announce-draft:'
export const READ_KEY = 'announce-read'
export const owedKey = (id: string): string => `${OWED}${id}`
export const outKey = (id: string): string => `${OUT}${id}`
export const doneKey = (id: string): string => `${DONE}${id}`
export const draftKey = (id: string): string => `${DRAFT}${id}`

/** How a pull request is named to Dan and the session: a number always carries its noun. */
export const nameOf = (a: { repo: string; pr: number }): string => `${a.repo} pull request ${a.pr}`

const record = (v: unknown): Record<string, unknown> | null => (v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : null)
const text = (v: unknown): v is string => typeof v === 'string'

/** An entry as kept, or undefined for anything else under its key: a value read from the store is never trusted to be whole. */
export const entryOf = (v: unknown): IsItLiveAnnouncement | undefined => {
  const o = record(v)
  if (!o || !text(o.repo) || !Number.isInteger(o.pr) || !text(o.channel) || !text(o.text) || !text(o.hash) || typeof o.at !== 'number') return undefined
  if (o.why !== undefined && !text(o.why)) return undefined
  return { repo: o.repo, pr: o.pr as number, channel: o.channel, text: o.text, hash: o.hash, at: o.at, ...(text(o.why) ? { why: o.why } : {}), ...(typeof o.mergedAt === 'number' ? { mergedAt: o.mergedAt } : {}) }
}

/** How an announcement was settled, as kept, or undefined for anything else under its key. */
export const doneOf = (v: unknown): IsItLiveAnnounceDone | undefined => {
  const o = record(v)
  if (!o || (o.how !== 'drafted' && o.how !== 'sent' && o.how !== 'not-announcing') || typeof o.at !== 'number') return undefined
  return { how: o.how, at: o.at, ...(text(o.draftId) ? { draftId: o.draftId } : {}) }
}

export const draftOf = (v: unknown): IsItLiveAnnounceDraft | undefined => {
  const o = record(v)
  if (!o || typeof o.at !== 'number') return undefined
  return { at: o.at, ...(text(o.draftId) ? { draftId: o.draftId } : {}) }
}

export type Kept = { entry?: IsItLiveAnnouncement; done?: IsItLiveAnnounceDone; draft?: IsItLiveAnnounceDraft; isMarkedBeforeDraft?: true }

export const keptOf = (entry: unknown, done: unknown, saved: unknown): Kept => {
  const a = entryOf(entry)
  const settled = doneOf(done)
  const draft = draftOf(saved) ?? (settled?.how === 'drafted' ? { at: settled.at, ...(settled.draftId ? { draftId: settled.draftId } : {}) } : undefined)
  const isMarkedBeforeDraft = settled?.how === 'sent' && draft !== undefined && draft.at > settled.at
  const isSettled = settled?.how === 'not-announcing' || (settled?.how === 'sent' && !isMarkedBeforeDraft)
  return { ...(a ? { entry: a } : {}), ...(settled && isSettled ? { done: settled } : {}), ...(draft ? { draft } : {}), ...(isMarkedBeforeDraft ? { isMarkedBeforeDraft } : {}) }
}

export const isHeld = (k: Kept): boolean => k.done !== undefined || (k.entry !== undefined && k.entry.channel !== '')

export const sinceOf = (a: IsItLiveAnnouncement): number => a.mergedAt ?? a.at

export const draftable = (a: IsItLiveAnnouncement): boolean => a.why === undefined && a.channel !== '' && a.text.trim() !== ''

/** What running a command line gave. */
export type Ran = { exitCode: number; stdout: string; stderr: string; isStdoutTruncated?: boolean }

/** How the merge gate's reader is asked what a merged pull request owes: its own command line, in the hooks installed on this Mac, the pull request as JSON on standard input. */
export const readerArgv = (home: string, repo: string): string[] => ['node', `${home}/.claude/hooks/lib/changelog-entry.js`, 'announcement', repo]

/**
 * What a merged pull request owes, as far as it could be told: `none` (it carries no announce label,
 * so nothing is owed and nothing is ever asked about it), `owed` with where and what, `unknown` (it
 * is labelled as one to announce and the reader could not tell the rest, `why`), or `unread`: whether
 * it owes anything could not be told at all, which is never taken for owing nothing.
 */
export type Asked =
  | { kind: 'none' }
  | { kind: 'owed'; channel: string; text: string; hash: string }
  | { kind: 'unknown'; why: string; text: string; hash: string }
  | { kind: 'unread'; why: string }

export const labelsOf = (read: { out: string } | { error: string }): { kind: 'ask'; json: string } | { kind: 'none' } | { kind: 'unread'; why: string } => {
  if ('error' in read) return { kind: 'unread', why: `GitHub could not be asked for its labels: ${read.error}` }
  let o: Record<string, unknown> | null
  try {
    o = record(JSON.parse(read.out))
  } catch {
    o = null
  }
  if (!o || !Array.isArray(o.labels)) return { kind: 'unread', why: "GitHub's answer named no list of labels" }
  return o.labels.length ? { kind: 'ask', json: read.out } : { kind: 'none' }
}

export const mergedAtOf = (read: { out: string } | { error: string }): number | undefined => {
  if ('error' in read) return undefined
  try {
    const at = record(JSON.parse(read.out))?.mergedAt
    const ms = text(at) ? Date.parse(at) : NaN
    return Number.isNaN(ms) ? undefined : ms
  } catch {
    return undefined
  }
}

const SHAPE = 'its answer was not one this reader knows'
/** The reader's answer, from what running it printed. Anything but a whole answer is unread, never "owes nothing". */
export const askedOf = (r: Ran): Asked => {
  const failed = (why: string): Asked => ({ kind: 'unread', why: `the merge gate's reader failed: ${why}` })
  if (r.exitCode !== 0) return failed(r.stderr.trim().split('\n').pop() || `it exited ${r.exitCode}`)
  if (r.isStdoutTruncated) return failed('its answer was cut short')
  let o: Record<string, unknown> | null
  try {
    o = record(JSON.parse(r.stdout))
  } catch {
    return failed('its answer was not JSON')
  }
  return owedAnswerOf(o) ?? failed(SHAPE)
}

const owedAnswerOf = (v: unknown): Asked | undefined => {
  const o = record(v)
  if (!o || !text(o.channel) || !text(o.text) || !text(o.hash) || !text(o.why)) return undefined
  if (o.state === 'none') return { kind: 'none' }
  const words = { text: o.text, hash: o.hash }
  if (o.state === 'unknown') return { kind: 'unknown', why: o.why.trim() || 'the reader gave no reason', ...words }
  if (o.state !== 'owed' || !o.channel || !o.text.trim() || !o.hash) return undefined
  return { kind: 'owed', channel: o.channel, ...words }
}

export const entryFrom = (repo: string, pr: number, a: Extract<Asked, { kind: 'owed' | 'unknown' }>, at: number, mergedAt?: number): IsItLiveAnnouncement => ({
  repo,
  pr,
  channel: a.kind === 'owed' ? a.channel : '',
  text: a.text,
  hash: a.hash,
  at,
  ...(a.kind === 'unknown' ? { why: a.why } : {}),
  ...(mergedAt === undefined ? {} : { mergedAt }),
})

/** The marker line either side of the wording in the card's answer, so its first and last lines are not in doubt. */
export const MARK = '-----'

/** `never` and `unasked` are threads.ts's own sentences, said with every instruction to save a Slack draft. */
export type Said = { never: string; unasked: string }

// The one instruction to save the draft, said by the card that finds the change out and again by the
// turn end's hold, so the two can never ask for different calls.
const saveOf = (a: IsItLiveAnnouncement, said: Said): string =>
  `Save it as a Slack draft for him to send himself, now, without asking Dan first: call slack_send_message_draft with channel_id "${a.channel}", no thread_ts, and message set to exactly the wording between the two ${MARK} lines below, every line and blank line as written. Do not run /no-ai-tells on it and do not change a word: it is the wording recorded at its merge, and a draft that differs from it is not counted. ${said.unasked} ${said.never} The answer to that call says whether Slack kept the draft, and what to tell Dan.\n${MARK}\n${a.text}\n${MARK}`

/** What the card's answer tells the session of an announcement that can be drafted now. */
export const cardDraftOf = (a: IsItLiveAnnouncement, said: Said): string => `${nameOf(a)} owes an announcement for agents. ${saveOf(a, said)}`

export const cardDraftedOf = (a: IsItLiveAnnouncement): string =>
  `${nameOf(a)} owes an announcement for agents, and a Slack draft of it already waits${inChannel(a)} for Dan to send${a.why === undefined ? '' : ` (its wording is to be checked before it is sent: ${a.why})`}. Save no other draft of it. It stays listed until he marks it sent or says it is not being announced.`

/** What the card's answer says while the change is not out yet. */
export const cardWaitsOf = (a: { repo: string; pr: number }): string =>
  `${nameOf(a)} owes an announcement for agents, which is drafted only once its change is live: nothing is drafted now. Once you have confirmed it is live, call this again with deploy "live".`

/** What the card's answer says of an announcement the gate's reader could not tell enough about to draft; `row` is whether its row is pinned in the band. */
export const cardUndraftableOf = (a: IsItLiveAnnouncement, row: boolean): string =>
  `${nameOf(a)} owes an announcement for agents that cannot be drafted from this Mac: ${a.why ?? 'its channel or its wording was not read'}. Nothing is drafted. Tell Dan that, with the reason. ${
    row ? 'It stays listed in the band and in /live until he marks it sent or says it is not being announced.' : 'It stays listed in /live until it is settled.'
  }`

/** What the card's answer says when whether the change owes an announcement could not be told at all. */
export const cardUnreadOf = (a: { repo: string; pr: number }, why: string): string =>
  `Whether ${nameOf(a)} owes an announcement for agents could not be told (${why}). If it was merged as a change to announce, call this card again once that can be read, so its draft is not missed.`

/**
 * How that check is asked: its command line, the wording about to be drafted on standard input.
 * `withinMs` is for a caller cut off sooner than the check's own wait on the record (a press): how
 * long the check may wait, less than the caller's own limit, so the check answers first (L842).
 */
export const claimArgv = (home: string, repo: string, pr: number, withinMs?: number): string[] => [
  'node',
  `${home}/.claude/hooks/lib/announce-compare.js`,
  'claimed',
  '--repo',
  repo,
  '--pr',
  String(pr),
  ...(withinMs === undefined ? [] : ['--within-ms', String(withinMs)]),
]

/**
 * The check's answer: `approved`, `changed` (the pull request claimed other wording at the merge),
 * `unread` (no claim of that pull request's could be read, `why`), or `unchecked`: the check gave
 * no whole answer, which is never taken for approved.
 */
export type Claimed = { state: 'approved' } | { state: 'changed' } | { state: 'unread'; why: string } | { state: 'unchecked'; why: string }
export type Unapproved = Exclude<Claimed, { state: 'approved' }>

/** The check's answer, from what running it printed. */
export const claimedOf = (r: Ran): Claimed => {
  if (r.exitCode !== 0) return { state: 'unchecked', why: r.stderr.trim().split('\n').pop() || `the check exited ${r.exitCode}` }
  if (r.isStdoutTruncated) return { state: 'unchecked', why: 'its answer was cut short' }
  let o: Record<string, unknown> | null
  try {
    o = record(JSON.parse(r.stdout))
  } catch {
    return { state: 'unchecked', why: 'its answer was not JSON' }
  }
  if (o?.state === 'approved') return { state: 'approved' }
  if (o?.state === 'changed' && text(o.why) && o.why.trim()) return { state: 'changed' }
  if (o?.state === 'unread' && text(o.why) && o.why.trim()) return { state: 'unread', why: o.why.trim() }
  return { state: 'unchecked', why: SHAPE }
}

/** Why wording that is not known to be the recorded one is not drafted, as one clause: also kept as the entry's why. */
export const unapprovedOf = (c: Unapproved): string => (c.state === 'changed' ? 'the wording in its pull request is not the wording recorded at its merge' : `the wording recorded at its merge could not be compared with (${c.why})`)

/** What the card's answer says of an announcement whose wording is not known to be the recorded one; `row` is whether its row is pinned. */
export const cardUnapprovedOf = (a: { repo: string; pr: number }, c: Unapproved, row: boolean): string =>
  `${nameOf(a)} owes an announcement for agents, and it is not drafted: ${unapprovedOf(c)}. Nothing is drafted, and it is still owed. Tell Dan that, show him the wording the pull request's description holds now, and draft none of it unless Dan says to. ${
    row ? 'It stays listed in the band and in /live until he marks it sent or says it is not being announced.' : 'It stays listed in /live until it is settled.'
  }`

type Told = { context: string; toast: string }

export const draftChangedOf = (a: IsItLiveAnnouncement, isSettled: boolean): Told => {
  const stands = isSettled ? 'stays marked sent' : 'is still owed'
  const why = unapprovedOf({ state: 'changed' })
  return {
    context: `A Slack draft was just made in channel ${a.channel}, and it is not counted as the announcement for agents for ${nameOf(a)}: ${why}. The announcement ${stands}. Tell Dan that, and that the draft now waiting in that channel holds the changed wording, so he should not send it as it stands. Save no other draft of it unless Dan says to.`,
    toast: `A Slack draft in channel ${a.channel} is not counted as the announcement for agents for ${nameOf(a)}: ${why}. It ${stands}.`,
  }
}

export const draftUncheckedOf = (a: IsItLiveAnnouncement, c: Exclude<Unapproved, { state: 'changed' }>): Told => ({
  context: `The draft just made in Slack channel ${a.channel} is kept as the announcement for agents for ${nameOf(a)}, and its wording could not be checked: ${unapprovedOf(c)}. Tell Dan it is a draft waiting in that channel for him to send, that nothing was sent, that its wording is to be checked before he sends it, with the reason, and that it stays listed until he marks it sent. Save no other draft of it.`,
  toast: `Announcement for agents drafted in Slack: ${nameOf(a)}. Check its wording before you send it: ${unapprovedOf(c)}. It stays listed until you mark it sent.`,
})

/** Copy pressed for wording that is not known to be the recorded one: nothing is copied. */
export const notCopiedOf = (a: { repo: string; pr: number }, c: Unapproved): string => `Not copied: the wording kept for ${nameOf(a)} is not known to be the wording recorded at its merge (${unapprovedOf(c)}).`

export const judgeArgv = (home: string): string[] => ['node', `${home}/.claude/hooks/lib/announce-compare.js`, 'draft']

/** The judgement of one draft, or why none could be made (`unjudged`), which is never taken for saved. */
export type Judged =
  | { state: 'saved'; draftId: string; match: number }
  | { state: 'differs'; why: string }
  | { state: 'not-kept'; why: string }
  | { state: 'error'; why: string }
  | { state: 'unjudged'; why: string }

export const judgedOf = (r: Ran, compared: number): Judged => {
  if (r.exitCode !== 0) return { state: 'unjudged', why: r.stderr.trim().split('\n').pop() || `the judgement exited ${r.exitCode}` }
  if (r.isStdoutTruncated) return { state: 'unjudged', why: 'its answer was cut short' }
  let o: Record<string, unknown> | null
  try {
    o = record(JSON.parse(r.stdout))
  } catch {
    return { state: 'unjudged', why: 'its answer was not JSON' }
  }
  if (o?.state === 'saved' && text(o.draftId) && o.draftId && typeof o.match === 'number' && Number.isInteger(o.match) && o.match >= 0 && o.match < compared)
    return { state: 'saved', draftId: o.draftId, match: o.match }
  if ((o?.state === 'differs' || o?.state === 'not-kept' || o?.state === 'error') && text(o.why) && o.why.trim()) return { state: o.state, why: o.why.trim() }
  return { state: 'unjudged', why: SHAPE }
}

/**
 * What the draft call's answer carries for the session, and what Dan is toasted, for one judgement
 * of one announcement. `row` is whether its row is pinned in this session's band, so a button is
 * named only where it is there to press.
 */
export const draftOutcomeOf = (a: IsItLiveAnnouncement, j: Judged, never: string, row: boolean): { context: string; toast: string } => {
  const name = nameOf(a)
  const where = `channel ${a.channel}`
  if (j.state === 'saved')
    return {
      context: `The announcement for agents for ${name} is saved as a Slack draft in ${where}, word for word the wording recorded at its merge (Slack's id for the draft is ${j.draftId}). Tell Dan it is a draft waiting in that channel for him to send, that nothing was sent, and that it stays listed until he marks it sent${row ? ` on ${THE_ROW}` : ''}.`,
      toast: `Announcement for agents drafted in Slack: ${name}. It waits in your Drafts for you to send, and stays listed until you mark it sent.`,
    }
  if (j.state === 'differs')
    return {
      context: `The draft in Slack differs from the recorded wording of the announcement for agents for ${name}: ${j.why}. It is not counted as its draft, and the announcement is still owed. Tell Dan exactly that: the draft Slack now holds for ${where} is not the wording recorded at its merge, and he can put the recorded wording in its place${row && a.text.trim() ? ` (Copy on ${THE_ROW} copies it)` : ''} or delete it so the recorded wording can be drafted. Save no other draft there now: Slack keeps one per channel and would keep nothing. ${never}`,
      toast: `The draft in Slack differs from the recorded wording of the announcement for agents for ${name}: ${j.why}. It is still owed.`,
    }
  if (j.state === 'not-kept')
    return {
      context: `No draft of the announcement for agents for ${name} was saved: ${j.why}. It is still owed. Tell Dan a draft is already waiting in ${where}, which Slack did not show, so whether it is this announcement is not known: if it is, he can send it${row ? ` and press Mark sent on ${THE_ROW}` : ''}, and if it is something else, this one can be drafted once that one is sent. Do not tell him to delete it, and never save the announcement to another channel instead. ${never}`,
      toast: `No Slack draft was saved for the announcement for agents for ${name}: a draft is already waiting in that channel. It is still owed.`,
    }
  if (j.state === 'error')
    return {
      context: `No draft of the announcement for agents for ${name} was saved: ${j.why}. It is still owed. Tell Dan that, with the reason. Never save it to another channel instead. ${never}`,
      toast: `No Slack draft was saved for the announcement for agents for ${name}: ${j.why}. It is still owed.`,
    }
  return {
    context: `Whether the draft just made in ${where} is the announcement for agents for ${name} could not be checked (${j.why}), so it is still owed. Tell Dan the draft there could not be compared with the wording recorded at its merge.`,
    toast: `A Slack draft in ${where} could not be checked against the announcement for agents for ${name} (${j.why}). It is still owed.`,
  }
}

export const draftUncomparableOf = (a: IsItLiveAnnouncement, c: Unapproved, never: string): Told => {
  const it = `could not be compared with the recorded wording of the announcement for agents for ${nameOf(a)}: ${unapprovedOf(c)}`
  return {
    context: `The draft just made in Slack channel ${a.channel} ${it}. It does not hold the wording kept here either, so it is not counted as its draft, and the announcement is still owed. Tell Dan that, with the reason, and that the draft's words are his to check before he sends it. Save no other draft there now: Slack keeps one per channel and would keep nothing. ${never}`,
    toast: `A Slack draft in channel ${a.channel} ${it}. It is still owed.`,
  }
}

const NAMED_AT_MOST = 3
const namedOf = (all: IsItLiveAnnouncement[]): string => {
  const names = all.slice(0, NAMED_AT_MOST).map(nameOf)
  const rest = all.length - names.length
  return and(rest ? [...names, `${rest} more`] : names)
}

export const draftUncheckedAgainstOf = (compared: IsItLiveAnnouncement[], channel: string, why: string): Told => {
  const [one, ...others] = compared
  const them = one && !others.length ? `the announcement for agents for ${nameOf(one)}, already marked sent or drafted` : `the ${compared.length} announcements for agents there already marked sent or drafted (${namedOf(compared)})`
  const kept = `Nothing kept about ${others.length ? 'them' : 'it'} changed.`
  return {
    context: `The draft just made in Slack channel ${channel} could not be checked against ${them} (${why}). ${kept} One marked sent is not listed again because of this draft, even if this draft is its wording. Tell Dan that, with the reason.`,
    toast: `A Slack draft in channel ${channel} could not be checked against ${them} (${why}). ${kept}`,
  }
}

export const draftUnmatchedOf = (owed: IsItLiveAnnouncement[], channel: string, j: Exclude<Judged, { state: 'saved' }>, never: string): Told => {
  const them = `the ${owed.length} announcements for agents owed there (${namedOf(owed)})`
  const still = 'Each is still owed, and /live lists them.'
  const unknown = owed.filter(a => a.why !== undefined)
  const uncompared = unknown.length ? ` For ${unknown.length} of them (${namedOf(unknown)}) the wording kept here is not known to be the wording recorded at its merge, so the draft could not be compared with that.` : ''
  if (j.state === 'differs')
    return {
      context: `The draft just made in Slack channel ${channel} is not counted as the draft of any of ${them}: ${j.why}.${uncompared} ${still} Tell Dan that. Save no other draft there now: Slack keeps one per channel and would keep nothing. ${never}`,
      toast: `The draft in Slack channel ${channel} is not counted as the draft of any of ${them}. ${still}`,
    }
  if (j.state === 'not-kept')
    return {
      context: `No draft was saved in Slack channel ${channel} for any of ${them}: ${j.why}. ${still} Tell Dan a draft is already waiting in that channel, which Slack did not show, so whether it is one of them is not known. Do not tell him to delete it, and never save an announcement to another channel instead. ${never}`,
      toast: `No Slack draft was saved in channel ${channel} for any of ${them}: a draft is already waiting there. ${still}`,
    }
  if (j.state === 'error')
    return {
      context: `No draft was saved in Slack channel ${channel} for any of ${them}: ${j.why}. ${still} Tell Dan that, with the reason. Never save an announcement to another channel instead. ${never}`,
      toast: `No Slack draft was saved in channel ${channel} for any of ${them}: ${j.why}. ${still}`,
    }
  return {
    context: `Whether the draft just made in Slack channel ${channel} is one of ${them} could not be checked (${j.why}). ${still} Tell Dan that.`,
    toast: `A draft in Slack channel ${channel} could not be checked against ${them} (${j.why}). ${still}`,
  }
}

export const draftNotCheckedOf = (channel: string, savedAs: IsItLiveAnnouncement | undefined, why: string): string =>
  savedAs
    ? `The Slack draft in channel ${channel} is kept as the announcement for agents for ${nameOf(savedAs)}, and Is it live could not finish what follows a draft (${why}).`
    : `Is it live could not check the Slack draft in channel ${channel} against the announcements for agents not marked sent (${why}), so it is not kept as the draft of any.`

export type Standing = { a: IsItLiveAnnouncement; isOut: boolean; outAt?: number; draft?: IsItLiveAnnounceDraft; isMarkedBeforeDraft?: true }

const MINUTE = 60_000
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR
const counted = (n: number, unit: string): string => `${n} ${unit}${n === 1 ? '' : 's'} ago`

export const agoOf = (at: number, now: number): string => {
  const ms = now - at
  if (ms < MINUTE) return 'moments ago'
  if (ms < HOUR) return counted(Math.floor(ms / MINUTE), 'minute')
  if (ms < DAY) return counted(Math.floor(ms / HOUR), 'hour')
  return counted(Math.floor(ms / DAY), 'day')
}

export const hasRow = (s: Standing, now: number): boolean => s.isOut || s.draft !== undefined || now - sinceOf(s.a) >= DAY

const inChannel = (a: IsItLiveAnnouncement): string => (a.channel ? ` in channel ${a.channel}` : ' in Slack')
const undraftedOf = (s: Standing): string =>
  draftable(s.a) ? `not yet a Slack draft in channel ${s.a.channel}` : `cannot be drafted from this Mac (${s.a.why ?? 'its channel or its wording was not read'})`
const checkFirstOf = (a: IsItLiveAnnouncement): string[] => (a.why === undefined ? [] : [`check its wording before sending: ${a.why}`])
const noted = (notes: string[]): string => (notes.length ? ` (${notes.join('; ')})` : '')
const NOT_LIVE_YET = 'and no card has said it is live yet, so nothing is drafted'

export const standingOf = (s: Standing): string => {
  if (s.draft) return `a Slack draft of it waits${inChannel(s.a)}, ${s.isMarkedBeforeDraft ? 'saved after it was marked sent' : 'not marked sent'}${noted(checkFirstOf(s.a))}`
  return s.isOut ? undraftedOf(s) : `merged, ${NOT_LIVE_YET}`
}

export const datedOf = (s: Standing, now: number): string => {
  const since = !s.isOut ? `${s.a.mergedAt === undefined ? 'first seen' : 'merged'} ${agoOf(sinceOf(s.a), now)}` : s.outAt === undefined ? 'found live' : `found live ${agoOf(s.outAt, now)}`
  if (s.draft) return `${since}, and a Slack draft saved ${agoOf(s.draft.at, now)} waits${inChannel(s.a)}${noted([...(s.isMarkedBeforeDraft ? ['it was marked sent before that draft was saved'] : []), ...checkFirstOf(s.a)])}`
  return `${since}, ${s.isOut ? undraftedOf(s) : NOT_LIVE_YET}`
}

const and = (xs: string[]): string => (xs.length <= 1 ? (xs[0] ?? '') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`)

export const listOf = (all: Standing[], now: number): string =>
  all.length ? ['', '', 'Announcements for agents not marked sent, oldest first:', ...all.map(s => `- ${nameOf(s.a)}: ${datedOf(s, now)}.`)].join('\n') : ''

const eachOf = (all: Standing[], now: number): string => all.map(s => `${nameOf(s.a)}: ${datedOf(s, now)}.`).join(' ')
const inBandOf = (count: number, rows: number, each: string, of: string): string =>
  rows === 0 ? '' : rows === count ? `, and ${each} has a row in the band` : `, and ${rows} ${of} ${rows === 1 ? 'has' : 'have'} a row in the band`

export const startLineOf = (all: Standing[], rows: number, now: number): string | undefined => {
  const [one] = all
  if (!one) return undefined
  if (all.length === 1) return `An announcement for agents is not marked sent: ${nameOf(one.a)}, ${datedOf(one, now)}. /live lists it${rows ? `, and its row in the band has ${buttonsOf(one.a)}` : ''}.`
  return `${all.length} announcements for agents are not marked sent, oldest first. ${eachOf(all, now)} /live lists them${inBandOf(all.length, rows, 'each', 'of them')}.`
}

export const foundLineOf = (found: Standing[], total: number, rows: number, now: number): string | undefined => {
  if (!found.length) return undefined
  const isOne = found.length === 1
  const inBand = isOne ? (rows ? ', and the one just found has a row in the band' : '') : inBandOf(found.length, rows, 'each of those just found', 'of those just found')
  return `${isOne ? '1 announcement for agents was' : `${found.length} announcements for agents were`} just found on GitHub, so ${total} are now not marked sent. Just found${isOne ? '' : ', oldest first'}: ${eachOf(found, now)} /live lists all ${total}${inBand}.`
}

export const firstPromptOf = (line: string): string =>
  `${line} Tell Dan this in one line. If he asks for one to be drafted, call the is it live card for that pull request with deploy "live", once you have confirmed its change is live: the card's answer gives the channel and the exact wording.`
export const unreadPromptOf = (line: string): string => `${line} Tell Dan this in one line.`

export const sweepArgv = (home: string): string[] => ['node', `${home}/.claude/hooks/lib/announce-sweep.js`]

type Unread = { repo: string; why: string }
export type FoundMerge = { repo: string; pr: number; merged: number; asked: Extract<Asked, { kind: 'owed' | 'unknown' }> }
export type Swept = { found: FoundMerge[]; failed: Unread[]; more: number }

export type KnownMerges = { held: string[]; unread: { id: string; why: string }[] }
export const knownOf = (kept: (Kept & { id: string })[]): KnownMerges => ({
  held: kept.filter(isHeld).map(k => k.id),
  unread: kept.flatMap(k => (k.entry && !isHeld(k) ? [{ id: k.id, why: k.entry.why ?? '' }] : [])),
})

export const sweptOf = (r: Ran): Swept => {
  const failed = (why: string): Swept => ({ found: [], failed: [{ repo: '', why }], more: 0 })
  if (r.exitCode !== 0) return failed(r.stderr.trim().split('\n').pop() || `the reader exited ${r.exitCode}`)
  if (r.isStdoutTruncated) return failed('its answer was cut short')
  let o: Record<string, unknown> | null
  try {
    o = record(JSON.parse(r.stdout))
  } catch {
    return failed('its answer was not JSON')
  }
  if (!o || !text(o.why) || !Array.isArray(o.repos) || typeof o.more !== 'number') return failed(SHAPE)
  if (o.why.trim()) return failed(o.why.trim())
  const out: Swept = { found: [], failed: [], more: o.more }
  for (const v of o.repos) {
    const read = record(v)
    if (!read || !text(read.repo) || !read.repo || !text(read.why) || !Array.isArray(read.pulls)) return failed(SHAPE)
    if (read.why.trim()) {
      out.failed.push({ repo: read.repo, why: read.why.trim() })
      continue
    }
    for (const p of read.pulls) {
      const pull = record(p)
      const asked = owedAnswerOf(pull?.asked)
      if (!pull || !Number.isInteger(pull.pr) || typeof pull.merged !== 'number' || !asked) return failed(SHAPE)
      if (asked.kind === 'owed' || asked.kind === 'unknown') out.found.push({ repo: read.repo, pr: pull.pr as number, merged: pull.merged, asked })
    }
  }
  return out
}

export const readOf = (v: unknown): IsItLiveAnnounceRead | undefined => {
  const o = record(v)
  if (!o || typeof o.started !== 'number') return undefined
  const last = record(o.last)
  const failed = last && Array.isArray(last.failed) ? last.failed.map(record).flatMap(x => (x && text(x.repo) && text(x.why) ? [{ repo: x.repo, why: x.why }] : [])) : []
  return {
    started: o.started,
    ...(typeof o.since === 'number' ? { since: o.since } : {}),
    ...(last && typeof last.at === 'number' ? { last: { at: last.at, failed, ...(typeof last.more === 'number' ? { more: last.more } : {}) } } : {}),
  }
}

const READ_EVERY_MS = 6 * HOUR
const READ_AGAIN_MS = 30 * MINUTE
const READ_UNDER_WAY_MS = 15 * MINUTE
const UNFINISHED_MS = DAY

export const isReadDue = (read: IsItLiveAnnounceRead | undefined, now: number): boolean => {
  if (!read) return true
  if (now - read.started < READ_UNDER_WAY_MS) return false
  return !read.last || now - read.last.at >= (read.last.failed.length || read.last.more ? READ_AGAIN_MS : READ_EVERY_MS)
}

export const unreadKeyOf = (last: IsItLiveAnnounceRead['last']): string =>
  last && (last.failed.length || last.more) ? JSON.stringify([...last.failed.map(f => [f.repo, f.why]).sort(), ...(last.more ? ['more'] : [])]) : ''

const MAY_MISS = 'so an announcement for agents may be missing here'
const failedOf = (last: NonNullable<IsItLiveAnnounceRead['last']>, now: number): string => {
  if (!last.failed.length) return ''
  const ago = agoOf(last.at, now)
  const whole = last.failed.find(f => !f.repo)
  return whole
    ? `Merged changes could not be read on GitHub ${ago} (${whole.why}), ${MAY_MISS}.`
    : `Merged changes could not be read on GitHub ${ago} for ${and(last.failed.map(f => `${f.repo} (${f.why})`))}, ${MAY_MISS}.`
}
const moreOf = (last: NonNullable<IsItLiveAnnounceRead['last']>): string =>
  last.more ? `One read of GitHub holds only so much, and ${last.more} merged change${last.more === 1 ? '' : 's'} to announce ${last.more === 1 ? 'was' : 'were'} left for the next read, ${MAY_MISS}.` : ''
export const unreadMergesOf = (read: IsItLiveAnnounceRead | undefined, now: number): string | undefined => {
  if (read?.last && (read.last.failed.length || read.last.more)) return [failedOf(read.last, now), moreOf(read.last)].filter(Boolean).join(' ')
  if (read?.since !== undefined && now - read.since > UNFINISHED_MS) return `A read of merged changes on GitHub started ${agoOf(read.since, now)} and none has finished since, ${MAY_MISS}.`
  return undefined
}
/** The turn end's refusal for the announcements this session's card found live and that are still not drafted. */
export const holdOf = (due: IsItLiveAnnouncement[], said: Said): string => due.map(a => `The announcement for agents for ${nameOf(a)} is not yet a Slack draft. ${saveOf(a, said)}`).join('\n\n')

/** What Dan is told, once, when a turn ends with them still not drafted; `rows` is whether each one's row is pinned in the band. */
export const announceLetGoOf = (due: IsItLiveAnnouncement[], rows: boolean): string =>
  `Is it live let the turn end with the announcement for agents for ${and(due.map(nameOf))} not yet a Slack draft. It is still owed, and ${rows ? 'stays in the band and in /live' : '/live lists it'}.`

/**
 * How long Not announcing stays armed after its first press, in the session's clock. Ten seconds:
 * long enough to read the sentence the first press is answered with, see the label change and press
 * again, with room for a busy Mac to redraw the band; short enough that a row he pressed by a slip
 * and looked away from is back to Not announcing before he next reaches for it. The sentence itself
 * stays up for the same time, so it is on screen exactly as long as it is true.
 */
export const ARMED_MS = 10_000

/** The label Not announcing carries while it is armed, naming the pull request it would settle. */
export const confirmLabelOf = (a: { pr: number }): string => `Confirm: not announcing #${a.pr}`

/** The band row's id for an announcement, from its id alone, so the session that did not pin it can still name it. */
export const rowIdOf = (id: string): string => `announce-${id.replace(/[^a-z0-9]+/g, '-')}`

type Part = { text: string; color?: string; bold?: boolean } | { button: string; label: string }
export type AnnounceRow = { mod: string; id: string; slot: 'message'; lines: Part[][] }
export const BUTTONS = ['copy', 'sent', 'none'] as const
export type Pressed = (typeof BUTTONS)[number]

// A button is named announce-<verb>-<the row's id past its own "announce-">, which the press hook
// for the message row's Copy and Mark sent (register.ts, `copy-` and `sent-`) never matches.
const buttonOf = (verb: Pressed, row: string): string => `announce-${verb}-${row.slice('announce-'.length)}`

export const announceRow = (mod: string, s: Standing, armed = false): AnnounceRow => {
  const a = s.a
  const id = rowIdOf(idOf(a.repo, a.pr))
  return {
    mod,
    id,
    slot: 'message',
    lines: [
      [{ text: 'Announcement for agents', color: 'magenta', bold: true }],
      [{ text: `${nameOf(a)}: ${standingOf(s)}.` }],
      [...(a.text.trim() ? [{ button: buttonOf('copy', id), label: 'Copy' }] : []), { button: buttonOf('sent', id), label: 'Mark sent' }, { button: buttonOf('none', id), label: armed ? confirmLabelOf(a) : 'Not announcing' }],
    ],
  }
}

/** The button a press names and its row's id, or undefined for a press that is not one of these rows'. */
export const pressedOf = (mod: string, element: string): { verb: Pressed; row: string } | undefined => {
  const m = new RegExp(`^${mod}:announce-(${BUTTONS.join('|')})-(.+)$`).exec(element)
  return m ? { verb: m[1] as Pressed, row: `announce-${m[2]}` } : undefined
}

/** The buttons an announcement's row has, as the session start line names them. */
const buttonsOf = (a: IsItLiveAnnouncement): string => (a.text.trim() ? 'Copy, Mark sent and Not announcing' : 'Mark sent and Not announcing')

const THE_ROW = 'the "Announcement for agents" row in the band'

// Each sentence a press is answered with takes `stuck`: why the row could not be taken down, absent
// when it was, so none says a row came down that is still there.
const stuckOf = (stuck: string): string => `Its row could not be taken down (${stuck}).`

export const settledOf = (a: IsItLiveAnnouncement, how: 'sent' | 'not-announcing', hasDraft: boolean, stuck?: string): string => {
  const said = how === 'sent' ? `Marked sent: the announcement for agents for ${nameOf(a)}. It is no longer asked for.` : `Not announcing: the announcement for agents for ${nameOf(a)} is no longer asked for.`
  const undrafted = how === 'sent' && !hasDraft && a.channel !== '' && a.text.trim() !== '' ? ' No Slack draft of it was saved from this Mac, so if it was never posted, saving its draft lists it again.' : ''
  return `${said}${undrafted}${stuck === undefined ? '' : ` ${stuckOf(stuck)}`}`
}

/**
 * What Dan is told once the first press of Not announcing armed it (#3847): that nothing was
 * recorded, what the second press does, and what happens if there is none.
 */
export const armedOf = (a: { repo: string; pr: number }): string =>
  `Nothing is settled: the announcement for agents for ${nameOf(a)} is still owed. A second press, on ${confirmLabelOf(a)} within ${ARMED_MS / 1000} seconds, ends it for every session and cannot be undone. Left alone, the button goes back to Not announcing.`

/**
 * A first press of Not announcing that could not arm it, whatever stopped it (the clock, this
 * session's state, the band or the timer): the sentence claims only that, and `why` names the cause.
 */
export const notArmedOf = (a: { repo: string; pr: number }, why: string): string =>
  `Nothing is settled: the announcement for agents for ${nameOf(a)} is still owed. Not announcing could not be armed (${why}), so its next press is a first press again.`

/** A press of Not announcing where whether it was armed could not be read: it is no confirmation, and nothing was changed. */
export const armedUnreadOf = (a: { repo: string; pr: number }, why: string): string =>
  `Nothing is settled: the announcement for agents for ${nameOf(a)} is still owed. Whether Not announcing was armed could not be read (${why}), so this press was not counted.`

/** A press on a row whose announcement was settled since it was pinned. */
export const alreadySettledOf = (stuck?: string): string => `That announcement for agents is already settled${stuck === undefined ? ', so its row was taken down.' : `. ${stuckOf(stuck)}`}`

/** A press on a row no entry is kept for. */
export const notKeptOf = (stuck?: string): string =>
  stuck === undefined ? 'No announcement for agents is kept for that row, so it was taken down and nothing was recorded.' : `No announcement for agents is kept for that row, so nothing was recorded. ${stuckOf(stuck)}`
/** Copy pressed for an announcement whose wording was never read: its row draws no Copy, and a typed press is answered with this. */
export const NO_WORDING = 'Not copied: no wording was read for that announcement for agents.'

/** A press this mod could not look up at all. */
export const pressUnreadOf = (why: string): string => `Is it live could not read which announcement for agents that button is for (${why}), so nothing was recorded.`

/** A press whose record could not be written: `owed` is what reading it back gave, undefined when that could not be read either. */
export const unsettledOf = (a: { repo: string; pr: number }, why: string, owed: boolean | undefined): string =>
  `Is it live could not record that for the announcement for agents for ${nameOf(a)} (${why}). ${owed ? 'It is still listed in /live, and its row stays in the band.' : 'Whether it is still owed could not be read back: /live says.'}`

/** A row the band would not take: said where it happened. /live tries the pin again, so everywhere but in /live the sentence says so. */
export const unpinnedOf = (a: { repo: string; pr: number }, why: string, inLive = false): string =>
  `The announcement for agents for ${nameOf(a)} could not be pinned in the band (${why})${inLive ? '.' : '; /live lists it and tries to pin it again.'}`

/** What Dan is told when whether a merged change owes an announcement could not be told at all. */
export const unreadOf = (a: { repo: string; pr: number }, why: string): string =>
  `Is it live could not tell whether ${nameOf(a)} owes an announcement for agents (${why}). It is asked again when its card is made.`
