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

import { askFault } from './mod-kit/shown.ts'
import { STATUS_ARGS, porcelainFiles } from './winddown.ts'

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
const notRead = (u: Unread) => `could not be read (${u.unread})`
const PR_SAID: Record<PrState, string> = { OPEN: 'open', MERGED: 'merged', CLOSED: 'closed without merging' }

const hereLine = (s: BranchState): string =>
  `- On this Mac: ${
    isUnread(s.here) ? notRead(s.here)
    : !s.here ? 'the branch is not here'
    : isUnread(s.worktree) ? `the branch is here, and whether a worktree is on it ${notRead(s.worktree)}`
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
const uncommittedLine = (s: BranchState, names: boolean): string =>
  `- Not committed: ${
    isUnread(s.uncommitted) ? notRead(s.uncommitted)
    : !s.uncommitted.length ? 'nothing'
    : `${count(s.uncommitted.length, 'file', 'files')}${names ? ` (${s.uncommitted.join(', ')})` : `, whose ${s.uncommitted.length === 1 ? 'name does' : 'names do'} not fit in this question`}`
  }.`
// Both sides of a difference are shown: what only the branch here holds, and what only GitHub's copy does.
const unpushedLine = (s: BranchState): string => {
  const there = onlyThere(s)
  return `- Not pushed: ${
    isUnread(s.unpushed) ? notRead(s.unpushed)
    : s.unpushed === null ? 'nothing to compare, as the branch is not on this Mac'
    : s.unpushed === 'not on GitHub' ? goneSaid(s)
    : s.unpushed === 'not counted' ? "not counted, as GitHub's copy of the branch holds at least one commit that is not on this Mac"
    : there ? `${s.unpushed ? count(s.unpushed, 'commit', 'commits') : 'nothing'}. GitHub's copy of the branch holds ${there === 'at least one' ? 'at least one commit' : count(there, 'commit', 'commits')} that the branch here does not`
    : s.unpushed === 0 ? 'nothing, GitHub has every commit'
    : count(s.unpushed, 'commit', 'commits')
  }.`
}
const prLine = (s: BranchState, more = ''): string =>
  `- Pull request: ${isUnread(s.pr) ? notRead(s.pr) : s.pr === null ? 'none' : `#${s.pr.number}, ${PR_SAID[s.pr.state]}${more}`}.`

/** The state as Dan reads it, one fact a line. With `names` every file is named; without, they are counted and none is. */
export const stateLines = (s: BranchState, names = true): string[] => [hereLine(s), uncommittedLine(s, names), unpushedLine(s), prLine(s)]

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
export type Drawn<A = Record<never, never>> = ({ question: string } & A) | { fault: string }
const drawn = <V extends { question: string }>(variants: readonly V[], options: readonly string[]): V | { fault: string } => {
  let fault = ''
  for (const variant of variants) {
    const bad = askFault({ questions: [{ question: variant.question, header: 'Plugin', options: options.map(label => ({ label, description: '' })), multiSelect: false }] })
    if (!bad) return variant
    fault = `${bad.what}: ${bad.fault}`
  }
  return { fault }
}

/**
 * The uncommitted files a "Leave it as it is" answer covers, as the question showed them: each by
 * its name, or, where the names do not fit the dialog, their number alone and no name.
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
// What deleting the branch on GitHub loses where no pull request is merged first to carry its
// commits: whatever GitHub's copy holds that the branch here does not. A number is said only where
// it was counted. A comparison that could not be read is said by the caller's own sentence
// (withUnread, or lost's sentence for what could not be read), never here a second time.
const lostOnGitHub = (s: BranchState): string => {
  if (s.unpushed === 'not on GitHub' || isUnread(s.unpushed)) return ''
  const merged = mergedPr(s)
  // Not here, the branch was not compared: a merged pull request kept what it merged, and no more.
  if (s.unpushed === null) return merged ? ` Any commit there that pull request #${merged.number} did not merge is lost with it.` : ' Deleting it there loses every commit that is only on GitHub.'
  const there = onlyThere(s)
  if (!there) return ''
  const unless = merged ? `unless pull request #${merged.number} merged ${there === 'at least one' || there === 1 ? 'it' : 'them'}` : 'unless that is saved first'
  const what = there === 'at least one' ? 'at least one commit that is not on this Mac' : `the ${count(there, 'commit', 'commits')} there that the branch here lacks`
  return ` Deleting it on GitHub loses ${what}, ${unless}.`
}
// Said inside a sentence about Claude deleting the branch on GitHub, where what only GitHub holds could not be read.
const withUnread = (s: BranchState) => (isUnread(s.unpushed) ? ', and with it any commit only GitHub holds,' : '')

