// The watcher feature: what the guard would have held, written to the events file once a call has
// returned. It refuses nothing, asks nothing and changes no call: the call runs as it was sent, and
// everything here happens after its answer has gone back.
//
// What is judged is a call that by its shape can write a file: any tool but a known reader whose
// input names a path, and a command, by the files mod-kit reads its words as writing. A file is
// judged when it is in a git checkout, git does not ignore it, and it is neither a working file
// under the checkout's own .claude folder nor in the folder git keeps that checkout's HEAD in.
// After a git command that can change the working tree, or a command mod-kit reads as running a
// program whose writes no word names (an inline program, or a script or tool handed an argument),
// git status is read and the tracked changes not already judged are judged from it. A script
// handed no argument is read by mod-kit as running nothing, so what it changes is not seen here,
// and neither is a new file a script makes (#4206).
//
// The lines it writes: `would-have-held` (a change with no pass, a pass that ended, or a file a
// docs exemption does not cover), once a session for a subject, a reason and a tool;
// `unseen-change` (tracked changes with no pass, found by git status); `exemption-crossed`;
// `pass-ended` and the `merge-` lines for a pull request's merge; `branch-issues-unread` for a
// merge read while the branches this session read could not be; `not-judged` for a change on a
// reviewer's throwaway branch, once a session for each such branch; and `unjudged` for a call it
// could not judge, which is the guard's own failure and is also said to Dan, every time.
//
// Calls are judged one at a time, in the order they returned, so calls sent in one message leave
// what the same calls sent one after another would.

import type { EngineInterface, On } from 'claude-code'
import type { BiggerIsBetterWatch } from '../types/index.d.ts'
import { isReviewerBranch } from './agents.ts'
import { MOD, type OffersTool } from './feature.ts'
import { askAnyAccount } from './mod-kit/ghaccounts.ts'
import { watchesOnly } from './mod-kit/hold.ts'
import { errorText } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { isFields } from './offer-format-1.ts'
import { GIT_MS, changedLines, counted, endPasses, isDocs, passFor, stamped, subjectAt, subjectsRead, tidy, type Subject } from './passes.ts'
import { event, failed } from './records.ts'

// ---- What a call names ----

// The tools that only read. Any other tool whose input names a path is taken as able to write it.
const READS_ONLY: ReadonlySet<string> = new Set(['Read', 'Grep', 'Glob', 'LS', 'NotebookRead', 'LSP', 'Artifact', 'ArtifactData'])
const OWN_TOOLS = `mcp__${MOD}__`

/** The files a tool's input names: each text, or list of texts, under a top level key ending in `path` or `paths`. */
export const pathsOf = (input: Record<string, unknown>): string[] =>
  Object.entries(input).flatMap(([k, v]) => (!/paths?$/i.test(k) ? [] : typeof v === 'string' && v ? [v] : Array.isArray(v) ? v.filter((p): p is string => typeof p === 'string' && p.length > 0) : []))

/** The git subcommands that leave the working tree as it was, after which git status is not read. */
export const GIT_READS: ReadonlySet<string> = new Set([
  'status', 'log', 'diff', 'show', 'rev-parse', 'rev-list', 'ls-files', 'ls-tree', 'ls-remote', 'cat-file', 'blame', 'grep', 'fetch', 'remote', 'describe', 'for-each-ref', 'check-ignore', 'config', 'shortlog', 'reflog', 'add', 'commit', 'push', 'tag',
])

/** The file each line of `git status --porcelain` names, a rename by where it went. */
export const statusPaths = (porcelain: string): string[] =>
  porcelain
    .split('\n')
    .filter(l => l.length > 3)
    .map(l => l.slice(3))
    .map(p => (p.includes(' -> ') ? (p.split(' -> ').pop() ?? p) : p))
    .map(p => (p.startsWith('"') && p.endsWith('"') ? p.slice(1, -1) : p))

/** A pull request the guard was told is merging and found still open is asked about again no sooner than this. */
export const MERGE_ASK_AGAIN_MS = 60_000
const MERGE_WAIT_MS = 24 * 60 * 60 * 1000
const GH_MS = 20_000
const HELD_MAX = 500
const SEEN_MAX = 200
const WAITING_MAX = 10
const FILES_LOGGED = 5

