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
// exactly one. Beside the entries sit four more kinds, written the same way: a deploy once read as
// failed, which is what keeps the stop for the rest of the night whatever GitHub shows later; a
// deploy once read as ended (live, or a merge that did not deploy), which is final and so is not
// asked of GitHub again; a merge refused after a failure; and a merge let past a deploy as a revert
// or a fix, with which deploy it named and how. The last two are for the morning report.
//
// HOW A DEPLOY ENDED is read from GitHub, never taken from a session, and only from the checks the
// repository's entry lists as its deploy: a commit on a default branch also carries scheduled jobs
// and bots whose failure says nothing about the deploy. Each listed name is asked for on the merge
// commit and its newest run decides. Failed when one finished as a failure; unconfirmed while one
// is running, has not reported or was canceled, and whenever GitHub could not be asked or answered
// something this cannot read; did not deploy when one was skipped; live when every one passed. No
// listed check never reads as every check. A pull request GitHub shows unmerged deployed nothing.
//
// THE STOP: before a merge is let through, every other merge of that repository tonight is read.
// One unconfirmed refuses it until that deploy has finished, in words that say the same command may
// be sent again, and so does one let through in the last few minutes that GitHub does not show
// merged yet, whose deploy cannot be read at all. One failed refuses it for the rest of the night.
// Past a failed or an unconfirmed deploy goes only a pull request that reverts it or names it as
// the failure it fixes, on a line of its own in its body, so a failed deploy can always be
// repaired. A record that cannot be read or written refuses, and never reads as an empty night.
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
/** A deploy read as failed, with what GitHub showed at that moment. */
export type FailedMark = { v: number; repo: string; pr: number; at: number; why: string }
/** A deploy read as ended for good: live, or a merge whose deploy check was skipped. */
export type EndedMark = { v: number; repo: string; pr: number; at: number; how: 'live' | 'skipped'; why: string }
/** A merge refused after a failure: the pull request held, and the failed one (`past`) it was held behind. */
export type HeldMerge = { v: number; repo: string; pr: number; at: number; session: string; past: number }
/** A merge let past the deploy of pull request `past`, as a revert of it or a fix naming it. */
export type PastMerge = { v: number; repo: string; pr: number; at: number; session: string; past: number; how: 'revert' | 'fix' }
export type Night = { entries: DeployEntry[]; failed: FailedMark[]; ended: EndedMark[]; held: HeldMerge[]; past: PastMerge[] }

type Kind = 'entry' | 'failed' | 'ended' | 'held' | 'past'
const SLUG = /^[\w.-]+\/[\w.-]+$/
const KIND = /\.(entry|failed|ended|held|past-[1-9]\d*)\.json$/
const sameRepo = (a: string, b: string) => a.toLowerCase() === b.toLowerCase()
const said = (err: unknown) => (err instanceof Error ? err.message : String(err))

/**
 * The night's folder under sleep's own state folder, named by the night as its notes file is
 * (sleep.ts, notesOf), which hooks/lib/sleep-report.py names the same way to find it.
 */
export const deploysDirOf = (sleepDir: string, generation: string): string => `${sleepDir.replace(/\/+$/, '')}/deploys/${generation.replace(/[^\w.-]/g, '_')}`

/**
 * The one name a record of this kind for this pull request is written under. An owner and a name
 * never hold an `@`. A `past` record also carries the pull request it was let past, so one merge
 * let past two deploys leaves two.
 */
export const fileOf = (repo: string, pr: number, kind: Kind, past?: number): string => `${repo.toLowerCase().replace('/', '@')}@${pr}.${kind}${kind === 'past' ? `-${past}` : ''}.json`

const isPr = (n: unknown): n is number => typeof n === 'number' && Number.isSafeInteger(n) && n > 0
const isAt = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n)
const isChecks = (v: unknown): v is string[] => Array.isArray(v) && v.length > 0 && v.every(s => typeof s === 'string' && s.trim() !== '')

