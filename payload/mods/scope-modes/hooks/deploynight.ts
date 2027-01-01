import { NUMBER, pinnedOf, prEndpoint, record, type GhJson } from './adminmerge.ts'
import type { PinnedForm } from './mergedeploy.ts'
import type { Cmd } from './nobuild.ts'
import { etWhen } from './sleep.ts'

// Sleep mode (#4920): the night's record of each merge that deploys, how each deploy ended, and the
// stop after one that failed. It holds only a repository whose night policy is merge only, whose
// merge deploys, and whose entry says deployingMerge and lists its deploy checks (mergedeploy.ts,
// deploysPinned and deployChecksOf); every other repository never reaches this file.
//
// THE RECORD is one folder for the whole Mac, named by the night, so a new night starts empty. Each
// merge let through there is one file, written before the merge is let through and by its own
// operation, so a crash after the merge leaves it. A file is only ever created under a name that
// says what it is, never replaced, so two sessions writing at once and a write made twice leave
// exactly one. Beside the entries sit five more kinds, written the same way: a deploy once read as
// failed, which is what keeps the stop for the rest of the night whatever GitHub shows later; a
// deploy once read as ended (live, or a merge that deployed nothing), which is final and so is not
// asked of GitHub again; a merge refused for the night, with the deploy it was held behind; a merge
// let past a deploy as a revert or a fix, with which deploy it named and how; and each later ask of
// a merge already in the record that was let through again, which is when that merge may land. A
// held record stands until the merge it names is let through after it.
//
// HOW A DEPLOY ENDED is read from GitHub, never taken from a session, and only from the checks the
// repository's entry lists as its deploy: a commit on a default branch also carries scheduled jobs
// and bots whose failure says nothing about the deploy. Each listed name is asked for on the merge
// commit. Failed when any run of one finished as a failure. A run that was skipped is read by the
// other checks of its own workflow run: GitHub skips a job when a job it needs failed, and also
// when the job's own condition leaves it out, as a deploy job filtered by path is on most merges.
// So a skip beside a check that failed or timed out is a failed deploy, said as a skip, and any
// other skip took no part in the merge: it neither fails, confirms nor holds the deploy. Otherwise
// the newest run of each name decides: unconfirmed while one is running, has not reported or was
// canceled, and whenever GitHub could not be asked or answered something this cannot read, the
// checks of a skipped check's run included; live when at least one passed and the rest passed or
// took no part. With every listed check skipped and no part taken, the merge deployed nothing.
// No listed check never reads as every check. A pull request GitHub shows unmerged deployed
// nothing.
//
// THE STOP: before a merge is let through, every other merge of that repository tonight is read.
// One unconfirmed refuses it until that deploy has finished, in words that say the same command may
// be sent again, and so does one let through in the last few minutes that GitHub does not show
// merged yet, whose deploy cannot be read at all. An unconfirmed reading that waiting will not
// change (no run of the name, a canceled one) refuses for the night once enough time has passed
// since the merge. One failed refuses it for the rest of the night. Past a failed or an unconfirmed
// deploy goes only a pull request that reverts it or names it as the failure it fixes, on a line of
// its own in its body that a reader of the description sees, and that GitHub shows was opened after
// that merge, so a failed deploy can always be repaired by a pull request made to repair it. A
// repository's record that cannot be read or written refuses the merges of that repository, and
// never reads as an empty night; another repository is judged from its own files alone.
//
// Pure: the folder is reached through `DeployStore` and GitHub through `GhJson`, which register.ts
// and hooks/lib/sleep-deploys.mjs each hand in, and the time is the asker's `now`.

/**
 * The night's folder. `list` gives every name in it, none when the folder is not there yet. `read`
 * gives a file's text, null when it is not there. `create` makes a file that is not there and
 * answers true, and answers false, changing nothing, when one of that name already is. Each rejects
 * when it could not do that.
 */
export type DeployStore = {
  list: () => Promise<string[]>
  read: (name: string) => Promise<string | null>
  create: (name: string, text: string) => Promise<boolean>
}

/** One merge that deploys, let through overnight: where, which pull request, when, by which session, and the checks its deploy is read by. */
export type DeployEntry = { v: number; repo: string; pr: number; at: number; session: string; checks: string[] }
/** A deploy read as failed, with what GitHub showed at that moment. `skipped` where what it showed was a deploy check skipped beside a check that failed, not a deploy check that failed. */
export type FailedMark = { v: number; repo: string; pr: number; at: number; why: string; skipped?: true }
/** A deploy read as ended for good: live, or a merge whose every deploy check was skipped where no check failed. */
export type EndedMark = { v: number; repo: string; pr: number; at: number; how: 'live' | 'skipped'; why: string }
/** A merge refused for the night: the pull request held, and the one (`past`) whose deploy it was held behind. */
export type HeldMerge = { v: number; repo: string; pr: number; at: number; session: string; past: number }
/** A merge let past the deploy of pull request `past`, as a revert of it or a fix naming it. */
export type PastMerge = { v: number; repo: string; pr: number; at: number; session: string; past: number; how: 'revert' | 'fix' }
/** A later ask of a merge already in the record that was let through again, at `at`. */
export type ThroughMark = { v: number; repo: string; pr: number; at: number; session: string }
export type Night = { entries: DeployEntry[]; failed: FailedMark[]; ended: EndedMark[]; held: HeldMerge[]; past: PastMerge[]; through: ThroughMark[] }

type Kind = 'entry' | 'failed' | 'ended' | 'held' | 'past' | 'through'
const SLUG = /^[\w.-]+\/[\w.-]+$/
const KIND = /\.(entry|failed|ended|(?:held|past|through)-[1-9]\d*)\.json$/
const sameRepo = (a: string, b: string) => a.toLowerCase() === b.toLowerCase()
const said = (err: unknown) => (err instanceof Error ? err.message : String(err))

