// The baseline: the passes of the jobs already under way on a Mac when the guard began to refuse.
//
// Once on each Mac, at the first session start that finds no record of it, every job already under
// way gets a pass of its own kind (`predates-guard`), so the refusal at the first change holds none
// of them and none is counted as picked. A job is a local branch of a repository that holds
// commits its default branch lacks and whose tip was committed in the BASELINE_RECENT_DAYS days
// before the seeding, or the branch of an open pull request whatever its age. An older branch with
// no open pull request gets no pass, since a branch merged by a squash still holds commits its
// default branch lacks, and neither does a branch with a recent tip that has no open pull request
// and no commit since its newest pull request merged: its job is finished. A branch committed to
// after that merge holds new work, and is judged by its tip like any other. The run says how many
// there were of each. Where GitHub did not say which branches have a merged pull request, the
// branches with a recent tip keep their passes and the repository is said; where it did not list
// every open pull request, the older branches are asked about by name, and the repository is said.
// The repositories looked
// in are the ones this Mac's sessions are known to work in: each folder the events file says a
// session started in, each project of the Mac's project list, and the folder this session started
// in. One whose main working tree is under a system temp folder is left out, since nothing there is
// ever refused, and a folder under a system temp folder or no longer on disk is not asked about.
//
// While a seeding is under way a job already under way has no pass yet. `seedingNow` says so, and
// the refusal at the first change lets through a change held for the lack of a pass alone.
//
// A seeded pass is kept under its branch alone (passes.ts `seededKey`), whichever session works
// there, and ends at its pull request's merge like any other. A branch that holds a live pass keeps
// it, and one whose pass ended at a merge gets none: its job is finished. Each seeded pass writes a
// `seeded` decisions line, the run writes one `baseline` events line, and Dan is told once how many.
//
// The record of the seeding keeps the rule it was seeded under (`rule`, BASELINE_RULE), the
// repositories it read and the ones it could not. A later session start seeds a Mac again where
// its record names an older rule or none, and reads again each repository the record says could
// not be read, until it is read once. Seeding again gives the passes the rule gives that are
// missing and ends the passes the baseline gave that the rule does not give, in the repositories
// it reads: only a pass of the baseline's own kind, removed on the version it was read at, so a
// pass a claim, an exemption or any other tool wrote over it stands. A branch is counted by the day
// the baseline was first seeded, never by the day it is seeded again: the baseline is the jobs
// under way when the guard began to refuse here. Each pass ended writes a `pass-ended` events line
// (`why: baseline-rule`), the run writes one `baseline-again` events line, and Dan is told how many
// were ended and how many given. A repository that still cannot be read is written to that line
// and not said to Dan again. While a Mac is seeded again its record stays done, so `seedingNow`
// lets nothing through.
//
// A caller can rely on: `seeded` never throwing; the baseline running once on a Mac for each rule,
// however many sessions start together; a repository that could not be read being said, never
// passed, and tried again no sooner than BASELINE_RETAKE_MS after the last try; and no pass but
// one the baseline gave ever being ended here.

import type { EngineInterface } from 'claude-code'
import { isReviewerBranch } from './agents.ts'
import { GUARD_SAID, MOD } from './feature.ts'
import { askAnyAccount, type GhRunner } from './mod-kit/ghaccounts.ts'
import { errorText } from './mod-kit/skew.ts'
import { isCount, isTime } from './kept-values.ts'
import { isFields } from './offer-format-4.ts'
import { GIT_MS, PASS_PREFIX, base, heldAt, iso, keepPass, live, seededKey, type Pass } from './passes.ts'
import { DECISIONS, EVENTS, event, headlessOf, logged, readRecords } from './records.ts'
import { fault, ran, step } from './step.ts'
import { deleteAt, readAt, setAt } from './versions.ts'
import { inTemp } from './watcher.ts'

/** The store's record that this Mac's baseline was seeded, or is being seeded by a session. */
export const BASELINE_KEY = 'baseline:seeded'
/** How long a seeding that never finished stands before another session start takes it over, and the least time between two tries at seeding a Mac again. */
export const BASELINE_RETAKE_MS = 10 * 60 * 1000
/** How many days before the seeding a branch's tip may have been committed for the branch to count as under way. */
export const BASELINE_RECENT_DAYS = 14
/**
 * The rule the baseline seeds under, as the number a Mac's record keeps. A change to which
 * branches get a pass raises it, and every Mac whose record names a lower one, or none, is then
 * seeded again at its next session start. The baseline's tests hold what each number gives.
 */
export const BASELINE_RULE = 2
const RECENT_MS = BASELINE_RECENT_DAYS * 24 * 60 * 60 * 1000
/** The Mac's project list, under the home folder. */
export const PROJECTS_FILE = '.claude/projects.local.txt'
// The most open pull requests asked of one repository, and the longest gh is waited on for them.
// A list this long may have been cut here, so it is never taken for all of them.
const PULLS_MAX = 200
const GH_MS = 20_000
// The most branches one question to GitHub names when asking which have a merged pull request.
const MERGED_ASK = 100