/** The whole night as recorded, or why it cannot be read. A folder not made yet is a night with no merge in it. */
export const readNight = async (store: DeployStore): Promise<Night | { why: string }> => {
  let names: string[]
  try {
    names = await store.list()
  } catch (err) {
    return { why: `its folder could not be listed (${said(err)})` }
  }
  const night: Night = { entries: [], failed: [], ended: [], held: [], past: [] }
  for (const name of [...names].sort()) {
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
          ? typeof o?.why === 'string'
          : kind === 'ended'
            ? typeof o?.why === 'string' && (o.how === 'live' || o.how === 'skipped')
            : kind === 'held'
              ? typeof o?.session === 'string' && isPr(o.past)
              : typeof o?.session === 'string' && isPr(o?.past) && (o.how === 'revert' || o.how === 'fix')
    const known = !!o && typeof o.v === 'number' && o.v >= 1 && typeof o.repo === 'string' && SLUG.test(o.repo) && isPr(o.pr) && isAt(o.at) && own
    if (!o || !known) return { why: `${name} is not a record this reader knows` }
    const repo = o.repo as string
    const pr = o.pr as number
    if (fileOf(repo, pr, kind, kind === 'past' ? (o.past as number) : undefined) !== name) return { why: `${name} holds the record of another pull request` }
    const base = { v: o.v as number, repo, pr, at: o.at as number }
    if (kind === 'entry') night.entries.push({ ...base, session: o.session as string, checks: o.checks as string[] })
    else if (kind === 'failed') night.failed.push({ ...base, why: o.why as string })
    else if (kind === 'ended') night.ended.push({ ...base, how: o.how as EndedMark['how'], why: o.why as string })
    else if (kind === 'held') night.held.push({ ...base, session: o.session as string, past: o.past as number })
    else night.past.push({ ...base, session: o.session as string, past: o.past as number, how: o.how as PastMerge['how'] })
  }
  return night
}

/**
 * How one overnight deploy ended, as GitHub shows it now. `live` and `skipped` (the merge did not
 * deploy) are final; `failed` is kept by the caller; `unconfirmed` and `unmerged` can still change.
 */
export type Outcome = { kind: 'unmerged' } | { kind: 'live'; why: string } | { kind: 'skipped'; why: string } | { kind: 'failed'; why: string } | { kind: 'unconfirmed'; why: string }

const SHA = /^[0-9a-f]{40}$/i
// The ways a finished check says the deploy failed. A canceled one says nothing either way: a later
// push cancels a running workflow, which is no fault of the deploy it interrupted.
const FAILED = new Set(['failure', 'timed_out', 'action_required', 'startup_failure'])
const PASSED = new Set(['success', 'neutral'])

/** Where GitHub is asked for the runs of one check name on one commit. */
export const checkEndpoint = (repo: string, sha: string, name: string): string => `repos/${repo}/commits/${sha}/check-runs?check_name=${encodeURIComponent(name)}&per_page=100`

type Reading = { kind: 'passed' | 'skipped' } | { kind: 'failed' | 'unconfirmed'; why: string }

// What the newest run of one listed check says, on the commit the words name.
const readCheck = async (repo: string, sha: string, name: string, commit: string, api: GhJson): Promise<Reading> => {
  const a = await api(checkEndpoint(repo, sha, name))
  if ('why' in a) return { kind: 'unconfirmed', why: `GitHub could not be asked about its check ${name} on ${commit} (${a.why})` }
  const unreadable: Reading = { kind: 'unconfirmed', why: `GitHub's answer about its check ${name} on ${commit} could not be read` }
  const o = record(a.json)
  if (!o || typeof o.total_count !== 'number' || !Array.isArray(o.check_runs)) return unreadable
  // The newest run could be one of those left off a list cut short.
  if (o.total_count > o.check_runs.length) return { kind: 'unconfirmed', why: `GitHub did not list every run of its check ${name} on ${commit}` }
  let newest: Record<string, unknown> | undefined
  for (const run of o.check_runs) {
    const r = record(run)
    if (!r || typeof r.name !== 'string' || typeof r.status !== 'string' || typeof r.id !== 'number') return unreadable
    if (r.name === name && (!newest || r.id > (newest.id as number))) newest = r
  }
  if (!newest) return { kind: 'unconfirmed', why: `its check ${name} has not reported on ${commit}` }
  if (newest.status !== 'completed') return { kind: 'unconfirmed', why: `its check ${name} is ${newest.status} on ${commit}` }
  const ended = newest.conclusion
  if (typeof ended !== 'string') return unreadable
  if (FAILED.has(ended)) return { kind: 'failed', why: `its check ${name} is ${ended} on ${commit}` }
  if (PASSED.has(ended)) return { kind: 'passed' }
  if (ended === 'skipped') return { kind: 'skipped' }
  if (ended === 'cancelled') return { kind: 'unconfirmed', why: `its check ${name} was canceled on ${commit}, so nothing shows the deploy is live` }
  return { kind: 'unconfirmed', why: `its check ${name} ended as ${ended} on ${commit}, which says neither that the deploy is live nor that it failed` }
}

