import { commitEndpoints, NOT_FAILED, NUMBER, pinnedOf, prEndpoint, record, runReports, statusReports, type GhJson, type Report } from './adminmerge.ts'
import type { PinnedForm } from './mergedeploy.ts'
import type { Cmd } from './nobuild.ts'
import { etWhen } from './sleep.ts'

// Sleep mode (#4920): the night's record of each merge that deploys, how each deploy ended, and the
// stop after one that failed. It holds only a repository whose night policy is merge only, whose
// merge deploys, and whose entry says deployingMerge (mergedeploy.ts, deploysPinned); every other
// repository never reaches this file.
//
// THE RECORD is one folder for the whole Mac, named by the night, so a new night starts empty. Each
// merge let through there is one file, written before the merge is let through and by its own
// operation, so a crash after the merge leaves it. A file is only ever created under a name that
// says what it is, never replaced, so two sessions writing at once and a write made twice leave
// exactly one. Beside the entries sit two more kinds, written the same way: a deploy once read as
// failed, which is what keeps the stop for the rest of the night whatever GitHub shows later, and a
// merge refused after a failure, for the morning report.
//
// HOW A DEPLOY ENDED is read from GitHub, never taken from a session. The deploy runs on the push the
// merge makes, so what reported on the merge commit is its outcome: live when every report finished,
// none failed and at least one was made; failed when one failed; unconfirmed while one is running,
// while none has reported, and whenever GitHub could not be asked or answered something this cannot
// read. A pull request GitHub shows unmerged deployed nothing, and holds nothing.
//
// THE STOP: before a merge is let through, every other merge of that repository tonight is read.
// One unconfirmed refuses it until that deploy has finished, in words that say the same command may
// be sent again. One failed refuses it for the rest of the night. Past either goes only a pull request that reverts the
// one in the way or names it as the failure it fixes, on a line of its own in its body, so a failed
// deploy can always be repaired. A record that cannot be read or written refuses, and never reads as
// an empty night.
//
// Pure: the folder is reached through `DeployStore` and GitHub through `GhJson`, which register.ts
// and hooks/lib/sleep-deploys.mjs each hand in.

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

/** One merge that deploys, let through overnight: where, which pull request, when and by which session. */
export type DeployEntry = { v: number; repo: string; pr: number; at: number; session: string }
/** A deploy read as failed, with what GitHub showed at that moment. */
export type FailedMark = { v: number; repo: string; pr: number; at: number; why: string }
/** A merge refused after a failure: the pull request held, and the failed one (`past`) it was held behind. */
export type HeldMerge = { v: number; repo: string; pr: number; at: number; session: string; past: number }
export type Night = { entries: DeployEntry[]; failed: FailedMark[]; held: HeldMerge[] }

type Kind = 'entry' | 'failed' | 'held'
const SLUG = /^[\w.-]+\/[\w.-]+$/
const KIND = /\.(entry|failed|held)\.json$/
const sameRepo = (a: string, b: string) => a.toLowerCase() === b.toLowerCase()
const said = (err: unknown) => (err instanceof Error ? err.message : String(err))

/**
 * The night's folder under sleep's own state folder, named by the night as its notes file is
 * (sleep.ts, notesOf), which hooks/lib/sleep-report.py names the same way to find it.
 */
export const deploysDirOf = (sleepDir: string, generation: string): string => `${sleepDir.replace(/\/+$/, '')}/deploys/${generation.replace(/[^\w.-]/g, '_')}`

/** The one name a record of this kind for this pull request is written under. An owner and a name never hold an `@`. */
export const fileOf = (repo: string, pr: number, kind: Kind): string => `${repo.toLowerCase().replace('/', '@')}@${pr}.${kind}.json`

const isPr = (n: unknown): n is number => typeof n === 'number' && Number.isSafeInteger(n) && n > 0
const isAt = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n)

/** The whole night as recorded, or why it cannot be read. A folder not made yet is a night with no merge in it. */
export const readNight = async (store: DeployStore): Promise<Night | { why: string }> => {
  let names: string[]
  try {
    names = await store.list()
  } catch (err) {
    return { why: `its folder could not be listed (${said(err)})` }
  }
  const night: Night = { entries: [], failed: [], held: [] }
  for (const name of [...names].sort()) {
    const kind = KIND.exec(name)?.[1] as Kind | undefined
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
    const known =
      !!o &&
      typeof o.v === 'number' &&
      o.v >= 1 &&
      typeof o.repo === 'string' &&
      SLUG.test(o.repo) &&
      isPr(o.pr) &&
      isAt(o.at) &&
      (kind === 'failed' ? typeof o.why === 'string' : typeof o.session === 'string') &&
      (kind !== 'held' || isPr(o.past))
    if (!o || !known) return { why: `${name} is not a record this reader knows` }
    const repo = o.repo as string
    const pr = o.pr as number
    if (fileOf(repo, pr, kind) !== name) return { why: `${name} holds the record of another pull request` }
    const base = { v: o.v as number, repo, pr, at: o.at as number }
    if (kind === 'entry') night.entries.push({ ...base, session: o.session as string })
    else if (kind === 'failed') night.failed.push({ ...base, why: o.why as string })
    else night.held.push({ ...base, session: o.session as string, past: o.past as number })
  }
  return night
}

