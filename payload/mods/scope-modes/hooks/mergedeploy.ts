import type { ModKitGh } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { apiMerges, graphqlCall, graphqlWords, mutationFields } from './mod-kit/apimerge.ts'
import { plainHelperLine } from './mod-kit/helperline.ts'
import { databaseChange, deployWith, ghHostAdded, hasFlag, runnerScript, type Cmd } from './nobuild.ts'
import { otherHost, resolveDir, SYNC_INSTALLS_OR_SENDS, syncCall, type OvernightCall } from './overnight.ts'
import { FILE_COMMIT } from './nightbans.ts'
import { GIT_PUSHES, gitEnvNamed, gitFolder, gitGlobals, gitPlace, gitSpellsNaming } from './gitplace.ts'

// One file per Mac, ~/.claude/mods/sleep-repos.local.json, holds two lists. It names work
// repositories, so it left the public payload (claude-config#1568): claude-sync moved each Mac's
// installed copy of the old shared mods/sleep-repos.json to this name, and never sends or deletes it.
// An answer given at bedtime is written to this Mac's copy only, so the other Mac asks its own. The
// lists:
// `mergeOnly`, repositories that may merge overnight but never deploy, and `mayDeploy`, those that
// may merge and run their own deploy step as in the daytime. A mergeOnly entry whose merge itself
// deploys (`mergeDeploys: true`), or whose file does not say (`unknown`, L72), is refused the merge too, leaving the
// green PR open for the morning (Dan's decision 6, 2026-10-06). The one exception is an entry that
// says a merge deploys and also says `deployingMerge` (#4920): there a merge runs overnight in the
// two forms something else holds to a pinned head commit and its checks, and in no other.
//
// Pure: the shell is read by mod-kit's one reader and handed in, and the deploy tools are no build's
// own list (nobuild.ts), so a tool added there is refused here too (L613).

export type RepoEntry = {
  repo: string
  mergeDeploys: boolean | 'unknown'
  adminMerge?: typeof ADMIN_MERGE
  deployingMerge?: typeof DEPLOYING_MERGE
  deployChecks?: string[]
  nightWorkflows?: string[]
}
/** The one adminMerge value this reader knows. */
export const ADMIN_MERGE = 'green-pinned'
/** The one deployingMerge value this reader knows. */
export const DEPLOYING_MERGE = 'green-pinned'
/** This Mac's lists file, as read. */
export type RepoLists = { mayDeploy: string[]; mergeOnly: RepoEntry[]; waitOwners: string[] }
/** A repository closed for the night, and why, for the refusal and the morning report. */
export type ClosedRepo = { repo: string; why: string }
/** What the sleep record carries for the night (`repos`): the lists as settled at bedtime. */
export type NightRepos = { mayDeploy: string[]; mergeOnly: RepoEntry[]; closed: ClosedRepo[]; waitOwners?: string[]; listWhy?: string }

export type Policy =
  | { kind: 'deploy'; repo: string }
  | { kind: 'merge-only'; repo: string; mergeDeploys: boolean | 'unknown'; adminMerge?: typeof ADMIN_MERGE; deployingMerge?: typeof DEPLOYING_MERGE; deployChecks?: string[]; nightWorkflows?: string[] }
  | { kind: 'closed'; repo?: string; why: string }

export const REPO_LIST_FILE = 'mods/sleep-repos.local.json'
const SLUG = /^[\w.-]+\/[\w.-]+$/
const OWNER = /^[\w.-]+$/
const key = (repo: string) => repo.toLowerCase()
/** The owner of `repo` when it is one of `owners`, in any case; else undefined. */
const waitingOwner = (owners: string[], repo: string): string | undefined => {
  const owner = key(repo.split('/')[0] ?? '')
  return owners.find(o => key(o) === owner)
}

/** This Mac's lists file's text (null when there is none) as lists, or why it cannot be trusted at all. */
/** Whether a value is a list of check names: at least one, each a string that is not blank. */
const checkNames = (v: unknown): v is string[] => Array.isArray(v) && v.length > 0 && v.every(n => typeof n === 'string' && n.trim() !== '')
const WORKFLOW_FILE = /^[\w.-]+\.ya?ml$/
const workflowFiles = (v: unknown): v is string[] => Array.isArray(v) && v.length > 0 && v.every(n => typeof n === 'string' && WORKFLOW_FILE.test(n))

export const readRepoLists = (text: string | null): { lists: RepoLists } | { why: string } => {
  if (text === null) return { why: `${REPO_LIST_FILE} is missing` }
  let j: unknown
  try {
    j = JSON.parse(text)
  } catch {
    return { why: `${REPO_LIST_FILE} is not JSON` }
  }
  if (!j || typeof j !== 'object' || Array.isArray(j)) return { why: `${REPO_LIST_FILE} is not a record` }
  const r = j as Record<string, unknown>
  if (typeof r.v !== 'number' || !(r.v >= 1)) return { why: `${REPO_LIST_FILE} has no version this reader knows` }
  if (!Array.isArray(r.mayDeploy) || !Array.isArray(r.mergeOnly)) return { why: `${REPO_LIST_FILE} does not hold both lists` }
  const mayDeploy: string[] = []
  for (const e of r.mayDeploy) {
    if (typeof e !== 'string' || !SLUG.test(e)) return { why: `${REPO_LIST_FILE} has a mayDeploy entry that is not owner/name: ${JSON.stringify(e)}` }
    mayDeploy.push(e)
  }
  const mergeOnly: RepoEntry[] = []
  for (const e of r.mergeOnly) {
    const o = e as Record<string, unknown> | null
    if (!o || typeof o !== 'object' || typeof o.repo !== 'string' || !SLUG.test(o.repo)) return { why: `${REPO_LIST_FILE} has a mergeOnly entry with no owner/name: ${JSON.stringify(e)}` }
    if (o.mergeDeploys !== undefined && typeof o.mergeDeploys !== 'boolean') return { why: `${REPO_LIST_FILE} gives ${o.repo} a mergeDeploys that is not true or false` }
    // Any adminMerge but the one known value makes the whole file untrusted, as any other bad entry does.
    if (o.adminMerge !== undefined && o.adminMerge !== ADMIN_MERGE) return { why: `${REPO_LIST_FILE} gives ${o.repo} an adminMerge this reader does not know (only "${ADMIN_MERGE}")` }
    if (o.deployingMerge !== undefined && o.deployingMerge !== DEPLOYING_MERGE) return { why: `${REPO_LIST_FILE} gives ${o.repo} a deployingMerge this reader does not know (only "${DEPLOYING_MERGE}")` }
    // It answers one question, what a merge that deploys may do, so anywhere else it is a mistake
    // in the file and never a setting quietly ignored.
    if (o.deployingMerge !== undefined && o.mergeDeploys !== true)
      return { why: `${REPO_LIST_FILE} gives ${o.repo} a deployingMerge, which is only for an entry that says a merge there deploys ("mergeDeploys": true)` }
    // Never every check on the commit in place of a list: a check that is not the deploy would
    // then stop the night, and a deploy with no check of its own would read as live.
    if (o.deployingMerge !== undefined && o.deployChecks === undefined)
      return {
        why: `${REPO_LIST_FILE} gives ${o.repo} a deployingMerge and no deployChecks: list the names of the checks that are its deploy, since a merge there runs overnight only where how its deploy ended can be read`,
      }
    if (o.deployingMerge === undefined && o.deployChecks !== undefined)
      return { why: `${REPO_LIST_FILE} gives ${o.repo} a deployChecks, which is only for an entry that says deployingMerge` }
    if (o.deployChecks !== undefined && !checkNames(o.deployChecks))
      return { why: `${REPO_LIST_FILE} gives ${o.repo} a deployChecks that is not a list of check names, at least one and none of them empty` }
    if (o.nightWorkflows !== undefined && !workflowFiles(o.nightWorkflows))
      return {
        why: `${REPO_LIST_FILE} gives ${o.repo} a nightWorkflows that is not a list of workflow file names, at least one, each a name with no folder that ends .yml or .yaml (such as "visual-baselines.yml")`,
      }
    mergeOnly.push({
      repo: o.repo,
      mergeDeploys: o.mergeDeploys === undefined ? 'unknown' : o.mergeDeploys,
      ...(o.adminMerge === ADMIN_MERGE ? { adminMerge: ADMIN_MERGE } : {}),
      ...(o.deployingMerge === DEPLOYING_MERGE ? { deployingMerge: DEPLOYING_MERGE } : {}),
      ...(checkNames(o.deployChecks) ? { deployChecks: [...o.deployChecks] } : {}),
      ...(workflowFiles(o.nightWorkflows) ? { nightWorkflows: [...o.nightWorkflows] } : {}),
    })
  }
  const waitOwners: string[] = []
  if (r.waitOwners !== undefined) {
    if (!Array.isArray(r.waitOwners)) return { why: `${REPO_LIST_FILE} has a waitOwners that is not a list` }
    for (const e of r.waitOwners) {
      if (typeof e !== 'string' || !OWNER.test(e)) return { why: `${REPO_LIST_FILE} has a waitOwners entry that is not an owner name: ${JSON.stringify(e)}` }
      waitOwners.push(e)
    }
  }
  return { lists: { mayDeploy, mergeOnly, waitOwners } }
}