/**
 * The outcome of the deploy a merged pull request started: what the newest run of each check in
 * `checks`, the repository's deploy checks, says on its merge commit. No other check is asked
 * about. A pull request not merged is read no further, since the merge commit GitHub names for an
 * open one is only its trial merge.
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
  let unconfirmed: string | undefined
  let skipped: string | undefined
  for (const name of checks) {
    const r = await readCheck(repo, sha, name, commit, api)
    // A failure read is a failure, whatever else is still running or could not be read beside it.
    if (r.kind === 'failed') return { kind: 'failed', why: r.why }
    if (r.kind === 'unconfirmed') unconfirmed ??= r.why
    if (r.kind === 'skipped') skipped ??= `its check ${name} was skipped on ${commit}`
  }
  if (unconfirmed) return { kind: 'unconfirmed', why: unconfirmed }
  if (skipped) return { kind: 'skipped', why: skipped }
  return { kind: 'live', why: `${checks.length === 1 ? 'its check' : 'its checks'} ${checks.join(', ')} passed on ${commit}` }
}

/** The line a revert carries, as GitHub's Revert button writes it into the pull request it opens. */
export const revertLine = (repo: string, pr: number): string => `Reverts ${repo}#${pr}`
/** The one line by which a pull request names the overnight deploy it fixes. */
export const fixLine = (pr: number): string => `Fixes the overnight deploy of #${pr}`

/**
 * How a pull request's body says it may merge past the deploy of pull request `pr` in `repo`: as a
 * revert of it, as a fix naming it, or not at all. Each is a whole line, so a sentence that only
 * mentions one is neither.
 */
