// The watcher feature: what the guard would have held, written to the events file once a call has
// returned. It refuses nothing, asks nothing and changes no call: the call runs as it was sent, and
// everything here happens after its answer has gone back. The refusal ahead of a call is
// first-change.ts's, which judges with what this module exports (`placedPaths`, `verdictOn`), so
// the two cannot judge one change two ways. That feature's hook is the mod's one hook on every
// call, and hands each answered call to `heard` here.
//
// What is judged is a call that by its shape can write a file: any tool but a known reader whose
// input names a path, and a command, by the files mod-kit reads its words as writing. A file is
// judged when it is in a git checkout, git does not ignore it, and it is neither a working file
// under the checkout's own .claude folder nor in the folder git keeps that checkout's HEAD in.
// After a command that may have changed a file no word of it names (unseen.ts says which: a git
// command that can change the working tree, and any command mod-kit's write reader does not read
// as only reading), git status is read in the checkout it ran in, new files included, and what
// it lists that no named write and no earlier reading accounted for is judged from it. What the
// first reading of a checkout lists is judged whole, whichever command left it there. A command
// behind a cd mod-kit could not follow is read in no checkout, and is logged `unjudged`.
//
// The lines it writes: `would-have-held` (a change with no pass, a pass that ended, or a file a
// docs exemption does not cover), once a session for a subject, a reason and a tool;
// `unseen-change` (changed and new files with no pass, found by git status); `exemption-crossed`;
// `pass-ended` and the `merge-` lines for a pull request's merge; `branch-issues-unread` for a
// merge read while the branches this session read could not be; `not-judged` for a change the
// guard judges nowhere (`NotJudged` lists why), once a session for each subject and reason; and
// `unjudged` for a call it could not judge, which is the guard's own failure and is also said to
// Dan, every time. A call the hook ahead of it could not judge and this module then could gets
// that line with `when: ahead`, and is said the same way. On a
// Claude Code too old for the guard each call still gets its `unjudged` line, and Dan is told
// once a session, with one `too-old` line beside that telling.
//
// Calls are judged one at a time, in the order they returned, so calls sent in one message leave
// what the same calls sent one after another would.
//
// A call is judged from a timer, and a process that ends first never fires it. So the end of a
// session, and the end of a turn with nobody at the prompt, start the judgment of every call still
// waiting themselves and wait for the judgments under way, for a limit of their own. A call is
// judged once whichever of the two starts it. One still unjudged when the wait runs out gets an
// `unjudged` line naming it (`why: end-wait-ran-out`, with the tool, the call's id, which end it
// was and how long it waited) and Dan is told. A program the guard's runner starts for such a
// judgment during the wait is stopped when the wait runs out, or not started after it, and leaves a
// `program-cut-off` line; the judgment then starts no further program, and finishes only where it
// needs none. An end with no call waiting asks
// and waits on nothing. A session killed outright is heard by no hook, and its last calls leave no
// line.

import type { EngineInterface, On } from 'claude-code'
import type { BiggerIsBetterWatch } from '../types/index.d.ts'
import { isReviewerBranch } from './agents.ts'
import { MOD, type OffersTool } from './feature.ts'
import { apiMerges } from './mod-kit/apimerge.ts'
import { askAnyAccount } from './mod-kit/ghaccounts.ts'
import { errorText } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { isFields } from './offer-format-4.ts'
import { GIT_MS, base, changedLines, counted, endPasses, isDocs, iso, passFor, sha256, stamped, subjectAt, subjectsRead, tidy, type Pass, type Subject } from './passes.ts'
import { event, headlessOf } from './records.ts'
import type { Until } from './programs.ts'
import { fault, ran, step } from './step.ts'
import { LISTED_MAX, keepListed, listedOf, readsAfter, statusFiles, statusRun } from './unseen.ts'
import { reads } from './settled.ts'
import { readAt, setAt } from './versions.ts'

// ---- What a call names ----

// The tools that only read. Any other tool whose input names a path is taken as able to write it.
const READS_ONLY: ReadonlySet<string> = new Set(['Read', 'Grep', 'Glob', 'LS', 'NotebookRead', 'LSP', 'Artifact', 'ArtifactData'])
const OWN_TOOLS = `mcp__${MOD}__`

/** The files a tool's input names: each text, or list of texts, under a top level key ending in `path` or `paths`. */
export const pathsOf = (input: Record<string, unknown>): string[] =>
  Object.entries(input).flatMap(([k, v]) => (!/paths?$/i.test(k) ? [] : typeof v === 'string' && v ? [v] : Array.isArray(v) ? v.filter((p): p is string => typeof p === 'string' && p.length > 0) : []))

/** A pull request the guard was told is merging and found still open is asked about again no sooner than this. */
export const MERGE_ASK_AGAIN_MS = 60_000
const MERGE_WAIT_MS = 24 * 60 * 60 * 1000
const GH_MS = 20_000
const HELD_MAX = 500
const SEEN_MAX = 200
const WAITING_MAX = 10
const FILES_LOGGED = 5
const GIT_SAID_MAX = 160

// ---- What the watcher keeps for its session ----

// The declared state's own types, so a field kept here and not declared there does not compile.
type Watch = BiggerIsBetterWatch
type Waiting = Watch['waiting'][number]

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const watchRef = { plugin: 'bigger-is-better', key: 'watch' } as const
const texts = (v: unknown): string[] => (Array.isArray(v) ? v.filter((s): s is string => typeof s === 'string') : [])
// A repository as gh is handed one after --repo, and a main working tree as an absolute path.
const isRepo = (v: unknown): v is string => typeof v === 'string' && /^[A-Za-z0-9_.][A-Za-z0-9_.-]*\/[A-Za-z0-9_.][A-Za-z0-9_.-]*$/.test(v)
const isMain = (v: unknown): v is string => typeof v === 'string' && v.startsWith('/')

