import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  BRANCH_ANSWERS,
  CLEANUP_ANSWERS,
  MAX_REASON,
  PR_ANSWERS,
  anyRoom,
  branchQuestion,
  chosen,
  cleanBranchSaid,
  cleanupAsked,
  cleanupQuestion,
  cleanupRefused,
  leaveBranchSaid,
  notAnswered,
  notWhole,
  optionsFor,
  prAnswersSaid,
  prQuestion,
  readBranchState,
  readCleanupState,
  recommendFault,
  SHORT_PATH,
  SHORT_WHY,
  shortPath,
  stateLines,
  isUnread,
  type BranchState,
  type Drawn,
  type Run,
} from '../hooks/branchasked.ts'
import { MAX_QUESTION_ROWS, rowsAt } from '../hooks/mod-kit/shown.ts'
import { porcelainFiles } from '../hooks/winddown.ts'
import { BEYOND, LENGTHS, LONG_WHY, OWN_FILE, REAL, ownFiles, reasonOf, sidesOf, statesOf, type Lengths } from './branch-question-states.ts'

// #3966: the questions winding down asks about a branch or a pull request. Here git and GitHub answer
// as each test says; tests/test-winddown-branch-state.sh reads the same states from repositories it
// builds, since a mod's test cannot start a process.

type Gh = { prs: { number: number; state: string }[] } | { fails: string }
type Canned = {
  /** `git branch --list`, as git prints it. */
  list?: string
  /** git is set to color its output always: it does, unless asked for none. */
  colored?: true
  trees?: string
  status?: string | { fails: string }
  /** What git prints for the same files when it is not asked for every untracked file: a new folder as one line. */
  folded?: string
  /** GitHub's commit for the branch, 'none' where it has no such branch, or why it could not be asked. */
  remote?: { sha: string } | 'none' | { fails: string }
  /** Every reference GitHub holds, commit then name. With it, the name asked is matched as git matches it. */
  refs?: [string, string][]
  tip?: string
  /** GitHub's commit is not among this Mac's commits. */
  unfetched?: true
  /** Why git could not say whether GitHub's commit is on this Mac. */
  has?: { fails: string }
  /** The commits only the branch here holds, and the commits only GitHub's copy holds, as git counts them. */
  ahead?: string | { fails: string }
  behind?: string
  gh?: Gh
}
const runOf = (c: Canned = {}): Run => async argv => {
  const ok = (stdout = '') => ({ exitCode: 0, stdout, stderr: '' })
  const fail = (exitCode: number, stderr = '') => ({ exitCode, stdout: '', stderr })
  if (argv[0] === 'gh') {
    const gh = c.gh ?? { prs: [] }
    return 'fails' in gh ? fail(1, gh.fails) : ok(JSON.stringify(gh.prs))
  }
  if (argv.includes('--list')) return ok(c.colored && !argv.includes('--no-color') ? '+ \u001b[36mfix-a\u001b[m\n' : (c.list ?? '+ fix-a\n'))
  if (argv.includes('worktree')) return ok(c.trees ?? 'worktree /repo\nHEAD 111\nbranch refs/heads/main\n\nworktree /repo/wt\nHEAD aaa\nbranch refs/heads/fix-a\n')
  if (argv.includes('status') && c.folded !== undefined && !argv.includes('--untracked-files=all')) return ok(c.folded)
  if (argv.includes('status')) return typeof c.status === 'object' ? fail(128, c.status.fails) : ok(c.status ?? '')
  if (argv.includes('ls-remote') && c.refs) {
    // git matches the name asked against the tail of each reference: the whole of it, or from a slash.
    const asked = argv[argv.length - 1] as string
    const found = c.refs.filter(([, ref]) => (!argv.includes('--heads') || ref.startsWith('refs/heads/')) && (ref === asked || ref.endsWith(`/${asked}`)))
    return found.length ? ok(found.map(([sha, ref]) => `${sha}\t${ref}\n`).join('')) : fail(2)
  }
  if (argv.includes('ls-remote')) return c.remote === 'none' ? fail(2) : typeof c.remote === 'object' && 'fails' in c.remote ? fail(128, c.remote.fails) : ok(`${typeof c.remote === 'object' ? c.remote.sha : 'aaa'}\trefs/heads/fix-a\n`)
  if (argv.includes('rev-parse')) return ok(`${c.tip ?? 'aaa'}\n`)
  if (argv.includes('cat-file')) return c.unfetched ? fail(1) : c.has ? fail(128, c.has.fails) : ok()
  if (argv.includes('rev-list')) return typeof c.ahead === 'object' ? fail(128, c.ahead.fails) : ok(`${c.ahead ?? '0'}\t${c.behind ?? '0'}\n`)
  return fail(1, `unexpected: ${argv.join(' ')}`)
}
const ON_MAIN = { branch: 'main' }
const read = (c: Canned = {}, branch = 'fix-a') => readBranchState(runOf(c), { root: '/repo' }, 'o/r', branch)
const lines = (s: BranchState) => stateLines(s).join('\n')
const REC = { recommend: 'Clean it up', reason: 'its work is merged and nothing is left on it' }
const drawnFor = (state: BranchState, own: string[] = []) => {
  const d = branchQuestion({ branch: 'fix-a', repo: 'o/r', state, own, ...REC })
  if ('fault' in d) throw new Error(d.fault)
  return d
}
const ask = (state: BranchState, own: string[] = []) => drawnFor(state, own).question

describe('R3: the branch state in the question is read from git and GitHub', () => {
  test('a branch committed and pushed, with no pull request', async () => {
    const s = await read()
    expect(s).toEqual({ here: true, worktree: '/repo/wt', uncommitted: [], unpushed: 0, pr: null })
    expect(lines(s)).toBe(['- On this Mac: the branch is here, with a worktree at /repo/wt.', '- Not committed: nothing.', '- Not pushed: nothing, GitHub has every commit.', '- Pull request: none.'].join('\n'))
  })

  test('files not committed are counted and named from the worktree on the branch', async () => {
    const s = await read({ status: ' M a.txt\n?? notes.md\n' })
    expect(s.uncommitted).toEqual(['a.txt', 'notes.md'])
    expect(lines(s)).toContain('- Not committed: 2 files (a.txt, notes.md).')
  })

  test('a renamed file is named by its new name, and a name git quoted as the file it is', async () => {
    const s = await read({ status: 'R  old.txt -> new.txt\n?? "caf\\303\\251.md"\n?? "two words.md"\n' })
    expect(s.uncommitted).toEqual(['new.txt', 'café.md', 'two words.md'])
    expect(lines(s)).toContain('- Not committed: 3 files (new.txt, café.md, two words.md).')
  })

  test('the files of a new folder are each named, as the finish check reads them, never the folder as one file', async () => {
    const s = await read({ status: '?? drafts/one.md\n?? drafts/two.md\n', folded: '?? drafts/\n' })
    expect(s.uncommitted).toEqual(['drafts/one.md', 'drafts/two.md'])
  })

  test('commits not pushed are counted against GitHub, and a branch never pushed is said so', async () => {
    expect(lines(await read({ remote: { sha: 'bbb' }, ahead: '2' }))).toContain('- Not pushed: 2 commits.')
    expect(lines(await read({ remote: { sha: 'bbb' }, ahead: '1' }))).toContain('- Not pushed: 1 commit.')
    const never = await read({ remote: 'none', list: '  fix-a\n', trees: 'worktree /repo\nbranch refs/heads/main\n' })
    expect(never.unpushed).toBe('not on GitHub')
    expect(lines(never)).toContain('- Not pushed: the whole branch, which is not on GitHub.')
    expect(lines(never)).toContain('- On this Mac: the branch is here, with no worktree.')
  })

  test('a branch and GitHub\'s copy of it that differ are told apart: only this Mac ahead, only GitHub ahead, both, and not known', async () => {
    const differs = { remote: { sha: 'bbb' } } as const
    // Only this Mac holds commits the other lacks.
    const mac = await read({ ...differs, ahead: '2' })
    expect([mac.unpushed, mac.onlyOnGitHub]).toEqual([2, undefined])
    expect(lines(mac)).toContain('- Not pushed: 2 commits.')
    // Only GitHub does, and its commit is on this Mac to count from.
    const github = await read({ ...differs, behind: '1' })
    expect([github.unpushed, github.onlyOnGitHub]).toEqual([0, 1])
    expect(lines(github)).toContain("- Not pushed: nothing. GitHub's copy has 1 commit the branch here lacks: deleting that copy loses what only it holds, unless saved first.\n")
    // Both do.
    const both = await read({ ...differs, ahead: '1', behind: '2' })
    expect([both.unpushed, both.onlyOnGitHub]).toEqual([1, 2])
    expect(lines(both)).toContain("- Not pushed: 1 commit. GitHub's copy has 2 commits the branch here lacks: deleting that copy loses what only it holds, unless saved first.\n")
    // GitHub's commit is not on this Mac: it holds at least that one, and neither side can be counted.
    const unfetched = await read({ ...differs, unfetched: true, ahead: { fails: 'fatal: Invalid symmetric difference expression' } })
    expect([unfetched.unpushed, unfetched.onlyOnGitHub]).toEqual(['not counted', 'at least one'])
    expect(lines(unfetched)).toContain("- Not pushed: not counted, as GitHub's copy has at least one commit this Mac lacks: deleting that copy loses what only it holds, unless saved first.\n")
    expect(lines(unfetched)).not.toMatch(/\d+ commits? /)
    // Not known: a read that fails, or an answer that is no pair of counts, is never a count.
    expect(lines(await read({ ...differs, has: { fails: 'fatal: not a git repository' } }))).toContain('- Not pushed: could not be read (fatal: not a git repository).')
    expect(lines(await read({ ...differs, ahead: { fails: 'fatal: bad revision' } }))).toContain('- Not pushed: could not be read (fatal: bad revision).')
    expect(lines(await read({ ...differs, ahead: 'many' }))).toContain('- Not pushed: could not be read (git counted the commits between the branch here and the one on GitHub in a form this tool does not know).')
    // Two different commits with no commit between them is no count either.
    expect(lines(await read(differs))).toContain('- Not pushed: could not be read (git counted no commit between the branch here and a different one on GitHub).')
    // The same commit in both places is asked nothing more.
    const same = await read({ unfetched: true, ahead: { fails: 'never asked' } })
    expect([same.unpushed, same.onlyOnGitHub]).toEqual([0, undefined])
  })

  test('a branch never pushed under its own name is not given the commit of another branch whose name ends with it', async () => {
    // GitHub holds only feature/fix-a, which the bare name fix-a matches by its tail.
    const never = await read({ refs: [['aaa', 'refs/heads/feature/fix-a']] })
    expect(never.unpushed).toBe('not on GitHub')
    expect(lines(never)).toContain('- Not pushed: the whole branch, which is not on GitHub.')
    // The answer is read by the reference's name, wherever its line falls.
    expect((await read({ refs: [['bbb', 'refs/heads/refs/heads/fix-a'], ['aaa', 'refs/heads/fix-a']] })).unpushed).toBe(0)
    expect((await read({ refs: [['bbb', 'refs/heads/refs/heads/fix-a']] })).unpushed).toBe('not on GitHub')
  })

  test('an open pull request and a merged one are read from GitHub, the open one first', async () => {
    expect(lines(await read({ gh: { prs: [{ number: 40, state: 'OPEN' }] } }))).toContain('- Pull request: #40, open.')
    expect(lines(await read({ gh: { prs: [{ number: 40, state: 'MERGED' }] } }))).toContain('- Pull request: #40, merged.')
    expect(lines(await read({ gh: { prs: [{ number: 39, state: 'CLOSED' }] } }))).toContain('- Pull request: #39, closed without merging.')
    expect((await read({ gh: { prs: [{ number: 38, state: 'MERGED' }, { number: 41, state: 'OPEN' }] } })).pr).toEqual({ number: 41, state: 'OPEN' })
  })

  test('a fact that cannot be read is said as not read, never as nothing', async () => {
    const text = lines(await read({ remote: { fails: 'fatal: unable to access origin' }, gh: { fails: 'error connecting to api.github.com' }, status: { fails: 'fatal: not a work tree' } }))
    expect(text).toContain('- Not pushed: could not be read (fatal: unable to access origin).')
    expect(text).toContain('- Pull request: could not be read (error connecting to api.github.com).')
    expect(text).toContain('- Not committed: could not be read (fatal: not a work tree).')
    expect(text).not.toContain('nothing')
    expect(text).not.toContain('none')
  })

  test('an answer that is not in the form asked for is said as not read, never as none, nothing or not here', async () => {
    const unknown = '- Pull request: could not be read (GitHub listed a pull request in a form this tool does not know).'
    expect(lines(await read({ gh: { prs: [{ number: 40, state: 'DRAFT' }] } }))).toContain(unknown)
    expect(lines(await read({ gh: { prs: [{ state: 'OPEN' } as never] } }))).toContain(unknown)
    // As many as were asked for may not be all there are, so finding no open one among them is not "none open".
    const full = Array.from({ length: 30 }, (_, i) => ({ number: i + 1, state: 'MERGED' }))
    expect(lines(await read({ gh: { prs: full } }))).toContain('- Pull request: could not be read (GitHub listed 30 pull requests for it, and may hold more).')
    expect((await read({ gh: { prs: [...full.slice(1), { number: 99, state: 'OPEN' }] } })).pr).toEqual({ number: 99, state: 'OPEN' })
    expect((await read({ gh: { prs: full.slice(1) } })).pr).toEqual({ number: 2, state: 'MERGED' })
    // git's own answers: a line that names no commit, a tip that is no commit, and a list with no worktree in it.
    expect(lines(await read({ remote: { sha: '' } }))).toContain('- Not pushed: could not be read (git listed the branch on GitHub in a form this tool does not know).')
    expect(lines(await read({ remote: { sha: 'aaa' }, tip: '' }))).toContain('- Not pushed: could not be read (git named no commit for the branch here).')
    const noTrees = lines(await read({ trees: '\n' }))
    expect(noTrees).toContain('- On this Mac: the branch is here, and whether a worktree is on it could not be read (git listed no worktree at all).')
    expect(noTrees).toContain('- Not committed: could not be read either, for the same reason.\n')
    // A git set to color its output even into a pipe is asked for none, so the branch's name is read as it is.
    expect((await read({ colored: true })).here).toBe(true)
    expect((await readCleanupState(runOf({ colored: true }), '/repo', 'fix-a', ON_MAIN)).exists).toBe(true)
  })

  test('with no checkout to read, every fact of this Mac says why, and a branch not here has nothing to compare', async () => {
    const s = await readBranchState(runOf(), { unread: 'it is in another repository than this checkout' }, 'o/other', 'fix-a')
    // The reason is written once: each fact under it that failed the same way points at it.
    expect(lines(s)).toBe(
      [
        '- On this Mac: could not be read (it is in another repository than this checkout).',
        '- Not committed: could not be read either, for the same reason.',
        '- Not pushed: could not be read either, for the same reason. Deleting it on GitHub loses every commit that is only there.',
        '- Pull request: none.',
      ].join('\n'),
    )
    const absent = await read({ list: '' }, 'no-such-branch')
    expect(absent.here).toBe(false)
    expect(lines(absent)).toContain('- Not pushed: nothing to compare, as the branch is not on this Mac.')
  })

  test('the cleanup question reads whether the new branch exists, and takes the branch the files are on from the one reader of a checkout the mods share', async () => {
    expect(await readCleanupState(runOf({ list: '' }), '/repo', 'chore/readings', ON_MAIN)).toEqual({ on: 'main', exists: false })
    expect(await readCleanupState(runOf({ list: '  chore/readings\n' }), '/repo', 'chore/readings', ON_MAIN)).toEqual({ on: 'main', exists: true })
    // git is not asked for the branch a second time here: this stand-in answers that question with a failure.
    expect((await runOf()(['git', '-C', '/repo', 'branch', '--show-current'])).exitCode).toBe(1)
  })

  test('a detached head, a folder in no repository and a read that failed are each shown as what they are, never as a branch', async () => {
    const line = async (at: Parameters<typeof readCleanupState>[3]) => {
      const read = await readCleanupState(runOf({ list: '' }), '/repo', 'chore/readings', at)
      const asked = cleanupAsked('chore/readings', read)
      if ('fault' in asked) throw new Error(asked.fault)
      const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv'], state: asked.state, recommend: 'Open it', reason: 'finishing needs the reading committed' })
      return 'question' in c ? c.question.split('\n')[3] : c.fault
    }
    expect(await line(ON_MAIN)).toBe('- That folder is on the branch: main.')
    expect(await line({ unreadable: 'a detached head names no branch' })).toBe('- That folder is on the branch: could not be read (a detached head names no branch).')
    expect(await line(null)).toBe('- That folder is on the branch: could not be read (the folder is in no repository).')
    expect(await line({ unreadable: 'git could not read the branch: fatal: not a git repository' })).toBe('- That folder is on the branch: could not be read (git could not read the branch: fatal: not a git repository).')
    // A reader that answered nothing it can use is a read that failed, never a branch with no name.
    expect(await line({ branch: '' })).toBe('- That folder is on the branch: could not be read (no branch was named for the folder).')
  })
})

