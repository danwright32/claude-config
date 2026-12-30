import { record, type GhJson, type Ran } from './adminmerge.ts'
import type { BranchPlace } from './overnight.ts'

export type MergedReads = {
  run: (argv: string[]) => Promise<Ran>
  api: GhJson
  repoOf: (dir: string) => Promise<string | null>
  defaultBranchOf: (dir: string) => Promise<string | null>
  github: (address: string) => Promise<string | null>
}

const SHA = /^[0-9a-f]{40}$/i
const GONE = /HTTP 404/

const within = async (reads: MergedReads, dir: string, sha: string, of: string): Promise<boolean | null> => {
  const r = await reads.run(['git', '-C', dir, 'merge-base', '--is-ancestor', sha, of])
  return r.exitCode === 0 ? true : r.exitCode === 1 ? false : null
}

const localTip = async (reads: Pick<MergedReads, 'run'>, dir: string, branch: string): Promise<string | 'none' | null> => {
  const r = await reads.run(['git', '-C', dir, 'rev-parse', '--verify', '--quiet', `refs/heads/${branch}`])
  const sha = r.stdout.trim()
  if (r.exitCode === 1 && sha === '' && r.stderr.trim() === '') return 'none'
  return r.exitCode === 0 && SHA.test(sha) ? sha.toLowerCase() : null
}

const remoteTip = async (reads: MergedReads, repo: string, branch: string): Promise<string | 'gone' | null> => {
  const r = await reads.api(`repos/${repo}/git/ref/heads/${branch.split('/').map(encodeURIComponent).join('/')}`)
  if ('why' in r) {
    if (!GONE.test(r.why)) return null
    const repository = await reads.api(`repos/${repo}`)
    return 'why' in repository || record(repository.json) === null ? null : 'gone'
  }
  const sha = record(record(r.json)?.object)?.sha
  return typeof sha === 'string' && SHA.test(sha) ? sha.toLowerCase() : null
}

const inDefaultBranch = async (reads: MergedReads, repo: string, tip: string): Promise<boolean | null> => {
  const repository = await reads.api(`repos/${repo}`)
  const main = 'why' in repository ? undefined : record(repository.json)?.default_branch
  if (typeof main !== 'string') return null
  const compared = await reads.api(`repos/${repo}/compare/${encodeURIComponent(main)}...${tip}`)
  if ('why' in compared) return GONE.test(compared.why) ? false : null
  const status = record(compared.json)?.status
  return typeof status === 'string' ? status === 'behind' || status === 'identical' : null
}

const mergedHeads = async (reads: MergedReads, repo: string, branch: string): Promise<string[] | null> => {
  const owner = repo.split('/')[0] as string
  const r = await reads.api(`repos/${repo}/pulls?state=closed&per_page=100&head=${encodeURIComponent(`${owner}:${branch}`)}`)
  if ('why' in r || !Array.isArray(r.json)) return null
  const heads: string[] = []
  for (const pull of r.json) {
    const p = record(pull)
    const head = record(p?.head)
    if (!p || typeof head?.sha !== 'string' || typeof head.ref !== 'string') return null
    if (typeof p.merged_at === 'string' && head.ref === branch) heads.push(head.sha.toLowerCase())
  }
  return heads
}

const githubOf = async (reads: MergedReads, address: string): Promise<string | null> => (await reads.github(address).catch(() => null))?.toLowerCase() ?? null

const pushedTo = async (reads: MergedReads, dir: string | null, to: string): Promise<string | null> => {
  const named = dir === null ? undefined : await reads.run(['git', '-C', dir, 'remote', 'get-url', '--push', '--all', to])
  const listed = named?.exitCode === 0 ? named.stdout.split('\n').map(line => line.trim()).filter(Boolean) : []
  const repos = new Set<string | null>()
  for (const address of listed.length ? listed : [to]) repos.add(await githubOf(reads, address))
  return repos.size === 1 ? ([...repos][0] ?? null) : null
}

export const branchMergedBy =
  (reads: MergedReads) =>
  async (at: BranchPlace, branch: string): Promise<boolean | null> => {
    if (at.repo === null || (!at.remote && at.dir === null)) return null
    const own = at.dir === null ? null : ((await reads.repoOf(at.dir))?.toLowerCase() ?? null)
    const repo = at.repo ?? (at.to === undefined ? own : await pushedTo(reads, at.dir, at.to))
    const tip = at.remote ? (repo === null ? null : await remoteTip(reads, repo, branch)) : await localTip(reads, at.dir as string, branch)
    if (tip === 'none') return at.replaces === true ? true : null
    if (tip === null) return null
    if (tip === 'gone') return true
    const sameRepo = repo !== null && repo === own
    const ownCheckout = sameRepo || (at.repo === undefined && (at.to === undefined || at.to === 'origin'))
    const inCheckout = at.dir !== null && ownCheckout ? at.dir : null
    const main = inCheckout === null ? null : await reads.defaultBranchOf(inCheckout)
    if (inCheckout !== null && main !== null && (await within(reads, inCheckout, tip, `refs/remotes/origin/${main}`))) return true
    if (repo === null) return null
    const heads = await mergedHeads(reads, repo, branch)
    if (heads === null) return null
    if (heads.includes(tip)) return true
    if (inCheckout === null) return inDefaultBranch(reads, repo, tip)
    const onGithub = await inDefaultBranch(reads, repo, tip)
    if (onGithub) return true
    let unsure = onGithub === null
    for (const head of heads) {
      const inside = await within(reads, inCheckout, tip, head)
      if (inside) return true
      if (inside === null) unsure = true
    }
    return unsure ? null : false
  }

export type Spare = 'spare' | 'checked out' | 'only copy'

const BRANCH_REF = /^refs\/(?:heads|remotes)\/./

const linesOf = (r: Ran): string[] | null =>
  r.exitCode === 0 && !r.isStdoutTruncated
    ? r.stdout
        .split('\n')
        .map(line => line.trim())
        .filter(Boolean)
    : null

export const spareBranchBy =
  (reads: Pick<MergedReads, 'run'>) =>
  async (dir: string, branch: string, gone: readonly string[]): Promise<Spare | null> => {
    const tip = await localTip(reads, dir, branch)
    if (tip === null || tip === 'none') return null
    const own = `refs/heads/${branch}`.toLowerCase()
    const worktrees = linesOf(await reads.run(['git', '-C', dir, 'worktree', 'list', '--porcelain']))
    if (worktrees === null) return null
    if (worktrees.some(line => line.toLowerCase() === `branch ${own}`)) return 'checked out'
    const holders = linesOf(await reads.run(['git', '-C', dir, 'for-each-ref', `--contains=${tip}`, '--format=%(refname)', 'refs/heads/', 'refs/remotes/']))
    if (holders === null) return null
    const leaving = new Set([own, ...gone.map(name => `refs/heads/${name}`.toLowerCase())])
    return holders.some(ref => BRANCH_REF.test(ref) && !leaving.has(ref.toLowerCase())) ? 'spare' : 'only copy'
  }