/**
 * The night's folder under sleep's own state folder, named by the night as its notes file is
 * (sleep.ts, notesOf), which hooks/lib/sleep-report.py names the same way to find it.
 */
export const deploysDirOf = (sleepDir: string, generation: string): string => `${sleepDir.replace(/\/+$/, '')}/deploys/${generation.replace(/[^\w.-]/g, '_')}`

/**
 * The one name a record of this kind for this pull request is written under. An owner and a name
 * never hold an `@`. A `held` and a `past` record also carry the pull request whose deploy the
 * merge was held behind or let past, so one merge and two deploys leave two, and a `through`
 * record the time of that ask, so each later ask leaves its own.
 */
export const fileOf = (repo: string, pr: number, kind: Kind, n?: number): string =>
  `${repo.toLowerCase().replace('/', '@')}@${pr}.${kind}${kind === 'held' || kind === 'past' || kind === 'through' ? `-${n}` : ''}.json`

const isPr = (n: unknown): n is number => typeof n === 'number' && Number.isSafeInteger(n) && n > 0
const isAt = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n)
const isChecks = (v: unknown): v is string[] => Array.isArray(v) && v.length > 0 && v.every(s => typeof s === 'string' && s.trim() !== '')

// The repository a record's file says it belongs to, by the name fileOf gives it. Read in lower
// case, so a name spelled in another case is still that repository's to answer for.
const repoOfName = (name: string): string | undefined => {
  const m = /^([\w.-]+)@([\w.-]+)@/.exec(name.toLowerCase())
  return m ? `${m[1]}/${m[2]}` : undefined
}

// The names of the night's records, or why its folder cannot be listed.
const listRecords = async (store: DeployStore): Promise<string[] | { why: string }> => {
  try {
    return (await store.list()).filter(name => KIND.test(name)).sort()
  } catch (err) {
    return { why: `its folder could not be listed (${said(err)})` }
  }
}

/**
 * The night as recorded, or why it cannot be read: the whole of it, or with `repo` the records of
 * that one repository, read without any other's, so a record that cannot be read stops only the
 * repository it belongs to. A folder not made yet is a night with no merge in it.
 */
export const readNight = async (store: DeployStore, repo?: string): Promise<Night | { why: string }> => {
  const names = await listRecords(store)
  if (!Array.isArray(names)) return names
  return readRecords(store, repo === undefined ? names : names.filter(name => repoOfName(name) === repo.toLowerCase()))
}

const readRecords = async (store: DeployStore, names: string[]): Promise<Night | { why: string }> => {
  const night: Night = { entries: [], failed: [], ended: [], held: [], past: [], through: [] }
  for (const name of names) {
    const kind = KIND.exec(name)?.[1]?.replace(/-\d+$/, '') as Kind | undefined
    if (!kind) continue
    let text: string | null
    try {
      text = await store.read(name)
    } catch (err) {
      return { why: `${name} could not be read (${said(err)})` }
    }
    if (text === null) return { why: `${name} went while it was read` }
    let j: unknown
    try {
      j = JSON.parse(text)
    } catch {
      return { why: `${name} is not JSON` }
    }
    const o = record(j)
    const own =
      kind === 'entry'
        ? typeof o?.session === 'string' && isChecks(o.checks)
        : kind === 'failed'
          ? typeof o?.why === 'string' && (o.skipped === undefined || o.skipped === true)
          : kind === 'ended'
            ? typeof o?.why === 'string' && (o.how === 'live' || o.how === 'skipped')
            : kind === 'held'
              ? typeof o?.session === 'string' && isPr(o.past)
              : kind === 'through'
                ? typeof o?.session === 'string'
                : typeof o?.session === 'string' && isPr(o?.past) && (o.how === 'revert' || o.how === 'fix')
    const known = !!o && typeof o.v === 'number' && o.v >= 1 && typeof o.repo === 'string' && SLUG.test(o.repo) && isPr(o.pr) && isAt(o.at) && own
    if (!o || !known) return { why: `${name} is not a record this reader knows` }
    const repo = o.repo as string
    const pr = o.pr as number
    const n = kind === 'held' || kind === 'past' ? (o.past as number) : kind === 'through' ? (o.at as number) : undefined
    if (fileOf(repo, pr, kind, n) !== name) return { why: `${name} holds the record of another pull request` }
    const base = { v: o.v as number, repo, pr, at: o.at as number }
    if (kind === 'entry') night.entries.push({ ...base, session: o.session as string, checks: o.checks as string[] })
    else if (kind === 'failed') night.failed.push({ ...base, why: o.why as string, ...(o.skipped === true ? { skipped: true as const } : {}) })
    else if (kind === 'ended') night.ended.push({ ...base, how: o.how as EndedMark['how'], why: o.why as string })
    else if (kind === 'held') night.held.push({ ...base, session: o.session as string, past: o.past as number })
    else if (kind === 'through') night.through.push({ ...base, session: o.session as string })
    else night.past.push({ ...base, session: o.session as string, past: o.past as number, how: o.how as PastMerge['how'] })
  }
  return night
}

/**
 * How one overnight deploy ended, as GitHub shows it now. `live` and `skipped` (the merge deployed
 * nothing) are final; `failed` is kept by the caller, and says `skipped` where what GitHub showed
 * was a deploy check skipped beside a check that failed; `unconfirmed` and `unmerged` can still
 * change. An unconfirmed reading that waiting will not change carries `since`, when GitHub says the
 * pull request merged.
 */