/** The folder of each project a project list names: a row that opens with a path in backticks, from the home folder or the root. */
export const projectsIn = (text: string, home: string): string[] =>
  [...text.matchAll(/^- `(~?\/[^`]+)`/gm)].map(m => {
    const path = m[1] as string
    return path.startsWith('~') ? `${home}${path.slice(1)}` : path
  })

const many = (n: number, one: string, more: string) => `${n} ${n === 1 ? one : more}`
const listed = (names: readonly string[]) => (names.length > 3 ? `${names.slice(0, 3).join(', ')} and ${names.length - 3} more` : names.join(', '))

/**
 * What Dan is told once the baseline is seeded: how many jobs got a pass, how many older branches
 * (`old`) and how many branches with no commit since their pull request merged (`merged`) got
 * none, and what could not be read: `unlisted` names each repository GitHub did not list every open
 * pull request of, and `unchecked` each one it did not answer the question about the branches of.
 * A sentence claims of a branch only what GitHub said of it.
 */
export const baselineSaid = (b: { jobs: number; old: number; merged: number; repositories: number; unread: readonly string[]; unlisted: readonly string[]; unchecked: readonly string[] }): string => {
  const unasked = b.unlisted.filter(name => b.unchecked.includes(name))
  const found =
    b.jobs > 0
      ? `It gave a pass to the ${many(b.jobs, 'job', 'jobs')} already under way here, in ${many(b.repositories, 'repository', 'repositories')}, so none of them is held: each is a branch with an open pull request, or one whose newest commit is in the last ${BASELINE_RECENT_DAYS} days${b.unchecked.length === 0 ? ' and came after any pull request of its that merged' : ''}. A job that starts from now on needs a pick.`
      : `It found no job already under way here, in ${many(b.repositories, 'repository', 'repositories')}, so it gave no pass.`
  const old =
    b.old > 0
      ? ` It gave no pass to the ${many(b.old, 'older branch', 'older branches')} there, which ${b.old === 1 ? 'has' : 'have'} no commit in the last ${BASELINE_RECENT_DAYS} days${unasked.length === 0 ? ' and no open pull request' : ''}: work picked up again on ${b.old === 1 ? 'it' : 'one of them'} needs a pass first, like a job that starts now.`
      : ''
  const merged =
    b.merged > 0
      ? ` It gave no pass to the ${many(b.merged, 'branch', 'branches')} there whose pull request has merged and which ${b.merged === 1 ? 'has' : 'have'} no commit since that merge, though ${b.merged === 1 ? 'it has' : 'each has'} a commit in the last ${BASELINE_RECENT_DAYS} days: more work on ${b.merged === 1 ? 'it' : 'one of them'} needs a pass first, like a job that starts now.`
      : ''
  const unread = b.unread.length
    ? ` It could not read the branches of ${listed(b.unread)}, so a job already under way there has no pass and is held until it is claimed or declared exempt, or until a later session start reads them.`
    : ''
  return `${GUARD_SAID} now refuses a first change that has no pass on this Mac. ${found}${old}${merged}${unread}${githubSaid(b, `in the last ${BASELINE_RECENT_DAYS} days`, 'got a pass', 'got no pass')}`
}

// What GitHub did not say of the repositories a seeding read, for either line Dan is told.
// `recent` completes "a commit", and `has` and `hasNone` say what a branch came away with.
const githubSaid = (b: { unlisted: readonly string[]; unchecked: readonly string[] }, recent: string, has: string, hasNone: string): string => {
  // Where the question was answered the older branches were asked about by name, so only a
  // repository neither listed nor answered leaves an older branch's open pull request unknown.
  const unasked = b.unlisted.filter(name => b.unchecked.includes(name))
  const asked = b.unlisted.filter(name => !b.unchecked.includes(name))
  return (
    (asked.length ? ` GitHub did not list every open pull request of ${listed(asked)}, so a branch with an open pull request there ${has} only where this Mac holds the branch.` : '') +
    (unasked.length ? ` GitHub did not list every open pull request of ${listed(unasked)}, so a branch there with no commit ${recent} ${hasNone}, one with an open pull request included.` : '') +
    (b.unchecked.length ? ` GitHub did not say which branches of ${listed(b.unchecked)} have a merged pull request, so every branch there with a commit ${recent} ${has}, one whose pull request has merged included.` : '')
  )
}

/**
 * What Dan is told once a Mac's baseline is seeded again. `whole` is a Mac seeded again under the
 * rule the guard has now, in `repositories` of them; otherwise `reread` names the repositories read
 * at last. `ended` passes the baseline had given are gone, `unended` more could not be ended,
 * `kept` of them stand, `added` jobs got one, and `left` were given in a repository this run did
 * not read. `unread`, `unlisted` and `unchecked` are as `baselineSaid` takes them.
 */
export const againSaid = (b: {
  whole: boolean
  reread: readonly string[]
  repositories: number
  added: number
  ended: number
  unended: number
  kept: number
  left: number
  unread: readonly string[]
  unlisted: readonly string[]
  unchecked: readonly string[]
}): string => {
  const rule = `a job already under way is a branch with an open pull request, or one whose newest commit is no more than ${BASELINE_RECENT_DAYS} days older than the day the baseline was first seeded here${b.unchecked.length === 0 ? ' and came after any pull request of its that merged' : ''}`
  const opened = b.whole
    ? `${GUARD_SAID} seeded this Mac's baseline again, in ${many(b.repositories, 'repository', 'repositories')}, under the rule it has now: ${rule}.`
    : `${GUARD_SAID} read the branches of ${listed(b.reread)}, which it could not read when it last seeded this Mac's baseline, and seeded them under the rule it has now: ${rule}.`
  // A pass it could not end is one it had given that the rule does not give, so neither sentence
  // saying why it ended none is said beside one.
  const ended =
    b.ended > 0
      ? ` It ended the ${many(b.ended, 'pass', 'passes')} it had given there that this rule does not give: work picked up again on ${b.ended === 1 ? 'that branch' : 'one of those branches'} needs a pass first, like a job that starts now.`
      : b.unended > 0
        ? ''
        : b.kept > 0
          ? ' Every pass it had given there is one this rule gives, so it ended none.'
          : b.whole
            ? ' It had given no pass there, so it ended none.'
            : ''
  const unended =
    b.unended > 0
      ? ` It could not end ${many(b.unended, 'pass', 'passes')} it had given there that this rule does not give, so ${b.unended === 1 ? 'that one still passes' : 'those still pass'}: a session start ten minutes on tries again.`
      : ''
  const stand = b.kept > 0 && b.ended + b.unended > 0 ? ` The ${many(b.kept, 'other pass', 'other passes')} it had given there ${b.kept === 1 ? 'stands' : 'stand'}.` : ''
  const added = b.added > 0 ? ` It gave a pass to the ${many(b.added, 'job', 'jobs')} already under way there that had none.` : ' It found no job already under way there without a pass, so it gave none.'
  const only = b.whole || b.ended > 0 ? ' Only a pass the baseline itself gave is ever ended this way: a claimed pass, an exemption and every other pass stand as they were.' : ''
  const unread = b.unread.length ? ` It could not read the branches of ${listed(b.unread)}, so the passes it had given there stand as they were and no job there got one: a later session start tries again.` : ''
  const left = b.left > 0 ? ` It left the ${many(b.left, 'pass', 'passes')} it had given in a repository it could not read or did not find here.` : ''
  return `${opened}${ended}${unended}${stand}${added}${only}${unread}${left}${githubSaid(b, 'that recent', 'holds a pass', 'holds no pass')}`
}

