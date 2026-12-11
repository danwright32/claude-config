import type { EngineInterface, Register } from 'claude-code'
import { cutCall, cutOwn, watchesOnly } from './mod-kit/hold.ts'
import { pickerCame } from './request.ts'
import type { ModKitGoal } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type { GoalBoxShown } from '../types/index.d.ts'
import { DESCRIPTION, MOD, NAME, SCHEMA, TOOL, askCardText, askDoneText, askText, boxText, cardOf, cardedSince, decide, emptiedOf, leftAsIsOf, linkedIn, mergeFactsOf, mergeHolds, openPrSays, openPrsOf, openStepsOf, readInput, waitKey, type Confirmed, type Emptied, type Holds, type LeftAsIs, type Linked, type OpenPr } from './box.ts'
import { WORK_TEST_MS, alreadyShownText, answered, workRead, workTestArgv, type WorkRead } from './request.ts'
import { REVIEWS_OFF_SUFFIX, REVIEW_STATE_MS, answeredCommand, answersMainReview, askAgainText, askOwedText, canBeTurnWork, namesRecordFile, notMainReviewText, promptedUnreadText, reviewRead, reviewStateArgv, reviewWait, shownUnreadText, waitingText, type ReviewRead, type ReviewWait } from './review.ts'
import { askAnyAccount, type GhRun } from './mod-kit/ghaccounts.ts'
import { allowanceLib, allowanceRun, throughAllowance } from './mod-kit/ghallowance.ts'
import { askPr } from './mod-kit/prmerged.ts'
import { errorText, missingOf } from './mod-kit/skew.ts'
import { HOLD_MAX_MS, whileHeld } from './mod-kit/held.ts'
import { transcriptPlaces } from './mod-kit/projects.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { BOX_KINDS, INFLIGHT_KINDS, inflightHolds, type InflightFacts, type Reading } from './mod-kit/inflight.ts'
import type { Holder } from './mod-kit/stepowner.ts'
import { CARRIED_RETRIES, CHECK_CARRIED, CLOSE_HEADING, CLOSE_TITLE, HELD_AWAY, LIST_CUT, NO_BOX, PROCESS_LIST, PROCESS_LOOK, PROCESS_TIMEOUT_MS, QUIET_MS, awayReason, carriedElsewhere, carriedReason, checkUnfinished, closeStep, heldKind, leftBehindBy, leftBehindReason, processHolds, type HeldKind, type ProcessReading } from './close.ts'

// The Goal accomplished box (claude-config#1563). Two ways a session's work ends, one box for both:
//
// 1. A /goal met. Claude Code's own check of the goal runs as a Stop hook, and writes its verdict
//    into the transcript as a goal_status record. Measured on 2.1.310 on 2026-10-24 with a probe mod
//    in a headless session: a verdict of not met is the Stop chain's own block, and the record of a
//    verdict of met lands AFTER the Stop chain has returned and before turn.complete. So
//    turn.complete finds it, read through mod-kit's one goal reader, and sends the session one
//    prompt to show the box, once per met goal. This path uses no classic hook; the close this
//    session card (#3770, below) records the stop's lists at classic.Stop, which runs only while
//    the managed settings file keeps Claude Code's security default out of first place (#875, #876).
// 2. No /goal: the session's own judgement that the work Dan asked for is finished. A judgement can
//    only be the model's, so it calls this mod's tool (a rule in a prompt alone is a hope, L27), and
//    the tool enforces what can be read: no box while an agent the session started is running, a
//    merge or a deploy is not confirmed (is it live's own record, with a background merge it still
//    calls waiting asked of GitHub again here, #1818), or a pull request the session
//    touched is still open (GitHub, asked as each account) unless Dan chose to leave it open on
//    the commit it is on (scope modes' record, #4197), and at most one box per request (a
//    second needs a new request from Dan: a message he types, mod-kit's one reader of his own words,
//    or since #3843 an answer he gives in a picker that the session then does work after, as
//    request.ts tells it). What reminds the
//    session to call it is the last step of both end of turn reviews (hooks/review/
//    session-reflection.md, #1749, and issue-review.md, #2523). A reflection folded into the issue
//    review once dropped its line (#2523), so a prompt is not the whole reminder (L27): at a turn end
//    where work measurably shipped (an is it live card made since Dan's last message), nothing is in
//    flight and no box was shown, this mod asks the session itself, once per request of Dan's.
//    Since #3843 the box also waits for the turn's end of turn review: it is refused while that
//    review is still to come or is handed over and not on record as answered, by the review's own
//    record (review.ts), and a box refused so and never shown is asked for once at the turn's end.
//    Every prompt of this mod that asks for the box, and the box itself, goes out through one
//    function (leave), which sends no prompt for a box, a met /goal's included, while a review
//    found handed over and not answered at a turn's end stands, and refuses a call made in a later
//    turn while it does, whatever that later turn's own review comes to: the record is read at
//    every turn's end of the main conversation and what it finds is kept until Dan types
//    (readAtEnd). Dan is told in a line he sees, once per request, and once a message he typed
//    has begun another request the held box is asked for once at a later turn's end (askOwed).
//    A met /goal's box still to be asked for is kept in the mod's own list (keepMet), since
//    Claude Code's record forgets a met goal once a new /goal is set.
//    What is left for Dan alone is not work still open (#3864): the tool's description says what
//    does not hold the box and asks for one line when the session holds it back (box.ts NOT_HELD,
//    HELD_SAY), and a turn end after the session recorded the last open step of a steps card asks
//    it once more whether the work is finished (askAfterCard, from manual steps' record).
//
// The box is what the tool returns, drawn as mod-kit's card, its heading in the success colour, and
// as text led by the goal wherever the card is not drawn (#2512).

const interactiveRef = { plugin: 'goal-box', key: 'interactive' } as const
const promptsRef = { plugin: 'goal-box', key: 'prompts' } as const
const shownRef = { plugin: 'goal-box', key: 'shown' } as const
const askedRef = { plugin: 'goal-box', key: 'asked' } as const
const requestAtRef = { plugin: 'goal-box', key: 'requestAt' } as const
const askedDoneRef = { plugin: 'goal-box', key: 'askedDone' } as const
// #3843, request.ts: an answer of Dan's in a picker that no work has followed yet.
const pickerRef = { plugin: 'goal-box', key: 'picker' } as const
// #3843, review.ts: the box waits for the end of turn review.
const reviewWorkRef = { plugin: 'goal-box', key: 'reviewWork' } as const
const reviewHeldRef = { plugin: 'goal-box', key: 'reviewHeld' } as const
const reviewAskedRef = { plugin: 'goal-box', key: 'reviewAsked' } as const
const reviewOwingRef = { plugin: 'goal-box', key: 'reviewOwing' } as const
const reviewOwedRef = { plugin: 'goal-box', key: 'reviewOwed' } as const
const reviewToldRef = { plugin: 'goal-box', key: 'reviewTold' } as const
const reviewUnreadRef = { plugin: 'goal-box', key: 'reviewUnread' } as const
const reviewOpenRef = { plugin: 'goal-box', key: 'reviewOpen' } as const
const reviewUnsureRef = { plugin: 'goal-box', key: 'reviewUnsure' } as const
const metKeptRef = { plugin: 'goal-box', key: 'metKept' } as const
const metDueRef = { plugin: 'goal-box', key: 'metDue' } as const
// #3770, the close this session card's own record.
const closeSeqRef = { plugin: 'goal-box', key: 'closeSeq' } as const
const closeStopRef = { plugin: 'goal-box', key: 'closeStop' } as const
const closeAnswerRef = { plugin: 'goal-box', key: 'closeAnswer' } as const
const closedRef = { plugin: 'goal-box', key: 'closed' } as const
// #3817, a steps card carried from an earlier session and still held.
const askedCarriedRef = { plugin: 'goal-box', key: 'askedCarried' } as const
const closeStrayRef = { plugin: 'goal-box', key: 'closeStray' } as const
const leftBehindRef = { plugin: 'goal-box', key: 'leftBehind' } as const
// What the card reads of the mods beside it; each may not be loaded.
const stepsCardRef = { plugin: 'manual-steps', key: 'card' } as const
// #3864: manual steps' record of a card worked through, and the newest one this mod has dealt with.
// Read as unknown, so the type check cannot see a key or a field renamed on manual steps' side:
// tests/test-goal-box-card-prompt-records.sh runs its writers into this mod's readers.
const stepsEmptiedRef = { plugin: 'manual-steps', key: 'emptied' } as const
const cardAskedRef = { plugin: 'goal-box', key: 'cardAsked' } as const
const compactQueuedRef = { plugin: 'status-bar', key: 'compactQueued' } as const
const compactFollowUpRef = { plugin: 'status-bar', key: 'compactFollowUp' } as const
const modkitHoldsRef = { plugin: 'mod-kit', key: 'holds' } as const
// The folder the session started in, where Claude Code files its transcript (#2898), kept as
// scope-modes keeps its own: set at every session start, which fires again at each fresh load of the
// mod (#1703), so a reload sets it again.
let startCwd: string | null = null
// is it live's own record of this session's merges, read here; it may not be loaded at all.
// #4197: scope modes' record of the pull requests Dan chose to leave as they are; it may not be
// loaded. tests/test-goal-box-left-open-record.sh holds this key and its reading to scope modes' own.
const leftOpenRef = { plugin: 'scope-modes', key: 'leftOpen' } as const
const owedRef = { plugin: 'is-it-live', key: 'owed' } as const
const verdictsRef = { plugin: 'is-it-live', key: 'verdicts' } as const

const msg = (err: unknown) => (err instanceof Error ? err.message : String(err))
const debug = ($: EngineInterface, text: string) => void $.ui.log(`${MOD}: ${text}`, { to: 'debug' })

// What a session id looks like; anything else never goes into a path.
const SESSION_ID = /^[A-Za-z0-9-]+$/

/**
 * This session's transcript where Claude Code keeps it by the session's id (#2898), in the folder
 * the session started in or the one it is in now, or every place it is not and every check that
 * failed. Read first, as scope-modes reads its own (#1678): the registry lists a live session as
 * ended once a session end it outlived closed its record (a resume keeping its id, before the look
 * that reopens it; any other reason, for good), and never looks a closed record's transcript up.
 */
const atIdsPath = async ($: EngineInterface): Promise<{ path: string } | { missed: string[]; failed: string[] }> => {
  const missed: string[] = []
  const failed: string[] = []
  let id: string, home: string | undefined, here: string | null
  try {
    id = await $.session.id()
    home = await $.env.get('HOME')
    here = await $.session.cwd()
  } catch (err) {
    return { missed, failed: [`this session's id or folder could not be read (${errorText(err, MOD)})`] }
  }
  if (!home) return { missed, failed: ['HOME is not set'] }
  if (!SESSION_ID.test(id)) return { missed, failed: [`this session's id is not one (${JSON.stringify(id)})`] }
  const projects = `${home}/.claude/projects`
  for (const dir of new Set([startCwd, here].filter((d): d is string => typeof d === 'string' && !!d))) {
    let places: string[]
    try {
      places = await transcriptPlaces(d => $.fs.list(d), projects, dir, id)
    } catch (err) {
      failed.push(`the folders under ${projects} could not be listed (${errorText(err, MOD)})`)
      continue
    }
    for (const p of places) {
      try {
        if (await $.fs.exists(p)) return { path: p }
        missed.push(p)
      } catch (err) {
        failed.push(`whether it is at ${p} could not be checked (${errorText(err, MOD)})`)
      }
    }
  }
  return { missed, failed }
}

/** This session's transcript, from its own record in the session registry, or why it is not there. */
const inRegistry = async ($: EngineInterface): Promise<{ path: string } | { why: string }> => {
  try {
    const list = await $.sessions.list()
    const me = list.open.find(r => r.sessionId === list.selfId)
    const ended = list.closed.find(r => r.sessionId === list.selfId)
    const named = me?.transcriptPath ?? ended?.transcriptPath
    if (named) return { path: named }
    if (me) return { why: me.transcriptUnread ?? "the session registry's search for it found nothing" }
    if (ended) return { why: 'the session registry counts this session as ended, so it did not look its transcript up' }
    return { why: 'the session registry has no record of this session' }
  } catch (err) {
    return { why: `the session registry could not be read (${errorText(err, MOD)})` }
  }
}