export type Outcome =
  | { kind: 'unmerged' }
  | { kind: 'live'; why: string }
  | { kind: 'skipped'; why: string }
  | { kind: 'failed'; why: string; skipped?: true }
  | { kind: 'unconfirmed'; why: string; since?: number }

const SHA = /^[0-9a-f]{40}$/i
// The ways a finished check says the deploy failed. A canceled one says nothing either way: a later
// push cancels a running workflow, which is no fault of the deploy it interrupted.
const FAILED = new Set(['failure', 'timed_out', 'action_required', 'startup_failure'])
const PASSED = new Set(['success', 'neutral'])

/** Where GitHub is asked for the runs of one check name on one commit. */
export const checkEndpoint = (repo: string, sha: string, name: string): string => `repos/${repo}/commits/${sha}/check-runs?check_name=${encodeURIComponent(name)}&per_page=100`

/** Where GitHub is asked for the checks of one workflow run, which it calls a check suite. */
export const suiteEndpoint = (repo: string, suite: number): string => `repos/${repo}/check-suites/${suite}/check-runs?per_page=100`

// What the checks of one workflow run say beside a skipped one: the first that failed or timed out
// (`failed`), one that has not finished (`going`), one that was canceled (`canceled`), the ids of
// the checks listed when all finished and none of those is among them (`ids`), or why that could
// not be read.
type Beside = { failed: string } | { going: string } | { canceled: string } | { ids: Set<number> } | { why: string }
const BROKE = new Map([
  ['failure', 'failed'],
  ['timed_out', 'timed out'],
])

const readSuite = async (repo: string, suite: number, api: GhJson): Promise<Beside> => {
  const a = await api(suiteEndpoint(repo, suite))
  if ('why' in a) return { why: a.why }
  const unreadable: Beside = { why: "GitHub's answer could not be read" }
  const o = record(a.json)
  if (!o || typeof o.total_count !== 'number' || !Array.isArray(o.check_runs)) return unreadable
  const ids = new Set<number>()
  let failed: string | undefined
  let going: string | undefined
  let canceled: string | undefined
  for (const run of o.check_runs) {
    const r = record(run)
    if (!r || typeof r.id !== 'number' || typeof r.name !== 'string' || typeof r.status !== 'string') return unreadable
    ids.add(r.id)
    if (r.status !== 'completed') {
      going ??= `the check ${r.name} has not finished`
      continue
    }
    const broke = typeof r.conclusion === 'string' ? BROKE.get(r.conclusion) : undefined
    if (broke) failed ??= `the check ${r.name} ${broke}`
    if (r.conclusion === 'cancelled') canceled ??= `the check ${r.name} was canceled`
  }
  // A failure listed is a failure though the list was cut short, and a check listed as still going
  // can yet fail. A list cut short that shows neither says nothing of the checks left off.
  if (failed) return { failed }
  if (going) return { going }
  if (o.total_count > o.check_runs.length) return { why: 'GitHub did not list every check of that run' }
  // A job skipped because the job it needs was canceled did not run, as a canceled deploy check
  // did not finish.
  if (canceled) return { canceled }
  return { ids }
}

// `stuck` marks an unconfirmed reading that waiting will not change. `skipped` is a check that took
// no part in the merge: every run of it was skipped in a workflow run where no check failed.
type Reading = { kind: 'passed' | 'skipped' } | { kind: 'failed'; why: string; skipped?: true } | { kind: 'unconfirmed'; why: string; stuck?: true }

// What the runs of one listed check say, on the commit the words name. `suites` holds each workflow
// run's checks already asked for, so one run is asked about once however many names it skipped.
const readCheck = async (repo: string, sha: string, name: string, commit: string, api: GhJson, suites: Map<number, Promise<Beside>>): Promise<Reading> => {
  const a = await api(checkEndpoint(repo, sha, name))
  if ('why' in a) return { kind: 'unconfirmed', why: `GitHub could not be asked about its check ${name} on ${commit} (${a.why})` }
  const unreadable: Reading = { kind: 'unconfirmed', why: `GitHub's answer about its check ${name} on ${commit} could not be read` }
  const o = record(a.json)
  if (!o || typeof o.total_count !== 'number' || !Array.isArray(o.check_runs)) return unreadable
  let newest: Record<string, unknown> | undefined
  let failed: Record<string, unknown> | undefined
  let going: Record<string, unknown> | undefined
  const skipped: Record<string, unknown>[] = []
  for (const run of o.check_runs) {
    const r = record(run)
    if (!r || typeof r.name !== 'string' || typeof r.status !== 'string' || typeof r.id !== 'number') return unreadable
    if (r.name !== name) continue
    if (r.status === 'completed' && r.conclusion === 'skipped') {
      skipped.push(r)
      continue
    }
    if (r.status !== 'completed') {
      if (!going || r.id > (going.id as number)) going = r
      continue
    }
    if (!newest || r.id > (newest.id as number)) newest = r
    if (typeof r.conclusion === 'string' && FAILED.has(r.conclusion) && (!failed || r.id > (failed.id as number))) failed = r
  }
  // Two workflows can each carry a job of this name, and one workflow can run twice on a commit, so
  // a newer run that passed does not answer for another that failed, was skipped beside a failure,
  // or is still going and can yet fail.
  if (failed) return { kind: 'failed', why: `its check ${name} is ${failed.conclusion} on ${commit}` }
  let unread: string | undefined
  let halted: string | undefined
  for (const r of skipped) {
    const suite = record(r.check_suite)?.id
    let beside: Beside
    if (typeof suite !== 'number') beside = { why: 'GitHub named no run for it' }
    else {
      const asked = suites.get(suite) ?? readSuite(repo, suite, api)
      suites.set(suite, asked)
      beside = await asked
    }
    if ('failed' in beside) return { kind: 'failed', skipped: true, why: `its check ${name} was skipped on ${commit}, in a run where ${beside.failed}` }
    if ('going' in beside) {
      unread ??= `its check ${name} was skipped on ${commit}, in a run where ${beside.going}, so whether a check fails there is not known yet`
      continue
    }
    if ('canceled' in beside) {
      halted ??= `its check ${name} was skipped on ${commit}, in a run where ${beside.canceled}, so nothing shows the deploy ran`
      continue
    }
    const why = 'why' in beside ? beside.why : beside.ids.has(r.id as number) ? undefined : 'GitHub did not list the skipped check among them'
    if (why) unread ??= `its check ${name} was skipped on ${commit}, and whether a check failed in its run could not be read (${why})`
  }
  // Never guessed either way. Another ask may read it, so it is not one waiting will not change.
  if (unread) return { kind: 'unconfirmed', why: unread }
  if (going) return { kind: 'unconfirmed', why: `its check ${name} is ${going.status} on ${commit}` }
  if (halted) return { kind: 'unconfirmed', stuck: true, why: halted }
  // The newest run could be one of those left off a list cut short.
  if (o.total_count > o.check_runs.length) return { kind: 'unconfirmed', stuck: true, why: `GitHub did not list every run of its check ${name} on ${commit}` }
  if (!newest) return skipped.length ? { kind: 'skipped' } : { kind: 'unconfirmed', stuck: true, why: `its check ${name} has not reported on ${commit}` }
  const ended = newest.conclusion
  if (typeof ended !== 'string') return unreadable
  if (PASSED.has(ended)) return { kind: 'passed' }
  if (ended === 'cancelled') return { kind: 'unconfirmed', stuck: true, why: `its check ${name} was canceled on ${commit}, so nothing shows the deploy is live` }
  return { kind: 'unconfirmed', stuck: true, why: `its check ${name} ended as ${ended} on ${commit}, which says neither that the deploy is live nor that it failed` }
}