const firstLine = (text: string) => text.trim().split('\n')[0] ?? ''

// Every folder a repository of this Mac's work may be found from. A source that cannot be read is
// said and the others still count. Never throws.
async function placesOf($: EngineInterface, cwd: string): Promise<string[]> {
  const places = new Set<string>([cwd])
  await step($, 'read the folders its sessions started in', 'the baseline looked only in the project list and the folder this session started in', async () => {
    for (const l of (await readRecords($, EVENTS)).lines) if (l.kind === 'loaded' && typeof l.cwd === 'string' && l.cwd.startsWith('/')) places.add(l.cwd)
  })
  await step($, "read this Mac's project list", 'the baseline looked only in the folders its sessions started in', async () => {
    const home = (await $.env.get('HOME')) ?? ''
    if (!home.startsWith('/')) throw new Error('HOME is not set')
    const file = `${home}/${PROJECTS_FILE}`
    if (!(await $.fs.exists(file))) return
    for (const path of projectsIn(await $.fs.read(file), home)) places.add(path)
  })
  return [...places]
}

type Repository = { main: string; defaultBranch: string | null }

// Whether a place is worth asking mod-kit about: one under a system temp folder is not, and neither
// is one no longer on disk. A suite's sessions start in such folders by the hundred, and each ask
// is a wait a first change sent meanwhile sits behind.
async function standsOutsideTemp($: EngineInterface, path: string): Promise<boolean> {
  if (inTemp(path)) return false
  try {
    return await $.fs.exists(path)
  } catch {
    // mod-kit is asked, and says whether the place is a checkout.
    return true
  }
}

// The repositories the places are checkouts of, each once, by its main working tree, and each
// checkout git names no main working tree for, once, with what git said: a job under way in one
// of those gets no pass, which is for the caller to say. A folder in no checkout names neither.
async function repositoriesOf($: EngineInterface, places: readonly string[]): Promise<{ repositories: Repository[]; unplaced: Map<string, string> }> {
  const found = new Map<string, Repository>()
  const unplaced = new Map<string, string>()
  for (const path of places) {
    if (!(await standsOutsideTemp($, path))) continue
    const b = await $.modkit.branch({ path })
    if (b === null) continue
    if (typeof b.main !== 'string') {
      if (!('branch' in b) && !unplaced.has(b.root)) unplaced.set(b.root, b.unreadable)
      continue
    }
    if (inTemp(b.main)) continue
    const was = found.get(b.main)
    const named = 'branch' in b ? b.defaultBranch : null
    if (was === undefined) found.set(b.main, { main: b.main, defaultBranch: named })
    else if (was.defaultBranch === null && named !== null) was.defaultBranch = named
  }
  // A place on no branch does not say which branch is the default one, so its main working tree is asked.
  for (const r of found.values()) {
    if (r.defaultBranch !== null) continue
    const b = await $.modkit.branch({ path: r.main })
    if (b !== null && 'branch' in b) r.defaultBranch = b.defaultBranch
  }
  return { repositories: [...found.values()], unplaced }
}

type Job = { branch: string; why: 'recent-commit' | 'open-pull-request'; pr?: number }

// One line of the branch listing: when the branch's tip was committed, in seconds, then its name.
const LISTING = '%(committerdate:unix) %(refname:short)'

type Pulls = { isOpen: boolean; mergedAt: number | null }