/**
 * This session's transcript, or why it is not known: at its id's path first, else the registry's.
 * The why names where it is not and how the registry holds the session (#2898), so a transcript
 * that cannot be found is never read as a /goal that is open.
 */
const transcriptNow = async ($: EngineInterface): Promise<{ path: string } | { why: string }> => {
  const own = await atIdsPath($)
  if ('path' in own) return own
  const reg = await inRegistry($)
  if ('path' in reg) return reg
  const notAt = own.missed.length ? [`it is not at ${own.missed.join(' or ')}, where Claude Code keeps it by this session's id`] : []
  return { why: [...notAt, ...own.failed, reg.why].join('; ') }
}

/** The goal mod-kit reads in this session's transcript; never throws, so a failure holds the box. */
const goalNow = async ($: EngineInterface): Promise<ModKitGoal> => {
  const t = await transcriptNow($)
  if ('why' in t) return { state: 'unreadable', why: t.why }
  const transcript = t.path
  try {
    return await $.modkit.goal({ transcript })
  } catch (err) {
    return { state: 'unreadable', why: errorText(err, MOD) }
  }
}

// Every pull request record in the transcript, one line per pull request: the time each was written
// blanked so the same pull request's records are one line, then sorted unique. grep exits 1 for none.
const PR_LINKS = 'set -o pipefail; grep -F -e "$1" -- "$2" | sed -E \'s/"timestamp":"[^"]*"/"timestamp":""/\' | sort -u'
const PR_MARK = '"type":"pr-link"'

const linkedNow = async ($: EngineInterface): Promise<Linked[] | { why: string }> => {
  const t = await transcriptNow($)
  if ('why' in t) return t
  const transcript = t.path
  try {
    const r = await $.process.run(['bash', '-c', PR_LINKS, 'prlinks', PR_MARK, transcript], { timeoutMs: 10_000 })
    if (r.exitCode === 1 && !r.stderr.trim()) return []
    if (r.exitCode !== 0) return { why: r.stderr.trim() || `grep exited ${r.exitCode}` }
    return linkedIn(r.stdout)
  } catch (err) {
    return { why: msg(err) }
  }
}

const ghLine = (r: GhRun) => r.stderr.trim().split('\n')[0] || `gh exited ${r.exitCode}`
const notFound = (r: GhRun) => /Could not resolve to a Repository/i.test(r.stderr)

/**
 * The pull requests Dan chose to leave as they are, from scope modes' own record (#4197). Another
 * mod's state, read as unknown and held to its shape by leftAsIsOf; scope modes not loaded, or a
 * read that fails, is no choice on record, which settles nothing.
 */
const leftNow = async ($: EngineInterface): Promise<LeftAsIs[]> => {
  try {
    return leftAsIsOf((await $.state.get(leftOpenRef as never)).value)
  } catch (err) {
    debug($, `scope modes' record of the pull requests Dan left open could not be read (${errorText(err, MOD)}), so none counts as left open`)
    return []
  }
}

/**
 * The pull requests this session touched that GitHub says are still open: `holds`, those that hold
 * the box, or why GitHub could not say; and `left`, those Dan chose to leave open on the commit they
 * are on now, which hold the box no longer (#4197).
 */
const openPrsNow = async ($: EngineInterface): Promise<{ holds: Holds; left: string[] }> => {
  const linked = await linkedNow($)
  if (!Array.isArray(linked)) return { holds: [`the pull requests this session touched could not be read (${linked.why}), so whether one is still open is not known`], left: [] }
  const byRepo = new Map<string, number[]>()
  for (const l of linked) byRepo.set(l.repo, [...(byRepo.get(l.repo) ?? []), l.pr])
  const home = await $.env.get('HOME')
  if (!home) return { holds: ["HOME is not set, so the GitHub allowance floor's library cannot be found and whether this session's pull requests are still open is not known"], left: [] }
  // One run of the GitHub allowance floor for every repository's read: a stop on one holds the rest.
  const viaFloor = throughAllowance(allowanceRun(allowanceLib(home), 'goal-box', await $.clock.now()), (argv: string[], env?: Record<string, string>, stdin?: string) =>
    $.process.run(argv, { timeoutMs: 20_000, ...(env ? { env } : {}), ...(stdin !== undefined ? { stdin } : {}) }))
  const holds: Holds = []
  const left: string[] = []
  const choices = await leftNow($)
  for (const [repo, prs] of byRepo) {
    const named = prs.map(n => `#${n}`).join(', ')
    let open: OpenPr[]
    try {
      // As each account gh is logged in to: Dan's work repositories are visible only to his work account.
      const r = await askAnyAccount(viaFloor, ['pr', 'list', '--repo', repo, '--state', 'open', '--json', 'number,headRefOid', '--limit', '1000'], notFound)
      if (!('stdout' in r)) {
        holds.push(`could not ask GitHub whether ${repo}'s pull requests ${named} are still open (${ghLine(r.failures.find(f => !notFound(f)) ?? (r.failures[0] as GhRun))})`)
        continue
      }
      open = openPrsOf(JSON.parse(r.stdout) as unknown)
    } catch (err) {
      holds.push(`could not ask GitHub whether ${repo}'s pull requests ${named} are still open (${msg(err)})`)
      continue
    }
    for (const n of prs) {
      const pr = open.find(o => o.number === n)
      if (!pr) continue
      const says = openPrSays(repo, pr, choices)
      if ('left' in says) left.push(says.left)
      else holds.push(says.hold)
    }
  }
  return { holds, left }
}

/** The session's agents as Claude Code lists them, or why they could not be listed. */
const agentsNow = async ($: EngineInterface): Promise<Reading<unknown>> => {
  try {
    return { value: await $.agent.list() }
  } catch (err) {
    return { unread: msg(err) }
  }
}

/**
 * What holds the box (#1563, #1818): the box's kinds in mod-kit's one list of what is in flight
 * (hooks/mod-kit/inflight.ts, #3770), so the agents it counts are the ones every other reader
 * counts: the session's own still working, never one a plugin started.
 */
const boxHolds = async ($: EngineInterface): Promise<Holds> =>
  inflightHolds({ agents: await agentsNow($), merges: { value: await mergeHoldsNow($) }, prs: { value: (await openPrsNow($)).holds } }, BOX_KINDS).map(h => h.text)

/**
 * A background merge, asked of GitHub by the box itself (#1818): is it live asks again only at a turn
 * end, so its record can still say waiting after `gh pr view` says MERGED. Asked through mod-kit's
 * one check of whether a pull request merged (hooks/mod-kit/prmerged.ts, #1991), the one is it live's
 * turn end asks through too: as each account, by the repository is it live read (else in the folder
 * the helper ran in), confirmed only when GitHub says MERGED for that number with a link naming that
 * repository.
 */
const confirmMerge = ($: EngineInterface, o: { pr: number; repo?: string; cwd?: string }): Promise<Confirmed[string]> =>
  askPr(
    {
      run: async (argv, init) => {
        const r = await $.process.run(argv, { timeoutMs: 20_000, ...init })
        return { exitCode: r.exitCode, stdout: r.stdout, stderr: r.stderr }
      },
      linkRepo: async link => $.modkit.linkRepo({ link }),
      describe: err => errorText(err, MOD),
    },
    o,
  )

const mergeHoldsNow = async ($: EngineInterface): Promise<Holds> => {
  const facts = mergeFactsOf((await $.state.get(owedRef)).value as unknown, (await $.state.get(verdictsRef)).value as unknown)
  if ('why' in facts) return [`is it live's record of this session's merges could not be read (${facts.why}), so whether a merge or deploy is settled is not known`]
  const confirmed: Confirmed = {}
  for (const o of facts.owed) {
    if (o.how !== 'waiting' || waitKey(o) in confirmed) continue
    confirmed[waitKey(o)] = await confirmMerge($, o)
  }
  return mergeHolds(facts, confirmed)
}

/**
 * Records the box as shown unless a box with this key, or any box since Dan's last request, already
 * was: read, judged and written with the version read, again on a miss, so two calls at once show one.
 */
const claim = async ($: EngineInterface, entry: GoalBoxShown): Promise<boolean> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(shownRef)
    const list = held.value ?? []
    if (taken(list, entry)) return false
    if ((await $.state.set(shownRef, [...list, entry], { ifVersion: held.version })).isSet) return true
  }
  return false
}

/** Whether a box with this key, or any box since Dan's last request, is on the list: the claim's own test. */
const taken = (list: GoalBoxShown[], entry: Pick<GoalBoxShown, 'key' | 'kind' | 'prompts'>): boolean => {
  const last = list[list.length - 1]
  return list.some(s => s.key === entry.key) || (entry.kind === 'request' && last !== undefined && entry.prompts <= last.prompts)
}

/** Marks a met goal as asked about; false when it already was, or its box already shown. */
const markAsked = async ($: EngineInterface, id: string): Promise<boolean> => {
  if (((await $.state.get(shownRef)).value ?? []).some(s => s.key === `goal:${id}`)) return false
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(askedRef)
    const list = held.value ?? []
    if (list.includes(id)) return false
    if ((await $.state.set(askedRef, [...list, id], { ifVersion: held.version })).isSet) return true
  }
  return false
}

/** Takes a met goal off the asked list, so the next turn end asks for its box again (L368). */
const unmarkAsked = async ($: EngineInterface, id: string): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(askedRef)
    const list = held.value ?? []
    if (!list.includes(id)) return
    if ((await $.state.set(askedRef, list.filter(x => x !== id), { ifVersion: held.version })).isSet) return
  }
}

// ---- The one way out (#3843) ----
// A prompt of this mod that asks for the box starts a turn whose call would show it, and the box
// itself is a call's result. Both go out through `leave` and nowhere else, so whether an end of
// turn review is handed over and not answered is weighed in one place for all of them. The prompt
// asking for carried steps to be checked (#3817) asks for no box and leaves here all the same:
// the mod has one send, so that prompt too waits while a review stands unanswered.
// tests/test-goal-box-one-way-out.sh scans the mod for the spellings of a send and of a showing
// it lists, and fails on one outside this function. A spelling it does not list passes it, and
// what a site inside this function does is held by the mod's own tests, never by that scan.

/**
 * A prompt that asks for the box, due at the end of a turn of the main conversation; or the one
 * that asks for carried steps to be checked, due a quiet period after that end.
 */
type BoxPrompt = {
  /** The turn.complete event it is due at or after, which the record is read once for (readAtEnd). */
  end: object
  /** Whether this turn's end can send anything: not where the turn did not end with an answer. */
  sends: boolean
  id: string
  what: string
  text: string
  /** What a review found unanswered spends of this prompt; `why` is that finding, for the debug log. */
  held?: (why: string) => Promise<void>
  /** What else must hold before it is sent, weighed only once the review has been. */
  ready?: () => Promise<boolean>
  /** Claims the send, so two turn ends at once send one. */
  claim: () => Promise<boolean>
  /**
   * What the prompt asks about, set only by one that asks for no box. Dan is then not told the box
   * is waiting when a review holds it, since the caller says what waits, and a prompt sent over a
   * record that could not be read is said to be about this.
   */
  about?: string
}
/** A call for the box that every other rule would show. */
type BoxCall = { entry: GoalBoxShown; shown: GoalBoxShown[]; toolUseId: string; goal: string; shipped: string[] }
/** `held` by the review, `waits` for a later turn end, `lost` the claim to another turn end, or why it did not enter. */
type PromptLeft = 'held' | 'waits' | 'lost' | 'sent' | { failed: string }
type BoxLeft = { deny: string } | { result: string; text: string; context: string[] }

const UNANSWERED = 'an end of turn review was handed over this turn and Dan has not answered it'
const UNANSWERED_EARLIER = 'an end of turn review handed over in an earlier turn was left unanswered and Dan has not typed since'

