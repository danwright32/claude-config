import type { ModKitCard, ModKitGoal, ModKitRun } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type { GoalBoxShown } from '../types/index.d.ts'
import type { PrAnswer } from './mod-kit/prmerged.ts'
import { choiceFor, leftByChoice, type LeftChoice } from './mod-kit/leftasis.ts'
import type { GhAccountsAsked } from './mod-kit/ghaccounts.ts'

// The Goal accomplished box (claude-config#1563), apart from the session: what the tool takes, what
// the box says, and whether it may be shown now. Pure, so every rule is tested without a session.
//
// Dan, 2026-10-23: "show me a green (if possible) box that says the goal has been accomplished when
// you either literally accomplish a goal or just complete what I originally asked you to do." And,
// the same day, on the issue: the box lists the goal plus a short list of what shipped (issues
// closed, PRs merged and live). Once per accomplishment, never while part of the request is still
// open, a merge is unconfirmed or a deploy is not yet live.

export const MOD = 'goal-box'
export const NAME = 'goal_accomplished'
export const TOOL = `mcp__${MOD}__${NAME}`

/** How long the goal line and each shipped line may be, and how many shipped lines a box holds. */
export const GOAL_MAX = 300
export const LINE_MAX = 200
export const SHIPPED_MAX = 12

/**
 * What does not hold the box (#3864): none of it is work the session still has to do, so a session
 * that counts it as unfinished never shows the box. The second sentence is the rule for a step of
 * Dan's on the steps card. The tool refuses for none of this: only the session can tell whose a
 * step is. So the last sentence says the other side: a session can pin a step, or put a row on the
 * To Do list, for work it could do itself, and nothing here could tell that from Dan's step or a
 * check that has to wait. The end of turn review instructions say the same in Dan's voice, and
 * tests/test-goal-box-wording.sh holds them to these words.
 */
export const NOT_HELD =
  'These do not hold the box, since none is work of yours: a step only Dan can take (a draft he sends, a command he types, a setting he changes), a check /check-later has put on the To Do list, and work he declined in a picker. A step of his on the steps card holds the box only while work of your own waits behind it. Work you could do yourself now is still yours, and holds the box, when you have pinned it as a step or put it on the To Do list.'

/**
 * What a session does when it holds the box back for work of its own (#3864): one line, on the turn
 * it first holds it and again only when what it waits on changes. Silence there left Dan unable to
 * tell a box held on purpose from one forgotten.
 */
export const HELD_SAY = 'say in one line what the box is waiting on, unless you have said so already and it has not changed'

/**
 * When a prompt asking whether the work is finished says to call the tool (#3864): only the
 * session's own part of the request has to be finished, so what is left for Dan alone is not counted.
 */
export const YOURS_DONE = 'every part of what Dan asked for that is yours to do is finished'

/** How such a prompt ends: what to do when part of the work is still the session's. */
export const heldTail = (): string => `If part of it is still yours to do, do not call it, and ${HELD_SAY}.`

/** scope modes' tool that asks Dan whether a pull request stays open, as a session calls it. */
export const LEAVE_TOOL = 'mcp__scope-modes__leave_pr_open'

/**
 * What a session is told about a pull request that is open on purpose (#4197): Dan's own choice
 * settles it, and a session holding the box back for it unasked left him asking why there was no box.
 */
export const LEFT_OPEN_SAY = `A pull request that has to stay open after this session (it waits on a reviewer, another team's deploy or a date) does not hold the box once Dan has chosen to leave it open: call ${LEAVE_TOOL} for it, then call this. Never hold the box back for it by your own judgment.`

export const DESCRIPTION = [
  "Shows Dan the green Goal accomplished box: the goal, then what shipped. Call it once, in the turn where the work Dan asked for in this session is finished: every part of his request that is yours to do done, every pull request merged with the merge confirmed or left open by Dan's own choice, every deploy confirmed live.",
  NOT_HELD,
  `If you hold the box back because part of the request is still yours to do, ${HELD_SAY}.`,
  'With a /goal set, do not call it yourself: when the goal\'s own check finds it met, you are told to call it.',
  'goal: what Dan asked for, in a few words of his own terms. shipped: one short line per thing that shipped, issues closed and pull requests merged and live, each naming its number (for example "#1563 closed: Goal accomplished box", "PR #1700 merged and live").',
  'It refuses while anything is still in flight (an agent still running, a merge or deploy not confirmed, a pull request this session touched still open), naming what; settle that and call it again. It shows once per thing Dan asked for: once for his message, and again once work he then picked in a picker is finished (an answer you did no work after is not a new request).',
  LEFT_OPEN_SAY,
  'In a turn that has changed something it also waits until the end of turn review has run and Dan has answered it: a call before then is refused, saying what to do, so make the call as that review\'s last step.',
].join(' ')