// What GitHub holds for each of `branches`: whether a pull request of the branch is open, and when
// the newest of its merged ones merged (null where none has). gh fills {owner} and {repo} in from
// the repository of the folder it runs in, and each branch is handed over as a variable, so no
// name is spelled into the question. The merged pull requests are asked for in the order they
// were opened, which GitHub can sort by and a merge time it cannot: where an earlier one merged
// later, the time read is too early, which passes a finished branch and never holds one under
// way. Throws where gh does not answer, or its answer leaves out a count or a merge time for a
// branch: left out, that branch would read as never merged, or as not open.
async function pullsAmong(run: GhRunner, branches: readonly string[]): Promise<Map<string, Pulls>> {
  const pulls = new Map<string, Pulls>()
  for (let from = 0; from < branches.length; from += MERGED_ASK) {
    const asked = branches.slice(from, from + MERGED_ASK)
    const names = asked.map((_, i) => `$b${i}:String!`).join(',')
    const counts = asked
      .map((_, i) => `b${i}:pullRequests(headRefName:$b${i},states:MERGED,last:1,orderBy:{field:CREATED_AT,direction:ASC}){totalCount nodes{mergedAt}} o${i}:pullRequests(headRefName:$b${i},states:OPEN){totalCount}`)
      .join(' ')
    const query = `query($owner:String!,$name:String!,${names}){repository(owner:$owner,name:$name){${counts}}}`
    const r = await askAnyAccount(run, ['api', 'graphql', '-F', 'owner={owner}', '-F', 'name={repo}', ...asked.flatMap((branch, i) => ['-f', `b${i}=${branch}`]), '-f', `query=${query}`])
    if ('failures' in r) throw new Error(firstLine(r.failures[0]?.stderr ?? '') || 'gh gave no reason')
    const answer: unknown = JSON.parse(r.stdout)
    const repository = isFields(answer) && isFields(answer.data) ? answer.data.repository : undefined
    asked.forEach((branch, i) => {
      const merged = isFields(repository) ? repository[`b${i}`] : undefined
      const open = isFields(repository) ? repository[`o${i}`] : undefined
      if (!isFields(merged) || !isCount(merged.totalCount) || !isFields(open) || !isCount(open.totalCount)) throw new Error(`GitHub's answer does not say whether ${branch} has a merged pull request and an open one`)
      const newest: unknown = Array.isArray(merged.nodes) ? merged.nodes[merged.nodes.length - 1] : undefined
      const at = isFields(newest) && isTime(newest.mergedAt) ? Date.parse(newest.mergedAt) : null
      if (merged.totalCount > 0 && at === null) throw new Error(`GitHub's answer does not say when the pull request of ${branch} merged`)
      pulls.set(branch, { isOpen: open.totalCount > 0, mergedAt: merged.totalCount > 0 ? at : null })
    })
  }
  return pulls
}

// The jobs already under way in one repository as of `asOf`, the time the baseline was first
// seeded, how many older branches and how many branches with no commit since their pull request
// merged got none, whether GitHub listed every open pull request of it, and whether it answered
// the question about its branches (both true where there is no remote to ask). This is the rule
// BASELINE_RULE numbers. Throws where git cannot list its branches, or gives a line the tip's
// commit time cannot be read from.
async function jobsOf($: EngineInterface, r: Repository, asOf: number): Promise<{ jobs: Job[]; old: number; merged: number; isListed: boolean; isChecked: boolean }> {
  const git = (...args: string[]) => ran($, ['git', '--no-optional-locks', '-C', r.main, ...args], { timeoutMs: GIT_MS })
  const defaultBranch = r.defaultBranch ?? 'main'
  // Where origin names the default branch its copy there is compared, since the local one can lag it.
  const ref = r.defaultBranch !== null ? `refs/remotes/origin/${r.defaultBranch}` : `refs/heads/${defaultBranch}`
  const ahead = await git('for-each-ref', `--no-merged=${ref}`, `--format=${LISTING}`, 'refs/heads')
  if (ahead.exitCode !== 0) throw new Error(firstLine(ahead.stderr) || `git exited ${ahead.exitCode}`)
  const jobs = new Map<string, Job>()
  const old = new Set<string>()
  const tips = new Map<string, number>()
  const isJob = (branch: string) => branch !== '' && branch !== defaultBranch && !isReviewerBranch(branch)
  for (const line of ahead.stdout.split('\n')) {
    if (line.trim() === '') continue
    const read = /^(\d+) (\S+)$/.exec(line.trimEnd())
    const tip = read === null ? Number.NaN : Number(read[1]) * 1000
    // A time that cannot be read is never taken for a recent one.
    if (read === null || !Number.isSafeInteger(tip)) throw new Error(`git gave a line of its branches with no commit time to read: "${line.trim()}"`)
    const branch = read[2] as string
    if (!isJob(branch)) continue
    tips.set(branch, tip)
    // A tip committed after `asOf` is recent: by a clock that differs at the first seeding, and by
    // work done since where a Mac is seeded again.
    if (asOf - tip <= RECENT_MS) jobs.set(branch, { branch, why: 'recent-commit' })
    else old.add(branch)
  }
  const remotes = await git('remote')
  if (remotes.exitCode === 0 && remotes.stdout.trim() === '') return { jobs: [...jobs.values()], old: old.size, merged: 0, isListed: true, isChecked: true }
  const run: GhRunner = (argv, env) => ran($, argv, { cwd: r.main, timeoutMs: GH_MS, ...(env ? { env } : {}) })
  const open = new Set<string>()
  let isListed = false
  let isAnswering = true
  const listedFrom = await $.clock.now()
  try {
    const pulls = await askAnyAccount(run, ['pr', 'list', '--state', 'open', '--json', 'number,headRefName', '--limit', String(PULLS_MAX)])
    const rows: unknown = 'stdout' in pulls ? JSON.parse(pulls.stdout) : undefined
    if (Array.isArray(rows)) {
      isListed = rows.length < PULLS_MAX
      for (const row of rows) {
        if (!isFields(row) || typeof row.headRefName !== 'string' || !isJob(row.headRefName)) continue
        open.add(row.headRefName)
        if (jobs.has(row.headRefName)) continue
        jobs.set(row.headRefName, { branch: row.headRefName, why: 'open-pull-request', ...(typeof row.number === 'number' ? { pr: row.number } : {}) })
        old.delete(row.headRefName)
      }
    }
  } catch {
    // Said by the caller as pull requests GitHub did not list. A gh that was waited on to its
    // limit means GitHub is not answering, and the question below would be waited on as long again.
    isAnswering = (await $.clock.now()) - listedFrom < GH_MS
  }
  // The question stands by itself: it says of each branch it names whether a pull request is open,
  // so a failed or cut list costs no branch it names a pass. A branch the list gave as open is not
  // asked about, and an older one only where the list may have left its pull request out.
  const recent = [...jobs.keys()].filter(branch => !open.has(branch))
  const asked = isListed ? recent : [...recent, ...old]
  let merged = 0
  let isChecked = true
  if (asked.length > 0 && !isAnswering) isChecked = false
  else if (asked.length > 0) {
    try {
      const pulls = await pullsAmong(run, asked)
      for (const branch of asked) {
        const held = pulls.get(branch)
        if (held === undefined) continue
        if (old.has(branch)) {
          if (!held.isOpen) continue
          old.delete(branch)
          jobs.set(branch, { branch, why: 'open-pull-request' })
        } else if (!held.isOpen && held.mergedAt !== null && (tips.get(branch) ?? Number.POSITIVE_INFINITY) <= held.mergedAt) {
          // Nothing was committed here since the merge, so the job is finished. A tip after it is new work.
          jobs.delete(branch)
          merged += 1
        }
      }
    } catch {
      // Said by the caller as a question GitHub did not answer: every branch with a recent commit keeps its pass.
      isChecked = false
    }
  }
  return { jobs: [...jobs.values()], old: old.size, merged, isListed, isChecked }
}

