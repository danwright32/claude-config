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
// A caller can rely on: `seeded` never throwing; the baseline running once on a Mac, however many
// sessions start together; and a repository that could not be read being said, never passed.

import type { EngineInterface } from 'claude-code'
import { isReviewerBranch } from './agents.ts'
import { GUARD_SAID } from './feature.ts'
import { askAnyAccount, type GhRunner } from './mod-kit/ghaccounts.ts'
import { isCount, isTime } from './kept-values.ts'
import { isFields } from './offer-format-4.ts'
import { GIT_MS, base, heldAt, iso, keepPass, live, seededKey, type Pass } from './passes.ts'
import { DECISIONS, EVENTS, event, headlessOf, logged, readRecords } from './records.ts'
import { fault, ran, step } from './step.ts'
import { readAt, setAt } from './versions.ts'
import { inTemp } from './watcher.ts'

/** The store's record that this Mac's baseline was seeded, or is being seeded by a session. */
export const BASELINE_KEY = 'baseline:seeded'
/** How long a seeding that never finished stands before another session start takes it over. */
export const BASELINE_RETAKE_MS = 10 * 60 * 1000
/** How many days before the seeding a branch's tip may have been committed for the branch to count as under way. */
export const BASELINE_RECENT_DAYS = 14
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
  // Where the question was answered the older branches were asked about by name, so only a
  // repository neither listed nor answered leaves an older branch's open pull request unknown.
  const unasked = b.unlisted.filter(name => b.unchecked.includes(name))
  const asked = b.unlisted.filter(name => !b.unchecked.includes(name))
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
  const unread = b.unread.length ? ` It could not read the branches of ${listed(b.unread)}, so a job already under way there has no pass and is held until it is claimed or declared exempt.` : ''
  const unlisted =
    (asked.length ? ` GitHub did not list every open pull request of ${listed(asked)}, so a branch with an open pull request there got a pass only where this Mac holds the branch.` : '') +
    (unasked.length ? ` GitHub did not list every open pull request of ${listed(unasked)}, so a branch there with no commit in the last ${BASELINE_RECENT_DAYS} days got no pass, one with an open pull request included.` : '')
  const unchecked = b.unchecked.length
    ? ` GitHub did not say which branches of ${listed(b.unchecked)} have a merged pull request, so every branch there with a commit in the last ${BASELINE_RECENT_DAYS} days got a pass, one whose pull request has merged included.`
    : ''
  return `${GUARD_SAID} now refuses a first change that has no pass on this Mac. ${found}${old}${merged}${unread}${unlisted}${unchecked}`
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