export const SCHEMA = {
  type: 'object',
  properties: {
    goal: { type: 'string', description: "What Dan asked for, in a few words; with a /goal, its condition is shown instead." },
    shipped: { type: 'array', items: { type: 'string' }, description: 'One short line per thing that shipped.' },
  },
  required: ['goal', 'shipped'],
}

export type BoxInput = { goal: string; shipped: string[] }

/** The input as the box will show it, or why it cannot be shown. */
export const readInput = (raw: Record<string, unknown>): BoxInput | { refusal: string } => {
  const goal = typeof raw.goal === 'string' ? raw.goal.replace(/\s+/g, ' ').trim() : ''
  if (!goal) return { refusal: 'goal must be what Dan asked for, in a few words' }
  if (goal.length > GOAL_MAX) return { refusal: `goal is ${goal.length} characters; say it in at most ${GOAL_MAX}` }
  if (!Array.isArray(raw.shipped)) return { refusal: 'shipped must be a list of short lines, one per thing that shipped' }
  const shipped: string[] = []
  for (const [i, l] of raw.shipped.entries()) {
    const line = typeof l === 'string' ? l.replace(/\s+/g, ' ').trim() : ''
    if (!line) return { refusal: `shipped line ${i + 1} is empty or not text` }
    if (line.length > LINE_MAX) return { refusal: `shipped line ${i + 1} is ${line.length} characters; keep each to ${LINE_MAX}` }
    shipped.push(line)
  }
  if (!shipped.length) return { refusal: 'shipped is empty; name what shipped, one short line each' }
  if (shipped.length > SHIPPED_MAX) return { refusal: `shipped has ${shipped.length} lines; keep the box to ${SHIPPED_MAX}, the most important first` }
  return { goal, shipped }
}

const HEADING = 'GOAL ACCOMPLISHED'

/**
 * The box as text: one line, GOAL ACCOMPLISHED and the goal, then each thing shipped. It is the
 * tool's result, so it is what the model reads and what Dan sees wherever the card is not drawn.
 * Claude Code collapses a tool result after its first lines, so the goal and the shipped lines come
 * first (#2512, Dan's choice on 2026-11-09): the three line double box it had before filled the
 * visible lines alone and hid everything under "+5 lines".
 */
export const boxText = (goal: string, shipped: string[]): string => [`${HEADING}: ${goal}`, ...shipped.map(s => `• ${s}`)].join('\n')

/**
 * The same box as mod-kit's card, as Dan settled it in the #1563 design round (2026-10-24, "Green
 * border and heading", docs/design/1563-goal-box.html): the border, the heading (bold) and the bullets
 * in the success colour, the goal and each shipped line plain.
 */
export const cardOf = (toolUseId: string, goal: string, shipped: string[]): ModKitCard => {
  const run = (text: string, more: Partial<ModKitRun> = {}): ModKitRun => ({ text, ...more })
  return {
    toolUseId,
    border: 'success',
    title: [run(HEADING, { color: 'success', bold: true })],
    lines: [[run(goal)], ...shipped.map(s => [run('• ', { color: 'success' }), run(s)])],
  }
}

/** A pull request this session touched, as Claude Code's own pr-link record names it. */
export type Linked = { repo: string; pr: number }

/**
 * Every pull request this session touched, from the pr-link records Claude Code writes into its
 * transcript, one per pull request, repositories in lower case (GitHub's names are one name in any
 * case). Measured on this Mac on 2026-10-24: 888 pull requests across 54 transcripts, written when
 * the session or its agents created one (93 first seen at a gh pr create), merged one (144), viewed
 * one (13), or as an agent worked (638 more, at a call of the main loop's own that had nothing to
 * do with it). A line that is not such a record is skipped.
 */