type Count = { jobs: number; standing: number; ended: number; old: number; merged: number }

// One job's pass, kept unless its branch holds a pass already, and whether this kept it. Throws
// where the store fails.
async function seedOne($: EngineInterface, r: Repository, job: Job, fresh: Omit<Pass, 'subject'>, count: Count): Promise<boolean> {
  const subject = `${r.main}@${job.branch}`
  const key = await seededKey(subject)
  const had = (await heldAt($, key, subject)).pass
  if (had !== undefined) {
    if (live(had)) count.standing += 1
    else count.ended += 1
    return false
  }
  const kept = await keepPass($, key, () => ({ ...fresh, subject }))
  if ('standing' in kept) {
    count.standing += 1
    return false
  }
  count.jobs += 1
  await logged(
    $,
    DECISIONS,
    'seeded',
    { subject, lasting: true, why: job.why, ...(job.pr !== undefined ? { pr: job.pr } : {}) },
    `write the line of the pass it seeded for ${job.branch} in ${base(r.main)}`,
    'the pass stands, and the review does not count it',
  )
  return true
}

/**
 * Whether this Mac's baseline is being seeded now: a session start has taken the seeding, has not
 * finished it, and took it less than BASELINE_RETAKE_MS ago. A job already under way has no pass
 * yet then, and gets one when the seeding ends. Throws where the store fails.
 */
export async function seedingNow($: EngineInterface): Promise<boolean> {
  const mark: unknown = await $.store.get(BASELINE_KEY)
  if (!isFields(mark) || mark.done === true) return false
  return isSeedingFresh(mark, await $.clock.now())
}

// Whether the unfinished seeding `mark` records was taken less than BASELINE_RETAKE_MS before
// `now`. One whose time cannot be read counts as taken long ago: it lets no change through, and
// the next start takes it over.
function isSeedingFresh(mark: Record<string, unknown>, now: number): boolean {
  if (!isTime(mark.at)) return false
  return now - Date.parse(mark.at) < BASELINE_RETAKE_MS
}

const HELD = 'no job there was given a pass, and one already under way is held until it is claimed or declared exempt'

type Found = { repositories: Repository[]; unplaced: Map<string, string> }

// What one run over some repositories came to. `given` holds the branches the rule gives a pass
// in each repository read, by its main working tree, and `added` the subjects this run gave one.
// `read` and `unread` name each repository by its main working tree, or by the checkout's root
// where git could place none, and `whys` says why each of `unread` could not be read.
type Swept = {
  count: Count
  given: Map<string, Set<string>>
  added: Set<string>
  read: string[]
  unread: string[]
  whys: string[]
  unlisted: string[]
  unchecked: string[]
  unkept: unknown[]
}

const quietly = async <T,>(work: () => Promise<T>): Promise<{ value: T } | { err: unknown }> => {
  try {
    return { value: await work() }
  } catch (err) {
    return { err }
  }
}

// The hold a seeding again keeps on the record while it works: the session and the time its take
// was written under, when it was last written, and whether another start has taken the record.
type Hold = { session: string; at: string; stamped: number; isLost: boolean }
/** How long a seeding again works before it writes its hold on the record afresh. */
export const BASELINE_BEAT_MS = BASELINE_RETAKE_MS / 5

