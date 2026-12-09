// The three questions winding down puts to Dan about a branch or a pull request (leave_branch,
// leave_pr_open, open_cleanup_branch): what each must carry before it is asked, and how his answer is
// read. Callers can rely on this:
// - a call names the answer the session recommends, one of the question's own, and why, or it is
//   refused in words that say what to pass (recommendFault);
// - the branch's state in the question is read here from git and GitHub (readBranchState), never
//   taken from the call, and a fact that could not be read is said as not read, never as nothing;
// - each answer's line says what it does to the branch on this Mac, its worktree and the branch on
//   GitHub, worded from the state read, by the rules winddown.ts's outstanding() applies, and says
//   of winding down's waiting only what holds whether or not the branch or pull request is the
//   session's own, which the state read does not hold;
// - an answer in Dan's own words is no choice of either answer (chosen answers undefined).
// Pure but for the commands the caller's `run` carries out.

import { MAX_QUESTION, MAX_QUESTION_ROWS, QUESTION_COLUMNS, askFault, rowsAt, shownFault, unseenIn } from './mod-kit/shown.ts'
import { STATUS_ARGS, gitQuoted, porcelainFiles } from './winddown.ts'

export type Run = (argv: string[]) => Promise<{ exitCode: number; stdout: string; stderr: string }>
export type Unread = { unread: string }
export const isUnread = (v: unknown): v is Unread => !!v && typeof v === 'object' && 'unread' in v

export type PrState = 'OPEN' | 'MERGED' | 'CLOSED'
export type PrFact = { number: number; state: PrState } | null
export type BranchState = {
  /** Whether the branch is in this Mac's copy of the repository. */
  here: boolean | Unread
  /** The folder of the worktree checked out on it, or null with none. */
  worktree: string | null | Unread
  /** That folder is the repository's own: it can be moved to another branch, never removed. */
  mainFolder?: true
  /** The files not committed in that worktree, none where no worktree is on it. */
  uncommitted: string[] | Unread
  /**
   * Commits on it here that GitHub lacks: their number, or 'not counted' where GitHub's commit is
   * not on this Mac to count from. Null when the branch is not here to compare.
   */
  unpushed: number | 'not counted' | 'not on GitHub' | null | Unread
  /**
   * Commits GitHub's copy of it holds that the branch here lacks, set only where it holds any: their
   * number, or 'at least one' where GitHub's commit is not on this Mac, so they cannot be counted.
   */
  onlyOnGitHub?: number | 'at least one'
  pr: PrFact | Unread
}

// A failed read's reason is another program's words: one line of it, short enough to sit in a list.
const MAX_WHY = 80
const why = (r: { exitCode: number; stderr: string }): string => (r.stderr.trim().split('\n')[0] ?? '').slice(0, MAX_WHY) || `exit ${r.exitCode}`
type Ran = Awaited<ReturnType<Run>>
const thrown = (err: unknown): Ran => ({ exitCode: -1, stdout: '', stderr: err instanceof Error ? err.message : String(err) })
const attempt = (run: Run, argv: string[]) => run(argv).catch(thrown)

/**
 * The commit GitHub holds for a branch, asked of GitHub itself (`remote` is origin or the
 * repository's address), since the copy of its branch kept on this Mac is as old as the last fetch.
 * Every read of a branch on GitHub goes through here. `git` runs git with the arguments given.
 */
export const githubBranch = async (git: (args: string[]) => Promise<Ran>, remote: string, branch: string): Promise<{ commit: string } | 'not on GitHub' | Unread> => {
  // Asked for by its whole reference and read by that name: git matches a name against the tail of
  // every reference, so a bare branch name is also answered by feature/<that name>.
  const ref = `refs/heads/${branch}`
  const res = await git(['ls-remote', '--exit-code', remote, ref]).catch(thrown)
  if (res.exitCode === 2) return 'not on GitHub'
  if (res.exitCode !== 0) return { unread: why(res) }
  const answered = res.stdout.split('\n').filter(l => l.trim() !== '').map(l => /^([0-9a-f]+)\t(\S+)$/.exec(l))
  // Only a whole answer of commits and references can say the branch is not among them.
  if (!answered.length || answered.includes(null)) return { unread: 'git listed the branch on GitHub in a form this tool does not know' }
  const commit = answered.find(m => m?.[2] === ref)?.[1]
  return commit ? { commit } : 'not on GitHub'
}

const PR_STATES = ['OPEN', 'MERGED', 'CLOSED'] as const
const PR_LIMIT = 30
const isPr = (p: unknown): p is { number: number; state: PrState } =>
  !!p && typeof p === 'object' && Number.isInteger((p as { number?: unknown }).number) && PR_STATES.includes((p as { state?: unknown }).state as PrState)

/** The pull request GitHub holds for a branch: the open one, else the merged one, else one closed unmerged. */
export const readPr = async (run: Run, repo: string, branch: string): Promise<PrFact | Unread> => {
  const res = await attempt(run, ['gh', 'pr', 'list', '--repo', repo, '--head', branch, '--state', 'all', '--json', 'number,state', '--limit', String(PR_LIMIT)])
  if (res.exitCode !== 0) return { unread: why(res) }
  let list: unknown
  try {
    list = JSON.parse(res.stdout)
  } catch {
    return { unread: 'GitHub answered something that is not JSON' }
  }
  if (!Array.isArray(list)) return { unread: 'GitHub answered something that is not a list' }
  // An entry that is no pull request in one of the three states is never dropped: dropped, a list of them reads as none.
  if (!list.every(isPr)) return { unread: 'GitHub listed a pull request in a form this tool does not know' }
  for (const state of PR_STATES) {
    const found = list.find(p => p.state === state)
    if (found) return { number: found.number, state }
    // As many as were asked for may not be all there are, and the open one could be among the rest.
    if (state === 'OPEN' && list.length >= PR_LIMIT) return { unread: `GitHub listed ${PR_LIMIT} pull requests for it, and may hold more` }
  }
  return null
}

const COMMIT = /^[0-9a-f]+$/

/**
 * Whether a branch is in this Mac's copy of the repository. Every read of it goes through here: the
 * questions that show it, and the finish check. `git` runs git with the arguments given.
 */
export const branchHere = async (git: (args: string[]) => Promise<Ran>, branch: string): Promise<boolean | Unread> => {
  // Asked for with no color: a git set to color always would wrap the name, and it would read as not here.
  const listed = await git(['branch', '--no-color', '--list', branch]).catch(thrown)
  // git marks the checked out branch with "* " and one in another worktree with "+ ".
  return listed.exitCode === 0 ? listed.stdout.split('\n').some(l => l.replace(/^[*+]?\s+/, '').trim() === branch) : { unread: why(listed) }
}