const watchIn = (kept: unknown): Watch => {
  const x = isFields(kept) ? kept : {}
  const seen: Record<string, string[]> = {}
  if (isFields(x.seen)) for (const [k, v] of Object.entries(x.seen)) seen[k] = texts(v)
  const waiting = (Array.isArray(x.waiting) ? x.waiting : []).flatMap((w: unknown): Waiting[] =>
    isFields(w) && typeof w.root === 'string' && typeof w.pr === 'string' && typeof w.next === 'number' && typeof w.until === 'number'
      ? [{ root: w.root, args: texts(w.args), pr: w.pr, next: w.next, until: w.until, ...(isRepo(w.repo) ? { repo: w.repo } : {}), ...(isMain(w.main) ? { main: w.main } : {}) }]
      : [],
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

type Call = { tool: string; id: string | null; agent: string | null; began: number }

const msg = (err: unknown) => errorText(err, MOD)
/** The article a tool's name takes in a line said to Dan. */
export const a = (tool: string): string => (/^[aeiou]/i.test(tool) ? 'an' : 'a')
// A failure's words for a line, where the failure itself may not read.
export const readable = (err: unknown): string => {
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

// ---- Where a change is judged, and where it is not ----

/**
 * Why a change is judged nowhere, ahead of its call or after it:
 *
 *   reviewer-branch        its branch is a reviewer's
 *   scratch-repository     its repository's main working tree is under a system temp folder
 *   worktree-on-no-branch  an agent made it with no pass in a linked worktree on no branch
 */
export type NotJudged = 'reviewer-branch' | 'scratch-repository' | 'worktree-on-no-branch'

const TEMP = /^(?:\/private)?\/(?:tmp|var\/tmp|var\/folders\/[^/]+\/[^/]+\/T)(?:\/|$)/
/** Whether a folder is under a system temp folder, which is where Claude Code keeps a session's scratchpad too. */
export const inTemp = (path: string): boolean => TEMP.test(path)

// ---- A checkout an agent's change was let through in on no branch ----
//
// A change let through as `worktree-on-no-branch` is built under no pass, so the worktree it was
// made in is kept in the store, under its root and with when git made it: the hook ahead of a
// call refuses a push from there while the checkout has no pass (first-change.ts), whichever
// branch it has been put on since and whichever session pushes. The record is of that worktree
// and not of its folder: one made again at the same path was made at another time, so the record
// of the first is not read as its own, and is written over when a change is let through in it.

const BUILT_PREFIX = 'built-on-no-branch:'
const builtKey = async (root: string): Promise<string> => `${BUILT_PREFIX}${await sha256(root)}`
reads('built', (_key, kept) => (isFields(kept) && typeof kept.root === 'string' && kept.root.startsWith('/') ? { root: kept.root } : undefined))

// When git made the linked worktree of `subject`, in whole milliseconds. git writes `commondir`
// into a worktree's own folder once, as it makes the worktree, and removes that folder with it
// (tests/measured-4185-worktree-made.txt), so the file's time stands for the worktree's life and
// differs for one made again at the same path. Throws where the file cannot be looked up.
async function madeAt($: EngineInterface, subject: Subject): Promise<number> {
  const file = `${subject.git}/commondir`
  let made: number
  try {
    made = Math.floor((await $.fs.stat(file)).mtimeMs)
  } catch (err) {
    throw new Error(`the guard could not read when git made the worktree ${base(subject.root)} (${file}): ${readable(err)}`)
  }
  if (!Number.isFinite(made) || made <= 0) throw new Error(`the guard could not read when git made the worktree ${base(subject.root)}: ${file} has no time it was written`)
  return made
}

/**
 * Whether an agent's change was let through with no pass in the worktree of `subject` while it was
 * a linked worktree on no branch: a record under its root that was kept of this worktree, and not
 * of one that stood at the same path before. Throws where the store fails, or where a record is
 * kept and when git made this worktree cannot be read.
 */
export async function builtOnNoBranch($: EngineInterface, subject: Subject): Promise<boolean> {
  const held = (await readAt($, await builtKey(subject.root))).value
  return isFields(held) && held.made === (await madeAt($, subject))
}

/**
 * Keeps that `agent`'s change was let through with no pass in the checkout of `subject`, a linked
 * worktree on no branch, once for the worktree. Never throws: a mark that cannot be kept is said,
 * and a push from there is then refused only while the checkout is still on no branch.
 */
export async function keepBuiltOnNoBranch($: EngineInterface, subject: Subject, agent: string | null): Promise<void> {
  await step($, `keep that a change was let through with no pass in ${base(subject.root)}`, 'a push from there is refused only while it is still on no branch', async () => {
    const made = await madeAt($, subject)
    const key = await builtKey(subject.root)
    const held = await readAt($, key)
    if (isFields(held.value) && held.value.made === made) return
    // A write another call landed first kept the same fact.
    await setAt($, key, { v: 1, root: subject.root, main: subject.main, made, at: iso(await $.clock.now()), session: await $.session.id(), agent }, held.version)
  })
}

// A change judged nowhere is written down once a session for its subject and reason, so what went
// unjudged can be counted.
async function unjudgedSeen($: EngineInterface, call: Call, subject: Subject, file: string, why: NotJudged): Promise<void> {
  // A change git status found is let through here alone, so its checkout is kept here too, at
  // each one let through: a worktree made again at the same path has the subject of the first.
  if (why === 'worktree-on-no-branch') await keepBuiltOnNoBranch($, subject, call.agent)
  const key = `${subject.key}\n${why}`
  if ((await watchOf($)).held.includes(key)) return
  await keepWatch($, w => ({ ...w, held: [...w.held, key] }))
  await event($, 'not-judged', { subject: subject.key, tool: call.tool, file, why, agent: call.agent })
}

// Whether git ignores a file. A tracked file is never ignored, whatever a pattern says.
async function ignored($: EngineInterface, root: string, path: string, until: () => Until | undefined): Promise<boolean> {
  const r = await ran($, ['git', '--no-optional-locks', '-C', root, 'check-ignore', '-q', '--', path], { timeoutMs: GIT_MS, until: until() })
  if (r.exitCode === 0) return true
  if (r.exitCode === 1) return false
  throw new Error(`git could not say whether ${path} is ignored: ${r.stderr.trim().split('\n')[0] || `exit ${r.exitCode}`}`)
}

/** The files of one checkout a call names, each as its path from the checkout's root. */
export type Placed = { subject: Subject; files: string[] }

/**
 * Each named path placed in its checkout, and the judged ones grouped by subject: a file in a git
 * checkout that git does not ignore, and that is neither a working file under the checkout's own
 * .claude folder nor in the folder git keeps for itself. It throws when a checkout cannot be read,
 * which is the guard's own failure and never a verdict. `until` is read as git is asked.
 */
export async function placedPaths($: EngineInterface, paths: readonly string[], until: () => Until | undefined = () => undefined): Promise<Placed[]> {
  const by = new Map<string, Placed>()
  for (const path of [...new Set(paths.map(tidy))]) {
    const subject = await subjectAt($, path, until)
    if (subject === null) continue
    const rel = within(subject.root, path)
    if (working(rel) || gits(subject, path) || (await ignored($, subject.root, path, until))) continue
    const group = by.get(subject.key) ?? { subject, files: [] }
    group.files.push(rel)
    by.set(subject.key, group)
  }
  return [...by.values()]
}

/** What the guard makes of a change: judged nowhere, under no pass, or under a pass, with the first file a notes or docs exemption does not cover as `notDocs`. */
export type Verdict = { notJudged: NotJudged } | { none: 'no-pass' | 'pass-ended' } | { pass: Pass; key: string; notDocs?: string }

/**
 * The one judgment of the files of a checkout that `agent` (null for the main session) changes:
 * the hook ahead of a call refuses on it and the watcher logs from it. It reads what `passFor`
 * reads, writes nothing, and throws what that throws.
 */
export async function verdictOn($: EngineInterface, placed: Placed, agent: string | null): Promise<Verdict> {
  const { subject, files } = placed
  if (isReviewerBranch(subject.branch)) return { notJudged: 'reviewer-branch' }
  if (inTemp(subject.main)) return { notJudged: 'scratch-repository' }
  const found = await passFor($, subject, agent)
  // A pass the agent holds is read first, so a builder on no branch still builds under its claim.
  if ('none' in found) return agent !== null && subject.branch === null && subject.root !== subject.main ? { notJudged: 'worktree-on-no-branch' } : found
  const notDocs = found.pass.exempt?.reason === 'notes or docs only' ? files.find(f => !isDocs(f)) : undefined
  return { ...found, ...(notDocs !== undefined ? { notDocs } : {}) }
}

// The files of one checkout, judged against the pass they are written under. `lines` is what the
// call's own input says it changes, and null where it does not say. `status` is set where git
// status found the files: how many of them are new, and whether it is the subject's first reading.
async function judged($: EngineInterface, call: Call, subject: Subject, files: readonly string[], lines: number | null, status: { made: number; first: boolean } | null): Promise<void> {
  if (!files.length) return
  const v = await verdictOn($, { subject, files: [...files] }, call.agent)
  if ('notJudged' in v) return unjudgedSeen($, call, subject, files[0] as string, v.notJudged)
  if ('none' in v) {
    if (status !== null)
      await event($, 'unseen-change', { subject: subject.key, tool: call.tool, why: v.none, count: files.length, made: status.made, first: status.first, files: files.slice(0, FILES_LOGGED), agent: call.agent, ms: (await $.clock.now()) - call.began })
    else await wouldHold($, call, subject, files[0] as string, v.none)
  } else {
    if (v.notDocs !== undefined) await wouldHold($, call, subject, v.notDocs, 'not-docs')
    // An exemption that has been crossed counts no further file.
    for (const f of files) if (await counted($, v, f, lines)) break
    await stamped($, v)
  }
  await sawFiles($, subject.key, files)
}

// Each named path placed in its checkout, and the judged ones grouped by subject.
async function judgedPaths($: EngineInterface, call: Call, paths: readonly string[], lines: number | null): Promise<void> {
  for (const g of await placedPaths($, paths, untilNow)) await judged($, call, g.subject, g.files, lines, null)
}

// What git status lists in a checkout that neither a named write nor the reading before it
// accounted for. A listing that is not whole is never kept: taken as what the checkout holds, it
// would let the files it left out read as new at the next reading, or as seen.
async function judgedStatus($: EngineInterface, call: Call, subject: Subject): Promise<void> {
  const r = await statusRun($, subject.root, GIT_MS, (argv, init) => ran($, argv, { ...init, until: untilNow() }))
  if (r.exitCode !== 0) throw new Error(`git could not read the status of ${subject.root}: ${r.stderr.trim().split('\n')[0]?.slice(0, GIT_SAID_MAX) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error(`git's list of changed and new files in ${subject.root} was more than could be read whole, so none of them was taken as seen: have git ignore what is generated there`)
  const now = statusFiles(r.stdout).filter(f => !working(f.path))
  if (now.length > LISTED_MAX) throw new Error(`git lists ${now.length} files as changed or new in ${subject.root}, more than the ${LISTED_MAX} the guard follows, so none of them was taken as seen: have git ignore what is generated there`)
  const before = await listedOf($, subject.key)
  const known = new Set([...((await watchOf($)).seen[subject.key] ?? []), ...(before ?? [])])
  const fresh = now.filter(f => !known.has(f.path))
  await judged($, call, subject, fresh.map(f => f.path), null, { made: fresh.filter(f => f.isNew).length, first: before === null })
  await keepListed($, subject.key, now.map(f => f.path))
}

// ---- A pull request's merge ----

/**
 * A merge a command runs, as gh reads its words: the pull request it names first among
 * `positionals`, and the repository it names (undefined for none, so the folder's; null for one
 * that cannot be read). `api` is there for a merge sent through GitHub's API that names no pull
 * request by number: a GraphQL document, which names one by an id and says nothing of its
 * repository, one that cannot be read, or a merge of one branch into another, whose `head` is the
 * branch it merges in where its words give one. `filled` is there for a gh command that only may
 * be a merge: the word the shell fills in where `pr` or `merge` would stand.
 */
export type MergeCommand = { positionals: string[]; named?: string | null; unreadable: boolean; api?: 'graphql' | 'graphql-unread' | 'branches'; head?: string; filled?: string }

/** Whether the shell fills a word in: it holds a variable or a substitution. */
export const expands = (word: string): boolean => /[$`]/.test(word)

type Gh = NonNullable<Awaited<ReturnType<EngineInterface['modkit']['gh']>>>

// A `gh api` call read as the merge it sends, by mod-kit's one reading of those. Its repository is
// the one its address names, else the one the command names. A document the shell fills in whole
// may be a merge of a job's pull request, so it is read as one that cannot be read.
const apiMergeOf = (gh: Gh): MergeCommand | undefined => {
  if (gh.api === undefined) return undefined
  const merges = apiMerges(gh.api, { filledMayMerge: true })
  if (!merges.length) return undefined
  if (gh.unreadable) return { positionals: [], named: null, unreadable: true }
  const pull = merges.flatMap(m => (m.by === 'rest' && m.pull !== undefined ? [m.pull] : []))[0]
  const named = gh.api.repo === undefined ? gh.named : gh.api.repo
  const placed = named === undefined ? {} : { named }
  if (pull !== undefined) return { positionals: [pull], ...placed, unreadable: false }
  const document = merges.find(m => m.by === 'graphql')
  if (document === undefined) {
    // The last head field is the one gh sends. One the shell fills in, one gh reads from a file
    // (@) and a body sent whole give no branch in the command's words.
    const head = gh.api.input ? undefined : gh.api.fields.flatMap(f => (f.startsWith('head=') ? [f.slice('head='.length)] : [])).pop()
    return { positionals: [], ...placed, unreadable: false, api: 'branches', ...(head === undefined || head === '' || expands(head) || head.startsWith('@') ? {} : { head }) }
  }
  return { positionals: [], unreadable: false, api: document.isRead ? 'graphql' : 'graphql-unread' }
}

/**
 * The guard's one reader of whether a command merges a pull request: one command `pipeline` gave,
 * read as the merge it runs, through the merge helper, as gh itself or through GitHub's API, or
 * undefined for any other. A gh command with a word the shell fills in where `merge` would stand
 * (`gh pr $ACT 34`), or where `pr` would with `merge` or another such word after it, may be a
 * merge, and is read as one that says so in `filled`. One with such a word and nothing where
 * `merge` would stand (`gh $ARGS`) is not. The folder the merge runs in is that command's own
 * `folder`.
 */
export async function mergeOf($: EngineInterface, c: Parameters<EngineInterface['modkit']['mergeHelper']>[0]): Promise<MergeCommand | undefined> {
  const gh = (await $.modkit.mergeHelper(c)) ?? (await $.modkit.gh({ words: c.words }))
  if (gh === undefined) return undefined
  // Only the words of a merge are handed on: gh's reading has an `api` part of its own shape.
  const merge: MergeCommand = { positionals: gh.positionals, ...(gh.named === undefined ? {} : { named: gh.named }), unreadable: gh.unreadable }
  if (gh.sub === 'pr' && gh.act === 'merge') return merge
  if (gh.sub === 'api') return apiMergeOf(gh)
  const filled = [gh.act, gh.sub].find(expands)
  if (filled === undefined || !(gh.sub === 'pr' || expands(gh.sub)) || !(gh.act === 'merge' || expands(gh.act))) return undefined
  return { ...merge, filled }
}

/**
 * The repository a checkout's origin is, as owner/name in lower case; null where it has none.
 * `until` is read as git is asked: a judgment hands `untilNow`, and a caller outside one nothing.
 */
export async function originOf($: EngineInterface, root: string, until: () => Until | undefined = () => undefined): Promise<string | null> {
  const r = await ran($, ['git', '--no-optional-locks', '-C', root, 'remote', 'get-url', 'origin'], { timeoutMs: GIT_MS, until: until() })
  if (r.exitCode !== 0) return null
  return (await $.modkit.repo({ root, remote: r.stdout.trim() })).github?.toLowerCase() ?? null
}

const VIEW_FIELDS = 'number,state,headRefName,closingIssuesReferences'
const viewArgs = (pr: string | undefined, repo: string | null) => ['pr', 'view', ...(pr !== undefined ? [pr] : []), ...(repo !== null ? ['--repo', repo] : []), '--json', VIEW_FIELDS]

/** A merge to read: where it ran, what gh is asked, and what is known of where it lives. */
type Asked = { root: string; args: string[]; pr: string; repo?: string; main?: string }
type Read = 'done' | 'failed' | { open: number }

// What gh says of a pull request, run from `cwd`, and the passes ended when it has merged.
async function mergeRead($: EngineInterface, at: Asked, cwd: string, main: string | null): Promise<'done' | { open: number }> {
  const r = await askAnyAccount((argv, env) => ran($, argv, { cwd, timeoutMs: GH_MS, until: untilNow(), ...(env ? { env } : {}) }), at.args)
  if ('failures' in r) {
    const why = r.failures[0]?.stderr.trim().split('\n')[0] || 'gh gave no reason'
    await event($, 'merge-unread', { why: 'gh-failed', pr: at.pr, error: why })
    await unreadSaid($, at, 'a pass for its branch still passes', new Error(why))
    return 'done'
  }
  const x: unknown = JSON.parse(r.stdout)
  if (!isFields(x) || typeof x.number !== 'number' || typeof x.state !== 'string' || typeof x.headRefName !== 'string') throw new Error(`gh's answer for pull request ${at.pr} does not read as one`)
  if (x.state === 'OPEN') return { open: x.number }
  if (x.state !== 'MERGED') {
    await event($, 'merge-unread', { why: 'not-merged', pr: x.number, state: x.state })
    return 'done'
  }
  if (main === null) {
    const b = await $.modkit.branch({ path: at.root })
    if (b === null || b.main === null) throw new Error(`git could not say which repository ${at.root} is a checkout of`)
    main = b.main
  }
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
    await fault($, `read which issues the branch of pull request ${x.number} names`, 'a pass for an issue that branch names and the pull request does not close still passes', read.unread)
  }
  return 'done'
}

// A merge that could not be read is said once a session for its pull request, whatever the cause
// and however often it is asked about; each attempt still writes its own events line.
async function unreadSaid($: EngineInterface, at: Asked, so: string, err: unknown): Promise<void> {
  const key = `merge-unread\n${at.repo ?? at.root}#${at.pr}`
  try {
    if ((await watchOf($)).held.includes(key)) return
    await keepWatch($, w => ({ ...w, held: [...w.held, key] }))
  } catch {
    // Not knowing whether it was said, it is said again rather than left unsaid.
  }
  await fault($, `read whether pull request ${at.pr} merged`, so, err)
}

// Where gh is run for a merge and what main working tree its passes are under. Its own folder while
// that is there. Once it is gone, gh is run from the root folder with the repository and the pull
// request's number named, and the repository and main tree an entry kept without them are read from
// the checkout this session read there. Null where any of the three cannot be found.
async function placed($: EngineInterface, at: Asked): Promise<{ cwd: string; args: string[]; main: string | null } | null> {
  if (await $.fs.exists(at.root)) return { cwd: at.root, args: at.args, main: at.main ?? null }
  const number = at.args[2] !== undefined && /^[1-9][0-9]*$/.test(at.args[2]) ? at.args[2] : undefined
  const given = at.args[at.args.indexOf('--repo') + 1]
  let main = at.main ?? null
  if (main === null) {
    const read = await subjectsRead($)
    main = 'unread' in read ? null : (read.subjects.find(s => s.root === at.root)?.main ?? null)
  }
  const repo = at.repo ?? (at.args.includes('--repo') && isRepo(given) ? given.toLowerCase() : main !== null && (await $.fs.exists(main)) ? await originOf($, main, untilNow) : null)
  if (number === undefined || repo === null || main === null) return null
  return { cwd: '/', args: viewArgs(number, repo), main }
}

// One merge read, its failure its own: a merge that cannot be read is said once and asked again
// later, and one whose folder is gone with nothing to read it by is dropped.
async function asked($: EngineInterface, at: Asked): Promise<Read> {
  try {
    const where = await placed($, at)
    if (where === null) {
      await event($, 'merge-unread', { why: 'folder-gone', pr: at.pr, root: at.root })
      await unreadSaid($, at, 'a pass for its branch still passes, and it is not asked about again', new Error(`the folder it was merged from, ${at.root}, is gone, and neither its repository nor its pull request's number is known`))
      return 'done'
    }
    return await mergeRead($, { ...at, args: where.args }, where.cwd, where.main)
  } catch (err) {
    await event($, 'merge-unread', { why: 'read-failed', pr: at.pr, error: readable(err) })
    await unreadSaid($, at, 'a pass for its branch still passes until it is read, and it is asked about again a minute on', err)
    return 'failed'
  }
}

async function mergeSeen($: EngineInterface, cwd: string, gh: MergeCommand): Promise<void> {
  const pr = gh.positionals[0] ?? 'of this branch'
  const root = await $.modkit.workingTree({ path: cwd })
  if (!root || gh.unreadable || gh.named === null) {
    await event($, 'merge-unread', { why: !root ? 'no-checkout' : 'unreadable-command', pr })
    return
  }
  // One sent through GitHub's API with no pull request's number names none to ask about: the
  // folder's own would be another pull request's answer.
  if (gh.api !== undefined) {
    await event($, 'merge-unread', { why: 'no-pull-named', by: gh.api })
    return
  }
  const repo = await originOf($, root, untilNow)
  if (gh.named !== undefined && gh.named.toLowerCase() !== repo) {
    await event($, 'merge-unread', { why: 'another-repository', pr, named: gh.named })
    return
  }
  const at: Asked = { root, args: viewArgs(gh.positionals[0], repo), pr, ...(repo !== null ? { repo } : {}) }
  const read = await asked($, at)
  if (read === 'done') return
  // Kept with the pull request's number and the main working tree, so it is read once its folder is
  // gone. Where git cannot name the main tree, the entry is read as one kept without it.
  const main = (await $.modkit.branch({ path: root }).catch(() => null))?.main
  const now = await $.clock.now()
  const kept: Waiting = { ...at, ...(read !== 'failed' ? { args: viewArgs(String(read.open), repo) } : {}), ...(main ? { main } : {}), next: now + MERGE_ASK_AGAIN_MS, until: now + MERGE_WAIT_MS }
  await keepWatch($, w => ({ ...w, waiting: [...w.waiting.filter(x => !(x.root === root && x.pr === pr)), kept] }))
  await event($, 'merge-waiting', { pr })
}

// The pull requests found open after their merge command, asked about again where one is due.
async function waitingRead($: EngineInterface): Promise<void> {
  const now = await $.clock.now()
  const due = (await watchOf($)).waiting.filter(w => now >= w.next)
  for (const w of due) {
    const again = now < w.until && (await asked($, w)) !== 'done'
    await keepWatch($, k => ({ ...k, waiting: [...k.waiting.filter(x => !(x.root === w.root && x.pr === w.pr)), ...(again ? [{ ...w, next: now + MERGE_ASK_AGAIN_MS }] : [])] }))
  }
}

// ---- One call, once it has returned ----

/** A command as mod-kit reads what it writes, and the files that reading names by their path. A write behind a folder mod-kit could not follow has no path and is not among them. */
export async function commandWrites($: EngineInterface, command: string, cwd: string, home: string) {
  const w = await $.modkit.writes({ command, cwd, home })
  return { w, named: [...w.files, ...w.changes, ...(w.byGit ?? [])].flatMap(f => (f.path !== undefined ? [f.path] : [])) }
}

/** The files a tool's input names, each as an absolute path: one not given from the root is in the session's folder. */
export const namedPaths = (input: Record<string, unknown>, cwd: string): string[] => pathsOf(input).map(p => (p.startsWith('/') ? p : `${cwd}/${p}`))

async function watchedCommand($: EngineInterface, call: Call, command: string, cwd: string): Promise<void> {
  const home = (await $.env.get('HOME')) ?? ''
  const { w, named } = await commandWrites($, command, cwd, home)
  await judgedPaths($, call, named, null)
  const commands = await $.modkit.pipeline({ command, cwd, home })
  // One reading a checkout, however many of the call's commands ran in it. Which checkout a folder
  // is in, and on which branch, is read as a step of its own too.
  const read = new Map<string, Subject>()
  const after = await readsAfter($, w, commands, cwd, home)
  // A command whose folder could not be followed is read nowhere, so it is counted and said, once
  // a call, in place of a reading of a folder it may never have run in.
  if (after.unfollowed > 0) {
    await event($, 'unjudged', { tool: call.tool, call: call.id, agent: call.agent, why: 'unfollowed-folder', commands: after.unfollowed })
    await fault(
      $,
      `judge ${after.unfollowed} ${after.unfollowed === 1 ? 'command' : 'commands'} of a Bash call it watched`,
      'what it changed is not known, and nothing was held',
      new Error('mod-kit could not follow the folder it ran in'),
    )
  }
  for (const dir of after.dirs) {
    const s = await step($, `judge a Bash call it watched in ${dir}`, 'what changed there since its last reading is not known, and nothing was held', () => subjectAt($, dir, untilNow))
    if ('said' in s) await event($, 'unjudged', { tool: call.tool, call: call.id, agent: call.agent, root: dir, error: readable(s.err) })
    else if (s.value !== null) read.set(s.value.root, s.value)
  }
  const merges: { gh: MergeCommand; folder: string | null }[] = []
  for (const c of commands) {
    const gh = await mergeOf($, c)
    // A merge is read in the folder its own command runs in, which a cd ahead of it can move. Null is
    // a folder mod-kit could not follow, which is not the session's.
    if (gh !== undefined) merges.push({ gh, folder: c.folder === undefined ? cwd : c.folder })
  }
  // Every reading comes ahead of every merge: a merge ends the pass its own call's changes were made
  // under. Each reading and each merge is a step of its own, so one that fails stops none of the rest.
  for (const subject of read.values()) {
    const s = await step($, `judge a Bash call it watched in ${subject.root}`, 'what changed there since its last reading is not known, and nothing was held', () => judgedStatus($, call, subject))
    if ('said' in s) await event($, 'unjudged', { tool: call.tool, call: call.id, agent: call.agent, root: subject.root, error: readable(s.err) })
  }
  for (const m of merges) {
    const pr = m.gh.positionals[0] ?? 'of this branch'
    if (m.folder === null) {
      await event($, 'merge-unread', { why: 'unfollowed-folder', pr })
      continue
    }
    const folder = m.folder
    const s = await step($, `follow the merge of pull request ${pr}`, 'a pass for its branch still passes', () => mergeSeen($, folder, m.gh))
    if ('said' in s) await event($, 'merge-unread', { why: 'failed', pr, error: readable(s.err) })
  }
  await step($, 'ask again about the merges it waits on', 'they are asked about again at the next command', () => waitingRead($))
}

type Began = { ms: number } | { err: unknown }

// Never throws: a call the watcher cannot judge is the guard's own failure, logged and said.
async function watched($: EngineInterface, tool: string, id: string | null, input: Record<string, unknown>, agent: string | null, began: Promise<Began>, ahead: { err: unknown } | undefined): Promise<void> {
  const s = await step($, `judge ${a(tool)} ${tool} call it watched`, 'whether that change had a pass is not known, and nothing was held', async () => {
    const at = await began
    if ('err' in at) throw at.err
    const call: Call = { tool, id, agent, began: at.ms }
    const cwd = await $.session.cwd()
    if (tool === 'Bash') {
      if (typeof input.command === 'string' && input.command.trim()) await watchedCommand($, call, input.command, cwd)
      return
    }
    await judgedPaths($, call, namedPaths(input, cwd), changedLines(tool, input))
  })
  if ('said' in s) await event($, 'unjudged', { tool, call: id, agent, error: readable(s.err) })
  // What stopped the judgment ahead of the call stopped this one too where it failed, and was said
  // just above. Where this one went through, the call ran with nothing having judged it first.
  else if (ahead !== undefined) {
    await event($, 'unjudged', { tool, call: id, agent, when: 'ahead', error: readable(ahead.err) })
    await fault($, `judge ${a(tool)} ${tool} call before it ran`, 'the call was let through, and was judged once it had returned', ahead.err)
  }
}

// ---- A call the hook ahead of it could not judge ----

// What stopped the judgment ahead of a call, by the call's id, until the call has returned.
const aheadFailed = new Map<string, unknown>()
const AHEAD_MAX = 100

/**
 * Keeps that the judgment ahead of call `id` failed with `err`. The call is let through, and the
 * judgment once it has returned says the failure, once: its own where it fails too, and this one
 * where it goes through.
 */
export const failedAhead = (id: string, err: unknown): void => {
  // A call that never returns leaves its entry, so the oldest goes once the list is full.
  const oldest = aheadFailed.size >= AHEAD_MAX ? aheadFailed.keys().next() : undefined
  if (oldest !== undefined && !oldest.done) aheadFailed.delete(oldest.value)
  aheadFailed.set(id, err)
}

// Watched calls are judged one after another, in the order they returned. What the watcher keeps
// is read, changed and written back across awaits with no version check, so two calls judged side
// by side would each write over what the other kept. One chain is enough while what a session
// keeps in $.state is its own process's memory, which no other process reads or writes.
let judging: Promise<void> = Promise.resolve()

/** `next`, run once `prev` has ended, whichever way it ended: a link that rejects does not stop the one behind it. */
export const behind = <T>(prev: Promise<unknown>, next: () => Promise<T>): Promise<T> => prev.then(next, next)

// ---- The calls not yet judged, and the end of a turn or of a session ----

// A call that has returned and whose judgment has not ended, in the order the calls returned.
// `started` is the once only mark: the timer behind the call and the end of a turn or a session
// both start a judgment through `judgedOnce`, which reads the mark and sets it with no await
// between, so the one that comes second starts nothing. `leftSaid` is set once the call's line as
// left unjudged is written, so a later end writes no second one. `until` is when the end that
// waits on the call stops waiting: its judgment starts no program that would run past it.
type Returned = { tool: string; id: string | null; input: Record<string, unknown>; agent: string | null; started: boolean; leftSaid: boolean; until: { at: number | null; what: string }; ahead?: { err: unknown } }
const returned: Returned[] = []

// The call whose judgment is running, read by every program that judgment starts. Calls are judged
// one at a time, and nothing but a judgment runs the functions that read it.
let judgingNow: Returned | null = null

/** The end of the wait an end of a turn or session holds on the judgment running now, or undefined where none waits on it. */
function untilNow(): Until | undefined {
  const at = judgingNow?.until.at
  return at === undefined || at === null ? undefined : { at, what: judgingNow?.until.what ?? '' }
}

function judgedOnce($: EngineInterface, call: Returned): void {
  if (call.started) return
  call.started = true
  // The clock is read here, ahead of the wait behind the calls before this one, so a line's `ms` counts that wait.
  const began = $.clock.now().then(
    (ms): Began => ({ ms }),
    (err: unknown): Began => ({ err }),
  )
  judging = behind(judging, async () => {
    judgingNow = call
    try {
      await watched($, call.tool, call.id, call.input, call.agent, began, call.ahead)
    } finally {
      judgingNow = null
      const at = returned.indexOf(call)
      if (at >= 0) returned.splice(at, 1)
    }
  })
}

/**
 * How long the end of a turn with nobody at the prompt waits for the calls before it to be judged.
 * Half the shortest time Claude Code gives a hook of its own (10,000 ms on a build with a JIT,
 * 40,000 on one without), since the wait is a clock wait and so is paid out of that time: the wait
 * ends itself, with time to write its lines, and is never cut (#4333).
 */
export const TURN_END_HOLD_MS = 5_000
/** What a turn's end keeps of the time its hook has left, to write the line of each call left unjudged. */
export const TURN_END_KEPT_MS = 500
/** The longest a session's end waits for the same. */
export const SESSION_END_HOLD_MS = 1_000
/**
 * What a session's end keeps of the time Claude Code has left for it, to write the line of each
 * call left unjudged: past that time the process is gone and nothing more is written.
 */
export const SESSION_END_KEPT_MS = 500

type Budget = { ms: number; remainingMs: number }

// What Claude Code has left for the hook less what writing the lines takes, and `limitMs` at most.
// A `ms` of 0 is a hook nothing meters, which the limit alone bounds.
const endLimit = (limitMs: number, keptMs: number, budget: Budget): number =>
  budget.ms > 0 ? Math.max(0, Math.min(limitMs, Math.floor(budget.remainingMs) - keptMs)) : limitMs

/** How long a turn's end may wait, read from the hook's own time as Claude Code reports it. */
export const turnEndLimit = (budget: Budget): number => endLimit(TURN_END_HOLD_MS, TURN_END_KEPT_MS, budget)
/** How long a session's end may wait, read from the one stretch of time the whole end is given. */
export const sessionEndLimit = (budget: Budget): number => endLimit(SESSION_END_HOLD_MS, SESSION_END_KEPT_MS, budget)

type End = 'turn' | 'session'

// The end of a turn or of a session, held until every call that has returned is judged: each one
// no timer has started is started here, since a process that ends first never fires that timer,
// and the judgments under way are waited for, `limitMs` at most. A call still unjudged then gets
// its line, once, and Dan is told. With no call waiting it asks nothing and waits on nothing.
// Every git and gh program those judgments start after the wait began ends by the time the wait
// does, and none is started after it, since Claude Code does not exit while a program a hook
// started runs (#5005). So a judgment the wait gave up on starts no further program later either;
// one it still needed is said as cut off, and one that needs none finishes. A program already running when the wait began, mod-kit's own
// reads and the guard's record writes keep their own limits (#5009). Never throws.
async function heldForJudging($: EngineInterface, limitMs: number, end: End): Promise<void> {
  if (!returned.length) return
  await step($, `hold the end of the ${end} for the calls it had not judged`, 'a call still unjudged then has no line saying so', async () => {
    const at = (await $.clock.now()) + limitMs
    // A judgment already under way reads this at its next start.
    for (const call of returned) {
      if (call.until.at !== null && call.until.at <= at) continue
      call.until.at = at
      call.until.what = `the wait at the end of the ${end}`
    }
    for (const call of [...returned]) judgedOnce($, call)
    if (limitMs > 0) {
      let timer: { cancel: () => void } | undefined
      const out = new Promise<'out'>(resolve => {
        timer = $.clock.after(limitMs, () => resolve('out'))
      })
      const ended = await Promise.race([judging.then(() => 'judged' as const), out])
      timer?.cancel()
      if (ended === 'judged') return
    }
    const left = returned.filter(call => !call.leftSaid)
    // The lines first: they are what the review counts, and a session's end may be cut before the telling.
    for (const call of left) {
      call.leftSaid = true
      await event($, 'unjudged', { tool: call.tool, call: call.id, agent: call.agent, why: 'end-wait-ran-out', end, waited: limitMs, files: pathsOf(call.input).slice(0, FILES_LOGGED) })
    }
    const first = left[0]
    if (first === undefined) return
    await fault(
      $,
      left.length === 1 ? `judge ${a(first.tool)} ${first.tool} call it watched before the ${end} ended` : `judge ${left.length} calls it watched before the ${end} ended`,
      left.length === 1 ? 'whether that change had a pass is not known, and nothing was held' : 'whether those changes had a pass is not known, and nothing was held',
      new Error(limitMs > 0 ? `the judgment was still running after the ${limitMs} ms the end of a ${end} waits for one` : 'the end had no time left to wait for the judgment'),
    )
  })
}

// The failure ahead of a call that is not judged once it has returned: one a guard beneath refused,
// which did not run, or one that names no file. Never throws.
async function droppedSaid($: EngineInterface, tool: string, id: string | null, agent: string | null, err: unknown, ran: boolean): Promise<void> {
  await event($, 'unjudged', { tool, call: id, agent, when: 'ahead', ran, error: readable(err) })
  await fault($, `judge ${a(tool)} ${tool} call before it ran`, ran ? 'the call was let through, and names no file to judge once it had returned' : 'the call was let through to the guards beneath, and did not run', err)
}

/**
 * A call that has been answered, taken for its judgment: one that was refused, one of the guard's
 * own tools, a known reader and one that names no path are dropped. The first change feature's
 * hook hands every call here once it is answered, since the engine takes from a mod one hook with
 * no matcher for an event. It starts a timer and returns at once, so nothing here holds the answer.
 */
export function heard($: EngineInterface, e: unknown, wasRefused: boolean): void {
  const x = e as Record<string, unknown>
  const tool = typeof x.tool === 'string' ? x.tool : ''
  const id = typeof x.tool_use_id === 'string' ? x.tool_use_id : null
  const ahead = id !== null && aheadFailed.has(id) ? { err: aheadFailed.get(id) } : undefined
  if (id !== null) aheadFailed.delete(id)
  const agent = typeof x.agentId === 'string' ? x.agentId : null
  const input = toolArgs(x)
  if (wasRefused || tool.startsWith(OWN_TOOLS) || READS_ONLY.has(tool) || (tool !== 'Bash' && pathsOf(input).length === 0)) {
    // No judgment follows a call dropped here, so a failure ahead of it is written and said now.
    if (ahead !== undefined) void droppedSaid($, tool, id, agent, ahead.err, !wasRefused)
    return
  }
  const call: Returned = { tool, id, input, agent, started: false, leftSaid: false, until: { at: null, what: '' }, ...(ahead !== undefined ? { ahead } : {}) }
  returned.push(call)
  $.clock.after(0, () => judgedOnce($, call))
}

/**
 * The watcher feature: two hooks that hold an end until the calls before it are judged. The calls
 * themselves reach it through `heard`.
 */
export const watcher = (on: On, _tool: OffersTool) => {
  // With nobody at the prompt a turn's end may be the session's, and its process is gone before a
  // timer fires. The answer has gone out by the time this is heard, so the wait holds back only
  // the exit. Where somebody is at the prompt the session goes on and the timer judges the call.
  on('turn.complete', async ($, e, next) => {
    const r = await next(e)
    if (e.agentId !== undefined || !returned.length) return r
    if ((await headlessOf($)) !== false) await heldForJudging($, turnEndLimit(next.budget), 'turn')
    return r
  })

  // Beside the hooks beneath and Claude Code's own end step, never ahead of them: every one of
  // them shares the one stretch of time a session's end is given.
  on('session.end', async ($, e, next) => {
    const held = heldForJudging($, sessionEndLimit(next.budget), 'session')
    const r = await next(e)
    await held
    return r
  })
}
