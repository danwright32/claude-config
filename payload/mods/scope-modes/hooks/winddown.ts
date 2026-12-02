import type { ModKitGh, ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import type { ScopeModesLeftAsIs, ScopeModesLeftBranch, ScopeModesLeftClosed, ScopeModesLeftOpen } from '../types/index.d.ts'
import { EDITORS, type Cmd } from './nobuild.ts'

// Winding down (#616). Finished means the PR merged, the is it live mod's card for it saying Live
// or no deploy step recorded (#687), the worktree and branch cleaned, and the issue closed. Until then the turn end is refused. Fixing
// what blocks this issue's merge or deploy is allowed; starting new work is denied. Asking Dan
// (AskUserQuestion) is never new work: winding down finalizes everything the session has open, so a
// PR needing his sign off is asked about and merged, never parked waiting on him (#856). The
// exceptions are Dan's own answers. One is his answer to leave_pr_open: a PR he chose to leave open
// (#917), recorded against the commit the PR was on, is settled until it is pushed to again, and a
// PR closed without merging that he chose to leave closed (#1033) is settled while it stays closed.
// The other is his own pick, in a session's picker, to close a PR unmerged (#3779, below).
//
// A closed PR is never settled without his answer, even where its work plainly merged in another PR
// (ovation#711, whose work merged as #716): GitHub records no link from a closed PR to the one that
// carried its work, a closing reference belongs to the issue rather than to either PR, and a squash
// merge leaves the closed PR's commits out of the base branch's history (L642), so nothing it gives
// says so reliably.
//
// And Dan would rather merge it (#1767: "I'd always prefer to merge it unless we're never going to
// merge it", about #1716). So a closed PR is reopened and finished by default, and he is asked about
// leaving it closed only on a recorded reason it will never merge: its closing comment, or his own
// earlier answer, naming a PR GitHub confirms is one (the PR that superseded it), quoted to him. A
// comment naming only an issue, as #1716's did, is no such reason. A PR he himself chose to close
// unmerged, by picking that answer in a picker that named it (#3779, closedecision.ts), is left
// closed on that answer with nothing more asked.

export type Refusal = { what: string }

/** Dan's own answer that a PR stays open (#917), recorded where he gave it, against its head commit. */
export type LeftOpen = ScopeModesLeftOpen
/** Dan's own answer that a PR closed without merging stays closed (#1033). */
export type LeftClosed = ScopeModesLeftClosed
/** Dan's own answer about one PR, open or closed. */
export type LeftAsIs = ScopeModesLeftAsIs

/** Whether an answer was about a PR closed without merging, told by its own field (#1033). */
export const isLeftClosed = (d: LeftAsIs): d is LeftClosed => 'closed' in d && d.closed === true

/** Dan's choice about this PR, by repository (in any case) and number, or undefined when he made none. */
export const choiceFor = (all: readonly LeftAsIs[], repo: string, number: number): LeftAsIs | undefined =>
  all.find(d => d.number === number && d.repo.toLowerCase() === repo.toLowerCase())

/** Dan's own answer that a branch stays as it is (#1074): never deleted here, its worktree kept. */
export type LeftBranch = ScopeModesLeftBranch
/** Dan's choice about this branch, by repository (in any case) and branch name, or undefined. */
export const branchChoiceFor = (all: readonly LeftBranch[], repo: string, branch: string): LeftBranch | undefined =>
  all.find(d => d.branch === branch && d.repo.toLowerCase() === repo.toLowerCase())
type Unreadable = { unreadable: string }
const isUnreadable = (v: unknown): v is Unreadable => !!v && typeof v === 'object' && 'unreadable' in v

/** A PR another names: by number, in the repository it names, or the one it is in when it names none. */
export type PrRef = { repo?: string; number: number }
/**
 * A recorded reason a PR closed without merging will never merge (#1767): a closing comment, or Dan's
 * own earlier answer, naming a PR GitHub confirmed is one (the PR that superseded it), quoted.
 */
export type NeverMerge = { from: 'comment' | 'dan'; pr: PrRef; quote: string }

// What names a PR in a comment (#1767): owner/name#N, or #N, as every closing comment measured on
// claude-config's closed PRs did ("Replaced by #1645"). A # after a word character, an & (an HTML
// entity) or another # (a heading) names nothing.
const PR_NAMED = /(?<![\w/.-])([\w.-]+\/[\w.-]+)#(\d+)\b|(?<![\w&#/])#(\d+)\b/g
// A pull request's link (#1777): its number is read here, and which repository it is in, and whether
// it is a github.com link at all, is mod-kit's link reader's to say ($.modkit.linkRepo, which
// check-mod-shared-parts.sh holds every mod to). That reader is async, so the caller asks it of each
// link prLinks finds and hands the answers to prRefs.
const PR_LINK = /https?:\/\/\S+?\/pull\/(\d+)\b/gi

/** The pull request links a text holds (#1777), each with the number it ends in, in order. */
export const prLinks = (text: string): { link: string; number: number }[] =>
  [...text.matchAll(PR_LINK)].map(m => ({ link: m[0], number: Number(m[1]) }))

/**
 * The PRs a text may name (#1767), in order, each once, never `own` itself. Which are PRs is GitHub's
 * to say. A link names its PR only once `linked` holds mod-kit's answer for it, the repository it names
 * (#1777); one it has no answer for, or that names no GitHub repository, names nothing.
 */
export const prRefs = (text: string, own: PrRef, linked: ReadonlyMap<string, string | null> = new Map()): PrRef[] => {
  const found: { at: number; repo?: string; number: number }[] = []
  for (const m of text.matchAll(PR_NAMED)) found.push({ at: m.index ?? 0, ...(m[1] ? { repo: m[1] } : {}), number: Number(m[2] ?? m[3]) })
  for (const m of text.matchAll(PR_LINK)) {
    const repo = linked.get(m[0])
    if (repo) found.push({ at: m.index ?? 0, repo, number: Number(m[1]) })
  }
  const out: PrRef[] = []
  for (const { repo, number } of found.sort((a, b) => a.at - b.at)) {
    const sameRepo = !repo || !own.repo || repo.toLowerCase() === own.repo.toLowerCase()
    if (number === own.number && sameRepo) continue
    if (out.some(r => r.number === number && (r.repo ?? '').toLowerCase() === (repo ?? '').toLowerCase())) continue
    out.push(repo ? { repo, number } : { number })
  }
  return out
}

// How long before a PR closed a comment may be posted and still be its closing comment. Measured on
// 2026-10-26 (#1777) across danwright32's closed unmerged PRs, 68 of them, 61 with comments: every
// comment saying why a PR closed was posted 0 to 2 seconds before the close (`gh pr close --comment`)
// or after it, and the nearest discussion before a close came 477 seconds before (claude-config#1627's
// lessons review), then 524 (#964's). The ten minutes #1767 set took in both, so two minutes: sixty
// times the widest closing gap, a quarter of the nearest discussion (L172).
export const CLOSING_WINDOW_MS = 2 * 60_000

export type PrComment = { body?: string; createdAt?: string }
/**
 * The comments that may say why a PR closed (#1767), newest first, each with the PRs it may name:
 * those posted no earlier than two minutes before it closed, or after. With no close time GitHub gave,
 * every comment, so a reason is never missed (asking Dan is the harmless side, L648). `linked` is
 * mod-kit's answer for each link the comments hold (#1777).
 */
export const closingComments = (
  pr: { number: number; repo?: string; closedAt?: string; comments?: readonly PrComment[] },
  linked: ReadonlyMap<string, string | null> = new Map(),
): { body: string; refs: PrRef[] }[] => {
  const closed = pr.closedAt ? Date.parse(pr.closedAt) : NaN
  const own: PrRef = pr.repo ? { repo: pr.repo, number: pr.number } : { number: pr.number }
  return (pr.comments ?? [])
    .filter(c => {
      if (Number.isNaN(closed)) return true
      const at = c.createdAt ? Date.parse(c.createdAt) : NaN
      return Number.isNaN(at) || at >= closed - CLOSING_WINDOW_MS
    })
    .map(c => ({ body: String(c.body ?? ''), at: c.createdAt ? Date.parse(c.createdAt) : NaN }))
    .sort((a, b) => (Number.isNaN(b.at) ? 0 : b.at) - (Number.isNaN(a.at) ? 0 : a.at))
    .map(c => ({ body: c.body, refs: prRefs(c.body, own, linked) }))
}

const QUOTE_MAX = 200
/** Text quoted to Dan or Claude: one line, at most 200 characters. */
export const quoteOf = (text: string): string => {
  const line = text.replace(/\s+/g, ' ').trim()
  return line.length <= QUOTE_MAX ? line : `${line.slice(0, QUOTE_MAX - 3).trimEnd()}...`
}

export const refSaid = (r: PrRef) => (r.repo ? `${r.repo}#${r.number}` : `#${r.number}`)
/** A recorded reason a PR will never merge, quoted, as said to Claude or, `toDan`, to Dan himself (#1767). */
export const neverMergeSaid = (n: NeverMerge, toDan = false): string =>
  n.from === 'comment' ? `its closing comment names PR ${refSaid(n.pr)} ("${n.quote}")` : `${toDan ? 'you' : 'Dan'} named PR ${refSaid(n.pr)} earlier ("${n.quote}")`
/** What is recorded as the reason when Dan leaves it closed, and listed after (#1767). */
export const neverMergeWhy = (n: NeverMerge): string => (n.from === 'comment' ? `its closing comment names PR ${refSaid(n.pr)}` : `Dan named PR ${refSaid(n.pr)} earlier`)

// ---- The issues a merged PR worked, and what is left on each (#1812) ----
// On 2026-10-27 winding down held for an issue whose fix had merged with its live check still owed,
// and Claude offered Dan two ways out: turn winding down off, or close the issue unfinished. Dan: "you
// should finish and merge all work you started ... Just don't start any new work". So an issue the
// session worked is finished, its owed verification included, and the refusal names what is left.

// The words that name an issue a PR worked without closing it: Refs, Ref, References. A closing
// keyword is GitHub's own to read (closingIssuesReferences); a reference to another repository is
// not this repository's issue. "Part of" is left out (lessons review): it names an epic or tracking
// issue as often as the issue worked, and one would hold winding down until the whole epic closed.
const ISSUE_REFS = /\b(?:refs?|references)\b:?\s+((?:(?:[\w.-]+\/[\w.-]+)?#\d+\b(?:\s*(?:,|\band\b)\s*)*)+)/gi
const ONE_REF = /(?:([\w.-]+\/[\w.-]+))?#(\d+)\b/g

/**
 * The issues a PR's description refers to without closing (#1812), in order, each once: `#N`, and
 * `owner/name#N` only when it is `repo` (in any case). With no repository known, only `#N`.
 */
export const issueRefs = (body: string, repo: string | undefined): number[] => {
  const out: number[] = []
  for (const m of body.matchAll(ISSUE_REFS))
    for (const r of (m[1] ?? '').matchAll(ONE_REF)) {
      const named = r[1]
      if (named && (!repo || named.toLowerCase() !== repo.toLowerCase())) continue
      const n = Number(r[2])
      if (!out.includes(n)) out.push(n)
    }
  return out
}

// A line stating what is still to do once the PR merges.
const NEXT_STEP = /\b(?:next steps?|still owed|left to do|remaining|follow[ -]?up|after (?:this )?merg(?:e|es|ed|ing)|once (?:this is |it is )?merged)\b/i
// A Markdown list marker, quote or heading at a line's start.
const LINE_MARK = /^\s*(?:[-*+]\s+|\d+[.)]\s+|>\s*|#{1,6}\s+)/

/**
 * What a PR's description states is still to do (#1812): the line saying so, or the first line under a
 * heading that does, preferring one that names `#issue`; undefined when it states nothing.
 */
export const statedNextStep = (body: string, issue: number): string | undefined => {
  const lines = body.split('\n')
  const found: string[] = []
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i] as string
    if (!NEXT_STEP.test(raw)) continue
    if (/^\s*#{1,6}\s/.test(raw)) {
      const under = lines.slice(i + 1).find(l => l.trim() !== '')
      if (under !== undefined && !/^\s*#{1,6}\s/.test(under)) found.push(under.replace(LINE_MARK, '').trim())
    } else found.push(raw.replace(LINE_MARK, '').trim())
  }
  // One naming this issue first; else one naming no issue at all, which is the PR's as a whole. A
  // line naming only another issue is that issue's, so this one's last comment is read instead.
  const naming = new RegExp(`#${issue}\\b`)
  return found.find(l => naming.test(l)) ?? found.find(l => !/#\d+\b/.test(l))
}

/** What is left on an open issue the session worked, and where that was read (#1812). */
export type IssueLeft = { from: 'pr' | 'comment'; quote: string }
/** One issue a merged PR worked, as read: open with what is left on it, or closed (#1812). */
export type IssueRead = { number: number; state: 'OPEN' | 'CLOSED'; left?: IssueLeft }
/** What is left on an issue: the PR's stated next step, else the issue's last comment, quoted; else undefined. */
export const whatIsLeft = (prBody: string, issue: number, lastComment: string | undefined): IssueLeft | undefined => {
  const step = statedNextStep(prBody, issue)
  if (step) return { from: 'pr', quote: quoteOf(step) }
  const said = quoteOf(lastComment ?? '')
  return said ? { from: 'comment', quote: said } : undefined
}

// An open issue, as the refusal says it: finish it, naming what is left where that was read.
const issueOpen = (n: number, pr: number, left: IssueLeft | undefined): string => {
  const head = `issue #${n} is still open: finish what is left on it now`
  if (!left) return `${head} (read the issue for what that is)`
  return left.from === 'pr' ? `${head}, which PR #${pr} names as its next step ("${left.quote}")` : `${head}, as its last comment says ("${left.quote}")`
}

/** What the finish check read, each part its own reading so a failed read is said apart from a no. */
export type Reading = {
  branch: string
  /** Whether the branch is the repository's default branch, where no PR is expected. */
  isDefault: boolean
  /**
   * `head` is the commit the PR's branch is on now, as GitHub gave it; absent when it gave none.
   * `neverMerge`, for a PR closed without merging, is a recorded reason it will never merge (#1767).
   */
  pr:
    | {
        number: number
        state: 'OPEN' | 'MERGED' | 'CLOSED'
        head?: string
        /** The issues it closes and those it refers to (#1812), each with what is left on it when open. */
        issues: IssueRead[]
        neverMerge?: NeverMerge
      }
    | null
    | Unreadable
  /**
   * The PR, unread only because this session's own loops used the minute's looks, named as one a
   * merge run of this session's is merging now (#2901): its run listed in flight by Claude Code and
   * its process running. In hand rather than outstanding, until the next turn end reads it again.
   * Set only on that measurement, beside an unreadable PR; absent holds as before.
   */
  inHand?: string
  /** Dan's choice to leave this PR open (#917) or closed (#1033), when he made one; never inferred. */
  choice?: LeftAsIs
  /**
   * Why GitHub could not say whether another number named in the picker he answered about this PR
   * is a PR (#3779). Set only beside a choice still waiting on that answer.
   */
  choiceUnread?: string
  /**
   * The checkout was on this branch, which this session neither created, committed to nor pushed
   * (#1074): it is not the session's, so it has no PR or cleanup of the session's to finish.
   */
  inherited?: boolean
  /** Dan's choice to leave this branch as it is (#1074), when he made one; never inferred. */
  branchLeft?: LeftBranch
  /**
   * The session's branch, with no PR found for it, was read gone both here and from GitHub (#2533):
   * nothing of it is left to put in a PR. Set only on that measurement; absent holds as before.
   */
  branchGone?: boolean
  branchHere: boolean | Unreadable
  branchOnGitHub: boolean | Unreadable
  worktreeOnBranch: boolean | Unreadable
  /**
   * The deploy as the is it live mod's newest card for this PR says (#687): its state; null when no
   * card has been made yet; unmeasured when the mod is not loaded. Never Claude's own report.
   */
  deploy: { state: DeployState } | null | Unmeasured | Unreadable
  /**
   * The files git status names uncommitted in the session's checkout that this session or one of its
   * agents wrote (#1051, #1108); empty when none.
   */
  dirty: string[] | Unreadable
  /**
   * The other files git status names there, which this session did not write (#1108): another
   * session's, a job's, or written by a route the mod cannot name. Never outstanding; said once, when
   * winding down finishes.
   */
  notMine?: string[]
}

// A path with its empty, `.` and `..` steps taken out, so two spellings of one file match.
const plain = (p: string): string => {
  const out: string[] = []
  for (const s of p.split('/')) {
    if (s === '' || s === '.') continue
    if (s === '..') out.pop()
    else out.push(s)
  }
  return `/${out.join('/')}`
}

/**
 * The files a call this session let through wrote (#1108), absolute: the file an editing tool names,
 * and for a Bash call what mod-kit's one write reader names (#712), its files, its other changes and
 * a program's named targets, and each file a script is handed as its argument (#1664). A copy onto a name that may be a folder is given as both places it can
 * land: the name, and the source's own name inside it, with everything under that, never the whole
 * folder, which may hold another session's files (lessons review). A removal reaching a whole folder
 * is given again ending in `/`, standing for everything under it. A made folder writes no file. A
 * write the reader cannot name (a patch, a script, a path built from a variable) names nothing here.
 */
export const filesWritten = (call: { tool: string; input: Record<string, unknown>; writes: ModKitWrites }): string[] => {
  if (EDITORS.has(call.tool)) {
    const p = String(call.input.file_path ?? call.input.notebook_path ?? '')
    return p.startsWith('/') ? [plain(p)] : []
  }
  if (call.tool !== 'Bash') return []
  const out: string[] = []
  const add = (path: string | undefined, whole: boolean) => {
    if (!path?.startsWith('/')) return
    out.push(plain(path))
    if (whole) out.push(`${plain(path)}/`)
  }
  for (const f of call.writes.files) {
    add(f.path, !!f.tree)
    if (f.mayBeFolder && f.path) for (const s of f.sources ?? []) add(`${f.path}/${s.replace(/\/+$/, '').split('/').pop() ?? ''}`, true)
  }
  for (const c of call.writes.changes) if (c.does !== 'folder') add(c.path, !!c.tree)
  for (const u of call.writes.unnamed) for (const t of u.targets ?? []) add(t, false)
  // What git itself changed (#1123): moved, removed, checked out or restored.
  for (const g of call.writes.byGit ?? []) add(g.path, !!g.tree)
  // A file handed to a script as its argument (#1664), as every other gate counts it since #1592: a
  // script may only read it, but leaving it out lets work it did write go uncommitted unmentioned.
  // A pattern the reader can place only in a folder names no file, since that folder may hold
  // another session's.
  for (const r of call.writes.runs ?? []) for (const a of r.args) add(a.path, false)
  return [...new Set(out)]
}

/** The stash a `git stash` command takes back (#1123): pop's or apply's, the newest by default; undefined for any other. */
export const stashTaken = (args: readonly string[]): string | undefined => {
  if (args[0] !== 'pop' && args[0] !== 'apply') return undefined
  return args.slice(1).find(a => !a.startsWith('-')) ?? 'stash@{0}'
}

// A path as matched against another spelling of it (lessons review): macOS's default volume ignores
// case, and /var, /tmp and /etc are links into /private, so git's path and a tool's can differ in
// both. Read the same, a file this session wrote is never taken for another's; two files differing
// only in case on a volume that tells them apart are both counted, the side that only asks again.
const matchKey = (p: string) => p.toLowerCase().replace(/^\/private(?=\/(?:var|tmp|etc)\/)/, '')

/**
 * How many paths one part of the list of written files holds before a new part is begun (#3418): a
 * call reads and writes at most this many of them, however long the list grows (10,547 paths, 1.5 MB
 * as JSON, measured over the personal MacBook's records on 2026-11-21). A size, never a cap: no
 * path is ever dropped for it.
 */
export const WRITTEN_PART = 256

/**
 * The uncommitted files git status names relative to `root`, split into this session's own (`written`
 * names it, or a folder holding it) and the rest (#1108).
 */
export const whoseFiles = (dirty: readonly string[], root: string, written: readonly string[]): { own: string[]; others: string[] } => {
  const files = new Set(written.filter(w => !w.endsWith('/')).map(matchKey))
  const trees = written.filter(w => w.endsWith('/')).map(matchKey)
  const own: string[] = []
  const others: string[] = []
  for (const f of dirty) {
    const p = matchKey(plain(`${root}/${f}`))
    ;(files.has(p) || trees.some(t => p.startsWith(t)) ? own : others).push(f)
  }
  return { own, others }
}

/**
 * What git is asked for the uncommitted files of a checkout, by every reader of them: each file by
 * its own name, the files of a new folder included, so a name one reader holds is the name another reads.
 */
export const STATUS_ARGS = ['status', '--porcelain', '--untracked-files=all'] as const

/**
 * The files `git status --porcelain` names, one per line: a rename's new name, and a name git
 * quoted for a space or an unusual byte without its quotes.
 */
export const porcelainFiles = (stdout: string): string[] =>
  stdout
    .split('\n')
    .filter(l => l.length > 3)
    .map(l => {
      const path = l.slice(3)
      const to = path.includes(' -> ') ? path.slice(path.lastIndexOf(' -> ') + 4) : path
      return to.startsWith('"') && to.endsWith('"') ? unquoted(to.slice(1, -1)) : to
    })

// What git quoted, read back (#1108 lessons review): a byte past ASCII as an octal escape of its
// UTF-8 (core.quotePath), and a quote, a backslash or a control character by its C escape. Read as
// written, a file the session wrote under such a name never matched the path it wrote.
const C_ESCAPES: Record<string, number> = { a: 7, b: 8, t: 9, n: 10, v: 11, f: 12, r: 13, '"': 34, '\\': 92 }
// Read by code point, so a character git left raw (core.quotePath off) is never split in two.
const unquoted = (q: string): string => {
  const chars = [...q]
  const bytes: number[] = []
  for (let i = 0; i < chars.length; i++) {
    const c = chars[i] as string
    if (c !== '\\') {
      bytes.push(...new TextEncoder().encode(c))
      continue
    }
    const octal = chars.slice(i + 1, i + 4).join('')
    if (/^[0-7]{3}$/.test(octal)) {
      bytes.push(parseInt(octal, 8))
      i += 3
    } else {
      const next = chars[i + 1] ?? ''
      bytes.push(...(C_ESCAPES[next] !== undefined ? [C_ESCAPES[next] as number] : new TextEncoder().encode(next)))
      i += 1
    }
  }
  return new TextDecoder().decode(new Uint8Array(bytes))
}
const C_LETTERS = new Map(Object.entries(C_ESCAPES).map(([letter, code]) => [code, letter]))
/**
 * A name as git quotes one, without the quotes around it, so that `unquoted` reads it back as the
 * same name: a quote, a backslash and each control git has a letter for by that letter, every
 * other character `hidden` answers for by the octal of its UTF-8 bytes, and the rest as it is.
 */
export const gitQuoted = (name: string, hidden: (c: string) => boolean): string =>
  Array.from(name, c => {
    const letter = C_LETTERS.get(c.codePointAt(0) ?? -1)
    if (letter !== undefined) return `\\${letter}`
    return hidden(c) ? Array.from(new TextEncoder().encode(c), byte => `\\${byte.toString(8).padStart(3, '0')}`).join('') : c
  }).join('')

// Files named in a sentence: at most five, then how many more.
const MAX_NAMED = 5
export const filesSaid = (files: readonly string[]) =>
  files.length <= MAX_NAMED ? files.join(', ') : `${files.slice(0, MAX_NAMED).join(', ')} and ${files.length - MAX_NAMED} more`

/** The tools that answer for uncommitted work while winding down, as the finish check and refusal name them. */
export const CLEANUP_TOOL = 'mcp__scope-modes__open_cleanup_branch'
export const LEAVE_BRANCH_TOOL = 'mcp__scope-modes__leave_branch'
/** How each of the questions about a branch or a PR is asked: said wherever a refusal names one of their tools. */
export const WITH_RECOMMENDATION = 'with the answer you recommend and why'
const uncommitted = (files: readonly string[]) =>
  `there are uncommitted changes (${filesSaid(files)}): commit them on a branch Dan agrees to (${CLEANUP_TOOL}), or ask him whether to leave them (${LEAVE_BRANCH_TOOL}), each asked ${WITH_RECOMMENDATION}`

/** A card's state, as is it live keeps it (its contract's IsItLiveCard['state']). */
export type DeployState = 'live' | 'deploying' | 'unconfirmed' | 'no-deploy'
type Unmeasured = { unmeasured: string }
const isUnmeasured = (v: unknown): v is Unmeasured => !!v && typeof v === 'object' && 'unmeasured' in v

// What each card state leaves to do. A Record over the type, so a state added without a decision
// fails to type check (L113). Only Live and no deploy step recorded finish winding down.
const DEPLOY_LEFT: Record<DeployState, string | undefined> = {
  live: undefined,
  'no-deploy': undefined,
  deploying: 'the deploy is still running (is it live says Merged, deploying)',
  unconfirmed: 'is it live could not confirm the deploy live: find out why, and make the card again once it is',
}

/** What is still to do before winding down is finished, in the order it is done; empty when finished. */
export const outstanding = (r: Reading): string[] => {
  const out: string[] = []
  const unread = (what: string, v: Unreadable) => out.push(`${what} could not be read (${v.unreadable})`)
  if (isUnreadable(r.pr)) {
    // In hand (#2901): the finish check says it apart and lets the turn end on it alone.
    if (r.inHand) return out
    unread('the PR', r.pr)
    return out
  }
  if (r.pr === null) {
    // A branch that is not the session's (#1074) is read as the default branch is: only its
    // uncommitted work can be the session's. So is the session's own branch once it is gone both here
    // and from GitHub, which holds nothing to put in a PR, or once Dan chose to leave it as it is,
    // which answers the question of its PR too (#2533).
    if (!r.isDefault && !r.inherited && !r.branchGone && !r.branchLeft) return [`there is no PR for ${r.branch} yet`]
    if (isUnreadable(r.dirty)) unread('whether anything is uncommitted', r.dirty)
    else {
      // Dan's answer to leave the branch as it is settles the files he was asked about, never one
      // changed since (#1074), as his answer about a PR never covers commits he was not asked about.
      // Files the question could only count are settled by that count, the one thing he was shown.
      const asked = r.branchLeft?.files ?? []
      const left = r.dirty.filter(f => !asked.includes(f))
      if (left.length > (r.branchLeft?.unnamed ?? 0)) out.push(uncommitted(left))
    }
    return out
  }
  if (r.pr.state === 'OPEN') {
    // An answer about the PR while it was closed says nothing about it open (#1033).
    const d = r.choice && !isLeftClosed(r.choice) ? r.choice : undefined
    // Nobody decided: #856's default, an open PR is outstanding until merged.
    if (!d) return [`PR #${r.pr.number} is not merged yet`]
    if (settledByDan(r)) return []
    if (!r.pr.head) return [`PR #${r.pr.number}'s latest commit could not be read, so Dan's choice to leave it open cannot be matched to it`]
    // His answer was about the commits he was asked about, never ones pushed since.
    return [`PR #${r.pr.number} has new commits since Dan chose to leave it open: merge it, or ask him again (mcp__scope-modes__leave_pr_open, ${WITH_RECOMMENDATION})`]
  }
  if (r.pr.state === 'CLOSED') {
    if (settledByDan(r)) return []
    // His own pick to close it (#3779), in a picker that named another number too: it settles this
    // PR once GitHub has said that number is no PR. Until then it is never sent back to be reopened.
    const also = r.choice && isLeftClosed(r.choice) ? (r.choice.unless ?? []).map(refSaid) : []
    if (r.choice && also.length)
      return [
        `PR #${r.pr.number} was closed without merging, and ${r.choice.why}, which settles it once GitHub says ${also.join(' and ')}, which that picker also named, ${also.length === 1 ? 'is' : 'are'} no pull request. That could not be read${r.choiceUnread ? ` (${r.choiceUnread})` : ''}, so leave it closed until GitHub answers`,
      ]
    // His pick to close it that is not kept as his choice (#3779: its picker named a second pull
    // request) settles nothing, and why is said with the PR at every turn end, never only in a log.
    const notKept = r.choice && isLeftClosed(r.choice) && r.choice.notKept ? `. ${r.choice.why}, but that answer is not kept as his choice to close it: ${r.choice.notKept}` : ''
    // His answer to leave it open was about an open PR, so it settles nothing once closed. Dan would
    // rather merge it (#1767), so he is asked only on a recorded reason it will never merge.
    const n = r.pr.neverMerge
    if (n) return [`PR #${r.pr.number} was closed without merging, and ${neverMergeSaid(n)}: ask Dan whether to leave it closed (mcp__scope-modes__leave_pr_open, ${WITH_RECOMMENDATION})${notKept}`]
    return [
      `PR #${r.pr.number} was closed without merging: reopen it (gh pr reopen ${r.pr.number}) and finish it, as Dan would rather merge it. Ask him whether to leave it closed (mcp__scope-modes__leave_pr_open, ${WITH_RECOMMENDATION}) only when he said earlier that another PR superseded it, passing his words as dan_said${notKept}`,
    ]
  }
  const d = r.deploy
  if (d === null) out.push(`PR #${r.pr.number} has no is it live card yet: check the deploy and make the card (mcp__is-it-live__card)`)
  else if (isUnmeasured(d)) out.push(`the deploy is unmeasured: ${d.unmeasured}`)
  else if (isUnreadable(d)) unread('the deploy verdict', d)
  else {
    // A state outside the four is a contract the mods disagree on: never read as finished (L42).
    const left = Object.prototype.hasOwnProperty.call(DEPLOY_LEFT, d.state) ? DEPLOY_LEFT[d.state] : `is it live answered a state wind down does not know (${String(d.state)})`
    if (left) out.push(left)
  }
  // Dan's answer to leave the branch as it is (#1074) keeps it here and any worktree on it, which can
  // stand under another session; the branch on GitHub holds no checkout, so it is still cleaned.
  const keptHere = !!r.branchLeft
  // Each check, and whether it is of this checkout, which his answer keeps.
  const checks: [string, boolean | Unreadable, string, boolean][] = [
    [`whether ${r.branch} is gone here`, r.branchHere, `the branch ${r.branch} still exists here`, true],
    [`whether ${r.branch} is gone from GitHub`, r.branchOnGitHub, `the branch ${r.branch} still exists on GitHub`, false],
    [`whether a worktree is still on ${r.branch}`, r.worktreeOnBranch, `a worktree is still on ${r.branch}`, true],
  ]
  for (const [question, v, still, local] of checks) {
    if (local && keptHere) continue
    if (isUnreadable(v)) unread(question, v)
    else if (v) out.push(still)
  }
  for (const i of r.pr.issues) if (i.state !== 'CLOSED') out.push(issueOpen(i.number, r.pr.number, i.left))
  return out
}

/**
 * Whether this reading is a PR left as it is on Dan's own choice: still open, chosen at the commit it
 * is on now (#917), or closed without merging, chosen while closed (#1033).
 */
export function settledByDan(r: Reading): boolean {
  const pr = r.pr
  if (!pr || isUnreadable(pr)) return false
  return leftByChoice(pr, r.choice)
}

/**
 * The one rule for whether a PR, in the state and at the head it was read at, is left as it is on
 * Dan's choice `d`. settledByDan asks it of a reading, and the finish check of the reading it kept from
 * an earlier check (#2433), so the two never disagree (L261).
 */
export const leftByChoice = (pr: { state: string; head?: string }, d: LeftAsIs | undefined): boolean => {
  if (!d) return false
  // Left closed on a pick of his whose picker named another number (#3779) only once GitHub has
  // said that number is no PR, which takes it off the record, and never on one not kept as his choice.
  if (isLeftClosed(d)) return pr.state === 'CLOSED' && !d.unless?.length && !d.notKept
  return pr.state === 'OPEN' && !!pr.head && pr.head === d.head
}

/**
 * Whether Dan's answer to leave this branch as it is (#1074) settled anything in this reading: less is
 * outstanding with it than without it. Only then is the branch said to be left as it is by his choice.
 */
export const settledByBranchChoice = (r: Reading): boolean => !!r.branchLeft && outstanding({ ...r, branchLeft: undefined }).length > outstanding(r).length

// MERGE RUNS IN HAND (#2901). On 2026-11-13 a session with six PRs merging through merge-when-ready
// was refused its turn end four times running, each only because its own merge runs held every look
// of the minute, so the finish check read no PR at all. A PR the minute's looks hold is in hand while
// a run of this session's is merging it, and a run is alive only where two readings agree: Claude
// Code's own list of the session's work in flight, sent with the stop (background_tasks: running or
// pending work only, each shell task with its command line), and a process running the helper for
// that PR on this Mac now (pgrep -lf). Never a log file, which outlives its run (L98). Both are read
// through mod-kit's one reader of the helper's words (#1251), so a line that only names the helper
// (a cat, a grep) runs nothing. A run naming no repository works in the folder its command starts
// in, the session's own unless the line moves first, which cannot be told, so it counts for nothing.

/** A merge-when-ready run: the PR it merges, and the repository it names in lower case, undefined for none. */
export type MergeRun = { number: number; repo: string | undefined }

/** The run mod-kit's reading of the helper's words gives: one PR number, its repository readable, lower cased here whatever the reading spells (#2958). */
export const mergeRunOf = (h: ModKitGh | undefined, moved = false): MergeRun | undefined => {
  if (!h || h.unreadable || h.named === null) return undefined
  const numbers = h.positionals.filter(p => /^\d+$/.test(p))
  if (numbers.length !== 1) return undefined
  if (h.named === undefined && moved) return undefined
  return { number: Number(numbers[0]), repo: h.named?.toLowerCase() }
}

const MOVES_FOLDER = new Set(['cd', 'pushd'])
/** The merge runs one command line starts, from mod-kit's reading of each of its commands. */
export const mergeRunsIn = (cmds: readonly Pick<Cmd, 'words' | 'mergeHelper'>[]): MergeRun[] => {
  const moved = cmds.some(c => MOVES_FOLDER.has(c.words[0] ?? ''))
  return cmds.flatMap(c => {
    const run = mergeRunOf(c.mergeHelper, moved)
    return run ? [run] : []
  })
}

/** The command lines of the shell work Claude Code lists as running (#2901), or undefined when its list is not a list. */
export const runningCommands = (raw: unknown): string[] | undefined => {
  if (!Array.isArray(raw)) return undefined
  return raw.flatMap(t => {
    const e = typeof t === 'object' && t !== null ? (t as Record<string, unknown>) : {}
    return e.status === 'running' && typeof e.command === 'string' && e.command ? [e.command] : []
  })
}

/** Each process `pgrep -lf` printed, as its words with its pid taken off. */
export const pgrepWords = (stdout: string): string[][] =>
  stdout.split('\n').flatMap(line => {
    const words = line.trim().split(/\s+/).slice(1)
    return words.length ? [words] : []
  })

/** The listed runs a running process confirms: the same PR, and the same repository named or none. */
export const liveRuns = (listed: readonly MergeRun[], running: readonly MergeRun[]): MergeRun[] =>
  listed.filter(l => running.some(r => r.number === l.number && r.repo === l.repo))

/** How the PRs in hand are said beside what is still outstanding. */
export const inHandSaid = (inHand: readonly string[]): string =>
  inHand.length ? ` Being merged by this session's own merge runs, so not read while the looks are in use: ${inHand.join('; ')}.` : ''

const ISSUE_REF = /(?:#|\bissue\s+)(\d+)\b/gi

/**
 * What winding down refuses as new work, in the words its refusal says it with. The acknowledgement
 * of turning it on (#1055) lists these same words, so it says what this guard refuses.
 */
export const NEW_WORK = { nextIssue: 'start the next issue', branch: 'start a new branch', agent: 'dispatch an agent for another issue' } as const
const agentFor = (n: number) => NEW_WORK.agent.replace('another issue', `issue #${n}`)
/** What finishing one PR means, as winding down's note and its acknowledgement (#1055) both say it. */
export const FINISHED = 'merged, its deploy live, its worktree and branch cleaned and its issues closed'

// A git command's value for a flag, given as the next word or after `=` (`-c x`, `--create=x`).
const valueOf = (args: readonly string[], flags: readonly string[]): string | undefined => {
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (flags.includes(a)) return args[i + 1]
    const eq = flags.find(f => f.startsWith('--') && a.startsWith(`${f}=`))
    if (eq) return a.slice(eq.length + 1)
  }
  return undefined
}

/**
 * The branch a git command starts, when it starts one: its name where the words give it, and whether
 * the checkout moves onto it (checkout and switch), which carries the uncommitted changes there.
 */
export const newBranchOf = (c: Cmd): { name: string | undefined; moves: boolean } | undefined => {
  const g = c.git
  const args = g?.args ?? []
  if (g?.sub === 'checkout' && args.some(a => a === '-b' || a === '-B' || a === '--orphan')) return { name: valueOf(args, ['-b', '-B', '--orphan']), moves: true }
  if (g?.sub === 'switch' && args.some(a => ['-c', '-C', '--create', '--force-create', '--orphan'].includes(a) || /^--(force-)?create=/.test(a)))
    return { name: valueOf(args, ['-c', '-C', '--create', '--force-create', '--orphan']), moves: true }
  if (g?.sub === 'worktree' && args[0] === 'add') return { name: valueOf(args, ['-b', '-B']), moves: false }
  if (g?.sub === 'branch' && args.length > 0 && !args[0]?.startsWith('-')) return { name: args[0], moves: false }
  return undefined
}

// git push's options that take a value as the next word, so it is never read as the remote.
const PUSH_VALUES = ['-o', '--push-option', '--repo', '--receive-pack', '--exec']

/**
 * The branches a call makes the session's own (#1074): one it creates, one it pushes by name (a
 * refspec's destination), and `current` for a commit or a push naming none, which is of the branch
 * checked out where it runs. A deletion and a tag name no branch.
 */
export const branchesTouched = (commands: readonly Cmd[]): { named: string[]; current: boolean } => {
  const named: string[] = []
  let current = false
  for (const c of commands) {
    const started = newBranchOf(c)
    if (started?.name) named.push(started.name)
    if (c.git?.sub === 'commit') current = true
    const push = pushSpecs(c)
    if (!push) continue
    if (!push.written) current = true
    for (const { dst } of push.specs) {
      if (dst === 'HEAD') current = true
      else if (dst) named.push(dst)
    }
  }
  return { named, current }
}

/**
 * The branches a call pushes into another branch by refspec (#2533): `git push origin HEAD:fix-pr`
 * from a local branch made only to add a commit to fix-pr's PR. `from` is the branch pushed, null for
 * HEAD (the branch checked out where it runs); a branch pushed to itself pushes into no other.
 */
export const branchesPushedInto = (commands: readonly Cmd[]): { from: string | null; to: string }[] => {
  const out: { from: string | null; to: string }[] = []
  for (const c of commands)
    for (const { src, dst } of pushSpecs(c)?.specs ?? []) {
      if (!dst || dst === 'HEAD' || src === undefined) continue
      const from = src === 'HEAD' ? null : src.replace(/^refs\/heads\//, '')
      if (from !== dst) out.push({ from, to: dst })
    }
  return out
}

// A push's refspecs that name a branch, each with its source as written (undefined when it names no
// destination apart from itself) and its destination branch, and whether it wrote any refspec at all;
// undefined for a call that is no push of branches (a deletion, tags, a mirror or all).
const pushSpecs = (c: Cmd): { written: boolean; specs: { src?: string; dst: string }[] } | undefined => {
  const g = c.git
  if (g?.sub !== 'push') return undefined
  const args = g.args
  if (args.some(a => a === '-d' || a === '--delete' || a === '--tags' || a === '--mirror' || a === '--all')) return undefined
  const words: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (PUSH_VALUES.includes(a)) i++
    else if (!a.startsWith('-')) words.push(a)
  }
  // The first word is the remote; the rest are refspecs.
  const written = words.slice(1)
  const out: { src?: string; dst: string }[] = []
  for (const spec of written) {
    const s = spec.replace(/^\+/, '')
    const colon = s.includes(':')
    const src = colon ? s.slice(0, s.indexOf(':')) : undefined
    const dst = (colon ? s.slice(s.indexOf(':') + 1) : s).replace(/^refs\/heads\//, '')
    // An empty source deletes the branch; a tag is no branch.
    if (colon && !src) continue
    if (dst.startsWith('refs/')) continue
    out.push({ ...(src !== undefined ? { src } : {}), dst })
  }
  return { written: written.length > 0, specs: out }
}

/**
 * Why winding down refuses this call as new work, or undefined. Only the starts of new work are
 * refused; everything this issue's merge, deploy and cleanup need goes through. `cleanBranches` are
 * the branches Dan agreed to as cleanup (#1051) whose files cover what is uncommitted now: starting
 * one by checkout or switch, which carry those changes onto it, is not new work. A refused start of a
 * named branch says which, so the refusal can say why his answer did not cover it.
 */
export const newWork = (call: {
  tool: string
  input: Record<string, unknown>
  commands: Cmd[]
  issues: readonly number[]
  cleanBranches?: readonly string[]
}): (Refusal & { branch?: string }) | undefined => {
  const { tool, input } = call
  if (tool === 'Skill' && String(input.skill ?? '').replace(/^.*:/, '') === 'next-issue') return { what: NEW_WORK.nextIssue }
  if (tool === 'EnterWorktree') return { what: NEW_WORK.branch }
  if (tool === 'Agent' || tool === 'Task') {
    const prompt = String(input.prompt ?? '')
    for (const m of prompt.matchAll(ISSUE_REF)) {
      const n = Number(m[1])
      if (!call.issues.includes(n)) return { what: agentFor(n) }
    }
    return undefined
  }
  if (tool !== 'Bash') return undefined
  for (const c of call.commands) {
    const started = newBranchOf(c)
    if (started) {
      if (started.moves && started.name && call.cleanBranches?.includes(started.name)) continue
      return { what: NEW_WORK.branch, ...(started.name ? { branch: started.name } : {}) }
    }
    // gh read by mod-kit's one reader (#961), past its global flags (`gh -R o/x issue develop 7`).
    if (c.gh?.sub === 'issue' && c.gh.act === 'develop') return { what: NEW_WORK.branch }
    // A flag before the subcommand the reader cannot place could hide `issue develop`, so it is refused.
    if (c.gh?.unreadable) return { what: 'run a gh command whose flags cannot be read' }
  }
  return undefined
}