/**
 * The outcome of the deploy a merged pull request started: what the runs of each check in `checks`,
 * the repository's deploy checks, say on its merge commit. No other check is asked about. A pull
 * request not merged is read no further, since the merge commit GitHub names for an open one is
 * only its trial merge.
 */
export const deployOutcome = async (repo: string, pr: number, checks: string[], api: GhJson): Promise<Outcome> => {
  if (!checks.length) return { kind: 'unconfirmed', why: `no deploy check is listed for ${repo}, so nothing can show its deploy is live` }
  const a = await api(prEndpoint(repo, pr))
  if ('why' in a) return { kind: 'unconfirmed', why: `GitHub could not be asked about it (${a.why})` }
  const o = record(a.json)
  if (!o || typeof o.merged !== 'boolean') return { kind: 'unconfirmed', why: "GitHub's answer about it could not be read" }
  if (!o.merged) return { kind: 'unmerged' }
  const sha = o.merge_commit_sha
  if (typeof sha !== 'string' || !SHA.test(sha)) return { kind: 'unconfirmed', why: 'GitHub named no merge commit for it' }
  const commit = `its merge commit ${sha.toLowerCase().slice(0, 12)}`
  const mergedAt = typeof o.merged_at === 'string' ? Date.parse(o.merged_at) : Number.NaN
  let unconfirmed: string | undefined
  let stuck: string | undefined
  let besideFailure: string | undefined
  const passed: string[] = []
  const noPart: string[] = []
  const suites = new Map<number, Promise<Beside>>()
  for (const name of checks) {
    const r = await readCheck(repo, sha, name, commit, api, suites)
    // A failure read is a failure, whatever else is still running or could not be read beside it,
    // and one that failed outright is said before one that was skipped beside a failure.
    if (r.kind === 'failed' && !r.skipped) return { kind: 'failed', why: r.why }
    if (r.kind === 'failed') besideFailure ??= r.why
    if (r.kind === 'unconfirmed') unconfirmed ??= r.why
    if (r.kind === 'unconfirmed' && r.stuck) stuck ??= r.why
    if (r.kind === 'passed') passed.push(name)
    if (r.kind === 'skipped') noPart.push(name)
  }
  if (besideFailure) return { kind: 'failed', skipped: true, why: besideFailure }
  // One listed check that waiting will not change leaves the deploy unconfirmed whatever the rest do.
  if (stuck && Number.isFinite(mergedAt)) return { kind: 'unconfirmed', why: stuck, since: mergedAt }
  if (unconfirmed) return { kind: 'unconfirmed', why: unconfirmed }
  const its = (names: string[]) => `${names.length === 1 ? 'its check' : 'its checks'} ${names.join(', ')}`
  const one = noPart.length === 1
  if (!passed.length) return { kind: 'skipped', why: `${its(noPart)} ${one ? 'was' : 'were'} skipped on ${commit}${one ? ' in' : ', each in'} a run where no check failed` }
  const beside = noPart.length ? `, and ${noPart.join(', ')} ${one ? 'was' : 'were'} skipped there${one ? ' in' : ', each in'} a run where no check failed` : ''
  return { kind: 'live', why: `${its(passed)} passed on ${commit}${beside}` }
}

/** The line a revert carries, as GitHub's Revert button writes it into the pull request it opens. */
export const revertLine = (repo: string, pr: number): string => `Reverts ${repo}#${pr}`
/** The one line by which a pull request names the overnight deploy it fixes. */
export const fixLine = (pr: number): string => `Fixes the overnight deploy of #${pr}`