export const linkedIn = (lines: string): Linked[] => {
  const seen = new Map<string, Linked>()
  for (const raw of lines.split('\n')) {
    if (!raw.trim()) continue
    let o: unknown
    try {
      o = JSON.parse(raw)
    } catch {
      continue
    }
    const r = o as { type?: unknown; prNumber?: unknown; prRepository?: unknown } | null
    if (!r || typeof r !== 'object' || r.type !== 'pr-link') continue
    if (typeof r.prRepository !== 'string' || !/^[\w.-]+\/[\w.-]+$/.test(r.prRepository)) continue
    if (typeof r.prNumber !== 'number' || !Number.isInteger(r.prNumber) || r.prNumber <= 0) continue
    const repo = r.prRepository.toLowerCase()
    seen.set(`${repo}#${r.prNumber}`, { repo, pr: r.prNumber })
  }
  return [...seen.values()]
}

/** What is still in flight, one sentence each; empty when nothing holds the box. */
export type Holds = string[]

/** One of Dan's choices to leave a pull request as it is, as scope modes keeps it: the fields read here. */
export type LeftAsIs = { repo: string; number: number } & LeftChoice

/**
 * scope modes' record of the pull requests Dan chose to leave as they are, as read from its state,
 * each entry held to its shape (L50). Every entry that names a repository and a number is kept, so
 * the choice found for a pull request is the one scope modes itself finds; a field that is not what
 * its contract gives is left out, which settles nothing. Absent, or not a list, is no choice at all.
 */
export const leftAsIsOf = (raw: unknown): LeftAsIs[] => {
  if (!Array.isArray(raw)) return []
  const out: LeftAsIs[] = []
  for (const x of raw) {
    const e = x as { repo?: unknown; number?: unknown; head?: unknown; closed?: unknown; unless?: unknown; notKept?: unknown } | null
    if (!e || typeof e !== 'object' || typeof e.repo !== 'string' || typeof e.number !== 'number') continue
    out.push({
      repo: e.repo,
      number: e.number,
      ...(typeof e.head === 'string' ? { head: e.head } : {}),
      ...(e.closed === true ? { closed: true as const } : {}),
      ...(Array.isArray(e.unless) ? { unless: e.unless as unknown[] } : {}),
      ...(typeof e.notKept === 'string' ? { notKept: e.notKept } : {}),
    })
  }
  return out
}

/** A pull request GitHub lists as open: its number, and the commit it is on where GitHub gave one. */
export type OpenPr = { number: number; head?: string }

/** GitHub's list of a repository's open pull requests (`gh pr list --json number,headRefOid`), read. */
export const openPrsOf = (list: unknown): OpenPr[] => {
  if (!Array.isArray(list)) throw new Error('gh answered something that is not a list')
  const out: OpenPr[] = []
  for (const x of list) {
    const e = x as { number?: unknown; headRefOid?: unknown } | null
    if (!e || typeof e !== 'object' || typeof e.number !== 'number') continue
    out.push({ number: e.number, ...(typeof e.headRefOid === 'string' && e.headRefOid ? { head: e.headRefOid } : {}) })
  }
  return out
}

const shortCommit = (head: string) => head.slice(0, 7)

/**
 * What the box says of one pull request this session touched that is still open (#4197): `left`
 * when Dan chose to leave it open on the commit it is on now, by mod-kit's one rule for that
 * (hooks/mod-kit/leftasis.ts, the rule winding down counts it settled by), and otherwise `hold`,
 * the sentence that refuses the box. Each refusal names a way through that changes what it read:
 * his answer to leave_pr_open is the record this reads, written against the commit GitHub gives then.
 */
export const openPrSays = (repo: string, pr: OpenPr, left: readonly LeftAsIs[]): { hold: string } | { left: string } => {
  const name = `${repo}#${pr.number}`
  const d = choiceFor(left, repo, pr.number)
  if (d?.head && leftByChoice({ state: 'OPEN', ...(pr.head ? { head: pr.head } : {}) }, d)) return { left: `${name} is still open: Dan chose to leave it open at ${shortCommit(d.head)}` }
  if (d?.head && d.closed !== true) {
    if (!pr.head) return { hold: `${name} is still open, and GitHub gave no commit for it, so whether it was pushed to after Dan chose to leave it open at ${shortCommit(d.head)} is not known` }
    return { hold: `${name} is still open, and was pushed to after Dan chose to leave it open at ${shortCommit(d.head)} (it is now at ${shortCommit(pr.head)}): merge it, or call ${LEAVE_TOOL} again so he can choose at the new commit, then call this again` }
  }
  return { hold: `${name} is still open: merge it, close it if it is not part of this work, or, if it has to stay open after this session, call ${LEAVE_TOOL} so Dan can choose to leave it open, then call this again` }
}