/** The folder of the worktree on `branch`, from `git worktree list --porcelain`, or null. */
export const worktreeOn = (porcelain: string, branch: string): string | null => {
  let folder: string | null = null
  for (const line of porcelain.split('\n')) {
    if (line.startsWith('worktree ')) folder = line.slice('worktree '.length)
    else if (line === `branch refs/heads/${branch}` && folder !== null) return folder
  }
  return null
}

/**
 * The branch's state, read now. `at` is the checkout to read this Mac's side from, or why there is
 * none to read (the branch is in another repository, say): then every fact of this Mac is unread.
 * `known` hands in a pull request the caller has just read from GitHub itself.
 */
export const readBranchState = async (run: Run, at: { root: string } | Unread, repo: string, branch: string, known?: { pr: PrFact | Unread }): Promise<BranchState> => {
  const pr = known ? known.pr : await readPr(run, repo, branch)
  if (isUnread(at)) return { here: at, worktree: at, uncommitted: at, unpushed: at, pr }
  const git = (...args: string[]) => attempt(run, ['git', '-C', at.root, ...args])
  const here = await branchHere(args => git(...args), branch)
  const trees = await git('worktree', 'list', '--porcelain')
  // git always lists the repository's own folder, so a list with no worktree in it was not read.
  const listsTrees = trees.stdout.split('\n').some(l => l.startsWith('worktree '))
  const worktree: string | null | Unread = trees.exitCode !== 0 ? { unread: why(trees) } : listsTrees ? worktreeOn(trees.stdout, branch) : { unread: 'git listed no worktree at all' }
  let uncommitted: string[] | Unread = []
  if (isUnread(worktree)) uncommitted = worktree
  else if (worktree !== null) {
    const status = await attempt(run, ['git', '-C', worktree, ...STATUS_ARGS])
    uncommitted = status.exitCode === 0 ? porcelainFiles(status.stdout) : { unread: why(status) }
  }
  let unpushed: BranchState['unpushed'] = null
  let onlyOnGitHub: BranchState['onlyOnGitHub']
  if (isUnread(here)) unpushed = here
  else if (here) {
    const ref = `refs/heads/${branch}`
    const remote = await githubBranch(args => git(...args), 'origin', branch)
    if (remote === 'not on GitHub' || isUnread(remote)) unpushed = remote
    else {
      const there = remote.commit
      const tip = await git('rev-parse', '--verify', '--quiet', ref)
      const mine = tip.stdout.trim()
      if (tip.exitCode !== 0) unpushed = { unread: why(tip) }
      // Two commits are compared, never two answers that happen to match.
      else if (!COMMIT.test(mine)) unpushed = { unread: 'git named no commit for the branch here' }
      else if (mine === there) unpushed = 0
      else {
        // git answers 1, and says nothing, for a commit that is not among this Mac's.
        const has = await git('cat-file', '-e', there)
        if (has.exitCode === 1 && !has.stderr.trim()) {
          // GitHub holds that commit and this Mac does not, and nothing is counted from a commit not here.
          unpushed = 'not counted'
          onlyOnGitHub = 'at least one'
        } else if (has.exitCode !== 0) unpushed = { unread: why(has) }
        else {
          // The commits only the branch here holds, then the commits only GitHub's copy holds.
          const sides = await git('rev-list', '--count', '--left-right', `${ref}...${there}`)
          const counted = /^(\d+)\t(\d+)$/.exec(sides.stdout.trim())
          if (sides.exitCode !== 0) unpushed = { unread: why(sides) }
          else if (!counted) unpushed = { unread: 'git counted the commits between the branch here and the one on GitHub in a form this tool does not know' }
          // Two different commits have a commit between them, so none counted is no count.
          else if (!Number(counted[1]) && !Number(counted[2])) unpushed = { unread: 'git counted no commit between the branch here and a different one on GitHub' }
          else {
            unpushed = Number(counted[1])
            if (Number(counted[2])) onlyOnGitHub = Number(counted[2])
          }
        }
      }
    }
  }
  // git lists the repository's own folder first.
  const mainFolder = typeof worktree === 'string' && trees.stdout.split('\n')[0] === `worktree ${worktree}`
  return { here, worktree, ...(mainFolder ? { mainFolder: true as const } : {}), uncommitted, unpushed, ...(onlyOnGitHub ? { onlyOnGitHub } : {}), pr }
}

/** What GitHub's copy of the branch holds that the branch here does not, where the two were compared: 0 for nothing. */
const onlyThere = (s: BranchState): number | 'at least one' =>
  // Never less than the state holds: nothing counted from here means GitHub holds a commit this Mac lacks.
  s.unpushed === 'not counted' ? 'at least one' : typeof s.unpushed === 'number' ? (s.onlyOnGitHub ?? 0) : 0

