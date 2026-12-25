// The states the winding down questions are drawn from, at three sets of lengths, for the rows that
// measure whether a question fits the dialog. Callers can rely on this: every state here is one
// readBranchState can return, and the paths and names are made up at the lengths given.

import {
  BRANCH_ANSWERS,
  CLEANUP_ANSWERS,
  PR_ANSWERS,
  branchQuestion,
  cleanupQuestion,
  isUnread,
  prQuestion,
  type BranchState,
  type Drawn,
  type PrFact,
  type Unread,
} from '../hooks/branchasked.ts'

export type Lengths = { title: string; branch: string; repo: string; main: string; worktree: string; pr: number }

const REAL_MAIN = '/Folks/a-person-with-a-name/Non-icloudDocuments/Apps/claude-config'
const pad = (start: string, length: number, more: string) => `${start}${more.repeat(8)}`.slice(0, length)

/** The shortest names there are. */
export const SHORT: Lengths = { title: 'short', branch: 'fix-a', repo: 'o/r', main: '/repo', worktree: '/repo/wt', pr: 40 }
/** Lengths measured on Dan's Mac: a main folder of 66 characters, a worktree of 93, a branch of 37, a repository of 25, a pull request number of four digits. */
export const REAL: Lengths = {
  title: 'real',
  pr: 4020,
  branch: 'fix/3966-winding-down-recommendations',
  repo: 'danwright32/claude-config',
  main: REAL_MAIN,
  worktree: `${REAL_MAIN}/.claude/worktrees/fix-3966`,
}
/** Past any length measured: folders of 160 characters and a branch of 80. */
export const BEYOND: Lengths = {
  title: 'beyond',
  pr: 4020,
  branch: pad('fix/3966-winding-down-recommendations', 80, '-and-more-of-the-same-name'),
  repo: REAL.repo,
  main: pad(REAL_MAIN, 160, '/a-folder-with-a-long-name'),
  worktree: pad(`${REAL_MAIN}/.claude/worktrees/fix-3966`, 160, '/a-folder-with-a-long-name'),
}
export const LENGTHS = [SHORT, REAL, BEYOND] as const

/** A failed read's reason at the longest it is shown. */
export const LONG_WHY: Unread = { unread: "fatal: unable to access 'https://github.com/o/r.git/': Could not resolve host: g" }
const OTHER_WHY: Unread = { unread: "fatal: not a git repository (or any of the parent directories): .git and more wor" }
const ELSEWHERE: Unread = { unread: 'it is in another repository than this checkout' }
const NO_REPO: Unread = { unread: 'this session is in no repository' }

/** A file this session wrote, with a name of an ordinary length. */
export const OWN_FILE = 'docs/notes.md'

const REAL_FILES = [
  'README.md',
  'docs/mods-design.md',
  'payload/mods/scope-modes/hooks/branchasked.ts',
  'payload/mods/scope-modes/hooks/register.ts',
  'payload/mods/scope-modes/tests/branch-question-states.ts',
  'payload/mods/scope-modes/tests/branchasked.test.ts',
  'tests/test-winddown-branch-state.sh',
]
/** `n` files a session wrote, each with a name of a length a file of this repository has: 9 to 56 characters. */
export const ownFiles = (n: number): string[] => Array.from({ length: n }, (_, i) => REAL_FILES[i] ?? `payload/mods/scope-modes/tests/more-${i}.test.ts`)

type Place = Pick<BranchState, 'here' | 'worktree' | 'mainFolder' | 'uncommitted'>
type Side = Pick<BranchState, 'unpushed' | 'onlyOnGitHub'>

const placesHere = (l: Lengths): [string, Place][] => [
  ['no worktree', { here: true, worktree: null, uncommitted: [] }],
  ['a worktree', { here: true, worktree: l.worktree, uncommitted: [] }],
  ['a worktree, 1 file', { here: true, worktree: l.worktree, uncommitted: [OWN_FILE] }],
  ['a worktree, 5 files', { here: true, worktree: l.worktree, uncommitted: ownFiles(5) }],
  ['a worktree, 40 files', { here: true, worktree: l.worktree, uncommitted: ownFiles(40) }],
  ['a worktree, files not read', { here: true, worktree: l.worktree, uncommitted: LONG_WHY }],
  ['the main folder', { here: true, worktree: l.main, mainFolder: true, uncommitted: [] }],
  ['the main folder, 1 file', { here: true, worktree: l.main, mainFolder: true, uncommitted: [OWN_FILE] }],
  ['the main folder, 5 files', { here: true, worktree: l.main, mainFolder: true, uncommitted: ownFiles(5) }],
  ['the main folder, 40 files', { here: true, worktree: l.main, mainFolder: true, uncommitted: ownFiles(40) }],
  ['worktree not read', { here: true, worktree: LONG_WHY, uncommitted: LONG_WHY }],
]
const SIDES: [string, Side][] = [
  ['in step', { unpushed: 0 }],
  ['2 not pushed', { unpushed: 2 }],
  ['GitHub ahead by 1', { unpushed: 0, onlyOnGitHub: 1 }],
  ['diverged 1 and 2', { unpushed: 1, onlyOnGitHub: 2 }],
  ['GitHub commit not on this Mac', { unpushed: 'not counted', onlyOnGitHub: 'at least one' }],
  ['not on GitHub', { unpushed: 'not on GitHub' }],
  ['GitHub not read', { unpushed: OTHER_WHY }],
]
const prsOf = (l: Lengths): [string, PrFact | Unread][] => [
  ['no pull request', null],
  ['open', { number: l.pr, state: 'OPEN' }],
  ['merged', { number: l.pr, state: 'MERGED' }],
  ['closed', { number: l.pr, state: 'CLOSED' }],
  ['pull request not read', LONG_WHY],
]

