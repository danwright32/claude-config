import { repoFromRemotes, type GithubOf } from './overnight.ts'
import { etWhen } from './sleep.ts'
import { errorText } from './mod-kit/skew.ts'
import { allowanceCall, allowanceLib, allowanceRun, allowanceStop, allowanceWarning, viaAllowance, type AllowanceRun } from './mod-kit/ghallowance.ts'

// Sleep mode phase 3 (#834): the wake check. The overnight rules (overnight.ts) judge the words of a
// call, and a text match always has a way around it, so at wake the real state since sleep began is
// read: issues created, milestones touched, LESSONS.md changed (on GitHub and the installed copy),
// and deploy runs. Every hit goes at the top of the night's report; an issue filed overnight that
// needs nothing from Dan is no hit but `filed`, said in one line under Done (#3273). A read that
// fails is said as not checked, never as nothing found (L460, L11).
//
// Which repositories: every one the gh login had an event in since sleep began (read page by page,
// as far back as GitHub keeps them, its newest 300, and any window before that said, #1160), every
// one an issue was created in, and the config repository (the live sync clone's). A milestone made in a
// repository with no other event that night is not seen; the events API carries none for it.
// GitHub is read as the account gh is logged in as, so another account's work is not read.

export type Ran = { exitCode: number; stdout: string; stderr: string }
/** Runs a command; `timeoutMs` is the most it may take, when the caller bounds it. */
export type Runner = (argv: string[], timeoutMs?: number) => Promise<Ran>
/** The whole check's deadline, and the most one GitHub read may take. */
export const WAKE_CHECK_MS = 30_000
const READ_MS = 20_000
/** GitHub keeps a user's newest 300 events: three pages of 100 (page 4 answers HTTP 422). */
const EVENTS_PER_PAGE = 100
const EVENT_PAGES = 3
/**
 * A repository's workflow runs, a page of 100 at a time (GitHub's most). Filtered by `created`,
 * GitHub lists at most 1,000 runs (its REST documentation, List workflow runs for a repository), so
 * page 11 is never asked for (#3284).
 */
const RUNS_PER_PAGE = 100
const RUN_PAGES = 10
/**
 * `checked` is one line saying how many repositories were read and what was left out as healthy
 * (#2766): it is written every time the check runs, so a quiet night reads differently from a check
 * that never ran or stopped looking (Dan's alert rule: silence must still mean healthy).
 */
export type WakeFindings = { hits: string[]; unmeasured: string[]; checked: string; steps: Step[]; stopped: Stopped | null; filed: Filed[] }
/**
 * #3273: an issue filed overnight that needs nothing from Dan. It is already on his list by being an
 * issue, so the report says it once, in one line under Done, and the morning puts no picker to him.
 */
export type Filed = { repo: string; issue: number; title: string }
/**
 * #3273: every kind of row the check puts to Dan ("Done overnight, check it", one picker a kind),
 * each looked at on Dan's reasoning for filed issues: a row stays only where something is left for
 * him to decide. Every row is written with one of these leads, and test-sleep-report.sh fails on one
 * that is not, so a new kind is decided on here before it reaches the morning.
 */
export const ROW_KINDS = {
  // Only one that needs him: filed without a required field, in a repository no session worked
  // tonight (a public one is seen by other people), or with the title of an open issue there.
  issue: 'Issue created overnight',
  // The night's own work and changes from his own accounts are left out above, so what is left is
  // another person's change or the milestone itself, which the overnight rules refuse.
  milestone: 'Milestone touched overnight',
  // Kept as they were: whether either can be dropped is Dan's to say (#3273). The
  // overnight rules refuse a write to LESSONS.md, but a night's merge of a branch written in the day,
  // or a sync pull of the other Mac's day, changes it too, and the check cannot tell them apart yet.
  lessonsGithub: 'LESSONS.md changed overnight on GitHub',
  lessonsInstalled: 'The installed LESSONS.md changed overnight',
  // Healthy runs are counted in `checked`, never rows (#2766, #3282): what is left failed, was still
  // running at wake, or is a passing deploy nothing accounts for: a push's deploy of a merge the
  // night recorded nothing about, or a dispatch not shown to run on a schedule (its workflow file
  // holds none, cannot be read, is not named by the run, or is not a plain file under
  // .github/workflows).
  deploy: 'Deploy run overnight',
  scheduled: 'Scheduled run overnight',
  dispatched: 'Dispatched run overnight',
} as const
// The issue field gate's own rules (hooks/issue_field_gate.py: LEVEL, has_category, HEADING_LINE),
// which test-sleep-report.sh holds these to: a priority level, any other label as a category, and
// an Open questions heading on a line of its own.
const LEVEL = /^priority-p[0-4]$/i
const OPEN_QUESTIONS = /^[ \t]*#{1,6}[ \t]*Open questions[ \t]*\r?$/im
type IssueJson = { labels?: ({ name?: unknown } | null)[] | null; milestone?: unknown; body?: unknown }
/** The required fields an issue lacks, in the words the report uses; empty when it has them all. */
export const missingFields = (i: IssueJson): string[] => {
  const names = (Array.isArray(i.labels) ? i.labels : []).map(l => (l && typeof l.name === 'string' ? l.name : '')).filter(Boolean)
  return [
    i.milestone ? '' : 'a milestone',
    names.some(n => LEVEL.test(n)) ? '' : 'a priority level',
    names.some(n => !LEVEL.test(n)) ? '' : 'a category label',
    typeof i.body === 'string' && OPEN_QUESTIONS.test(i.body) ? '' : 'an Open questions section',
  ].filter(Boolean)
}
const andList = (xs: string[]) => (xs.length < 2 ? xs.join('') : `${xs.slice(0, -1).join(', ')} and ${xs.at(-1)}`)
/** A title as two issues are compared by: case and spacing never make two titles different. */
const sameTitle = (t: string) => t.toLowerCase().split(/\s+/).filter(Boolean).join(' ')
/** How many of a repository's open issues are read to find a twin; a full page is said as not all read. */
const OPEN_LIMIT = 1000
/**
 * #3240: the parts the check reads GitHub in, in the order it reads them. A stop at the limit is said
 * by the part it was in, because the morning after 17 Nov 2026 said only that the check had stopped.
 */