const count = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`
const PR_SAID: Record<PrState, string> = { OPEN: 'open', MERGED: 'merged', CLOSED: 'closed without merging' }

// The reason a read failed is written out once in a list of facts: a fact under it that failed for
// the same reason points at it, since each reason written again is a row or two of the dialog.
// With `cut`, a reason is shown by its start alone, behind a mark that it is cut: the fact that the
// read failed is said whole either way, and so is every warning an answer draws from it.
type Said = { at: Map<string, string>; last?: string; cut: boolean }
const noneSaid = (cut = false): Said => ({ at: new Map(), cut })
const CUT = '...'
/** The most characters a failed read's reason is shown in where the whole does not fit, its mark counted: its line then takes one row of the dialog. */
export const SHORT_WHY = 38
const notRead = (u: Unread, said: Said, line: string): string => {
  const at = said.at.get(u.unread)
  const last = said.last
  said.last = u.unread
  if (at === undefined) {
    said.at.set(u.unread, line)
    return `could not be read (${said.cut && u.unread.length > SHORT_WHY ? `${u.unread.slice(0, SHORT_WHY - CUT.length).trimEnd()}${CUT}` : u.unread})`
  }
  return last === u.unread ? 'could not be read either, for the same reason' : `could not be read either, for the reason "${at}" gives`
}

/** The most characters a folder's path cut short is shown in, its mark counted: less than a row of the dialog. */
export const SHORT_PATH = 60
/**
 * A folder's path as a question shows it where it does not fit whole: cut to its end behind a mark
 * that it is cut, since the end of a path is what tells folders apart, and cut at a slash where
 * that leaves a name whole. A path short enough already stays whole. Where a cut at a slash would
 * leave the folder's own name alone, the end of its parent's name stays with it, since a last name
 * like "wt" tells no folder apart, and so does it where the whole names left would fill less than
 * half the room. A question shows one folder, so each is cut by its own length: two folders that
 * differ only before the cut read the same, each in its own question, beside the repository and
 * the branch that question names.
 */
export const shortPath = (path: string): string => {
  if (path.length <= SHORT_PATH) return path
  const end = path.slice(path.length - (SHORT_PATH - CUT.length))
  // A cut between the two code units of one character leaves half of it, which the dialog's check refuses.
  const tail = /^[\uDC00-\uDFFF]/.test(end) ? end.slice(1) : end
  const slash = tail.indexOf('/')
  const names = tail.slice(slash)
  return `${CUT}${slash > 0 && slash < tail.lastIndexOf('/') && names.length * 2 >= tail.length ? names : tail}`
}
/**
 * The forms a question is tried in, in this order, until one fits the dialog: the folder by its
 * whole path and every reason whole; the folder's path cut short; that, and every reason cut short.
 */
type Fit<F> = { folder: F; cut: boolean }
const fitsOf = <F extends string | null | Unread>(folder: F): Fit<F | string>[] => {
  const short = typeof folder === 'string' ? shortPath(folder) : folder
  return [{ folder, cut: false }, { folder: short, cut: false }, { folder: short, cut: true }]
}

const hereLine = (s: BranchState, said: Said): string =>
  `- On this Mac: ${
    isUnread(s.here) ? notRead(s.here, said, 'On this Mac')
    : !s.here ? 'the branch is not here'
    : isUnread(s.worktree) ? `the branch is here, and whether a worktree is on it ${notRead(s.worktree, said, 'On this Mac')}`
    : s.worktree && s.mainFolder ? `the branch is here, checked out in the repository's main folder, ${s.worktree}`
    : s.worktree ? `the branch is here, with a worktree at ${s.worktree}`
    : 'the branch is here, with no worktree'
  }.`
// Gone from GitHub means never pushed only while no pull request merged it: a merged one's branch is
// deleted there as a matter of course, and a squash merge leaves nothing to compare its commits with.
const mergedPr = (s: BranchState) => (!isUnread(s.pr) && s.pr?.state === 'MERGED' ? s.pr : null)
const goneSaid = (s: BranchState): string => {
  const merged = mergedPr(s)
  if (merged) return `not compared, as the branch is no longer on GitHub (pull request #${merged.number} is merged)`
  return isUnread(s.pr) ? 'the branch is not on GitHub, and whether a pull request merged it could not be read' : 'the whole branch, which is not on GitHub'
}
// Every file is named or none is: a list cut short would show some of what an answer is about and hide the rest.
// Names go unshown for their size or for a character the dialog does not show, so the words give neither as the cause.
const uncommittedLine = (s: BranchState, names: boolean, said: Said): string =>
  `- Not committed: ${
    isUnread(s.uncommitted) ? notRead(s.uncommitted, said, 'Not committed')
    : !s.uncommitted.length ? 'nothing'
    : `${count(s.uncommitted.length, 'file', 'files')}${names ? ` (${s.uncommitted.join(', ')})` : `, whose ${s.uncommitted.length === 1 ? 'name' : 'names'} this question does not show`}`
  }.`

/**
 * What deleting the branch on GitHub loses where no pull request is merged first to carry its
 * commits (none, a merged one, one that could not be read): whatever GitHub's copy holds that the
 * branch here does not. It is said once, in the state line of the commits it is about, and every
 * answer that deletes the branch there, or may, points at it (LOSS_ABOVE). A number is said only
 * where it was counted.
 */
const lostOnGitHub = (s: BranchState): string => {
  const unmerged = isUnread(s.pr) || s.pr === null || s.pr.state === 'MERGED'
  if (!unmerged || s.unpushed === 'not on GitHub') return ''
  const merged = mergedPr(s)
  // Only what no other branch holds is said to be lost. The commits GitHub's copy holds that the
  // branch here lacks can be another branch's too (GitHub's "Update branch" merges main into the
  // copy), and those stay where they are, so the loss is never said of every commit counted.
  // Not here, or not read, the branch was not compared: a merged pull request kept what it merged, and no more.
  if (s.unpushed === null || isUnread(s.unpushed))
    return `. Deleting it on GitHub loses ${merged ? `any commit only there that pull request #${merged.number} did not merge` : 'every commit that is only there'}`
  if (!onlyThere(s)) return ''
  return `: deleting that copy loses what only it holds, unless ${merged ? `pull request #${merged.number} merged it` : 'saved first'}`
}
/** Said in an answer that deletes the branch on GitHub, or may, where the state line above names what that loses. */
const LOSS_ABOVE = ', with the loss said above'
const lossAbove = (s: BranchState) => (lostOnGitHub(s) ? LOSS_ABOVE : '')