// ---- What the watcher keeps for its session ----

// The declared state's own types, so a field kept here and not declared there does not compile.
type Watch = BiggerIsBetterWatch
type Waiting = Watch['waiting'][number]

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const watchRef = { plugin: 'bigger-is-better', key: 'watch' } as const
const texts = (v: unknown): string[] => (Array.isArray(v) ? v.filter((s): s is string => typeof s === 'string') : [])

const watchIn = (kept: unknown): Watch => {
  const x = isFields(kept) ? kept : {}
  const seen: Record<string, string[]> = {}
  if (isFields(x.seen)) for (const [k, v] of Object.entries(x.seen)) seen[k] = texts(v)
  const waiting = (Array.isArray(x.waiting) ? x.waiting : []).flatMap((w: unknown): Waiting[] =>
    isFields(w) && typeof w.root === 'string' && typeof w.pr === 'string' && typeof w.next === 'number' && typeof w.until === 'number' ? [{ root: w.root, args: texts(w.args), pr: w.pr, next: w.next, until: w.until }] : [],
  )
  return { held: texts(x.held), seen, waiting }
}

async function watchOf($: EngineInterface): Promise<Watch> {
  return watchIn((await $.state.get(watchRef)).value)
}
async function keepWatch($: EngineInterface, change: (w: Watch) => Watch): Promise<void> {
  const w = change(await watchOf($))
  await $.state.set(watchRef, { held: w.held.slice(-HELD_MAX), seen: w.seen, waiting: w.waiting.slice(-WAITING_MAX) })
}
async function sawFiles($: EngineInterface, subject: string, files: readonly string[]): Promise<void> {
  await keepWatch($, w => ({ ...w, seen: { ...w.seen, [subject]: [...new Set([...(w.seen[subject] ?? []), ...files])].slice(-SEEN_MAX) } }))
}

// ---- Judging one write ----

type Call = { tool: string; agent: string | null; began: number }

const msg = (err: unknown) => errorText(err, MOD)
// A failure's words for a line, where the failure itself may not read.
const readable = (err: unknown): string => {
  try {
    return msg(err)
  } catch {
    return 'a failure that could not be read'
  }
}
const within = (root: string, path: string) => (path === root ? '' : path.slice(root.length + 1))
// A checkout's own working files.
const working = (rel: string) => rel === '' || rel === '.claude' || rel.startsWith('.claude/')
// A file in the folder git keeps for itself, which is no file of the work.
const gits = (subject: Subject, path: string) => path === subject.git || path.startsWith(`${subject.git}/`)

// One would have held line, once a session for a subject, a reason and a tool.
async function wouldHold($: EngineInterface, call: Call, subject: Subject, file: string, why: 'no-pass' | 'pass-ended' | 'not-docs'): Promise<void> {
  const key = `${subject.key}\n${why}\n${call.tool}`
  if ((await watchOf($)).held.includes(key)) return
  await keepWatch($, w => ({ ...w, held: [...w.held, key] }))
  await event($, 'would-have-held', { subject: subject.key, tool: call.tool, file, why, agent: call.agent, ms: (await $.clock.now()) - call.began })
}

// A change on a reviewer's throwaway branch is not judged. Each such branch is written down once a
// session, so what went unjudged can be counted.
async function reviewerSeen($: EngineInterface, call: Call, subject: Subject, file: string): Promise<void> {
  const key = `${subject.key}\nreviewer-branch`
  if ((await watchOf($)).held.includes(key)) return
  await keepWatch($, w => ({ ...w, held: [...w.held, key] }))
  await event($, 'not-judged', { subject: subject.key, tool: call.tool, file, why: 'reviewer-branch', agent: call.agent })
}

// Whether git ignores a file. A tracked file is never ignored, whatever a pattern says.
async function ignored($: EngineInterface, root: string, path: string): Promise<boolean> {
  const r = await $.process.run(['git', '--no-optional-locks', '-C', root, 'check-ignore', '-q', '--', path], { timeoutMs: GIT_MS })
  if (r.exitCode === 0) return true
  if (r.exitCode === 1) return false
  throw new Error(`git could not say whether ${path} is ignored: ${r.stderr.trim().split('\n')[0] || `exit ${r.exitCode}`}`)
}