/**
 * Sends a prompt that asks for the box, or shows the box.
 *
 * A call: the record is read as the call is made, with whether this turn's review is still to
 * come and whether a review an earlier turn's end found unanswered still stands (reviewNow).
 * Held, it is refused in words the session can act on and remembered for the request, so the box
 * is asked for after Dan's next message, and a met /goal's box refused so is named as the one the
 * next call shows (noteDue); otherwise the box is claimed, drawn and returned.
 *
 * A prompt: what the turn ends since Dan's last typed message found of the review is asked first
 * (readAtEnd), before anything else is weighed, since a review can be found only at the end of
 * its own turn. While one found unanswered stands, nothing is sent: the prompt is spent or left
 * waiting as its `held` says, and Dan is told in the one line. Every prompt is held so until he
 * types, the prompt for a met /goal like any for a request's box. Sent, the reload of goal-box is held back until the
 * prompt has entered (#2132: it waits until the session is idle, and a reload in that time would
 * drop it), for at most mod-kit's hour, and a record that could not be read at a turn's end since
 * he last typed is said where Dan sees it, once.
 */
async function leave($: EngineInterface, q: BoxPrompt): Promise<PromptLeft>
async function leave($: EngineInterface, q: BoxCall): Promise<BoxLeft>
async function leave($: EngineInterface, q: BoxPrompt | BoxCall): Promise<PromptLeft | BoxLeft> {
  if ('entry' in q) {
    const prompts = q.entry.prompts
    // One the claim below would refuse anyway is left to it, so "already shown" is never said as "waiting".
    const review = taken(q.shown, q.entry) ? null : await reviewNow($, prompts)
    if (review && 'hold' in review) {
      await noteReviewHeld($, prompts)
      await noteOwing($, prompts)
      // A met /goal's box refused here stays the one the next call shows. Its prompt may be out
      // already, which takes it off the kept list, and Claude Code's record forgets it at a new
      // /goal, so the call the later ask starts would show the newer goal's box in its place.
      if (q.entry.kind === 'goal') await noteDue($, { id: q.entry.key.slice('goal:'.length), condition: q.goal })
      // Held until he types, this box has no review of this turn for him to answer and may have
      // no prompt left to be held back at the turn's end, so he is told as it is refused.
      if (review.untilTyped) await tellWaiting($)
      return { deny: review.hold }
    }
    // Said in the words of what is known of a picker Dan answered since (request.ts).
    if (!(await claim($, q.entry))) return { deny: alreadyShownText((await $.state.get(pickerRef)).value) }
    const context = ['The Goal accomplished box is shown to Dan above. Do not repeat it in your reply.']
    if (review) {
      // A reading that failed never holds the box and is never passed over in silence: said to Dan,
      // to the session, and kept for the close card's reasons file, where a later session can read it.
      // The box is claimed by now, so nothing here may stop it being drawn: a note that cannot be
      // kept is said and passed over.
      const said = shownUnreadText(review.unread)
      context.push(said)
      $.ui.log(said)
      try {
        await $.state.set(reviewUnreadRef, { prompts, text: said })
      } catch (err) {
        $.ui.log(`That the Goal accomplished box was shown without waiting could not be kept for the close card's reasons file (${errorText(err, MOD)}).`)
      }
    }
    const text = boxText(q.goal, q.shipped)
    try {
      await $.modkit.card(cardOf(q.toolUseId, q.goal, q.shipped))
    } catch (err) {
      // The text below is the box where the card is not drawn: still shown, never lost.
      debug($, `the card could not be drawn (${errorText(err, MOD)}), so the box is shown as text`)
    }
    return { result: text, text, context }
  }
  await readAtEnd($, q.end)
  const open = (await $.state.get(reviewOpenRef)).value
  if (open?.now === true || open?.earlier === true) {
    await q.held?.(open?.now === true ? UNANSWERED : UNANSWERED_EARLIER)
    // The line Dan is told says the box is waiting, which is not so for a prompt that asks for none.
    if (q.about !== undefined) return 'held'
    await tellWaiting($)
    return 'held'
  }
  if (!q.sends) return 'waits'
  if (q.ready && !(await q.ready())) return 'waits'
  if (!(await q.claim())) return 'lost'
  let failed: string | undefined
  try {
    const held = {
      mod: MOD,
      id: q.id,
      what: q.what,
      ms: HOLD_MAX_MS,
      hold: (input: { mod: string; id: string; what: string; ms: number }) => $.modkit.hold(input),
      release: (input: { mod: string; id: string }) => $.modkit.release(input),
      log: (line: string) => $.ui.log(line, { to: 'debug' }),
    }
    const sent = await whileHeld(held, () => $.prompt.submit({ text: q.text }))
    if (sent.drop !== undefined) failed = sent.drop || 'the prompt was dropped'
  } catch (err) {
    failed = msg(err)
  }
  if (failed !== undefined) return { failed }
  // Said once for a reading that failed: the next prompt sent would only repeat it.
  const unsure = (await $.state.get(reviewUnsureRef)).value
  if (unsure) {
    $.ui.log(promptedUnreadText(unsure, q.about))
    await $.state.set(reviewUnsureRef, null)
  }
  return 'sent'
}

/**
 * What one of a turn end's prompts about the box came to: it entered, it was tried and did not
 * enter, or there was nothing to send. One that did not enter is tried again at the next turn end,
 * so the prompt about a steps card is not sent behind it: that would be two prompts for one call.
 */
type AskOutcome = 'sent' | 'failed' | 'none'

/**
 * #2523: with no /goal, asks the session once per request of Dan's (a message he typed, or since
 * #3843 work he picked in a picker) whether the work is finished, when an is it live card was made
 * since his last message, no box was shown for the request, and nothing holds the box. The card must
 * also be later than the last box shown: `requestAt` is his last typed message and does not move
 * when picked work begins, so without that a card the first box already covered would ask again for
 * picked work that shipped nothing (#3843; moving `requestAt` instead would lose the question for
 * work that shipped before a picker answered mid turn).
 * Claimed before it is sent, so two turn ends at once ask once, and released when it did not enter,
 * so a passing failure is asked again at the next turn end (L368).
 * A review found unanswered spends the request's question unsent and leaves its box owing (leave).
 * `sends` is false at a turn's end that sends nothing: the question is still weighed against the
 * review there, and nothing goes out.
 */
const askIfDone = async ($: EngineInterface, end: object, sends: boolean): Promise<AskOutcome> => {
  const since = (await $.state.get(requestAtRef)).value
  if (since === undefined) return 'none'
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  const asked = await $.state.get(askedDoneRef)
  if (asked.value !== undefined && asked.value >= prompts) return 'none'
  const facts = mergeFactsOf((await $.state.get(owedRef)).value as unknown, (await $.state.get(verdictsRef)).value as unknown)
  if ('why' in facts) {
    debug($, `is it live's record could not be read (${facts.why}), so whether work shipped since Dan's last message is not known and the session was not asked about the box`)
    return 'none'
  }
  const shown = (await $.state.get(shownRef)).value ?? []
  if (shown.some(s => s.prompts >= prompts)) return 'none'
  if (!cardedSince(facts.verdicts, since, Math.max(-Infinity, ...shown.map(s => s.at)))) return 'none'
  const claimed = async () => (await $.state.set(askedDoneRef, prompts, { ifVersion: asked.version })).isSet
  const left = await leave($, {
    end,
    sends,
    id: 'ask-done',
    what: 'the prompt asking whether the work is finished',
    text: askDoneText(),
    held: async why => {
      if (!(await claimed())) return
      debug($, `${why}, so the session is not asked whether the work is finished for this request`)
      await noteOwing($, prompts)
    },
    ready: async () => !(await boxHolds($)).length,
    claim: claimed,
  })
  if (left === 'sent') return 'sent'
  if (typeof left === 'string') return 'none'
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(askedDoneRef)
    if (held.value !== prompts) break
    if ((await $.state.set(askedDoneRef, asked.value ?? -1, { ifVersion: held.version })).isSet) break
  }
  $.ui.log(`Work shipped since Dan's last message, but the session could not be asked whether the work is finished (${left.failed}); it is asked again at the next turn end.`)
  return 'failed'
}

// ---- The steps card worked through (#3864) ----

/** Manual steps' record of a card worked through, read and held to its shape; null where there is none to act on, said in the debug log where it cannot be read. */
const emptiedNow = async ($: EngineInterface): Promise<Emptied | null> => {
  const emptied = emptiedOf((await $.state.get(stepsEmptiedRef as never)).value as unknown)
  if (emptied !== null && 'why' in emptied) {
    debug($, `manual steps' record that the steps card emptied could not be read (${emptied.why}), so the session is not asked about the Goal accomplished box for it`)
    return null
  }
  return emptied
}

/**
 * Marks manual steps' newest record of a card worked through as dealt with, so no later turn end
 * asks about it. False when it already was, or another turn end marked it first.
 */
const spendCard = async ($: EngineInterface, emptied: Emptied): Promise<boolean> => {
  const asked = await $.state.get(cardAskedRef)
  if (asked.value !== undefined && asked.value >= emptied.at) return false
  return (await $.state.set(cardAskedRef, emptied.at, { ifVersion: asked.version })).isSet
}

/** The same, where another prompt about the box was sent at this turn end and stands in for the card's. */
const spendCardNow = async ($: EngineInterface): Promise<void> => {
  const emptied = await emptiedNow($)
  if (emptied) await spendCard($, emptied)
}

/**
 * #3864: with no /goal, asks the session once whether the work is finished when it has recorded the
 * last open step of a steps card. The end of turn review asks while the card's steps are still
 * open, and nothing asked again once Dan had done them. Once for each record manual steps keeps.
 *
 * Passed over for good, with nothing sent: a card none of whose steps was done in this session (all
 * taken off undone, or all another session's), since nothing was finished by it; one that emptied
 * before Dan asked this session for anything; one whose request already has its box; and one that
 * emptied before his latest message or before the newest box shown, so a record that waited is
 * never asked about under a later request.
 * Left for a later turn end: a card that emptied while a met /goal's box is still to be shown,
 * since the call this prompt asks for would show that goal's box (metOwed); one followed by a card
 * that has a step open now or cannot be read; and one that emptied while something the box refuses
 * for is in flight. All three are weighed before the review, so a record waiting on one of them
 * is not spent by a review found unanswered and nothing is said of it.
 * It leaves like every prompt for the box (leave): a review found unanswered since Dan last typed
 * spends the record unsent and leaves the request's box owing, as it does for the question about
 * shipped work, and he is told in the one line. A review of this turn that was handed over after
 * the card emptied, and is not left unanswered, also spends the record unsent: it asked for the
 * box with the card gone, and asking again at the same turn's end gets its one line said twice.
 * Claimed before it is sent, so two turn ends at once ask once, and released when the prompt did
 * not enter, so a passing failure is asked again at the next turn end (L368).
 * `sends` is false at a turn's end that sends nothing: the record is still weighed against the
 * review there, and nothing goes out.
 */