export const getsPast = (body: string, repo: string, pr: number): 'revert' | 'fix' | undefined => {
  const lines = body.split(/\r?\n/).map(l => l.trim())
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
  | { allow: true; recorded: boolean; past: Past[] }
  | { allow: false; cause: 'record' | 'failed' | 'unconfirmed' | 'unread'; again: boolean; blocker?: number; why: string; next: string }

/**
 * How long a merge let through counts as one that may not have landed yet. A typed admin merge
 * lands within seconds of being let through, so for these minutes another pull request's entry
 * that GitHub shows unmerged is a merge on its way, whose deploy cannot be read.
 */
export const RECENT_MS = 5 * 60_000

const LEAVE = 'Leave the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work.'
const SOON = 'This refusal is not final: send the same command again in a few minutes.'
const pastSaid = (repo: string, pr: number) =>
  `A pull request that reverts #${pr} or fixes it says so in its body, on a line of its own, and may merge now: "${revertLine(repo, pr)}", as GitHub's Revert button writes it, or "${fixLine(pr)}".`

/**
 * The one judgement of a merge where a merge deploys, asked wherever one is let through: at the
 * first overnight check of either pinned form, and as the merge helper's last ask before its merge.
 * Letting it through writes it to the night's record first.
 */
export const judgeDeployStop = async (ask: StopAsk, store: DeployStore, api: GhJson): Promise<Stop> => {
  const { repo, pr, checks } = ask
  if (!checks.length) return { allow: false, cause: 'record', again: false, why: `no deploy check is listed for ${repo}, so how a deploy there ended could not be read`, next: LEAVE }
  const night = await readNight(store)
  if ('why' in night) return { allow: false, cause: 'record', again: false, why: `the record of tonight's deploys could not be read (${night.why}), so whether an earlier deploy in ${repo} failed is not known`, next: LEAVE }

  const mine = await api(prEndpoint(repo, pr))
  const own = 'why' in mine ? null : record(mine.json)
  if (!own || typeof own.merged !== 'boolean')
    return {
      allow: false,
      cause: 'unread',
      again: true,
      why: `GitHub could not be asked about PR #${pr} (${'why' in mine ? mine.why : 'its answer could not be read'}), so it could not be judged`,
      next: 'This refusal is not final: send the same command again once GitHub answers.',
    }
  // Already merged, it merges nothing now, so it is no deploy of this night's to record.
  if (own.merged) return { allow: true, recorded: false, past: [] }
  const body = typeof own.body === 'string' ? own.body : ''

  // Every other pull request let through there tonight: never its own entry, which the first ask
  // of this same merge wrote.
  const others = night.entries.filter(e => sameRepo(e.repo, repo) && e.pr !== pr).sort((a, b) => a.at - b.at || a.pr - b.pr)
  const failed: { pr: number; why: string }[] = []
  const unconfirmed: { pr: number; why: string }[] = []
  const onItsWay: DeployEntry[] = []
  let unwritten = ''
  for (const e of others) {
    const mark = night.failed.find(f => sameRepo(f.repo, repo) && f.pr === e.pr)
    if (mark) {
      failed.push({ pr: e.pr, why: mark.why })
      continue
    }
    if (night.ended.some(d => sameRepo(d.repo, repo) && d.pr === e.pr)) continue
    const outcome = await deployOutcome(repo, e.pr, checks, api)
    if (outcome.kind === 'unconfirmed') unconfirmed.push({ pr: e.pr, why: outcome.why })
    else if (outcome.kind === 'unmerged') {
      if (ask.now - e.at < RECENT_MS) onItsWay.push(e)
    } else if (outcome.kind === 'failed') {
      failed.push({ pr: e.pr, why: outcome.why })
      // Written the moment it is seen, so a check run again later does not lift the stop.
      try {
        await store.create(fileOf(repo, e.pr, 'failed'), JSON.stringify({ v: 1, repo: e.repo, pr: e.pr, at: ask.now, why: outcome.why } satisfies FailedMark))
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

  const past: Past[] = []
  for (const b of failed) {
    const how = getsPast(body, repo, b.pr)
    if (how) {
      past.push({ pr: b.pr, how })
      continue
    }
    let unkept = ''
    try {
      await store.create(fileOf(repo, pr, 'held'), JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session, past: b.pr } satisfies HeldMerge))
    } catch (err) {
      unkept = ` That this merge was held could not be written for the morning report (${said(err)}).`
    }
    return {
      allow: false,
      cause: 'failed',
      again: false,
      blocker: b.pr,
      why: `the deploy of PR #${b.pr}, merged there earlier tonight, failed (${b.why}), so nothing more merges in ${repo} tonight except a pull request that reverts #${b.pr} or fixes it`,
      next: `${pastSaid(repo, b.pr)} Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work.${unwritten}${unkept}`,
    }
  }
  for (const b of unconfirmed) {
    const how = getsPast(body, repo, b.pr)
    if (how) {
      past.push({ pr: b.pr, how })
      continue
    }
    return {
      allow: false,
      cause: 'unconfirmed',
      again: true,
      blocker: b.pr,
      why: `the deploy of PR #${b.pr}, merged there earlier tonight, is still unconfirmed (${b.why})`,
      next: `This refusal is not final: send the same command again once that deploy has finished. ${pastSaid(repo, b.pr)}`,
    }
  }
  // No line gets a merge past one on its way: there is no deploy yet to revert or fix.
  const coming = onItsWay[0]
  if (coming)
    return {
      allow: false,
      cause: 'unconfirmed',
      again: true,
      blocker: coming.pr,
      why: `PR #${coming.pr} was let through there moments ago, at ${etWhen(coming.at)}, and GitHub does not show it merged yet, so its deploy cannot be read`,
      next: SOON,
    }

  // Let through: written first, and read back, so what merges next is in the record (a write that
  // found the entry already there is the same merge asked about again). What it was let past is
  // written before it, so no entry stands for a merge whose way past a deploy is not on record.
  const unrecorded = (why: string): Stop => ({ allow: false, cause: 'record', again: false, why: `this merge could not be written to the record of tonight's deploys (${why}), so it was not let through`, next: LEAVE })
  const name = fileOf(repo, pr, 'entry')
  let kept: string | null
  try {
    for (const p of past) await store.create(fileOf(repo, pr, 'past', p.pr), JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session, past: p.pr, how: p.how } satisfies PastMerge))
    await store.create(name, JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session, checks } satisfies DeployEntry))
    kept = await store.read(name)
  } catch (err) {
    return unrecorded(said(err))
  }
  if (kept === null) return unrecorded(`${name} was not there once written`)

  // Two asks made side by side each read the record before the other wrote to it. So it is read
  // once more: an entry there now that was not there before is a merge let through at the same
  // moment, and each of the two is refused and may be sent again.
  const after = await readNight(store)
  if ('why' in after) return { allow: false, cause: 'record', again: false, why: `the record of tonight's deploys could not be read back (${after.why}), so whether another merge in ${repo} was let through at the same moment is not known`, next: LEAVE }
  const beside = after.entries.find(e => sameRepo(e.repo, repo) && e.pr !== pr && !others.some(o => o.pr === e.pr))
  if (beside) return { allow: false, cause: 'unconfirmed', again: true, blocker: beside.pr, why: `PR #${beside.pr} was let through there at the same moment, so its deploy cannot be read yet`, next: SOON }
  return { allow: true, recorded: true, past }
}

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