// Whether a seeding again still holds the record, with its hold written afresh once
// BASELINE_BEAT_MS has passed, so a long one is not taken over while it is at work. A hold another
// start has taken is lost for good, and the run that lost it stops. Throws where the store fails.
async function stillHeld($: EngineInterface, hold: Hold): Promise<boolean> {
  if (hold.isLost) return false
  const now = await $.clock.now()
  if (now - hold.stamped < BASELINE_BEAT_MS) return true
  const mine = await readAt($, BASELINE_KEY)
  const taken = isFields(mine.value) && isFields(mine.value.again) ? mine.value.again : undefined
  const at = iso(now)
  if (!isFields(mine.value) || taken === undefined || taken.session !== hold.session || taken.at !== hold.at || !(await setAt($, BASELINE_KEY, { ...mine.value, again: { ...taken, at } }, mine.version))) {
    hold.isLost = true
    return false
  }
  hold.at = at
  hold.stamped = now
  return true
}

// A pass for each job under way, as of `asOf`, in each repository found. One that cannot be read
// gets none: it is said where `isSaid`, and otherwise only handed back, for a run that tries again
// a repository Dan was already told of. A run with a `hold` stops at the repository it finds the
// hold lost before. Throws only where the hold cannot be read or written.
async function passesGiven($: EngineInterface, found: Found, fresh: Omit<Pass, 'subject'>, asOf: number, isSaid: boolean, hold: Hold | null): Promise<Swept> {
  const s: Swept = { count: { jobs: 0, standing: 0, ended: 0, old: 0, merged: 0 }, given: new Map(), added: new Set(), read: [], unread: [], whys: [], unlisted: [], unchecked: [], unkept: [] }
  for (const [root, why] of found.unplaced) {
    if (isSaid) await fault($, `find the repository of ${base(root)}`, HELD, new Error(why))
    s.unread.push(root)
    s.whys.push(why)
  }
  for (const r of found.repositories) {
    if (hold !== null && !(await stillHeld($, hold))) break
    const read = isSaid ? await step($, `list the branches under way in ${base(r.main)}`, HELD, () => jobsOf($, r, asOf)) : await quietly(() => jobsOf($, r, asOf))
    if (!('value' in read)) {
      s.unread.push(r.main)
      s.whys.push(errorText(read.err, MOD))
      continue
    }
    s.read.push(r.main)
    if (!read.value.isListed) s.unlisted.push(base(r.main))
    if (!read.value.isChecked) s.unchecked.push(base(r.main))
    s.count.old += read.value.old
    s.count.merged += read.value.merged
    s.given.set(r.main, new Set(read.value.jobs.map(job => job.branch)))
    for (const job of read.value.jobs) {
      try {
        if (await seedOne($, r, job, fresh, s.count)) s.added.add(`${r.main}@${job.branch}`)
      } catch (err) {
        s.unkept.push(err)
      }
    }
  }
  if (s.unkept.length) await fault($, `keep a pass for ${many(s.unkept.length, 'job', 'jobs')} already under way`, 'each has no pass and is held until it is claimed or declared exempt', s.unkept[0])
  return s
}

// The pass a seeding at `at` gives, before its subject is named.
async function freshOf($: EngineInterface, at: string, session: string): Promise<Omit<Pass, 'subject'>> {
  return { v: 1, kind: 'predates-guard', from: 'tool', at, session, headless: await headlessOf($), agent: null, lasting: true, used: at }
}

// What a seeded Mac's record leaves a later session start to do: `whole`, the Mac seeded again
// under the rule the guard has now, or the places it could not read, read again beside the
// repositories it did read.
type Owed = { whole: true } | { whole: false; unread: string[]; read: string[] }
type Later = { mark: Record<string, unknown>; version: number; owed: Owed; now: number }

// A list of places as a record keeps one, or undefined where what it keeps is no list of texts.
const placesKept = (v: unknown): string[] | undefined => (Array.isArray(v) && v.every((x): x is string => typeof x === 'string') ? v : undefined)

// What the record of a seeded Mac leaves to do, or undefined where it leaves nothing. A record
// that names a rule newer than this guard has was written by a newer guard, whose sessions act on
// it: nothing here seeds a Mac back under an older rule.
function owedOf(mark: Record<string, unknown>): Owed | undefined {
  const rule = mark.rule
  if (typeof rule !== 'number' || !Number.isSafeInteger(rule) || rule < BASELINE_RULE) return { whole: true }
  if (rule > BASELINE_RULE) return undefined
  const unread = placesKept(mark.unread)
  const read = placesKept(mark.read)
  if (unread === undefined || read === undefined) return { whole: true }
  return unread.length === 0 ? undefined : { whole: false, unread, read }
}

// When a seeded Mac was last seeded, for the first time or again, or undefined where its record
// does not say, which counts as long ago.
const triedAt = (mark: Record<string, unknown>): number | undefined => {
  const again = isFields(mark.again) ? mark.again.at : undefined
  return isTime(again) ? Date.parse(again) : isTime(mark.at) ? Date.parse(mark.at) : undefined
}