// The files of one checkout, judged against the pass they are written under. `lines` is what the
// call's own input says it changes, and null where it does not say.
async function judged($: EngineInterface, call: Call, subject: Subject, files: readonly string[], lines: number | null, fromStatus: boolean): Promise<void> {
  if (!files.length) return
  if (isReviewerBranch(subject.branch)) return reviewerSeen($, call, subject, files[0] as string)
  const found = await passFor($, subject)
  if ('none' in found) {
    if (fromStatus) await event($, 'unseen-change', { subject: subject.key, tool: call.tool, why: found.none, count: files.length, files: files.slice(0, FILES_LOGGED), agent: call.agent })
    else await wouldHold($, call, subject, files[0] as string, found.none)
  } else {
    if (found.pass.exempt?.reason === 'notes or docs only') {
      const other = files.find(f => !isDocs(f))
      if (other !== undefined) await wouldHold($, call, subject, other, 'not-docs')
    }
    for (const f of files) await counted($, found, f, lines)
    await stamped($, found)
  }
  await sawFiles($, subject.key, files)
}

// Each named path placed in its checkout, and the judged ones grouped by subject.
async function judgedPaths($: EngineInterface, call: Call, paths: readonly string[], lines: number | null): Promise<void> {
  const by = new Map<string, { subject: Subject; files: string[] }>()
  for (const path of [...new Set(paths.map(tidy))]) {
    const subject = await subjectAt($, path)
    if (subject === null) continue
    const rel = within(subject.root, path)
    if (working(rel) || gits(subject, path) || (await ignored($, subject.root, path))) continue
    const group = by.get(subject.key) ?? { subject, files: [] }
    group.files.push(rel)
    by.set(subject.key, group)
  }
  for (const g of by.values()) await judged($, call, g.subject, g.files, lines, false)
}

// The tracked changes of the checkout `dir` is in that no named write accounted for.
async function judgedStatus($: EngineInterface, call: Call, dir: string): Promise<void> {
  const subject = await subjectAt($, dir)
  if (subject === null) return
  const r = await $.process.run(['git', '--no-optional-locks', '-C', subject.root, 'status', '--porcelain', '--untracked-files=no'], { timeoutMs: GIT_MS })
  if (r.exitCode !== 0) throw new Error(`git could not read the status of ${subject.root}: ${r.stderr.trim().split('\n')[0] || `exit ${r.exitCode}`}`)
  const seen = new Set((await watchOf($)).seen[subject.key] ?? [])
  await judged($, call, subject, statusPaths(r.stdout).filter(f => !working(f) && !seen.has(f)), null, true)
}

// ---- A pull request's merge ----

export type MergeCommand = { positionals: string[]; named?: string | null; unreadable: boolean }

/**
 * The guard's one reader of whether a command merges a pull request: one command `pipeline` gave,
 * read as the merge it runs, through the merge helper or as gh itself, or undefined for any other.
 * The folder the merge runs in is that command's own `folder`.
 */
export async function mergeOf($: EngineInterface, c: Parameters<EngineInterface['modkit']['mergeHelper']>[0]): Promise<MergeCommand | undefined> {
  const gh = (await $.modkit.mergeHelper(c)) ?? (await $.modkit.gh({ words: c.words }))
  return gh !== undefined && gh.sub === 'pr' && gh.act === 'merge' ? gh : undefined
}

/** The repository a checkout's origin is, as owner/name in lower case; null where it has none. */
export async function originOf($: EngineInterface, root: string): Promise<string | null> {
  const r = await $.process.run(['git', '--no-optional-locks', '-C', root, 'remote', 'get-url', 'origin'], { timeoutMs: GIT_MS })
  if (r.exitCode !== 0) return null
  return (await $.modkit.repo({ root, remote: r.stdout.trim() })).github?.toLowerCase() ?? null
}