// The jobs already under way in one repository at `now`, how many older branches and how many
// branches with no commit since their pull request merged got none, whether GitHub listed every
// open pull request of it, and whether it answered the question about its branches (both true
// where there is no remote to ask). Throws where git cannot list its branches, or gives a line the
// tip's commit time cannot be read from.
async function jobsOf($: EngineInterface, r: Repository, now: number): Promise<{ jobs: Job[]; old: number; merged: number; isListed: boolean; isChecked: boolean }> {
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
    // A tip committed after `now`, by a clock that differs, is recent.
    if (now - tip <= RECENT_MS) jobs.set(branch, { branch, why: 'recent-commit' })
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

// One job's pass, kept unless its branch holds a pass already. Throws where the store fails.
async function seedOne($: EngineInterface, r: Repository, job: Job, fresh: Omit<Pass, 'subject'>, count: Count): Promise<void> {
  const subject = `${r.main}@${job.branch}`
  const key = await seededKey(subject)
  const had = (await heldAt($, key, subject)).pass
  if (had !== undefined) {
    if (live(had)) count.standing += 1
    else count.ended += 1
    return
  }
  const kept = await keepPass($, key, () => ({ ...fresh, subject }))
  if ('standing' in kept) {
    count.standing += 1
    return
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

/**
 * The baseline's part of a session start: on a Mac whose baseline was never seeded, a pass for each
 * job already under way and one line saying how many; on any other, nothing. `cwd` is the folder
 * the session started in. Never throws.
 */
export async function seeded($: EngineInterface, cwd: string): Promise<void> {
  await step($, 'seed its baseline of the jobs already under way', 'no job already under way was given a pass by this start, and a session start ten minutes on tries again', async () => {
    // Read with no version first: a Mac seeded already costs one read, on any Claude Code.
    const plain: unknown = await $.store.get(BASELINE_KEY)
    if (isFields(plain) && plain.done === true) return
    const now = await $.clock.now()
    const held = await readAt($, BASELINE_KEY)
    const mark = isFields(held.value) ? held.value : undefined
    if (mark !== undefined && (mark.done === true || isSeedingFresh(mark, now))) return
    const session = await $.session.id()
    const at = iso(now)
    // Taken at the version read, so of sessions starting together one seeds.
    if (!(await setAt($, BASELINE_KEY, { v: 1, at, session, done: false }, held.version))) return

    const { repositories, unplaced } = await repositoriesOf($, await placesOf($, cwd))
    const fresh: Omit<Pass, 'subject'> = { v: 1, kind: 'predates-guard', from: 'tool', at, session, headless: await headlessOf($), agent: null, lasting: true, used: at }
    const count: Count = { jobs: 0, standing: 0, ended: 0, old: 0, merged: 0 }
    const unread: string[] = []
    const unlisted: string[] = []
    const unchecked: string[] = []
    const unkept: unknown[] = []
    for (const [root, why] of unplaced) {
      await fault($, `find the repository of ${base(root)}`, 'no job there was given a pass, and one already under way is held until it is claimed or declared exempt', new Error(why))
      unread.push(base(root))
    }
    for (const r of repositories) {
      const read = await step($, `list the branches under way in ${base(r.main)}`, 'no job there was given a pass, and one already under way is held until it is claimed or declared exempt', () => jobsOf($, r, now))
      if ('said' in read) {
        unread.push(base(r.main))
        continue
      }
      if (!read.value.isListed) unlisted.push(base(r.main))
      if (!read.value.isChecked) unchecked.push(base(r.main))
      count.old += read.value.old
      count.merged += read.value.merged
      for (const job of read.value.jobs) {
        try {
          await seedOne($, r, job, fresh, count)
        } catch (err) {
          unkept.push(err)
        }
      }
    }
    if (unkept.length) await fault($, `keep a pass for ${many(unkept.length, 'job', 'jobs')} already under way`, 'each has no pass and is held until it is claimed or declared exempt', unkept[0])

    // The passes are kept by now, so a failure from here on is worded for that. Only the start that
    // still holds the seeding finishes it: one another start took over is that start's to finish,
    // with its own line, and the passes kept here stand under it.
    const finished = await step($, 'record that its baseline was seeded', `the ${many(count.jobs, 'pass', 'passes')} it gave ${count.jobs === 1 ? 'stands' : 'stand'}, and a session start ten minutes on looks again, which also gives a pass to a job begun since`, async () => {
      const mine = await readAt($, BASELINE_KEY)
      if (!isFields(mine.value) || mine.value.session !== session) return false
      if (!(await setAt($, BASELINE_KEY, { v: 1, at, session, done: true, jobs: count.jobs, repositories: repositories.length }, mine.version))) throw new Error('its record of the baseline was changed by another write as the seeding finished')
      return true
    })
    if ('said' in finished || !finished.value) return
    await event($, 'baseline', { ...count, days: BASELINE_RECENT_DAYS, repositories: repositories.length, unread: unread.length, unlisted: unlisted.length, unchecked: unchecked.length, unkept: unkept.length })
    await $.ui.log(baselineSaid({ jobs: count.jobs, old: count.old, merged: count.merged, repositories: repositories.length, unread, unlisted, unchecked }))
  })
}