// The repositories the places a record could not read name now, each to be read once. `known`
// counts the places that turned out to be in a repository already read, and `gone` the ones no
// longer a checkout on disk: neither is tried again.
async function unreadNow($: EngineInterface, owed: { unread: string[]; read: string[] }): Promise<{ found: Found; known: number; gone: number }> {
  const repositories = new Map<string, Repository>()
  const unplaced = new Map<string, string>()
  let known = 0
  let gone = 0
  for (const path of owed.unread) {
    const one = await repositoriesOf($, [path])
    for (const [root, why] of one.unplaced) unplaced.set(root, why)
    const r = one.repositories[0]
    if (r === undefined) {
      if (one.unplaced.size === 0) gone += 1
    } else if (owed.read.includes(r.main) || repositories.has(r.main)) known += 1
    else repositories.set(r.main, r)
  }
  return { found: { repositories: [...repositories.values()], unplaced }, known, gone }
}

// Ends one pass the baseline gave, and whether it did. The pass is read again with its version and
// removed on that version, so whatever was written over it since it was found stands: a claim, an
// exemption, any pass that is not the baseline's own. Removed, the branch holds no pass, as a
// branch this rule never gave one. Throws where the store fails.
async function endOne($: EngineInterface, key: string, subject: string): Promise<boolean> {
  const held = await heldAt($, key, subject)
  if (held.pass === undefined || held.pass.kind !== 'predates-guard' || !live(held.pass)) return false
  if (!(await deleteAt($, key, held.version))) return false
  await event($, 'pass-ended', { subject, why: 'baseline-rule', pass: held.pass.kind, rule: BASELINE_RULE, seeded: held.pass.at })
  return true
}

type Ended = { ended: number; kept: number; left: number; changedSince: number; unended: unknown[] }

// Ends every live pass the baseline gave, in a repository `s` read, on a branch the rule gives
// none. `kept` counts the ones the rule gives, `left` the ones in a repository `s` did not read,
// and `changedSince` the ones no longer the baseline's when it came to end them. A pass that
// cannot be ended still passes, which is said. `did.ended` is moved as each one ends, and the run
// stops at the pass it finds its hold lost before. Throws where the store cannot list what it
// holds, or the hold cannot be read or written.
async function passesEnded($: EngineInterface, s: Swept, found: Found, did: { ended: number }, hold: Hold): Promise<Ended> {
  const out: Ended = { ended: 0, kept: 0, left: 0, changedSince: 0, unended: [] }
  // Longest first, so a pass is judged in the repository whose path its subject carries whole.
  const mains = [...new Set([...s.read, ...found.repositories.map(r => r.main)])].sort((a, b) => b.length - a.length)
  for (const key of (await $.store.keys()).filter(k => k.startsWith(PASS_PREFIX))) {
    const kept: unknown = await $.store.get(key)
    if (!isFields(kept) || kept.kind !== 'predates-guard' || kept.ended !== undefined || typeof kept.subject !== 'string') continue
    const subject = kept.subject
    // The baseline keeps a pass under its branch's own key and no other.
    if (key !== (await seededKey(subject)) || s.added.has(subject)) continue
    const main = mains.find(m => subject.startsWith(`${m}@`))
    const given = main === undefined ? undefined : s.given.get(main)
    if (main === undefined || given === undefined) out.left += 1
    else if (given.has(subject.slice(main.length + 1))) out.kept += 1
    else if (!(await stillHeld($, hold))) break
    else
      try {
        if (await endOne($, key, subject)) {
          out.ended += 1
          did.ended += 1
        } else out.changedSince += 1
      } catch (err) {
        out.unended.push(err)
      }
  }
  if (out.unended.length)
    await fault($, `end ${many(out.unended.length, 'pass', 'passes')} its baseline gave that the rule it has now does not give`, 'each still passes, and a session start ten minutes on tries again', out.unended[0])
  return out
}