/** Every repository the lists name, once each, for the bedtime check that GitHub knows them. */
export const listedRepos = (lists: RepoLists): string[] => {
  const seen = new Map<string, string>()
  for (const r of [...lists.mergeOnly.map(e => e.repo), ...lists.mayDeploy]) if (!seen.has(key(r))) seen.set(key(r), r)
  return [...seen.values()]
}

/** Whether the file decides a repository: on either list, or under an owner that waits. */
export const isListed = (lists: RepoLists, repo: string): boolean =>
  waitingOwner(lists.waitOwners, repo) !== undefined || listedRepos(lists).some(r => key(r) === key(repo))

/**
 * The night's lists as the sleep record carries them, from the file as read at bedtime, the
 * entries GitHub could not find, and the repositories closed for another reason (a question left
 * unanswered). A repository on both lists is closed, never given the looser one.
 */
export const nightRepos = (read: { lists: RepoLists } | { why: string }, closed: ClosedRepo[]): NightRepos => {
  if ('why' in read) return { mayDeploy: [], mergeOnly: [], closed, listWhy: read.why }
  const shut = new Map(closed.map(c => [key(c.repo), c]))
  const deploys = new Set(read.lists.mayDeploy.map(key))
  for (const e of read.lists.mergeOnly)
    if (deploys.has(key(e.repo)) && !shut.has(key(e.repo))) shut.set(key(e.repo), { repo: e.repo, why: `${e.repo} is on both lists in ${REPO_LIST_FILE}` })
  return {
    mayDeploy: read.lists.mayDeploy.filter(r => !shut.has(key(r))),
    mergeOnly: read.lists.mergeOnly.filter(e => !shut.has(key(e.repo))),
    closed: [...shut.values()],
    ...(read.lists.waitOwners.length ? { waitOwners: read.lists.waitOwners } : {}),
  }
}

const isNight = (n: unknown): n is NightRepos => {
  const o = n as NightRepos | null
  return (
    !!o &&
    typeof o === 'object' &&
    Array.isArray(o.mayDeploy) &&
    Array.isArray(o.mergeOnly) &&
    Array.isArray(o.closed) &&
    (o.waitOwners === undefined || (Array.isArray(o.waitOwners) && o.waitOwners.every(w => typeof w === 'string')))
  )
}

/**
 * What `repo` may do tonight, from the lists the sleep record carries. No lists (a record written
 * before this phase), a repository that could not be told, one under an owner that waits, and one
 * on neither list are all closed.
 */
export const policyOf = (night: unknown, repo: string | undefined): Policy => {
  if (!isNight(night)) return { kind: 'closed', ...(repo ? { repo } : {}), why: 'the sleep record carries no merge and deploy lists' }
  if (!repo) return { kind: 'closed', why: 'which repository this reaches could not be told' }
  if (night.listWhy) return { kind: 'closed', repo, why: night.listWhy }
  // Before either list: an owner that waits outranks any entry under it.
  const owner = waitingOwner(night.waitOwners ?? [], repo)
  if (owner) return { kind: 'closed', repo, why: `every repository owned by ${owner} waits overnight (waitOwners in ${REPO_LIST_FILE})` }
  const shut = night.closed.find(c => key(c.repo) === key(repo))
  if (shut) return { kind: 'closed', repo, why: shut.why }
  if (night.mayDeploy.some(r => key(r) === key(repo))) return { kind: 'deploy', repo }
  const m = night.mergeOnly.find(e => key(e.repo) === key(repo))
  if (m) {
    const checks: unknown = m.deployChecks
    const workflows: unknown = m.nightWorkflows
    const pinned = m.mergeDeploys === true && m.deployingMerge === DEPLOYING_MERGE && checkNames(checks)
    return {
      kind: 'merge-only',
      repo,
      mergeDeploys: m.mergeDeploys,
      ...(m.adminMerge === ADMIN_MERGE ? { adminMerge: ADMIN_MERGE } : {}),
      ...(pinned ? { deployingMerge: DEPLOYING_MERGE, deployChecks: [...(checks as string[])] } : {}),
      ...(workflowFiles(workflows) ? { nightWorkflows: [...workflows] } : {}),
    }
  }
  return { kind: 'closed', repo, why: `${repo} is on neither list in ${REPO_LIST_FILE}` }
}

export type WorkflowStart = { file: string; ref: string } | { unread: string; named?: string }
export type RerunNamed = { run: string } | { job: string } | { unread: string }
export type Act = { kind: 'merge' | 'deploy' | 'database' | 'push-default' | 'rerun'; what: string; repo?: string | null; rewrite?: string; start?: WorkflowStart; rerun?: RerunNamed }

/**
 * A package.json's scripts as the judge needs them: each script's body as the commands mod-kit's
 * reader finds in it, none (no file), or why they cannot be read.
 */
export type Scripts = Record<string, Cmd[]> | null | { unreadable: string }

/**
 * What the judge knows about where a command runs: its default branch (null when none is named, so
 * the usual names; why, when it could not be read, so any branch could be it) and current branch
 * (null when it could not be read).
 */
export type Where = { defaultBranch: string | null | { unreadable: string }; currentBranch: string | null; scripts: Scripts }