// What gh says of a pull request, and the passes ended when it has merged. It answers whether the
// pull request is still open, so the caller asks again later.
async function mergeRead($: EngineInterface, root: string, args: string[], pr: string): Promise<'open' | 'done'> {
  const r = await askAnyAccount((argv, env) => $.process.run(argv, { cwd: root, timeoutMs: GH_MS, ...(env ? { env } : {}) }), args)
  if ('failures' in r) {
    const why = r.failures[0]?.stderr.trim().split('\n')[0] || 'gh gave no reason'
    await event($, 'merge-unread', { why: 'gh-failed', pr, error: why })
    await failed($, `read whether pull request ${pr} merged`, 'a pass for its branch still passes', new Error(why))
    return 'done'
  }
  const x: unknown = JSON.parse(r.stdout)
  if (!isFields(x) || typeof x.number !== 'number' || typeof x.state !== 'string' || typeof x.headRefName !== 'string') throw new Error(`gh's answer for pull request ${pr} does not read as one`)
  if (x.state === 'OPEN') return 'open'
  if (x.state !== 'MERGED') {
    await event($, 'merge-unread', { why: 'not-merged', pr: x.number, state: x.state })
    return 'done'
  }
  const b = await $.modkit.branch({ path: root })
  if (b === null || b.main === null) throw new Error(`git could not say which repository ${root} is a checkout of`)
  const main = b.main
  // The issues the pull request closes, and those its branch names where this session read that branch.
  const closes = (Array.isArray(x.closingIssuesReferences) ? x.closingIssuesReferences : []).flatMap((i: unknown) => (isFields(i) && typeof i.number === 'number' && Number.isInteger(i.number) && i.number > 0 ? [i.number] : []))
  const read = await subjectsRead($)
  const named = 'unread' in read ? [] : read.subjects.filter(s => s.main === main && s.branch === x.headRefName).flatMap(s => s.issues)
  const issues = [...new Set([...closes, ...named])]
  const ended = await endPasses($, main, x.headRefName, issues, x.number)
  await event($, 'merge-seen', { pr: x.number, branch: x.headRefName, issues, ended: ended.length })
  // No branch read by this session and the branches not being readable end the same passes, so the second is said.
  if ('unread' in read) {
    await event($, 'branch-issues-unread', { pr: x.number, branch: x.headRefName, error: readable(read.unread) })
    await failed($, `read which issues the branch of pull request ${x.number} names`, 'a pass for an issue that branch names and the pull request does not close still passes', read.unread)
  }
  return 'done'
}

async function mergeSeen($: EngineInterface, cwd: string, gh: MergeCommand): Promise<void> {
  const pr = gh.positionals[0] ?? 'of this branch'
  const root = await $.modkit.workingTree({ path: cwd })
  if (!root || gh.unreadable || gh.named === null) {
    await event($, 'merge-unread', { why: !root ? 'no-checkout' : 'unreadable-command', pr })
    return
  }
  if (gh.named !== undefined && gh.named.toLowerCase() !== (await originOf($, root))) {
    await event($, 'merge-unread', { why: 'another-repository', pr, named: gh.named })
    return
  }
  const args = ['pr', 'view', ...(gh.positionals[0] !== undefined ? [gh.positionals[0]] : []), ...(gh.named !== undefined ? ['--repo', gh.named] : []), '--json', 'number,state,headRefName,closingIssuesReferences']
  if ((await mergeRead($, root, args, pr)) !== 'open') return
  const now = await $.clock.now()
  await keepWatch($, w => ({ ...w, waiting: [...w.waiting.filter(x => !(x.root === root && x.pr === pr)), { root, args, pr, next: now + MERGE_ASK_AGAIN_MS, until: now + MERGE_WAIT_MS }] }))
  await event($, 'merge-waiting', { pr })
}

// The pull requests found open after their merge command, asked about again where one is due.
async function waitingRead($: EngineInterface): Promise<void> {
  const now = await $.clock.now()
  const due = (await watchOf($)).waiting.filter(w => now >= w.next)
  for (const w of due) {
    const open = now < w.until && (await mergeRead($, w.root, w.args, w.pr)) === 'open'
    await keepWatch($, k => ({ ...k, waiting: [...k.waiting.filter(x => !(x.root === w.root && x.pr === w.pr)), ...(open ? [{ ...w, next: now + MERGE_ASK_AGAIN_MS }] : [])] }))
  }
}