// Both sides of a difference are shown: what only the branch here holds, and what only GitHub's copy does.
const unpushedLine = (s: BranchState, said: Said): string => {
  const there = onlyThere(s)
  const loss = lostOnGitHub(s)
  return `- Not pushed: ${
    isUnread(s.unpushed) ? notRead(s.unpushed, said, 'Not pushed')
    : s.unpushed === null ? 'nothing to compare, as the branch is not on this Mac'
    : s.unpushed === 'not on GitHub' ? goneSaid(s)
    : s.unpushed === 'not counted' ? "not counted, as GitHub's copy has at least one commit this Mac lacks"
    : there ? `${s.unpushed ? count(s.unpushed, 'commit', 'commits') : 'nothing'}. GitHub's copy has ${there === 'at least one' ? 'at least one commit' : count(there, 'commit', 'commits')} the branch here lacks`
    : s.unpushed === 0 ? 'nothing, GitHub has every commit'
    : count(s.unpushed, 'commit', 'commits')
  }${loss}.`
}
const prLine = (s: BranchState, said: Said, more = ''): string =>
  `- Pull request: ${isUnread(s.pr) ? notRead(s.pr, said, 'Pull request') : s.pr === null ? 'none' : `#${s.pr.number}, ${PR_SAID[s.pr.state]}${more}`}.`

/** The state as Dan reads it, one fact a line. With `names` every file is named; without, they are counted and none is. */
export const stateLines = (s: BranchState, names = true, cut = false): string[] => {
  const said = noneSaid(cut)
  return [hereLine(s, said), uncommittedLine(s, names, said), unpushedLine(s, said), prLine(s, said)]
}

const READ_NOW = 'Read just now, from this Mac and GitHub:'

// ---- The recommendation ----

export const RECOMMENDED = ' (Recommended)'
export const BRANCH_ANSWERS = ['Leave it as it is', 'Clean it up'] as const
export const PR_ANSWERS = { OPEN: ['Leave it open', 'Merge it'], CLOSED: ['Leave it closed', 'Reopen it'] } as const
export const CLEANUP_ANSWERS = ['Open it', 'Do not'] as const
/** The longest reason asked with: two rows of the dialog, so the answers' own lines stay in view. */
export const MAX_REASON = 160

const quoted = (answers: readonly string[]) => answers.map(a => `"${a}"`).join(' or ')

/** The reason as it is shown: one line, with no full stop of its own. */
export const reasonOf = (input: { reason?: unknown }): string => String(input.reason ?? '').replace(/\s+/g, ' ').trim().replace(/[.?]+$/, '')

/** Why a call cannot be asked as it is, in words that say what to pass, or undefined when it can. */
export const recommendFault = (input: { recommend?: unknown; reason?: unknown }, answers: readonly string[]): string | undefined => {
  const pass = `Pass recommend, the answer you recommend to Dan, as exactly ${quoted(answers)}, and reason, one or two plain sentences (at most ${MAX_REASON} characters) saying why you recommend it`
  const recommend = String(input.recommend ?? '').trim()
  if (!recommend) return `This question is asked only with a recommendation. ${pass}.`
  if (!answers.includes(recommend)) return `"${recommend}" is not an answer this question offers. ${pass}.`
  const reason = reasonOf(input)
  if (!reason) return `This question is asked only with the reason for the recommendation. ${pass}.`
  if (reason.length > MAX_REASON) return `The reason is ${reason.length} characters, and at most ${MAX_REASON} are shown beside the answers. ${pass}.`
  return undefined
}

/** The answers as the picker draws them: the recommended one first, and marked. */
export const optionsFor = (answers: readonly string[], recommend: string): string[] => [`${recommend}${RECOMMENDED}`, ...answers.filter(a => a !== recommend)]

/** Which of the answers Dan picked, or undefined when he answered in his own words. */
export const chosen = (answer: string, answers: readonly string[]): string | undefined => answers.find(a => answer === a || answer === `${a}${RECOMMENDED}`)

/** What the session is told when Dan answered in his own words: nothing is decided, and what holds meanwhile. */
export const notAnswered = (words: string, still: string): string =>
  `Dan has not answered: he wrote "${words}". That is not a choice of either answer, so nothing is recorded as his decision and neither answer may be acted on: ${still}. Answer what he wrote, then ask him again with this tool.`

const recommends = (recommend: string, reason: string) => `Claude recommends "${recommend}": ${reason}.`

/**
 * The question, or why it would not reach Dan whole (the dialog's own limits, shown.ts). Beside the
 * question stands what its recorded answer covers (`A`), built with the text in one step from the
 * one state read: a tool records that value and keeps no list of its own, so a record holds
 * nothing the question did not show.
 */
export type Drawn<A = Record<never, never>> = ({ question: string } & A) | NotDrawn
/**
 * Why a question is not drawn, and the room its state leaves the reason. `room` is how many
 * characters of the reason passed fit: the question is drawn with its first `room` characters, 0
 * where it is drawn with none. `any` is the length at which every reason fits, whatever its words,
 * a character outside ASCII counted as two: how rows wrap depends on the words, so another reason
 * of `room` characters may not fit.
 */
export type NotDrawn = { fault: string; room: number; any: number }
/**
 * What a session is told when a question is not drawn, with what still holds. A question the dialog
 * would cut is never asked in part: Dan would be answering what he could not read. The room is said
 * in numbers, so a session need not try lengths to learn whether any reason fits.
 */
export const notWhole = (d: NotDrawn, still: string, way = ''): string =>
  `The question would not reach Dan whole (${d.fault}), so he was not asked and nothing was recorded: ${still}. ${
    d.room > 0
      ? `This reason fits when cut to its first ${d.room} characters${d.any > 0 ? `, and so does any reason of at most ${d.any} characters, whatever its words (a character outside ASCII counting as two)` : ''}.`
      : `No reason fits, however short: tell Dan that this question cannot be drawn, and why.${way && ` ${way}`}`
  }`
/**
 * The longest reason sure to fit a question drawn here with an empty one, whatever its words,
 * counted in columns as the dialog's rows are. The reason's line holds `lead` columns before the
 * reason and a full stop after it. Two rows one after the other hold more than a row's width
 * between them, since a word starts a row only where it did not fit the row before: that gives the
 * least width a line of so many rows has, and a reason short of it cannot take them.
 */
export const anyRoom = (empty: string, lead: number): number => {
  const rows = MAX_QUESTION_ROWS - rowsAt(empty) + 1
  if (rows < 1) return 0
  const pair = QUESTION_COLUMNS + 1
  const least = (m: number) => (m % 2 ? lead + ((m - 1) / 2) * pair : Math.max((m / 2) * pair, lead + ((m - 2) / 2) * pair + 1))
  return Math.max(0, Math.min(least(rows + 1) - lead - 2, MAX_QUESTION - empty.length))
}
// A start of the reason that is drawn, every shorter start is too (a row never empties as words are
// added to it, and text never shortens), so the longest one is found by halving. The whole reason
// is known not to be drawn.
const longestStart = (reason: string, isDrawn: (start: string) => boolean): number => {
  let fits = 0
  let over = reason.length
  while (over - fits > 1) {
    const half = Math.floor((fits + over) / 2)
    if (isDrawn(reason.slice(0, half))) fits = half
    else over = half
  }
  return fits
}
const fitted = <V extends { question: string }>(r: Recommended, variantsOf: (reason: string) => readonly V[], answers: readonly string[]): V | NotDrawn => {
  // A reason is drawn without a space at its end, which a cut can leave there: the space would stand
  // before the full stop and take a column of its own.
  const at = (reason: string) => drawn(variantsOf(reason.trimEnd()), optionsFor(answers, r.recommend))
  const whole = at(r.reason)
  if (!('fault' in whole)) return whole
  const lead = recommends(r.recommend, '').length - 1
  return {
    fault: whole.fault,
    room: longestStart(r.reason, start => !('fault' in at(start))),
    any: Math.min(MAX_REASON, Math.max(0, ...variantsOf('').map(v => anyRoom(v.question, lead)))),
  }
}

/**
 * Where Claude Code's dialog cuts a question, in UTF-16 code units (shown.ts, at MAX_QUESTION):
 * text of this length is drawn whole, and longer text is not.
 */
export const DIALOG_CUT = 2000

/**
 * Why Dan would not read every character of one line of text as it is written, or undefined when
 * he would: the dialog's check of each text (shownFault), made a word at a time. That check
 * judges size before markup, and a word at a time finds the same markup: none it refuses holds a
 * space. Its limits of size then hold each word and never the line, whose length is the caller's
 * to hold. A backtick is read as a space, so no code span is made out and what one would hold is
 * judged too, toward refusing.
 */
const lineFault = (line: string): string | undefined => {
  if (line.includes('\n')) return 'it holds a line break'
  const unseen = unseenIn(line)
  if (unseen) return `character ${unseen.at} of it is ${unseen.code}, ${unseen.what}`
  for (const word of line.replaceAll('`', ' ').split(' ')) {
    const fault = shownFault(word)
    if (fault !== undefined) return `in its word ${JSON.stringify(word)}, ${fault.replace(CODE_ADVICE, NO_CODE_HERE)}`
  }
  return undefined
}
// The dialog's check ends a fault of markup by saying to quote the text as code. No code span is
// made out in a line judged here, so that advice would send the session to what is refused again.
const CODE_ADVICE = /\. Code in backticks on one line is drawn as written, .*$/
const NO_CODE_HERE = '. Reword it: in one sentence, text in backticks is judged like any other'