/** How one overnight deploy ended, as GitHub shows it now. */
export type Outcome = { kind: 'unmerged' } | { kind: 'live'; commit: string } | { kind: 'failed'; why: string } | { kind: 'unconfirmed'; why: string }

const SHA = /^[0-9a-f]{40}$/i

/**
 * The outcome of the deploy a merged pull request started: what reported on its merge commit. A
 * pull request not merged is read no further, since the merge commit GitHub names for an open one
 * is only its trial merge.
 */
export const deployOutcome = async (repo: string, pr: number, api: GhJson): Promise<Outcome> => {
  const a = await api(prEndpoint(repo, pr))
  if ('why' in a) return { kind: 'unconfirmed', why: `GitHub could not be asked about it (${a.why})` }
  const o = record(a.json)
  if (!o || typeof o.merged !== 'boolean') return { kind: 'unconfirmed', why: "GitHub's answer about it could not be read" }
  if (!o.merged) return { kind: 'unmerged' }
  const sha = o.merge_commit_sha
  if (typeof sha !== 'string' || !SHA.test(sha)) return { kind: 'unconfirmed', why: 'GitHub named no merge commit for it' }
  const commit = `its merge commit ${sha.toLowerCase().slice(0, 12)}`
  const reports: Report[] = []
  let unread: string | undefined
  const readers = [runReports, statusReports]
  const endpoints = commitEndpoints(repo, sha)
  for (let i = 0; i < endpoints.length; i++) {
    const b = await api(endpoints[i] as string)
    if ('why' in b) {
      unread ??= `GitHub could not be asked about the checks on ${commit} (${b.why})`
      continue
    }
    const r = (readers[i] as typeof runReports)(b.json)
    if (!r) unread ??= `GitHub's answer about the checks on ${commit} could not be read`
    else if ('short' in r) unread ??= `GitHub did not list the checks on ${commit} in full`
    else reports.push(...r)
  }
  // A failure read is a failure, whatever else could not be read beside it.
  const bad = reports.find(x => x.done && !NOT_FAILED.has(x.state))
  if (bad) return { kind: 'failed', why: `its check ${bad.name} is ${bad.state} on ${commit}` }
  if (unread) return { kind: 'unconfirmed', why: unread }
  const running = reports.find(x => !x.done)
  if (running) return { kind: 'unconfirmed', why: `its check ${running.name} is ${running.state} on ${commit}` }
  if (!reports.length) return { kind: 'unconfirmed', why: `no check has reported on ${commit}` }
  return { kind: 'live', commit: sha.toLowerCase() }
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

/** A merge asking to be let through: where, which pull request, by which session, and when. */
export type StopAsk = { repo: string; pr: number; session: string; now: number }

/**
 * Whether the merge is let through. Allowed, `recorded` says it is in the night's record (false
 * only for a pull request already merged, which merges nothing) and `past` the pull requests whose
 * deploy it was let past as a revert or a fix. Refused, `why` completes "this would merge it, and"
 * and `next` says what to do; `again` is true where the same command may be sent again later, which
 * an overnight refusal otherwise never allows.
 */
export type Stop =
  | { allow: true; recorded: boolean; past: number[] }
  | { allow: false; cause: 'record' | 'failed' | 'unconfirmed' | 'unread'; again: boolean; blocker?: number; why: string; next: string }

const LEAVE = 'Leave the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work.'
const pastSaid = (repo: string, pr: number) =>
  `A pull request that reverts #${pr} or fixes it says so in its body, on a line of its own, and may merge now: "${revertLine(repo, pr)}", as GitHub's Revert button writes it, or "${fixLine(pr)}".`

/**
 * The one judgement of a merge where a merge deploys, asked wherever one is let through: at the
 * first overnight check of either pinned form, and as the merge helper's last ask before its merge.
 * Letting it through writes it to the night's record first.
 */
export const judgeDeployStop = async (ask: StopAsk, store: DeployStore, api: GhJson): Promise<Stop> => {
  const { repo, pr } = ask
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
  let unwritten = ''
  for (const e of others) {
    const mark = night.failed.find(f => sameRepo(f.repo, repo) && f.pr === e.pr)
    if (mark) {
      failed.push({ pr: e.pr, why: mark.why })
      continue
    }
    const outcome = await deployOutcome(repo, e.pr, api)
    if (outcome.kind === 'unconfirmed') unconfirmed.push({ pr: e.pr, why: outcome.why })
    if (outcome.kind !== 'failed') continue
    failed.push({ pr: e.pr, why: outcome.why })
    // Written the moment it is seen, so a check run again later does not lift the stop.
    try {
      await store.create(fileOf(repo, e.pr, 'failed'), JSON.stringify({ v: 1, repo, pr: e.pr, at: ask.now, why: outcome.why } satisfies FailedMark))
    } catch (err) {
      unwritten = ` That failure could not be written to the record of tonight's deploys (${said(err)}), so it holds only while GitHub still shows it.`
    }
  }

  const past: number[] = []
  for (const b of failed) {
    if (getsPast(body, repo, b.pr)) {
      past.push(b.pr)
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
    if (getsPast(body, repo, b.pr)) {
      past.push(b.pr)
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

  // Let through: written first, and read back, so what merges next is in the record (a write that
  // found the entry already there is the same merge asked about again).
  const name = fileOf(repo, pr, 'entry')
  let kept: string | null
  try {
    await store.create(name, JSON.stringify({ v: 1, repo, pr, at: ask.now, session: ask.session } satisfies DeployEntry))
    kept = await store.read(name)
  } catch (err) {
    return { allow: false, cause: 'record', again: false, why: `this merge could not be written to the record of tonight's deploys (${said(err)}), so it was not let through`, next: LEAVE }
  }
  if (kept === null) return { allow: false, cause: 'record', again: false, why: `this merge could not be written to the record of tonight's deploys (${name} was not there once written), so it was not let through`, next: LEAVE }
  return { allow: true, recorded: true, past }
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

const RANK = { failed: 0, unconfirmed: 1, live: 2, unmerged: 3, unread: 4 } as const

/**
 * What the morning report leads with: one line for each merge let through where a merge deploys,
 * failed first. With `api`, each deploy not already recorded as failed is read from GitHub now;
 * with null (a report rendered while the night runs) nothing is asked and each says so. Nothing is
 * written. No such merge is no line, and a record that cannot be read is one line saying so.
 */
export const nightReport = async (store: DeployStore, api: GhJson | null): Promise<string[]> => {
  const night = await readNight(store)
  if ('why' in night) return [`The record of tonight's deploys could not be read (${night.why}), so which merges deployed overnight and how each ended is not known.`]
  const rows: { rank: number; repo: string; pr: number; line: string }[] = []
  for (const e of night.entries) {
    const mark = night.failed.find(f => sameRepo(f.repo, e.repo) && f.pr === e.pr)
    const outcome: Outcome | { kind: 'unread' } = mark ? { kind: 'failed', why: mark.why } : api ? await deployOutcome(e.repo, e.pr, api) : { kind: 'unread' }
    const through = `let through at ${etWhen(e.at)}`
    let line: string
    if (outcome.kind === 'failed') {
      const held = night.held.filter(h => sameRepo(h.repo, e.repo) && h.past === e.pr).map(h => h.pr).sort((a, b) => a - b)
      line = `the deploy of PR #${e.pr}, ${through}, failed (${outcome.why}).${held.length ? ` Held after it: ${held.map(h => `PR #${h}`).join(', ')}.` : ''}`
    } else if (outcome.kind === 'unconfirmed') line = `the deploy of PR #${e.pr}, ${through}, is unconfirmed (${outcome.why}).`
    else if (outcome.kind === 'live') line = `the deploy of PR #${e.pr}, ${through}, is live (every check on its merge commit ${outcome.commit.slice(0, 12)} finished and none failed).`
    else if (outcome.kind === 'unmerged') line = `PR #${e.pr} was ${through} and GitHub shows it unmerged, so it deployed nothing.`
    else line = `PR #${e.pr} was ${through}; how its deploy ended is read from GitHub at wake.`
    rows.push({ rank: RANK[outcome.kind], repo: e.repo, pr: e.pr, line: `${e.repo}: ${line}` })
  }
  return rows.sort((a, b) => a.rank - b.rank || a.repo.localeCompare(b.repo) || a.pr - b.pr).map(r => r.line)
}