// ---- One call, once it has returned ----

async function watchedCommand($: EngineInterface, call: Call, command: string, cwd: string): Promise<void> {
  const home = (await $.env.get('HOME')) ?? ''
  const w = await $.modkit.writes({ command, cwd, home })
  const named = [...w.files, ...w.changes, ...(w.byGit ?? [])].flatMap(f => (f.path !== undefined ? [f.path] : []))
  await judgedPaths($, call, named, null)
  const dirs = new Set<string>(w.unnamed.length > 0 || (w.runs ?? []).length > 0 ? [cwd] : [])
  const merges: { gh: MergeCommand; folder: string }[] = []
  for (const c of await $.modkit.pipeline({ command, cwd, home })) {
    const git = await $.modkit.git({ words: c.words, ...(c.env !== undefined ? { env: c.env } : {}) })
    if (git !== undefined && git.sub !== undefined && !GIT_READS.has(git.sub)) dirs.add(git.dir === undefined ? cwd : git.dir.startsWith('/') ? git.dir : `${cwd}/${git.dir}`)
    const gh = await mergeOf($, c)
    // A merge is read in the folder its own command runs in, which a cd ahead of it can move.
    if (gh !== undefined) merges.push({ gh, folder: c.folder ?? cwd })
  }
  for (const dir of dirs) await judgedStatus($, call, dir)
  for (const m of merges) await mergeSeen($, m.folder, m.gh)
  await waitingRead($)
}

type Began = { ms: number } | { err: unknown }

// Never throws: a call the watcher cannot judge is the guard's own failure, logged and said.
async function watched($: EngineInterface, tool: string, input: Record<string, unknown>, agent: string | null, began: Promise<Began>): Promise<void> {
  try {
    const at = await began
    if ('err' in at) throw at.err
    const call: Call = { tool, agent, began: at.ms }
    const cwd = await $.session.cwd()
    if (tool === 'Bash') {
      if (typeof input.command === 'string' && input.command.trim()) await watchedCommand($, call, input.command, cwd)
      return
    }
    await judgedPaths($, call, pathsOf(input).map(p => (p.startsWith('/') ? p : `${cwd}/${p}`)), changedLines(tool, input))
  } catch (err) {
    await event($, 'unjudged', { tool, agent, error: readable(err) })
    await failed($, `judge ${/^[aeiou]/i.test(tool) ? 'an' : 'a'} ${tool} call it watched`, 'whether that change had a pass is not known, and nothing was held', err)
  }
}

// Watched calls are judged one after another, in the order they returned. What the watcher keeps
// is read, changed and written back across awaits with no version check, so two calls judged side
// by side would each write over what the other kept. One chain is enough while what a session
// keeps in $.state is its own process's memory, which no other process reads or writes.
let judging: Promise<void> = Promise.resolve()

/** `next`, run once `prev` has ended, whichever way it ended: a link that rejects does not stop the one behind it. */
export const behind = <T>(prev: Promise<unknown>, next: () => Promise<T>): Promise<T> => prev.then(next, next)

/** The watcher feature: one hook that hears every call and, once a call that can write has returned, logs what the guard would have held. */
export const watcher = (on: On, _tool: OffersTool) => {
  on('tool.call', async ($, e, next) => {
    const r = await next(e)
    const x = e as unknown as Record<string, unknown>
    const tool = typeof x.tool === 'string' ? x.tool : ''
    if (r.deny !== undefined || tool.startsWith(OWN_TOOLS) || READS_ONLY.has(tool)) return r
    const input = toolArgs(x)
    if (tool !== 'Bash' && pathsOf(input).length === 0) return r
    const agent = typeof x.agentId === 'string' ? x.agentId : null
    $.clock.after(0, () => {
      // The clock is read here, ahead of the wait behind the calls before this one, so a line's `ms` counts that wait.
      const began = $.clock.now().then(
        (ms): Began => ({ ms }),
        (err: unknown): Began => ({ err }),
      )
      judging = behind(judging, () => watched($, tool, input, agent, began))
    })
    return r
  }).catch(watchesOnly)
}