export const repoNotFound = (r: { stderr: string }): boolean => /Could not resolve to a Repository/i.test(r.stderr)

type AskedOfAll = { failures: readonly { stderr: string }[]; accounts?: GhAccountsAsked }

export const unseenByAll = ({ failures, accounts }: AskedOfAll): boolean =>
  accounts?.list === 'read' && accounts.named.length > 0 && accounts.named.every(a => accounts.asked.includes(a)) && failures.length > 0 && failures.every(repoNotFound)

export const unaskedSays = (accounts: GhAccountsAsked | undefined): string => {
  const noOther = (why: string) => `GitHub cannot find the repository as the active account, and ${why}, so no other account was asked`
  if (!accounts) return noOther('the accounts gh is logged in to were not listed')
  if (accounts.list === 'unread') return noOther('gh could not list the accounts it is logged in to')
  if (!accounts.named.length) return noOther('gh listed no account it is logged in to')
  const why = (a: string) => (accounts.tokenUnread.includes(a) ? 'gh could not read its token' : accounts.tokenEmpty.includes(a) ? 'gh gave no token for it' : 'it was not reached')
  const unasked = accounts.named.filter(a => !accounts.asked.includes(a)).map(a => `${a} (${why(a)})`)
  return `GitHub cannot find the repository as the accounts it was asked as, but not every account could be asked: ${unasked.join(', ')}`
}

export const notCountedSays = (repo: string, prs: readonly number[]): string => {
  const names = prs.map(n => `${repo}#${n}`)
  const named = names.length > 1 ? `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]} are` : `${names[0]} is`
  return `${named} not counted as still open: GitHub cannot find the repository ${repo} as any account it was asked as, so either it does not exist or no signed in account can see it.`
}

/** is it live's record of this session's merges, as its state holds it (it may not be loaded). */
export type MergeFacts = {
  owed: { pr: number; repo?: string; how: string; at: number; cwd?: string }[]
  verdicts: Record<string, { state: string; at: number }>
}

/**
 * is it live's state as read, held to the shape its contract gives (L50: a value read from another
 * mod's state never feeds a comparison unchecked), or why it is not in that shape. Absent is none.
 */
export const mergeFactsOf = (owed: unknown, verdicts: unknown): MergeFacts | { why: string } => {
  const o = owed ?? []
  const v = verdicts ?? {}
  if (!Array.isArray(o)) return { why: 'its owed merges are not a list' }
  for (const x of o) {
    const e = x as { pr?: unknown; repo?: unknown; how?: unknown; at?: unknown; cwd?: unknown } | null
    if (!e || typeof e !== 'object' || typeof e.pr !== 'number' || typeof e.how !== 'string' || typeof e.at !== 'number' || (e.repo !== undefined && typeof e.repo !== 'string') || (e.cwd !== undefined && typeof e.cwd !== 'string')) return { why: `an owed merge is not a pull request it can name (${JSON.stringify(x)})` }
  }
  if (typeof v !== 'object' || Array.isArray(v)) return { why: 'its verdicts are not a record' }
  for (const [k, x] of Object.entries(v as Record<string, unknown>)) {
    if (!x || typeof x !== 'object' || typeof (x as { state?: unknown }).state !== 'string') return { why: `the verdict for ${k} has no state` }
    if (typeof (x as { at?: unknown }).at !== 'number') return { why: `the verdict for ${k} has no time` }
  }
  return { owed: o as MergeFacts['owed'], verdicts: v as MergeFacts['verdicts'] }
}

const prName = (repo: string | undefined, pr: number) => (repo ? `${repo}#${pr}` : `#${pr}`)
const fold = (repo: string) => repo.toLowerCase()

/**
 * Which pull request a background merge GitHub is asked about is: its repository where is it live
 * read one from the command, else the folder the helper ran in (where gh resolves the same one). Two
 * runs of the helper for one pull request are one question and one hold.
 */
export const waitKey = (o: { pr: number; repo?: string; cwd?: string }) => `${o.repo ? fold(o.repo) : `folder:${o.cwd ?? ''}`}#${o.pr}`

/**
 * What GitHub said of each background merge, by waitKey, as mod-kit's one check of whether a pull
 * request merged answers it (hooks/mod-kit/prmerged.ts, #1991), the check is it live's turn end makes
 * too: merged in that repository at that time, open, closed, no pull request, or why not proven.
 */