// A character no text Dan reads may hold as it is: one he cannot see, and the three that every
// markup lineFault refuses is written with.
const notShown = (c: string): boolean => c === '\n' || c === '\t' || '<]&'.includes(c) || unseenIn(c) !== undefined
// Printable ASCII without those three markup characters holds no character lineFault refuses, and
// nearly every name is that, so the files of a long list are not each judged a word at a time.
const PLAIN_NAME = /^[ -%'-;=-\\^-~]*$/
// A name left as it is while it holds one of the two characters the quoted form is written with
// could be spelled exactly like the quoted form of another file.
const QUOTING_MARK = /["\\]/
// A plain space at either end of a name, or a name of nothing else: left as it is, nobody could
// see where the name starts or ends in a list.
const END_SPACE = /^ | $/
/**
 * A file's name as the cleanup question shows it. A name Dan would read as written stands as it
 * is. Any other is quoted as git quotes a name (gitQuoted), in double quotes with each character
 * of notShown behind a backslash, so it is neither left out nor shown as something else, and two
 * files whose names differ only in such a character read as two. The name is judged where it
 * stands in a list, after other text and before a comma, so a tab at its end is no indentation.
 */
export const shownName = (name: string): string =>
  !QUOTING_MARK.test(name) && !END_SPACE.test(name) && (PLAIN_NAME.test(name) || lineFault(`.${name},`) === undefined) ? name : `"${gitQuoted(name, notShown)}"`
/** Said once in a question that shows a name quoted, so Dan knows how to read it. */
export const QUOTED_NOTE = 'A name in double quotes holds a character that might not show here as written: each such character is written with backslashes.'
/** Said in its place where a name is quoted for a space at an end, which no backslash is written for. */
export const SPACED_NOTE =
  'A name in double quotes starts or ends with a space, which the quotes show, or holds a character that might not show here as written: each such character is written with backslashes.'
/** The files of a question as it shows them, with the note to say after them where any is quoted, a space before it. */
const shownFiles = (files: readonly string[]): { names: string; note: string } => {
  const shown = files.map(shownName)
  const quoted = shown.some((s, i) => s !== files[i])
  return { names: shown.join(', '), note: quoted ? ` ${files.some(f => END_SPACE.test(f)) ? SPACED_NOTE : QUOTED_NOTE}` : '' }
}
const drawn = <V extends { question: string }>(variants: readonly V[], options: readonly string[]): V | { fault: string } => {
  let fault = ''
  let last = ''
  for (const variant of variants) {
    // Two forms that come to the same words are judged once.
    if (variant.question === last) continue
    last = variant.question
    const bad = askFault({ questions: [{ question: variant.question, header: 'Plugin', options: options.map(label => ({ label, description: '' })), multiSelect: false }] })
    if (!bad) return variant
    fault = `${bad.what}: ${bad.fault}`
  }
  return { fault }
}

/**
 * The uncommitted files a "Leave it as it is" answer covers, as the question showed them: each by
 * its name, or, where the question does not show them, their number alone and no name.
 */
export type Covers = { files: string[]; unnamed: number }
const COVERS_NOTHING: Covers = { files: [], unnamed: 0 }

/** What the session is told his answer covers of the uncommitted files. */
export const coversSaid = (c: Covers): string =>
  c.files.length ? `, with ${c.files.join(', ')} uncommitted`
  : c.unnamed ? `, with ${count(c.unnamed, 'file', 'files')} uncommitted that the question counted and did not name: his answer covers no more than ${c.unnamed}`
  : ''

// ---- leave_branch ----

type Recommended = { recommend: string; reason: string }
const heldBy = (s: BranchState) => (!isUnread(s.pr) && s.pr && s.pr.state !== 'MERGED' ? `pull request #${s.pr.number}` : '')

// What deleting the branch on this Mac loses; what deleting it on GitHub loses is the state line's
// to say (lostOnGitHub). It never says less than the state lines do: a fact that could not be read,
// or commits that could not be counted, are said as something that may be lost. `held` names a
// pull request that is open or closed without merging: GitHub keeps its commits with it, whatever
// becomes of the branch.
const lost = (s: BranchState, it: 'it' | 'the branch' = 'it', held = heldBy(s)): string => {
  const parts: string[] = []
  // Moving the main folder to another branch carries its uncommitted files along: only a removed worktree loses them.
  const filesAtRisk = !s.mainFolder
  if (!isUnread(s.uncommitted) && s.uncommitted.length && filesAtRisk) parts.push(`the ${count(s.uncommitted.length, 'file', 'files')} not committed`)
  if (typeof s.unpushed === 'number' && s.unpushed > 0) parts.push(`the ${count(s.unpushed, 'commit', 'commits')} not pushed`)
  if (s.unpushed === 'not on GitHub' && !mergedPr(s))
    parts.push(held ? `any commit on it that ${held} does not hold` : isUnread(s.pr) ? 'every commit on it that was never merged, as none is on GitHub' : 'every commit on it, as none is on GitHub')
  const known = parts.length ? ` Deleting ${it} loses ${parts.join(' and ')}, unless saved first.` : ''
  const notCounted = s.unpushed === 'not counted' ? ` Commits only here were not counted, so deleting ${it} may lose some.` : ''
  const files = isUnread(s.uncommitted) && filesAtRisk
  const commits = isUnread(s.unpushed)
  const unread =
    files && commits ? ` Its files not committed and commits not pushed could not be read, so deleting ${it} may lose either.`
    : files ? ` Its files not committed could not be read, so deleting ${it} may lose some.`
    : commits ? ` Its commits not pushed could not be read, so deleting ${it} may lose some.`
    : ''
  return `${known}${notCounted}${unread}`
}
const hasWorktree = (s: BranchState) => typeof s.worktree === 'string'
// The main folder's path is in the state line, so the answers name the folder and not its path again.
const MAIN = 'the main folder'
// GitHub is asked for the branch only when it is here to compare: otherwise its presence there was
// not read, whatever its pull request. Even an open one's may not be there: one opened from a fork
// has its branch in the fork, which is not the repository that would be asked.
const onGitHub = (s: BranchState) => (s.unpushed === null || isUnread(s.unpushed) ? ' if it is there' : '')

/**
 * What "Leave it as it is" does, by the pull request read, and what it covers of the uncommitted
 * files. With `above`, the files it covers are every file the state line above it names, and it
 * points at them there in place of naming each a second time.
 */
export const leaveBranchSaid = (s: BranchState, covers: Covers = COVERS_NOTHING, above = false): string => {
  const pr = isUnread(s.pr) ? null : s.pr
  // Only what was read is said to stay: a branch that is not here, or was not read, is not named as kept.
  const kept =
    isUnread(s.here) ? 'nothing on this Mac is deleted, and whether the branch is here could not be read'
    : !s.here ? 'nothing on this Mac is deleted, and the branch is not here'
    : s.mainFolder ? `the branch stays on this Mac, with ${MAIN} on it`
    : isUnread(s.worktree) ? 'the branch stays on this Mac, with any worktree on it'
    : `the branch${hasWorktree(s) ? ' and its worktree stay' : ' stays'} on this Mac`
  // Each sentence states the rule the finish check applies to what is recorded, names by name and a
  // number by number, and only the half of it that holds with or without a pull request: the finish
  // check waits on uncommitted files only while it holds no pull request for the session, so no
  // sentence says a wait is ended or that another file asks again.
  const those = covers.files.length === 1 ? 'that file' : `those ${covers.files.length} files`
  const covered =
    covers.files.length
      ? ` This answer also covers ${above ? those : covers.files.join(', ')}, and no other file: winding down does not wait for ${covers.files.length === 1 ? 'it' : 'them'} to be committed.`
      : covers.unnamed
        ? ` Winding down does not wait on this session's files, not named here, while ${covers.unnamed} or fewer are uncommitted.`
        : ''
  // A branch read as not on GitHub has nothing there to delete, whatever its pull request turns out to be.
  if (isUnread(s.pr) && s.unpushed === 'not on GitHub') return `Leave it as it is: ${kept}. The branch is not on GitHub, so nothing there is deleted.${covered}`
  if (isUnread(s.pr)) return `Leave it as it is: ${kept}. Claude may still delete the branch on GitHub${onGitHub(s)}${lossAbove(s)}, as its pull request could not be read.${covered}`
  // What winding down waits on depends on whose branch this is, which the state read does not
  // hold: it waits on nothing of a branch that is not the session's, and has Claude delete a merged
  // branch on GitHub only where the session's own pull request merged it. So these sentences say
  // what holds either way: that it does not wait, never that a wait ends or goes on, and "may".
  if (pr?.state === 'MERGED')
    return `Leave it as it is: ${kept}.${s.unpushed === 'not on GitHub' ? '' : ` Claude may still delete the branch on GitHub${onGitHub(s)}${lossAbove(s)}, as pull request #${pr.number} is merged.`}${covered}`
  // An open pull request, or one closed without merging: the answer keeps what is on this Mac and
  // no more. A pull request of the session is still merged, and its branch on GitHub then deleted,
  // so nothing is said to stay there. The merge carries every commit GitHub holds, so none is lost.
  if (pr) {
    const waits = s.here === true ? ' Winding down does not wait on the branch here.' : ''
    const merge = pr.state === 'OPEN' ? 'once that is merged' : 'if that is reopened and merged'
    const there = s.unpushed === 'not on GitHub' ? '' : `: ${merge}, Claude may still delete the branch on GitHub${onGitHub(s)}`
    return `Leave it as it is: ${kept}.${waits} This answer settles nothing about pull request #${pr.number}${there}.${covered}`
  }
  return `Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch.${covered}`
}

/** What "Clean it up" does, by the pull request read. */
export const cleanBranchSaid = (s: BranchState): string => {
  const local =
    isUnread(s.here) ? 'Claude deletes the branch on this Mac if it is here, with any worktree on it. Whether it is here could not be read.'
    : !s.here ? 'Nothing of it is on this Mac to delete.'
    : s.mainFolder ? `Claude moves ${MAIN} to another branch, then deletes this branch on this Mac.`
    : isUnread(s.worktree) ? 'Claude deletes the branch on this Mac, and removes its worktree if it has one, which could not be read.'
    : `Claude deletes the branch on this Mac${hasWorktree(s) ? ' and removes its worktree' : ''}.`
  // The branch on GitHub is named as deleted only where it was read as there; where GitHub was not
  // asked it is "if it is there". An open pull request's branch can be read as not there too: one
  // opened from a fork has its branch in the fork, which is not the repository that was asked.
  const gone = s.unpushed === 'not on GitHub'
  const ifThere = onGitHub(s) && `,${onGitHub(s)}`
  // An open or closed pull request is merged first, which carries every commit GitHub's copy holds.
  // With none, a merged one or one that could not be read, the branch on GitHub goes as it stands,
  // and the answer points at what the state line says that loses.
  const loss = lossAbove(s)
  const github = isUnread(s.pr)
    ? gone
      ? ' The branch is not on GitHub, so nothing is left there to delete. Whether it has a pull request could not be read.'
      : ` The branch on GitHub may be deleted too${ifThere}${loss}, as its pull request could not be read.`
    : s.pr === null
      ? gone
        ? ' It has no pull request and is not on GitHub, so nothing is left there to delete.'
        : ` It has no pull request, so Claude also deletes the branch on GitHub${onGitHub(s)}${loss}, or opens and merges a pull request for it.`
      : s.pr.state === 'MERGED'
        ? `${gone ? '' : ` The branch on GitHub is deleted too${ifThere}${loss}.`}${loss ? '' : ` Pull request #${s.pr.number} is merged, so its work is kept.`}`
        : s.pr.state === 'OPEN'
          ? gone
            ? ` Pull request #${s.pr.number} is merged first. The branch is not on GitHub, so nothing is left there to delete.`
            : ` Pull request #${s.pr.number} is merged first, and the branch on GitHub is deleted too${ifThere}.`
          : gone
            ? ` GitHub reopens no pull request whose branch is gone, so the branch is pushed there again first: pull request #${s.pr.number} is then reopened and merged, and the branch on GitHub is deleted too.`
            : ` Pull request #${s.pr.number} is reopened and merged first, then the branch on GitHub is deleted${ifThere}.`
  return `Clean it up: ${local}${github}${lost(s)}`
}

/**
 * The branch question. `own` says which of the uncommitted files this session wrote, which alone
 * winding down waits on. `leaves` is what his "Leave it as it is" covers of them, to be recorded as it stands.
 */
export const branchQuestion = (q: { branch: string; repo: string; state: BranchState; own: readonly string[] } & Recommended): Drawn<{ leaves: Covers }> => {
  // Cut from the list the state line shows, so no file the question does not show can be covered.
  const own = isUnread(q.state.uncommitted) ? [] : q.state.uncommitted.filter(f => q.own.includes(f))
  // Every file the state line names is one the answer covers: only then can the answer point at
  // "those files" above it and mean exactly the covered ones.
  const allOwn = own.length > 0 && !isUnread(q.state.uncommitted) && own.length === q.state.uncommitted.length
  // The files are named in the state line and again in the answer; named in the state line alone,
  // which fits a longer list; or, where no naming fits, counted in both, and covered as a number.
  // A path or a reason is cut short (fitsOf) before any file goes unnamed, since that changes
  // nothing an answer covers.
  type How = 'named twice' | 'named above' | 'counted'
  const variant = (how: How, fit: Fit<BranchState['worktree']>, reason: string) => {
    const names = how !== 'counted'
    const leaves: Covers = names ? { files: own, unnamed: 0 } : { files: [], unnamed: own.length }
    const state = { ...q.state, worktree: fit.folder }
    const question = [
      `Leave the branch ${q.branch} in ${q.repo} as it is, or clean it up?`,
      READ_NOW,
      ...stateLines(state, names, fit.cut),
      recommends(q.recommend, reason),
      leaveBranchSaid(state, leaves, how === 'named above'),
      cleanBranchSaid(state),
    ].join('\n')
    return { question, leaves }
  }
  const named: How[] = ['named twice', ...(allOwn ? ['named above' as const] : [])]
  const fits = fitsOf(q.state.worktree)
  return fitted(q, reason => [...fits.flatMap(f => named.map(how => variant(how, f, reason))), ...fits.map(f => variant('counted', f, reason))], BRANCH_ANSWERS)
}

/** The question in one line, for the morning report when Dan is asleep. */
export const shortQuestion = (first: string, r: Recommended): string => `${first} ${recommends(r.recommend, r.reason)}`

// ---- leave_pr_open ----

/** What each answer about a pull request does. Nothing is deleted while it is left; merged, its branch is cleaned up. */
export const prAnswersSaid = (state: 'OPEN' | 'CLOSED', s: BranchState): [string, string] => {
  // Worded from the branch state read: a branch that is not here, or was not read, is not said to stay
  // or to go on this Mac, and the repository's main folder is moved to another branch, never removed.
  // The branch is said to stay on GitHub, or to be deleted there, only where it was read as there:
  // where GitHub was not asked or did not answer it is "if it is there", and one read as not there is said so.
  const maybe = onGitHub(s)
  // What follows "if it is there" is set off by a comma, so the condition reads as GitHub's alone.
  const then = (more: string) => (more && maybe ? `,${more}` : more)
  const github = s.here === true && s.unpushed === 'not on GitHub' ? '' : `on GitHub${maybe}`
  const local =
    s.mainFolder ? `on this Mac, with ${MAIN} on it`
    : isUnread(s.worktree) ? 'on this Mac, with any worktree on it'
    : `on this Mac${hasWorktree(s) ? ', with its worktree' : ''}`
  const stays =
    isUnread(s.here) ? `${github}, and on this Mac, where it could not be read`
    : !s.here ? `${github}, and is not on this Mac`
    : github ? `${github}${then(` and ${local}`)}`
    : local
  // That it is not on GitHub is said of the branch, ahead of any folder named, so it cannot read as the folder's.
  const kept = `nothing is merged or deleted. Its branch${github ? '' : ', which is not on GitHub,'} stays as it is ${stays}.`
  // GitHub reopens no pull request whose branch is gone: a closed one's branch, read as here and not
  // on GitHub, is pushed there again before anything else, and so is there to delete once merged.
  const pushedFirst = state === 'CLOSED' && s.here === true && s.unpushed === 'not on GitHub'
  const both = `on this Mac${s.unpushed === 'not on GitHub' && !pushedFirst ? '' : maybe ? `, and on GitHub${maybe}` : ' and on GitHub'}`
  const cleaned = `${
    isUnread(s.here) ? `then deletes its branch on GitHub${maybe}, and on this Mac if it is here, with any worktree on it. Whether it is here could not be read.`
    : !s.here ? `then deletes its branch on GitHub${maybe}. Nothing of it is on this Mac to delete.`
    : s.mainFolder ? `then moves ${MAIN} to another branch and deletes its branch ${both}.`
    : isUnread(s.worktree) ? `then deletes its branch ${both}${then(' and removes any worktree on it')}.`
    : `then deletes its branch ${both}${then(hasWorktree(s) ? ' and removes its worktree' : '')}.`
  }${lost(s, 'the branch', 'the pull request')}`
  // Winding down waits only on a pull request of the session's, which the state read does not hold:
  // so the leaving answers say it does not wait, never that a wait ends, and what they do not cover.
  return state === 'OPEN'
    ? [`Leave it open: ${kept} Winding down does not wait on it as it stands, and the answer covers no later push.`, `Merge it: Claude merges it, ${cleaned}`]
    : [`Leave it closed: ${kept} Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.`, `Reopen it: ${pushedFirst ? 'Claude first pushes the branch to GitHub again, which reopening needs, then reopens and merges it' : 'Claude reopens it and merges it'}, ${cleaned}`]
}

const SHORT_COMMIT = 7
/**
 * The pull request question. `head` is the commit an open one stands at, which "Leave it open" is
 * recorded against (a push after it asks again): it is shown by its first characters, and handed
 * back whole in `leaves` to be recorded. A closed one is recorded against no commit and shows none.
 */
export const prQuestion = (
  q: { pr: string; number: number; state: 'OPEN' | 'CLOSED'; head?: string; branch: string; branchState: BranchState; closedAs?: string } & Recommended,
): Drawn<{ leaves: { head: string } }> => {
  const first = q.state === 'OPEN' ? `Leave ${q.pr} open, or merge it?` : `Leave ${q.pr} closed without merging, as ${q.closedAs ?? 'it is'}, or reopen it?`
  const head = q.state === 'OPEN' ? (q.head ?? '') : ''
  const from = `${head ? ` at commit ${head.slice(0, SHORT_COMMIT)}` : ''}${q.branch ? `, from the branch ${q.branch}` : ''}`
  // The branch's state beside this pull request, whatever pull request the caller's read of the branch held.
  const read: BranchState = { ...q.branchState, pr: { number: q.number, state: q.state } }
  const variant = (names: boolean, fit: Fit<BranchState['worktree']>, reason: string) => {
    const state = { ...read, worktree: fit.folder }
    const said = noneSaid(fit.cut)
    const question = [
      first,
      READ_NOW,
      prLine(state, said, from),
      hereLine(state, said),
      uncommittedLine(state, names, said),
      unpushedLine(state, said),
      recommends(q.recommend, reason),
      ...prAnswersSaid(q.state, state),
    ].join('\n')
    return { question, leaves: { head } }
  }
  // A path or a reason is cut short before the files go unnamed, as in the branch question.
  const fits = fitsOf(read.worktree)
  return fitted(q, reason => [...fits.map(f => variant(true, f, reason)), ...fits.map(f => variant(false, f, reason))], PR_ANSWERS[q.state])
}

// ---- open_cleanup_branch ----

export type CleanupRead = {
  /** The branch the checkout holding the files is on. */
  on: string | Unread
  /** Whether the branch asked about is already on this Mac. */
  exists: boolean | Unread
}
/** What the question can be asked about: a branch read as already here is refused (cleanupAsked), never asked about. */
export type CleanupState = CleanupRead & { exists: false | Unread }

/** The state a cleanup call is asked about, or why it cannot be asked as it is, in words that say what to pass. */
export const cleanupAsked = (branch: string, read: CleanupRead): { state: CleanupState } | { fault: string } =>
  // The answer "Open it" makes the branch, and git makes none under a name a branch already has.
  read.exists === true
    ? { fault: `The branch ${branch} is already on this Mac, so it cannot be opened as a new branch: pass a name no branch has yet.` }
    : { state: { on: read.on, exists: read.exists } }

/**
 * Where the folder holding the files stands, as the one reader of a checkout the mods share
 * answers ($.modkit.branch): its branch, why it names none (a detached head, a read that failed),
 * or null in no repository.
 */
export type Checkout = { branch: string } | { unreadable: string } | null

/** The cleanup question's state. The caller hands in where the folder stands; whether the new branch exists is read here. */
export const readCleanupState = async (run: Run, root: string, branch: string, at: Checkout): Promise<CleanupRead> => {
  const git = (args: string[]) => run(['git', '-C', root, ...args])
  // Only a branch that was named is shown as one: everything else is said as what it is.
  const on: CleanupRead['on'] =
    at === null ? { unread: 'the folder is in no repository' }
    : 'unreadable' in at ? { unread: at.unreadable }
    : at.branch ? at.branch
    : { unread: 'no branch was named for the folder' }
  return { on, exists: await branchHere(git, branch) }
}

type CleanupDrawn = Drawn<{ opens: { files: string[] } }>

/**
 * The cleanup question in one sentence, for files whose names leave its lines no room for a reason.
 * A paragraph is held to the dialog's cut alone, where lines are held to its rows, so it names more
 * files: a session with that many still has a way to get them committed. It says what opening does
 * and none of the state lines: neither the folder, the branch it is on, nor whether the new branch
 * could be read. The reason stands in its parenthesis, behind the answer it is for while that
 * fits, and alone where those words would put the sentence past the cut: the answer recommended is
 * then shown by its mark among the answers only. Past the cut with the reason alone, it is not asked.
 * Each file is named as shownName shows it, so no name is why the sentence is not asked but by its length.
 */
const cleanupSentence = (q: { branch: string; files: readonly string[] } & Recommended, lines: NotDrawn): CleanupDrawn => {
  const { names, note } = shownFiles(q.files)
  const sentence = (said: string) => `Open the branch ${q.branch} to commit ${names} (${said})?${note} Winding down lets it start for these files only, and finishes it like any other PR.`
  const faultOf = (s: string) => lineFault(s) ?? (s.length > DIALOG_CUT ? `it is ${s.length} UTF-16 code units, which the dialog cuts at ${DIALOG_CUT}` : undefined)
  const alone = (reason: string) => sentence(reason.trimEnd())
  const asked = (reason: string) => [sentence(`Claude recommends "${q.recommend}": ${reason.trimEnd()}`), alone(reason)].find(s => faultOf(s) === undefined)
  const question = asked(q.reason)
  if (question !== undefined) return { question, opens: { files: [...q.files] } }
  const empty = alone('')
  return {
    fault: `${lines.fault}; and as one sentence ${faultOf(alone(q.reason))}`,
    room: longestStart(q.reason, start => asked(start) !== undefined),
    // Counted as the refusal says it, a character outside ASCII as two: no character is more code units than that.
    any: lineFault(empty) === undefined ? Math.max(0, Math.min(MAX_REASON, DIALOG_CUT - empty.length)) : 0,
  }
}

/**
 * What a session is told when the cleanup question is not asked, with the way on where no reason
 * fits: the files can be left as they are, through the question about the branch their folder is
 * on. That question covers a folder's files only by the branch the folder is on, so where none
 * was read no tool covers them, and the session is told that.
 */
export const cleanupRefused = (d: NotDrawn, branch: string, state: CleanupState): string =>
  notWhole(
    d,
    `winding down still refuses the branch ${branch}`,
    isUnread(state.on)
      ? `Their folder is on no branch that could be read (${state.on.unread}), so leave_branch covers none of these files: tell Dan that too, who can turn winding down off.`
      : `These files can be left uncommitted instead: ask Dan with leave_branch about the branch ${state.on}, which their folder is on, and winding down does not wait on the files his "Leave it as it is" covers.`,
  )

// Every file is named, never counted, and a question that cannot name them all is not asked: his
// answer lets a branch carry these files, so it is given only to names he read. `opens` hands the
// same list back to be recorded, each file by its real name whatever form the question shows it in
// (shownName). Where the names leave the lines no room for any reason, the question is asked in one
// sentence (cleanupSentence).
export const cleanupQuestion = (q: { branch: string; root: string; files: readonly string[]; state: CleanupState } & Recommended): CleanupDrawn => {
  const these = q.files.length === 1 ? 'this file' : 'these files'
  const { names, note } = shownFiles(q.files)
  // The new branch is named once, whole, in the question's first line, and pointed at after that.
  const variant = ({ folder: root, cut }: Fit<string>, reason: string) => {
    const said = noneSaid(cut)
    const question = [
      `Open the branch ${q.branch} to commit ${count(q.files.length, 'file', 'files')} this session wrote, or not?`,
      'Read just now, from this Mac:',
      `- Not committed in ${root}: ${names}.${note}`,
      `- That folder is on the branch: ${isUnread(q.state.on) ? notRead(q.state.on, said, 'That folder is on the branch') : q.state.on}.`,
      `- The new branch: ${isUnread(q.state.exists) ? notRead(q.state.exists, said, 'The new branch') : 'not on this Mac yet'}.`,
      recommends(q.recommend, reason),
      `Open it: Claude makes the new branch on this Mac, commits only ${these} on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made.${
        isUnread(q.state.exists) ? ' Whether a branch of that name is already on this Mac could not be read: if one is, this branch cannot be made.' : ''
      }`,
      // Not "winding down keeps waiting": beside a pull request of the session's it reads no uncommitted file.
      `Do not: no branch is made, on this Mac or on GitHub. ${q.files.length === 1 ? 'The file stays' : 'The files stay'} uncommitted, and this answer settles nothing about ${q.files.length === 1 ? 'it' : 'them'}.`,
    ].join('\n')
    return { question, opens: { files: [...q.files] } }
  }
  // What is recorded is the caller's own path, whichever form of it the question shows.
  const lines = fitted(q, reason => fitsOf(q.root).map(f => variant(f, reason)), CLEANUP_ANSWERS)
  // A shorter reason the lines take is the session's to pass: the lines show the state read.
  return 'fault' in lines && lines.room === 0 ? cleanupSentence(q, lines) : lines
}