const heldBy = (s: BranchState) => (!isUnread(s.pr) && s.pr && s.pr.state !== 'MERGED' ? `pull request #${s.pr.number}` : '')

// What deleting the branch on this Mac loses, and with `there` what deleting it on GitHub loses too.
// It never says less than the state lines do: a fact that could not be read, or commits that could
// not be counted, are said as something that may be lost. `held` names a pull request that is open
// or closed without merging: GitHub keeps its commits with it, whatever becomes of the branch.
const lost = (s: BranchState, it: 'it' | 'the branch' = 'it', there = false, held = heldBy(s)): string => {
  const parts: string[] = []
  // Moving the main folder to another branch carries its uncommitted files along: only a removed worktree loses them.
  const filesAtRisk = !s.mainFolder
  if (!isUnread(s.uncommitted) && s.uncommitted.length && filesAtRisk) parts.push(`the ${count(s.uncommitted.length, 'file', 'files')} not committed`)
  if (typeof s.unpushed === 'number' && s.unpushed > 0) parts.push(`the ${count(s.unpushed, 'commit', 'commits')} not pushed`)
  if (s.unpushed === 'not on GitHub' && !mergedPr(s))
    parts.push(held ? `any commit on it that ${held} does not hold` : isUnread(s.pr) ? 'every commit on it that was never merged, as none is on GitHub' : 'every commit on it, as none is on GitHub')
  const known = parts.length ? ` Deleting ${it} loses ${parts.join(' and ')}, unless that is saved first.` : ''
  const notCounted = s.unpushed === 'not counted' ? ` Commits that are only here could not be counted, so deleting ${it} may lose some.` : ''
  const files = isUnread(s.uncommitted) && filesAtRisk
  const commits = isUnread(s.unpushed)
  // Where the branch on GitHub goes too, one sentence holds every commit that could not be read, on
  // this Mac and on GitHub: said apart, the two took the question past the rows the dialog shows.
  const unread =
    commits && there ? ` Its ${files ? 'files not committed, its ' : ''}commits not pushed and any commits only GitHub holds could not be read, so deleting ${it} may lose them.`
    : files && commits ? ` Whether ${it} holds files not committed or commits not pushed could not be read, so deleting ${it} may lose either.`
    : files ? ` Whether ${it} holds files not committed could not be read, so deleting ${it} may lose them.`
    : commits ? ` Whether ${it} holds commits not pushed could not be read, so deleting ${it} may lose them.`
    : ''
  return `${known}${notCounted}${unread}${there ? lostOnGitHub(s) : ''}`
}
const hasWorktree = (s: BranchState) => typeof s.worktree === 'string'
// GitHub is asked for the branch only when it is here to compare: otherwise its presence there was not read.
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
    : s.mainFolder ? `the branch stays on this Mac, and ${String(s.worktree)} stays on it`
    : isUnread(s.worktree) ? 'the branch stays on this Mac, with any worktree on it'
    : `the branch${hasWorktree(s) ? ' and its worktree stay' : ' stays'} on this Mac`
  // Each sentence states the rule the finish check applies to what is recorded, names by name and a
  // number by number, and only the half of it that holds with or without a pull request: the finish
  // check waits on uncommitted files only while it holds no pull request for the session, so no
  // sentence says a wait is ended or that another file asks again.
  const one = covers.unnamed === 1
  const those = covers.files.length === 1 ? 'that file' : `those ${covers.files.length} files`
  const covered =
    covers.files.length
      ? ` This answer also leaves ${above ? those : covers.files.join(', ')} uncommitted: winding down does not wait for ${covers.files.length === 1 ? 'it' : 'them'} to be committed, and the answer covers no other file.`
      : covers.unnamed
        ? ` This answer also leaves ${count(covers.unnamed, 'file', 'files')} this session wrote uncommitted, counted here and not named, as ${one ? 'its name does' : 'their names do'} not fit: winding down does not wait while no more than ${covers.unnamed} of this session's files ${one ? 'is' : 'are'} uncommitted, and the answer covers no more than that.`
        : ''
  // A branch read as not on GitHub has nothing there to delete, whatever its pull request turns out to be.
  if (isUnread(s.pr) && s.unpushed === 'not on GitHub') return `Leave it as it is: ${kept}. The branch is not on GitHub, so nothing there is deleted.${covered}`
  if (isUnread(s.pr)) return `Leave it as it is: ${kept}. Whether Claude still deletes the branch on GitHub${withUnread(s)} depends on its pull request, which could not be read.${lostOnGitHub(s)}${covered}`
  // What winding down waits on depends on whose branch this is, which the state read does not
  // hold: it waits on nothing of a branch that is not the session's, and has Claude delete a merged
  // branch on GitHub only where the session's own pull request merged it. So these sentences say
  // what holds either way: that it does not wait, never that a wait ends or goes on, and "may".
  if (pr?.state === 'MERGED')
    return `Leave it as it is: ${kept}.${s.unpushed === 'not on GitHub' ? '' : ` Claude may still delete the branch on GitHub${onGitHub(s)}${withUnread(s) || ','} as pull request #${pr.number} is merged.${lostOnGitHub(s)}`}${covered}`
  // An open pull request, or one closed without merging: the answer keeps what is on this Mac and
  // no more. A pull request of the session is still merged, and its branch on GitHub then deleted,
  // so nothing is said to stay there. The merge carries every commit GitHub holds, so none is lost.
  if (pr) {
    const waits = s.here === true ? ' Winding down does not wait on the branch here.' : ''
    const merge = pr.state === 'OPEN' ? 'once that is merged' : 'if that is reopened and merged'
    const there = s.unpushed === 'not on GitHub' ? '' : `: ${merge}, Claude may still delete the branch on GitHub${pr.state === 'CLOSED' ? onGitHub(s) : ''}`
    return `Leave it as it is: ${kept}.${waits} This answer settles nothing about pull request #${pr.number}${pr.state === 'CLOSED' ? ', closed without merging' : ''}${there}.${covered}`
  }
  return `Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch.${covered}`
}