export type Confirmed = Record<string, PrAnswer>

/**
 * Whether a card made since `since` is kept for the pull request this session: under its repository,
 * or for a merge whose repository was never read, under any repository with that number (as is it
 * live's own turn end settles it). is it live crosses a carded merge off only at a turn end, so a
 * card made since then is read here rather than its record.
 */
const carded = (verdicts: MergeFacts['verdicts'], repo: string | undefined, pr: number, since: number) =>
  Object.entries(verdicts).some(([k, v]) => (repo ? fold(k) === `${fold(repo)}#${pr}` : k.endsWith(`#${pr}`)) && v.at >= since)

/**
 * The merges is it live says are not settled: a merge still owed its card, a background merge GitHub
 * has not confirmed (`confirmed`, asked by the box itself, #1818), a deploy not confirmed live. Each
 * said once. A background merge GitHub says was closed, or whose number is no pull request there,
 * merged nothing and is let go at is it live's own turn end, so it holds nothing here either (#1991).
 */
export const mergeHolds = (f: MergeFacts, confirmed: Confirmed = {}): Holds => {
  const out: Holds = []
  const owedCard = (name: string) => `${name} was merged and has no is it live card yet: check its deploy and call the card tool`
  for (const o of f.owed) {
    if (o.how === 'waiting') {
      const c = confirmed[waitKey(o)]
      if (c?.kind === 'closed' || c?.kind === 'not a pr') continue
      if (c?.kind === 'merged') {
        if (!carded(f.verdicts, c.repo, o.pr, Math.min(o.at, c.at))) out.push(owedCard(`${c.repo}#${o.pr}`))
        continue
      }
      const why = c?.kind === 'open' ? 'GitHub says it is still open' : c?.kind === 'unproven' ? c.why : undefined
      out.push(`the merge of ${prName(o.repo, o.pr)} has not been confirmed yet${why ? ` (${why})` : ''}`)
    } else if (!carded(f.verdicts, o.repo, o.pr, o.at)) out.push(owedCard(prName(o.repo, o.pr)))
  }
  for (const [key, v] of Object.entries(f.verdicts)) {
    if (v.state === 'deploying') out.push(`${key} is still deploying: check it is live and call the is it live card tool again`)
    else if (v.state === 'unconfirmed') out.push(`${key}'s deploy was not confirmed live`)
  }
  return [...new Set(out)]
}

/** The box this call would show, or every reason it may not be shown now. */
export type Decision = { show: { kind: GoalBoxShown['kind']; key: string; goal: string } } | { refuse: string[] }

/**
 * Whether the box may be shown now, as far as the goal and what is in flight say. `goal` is mod-kit's
 * reading of the session's /goal; `shown` the boxes already shown this session; `holds` what is
 * still in flight. A /goal still set is never shown over (its own check decides); a goal met and not
 * yet shown is shown under its condition; otherwise the box is for the request Dan made, which the
 * claim on the session's record allows once per request of his (register.ts, the one place that
 * rule is kept, since it must be judged and written in one step). `prompts` counts his requests: each
 * message he typed, and each answer he gave in a picker that the session then did work after
 * (#3843, request.ts). `kept` is the met goals of the mod's own list whose box goes before the
 * one `goal` names, in the order their prompts ask: the one whose prompt is out where `goal` no
 * longer names it, then those not yet asked for, oldest first. `goal` names only the newest met
 * goal and forgets it once a new /goal is set, so without them the call an older goal's prompt
 * asks for would show the newer goal's box under the newer condition.
 */
export const decide = (q: { goal: ModKitGoal; input: BoxInput; shown: GoalBoxShown[]; prompts: number; holds: Holds; kept?: { id: string; condition: string }[] }): Decision => {
  const { goal, input, shown, prompts, holds } = q
  if (goal.state === 'unreadable') return { refuse: [`this session's /goal could not be read (${goal.why}), so whether one is still open is not known`] }
  if (goal.state === 'set') return { refuse: [`the /goal "${goal.condition}" is still set and its own check has not found it met; the box comes when it does`] }
  if (holds.length) return { refuse: holds }
  const met = [...(q.kept ?? []), ...(goal.met ? [goal.met] : [])].find(m => !shown.some(s => s.key === `goal:${m.id}`))
  return met ? { show: { kind: 'goal', key: `goal:${met.id}`, goal: met.condition } } : { show: { kind: 'request', key: `request:${prompts}`, goal: input.goal } }
}