const askAfterCard = async ($: EngineInterface, end: object, sends: boolean, goal: ModKitGoal): Promise<void> => {
  const emptied = await emptiedNow($)
  if (!emptied) return
  const asked = await $.state.get(cardAskedRef)
  if (asked.value !== undefined && asked.value >= emptied.at) return
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  const shown = (await $.state.get(shownRef)).value ?? []
  const since = (await $.state.get(requestAtRef)).value
  // The last two tie a record that waited to the request it emptied under: his message since is a
  // new request, and a box shown since covered the card, whatever he has picked in a picker after.
  const passed = emptied.done < 1
    ? 'no step on the steps card that emptied was done in this session'
    : prompts < 1
      ? 'the steps card emptied before Dan asked this session for anything'
      : shown.some(s => s.prompts >= prompts)
        ? "the Goal accomplished box was already shown for Dan's latest request when the steps card emptied"
        : since !== undefined && emptied.at < since
          ? "the steps card emptied before Dan's latest message"
          : shown.some(s => s.at >= emptied.at)
            ? 'a Goal accomplished box was shown after the steps card emptied'
            : undefined
  if (passed !== undefined) {
    if (await spendCard($, emptied)) debug($, `${passed}, so the session is not asked about the Goal accomplished box`)
    return
  }
  if (await metOwed($, goal)) return
  // The prompt says every step on the card has been recorded, so the card is read as it is now.
  // Before what is in flight, which asks GitHub: a record waiting on an open step costs one read.
  const open = openStepsOf((await $.state.get(stepsCardRef as never)).value as unknown)
  if (typeof open !== 'number') return debug($, `the manual steps card could not be read (${open.why}), so whether a step on it is still open is not known and the session is not asked about the Goal accomplished box`)
  if (open > 0) return
  if ((await boxHolds($)).length) return
  const claimed = async () => (await $.state.set(cardAskedRef, emptied.at, { ifVersion: asked.version })).isSet
  const left = await leave($, {
    end,
    sends,
    id: 'ask-after-card',
    what: 'the prompt asking about the Goal accomplished box now the steps card has emptied',
    text: askCardText(),
    held: async why => {
      if (!(await claimed())) return
      debug($, `${why}, so the session is not asked about the Goal accomplished box now the steps card has emptied`)
      await noteOwing($, prompts)
    },
    claim: async () => {
      if (!(await claimed())) return false
      const read = await readAtEnd($, end)
      if (!('state' in read) || read.handedAt === undefined || read.handedAt <= emptied.at) return true
      debug($, 'an end of turn review handed over after the steps card emptied has asked about the Goal accomplished box already, so the session is not asked again')
      return false
    },
  })
  if (typeof left === 'string') return
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(cardAskedRef)
    if (held.value !== emptied.at) break
    if ((await $.state.set(cardAskedRef, asked.value ?? -1, { ifVersion: held.version })).isSet) break
  }
  $.ui.log(`The last step on the steps card was recorded, but the session could not be asked about the Goal accomplished box (${left.failed}); it is asked again at the next turn end.`)
}

// ---- A picker answer followed by work (#3843) ----
// The rule and its words are request.ts; this is where the session's events are read.

/** Counts one more request of Dan's. */
const bumpPrompts = async ($: EngineInterface): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(promptsRef)
    if ((await $.state.set(promptsRef, (held.value ?? 0) + 1, { ifVersion: held.version })).isSet) return
  }
}

// What the review's test said of each tool name since this session started or the mod was loaded:
// yes and no only, never a run that could not be read. The test reads nothing but the name, so one
// run a name is enough, where a run for every call would put a process start on each of them.
const workSaid = new Map<string, boolean>()
// A run that could not be read, by tool name, under the turn's count it was made in (closeSeq, which
// every turn start and message moves). It is not made again for that name until the count moves:
// each run holds a call's result back for up to WORK_TEST_MS, and before the review of pull request
// 3852 a test that could not be run was run again on every call while an answer waited. Kept as
// unread, never as a yes or a no. Calls that land at once may each make the run.
const workUnread = new Map<string, { seq: number; why: string }>()

/** The end of turn review's own test of one tool name, run from its file (request.ts); never throws. */
const changesSomething = async ($: EngineInterface, tool: string): Promise<WorkRead> => {
  const known = workSaid.get(tool)
  if (known !== undefined) return { changes: known }
  let seq = 0
  try {
    seq = (await $.state.get(closeSeqRef)).value ?? 0
    const failed = workUnread.get(tool)
    if (failed?.seq === seq) return { unread: failed.why }
    const home = await $.env.get('HOME')
    if (!home) return { unread: "HOME is not set, so the end of turn review's test cannot be found" }
    const read = workRead(await $.process.run(workTestArgv(home, tool), { timeoutMs: WORK_TEST_MS }))
    if ('changes' in read) workSaid.set(tool, read.changes)
    else workUnread.set(tool, { seq, why: read.unread })
    return read
  } catch (err) {
    const why = errorText(err, MOD)
    workUnread.set(tool, { seq, why })
    return { unread: why }
  }
}

/** The answered picker counted as a request of Dan's, once: two calls at once count it once. */
const pickedWorkBegan = async ($: EngineInterface): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(pickerRef)
    if (!held.value) return
    if ((await $.state.set(pickerRef, null, { ifVersion: held.version })).isSet) return bumpPrompts($)
  }
}

/**
 * The main conversation's turn has ended, however it ended: an answer of Dan's that nothing is known
 * to have followed stops waiting (the review of pull request 3852). His rule is that the session goes
 * on to change something after his answer, and the turn after can be one he did not start (a prompt
 * a mod sends, a wake up, a job's notice), whose work he never picked. One whose following work
 * could not be read stops waiting too, said in the debug log. Never throws: the rest of the turn's
 * end does not depend on it.
 */
const pickerTurnEnded = async ($: EngineInterface): Promise<void> => {
  try {
    const held = (await $.state.get(pickerRef)).value
    if (!held) return
    await $.state.set(pickerRef, null)
    debug($, held.unread === undefined ? 'the turn Dan answered a picker in has ended with nothing changed after his answer, so his answer no longer waits for work' : `the turn Dan answered a picker in has ended, and whether anything was changed after his answer could not be read (${held.unread}), so his answer no longer waits and no box is owed for it`)
  } catch (err) {
    debug($, `an answer of Dan's still waiting at the turn's end could not be dropped (${errorText(err, MOD)}), so work in a later turn may be counted as work he picked`)
  }
}

/**
 * A picker that came back uncounted says why in the debug log, so a box that does not show again
 * after it can be traced, in two cases (request.ts, pickerCame). #3321: Dan could not have read it
 * whole. #3843: it came back with no answer in a shape this mod reads, and not in one of the three
 * ways this mod knows a picker ends unanswered. That second line names the keys the result held
 * and nothing under them, never a word he was asked or answered. It is how a change in what Claude
 * Code hands a hook would show at the first real picker, where the refusal's words alone read as an
 * ordinary day. A picker he dismissed, one that failed and one that closed while he was away say
 * nothing.
 */
const sayNoAnswer = ($: EngineInterface, r: unknown, call: unknown): void => {
  const came = pickerCame(r, call)
  if (came.how === 'unread') debug($, `a picker was asked that Dan could not have read whole (${came.why}), so the answer that came back is not counted as an answer of his and no picked work begins from it`)
  if (came.how === 'shape') debug($, `a picker came back with no answer of Dan's in a shape this mod reads (${came.holds}), and not as one he dismissed, one that failed or one that closed while he was away, so it is not counted as an answer of his and no picked work begins from it; if he did answer it, what Claude Code hands this mod for a picker is no longer what it reads`)
}

/** Says on the waiting answer why work after it could not be told, for the refusal that reads it. */
const pickerUnread = async ($: EngineInterface, why: string): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(pickerRef)
    if (!held.value) return
    if ((await $.state.set(pickerRef, { unread: why }, { ifVersion: held.version })).isSet) return
  }
}

/**
 * A tool call of the main conversation that ran, once it has come back, while Dan has answered a
 * picker that no work has followed: a tool the review's test counts is that work, and his answer
 * becomes a new request. Read only while an answer is waiting, so no other call pays for the test.
 */
const noteCall = async ($: EngineInterface, tool: string): Promise<void> => {
  if (!(await $.state.get(pickerRef)).value) return
  const read = await changesSomething($, tool)
  if ('unread' in read) {
    debug($, `whether ${tool} can change something could not be read (${read.unread}), so it is not counted as work after the picker Dan answered`)
    return pickerUnread($, read.unread)
  }
  if (read.changes) await pickedWorkBegan($)
}

// ---- The box waits for the end of turn review (#3843) ----
// The rule and its words are review.ts; this is where the session's events and the record are read.

/**
 * A tool call of the main conversation, as it arrives: a tool the review's test counts makes this a
 * turn whose end of turn review is to come, whatever becomes of the call, since the review hooks
 * count the tool's name in the transcript and never ask how the call ended. Kept under the turn's
 * count (closeSeq, which every turn start and message moves), so it ends with the turn. Once a turn
 * is known to have changed something nothing more is read, and a test that could not be run is kept
 * as that, never as a turn that changed nothing. Never throws: it only watches.
 */
const noteTurnWork = async ($: EngineInterface, tool: string): Promise<void> => {
  try {
    for (let i = 0; i < 10; i++) {
      const seq = (await $.state.get(closeSeqRef)).value ?? 0
      const held = await $.state.get(reviewWorkRef)
      if (held.value?.seq === seq && held.value.worked) return
      // One failed run a turn: a test that cannot be run is not run again on every call of the turn.
      // A name the test has already answered yes for costs no run, so it still makes this a turn
      // that changed something: one run that failed must not switch the hold off for every later
      // call of the turn whose answer is already known.
      const failed = held.value?.seq === seq && held.value.unread !== undefined
      if (failed && workSaid.get(tool) !== true) return
      const read: WorkRead = failed ? { changes: true } : await changesSomething($, tool)
      if ('changes' in read && !read.changes) return
      const next = 'changes' in read ? { seq, worked: true } : { seq, worked: false, unread: read.unread }
      if ((await $.state.set(reviewWorkRef, next, { ifVersion: held.version })).isSet) return
    }
  } catch (err) {
    debug($, `whether ${tool} makes this a turn with an end of turn review to come could not be recorded (${errorText(err, MOD)})`)
  }
}

/** Scope modes' one sleep predicate; scope modes not loaded, or a predicate that fails, is awake. */
const asleepNow = async ($: EngineInterface): Promise<boolean> => {
  try {
    return (await ($ as unknown as { scopeModes: { isAsleep: () => Promise<boolean> } }).scopeModes.isAsleep()) === true
  } catch (err) {
    if (missingOf(err)?.noun !== 'scopeModes') debug($, `whether Dan is asleep could not be read (${errorText(err, MOD)}), so the box waits for the end of turn review as if he were awake`)
    return false
  }
}

/**
 * What the review's record says of this turn, read by its one owner for this session's transcript,
 * with the last step's command for that transcript; or null where no review can be handed over:
 * with the hooks' switch file beside this conversation's transcript they are off for it and the
 * record is not asked, and while Dan is asleep they stand down, so nothing is held for a review
 * still to come. A review already handed over this turn and not answered is a question still open
 * whenever sleep mode began, so the record is asked while he is asleep too, and that one reading
 * holds as it does while he is awake. A switch that cannot be checked is
 * taken as not set: the box then waits as usual, and the message at the turn's end covers a review
 * that never comes. Both places that ask the record ask it here: a call for the box (reviewNow),
 * and every turn's end of the main conversation (readAtEnd). `asleep` says the reading was taken
 * while he is asleep, where a review left unanswered in an earlier turn holds no call.
 */
const recordNow = async ($: EngineInterface): Promise<{ read: ReviewRead; command: string; asleep: boolean } | null> => {
  const asleep = await asleepNow($)
  const t = await transcriptNow($)
  if (asleep && 'why' in t) return null
  if ('why' in t) return { read: { unread: `this session's transcript, which it is kept beside, was not found: ${t.why}` }, command: '', asleep }
  try {
    if (await $.fs.exists(`${t.path}${REVIEWS_OFF_SUFFIX}`)) return null
  } catch (err) {
    debug($, `whether the end of turn reviews are switched off for this conversation could not be checked (${errorText(err, MOD)}), so the box waits for a review as if they were on`)
  }
  let read: ReviewRead
  try {
    const home = await $.env.get('HOME')
    read = home ? reviewRead(await $.process.run(reviewStateArgv(home, t.path), { timeoutMs: REVIEW_STATE_MS })) : { unread: "HOME is not set, so the record's reader cannot be found" }
  } catch (err) {
    read = { unread: errorText(err, MOD) }
  }
  if (asleep && !('state' in read && read.state === 'handed')) return null
  return { read, command: answeredCommand(t.path), asleep }
}

/**
 * Whether the end of turn review holds a box that would otherwise show (review.ts), for a call made
 * under this count of Dan's requests.
 */
