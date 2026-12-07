import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { heldSettled, githubSettles, type MorningIo } from '../hooks/morningwire.ts'

const ROOT = '/Users/dan/Apps/config'
const GREEN = JSON.stringify({ state: 'OPEN', statusCheckRollup: [{ conclusion: 'SUCCESS' }, { conclusion: 'SKIPPED' }] })

// What GitHub and the disk say in one case: the state of each number, the folders that exist, and
// what `gh pr view` answers for a pull request.
type Case = { states?: Record<number, 'open' | 'closed'>; folders?: string[]; pr?: Record<number, string>; root?: string | null; slug?: string | null; asked?: string[] }
const settledBy = (c: Case, label: string, call: string) => {
  const io: MorningIo = {
    sleepDir: async () => '/sleep',
    writeWhole: async () => null,
    gh: async args => {
      c.asked?.push(args.join(' '))
      const n = Number(args[2])
      return args[0] === 'pr' && c.pr?.[n] !== undefined ? { stdout: c.pr[n] as string } : { failures: ['gh exited 1'] }
    },
    itemState: async item => {
      c.asked?.push(`${item.repo}#${item.number}`)
      const s = c.states?.[item.number]
      return s === undefined ? { state: 'unchecked', why: 'GitHub did not answer' } : { state: s }
    },
    repo: async () => ({ root: c.root === undefined ? ROOT : c.root, slug: c.slug === undefined ? 'o/r' : c.slug }),
    questionAnswered: async () => [],
  }
  const $ = { fs: { exists: async (p: string) => (c.folders ?? [ROOT]).some(f => f === p) } }
  return heldSettled($ as never, io, { label, call })
}

test('a held call whose worktree is gone is settled by that, said with the folder name, and one whose worktree stands is not', async () => {
  const call = `git -C ${ROOT}/.claude/worktrees/fix-4605 push origin fix/4605`
  expect(await settledBy({ folders: [ROOT] }, 'push a branch that could not be read', call)).toBe('the worktree it ran in, fix-4605, is gone')
  expect(await settledBy({ folders: [ROOT, `${ROOT}/.claude/worktrees/fix-4605`], states: { 4605: 'open' } }, 'push a branch that could not be read', call)).toBeNull()
})

test('a held call is settled when everything it names on GitHub is closed or merged, and asked when any one is open or could not be read', async () => {
  expect(await settledBy({ states: { 44: 'closed' } }, 'merge a PR', 'gh pr merge 44 --squash')).toBe('#44 is closed or merged')
  expect(await settledBy({ states: { 44: 'closed', 45: 'closed' } }, 'close a pull request', 'gh pr close 44 && gh pr close 45')).toBe('#44 is closed or merged, and #45 is closed or merged')
  expect(await settledBy({ states: { 44: 'closed', 45: 'open' } }, 'close a pull request', 'gh pr close 44 && gh pr close 45')).toBeNull()
  expect(await settledBy({ states: {} }, 'merge a PR', 'gh pr merge 44 --squash')).toBeNull()
  expect(await settledBy({ states: { 44: 'closed' }, slug: null }, 'merge a PR', 'gh pr merge 44 --squash')).toBeNull()
})

test('a merge whose pull request is open and green is still asked: only a call whose effect could not be told, and that reads as no merge, is settled by a green pull request', async () => {
  const c = { states: { 31: 'open' as const }, pr: { 31: GREEN } }
  expect(await settledBy(c, 'merge a PR', 'gh pr merge 31 --squash')).toBeNull()
  expect(await settledBy(c, 'run a gh command whose flags cannot be read', 'gh pr ready 31 "$FLAGS"')).toBe('pull request #31 is open with every check green')
  // The reader could not tell what it does, and its own words say merge: the merge has not happened, so Dan is asked.
  expect(await settledBy(c, 'run a gh command whose flags cannot be read', 'gh pr merge 31 "$FLAGS"')).toBeNull()
  expect(await settledBy(c, 'call the GitHub API with a query that could not be read', 'gh api graphql -f query="$Q" # mergePullRequest for #31')).toBeNull()
})

test('a pull request with a check that failed, one still running, one with no check at all, and one GitHub would not show are each still asked', async () => {
  const uncertain = 'run a gh command whose flags cannot be read'
  const call = 'gh pr ready 31 "$FLAGS"'
  const withChecks = (checks: unknown[], state = 'OPEN') => ({ states: { 31: 'open' as const }, pr: { 31: JSON.stringify({ state, statusCheckRollup: checks }) } })
  expect(await settledBy(withChecks([{ conclusion: 'SUCCESS' }, { conclusion: 'FAILURE' }]), uncertain, call)).toBeNull()
  expect(await settledBy(withChecks([{ conclusion: '', state: 'PENDING' }]), uncertain, call)).toBeNull()
  expect(await settledBy(withChecks([]), uncertain, call)).toBeNull()
  expect(await settledBy({ states: { 31: 'open' } }, uncertain, call)).toBeNull()
  expect(await settledBy({ states: { 31: 'open' }, pr: { 31: 'not json' } }, uncertain, call)).toBeNull()
})

