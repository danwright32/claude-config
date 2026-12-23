import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { branchMergedBy } from '../hooks/branchmerged.ts'
import type { Ran } from '../hooks/adminmerge.ts'

const TIP = 'a'.repeat(40)
const HEAD = 'b'.repeat(40)
const ran = (exitCode: number, stdout = ''): Ran => ({ exitCode, stdout, stderr: '', isStdoutTruncated: false })

type World = {
  tip?: string | null
  remote?: unknown
  pulls?: unknown
  inside?: Record<string, number>
  repo?: string | null
  main?: string | null
}
const reader = (w: World) =>
  branchMergedBy({
    run: async argv => {
      if (argv.includes('rev-parse')) return w.tip === null ? ran(1) : ran(0, `${w.tip ?? TIP}\n`)
      return ran(w.inside?.[argv[argv.length - 1] as string] ?? 1)
    },
    api: async endpoint => {
      const answer = endpoint.includes('/git/ref/heads/') ? w.remote : w.pulls
      if (typeof answer === 'string') return { why: answer }
      return { json: answer }
    },
    repoOf: async () => (w.repo === undefined ? 'o/r' : w.repo),
    defaultBranchOf: async () => (w.main === undefined ? 'main' : w.main),
  })
const local = { dir: '/w', remote: false }
const remote = { dir: '/w', remote: true }
const pull = (sha: string, merged: boolean) => ({ head: { sha }, merged_at: merged ? '2026-12-01T00:00:00Z' : null })

describe('whether the work on a branch is merged', () => {
  test('a merged pull request whose head is the tip of the branch says yes, a closed one says no', async () => {
    expect(await reader({ pulls: [pull(TIP, true)] })(local, 'x')).toBe(true)
    expect(await reader({ pulls: [pull(TIP, false)] })(local, 'x')).toBe(false)
    expect(await reader({ pulls: [] })(local, 'x')).toBe(false)
  })

  test('commits added after the merge are unmerged work', async () => {
    expect(await reader({ pulls: [pull(HEAD, true)] })(local, 'x')).toBe(false)
  })

  test('a local branch behind the merged head, or already in the default branch, holds nothing unmerged', async () => {
    expect(await reader({ pulls: [pull(HEAD, true)], inside: { [HEAD]: 0 } })(local, 'x')).toBe(true)
    expect(await reader({ pulls: 'HTTP 500', inside: { 'refs/remotes/origin/main': 0 } })(local, 'x')).toBe(true)
    expect(await reader({ main: 'trunk', pulls: 'HTTP 500', inside: { 'refs/remotes/origin/trunk': 0 } })(local, 'x')).toBe(true)
    expect(await reader({ main: null, pulls: 'HTTP 500', inside: { 'refs/remotes/origin/main': 0 } })(local, 'x')).toBe(null)
  })

  test('a branch on GitHub is judged by its tip there, and one already gone loses nothing', async () => {
    expect(await reader({ remote: { object: { sha: TIP } }, pulls: [pull(TIP, true)] })(remote, 'x')).toBe(true)
    expect(await reader({ remote: { object: { sha: HEAD } }, pulls: [pull(TIP, true)] })(remote, 'x')).toBe(false)
    expect(await reader({ remote: 'gh: Not Found (HTTP 404)' })(remote, 'x')).toBe(true)
    expect(await reader({ remote: { object: { sha: TIP } }, pulls: [pull(TIP, true)] })({ dir: null, repo: 'o/r', remote: true }, 'x')).toBe(true)
  })

  test('what cannot be read is told apart from work that is not merged', async () => {
    expect(await reader({ pulls: 'HTTP 500' })(local, 'x')).toBe(null)
    expect(await reader({ pulls: { message: 'no' } })(local, 'x')).toBe(null)
    expect(await reader({ tip: null })(local, 'x')).toBe(null)
    expect(await reader({ remote: 'HTTP 500' })(remote, 'x')).toBe(null)
    expect(await reader({ repo: null })(local, 'x')).toBe(null)
    expect(await reader({})({ dir: null, remote: false }, 'x')).toBe(null)
    expect(await reader({})({ dir: '/w', repo: null, remote: true }, 'x')).toBe(null)
    expect(await reader({ pulls: [pull(HEAD, true)], inside: { [HEAD]: 128 } })(local, 'x')).toBe(null)
  })
})