const isFlag = (w: string) => w.startsWith('-') && w !== '-'
const name = (w: string | undefined) => (w ?? '').split('/').pop() ?? ''
// The merge helper hands its arguments to `gh pr merge`, so mod-kit alone finds it and reads them as
// gh reads them (L613, #961, #1251), asked once per command: the repository it names, undefined for
// none, null for one that cannot be read. GH_REPO in front of the helper is not read here: the
// helper names its repository to gh on every call, the one its --repo gives or else the origin of
// the folder it runs in, and a repository a gh command names wins over GH_REPO, so judged by
// GH_REPO a merge into the folder's repository would pass as another's. GH_HOST+= in front of it
// is read (ghHostAdded): the helper's gh calls take the session's host as any gh command does, so
// the host its repository is on cannot be told.
const helperRepo = (c: Cmd, h: ModKitGh): string | null | undefined => (h.unreadable || ghHostAdded(c) ? null : h.named)
// The word naming a command's program, where mod-kit's reader says a value the shell expands names
// it (its `unread`, #3021): `$sh` in `$sh -c '...'`, past the `builtin` that only runs it.
const valueNamed = (c: Cmd): string | undefined => (c.unread?.startsWith('named by a value') ? c.words[c.words[0] === 'builtin' ? 1 : 0] : undefined)
// Mutations that write a branch directly, which can be the default branch: refused everywhere, as a push to it is.
const BRANCH_MUTATION = /^(?:createCommitOnBranch|updateRef|updateRefs|createRef|deleteRef)$/

// A deploy a package script's body runs, one level deep: each command mod-kit's reader found in
// it, and a script it runs by name judged by that name.
const bodyDeploys = (body: Cmd[]): string | undefined => {
  for (const c of body) {
    const d = deployWith(c.words)
    if (d) return d
  }
  return undefined
}

const DEFAULTS = ['main', 'master']
const strip = (ref: string) => ref.replace(/^\+/, '').replace(/^refs\/heads\//, '')
// The default branch where a command runs: the one read, or main and master when none is named.
const defaultsOf = (where: Where) => (typeof where.defaultBranch === 'string' && where.defaultBranch ? [where.defaultBranch] : DEFAULTS)
// Why the default branch could not be read there, or undefined when it was (or none is named).
const unreadDefault = (where: Where) => (where.defaultBranch !== null && typeof where.defaultBranch === 'object' ? where.defaultBranch.unreadable : undefined)

// A push reaching the default branch: a refspec whose destination is it, every branch at once, or
// no refspec at all from the default branch itself (push.default sends the current branch).
const PUSHES_WHAT_BOTH_HOLD: ReadonlySet<string> = new Set(['send-pack', 'http-push'])
const EVERY_BRANCH = 'push every branch, the default one included'
const pushToDefault = (args: string[], where: Where, sub = 'push'): string | undefined => {
  const defaults = defaultsOf(where)
  const isDefault = (b: string | null) => b !== null && defaults.includes(b)
  // A default branch that could not be read makes every branch a push names possibly the default.
  const unread = unreadDefault(where)
  const unsure = (b: string) => (unread === undefined ? undefined : `push ${b} from a checkout whose default branch could not be read (${unread})`)
  if (args.some(a => a === '--all' || a === '--mirror' || a === '--branches')) return EVERY_BRANCH
  if (sub === 'send-pack' && args.some(a => a.length > 4 && '--stdin'.startsWith(a)))
    return 'push the refs git send-pack reads from its standard input, the default branch maybe among them'
  // Flags taking a value, so the value is not read as the remote or a refspec.
  const valued = new Set(['-o', '--push-option', '--repo', '--receive-pack', '--exec'])
  const ops: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (valued.has(a)) i++
    else if (!isFlag(a)) ops.push(a)
  }
  const refspecs = ops.slice(1)
  if (!refspecs.length && PUSHES_WHAT_BOTH_HOLD.has(sub)) return EVERY_BRANCH
  if (!refspecs.length) {
    if (where.currentBranch === null) return 'push from a branch that could not be read'
    return isDefault(where.currentBranch) ? `push ${where.currentBranch} straight to GitHub` : unsure(where.currentBranch)
  }
  for (const spec of refspecs) {
    const [src, dst] = spec.includes(':') ? (spec.split(':') as [string, string]) : [spec, spec]
    const target = strip(dst === '' ? src : dst)
    const resolved = target === 'HEAD' ? where.currentBranch : target
    if (resolved === null) return 'push from a branch that could not be read'
    if (isDefault(resolved)) return `push ${resolved} straight to GitHub`
    const why = unsure(resolved)
    if (why) return why
  }
  return undefined
}

export type PinnedForm = 'helper' | 'admin'
/**
 * Which pinned form a command is, or undefined for neither. The helper's own gates are what hold a
 * merge it sends to a pinned head and its checks, so the helper counts only where the whole line,
 * as written (`raw`), shows that those gates are the installed ones, run as installed: the one
 * shape plainHelperLine holds a line to. With no `raw`, as from a caller that does not know the
 * line, the helper never counts.
 */
export const pinnedFormOf = (c: Cmd, home?: string, raw?: string): PinnedForm | undefined => {
  if (c.mergeHelper) return !c.mergeHelper.unreadable && raw !== undefined && plainHelperLine(raw, home) ? 'helper' : undefined
  const g = c.gh
  if (name(c.words[0]) === 'gh' && g && !g.unreadable && g.sub === 'pr' && g.act === 'merge' && hasFlag(g, '--admin')) return 'admin'
  return undefined
}

export const BRANCH_WRITTEN = /^[\w.][\w./-]*$/
const START_FLAGS: ReadonlySet<string> = new Set(['--ref', '-R', '--repo'])
const FIELD_FLAGS: ReadonlySet<string> = new Set(['-f', '--raw-field', '-F', '--field'])
const SHORT_REF = '-r'
const pastShortRefs = (a: ModKitGh, words: readonly string[]): string[] | undefined => {
  const left = [...a.positionals]
  const at = words.flatMap((w, i) => (w === SHORT_REF ? [i] : []))
  if (at.length !== a.flags.filter(f => f.name === SHORT_REF && f.value === true).length) return undefined
  for (const i of at) {
    const value = words[i + 1]
    const found = value === undefined ? -1 : left.indexOf(value)
    if (found < 0) return undefined
    left.splice(found, 1)
  }
  return left
}
const fileNamed = (a: ModKitGh, words: readonly string[]): { named?: string } => {
  const [file, ...rest] = pastShortRefs(a, words) ?? []
  const fields = a.flags.filter(f => FIELD_FLAGS.has(f.name) && f.value === true).length
  const known = a.flags.every(f => START_FLAGS.has(f.name) || FIELD_FLAGS.has(f.name) || f.name === SHORT_REF)
  return file !== undefined && WORKFLOW_FILE.test(file) && known && rest.length <= fields && rest.every(r => r.includes('=')) ? { named: file } : {}
}
const startOf = (a: ModKitGh, words: readonly string[]): WorkflowStart => {
  const file = a.positionals[0]
  const named = fileNamed(a, words)
  const other = a.flags.find(f => !START_FLAGS.has(f.name))
  if (other) return { unread: `it carries ${other.name}, and only the file name, --ref and --repo are read`, ...named }
  if (a.positionals.length > 1) return { unread: 'it names more than one workflow' }
  if (file === undefined) return { unread: 'it names no workflow' }
  if (!WORKFLOW_FILE.test(file)) return { unread: `it names the workflow as ${file}, not by a file name written out (such as visual-baselines.yml)` }
  const refs = a.flags.filter(f => f.name === '--ref')
  if (!refs.length) return { unread: 'it names no branch with --ref, so it would run on the default branch', ...named }
  if (refs.length > 1) return { unread: 'it names more than one --ref', ...named }
  const ref = refs[0]?.value
  if (typeof ref !== 'string' || !BRANCH_WRITTEN.test(ref) || ref.startsWith('refs/') || ref.includes('..')) return { unread: `its --ref (${typeof ref === 'string' ? ref : 'which has no value'}) is not a branch name written out`, ...named }
  return { file, ref }
}
const API_START_OF_A_FILE = /\/actions\/workflows\/([^/]+)\/dispatches\/?$/
const apiStartOf = (path: string): WorkflowStart => {
  const file = API_START_OF_A_FILE.exec(path)?.[1]
  return { unread: 'a start through the GitHub API is not read for either', ...(file !== undefined && WORKFLOW_FILE.test(file) ? { named: file } : {}) }
}