const STATE: BranchState = { here: true, worktree: '/repo/wt', uncommitted: [], unpushed: 0, pr: null }

describe('R1: every question carries the recommended answer and why', () => {
  for (const [tool, answers] of [['leave_branch', BRANCH_ANSWERS], ['leave_pr_open, open', PR_ANSWERS.OPEN], ['leave_pr_open, closed', PR_ANSWERS.CLOSED], ['open_cleanup_branch', CLEANUP_ANSWERS]] as const)
    test(`${tool}: a call with no recommendation, one that is no answer of the question, or no reason is refused, saying what to pass`, () => {
      const pass = `Pass recommend, the answer you recommend to Dan, as exactly "${answers[0]}" or "${answers[1]}", and reason, one or two plain sentences (at most 160 characters) saying why you recommend it.`
      expect(recommendFault({ why: 'another session stands on it' } as never, answers)).toBe(`This question is asked only with a recommendation. ${pass}`)
      expect(recommendFault({ recommend: 'Whatever is best', reason: 'r' }, answers)).toBe(`"Whatever is best" is not an answer this question offers. ${pass}`)
      expect(recommendFault({ recommend: answers[1] }, answers)).toBe(`This question is asked only with the reason for the recommendation. ${pass}`)
      expect(recommendFault({ recommend: answers[0], reason: 'x'.repeat(MAX_REASON + 1) }, answers)).toBe(`The reason is 161 characters, and at most 160 are shown beside the answers. ${pass}`)
      // Either answer is recommended as easily as the other, and is drawn first and marked.
      for (const a of answers) {
        expect(recommendFault({ recommend: a, reason: 'x'.repeat(MAX_REASON) }, answers)).toBeUndefined()
        expect(optionsFor(answers, a)).toEqual([`${a} (Recommended)`, answers.find(x => x !== a) as string])
      }
    })

  test('each question shows the recommendation and its reason above what the answers do', () => {
    expect(ask(STATE)).toContain('Claude recommends "Clean it up": its work is merged and nothing is left on it.\nLeave it as it is: ')
    const pr = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: STATE, recommend: 'Leave it open', reason: 'Denys reviews it on Monday' })
    expect('question' in pr && pr.question).toContain('Claude recommends "Leave it open": Denys reviews it on Monday.\nLeave it open: ')
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv'], state: { on: 'main', exists: false }, recommend: 'Do not', reason: 'the reading is a job of its own' })
    expect('question' in c && c.question).toContain('Claude recommends "Do not": the reading is a job of its own.\nOpen it: ')
  })
})