export const PARTS = [
  'the GitHub login',
  'the GitHub events since sleep began',
  'the issues created overnight',
  'the changes to the lessons file on GitHub',
  'the milestones in each repository',
  'the deploy runs in each repository',
] as const
/** One GitHub read the check made: its part (1 based, in PARTS), what it read, and how long it took (ms). */
export type Step = { part: number; step: string; ms: number }
/**
 * Where a check that reached its limit stopped (#3240): the part, the last read it made and the
 * first it did not, how long after it began, how far it got in that part (pages of events read, or
 * repositories finished of the ones to read, in the parts read one repository at a time), and its
 * slowest reads. `text` is the one line saying it, built from these same values.
 */
export type Stopped = {
  limitMs: number
  part: number
  parts: number
  partName: string
  last: Step | null
  next: string
  elapsedMs: number
  done?: number
  total?: number
  /** The pages of events read, for a stop among the events (part 2). */
  pages?: number
  /** The three slowest reads, the ones `text` names. */
  slowest: Step[]
  text: string
}
const secs = (ms: number) => `${(ms / 1000).toFixed(1)} s`
/** How a finished run ended, in the words the report uses; every conclusion but these is said as GitHub names it. */
const ENDED: Record<string, string> = { success: 'passed', failure: 'failed', cancelled: 'cancelled', timed_out: 'timed out', skipped: 'skipped' }
const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`
/** The time now in ms: the engine's clock (`$.clock.now`), never Date.now, which no test can move. */
export type Clock = () => number | Promise<number>

const SLUG = /^[\w.-]+\/[\w.-]+$/
// The note kinds that say a session worked an issue or pull request tonight, in the schema
// sleep-report.py documents: a claim, its release, done, parked and failed. A question names an
// issue Dan was asked about, which no session changed, so it explains nothing (#2393).
const WORKED = new Set(['claim', 'released', 'done', 'parked', 'failed'])
/**
 * The issues and pull requests one line of the night's notes says a session worked, each as
 * owner/name#n lowercased: the same record the sleep report checks against GitHub at wake (#2393).
 */
export const workedOn = (note: unknown): string[] => {
  if (!note || typeof note !== 'object') return []
  const n = note as { kind?: unknown; repo?: unknown; issue?: unknown; pr?: unknown }
  if (typeof n.kind !== 'string' || !WORKED.has(n.kind) || typeof n.repo !== 'string' || !SLUG.test(n.repo)) return []
  const repo = n.repo.toLowerCase()
  return [n.issue, n.pr].filter((x): x is number => Number.isInteger(x)).map(x => `${repo}#${x}`)
}
/** GitHub's issue events for a repository: three pages of 100, newest first, as far back as read. */
const ISSUE_EVENT_PAGES = 3
/**
 * How long after the newest issue event a milestone's updated_at may still be that event's own
 * change: measured 2026-11-07, an issue added at 14:31:51 moved its milestone to 14:31:52. A later
 * time is a change to the milestone itself, which no issue event records.
 */
const SAME_CHANGE_MS = 60_000
/** What each issue event that moves a milestone did, as the report says it. */
const MOVES: Record<string, string> = { closed: 'closed', reopened: 'reopened', milestoned: 'added to it', demilestoned: 'removed from it' }