const RUN_ID = /^[1-9]\d{0,18}$/
const RERUN_FLAGS: ReadonlySet<string> = new Set(['--failed', '-d', '--debug', '--job', '-j', '-R', '--repo'])
const rerunOf = (a: ModKitGh, words: readonly string[]): RerunNamed => {
  const other = a.flags.find(f => !RERUN_FLAGS.has(f.name))
  if (other) return { unread: `it carries ${other.name}, which this reader does not know` }
  const jobs = a.flags.filter(f => f.name === '--job' || f.name === '-j')
  if (jobs.length > 1) return { unread: 'it names more than one job' }
  const flag = jobs[0]
  if (flag) {
    const joined = typeof flag.value === 'string'
    const after = words[words.lastIndexOf(flag.name) + 1]
    const job = joined ? (flag.value as string) : after !== undefined && a.positionals.includes(after) ? after : undefined
    if (job === undefined) return { unread: `it names no job after ${flag.name}` }
    if (a.positionals.length > (joined ? 0 : 1)) return { unread: 'it names a run and a job' }
    if (!RUN_ID.test(job)) return { unread: `the job it names (${job}) is not a number written out` }
    return { job }
  }
  if (a.positionals.length > 1) return { unread: 'it names more than one run' }
  const run = a.positionals[0]
  if (run === undefined) return { unread: 'it names no run' }
  if (!RUN_ID.test(run)) return { unread: `the run it names (${run}) is not a number written out` }
  return { run }
}
const API_RERUN = /(?:^|\/)actions\/(runs|jobs)\/([^/]+)\/(?:rerun|rerun-failed-jobs)\/?$/
const API_RERUN_AT_A_REPOSITORY = /^\/?repos\/[^/]+\/[^/]+\/actions\/[^/]+\/[^/]+\/[^/]+\/?$/
const API_REREQUEST = /(?:^|\/)repos\/[^/]+\/[^/]+\/check-(?:runs|suites)\/[^/]+\/rerequest\/?$/
const API_REREQUESTED: RerunNamed = { unread: 'a check asked for again through the GitHub API names no workflow run for GitHub to be asked about' }
const pathOf = (endpoint: string): string => endpoint.replace(/[?#].*$/, '')
const API_RERUN_FLAGS: ReadonlySet<string> = new Set(['-X', '--method', '-H', '--header', '-f', '--raw-field', '-F', '--field', '-i', '--include', '--silent', '-q', '--jq'])
const apiRerunOf = (a: ModKitGh, endpoint: string): Act | undefined => {
  const path = pathOf(endpoint)
  const named = API_RERUN.exec(path)
  if (named) {
    const [, of, id] = named as unknown as [string, 'runs' | 'jobs', string]
    const what = `rerun a workflow run through the GitHub API (${endpoint})`
    const other = a.flags.find(f => !API_RERUN_FLAGS.has(f.name))
    const unread = other
      ? `it carries ${other.name}, which is not among the flags a rerun through the GitHub API is read with (the method, a header, a field, --include, --silent and --jq)`
      : !API_RERUN_AT_A_REPOSITORY.test(path)
        ? `its path (${endpoint}) does not start at repos/<owner>/<name>/actions/, so where gh sends it could not be told`
        : !RUN_ID.test(id)
          ? `the ${of === 'runs' ? 'run' : 'job'} it names (${id}) is not a number written out`
          : undefined
    return { kind: 'rerun', what, rerun: unread !== undefined ? { unread } : of === 'runs' ? { run: id } : { job: id } }
  }
  if (API_REREQUEST.test(path)) return { kind: 'rerun', what: `ask for a check again through the GitHub API (${endpoint})`, rerun: API_REREQUESTED }
  return undefined
}

export const actsOf = (c: Cmd, where: Where): Act[] => {
  const out: Act[] = []
  const words = c.words
  const cmd = name(words[0])
  // The merge helper merges by gh inside a script the reader never sees, so it is a merge whenever
  // mod-kit finds it run, whatever its arguments, and one that may run it but cannot be read for
  // certain is a merge into a repository that cannot be told (#1251). Reading its file is neither.
  if (c.mergeHelper) {
    // Where what cannot be read is the program itself, a word the shell fills in, the act names that
    // word and how to write it (#3272): on 2026-11-19 a loop running `$sh -c '...'` in two shells
    // was held with words that named neither, and its builder had nothing to rewrite.
    const word = c.mergeHelper.unreadable ? valueNamed(c) : undefined
    const what = word
      ? `run \`${word}\`, a command named by a value this reader cannot follow, which may be merge-when-ready.sh`
      : c.mergeHelper.unreadable
        ? 'run a command that may run merge-when-ready.sh, which cannot be read'
        : 'merge a PR with merge-when-ready.sh'
    const rewrite = word ? { rewrite: `If it merges nothing, write the command out where \`${word}\` stands: written that way it can be read, and you may send it again.` } : {}
    out.push({ kind: 'merge', what, repo: helperRepo(c, c.mergeHelper), ...rewrite })
  }
  if (c.git?.sub !== undefined && GIT_PUSHES.has(c.git.sub)) {
    const p = pushToDefault(c.git.args, where, c.git.sub)
    if (p) out.push({ kind: 'push-default', what: p })
  }
  if (cmd === 'gh') {
    // Read by mod-kit's one reading of gh's arguments (#834, #961), asked once per command: joined
    // and clustered flags, a PR link naming its repository, and a flag before the subcommand it
    // cannot read, which reaches a repository that cannot be told (null). A command it gave no
    // reading for cannot be read either.
    const a = c.gh ?? { sub: '', act: '', flags: [], positionals: [], named: null, unreadable: true }
    const { sub, act } = a
    const named = a.unreadable ? null : a.named
    // GH_REPO written in front of the command (#4873). gh takes it for a call that names no
    // repository itself: it merges a pull request there, and fills an endpoint's placeholders
    // from it (measured on gh 2.88.1), so those are judged as that repository, or as one that
    // cannot be told where the setting cannot be (ghRepoWritten). A GraphQL call is not moved by
    // it (measured), so it is judged as before. What `gh workflow run` makes of it was not
    // measured, so with the setting written such a run is one whose repository cannot be told.
    const viaEnv = named === undefined && c.ghRepoSet !== undefined
    // GH_HOST+= written in front of the command (#4873): the host it reaches cannot be told
    // (ghHostAdded), so neither can the repository, one the command names itself included.
    const hostAdded = ghHostAdded(c)
    const repo = hostAdded ? null : viaEnv ? c.ghRepoSet : named
    if (a.unreadable) out.push({ kind: 'merge', what: 'run a gh command whose flags cannot be read', repo: null })
    if (sub === 'pr' && act === 'merge') out.push({ kind: 'merge', what: `merge a PR${hasFlag(a, '--auto') ? ' (auto merge)' : ''}`, repo })
    if (sub === 'workflow' && act === 'run') out.push({ kind: 'deploy', what: 'run a workflow (gh workflow run)', repo: viaEnv || hostAdded ? null : named, start: startOf(a, words) })
    if (sub === 'run' && act === 'rerun') out.push({ kind: 'rerun', what: 'rerun a workflow run (gh run rerun)', repo: viaEnv || hostAdded ? null : named, rerun: rerunOf(a, words) })
    if (sub === 'api' && a.api) {
      const { method, endpoint, query: doc } = a.api
      // The repository its endpoint names as gh reaches it, else the one the command names; an
      // endpoint whose repository cannot be read is one that cannot be told (null), never the
      // command's or the checkout's (#961).
      const at = hostAdded ? null : a.api.repo === undefined ? repo : a.api.repo
      const atGraphql = hostAdded ? null : a.api.repo === undefined ? named : a.api.repo
      const graphql = graphqlCall(a.api)
      // Which calls merge, by a GraphQL document or by REST, is mod-kit's one reading of them.
      const merges = apiMerges(a.api)
      if (graphql) {
        const said = graphqlWords(graphql, endpoint)
        for (const m of merges) if (m.by === 'graphql') out.push({ kind: 'merge', what: said(m.isRead ? 'merge a PR through the GitHub API' : 'call the GitHub API with a query that could not be read'), repo: atGraphql })
        if (doc !== null && mutationFields(doc).some(f => BRANCH_MUTATION.test(f))) out.push({ kind: 'push-default', what: said('write a branch through the GitHub API, which can be the default branch'), repo: atGraphql })
        if (doc !== null && mutationFields(doc).includes('rerequestCheckSuite')) out.push({ kind: 'rerun', what: said('ask for a check again through the GitHub API'), repo: atGraphql, rerun: API_REREQUESTED })
      }
      if (merges.some(m => m.by === 'rest')) out.push({ kind: 'merge', what: `merge through the GitHub API (${endpoint})`, repo: at })
      if (graphql !== 'sure' && method !== 'GET' && endpoint) {
        if (/\/dispatches\/?$/.test(pathOf(endpoint))) out.push({ kind: 'deploy', what: `start a workflow through the GitHub API (${endpoint})`, repo: at, start: apiStartOf(pathOf(endpoint)) })
        const rerun = apiRerunOf(a, endpoint)
        if (rerun) out.push({ ...rerun, repo: at })
        const ref = /\/git\/refs\/heads\/(.+?)\/?$/.exec(pathOf(endpoint))?.[1]
        const unread = unreadDefault(where)
        if (ref && defaultsOf(where).includes(ref)) out.push({ kind: 'push-default', what: `move ${ref} through the GitHub API`, repo: at })
        else if (ref && unread !== undefined) out.push({ kind: 'push-default', what: `move ${ref} through the GitHub API from a checkout whose default branch could not be read (${unread})`, repo: at })
        if ((method === 'PUT' || method === 'DELETE') && FILE_COMMIT.test(endpoint)) {
          const branch = a.api.input ? undefined : (a.api.fields.filter(f => f.startsWith('branch=')).pop()?.slice('branch='.length) ?? '')
          if (branch === undefined || /[$`]|^@/.test(branch)) out.push({ kind: 'push-default', what: 'commit a file through the GitHub API to a branch that could not be read, which can be the default branch', repo: at })
          else if (branch === '' || defaultsOf(where).includes(strip(branch))) out.push({ kind: 'push-default', what: `commit a file to ${branch ? strip(branch) : 'the default branch'} through the GitHub API`, repo: at })
          else if (unread !== undefined) out.push({ kind: 'push-default', what: `commit a file to ${branch} through the GitHub API from a checkout whose default branch could not be read (${unread})`, repo: at })
        }
      }
    }
  }
  const synced = syncCall(words)?.sub
  if (synced === 'pull') out.push({ kind: 'deploy', what: 'run claude-sync pull, which installs the config' })
  else if (synced !== undefined && SYNC_INSTALLS_OR_SENDS.has(synced)) out.push({ kind: 'deploy', what: `run claude-sync ${synced}, which installs or sends the config` })
  const database = databaseChange(words)
  const deploys = database ? undefined : deployWith(words)
  if (database) out.push({ kind: 'database', what: database })
  else if (deploys) out.push({ kind: 'deploy', what: deploys })
  else {
    const script = runnerScript(words)
    if (script) {
      const s = where.scripts
      if (s && 'unreadable' in s) out.push({ kind: 'deploy', what: `run the ${script} script, whose body could not be read (${s.unreadable})` })
      else if (s && Object.prototype.hasOwnProperty.call(s, script)) {
        const inner = bodyDeploys(s[script] as Cmd[])
        if (inner) out.push({ kind: 'deploy', what: `run the ${script} script, which would ${inner}` })
      }
    }
  }
  return out
}

/** How long a bedtime question waits for Dan before its repository is closed for the night. */
export const QUESTION_MS = 10 * 60_000
/** A merge there does not itself deploy: merge overnight, never deploy. */
export const MERGE_NO_DEPLOY = 'Merge, never deploy'
/** A merge there deploys, or Dan is not sure: the green PR waits for the morning, and nothing deploys. */
export const HOLD_MERGES = 'Hold merges, never deploy'
export const MAY_DEPLOY = 'Allowed to deploy'
export const REPO_ANSWERS = [MERGE_NO_DEPLOY, HOLD_MERGES, MAY_DEPLOY] as const

/** The bedtime question about a repository on neither list. */
export const repoQuestion = (repo: string) =>
  `Choose "${MERGE_NO_DEPLOY}" only if a merge there does not itself deploy. Overnight in ${repo}, what may Claude do?`

/**
 * A marker file's text (the preparing marker, the answers lock): who holds it, since when, and its
 * own nonce. `until`, where set, is the latest its holder can still be at work under it: before
 * then it is held whatever the session registry reads of its owner.
 */
export type Marker = { owner: string; at: number; nonce: string; until?: number }
export const markerText = (m: Marker) => JSON.stringify(m)
export const readMarker = (text: string): Marker | { unreadable: string } => {
  let j: unknown
  try {
    j = JSON.parse(text)
  } catch {
    return { unreadable: 'it is not JSON' }
  }
  const m = j as Partial<Marker> | null
  if (!m || typeof m.owner !== 'string' || typeof m.at !== 'number' || !Number.isFinite(m.at) || typeof m.nonce !== 'string') return { unreadable: 'it names no owner, time and nonce' }
  return { owner: m.owner, at: m.at, nonce: m.nonce, ...(typeof m.until === 'number' && Number.isFinite(m.until) ? { until: m.until } : {}) }
}

/** This Mac's own file (claude-config#1568), never sent between Macs. */
export const repoListPath = (home: string) => `${home.replace(/\/+$/, '')}/.claude/${REPO_LIST_FILE}`


/** This Mac's lists file with one bedtime answer added, or why it cannot be. */
export const addAnswer = (text: string | null, repo: string, answer: string): { text: string } | { why: string } => {
  if (!(REPO_ANSWERS as readonly string[]).includes(answer)) return { why: `the answer was none of the choices ("${answer}")` }
  const read = readRepoLists(text)
  if ('why' in read) return read
  if (isListed(read.lists, repo)) return { why: `${repo} is already listed` }
  const j = JSON.parse(text as string) as Record<string, unknown> & { mergeOnly: unknown[]; mayDeploy: unknown[] }
  if (answer === MERGE_NO_DEPLOY) j.mergeOnly.push({ repo, mergeDeploys: false })
  else if (answer === HOLD_MERGES) j.mergeOnly.push({ repo, mergeDeploys: true })
  else j.mayDeploy.push(repo)
  return { text: `${JSON.stringify(j, null, 2)}\n` }
}

/** A package.json's scripts from its text, each body as written (null when there is no file); the caller reads each body with mod-kit's reader. */
export const scriptsOf = (text: string | null): Record<string, string> | null | { unreadable: string } => {
  if (text === null) return null
  try {
    const s = (JSON.parse(text) as { scripts?: unknown }).scripts
    if (s === undefined) return {}
    if (!s || typeof s !== 'object' || Array.isArray(s)) return { unreadable: 'its scripts are not a record' }
    return Object.fromEntries(Object.entries(s).filter(([, v]) => typeof v === 'string')) as Record<string, string>
  } catch {
    return { unreadable: 'package.json is not JSON' }
  }
}

/** Where a command runs and what is read there: its default and current branch, its origin's owner/name, and its package scripts. */
export type Place = Where & { own: string | undefined }

/**
 * The folder each command runs in, as phase 3 (overnight.ts) and the #892 push hook follow it: the
 * session's folder, moved by each `cd` or `pushd` before it, kept apart inside a subshell, and by a
 * git command's own -C, each through phase 3's one resolver (`resolveDir`); a claude-sync command's
 * is the folder its script lives in, the clone it acts on (#1106). Null where it cannot be
 * followed (a variable, a pattern, `cd -`, `popd`), and where a git command names its repository
 * apart from any folder (--git-dir, --work-tree, GIT_DIR, GIT_WORK_TREE), which is a repository
 * that cannot be told (L75). `raw` is the call's text, read for GIT_DIR, GIT_WORK_TREE or
 * GIT_COMMON_DIR named anywhere but in front of the git command itself (#3398), and every caller
 * hands it over: left out, `export GIT_DIR=...` earlier in the call would read as no naming.
 */
export const dirsOf = (commands: Cmd[], cwd: string, home: string, raw: string): (string | null)[] => {
  let dir: string | null = cwd || null
  const stack: (string | null)[] = []
  const out: (string | null)[] = []
  const envNamed = gitEnvNamed(raw, commands)
  for (const c of commands) {
    const cmd = name(c.words[0])
    if (cmd === '(') stack.push(dir)
    else if (cmd === ')') dir = stack.length ? (stack.pop() as string | null) : dir
    else if (cmd === 'cd' || cmd === 'pushd') dir = resolveDir(c.words.slice(1).find(a => !a.startsWith('-') || a === '-'), dir, home)
    else if (cmd === 'popd') dir = null
    // claude-sync acts on the clone it lives in (its SYNC_REPO), whatever the folder it is run from
    // (#1106); a bare name is whichever copy PATH finds, which cannot be told.
    const sync = syncCall(c.words)
    if (sync) {
      out.push(!sync.unread && sync.script.includes('/') ? resolveDir(sync.script.replace(/\/[^/]*$/, '') || '/', dir, home) : null)
      continue
    }
    if (cmd === 'git') {
      // Where the command acts, from mod-kit's one reading of it (gitplace.ts, #3398): its -C moves
      // the folder, and a repository or a working folder named apart, by an option or by GIT_DIR
      // or GIT_WORK_TREE, is one no folder answers for. Until #3398 the two options were read from
      // the words here and the two variables not at all, so `GIT_DIR=/other/.git git push` was
      // judged by the branch of the folder it was typed in.
      // More than one -C is still not followed, and neither is any -C behind a cd that cannot be
      // followed, exactly as before: mod-kit now says where a chain leads (`place.runs`), and
      // placing it there is the right reading and a loosening, so it waits for Dan (the pull
      // request of #3398, "For Dan").
      // A word before the subcommand that only spells --git-dir or --work-tree (the value of the
      // option in front of it, or one with no value) closed this rule before #3398, which read the
      // words, and closes it still (`gitSpellsNaming`, the review of #3532).
      let here: string | null = null
      if (c.git && dir !== null && gitGlobals(c.words, c.git).filter(w => w === '-C').length <= 1 && !gitSpellsNaming(c.words, c.git))
        here = gitFolder(gitPlace(c.git, dir, (w, from) => resolveDir(w, from, home), envNamed))
      out.push(here)
      continue
    }
    out.push(dir)
  }
  return out
}

const carriesGh = (c: Cmd): boolean => c.gh !== undefined || name(c.words[0]) === 'gh'
export const needsOf = (commands: Cmd[]) => ({
  branch: commands.some(c => (c.git?.sub !== undefined && GIT_PUSHES.has(c.git.sub)) || carriesGh(c)),
  scripts: commands.some(c => runnerScript(c.words) !== undefined),
})

export const judgeNight = (
  night: unknown,
  commands: Cmd[],
  places: (Place | null)[],
  home?: string,
  raw?: string,
  session?: GhSession,
): NightRefusal | undefined => {
  const judged = [...judgedActs(night, commands, places, home, raw, session)]
  const reruns = judged.filter(j => heldRerun(j.act, j.policy)).length
  const refusalAt = ({ act, repo, policy, form, elsewhere }: (typeof judged)[number]): NightRefusal | undefined => {
    if (elsewhere) return refused(act, undefined, policy, elsewhere.why, elsewhere)
    const why = refusalOf(act, policy, form)
    if (why) return refused(act, repo, policy, why)
    const more = heldRerun(act, policy) ? notOnePlainRerun(reruns, raw) : undefined
    if (more) return refused(act, repo, policy, more, { next: ONE_RERUN, otherForm: true })
    const file = listedStart(act, policy)
    const unplain = file === undefined ? undefined : notOnePlainStart(file, raw)
    return unplain ? refused(act, repo, policy, unplain, { next: ONE_START, otherForm: true }) : undefined
  }
  let forFormAlone: NightRefusal | undefined
  for (const j of judged) {
    const refusal = refusalAt(j)
    if (refusal && !refusal.otherForm) return refusal
    forFormAlone ??= refusal
  }
  return forFormAlone
}

export type NightRefusal = { deny: string; what: string; repo?: string; why: string; otherForm?: true }
type Told = { next: string; otherForm: boolean }

export type GhSession = Pick<OvernightCall, 'ghRepo' | 'ghHost'>
type Elsewhere = Told & { why: string }

function elsewhereOf(act: Act, own: string | undefined, session: GhSession | undefined): Elsewhere | undefined {
  if (!session || (act.kind !== 'rerun' && act.start === undefined)) return undefined
  const host = otherHost(session)
  if (host !== undefined)
    return {
      why: `GH_HOST is set to ${host} in this session's environment, so gh goes to that host and which repository this reaches could not be told`,
      next: `Leave ${act.kind === 'rerun' ? 'the run as it is' : 'it unstarted'} and ${NOTE_UNSTARTED}`,
      otherForm: false,
    }
  if (act.repo !== undefined || session.ghRepo === undefined) return undefined
  if (session.ghRepo !== null && own !== undefined && key(session.ghRepo) === key(own)) return undefined
  return {
    why: `GH_REPO in this session's environment names ${session.ghRepo ?? 'a repository that could not be read'}, so gh would act there ${own === undefined ? 'and the repository of the folder this runs in could not be read' : `and not in ${own}, the repository of the folder this runs in`}`,
    next: 'Name the repository in the command (--repo <owner/name>, or the owner and name written out in a gh api path), which gh takes over GH_REPO, and send it again.',
    otherForm: true,
  }
}

const ONE_START =
  'Send the start as a call of its own on one line: gh workflow run <file> --ref <branch>, with --repo <owner/name> at most, nothing before it but cd <folder> &&, GH_TOKEN=$(gh auth token -u <account>) and rtk, and nothing after it but output redirections and one pipe into tail, head or cat. If it is still refused, leave it unstarted and write a note for the morning report saying what is waiting and why; carry on with other work.'

function listedStart(act: Act, policy: Policy): string | undefined {
  return policy.kind === 'merge-only' && act.kind === 'deploy' && act.start && 'file' in act.start ? act.start.file : undefined
}

function notOnePlainStart(file: string, raw: string | undefined): string | undefined {
  if (raw === undefined) return `the text of this call was not given to this reader, so whether it is one plain command starting ${file} is not known`
  return PLAIN_START.test(raw) ? undefined : `${file} is started overnight only where the whole call is one plain start command, and this call is not`
}

const ONE_RERUN =
  'Send the rerun as a call of its own on one line: gh run rerun <run id> --failed, or gh api with its path and flags as plain words, with nothing before it but cd <folder> &&, GH_TOKEN=$(gh auth token -u <account>) and rtk, and nothing after it but output redirections and one pipe into tail, head or cat.'
const ONCE = 'a run is rerun once a night'
const GAP = '[ \\t]'
const BARE = '[A-Za-z0-9_./:@,+=-]'
const INSIDE_QUOTES = '[A-Za-z0-9_./:@,+=?{} -]'
const PLAIN_PIECE = `(?:${BARE}|'${INSIDE_QUOTES}*'|"${INSIDE_QUOTES}*")`
const PLAIN_WORD = `(?!=)${PLAIN_PIECE}+`
const PLAIN_PATH = `(?![-=])(?:~\\/)?${PLAIN_PIECE}+`
const REDIRECTION = `(?:2>&1|[12]?>>?${GAP}*${PLAIN_PATH})`
const READER = `(?:tail|head|cat)(?:${GAP}+${PLAIN_WORD})*`
const IN_A_FOLDER = `^${GAP}*(?:cd${GAP}+${PLAIN_PATH}${GAP}*&&${GAP}*)?`
const WORDS_THEN_OUTPUT = `(?:${GAP}+${PLAIN_WORD})*(?:${GAP}+${REDIRECTION})*(?:${GAP}*\\|${GAP}*${READER}(?:${GAP}+${REDIRECTION})*)?${GAP}*\\n?$`
const ACCOUNT_TOKEN = `\\$\\(gh${GAP}+auth${GAP}+token${GAP}+(?:-u|--user)${GAP}+[A-Za-z0-9][A-Za-z0-9-]*\\)`
const TOKEN_SET = `GH_TOKEN=(?:[A-Za-z0-9_]+|${ACCOUNT_TOKEN}|"${ACCOUNT_TOKEN}")`
const AS_AN_ACCOUNT = `(?:${TOKEN_SET}${GAP}+)?(?:rtk${GAP}+)?`
const PLAIN_RERUN = new RegExp(`${IN_A_FOLDER}${AS_AN_ACCOUNT}gh${GAP}+(?:run${GAP}+rerun|api)${WORDS_THEN_OUTPUT}`)
export const plainRerunLine = (raw: string): boolean => PLAIN_RERUN.test(raw)
const PLAIN_START = new RegExp(`${IN_A_FOLDER}${AS_AN_ACCOUNT}gh${GAP}+workflow${GAP}+run${WORDS_THEN_OUTPUT}`)

function notOnePlainRerun(reruns: number, raw: string | undefined): string | undefined {
  if (reruns > 1) return `this call makes ${reruns} reruns, and ${ONCE}, which is kept only where a call makes one rerun`
  if (raw === undefined) return 'the text of this call was not given to this reader, so whether it is one plain rerun command is not known'
  return plainRerunLine(raw) ? undefined : `${ONCE}, which is kept only where the whole call is one plain rerun command, and this call is not`
}

function heldRerun(act: Act, policy: Policy): boolean {
  return act.kind === 'rerun' && policy.kind !== 'deploy'
}

const NOTE_UNSTARTED = 'write a note for the morning report saying what is waiting and why; carry on with other work.'
function runNext(act: Act, policy: Policy): Told | undefined {
  if (act.kind === 'rerun')
    return {
      next:
        policy.kind === 'closed' && !policy.repo
          ? 'Name the repository in the command (gh run rerun <run id> --failed --repo <owner/name>), from a folder this reader can follow, and send it again.'
          : 'Send it as gh run rerun <run id> --failed or gh run rerun --job <job id>, each id a number written out, so that GitHub can be asked what started the run.',
      otherForm: true,
    }
  if (act.kind !== 'deploy' || policy.kind !== 'merge-only' || !act.start) return undefined
  return 'unread' in act.start && unlistedStart(act.start, policy.nightWorkflows ?? []) === undefined
    ? { next: `Send it that way if ${REPO_LIST_FILE} lists the workflow for ${policy.repo}; otherwise leave it unstarted and ${NOTE_UNSTARTED}`, otherForm: (policy.nightWorkflows ?? []).length > 0 }
    : { next: `Leave it unstarted and ${NOTE_UNSTARTED}`, otherForm: false }
}

function refused(act: Act, repo: string | undefined, policy: Policy, why: string, instead?: Told): NightRefusal {
  const told = instead ?? runNext(act, policy)
  const next =
    told?.next ??
    (act.kind === 'database'
      ? 'Leave the database change unapplied and write a note for the morning report saying what is waiting and why; carry on with other work.'
      : needsPinnedForm(act, policy)
        ? 'Send it in one of those two forms; if it is still refused, leave the green PR open and write a note for the morning report saying what is waiting and why, and carry on with other work.'
        : `${act.rewrite ? `${act.rewrite} If it does merge, leave` : 'Leave'} the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work.`)
  return { what: act.what, ...(repo ? { repo } : {}), why, deny: `Blocked overnight: this would ${act.what}, and ${why}. ${next}`, ...(told?.otherForm ? { otherForm: true as const } : {}) }
}

export const judgeNightChange = (night: unknown, what: string, repo: string | undefined): NightRefusal | undefined => {
  const act: Act = { kind: 'database', what }
  const policy = policyOf(night, repo)
  const why = refusalOf(act, policy)
  return why ? refused(act, repo, policy, why) : undefined
}

function* judgedActs(
  night: unknown,
  commands: Cmd[],
  places: (Place | null)[],
  home?: string,
  raw?: string,
  session?: GhSession,
): Generator<{ command: Cmd; act: Act; repo: string | undefined; policy: Policy; form: PinnedForm | undefined; elsewhere?: Elsewhere }> {
  const unseen: Place = { defaultBranch: null, currentBranch: null, scripts: { unreadable: 'the folder it runs in could not be followed' }, own: undefined }
  for (let i = 0; i < commands.length; i++) {
    const command = commands[i] as Cmd
    const place = places[i] ?? unseen
    const form = pinnedFormOf(command, home, raw)
    for (const act of actsOf(command, place)) {
      const elsewhere = elsewhereOf(act, place.own, session)
      const repo = elsewhere || act.repo === null ? undefined : (act.repo ?? place.own)
      if (act.kind === 'rerun' && repo === undefined && !elsewhere && !rerunsHeldSomewhere(night)) continue
      yield { command, act, repo, policy: elsewhere ? { kind: 'closed', why: elsewhere.why } : policyOf(night, repo), form, ...(elsewhere ? { elsewhere } : {}) }
    }
  }
}

function rerunsHeldSomewhere(night: unknown): boolean {
  return !isNight(night) || Boolean(night.listWhy) || night.mergeOnly.length > 0 || night.closed.length > 0 || (night.waitOwners ?? []).length > 0
}

// A merge in a repository whose merge deploys and whose entry lets one run overnight: allowed, and
// only in a pinned form. A function declaration, so judgeNight above can call it.
function needsPinnedForm(act: Act, policy: Policy): boolean {
  return act.kind === 'merge' && deploysPinned(policy)
}

/**
 * Whether tonight's policy is the one a merge that deploys may run under: merge only, a merge there
 * deploys, and its entry says deployingMerge. The stop after a failed overnight deploy
 * (deploynight.ts) holds exactly these repositories and no other.
 */
export function deploysPinned(policy: Policy): boolean {
  return policy.kind === 'merge-only' && policy.mergeDeploys === true && policy.deployingMerge === DEPLOYING_MERGE
}

/** The checks that are the deploy in a repository where a merge that deploys may run overnight; none anywhere else. */
export function deployChecksOf(policy: Policy): string[] {
  return deploysPinned(policy) && policy.kind === 'merge-only' ? [...(policy.deployChecks ?? [])] : []
}

/** One merge a call would make where a merge deploys, in a form tonight's lists let through. */
export type PinnedMerge = { repo: string; form: PinnedForm; command: Cmd; checks: string[] }

/**
 * Every merge in a call that tonight's lists let through where a merge deploys, one per command,
 * read as judgeNight reads the call, `raw` included. Empty for a call with none, which is nearly every call.
 */
export const pinnedMergesOf = (night: unknown, commands: Cmd[], places: (Place | null)[], home?: string, raw?: string): PinnedMerge[] => {
  const out: PinnedMerge[] = []
  for (const { command, act, repo, policy, form } of judgedActs(night, commands, places, home, raw))
    if (repo && form && needsPinnedForm(act, policy) && !out.some(m => m.command === command)) out.push({ repo, form, command, checks: deployChecksOf(policy) })
  return out
}

export type NightAsk = { kind: 'workflow'; repo: string; file: string; ref: string } | { kind: 'rerun'; repo: string; tonight: string; run?: string; job?: string }

export const nightAsksOf = (night: unknown, commands: Cmd[], places: (Place | null)[], home?: string, raw?: string, session?: GhSession): NightAsk[] => {
  const out: NightAsk[] = []
  for (const { act, repo, policy } of judgedActs(night, commands, places, home, raw, session)) {
    if (!repo || policy.kind === 'deploy') continue
    if (policy.kind === 'merge-only' && act.kind === 'deploy' && act.start && 'file' in act.start && policy.nightWorkflows?.includes(act.start.file))
      out.push({ kind: 'workflow', repo, file: act.start.file, ref: act.start.ref })
    if (act.kind === 'rerun' && act.rerun && !('unread' in act.rerun)) out.push({ kind: 'rerun', repo, tonight: `${repo} ${policy.kind === 'merge-only' ? ONLY_MERGES : WAITS}`, ...act.rerun })
  }
  return out
}

/** Every repository closed tonight, as one sentence for /sleep's answer, or empty. */
export const closedSentence = (night: NightRepos): string => {
  if (night.listWhy) return ` Merging, deploying and database changes are off for every repository tonight: ${night.listWhy}.`
  if (!night.closed.length) return ''
  return ` No merge, no deploy and no database change tonight in ${night.closed.map(c => `${c.repo} (${c.why})`).join('; ')}.`
}

/**
 * Whether tonight's policy refuses an act, and the sentence saying why. `form` is the pinned form
 * of the command the act came from (`pinnedFormOf`); a caller that knows only the act leaves it
 * out, and is then refused wherever a pinned form is what the policy asks for.
 */
export const refusalOf = (act: Act, policy: Policy, form?: PinnedForm): string | undefined => {
  if (act.kind === 'push-default') return 'a direct push to a default branch is never made overnight; push a branch and open a PR'
  if (act.kind === 'rerun') return rerunRefusal(act, policy)
  if (policy.kind === 'closed') return `${policy.why}, so tonight it ${act.kind === 'database' ? 'applies no database change, as it ' : ''}neither merges nor deploys`
  if (act.kind === 'deploy' && policy.kind === 'merge-only') return act.start ? startRefusal(act.start, policy.repo, policy.nightWorkflows ?? []) : `${policy.repo} may merge overnight but never deploy`
  if (needsPinnedForm(act, policy))
    return form
      ? undefined
      : `a merge in ${policy.repo} deploys, so overnight it is merged only by the merge helper installed in ~/.claude, typed plainly (bash ~/.claude/hooks/lib/merge-when-ready.sh <number> and its flags but --log; nothing in front of bash but cd <folder> &&, the folder written in letters, digits and . _ - / with ~/ allowed at its start, or wholly in quotes where spaces are allowed and ~ is not; nothing after the flags but 2>&1, and no pipe, which hides how the helper ended), or as an admin merge pinned to its head commit (gh pr merge with --admin, --squash and --match-head-commit)`
  if (act.kind === 'merge' && policy.kind === 'merge-only' && policy.mergeDeploys === true) return `a merge in ${policy.repo} deploys, so it is never merged overnight`
  if (act.kind === 'merge' && policy.kind === 'merge-only' && policy.mergeDeploys !== false)
    return `whether a merge in ${policy.repo} deploys is not recorded in ${REPO_LIST_FILE}, so it is never merged overnight`
  return undefined
}

function unlistedStart(start: WorkflowStart, listed: string[]): string | undefined {
  const file = 'unread' in start ? start.named : start.file
  return file !== undefined && listed.length > 0 && !listed.includes(file) ? file : undefined
}

function startRefusal(start: WorkflowStart, repo: string, listed: string[]): string | undefined {
  const unlisted = unlistedStart(start, listed)
  if (unlisted !== undefined) return `${unlisted} is not among the workflows ${REPO_LIST_FILE} lets a sleeping session start in ${repo} (nightWorkflows: ${listed.join(', ')}), so it is not started overnight; whether it deploys was not read`
  if ('unread' in start)
    return `in ${repo}, which only merges overnight, a workflow is started only as gh workflow run <file> --ref <branch>, the file one ${REPO_LIST_FILE} lists for it and the branch one with an open pull request, and ${start.unread}`
  if (!listed.length) return `${REPO_LIST_FILE} lists no workflow a sleeping session may start in ${repo} (its entry has no nightWorkflows), so ${start.file} is not started overnight; whether it deploys was not read`
  return undefined
}

const ONLY_MERGES = 'only merges overnight'
const WAITS = 'neither merges nor deploys tonight'
const PR_STARTED = 'a run is rerun only if GitHub says a pull request started it'
function rerunRefusal(act: Act, policy: Policy): string | undefined {
  if (policy.kind === 'deploy') return undefined
  if (policy.kind === 'closed' && !policy.repo) return `${policy.why}, and where a repository may not deploy overnight ${PR_STARTED}`
  const named = act.rerun ?? { unread: 'which run it names could not be read' }
  if (!('unread' in named)) return undefined
  return policy.kind === 'merge-only'
    ? `${policy.repo} ${ONLY_MERGES}, where ${PR_STARTED}, and ${named.unread}`
    : `${policy.why}, so ${policy.repo} ${WAITS}, and a run is rerun there only if GitHub says a pull request started it, and ${named.unread}`
}
