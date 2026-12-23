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

closingChecks({ holds: [] })