/** A workflow's file as a run record names it: GitHub reads workflows only from this folder. */
const WORKFLOW_FILE = /^\.github\/workflows\/[^/@]+\.ya?ml$/
// A key at the start of a line, bare or quoted, with its indent. A comment line never matches,
// since it starts with #.
const KEY_LINE = /^( *)(["']?)([\w-]+)\2[ \t]*:(?:[ \t]|$)(.*)$/
/**
 * Whether a workflow file's top level `on:` key holds a `schedule` trigger, read without a YAML
 * parser: true or false, or the reason it cannot be judged. Only a key directly under `on:` counts,
 * so the word in a comment, a string, a name or a deeper key does not. GitHub needs a cron list
 * under `schedule:`, so `on:` as one event or a list of names holds none. A flow mapping
 * (`on: {...}`) is not read and is said so, so a run on such a workflow stays listed.
 */
export const holdsSchedule = (text: string): boolean | string => {
  const lines = text.split(/\r?\n/)
  const top = lines.findIndex(l => {
    const k = KEY_LINE.exec(l)
    return k !== null && k[1] === '' && k[3] === 'on'
  })
  if (top < 0) return 'its file holds no on: key'
  const inline = (KEY_LINE.exec(lines[top]!)?.[4] ?? '').replace(/(^|[ \t])#.*$/, '').trim()
  if (inline.startsWith('{')) return 'its file writes the on: key in a form the check does not read'
  if (inline) return false
  let child: number | null = null
  for (const l of lines.slice(top + 1)) {
    const body = l.trimStart()
    if (!body || body.startsWith('#')) continue
    const indent = l.length - body.length
    if (indent === 0) break
    child ??= indent
    if (indent !== child) continue
    if (KEY_LINE.exec(l)?.[3] === 'schedule') return true
  }
  return false
}

const iso = (ms: number) => new Date(ms).toISOString().replace(/\.\d{3}Z$/, 'Z')
const firstLine = (s: string) => s.trim().split('\n')[0]?.trim() ?? ''
const at = (s: unknown) => (typeof s === 'string' ? Date.parse(s) : Number.NaN)

/**
 * What GitHub and the disk say happened since `since` (ms), read through `run`. `repos` are the
 * repositories the night's notes name, each read whatever the events feed shows (#834 review: a
 * private repository the feed leaves out is still read). `github` reads a remote's address, the
 * live sync clone's among them, as mod-kit's one reader does (#951). `mtimeOf` dates a file (ms),
 * rejecting with the reason when it cannot (#2016). `worked` are the issues and pull requests the
 * night's notes say its sessions worked (workedOn), which explain a milestone they moved (#2393).
 * Every GitHub read goes through the allowance floor (mod-kit's ghallowance.ts) as one run, `allowance`
 * when given, else one started here: a read the floor refuses is said as not checked, in the floor's
 * own words, and so is every read after it.
 */
export const wakeCheck = async (
  runAny: Runner,
  o: { since: number; home: string; github: GithubOf; repos?: string[]; worked?: string[]; now: Clock; budgetMs?: number; mtimeOf: (path: string) => Promise<number>; allowance?: AllowanceRun },
): Promise<WakeFindings> => {
  const hits: string[] = []
  const filed: Filed[] = []
  const unmeasured: string[] = []
  // GitHub's reads together keep to one deadline (L110): wake and its reply wait on them, and then
  // on the report's own final render, which has its own 90 s, so this check takes 30 s at most.
  // Each read is given only the time left (never more than 20 s), a read past the deadline is not
  // made, and that is said once; the local reads (git, the file stat) always run.
  // Timed on the clock the caller passes, the engine's in the hooks, so a test that moves the
  // engine's clock moves this deadline and never waits for real (#1147, L524).
  const { now } = o
  const budget = o.budgetMs ?? WAKE_CHECK_MS
  const started = await now()
  const SKIPPED = -2
  // #3240: every GitHub read is timed and kept with its part, on every run, so the limit can be set
  // from real nights (L172); the first read past the deadline records where the check stopped, and
  // the one line saying so is written where that happened, once the rest of the check is known.
  let part = 1
  const steps: Step[] = []
  let stop: Omit<Stopped, 'text' | 'pages' | 'slowest'> | null = null
  let stopAt = 0
  // What the parts read one repository at a time had finished, and the events window not reached.
  let repoDone = 0
  let eventsWindow: string | null = null
  const allowance = o.allowance ?? allowanceRun(allowanceLib(o.home), 'wake-check', started)
  let unkept: string | null = null
  const run = async (argv: string[], step = ''): Promise<Ran> => {
    if (argv[0] !== 'gh' && !allowanceCall(argv)) return runAny(argv)
    const before = await now()
    const left = budget - (before - started)
    if (left <= 0) {
      if (!stop) {
        stopAt = unmeasured.length
        const repoPart = part === 5 || part === 6
        stop = {
          limitMs: budget,
          part,
          parts: PARTS.length,
          partName: PARTS[part - 1] ?? '',
          last: steps.at(-1) ?? null,
          next: step,
          elapsedMs: before - started,
          ...(repoPart ? { done: repoDone, total: repos.length } : {}),
        }
      }
      return { exitCode: SKIPPED, stdout: '', stderr: '' }
    }
    const r = await runAny(argv, Math.min(READ_MS, left))
    steps.push({ part, step, ms: (await now()) - before })
    if (r.exitCode === 0) unkept ??= allowanceWarning(r.stderr)
    // A read the floor refused is shown by the floor's own line, never by a notice printed before it.
    const held = allowanceStop(r)
    return held ? { ...r, stderr: held } : r
  }
  // A GitHub read, `gh WORDS`, through the allowance floor in this check's run.
  const ask = (words: string[], step: string): Promise<Ran> => run(viaAllowance(allowance, words), step)
  const since = iso(o.since)
  // A time GitHub did not give, or gave unreadable, is unknown: said as not checked, never compared
  // away as before sleep nor counted as overnight (L50).
  const when = (s: unknown): 'overnight' | 'before' | 'unknown' => {
    const t = at(s)
    return Number.isNaN(t) ? 'unknown' : t >= o.since ? 'overnight' : 'before'
  }
  const NO_TIME = 'is unknown (GitHub gave no time)'
  // One read, its JSON parsed; a failure is said under `what`, and the answer is null.
  const json = async <T>(words: string[], what: string): Promise<T | null> => {
    const r = await ask(words, `the ${what}`)
    if (r.exitCode === SKIPPED) return null
    const tool = `gh ${words[0]}${words[0] === 'search' || words[0] === 'run' ? ` ${words[1]}` : ''}`
    if (r.exitCode !== 0) {
      unmeasured.push(`${what} were not checked (${tool}: ${firstLine(r.stderr) || `exit ${r.exitCode}`})`)
      return null
    }
    try {
      return JSON.parse(r.stdout) as T
    } catch {
      unmeasured.push(`${what} were not checked (${tool}: the answer was not JSON)`)
      return null
    }
  }

  const repos: string[] = []
  const addRepo = (r: string | undefined) => {
    if (r && !repos.includes(r.toLowerCase())) repos.push(r.toLowerCase())
  }
  for (const r of o.repos ?? []) addRepo(r)
  // The repositories the night's notes name, before the events add theirs: the ones worked tonight.
  const noted = new Set(repos)
  const issueKeys = new Set<string>()
  const created: Filed[] = []
  const issue = (repo: string, n: number, title: string) => {
    const key = `${repo.toLowerCase()}#${n}`
    if (issueKeys.has(key)) return
    issueKeys.add(key)
    created.push({ repo: repo.toLowerCase(), issue: n, title })
  }

  const login = await ask(['api', 'user', '--jq', '.login'], 'the GitHub login')
  const me = login.exitCode === 0 ? login.stdout.trim() : ''
  if (!me) unmeasured.push(`GitHub was not checked at all: the gh login could not be read (${firstLine(login.stderr) || 'no login printed'})`)
  else {
    type Ev = { type?: string; created_at?: string; repo?: { name?: string }; payload?: { action?: string; issue?: { number?: number; title?: string } } }
    // Page by page back to the moment sleep began (#1160): one page of 100 left a busy night's
    // earlier repositories unread. GitHub keeps a user's newest 300 events, so page 4 is never asked
    // for (it answers HTTP 422, measured 2026-10-13); each page goes through `run`, so the pages
    // keep to the check's one deadline. A window not read is said by its two ends: sleep's start
    // and the oldest event read, never as a count.
    const events: Ev[] = []
    let oldest: number | null = null
    const span = () => (oldest === null ? `since ${etWhen(o.since)}` : `from ${etWhen(o.since)} to ${etWhen(oldest)}`)
    const unread = (why: string) => {
      unmeasured.push(`the GitHub events ${span()} were not read for the repositories to check (${why})`)
    }
    part = 2
    for (let p = 1; p <= EVENT_PAGES; p++) {
      const r = await ask(['api', `users/${me}/events?per_page=${EVENTS_PER_PAGE}&page=${p}`], `page ${p} of the GitHub events`)
      if (r.exitCode === SKIPPED) {
        // Said in the stop's own line (#3240), which names this part and how far it got.
        eventsWindow = span()
        break
      }
      if (r.exitCode !== 0) {
        unread(`page ${p}: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
        break
      }
      let page: Ev[] | null = null
      try {
        const got: unknown = JSON.parse(r.stdout)
        if (Array.isArray(got)) page = got as Ev[]
      } catch {
        // said just below, as for an answer that is JSON but not a list
      }
      if (!page) {
        unread(`page ${p}: the answer was not JSON`)
        break
      }
      events.push(...page)
      for (const e of page) {
        const t = at(e.created_at)
        if (!Number.isNaN(t) && (oldest === null || t < oldest)) oldest = t
      }
      // A page that is not full is the last there is; one reaching back past sleep's start is the last needed.
      if (page.length < EVENTS_PER_PAGE || page.some(e => when(e.created_at) === 'before')) break
      if (p === EVENT_PAGES) unread(`GitHub gives only the newest ${EVENT_PAGES * EVENTS_PER_PAGE} of a user's events`)
    }
    // An event of unknown time still names a repository to read: reading one more costs nothing.
    const recent = events.filter(e => when(e.created_at) !== 'before')
    for (const e of recent) {
      addRepo(e.repo?.name)
      const i = e.payload?.issue
      if (e.type !== 'IssuesEvent' || e.payload?.action !== 'opened' || !e.repo?.name || typeof i?.number !== 'number') continue
      if (when(e.created_at) === 'unknown') unmeasured.push(`when issue ${e.repo.name.toLowerCase()}#${i.number} was opened ${NO_TIME}`)
      else issue(e.repo.name, i.number, i.title ?? '')
    }
    // The search index can lag, and the events can too, so both are read (L1014).
    type Found = { repository?: { nameWithOwner?: string }; number?: number; title?: string }
    part = 3
    const found = await json<Found[]>(['search', 'issues', '--author', '@me', '--created', `>=${since}`, '--json', 'repository,number,title,url', '--limit', '100'], 'issues created overnight')
    for (const f of found ?? []) {
      const repo = f.repository?.nameWithOwner
      if (!repo || typeof f.number !== 'number') continue
      addRepo(repo)
      issue(repo, f.number, f.title ?? '')
    }
    // #3273: each issue filed overnight is read whole, and its repository's open issues once, and
    // only one that needs Dan stays a row. A read not made keeps it a row, saying so (L460).
    const openOf = new Map<string, { titles: { number: number; title: string }[] } | { why: string }>()
    const why = (r: Ran, tool: string) =>
      r.exitCode === SKIPPED ? 'the check ran out of time first' : `${tool}: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`
    for (const c of created) {
      const key = `${c.repo}#${c.issue}`
      const needs: string[] = []
      if (!noted.has(c.repo)) needs.push('in a repository no session worked tonight')
      const got = await ask(['api', `repos/${c.repo}/issues/${c.issue}`], `issue ${key}`)
      let fields: IssueJson | null = null
      if (got.exitCode === 0) {
        try {
          const j: unknown = JSON.parse(got.stdout)
          if (j && typeof j === 'object') fields = j as IssueJson
        } catch {
          // said just below
        }
      }
      if (!fields) needs.push(`its required fields were not checked: ${got.exitCode === 0 ? 'gh api: the answer was not JSON' : why(got, 'gh api')}`)
      else {
        const missing = missingFields(fields)
        if (missing.length) needs.push(`filed without ${andList(missing)}`)
      }
      if (!openOf.has(c.repo)) {
        const r = await ask(['issue', 'list', '-R', c.repo, '--state', 'open', '--limit', String(OPEN_LIMIT), '--json', 'number,title'], `the open issues in ${c.repo}`)
        let list: { number: number; title: string }[] | null = null
        if (r.exitCode === 0) {
          try {
            const j: unknown = JSON.parse(r.stdout)
            if (Array.isArray(j)) list = j.filter(x => x && typeof x.number === 'number').map(x => ({ number: x.number as number, title: typeof x.title === 'string' ? x.title : '' }))
          } catch {
            // said just below
          }
        }
        openOf.set(c.repo, list === null ? { why: r.exitCode === 0 ? 'gh issue list: the answer was not JSON' : why(r, 'gh issue list') }
          : list.length >= OPEN_LIMIT ? { why: `only the first ${OPEN_LIMIT} open issues were read` } : { titles: list })
      }
      const open = openOf.get(c.repo)
      if (open && 'why' in open) needs.push(`whether it repeats an open issue was not checked: ${open.why}`)
      else if (open) {
        const twin = open.titles.find(o => o.number !== c.issue && sameTitle(o.title) === sameTitle(c.title))
        if (twin) needs.push(`with the same title as open issue #${twin.number}`)
      }
      if (needs.length) hits.push(`${ROW_KINDS.issue}: ${key} "${c.title}" (${needs.join('; ')})`)
      else filed.push(c)
    }
  }

  // LESSONS.md, on GitHub through the live sync clone's repository, and the installed copy.
  part = 4
  const remotes = await run(['git', '-C', `${o.home}/claude-config-sync`, 'remote', '-v'])
  let config: string | null = null
  let unread = firstLine(remotes.stderr)
  if (remotes.exitCode === 0) {
    try {
      config = await repoFromRemotes(remotes.stdout, o.github)
    } catch (err) {
      unread = `its remotes could not be read: ${firstLine(errorText(err, 'scope-modes'))}`
    }
  }
  const lessonHits: string[] = []
  if (!config) unmeasured.push(`LESSONS.md on GitHub was not checked: the config repository could not be read from ~/claude-config-sync (${unread || 'no one GitHub remote'})`)
  else {
    addRepo(config)
    if (me) {
      type Commit = { sha?: string; commit?: { message?: string } }
      const commits = await json<Commit[]>(['api', `repos/${config}/commits?path=payload/LESSONS.md&since=${since}`], 'LESSONS.md changes on GitHub')
      for (const c of commits ?? []) lessonHits.push(`${ROW_KINDS.lessonsGithub}: ${(c.sha ?? '').slice(0, 7)} "${firstLine(c.commit?.message ?? '')}"`)
    }
  }
  // Dated by the caller's file stat, $.fs.stat in the hooks (#2016), never a stat process: BSD's
  // stat -f, which this ran, is file system status to GNU stat on Linux and printed no time there.
  let mtime = Number.NaN
  let unreadMtime = 'no time was given'
  try {
    mtime = await o.mtimeOf(`${o.home}/.claude/LESSONS.md`)
  } catch (err) {
    unreadMtime = firstLine(errorText(err, 'scope-modes')) || 'the read failed'
  }
  if (!Number.isFinite(mtime) || mtime <= 0) unmeasured.push(`the installed LESSONS.md was not checked (its last change could not be read: ${unreadMtime})`)
  else if (mtime >= o.since) lessonHits.push(`${ROW_KINDS.lessonsInstalled}, at ${etWhen(mtime)}`)

  // #2393: updated_at says only that a milestone changed, so the night's own merges and filings
  // were put to Dan every morning. The repository's issue events for the night say what changed;
  // one the night's notes account for (an issue or pull request a session worked, or an issue
  // created overnight, already a line above or `filed` under Done) is left out, and only the
  // rest is reported, by name. A change no issue event records is the milestone itself. What cannot be read is said as
  // not checked, never as explained (L460).
  const worked = new Set((o.worked ?? []).map(k => k.toLowerCase()))
  // #2766: a change made from one of Dan's own accounts (other sessions of his, filing and closing
  // issues) is counted and left out; one by anybody else is still listed. His accounts are every one
  // gh is logged in to on this Mac, read once and only when a change would otherwise be listed; when
  // that cannot be read only the gh login is his, so more is listed, never less.
  const ownAccounts = new Set(me ? [me.toLowerCase()] : [])
  let accountsRead = false
  const own = async (login: string | undefined): Promise<boolean> => {
    if (!login) return false
    if (!ownAccounts.has(login.toLowerCase()) && !accountsRead) {
      accountsRead = true
      const r = await run(['gh', 'auth', 'status', '--json', 'hosts'], 'the accounts gh is logged in to')
      try {
        const hosts = r.exitCode === 0 ? (JSON.parse(r.stdout) as { hosts?: Record<string, { login?: unknown }[]> }).hosts : undefined
        for (const a of hosts?.['github.com'] ?? []) if (typeof a?.login === 'string') ownAccounts.add(a.login.toLowerCase())
      } catch {
        // Not JSON: only the gh login is his, as when the read fails.
      }
    }
    return ownAccounts.has(login.toLowerCase())
  }
  let ownChanges = 0
  const milestonesExplained = async (repo: string, touched: { number?: number; title?: string; updated_at?: string }[]) => {
    type IssueEv = {
      event?: string
      created_at?: string
      actor?: { login?: string } | null
      milestone?: { title?: string } | null
      issue?: { number?: number; milestone?: { number?: number; title?: string } | null } | null
    }
    // Newest first, page by page back to sleep's start, as the user's events are read above.
    const events: IssueEv[] = []
    let oldest: number | null = null
    let gap: string | null = null
    for (let p = 1; p <= ISSUE_EVENT_PAGES; p++) {
      const r = await ask(['api', `repos/${repo}/issues/events?per_page=${EVENTS_PER_PAGE}&page=${p}`], `page ${p} of the issue events in ${repo}`)
      if (r.exitCode === SKIPPED) {
        // The limit itself is said once, in the stop's line (#3240).
        gap = `page ${p}: the check ran out of time first`
        break
      }
      if (r.exitCode !== 0) {
        gap = `page ${p}: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`
        break
      }
      let page: IssueEv[] | null = null
      try {
        const got: unknown = JSON.parse(r.stdout)
        if (Array.isArray(got)) page = got as IssueEv[]
      } catch {
        // said just below, as for an answer that is JSON but not a list
      }
      if (!page) {
        gap = `page ${p}: the answer was not JSON`
        break
      }
      events.push(...page)
      for (const e of page) {
        const t = at(e.created_at)
        if (!Number.isNaN(t) && (oldest === null || t < oldest)) oldest = t
      }
      if (page.length < EVENTS_PER_PAGE || page.some(e => when(e.created_at) === 'before')) break
      if (p === ISSUE_EVENT_PAGES) gap = `GitHub was asked for only the newest ${ISSUE_EVENT_PAGES * EVENTS_PER_PAGE}`
    }
    const gapText = gap === null ? '' : oldest === null ? `its issue events could not be read: ${gap}` : `its issue events from ${etWhen(o.since)} to ${etWhen(oldest)} were not read: ${gap}`
    // The pull requests that closed the night's closed issues, read once, only when a close is not
    // already accounted for: a session's notes may name its pull request and not the issue it closes.
    type Closers = { map: Map<number, string[]>; full: boolean; why: string | null }
    let closers: Closers | null = null
    const closersOf = async (): Promise<Closers> => {
      if (closers) return closers
      const r = await ask(['issue', 'list', '-R', repo, '--state', 'closed', '--search', `closed:>=${since}`, '--json', 'number,closedByPullRequestsReferences', '--limit', '100'], `the closed issues in ${repo}`)
      const failed = (why: string): Closers => (closers = { map: new Map(), full: false, why })
      if (r.exitCode === SKIPPED) return failed('the check ran out of time first')
      if (r.exitCode !== 0) return failed(firstLine(r.stderr) || `exit ${r.exitCode}`)
      let list: unknown
      try {
        list = JSON.parse(r.stdout)
      } catch {
        return failed('the answer was not JSON')
      }
      if (!Array.isArray(list)) return failed('the answer was not JSON')
      type Ref = { number?: unknown; repository?: { nameWithOwner?: unknown; name?: unknown; owner?: { login?: unknown } | null } | null }
      // A reference naming no repository is in this one; one whose repository cannot be read ties nothing.
      const key = (x: Ref): string | null => {
        if (!Number.isInteger(x?.number)) return null
        const rp = x.repository
        if (rp == null) return `${repo}#${x.number}`
        const slug = typeof rp.nameWithOwner === 'string' ? rp.nameWithOwner : typeof rp.owner?.login === 'string' && typeof rp.name === 'string' ? `${rp.owner.login}/${rp.name}` : ''
        return SLUG.test(slug) ? `${slug.toLowerCase()}#${x.number}` : null
      }
      const map = new Map<number, string[]>()
      for (const i of list as { number?: unknown; closedByPullRequestsReferences?: unknown }[]) {
        if (!Number.isInteger(i?.number)) continue
        const refs = Array.isArray(i.closedByPullRequestsReferences) ? (i.closedByPullRequestsReferences as Ref[]) : []
        map.set(i.number as number, refs.map(key).filter((k): k is string => k !== null))
      }
      return (closers = { map, full: list.length >= 100, why: null })
    }
    for (const m of touched) {
      const title = m.title ?? ''
      const mine = (e: IssueEv) => {
        if (e.event === 'milestoned' || e.event === 'demilestoned') return typeof m.title === 'string' && e.milestone?.title === m.title
        if (e.event !== 'closed' && e.event !== 'reopened') return false
        const im = e.issue?.milestone
        if (!im) return false
        return typeof im.number === 'number' && typeof m.number === 'number' ? im.number === m.number : typeof m.title === 'string' && im.title === m.title
      }
      const unexplained: string[] = []
      const undecided: string[] = []
      let latest = Number.NEGATIVE_INFINITY
      // Oldest first, so the changes read in the order they happened.
      for (const e of events.filter(mine).filter(e => when(e.created_at) !== 'before').reverse()) {
        const t = at(e.created_at)
        if (!Number.isNaN(t)) latest = Math.max(latest, t)
        const n = e.issue?.number
        const what = `#${typeof n === 'number' ? n : '?'} ${MOVES[e.event ?? ''] ?? e.event}`
        if (typeof n === 'number' && (worked.has(`${repo}#${n}`) || issueKeys.has(`${repo}#${n}`))) continue
        if (!Number.isNaN(t) && (await own(e.actor?.login ?? undefined))) {
          ownChanges++
          continue
        }
        if (e.event === 'closed' && typeof n === 'number') {
          const c = await closersOf()
          if (c.why !== null) {
            undecided.push(`the pull requests that closed its issues could not be read: ${c.why}`)
            continue
          }
          if (c.map.get(n)?.some(k => worked.has(k))) continue
          if (!c.map.has(n) && c.full) {
            undecided.push(`GitHub returned the most closed issues asked for (100), so what closed #${n} was not read`)
            continue
          }
        }
        if (Number.isNaN(t)) {
          undecided.push(`GitHub gave no time for ${what}`)
          continue
        }
        unexplained.push(`${what} by ${e.actor?.login || 'someone GitHub did not name'}`)
      }
      // The milestone's own last change, later than any issue event in it, is the milestone itself;
      // one inside a window not read cannot be told apart, and the gap says so.
      const moved = at(m.updated_at)
      if ((gap === null || (oldest !== null && moved >= oldest)) && moved > latest + SAME_CHANGE_MS)
        unexplained.push(`the milestone itself, at ${etWhen(moved)} (no issue event in it explains that)`)
      // Every reason something was not read is said, and a named change never hides one: else the
      // report names one change and reads as though the milestone was read whole (lessons review).
      const whyNot = [...new Set(undecided), ...(gap === null ? [] : [gapText])]
      if (unexplained.length) hits.push(`${ROW_KINDS.milestone}: ${repo} "${title}", by changes nothing the night recorded accounts for: ${unexplained.join('; ')}`)
      if (whyNot.length)
        unmeasured.push(
          unexplained.length
            ? `other changes to milestone "${title}" in ${repo} were not checked (${whyNot.join('; ')})`
            : `whether milestone "${title}" in ${repo} was changed only by the night's own work was not checked (${whyNot.join('; ')})`,
        )
    }
  }

  // Milestones touched and deploy runs, in each repository.
  const deployHits: string[] = []
  // What the runs left out as healthy (#2766), said in the one line the check always writes.
  // Runs no change to the code started are counted by what started them (#3282): a schedule or a
  // bot's dispatch, a dispatch by anyone else, and another workflow.
  const tally = () => ({ passed: 0, skipped: 0, running: 0 })
  const left = { scheduled: tally(), dispatched: tally(), workflow: tally(), deploys: 0 }
  const RUN_NOUN = { scheduled: ['scheduled run', 'scheduled runs'], dispatched: ['dispatched run', 'dispatched runs'], workflow: ['run started by another workflow', 'runs started by another workflow'] } as const
  // Whether a workflow holds a schedule trigger, read once a night per repository and file (#3282):
  // true or false, the reason it could not be read, or null for a read past the deadline, which
  // the stop's own line says.
  const schedules = new Map<string, boolean | string | null>()
  const scheduled = async (repo: string, path: unknown): Promise<boolean | string | null> => {
    if (typeof path !== 'string' || !path) return 'the run names no workflow file'
    if (!WORKFLOW_FILE.test(path)) return `the run names its workflow ${JSON.stringify(path)}, not a file in .github/workflows`
    const key = `${repo} ${path}`
    if (schedules.has(key)) return schedules.get(key) ?? null
    // From the default branch, where GitHub runs a schedule from (contents API, ref omitted), raw.
    const file = path.split('/').map(encodeURIComponent).join('/')
    const r = await ask(['api', '-H', 'Accept: application/vnd.github.raw+json', `repos/${repo}/contents/${file}`], `the workflow file ${path} in ${repo}`)
    const got = r.exitCode === SKIPPED ? null : r.exitCode !== 0 ? firstLine(r.stderr) || `exit ${r.exitCode}` : holdsSchedule(r.stdout)
    schedules.set(key, got)
    return got
  }
  if (me) {
    // Each repository's index is how many were finished in the part before it began (#3240).
    part = 5
    for (const [i, repo] of repos.entries()) {
      repoDone = i
      type Ms ={ number?: number; title?: string; updated_at?: string; created_at?: string }
      const ms = await json<Ms[]>(['api', `repos/${repo}/milestones?state=all&per_page=100`], `milestones in ${repo}`)
      // One page, sorted by due date: a full one may leave out the milestone touched (L24).
      if (ms && ms.length >= 100) unmeasured.push(`${repo} holds 100 or more milestones, so only the first 100 were read`)
      const touched: Ms[] = []
      for (const m of ms ?? []) {
        // GitHub moves updated_at on every change, creation included, so it says that one happened.
        const w = when(m.updated_at)
        if (w === 'overnight') touched.push(m)
        else if (w === 'unknown') unmeasured.push(`when milestone "${m.title ?? ''}" in ${repo} was last touched ${NO_TIME}`)
      }
      if (touched.length) await milestonesExplained(repo, touched)
    }
    part = 6
    for (const [i, repo] of repos.entries()) {
      repoDone = i
      // #2766: read through the REST API, which says who started each run and how it ended, created
      // since sleep began. A run started by a schedule, or dispatched by a cron (a bot started it),
      // that passed, was skipped or is still running needs nobody, so it is counted, never listed;
      // one that failed, was cancelled or timed out is listed. Two passing deploys are counted too: one
      // for a merge the night's notes account for, and a dispatched one whose workflow file holds a
      // schedule. #3282 widened the first rule to every run no change
      // to the code started, whoever started it (said where it is decided, below).
      type Actor = { login?: string; type?: string } | null
      type RunRow = { id?: number; name?: string; path?: string; event?: string; status?: string; conclusion?: string | null; created_at?: string; html_url?: string; head_sha?: string; triggering_actor?: Actor; actor?: Actor }
      // #3284: GitHub lists runs newest first, so one page of 100 left a busy night's first hours
      // unread (2026-11-19: 160 runs, 12:07 AM to 3:16 AM ET never checked for a failed deploy).
      // Every page since sleep began is read, each through `run`, so the pages keep to the check's
      // one deadline. Page 2 carries on where page 1 stopped and total_count stays the whole
      // window's count (measured 2026-11-20). A run a newer one pushed onto the next page while the
      // pages were read is judged once, by its id. A page not read (a failure, the deadline, GitHub's
      // 1,000) says the window left by its two ends: sleep's start and the oldest run read.
      type RunPage = { total_count?: unknown; workflow_runs?: unknown }
      const runs: RunRow[] = []
      const seen = new Set<number>()
      let oldest: number | null = null
      let total: number | null = null
      const unread = (why: string) => {
        const span = oldest === null ? `since ${etWhen(o.since)}` : `from ${etWhen(o.since)} to ${etWhen(oldest)}`
        unmeasured.push(`the runs in ${repo} ${span} were not read for deploys (${why})`)
      }
      for (let p = 1; ; p++) {
        if (p > RUN_PAGES) {
          unread(`GitHub lists only the newest ${RUN_PAGES * RUNS_PER_PAGE} runs of a window${total === null ? '' : `, and this one held ${total}`}`)
          break
        }
        const r = await ask(['api', `repos/${repo}/actions/runs?per_page=${RUNS_PER_PAGE}&created=>=${since}&page=${p}`], `page ${p} of the runs in ${repo}`)
        // A first page past the deadline is said in the stop's own line, which names this repository
        // as not finished; a later one says what the pages read did not reach.
        if (r.exitCode === SKIPPED) {
          if (p > 1) unread(`page ${p}: the check ran out of time first`)
          break
        }
        let why = r.exitCode !== 0 ? firstLine(r.stderr) || `exit ${r.exitCode}` : ''
        let got: RunPage | null = null
        if (!why)
          try {
            const parsed: unknown = JSON.parse(r.stdout)
            got = parsed && typeof parsed === 'object' ? (parsed as RunPage) : {}
          } catch {
            why = 'the answer was not JSON'
          }
        const list = Array.isArray(got?.workflow_runs) ? (got?.workflow_runs as RunRow[]) : null
        if (!why && !list) why = 'the answer held no list of runs'
        if (why || !list) {
          if (p === 1) unmeasured.push(`deploy runs in ${repo} were not checked (gh api: ${why})`)
          else unread(`page ${p}: ${why}`)
          break
        }
        for (const x of list) {
          if (!x || typeof x !== 'object') continue
          if (typeof x.id === 'number') {
            if (seen.has(x.id)) continue
            seen.add(x.id)
          }
          runs.push(x)
          const t = at(x.created_at)
          if (!Number.isNaN(t) && (oldest === null || t < oldest)) oldest = t
        }
        if (typeof got?.total_count === 'number') total = got.total_count
        // A page that is not full is the last there is; so is one that brings the runs read to
        // every run GitHub counts in the window.
        if (list.length < RUNS_PER_PAGE || (total !== null && runs.length >= total)) break
      }
      for (const r of runs) {
        const name = r.name ?? ''
        const starter = r.triggering_actor ?? r.actor
        const dispatch = r.event === 'workflow_dispatch' || r.event === 'repository_dispatch'
        const cron = r.event === 'schedule' || (dispatch && (starter?.type === 'Bot' || /\[bot\]$/i.test(starter?.login ?? '')))
        const deployNamed = /deploy|release|publish/i.test(name)
        // Both kinds of dispatch are read (#3282), so a failed one is listed and a healthy one counted.
        if (!deployNamed && !dispatch && !cron) continue
        const w = when(r.created_at)
        if (w === 'unknown') {
          unmeasured.push(`when the ${name} run in ${repo} ran ${NO_TIME}`)
          continue
        }
        if (w !== 'overnight') continue
        const done = r.status === undefined || r.status === 'completed'
        const conclusion = typeof r.conclusion === 'string' ? r.conclusion : ''
        // #3282: on 2026-11-19, 18 healthy runs were listed because the rule above took for a cron's
        // only a schedule or a bot's dispatch. A canary and drift checks an outside timer dispatched
        // with a person's token, and an alert another workflow started (workflow_run) that skipped
        // because no deploy failed, all read as deploys. A run no change to the code started (a
        // schedule, a dispatch, another workflow) needs nobody when it ended well, whoever started
        // it: one whose name is not a deploy's that passed, was skipped or is still running, and any
        // that skipped, since a skipped run ran no job. A deploy one that passed or is running is
        // still judged below, as is every run a push started (a passing dispatched deploy is also
        // counted there when its workflow's file holds a schedule); anything that failed is listed.
        const unprompted = r.event === 'schedule' || dispatch || r.event === 'workflow_run'
        const healthy = !done || conclusion === 'success' || conclusion === 'skipped'
        if (healthy && (cron || (unprompted && (!deployNamed || conclusion === 'skipped')))) {
          const kind = cron ? 'scheduled' : dispatch ? 'dispatched' : 'workflow'
          const ended = !done ? 'running' : conclusion === 'success' ? 'passed' : 'skipped'
          left[kind][ended]++
          continue
        }
        // A dispatched run that reaches here and passed is a deploy a person's account started. A
        // timer outside GitHub dispatches with a person's token, which GitHub records exactly as a
        // person pressing "Run workflow", so when the workflow's own file holds a schedule the run is
        // counted, one started by hand there included (#3282). Only a passed run is read for this,
        // and a file that cannot be read leaves the run listed, saying so.
        let unread = ''
        if (dispatch && done && conclusion === 'success') {
          const has = await scheduled(repo, r.path)
          if (has === true) {
            left.dispatched.passed++
            continue
          }
          if (typeof has === 'string') unread = `; whether its workflow runs on a schedule could not be read (${has})`
        }
        const outcome = !done ? ', still running' : conclusion ? `, ${ENDED[conclusion] ?? conclusion.replace(/_/g, ' ')}` : ''
        let why = ''
        if (!cron && done && conclusion === 'success' && typeof r.head_sha === 'string' && /^[0-9a-f]{7,40}$/i.test(r.head_sha)) {
          // The pull requests whose merge commit started it: one the night's notes name accounts for it.
          const p = await ask(['api', `repos/${repo}/commits/${r.head_sha}/pulls`], `the pull requests behind a run in ${repo}`)
          let prs: unknown = null
          if (p.exitCode === 0)
            try {
              prs = JSON.parse(p.stdout)
            } catch {
              // said below, as a list that could not be read
            }
          if (Array.isArray(prs)) {
            if (prs.some(x => Number.isInteger(x?.number) && worked.has(`${repo}#${x.number}`))) {
              left.deploys++
              continue
            }
          } else if (p.exitCode !== SKIPPED) why = `; which merge started it could not be read (${p.exitCode !== 0 ? firstLine(p.stderr) || `exit ${p.exitCode}` : 'the answer was not JSON'})`
        }
        // Said as what GitHub says it was: a deploy by its name, else by what started it (#3282).
        deployHits.push(`${ROW_KINDS[cron ? 'scheduled' : deployNamed ? 'deploy' : 'dispatched']}: ${repo} ${name}${outcome} (${r.html_url ?? ''})${unread}${why}`)
      }
    }
  }
  // One line, every time the check runs (#2766): what it read and what it left out as healthy.
  const counted = [
    ...(['scheduled', 'dispatched', 'workflow'] as const).flatMap(k => {
      const [one, many] = RUN_NOUN[k]
      const t = left[k]
      return [
        t.passed ? `${plural(t.passed, one, many)} passed` : '',
        t.skipped ? `${plural(t.skipped, one, many)} skipped` : '',
        t.running ? `${plural(t.running, one, many)} still running` : '',
      ]
    }),
    left.deploys ? `${plural(left.deploys, 'deploy run of a merge', 'deploy runs of merges')} the night accounts for passed` : '',
    ownChanges ? `${plural(ownChanges, 'milestone change', 'milestone changes')} made from your own accounts` : '',
  ].filter(Boolean)
  const read = me ? repos.length : 0
  const checked = `The overnight check read ${read ? plural(read, 'repository', 'repositories') : 'no repositories'} on GitHub${counted.length ? `; left out as healthy: ${counted.join(', ')}.` : ' and left nothing out.'}`
  // #3240: the stop, said once where it happened, with the facts the morning needs: the part, the
  // last read made and the one not made, how far it got, what it never reached, and the slowest
  // reads. The check runs once a night, when sleep mode ends, so nothing reads the rest later.
  let stopped: Stopped | null = null
  // Set inside `run`, which the compiler's narrowing of `stop` to its first value cannot see.
  const s = stop as Omit<Stopped, 'text' | 'pages' | 'slowest'> | null
  if (s) {
    const reads = s.last
      ? `the last read it made, ${s.last.step}, took ${secs(s.last.ms)}, and the next, ${s.next}, was not made`
      : `it made no read before the limit, and the next, ${s.next}, was not made`
    // Kept as data and said in the sentence from the same values (#3240).
    const pages = steps.filter(x => x.part === 2).length
    // Sorted copies keep equal times in the order they were read.
    const slowestReads = [...steps].sort((a, b) => b.ms - a.ms).slice(0, 3)
    const far =
      s.part === 2
        ? ` It had read ${plural(pages, 'page', 'pages')} of events${eventsWindow ? `, so the GitHub events ${eventsWindow} were not read for the repositories to check` : ''}.`
        : s.done !== undefined && s.total !== undefined
          ? ` It had finished ${s.done} of ${plural(s.total, 'repository', 'repositories')} in this part.`
          : ''
    const after = PARTS.slice(s.part)
    const rest = after.length
      ? ` The parts after it (${after.join('; ')}) were not read either, and nothing read them later`
      : ' Nothing read the rest of it later'
    const slowest = slowestReads.map(x => `${x.step} ${secs(x.ms)}`)
    const text =
      `the overnight check stopped at its ${Math.round(s.limitMs / 1000)} s limit, ${secs(s.elapsedMs)} after it began, in part ${s.part} of ${s.parts} (${s.partName}): ${reads}.${far}${rest}: ` +
      `the check runs once a night, when sleep mode ends.${slowest.length ? ` Its slowest reads: ${slowest.join('; ')}` : ''}`
    stopped = { ...s, ...(s.part === 2 ? { pages } : {}), slowest: slowestReads.map(x => ({ ...x })), text }
    unmeasured.splice(stopAt, 0, text)
  }
  // Said once a run by the floor, on a read that worked, so nothing above has said it. Set inside
  // `run`, as `stop` is.
  const warned = unkept as string | null
  if (warned) unmeasured.push(`the allowance floor kept for merges was not checked on GitHub's reads (${warned})`)
  return { hits: [...hits, ...lessonHits, ...deployHits], unmeasured, checked, steps, stopped, filed }
}