/**
 * Whether is it live made a card since `since` (Dan's last message, ms): the one measured sign that
 * work shipped in this request (#2523). The verdicts are already held to their contract's shape by
 * mergeFactsOf; whether the deploy is settled is the holds' question, not this one. `boxedAt` is when
 * the last box was shown, where one was (#3843): a box covers every card made before it, so a card
 * no later than it says nothing of work Dan picked in a picker afterwards. His message's time stays
 * the floor, so a picker answered mid turn, before any box, loses none of what shipped before it.
 */
export const cardedSince = (verdicts: MergeFacts['verdicts'], since: number, boxedAt = -Infinity): boolean =>
  Object.values(verdicts).some(v => v.at >= since && v.at > boxedAt)

/**
 * What the session is told, with no /goal, when work shipped since Dan's last message, nothing is in
 * flight and no box was shown (#2523): the reflection's reminder can be folded away, this cannot.
 * "For what he last asked for" since #3843: a box may have been shown since his message, for the part
 * before he picked more work in a picker, and this is asked when none was shown for that work.
 */
export const askDoneText = (): string =>
  `GOAL ACCOMPLISHED? Since Dan's last message a pull request merged and its is it live card was made, nothing this session started is still in flight, and no Goal accomplished box was shown for what he last asked for (his message, or work he has picked in a picker since). If ${YOURS_DONE}, call ${TOOL} now with goal set to what he asked for and shipped listing what shipped, one short line each. ${heldTail()}`

/**
 * Manual steps' record that the session recorded the last open step of a card through steps_done
 * (#3864), as its state holds it: when, which tells one such moment from the next, and how many of
 * the card's steps were done in this session and were this session's own.
 */
export type Emptied = { at: number; done: number }

/**
 * Manual steps' record as read, held to the shape its contract gives (L50), or why it is not in
 * that shape. Absent or null is no record: manual steps not loaded, or no card worked through yet.
 */
export const emptiedOf = (value: unknown): Emptied | null | { why: string } => {
  if (value === undefined || value === null) return null
  const e = value as { at?: unknown; done?: unknown }
  if (typeof e !== 'object' || Array.isArray(e)) return { why: 'it is not a record' }
  if (typeof e.at !== 'number' || !Number.isFinite(e.at)) return { why: 'it has no time' }
  if (typeof e.done !== 'number' || !Number.isInteger(e.done) || e.done < 0) return { why: 'it has no count of steps done' }
  return { at: e.at, done: e.done }
}

/**
 * How many steps on manual steps' card are not finished, as its state holds the card, or why that
 * cannot be told. Absent or null is no card pinned, which is none open. Every step counts, whoever
 * pinned it: this is what makes askCardText's first sentence true when it is sent.
 */
export const openStepsOf = (card: unknown): number | { why: string } => {
  if (card === undefined || card === null) return 0
  const steps = typeof card === 'object' ? (card as { steps?: unknown }).steps : undefined
  if (!Array.isArray(steps)) return { why: 'it is not a card' }
  return steps.filter(s => !(typeof s === 'object' && s !== null && (s as { finished?: unknown }).finished)).length
}

/**
 * What the session is told, with no /goal, once it has recorded the last open step of a steps card
 * and no box was shown for the request (#3864). The end of turn review asks for the box while the
 * card's steps are still open, so the turn a card empties on is often the one the work finishes on,
 * after that review has run. Sent only while no step is open on the card (openStepsOf), since a
 * card pinned after the record would make its first sentence untrue. "Before anything else in this
 * turn": a command or an edit first makes it a turn with a review of its own to come, and the call
 * would wait for that.
 */
export const askCardText = (): string =>
  `GOAL ACCOMPLISHED? Every step on the manual steps card has now been recorded, and no Goal accomplished box was shown for what Dan last asked for. If ${YOURS_DONE}, call ${TOOL} now, before anything else in this turn, with goal set to what he asked for and shipped listing what shipped, one short line each. ${heldTail()}`

/** What the session is told when its /goal's check finds it met: call the tool now. */
export const askText = (condition: string): string =>
  `GOAL ACCOMPLISHED. The /goal "${condition}" was judged met. Show Dan the Goal accomplished box now: call ${TOOL} with goal set to the goal and shipped listing what shipped, one short line each (issues closed, pull requests merged and live). If it refuses, settle what it names, then call it again.`
