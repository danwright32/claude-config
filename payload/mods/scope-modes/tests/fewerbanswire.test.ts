import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { bash, call, closingChecks, night, start, withDeps, world } from './engine-harness.tsx'

const CLOSED = night({ mayDeploy: [], mergeOnly: [], closed: [{ repo: 'o/r', why: 'o/r is closed tonight' }] })

test('a merge written in inline code, or run by a wrapper the reader does not look past, is held to the night lists as one typed plainly is (review of #4583)', withDeps, async ($, on) => {
  const { clock } = world(on, CLOSED)
  await start($ as never, clock)
  const plain = await call($ as never, bash('gh pr merge 12 --squash', 'w0'))
  expect(plain).toMatch(/^Blocked overnight: this would merge a PR, and o\/r is closed tonight/)
  expect(await call($ as never, bash('noglob gh pr merge 12 --squash', 'w1'))).toBe(plain)
  expect(await call($ as never, bash('op run -- gh pr merge 12 --squash', 'w2'))).toBe(plain)
  expect(await call($ as never, bash(`python3 -c 'import subprocess; subprocess.run(["gh", "pr", "merge", "12", "--squash"])'`, 'w3'))).toBe(plain)
  expect(await call($ as never, bash('chronic gh pr view 12', 'w4'))).toBe('ran')
  expect(await call($ as never, bash('echo gh pr merge 12 --squash', 'w5'))).toBe('ran')
})

const monitor = (command: string, id: string) => ({ tool: 'Monitor', command, description: 'watch', timeout_ms: 60000, tool_use_id: id }) as never

test('a command handed to the Monitor tool is held overnight as the Bash tool running it is, by the bans and by the night lists (#5481)', withDeps, async ($, on) => {
  const { clock } = world(on, CLOSED)
  await start($ as never, clock)
  expect(await call($ as never, monitor('git push --force origin fix-1', 'm2'))).toMatch(/^Refused: sleep mode is on and Dan bans this while he sleeps, so this did not force push\./)
  expect(await call($ as never, monitor('gh pr merge 12 --squash', 'm3'))).toMatch(/^Blocked overnight: this would merge a PR, and o\/r is closed tonight/)
  expect(await call($ as never, monitor('while true; do gh pr merge 12 --squash && break; sleep 60; done', 'm4'))).toMatch(/^Blocked overnight: this would merge a PR, and o\/r is closed tonight/)
  expect(await call($ as never, monitor('gh pr checks 12 --watch', 'm5'))).toMatch(/^Monitor started/)
  expect(await call($ as never, monitor('tail -f /tmp/build.log', 'm6'))).toMatch(/^Monitor started/)
  expect(await call($ as never, { tool: 'Monitor', ws: { url: 'wss://example.com/feed' }, description: 'feed', timeout_ms: 60000, tool_use_id: 'm7' } as never)).toMatch(/^Monitor started/)
})

const TIP = 'a'.repeat(40)
const HOLDERS = `git -C /repo for-each-ref --contains=${TIP} --format=%(refname) refs/heads/ refs/remotes/`
const DELETE = 'git branch -D review/5-1-throwaway'

test("a reviewer's throwaway branch is deleted overnight where git says its last commit is on another branch (#4465)", withDeps, async ($, on) => {
  const { clock } = world(on, { ...CLOSED, branchTip: TIP, night: { [HOLDERS]: 'refs/heads/feature\nrefs/heads/review/5-1-throwaway\n' } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DELETE, 'b0'))).toBe('ran')
  expect(await call($ as never, bash('git branch -D feature review/5-1-throwaway', 'b1'))).toMatch(/so this did not delete the branch feature, /)
  expect(await call($ as never, bash('git branch -D wip', 'b2'))).toMatch(/so this did not delete the branch wip, /)
  expect(await call($ as never, bash(`git fetch --prune && ${DELETE}`, 'b3'))).toMatch(/so this did not delete the branch review\/5-1-throwaway, /)
  expect(await call($ as never, bash(`git status --short && ${DELETE}`, 'b4'))).toBe('ran')
})

test("a reviewer's throwaway branch is deleted overnight as rtk-rewrite.sh hands the command over, with rtk in front of git (#4465)", withDeps, async ($, on) => {
  const { clock } = world(on, { ...CLOSED, branchTip: TIP, night: { [HOLDERS]: 'refs/heads/feature\nrefs/heads/review/5-1-throwaway\n' } })
  await start($ as never, clock)
  expect(await call($ as never, bash(`rtk ${DELETE}`, 'r0'))).toBe('ran')
  expect(await call($ as never, bash(`rtk git status --short && rtk ${DELETE}`, 'r1'))).toBe('ran')
  expect(await call($ as never, bash(`rtk git fetch --prune && rtk ${DELETE}`, 'r2'))).toMatch(/so this did not delete the branch review\/5-1-throwaway, /)
})

test("a reviewer's throwaway branch is kept overnight where git says its last commit is on no other branch (#4465)", withDeps, async ($, on) => {
  const { clock } = world(on, { ...CLOSED, branchTip: TIP, night: { [HOLDERS]: 'refs/heads/review/5-1-throwaway\n' } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DELETE, 'k0'))).toMatch(/so this did not delete the branch review\/5-1-throwaway, whose last commit is on no other branch that stays\./)
})

test("a reviewer's throwaway branch is kept overnight while a worktree has it checked out (#4465)", withDeps, async ($, on) => {
  const worktrees = 'worktree /repo\nbranch refs/heads/main\n\nworktree /wt\nbranch refs/heads/review/5-1-throwaway\n'
  const { clock } = world(on, { ...CLOSED, branchTip: TIP, worktrees, night: { [HOLDERS]: 'refs/heads/feature\nrefs/heads/review/5-1-throwaway\n' } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DELETE, 'k1'))).toMatch(/so this did not delete the branch review\/5-1-throwaway, which a worktree still has checked out\./)
})

test("a reviewer's throwaway branch is kept overnight where git cannot say what else holds its last commit (#4465)", withDeps, async ($, on) => {
  const { clock } = world(on, { ...CLOSED, branchTip: TIP })
  await start($ as never, clock)
  expect(await call($ as never, bash(DELETE, 'k2'))).toMatch(/so this did not delete the branch review\/5-1-throwaway, (whose work is not merged|and whether its work is merged could not be told)\./)
})

closingChecks({ holds: [] })