test('a call that names another repository, or changes to a folder outside this checkout and its worktrees, is never settled from this repository\'s numbers', async () => {
  const closed = { states: { 44: 'closed' as const } }
  expect(await settledBy(closed, 'merge a PR', 'gh pr merge 44 --repo other/thing --squash')).toBeNull()
  expect(await settledBy(closed, 'merge a PR', 'gh pr merge 44 -R other/thing')).toBeNull()
  expect(await settledBy(closed, 'merge through the GitHub API (repos/other/thing/pulls/44/merge)', 'gh api -X PUT repos/other/thing/pulls/44/merge')).toBeNull()
  expect(await settledBy(closed, 'merge a PR', 'cd /Users/dan/Apps/other && gh pr merge 44')).toBeNull()
  expect(await settledBy(closed, 'merge a PR', 'cd ../other && gh pr merge 44')).toBeNull()
  expect(await settledBy(closed, 'merge a PR', 'cd "$WHERE" && gh pr merge 44')).toBeNull()
  expect(await settledBy({ ...closed, root: null }, 'merge a PR', `cd ${ROOT} && gh pr merge 44`)).toBeNull()
  // The controls: this repository named in any case, and a folder inside the checkout or a worktree of it.
  expect(await settledBy(closed, 'merge a PR', 'gh pr merge 44 --repo O/R --squash')).toBe('#44 is closed or merged')
  expect(await settledBy({ ...closed, folders: [ROOT, `${ROOT}/.claude/worktrees/fix-9`] }, 'merge a PR', `cd ${ROOT}/.claude/worktrees/fix-9 && gh pr merge 44`)).toBe('#44 is closed or merged')
  // A session standing in a worktree reads a sibling worktree as the same repository.
  expect(await settledBy({ ...closed, root: `${ROOT}/.claude/worktrees/fix-1`, folders: [`${ROOT}/.claude/worktrees/fix-9`] }, 'merge a PR', `git -C ${ROOT}/.claude/worktrees/fix-9 status && gh pr merge 44`)).toBe('#44 is closed or merged')
})

test('a held call that names nothing GitHub holds and no worktree is asked, with GitHub never read', async () => {
  const asked: string[] = []
  expect(await settledBy({ asked }, 'delete a branch', 'git push origin --delete replaced-fix')).toBeNull()
  expect(asked).toEqual([])
})

test('a row saying GitHub could not be read is settled only by the same read answering now: who is signed in, or the one repository the row names', async () => {
  const asked: string[] = []
  const io = (answers: (args: string[]) => boolean) =>
    ({
      gh: async (args: string[]) => {
        asked.push(args.join(' '))
        return answers(args) ? { stdout: 'ok\n' } : { failures: ['gh exited 1'] }
      },
    }) as unknown as MorningIo
  const login = 'Not checked overnight: GitHub was not checked at all: the gh login could not be read (error connecting to api.github.com)'
  const repo = 'Merged pull requests could not be read from GitHub for o/s: HTTP 502.'
  expect(await githubSettles(io(() => true), login)).toBe('GitHub answers now')
  expect(await githubSettles(io(() => false), login)).toBeNull()
  expect(asked).toEqual(['api user --jq .login', 'api user --jq .login'])
  // A repository's own read may have failed for a reason of its own, so it is that repository that must answer.
  expect(await githubSettles(io(a => a[1] === 'repos/o/s'), repo)).toBe('GitHub answers for o/s now')
  expect(await githubSettles(io(a => a[1] === 'user'), repo)).toBeNull()
  expect(asked.slice(2)).toEqual(['api repos/o/s --jq .full_name', 'api repos/o/s --jq .full_name'])
  // Any other row is settled by nothing here, with GitHub never asked, and a gh that throws settles nothing.
  asked.length = 0
  expect(await githubSettles(io(() => true), 'Done overnight, check it: Milestone touched overnight: o/r "Ungrouped"')).toBeNull()
  expect(asked).toEqual([])
  expect(await githubSettles({ gh: async () => Promise.reject(new Error('spawn failed')) } as unknown as MorningIo, login)).toBeNull()
})