// The lines of a description as its reader sees them: nothing inside an HTML comment, and nothing
// inside a code fence. A comment or a fence left open runs to the end, as GitHub renders it.
const shownLines = (body: string): string[] => {
  const shown: string[] = []
  let fence: { mark: string; length: number } | undefined
  let comment = false
  for (const line of body.split(/\r?\n/)) {
    if (fence) {
      const close = /^\s*(`+|~+)\s*$/.exec(line)?.[1]
      if (close && close[0] === fence.mark && close.length >= fence.length) fence = undefined
      continue
    }
    let rest = line
    let text = ''
    for (;;) {
      if (comment) {
        const end = rest.indexOf('-->')
        if (end < 0) break
        comment = false
        rest = rest.slice(end + 3)
      }
      const start = rest.indexOf('<!--')
      if (start < 0) {
        text += rest
        break
      }
      text += rest.slice(0, start)
      rest = rest.slice(start + 4)
      comment = true
    }
    // A fence opens on a line that starts with its marks; backticks later on the line make it a code span.
    const open = /^\s*(`{3,}|~{3,})(.*)$/.exec(text)
    if (open && !(open[1]?.startsWith('`') && open[2]?.includes('`'))) {
      fence = { mark: (open[1] as string)[0] as string, length: (open[1] as string).length }
      continue
    }
    shown.push(text.trim())
  }
  return shown
}

/**
 * How a pull request's body says it may merge past the deploy of pull request `pr` in `repo`: as a
 * revert of it, as a fix naming it, or not at all. Each is a whole line a reader of the description
 * sees, so a sentence that only mentions one is neither, and nor is a line inside a comment or a
 * code fence.
 */
export const getsPast = (body: string, repo: string, pr: number): 'revert' | 'fix' | undefined => {
  const lines = shownLines(body)
  const revert = revertLine(repo, pr)
  // GitHub spells the repository as it is named, which may differ in case from tonight's lists.
  if (lines.some(l => l.startsWith('Reverts ') && l.toLowerCase() === revert.toLowerCase())) return 'revert'
  return lines.includes(fixLine(pr)) ? 'fix' : undefined
}

/** A merge asking to be let through: where, which pull request, by which session, when, and the repository's deploy checks. */
export type StopAsk = { repo: string; pr: number; session: string; now: number; checks: string[] }

/** A deploy a merge was let past, and whether as a revert of it or a fix naming it. */
export type Past = { pr: number; how: 'revert' | 'fix' }

/**
 * Whether the merge is let through. Allowed, `recorded` says it is in the night's record (false
 * only for a pull request already merged, which merges nothing) and `past` the deploys it was let
 * past. Refused, `why` completes "this would merge it, and" and `next` says what to do; `again` is
 * true where the same command may be sent again later, which an overnight refusal otherwise never
 * allows.
 */
export type Stop =
  | { letThrough: true; recorded: boolean; past: Past[] }
  | { letThrough: false; cause: 'record' | 'failed' | 'unconfirmed' | 'unread'; again: boolean; blocker?: number; why: string; next: string }

/**
 * How long a merge let through counts as one that may not have landed yet. A typed admin merge
 * lands within seconds of being let through, so for these minutes another pull request's entry
 * that GitHub shows unmerged is a merge on its way, whose deploy cannot be read.
 */
export const RECENT_MS = 5 * 60_000

/**
 * How long after a merge a deploy that waiting will not confirm stops being one to send again for.
 * A deploy job can wait hours for a runner and still go live, and calling the night over too early
 * costs every later merge there, where waiting longer costs only another send.
 */
export const STALLED_MS = 180 * 60_000

const LEAVE = 'Leave the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work.'
const STAYS = 'write a note for the morning report saying what is waiting and why, and carry on with other work.'
const SOON = 'This refusal is not final: send the same command again in a few minutes.'
const pastSaid = (repo: string, pr: number) =>
  `A pull request opened after #${pr} merged that reverts it or fixes it says so in its body, on a line of its own, and may merge now: "${revertLine(repo, pr)}", as GitHub's Revert button writes it, or "${fixLine(pr)}".`

// The last time a merge in the record was let through: its entry's, or a later ask's.
const lastThrough = (night: Night, e: { repo: string; pr: number; at: number }): number =>
  Math.max(e.at, ...night.through.filter(t => sameRepo(t.repo, e.repo) && t.pr === e.pr).map(t => t.at))

// A held record stands until the merge it names is let through after it. The same instant leaves it
// standing: a merge shown as waiting that went through is the smaller fault of the two.
const stillHeld = (night: Night, h: HeldMerge): boolean => {
  const e = night.entries.find(x => sameRepo(x.repo, h.repo) && x.pr === h.pr)
  return !e || lastThrough(night, e) <= h.at
}

// How a failed deploy is said: one whose check was skipped is said as that, never as a failure seen.
const wentWrong = (f: { why: string; skipped?: true }): string => (f.skipped ? `did not run (${f.why}), which is read as a failed deploy` : `failed (${f.why})`)

/**
 * The one judgement of a merge where a merge deploys, asked wherever one is let through: at the
 * first overnight check of either pinned form, and as the merge helper's last ask before its merge.
 * Letting it through writes it to the night's record first.
 */
export const judgeDeployStop = async (ask: StopAsk, store: DeployStore, api: GhJson): Promise<Stop> => {
  const { repo, pr, checks } = ask
  if (!checks.length) return { letThrough: false, cause: 'record', again: false, why: `no deploy check is listed for ${repo}, so how a deploy there ended could not be read`, next: LEAVE }
  const night = await readNight(store, repo)
  if ('why' in night) return { letThrough: false, cause: 'record', again: false, why: `the record of tonight's deploys could not be read (${night.why}), so whether an earlier deploy in ${repo} failed is not known`, next: LEAVE }

  const mine = await api(prEndpoint(repo, pr))
  const own = 'why' in mine ? null : record(mine.json)
  if (!own || typeof own.merged !== 'boolean')
    return {
      letThrough: false,
      cause: 'unread',
      again: true,
      why: `GitHub could not be asked about PR #${pr} (${'why' in mine ? mine.why : 'its answer could not be read'}), so it could not be judged`,
      next: 'This refusal is not final: send the same command again once GitHub answers.',
    }
  // Already merged, it merges nothing now, so it is no deploy of this night's to record.
  if (own.merged) return { letThrough: true, recorded: false, past: [] }
  const body = typeof own.body === 'string' ? own.body : ''

  // Every other pull request let through there tonight: never its own entry, which the first ask
  // of this same merge wrote.
  const others = night.entries.filter(e => sameRepo(e.repo, repo) && e.pr !== pr).sort((a, b) => a.at - b.at || a.pr - b.pr)
  const failed: { pr: number; why: string; skipped?: true }[] = []
  const unconfirmed: { pr: number; why: string; since?: number }[] = []
  const onItsWay: { pr: number; at: number }[] = []
  let unwritten = ''
  for (const e of others) {
    const mark = night.failed.find(f => sameRepo(f.repo, repo) && f.pr === e.pr)
    if (mark) {
      failed.push({ pr: e.pr, why: mark.why, ...(mark.skipped ? { skipped: true as const } : {}) })
      continue
    }
    if (night.ended.some(d => sameRepo(d.repo, repo) && d.pr === e.pr)) continue
    const outcome = await deployOutcome(repo, e.pr, checks, api)
    if (outcome.kind === 'unconfirmed') unconfirmed.push({ pr: e.pr, why: outcome.why, ...(outcome.since !== undefined ? { since: outcome.since } : {}) })
    else if (outcome.kind === 'unmerged') {
      // Counted from the last time it was let through, which is when its merge may land.
      const at = lastThrough(night, e)
      if (ask.now - at < RECENT_MS) onItsWay.push({ pr: e.pr, at })
    } else if (outcome.kind === 'failed') {
      failed.push({ pr: e.pr, why: outcome.why, ...(outcome.skipped ? { skipped: true as const } : {}) })
      // Written the moment it is seen, so a check run again later does not lift the stop.
      try {
        await store.create(fileOf(repo, e.pr, 'failed'), JSON.stringify({ v: 1, repo: e.repo, pr: e.pr, at: ask.now, why: outcome.why, ...(outcome.skipped ? { skipped: true as const } : {}) } satisfies FailedMark))
      } catch (err) {
        unwritten = ` That failure could not be written to the record of tonight's deploys (${said(err)}), so it holds only while GitHub still shows it.`
      }
    } else {
      // Final, so kept to save asking GitHub again. One that could not be kept is only asked
      // about again at the next merge, and the write of this merge's own entry below still
      // refuses where the record cannot be written at all.
      await store.create(fileOf(repo, e.pr, 'ended'), JSON.stringify({ v: 1, repo: e.repo, pr: e.pr, at: ask.now, how: outcome.kind, why: outcome.why } satisfies EndedMark)).catch(() => false)
    }
  }

  // A merge refused for the night is kept for the morning report, behind the deploy that held it.
  const keepHeld = async (behind: number): Promise<string> => {
    try {
      await store.create(fileOf(repo, pr, 'held', behind), JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session, past: behind } satisfies HeldMerge))
      return ''
    } catch (err) {
      return ` That this merge was held could not be written for the morning report (${said(err)}).`
    }
  }
  // Whether this pull request gets past the deploy of pull request `b`: by its line, and by GitHub
  // showing it opened after `b` merged. The line is the session's to write, where neither time is,
  // so a pull request already open when that merge landed is no revert or fix of its deploy.
  const opened = typeof own.created_at === 'string' ? Date.parse(own.created_at) : Number.NaN
  const proofOf = async (b: number): Promise<{ how: Past['how'] } | { not: string } | { stop: Stop }> => {
    const how = getsPast(body, repo, b)
    if (!how) return { not: '' }
    const does = how === 'revert' ? 'reverts' : 'fixes'
    const unproven = (when: string, why: string): { stop: Stop } => ({
      stop: {
        letThrough: false,
        cause: 'unread',
        again: true,
        blocker: b,
        why: `PR #${pr} says it ${does} the deploy of PR #${b}, but when ${when} could not be read from GitHub (${why}), so that it was opened after that deploy is not proven`,
        next: 'This refusal is not final: send the same command again once GitHub shows that time.',
      },
    })
    if (!Number.isFinite(opened)) return unproven(`PR #${pr} was opened`, 'its answer gives no time it was opened at')
    const named = await api(prEndpoint(repo, b))
    if ('why' in named) return unproven(`PR #${b} merged`, named.why)
    const at = record(named.json)?.merged_at
    const merged = typeof at === 'string' ? Date.parse(at) : Number.NaN
    if (!Number.isFinite(merged)) return unproven(`PR #${b} merged`, 'its answer gives no time it merged at')
    if (opened > merged) return { how }
    return { not: `, and PR #${pr} does not get past it: its description says it ${does} #${b}, but GitHub shows it was opened at ${etWhen(opened)} and #${b} merged at ${etWhen(merged)}, so it was not opened after the deploy it says it ${does}` }
  }
  const past: Past[] = []
  for (const b of failed) {
    const proof = await proofOf(b.pr)
    if ('stop' in proof) return proof.stop
    if ('how' in proof) {
      past.push({ pr: b.pr, how: proof.how })
      continue
    }
    const unkept = await keepHeld(b.pr)
    return {
      letThrough: false,
      cause: 'failed',
      again: false,
      blocker: b.pr,
      why: `the deploy of PR #${b.pr}, merged there earlier tonight, ${wentWrong(b)}, so nothing more merges in ${repo} tonight except a pull request that reverts #${b.pr} or fixes it${proof.not}`,
      next: `${pastSaid(repo, b.pr)} Any other pull request stays open: ${STAYS}${unwritten}${unkept}`,
    }
  }
  for (const b of unconfirmed) {
    const proof = await proofOf(b.pr)
    if ('stop' in proof) return proof.stop
    if ('how' in proof) {
      past.push({ pr: b.pr, how: proof.how })
      continue
    }
    // Sending again helps only while the deploy can still finish.
    if (b.since !== undefined && ask.now - b.since >= STALLED_MS) {
      const unkept = await keepHeld(b.pr)
      return {
        letThrough: false,
        cause: 'unconfirmed',
        again: false,
        blocker: b.pr,
        why: `the deploy of PR #${b.pr} is still unconfirmed ${STALLED_MS / 3_600_000} hours or more after it merged there at ${etWhen(b.since)} (${b.why}), which waiting will not change${proof.not}`,
        next: `This refusal is final for tonight: leave the green PR open and ${STAYS} ${pastSaid(repo, b.pr)}${unkept}`,
      }
    }
    return {
      letThrough: false,
      cause: 'unconfirmed',
      again: true,
      blocker: b.pr,
      why: `the deploy of PR #${b.pr}, merged there earlier tonight, is still unconfirmed (${b.why})${proof.not}`,
      next: `This refusal is not final: send the same command again once that deploy has finished. ${pastSaid(repo, b.pr)}`,
    }
  }
  // No line gets a merge past one on its way: there is no deploy yet to revert or fix.
  const coming = onItsWay[0]
  if (coming)
    return {
      letThrough: false,
      cause: 'unconfirmed',
      again: true,
      blocker: coming.pr,
      why: `PR #${coming.pr} was let through there moments ago, at ${etWhen(coming.at)}, and GitHub does not show it merged yet, so its deploy cannot be read`,
      next: SOON,
    }

  // Let through: written first, and read back, so what merges next is in the record. A write that
  // found the entry already there is the same merge asked about again: the entry stands as it is,
  // and this later time is written beside it, since the merge may land from now. What it was let
  // past is written before it, so no entry stands for a merge whose way past a deploy is not on
  // record.
  const unrecorded = (why: string): Stop => ({ letThrough: false, cause: 'record', again: false, why: `this merge could not be written to the record of tonight's deploys (${why}), so it was not let through`, next: LEAVE })
  const name = fileOf(repo, pr, 'entry')
  let kept: string | null
  try {
    for (const p of past) await store.create(fileOf(repo, pr, 'past', p.pr), JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session, past: p.pr, how: p.how } satisfies PastMerge))
    const first = await store.create(name, JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session, checks } satisfies DeployEntry))
    if (!first) await store.create(fileOf(repo, pr, 'through', ask.now), JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session } satisfies ThroughMark))
    kept = await store.read(name)
  } catch (err) {
    return unrecorded(said(err))
  }
  if (kept === null) return unrecorded(`${name} was not there once written`)

  // Two asks made side by side each read the record before the other wrote to it. So it is read
  // once more: another pull request let through there now, by an entry or a later ask, that was
  // not there before is a merge let through at the same moment, and each of the two is refused and
  // may be sent again.
  const after = await readNight(store, repo)
  if ('why' in after) return { letThrough: false, cause: 'record', again: false, why: `the record of tonight's deploys could not be read back (${after.why}), so whether another merge in ${repo} was let through at the same moment is not known`, next: LEAVE }
  const throughOthers = (n: Night) => [...n.entries, ...n.through].filter(t => sameRepo(t.repo, repo) && t.pr !== pr)
  const seen = new Set(throughOthers(night).map(t => `${t.pr}@${t.at}`))
  const beside = throughOthers(after).find(t => !seen.has(`${t.pr}@${t.at}`))
  if (beside) return { letThrough: false, cause: 'unconfirmed', again: true, blocker: beside.pr, why: `PR #${beside.pr} was let through there at the same moment, so its deploy cannot be read yet`, next: SOON }
  return { letThrough: true, recorded: true, past }
}