describe('R2: each answer says what it does to the branch on this Mac, its worktree and the branch on GitHub', () => {
  test('leave_branch, with no pull request', () => {
    expect(leaveBranchSaid(STATE)).toBe('Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch.')
    expect(cleanBranchSaid(STATE)).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so Claude also deletes the branch on GitHub, or opens and merges a pull request for it.',
    )
  })

  test('leave_branch, by the pull request read: merged, open, closed and unread each say what happens on GitHub', () => {
    const merged: BranchState = { ...STATE, pr: { number: 40, state: 'MERGED' } }
    expect(leaveBranchSaid(merged)).toBe('Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub, as pull request #40 is merged.')
    expect(cleanBranchSaid(merged)).toBe('Clean it up: Claude deletes the branch on this Mac and removes its worktree. The branch on GitHub is deleted too. Pull request #40 is merged, so its work is kept.')
    // A merged pull request's branch is usually gone from GitHub already: nothing there is left to delete, and nothing reads as never pushed.
    const gone: BranchState = { ...merged, unpushed: 'not on GitHub' }
    expect(stateLines(gone)[2]).toBe('- Not pushed: not compared, as the branch is no longer on GitHub (pull request #40 is merged).')
    expect(leaveBranchSaid(gone)).toBe('Leave it as it is: the branch and its worktree stay on this Mac.')
    expect(cleanBranchSaid(gone)).toBe('Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is merged, so its work is kept.')
    const unknown: BranchState = { ...STATE, unpushed: 'not on GitHub', pr: { unread: 'no network' } }
    expect(stateLines(unknown)[2]).toBe('- Not pushed: the branch is not on GitHub, and whether a pull request merged it could not be read.')
    expect(cleanBranchSaid(unknown)).toContain(' Deleting it loses every commit on it that was never merged, as none is on GitHub, unless saved first.')
    const open: BranchState = { ...STATE, worktree: null, pr: { number: 40, state: 'OPEN' } }
    expect(leaveBranchSaid(open)).toBe(
      'Leave it as it is: the branch stays on this Mac. Winding down does not wait on the branch here. This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub.',
    )
    expect(cleanBranchSaid(open)).toBe('Clean it up: Claude deletes the branch on this Mac. Pull request #40 is merged first, and the branch on GitHub is deleted too.')
    expect(cleanBranchSaid({ ...STATE, pr: { number: 40, state: 'CLOSED' } })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is reopened and merged first, then the branch on GitHub is deleted.',
    )
    expect(cleanBranchSaid({ ...STATE, pr: { unread: 'no network' } })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. The branch on GitHub may be deleted too, as its pull request could not be read.',
    )
  })

  test('leave_branch, with a pull request open or closed without merging: leaving says what stays on this Mac, and never that nothing is deleted on GitHub, since the merge of a pull request of the session ends with its branch deleted there', () => {
    const open = { number: 40, state: 'OPEN' } as const
    const closed = { number: 40, state: 'CLOSED' } as const
    const WAIT = ' Winding down does not wait on the branch here.'
    const OPEN = ' This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub.'
    // That it is closed without merging is the state line's to say, once.
    const CLOSED = ' This answer settles nothing about pull request #40: if that is reopened and merged, Claude may still delete the branch on GitHub.'
    expect(leaveBranchSaid({ ...STATE, pr: open })).toBe(`Leave it as it is: the branch and its worktree stay on this Mac.${WAIT}${OPEN}`)
    expect(leaveBranchSaid({ ...STATE, pr: closed })).toBe(`Leave it as it is: the branch and its worktree stay on this Mac.${WAIT}${CLOSED}`)
    expect(leaveBranchSaid({ ...STATE, worktree: '/repo', mainFolder: true, pr: open })).toBe(`Leave it as it is: the branch stays on this Mac, with the main folder on it.${WAIT}${OPEN}`)
    expect(leaveBranchSaid({ ...STATE, worktree: NO_NETWORK, uncommitted: NO_NETWORK, pr: closed })).toBe(`Leave it as it is: the branch stays on this Mac, with any worktree on it.${WAIT}${CLOSED}`)
    // A branch that is not here, or was not read here, is not said to be waited on here.
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: open }
    // GitHub was not asked for a branch that is not here, and an open pull request's branch may be in a fork.
    const OPEN_UNASKED = ' This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub if it is there.'
    expect(leaveBranchSaid(absent)).toBe(`Leave it as it is: nothing on this Mac is deleted, and the branch is not here.${OPEN_UNASKED}`)
    // The same of a closed pull request, whose branch may be gone.
    expect(leaveBranchSaid({ ...absent, pr: closed })).toBe(
      'Leave it as it is: nothing on this Mac is deleted, and the branch is not here. This answer settles nothing about pull request #40: if that is reopened and merged, Claude may still delete the branch on GitHub if it is there.',
    )
    expect(leaveBranchSaid({ here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: open })).toBe(
      `Leave it as it is: nothing on this Mac is deleted, and whether the branch is here could not be read.${OPEN_UNASKED}`,
    )
    // Read as not on GitHub, the branch has nothing there to delete.
    expect(leaveBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: closed })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac.${WAIT} This answer settles nothing about pull request #40.`,
    )
    expect(leaveBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: open })).toBe(`Leave it as it is: the branch and its worktree stay on this Mac.${WAIT} This answer settles nothing about pull request #40.`)
    // The files a leave answer covers follow, as with any other pull request.
    expect(leaveBranchSaid({ ...STATE, uncommitted: ['notes.md'], pr: open }, { files: ['notes.md'], unnamed: 0 })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac.${WAIT}${OPEN} This answer also covers notes.md, and no other file: winding down does not wait for it to be committed.`,
    )
    // In every state with such a pull request, no leaving answer says nothing is deleted on GitHub.
    for (const pr of [open, closed])
      for (const s of [STATE, { ...STATE, worktree: null }, { ...STATE, unpushed: 3 }, { ...STATE, unpushed: NO_NETWORK }, { ...STATE, unpushed: 'not on GitHub' as const }, absent, UNFETCHED, DIVERGED])
        expect(leaveBranchSaid({ ...s, pr })).not.toMatch(/nothing is deleted, on this Mac or on GitHub|on GitHub is kept|stays on GitHub/)
  })

  test('leave_branch names what deleting would lose, from the state read, and the files a leave answer covers', () => {
    const risky: BranchState = { ...STATE, uncommitted: ['notes.md'], unpushed: 3 }
    expect(cleanBranchSaid(risky)).toContain(' Deleting it loses the 1 file not committed and the 3 commits not pushed, unless saved first.')
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub' })).toContain(' Deleting it loses every commit on it, as none is on GitHub, unless saved first.')
    expect(cleanBranchSaid(STATE)).not.toContain('loses')
    expect(leaveBranchSaid(risky, { files: ['notes.md'], unnamed: 0 })).toContain(' This answer also covers notes.md, and no other file: winding down does not wait for it to be committed.')
  })

  test('leave_branch, with a pull request: the files sentence says no wait was ended and no file asks again, since the finish check reads uncommitted files only while it holds no pull request for the session', () => {
    for (const state of ['OPEN', 'MERGED', 'CLOSED'] as const) {
      const s: BranchState = { ...STATE, uncommitted: ['notes.md', 'plan.md'], pr: { number: 40, state } }
      const named = leaveBranchSaid(s, { files: ['notes.md', 'plan.md'], unnamed: 0 })
      expect(named.endsWith(' This answer also covers notes.md, plan.md, and no other file: winding down does not wait for them to be committed.')).toBe(true)
      const counted = leaveBranchSaid(s, { files: [], unnamed: 2 })
      expect(counted.endsWith(" Winding down does not wait on this session's files, not named here, while 2 or fewer are uncommitted.")).toBe(true)
      for (const said of [named, counted]) {
        expect(said).not.toContain('asks again')
        expect(said).not.toContain('stops waiting for')
      }
    }
    expect(leaveBranchSaid({ ...STATE, uncommitted: ['a-name-too-long.md'] }, { files: [], unnamed: 1 })).toContain(
      " Winding down does not wait on this session's files, not named here, while 1 or fewer are uncommitted.",
    )
  })

  // An answer's line never claims less loss than the state lines above it show.
  const NO_NETWORK = { unread: 'no network' }
  const OTHER_REPO = { unread: 'it is in another repository than this checkout' }
  const cleanUp = (s: BranchState) => ask(s).split('\n').slice(2).filter(l => !l.startsWith('Claude recommends') && !l.startsWith('Leave it as it is'))
  test('leave_branch, where the commits not pushed could not be read: cleaning up says it may lose them', () => {
    expect(cleanUp({ ...STATE, unpushed: NO_NETWORK, pr: { number: 40, state: 'OPEN' } })).toEqual([
      '- On this Mac: the branch is here, with a worktree at /repo/wt.',
      '- Not committed: nothing.',
      '- Not pushed: could not be read (no network).',
      '- Pull request: #40, open.',
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is merged first, and the branch on GitHub is deleted too, if it is there. Its commits not pushed could not be read, so deleting it may lose some.',
    ])
  })

  // GitHub's copy of the branch holds a commit the branch here does not: its commit is not on this
  // Mac to count from, or it is and GitHub is ahead by one, or each side is ahead of the other.
  const UNFETCHED: BranchState = { ...STATE, unpushed: 'not counted', onlyOnGitHub: 'at least one' }
  const BEHIND: BranchState = { ...STATE, unpushed: 0, onlyOnGitHub: 1 }
  const DIVERGED: BranchState = { ...STATE, unpushed: 1, onlyOnGitHub: 2 }
  const MERGED = { number: 40, state: 'MERGED' } as const
  const NOT_COUNTED = ' Commits only here were not counted, so deleting it may lose some.'
  // What deleting the branch on GitHub loses is said once, in the "Not pushed" line, and every
  // answer that deletes it there, or may, points at that line with these words.
  const ABOVE = ', with the loss said above'
  const LOCAL = 'Clean it up: Claude deletes the branch on this Mac and removes its worktree.'
  const noPr = (loss = '', ifThere = '') => `${LOCAL} It has no pull request, so Claude also deletes the branch on GitHub${ifThere}${loss}, or opens and merges a pull request for it.`
  const WITH_MERGED = `${LOCAL} The branch on GitHub is deleted too${ABOVE}.`
  const mayStill = (loss = '') => `Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub${loss}, as pull request #40 is merged.`
  const notPushed = (s: BranchState) => stateLines(s)[2]

  test('leave_branch, where GitHub holds a commit the branch here does not and no pull request is merged first: the state line says deleting the branch on GitHub loses it, and cleaning up points at that', () => {
    expect(cleanUp({ ...UNFETCHED, uncommitted: ['notes.md'] })).toEqual([
      '- On this Mac: the branch is here, with a worktree at /repo/wt.',
      '- Not committed: 1 file (notes.md).',
      "- Not pushed: not counted, as GitHub's copy has at least one commit this Mac lacks: deleting that copy loses what only it holds, unless saved first.",
      '- Pull request: none.',
      `${noPr(ABOVE)} Deleting it loses the 1 file not committed, unless saved first.${NOT_COUNTED}`,
    ])
    expect(notPushed(BEHIND)).toBe("- Not pushed: nothing. GitHub's copy has 1 commit the branch here lacks: deleting that copy loses what only it holds, unless saved first.")
    expect(cleanBranchSaid(BEHIND)).toBe(noPr(ABOVE))
    expect(notPushed(DIVERGED)).toBe("- Not pushed: 1 commit. GitHub's copy has 2 commits the branch here lacks: deleting that copy loses what only it holds, unless saved first.")
    expect(cleanBranchSaid(DIVERGED)).toBe(`${noPr(ABOVE)} Deleting it loses the 1 commit not pushed, unless saved first.`)
    // The commits counted can be another branch's too (GitHub's "Update branch" merges main into the copy), so the loss is never said of every one of them.
    for (const s of [UNFETCHED, BEHIND, DIVERGED])
      for (const pr of [null, MERGED, NO_NETWORK]) {
        expect(notPushed({ ...s, pr })).toContain(': deleting that copy loses what only it holds, unless ')
        expect(notPushed({ ...s, pr })).not.toMatch(/loses (it|them|any such commit)\b/)
      }
    // Leaving a branch with no pull request deletes nothing, so it points at no loss.
    for (const s of [UNFETCHED, BEHIND, DIVERGED]) expect(leaveBranchSaid(s)).toBe('Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch.')
    // The commit's number is said only where it was read.
    expect(ask(UNFETCHED)).not.toMatch(/\d+ commits?\b/)
  })

  test('leave_branch, where GitHub holds a commit the branch here does not and its pull request is merged: the state line says what deleting the branch on GitHub loses, and both answers point at it', () => {
    expect(notPushed({ ...UNFETCHED, pr: MERGED })).toBe(
      "- Not pushed: not counted, as GitHub's copy has at least one commit this Mac lacks: deleting that copy loses what only it holds, unless pull request #40 merged it.",
    )
    expect(cleanBranchSaid({ ...UNFETCHED, pr: MERGED })).toBe(`${WITH_MERGED}${NOT_COUNTED}`)
    expect(notPushed({ ...BEHIND, pr: MERGED })).toBe("- Not pushed: nothing. GitHub's copy has 1 commit the branch here lacks: deleting that copy loses what only it holds, unless pull request #40 merged it.")
    expect(cleanBranchSaid({ ...BEHIND, pr: MERGED })).toBe(WITH_MERGED)
    expect(notPushed({ ...DIVERGED, pr: MERGED })).toBe("- Not pushed: 1 commit. GitHub's copy has 2 commits the branch here lacks: deleting that copy loses what only it holds, unless pull request #40 merged it.")
    expect(cleanBranchSaid({ ...DIVERGED, pr: MERGED })).toBe(`${WITH_MERGED} Deleting it loses the 1 commit not pushed, unless saved first.`)
    for (const s of [UNFETCHED, BEHIND, DIVERGED]) expect(leaveBranchSaid({ ...s, pr: MERGED })).toBe(mayStill(ABOVE))
    // Commits only this Mac holds stay on the branch a leaving answer keeps, so none is said to be lost.
    expect(notPushed({ ...STATE, unpushed: 3, pr: MERGED })).toBe('- Not pushed: 3 commits.')
    expect(leaveBranchSaid({ ...STATE, unpushed: 3, pr: MERGED })).toBe(mayStill())
  })

  test('leave_branch, where what GitHub holds was not read and no pull request is merged first: the state line says deleting the branch on GitHub loses what is only there, and an answer that may delete it points at that', () => {
    expect(notPushed({ ...STATE, unpushed: NO_NETWORK, pr: MERGED })).toBe('- Not pushed: could not be read (no network). Deleting it on GitHub loses any commit only there that pull request #40 did not merge.')
    expect(leaveBranchSaid({ ...STATE, unpushed: NO_NETWORK, pr: MERGED })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub if it is there${ABOVE}, as pull request #40 is merged.`,
    )
    expect(notPushed({ ...STATE, unpushed: NO_NETWORK, pr: NO_NETWORK })).toBe('- Not pushed: could not be read (no network). Deleting it on GitHub loses every commit that is only there.')
    expect(leaveBranchSaid({ ...STATE, unpushed: NO_NETWORK, pr: NO_NETWORK })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub if it is there${ABOVE}, as its pull request could not be read.`,
    )
    expect(notPushed({ ...STATE, unpushed: NO_NETWORK })).toBe('- Not pushed: could not be read (no network). Deleting it on GitHub loses every commit that is only there.')
    expect(cleanBranchSaid({ ...STATE, unpushed: NO_NETWORK })).toBe(`${noPr(ABOVE, ' if it is there')} Its commits not pushed could not be read, so deleting it may lose some.`)
    // The pull request could not be read: the branch on GitHub may be deleted, so what that loses is said.
    expect(leaveBranchSaid({ ...UNFETCHED, pr: NO_NETWORK })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub${ABOVE}, as its pull request could not be read.`,
    )
    expect(notPushed({ ...BEHIND, pr: NO_NETWORK })).toBe("- Not pushed: nothing. GitHub's copy has 1 commit the branch here lacks: deleting that copy loses what only it holds, unless saved first.")
    expect(cleanBranchSaid({ ...BEHIND, pr: NO_NETWORK })).toBe(`${LOCAL} The branch on GitHub may be deleted too${ABOVE}, as its pull request could not be read.`)
    // A branch that is not on this Mac was not compared: whatever only GitHub holds goes with the branch there.
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: null }
    expect(notPushed(absent)).toBe('- Not pushed: nothing to compare, as the branch is not on this Mac. Deleting it on GitHub loses every commit that is only there.')
    expect(cleanBranchSaid(absent)).toBe(
      `Clean it up: Nothing of it is on this Mac to delete. It has no pull request, so Claude also deletes the branch on GitHub if it is there${ABOVE}, or opens and merges a pull request for it.`,
    )
  })

  test('leave_branch and leave_pr_open, where GitHub holds a commit the branch here does not and its pull request is open or closed: the pull request is merged first, so no commit on GitHub is said to be lost', () => {
    for (const state of ['OPEN', 'CLOSED'] as const) {
      const first = state === 'OPEN' ? 'Pull request #40 is merged first, and the branch on GitHub is deleted too.' : 'Pull request #40 is reopened and merged first, then the branch on GitHub is deleted.'
      expect(cleanBranchSaid({ ...UNFETCHED, uncommitted: ['notes.md'], pr: { number: 40, state } })).toBe(`${LOCAL} ${first} Deleting it loses the 1 file not committed, unless saved first.${NOT_COUNTED}`)
      expect(cleanBranchSaid({ ...DIVERGED, pr: { number: 40, state } })).toBe(`${LOCAL} ${first} Deleting it loses the 1 commit not pushed, unless saved first.`)
      expect(cleanBranchSaid({ ...BEHIND, pr: { number: 40, state } })).toBe(`${LOCAL} ${first}`)
      for (const s of [UNFETCHED, BEHIND, DIVERGED]) {
        const read: BranchState = { ...s, pr: { number: 40, state } }
        // No loss is said in the state line, and no answer points at one.
        expect(notPushed(read)).not.toContain('loses')
        expect([leaveBranchSaid(read), cleanBranchSaid(read), ...prAnswersSaid(state, s)].join('\n')).not.toMatch(/loss said above|Deleting it on GitHub|only GitHub holds|lost with it/)
      }
    }
    expect(prAnswersSaid('OPEN', DIVERGED)[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Deleting the branch loses the 1 commit not pushed, unless saved first.',
    )
    expect(prAnswersSaid('OPEN', UNFETCHED)[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Commits only here were not counted, so deleting the branch may lose some.',
    )
  })

  test('the tallest question, a branch in another repository whose pull request could not be read, is still drawn with a short reason', () => {
    const net = { unread: "fatal: unable to access 'https://github.com/o/r.git/': Could not resolve host: g" }
    for (const pr of [net, MERGED, null]) {
      const d = branchQuestion({ branch: 'fix-a', repo: 'o/r', state: { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr }, own: [], recommend: 'Clean it up', reason: 'x'.repeat(26) })
      expect('fault' in d ? d.fault : '').toBe('')
    }
  })

  test('the state line of a pull request question says what only GitHub holds too', () => {
    const d = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: DIVERGED, recommend: 'Merge it', reason: 'its checks pass' })
    // Its pull request is merged first, which carries those commits: the line names no loss.
    expect('question' in d && d.question.split('\n')[5]).toBe("- Not pushed: 1 commit. GitHub's copy has 2 commits the branch here lacks.")
  })

  test('leave_branch, where the files not committed could not be read: cleaning up says it may lose them, beside what it is known to lose', () => {
    expect(cleanUp({ ...STATE, uncommitted: { unread: 'fatal: not a work tree' }, unpushed: 2 })).toEqual([
      '- On this Mac: the branch is here, with a worktree at /repo/wt.',
      '- Not committed: could not be read (fatal: not a work tree).',
      '- Not pushed: 2 commits.',
      '- Pull request: none.',
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so Claude also deletes the branch on GitHub, or opens and merges a pull request for it. Deleting it loses the 2 commits not pushed, unless saved first. Its files not committed could not be read, so deleting it may lose some.',
    ])
    // The main folder is moved to another branch with its files, read or not, so none of them is at risk.
    expect(cleanBranchSaid({ ...STATE, worktree: '/repo', mainFolder: true, uncommitted: { unread: 'fatal: not a work tree' } })).not.toContain('may lose')
  })

  test('leave_branch, where whether a worktree is on the branch could not be read: cleaning up says a worktree is removed if there is one, and what that may lose', () => {
    const unseen = { unread: 'fatal: not a git repository' }
    expect(cleanUp({ ...STATE, worktree: unseen, uncommitted: unseen })).toEqual([
      '- On this Mac: the branch is here, and whether a worktree is on it could not be read (fatal: not a git repository).',
      '- Not committed: could not be read either, for the same reason.',
      '- Not pushed: nothing, GitHub has every commit.',
      '- Pull request: none.',
      'Clean it up: Claude deletes the branch on this Mac, and removes its worktree if it has one, which could not be read. It has no pull request, so Claude also deletes the branch on GitHub, or opens and merges a pull request for it. Its files not committed could not be read, so deleting it may lose some.',
    ])
  })

  test('leave_branch, where nothing of this Mac could be read: cleaning up says what it deletes if the branch is here, and that it may lose files and commits', () => {
    expect(cleanUp({ here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: NO_NETWORK })).toEqual([
      '- On this Mac: could not be read (it is in another repository than this checkout).',
      '- Not committed: could not be read either, for the same reason.',
      '- Not pushed: could not be read either, for the same reason. Deleting it on GitHub loses every commit that is only there.',
      '- Pull request: could not be read (no network).',
      'Clean it up: Claude deletes the branch on this Mac if it is here, with any worktree on it. Whether it is here could not be read. The branch on GitHub may be deleted too, if it is there, with the loss said above, as its pull request could not be read. Its files not committed and commits not pushed could not be read, so deleting it may lose either.',
    ])
  })

  test('leave_branch, where the branch is not on this Mac or could not be read there: leaving names no branch or worktree that stays here', () => {
    const merged = { number: 40, state: 'MERGED' } as const
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: merged }
    expect(ask(absent)).toBe(
      [
        'Leave the branch fix-a in o/r as it is, or clean it up?',
        'Read just now, from this Mac and GitHub:',
        '- On this Mac: the branch is not here.',
        '- Not committed: nothing.',
        '- Not pushed: nothing to compare, as the branch is not on this Mac. Deleting it on GitHub loses any commit only there that pull request #40 did not merge.',
        '- Pull request: #40, merged.',
        'Claude recommends "Clean it up": its work is merged and nothing is left on it.',
        'Leave it as it is: nothing on this Mac is deleted, and the branch is not here. Claude may still delete the branch on GitHub if it is there, with the loss said above, as pull request #40 is merged.',
        'Clean it up: Nothing of it is on this Mac to delete. The branch on GitHub is deleted too, if it is there, with the loss said above.',
      ].join('\n'),
    )
    const unseen: BranchState = { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: merged }
    expect(stateLines(unseen)[2]).toBe('- Not pushed: could not be read either, for the same reason. Deleting it on GitHub loses any commit only there that pull request #40 did not merge.')
    expect(leaveBranchSaid(unseen)).toBe(
      'Leave it as it is: nothing on this Mac is deleted, and whether the branch is here could not be read. Claude may still delete the branch on GitHub if it is there, with the loss said above, as pull request #40 is merged.',
    )
    // Here, with a worktree that could not be read: no worktree is said to stay as a fact.
    expect(leaveBranchSaid({ ...STATE, worktree: NO_NETWORK, uncommitted: NO_NETWORK, pr: merged })).toBe(
      'Leave it as it is: the branch stays on this Mac, with any worktree on it. Claude may still delete the branch on GitHub, as pull request #40 is merged.',
    )
  })

  test('leave_branch, where the pull request could not be read: leaving does not say the branch on GitHub is kept', () => {
    expect(leaveBranchSaid({ ...STATE, pr: NO_NETWORK }, { files: ['notes.md'], unnamed: 0 })).toBe(
      'Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub, as its pull request could not be read. This answer also covers notes.md, and no other file: winding down does not wait for it to be committed.',
    )
  })

  test('no answer says the branch on GitHub is deleted or stays where the state shows it is not there, or where GitHub was not asked', () => {
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: null }
    const closed = { number: 40, state: 'CLOSED' } as const
    // No pull request and never pushed: nothing is on GitHub to delete.
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub' })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request and is not on GitHub, so nothing is left there to delete. Deleting it loses every commit on it, as none is on GitHub, unless saved first.',
    )
    // No pull request, and GitHub was not asked for the branch, as it is not here to compare.
    expect(cleanBranchSaid(absent)).toBe(
      'Clean it up: Nothing of it is on this Mac to delete. It has no pull request, so Claude also deletes the branch on GitHub if it is there, with the loss said above, or opens and merges a pull request for it.',
    )
    // A closed pull request's branch may be gone from GitHub: it is pushed there again first, and is then there to delete.
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: closed })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. GitHub reopens no pull request whose branch is gone, so the branch is pushed there again first: pull request #40 is then reopened and merged, and the branch on GitHub is deleted too. Deleting it loses any commit on it that pull request #40 does not hold, unless saved first.',
    )
    // The same of the answer that reopens it: the branch is pushed first, and is then on GitHub to delete.
    expect(prAnswersSaid('CLOSED', { ...STATE, unpushed: 'not on GitHub' })[1]).toBe(
      'Reopen it: Claude first pushes the branch to GitHub again, which reopening needs, then reopens and merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Deleting the branch loses any commit on it that the pull request does not hold, unless saved first.',
    )
    expect(prAnswersSaid('CLOSED', { ...STATE, worktree: '/repo', mainFolder: true, unpushed: 'not on GitHub' })[1]).toBe(
      'Reopen it: Claude first pushes the branch to GitHub again, which reopening needs, then reopens and merges it, then moves the main folder to another branch and deletes its branch on this Mac and on GitHub. Deleting the branch loses any commit on it that the pull request does not hold, unless saved first.',
    )
    // A pull request keeps its own commits on GitHub, so no answer about one says every commit on the branch is lost.
    for (const state of ['OPEN', 'CLOSED'] as const) {
      expect(prAnswersSaid(state, { ...STATE, unpushed: 'not on GitHub' }).join('\n')).not.toContain('every commit on it')
      expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: { number: 40, state } })).not.toContain('every commit on it')
    }
    expect(prAnswersSaid('OPEN', { ...STATE, unpushed: 'not on GitHub' })[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and removes its worktree. Deleting the branch loses any commit on it that the pull request does not hold, unless saved first.',
    )
    expect(cleanBranchSaid({ ...absent, pr: closed })).toBe(
      'Clean it up: Nothing of it is on this Mac to delete. Pull request #40 is reopened and merged first, then the branch on GitHub is deleted, if it is there.',
    )
    expect(cleanBranchSaid({ ...absent, pr: { number: 40, state: 'OPEN' } })).toBe('Clean it up: Nothing of it is on this Mac to delete. Pull request #40 is merged first, and the branch on GitHub is deleted too, if it is there.')
    expect(prAnswersSaid('CLOSED', { ...STATE, worktree: null, unpushed: 'not on GitHub' })[0]).toBe(
      'Leave it closed: nothing is merged or deleted. Its branch, which is not on GitHub, stays as it is on this Mac. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
    )
    expect(prAnswersSaid('CLOSED', { ...STATE, unpushed: 'not on GitHub' })[0]).toBe(
      'Leave it closed: nothing is merged or deleted. Its branch, which is not on GitHub, stays as it is on this Mac, with its worktree. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
    )
    // That it is not on GitHub is said of the branch, before the folder is named: said after it, it read as the folder's.
    expect(prAnswersSaid('OPEN', { ...STATE, worktree: '/repo', mainFolder: true, unpushed: 'not on GitHub' })[0]).toBe(
      'Leave it open: nothing is merged or deleted. Its branch, which is not on GitHub, stays as it is on this Mac, with the main folder on it. Winding down does not wait on it as it stands, and the answer covers no later push.',
    )
    for (const [, side] of sidesOf(LENGTHS[0]))
      for (const state of ['OPEN', 'CLOSED'] as const) expect(prAnswersSaid(state, { ...side, pr: { number: 40, state } })[0]).not.toMatch(/(on it|worktree), and is not on GitHub/)
    expect(prAnswersSaid('CLOSED', absent)[0]).toBe(
      'Leave it closed: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
    )
    expect(prAnswersSaid('OPEN', absent)[0]).toBe(
      'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
    )
  })

  test('an open pull request whose branch was not read on GitHub says "if it is there" of that branch in every answer, since one opened from a fork has its branch in the fork', () => {
    const open = { number: 40, state: 'OPEN' } as const
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: open }
    const elsewhere: BranchState = { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: open }
    const unasked: BranchState = { ...STATE, unpushed: NO_NETWORK, pr: open }
    for (const s of [absent, elsewhere, unasked]) {
      expect(leaveBranchSaid(s)).toContain(' This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub if it is there.')
      expect(cleanBranchSaid(s)).toContain(' Pull request #40 is merged first, and the branch on GitHub is deleted too, if it is there.')
      expect(prAnswersSaid('OPEN', s)[0]).toContain(' Its branch stays as it is on GitHub if it is there, and ')
    }
    expect(prAnswersSaid('OPEN', absent)[1]).toBe('Merge it: Claude merges it, then deletes its branch on GitHub if it is there. Nothing of it is on this Mac to delete.')
    expect(prAnswersSaid('OPEN', elsewhere)[1]).toContain('Merge it: Claude merges it, then deletes its branch on GitHub if it is there, and on this Mac if it is here, with any worktree on it.')
    expect(prAnswersSaid('OPEN', unasked)[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac, and on GitHub if it is there, and removes its worktree. Its commits not pushed could not be read, so deleting the branch may lose some.',
    )
    expect(prAnswersSaid('OPEN', { ...unasked, worktree: null })[1]).toBe('Merge it: Claude merges it, then deletes its branch on this Mac, and on GitHub if it is there. Its commits not pushed could not be read, so deleting the branch may lose some.')
    expect(prAnswersSaid('CLOSED', { ...unasked, worktree: '/repo', mainFolder: true })[1]).toBe(
      'Reopen it: Claude reopens it and merges it, then moves the main folder to another branch and deletes its branch on this Mac, and on GitHub if it is there. Its commits not pushed could not be read, so deleting the branch may lose some.',
    )
    // Read as there, the branch is named without the condition.
    expect(prAnswersSaid('OPEN', STATE)[1]).toBe('Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree.')
  })

  test('in every state where GitHub was not asked for the branch, or did not answer, no answer of either question names the branch on GitHub without "if it is there"', () => {
    const flat = /(the branch on GitHub|its branch on GitHub|as it is on GitHub|and on GitHub)(?!( may be deleted too| is deleted too| is deleted)?,? if it is there)/
    const unknown = (s: Pick<BranchState, 'unpushed'>) => s.unpushed === null || isUnread(s.unpushed)
    const said: string[] = []
    for (const [title, s] of statesOf(LENGTHS[0]))
      if (unknown(s)) for (const line of [leaveBranchSaid(s), cleanBranchSaid(s)]) if (flat.test(line)) said.push(`${title}: ${line}`)
    for (const [title, side] of sidesOf(LENGTHS[0]))
      if (unknown(side))
        for (const state of ['OPEN', 'CLOSED'] as const) for (const line of prAnswersSaid(state, { ...side, pr: { number: 40, state } })) if (flat.test(line)) said.push(`${state}, ${title}: ${line}`)
    expect(said).toEqual([])
    // The states swept are there to sweep: the grid holds them for both questions.
    expect(statesOf(LENGTHS[0]).filter(([, s]) => unknown(s)).length).toBeGreaterThan(40)
    expect(sidesOf(LENGTHS[0]).filter(([, s]) => unknown(s)).length).toBeGreaterThan(8)
  })

  test('leave_branch, where the branch is read as not on GitHub and its pull request is open: cleaning up does not say the branch on GitHub is deleted', () => {
    const open = { number: 40, state: 'OPEN' } as const
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: open })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is merged first. The branch is not on GitHub, so nothing is left there to delete. Deleting it loses any commit on it that pull request #40 does not hold, unless saved first.',
    )
    // Read as there, the branch on GitHub still goes after the merge.
    expect(cleanBranchSaid({ ...STATE, pr: open })).toContain('Pull request #40 is merged first, and the branch on GitHub is deleted too.')
    // Whatever the pull request read, a branch read as not on GitHub is deleted there only where it is pushed again first.
    for (const pr of [null, open, { number: 40, state: 'MERGED' } as const, NO_NETWORK])
      expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr })).not.toContain('the branch on GitHub is deleted')
  })

  test('leave_branch, where the branch is read as not on GitHub and its pull request could not be read: no answer makes a deletion there depend on the pull request', () => {
    const s: BranchState = { ...STATE, unpushed: 'not on GitHub', pr: { unread: 'no network' } }
    expect(leaveBranchSaid(s)).toBe('Leave it as it is: the branch and its worktree stay on this Mac. The branch is not on GitHub, so nothing there is deleted.')
    expect(cleanBranchSaid(s)).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. The branch is not on GitHub, so nothing is left there to delete. Whether it has a pull request could not be read. Deleting it loses every commit on it that was never merged, as none is on GitHub, unless saved first.',
    )
  })

  test("leave_branch, on the repository's main folder: cleaning up moves the folder to another branch, and removes nothing", async () => {
    const s = await read({ list: '* fix-a\n', trees: 'worktree /repo\nHEAD aaa\nbranch refs/heads/fix-a\n', status: ' M notes.md\n', gh: { prs: [{ number: 40, state: 'MERGED' }] } })
    expect(s.mainFolder).toBe(true)
    expect(stateLines(s)[0]).toBe("- On this Mac: the branch is here, checked out in the repository's main folder, /repo.")
    // The folder's path is in the state line, so the answers name the folder and not its path again.
    expect(leaveBranchSaid(s)).toBe('Leave it as it is: the branch stays on this Mac, with the main folder on it. Claude may still delete the branch on GitHub, as pull request #40 is merged.')
    // The files not committed move with the folder, so none is said to be lost.
    expect(cleanBranchSaid(s)).toBe('Clean it up: Claude moves the main folder to another branch, then deletes this branch on this Mac. The branch on GitHub is deleted too. Pull request #40 is merged, so its work is kept.')
    expect((await read()).mainFolder).toBeUndefined()
  })

  test('leave_pr_open: leaving deletes nothing, and merging or reopening ends with the branch deleted in both places, each worded from the branch state read', () => {
    expect(prAnswersSaid('OPEN', { ...STATE, worktree: null })).toEqual([
      'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub and on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub.',
    ])
    expect(prAnswersSaid('CLOSED', STATE)).toEqual([
      'Leave it closed: nothing is merged or deleted. Its branch stays as it is on GitHub and on this Mac, with its worktree. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
      'Reopen it: Claude reopens it and merges it, then deletes its branch on this Mac and on GitHub and removes its worktree.',
    ])
    // A branch that is not here, or could not be read here, is not said to stay or to be deleted here.
    expect(prAnswersSaid('OPEN', { here: false, worktree: null, uncommitted: [], unpushed: null, pr: null })).toEqual([
      'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on GitHub if it is there. Nothing of it is on this Mac to delete.',
    ])
    expect(prAnswersSaid('OPEN', { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: null })).toEqual([
      'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and on this Mac, where it could not be read. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on GitHub if it is there, and on this Mac if it is here, with any worktree on it. Whether it is here could not be read. Its files not committed and commits not pushed could not be read, so deleting the branch may lose either.',
    ])
    expect(prAnswersSaid('OPEN', { ...STATE, worktree: NO_NETWORK, uncommitted: NO_NETWORK })[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes any worktree on it. Its files not committed could not be read, so deleting the branch may lose some.',
    )
    // What deleting the branch loses is said beside the answer that deletes it, as it is for a branch.
    expect(prAnswersSaid('OPEN', { ...STATE, uncommitted: ['notes.md'], unpushed: 3 })[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Deleting the branch loses the 1 file not committed and the 3 commits not pushed, unless saved first.',
    )
  })

  test("leave_pr_open, with the branch checked out in the repository's main folder: merging moves the folder to another branch, and no worktree is said to be removed", () => {
    const main: BranchState = { ...STATE, worktree: '/repo', mainFolder: true, uncommitted: ['notes.md'] }
    const d = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: main, recommend: 'Merge it', reason: 'its checks pass' })
    expect('question' in d && d.question).toBe(
      [
        'Leave PR #31 in o/r open, or merge it?',
        'Read just now, from this Mac and GitHub:',
        '- Pull request: #31, open, from the branch fix-31.',
        "- On this Mac: the branch is here, checked out in the repository's main folder, /repo.",
        '- Not committed: 1 file (notes.md).',
        '- Not pushed: nothing, GitHub has every commit.',
        'Claude recommends "Merge it": its checks pass.',
        'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub and on this Mac, with the main folder on it. Winding down does not wait on it as it stands, and the answer covers no later push.',
        'Merge it: Claude merges it, then moves the main folder to another branch and deletes its branch on this Mac and on GitHub.',
      ].join('\n'),
    )
  })

  test('open_cleanup_branch: opening names the branch made, its pull request and its deletion, and declining names what stays', () => {
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv', 'log.md'], state: { on: 'main', exists: false }, recommend: 'Open it', reason: 'finishing needs the reading committed' })
    expect('question' in c && c.question).toBe(
      [
        'Open the branch chore/readings to commit 2 files this session wrote, or not?',
        'Read just now, from this Mac:',
        '- Not committed in /repo: readings.csv, log.md.',
        '- That folder is on the branch: main.',
        '- The new branch: not on this Mac yet.',
        'Claude recommends "Open it": finishing needs the reading committed.',
        'Open it: Claude makes the new branch on this Mac, commits only these files on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made.',
        'Do not: no branch is made, on this Mac or on GitHub. The files stay uncommitted, and this answer settles nothing about them.',
      ].join('\n'),
    )
  })

  test('open_cleanup_branch, where whether the branch is already on this Mac could not be read: opening says the branch cannot be made if one is', () => {
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv'], state: { on: 'main', exists: { unread: 'fatal: not a git repository' } }, recommend: 'Open it', reason: 'finishing needs the reading committed' })
    const lines = 'question' in c ? c.question.split('\n') : []
    // The new branch is named once, whole, in the question's first line.
    expect(lines[0]).toBe('Open the branch chore/readings to commit 1 file this session wrote, or not?')
    expect(lines[4]).toBe('- The new branch: could not be read (fatal: not a git repository).')
    expect(lines[6]).toBe(
      'Open it: Claude makes the new branch on this Mac, commits only this file on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made. Whether a branch of that name is already on this Mac could not be read: if one is, this branch cannot be made.',
    )
  })

  test('a branch already on this Mac is a fault of the cleanup call, in words that say what to pass, and one not here or not read is none', () => {
    expect(cleanupAsked('chore/readings', { on: 'main', exists: true })).toEqual({ fault: 'The branch chore/readings is already on this Mac, so it cannot be opened as a new branch: pass a name no branch has yet.' })
    expect(cleanupAsked('chore/readings', { on: 'main', exists: false })).toEqual({ state: { on: 'main', exists: false } })
    expect(cleanupAsked('chore/readings', { on: 'main', exists: { unread: 'no git' } })).toEqual({ state: { on: 'main', exists: { unread: 'no git' } } })
  })

  test('the whole leave_branch question, as drawn', () => {
    expect(ask({ ...STATE, uncommitted: ['notes.md'], unpushed: 3 }, ['notes.md'])).toBe(
      [
        'Leave the branch fix-a in o/r as it is, or clean it up?',
        'Read just now, from this Mac and GitHub:',
        '- On this Mac: the branch is here, with a worktree at /repo/wt.',
        '- Not committed: 1 file (notes.md).',
        '- Not pushed: 3 commits.',
        '- Pull request: none.',
        'Claude recommends "Clean it up": its work is merged and nothing is left on it.',
        'Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch. This answer also covers notes.md, and no other file: winding down does not wait for it to be committed.',
        'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so Claude also deletes the branch on GitHub, or opens and merges a pull request for it. Deleting it loses the 1 file not committed and the 3 commits not pushed, unless saved first.',
      ].join('\n'),
    )
  })

  test('a question too tall for the dialog counts the files, and one that still cannot be shown whole is not drawn', () => {
    const many = Array.from({ length: 5 }, (_, i) => `a/long/folder/of/this/project/holding/file-number-${i}.ts`)
    const reason = 'x'.repeat(MAX_REASON)
    const d = branchQuestion({ branch: 'fix-a', repo: 'o/r', state: { ...STATE, uncommitted: many, unpushed: 3, pr: { number: 40, state: 'CLOSED' } }, own: [], recommend: 'Clean it up', reason })
    expect('question' in d && d.question).toContain('- Not committed: 5 files, whose names this question does not show.')
    // Past the dialog's cut in one sentence too, so in no form of it is every file named.
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: Array.from({ length: 60 }, (_, i) => `a/long/folder/of/this/project/file-${i}.ts`), state: { on: 'main', exists: false }, recommend: 'Open it', reason })
    expect('fault' in c && c.fault).toMatch(/^The question: it is \d+ UTF-16 code units, and the dialog shows text whole only up to 1500; and as one sentence it is \d+ UTF-16 code units, which the dialog cuts at 2000$/)
    expect('fault' in c && [c.room, c.any]).toEqual([0, 0])
  })
})