/** One line of the morning report's lead. `look` marks one Dan is asked about in the morning: a failed or unconfirmed deploy, or a record that could not be read. */
export type ReportRow = { text: string; look: boolean }

/**
 * What the morning report leads with: one row for each merge let through where a merge deploys,
 * failed first. With `api`, each deploy not already recorded as failed or ended is read from
 * GitHub now, by the checks its own entry was let through with; with null (a report rendered while
 * the night runs) nothing is asked and each says so. Nothing is written. No such merge is no row,
 * and a record that cannot be read is one row saying so.
 */
export const nightReport = async (store: DeployStore, api: GhJson | null): Promise<ReportRow[]> => {
  const night = await readNight(store)
  if ('why' in night) return [{ look: true, text: `The record of tonight's deploys could not be read (${night.why}), so which merges deployed overnight and how each ended is not known.` }]
  const rows: { rank: number; repo: string; pr: number; row: ReportRow }[] = []
  for (const e of night.entries) {
    const mark = night.failed.find(f => sameRepo(f.repo, e.repo) && f.pr === e.pr)
    const done = night.ended.find(d => sameRepo(d.repo, e.repo) && d.pr === e.pr)
    const outcome: Outcome | { kind: 'unread' } = mark ? { kind: 'failed', why: mark.why } : done ? { kind: done.how, why: done.why } : api ? await deployOutcome(e.repo, e.pr, e.checks, api) : { kind: 'unread' }
    const through = `let through at ${etWhen(e.at)}`
    const prs = (ns: number[]) => [...ns].sort((a, b) => a - b)
    const held = prs(night.held.filter(h => sameRepo(h.repo, e.repo) && h.past === e.pr).map(h => h.pr))
    const over = night.past.filter(p => sameRepo(p.repo, e.repo) && p.past === e.pr).sort((a, b) => a.pr - b.pr)
    // What stands behind a deploy that went wrong: the merges held after it, and those let past it.
    const behind = `${held.length ? ` Held after it: ${held.map(h => `PR #${h}`).join(', ')}.` : ''}${over.length ? ` Let past it: ${over.map(p => `PR #${p.pr} as a ${p.how}`).join(', ')}.` : ''}`
    const own = night.past.filter(p => sameRepo(p.repo, e.repo) && p.pr === e.pr).sort((a, b) => a.past - b.past)
    const wentPast = own.map(p => ` It was let past the deploy of PR #${p.past} as a ${p.how}.`).join('')
    let line: string
    if (outcome.kind === 'failed') line = `the deploy of PR #${e.pr}, ${through}, failed (${outcome.why}).${behind}`
    else if (outcome.kind === 'unconfirmed') line = `the deploy of PR #${e.pr}, ${through}, is unconfirmed (${outcome.why}).${behind}`
    else if (outcome.kind === 'live') line = `the deploy of PR #${e.pr}, ${through}, is live (${outcome.why}).`
    else if (outcome.kind === 'skipped') line = `PR #${e.pr}, ${through}, merged and did not deploy (${outcome.why}).`
    else if (outcome.kind === 'unmerged') line = `PR #${e.pr} was ${through} and GitHub shows it unmerged, so it deployed nothing.`
    else line = `PR #${e.pr} was ${through}; how its deploy ended is read from GitHub at wake.`
    rows.push({ rank: RANK[outcome.kind], repo: e.repo, pr: e.pr, row: { look: outcome.kind === 'failed' || outcome.kind === 'unconfirmed', text: `${e.repo}: ${line}${wentPast}` } })
  }
  return rows.sort((a, b) => a.rank - b.rank || a.repo.localeCompare(b.repo) || a.pr - b.pr).map(r => r.row)
}