// A seeded Mac seeded again: under the rule the guard has now where its record names an older one,
// or in the repositories its record says could not be read. No sooner than BASELINE_RETAKE_MS
// after it was last seeded, and by one start of several, since the record is taken at the version
// it was read at. Its record stays done throughout. Never throws.
async function seededAgain($: EngineInterface, cwd: string, { mark, version, owed, now }: Later): Promise<void> {
  const tried = triedAt(mark)
  if (tried !== undefined && now - tried < BASELINE_RETAKE_MS) return
  const did = { ended: 0, added: 0 }
  const stand = () => `the ${many(did.ended, 'pass', 'passes')} it ended and the ${did.added} it gave stand as they are now`
  await step(
    $,
    owed.whole ? 'seed its baseline again under the rule it has now' : 'read again the repositories its baseline could not read',
    () => `${did.ended + did.added > 0 ? stand() : 'every pass stands as it was'}, and a session start ten minutes on tries again`,
    async () => {
      const session = await $.session.id()
      const at = iso(now)
      if (!(await setAt($, BASELINE_KEY, { ...mark, again: { at, session } }, version))) return
      // The baseline is the jobs under way when the guard began to refuse here, so a branch is
      // counted by that day however much later the Mac is seeded again.
      const first = isTime(mark.at) ? Math.min(Date.parse(mark.at), now) : now
      const scope = owed.whole ? { found: await repositoriesOf($, await placesOf($, cwd)), known: 0, gone: 0 } : await unreadNow($, owed)
      const hold: Hold = { session, at, stamped: now, isLost: false }
      // Given before any is ended, so no job the rule passes is without a pass in between.
      const s = await passesGiven($, scope.found, await freshOf($, at, session), first, owed.whole, hold)
      did.added = s.count.jobs
      const e = await passesEnded($, s, scope.found, did, hold)
      // Another start has the record: it does all of this over, and what was done here stands under it.
      if (hold.isLost) return
      // Where a pass could not be kept or ended the record is left as it was, so a later start does this again.
      const isDone = s.unkept.length === 0 && e.unended.length === 0
      const read = owed.whole ? s.read : [...new Set([...owed.read, ...s.read])]
      const finished = await step($, 'record that its baseline was seeded again', () => `${stand()}, and a session start ten minutes on looks again`, async () => {
        const mine = await readAt($, BASELINE_KEY)
        const taken = isFields(mine.value) && isFields(mine.value.again) ? mine.value.again : undefined
        if (!isFields(mine.value) || taken === undefined || taken.session !== session || taken.at !== hold.at) return false
        const next = { ...mine.value, again: { at: hold.at, session, done: true, added: s.count.jobs, ended: e.ended }, ...(isDone ? { rule: BASELINE_RULE, read, unread: s.unread } : {}) }
        if (!(await setAt($, BASELINE_KEY, next, mine.version))) throw new Error('its record of the baseline was changed by another write as the seeding again finished')
        return true
      })
      if ('said' in finished || !finished.value) return
      const left = owed.whole ? e.left : 0
      await event($, 'baseline-again', {
        whole: owed.whole,
        rule: BASELINE_RULE,
        was: typeof mark.rule === 'number' ? mark.rule : null,
        added: s.count.jobs,
        ended: e.ended,
        kept: e.kept,
        left,
        changedSince: e.changedSince,
        unended: e.unended.length,
        unkept: s.unkept.length,
        standing: s.count.standing,
        mergedBefore: s.count.ended,
        old: s.count.old,
        merged: s.count.merged,
        days: BASELINE_RECENT_DAYS,
        repositories: scope.found.repositories.length,
        read: s.read.length,
        unread: s.unread.length,
        known: scope.known,
        gone: scope.gone,
        unlisted: s.unlisted.length,
        unchecked: s.unchecked.length,
        ...(s.whys.length ? { why: s.whys } : {}),
      })
      // A repository that still cannot be read was said when it first could not: nothing new is said of it.
      if (!owed.whole && s.read.length === 0) return
      await $.ui.log(
        againSaid({ whole: owed.whole, reread: s.read.map(base), repositories: s.read.length, added: s.count.jobs, ended: e.ended, unended: e.unended.length, kept: e.kept, left, unread: s.unread.map(base), unlisted: s.unlisted, unchecked: s.unchecked }),
      )
    },
  )
}

/**
 * The baseline's part of a session start: on a Mac whose baseline was never seeded, a pass for each
 * job already under way and one line saying how many; on one seeded under an older rule, or with a
 * repository it could not read, that Mac seeded again (`seededAgain`); on any other, nothing. `cwd`
 * is the folder the session started in. Never throws.
 */
export async function seeded($: EngineInterface, cwd: string): Promise<void> {
  const due: { later?: Later } = {}
  await step($, 'seed its baseline of the jobs already under way', 'no job already under way was given a pass by this start, and a session start ten minutes on tries again', async () => {
    // Read with no version first: a Mac with nothing left to do costs one read, on any Claude Code.
    const plain: unknown = await $.store.get(BASELINE_KEY)
    if (isFields(plain) && plain.done === true && owedOf(plain) === undefined) return
    const now = await $.clock.now()
    const held = await readAt($, BASELINE_KEY)
    const mark = isFields(held.value) ? held.value : undefined
    if (mark !== undefined && mark.done === true) {
      const owed = owedOf(mark)
      if (owed !== undefined) due.later = { mark, version: held.version, owed, now }
      return
    }
    if (mark !== undefined && isSeedingFresh(mark, now)) return
    const session = await $.session.id()
    const at = iso(now)
    // Taken at the version read, so of sessions starting together one seeds.
    if (!(await setAt($, BASELINE_KEY, { v: 1, at, session, done: false }, held.version))) return

    const found = await repositoriesOf($, await placesOf($, cwd))
    const s = await passesGiven($, found, await freshOf($, at, session), now, true, null)
    const repositories = found.repositories.length

    // The passes are kept by now, so a failure from here on is worded for that. Only the start that
    // still holds the seeding finishes it: one another start took over is that start's to finish,
    // with its own line, and the passes kept here stand under it.
    const finished = await step($, 'record that its baseline was seeded', `the ${many(s.count.jobs, 'pass', 'passes')} it gave ${s.count.jobs === 1 ? 'stands' : 'stand'}, and a session start ten minutes on looks again, which also gives a pass to a job begun since`, async () => {
      const mine = await readAt($, BASELINE_KEY)
      if (!isFields(mine.value) || mine.value.session !== session) return false
      const done = { v: 1, at, session, done: true, jobs: s.count.jobs, repositories, rule: BASELINE_RULE, read: s.read, unread: s.unread }
      if (!(await setAt($, BASELINE_KEY, done, mine.version))) throw new Error('its record of the baseline was changed by another write as the seeding finished')
      return true
    })
    if ('said' in finished || !finished.value) return
    await event($, 'baseline', { ...s.count, days: BASELINE_RECENT_DAYS, repositories, unread: s.unread.length, unlisted: s.unlisted.length, unchecked: s.unchecked.length, unkept: s.unkept.length })
    await $.ui.log(baselineSaid({ jobs: s.count.jobs, old: s.count.old, merged: s.count.merged, repositories, unread: s.unread.map(base), unlisted: s.unlisted, unchecked: s.unchecked }))
  })
  if (due.later !== undefined) await seededAgain($, cwd, due.later)
}