export const stopDeny = (what: string, why: string, next?: string): string => `Blocked overnight: this would ${what}, and ${why}.${next ? ` ${next}` : ''}`

/**
 * The refusal of a call that makes more than one merge in one repository where a merge deploys, or
 * undefined for a call that makes at most one in each. Every merge of a call is judged before any
 * of it runs, so the second would land on the first with no deploy read between them.
 */
export const oneMergeACall = (merges: { repo: string }[]): { repo: string; count: number; why: string; next: string } | undefined => {
  for (const m of merges) {
    const count = merges.filter(o => sameRepo(o.repo, m.repo)).length
    if (count > 1)
      return {
        repo: m.repo,
        count,
        why: `a merge in ${m.repo} deploys, and how each deploy there ended is read before the next merge is let through, which one call making ${count} merges leaves no room for`,
        next: 'Send one merge a call, each on its own: this refusal is not final for any of them.',
      }
  }
  return undefined
}

/**
 * The pull request a pinned merge names by number, or the words refusing one that names none. The
 * helper's is its one argument that is a number; an admin merge's is the number or link it pins.
 */
export const prOfPinned = (command: Cmd, form: PinnedForm, repo: string): { pr: number } | { unnamed: string } => {
  const unnamed = {
    unnamed: `it does not name its pull request by number, and a merge in ${repo} deploys, so overnight each merge there is recorded by its number: name it, as the first argument of merge-when-ready.sh or as the number or link gh pr merge is given`,
  }
  if (form === 'helper') {
    const named = command.mergeHelper?.positionals ?? []
    const only = named.length === 1 ? (named[0] as string) : ''
    return NUMBER.test(only) ? { pr: Number(only) } : unnamed
  }
  const p = command.gh ? pinnedOf(command.gh) : { refuse: '' }
  return 'refuse' in p ? unnamed : { pr: p.pr }
}

