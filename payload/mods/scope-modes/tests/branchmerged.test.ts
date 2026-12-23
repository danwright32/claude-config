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
  repository?: unknown
  urls?: Record<string, string>
  asked?: string[]
  compare?: unknown
}
const reader = (w: World) =>
  branchMergedBy({
    run: async argv => {
      if (argv.includes('rev-parse')) return w.tip === null ? ran(1) : ran(0, `${w.tip ?? TIP}\n`)
      if (argv.includes('get-url')) {
        const url = w.urls?.[argv[argv.length - 1] as string]
        return url === undefined ? ran(2) : ran(0, `${url}\n`)
      }
      return ran(w.inside?.[argv[argv.length - 1] as string] ?? 1)
    },
    api: async endpoint => {
      w.asked?.push(endpoint)
      const answer = endpoint.includes('/compare/') ? (w.compare ?? { status: 'diverged' }) : endpoint.includes('/git/ref/heads/') ? w.remote : endpoint.includes('/pulls?') ? w.pulls : w.repository === undefined ? { full_name: 'o/r', default_branch: 'main' } : w.repository
      if (typeof answer === 'string') return { why: answer }
      return { json: answer }
    },
    repoOf: async () => (w.repo === undefined ? 'o/r' : w.repo),
    defaultBranchOf: async () => (w.main === undefined ? 'main' : w.main),
    github: async address => /github\.com[:/]([\w.-]+\/[\w.-]+?)(?:\.git)?$/.exec(address)?.[1] ?? null,
  })
const local = { dir: '/w', remote: false }
const remote = { dir: '/w', remote: true }
const pull = (sha: string, merged: boolean, ref = 'x') => ({ head: { sha, ref }, merged_at: merged ? '2026-12-01T00:00:00Z' : null })
const NOT_FOUND = 'gh: Not Found (HTTP 404)'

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
    expect(await reader({ remote: NOT_FOUND })(remote, 'x')).toBe(true)
    expect(await reader({ remote: { object: { sha: TIP } }, pulls: [pull(TIP, true)] })({ dir: null, repo: 'o/r', remote: true }, 'x')).toBe(true)
  })

  test('a branch that is not found counts as gone only where the repository itself reads (review of #4583)', async () => {
    expect(await reader({ remote: NOT_FOUND, repository: NOT_FOUND })(remote, 'x')).toBe(null)
    expect(await reader({ remote: NOT_FOUND, repository: 'HTTP 403' })(remote, 'x')).toBe(null)
    expect(await reader({ remote: NOT_FOUND, repository: NOT_FOUND })({ dir: null, repo: 'o/hidden', remote: true }, 'x')).toBe(null)
    const asked: string[] = []
    expect(await reader({ remote: NOT_FOUND, asked })(remote, 'x')).toBe(true)
    expect(asked).toEqual(['repos/o/r/git/ref/heads/x', 'repos/o/r'])
  })

  test('a delete pushed to an address or a named remote is judged in the repository that remote is (review of #4583)', async () => {
    const asked: string[] = []
    const there = { remote: { object: { sha: TIP } }, pulls: [pull(HEAD, true)], inside: { 'refs/remotes/origin/main': 0 }, urls: { origin: 'git@github.com:o/r.git', upstream: 'https://github.com/o/other.git' }, asked }
    expect(await reader(there)({ ...remote, to: 'https://github.com/o/other.git' }, 'wip')).toBe(false)
    expect(asked[0]).toBe('repos/o/other/git/ref/heads/wip')
    asked.length = 0
    expect(await reader(there)({ ...remote, to: 'upstream' }, 'wip')).toBe(false)
    expect(asked[0]).toBe('repos/o/other/git/ref/heads/wip')
    asked.length = 0
    expect(await reader(there)({ ...remote, to: 'origin' }, 'wip')).toBe(true)
    expect(asked[0]).toBe('repos/o/r/git/ref/heads/wip')
    expect(await reader(there)({ ...remote, to: 'nowhere' }, 'wip')).toBe(null)
    expect(await reader(there)({ ...remote, to: '/srv/git/bare.git' }, 'wip')).toBe(null)
    expect(await reader({ ...there, repo: null })({ ...remote, to: 'origin' }, 'wip')).toBe(true)
  })

  test('a branch already in the default branch holds nothing unmerged where the repository is named, with a checkout to ask or without', async () => {
    const tip = { remote: { object: { sha: TIP } }, pulls: [] }
    expect(await reader({ ...tip, inside: { 'refs/remotes/origin/main': 0 } })({ dir: '/w', repo: 'o/r', remote: true }, 'x')).toBe(true)
    const asked: string[] = []
    const elsewhere = { dir: '/w', repo: 'o/other', remote: true }
    expect(await reader({ ...tip, compare: { status: 'behind' }, asked })(elsewhere, 'x')).toBe(true)
    expect(asked).toContain(`repos/o/other/compare/main...${TIP}`)
    expect(await reader({ ...tip, compare: { status: 'identical' } })(elsewhere, 'x')).toBe(true)
    expect(await reader({ ...tip, compare: { status: 'ahead' } })(elsewhere, 'x')).toBe(false)
    expect(await reader({ ...tip, compare: 'HTTP 500' })(elsewhere, 'x')).toBe(null)
    expect(await reader({ ...tip, pulls: [pull(TIP, true)], compare: 'HTTP 500' })(elsewhere, 'x')).toBe(true)
  })

  test('a checkout whose copy of the default branch is behind, or cannot be read, does not decide: GitHub is asked', async () => {
    const tip = { remote: { object: { sha: TIP } } }
    for (const compare of [{ status: 'behind' }, { status: 'identical' }])
      for (const pulls of [[], [pull(HEAD, true)]])
        for (const at of [local, remote]) expect(await reader({ ...tip, pulls, compare })(at, 'x')).toBe(true)
    expect(await reader({ ...tip, pulls: [], main: null, compare: { status: 'behind' } })(remote, 'x')).toBe(true)
    expect(await reader({ ...tip, pulls: [], compare: 'HTTP 500' })(remote, 'x')).toBe(null)
    expect(await reader({ pulls: [], compare: 'HTTP 404' })(local, 'x')).toBe(false)
    expect(await reader({ pulls: [], compare: 'HTTP 500' })(local, 'x')).toBe(null)
    expect(await reader({ pulls: [], repository: 'HTTP 500' })(local, 'x')).toBe(null)
  })

  test('a merged pull request counts only when its head is the branch asked about (review of #4583)', async () => {
    expect(await reader({ pulls: [pull(TIP, true, 'another')] })(local, 'x')).toBe(false)
    expect(await reader({ pulls: [pull(TIP, true, 'another'), pull(TIP, true)] })(local, 'x')).toBe(true)
    expect(await reader({ pulls: [{ head: { sha: TIP }, merged_at: '2026-12-01T00:00:00Z' }] })(local, 'x')).toBe(null)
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