const reviewNow = async ($: EngineInterface, prompts: number): Promise<ReviewWait> => {
  const record = await recordNow($)
  if (!record) return null
  const seq = (await $.state.get(closeSeqRef)).value ?? 0
  const work = (await $.state.get(reviewWorkRef)).value
  const spent = (await $.state.get(reviewAskedRef)).value
  // A review found unanswered since Dan last typed holds the request's one message too (leave),
  // so a refusal made while it stands must not promise that message. And one of a turn that has
  // passed holds a call made in a later turn, which no prompt of the mod asked for, until he
  // types, whatever that later turn's own review comes to. Not while he is asleep: there the one
  // reading that holds is a review handed over in the turn of the call, and its refusal tells the
  // session to call again once it is answered, which must then show the box.
  const open = (await $.state.get(reviewOpenRef)).value
  const stands = open?.now === true || open?.earlier === true
  const earlier = !record.asleep && open?.earlier === true
  return reviewWait({ read: record.read, work: work?.seq === seq ? work : undefined, command: record.command, spent: (spent !== undefined && spent >= prompts) || stands, stands, earlier })
}

/**
 * What a turn's end finds of the review, kept until Dan types. The record ends with its turn: the
 * next prompt of any origin makes it read none. And a prompt of this mod about the box can fall
 * due in a later turn nobody typed to start (a card made there, a call refused there), where the
 * call it asks for would show the box behind the review nobody answered. So the record is read at
 * every turn's end of the main conversation, whatever is waiting there and however the turn
 * ended, once for each end (`end` is the turn.complete event: asked again for the same event, the
 * one read answers).
 *
 * A review found handed over and not answered is kept as `now` while its turn is still the
 * current one, where a later end of that turn can still find it answered, and as `earlier` once
 * another turn has begun (reviewTurnPassed) or the record reads none, after which nothing on
 * record can answer it. No review can be handed over where the reviews are switched off or have
 * stood down (recordNow gives null), which is read as none. A record that cannot be read changes
 * nothing kept, since a box that never shows is the worse fault, and is itself kept, so the first
 * prompt sent before he next types is said to have gone out without knowing (leave). A later end
 * that reads cleanly does not end it: that reading is of its own turn, and whether the turn whose
 * record could not be read left a review unanswered stays unknown.
 *
 * A reading that comes back after a message he typed is dropped: his message ends what a turn
 * before it left, and the reading is of such a turn.
 *
 * The reading itself is handed back, for the one prompt that asks when this turn's review was
 * handed over (askAfterCard, #3864). Nothing else may judge by it: what holds a prompt is what is
 * kept, which leave reads.
 */
const ENDS = new WeakMap<object, Promise<ReviewRead>>()
const readAtEnd = ($: EngineInterface, end: object): Promise<ReviewRead> => {
  let read = ENDS.get(end)
  if (!read) ENDS.set(end, (read = keepEnd($)))
  return read
}
const keepEnd = async ($: EngineInterface): Promise<ReviewRead> => {
  const typed = (await $.state.get(requestAtRef)).value
  const read: ReviewRead = (await recordNow($))?.read ?? { state: 'none' }
  await keepRead($, typed, read)
  return read
}
const keepRead = async ($: EngineInterface, typed: number | undefined, read: ReviewRead): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(reviewOpenRef)
    if ((await $.state.get(requestAtRef)).value !== typed) return
    if ('unread' in read) {
      await $.state.set(reviewUnsureRef, read.unread)
      return
    }
    const was = held.value ?? { earlier: false, now: false }
    const next = read.state === 'handed' ? { earlier: was.earlier, now: true } : read.state === 'answered' ? { earlier: was.earlier, now: false } : { earlier: was.earlier || was.now, now: false }
    if (next.earlier === was.earlier && next.now === was.now) return
    if ((await $.state.set(reviewOpenRef, next.earlier || next.now ? next : null, { ifVersion: held.version })).isSet) return
  }
  debug($, "what this turn's end found of the end of turn review could not be kept, so a prompt about the box that falls due before Dan types is not held by it")
}

/** Another turn has begun, so a review found unanswered at the last turn's end can no longer be answered on record. */
const reviewTurnPassed = async ($: EngineInterface): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(reviewOpenRef)
    if (!held.value?.now) return
    if ((await $.state.set(reviewOpenRef, { earlier: true, now: false }, { ifVersion: held.version })).isSet) return
  }
}

/** Remembers that a call was refused until the review was answered, under the request it was made in. */
const noteReviewHeld = async ($: EngineInterface, prompts: number): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(reviewHeldRef)
    if (typeof held.value === 'number' && held.value >= prompts) return
    if ((await $.state.set(reviewHeldRef, prompts, { ifVersion: held.version })).isSet) return
  }
}

// ---- A held box is never lost with nobody told (#3843) ----
// A box held for the review and never shown has two ways back. While the request lasts: the review
// answered and the call made again, or the one message at a turn's end. Once a message Dan typed has
// begun another request: one prompt at a later turn's end (askOwed). And where a prompt was held
// back over an unanswered review, Dan is told so in a line he sees, once per request.

/**
 * Remembers that this request's box is held for the review with no prompt asking for it sent since:
 * a call was refused, or the question about shipped work was given up at a turn's end with no call
 * refused. The one message, or the later ask, once sent clears it.
 */
const noteOwing = async ($: EngineInterface, prompts: number | null): Promise<void> => {
  try {
    await $.state.set(reviewOwingRef, prompts)
  } catch (err) {
    debug($, `that a box is held for the review could not be kept (${errorText(err, MOD)}), so it may not be asked for after Dan's next message`)
  }
}

/**
 * Names the met /goal whose box the next call shows, ahead of every other met goal's (the box's
 * own hook): one whose call was refused for the review. Never throws: a name that cannot be kept
 * is said in the debug log, and the refusal goes on.
 */
const noteDue = async ($: EngineInterface, met: { id: string; condition: string }): Promise<void> => {
  try {
    await $.state.set(metDueRef, met)
  } catch (err) {
    debug($, `which met /goal's box the next call shows could not be kept (${errorText(err, MOD)}), so the call asked for after Dan's next message may show another met goal's box`)
  }
}

/**
 * Keeps the met /goal that Claude Code's record names in this mod's own list, until its box has
 * been shown. That record forgets a met goal once a new /goal is set, so a box whose prompt had
 * not gone out by then (held for the review, or still waiting its turn) would be asked for by
 * nothing, and the call for it would show the newer goal's box under the newer condition. What
 * is still to be asked for is the list less what `asked` holds, which every reader takes off
 * (metWaiting, and the box's own hook): an entry is not dropped when its prompt is claimed, since
 * a prompt that did not enter is released and asked again. Never throws: a list that cannot be
 * kept is said in the debug log, and the turn's end goes on.
 */
const keepMet = async ($: EngineInterface, goal: ModKitGoal): Promise<void> => {
  try {
    const met = goal.state === 'none' ? goal.met : undefined
    for (let i = 0; i < 10; i++) {
      const held = await $.state.get(metKeptRef)
      const list = held.value ?? []
      const shown = (await $.state.get(shownRef)).value ?? []
      const all = met && !list.some(k => k.id === met.id) ? [...list, { id: met.id, condition: met.condition }] : list
      const next = all.filter(k => !shown.some(s => s.key === `goal:${k.id}`))
      if (next.length === list.length && next.every((k, j) => k.id === list[j]?.id)) return
      if ((await $.state.set(metKeptRef, next, { ifVersion: held.version })).isSet) return
    }
    debug($, 'the met /goal could not be added to the list this mod keeps, so its box may not be asked for if a new /goal is set first')
  } catch (err) {
    debug($, `the met /goal could not be kept (${errorText(err, MOD)}), so its box may not be asked for if a new /goal is set first`)
  }
}

/**
 * The oldest met /goal whose box the session has neither been asked for nor shown (markAsked's
 * own two tests), if there is one: its own prompt is still to come. The goals this mod has kept
 * come first, oldest first, then the one Claude Code's record names. None while a /goal is set
 * or cannot be read, except a kept one: its prompt is still to come once no /goal is set.
 */
const metWaiting = async ($: EngineInterface, goal: ModKitGoal): Promise<{ id: string; condition: string } | undefined> => {
  const kept = (await $.state.get(metKeptRef)).value ?? []
  const met = goal.state === 'none' ? goal.met : undefined
  const all = met && !kept.some(k => k.id === met.id) ? [...kept, met] : kept
  if (!all.length) return undefined
  const asked = (await $.state.get(askedRef)).value ?? []
  const shown = (await $.state.get(shownRef)).value ?? []
  return all.find(m => !asked.includes(m.id) && !shown.some(s => s.key === `goal:${m.id}`))
}

/**
 * The met goals of this mod's own list that a call for the box shows before the one Claude Code's
 * record names: the one whose prompt is out (askMet) or whose call was refused for the review
 * (noteDue), then those not yet asked for, oldest first (keepMet). The box's own hook hands these
 * to `decide`, and the prompt about a steps card waits by the same list (metOwed).
 */
const metAhead = async ($: EngineInterface): Promise<{ id: string; condition: string }[]> => {
  const due = (await $.state.get(metDueRef)).value
  const askedFor = (await $.state.get(askedRef)).value ?? []
  return [...(due ? [due] : []), ...((await $.state.get(metKeptRef)).value ?? []).filter(k => !askedFor.includes(k.id))]
}

/**
 * Whether a call for the box made now would show a met /goal's box: one of this mod's own list
 * (metAhead), or the one Claude Code's record names, whose box has not been shown. While it would,
 * a prompt that asks for a request's box (askAfterCard) would get the goal's box in its place.
 */
const metOwed = async ($: EngineInterface, goal: ModKitGoal): Promise<boolean> => {
  const shown = (await $.state.get(shownRef)).value ?? []
  const named = goal.state === 'none' && goal.met ? [goal.met] : []
  return [...(await metAhead($)), ...named].some(m => !shown.some(s => s.key === `goal:${m.id}`))
}

/**
 * Tells Dan, once per request, that a prompt about the box was held back over an unanswered review.
 * In the goal's words wherever a met /goal's own prompt is still to come, whichever prompt was
 * held: that box can be asked for twice after his next message, the later ask and then the goal's
 * own prompt, so "once" would be wrong there.
 */
const tellWaiting = async ($: EngineInterface): Promise<void> => {
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  const told = await $.state.get(reviewToldRef)
  if (told.value !== undefined && told.value >= prompts) return
  const kind = (await metWaiting($, await goalNow($))) ? 'goal' : 'request'
  if (!(await $.state.set(reviewToldRef, prompts, { ifVersion: told.version })).isSet) return
  $.ui.log(waitingText(kind))
}

/**
 * At a turn's end: the box of an earlier request of Dan's was held for the review and never shown,
 * and a message he typed has since begun another request. The session is asked for it once, in place
 * of this mod's other prompts at that turn's end, which ask for the same call and are marked asked.
 *
 * It exists only once he has typed (prompt.submit), so no prompt of anybody else's leads to it. A
 * review found handed over and not answered at a turn's end since that message holds it until he
 * types again, and it stays owed meanwhile (leave): a later turn somebody else starts sends
 * nothing. Then it waits while anything is in flight or a /goal is still set.
 *
 * `sends` is false at a turn's end that sends nothing: it is still weighed against the review
 * there, and nothing goes out.
 *
 * Once: claimed before it is sent, so two turn ends at once send one, and put back when it did not
 * enter, so a passing failure is asked again at the next turn's end (L368).
 */
