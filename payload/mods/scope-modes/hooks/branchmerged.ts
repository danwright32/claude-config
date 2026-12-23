import { record, type GhJson, type Ran } from './adminmerge.ts'
import type { BranchPlace } from './overnight.ts'

export type MergedReads = {
  run: (argv: string[]) => Promise<Ran>
  api: GhJson
  repoOf: (dir: string) => Promise<string | null>
  defaultBranchOf: (dir: string) => Promise<string | null>
}

const SHA = /^[0-9a-f]{40}$/i
const GONE = /HTTP 404/

const within = async (reads: MergedReads, dir: string, sha: string, of: string): Promise<boolean | null> => {
  const r = await reads.run(['git', '-C', dir, 'merge-base', '--is-ancestor', sha, of])
  return r.exitCode === 0 ? true : r.exitCode === 1 ? false : null
}

const localTip = async (reads: MergedReads, dir: string, branch: string): Promise<string | null> => {
  const r = await reads.run(['git', '-C', dir, 'rev-parse', '--verify', '--quiet', `refs/heads/${branch}`])
  const sha = r.stdout.trim()
  return r.exitCode === 0 && SHA.test(sha) ? sha.toLowerCase() : null
}

const remoteTip = async (reads: MergedReads, repo: string, branch: string): Promise<string | 'gone' | null> => {
  const r = await reads.api(`repos/${repo}/git/ref/heads/${branch.split('/').map(encodeURIComponent).join('/')}`)
  if ('why' in r) return GONE.test(r.why) ? 'gone' : null
  const sha = record(record(r.json)?.object)?.sha
  return typeof sha === 'string' && SHA.test(sha) ? sha.toLowerCase() : null
}

const mergedHeads = async (reads: MergedReads, repo: string, branch: string): Promise<string[] | null> => {
  const owner = repo.split('/')[0] as string
  const r = await reads.api(`repos/${repo}/pulls?state=closed&per_page=100&head=${encodeURIComponent(`${owner}:${branch}`)}`)
  if ('why' in r || !Array.isArray(r.json)) return null
  const heads: string[] = []
  for (const pull of r.json) {
    const p = record(pull)
    const sha = record(p?.head)?.sha
    if (!p || typeof sha !== 'string') return null
    if (typeof p.merged_at === 'string') heads.push(sha.toLowerCase())
  }
  return heads
}

export const branchMergedBy =
  (reads: MergedReads) =>
  async (at: BranchPlace, branch: string): Promise<boolean | null> => {
    if (at.repo === null || (!at.remote && at.dir === null)) return null
    const repo = at.repo ?? (at.dir === null ? null : await reads.repoOf(at.dir))
    const tip = at.remote ? (repo === null ? null : await remoteTip(reads, repo, branch)) : await localTip(reads, at.dir as string, branch)
    if (tip === null) return null
    if (tip === 'gone') return true
    const inCheckout = at.dir !== null && at.repo === undefined ? at.dir : null
    const main = inCheckout === null ? null : await reads.defaultBranchOf(inCheckout)
    if (inCheckout !== null && main !== null && (await within(reads, inCheckout, tip, `refs/remotes/origin/${main}`))) return true
    if (repo === null) return null
    const heads = await mergedHeads(reads, repo, branch)
    if (heads === null) return null
    if (heads.includes(tip)) return true
    if (!heads.length) return false
    if (inCheckout === null) return false
    let unsure = false
    for (const head of heads) {
      const inside = await within(reads, inCheckout, tip, head)
      if (inside) return true
      if (inside === null) unsure = true
    }
    return unsure ? null : false
  }
