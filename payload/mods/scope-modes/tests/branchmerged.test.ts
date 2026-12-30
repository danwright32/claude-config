import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { branchMergedBy, spareBranchBy } from '../hooks/branchmerged.ts'
import type { Ran } from '../hooks/adminmerge.ts'

const TIP = 'a'.repeat(40)
const HEAD = 'b'.repeat(40)
const ran = (exitCode: number, stdout = ''): Ran => ({ exitCode, stdout, stderr: '', isStdoutTruncated: false })

type World = {
  tip?: string | null
  tipExit?: number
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
      if (argv.includes('rev-parse')) return w.tip === null ? ran(w.tipExit ?? 1) : ran(0, `${w.tip ?? TIP}\n`)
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

  test('a branch a forced rename would replace loses nothing where git says no such branch exists, and only then (#5852)', async () => {
    const replaced = { dir: '/w', remote: false, replaces: true as const }
    expect(await reader({ tip: null })(replaced, 'fresh')).toBe(true)
    expect(await reader({ tip: null })(local, 'fresh')).toBe(null)
    expect(await reader({ tip: null, tipExit: 128 })(replaced, 'fresh')).toBe(null)
    expect(await reader({ tip: null, tipExit: 0 })(replaced, 'fresh')).toBe(null)
    expect(await reader({ pulls: [] })(replaced, 'x')).toBe(false)
    expect(await reader({ pulls: [pull(TIP, true)] })(replaced, 'x')).toBe(true)
    expect(await reader({ tip: null })({ dir: '/w', remote: true, replaces: true as const }, 'fresh')).not.toBe(true)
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

const BASE = '26e855228b11da74c40b1fb5184c31240bc3ec7e'
const WORK = '3896b83f2d3a2a07c39e5be7b1bd06d895c506a7'
const TWINS = 'be8728155c070e773ef8d6a0c97ef395febf72ab'
const PUSHED = '289d71ce504704f6b79600a7e398d845f560ca3f'
const OWN = 'c10f6adeea794c36a323f4f772ae3286d459510e'
const refs = (...names: string[]) => names.map(n => `${n}\n`).join('')

type Disk = {
  tips: Record<string, string>
  holders: Record<string, string>
  worktrees: string
  says?: Partial<Record<'rev-parse' | 'worktree' | 'for-each-ref', Ran>>
  asked?: string[][]
}
const PROBE: Disk = {
  tips: {
    'review/5-1-throwaway': WORK,
    'review/5-2-throwaway': WORK,
    'review/6-throwaway': BASE,
    'review/7-a-throwaway': TWINS,
    'review/7-b-throwaway': TWINS,
    'review/8-throwaway': PUSHED,
    'review/9-throwaway': WORK,
    'review/10-throwaway': OWN,
  },
  holders: {
    [WORK]: refs('refs/heads/feature', 'refs/heads/review/5-1-throwaway', 'refs/heads/review/5-2-throwaway', 'refs/heads/review/9-throwaway'),
    [BASE]: refs(
      'refs/heads/feature',
      'refs/heads/main',
      'refs/heads/review/10-throwaway',
      'refs/heads/review/5-1-throwaway',
      'refs/heads/review/5-2-throwaway',
      'refs/heads/review/6-throwaway',
      'refs/heads/review/7-a-throwaway',
      'refs/heads/review/7-b-throwaway',
      'refs/heads/review/8-throwaway',
      'refs/heads/review/9-throwaway',
      'refs/remotes/origin/pushed',
    ),
    [TWINS]: refs('refs/heads/review/7-a-throwaway', 'refs/heads/review/7-b-throwaway'),
    [PUSHED]: refs('refs/heads/review/8-throwaway', 'refs/remotes/origin/pushed'),
    [OWN]: refs('refs/heads/review/10-throwaway'),
  },
  worktrees: `worktree /probe/repo\nHEAD ${BASE}\nbranch refs/heads/main\n\nworktree /probe/wt\nHEAD ${WORK}\nbranch refs/heads/review/9-throwaway\n\n`,
}
const spare = (d: Disk) =>
  spareBranchBy({
    run: async argv => {
      d.asked?.push(argv)
      if (argv.includes('rev-parse')) {
        const tip = d.tips[(argv[argv.length - 1] as string).replace(/^refs\/heads\//, '')]
        return d.says?.['rev-parse'] ?? (tip === undefined ? ran(1) : ran(0, `${tip}\n`))
      }
      if (argv.includes('worktree')) return d.says?.worktree ?? ran(0, d.worktrees)
      const held = d.holders[(argv.find(a => a.startsWith('--contains=')) as string).slice('--contains='.length)]
      return d.says?.['for-each-ref'] ?? (held === undefined ? ran(129) : ran(0, held))
    },
  })
const cut = (stdout: string): Ran => ({ ...ran(0, stdout), isStdoutTruncated: true })

describe('whether a local branch can go with no commit lost (#4465), on what git 2.51.1 printed for a repository built for it', () => {
  test('a branch whose last commit is on another local branch, or on a remote one, is spare', async () => {
    expect(await spare(PROBE)('/probe/repo', 'review/5-1-throwaway', ['review/5-1-throwaway'])).toBe('spare')
    expect(await spare(PROBE)('/probe/repo', 'review/6-throwaway', ['review/6-throwaway'])).toBe('spare')
    expect(await spare(PROBE)('/probe/repo', 'review/8-throwaway', ['review/8-throwaway'])).toBe('spare')
    expect(await spare(PROBE)('/probe/repo', 'review/8-throwaway', [])).toBe('spare')
  })

  test('a branch holding a commit found on no other branch is the only copy, named among those going or not', async () => {
    expect(await spare(PROBE)('/probe/repo', 'review/10-throwaway', ['review/10-throwaway'])).toBe('only copy')
    expect(await spare(PROBE)('/probe/repo', 'review/10-throwaway', [])).toBe('only copy')
    const noise = { 'for-each-ref': ran(0, 'warning: refname is ambiguous\nrefs/tags/kept\nrefs/heads/review/10-throwaway\n') }
    expect(await spare({ ...PROBE, says: noise })('/probe/repo', 'review/10-throwaway', [])).toBe('only copy')
  })

  test('two branches holding the same commit and deleted together are each the only copy, and either alone is spare', async () => {
    const both = ['review/7-a-throwaway', 'review/7-b-throwaway']
    expect(await spare(PROBE)('/probe/repo', 'review/7-a-throwaway', both)).toBe('only copy')
    expect(await spare(PROBE)('/probe/repo', 'review/7-b-throwaway', both)).toBe('only copy')
    expect(await spare(PROBE)('/probe/repo', 'review/7-a-throwaway', ['review/7-a-throwaway'])).toBe('spare')
    expect(await spare(PROBE)('/probe/repo', 'review/7-b-throwaway', ['review/7-b-throwaway'])).toBe('spare')
  })

  test('a branch that holds the commit and goes in the same call is no other branch, whatever case it is written in', async () => {
    const all = ['feature', 'review/5-1-throwaway', 'review/5-2-throwaway', 'review/9-throwaway']
    expect(await spare(PROBE)('/probe/repo', 'review/5-1-throwaway', all)).toBe('only copy')
    expect(await spare(PROBE)('/probe/repo', 'review/5-1-throwaway', ['Feature', 'review/5-1-throwaway', 'REVIEW/5-2-throwaway', 'review/9-throwaway'])).toBe('only copy')
    expect(await spare(PROBE)('/probe/repo', 'review/5-1-throwaway', all.slice(1))).toBe('spare')
    expect(await spare(PROBE)('/probe/repo', 'review/8-throwaway', ['review/8-throwaway', 'pushed', 'origin/pushed'])).toBe('spare')
  })

  test('a branch a worktree has checked out is not spare, whatever else holds its commit', async () => {
    expect(await spare(PROBE)('/probe/repo', 'review/9-throwaway', ['review/9-throwaway'])).toBe('checked out')
    const longer = { ...PROBE, worktrees: PROBE.worktrees.replace('review/9-throwaway', 'review/9-throwaway-2') }
    expect(await spare(longer)('/probe/repo', 'review/9-throwaway', ['review/9-throwaway'])).toBe('spare')
    const shorter = { ...PROBE, worktrees: PROBE.worktrees.replace('refs/heads/review/9-throwaway', 'refs/heads/9-throwaway') }
    expect(await spare(shorter)('/probe/repo', 'review/9-throwaway', ['review/9-throwaway'])).toBe('spare')
  })

  test('when git cannot answer, nothing is said', async () => {
    expect(await spare(PROBE)('/probe/repo', 'review/none-throwaway', [])).toBe(null)
    for (const says of [
      { 'rev-parse': ran(0, 'abc\n') },
      { 'rev-parse': ran(128) },
      { 'rev-parse': ran(-1) },
      { worktree: ran(128) },
      { worktree: ran(-1) },
      { worktree: cut(`worktree /probe/repo\nHEAD ${BASE}\nbranch refs/heads/main\n\nworktree /probe/wt\nHEAD ${WORK}\nbranch refs/heads/review/5-1`) },
      { 'for-each-ref': ran(128) },
      { 'for-each-ref': ran(129) },
      { 'for-each-ref': ran(-1) },
      { 'for-each-ref': ran(1, refs('refs/heads/feature')) },
      { 'for-each-ref': cut('refs/heads/feature\nrefs/heads/review/5-1-thr') },
    ])
      expect({ says, r: await spare({ ...PROBE, says })('/probe/repo', 'review/5-1-throwaway', ['review/5-1-throwaway']) }).toEqual({ says, r: null })
  })

  test('it asks git three questions in the folder it is given, and each only reads', async () => {
    const asked: string[][] = []
    await spare({ ...PROBE, asked })('/probe/repo', 'review/5-1-throwaway', ['review/5-1-throwaway'])
    expect(asked).toEqual([
      ['git', '-C', '/probe/repo', 'rev-parse', '--verify', '--quiet', 'refs/heads/review/5-1-throwaway'],
      ['git', '-C', '/probe/repo', 'worktree', 'list', '--porcelain'],
      ['git', '-C', '/probe/repo', 'for-each-ref', `--contains=${WORK}`, '--format=%(refname)', 'refs/heads/', 'refs/remotes/'],
    ])
  })
})
