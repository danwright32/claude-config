import type { EngineInterface, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { askAnyAccount, type GhRun } from './mod-kit/ghaccounts.ts'
import { errorText, missingOf } from './mod-kit/skew.ts'
import { cutCall, cutCheck, cutOwn } from './mod-kit/hold.ts'
import type { ModKitCommand, ModKitGh } from '../.claude-plugin/types/mod-kit/index.d.ts'
import {
  DIR_SHOWN,
  MARKS,
  READ_SCRIPT,
  ROTATE_BYTES,
  ROTATE_SCRIPT,
  SETTLE_MINUTES,
  areaFolder,
  bodyUnreadableRefusal,
  bodyUnresolvedRefusal,
  branchNeedle,
  checkFailedRefusal,
  inRepo,
  mayActOnPr,
  namesGhOrHelper,
  logUnreadableRefusal,
  malformedDim,
  missingFrom,
  missingRefusal,
  noBodyRefusal,
  onBranch,
  readOf,
  repoNeedle,
  rotationStamp,
  type LogRead,
} from './prline.ts'
import { KEEP_SCRIPT, KEPT_FOLDER, KEPT_LOOK_MS, KEPT_NONE, KEPT_READ_BYTES, KEPT_SWEEP_MINUTES, LOOK_SCRIPT, keptName, keptText, readKept, type GrowthReading } from './kept.ts'
import {
  DEADLINE_MS,
  FOLDER_JUDGE_MAX,
  GROWTH_DAYS,
  GROWTH_READ_MS,
  ISSUE_LIMIT,
  ISSUES_TTL_MS,
  LIST_READ_MS,
  LISTS_KEPT,
  RULE_VERSION,
  barFor,
  UNREAD_TTL_MS,
  editedPath,
  fileKind,
  goalIssues,
  issuesNaming,
  issuesRead,
  judge,
  parseLineCounts,
  parseNumstat,
  rank,
  rankingKey,
  readingUse,
  sizeCandidates,
  toCached,
  ASK_SOURCE,
  DECIDE_TOOL,
  DECISIONS,
  answerStands,
  couldHold,
  repoIssues,
  decideProblem,
  reasonProblem,
  readerProblem,
  onceProblem,
  unreadTypeLead,
  READER_TYPE,
  type AgentKind,
  foldable,
  heldCall,
  heldFiles,
  heldNames,
  holdCard,
  holdRefusal,
  heldUnder,
  shellKey,
  shellTargets,
  scriptProgram,
  scriptReach,
  argsMove,
  placedCost,
  SCRIPT_RUN_FROM,
  type ScriptPlaced,
  runsInTurn,
  questionKey,
  restructureQuestion,
  sleepNotes,
  sweepKeys,
  type CachedIssue,
  type Decision,
  type Held,
  type Question,
  type ShellRun,
  type ShellTarget,
} from './rules.ts'
import { currentText } from './mod-kit/inputs.ts'
import { withoutOwnFolder } from './mod-kit/scriptvars.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { askFault, drawnQuestion } from './mod-kit/shown.ts'
import { declinedNote, engineFacts, namedReaders, type Named } from './named.ts'
import { COMMAND_WHAT, decidable, nextUnjudged, notJudgedProblem, passOf, proceedRecorded, proceeded, unjudgedCard, unjudgedReaderProblem, unjudgedRefusal, type Unjudged } from './unjudged.ts'

const MOD = 'area-check'
const judgedRef = { plugin: 'area-check', key: 'judged' } as const
const errorsRef = { plugin: 'area-check', key: 'errors' } as const
const heldRef = { plugin: 'area-check', key: 'held' } as const
const unjudgedRef = { plugin: 'area-check', key: 'unjudged' } as const
const LOG = 'log.jsonl'
const ERRORS = 'errors.jsonl'
const LATE = `not read within ${DEADLINE_MS / 1000} seconds`
const APPEND_MS = 5_000

class Late extends Error {}
class Cut extends Error {}
type Deadline = { at: number }

const msg = (err: unknown) => errorText(err, MOD)
// The decide tool's refusal when it failed, naming why; HELD is the same refusal built once here, for
// when even naming the failure throws, so the catch never throws (#2039).
const undecided = (why: string) => ({ deny: `The area check could not take the decision (${why}); the edit stays held. Try again.` })
const HELD = undecided('unknown failure')
// The pull request check's catch (#2173): a command that could be a gh pr create, edit or merge is
// held naming why; any other is left to run, the hook absent, as it was before. PR_HELD is built once
// here for when even that throws.
const PR_HELD = checkFailedRefusal('unknown failure')
const prCaught = (e: unknown, error: unknown): { deny: string } | undefined => {
  const command = (e as Record<string, unknown>).command
  return typeof command === 'string' && !mayActOnPr(command) ? undefined : { deny: checkFailedRefusal(msg(error)) }
}
const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''

const homeOf = async ($: EngineInterface) => (await $.env.get('HOME')) ?? ''

// The log's folder, read on every use, so every write and read of one run agrees (#2906). `so` ends
// the error when it cannot be had. The engine needs the variable's name written out here, so it is
// the literal spelling of AREA_DIR_ENV.
const overrideOf = async ($: EngineInterface) => (await $.env.get('CLAUDE_AREA_CHECK_DIR')) ?? undefined
const folderOf = async ($: EngineInterface, so: string) => {
  const f = areaFolder(await homeOf($), await overrideOf($))
  if ('why' in f) throw new Error(`${f.why}, so ${so}`)
  return f
}
// How a sentence names the folder; never throws. A folder that cannot be had is named as it was set.
const shownOf = async ($: EngineInterface): Promise<string> => {
  try {
    const set = await overrideOf($)
    const f = areaFolder(await homeOf($), set)
    return 'why' in f ? (set || DIR_SHOWN) : f.shown
  } catch {
    return DIR_SHOWN
  }
}

// One record appended to a file in the log's folder. Appended, never read and written whole, so
// two sessions writing at once cannot lose each other's lines (assume it runs twice).
const append = async ($: EngineInterface, file: string, record: Record<string, unknown>) => {
  const { dir } = await folderOf($, 'the log has nowhere to go')
  const r = await $.process.run(['/bin/sh', '-c', 'mkdir -p "$1" && cat >> "$2"', MOD, dir, `${dir}/${file}`], {
    stdin: JSON.stringify(record) + '\n',
    timeoutMs: APPEND_MS,
  })
  if (r.exitCode !== 0) throw new Error(`the log could not be written: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
}

const left = async ($: EngineInterface, d: Deadline) => d.at - (await $.clock.now())

// A read raced against the deadline: past it, the read is LATE, whatever it would have said.
const within = async <T>($: EngineInterface, d: Deadline, work: Promise<T>): Promise<T> => {
  const ms = await left($, d)
  if (ms <= 0) throw new Late()
  let timer: { cancel: () => void } | undefined
  const late = new Promise<never>((_, reject) => {
    timer = $.clock.after(ms, () => reject(new Late()))
  })
  try {
    return await Promise.race([work, late])
  } finally {
    timer?.cancel()
  }
}

const runIn = async ($: EngineInterface, d: Deadline, argv: string[], init: { env?: Record<string, string>; stdin?: string } = {}): Promise<GhRun & { isStdoutTruncated: boolean }> => {
  const ms = await left($, d)
  if (ms <= 0) throw new Late()
  const r = await $.process.run(argv, { timeoutMs: ms, ...(init.env ? { env: init.env } : {}), ...(init.stdin !== undefined ? { stdin: init.stdin } : {}) })
  return { exitCode: r.exitCode, stdout: r.stdout, stderr: r.stderr, isStdoutTruncated: r.isStdoutTruncated }
}

const shared = async <T>(
  $: EngineInterface,
  d: Deadline,
  map: Map<string, Promise<T>>,
  key: string,
  start: (d: Deadline) => Promise<T>,
  failed: (r: T) => boolean,
): Promise<T> => {
  const begin = () => {
    const p = start(d)
    map.set(key, p)
    const drop = () => {
      if (map.get(key) === p) map.delete(key)
    }
    p.then(drop, drop)
    return p
  }
  const had = map.get(key)
  const settle = (p: Promise<T>) => within($, d, p).then(r => ({ r }), (err: unknown) => ({ err }))
  let o: { r: T } | { err: unknown } = await settle(had ?? begin())
  if (had && ('err' in o || failed(o.r)) && (await left($, d)) > 0) o = await settle(begin())
  if ('err' in o) throw o.err
  return o.r
}

// ---- Issues: one unfiltered list per repository (L1014), cached for an hour (decision 12) ----

type IssuesFacts = { at: number; state: 'read' | 'truncated'; count: number; issues: CachedIssue[] } | { at: number; state: 'unread'; why: string }
const issuesKey = (repo: string) => `issues:${repo}`
const fresh = (c: IssuesFacts | undefined, now: number): c is IssuesFacts =>
  !!c && typeof c.at === 'number' && now - c.at < (c.state === 'unread' ? UNREAD_TTL_MS : ISSUES_TTL_MS)
const inflight = new Map<string, Promise<IssuesFacts>>()

// The shared path reader (hooks/lib/match-open-issues.py --paths), the one the end of turn review's
// duplicate matcher reads paths with (L655, L370), beside the mods folder this mod is in.
const extractorOf = ($: EngineInterface) => `${$.plugin.root.replace(/\/+[^/]+\/+[^/]+\/*$/, '')}/hooks/lib/match-open-issues.py`

const notFound = (r: GhRun) => /Could not resolve to a Repository/i.test(r.stderr)
const failureOf = (failures: GhRun[]) => {
  const f = failures.find(x => !notFound(x)) ?? failures[0]
  return f ? firstLine(f.stderr) || `gh exited ${f.exitCode}` : 'gh answered nothing'
}

const readIssues = async ($: EngineInterface, repo: string, d: Deadline): Promise<IssuesFacts> => {
  const at = await $.clock.now()
  let facts: IssuesFacts
  try {
    // As each account gh is logged in to, through mod-kit's one helper (decision 12): Dan's work
    // repositories are visible only to his work account.
    const r = await askAnyAccount((argv, env, stdin) => runIn($, d, argv, { ...(env ? { env } : {}), ...(stdin !== undefined ? { stdin } : {}) }), [
      'issue', 'list', '--repo', repo, '--state', 'open', '--limit', String(ISSUE_LIMIT), '--json', 'number,title,body,labels',
    ])
    if (!('stdout' in r)) facts = { at, state: 'unread', why: failureOf(r.failures) }
    else {
      const read = issuesRead(r.stdout)
      if (read.state === 'unread') facts = { at, ...read }
      else {
        const rows = read.rows.map(({ number, title, body }) => ({ number, title, body }))
        const p = await runIn($, d, ['python3', extractorOf($), '--paths'], { stdin: JSON.stringify(rows) })
        let refs: Record<string, string[]> | null = null
        if (p.exitCode === 0) {
          try {
            const parsed = JSON.parse(p.stdout) as unknown
            if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) refs = parsed as Record<string, string[]>
          } catch {
            refs = null
          }
        }
        if (p.exitCode !== 0) facts = { at, state: 'unread', why: `the path reader failed: ${firstLine(p.stderr) || `exit ${p.exitCode}`}` }
        else if (!refs) facts = { at, state: 'unread', why: 'the path reader answered with something that is not a list of paths' }
        // An issue naming no path can never match, so only the count keeps it (the store holds 4 MiB).
        else facts = { at, state: read.state, count: read.rows.length, issues: toCached(read.rows, refs).filter(i => i.refs.length) }
      }
    }
  } catch (err) {
    facts = { at, state: 'unread', why: err instanceof Late ? LATE : `gh could not be run: ${msg(err)}` }
  }
  await $.store.set(issuesKey(repo), facts)
  return facts
}

const issuesFor = async ($: EngineInterface, repo: string, d: Deadline): Promise<IssuesFacts> => {
  const now = await $.clock.now()
  const cached = (await $.store.get(issuesKey(repo))) as IssuesFacts | undefined
  if (fresh(cached, now)) return cached
  try {
    // What a read finds replaces whatever the cache held, a late read another edit left included.
    return await shared($, d, inflight, repo, own => readIssues($, repo, own), r => r.state === 'unread')
  } catch (err) {
    if (!(err instanceof Late)) throw err
    const late: IssuesFacts = { at: now, state: 'unread', why: LATE }
    await $.store.set(issuesKey(repo), late)
    return late
  }
}

type Reading = GrowthReading & { keptAt?: string }
type Listed = { files: string[] } | { unlisted: string; isCut?: true }
type GrowthFacts = (Reading & { madeAt?: string; readFailed?: string }) | { unread: string; sha: string | null; isCut?: true }
type RankFacts = GrowthFacts & { listed: Listed }
type GrowthRead = { key: string; done: Promise<Reading | { unread: string }> }
const READINGS_KEPT = 8
const readings = new Map<string, Reading>()
const growthReads = new Map<string, GrowthRead>()
const growthFailures = new Map<string, { why: string; cutAt?: string }>()
const lists = new Map<string, Listed>()
const listReads = new Map<string, Promise<Listed>>()
const keptFaults = new Map<string, string>()
const heldBy = new Map<string, boolean>()
const growthWaits = new Map<string, Map<string, Deadline>>()

const growthWait = (call: string | undefined, repo: string, d: Deadline): Deadline => {
  const waits = call === undefined ? undefined : growthWaits.get(call)
  if (!waits) return d
  const wait = waits.get(repo) ?? d
  waits.set(repo, wait)
  return wait
}

const judgeCall = async ($: EngineInterface, tool: string, id: string, path: string | null, command: string | null, agent: string | null): Promise<{ deny: string } | typeof PASS> => {
  growthWaits.set(id, new Map())
  try {
    return path ? await gate($, tool, id, path, agent) : await gateShell($, id, command as string, agent)
  } finally {
    growthWaits.delete(id)
  }
}

const gitIn = async ($: EngineInterface, d: Deadline, root: string, args: string[], okCodes: number[] = [0]) => {
  const r = await runIn($, d, ['git', '-C', root, ...args])
  if (!okCodes.includes(r.exitCode)) throw new Error(`git ${args[0]} failed: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Cut(`git ${args[0]} printed more than the ${KEPT_READ_BYTES} bytes a read gives back`)
  return r.stdout
}

const listKey = (repo: string, head: string) => `${repo} ${head}`

const holdList = (key: string, list: Listed) => {
  lists.delete(key)
  lists.set(key, list)
  while (lists.size > LISTS_KEPT) lists.delete(lists.keys().next().value as string)
}

const listKnown = (repo: string, head: string): Listed | undefined => {
  const key = listKey(repo, head)
  const had = lists.get(key)
  if (had) {
    holdList(key, had)
    return had
  }
  const reading = readings.get(repo)
  return reading?.sha === head ? { files: reading.tracked } : undefined
}

const filesAt = async ($: EngineInterface, d: Deadline, root: string, head: string) =>
  (await gitIn($, d, root, ['ls-tree', '-r', '--name-only', head])).split('\n').filter(Boolean)

const listAt = ($: EngineInterface, root: string, repo: string, head: string): Promise<Listed> => {
  const known = listKnown(repo, head)
  if (known) return Promise.resolve(known)
  const key = listKey(repo, head)
  const running = listReads.get(key)
  if (running) return running
  const run = (async (): Promise<Listed> => {
    try {
      const own: Deadline = { at: (await $.clock.now()) + LIST_READ_MS }
      const list: Listed = { files: await filesAt($, own, root, head) }
      holdList(key, list)
      return list
    } catch (err) {
      if (!(err instanceof Cut)) return { unlisted: err instanceof Late ? `not read within ${LIST_READ_MS / 1000} seconds` : msg(err) }
      const cut: Listed = { unlisted: msg(err), isCut: true }
      holdList(key, cut)
      return cut
    }
  })()
  listReads.set(key, run)
  const drop = () => {
    if (listReads.get(key) === run) listReads.delete(key)
  }
  run.then(drop, drop)
  return run
}

const listWithin = async ($: EngineInterface, d: Deadline, root: string, repo: string, head: string): Promise<Listed> => {
  try {
    return await within($, d, listAt($, root, repo, head))
  } catch (err) {
    if (!(err instanceof Late)) throw err
    return { unlisted: LATE }
  }
}

const holdReading = (reading: Reading) => {
  readings.delete(reading.repo)
  readings.set(reading.repo, reading)
  while (readings.size > READINGS_KEPT) readings.delete(readings.keys().next().value as string)
}

const branchHolds = async ($: EngineInterface, d: Deadline, root: string, head: string, sha: string): Promise<boolean> => {
  const pair = `${head} ${sha}`
  const known = heldBy.get(pair)
  if (known !== undefined) return known
  const { exitCode } = await runIn($, d, ['git', '-C', root, 'merge-base', '--is-ancestor', sha, head])
  if (exitCode === 0 || exitCode === 1) heldBy.set(pair, exitCode === 0)
  return exitCode === 0
}

const lookKept = async ($: EngineInterface, root: string, rev: string, repo: string, head: string): Promise<Reading | undefined> => {
  keptFaults.delete(repo)
  try {
    const d: Deadline = { at: (await $.clock.now()) + KEPT_LOOK_MS }
    const { dir } = await folderOf($, 'no growth reading is kept')
    const r = await runIn($, d, ['/bin/sh', '-c', LOOK_SCRIPT, MOD, `${dir}/${KEPT_FOLDER}/${keptName(repo)}`])
    if (r.exitCode === KEPT_NONE) return undefined
    if (r.exitCode !== 0) throw new Error(firstLine(r.stderr) || `its read exited ${r.exitCode}`)
    if (r.isStdoutTruncated) throw new Error(`it is too large to read, over the ${KEPT_READ_BYTES} bytes a read gives back`)
    const k = readKept(r.stdout, repo)
    if ('why' in k) throw new Error(k.why)
    const use = readingUse(k.reading, { repo, rev, sha: head, now: await $.clock.now() })
    if (use === 'none') throw new Error('it is over a day old, or of another default branch')
    const own = readings.get(repo)
    if (use !== 'same' && own?.rev === rev && own.at >= k.reading.at) return undefined
    if (k.reading.sha !== head && !(await branchHolds($, d, root, head, k.reading.sha))) throw new Error('it was read at a commit this branch is not known to hold')
    const reading: Reading = { ...k.reading, keptAt: new Date(k.reading.at).toISOString() }
    holdReading(reading)
    if (use !== 'same') return undefined
    growthFailures.delete(repo)
    return reading
  } catch (err) {
    keptFaults.set(repo, err instanceof Late ? `not read within ${KEPT_LOOK_MS / 1000} seconds` : msg(err))
    return undefined
  }
}

const keepReading = async ($: EngineInterface, root: string, reading: Reading) => {
  const d: Deadline = { at: (await $.clock.now()) + APPEND_MS }
  const { dir } = await folderOf($, 'the growth reading has nowhere to be kept')
  if ((await gitIn($, d, root, ['rev-parse', '--is-shallow-repository'])).trim() !== 'false') return
  const text = keptText(reading)
  const bytes = new TextEncoder().encode(text).length
  if (bytes > KEPT_READ_BYTES) throw new Error(`the growth reading could not be kept: it is ${bytes} bytes, over the ${KEPT_READ_BYTES} that can be read back`)
  const r = await runIn($, d, ['/bin/sh', '-c', KEEP_SCRIPT, MOD, `${dir}/${KEPT_FOLDER}`, keptName(reading.repo), String(bytes), String(KEPT_SWEEP_MINUTES)], { stdin: text })
  if (r.exitCode !== 0) throw new Error(`the growth reading could not be kept: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
}

const readGrowth = async ($: EngineInterface, root: string, rev: string, repo: string, head: string, key: string): Promise<Reading | { unread: string }> => {
  try {
    const own: Deadline = { at: (await $.clock.now()) + GROWTH_READ_MS }
    const listing = listAt($, root, repo, head).then(async list => {
      if ('files' in list) return list.files
      if (list.isCut) throw new Cut(list.unlisted)
      try {
        const files = await filesAt($, own, root, head)
        holdList(listKey(repo, head), { files })
        return files
      } catch (err) {
        if (err instanceof Cut) holdList(listKey(repo, head), { unlisted: msg(err), isCut: true })
        throw err
      }
    })
    const [log, tracked] = await Promise.all([gitIn($, own, root, ['log', head, `--since=${GROWTH_DAYS}.days`, '--numstat', '-M', '--format=%x1e%s']), listing])
    const growth = parseNumstat(log)
    const bar = barFor(repo)
    const cands = sizeCandidates(growth, bar)
    const sizes = cands.length ? parseLineCounts(await gitIn($, own, root, ['grep', '-c', '', head, '--', ...cands], [0, 1]), head) : {}
    const reading: Reading = { key, repo, rev, rule: RULE_VERSION, at: await $.clock.now(), sha: head, ranked: rank(growth, sizes, bar), tracked }
    holdReading(reading)
    growthFailures.delete(repo)
    $.clock.after(0, () => void keepReading($, root, reading).catch(err => failed($, root, err, 'unkept')))
    return reading
  } catch (err) {
    const unread = err instanceof Late ? `not read within ${GROWTH_READ_MS / 1000} seconds` : msg(err)
    growthFailures.set(repo, { why: unread, ...(err instanceof Cut ? { cutAt: key } : {}) })
    return { unread }
  }
}

const beginGrowthRead = ($: EngineInterface, root: string, rev: string, repo: string, head: string, key: string): GrowthRead => {
  const run: GrowthRead = { key, done: Promise.resolve().then(async () => (await lookKept($, root, rev, repo, head)) ?? readGrowth($, root, rev, repo, head, key)) }
  growthReads.set(repo, run)
  const drop = () => {
    if (growthReads.get(repo) === run) growthReads.delete(repo)
  }
  run.done.then(drop, drop)
  return run
}

const ranking = async ($: EngineInterface, d: Deadline, root: string, defaultBranch: string | null, repo: string, call?: string): Promise<RankFacts> => {
  const headUnread = (unread: string): RankFacts => ({ unread, sha: null, listed: { unlisted: unread } })
  if (!defaultBranch) return headUnread('origin names no default branch')
  const rev = `origin/${defaultBranch}`
  let head: string
  try {
    head = (await gitIn($, d, root, ['rev-parse', '--verify', `${rev}^{commit}`])).trim()
  } catch (err) {
    return headUnread(err instanceof Late ? LATE : msg(err))
  }
  const [growth, listed] = await Promise.all([growthAt($, d, root, rev, repo, head, call), listKnown(repo, head) ?? listWithin($, growthWait(call, repo, d), root, repo, head)])
  const own = ownList(growth)
  if (own) return { ...growth, listed: { files: own } }
  return { ...growth, listed: 'files' in listed ? listed : (listKnown(repo, head) ?? listed) }
}

const ownList = (g: GrowthFacts): string[] | undefined => ('tracked' in g && (!g.madeAt || g.madeAt === g.sha) ? g.tracked : undefined)

const growthAt = async ($: EngineInterface, d: Deadline, root: string, rev: string, repo: string, head: string, call?: string): Promise<GrowthFacts> => {
  try {
    const now = await $.clock.now()
    const key = rankingKey(repo, head, now)
    const kept = readings.get(repo)
    const use = readingUse(kept, { repo, rev, sha: head, now })
    if (kept && use === 'same') return kept
    const cutKnown = (): GrowthFacts | undefined => {
      const known = growthFailures.get(repo)
      return known?.cutAt === key ? { unread: known.why, sha: head, isCut: true } : undefined
    }
    const cut = cutKnown()
    if (cut) return cut
    const askWhetherHeld = (r: Reading) => {
      if (r.sha !== head) void branchHolds($, d, root, head, r.sha).catch(() => false)
    }
    if (kept && use === 'stand-in') askWhetherHeld(kept)
    let failure: string | undefined
    try {
      for (let joined = growthReads.has(repo), tries = 0; tries < 2; tries += 1) {
        const run = growthReads.get(repo) ?? beginGrowthRead($, root, rev, repo, head, key)
        const r = await within($, growthWait(call, repo, d), run.done)
        if ('ranked' in r && r.key === key) return r
        if ('ranked' in r) askWhetherHeld(r)
        failure = 'unread' in r ? r.unread : failure
        const ended = cutKnown()
        if (ended) return ended
        if (!joined) break
        joined = false
      }
    } catch (err) {
      if (!(err instanceof Late)) throw err
      const last = readings.get(repo)
      const before = failure ?? growthFailures.get(repo)?.why
      const mayStandIn = last && readingUse(last, { repo, rev, sha: head, now: await $.clock.now() }) === 'stand-in'
      if (mayStandIn && (last.sha === head || heldBy.get(`${head} ${last.sha}`))) return { ...last, sha: head, madeAt: last.sha, ...(before ? { readFailed: before } : {}) }
      const fault = keptFaults.get(repo)
      const why = [
        before ? `the read before it failed (${before})` : '',
        mayStandIn ? `the reading before it is of commit ${last.sha}, which this branch is not known to hold` : '',
        fault ? `the reading kept on this Mac could not be used (${fault})` : '',
      ].filter(Boolean)
      return { unread: [LATE, ...why].join(', and '), sha: head }
    }
    return { unread: failure ?? 'the read that finished was for another head of the default branch', sha: head }
  } catch (err) {
    return { unread: err instanceof Late ? LATE : msg(err), sha: head }
  }
}

// ---- The session's own issues: its branch's and its /goal's (decision 5) ----

type GoalFacts = { state: string; issues: number[] }
const goalOf = async ($: EngineInterface, d: Deadline): Promise<GoalFacts> => {
  try {
    return await within($, d, (async () => {
      const list = await $.sessions.list()
      const me = [...list.open, ...list.closed].find(r => r.sessionId === list.selfId)
      if (!me?.transcriptPath) return { state: "unread: this session's transcript was not found", issues: [] }
      const g = await $.modkit.goal({ transcript: me.transcriptPath })
      if (g.state === 'set') return { state: 'set', issues: goalIssues(g.condition) }
      if (g.state === 'none') return { state: 'none', issues: [] }
      return { state: `unread: ${g.why}`, issues: [] }
    })())
  } catch (err) {
    return { state: `unread: ${err instanceof Late ? LATE : msg(err)}`, issues: [] }
  }
}

const keyOf = (main: string, rel: string, agent: string | null) => [main, rel, agent ?? ''].join('\n')

const coveredOnce = new Map<string, ReadonlySet<string>>()

const isClaimed = async ($: EngineInterface, key: string, call?: string) =>
  (call !== undefined && coveredOnce.get(call)?.has(key) === true) || ((await $.state.get(judgedRef)).value ?? []).includes(key)

const claim = async ($: EngineInterface, key: string): Promise<boolean> => {
  for (let i = 0; i < 5; i++) {
    const s = await $.state.get(judgedRef)
    const list = s.value ?? []
    if (list.includes(key)) return false
    if ((await $.state.set(judgedRef, [...list, key], { ifVersion: s.version })).isSet) return true
  }
  return false
}

// ---- The held edits, each under its call id, in this session's $.state (#1509) ----

const HELD_MAX = 50

const heldOf = async ($: EngineInterface, id: string): Promise<Held | undefined> => ((await $.state.get(heldRef)).value ?? []).find(h => h.id === id)

const updateHeld = async ($: EngineInterface, change: (list: Held[]) => Held[]) => {
  for (let i = 0; i < 5; i++) {
    const s = await $.state.get(heldRef)
    if ((await $.state.set(heldRef, change(s.value ?? []), { ifVersion: s.version })).isSet) return
  }
  throw new Error('the list of held edits could not be written: another write kept changing it')
}

const relTo = (path: string, root: string) => (path.startsWith(root + '/') ? path.slice(root.length + 1) : path)

// The error file's record of one failure, which never throws; a debug line where it cannot be kept.
// It answers the sentence naming where the error went, for the line that says so.
const keepError = async ($: EngineInterface, path: string, error: string): Promise<string> => {
  const where = `${await shownOf($)}/${ERRORS}`
  try {
    await append($, ERRORS, { v: 1, kind: 'error', at: new Date(await $.clock.now()).toISOString(), session: await $.session.id(), path, error })
    return `the error is kept in ${where}`
  } catch (again) {
    const why = msg(again)
    $.ui.log(`${MOD}: an error could not be kept in ${where} (${why}); it was: ${error}`, { to: 'debug' })
    return `the error could not be kept in ${where} either (${why})`
  }
}

// Its own failure: counted, kept in the error file, said once a session. Every step is caught on its
// own, so a failure here can never reach the call (L561, L95). `kept` says what it means for the
// call: `held` holds an edit, `shell` a command whose writes could not be read and `run` a command
// whose judging failed after that; `between` is work off any call's path.
const failed = async ($: EngineInterface, path: string, err: unknown, kept: 'held' | 'unlogged' | 'shell' | 'run' | 'command' | 'rotation' | 'handed' | 'between' | 'unkept' = 'held') => {
  const error = msg(err)
  let n = 1
  try {
    n = ((await $.state.get(errorsRef)).value ?? 0) + 1
    await $.state.set(errorsRef, n)
  } catch {
    // The count is a convenience; the error file below is the record.
  }
  const where = await keepError($, path, error)
  if (n !== 1) return
  try {
    const rel = relTo(path, await $.session.cwd())
    $.ui.log(
      kept === 'rotation'
        ? `The area check could not rotate its log (${error}); nothing was lost, and ${where}.`
        : kept === 'unkept'
        ? `The area check could not keep its growth reading for later sessions (${error}); this session still uses it, and ${where}.`
        : kept === 'shell'
        ? `The area check could not read what a shell command writes (${error}), so it held the command; ${where}.`
        : kept === 'run'
        ? `The area check could not judge a shell command (${error}), so it held the command; ${where}.`
        : kept === 'between'
        ? `The area check could not finish work it does between edits (${error}); no edit was held or let through by it, and ${where}.`
        : kept === 'handed'
        ? `The area check could not finish judging the scripts a word built as the command runs is handed to (${error}), so it judged that word as one it cannot name, which holds the command wherever a file could be held; ${where}.`
        : kept === 'command'
        ? `The area check could not check the pull request command (${error}), so it went ahead unchecked; ${where}.`
        : kept === 'held'
          ? `The area check could not judge ${rel} (${error}), so it held the edit; ${where}.`
          : `The area check could not write its log for ${rel} (${error}); what it decided stands, and ${where}.`,
    )
  } catch {
    // Nothing more can be said.
  }
}

type Who = AgentKind | null
const agentTypeOf = async ($: EngineInterface, agent: string | null): Promise<Who> => {
  if (agent === null) return null
  try {
    const listed = (await $.agent.list()) as readonly { id?: unknown; type?: unknown }[]
    const type = listed.find(a => a.id === agent)?.type
    return typeof type === 'string' && type ? { agentType: type } : { agentType: null, agentTypeUnread: 'Claude Code lists no type for this agent' }
  } catch (err) {
    return { agentType: null, agentTypeUnread: msg(err) }
  }
}

type Narrow = { unread?: string } | null
const narrowOf = (who: Who): Narrow => (who === null ? null : who.agentType === null ? { unread: who.agentTypeUnread } : who.agentType === READER_TYPE ? {} : null)

// A log record whose write failing is an error of its own: whatever the record was about stands.
const logged = async ($: EngineInterface, path: string, record: Record<string, unknown>) => {
  try {
    await append($, LOG, record)
  } catch (err) {
    await failed($, path, err, 'unlogged')
  }
}

// Off the call's path: whatever this does is caught.
const later = ($: EngineInterface, path: string, work: () => Promise<unknown>) =>
  $.clock.after(0, () => void work().catch(err => failed($, path, err, 'between')))

// ---- Judging one edit ----

const PASS = { pass: true } as const
type Verdict = typeof PASS | { held: Held }
// The two answers of Dan's that release the file; Fold in leaves it for the session to fold.
const RELEASING: readonly string[] = ['Restructure first', 'Proceed anyway']

// Where a checkout stands, for judging a command's folder or a write that cannot be named. A read
// git failed is the check's own failure, thrown so the call is held (#4469); a detached head is a
// state of the checkout, answered as it is.
const branchOf = async ($: EngineInterface, path: string) => {
  const b = await $.modkit.branch({ path })
  if (b && 'unreadable' in b && !b.isDetached) throw new Error(b.unreadable)
  return b
}

const judgeEdit = async ($: EngineInterface, tool: string, id: string, path: string, agent: string | null, declined?: string): Promise<Verdict> => {
  const started = await $.clock.now()
  const d: Deadline = { at: started + DEADLINE_MS }
  const session = await $.session.id()
  const at = new Date(started).toISOString()
  const b = await $.modkit.branch({ path })
  if (!b) return PASS
  if ('unreadable' in b) {
    const rel = relTo(path, b.root)
    // A file the check never judges passes by rule whatever git could read. For one it would judge,
    // a read git failed is the check's own failure, thrown so the call is held (#4469), and a
    // detached head is a state of the checkout, logged and passed.
    if (!fileKind(rel)) return PASS
    if (!b.isDetached) throw new Error(b.unreadable)
    if (await claim($, keyOf(b.main ?? b.root, rel, agent))) await logged($, path, { v: 1, kind: 'unjudged', at, session, agent, path: rel, why: b.unreadable })
    return PASS
  }
  const rel = relTo(path, b.root)
  const kind = fileKind(rel)
  if (!kind) return PASS
  const key = keyOf(b.main, rel, agent)
  if (await isClaimed($, key, id)) return PASS
  const remote = await runIn($, d, ['git', '-C', b.root, 'remote', 'get-url', 'origin'])
    .then(r => (r.exitCode === 0 ? r.stdout.trim() || null : null))
    .catch(() => null)
  const repo = (await $.modkit.repo({ root: b.main, remote })).github
  // Every checkout with a GitHub remote (decision 9); any other is said, never judged as quiet.
  if (!repo) {
    if (await claim($, key)) await logged($, path, { v: 1, kind: 'unjudged', at, session, agent, path: rel, why: remote ? 'its origin is not on GitHub' : 'it has no origin remote' })
    return PASS
  }
  const [issues, ranked, goal, mergeBase] = await Promise.all([
    issuesFor($, repo, d),
    ranking($, d, b.root, b.defaultBranch, repo, id),
    goalOf($, d),
    b.defaultBranch
      ? gitIn($, d, b.root, ['merge-base', 'HEAD', `origin/${b.defaultBranch}`]).then(s => s.trim() || null).catch(() => null)
      : Promise.resolve(null),
  ])
  const listed = ranked.listed
  const bar = barFor(repo)
  const naming = (files: readonly string[]) => (issues.state === 'unread' ? [] : issuesNaming(rel, issues.issues, files, bar.folderMax))
  const byList = naming('files' in listed ? listed.files : [])
  const listAlone = !!ownList(ranked) || !('files' in listed) || ('isCut' in ranked && ranked.isCut === true)
  const matches = listAlone ? byList : [...byList, ...naming([]).filter(m => !byList.some(x => x.n === m.n))]
  const own = [...new Set([...b.issues, ...goal.issues])]
  const crosses = 'ranked' in ranked && ranked.ranked.top.includes(rel)
  const j = judge({ matches, own, crosses, bar })
  const growth: Held['growth'] = 'ranked' in ranked
    ? { ...(ranked.ranked.facts[rel] ?? { net: 0, size: null, fixes: 0, rank: null }), crosses }
    : { unread: ranked.unread }
  const record = async (extra: Record<string, unknown>) =>
    logged($, path, {
      v: 2,
      kind: 'judged',
      at,
      session,
      agent,
      repo,
      path: rel,
      fileKind: kind,
      branch: b.branch,
      mergeBase,
      head: ranked.sha,
      ...('madeAt' in ranked && ranked.madeAt ? { growthHead: ranked.madeAt } : {}),
      ...('keptAt' in ranked && ranked.keptAt ? { growthKept: ranked.keptAt } : {}),
      ...('readFailed' in ranked && ranked.readFailed ? { growthReadFailed: ranked.readFailed } : {}),
      ...extra,
      why: j.why,
      shown: j.shown,
      excluded: j.excluded,
      own,
      goal: goal.state,
      matches,
      issues: issues.state === 'unread'
        ? { state: 'unread', why: issues.why, ageMs: started - issues.at }
        : { state: issues.state, count: issues.count, ageMs: started - issues.at },
      files: 'files' in listed ? { state: 'listed', count: listed.files.length } : { state: 'unlisted', why: listed.unlisted },
      growth,
      rule: RULE_VERSION,
      bar: bar.set,
      ms: (await $.clock.now()) - started,
    })

  if (j.decision === 'quiet') {
    const read = issues.state !== 'unread' && 'ranked' in ranked && !ranked.madeAt && 'files' in listed
    if (read && !(await claim($, key))) return PASS
    await record({ decision: 'quiet' })
    return PASS
  }
  // Dan's answer about this file, for these issues, within its week (L330): applied, never asked again.
  const q = await answeredQuestion($, repo, rel)
  if (answerStands(q, j.shown, started) && RELEASING.includes(q.answer)) {
    await claim($, key)
    await record({ decision: 'held', applied: q.answer })
    return PASS
  }
  const h: Held = {
    id,
    tool,
    repo,
    main: b.main,
    rel,
    agent,
    at: started,
    why: j.why,
    shown: matches.filter(m => j.shown.includes(m.n)),
    issues: issues.state === 'unread' ? { state: 'unread', why: issues.why } : { state: issues.state },
    growth,
    ...('madeAt' in ranked && ranked.madeAt && ranked.madeAt !== ranked.sha ? { growthHead: ranked.madeAt } : {}),
    branch: b.branch,
    mergeBase,
    ...(declined ? { declined } : {}),
  }
  await updateHeld($, list => [...list.filter(x => x.id !== id), h].slice(-HELD_MAX))
  await record({ decision: 'held' })
  return { held: h }
}

// The grey card under the call's id; a card that cannot be drawn leaves the refusal Claude reads.
const card = async ($: EngineInterface, toolUseId: string, c: { reason: string; safeWay?: string; note?: string }, guard = GUARD) => {
  try {
    await $.modkit.blocked({ toolUseId, guard, ...c })
  } catch (err) {
    $.ui.log(`${MOD}: the card for ${toolUseId} could not be drawn (${msg(err)})`, { to: 'debug' })
  }
}

// ---- A call the check could not judge (#4469, hooks/unjudged.ts) ----

// The keys this module has seen fail, so a judging that succeeds drops what the failure left with
// no read of the state on every other call. Gone with the hooks worker, and the window then ends it.
const troubled = new Set<string>()

const UNJUDGED_BUSY = 'the list of calls not judged could not be written: another write kept changing it'

// `reader` marks a command whose writes could not be read, said as that.
type Sent = { id: string; tool: string; agent: string | null; key: string; path: string; command?: string; reader?: true }

const unjudgedKey = (path: string, agent: string | null) => `${path}\n${agent ?? ''}`

// A command's key: its hash, or its own words where the hash cannot be made.
const commandKey = async (command: string, agent: string | null) => {
  try {
    return unjudgedKey(await shellKey(command), agent)
  } catch {
    return unjudgedKey(`shell:${command.length}:${command.slice(0, 200)}`, agent)
  }
}

// The same list, kept by this module alone for as long as the store cannot keep it, so a call held
// while the store is down still reaches its decision. An entry here is newer than the store's for
// its key, and moves into the store with the next failure the store can count.
let aside: Unjudged[] = []

// The clock, or this machine's where the session's cannot be asked: the window still closes.
const nowOr = async ($: EngineInterface) => {
  try {
    return await $.clock.now()
  } catch {
    return Date.now()
  }
}

// One more failure counted in the store, what this module kept aside for the call carried into it.
const countedInStore = async ($: EngineInterface, f: Unjudged, now: number): Promise<ReturnType<typeof nextUnjudged>> => {
  for (let i = 0; i < 5; i++) {
    const s = await $.state.get(unjudgedRef)
    const kept = aside.find(u => u.key === f.key)
    const tried = nextUnjudged(kept ? [kept, ...(s.value ?? []).filter(u => u.key !== f.key)] : s.value ?? [], f, now)
    if ((await $.state.set(unjudgedRef, tried.list, { ifVersion: s.version })).isSet) {
      aside = aside.filter(u => u.key !== f.key)
      return tried
    }
  }
  throw new Error(UNJUDGED_BUSY)
}

// The check failed while judging a call: kept in the error file and said (unless `recorded` says
// it was), then held with the way on, or let through once where whoever was held decided so after
// it failed twice, on record. Where the store cannot keep the count this module keeps it, so the
// second failure still offers the decision.
const couldNotJudge = async ($: EngineInterface, c: Sent, err: unknown, recorded = false): Promise<{ deny: string } | typeof PASS> => {
  const why = msg(err)
  if (!recorded) await failed($, c.path, err, c.tool !== 'Bash' ? 'held' : c.reader ? 'shell' : 'run')
  let what = c.tool === 'Bash' ? COMMAND_WHAT : `${c.tool} to ${c.path}`
  try {
    if (c.tool !== 'Bash') what = `${c.tool} to ${relTo(c.path, await $.session.cwd())}`
  } catch {
    // The whole path names it then.
  }
  const sentAs = c.command === undefined ? undefined : await commandKey(c.command, c.agent)
  const first: Unjudged = { key: c.key, agent: c.agent, what, why, id: c.id, at: 0, times: 1, ...(sentAs !== undefined ? { command: sentAs } : {}) }
  const now = await nowOr($)
  troubled.add(c.key)
  let next: ReturnType<typeof nextUnjudged>
  try {
    next = await countedInStore($, first, now)
  } catch {
    next = nextUnjudged(aside, first, now)
    aside = next.list
  }
  if ('entry' in next) {
    await card($, c.id, unjudgedCard(next.entry))
    return { deny: unjudgedRefusal(next.entry) }
  }
  troubled.delete(c.key)
  // The session's id where it can be asked: the pass is on record either way.
  const session = await $.session.id().catch(() => null)
  // A command is on record by its hash, never its words, which can carry a secret.
  const hashed = c.command === undefined ? undefined : await shellKey(c.command).catch(() => `shell:unhashed:${c.command?.length ?? 0}`)
  await logged($, c.path, {
    v: 1,
    kind: 'unjudged',
    at: new Date(now).toISOString(),
    session,
    agent: c.agent,
    ...(next.passed.proceed?.who ?? {}),
    path: c.path,
    ...(hashed !== undefined ? { commandKey: hashed } : {}),
    why,
    decision: 'proceed',
    reason: next.passed.proceed?.reason,
    times: next.passed.times,
  })
  return PASS
}

// A call judged after all: whatever its earlier failures left is dropped, a decision among it, so
// a decision taken while the check was failing never lets a later call through.
const judgedNow = async ($: EngineInterface, key: string) => {
  if (!troubled.has(key)) return
  troubled.delete(key)
  aside = aside.filter(u => u.key !== key)
  try {
    for (let i = 0; i < 5; i++) {
      const s = await $.state.get(unjudgedRef)
      const list = s.value ?? []
      if (!list.some(u => u.key === key)) return
      if ((await $.state.set(unjudgedRef, list.filter(u => u.key !== key), { ifVersion: s.version })).isSet) return
    }
  } catch {
    // What is left ends with its window.
  }
}

const decideUnjudged = async ($: EngineInterface, u: Unjudged, input: Record<string, unknown>, who: Who, narrow: Narrow): Promise<{ deny: string } | { result: string }> => {
  const barred = narrow ? unjudgedReaderProblem(u, narrow.unread) : undefined
  if (barred !== undefined) return { deny: barred }
  if (input.decision !== 'proceed') return { deny: notJudgedProblem(u) }
  const problem = reasonProblem(input.reason)
  if (problem !== undefined) return { deny: problem }
  const reason = String(input.reason).trim()
  const now = await nowOr($)
  if (aside.some(a => a.id === u.id)) {
    aside = proceeded(aside, u.id, reason, now, who ?? undefined, narrow !== null)
    return { result: proceedRecorded(u) }
  }
  try {
    for (let i = 0; i < 5; i++) {
      const s = await $.state.get(unjudgedRef)
      if ((await $.state.set(unjudgedRef, proceeded(s.value ?? [], u.id, reason, now, who ?? undefined, narrow !== null), { ifVersion: s.version })).isSet) return { result: proceedRecorded(u) }
    }
  } catch {
    // Kept aside below, as a write that kept losing is.
  }
  aside = [...aside.filter(a => a.key !== u.key), { ...u, at: now, proceed: passOf(u, reason, who ?? undefined, narrow !== null) }]
  return { result: proceedRecorded(u) }
}

// One edit's verdict as the call meets it: refused with the facts and how to decide, or let through.
// Its own failure holds the edit, said as the check's failure and never as the edit's (#4469).
const gate = async ($: EngineInterface, tool: string, id: string, path: string, agent: string | null, declined?: string): Promise<{ deny: string } | typeof PASS> => {
  const v = await tryGate($, tool, id, path, agent, declined)
  if ('threw' in v) return couldNotJudge($, { id, tool, agent, key: unjudgedKey(path, agent), path }, v.threw)
  await judgedNow($, unjudgedKey(path, agent))
  return v
}

// The judging itself, its failure handed back for the caller to hold the call on. What an earlier
// failure left is dropped by the caller, once everything it judges under that key has answered.
const tryGate = async ($: EngineInterface, tool: string, id: string, path: string, agent: string | null, declined?: string): Promise<{ deny: string } | typeof PASS | { threw: unknown }> => {
  try {
    if (!(await $.fs.exists(path))) return PASS
    const v = await judgeEdit($, tool, id, path, agent, declined)
    if ('pass' in v) return PASS
    await card($, id, holdCard(v.held))
    return { deny: holdRefusal(v.held) }
  } catch (err) {
    return { threw: err }
  }
}

const judgeUnread = async ($: EngineInterface, id: string, t: Extract<ShellTarget, { unread: string }>, command: string, agent: string | null, declined?: string): Promise<Verdict> => {
  const started = await $.clock.now()
  const d: Deadline = { at: started + DEADLINE_MS }
  const key = `${await shellKey(command)}\n${agent ?? ''}`
  if (await isClaimed($, key, id)) return PASS
  const where = t.folder ?? (await $.session.cwd())
  const b = await branchOf($, where)
  if (!b || 'unreadable' in b) return PASS
  const remote = await runIn($, d, ['git', '-C', b.root, 'remote', 'get-url', 'origin'])
    .then(r => (r.exitCode === 0 ? r.stdout.trim() || null : null))
    .catch(() => null)
  const repo = (await $.modkit.repo({ root: b.main, remote })).github
  if (!repo) return PASS
  const [issues, ranked, goal] = await Promise.all([issuesFor($, repo, d), ranking($, d, b.root, b.defaultBranch, repo, id), goalOf($, d)])
  const own = [...new Set([...b.issues, ...goal.issues])]
  // An issue list that could not be read leaves growth alone to decide, as it does for an edit.
  const holds = couldHold({ issues: issues.state === 'unread' ? [] : issues.issues, own, top: 'ranked' in ranked ? ranked.ranked.top : [], bar: barFor(repo) })
  const record = async (decision: 'held' | 'passed') =>
    logged($, where, { v: 1, kind: 'unread', at: new Date(started).toISOString(), session: await $.session.id(), agent, repo, word: t.word, why: t.unread, decision })
  if (!holds) {
    await record('passed')
    return PASS
  }
  const h: Held = {
    id,
    tool: 'Bash',
    repo,
    main: b.main,
    rel: t.word,
    agent,
    at: started,
    why: [],
    // The open structural issues it may be folded into (#2706), the session's own among them.
    shown: issues.state === 'unread' ? [] : repoIssues(issues.issues),
    issues: issues.state === 'unread' ? { state: 'unread', why: issues.why } : { state: issues.state },
    growth: { unread: 'no file is named, so no growth is read' },
    unread: { why: t.unread, key },
    ...(declined ? { declined } : {}),
  }
  await updateHeld($, list => [...list.filter(x => x.id !== id), h].slice(-HELD_MAX))
  await record('held')
  return { held: h }
}

// A write reaching a whole folder (#2142 lessons review) reaches every file under it: the files there
// the area check could hold, from the same tracked list and issues an edit is judged by, or why they
// cannot be listed. A folder in no checkout, or in one not on GitHub, holds nothing to judge. `max`
// bounds how many of them are judged one by one, for a write marked `tree` (#2373) and a folder found
// on the disk (#2321) alike: past it the files are not listed for judging, and the command is held
// whole (FOLDER_JUDGE_MAX).
const underTree = async ($: EngineInterface, path: string, max: number, call?: string): Promise<{ paths: string[] } | { unread: string }> => {
  const d: Deadline = { at: (await $.clock.now()) + DEADLINE_MS }
  const b = await branchOf($, path)
  if (!b || 'unreadable' in b) return { paths: [] }
  const remote = await runIn($, d, ['git', '-C', b.root, 'remote', 'get-url', 'origin'])
    .then(r => (r.exitCode === 0 ? r.stdout.trim() || null : null))
    .catch(() => null)
  const repo = (await $.modkit.repo({ root: b.main, remote })).github
  if (!repo) return { paths: [] }
  const [issues, ranked] = await Promise.all([issuesFor($, repo, d), ranking($, d, b.root, b.defaultBranch, repo, call)])
  if (!('tracked' in ranked)) return { unread: `the files under it cannot be listed (${ranked.unread})` }
  if (ranked.madeAt && ranked.madeAt !== ranked.sha) return { unread: 'the files under it cannot be listed (growth was last read at another head of the default branch, and the read for this one has not finished)' }
  const rel = path === b.root ? '' : relTo(path, b.root)
  const held = heldUnder(rel, { tracked: ranked.tracked, top: ranked.ranked.top, issues: issues.state === 'unread' ? [] : issues.issues })
  if (held.length > max) return { unread: `${held.length} files under it could be held, more than the ${max} the area check judges one by one (among them ${held.slice(0, 3).join(', ')})` }
  // With its open issues unread (#2636), which of the files under it the area check would hold cannot
  // be checked: judged one by one they were held on growth alone, one hold per file, each naming a
  // file the command may never touch, and a proceed claimed only that file. Said once instead, and
  // decided for the command as a whole.
  if (held.length && issues.state === 'unread') return { unread: `its open issues could not be read (${issues.why}), so which of the files under it the area check would hold cannot be checked (among them ${held.slice(0, 3).join(', ')})` }
  return { paths: held.map(r => `${b.root}/${r}`) }
}

// A path without its `.` segments or a trailing slash (`src/.` is src), so it is matched as git lists it.
const plain = (path: string) => path.replace(/\/\.(?=\/|$)/g, '').replace(/(.)\/+$/, '$1')

// Whether a path a command names is a folder (#2321): mod-kit names a folder handed to a script, or a
// copy's folder destination, by its path as it would a file, so only the disk can say. Nothing there
// is no folder; a path that exists but whose look is refused cannot be told apart, said with why. The
// existence check is half of that look, so it is inside the same catch (#2407 lessons review). A
// folder comes back as `dir`, where the path really lands (stat's realPath, its own spelling where
// none is given): a link to a folder holds the files git lists under the folder it leads to, never
// under the link's own spelling.
const folderAt = async ($: EngineInterface, path: string): Promise<false | { dir: string } | { unread: string }> => {
  try {
    if (!(await $.fs.exists(path))) return false
    const s = await $.fs.stat(path, { resolve: true })
    return s.kind === 'dir' ? { dir: plain(s.realPath ?? path) } : false
  } catch (err) {
    return { unread: msg(err) }
  }
}

type Unread = Extract<ShellTarget, { unread: string }>

type Reach = { reaches: string } | { placed: ScriptPlaced[] }

// Where the writes of a script handed a folder land (#2407, #2565): its file read as mod-kit reads
// every file a command names (currentText, which never opens a device or a fifo), fed to its
// interpreter as the program it runs (scriptProgram), and read by mod-kit's one reader of what a
// command writes (programReach). It is read as run from a folder that is nowhere (SCRIPT_RUN_FROM),
// never the session's: where the script is run from is not known here, so a name it writes relative
// to that is seen as one and never placed. `placed` only when every step answered and every write
// was placed; anything that cannot be read, or any write that cannot be placed, is why it may reach
// every file in the folder, which is then judged as before (fail closed).
const scriptWritesIn = async ($: EngineInterface, run: ShellRun, folder: string): Promise<Reach> => {
  if (!run.path) return { reaches: `${run.what} is named by no path that can be read` }
  const cur = await currentText(diskOf($), run.path)
  if (!('text' in cur)) return { reaches: 'unreadable' in cur ? `the script cannot be read: ${cur.unreadable}` : 'the script is not there' }
  return programReach($, run, cur.text, { home: await homeOf($), folder })
}

// The disk as mod-kit's currentText reads a file a command names: never a device or a fifo.
const diskOf = ($: EngineInterface): Parameters<typeof currentText>[0] => ({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) })

// How many files deep a script's sourced files are read (one sourcing another, and so on); one sourced
// deeper than that is not read, so the script is held.
const SOURCED_DEEP = 3

// One text read for a script: its own, or that of a file it sources, with mod-kit's reading of it.
type ScriptPart = { run: ShellRun; text: string; read: { command: string; cwd: string; home: string }; commands: Awaited<ReturnType<EngineInterface['modkit']['pipeline']>> }

// Why a name built on what the script is handed may mean another value where it is built (argsMove),
// asked of every text read for the script, or null. A text holding the idiom a script finds its own
// folder by is asked again with each whole idiom taken out (#3022, mod-kit's withoutOwnFolder): the
// idiom's cd runs in a shell of its own and moves nothing, while every other cd is still read.
const movesIn = async ($: EngineInterface, parts: readonly ScriptPart[]): Promise<string | null> => {
  for (const p of parts) {
    const moves = argsMove(p.commands, p.text)
    if (!moves) continue
    const bare = withoutOwnFolder(p.text)
    const prog = bare === p.text ? undefined : scriptProgram(p.run, bare)
    if (!prog || 'unread' in prog) return moves
    const still = argsMove(await $.modkit.pipeline({ ...p.read, command: prog.command }), bare)
    if (still) return still
  }
  return null
}

// Where a script's text writes: the text fed to its interpreter and read by mod-kit's one reader,
// which reads a trap's text as the commands it runs (#2619, #3021), and then the text of each file
// it sources beside itself, read the same way as part of it (#3022, runsInTurn), since a sourced file
// runs in the script's own shell. Every text is read before any write is placed, so a variable is a
// temporary folder only where no text read sets it any other way (scriptReach). A name built on what
// the script is handed is placed only where nothing in any of them gives what it is handed another
// meaning (movesIn). Anything that cannot be read is why the script may reach the whole folder.
const programReach = async ($: EngineInterface, run: ShellRun, text: string, at: { home: string; folder: string }): Promise<Reach> => {
  const parts: ScriptPart[] = []
  const seen = new Set<string>(run.path ? [run.path] : [])
  const gather = async (r: ShellRun, t: string, depth: number): Promise<string | null> => {
    const prog = scriptProgram(r, t)
    if ('unread' in prog) return prog.unread
    const read = { command: prog.command, cwd: SCRIPT_RUN_FROM, home: at.home }
    const commands = await $.modkit.pipeline(read)
    const turn = runsInTurn(commands, prog.delimiter, t, r.path)
    if ('unread' in turn) return turn.unread
    parts.push({ run: r, text: t, read, commands })
    for (const lib of turn.sourced) {
      if (seen.has(lib)) continue
      seen.add(lib)
      if (depth >= SOURCED_DEEP) return `it sources ${lib}, through more files than are read`
      const cur = await currentText(diskOf($), lib)
      if (!('text' in cur)) return `it sources ${lib}, which ${'unreadable' in cur ? `cannot be read: ${cur.unreadable}` : 'is not there'}`
      // A sourced file's #! line is a comment, so it is fed to the interpreter the script's own text was.
      const why = await gather({ what: `a ${prog.name} script file`, path: lib }, cur.text, depth + 1)
      if (why) return `it sources ${lib}: ${why}`
    }
    return null
  }
  const why = await gather(run, text, 0)
  if (why) return { reaches: why }
  const all = parts.map(p => p.text).join('\n')
  const placed: ScriptPlaced[] = []
  let moves: string | null | undefined
  for (const p of parts) {
    const own = scriptReach(await $.modkit.writes(p.read), at.folder, at.home, all)
    if ('reaches' in own) return own
    const handed = own.placed.find(x => x.handed)
    if (handed) {
      if (moves === undefined) moves = await movesIn($, parts)
      if (moves) return { reaches: `it writes ${handed.word}, and ${moves}` }
    }
    placed.push(...own.placed)
  }
  return { placed }
}

// Where the writes of every script a path was handed to land, one list per script, when each write of
// every one is placed (#2426 lessons review, #2565), or null. The path is a folder (gatePath), or a
// word built as the command runs, read as handed no real folder (gateHanded, #3082), and `folder` is
// the folder they are handed, which a write relative to it lands in. The first script with a write that may reach the whole
// folder, or whose reading throws, makes it null for all. Placed writes costing more judgings than
// the folder itself would (placedCost, FOLDER_JUDGE_MAX) is null too, so the walk stays inside the
// hook's budget and the path is judged as before: a folder for the files under it, a built word as
// one that cannot be named.
const allPlaced = async ($: EngineInterface, runs: readonly ShellRun[], folder: string): Promise<ScriptPlaced[][] | null> => {
  const out: ScriptPlaced[][] = []
  for (const r of runs) {
    try {
      const v = await scriptWritesIn($, r, folder)
      if ('reaches' in v) return null
      out.push(v.placed)
    } catch {
      return null
    }
  }
  return placedCost(out.flat()) > FOLDER_JUDGE_MAX ? null : out
}

// A path a command writes, judged as its first edit would be; then, for a write marked `tree` or a
// path the disk says is a folder (#2321), each file under it the area check could hold, which refuses
// the command naming that file. A folder whose files cannot be listed, too many of them to judge one
// by one, or a path that may be a folder but cannot be read, comes back as a write that cannot be
// named, held as one (fail closed: one decision lets it through, where letting it pass would let a
// write into a held file go unasked). A judging that throws holds the command, as gate's own does.
const gatePath = async ($: EngineInterface, id: string, t: Extract<ShellTarget, { path: string }>, agent: string | null, declined?: string, command?: string): Promise<{ deny: string } | typeof PASS | Unread> => {
  const v = await tryGate($, 'Bash', id, t.path, agent, declined)
  if ('deny' in v) return v
  const r = await gateUnder($, id, t, agent, declined, command)
  const sent: Sent = { id, tool: 'Bash', agent, key: unjudgedKey(t.path, agent), path: t.path, ...(command !== undefined ? { command } : {}) }
  // What the path reaches could not be read: the command is held for that (#4469), counted under
  // the path's key, which nothing has dropped since the path alone answering is not the whole of it.
  if ('threw' in r) {
    if ('threw' in v) await failed($, t.path, v.threw, 'run')
    return couldNotJudge($, sent, r.threw)
  }
  if (!('threw' in v)) {
    await judgedNow($, sent.key)
    return r
  }
  // The path's own judging threw. Where nothing else holds the command, it is held for that (#4469);
  // where the path is held anyway, as a folder or as one that cannot be named, the failure is kept
  // beside that hold, which is decided as it always was.
  if ('pass' in r) return couldNotJudge($, sent, v.threw)
  await failed($, t.path, v.threw, 'run')
  return r
}

// What a path a command writes reaches beyond itself: the files under it where it is a folder. A
// look or a listing that throws is handed back for gatePath to hold the command on.
const gateUnder = async ($: EngineInterface, id: string, t: Extract<ShellTarget, { path: string }>, agent: string | null, declined?: string, command?: string): Promise<{ deny: string } | typeof PASS | Unread | { threw: unknown }> => {
  let at = plain(t.path)
  if (!t.tree) {
    let kind: Awaited<ReturnType<typeof folderAt>>
    try {
      kind = await folderAt($, at)
    } catch (err) {
      return { threw: err }
    }
    if (kind === false) return PASS
    if ('unread' in kind) return { word: t.word, unread: `${t.word} may be a folder whose files it writes, and what it is cannot be read (${kind.unread})`, folder: at }
    at = kind.dir
    // A folder handed only to scripts each of whose writes is placed is judged only where those writes
    // land (#2407, #2565): every one of them is read, and any one with a write that cannot be placed, or
    // that cannot be read, judges the folder as before (#2426 lessons review). Each placed write is
    // judged where it lands, as that write typed in the command would be, so a held file among them
    // refuses the command, naming it. Each reading is logged with how many writes were placed and
    // whether they passed, so a reading that lets everything through, or one that never places
    // anything, shows in the log rather than as quiet (L551).
    const placed = t.runs?.length ? await allPlaced($, t.runs, at) : null
    if (t.runs && placed) return judgePlaced($, id, t.word, t.runs, placed, agent, at, declined, command)
  }
  let under: Awaited<ReturnType<typeof underTree>>
  try {
    under = await underTree($, at, FOLDER_JUDGE_MAX, id)
  } catch (err) {
    return { threw: err }
  }
  if ('unread' in under) return { word: t.word, unread: `${t.word} reaches every file under it, and ${under.unread}`, folder: t.path }
  return gateFolder($, id, t.word, under.paths, agent, declined, command)
}

// The placed writes of the scripts a word was handed to (#2407, #2565, #3082), each judged where it
// lands, as that write typed in the command would be, so a held file among them refuses the command,
// naming it. Each reading is logged with how many writes were placed and whether they passed, so a
// reading that lets everything through, or one that never places anything, shows in the log rather
// than as quiet (L551). `at` is where a failure to log is said to be.
const judgePlaced = async ($: EngineInterface, id: string, word: string, runs: readonly ShellRun[], placed: readonly ScriptPlaced[][], agent: string | null, at: string, declined?: string, command?: string): Promise<{ deny: string } | typeof PASS | Unread> => {
  let verdict: Awaited<ReturnType<typeof gatePath>> = PASS
  const judged = new Set<string>()
  for (const p of placed.flat()) {
    if (judged.has(p.path)) continue
    judged.add(p.path)
    verdict = await gatePath($, id, { word: p.word, path: p.path, ...(p.tree ? { tree: true as const } : {}) }, agent, declined, command)
    if (!('pass' in verdict)) break
  }
  const decision = 'pass' in verdict ? 'passed' : 'held'
  for (const [i, r] of runs.entries()) await logged($, at, { v: 1, kind: 'script-reads', at: new Date(await $.clock.now()).toISOString(), session: await $.session.id(), agent, word, script: r.path, decision, placed: placed[i]?.length ?? 0 })
  return verdict
}

// A word built as the command runs (`"$(git log -1 --format=%h)"`), handed only to scripts (#3082):
// no write of theirs where each script's text is read and every write it makes is placed with none
// built on what it is handed, and those writes are then judged in its stead. Read as handed no real
// folder (SCRIPT_RUN_FROM), and any name built on what a script is handed keeps the word held,
// whichever of its words the name was built on. Null, for the word to be judged as one that cannot
// be named, wherever a script cannot be read, a write cannot be placed, or the reading throws (fail
// closed).
const gateHanded = async ($: EngineInterface, id: string, t: Unread & { runs: readonly ShellRun[] }, agent: string | null, declined?: string, command?: string): Promise<{ deny: string } | typeof PASS | Unread | null> => {
  try {
    const placed = await allPlaced($, t.runs, SCRIPT_RUN_FROM)
    if (!placed || placed.flat().some(p => p.handed)) return null
    return await judgePlaced($, id, t.word, t.runs, placed, agent, await $.session.cwd(), declined, command)
  } catch (err) {
    await failed($, t.word, err, 'handed')
    return null
  }
}

// The files under a folder a command reaches, each judged as its first edit would be, and held once
// for the folder (#2920): every held file named in one refusal under the call's id, and one decision
// taken for them all, where each was held in turn, one decision and resend per file. A file whose
// judging throws is said and the rest are still judged.
const gateFolder = async ($: EngineInterface, id: string, word: string, paths: readonly string[], agent: string | null, declined?: string, command?: string): Promise<{ deny: string } | typeof PASS> => {
  const held: Held[] = []
  let unjudged: { path: string; err: unknown } | undefined
  for (const p of paths) {
    try {
      if (!(await $.fs.exists(p))) continue
      const v = await judgeEdit($, 'Bash', id, p, agent)
      // Judged after all: a decision taken while this file could not be is dropped with its count.
      await judgedNow($, unjudgedKey(p, agent))
      if ('held' in v) held.push(v.held)
    } catch (err) {
      await failed($, p, err, 'run')
      unjudged ??= { path: p, err }
    }
  }
  const [lead, ...more] = held
  // With nothing held, a file that could not be judged holds the command for itself (#4469); with
  // a file held, it is judged again when the command is sent again after that decision.
  if (!lead && unjudged) return couldNotJudge($, { id, tool: 'Bash', agent, key: unjudgedKey(unjudged.path, agent), path: unjudged.path, ...(command !== undefined ? { command } : {}) }, unjudged.err, true)
  if (!lead) return PASS
  const h: Held = { ...(more.length ? { ...lead, more, under: word } : lead), ...(declined ? { declined } : {}) }
  // Each judging kept its own entry under this id, each replacing the last; the one hold replaces them.
  await updateHeld($, list => [...list.filter(x => x.id !== id), h].slice(-HELD_MAX))
  await card($, id, holdCard(h))
  return { deny: holdRefusal(h) }
}

const onceOf = (command: string) => `once\n${command}\n`
const onceKeyOf = (command: string, file: string) => `${onceOf(command)}${file}`

const spend = async ($: EngineInterface, keys: readonly string[]): Promise<boolean> => {
  for (let i = 0; i < 5; i++) {
    const s = await $.state.get(judgedRef)
    const list = s.value ?? []
    if (!keys.every(k => list.includes(k))) return false
    if ((await $.state.set(judgedRef, list.filter(k => !keys.includes(k)), { ifVersion: s.version })).isSet) return true
  }
  return false
}

const judgeShellOnce = async ($: EngineInterface, id: string, command: string, agent: string, key: string): Promise<{ deny: string } | typeof PASS> => {
  let passes: string[] = []
  try {
    passes = ((await $.state.get(judgedRef)).value ?? []).filter(k => k.startsWith(onceOf(key)))
  } catch (err) {
    await failed($, 'a shell command', err, 'between')
  }
  if (!passes.length) return judgeShell($, id, command, agent)
  coveredOnce.set(id, new Set(passes.map(k => k.slice(onceOf(key).length))))
  let v: { deny: string } | typeof PASS
  try {
    v = await judgeShell($, id, command, agent)
  } finally {
    coveredOnce.delete(id)
  }
  if ('deny' in v) return v
  let spent = false
  try {
    spent = await spend($, passes)
  } catch (err) {
    await failed($, 'a shell command', err, 'between')
  }
  return spent ? v : judgeShell($, id, command, agent)
}

const gateShell = async ($: EngineInterface, id: string, command: string, agent: string | null): Promise<{ deny: string } | typeof PASS> => {
  if (agent === null) return judgeShell($, id, command, agent)
  const key = await commandKey(command, agent)
  const v = await judgeShellOnce($, id, command, agent, key)
  if (!('deny' in v)) return v
  try {
    await updateHeld($, list => list.map(x => (x.id === id && x.tool === 'Bash' ? { ...x, command: key } : x)))
  } catch (err) {
    await failed($, 'a shell command', err, 'between')
  }
  return v
}

// A command's verdict: the first file it writes that is held refuses it. The reader failing holds
// the command, said, and so does a target whose judging fails (#4469).
const judgeShell = async ($: EngineInterface, id: string, command: string, agent: string | null): Promise<{ deny: string } | typeof PASS> => {
  let cwd = ''
  let targets: ShellTarget[]
  let named: readonly Named[] = []
  try {
    cwd = await $.session.cwd()
    const home = await homeOf($)
    // A script known by name to only read the folder it is handed is taken out first (#3022, named.ts),
    // each such run logged with what was decided, so one let through shows in the log (L551).
    const read = await namedReaders(command, await $.modkit.writes({ command, cwd, home }), engineFacts($))
    for (const n of read.named) await logged($, n.script, { v: 1, kind: 'named-reader', at: new Date(await $.clock.now()).toISOString(), session: await $.session.id(), agent, script: n.script, word: n.word, ...('passed' in n ? { decision: 'passed' } : { decision: 'judged', why: n.why }) })
    named = read.named
    targets = shellTargets(read.writes, home)
  } catch (err) {
    return couldNotJudge($, { id, tool: 'Bash', agent, key: await commandKey(command, agent), path: cwd, command, reader: true }, err)
  }
  for (const target of targets) {
    let t: Unread
    // A hold on what a named script that was not let through reaches says why it was not (#3162).
    const declined = declinedNote(named, (target.runs ?? []).map(r => r.path))
    const r = 'path' in target ? await gatePath($, id, target, agent, declined, command) : target.runs ? await gateHanded($, id, { ...target, runs: target.runs }, agent, declined, command) : null
    if (r === null) t = target as Unread
    else if ('deny' in r) return r
    else if ('pass' in r) continue
    else t = r
    try {
      const v = await judgeUnread($, id, t, command, agent, declined)
      if ('pass' in v) continue
      await card($, id, holdCard(v.held))
      return { deny: holdRefusal(v.held) }
    } catch (err) {
      return couldNotJudge($, { id, tool: 'Bash', agent, key: await commandKey(command, agent), path: t.folder ?? cwd, command }, err)
    }
  }
  if (troubled.size) await judgedNow($, await commandKey(command, agent))
  return PASS
}

// ---- Deciding (decision 7) ----

const GUARD = 'Area check'
const HEADER = 'Area check'

const DECIDE_DESCRIPTION =
  'Decide a first edit or command the area check held, under the held call\'s id: "proceed" with a "reason" saying why the change does not add to the structural problem, "fold" with the "issue" (one of those shown) whose fix is folded into this work, or "restructure" to have Dan decide whether to restructure the file first. Then send the held call again, unchanged.'
const DECIDE_SCHEMA = {
  type: 'object',
  properties: {
    call: { type: 'string', description: 'The held call\'s id, as the hold gave it.' },
    decision: { type: 'string', enum: [...DECISIONS] },
    reason: { type: 'string', description: 'For proceed: why this change does not add to the structural problem, as a sentence.' },
    issue: { type: 'number', description: 'For fold: the issue number whose structural fix is folded in.' },
  },
  required: ['call', 'decision'],
}

// Worded for whoever reads it (#2136): the session or agent whose call was held sends it again
// itself; the main session, recording Dan's answer for a subagent's call, passes it to that agent.
const again = (h: Held, by: string | null) => {
  const held = h.tool === 'Bash' ? 'Bash command' : `${h.tool} to ${h.rel}`
  if (h.agent === null) return `Send the ${held} again, unchanged.`
  if (by === h.agent) return `Send the ${held} again yourself, unchanged.`
  return `The held ${held} was a subagent's: tell that agent, or a new one, to send it again, unchanged.`
}

const release = async ($: EngineInterface, h: Held, decided: { decision: Decision; reason?: string; issue?: number; by?: 'dan' }, who: Who, once = false) => {
  const files = heldFiles(h)
  for (const f of files) {
    const key = f.unread ? f.unread.key : keyOf(f.main, f.rel, f.agent)
    await claim($, once ? onceKeyOf(h.command ?? '', key) : key)
  }
  await updateHeld($, list => list.filter(x => x.id !== h.id))
  for (const f of files) {
    await logged($, `${f.main}/${f.rel}`, {
      v: 3,
      kind: 'decided',
      at: new Date(await $.clock.now()).toISOString(),
      session: await $.session.id(),
      agent: f.agent,
      ...(who ?? {}),
      repo: f.repo,
      branch: f.branch ?? null,
      mergeBase: f.mergeBase ?? null,
      path: f.rel,
      call: h.id,
      ...decided,
      ...(once ? { once: true } : {}),
    })
  }
}

// A restructure question still waiting on Dan for this held call is settled by any decision.
const settleQuestion = async ($: EngineInterface, h: Held) => {
  for (const f of heldFiles(h)) {
    const k = await questionKey(f.repo, f.rel)
    const q = (await $.store.get(k)) as Question | undefined
    if (q?.state === 'pending' && q.call === h.id) await $.store.delete(k)
  }
}

// The question about a file, under its own key.
const answeredQuestion = async ($: EngineInterface, repo: string, rel: string): Promise<Question | undefined> =>
  (await $.store.get(await questionKey(repo, rel))) as Question | undefined

// Scope modes, called in place as the engine needs (skew.ts). Not loaded is home: awake, and away
// from nothing; any other failure is the decision's own failure, said to Claude.
type ScopeModes = {
  isAsleep: () => Promise<boolean>
  sleepNote: (note: { kind: string } & Record<string, unknown>) => Promise<{ isNoted: boolean }>
  hold: (input: { label: string; prompt: string }) => Promise<{ isHeld: false; isAway?: true } | { isHeld: true; card: { guard: string; reason: string; safeWay: string }; deny: string }>
}
const scopeAbsent = (err: unknown) => missingOf(err)?.noun === 'scopeModes'
const isAsleep = async ($: EngineInterface) => {
  try {
    return (await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.isAsleep()) === true
  } catch (err) {
    if (scopeAbsent(err)) return false
    throw err
  }
}
const sleepNote = async ($: EngineInterface, note: { kind: string } & Record<string, unknown>) =>
  (await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.sleepNote(note)).isNoted === true
const holdAway = async ($: EngineInterface, label: string, prompt: string) => {
  try {
    const r = await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.hold({ label, prompt })
    return r?.isHeld === true ? r : null
  } catch (err) {
    if (scopeAbsent(err)) return null
    throw err
  }
}

const asking = (h: Held) => `call AskUserQuestion with one question and metadata {"source": "${ASK_SOURCE}:${h.id}"}; the area check words the question and its answers`

const restructure = async ($: EngineInterface, h: Held, decideId: string) => {
  // A folder held once (#2920) waits under its first file's key, and his answer is kept for each.
  const k = await questionKey(h.repo, h.rel)
  const names = heldNames(h)
  const pending: Question = { state: 'pending', at: await $.clock.now(), issues: h.shown.map(m => m.n), session: await $.session.id(), call: h.id, agent: h.agent }
  // A subagent never asks Dan (decision 8): the main session is told at its next prompt.
  if (h.agent !== null) {
    await $.store.set(k, pending)
    return { result: `The question is handed to the main session, which asks Dan whether to restructure ${names} first. Stop and report to the main session that ${names} ${h.more?.length ? 'wait' : 'waits'} on his answer, and do not edit ${h.more?.length ? 'them' : 'it'} meanwhile.` }
  }
  if (await isAsleep($)) {
    let noted = true
    for (const note of sleepNotes(h)) {
      // A note the writer refuses is said and counted as not noted, so Dan is still asked below.
      try {
        noted = (await sleepNote($, note)) && noted
      } catch (err) {
        noted = false
        await $.ui.log(`The area check could not note the question whether to restructure ${names} first for the morning (${msg(err)}), so it is asked the way it is when no note can be written.`)
      }
    }
    if (noted) {
      await $.store.set(k, pending)
      return { result: `Dan is asleep, so the question whether to restructure ${names} first is noted for his morning report, and ${h.more?.length ? 'the files stay' : 'the file stays'} held. Go on with work that does not edit ${h.more?.length ? 'them' : 'it'}.` }
    }
  }
  const away = await holdAway($, `whether to restructure ${names} before this work`, `Ask Dan whether to restructure ${names} first: call ${DECIDE_TOOL} with {"call": "${h.id}", "decision": "restructure"} again.`)
  if (away) {
    await $.store.set(k, pending)
    await card($, decideId, away.card, away.card.guard)
    return { deny: away.deny }
  }
  await $.store.set(k, pending)
  return { result: `Ask Dan now: ${asking(h)}. ${names} ${h.more?.length ? 'stay' : 'stays'} held until he answers.` }
}

// The questions this session's subagents (or the session itself) left waiting on Dan, each still held.
const waitingLines = async ($: EngineInterface): Promise<string[]> => {
  const session = await $.session.id()
  const lines: string[] = []
  for (const k of await $.store.keys()) {
    if (!k.startsWith('question:')) continue
    const q = (await $.store.get(k)) as Question | undefined
    if (q?.state !== 'pending' || q.session !== session) continue
    const h = await heldOf($, q.call)
    if (!h) continue
    const whose = h.agent === null ? 'this session\'s' : `subagent ${h.agent}'s`
    // A folder held once (#2920) waits on every file it stands for.
    const call = h.more?.length ? `Bash command, which writes ${heldNames(h)}` : heldCall(h)
    lines.push(`The area check holds ${whose} ${call}, in ${h.repo}, until Dan decides whether to restructure ${h.more?.length ? 'them' : 'it'} first: ${asking(h)}.`)
  }
  return lines
}

// The session's own repository, read before its first edit needs it (decision 12).
const warm = async ($: EngineInterface) => {
  const here = await $.session.repo()
  if (!here) return
  const b = await $.modkit.branch({ path: here.root })
  if (!b || 'unreadable' in b) return
  const repo = (await $.modkit.repo({ root: here.root, remote: here.remote })).github
  if (!repo) return
  const d: Deadline = { at: (await $.clock.now()) + DEADLINE_MS }
  await Promise.all([issuesFor($, repo, d), ranking($, d, b.root, b.defaultBranch, repo)])
}

type PrCall = { g: ModKitGh; c: ModKitCommand; folder: string | null; viaHelper: boolean }
type PrVerdict = { deny: string } | { dim: string } | null

const PR_ACTS: readonly string[] = ['create', 'edit', 'merge']
const BODY_TEXT: readonly string[] = ['--body', '-b']
const BODY_FILE: readonly string[] = ['--body-file', '-F']
const HEAD: readonly string[] = ['--head', '-H']

const flagOf = (g: ModKitGh, names: readonly string[]) => [...g.flags].reverse().find(f => names.includes(f.name))

const prCallsIn = async ($: EngineInterface, command: string, cwd: string, home: string): Promise<PrCall[]> => {
  const commands = await $.modkit.pipeline({ command, cwd, home })
  const moves = commands.some(c => ['cd', 'pushd', 'popd'].includes(c.words[0] ?? ''))
  const calls: PrCall[] = []
  for (const c of commands) {
    const helper = await $.modkit.mergeHelper(c)
    const g = helper ?? (await $.modkit.gh({ words: c.words }))
    if (!g || g.unreadable || g.sub !== 'pr' || !PR_ACTS.includes(g.act)) continue
    if (g.act === 'merge' && g.flags.some(f => f.name === '--disable-auto')) continue
    calls.push({ g, c, folder: 'folder' in c ? (c.folder ?? null) : moves ? null : cwd, viaHelper: !!helper })
  }
  return calls
}

// One repository's decision lines in this Mac's log and its rotated files, those naming `branch`
// (none when it is null, for the count alone), with how many name the repository (prline.ts).
const readLog = async ($: EngineInterface, d: Deadline, repo: string, branch: string | null): Promise<LogRead> => {
  const { dir } = await folderOf($, 'the log cannot be found')
  const ms = await left($, d)
  if (ms <= 0) return { why: LATE }
  const r = await $.process.run(['/bin/sh', '-c', READ_SCRIPT, MOD, dir, repoNeedle(repo), branch === null ? '' : branchNeedle(branch), ...MARKS], { timeoutMs: ms })
  if (r.isStdoutTruncated) return { why: 'its decisions were more than could be read whole' }
  if (r.exitCode !== 0) return { why: firstLine(r.stderr) || `its read exited ${r.exitCode}` }
  return readOf(r.stdout)
}

// The log rotated and any rotated log settled, at session start (prline.ts). Its failure loses
// nothing: the log stays where it was and is read as before.
const ROTATE_MS = 30_000
const rotate = async ($: EngineInterface) => {
  const { dir } = await folderOf($, 'the log cannot be found')
  const stamp = rotationStamp(await $.clock.now(), await $.session.id())
  const r = await $.process.run(['/bin/sh', '-c', ROTATE_SCRIPT, MOD, dir, stamp, String(ROTATE_BYTES), String(SETTLE_MINUTES), ...MARKS], { timeoutMs: ROTATE_MS })
  if (r.exitCode !== 0) throw new Error(firstLine(r.stderr) || `the rotation exited ${r.exitCode}`)
}

const prNumber = (s: string): string | null => /^#?(\d+)$/.exec(s)?.[1] ?? /\/pull\/(\d+)/.exec(s)?.[1] ?? null

// One pull request as GitHub gives it, as each account gh is logged in to.
const prView = async ($: EngineInterface, d: Deadline, selector: string, repo: string, fields: string): Promise<Record<string, unknown> | { why: string }> => {
  try {
    const r = await askAnyAccount((argv, env) => runIn($, d, argv, env ? { env } : {}), ['pr', 'view', prNumber(selector) ?? selector, '-R', repo, '--json', fields])
    if (!('stdout' in r)) return { why: failureOf(r.failures) }
    const v: unknown = JSON.parse(r.stdout)
    if (typeof v !== 'object' || v === null || typeof (v as Record<string, unknown>).headRefName !== 'string') return { why: 'GitHub gave no branch for it' }
    return v as Record<string, unknown>
  } catch (err) {
    return { why: err instanceof Late ? LATE : msg(err) }
  }
}

// The text a --body gives. A word holding a command substitution keeps only its typed form in the
// words gh reads (`$(cat <<'EOF'\n)`), so its text is the one mod-kit's command reader derives for
// that word (#2141), with the flag the word also spells taken off; a word the reader marks
// unresolved is unknown, never a description without lines (#2166). The word is found as the last
// one ending in the flag's value, either after a flag word or a flag word itself (`--body=`, `-b`).
const bodyText = (c: ModKitCommand, value: string): { body: string } | { unresolved: string } => {
  const typed = value.includes('$(') || value.includes('`')
  for (let i = c.words.length - 1; i > 0; i--) {
    const w = c.words[i] as string
    if (!w.endsWith(value)) continue
    const own = w !== value
    if (own ? !w.startsWith('-') : !(c.words[i - 1] as string).startsWith('-')) continue
    const d = c.derived?.[i] ?? null
    if (d === null) return { body: value }
    if ('unresolved' in d) return { unresolved: d.unresolved }
    const flag = w.slice(0, w.length - value.length)
    return d.text.startsWith(flag) ? { body: d.text.slice(flag.length) } : { unresolved: 'its flag could not be told from its text' }
  }
  return typed ? { unresolved: 'the command reader could not place the word it came from' } : { body: value }
}

// The description a gh pr create or edit gives, or why it cannot be read.
const bodyOf = async ($: EngineInterface, call: PrCall, folder: string, home: string): Promise<{ body: string } | { file: string; why: string } | { unresolved: string }> => {
  const text = flagOf(call.g, BODY_TEXT)
  const file = flagOf(call.g, BODY_FILE)
  const last = [...call.g.flags].reverse().find(f => BODY_TEXT.includes(f.name) || BODY_FILE.includes(f.name))
  if (last === text && text) return text.value === true ? { body: '' } : bodyText(call.c, text.value)
  const name = file?.value === true || file === undefined ? '' : file.value
  if (name === '-') {
    const fed = (call.c.heredocs ?? []).filter(h => (h.fd === undefined || h.fd === 0) && !h.replaced)
    const h = fed[fed.length - 1]
    if (h) return { body: h.body }
    return { file: 'standard input', why: call.c.pipedFrom ? `piped from ${call.c.pipedFrom.join(' ')}` : 'nothing feeds it' }
  }
  const abs = name.startsWith('/') ? name : name.startsWith('~/') ? `${home}/${name.slice(2)}` : `${folder}/${name}`
  try {
    return { body: await $.fs.read(abs) }
  } catch (err) {
    return { file: abs, why: msg(err) }
  }
}

const checkPr = async ($: EngineInterface, d: Deadline, call: PrCall, log: (repo: string, branch: string | null) => Promise<LogRead>, logShown: string): Promise<PrVerdict> => {
  const { g } = call
  const hasBody = g.flags.some(f => BODY_TEXT.includes(f.name) || BODY_FILE.includes(f.name))
  if (g.act === 'edit' && !hasBody) return null
  if (!call.folder) return null
  const b = await $.modkit.branch({ path: call.folder })
  if (!b || 'unreadable' in b) return null
  if (g.named === null) return null
  const remote = await runIn($, d, ['git', '-C', b.root, 'remote', 'get-url', 'origin'])
    .then(r => (r.exitCode === 0 ? r.stdout.trim() || null : null))
    .catch(() => null)
  const own = (await $.modkit.repo({ root: b.main, remote })).github
  const repo = g.named ?? own
  if (!repo) return null
  const verb = call.viaHelper ? 'merge through merge-when-ready.sh' : `gh pr ${g.act}`
  const selector = g.positionals[0]
  // The branch is known here for a create and an edit naming a branch or none; a merge and an edit
  // by number ask GitHub, and only once the log holds a decision in the repository at all.
  const fromGitHub = g.act === 'merge' || (g.act === 'edit' && selector !== undefined && prNumber(selector) !== null)
  let branch: string | null = b.branch
  let github: Record<string, unknown> | null = null
  if (g.act === 'create') {
    const head = flagOf(g, HEAD)
    if (head && head.value !== true) branch = head.value.replace(/^[^:]*:/, '')
  } else if (g.act === 'edit' && selector !== undefined && !fromGitHub) branch = selector
  if (fromGitHub) {
    const count = await log(repo, null)
    if ('why' in count) return { deny: logUnreadableRefusal(verb, count.why, logShown) }
    if (count.count === 0) return null
    if (g.act === 'edit') {
      const v = await prView($, d, selector as string, repo, 'headRefName')
      if ('why' in v) return { dim: `The area check could not read the branch of pull request ${selector} (${v.why}), so it let gh pr edit through unchecked.` }
      branch = v.headRefName as string
    } else {
      const v = await prView($, d, selector ?? b.branch ?? '', repo, 'body,headRefName')
      if ('why' in v) return { dim: `The area check could not read pull request ${selector ?? b.branch} on GitHub (${v.why}), so it let the ${verb} through unchecked.` }
      github = v
      branch = v.headRefName as string
    }
  }
  if (!branch) return null
  const read = await log(repo, branch)
  if ('why' in read) return { deny: logUnreadableRefusal(verb, read.why, logShown) }
  const here = inRepo(read.decisions, repo)
  if (here.length === 0) return null
  const mergeBase =
    own && repo.toLowerCase() === own.toLowerCase() && b.defaultBranch
      ? await gitIn($, d, b.root, ['merge-base', branch === b.branch ? 'HEAD' : branch, `origin/${b.defaultBranch}`]).then(s => s.trim() || null).catch(() => null)
      : null
  const { files, loose } = onBranch(here, { repo, branch, mergeBase })
  if (files.length === 0) return null
  const r = { verb, branch, loose, malformed: read.malformed, log: logShown }
  if (github) {
    const missing = missingFrom(files, typeof github.body === 'string' ? github.body : '')
    return missing.length ? { deny: missingRefusal({ ...r, files: missing, where: 'github', ...(selector ? { selector } : {}) }) } : null
  }
  if (!hasBody) return { deny: noBodyRefusal({ ...r, files }) }
  const body = await bodyOf($, call, call.folder, await homeOf($))
  if ('unresolved' in body) return { deny: bodyUnresolvedRefusal({ ...r, files }, body.unresolved) }
  if ('why' in body) return { deny: bodyUnreadableRefusal(verb, body.file, body.why) }
  const missing = missingFrom(files, body.body)
  return missing.length ? { deny: missingRefusal({ ...r, files: missing, where: 'command' }) } : null
}

// The ids of subagent calls judged at tool.call and now running, so tool.check does not judge them again.
const fromAgent = new Set<string>()

type AskInput = { questions?: unknown; metadata?: { source?: unknown }; agentId?: string }
type AskResult = { answers?: Record<string, unknown>; questions?: { question?: unknown }[]; afkTimeoutMs?: unknown }

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const r = await next(e)
    // Offered at every start, a headless one included: subagents decide with it too.
    await $.tool.register({ name: 'decide', description: DECIDE_DESCRIPTION, inputSchema: DECIDE_SCHEMA, isDeferred: false })
    later($, e.cwd, async () => {
      await append($, LOG, { v: 1, kind: 'loaded', at: new Date(await $.clock.now()).toISOString(), session: await $.session.id(), cwd: e.cwd, rule: RULE_VERSION })
      // The log rotated once it is over its bound (#2143), its failure kept apart so the rest still runs.
      try {
        await rotate($)
      } catch (err) {
        await failed($, e.cwd, err, 'rotation')
      }
      // Issue lists no edit has read for a week, and answers past their week (#1509).
      const now = await $.clock.now()
      const entries: [string, unknown][] = []
      for (const k of await $.store.keys()) entries.push([k, await $.store.get(k)])
      for (const k of sweepKeys(entries, now)) await $.store.delete(k)
      await warm($)
    })
    return r
  })

  // A subagent's edit, judged where its loop is known, before it runs: held for itself (decision 8).
  // One it lets through is not judged again beneath.
  on('tool.call', async ($, e, next) => {
    if (e.agentId === undefined) return next(e)
    const raw = e as unknown as Record<string, unknown>
    const path = editedPath(e.tool, raw)
    const command = e.tool === 'Bash' && typeof raw.command === 'string' ? raw.command : null
    const id = typeof raw.tool_use_id === 'string' ? raw.tool_use_id : ''
    // A call with no id names nothing a decision could be taken under, so it is passed untouched.
    if ((!path && command === null) || !id) return next(e)
    const v = await judgeCall($, e.tool, id, path, command, e.agentId)
    if ('deny' in v) return v
    fromAgent.add(id)
    try {
      return await next(e)
    } finally {
      fromAgent.delete(id)
    }
    // This hook judges a subagent's call alone, and is the first asked when any tool.call hook
    // here fails (hold.ts), so for the main session's call it leaves the answer to the catch below.
  }).catch(($, e, next) => cutCall('the area check', e, next, { mine: () => e.agentId !== undefined }))

  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const command = (e as unknown as Record<string, unknown>).command
    if (typeof command !== 'string' || !namesGhOrHelper(command)) return next(e)
    const cwd = await $.session.cwd()
    // Each repository and branch is read once per Bash call, and the lines any read could not read
    // are said once, together.
    const malformed = new Set<string>()
    const logShown = `${await shownOf($)}/${LOG}`
    try {
      const d: Deadline = { at: (await $.clock.now()) + DEADLINE_MS }
      const reads = new Map<string, Promise<LogRead>>()
      const log = (repo: string, branch: string | null) => {
        const key = `${repo.toLowerCase()}\n${branch ?? ''}`
        let read = reads.get(key)
        if (!read) {
          read = readLog($, d, repo, branch).then(r => {
            if (!('why' in r)) for (const l of r.malformed) malformed.add(l)
            return r
          })
          reads.set(key, read)
        }
        return read
      }
      for (const call of await prCallsIn($, command, cwd, await homeOf($))) {
        const v = await checkPr($, d, call, log, logShown)
        if (v && 'deny' in v) return { deny: v.deny }
        if (v) $.ui.log(v.dim)
      }
      if (malformed.size) $.ui.log(malformedDim([...malformed], logShown))
    } catch (err) {
      const why = err instanceof Late ? LATE : msg(err)
      if (mayActOnPr(command)) {
        return { deny: checkFailedRefusal(why, await keepError($, cwd, why)) }
      }
      await failed($, cwd, new Error(why), 'command')
    }
    return next(e)
  }).catch(($, e, next) => cutCall('the area check', e, next, { work: () => prCaught(e, next.error), held: () => ({ deny: PR_HELD }), last: { deny: PR_HELD } }))

  // The main session's edit, judged beneath every mod's tool.call hook, after the settings hooks: an
  // edit one of them refuses is refused in its words, and never held, judged or claimed. A query
  // asked with no call id ($.tool.check) runs nothing and is passed untouched.
  on('tool.check', async ($, e, next) => {
    const x = e as unknown as Record<string, unknown>
    const id = typeof x.tool_use_id === 'string' ? x.tool_use_id : ''
    if (!id || x.agentId !== undefined || fromAgent.has(id)) return next(e)
    const input = (e.input ?? {}) as Record<string, unknown>
    const path = editedPath(e.tool, input)
    const command = e.tool === 'Bash' && typeof input.command === 'string' ? input.command : null
    if (!path && command === null) return next(e)
    const decided = await next(e)
    if (decided.decision === 'deny') return decided
    const v = await judgeCall($, e.tool, id, path, command, null)
    return 'deny' in v ? { decision: 'deny', reason: v.deny } : decided
  }).catch(($, e, next) => cutCheck('the area check', next))

  // The decision, under the held call's id, by the session or agent it was held for. Answered here
  // and never passed down, so the guards beneath are asked through mod-kit's screen first (#707).
  on('tool.call', { tool: DECIDE_TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    const x = e as unknown as Record<string, unknown>
    const input = toolArgs(x)
    const decideId = x.tool_use_id
    const agent = typeof x.agentId === 'string' ? x.agentId : null
    const call = String(input.call ?? '')
    const who = await agentTypeOf($, agent)
    const narrow = narrowOf(who)
    const kept = decidable(aside, call, agent, await nowOr($))
    if (kept) return decideUnjudged($, kept, input, who, narrow)
    const h = await heldOf($, call)
    // Only a held call, and only its own: no file can be cleared ahead of its edit.
    if (!h || h.agent !== agent) {
      // A call the check could not judge twice is decided here too, by proceed alone (#4469).
      const u = decidable((await $.state.get(unjudgedRef)).value ?? [], call, agent, await $.clock.now())
      if (u) return decideUnjudged($, u, input, who, narrow)
      return { deny: `No edit of yours is held under ${call}: it was decided already, or never held. Send the edit, and if it is held you are told how to decide.` }
    }
    const barred = narrow ? (readerProblem(input, h, narrow.unread) ?? (input.decision === 'proceed' ? onceProblem(h) : undefined)) : undefined
    if (barred !== undefined) return { deny: barred }
    const problem = decideProblem(input, h)
    if (problem !== undefined) return { deny: problem }
    if (input.decision === 'restructure') return restructure($, h, String(decideId ?? ''))
    await settleQuestion($, h)
    if (input.decision === 'fold') {
      await release($, h, { decision: 'fold', issue: input.issue as number }, who)
      return { result: `Recorded: the structural fix for #${String(input.issue)} is folded into this work. ${again(h, agent)}` }
    }
    if (narrow) {
      await release($, h, { decision: 'proceed', reason: input.reason as string }, who, true)
      return { result: `${unreadTypeLead(narrow.unread)}Recorded: the next send of this command is not held for ${heldNames(h)}, and nothing is cleared for a later write there. Another held file the command writes would hold it again. ${again(h, agent)}` }
    }
    await release($, h, { decision: 'proceed', reason: input.reason as string }, who)
    return { result: `Recorded: this work goes ahead on ${heldNames(h)}. ${again(h, agent)}` }
  }).catch(($, e, next) => cutOwn('the area check', next, { work: () => undecided(msg(next.error)), held: () => HELD, last: HELD }))

  // Dan's restructure question, asked in Claude Code's own dialog: the hook words the question and
  // its answers, and reads his choice from the dialog's own result, the one place it comes from him.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const ask = e as unknown as AskInput
    const source = ask.metadata?.source
    if (typeof source !== 'string' || !source.startsWith(`${ASK_SOURCE}:`)) return next(e)
    if (e.agentId !== undefined) return { deny: 'Only the main session asks Dan about restructuring. Stop and report to the main session that this waits on him.' }
    const id = source.slice(ASK_SOURCE.length + 1)
    const h = await heldOf($, id)
    if (!h) return { deny: `No edit is held under ${id}: it was decided already, or the session ended. Send the edit again, and if it is held you are told how to decide.` }
    const whose = await agentTypeOf($, h.agent)
    const q = restructureQuestion(h, narrowOf(whose) === null)
    // He decides on the words he reads (#3321), so the call is judged as the dialog will get it,
    // the hook's own question, header and answers in place and every field sent beside them, by
    // the one check of text a person approves in a picker (mod-kit's hooks/shown.ts). One that
    // fails is refused before he is asked, and nothing is recorded. The hook words the question,
    // so what a session can change is a field it sent; a name the question shows that is itself
    // at fault cannot be asked about, which is said and never hidden (L111).
    // Asked as labeled lines where a name the question shows set it in columns (#4512), which is
    // the text the check below judges and the one his answer comes back under. The held files'
    // names are kept exactly as they are, so a name holding a run of spaces is never closed up.
    const names = heldFiles(h).map(f => f.rel)
    const asked = drawnQuestion(q.question, names)
    const sent = { ...e, questions: [{ question: asked, header: HEADER, options: q.options, multiSelect: false }] } as typeof e
    const unread = askFault(sent as unknown as Record<string, unknown>, names)
    if (unread !== undefined)
      return {
        deny: `${unread.what} would not reach Dan as written: ${unread.fault}. He decides on the words he can read whole, so nothing was asked, nothing is recorded and ${heldNames(h)} ${h.more?.length ? 'stay' : 'stays'} held. The area check words this question and its answers, so send it with no field beside the questions that holds what is at fault. Where what is at fault is a name the question shows (a file's or an issue's), it cannot be asked as it stands: tell Dan in one line what is held and why.`,
      }
    const r = await next(sent)
    if (r.deny !== undefined || r.isError) return r
    const say = (text: string) => ({ ...r, context: [...(r.context ?? []), text] })
    const out = (r.result ?? {}) as AskResult
    if (out.afkTimeoutMs !== undefined) return say(`Dan did not answer: the dialog closed by itself while he was away, so nothing is recorded and ${heldNames(h)} ${h.more?.length ? 'stay' : 'stays'} held. Ask him again when he is back.`)
    const shown = typeof out.questions?.[0]?.question === 'string' ? (out.questions[0].question as string) : asked
    const chosen = out.answers?.[shown] ?? out.answers?.[asked]
    if (typeof chosen !== 'string' || !chosen.trim()) return say(`Dan gave no answer, so nothing is recorded and ${heldNames(h)} ${h.more?.length ? 'stay' : 'stays'} held. Ask him again, or leave it.`)
    if (!q.options.some(o => o.label === chosen)) {
      const parts = { still: `${heldNames(h)} ${h.more?.length ? 'stay' : 'stays'} held`, again: `ask him again: ${asking(h)}` }
      try {
        return say(await $.modkit.typedAnswer({ guard: GUARD, typed: chosen, ...parts }))
      } catch (err) {
        return say(`Dan typed "${chosen}" instead of choosing, so nothing is recorded, and ${parts.still}; mod-kit could not tell him so (${msg(err)}). Tell him that in one line, answer what he said, then ${parts.again}.`)
      }
    }
    const k = await questionKey(h.repo, h.rel)
    await settleQuestion($, h)
    if (chosen === 'Fold in') {
      await $.store.delete(k)
      const who = h.agent === null ? 'Call' : `Tell subagent ${h.agent} to call`
      return say(`Dan chose Fold in. ${who} ${DECIDE_TOOL} with {"call": "${h.id}", "decision": "fold", "issue": <one of ${foldable(h).map(m => `#${m.n}`).join(', ')}>} to record it. ${again(h, null)}`)
    }
    // His answer stands for each file a folder held once stands for (#2920), each with its own issues.
    const at = await $.clock.now()
    for (const f of heldFiles(h)) await $.store.set(await questionKey(f.repo, f.rel), { state: 'answered', answer: chosen, at, issues: f.shown.map(m => m.n) } satisfies Question)
    if (chosen === 'Restructure first') {
      await release($, h, { decision: 'restructure', by: 'dan' }, whose)
      return say(`Dan chose Restructure first: do the structural fix on ${heldNames(h)} before this work; ${h.more?.length ? 'the files are' : 'the file is'} released for it. ${again(h, null)}`)
    }
    await release($, h, { decision: 'proceed', by: 'dan' }, whose)
    return say(`Dan chose Proceed anyway: this work goes ahead on ${heldNames(h)}. ${again(h, null)}`)
  }).catch(($, e, next) => cutCall('the area check', e, next))

  // The questions waiting on Dan, said beside each prompt of the main session until he answers.
  on('prompt.submit', async ($, e, next) => {
    const r = await next(e)
    if (r.drop !== undefined) return r
    try {
      const lines = await waitingLines($)
      return lines.length ? { ...r, context: [...(r.context ?? []), ...lines] } : r
    } catch (err) {
      $.ui.log(`${MOD}: the questions waiting on Dan could not be read (${msg(err)})`, { to: 'debug' })
      return r
    }
  })
}