const askOwed = async ($: EngineInterface, end: object, sends: boolean): Promise<AskOutcome> => {
  const owed = await $.state.get(reviewOwedRef)
  if (!owed.value) return 'none'
  const request = owed.value.request
  if (((await $.state.get(shownRef)).value ?? []).some(s => s.prompts >= request)) {
    await $.state.set(reviewOwedRef, null, { ifVersion: owed.version })
    return 'none'
  }
  const left = await leave($, {
    end,
    sends,
    id: 'ask-owed',
    what: "the prompt asking for an earlier request's Goal accomplished box",
    text: askOwedText(),
    ready: async () => !(await boxHolds($)).length && (await goalNow($)).state === 'none',
    claim: async () => (await $.state.set(reviewOwedRef, null, { ifVersion: owed.version })).isSet,
  })
  if (typeof left === 'object') {
    const now = await $.state.get(reviewOwedRef)
    if (!now.value) await $.state.set(reviewOwedRef, owed.value, { ifVersion: now.version })
    $.ui.log(`The session could not be asked for the Goal accomplished box of an earlier request (${left.failed}); it is asked again at the next turn end.`)
    return 'failed'
  }
  if (left !== 'sent') return 'none'
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  for (let i = 0; i < 10; i++) {
    const done = await $.state.get(reviewAskedRef)
    if (done.value !== undefined && done.value >= prompts) break
    if ((await $.state.set(reviewAskedRef, prompts, { ifVersion: done.version })).isSet) break
  }
  for (let i = 0; i < 10; i++) {
    const done = await $.state.get(askedDoneRef)
    if (done.value !== undefined && done.value >= prompts) break
    if ((await $.state.set(askedDoneRef, prompts, { ifVersion: done.version })).isSet) break
  }
  await noteOwing($, null)
  return 'sent'
}

/**
 * At a turn's end: a call was refused until the review was answered, no box has been shown since, and
 * nothing is in flight. The review hooks do not hand a review over at every such turn's end, so the
 * session is asked once to call again (Dan's yes to this message is his answer of 2026-11-27 on the
 * issue). Once per request: claimed before it is sent, so two turn ends at once send one, and
 * released when it did not enter, so a passing failure is asked again at the next turn end (L368).
 * It asks what the turn end's other question asks, so that one is marked asked too.
 *
 * A review found unanswered sends nothing, and the request's one message is spent there without
 * being sent (leave), so no later turn end of the same request sends it either: his own next
 * message starts the new request, and the box held here is asked for once after it (askOwed).
 * Dan is told in a line he sees.
 *
 * Where the request's message is already used and a call was refused since, that call's box has
 * no prompt left in this request and is asked for after his next message. Nothing is leaving
 * there, so it does not go through leave: when the review of the turn now ending is the one left
 * unanswered, Dan is told in the same line. A call refused over an earlier turn's review was said
 * to him as it was refused (leave).
 *
 * `sends` is false at a turn's end that sends nothing: the message is still weighed against the
 * review there, and nothing goes out.
 */
const askAfterReview = async ($: EngineInterface, end: object, sends: boolean): Promise<AskOutcome> => {
  const held = (await $.state.get(reviewHeldRef)).value
  if (typeof held !== 'number') return 'none'
  if (((await $.state.get(shownRef)).value ?? []).some(s => s.prompts >= held)) return 'none'
  const asked = await $.state.get(reviewAskedRef)
  if (asked.value !== undefined && asked.value >= held) {
    if (typeof (await $.state.get(reviewOwingRef)).value !== 'number') return 'none'
    await readAtEnd($, end)
    if ((await $.state.get(reviewOpenRef)).value?.now === true) await tellWaiting($)
    return 'none'
  }
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  const claimed = async () => (await $.state.set(reviewAskedRef, prompts, { ifVersion: asked.version })).isSet
  const left = await leave($, {
    end,
    sends,
    id: 'ask-after-review',
    what: 'the prompt asking for the Goal accomplished box again',
    text: askAgainText(),
    held: async why => {
      if (await claimed()) debug($, `${why}, so the session is not asked to call the Goal accomplished box again for this request`)
    },
    ready: async () => !(await boxHolds($)).length,
    claim: claimed,
  })
  if (left === 'sent') {
    await noteOwing($, null)
    for (let i = 0; i < 10; i++) {
      const done = await $.state.get(askedDoneRef)
      if (done.value !== undefined && done.value >= prompts) break
      if ((await $.state.set(askedDoneRef, prompts, { ifVersion: done.version })).isSet) break
    }
    return 'sent'
  }
  if (typeof left === 'string') return 'none'
  for (let i = 0; i < 10; i++) {
    const now = await $.state.get(reviewAskedRef)
    if (now.value !== prompts) break
    if ((await $.state.set(reviewAskedRef, asked.value ?? -1, { ifVersion: now.version })).isSet) break
  }
  $.ui.log(`The session could not be asked to call the Goal accomplished box again (${left.failed}); it is asked again at the next turn end.`)
  return 'failed'
}

/**
 * At a turn's end with no /goal set: a /goal was judged met, and the session has neither been
 * asked for that goal's box nor shown it (metWaiting). Once per met goal: claimed before it is
 * sent, so two turn ends at once send one, and released when it did not enter, so a passing
 * failure never loses the box (L368). One prompt a turn end, the oldest such goal first.
 *
 * An unanswered review spends a request's prompts and does not spend a met goal's: nothing is
 * claimed while one stands, so the goal's prompt is held like every other until Dan types, and
 * he is told in the goal's own line. After his message it is sent once, at the first turn end
 * that ended with an answer, where the session's /goal reads as not set, with no review found
 * unanswered since that message, and at which neither the later ask, the request's one message
 * nor an older met goal's prompt goes out in its place. A new /goal set by that message does not
 * drop it: the
 * goal is in this mod's own list (keepMet), and the call its prompt asks for shows its box
 * before the newer goal's (box.ts decide).
 */
const askMet = async ($: EngineInterface, end: object, sends: boolean, goal: ModKitGoal): Promise<void> => {
  const met = await metWaiting($, goal)
  if (!met) return
  const named = goal.state === 'none' ? goal.met?.id : undefined
  const left = await leave($, {
    end,
    sends,
    id: 'ask',
    what: 'the prompt asking for the Goal accomplished box',
    text: askText(met.condition),
    held: async why => debug($, `${why}, so the prompt for the met /goal waits for Dan's next message`),
    claim: async () => {
      if (!(await markAsked($, met.id))) return false
      // The call this prompt asks for must show this goal's box. A goal Claude Code's record no
      // longer names is named here for the box's own hook; for one the record does name, an
      // older goal left here would be shown in its place, so it is cleared.
      try {
        await $.state.set(metDueRef, met.id === named ? null : { id: met.id, condition: met.condition })
      } catch (err) {
        debug($, `which met /goal's box the next call shows could not be kept (${errorText(err, MOD)}), so that call may show another met goal's box first`)
      }
      return true
    },
  })
  if (typeof left === 'string') return
  await unmarkAsked($, met.id)
  $.ui.log(`The goal "${met.condition}" was met, but the Goal accomplished box could not be asked for (${left.failed}); it is asked again at the next turn end.`)
}

// ---- The close this session card (#3770) ----
// At the main conversation's turn end, once interactive, a quiet period of QUIET_MS starts on the
// engine's clock. Any turn start or message of any origin since (closeSeq moved) ends it unread. At
// its end every reading is taken afresh: the box shown for Dan's latest request, then everything in
// mod-kit's one list of what is in flight (hooks/mod-kit/inflight.ts), every kind, plus the two
// readings of a process a command left behind, which can only withhold (close.ts). All clear pins the
// card once per request of Dan's through manual steps' noun; any reason is written to
// ~/.claude/state/close-session/<session id>.json, the newest replacing the one before.

/** Counts a turn start or a message, so a quiet period armed before it ends with nothing done. */
const bumpSeq = async ($: EngineInterface): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(closeSeqRef)
    if ((await $.state.set(closeSeqRef, (held.value ?? 0) + 1, { ifVersion: held.version })).isSet) return
  }
}

// Manual steps' noun, as its contract has it; the engine needs it called in place each time.
type NounCall = (input: unknown) => Promise<unknown>
type WithSteps = { manualSteps: { add: NounCall; withdraw: NounCall; owners: NounCall } }

// #4593: the reason to write when every carried step is another open session's (close.ts), or
// undefined to ask as before. Unread, the record changes nothing, and the debug log says why.
const carriedTheirs = async ($: EngineInterface): Promise<string | undefined> => {
  try {
    const card: unknown = (await $.state.get(stepsCardRef as never)).value
    const owners = (await ($ as unknown as WithSteps).manualSteps.owners({})) as { holders?: Holder[] } | null
    return carriedElsewhere(card, Array.isArray(owners?.holders) ? owners.holders : [])
  } catch (err) {
    debug($, `which session's card holds each carried step could not be read, so the session is asked about them all (${errorText(err, MOD)})`)
    return undefined
  }
}

/**
 * What was seen and decided nothing, written beside the reasons whether the card went up or not:
 * `notes` (a process whose parents could not be followed, a check for a process left behind that
 * could not be finished, #3770) and `attached`, how many processes carrying this session's id that
 * check counted as still attached, null when it gave no count or was not run.
 */
type Seen = { notes: string[]; attached: number | null }
const NOTHING_SEEN: Seen = { notes: [], attached: null }

/** The reasons, or none and pinned, written where a later session can read why; a failure is logged. */
const writeReasons = async ($: EngineInterface, pinned: boolean, reasons: string[], seen: Seen): Promise<void> => {
  try {
    const home = await $.env.get('HOME')
    const id = await $.session.id()
    if (!home || !SESSION_ID.test(id)) throw new Error('HOME or the session id could not be read')
    await $.fs.write(`${home}/.claude/state/close-session/${id}.json`, `${JSON.stringify({ at: await $.clock.now(), pinned, reasons, notes: seen.notes, attached: seen.attached }, null, 2)}\n`)
  } catch (err) {
    debug($, `why the close this session card is or is not up could not be written (${errorText(err, MOD)})`)
  }
}

/**
 * Reading A: any process carrying this session's id that is no longer attached to the session
 * (close.ts); only ever a reason to withhold. One whose parents could not be followed is a note,
 * counted neither way (Dan, 2026-11-26: "2.1 Unreadable counts as nothing"). A check that could
 * not be finished (ps or the look failed, ran out of time or answered something else, or the
 * process list came back cut short) still decides nothing by itself, and is said twice, in the
 * debug log and as a note, so a card pinned over it does not read as pinned over a clean look.
 */
const processesNow = async ($: EngineInterface): Promise<ProcessReading> => {
  const unfinished = (note: string, read: ProcessReading = { holds: [], ...NOTHING_SEEN }): ProcessReading => {
    debug($, note)
    return { ...read, notes: [note, ...read.notes] }
  }
  try {
    const listed = await $.process.run(PROCESS_LIST, { timeoutMs: PROCESS_TIMEOUT_MS })
    if (listed.exitCode !== 0) return unfinished(checkUnfinished(`was not run, because the list of this user's processes could not be taken (ps ended with exit code ${listed.exitCode})`))
    const r = await $.process.run(['python3', '-I', '-c', PROCESS_LOOK, await $.session.id()], { timeoutMs: PROCESS_TIMEOUT_MS, stdin: listed.stdout })
    const { unfinished: why, ...answered } = processHolds(r)
    const read = why ? unfinished(why, answered) : answered
    // A list the engine cut short: the look ran on the part before the cut, and what it found there
    // still counts, but a process past the cut was never looked at.
    return listed.isStdoutTruncated ? unfinished(LIST_CUT, read) : read
  } catch (err) {
    return unfinished(checkUnfinished(`could not run (${errorText(err, MOD)})`))
  }
}

const readingOf = async <T,>(read: () => Promise<T>): Promise<Reading<T>> => {
  try {
    return { value: await read() }
  } catch (err) {
    return { unread: errorText(err, MOD) }
  }
}

/**
 * Every reason the card may not go up now, with what was seen and not counted either way, or
 * 'already' when it went up for this request once.
 */