describe('the questions fit the dialog at the lengths of real names, and are still drawn past them', () => {
  // The reason every state takes at short and real lengths, and what every state still takes past them.
  const FLOOR: Record<string, number> = { short: 80, real: 80, beyond: 36 }
  const UNREAD_NEW = { unread: 'error: cannot lock ref and some more words of a reason that runs to eighty chars' }
  const PLACES = [['the main folder', 'main'], ['a worktree', 'worktree']] as const
  // Where Claude Code's dialog cuts a question, in UTF-16 code units (mod-kit's shown.ts, at MAX_QUESTION).
  const DIALOG_CUT = 2000
  const READS: [string, { on: string | { unread: string }; exists: false | { unread: string } }][] = [
    ['read', { on: 'main', exists: false }],
    ['the folder not read', { on: LONG_WHY, exists: false }],
    ['neither read', { on: LONG_WHY, exists: UNREAD_NEW }],
  ]
  // The cleanup questions of the grid not drawn with the reason each set of lengths is held to, by
  // state, place and files: the longest start of that reason each still takes, recommending "Open it"
  // and then "Do not", 0 where it takes none. With 40 files main's sentence passes the dialog's cut.
  const NO_REASON = [
    ['read, the main folder, naming 40', 0, 0],
    ['read, a worktree, naming 40', 0, 0],
    ['the folder not read, the main folder, naming 40', 0, 0],
    ['the folder not read, a worktree, naming 40', 0, 0],
    ['neither read, the main folder, naming 40', 0, 0],
    ['neither read, a worktree, naming 40', 0, 0],
  ] as const
  const notDrawnSaid = (rows: readonly (readonly [string, number, number])[]) =>
    rows.flatMap(([state, open, not]) => ([['Open it', open], ['Do not', not]] as const).map(([recommend, room]) => `open_cleanup_branch, ${state}, recommending "${recommend}": ${room ? `a reason of ${room}` : 'no reason'}`))
  const NOT_AT_FLOOR: Record<string, string[]> = {
    short: notDrawnSaid([
      ['read, the main folder, naming 40', 31, 31],
      ['read, a worktree, naming 40', 31, 31],
      ['the folder not read, the main folder, naming 10', 46, 47],
      ['the folder not read, the main folder, naming 40', 31, 31],
      ['the folder not read, a worktree, naming 10', 46, 47],
      ['the folder not read, a worktree, naming 40', 31, 31],
      ['neither read, the main folder, naming 40', 31, 31],
      ['neither read, a worktree, naming 40', 31, 31],
    ]),
    real: notDrawnSaid([['read, the main folder, naming 10', 46, 47], ...NO_REASON.slice(0, 5), ['neither read, a worktree, naming 5', 46, 47], ...NO_REASON.slice(5)]),
    beyond: notDrawnSaid(NO_REASON),
  }
  // At real lengths, with a reason of 80 characters: the form the cleanup question takes at each number of files from 1 to 40.
  const CLEANUP_FORMS = [
    'read, the main folder: lines 1 to 9, lines shorter 10, sentence 11 to 38, sentence shorter 39, not asked 40',
    'read, a worktree: lines 1 to 8, lines shorter 9, sentence 10 to 38, sentence shorter 39, not asked 40',
    'the folder not read, the main folder: lines 1 to 8, lines shorter 9, sentence 10 to 38, sentence shorter 39, not asked 40',
    'the folder not read, a worktree: lines 1 to 7, lines shorter 8, sentence 9 to 38, sentence shorter 39, not asked 40',
    'neither read, the main folder: lines 1 to 5, lines shorter 6, sentence 7 to 38, sentence shorter 39, not asked 40',
    'neither read, a worktree: lines 1 to 4, lines shorter 5, sentence 6 to 38, sentence shorter 39, not asked 40',
  ]
  type Ask = [string, (reason: string) => Drawn<unknown>]
  // Every question of the grid for one set of lengths, each as the call that draws it with a reason.
  const asksAt = (l: Lengths): Ask[] => {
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
    // The cleanup question names every file and counts none, so its states run from one file to more than any form of it names.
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
  // A question in lines is held to the dialog's rows, and the cleanup question's one sentence to the dialog's cut.
  const shownWhole = (question: string) => (question.includes('\n') ? rowsAt(question) <= MAX_QUESTION_ROWS : question.length <= DIALOG_CUT)
  const roomSaid = (d: Drawn<unknown>) => ('question' in d ? 'drawn' : d.room ? `a reason of ${d.room}` : 'no reason')
  // Each drawn with a reason of `n` characters.
  const drawnAt = (l: Lengths, n: number): [string, Drawn<unknown>][] => asksAt(l).map(([title, ask]) => [title, ask(reasonOf(n))])

  test('the lengths the grid is drawn at are the ones it names', () => {
    expect([REAL.main.length, REAL.worktree.length, REAL.branch.length, REAL.repo.length]).toEqual([66, 93, 37, 25])
    expect([BEYOND.main.length, BEYOND.worktree.length, BEYOND.branch.length]).toEqual([160, 160, 80])
    expect(LONG_WHY.unread.length).toBe(80)
  })

  for (const l of LENGTHS) {
    test(`at ${l.title} lengths every state of the branch and pull request questions is drawn, in the rows the dialog shows, with a reason of ${FLOOR[l.title]} characters, and so is the cleanup question but where it names more files than that reason leaves room for`, () => {
      const all = drawnAt(l, FLOOR[l.title] ?? 0)
      expect(all.length).toBeGreaterThan(700)
      // Named by its title alone: a failing question's own words would bury which state it is.
      expect(all.filter(([, d]) => !('question' in d)).map(([title, d]) => `${title}: ${roomSaid(d)}`)).toEqual(NOT_AT_FLOOR[l.title] ?? ['no list'])
      expect(all.filter(([, d]) => 'question' in d && !shownWhole(d.question)).map(([title]) => title)).toEqual([])
    })
  }

  test("the grid holds 5 and 40 uncommitted files of the session's, named at the lengths real files are, in a worktree and in the main folder: at real lengths every question about them is drawn with a reason of 80 characters", () => {
    const lengths = ownFiles(40).map(f => f.length)
    expect([ownFiles(5).length, lengths.length, Math.min(...lengths), Math.max(...lengths)]).toEqual([5, 40, 9, 56])
    const many = drawnAt(REAL, 80).filter(([title]) => /, (5|40) files, |, naming 5, /.test(title))
    expect(['leave_branch', 'leave_pr_open', 'open_cleanup_branch'].map(tool => many.filter(([title]) => title.startsWith(`${tool}, `)).length)).toEqual([280, 112, 12])
    expect(many.filter(([, d]) => !('question' in d)).map(([title, d]) => `${title}: ${roomSaid(d)}`)).toEqual((NOT_AT_FLOOR.real ?? []).filter(title => title.includes(', naming 5, ')))
  })

  test('the grid holds cleanup questions naming 10, 20 and 40 files, in a worktree and in the main folder, in each of its three states', () => {
    for (const l of LENGTHS)
      for (const [place] of PLACES)
        expect([10, 20, 40].map(n => asksAt(l).filter(([title]) => title.startsWith('open_cleanup_branch, ') && title.includes(`, ${place}, naming ${n}, `)).length)).toEqual([6, 6, 6])
  })

  // The cleanup question as origin/main asks it, in one sentence naming every file, with the
  // session's reason in its parenthesis: `said` is that reason, alone as on main or behind the answer it is for.
  const mainSentence = (branch: string, files: readonly string[], said: string) =>
    `Open the branch ${branch} to commit ${files.join(', ')} (${said})? Winding down lets it start for these files only, and finishes it like any other PR.`
  // The form each cleanup question takes from 1 file to 40, as runs of file counts: in lines, in
  // lines with a shorter reason, in main's one sentence, in that sentence with a shorter reason, not asked.
  const formsOf = (l: Lengths, root: string, state: (typeof READS)[number][1], recommend: string, reason: string, filesOf: (n: number) => string[] = ownFiles, to = 40): string => {
    const runs: [string, number, number][] = []
    for (let n = 1; n <= to; n++) {
      const d = cleanupQuestion({ branch: l.branch, root, files: filesOf(n), state, recommend, reason })
      const lines = 'question' in d ? d.question.includes('\n') : d.fault.split('; and as one sentence').length === 1
      const form = `${lines ? 'lines' : 'sentence'}${'question' in d ? '' : d.room ? ' shorter' : ' none'}`.replace('sentence none', 'not asked')
      const last = runs.at(-1)
      if (last?.[0] === form) last[2] = n
      else runs.push([form, n, n])
    }
    return runs.map(([form, from, to]) => `${form} ${from === to ? from : `${from} to ${to}`}`).join(', ')
  }

  test("the cleanup question is asked in main's one sentence from the first file count its lines take no reason at, and not at all only where that sentence passes the dialog's cut", () => {
    const reason = reasonOf(80)
    const table = READS.flatMap(([read, state]) => PLACES.map(([place, root]) => `${read}, ${place}: ${formsOf(REAL, REAL[root], state, 'Open it', reason)}`))
    expect(table).toEqual(CLEANUP_FORMS)
    // "Do not" is one character shorter than "Open it" in the reason's line and in the sentence, and no boundary moves by it.
    expect(READS.flatMap(([read, state]) => PLACES.map(([place, root]) => `${read}, ${place}: ${formsOf(REAL, REAL[root], state, 'Do not', reason)}`))).toEqual(CLEANUP_FORMS)
  })

  test("wherever the cleanup question is not in lines it is main's sentence word for word, or main's sentence is past the dialog's cut and nothing is asked", () => {
    const faults: string[] = []
    let sentences = 0
    let alone = 0
    let refused = 0
    for (const l of LENGTHS)
      for (const [read, state] of READS)
        for (const [place, root] of PLACES)
          for (const recommend of CLEANUP_ANSWERS)
            for (const reason of [reasonOf(1), reasonOf(80), reasonOf(MAX_REASON)])
              for (let n = 1; n <= 40; n++) {
                const files = ownFiles(n)
                const at = `${l.title}, ${read}, ${place}, ${n} files, "${recommend}", a reason of ${reason.length}`
                const d = cleanupQuestion({ branch: l.branch, root: l[root], files, state, recommend, reason })
                // Main's own sentence, and the same with the answer the reason is for, which is asked while it fits.
                const whole = mainSentence(l.branch, files, reason)
                const named = mainSentence(l.branch, files, `Claude recommends "${recommend}": ${reason}`)
                // In lines, or refused with a shorter reason that its lines take: not this row's.
                if ('question' in d ? d.question.includes('\n') : d.fault.split('; and as one sentence').length === 1) continue
                if ('question' in d) {
                  sentences++
                  if (named.length > DIALOG_CUT) alone++
                  if (d.question !== (named.length <= DIALOG_CUT ? named : whole)) faults.push(`${at}: asked in other words than main's sentence`)
                  if (d.question.length > DIALOG_CUT) faults.push(`${at}: asked at ${d.question.length} characters, past the cut`)
                  if (JSON.stringify(d.opens.files) !== JSON.stringify(files)) faults.push(`${at}: hands back other files than it names`)
                  continue
                }
                refused++
                if (whole.length <= DIALOG_CUT) faults.push(`${at}: not asked, though main's sentence is ${whole.length} characters`)
                // The numbers of the refusal: the reason cut to the first is asked, one of the second in other words too, and no reason where it says none.
                const cut = (r: string) => cleanupQuestion({ branch: l.branch, root: l[root], files, state, recommend, reason: r })
                if (d.room > 0 && !('question' in cut(reason.slice(0, d.room)))) faults.push(`${at}: not asked with the reason cut to ${d.room}`)
                if (d.room > 0 && 'question' in cut(reason.slice(0, d.room + 1))) faults.push(`${at}: asked with one character more than ${d.room}`)
                if (d.room > 0 && !('question' in cut('w'.repeat(d.any)))) faults.push(`${at}: not asked with another reason of ${d.any}`)
                if (d.room === 0 && mainSentence(l.branch, files, 'x').length <= DIALOG_CUT) faults.push(`${at}: no reason is said to fit, and one character does`)
              }
    expect(faults).toEqual([])
    expect([sentences > 1000, alone > 10, refused > 50]).toEqual([true, true, true])
  })

  test("no cleanup question hands back, to be recorded, a file it did not name, at 1, 5, 6, 10, 20 and 40 files, in lines or in main's sentence", () => {
    let drawn = 0
    for (const l of LENGTHS)
      for (const [read, state] of READS)
        for (const [place, root] of PLACES)
          for (const n of [1, 5, 6, 10, 20, 40])
            for (const reason of [reasonOf(1), reasonOf(80)]) {
              const files = ownFiles(n)
              const d = cleanupQuestion({ branch: l.branch, root: l[root], files, state, recommend: 'Open it', reason })
              if (!('question' in d)) continue
              drawn++
              const at = `${l.title}, ${read}, ${place}, ${n} files`
              // Every name stands whole between the separators the question sets around it.
              const named = d.opens.files.filter(f => new RegExp(`(: | commit |, )${f.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(, |\\.\n| \\()`).test(d.question))
              expect(`${at}: ${JSON.stringify(d.opens.files)}`).toBe(`${at}: ${JSON.stringify(files)}`)
              expect(`${at}: ${named.length} named`).toBe(`${at}: ${n} named`)
            }
    expect(drawn).toBeGreaterThan(150)
  })

  // What a question says once where it shows a name in double quotes.
  const QUOTED_NOTE = 'A name in double quotes holds a character that might not show here as written: each such character is written with backslashes.'
  // Each kind of file name Dan would not read as written, and the form a question shows it in. A
  // screenshot is under the name macOS gives it on a 12 hour clock.
  const cp = (...points: number[]) => String.fromCodePoint(...points)
  const SCREENSHOT = `Screenshot 2026-12-01 at 10.48.18${cp(0x202f)}AM.png`
  const ODD_NAMES: [string, string, string][] = [
    ['a line break', 'docs/a\nb.md', '"docs/a\\nb.md"'],
    ['a tab', 'docs/a\tb.md', '"docs/a\\tb.md"'],
    ['a carriage return', 'docs/a\rb.md', '"docs/a\\rb.md"'],
    ['the escape character', `docs/a${cp(0x1b)}b.md`, '"docs/a\\033b.md"'],
    ['a no break space', `Budget${cp(0xa0)}2026.xlsx`, '"Budget\\302\\2402026.xlsx"'],
    ['the narrow no break space of a macOS screenshot name', SCREENSHOT, '"Screenshot 2026-12-01 at 10.48.18\\342\\200\\257AM.png"'],
    ['a zero width space', `docs/zero${cp(0x200b)}width.md`, '"docs/zero\\342\\200\\213width.md"'],
    ['a right to left mark', `docs/a${cp(0x200f)}b.md`, '"docs/a\\342\\200\\217b.md"'],
    ['an emoji with a joiner', `docs/${cp(0x1f468, 0x200d, 0x1f469)}.png`, `"docs/${cp(0x1f468)}\\342\\200\\215${cp(0x1f469)}.png"`],
    ['an HTML tag', 'docs/<b>.md', '"docs/\\074b>.md"'],
    ['a markdown link', 'docs/[a](b).md', '"docs/[a\\135(b).md"'],
    ['a link definition', 'docs/a]:b.md', '"docs/a\\135:b.md"'],
    ['a character reference', 'docs/a&amp;b.md', '"docs/a\\046amp;b.md"'],
    ['a tag between backticks', 'docs/`<b>`.md', '"docs/`\\074b>`.md"'],
    ['half a tag between backticks', 'docs/`<b`.md', '"docs/`\\074b`.md"'],
    ['a quote and a backslash beside a tab', 'say "hi"\\\t.md', '"say \\"hi\\"\\\\\\t.md"'],
    ['a double quote', 'say "hi".md', '"say \\"hi\\".md"'],
    ['a backslash', 'back\\slash.md', '"back\\\\slash.md"'],
    // Judged alone, a name with white space at an end reads as written; it does not where it stands in a list.
    ['a tab at its end', 'tabend\t', '"tabend\\t"'],
    ['a tab at its start', '\ttabstart', '"\\ttabstart"'],
  ]
  // The class the dialog's check refuses as not seen, written here a second time so the row does not judge by the code's own reader.
  const NOT_SEEN = /[^\P{C}\n]|[^\P{Z} ]|\p{Default_Ignorable_Code_Point}/u
  const askOdd = (files: string[], reason = reasonOf(80)) => cleanupQuestion({ branch: REAL.branch, root: REAL.main, files, state: { on: 'main', exists: false }, recommend: 'Open it', reason })

  for (const [kind, odd, shown] of ODD_NAMES)
    test(`a file name holding ${kind} is asked about in lines and in main's one sentence alike, shown in double quotes with what Dan would not read as written behind backslashes, and the name handed back to be recorded is the real one`, () => {
      const reason = reasonOf(80)
      // Beside eleven ordinary names, where the lines take no reason: main's sentence, with the name quoted and the note said once.
      const sentence = askOdd([...ownFiles(11), odd])
      expect('question' in sentence ? sentence.question : sentence).toBe(
        `Open the branch ${REAL.branch} to commit ${[...ownFiles(11), shown].join(', ')} (Claude recommends "Open it": ${reason})? ${QUOTED_NOTE} Winding down lets it start for these files only, and finishes it like any other PR.`,
      )
      expect('question' in sentence && sentence.opens.files).toEqual([...ownFiles(11), odd])
      // Alone, in lines.
      const lines = askOdd([odd])
      expect('question' in lines ? lines.question : lines).toContain(`\n- Not committed in ${REAL.main}: ${shown}. ${QUOTED_NOTE}\n- That folder is on the branch: main.\n`)
      expect('question' in lines && lines.opens.files).toEqual([odd])
      for (const d of [sentence, lines]) {
        const q = 'question' in d ? d.question : ''
        expect([NOT_SEEN.test(q), /<[A-Za-z!?\/]|\][(\[:]|&(?:#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);/.test(q), q.split(QUOTED_NOTE).length]).toEqual([false, false, 2])
      }
      expect('question' in sentence && sentence.question.includes('\n')).toBe(false)
      // The form is git's quoting: the reader of what git status prints reads it back as the file's real name.
      expect(porcelainFiles(`?? ${shown}\n`)).toEqual([odd])
    })

  test('a file name Dan reads as written is shown as it is, in neither quotes nor backslashes, and the question says nothing of quoted names: a bracket that opens no link, an ampersand, an apostrophe, backticks, underscores', () => {
    const plain = ['app/[id]/page.tsx', 'R&D notes.md', 'a<3.md', "don't.md", 'docs/`code`.md', '__init__.py', 'notes (final) [2].md']
    for (const files of [plain, [...ownFiles(11), ...plain]]) {
      const d = askOdd(files)
      expect('question' in d && [d.question.includes(files.join(', ')), d.question.includes('double quotes'), d.opens.files]).toEqual([true, false, files])
    }
  })

  test('a file whose name is spelled like the quoted form of another file is quoted in its turn, so the two are never shown as one name: a double quote, notes, a backslash, n, draft.md, a double quote, beside notes, a line break, draft.md', () => {
    const spelled = '"notes\\ndraft.md"'
    const broken = 'notes\ndraft.md'
    expect([spelled.length, broken.length]).toEqual([17, 14])
    const shownSpelled = '"\\"notes\\\\ndraft.md\\""'
    const shownBroken = '"notes\\ndraft.md"'
    const both = askOdd([spelled, broken])
    expect('question' in both ? both.question : both).toContain(`\n- Not committed in ${REAL.main}: ${shownSpelled}, ${shownBroken}. ${QUOTED_NOTE}\n`)
    expect('question' in both && both.opens.files).toEqual([spelled, broken])
    const alone = [spelled, broken].map(file => {
      const d = askOdd([file])
      return 'question' in d ? (d.question.split('\n').find(line => line.startsWith('- Not committed in ')) ?? '') : ''
    })
    expect(alone).toEqual([shownSpelled, shownBroken].map(shown => `- Not committed in ${REAL.main}: ${shown}. ${QUOTED_NOTE}`))
    // Each form is read back by the reader of what git status prints as the file it stands for.
    expect([shownSpelled, shownBroken].flatMap(shown => porcelainFiles(`?? ${shown}\n`))).toEqual([spelled, broken])
  })

  // What a question says once where a name it shows in double quotes starts or ends with a plain space.
  const SPACED_NOTE =
    'A name in double quotes starts or ends with a space, which the quotes show, or holds a character that might not show here as written: each such character is written with backslashes.'
  const SPACED_NAMES: [string, string, string][] = [
    ['that is only plain spaces', '   ', '"   "'],
    ['with a plain space at its start', ' lead.md', '" lead.md"'],
    ['with a plain space at its end', 'trail.md ', '"trail.md "'],
    ['with two plain spaces at its end', 'notes.txt  ', '"notes.txt  "'],
    ['with two plain spaces at its start', '  README.md', '"  README.md"'],
  ]
  for (const [kind, spaced, shown] of SPACED_NAMES)
    test(`a file name ${kind} is shown in double quotes, so Dan sees where it starts and ends, in lines and in main's one sentence alike, with the note that says what the quotes show, and the name handed back to be recorded is the real one`, () => {
      const reason = reasonOf(80)
      const sentence = askOdd([...ownFiles(11), spaced])
      expect('question' in sentence ? sentence.question : sentence).toBe(
        `Open the branch ${REAL.branch} to commit ${[...ownFiles(11), shown].join(', ')} (Claude recommends "Open it": ${reason})? ${SPACED_NOTE} Winding down lets it start for these files only, and finishes it like any other PR.`,
      )
      expect('question' in sentence && sentence.opens.files).toEqual([...ownFiles(11), spaced])
      const lines = askOdd([spaced])
      expect('question' in lines ? lines.question : lines).toContain(`\n- Not committed in ${REAL.main}: ${shown}. ${SPACED_NOTE}\n- That folder is on the branch: main.\n`)
      expect('question' in lines && lines.opens.files).toEqual([spaced])
      for (const d of [sentence, lines]) {
        const q = 'question' in d ? d.question : ''
        expect([q.split(SPACED_NOTE).length, q.includes(QUOTED_NOTE)]).toEqual([2, false])
      }
      // The form is the one git status prints for the name, and its reader reads it back as the real name.
      expect(porcelainFiles(`?? ${shown}\n`)).toEqual([spaced])
    })

  test('beside a name quoted for a character behind a backslash, a name quoted for a space at its end gets the one note that is true of both, said once, and a space inside a name quotes nothing', () => {
    const both = askOdd([' lead.md', 'docs/a\tb.md', 'mid space.md'])
    expect('question' in both ? both.question : both).toContain(`\n- Not committed in ${REAL.main}: " lead.md", "docs/a\\tb.md", mid space.md. ${SPACED_NOTE}\n`)
    expect('question' in both && [both.question.split(SPACED_NOTE).length, both.question.includes(QUOTED_NOTE), both.opens.files]).toEqual([2, false, [' lead.md', 'docs/a\tb.md', 'mid space.md']])
    const inside = askOdd(['mid space.md'])
    expect('question' in inside && [inside.question.includes(': mid space.md.\n'), inside.question.includes('double quotes')]).toEqual([true, false])
  })

  // The sentence with one name quoted: main's, with the name in its quoted form and the note after the question mark.
  const quotedSentence = (branch: string, shown: readonly string[], said: string) => mainSentence(branch, shown, said).replace(')? ', `)? ${QUOTED_NOTE} `)
  // At real lengths in the main folder, both reads good, a reason of 80: the forms from 1 file to 45 with the screenshot among them.
  const SCREENSHOT_FORMS = 'lines 1 to 7, lines shorter 8, sentence 9 to 35, sentence shorter 36 to 37, not asked 38 to 45'

  test('with a quoted name the sentence is longer by its backslashes and the note, and the rule of length is the one for ordinary names: asked while it is within the cut, with the reason alone, then with a shorter reason, then not at all, with leave_branch named', () => {
    const state = { on: 'main', exists: false } as const
    const reason = reasonOf(80)
    const filesOf = (n: number) => [...ownFiles(n - 1), SCREENSHOT]
    const shownOf = (n: number) => [...ownFiles(n - 1), ODD_NAMES.find(([, odd]) => odd === SCREENSHOT)?.[2] ?? '']
    expect(formsOf(REAL, REAL.main, state, 'Open it', reason, filesOf, 45)).toBe(SCREENSHOT_FORMS)
    const faults: string[] = []
    let [asked, alone, shorter, none] = [0, 0, 0, 0]
    for (let n = 1; n <= 45; n++) {
      const d = cleanupQuestion({ branch: REAL.branch, root: REAL.main, files: filesOf(n), state, recommend: 'Open it', reason })
      if ('question' in d ? d.question.includes('\n') : d.fault.split('; and as one sentence').length === 1) continue
      const named = quotedSentence(REAL.branch, shownOf(n), `Claude recommends "Open it": ${reason}`)
      const whole = quotedSentence(REAL.branch, shownOf(n), reason)
      if ('question' in d) {
        asked++
        if (named.length > DIALOG_CUT) alone++
        if (d.question !== (named.length <= DIALOG_CUT ? named : whole)) faults.push(`${n} files: asked in other words than the sentence with the name quoted`)
        if (JSON.stringify(d.opens.files) !== JSON.stringify(filesOf(n))) faults.push(`${n} files: hands back other files than the real ones`)
        continue
      }
      if (whole.length <= DIALOG_CUT) faults.push(`${n} files: not asked, though the sentence is ${whole.length} characters`)
      const cut = (r: string) => cleanupQuestion({ branch: REAL.branch, root: REAL.main, files: filesOf(n), state, recommend: 'Open it', reason: r })
      if (d.room > 0) {
        shorter++
        if (!('question' in cut(reason.slice(0, d.room))) || 'question' in cut(reason.slice(0, d.room + 1))) faults.push(`${n} files: the reason cut to ${d.room} is not the longest asked`)
      } else {
        none++
        if (quotedSentence(REAL.branch, shownOf(n), 'x').length <= DIALOG_CUT) faults.push(`${n} files: no reason is said to fit, and one character does`)
        if (!cleanupRefused(d, REAL.branch, state).includes(' ask Dan with leave_branch about the branch main, ')) faults.push(`${n} files: the refusal does not name leave_branch`)
      }
    }
    expect(faults).toEqual([])
    expect([asked, alone, shorter, none]).toEqual([27, 1, 2, 8])
  })

  test('a reason refused in the one sentence for markup in backticks is said to need other words, never to be quoted in backticks, which that sentence does not read as code', () => {
    const d = askOdd(ownFiles(12), 'the note on `<b>` belongs in the record')
    expect('fault' in d && d.fault).toMatch(
      /; and as one sentence in its word "<b>", it holds "<b>" at character 1, which a surface that draws HTML takes for a tag or a comment and does not draw\. Reword it: in one sentence, text in backticks is judged like any other$/,
    )
    expect('fault' in d && d.fault.includes('quote it that way')).toBe(false)
    // Each kind of markup the check refuses ends in the same advice, and none of it is left in what is said of the sentence.
    for (const reason of ['see `a](b)` for it', 'see `a]:b` for it', 'see `&amp;` for it']) {
      const other = askOdd(ownFiles(12), reason)
      const ofSentence = 'fault' in other ? (other.fault.split('; and as one sentence ')[1] ?? '') : ''
      expect([ofSentence.includes('Code in backticks'), ofSentence.endsWith('. Reword it: in one sentence, text in backticks is judged like any other')]).toEqual([false, true])
    }
  })

  test('a cleanup question asked in no form says so with the way on: the files can be left as they are through leave_branch, for the branch their folder is on', () => {
    const d = cleanupQuestion({ branch: REAL.branch, root: REAL.main, files: ownFiles(40), state: { on: 'main', exists: false }, recommend: 'Open it', reason: reasonOf(80) })
    expect('fault' in d && cleanupRefused(d, REAL.branch, { on: 'main', exists: false })).toBe(
      `The question would not reach Dan whole (The question: it is 2577 UTF-16 code units, and the dialog shows text whole only up to 1500; and as one sentence it is 2081 UTF-16 code units, which the dialog cuts at 2000), so he was not asked and nothing was recorded: winding down still refuses the branch ${REAL.branch}. No reason fits, however short: tell Dan that this question cannot be drawn, and why. These files can be left uncommitted instead: ask Dan with leave_branch about the branch main, which their folder is on, and winding down does not wait on the files his "Leave it as it is" covers.`,
    )
    // Where the folder's branch was not read, no tool covers its files, and the refusal says that.
    expect('fault' in d && cleanupRefused(d, REAL.branch, { on: { unread: 'a detached head names no branch' }, exists: false })).toMatch(
      / and why\. Their folder is on no branch that could be read \(a detached head names no branch\), so leave_branch covers none of these files: tell Dan that too, who can turn winding down off\.$/,
    )
    // A refusal that a shorter reason ends names that reason's length and no other way.
    const shorter = cleanupQuestion({ branch: REAL.branch, root: REAL.main, files: ownFiles(10), state: { on: 'main', exists: false }, recommend: 'Open it', reason: reasonOf(80) })
    expect('fault' in shorter && shorter.room > 0 && cleanupRefused(shorter, REAL.branch, { on: 'main', exists: false })).toBe('fault' in shorter && notWhole(shorter, `winding down still refuses the branch ${REAL.branch}`))
  })

  for (const l of LENGTHS) {
    test(`at ${l.title} lengths no branch question of the grid hands back, to be recorded, a name or a number it did not show`, () => {
      for (const [title, state] of statesOf(l))
        for (const recommend of BRANCH_ANSWERS) {
          const own = isUnread(state.uncommitted) ? [] : state.uncommitted
          const d = branchQuestion({ branch: l.branch, repo: l.repo, state, own, recommend, reason: reasonOf(FLOOR[l.title] ?? 0) })
          if (!('question' in d)) continue
          const shown = /^- Not committed: (.*)$/m.exec(d.question)?.[1] ?? ''
          const said = /, not named here, while (\d+) or fewer are uncommitted\./.exec(d.question)?.[1]
          const faults = [
            ...d.leaves.files.filter(f => !shown.includes(f)).map(f => `${f} is handed back and not shown`),
            ...(d.leaves.unnamed !== Number(said ?? 0) ? [`${d.leaves.unnamed} is handed back where the question says ${said ?? 'no number'}`] : []),
            ...(d.leaves.files.length + d.leaves.unnamed !== own.length ? ["names and number do not come to the session's files"] : []),
          ]
          expect(`${title}, recommending "${recommend}": ${faults.join('; ')}`).toBe(`${title}, recommending "${recommend}": `)
        }
    })
  }

  test("a refusal's second number holds whatever the words: in every question of the grid refused a reason of 160 characters, each reason of exactly that many characters is drawn, an ordinary sentence and the words that wrap worst alike", () => {
    // Reasons of exactly `n` characters: two ordinary sentences, one word, and words sized to leave the most of each row empty.
    const reasonsOf = (n: number): string[] => [
      'Pull request 4020 merged this work on Monday and the two commits left here are a scratch experiment that nobody asked for, so nothing of value would go with it'.slice(0, n).trimEnd().padEnd(n, 'q'),
      'superseded notwithstanding recommendations straightforwardly uncommitted '.repeat(4).slice(0, n).trimEnd().padEnd(n, 'y'),
      'w'.repeat(n),
      ...[38, 44, 74].map(w => `${'x'.repeat(w)} `.repeat(5).slice(0, n).trimEnd().padEnd(n, 'z')),
    ]
    let refused = 0
    for (const l of [REAL, BEYOND])
      for (const [title, ask] of asksAt(l)) {
        const d = ask(reasonOf(MAX_REASON))
        if (!('fault' in d) || d.room === 0) continue
        refused++
        const notDrawn = d.any > 0 && d.any <= d.room ? reasonsOf(d.any).filter(r => !('question' in ask(r))) : ['no number that holds']
        expect(`${l.title}, ${title}, at ${d.any}: ${JSON.stringify(notDrawn)}`).toBe(`${l.title}, ${title}, at ${d.any}: []`)
      }
    expect(refused).toBeGreaterThan(100)
  })

  test("a refusal's second number is never more than the characters the dialog still shows whole: text of 1,480 characters in 20 rows leaves a reason 20, where its rows alone leave 45", () => {
    // No question of the grid is this dense, so the limit is held on text made for it: 18 full rows and one of 94 characters.
    const dense = `${`${'x'.repeat(76)}\n`.repeat(18)}${'y'.repeat(94)}`
    expect([dense.length, rowsAt(dense)]).toEqual([1480, 20])
    expect(anyRoom(dense, 30)).toBe(20)
    // As many rows of one character each: the rows decide.
    const sparse = `${'x\n'.repeat(19)}x`
    expect([sparse.length, rowsAt(sparse)]).toEqual([39, 20])
    expect(anyRoom(sparse, 30)).toBe(45)
  })

  test("a refusal's first number holds as it stands: in every question of the grid refused a reason, that reason cut to its first so many characters is drawn, a space at the cut and all", () => {
    let refused = 0
    for (const l of [REAL, BEYOND])
      for (const reason of [reasonOf(MAX_REASON), 'a '.repeat(MAX_REASON / 2).trimEnd()])
        for (const [title, ask] of asksAt(l)) {
          const d = ask(reason)
          if (!('fault' in d) || d.room === 0) continue
          refused++
          expect(`${l.title}, ${title}, cut to ${d.room}: ${'question' in ask(reason.slice(0, d.room))}`).toBe(`${l.title}, ${title}, cut to ${d.room}: true`)
        }
    expect(refused).toBeGreaterThan(200)
  })

  test('at real lengths the M1 states (GitHub ahead, the pull request merged or not read) take a reason of 80 characters in the main folder and in a worktree with a file', () => {
    const m1 = drawnAt(REAL, 80).filter(([title]) => /^leave_branch, (the main folder|a worktree, 1 file), (GitHub ahead by 1|diverged 1 and 2|GitHub commit not on this Mac), (merged|pull request not read)/.test(title))
    expect(m1.length).toBe(24)
    expect(m1.filter(([, d]) => !('question' in d)).map(([title]) => title)).toEqual([])
  })

  test('past real lengths the branch is named whole and the folder by the end of its path, behind a mark that it is cut', () => {
    // Every question drawn: which are not, at these lengths, is held by the row of every state.
    for (const [title, d] of drawnAt(BEYOND, 36)) if ('question' in d) expect(`${title}: ${d.question.includes(BEYOND.branch)}`).toBe(`${title}: true`)
    const d = branchQuestion({ branch: BEYOND.branch, repo: BEYOND.repo, state: { here: true, worktree: BEYOND.worktree, uncommitted: [OWN_FILE], unpushed: LONG_WHY, pr: LONG_WHY }, own: [OWN_FILE], recommend: 'Clean it up', reason: reasonOf(36) })
    const shown = /with a worktree at (\S+)\.\n/.exec('question' in d ? d.question : '')?.[1] ?? ''
    expect(shown.startsWith('.../')).toBe(true)
    expect(shown.length).toBeLessThanOrEqual(SHORT_PATH)
    // What follows the mark is the end of the path the tool read, and nothing else.
    expect(BEYOND.worktree.endsWith(shown.slice('...'.length))).toBe(true)
  })

  test('a folder whose path fits is shown whole, and one cut short only where the question does not fit whole', () => {
    const state: BranchState = { here: true, worktree: REAL.worktree, uncommitted: [], unpushed: 0, pr: null }
    const whole = branchQuestion({ branch: REAL.branch, repo: REAL.repo, state, own: [], recommend: 'Clean it up', reason: reasonOf(80) })
    expect('question' in whole && whole.question).toContain(`with a worktree at ${REAL.worktree}.`)
    const tall: BranchState = { ...state, uncommitted: [OWN_FILE], unpushed: LONG_WHY, pr: LONG_WHY }
    const cut = branchQuestion({ branch: REAL.branch, repo: REAL.repo, state: tall, own: [OWN_FILE], recommend: 'Clean it up', reason: reasonOf(80) })
    expect('question' in cut && cut.question).toContain('with a worktree at .../Apps/claude-config/.claude/worktrees/fix-3966.')
    // The file is still named, and still covered by its name: a cut path changes nothing an answer covers.
    expect('question' in cut && cut.leaves).toEqual({ files: [OWN_FILE], unnamed: 0 })
  })

  test('the pull request question cuts its folder short before any file goes unnamed: five files that fit beside the end of the path are each named, never counted', () => {
    const branchState: BranchState = { here: true, worktree: REAL.worktree, uncommitted: ownFiles(5), unpushed: 0, pr: { number: REAL.pr, state: 'CLOSED' } }
    const d = prQuestion({ pr: `PR #${REAL.pr} in ${REAL.repo}`, number: REAL.pr, state: 'CLOSED', head: 'aaa1111222233334444', branch: REAL.branch, branchState, closedAs: `PR #${REAL.pr + 1} superseded it`, recommend: 'Leave it closed', reason: reasonOf(80) })
    const question = 'question' in d ? d.question : ''
    // The cut is what makes the room: with the folder whole, these names fit only as a number.
    expect(question).toContain('with a worktree at .../Apps/claude-config/.claude/worktrees/fix-3966.')
    expect(question).toContain(`- Not committed: 5 files (${ownFiles(5).join(', ')}).`)
  })

  test('a question shows one folder, cut by its own length: two folders that differ only before the cut are shown as the same text, each in its own question', () => {
    const a = `/Folks/one/${'a-folder/'.repeat(12)}project`
    const b = `/Folks/two/${'a-folder/'.repeat(12)}project`
    expect(shortPath(a)).toBe('.../a-folder/a-folder/a-folder/a-folder/a-folder/project')
    expect(shortPath(b)).toBe(shortPath(a))
    // Drawn where only the cut path fits: each question names its own folder by that text.
    const shown = [a, b].map(worktree => {
      const d = branchQuestion({ branch: REAL.branch, repo: REAL.repo, state: { here: true, worktree, uncommitted: [OWN_FILE], unpushed: LONG_WHY, pr: LONG_WHY }, own: [OWN_FILE], recommend: 'Clean it up', reason: reasonOf(36) })
      return /with a worktree at (\S+)\.\n/.exec('question' in d ? d.question : '')?.[1]
    })
    expect(shown).toEqual([shortPath(a), shortPath(a)])
    expect(shortPath('/repo/wt')).toBe('/repo/wt')
    // A last name longer than the room is cut inside the name, behind the same mark.
    expect(shortPath(`/Users/${'x'.repeat(200)}`)).toBe(`...${'x'.repeat(SHORT_PATH - 3)}`)
  })

  test("a folder whose parent's name is longer than the cut keeps the end of that name, never its own name alone", () => {
    const cut = shortPath('/Folks/someone/Apps/a-folder-with-a-very-long-name-that-runs-past-the-cut-point-of-sixty/wt')
    expect(cut).toBe('...a-very-long-name-that-runs-past-the-cut-point-of-sixty/wt')
    expect(cut.length).toBe(SHORT_PATH)
    // With a whole name before the folder's own in the room, the cut still falls at a slash.
    expect(shortPath(`/Folks/someone/${'a-folder-with-a-long-name/'.repeat(4)}wt`)).toBe('.../a-folder-with-a-long-name/a-folder-with-a-long-name/wt')
  })

  test('a long name followed by two short ones keeps its end too: names that fill less than half the room tell no folder apart', () => {
    const cut = shortPath('/Folks/someone/Apps/a-folder-with-a-very-long-name-that-runs-past-the-cut-point-of-sixty/a/wt')
    expect(cut).toBe('...very-long-name-that-runs-past-the-cut-point-of-sixty/a/wt')
    expect(cut.length).toBe(SHORT_PATH)
  })

  test('a cut path never starts with half of a character outside the basic plane, and a question with such a folder is still drawn', () => {
    const rocket = String.fromCodePoint(0x1f680)
    // The cut keeps 57 code units, and here it would fall between the two units of the last rocket.
    const path = `/Folks/someone/${rocket.repeat(4)}${'x'.repeat(56)}`
    expect(shortPath(path)).toBe(`...${'x'.repeat(56)}`)
    // One unit later the cut falls after that rocket, and one unit sooner before it, so it stays whole.
    expect(shortPath(`${path}x`)).toBe(`...${'x'.repeat(57)}`)
    expect(shortPath(`/Folks/someone/${rocket.repeat(4)}${'x'.repeat(55)}`)).toBe(`...${rocket}${'x'.repeat(55)}`)
    // Tall enough that the folder is cut: with half a character at the cut it would be asked in no form.
    const state: BranchState = { here: true, worktree: `/Folks/someone/and/a/longer/way/down${path}`, uncommitted: [OWN_FILE], unpushed: LONG_WHY, pr: LONG_WHY }
    const d = branchQuestion({ branch: REAL.branch, repo: REAL.repo, state, own: [OWN_FILE], recommend: 'Clean it up', reason: reasonOf(80) })
    expect('question' in d && d.question).toContain(`with a worktree at ...${'x'.repeat(56)}.`)
  })

  test('a reason that failed read is written out once: a fact under it that failed the same way points at it, and one that fits no other way is cut behind a mark', () => {
    const why = { unread: 'it is in another repository than this checkout' }
    expect(stateLines({ here: why, worktree: why, uncommitted: why, unpushed: why, pr: LONG_WHY })).toEqual([
      '- On this Mac: could not be read (it is in another repository than this checkout).',
      '- Not committed: could not be read either, for the same reason.',
      '- Not pushed: could not be read either, for the same reason. Deleting it on GitHub loses every commit that is only there.',
      `- Pull request: could not be read (${LONG_WHY.unread}).`,
    ])
    expect(stateLines({ here: true, worktree: LONG_WHY, uncommitted: LONG_WHY, unpushed: why, pr: LONG_WHY })[3]).toBe('- Pull request: could not be read either, for the reason "On this Mac" gives.')
    expect(stateLines({ here: true, worktree: null, uncommitted: [], unpushed: 0, pr: LONG_WHY }, true, true)[3]).toBe("- Pull request: could not be read (fatal: unable to access 'https://gi...).")
  })

  test("a failed read's reason is cut only once the question fits neither whole nor with the folder's path cut, the cut reason ends in the mark, and the answer covers the same file by its name in every form", () => {
    // Offline at real lengths: GitHub and the pull request each failed for a reason of its own.
    const offline: BranchState = { here: true, worktree: REAL.worktree, uncommitted: [], unpushed: UNREAD_NEW, pr: LONG_WHY }
    const cutWhy = (u: { unread: string }) => `could not be read (${u.unread.slice(0, SHORT_WHY - '...'.length).trimEnd()}...)`
    // The form the question takes with a session's reason of each length there is, each form listed once.
    const formsOf = (state: BranchState) => {
      const own = isUnread(state.uncommitted) ? [] : state.uncommitted
      const forms = Array.from({ length: MAX_REASON }, (_, i) => {
        const d = branchQuestion({ branch: REAL.branch, repo: REAL.repo, state, own, recommend: 'Clean it up', reason: reasonOf(i + 1) })
        if (!('question' in d)) return 'not drawn'
        const path = d.question.includes(`with a worktree at ${REAL.worktree}.`) ? 'whole' : d.question.includes(`with a worktree at ${shortPath(REAL.worktree)}.`) ? 'cut' : 'in neither form'
        const whys = [UNREAD_NEW, LONG_WHY].map(u => (d.question.includes(`could not be read (${u.unread})`) ? 'whole' : d.question.includes(cutWhy(u)) ? 'cut' : 'in neither form'))
        return `the path ${path}, the reasons ${whys.join(' and ')}, covering ${JSON.stringify(d.leaves)}`
      })
      return forms.filter((f, i) => f !== forms[i - 1])
    }
    // As the session's own reason grows the forms come in this order, each only once the one before it no longer fits.
    const nothing = `covering ${JSON.stringify({ files: [], unnamed: 0 })}`
    expect(formsOf(offline)).toEqual([`the path whole, the reasons whole and whole, ${nothing}`, `the path cut, the reasons whole and whole, ${nothing}`, `the path cut, the reasons cut and cut, ${nothing}`])
    // With a file in the worktree the question is drawn only with both cut, and the answer still covers the file by its name.
    expect(formsOf({ ...offline, uncommitted: [OWN_FILE] })).toEqual([`the path cut, the reasons cut and cut, covering ${JSON.stringify({ files: [OWN_FILE], unnamed: 0 })}`, 'not drawn'])
    // The cleanup question hands back the same files to record whichever form its folder is shown in.
    const c = cleanupQuestion({ branch: BEYOND.branch, root: BEYOND.main, files: [OWN_FILE], state: { on: LONG_WHY, exists: UNREAD_NEW }, recommend: 'Open it', reason: reasonOf(MAX_REASON) })
    expect('question' in c && c.question.split('\n')[2]).toBe(`- Not committed in ${shortPath(BEYOND.main)}: ${OWN_FILE}.`)
    expect('question' in c && c.opens).toEqual({ files: [OWN_FILE] })
    // The cut reason at its longest takes the room the constant names, mark and all.
    expect(cutWhy(LONG_WHY).length).toBe('could not be read ()'.length + SHORT_WHY)
  })

  test("the files stay named for as long as cutting the folder's path, and then the reasons, makes room for their names: they are counted only where the question fits in no form that names them", () => {
    // The forms a question in a worktree at real lengths takes as the session's reason grows, each listed once.
    const formsOf = (files: string[], rest: Pick<BranchState, 'unpushed' | 'onlyOnGitHub' | 'pr'>) => {
      const state: BranchState = { here: true, worktree: REAL.worktree, uncommitted: files, ...rest }
      const forms = Array.from({ length: MAX_REASON }, (_, i) => {
        const d = branchQuestion({ branch: REAL.branch, repo: REAL.repo, state, own: files, recommend: 'Clean it up', reason: reasonOf(i + 1) })
        if (!('question' in d)) return 'not drawn'
        const path = d.question.includes(`with a worktree at ${REAL.worktree}.`) ? 'whole' : 'cut'
        const why = d.question.includes('...)') ? 'cut' : 'whole'
        return `the path ${path}, the reasons ${why}, covering ${JSON.stringify(d.leaves)}`
      })
      return forms.filter((f, i) => f !== forms[i - 1])
    }
    const covering = (files: string[], unnamed = 0) => `covering ${JSON.stringify({ files, unnamed })}`
    // A branch that is not on GitHub whose pull request could not be read: the path is cut from the start, then the reason, and only then do the names go.
    const two = ownFiles(2)
    expect(formsOf(two, { unpushed: 'not on GitHub', pr: LONG_WHY })).toEqual([
      `the path cut, the reasons whole, ${covering(two)}`,
      `the path cut, the reasons cut, ${covering(two)}`,
      `the path cut, the reasons cut, ${covering([], 2)}`,
    ])
    // A branch that differs from GitHub's copy, with no read failed: the path is cut before the names go.
    const three = ownFiles(3)
    expect(formsOf(three, { unpushed: 1, onlyOnGitHub: 2, pr: null })).toEqual([
      `the path whole, the reasons whole, ${covering(three)}`,
      `the path cut, the reasons whole, ${covering(three)}`,
      `the path cut, the reasons whole, ${covering([], 3)}`,
    ])
  })
})

describe('a question that does not fit with the reason passed says how many characters of it do', () => {
  // Offline at real lengths with a file in the worktree: the tallest state there is at those lengths.
  const tall: BranchState = { here: true, worktree: REAL.worktree, uncommitted: [OWN_FILE], unpushed: { unread: 'error: cannot lock ref and some more words of a reason that runs to eighty chars' }, pr: LONG_WHY }
  const draw = (state: BranchState, reason: string, branch = REAL.branch) => branchQuestion({ branch, repo: REAL.repo, state, own: isUnread(state.uncommitted) ? [] : state.uncommitted, recommend: 'Clean it up', reason })
  const roomOf = (d: Drawn<unknown>) => ('fault' in d ? d.room : 'drawn')

  test('the number is the longest start of the reason passed that the question is drawn with, in that state', () => {
    const reason = reasonOf(MAX_REASON)
    const d = draw(tall, reason)
    const room = roomOf(d) as number
    expect('fault' in d && d.fault).toMatch(/^The question: it takes \d+ rows /)
    // The grid holds this state to a reason of 80 characters, so the number is no less, and it is less than the whole reason.
    expect(room).toBeGreaterThanOrEqual(80)
    expect(room).toBeLessThan(MAX_REASON)
    expect('question' in draw(tall, reason.slice(0, room))).toBe(true)
    // No longer start is drawn: each is tried, as a session would have to without the number.
    const longer = Array.from({ length: MAX_REASON - room }, (_, i) => reason.slice(0, room + i + 1).trimEnd()).filter(r => r.length > room)
    expect(longer.filter(r => 'question' in draw(tall, r))).toEqual([])
    // The number is the state's own: a state that is drawn names none, and a taller one has less room.
    expect(roomOf(draw({ ...tall, uncommitted: [] }, reason))).toBe('drawn')
    const taller = roomOf(branchQuestion({ branch: BEYOND.branch, repo: BEYOND.repo, state: { ...tall, worktree: BEYOND.worktree }, own: [OWN_FILE], recommend: 'Clean it up', reason })) as number
    expect(taller).toBeGreaterThanOrEqual(36)
    expect(taller).toBeLessThan(room)
  })

  test('the first number counts a space the cut falls after: it is the longest cut of the reason passed that is drawn', () => {
    // One letter words, so every start that stops being drawn ends in a letter and the longest drawn ends in a space.
    const reason = 'a '.repeat(MAX_REASON / 2).trimEnd()
    const room = roomOf(draw(tall, reason)) as number
    const drawnCuts = Array.from({ length: reason.length }, (_, i) => i + 1).filter(n => 'question' in draw(tall, reason.slice(0, n)))
    expect(room).toBe(drawnCuts[drawnCuts.length - 1] as number)
    expect(reason[room - 1]).toBe(' ')
  })

  test('the second number holds for other words: an ordinary sentence and one word of exactly that many characters are drawn, and one word a character longer is not', () => {
    const d = draw(tall, reasonOf(MAX_REASON))
    const any = 'fault' in d ? d.any : 0
    expect(any).toBeGreaterThan(0)
    expect(any).toBeLessThanOrEqual(roomOf(d) as number)
    const sentence = 'The pull request merged this work on Monday, and what is left here is a scratch experiment nobody asked for'.slice(0, any).trimEnd().padEnd(any, 'q')
    expect(sentence.length).toBe(any)
    expect('question' in draw(tall, sentence)).toBe(true)
    expect('question' in draw(tall, 'w'.repeat(any))).toBe(true)
    expect('question' in draw(tall, 'w'.repeat(any + 1))).toBe(false)
    // A character outside ASCII takes two columns, so half as many of those are sure to fit.
    expect('question' in draw(tall, 'é'.repeat(Math.floor(any / 2)))).toBe(true)
  })

  test('a question no reason fits says 0, so a session is not told to try a shorter one', () => {
    // The branch's name is never cut, and one this long passes what the dialog shows whole.
    const d = draw(tall, 'ok', `fix/${'x'.repeat(1500)}`)
    expect(roomOf(d)).toBe(0)
    expect(roomOf(draw({ here: true, worktree: null, uncommitted: [], unpushed: 0, pr: null }, 'ok', `fix/${'x'.repeat(1500)}`))).toBe(0)
  })

  test('the pull request question and the cleanup question give the number the same way', () => {
    const reason = reasonOf(MAX_REASON)
    // A closed pull request whose branch is not on GitHub, past real lengths: the tallest pull request question the grid holds.
    const side: BranchState = { here: true, worktree: BEYOND.worktree, uncommitted: [OWN_FILE], unpushed: 'not on GitHub', pr: null }
    const pr = (r: string) => prQuestion({ pr: `PR #${BEYOND.pr} in ${BEYOND.repo}`, number: BEYOND.pr, state: 'CLOSED', branch: BEYOND.branch, branchState: side, closedAs: `PR #${BEYOND.pr + 1} superseded it`, recommend: 'Reopen it', reason: r })
    const prRoom = roomOf(pr(reason)) as number
    expect(prRoom).toBeGreaterThanOrEqual(36)
    expect(prRoom).toBeLessThan(MAX_REASON)
    expect('question' in pr(reason.slice(0, prRoom))).toBe(true)
    // The cleanup question takes every reason at the grid's lengths, so its branch here has a name far past them.
    const c = (r: string) => cleanupQuestion({ branch: `fix/${'a-long-name/'.repeat(40)}x`, root: REAL.main, files: [OWN_FILE], state: { on: LONG_WHY, exists: false }, recommend: 'Open it', reason: r })
    const cRoom = roomOf(c(reason)) as number
    expect(cRoom).toBeGreaterThan(0)
    expect(cRoom).toBeLessThan(MAX_REASON)
    expect('question' in c(reason.slice(0, cRoom))).toBe(true)
  })
})

describe('what "Leave it as it is" covers is exactly what the question shows', () => {
  const short = (n: number) => Array.from({ length: n }, (_, i) => `f${i}.md`)
  const long = (n: number) => Array.from({ length: n }, (_, i) => `a/long/folder/of/this/project/holding/file-number-${i}.ts`)
  // The names the question shows as not committed, read back from its own line.
  const shown = (question: string): string[] => {
    const m = /^- Not committed: \d+ files? \((.*)\)\.$/m.exec(question)
    return m ? (m[1] as string).split(', ') : []
  }
  const leaveLine = (question: string) => question.split('\n').find(l => l.startsWith('Leave it as it is: ')) ?? ''

  for (const n of [1, 5, 6])
    test(`${n} files that fit are each named, in the state and in the answer, and the answer covers those names`, () => {
      const files = short(n)
      const d = drawnFor({ ...STATE, uncommitted: files }, files)
      expect(shown(d.question)).toEqual(files)
      expect(leaveLine(d.question)).toContain(` This answer also covers ${files.join(', ')}, and no other file: winding down does not wait for ${n === 1 ? 'it' : 'them'} to be committed.`)
      expect(d.question).not.toContain(' more')
      expect(d.leaves).toEqual({ files, unnamed: 0 })
    })

  test('40 files that do not fit are counted in the state and in the answer, and the answer covers that number and no name', () => {
    const files = long(40)
    const d = drawnFor({ ...STATE, uncommitted: files }, files)
    expect(d.question).toContain('- Not committed: 40 files, whose names this question does not show.')
    expect(leaveLine(d.question)).toBe(
      "Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch. Winding down does not wait on this session's files, not named here, while 40 or fewer are uncommitted.",
    )
    expect(d.question).not.toContain('file-number-')
    expect(d.leaves).toEqual({ files: [], unnamed: 40 })
  })

  test('the sentence that counts the files takes two rows of the dialog at most, whatever the number, and is shorter than the one that points at the files named above', () => {
    const said = (covers: { files: string[]; unnamed: number }) => leaveBranchSaid(STATE, covers, true).slice(leaveBranchSaid(STATE).length)
    expect(said({ files: [], unnamed: 1 })).toBe(" Winding down does not wait on this session's files, not named here, while 1 or fewer are uncommitted.")
    for (const n of [1, 5, 40, 999]) {
      const counted = said({ files: [], unnamed: n })
      expect(rowsAt(counted.trim())).toBeLessThanOrEqual(2)
      expect(counted.length).toBeLessThan(said({ files: Array.from({ length: n }, (_, i) => `f${i}`), unnamed: 0 }).length)
    }
  })

  for (const [kind, files] of [
    ['1 short name', short(1)],
    ['5 short names', short(5)],
    ['6 short names', short(6)],
    ['40 short names', short(40)],
    ['6 long names', long(6)],
    ['40 long names', long(40)],
  ] as [string, string[]][])
    test(`the answer covers every file, and no name the question did not show: ${kind}`, () => {
      const d = drawnFor({ ...STATE, uncommitted: files }, files)
      // The names recorded are the names shown, and what is not named is counted, never both.
      expect(d.leaves.files).toEqual(shown(d.question))
      expect(d.leaves.files.length + d.leaves.unnamed).toBe(files.length)
      expect(Math.min(d.leaves.files.length, d.leaves.unnamed)).toBe(0)
      // The answer names every file it covers, or names none and points at the ones named above it.
      const inAnswer = files.filter(f => leaveLine(d.question).includes(f))
      if (inAnswer.length) expect(inAnswer).toEqual(d.leaves.files)
      else if (d.leaves.files.length) expect(leaveLine(d.question)).toContain(files.length === 1 ? ' This answer also covers that file, and no other file: ' : ` This answer also covers those ${files.length} files, and no other file: `)
      else expect(leaveLine(d.question)).toContain(` Winding down does not wait on this session's files, not named here, while ${files.length} or fewer are uncommitted.`)
    })

  test('4 names that fit the question once and not twice are named in the state, and the answer covers them as "those 4 files"', () => {
    const files = long(4)
    const d = drawnFor({ ...STATE, uncommitted: files }, files)
    expect(shown(d.question)).toEqual(files)
    expect(leaveLine(d.question)).toBe(
      'Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch. This answer also covers those 4 files, and no other file: winding down does not wait for them to be committed.',
    )
    expect(d.leaves).toEqual({ files, unnamed: 0 })
  })

  test('one name that fits the question once and not twice is named in the state, and the answer covers it as "that file"', () => {
    const name = (len: number) => `${'n'.repeat(len)}.md`
    const at = (len: number) => drawnFor({ ...STATE, uncommitted: [name(len)] }, [name(len)])
    // The shortest name the answer no longer repeats.
    const len = Array.from({ length: 40 }, (_, i) => (i + 1) * 20).find(l => !leaveLine(at(l).question).includes(name(l))) as number
    const d = at(len)
    expect(shown(d.question)).toEqual([name(len)])
    expect(leaveLine(d.question)).toContain(' This answer also covers that file, and no other file: winding down does not wait for it to be committed.')
    expect(d.leaves).toEqual({ files: [name(len)], unnamed: 0 })
  })

  test('"those files" is said only where every file the state names is one the answer covers: with another\'s file among them, names that do not fit twice are counted', () => {
    // Three such names alone are named above and covered as "those 3 files"; a fourth file, not the session's, ends that.
    const files = long(3)
    expect(drawnFor({ ...STATE, uncommitted: files }, files).leaves).toEqual({ files, unnamed: 0 })
    const d = drawnFor({ ...STATE, uncommitted: [...files, 'theirs.md'] }, files)
    expect(d.question).toContain('- Not committed: 4 files, whose names this question does not show.')
    expect(leaveLine(d.question)).not.toContain('those')
    expect(d.leaves).toEqual({ files: [], unnamed: 3 })
  })

  test('a file counted because its name holds a character the dialog does not show is said to be not shown, never not to fit', () => {
    const odd = `docs/zero${String.fromCodePoint(0x200b)}width.md`
    const d = drawnFor({ ...STATE, uncommitted: [odd] }, [odd])
    expect(d.question).toContain('\n- Not committed: 1 file, whose name this question does not show.\n')
    expect(d.leaves).toEqual({ files: [], unnamed: 1 })
  })

  test('only the files this session wrote are covered, each by its name', () => {
    const d = drawnFor({ ...STATE, uncommitted: ['a.md', 'b.md', 'c.md'] }, ['a.md', 'c.md'])
    expect(shown(d.question)).toEqual(['a.md', 'b.md', 'c.md'])
    expect(leaveLine(d.question)).toContain(' This answer also covers a.md, c.md, and no other file: winding down does not wait for them to be committed.')
    expect(d.leaves).toEqual({ files: ['a.md', 'c.md'], unnamed: 0 })
  })

  test('a file the state read does not show is never covered, whatever the caller hands in', () => {
    const ghost = drawnFor({ ...STATE, uncommitted: ['a.md'] }, ['ghost.md'])
    expect(ghost.leaves).toEqual({ files: [], unnamed: 0 })
    expect(ghost.question).not.toContain('ghost.md')
    const unread = drawnFor({ ...STATE, uncommitted: { unread: 'no network' } }, ['notes.md'])
    expect(unread.leaves).toEqual({ files: [], unnamed: 0 })
    expect(unread.question).not.toContain('notes.md')
    expect(unread.question).not.toMatch(/This answer also (covers|leaves)/)
  })

  test('where the names fit once and are covered as "those 4 files", a fifth file the caller hands in that the state does not hold is not covered', () => {
    const files = long(4)
    const d = drawnFor({ ...STATE, uncommitted: files }, [...files, 'ghost.md'])
    expect(leaveLine(d.question)).toContain(' This answer also covers those 4 files, and no other file: ')
    expect(shown(d.question)).toEqual(files)
    expect(d.leaves).toEqual({ files, unnamed: 0 })
    expect(d.question).not.toContain('ghost.md')
  })

  test('the pull request question that counts its files still shows the commit, and hands back the commit it shows', () => {
    const head = 'aaa1111bbb2222ccc3333ddd4444eee5555fff66'
    const d = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', head, branch: 'fix-31', branchState: { ...STATE, uncommitted: long(40) }, recommend: 'Merge it', reason: 'its checks pass' })
    if ('fault' in d) throw new Error(d.fault)
    expect(d.question).toContain('- Not committed: 40 files, whose names this question does not show.')
    expect(d.question.split('\n')[2]).toBe('- Pull request: #31, open at commit aaa1111, from the branch fix-31.')
    expect(d.leaves).toEqual({ head })
  })

  test('the pull request question shows the commit a "Leave it open" answer is recorded against, and hands back that commit', () => {
    const head = 'aaa1111bbb2222ccc3333ddd4444eee5555fff66'
    const open = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', head, branch: 'fix-31', branchState: STATE, recommend: 'Merge it', reason: 'its checks pass' })
    expect('question' in open && open.question.split('\n')[2]).toBe('- Pull request: #31, open at commit aaa1111, from the branch fix-31.')
    expect('question' in open && open.leaves).toEqual({ head })
    // A closed one is recorded against no commit, so none is shown.
    const closed = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'CLOSED', branch: 'fix-31', branchState: STATE, closedAs: 'its closing comment names PR #40', recommend: 'Reopen it', reason: 'its work is not in #40' })
    expect('question' in closed && closed.question.split('\n')[2]).toBe('- Pull request: #31, closed without merging, from the branch fix-31.')
    expect('question' in closed && closed.leaves).toEqual({ head: '' })
  })

  test('the cleanup question hands back the files "Open it" covers, which are the files it names', () => {
    const files = short(6)
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files, state: { on: 'main', exists: false }, recommend: 'Open it', reason: 'finishing needs them committed' })
    expect('question' in c && c.question).toContain(`\n- Not committed in /repo: ${files.join(', ')}.\n`)
    expect('question' in c && c.opens).toEqual({ files })
  })

  test('the pull request question names every file that fits too, and counts them where they do not', () => {
    const pr = (uncommitted: string[]) => prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: { ...STATE, uncommitted }, recommend: 'Merge it', reason: 'its checks pass' })
    const fits = pr(short(6))
    expect('question' in fits && shown(fits.question)).toEqual(short(6))
    const not = pr(long(40))
    expect('question' in not && not.question).toContain('- Not committed: 40 files, whose names this question does not show.')
  })
})