/** What "Clean it up" does, by the pull request read. */
export const cleanBranchSaid = (s: BranchState): string => {
  const local =
    isUnread(s.here) ? 'Claude deletes the branch on this Mac if it is here, with any worktree on it. Whether it is here could not be read.'
    : !s.here ? 'Nothing of it is on this Mac to delete.'
    : s.mainFolder ? `Claude moves ${String(s.worktree)} to another branch, then deletes this branch on this Mac.`
    : isUnread(s.worktree) ? 'Claude deletes the branch on this Mac, and removes its worktree if it has one, which could not be read.'
    : `Claude deletes the branch on this Mac${hasWorktree(s) ? ' and removes its worktree' : ''}.`
  // The branch on GitHub is named as deleted only where it was read as there; where GitHub was not
  // asked it is "if it is there". An open pull request's branch can be read as not there too: one
  // opened from a fork has its branch in the fork, which is not the repository that was asked.
  const gone = s.unpushed === 'not on GitHub'
  const tooIfThere = gone ? '' : `, and the branch on GitHub is deleted too${onGitHub(s) && `,${onGitHub(s)}`}`
  const github = isUnread(s.pr)
    ? gone
      ? ' The branch is not on GitHub, so nothing is left there to delete. Whether it has a pull request could not be read.'
      : ' Whether the branch on GitHub is deleted depends on its pull request, which could not be read.'
    : s.pr === null
      ? gone
        ? ' It has no pull request and is not on GitHub, so nothing is left there to delete.'
        : ` It has no pull request, so to finish Claude also deletes the branch on GitHub${onGitHub(s)}, or opens a pull request for it and merges that.`
      : s.pr.state === 'MERGED'
        ? `${gone ? '' : ` The branch on GitHub is deleted too${onGitHub(s) && `,${onGitHub(s)}`}.`} Pull request #${s.pr.number} is merged, so its work is kept.`
        : s.pr.state === 'OPEN'
          ? gone
            ? ` Pull request #${s.pr.number} is merged first. The branch is not on GitHub, so nothing is left there to delete.`
            : ` Pull request #${s.pr.number} is merged first, and the branch on GitHub is deleted too.`
          : gone
            ? ` GitHub reopens no pull request whose branch is gone, so the branch is pushed there again first: pull request #${s.pr.number}, closed without merging, is then reopened and merged, and the branch on GitHub is deleted too.`
            : ` Pull request #${s.pr.number}, closed without merging, is reopened and merged first${tooIfThere}.`
  // An open or closed pull request is merged first, which carries every commit GitHub's copy holds.
  // With none, a merged one or one that could not be read, the branch on GitHub goes as it stands.
  const there = isUnread(s.pr) || s.pr === null || s.pr.state === 'MERGED'
  return `Clean it up: ${local}${github}${lost(s, 'it', there)}`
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
  const variant = (how: 'named twice' | 'named above' | 'counted') => {
    const names = how !== 'counted'
    const leaves: Covers = names ? { files: own, unnamed: 0 } : { files: [], unnamed: own.length }
    const question = [
      `Leave the branch ${q.branch} in ${q.repo} as it is, or clean it up?`,
      READ_NOW,
      ...stateLines(q.state, names),
      recommends(q.recommend, q.reason),
      leaveBranchSaid(q.state, leaves, how === 'named above'),
      cleanBranchSaid(q.state),
    ].join('\n')
    return { question, leaves }
  }
  return drawn([variant('named twice'), ...(allOwn ? [variant('named above')] : []), variant('counted')], optionsFor(BRANCH_ANSWERS, q.recommend))
}