const closeReasons = async ($: EngineInterface, seq: number): Promise<{ reasons: string[]; seen: Seen } | 'already'> => {
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  const closed = (await $.state.get(closedRef)).value
  if (closed !== undefined && closed.prompts >= prompts) return 'already'
  const shown = (await $.state.get(shownRef)).value ?? []
  if (!shown.some(s => s.prompts >= prompts)) return { reasons: [NO_BOX], seen: NOTHING_SEEN }
  const stop = (await $.state.get(closeStopRef)).value
  const answer = (await $.state.get(closeAnswerRef)).value
  const noStop = "this turn's stop was not recorded"
  const facts: InflightFacts = {
    agents: await agentsNow($),
    tasks: stop?.seq === seq ? { value: stop.tasks } : { unread: noStop },
    crons: stop?.seq === seq ? { value: stop.crons } : { unread: noStop },
    jobs: await readingOf(() => ($ as unknown as { jobs: { list: () => Promise<unknown> } }).jobs.list()),
    merges: { value: await mergeHoldsNow($) },
    // The card counts every pull request still open, one Dan chose to leave open included (#4197).
    prs: { value: await openPrsNow($).then(p => [...p.holds, ...p.left]) },
    goal: { value: await goalNow($) },
    // Another mod's state, read as unknown (L50: the shared list holds each to its shape). Only a
    // step this session pinned holds the card (#3770), so the list is handed this session's id; one
    // that cannot be read is handed as missing, which the list counts as unread for any undone step.
    steps: await readingOf(async () => ({ card: (await $.state.get(stepsCardRef as never)).value as unknown, ignore: CLOSE_TITLE, session: await $.session.id().catch(() => undefined) })),
    compact: await readingOf(async () => ({ queued: (await $.state.get(compactQueuedRef as never)).value as unknown, followUp: (await $.state.get(compactFollowUpRef as never)).value as unknown })),
    prompts: await readingOf(async () => ({ holds: (await $.state.get(modkitHoldsRef)).value, now: await $.clock.now() })),
    answer: answer?.seq === seq ? { value: answer.text } : { unread: "this turn's answer was not recorded" },
  }
  const left = (await $.state.get(leftBehindRef)).value
  const processes = await processesNow($)
  // #3843: this request's box was shown over a reading of the end of turn review that failed. Only
  // a note: it decides nothing here, and is kept where a later session can read why.
  const unread = (await $.state.get(reviewUnreadRef)).value
  const notes = [...(unread && unread.prompts >= prompts ? [unread.text] : []), ...processes.notes]
  return { reasons: [...inflightHolds(facts, INFLIGHT_KINDS).map(h => h.text), ...(left ? [leftBehindReason(left)] : []), ...processes.holds], seen: { notes, attached: processes.attached } }
}

/**
 * At the end of a quiet period armed under `seq`: pins the card when nothing holds it, or says why
 * not. `end` is the turn.complete event the quiet period began at. `tries` is how many times in
 * this idle stretch the prompt asking for carried steps to be checked could not be sent (#3817):
 * only the check itself arms a quiet period with one.
 */
const closeCheck = async ($: EngineInterface, seq: number, end: object, tries = 0): Promise<void> => {
  if ((await $.state.get(closeSeqRef)).value !== seq) return
  const read = await closeReasons($, seq)
  if (read === 'already') return
  const { reasons, seen } = read
  // A turn that began while the readings were taken makes them stale.
  if ((await $.state.get(closeSeqRef)).value !== seq) return
  if (reasons.length) return writeReasons($, false, reasons, seen)
  const prompts = (await $.state.get(promptsRef)).value ?? 0
  const folder = (startCwd ?? (await $.session.cwd().catch(() => ''))).split('/').filter(Boolean).pop() ?? ''
  let why: string
  let held: HeldKind | undefined
  try {
    const r = (await ($ as unknown as WithSteps).manualSteps.add({ heading: CLOSE_HEADING, step: closeStep(folder) })) as { isShown?: unknown; reason?: unknown } | null | undefined
    if (r?.isShown === true) {
      await cardShown($, prompts, seen)
      // A turn that began while the pin was out finds no card to take down, so this takes it down.
      if ((await $.state.get(closeSeqRef)).value !== seq) await withdrawClose($)
      return
    }
    // #3817: the steps card is held, and manual steps' answer says which hold it is by a value.
    held = heldKind(r)
    why = `the card could not be shown (${typeof r?.reason === 'string' && r.reason ? r.reason : 'its answer did not say it was shown'})`
  } catch (err) {
    why = `the card could not be pinned (${errorText(err, MOD)})`
    // A call that threw may still have put the step on the steps card (one cut for time does), so
    // the next turn start takes it back. Not when manual steps is not there to have taken it.
    if (missingOf(err) === null) await $.state.set(closeStrayRef, true)
  }
  if (held === undefined) return writeReasons($, false, [why], seen)
  // Manual steps kept the step on the held card, so it is taken back whatever follows.
  await takeBackClose($)
  // A turn that began while the pin was out: the session is working again, so it is not asked.
  if ((await $.state.get(closeSeqRef)).value !== seq) return
  // Pinned by this session while Dan was away or asleep: its steps are checked, and the card waits
  // for him.
  if (held === HELD_AWAY) return writeReasons($, false, [awayReason()], seen)
  // #4593: carried steps another open session's card holds are that session's to pin.
  const theirs = await carriedTheirs($)
  if (theirs) return writeReasons($, false, [theirs], seen)
  const asked = await askToCheckCarried($, end, prompts)
  if (typeof asked === 'string') return writeReasons($, false, [asked], seen)
  // The prompt could not be sent. A session that stays idle has no next turn end to try it at, so
  // the quiet period is armed again here under the same count, and any turn or message since ends
  // it unread as it does the first. A bounded number of times: a send that can never enter is not
  // tried every few minutes for good, and the reason says which of the two it is.
  const isTriedAgain = tries < CARRIED_RETRIES
  const unsent = carriedReason({ failed: asked.failed, isTriedAgain })
  await writeReasons($, false, [unsent], seen)
  // Said in the log too: a send that fails in every session leaves a reasons file nobody opens.
  $.ui.log(`Close this session: ${unsent}.`)
  // Armed as the turn end arms the first, on the engine's clock, with a failure there logged alike.
  if (isTriedAgain) $.clock.after(QUIET_MS, () => void closeCheck($, seq, end, tries + 1).catch(err => debug($, `the close this session card could not be judged (${errorText(err, MOD)})`)))
}

/**
 * #3817: takes back the close step manual steps added to a held card. Left there it is listed to
 * the session as a step carried from an earlier session, and comes along onto the card Dan sees
 * when the session pins those steps, while it is still working. One that could not be taken back
 * is marked, and the next turn start tries again (withdrawClose): before the session can pin when
 * it was quiet, as it is whenever it is asked. Only when a turn had already begun while the pin was
 * out is the try a turn late, and a step the session pinned onto the card in that turn comes off
 * at the start of the next.
 */
const takeBackClose = async ($: EngineInterface): Promise<void> => {
  try {
    await ($ as unknown as WithSteps).manualSteps.withdraw({ title: CLOSE_TITLE })
  } catch (err) {
    debug($, `the close step added to the held steps card could not be taken back (${errorText(err, MOD)}); it is tried again at the next turn`)
    await $.state.set(closeStrayRef, true)
    return
  }
  // Taken back. A try that failed earlier in the same idle stretch (the check runs again with no
  // turn between when its prompt could not be sent) left its mark and the one close step on the
  // held card; that step is off now, so the mark goes and the next turn start takes nothing back.
  if ((await $.state.get(closeStrayRef)).value === true) await $.state.set(closeStrayRef, false)
}

/**
 * #3817 (Dan, 2026-11-27: "Ask the session to check first"): sends the session one prompt of its
 * own, once per request of Dan's, asking it to check the steps carried from an earlier session and
 * pin them again, and answers with the one reason to write, or with why it could not be sent. The
 * close card can follow at a later quiet turn end once the steps are showing (pinned as they were
 * kept, and Dan at home); a session that does not pin them gets no card for that request. Claimed
 * before it is sent, so two checks at once ask once, and released when it did not enter, so a
 * passing failure is asked again: by the caller while the session stays idle, and at the next
 * quiet turn end after a turn (L368).
 */
const askToCheckCarried = async ($: EngineInterface, end: object, prompts: number): Promise<string | { failed: string }> => {
  const asked = await $.state.get(askedCarriedRef)
  if (asked.value !== undefined && asked.value >= prompts) return carriedReason('asked before')
  // Every prompt of the mod leaves through `leave`, this one too though it asks for no box: a
  // review found unanswered holds it unsent and unclaimed, so it is still to be asked once Dan
  // has typed. `end` is the turn end the quiet period was armed at, whose reading is the one kept.
  // Which review holds it decides the reason: one of a turn that has passed cannot be answered.
  let isEarlier = false
  const left = await leave($, {
    end,
    sends: true,
    id: 'check-carried',
    what: 'the prompt asking for the carried steps to be checked',
    text: CHECK_CARRIED,
    held: async why => {
      isEarlier = why === UNANSWERED_EARLIER
    },
    claim: async () => (await $.state.set(askedCarriedRef, prompts, { ifVersion: asked.version })).isSet,
    about: 'steps carried from an earlier session',
  })
  if (left === 'sent') return carriedReason('asked')
  if (left === 'held') return carriedReason(isEarlier ? 'review earlier' : 'review')
  // Nothing else must hold before it is sent, so what is left is a claim another check took.
  if (typeof left === 'string') return carriedReason('asked before')
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(askedCarriedRef)
    if (held.value !== prompts) break
    if ((await $.state.set(askedCarriedRef, asked.value ?? -1, { ifVersion: held.version })).isSet) break
  }
  return { failed: left.failed }
}

/**
 * The one place this request's card is claimed, and only once the pin came back shown. Every other
 * outcome (not shown, refused, threw, an answer that says nothing, no answer yet) claims nothing, so a
 * later quiet end under the same request tries again. Three lessons reviews found the claim taken
 * before the outcome was known, each keeping it for one outcome without a card (#3770). Two checks
 * pinning at once is harmless: manual steps' add keeps one unfinished step per title.
 */
const cardShown = async ($: EngineInterface, prompts: number, seen: Seen): Promise<void> => {
  for (let i = 0; i < 10; i++) {
    const held = await $.state.get(closedRef)
    // A later request's card already holds the claim: this one is not to take it back.
    if (held.value !== undefined && held.value.prompts > prompts) break
    if ((await $.state.set(closedRef, { prompts, pinned: true }, { ifVersion: held.version })).isSet) break
  }
  await writeReasons($, true, [], seen)
}

/**
 * Takes the card down at a new turn, as withdrawn: a session working again is not one to close. Marked
 * down only once the withdraw has answered, so a withdraw that failed is tried again at the next turn.
 * The same for a close step that could not be taken back from a held steps card (#3817).
 */
const withdrawClose = async ($: EngineInterface): Promise<void> => {
  const held = await $.state.get(closedRef)
  const isStray = (await $.state.get(closeStrayRef)).value === true
  if (!held.value?.pinned && !isStray) return
  try {
    await ($ as unknown as WithSteps).manualSteps.withdraw({ title: CLOSE_TITLE })
  } catch (err) {
    debug($, `the close this session card could not be taken down (${errorText(err, MOD)}); it is tried again at the next turn`)
    return
  }
  if (isStray) await $.state.set(closeStrayRef, false)
  if (held.value?.pinned) await $.state.set(closedRef, { ...held.value, pinned: false }, { ifVersion: held.version })
}