const RANK = { failed: 0, unconfirmed: 1, live: 2, skipped: 3, unmerged: 4, unread: 5 } as const
// A record that could not be read leads the rows: what it hides may be worse than any row under it.
const UNREAD_RECORD = -1

/** One line of the morning report's lead. `look` marks one Dan is asked about in the morning: a failed or unconfirmed deploy, or a record that could not be read. */
export type ReportRow = { text: string; look: boolean; repo: string | null }

/**
 * What the morning report leads with: one row for each merge let through where a merge deploys,
 * failed first. With `api`, each deploy not already recorded as failed or ended is read from
 * GitHub now, by the checks its own entry was let through with; with null (a report rendered while
 * the night runs) nothing is asked and each says so. Nothing is written. No such merge is no row,
 * and a record that cannot be read is one row saying so.
 */
export const nightReport = async (store: DeployStore, api: GhJson | null): Promise<ReportRow[]> => {
  const names = await listRecords(store)
  if (!Array.isArray(names)) return [{ look: true, repo: null, text: `The record of tonight's deploys could not be read (${names.why}), so which merges deployed overnight and how each ended is not known.` }]
  const rows: { rank: number; repo: string; pr: number; row: ReportRow }[] = []
  // Each repository's records are read apart, as the stop reads them, so one that cannot be read
  // is said for that repository and the rest of the night is still reported.
  const byRepo = new Map<string, string[]>()
  for (const name of names) {
    const repo = repoOfName(name)
    if (repo) byRepo.set(repo, [...(byRepo.get(repo) ?? []), name])
    else rows.push({ rank: UNREAD_RECORD, repo: '', pr: 0, row: { look: true, repo: null, text: `The record of tonight's deploys holds ${name}, which names no repository, so it was not read.` } })
  }
  const nights: Night[] = []
  for (const [repo, own] of byRepo) {
    const night = await readRecords(store, own)
    if ('why' in night) rows.push({ rank: UNREAD_RECORD, repo, pr: 0, row: { look: true, repo, text: `The record of tonight's deploys in ${repo} could not be read (${night.why}), so which merges deployed there overnight and how each ended is not known.` } })
    else nights.push(night)
  }
  for (const { night, e } of nights.flatMap(night => night.entries.map(e => ({ night, e })))) {
    const mark = night.failed.find(f => sameRepo(f.repo, e.repo) && f.pr === e.pr)
    const done = night.ended.find(d => sameRepo(d.repo, e.repo) && d.pr === e.pr)
    const outcome: Outcome | { kind: 'unread' } = mark ? { kind: 'failed', why: mark.why, ...(mark.skipped ? { skipped: true as const } : {}) } : done ? { kind: done.how, why: done.why } : api ? await deployOutcome(e.repo, e.pr, e.checks, api) : { kind: 'unread' }
    const through = `let through at ${etWhen(e.at)}`
    const prs = (ns: number[]) => [...ns].sort((a, b) => a - b)
    const held = prs(night.held.filter(h => sameRepo(h.repo, e.repo) && h.past === e.pr && stillHeld(night, h)).map(h => h.pr))
    const over = night.past.filter(p => sameRepo(p.repo, e.repo) && p.past === e.pr).sort((a, b) => a.pr - b.pr)
    // What stands behind a deploy that went wrong: the merges held after it, and those let past it.
    const behind = `${held.length ? ` Held after it: ${held.map(h => `PR #${h}`).join(', ')}.` : ''}${over.length ? ` Let past it: ${over.map(p => `PR #${p.pr} as a ${p.how}`).join(', ')}.` : ''}`
    const own = night.past.filter(p => sameRepo(p.repo, e.repo) && p.pr === e.pr).sort((a, b) => a.past - b.past)
    const wentPast = own.map(p => ` It was let past the deploy of PR #${p.past} as a ${p.how}.`).join('')
    let line: string
    if (outcome.kind === 'failed') line = `the deploy of PR #${e.pr}, ${through}, ${wentWrong(outcome)}.${behind}`
    else if (outcome.kind === 'unconfirmed') line = `the deploy of PR #${e.pr}, ${through}, is unconfirmed (${outcome.why}).${behind}`
    else if (outcome.kind === 'live') line = `the deploy of PR #${e.pr}, ${through}, is live (${outcome.why}).`
    else if (outcome.kind === 'skipped') line = `PR #${e.pr}, ${through}, merged and did not deploy (${outcome.why}).`
    else if (outcome.kind === 'unmerged') line = `PR #${e.pr} was ${through} and GitHub shows it unmerged, so it deployed nothing.`
    else line = `PR #${e.pr} was ${through}; how its deploy ended is read from GitHub at wake.`
    rows.push({ rank: RANK[outcome.kind], repo: e.repo, pr: e.pr, row: { look: outcome.kind === 'failed' || outcome.kind === 'unconfirmed', repo: e.repo, text: `${e.repo}: ${line}${wentPast}` } })
  }
  return rows.sort((a, b) => a.rank - b.rank || a.repo.localeCompare(b.repo) || a.pr - b.pr).map(r => r.row)
}