/** The question in one line, for the morning report when Dan is asleep. */
export const shortQuestion = (first: string, r: Recommended): string => `${first} ${recommends(r.recommend, r.reason)}`

// ---- leave_pr_open ----

/** What each answer about a pull request does. Nothing is deleted while it is left; merged, its branch is cleaned up. */
export const prAnswersSaid = (state: 'OPEN' | 'CLOSED', s: BranchState): [string, string] => {
  // Worded from the branch state read: a branch that is not here, or was not read, is not said to stay
  // or to go on this Mac, and the repository's main folder is moved to another branch, never removed.
  // The branch is said to stay on GitHub only where it is known to be there: an open pull request's
  // is, a closed one's may be gone, and one read as not there is said so.
  const github = s.here === true && s.unpushed === 'not on GitHub' ? '' : `on GitHub${state === 'CLOSED' ? onGitHub(s) : ''}`
  const local =
    s.mainFolder ? `on this Mac, and ${String(s.worktree)} stays on it`
    : isUnread(s.worktree) ? 'on this Mac, with any worktree on it'
    : `on this Mac${hasWorktree(s) ? ', with its worktree' : ''}`
  const stays =
    isUnread(s.here) ? `${github}, and on this Mac, where it could not be read`
    : !s.here ? `${github}, and is not on this Mac`
    : github ? `${github} and ${local}`
    : `${local}, and is not on GitHub`
  const kept = `nothing is merged and nothing is deleted. Its branch stays as it is ${stays}.`
  // GitHub reopens no pull request whose branch is gone: a closed one's branch, read as here and not
  // on GitHub, is pushed there again before anything else, and so is there to delete once merged.
  const pushedFirst = state === 'CLOSED' && s.here === true && s.unpushed === 'not on GitHub'
  const both = `on this Mac${s.unpushed === 'not on GitHub' && !pushedFirst ? '' : ' and on GitHub'}`
  const cleaned = `${
    isUnread(s.here) ? 'then deletes its branch on GitHub, and on this Mac if it is here, with any worktree on it. Whether it is here could not be read.'
    : !s.here ? 'then deletes its branch on GitHub. Nothing of it is on this Mac to delete.'
    : s.mainFolder ? `then moves ${String(s.worktree)} to another branch and deletes its branch ${both}.`
    : isUnread(s.worktree) ? `then deletes its branch ${both} and removes any worktree on it.`
    : `then deletes its branch ${both}${hasWorktree(s) ? ' and removes its worktree' : ''}.`
  }${lost(s, 'the branch', false, 'the pull request')}`
  // Winding down waits only on a pull request of the session's, which the state read does not hold:
  // so the leaving answers say it does not wait, never that a wait ends, and what they do not cover.
  return state === 'OPEN'
    ? [`Leave it open: ${kept} Winding down does not wait on it as it stands, and the answer covers no later push.`, `Merge it: Claude merges it, ${cleaned}`]
    : [`Leave it closed: ${kept} Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.`, `Reopen it: ${pushedFirst ? 'GitHub reopens no pull request whose branch is gone, so Claude first pushes the branch there again, reopens it and merges it' : 'Claude reopens it and merges it'}, ${cleaned}`]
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
  const variant = (names: boolean) => ({
    question: [
      first,
      READ_NOW,
      prLine({ ...q.branchState, pr: { number: q.number, state: q.state } }, from),
      hereLine(q.branchState),
      uncommittedLine(q.branchState, names),
      unpushedLine(q.branchState),
      recommends(q.recommend, q.reason),
      ...prAnswersSaid(q.state, q.branchState),
    ].join('\n'),
    leaves: { head },
  })
  return drawn([variant(true), variant(false)], optionsFor(PR_ANSWERS[q.state], q.recommend))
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

// Every file is named, never counted, and a question that cannot name them all is not asked: his
// answer lets a branch carry these files, so it is given only to names he read. `opens` hands the
// same list back to be recorded.
export const cleanupQuestion = (q: { branch: string; root: string; files: readonly string[]; state: CleanupState } & Recommended): Drawn<{ opens: { files: string[] } }> => {
  const these = q.files.length === 1 ? 'this file' : 'these files'
  const question = [
    `Open the branch ${q.branch} to commit ${count(q.files.length, 'file', 'files')} this session wrote, or not?`,
    'Read just now, from this Mac:',
    `- Not committed in ${q.root}: ${q.files.join(', ')}.`,
    `- That folder is on the branch: ${isUnread(q.state.on) ? notRead(q.state.on) : q.state.on}.`,
    `- The branch ${q.branch}: ${isUnread(q.state.exists) ? notRead(q.state.exists) : 'not on this Mac yet'}.`,
    recommends(q.recommend, q.reason),
    `Open it: Claude makes the branch ${q.branch} on this Mac, commits only ${these} on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made.${
      isUnread(q.state.exists) ? ' Whether a branch of that name is already on this Mac could not be read: if one is, this branch cannot be made.' : ''
    }`,
    // Not "winding down keeps waiting": beside a pull request of the session's it reads no uncommitted file.
    `Do not: no branch is made, on this Mac or on GitHub. ${q.files.length === 1 ? 'The file stays' : 'The files stay'} uncommitted, and this answer settles nothing about ${q.files.length === 1 ? 'it' : 'them'}.`,
  ].join('\n')
  return drawn([{ question, opens: { files: [...q.files] } }], optionsFor(CLEANUP_ANSWERS, q.recommend))
}