describe("an answer in Dan's own words is no choice of either answer", () => {
  test('only an answer of the question, marked recommended or not, is a choice', () => {
    expect(chosen('Clean it up', BRANCH_ANSWERS)).toBe('Clean it up')
    expect(chosen('Clean it up (Recommended)', BRANCH_ANSWERS)).toBe('Clean it up')
    expect(chosen('can you commit it without merging to main?', BRANCH_ANSWERS)).toBeUndefined()
    expect(chosen('Leave it as it is, but delete it on GitHub', BRANCH_ANSWERS)).toBeUndefined()
    expect(chosen('yes', CLEANUP_ANSWERS)).toBeUndefined()
    expect(chosen('Open it (Recommended)', CLEANUP_ANSWERS)).toBe('Open it')
    expect(chosen('Merge it', PR_ANSWERS.CLOSED)).toBeUndefined()
  })

  test('the session is told it was not answered, with his words, and to ask again', () => {
    expect(notAnswered('can you commit it without merging to main?', 'winding down still waits on the branch fix-a')).toBe(
      'Dan has not answered: he wrote "can you commit it without merging to main?". That is not a choice of either answer, so nothing is recorded as his decision and neither answer may be acted on: winding down still waits on the branch fix-a. Answer what he wrote, then ask him again with this tool.',
    )
  })
})