/** What this Mac and GitHub can hold of a branch, without its pull request. */
export const sidesOf = (l: Lengths): [string, Omit<BranchState, 'pr'>][] => [
  ['another repository', { here: ELSEWHERE, worktree: ELSEWHERE, uncommitted: ELSEWHERE, unpushed: ELSEWHERE }],
  ['no repository', { here: NO_REPO, worktree: NO_REPO, uncommitted: NO_REPO, unpushed: NO_REPO }],
  ['git failed on every read', { here: OTHER_WHY, worktree: LONG_WHY, uncommitted: LONG_WHY, unpushed: OTHER_WHY }],
  ['not on this Mac', { here: false, worktree: null, uncommitted: [], unpushed: null }],
  ...placesHere(l).flatMap(([place, p]) => SIDES.map(([side, s]): [string, Omit<BranchState, 'pr'>] => [`${place}, ${side}`, { ...p, ...s }])),
]

/** Every state of the grid: this Mac's side and GitHub's, by the pull request read. */
export const statesOf = (l: Lengths): [string, BranchState][] =>
  sidesOf(l).flatMap(([side, s]) => prsOf(l).map(([pr, p]): [string, BranchState] => [`${side}, ${pr}`, { ...s, pr: p }]))

/** A reason of `n` characters in words of ordinary length. */
export const reasonOf = (n: number): string => 'its work is merged and nothing else is on it, so '.repeat(8).slice(0, n).trimEnd().padEnd(n, 'x')

export const UNREAD_NEW = { unread: 'error: cannot lock ref and some more words of a reason that runs to eighty chars' }

export const PLACES = [['the main folder', 'main'], ['a worktree', 'worktree']] as const

export const DIALOG_CUT = 2000

export const READS: [string, { on: string | { unread: string }; exists: false | { unread: string } }][] = [
  ['read', { on: 'main', exists: false }],
  ['the folder not read', { on: LONG_WHY, exists: false }],
  ['neither read', { on: LONG_WHY, exists: UNREAD_NEW }],
]

export type Ask = [string, (reason: string) => Drawn<unknown>]

export const asksAt = (l: Lengths): Ask[] => {
  const branch = statesOf(l).flatMap(([title, state]) =>
    BRANCH_ANSWERS.map((recommend): Ask => [
      `leave_branch, ${title}, recommending "${recommend}"`,
      reason => branchQuestion({ branch: l.branch, repo: l.repo, state, own: isUnread(state.uncommitted) ? [] : state.uncommitted, recommend, reason }),
    ]),
  )
  const pr = sidesOf(l).flatMap(([title, side]) =>
    (['OPEN', 'CLOSED'] as const).flatMap(state =>
      PR_ANSWERS[state].map((recommend): Ask => [
        `leave_pr_open, ${state}, ${title}, recommending "${recommend}"`,
        reason =>
          prQuestion({
            pr: `PR #${l.pr} in ${l.repo}`,
            number: l.pr,
            state,
            head: 'aaa1111222233334444',
            branch: l.branch,
            branchState: { ...side, pr: { number: l.pr, state } },
            ...(state === 'CLOSED' ? { closedAs: `PR #${l.pr + 1} superseded it` } : {}),
            recommend,
            reason,
          }),
      ]),
    ),
  )
  const cleanup = READS.flatMap(([title, state]) =>
    PLACES.flatMap(([place, root]) =>
      [[OWN_FILE], ...[5, 10, 20, 40].map(ownFiles)].flatMap(files =>
        CLEANUP_ANSWERS.map((recommend): Ask => [
          `open_cleanup_branch, ${title}, ${place}, naming ${files.length}, recommending "${recommend}"`,
          reason => cleanupQuestion({ branch: l.branch, root: l[root], files, state, recommend, reason }),
        ]),
      ),
    ),
  )
  return [...branch, ...pr, ...cleanup]
}

export const mainSentence = (branch: string, files: readonly string[], said: string) =>
  `Open the branch ${branch} to commit ${files.join(', ')} (${said})? Winding down lets it start for these files only, and finishes it like any other PR.`