/** Reading B: a main conversation Bash call, not run in the background, that may leave a process behind. */
const noteLeftBehind = async ($: EngineInterface, command: string): Promise<void> => {
  if ((await $.state.get(leftBehindRef)).value) return
  let read: unknown
  try {
    read = await $.modkit.pipeline({ command })
  } catch (err) {
    read = [{ words: [], unread: `mod-kit's reader failed: ${errorText(err, MOD)}` }]
  }
  const what = leftBehindBy(read)
  if (what) await $.state.set(leftBehindRef, what)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.state.set(interactiveRef, e.isInteractive === true)
    if (typeof e.cwd === 'string' && e.cwd) startCwd = e.cwd
    // #3843: the review's test is asked afresh in each session, since its file can change between them.
    workSaid.clear()
    workUnread.clear()
    // Only where somebody is at the prompt to see it; offered in full, not behind a search, so the
    // session knows when to call it.
    if (e.isInteractive) await $.tool.register({ name: NAME, description: DESCRIPTION, inputSchema: SCHEMA, isDeferred: false })
    return next(e)
  })

  // Dan asking for something: what lets a second box be shown in one session.
  on('prompt.submit', async ($, e, next) => {
    const r = await next(e)
    if (r.drop !== undefined) return r
    // #3770: a message of any origin ends a quiet period armed before it.
    await bumpSeq($)
    let isDans = false
    try {
      isDans = await $.modkit.isDans({ origin: e.origin })
    } catch (err) {
      debug($, `could not ask mod-kit whether a message was Dan's own words (${errorText(err, MOD)}), so it was not counted as a new request`)
    }
    if (isDans) {
      await $.state.set(requestAtRef, await $.clock.now())
      await bumpPrompts($)
      // #3843: his message is the request now, so an answer he gave in a picker that no work
      // followed opens nothing more.
      await $.state.set(pickerRef, null)
      // #3843: and a box refused until the review was answered belonged to the request before, so
      // its one message is not sent under this one, where it would say "this request" of the wrong
      // one and ask for a box under it. Work he picks in a picker
      // does not do this: the hold is remembered across the new request that opens.
      await $.state.set(reviewHeldRef, null)
      // The held box is not forgotten: it is asked for once at a later turn's end, in words for an
      // earlier request (askOwed). Only this, a message he typed, makes that ask.
      const owing = (await $.state.get(reviewOwingRef)).value
      if (typeof owing === 'number') await $.state.set(reviewOwedRef, { request: owing })
      await $.state.set(reviewOwingRef, null)
      // And only this ends what the turn ends before it found of the review (readAtEnd): the
      // prompts for a request's box go out again, the later ask among them.
      await $.state.set(reviewOpenRef, null)
      await $.state.set(reviewUnsureRef, null)
    } else await reviewTurnPassed($)
    return r
  })

  // Answered here and never passed down, so the guards beneath (the secret guard) are asked through
  // mod-kit's screen first (#707).
  on('tool.call', { tool: TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    if (e.agentId !== undefined) return { deny: 'No box: only the main conversation shows the Goal accomplished box, once the work Dan asked for is finished.' }
    const x = e as unknown as Record<string, unknown>
    const toolUseId = x.tool_use_id
    const input = readInput(toolArgs(x))
    if ('refusal' in input) return { deny: `No box: ${input.refusal}.` }
    const goal = await goalNow($)
    const holds = await boxHolds($)
    const shown = (await $.state.get(shownRef)).value ?? []
    const prompts = (await $.state.get(promptsRef)).value ?? 0
    // #3843: the met goals of this mod's own list go before the one Claude Code's record names.
    const d = decide({ goal, input, shown, prompts, holds, kept: await metAhead($) })
    if ('refuse' in d) return { deny: `No box yet: ${d.refuse.join('; ')}.` }
    const entry: GoalBoxShown = { key: d.show.key, kind: d.show.kind, at: await $.clock.now(), prompts }
    // #3843: a box that would show waits for the turn's end of turn review (review.ts).
    return leave($, { entry, shown, toolUseId: String(toolUseId), goal: d.show.goal, shipped: input.shipped })
  }).catch(($, e, next) => cutOwn('the goal box', next))

  // #3770: a turn of the main conversation starting, of any origin, takes the close card down and
  // ends any quiet period. Only the main loop raises turn.start (a later build names a subagent's).
  on('turn.start', async ($, e, next) => {
    const r = await next(e)
    if ('agentId' in e && e.agentId !== undefined) return r
    await bumpSeq($)
    await withdrawClose($)
    await reviewTurnPassed($)
    return r
  })

  // #3770: what Claude Code lists as in flight, and the wake ups it has scheduled, as the main
  // conversation's stop carries them: no other event names them. Recorded under this turn's count,
  // passing the chain's answer on untouched. Without the managed setting that lets a mod see a classic
  // event (README, #875) it never runs, and the card is withheld as unread. While Dan is asleep (scope
  // modes' one sleep predicate, its noun's isAsleep) it records nothing, so the stop's lists read as
  // unread and no close card is pinned; one can go up after he wakes, once a turn ends and every
  // reading holds. Scope modes not loaded is awake, as the other mods read it; a predicate that fails
  // any other way records nothing either, which also only withholds the card.
  on('classic.Stop', async ($, e, next) => {
    const r = await next(e)
    let asleep: boolean
    try {
      asleep = (await ($ as unknown as { scopeModes: { isAsleep: () => Promise<boolean> } }).scopeModes.isAsleep()) === true
    } catch (err) {
      if (missingOf(err)?.noun !== 'scopeModes') return r
      asleep = false
    }
    if (asleep) return r
    const x = e as { background_tasks?: unknown; session_crons?: unknown }
    await $.state.set(closeStopRef, { seq: (await $.state.get(closeSeqRef)).value ?? 0, tasks: x.background_tasks, crons: x.session_crons })
    return r
  }).catch(watchesOnly)

  // #3843: only the main conversation answers its end of turn review. A subagent's Bash call that
  // would record the answer for the main conversation (review.ts answersMainReview) is refused before
  // it runs. The main conversation's own call, and every other command, pass straight through.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    if (e.agentId === undefined) return next(e)
    const command = toolArgs(e as unknown as Record<string, unknown>).command
    // A call whose text nowhere holds the record's file name is not read at all.
    if (typeof command !== 'string' || !namesRecordFile(command)) return next(e)
    let read: unknown
    try {
      read = await $.modkit.pipeline({ command, follow: true })
    } catch (err) {
      debug($, `a subagent's command naming the review's record could not be read by mod-kit's reader (${errorText(err, MOD)}), so it is judged by its text`)
    }
    let home: string | undefined
    try {
      home = (await $.env.get('HOME')) || undefined
    } catch {
      home = undefined
    }
    if (!answersMainReview(read, undefined, home, command)) return next(e)
    const t = await transcriptNow($)
    return answersMainReview(read, 'why' in t ? undefined : t.path, home, command) ? { deny: notMainReviewText() } : next(e)
  }).catch(($, e, next) => cutCall('the goal box', e, next))

  // #3770, reading B: a main conversation Bash call that ran (not one run in the background, which
  // the job watcher records, and not one a guard refused) is read for what may leave a process behind.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const r = await next(e)
    if (e.agentId !== undefined || (r as { deny?: unknown }).deny !== undefined) return r
    const args = toolArgs(e as unknown as Record<string, unknown>)
    if (args.run_in_background === true || typeof args.command !== 'string') return r
    await noteLeftBehind($, args.command)
    return r
  }).catch(watchesOnly)

  // #3843: every tool call of the main conversation, once it has come back. An answer Dan gives in a
  // picker is kept until work follows it; the call that carried his answer is never that work. Nor
  // is the box's own tool, by two guards. The first is the order of the hooks: the box's own hook is
  // registered above, so it stands outside this one, answers the call and passes nothing down, and
  // this hook never sees it. The second is its name below (the review's test would count it), which
  // is reached only if that order changes. A test holds that a box shown while an answer waits
  // earns no other; it fails only with both guards gone. Nor is a call that was
  // refused or came back as an error: a settings hook's refusal reaches a mod as an errored result,
  // the same as a command that failed, so neither is counted and the next call that runs clean is.
  // Every other call is read for being that work (noteCall).
  // The same calls, as they arrive and whatever becomes of them, are read for making this a turn
  // whose end of turn review is to come (noteTurnWork): that question is the review hooks', who
  // count a tool named in the transcript, where the picker's is whether anything was changed.
  // That reading can cost one run of the review's own test (the first call of each tool's name in a
  // session), so it is started as the call arrives and runs beside the call, never ahead of it: no
  // tool waits on it to start. The call comes back only once the reading has landed, however the
  // call ended, so the next call, which may be the box's, finds the turn noted.
  on('tool.call', async ($, e, next) => {
    const noted = canBeTurnWork(e) ? noteTurnWork($, e.tool) : undefined
    let r: Awaited<ReturnType<typeof next>>
    try {
      r = await next(e)
    } finally {
      await noted
    }
    if (e.agentId !== undefined || e.tool === TOOL) return r
    if (e.tool === 'AskUserQuestion') {
      if (answered(r, e)) await $.state.set(pickerRef, {})
      else sayNoAnswer($, r, e)
      return r
    }
    // Nor is a call Claude Code marked read only: `isReadOnly` is on the result "only when the tool
    // held the input it executed read-only by its own check" (the typings' example is Bash `ls`; for
    // a connected tool, its server's declaration). A result without the mark is judged by the
    // review's test, as every call was before the mark was read, and is never taken as read only.
    const came = r as { deny?: unknown; isError?: unknown; isReadOnly?: unknown }
    if (came.deny === undefined && came.isError !== true && came.isReadOnly !== true) await noteCall($, e.tool)
    return r
  }).catch(watchesOnly)

  // The met record lands after the Stop hooks, so the prompts that ask for the box are weighed
  // once the turn has ended. Every end of the main conversation's turn is read here, since a
  // review can be found only at the end of its own turn; one that did not end with an answer (an
  // interrupt, a refusal, an error) sends nothing, and at most one prompt goes out at any end.
  on('turn.complete', async ($, e, next) => {
    const r = await next(e)
    // #3843: an answer of Dan's that nothing followed waits only until the turn it was given in ends.
    if (e.agentId === undefined) await pickerTurnEnded($)
    if (e.agentId !== undefined) return r
    if ((await $.state.get(interactiveRef)).value !== true) return r
    // #3843: a turn Dan interrupted, or that ended on a refusal or an error, sends nothing. What
    // is waiting is still weighed against the review there (leave).
    const sends = e.reason === 'answer'
    if (sends) {
      // #3770: the quiet period before the close card, armed under this turn's count.
      const seq = (await $.state.get(closeSeqRef)).value ?? 0
      await $.state.set(closeAnswerRef, { seq, text: e.answer })
      $.clock.after(QUIET_MS, () => void closeCheck($, seq, e).catch(err => debug($, `the close this session card could not be judged (${errorText(err, MOD)})`)))
    }
    // #3843: read here whatever is waiting, so a prompt that falls due in a later turn is held too.
    await readAtEnd($, e)
    // #3843: an earlier request's held box, once Dan has typed since. One prompt a turn end, so this
    // one stands in for every other below, which ask for the same call.
    // #3864: the prompt about a steps card worked through is one of those, so wherever another
    // prompt for the box is sent the card's record is spent with it.
    const askedOwed = await askOwed($, e, sends)
    if (askedOwed === 'sent') {
      await spendCardNow($)
      return r
    }
    // #3843: a call refused until the review was answered, and no box since. It stands in for the
    // prompts below in the same way.
    const askedAgain = await askAfterReview($, e, sends)
    if (askedAgain === 'sent') {
      await spendCardNow($)
      return r
    }
    // One that was tried and did not enter is tried again at the next turn end, and the card's
    // record waits for that one: a second prompt for the same call is not sent behind it.
    const cardWaits = askedOwed === 'failed' || askedAgain === 'failed'
    const goal = await goalNow($)
    // #3864: a card worked through under a /goal still set asks nothing, then or once the goal is
    // cleared: the goal's own check is what asks. One that could not be read leaves the card's
    // prompt for a turn end where it can.
    if (goal.state === 'set') await spendCardNow($)
    // With a /goal set or unreadable the box is the goal's, so no prompt for a request's box waits.
    if (goal.state !== 'none') return r
    // #3843: kept here before anything is weighed, so a met goal whose prompt does not go out at
    // this turn's end is still asked for after a new /goal has replaced it in Claude Code's record.
    await keepMet($, goal)
    if (goal.met || (await metWaiting($, goal))) {
      await askMet($, e, sends, goal)
      // #3864: once no met goal's box is still to be shown, a steps card worked through is asked
      // about as it is with no goal at all. Until then its record waits (askAfterCard, metOwed).
      if (!cardWaits) await askAfterCard($, e, sends, goal)
      return r
    }
    const askedDone = await askIfDone($, e, sends)
    if (askedDone === 'sent') await spendCardNow($)
    else if (askedDone === 'none' && !cardWaits) await askAfterCard($, e, sends, goal)
    return r
  })
}
