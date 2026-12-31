import { record } from './adminmerge.ts'
import type { DeployStore } from './deploynight.ts'
import { BRANCH_WRITTEN, type NightAsk } from './mergedeploy.ts'
import type { GhAccountsAsked } from './mod-kit/ghaccounts.ts'

export type NightApi = (endpoint: string, pick: string) => Promise<{ json: unknown } | { why: string; gone?: true }>
export const GH_NOT_FOUND = /^gh: Not Found \(HTTP 404\)$/
export type AskIo = { api: NightApi; store: DeployStore; session: string; now: number }
export type AskRefusal = { what: string; why: string; deny: string; again: boolean }

export const apiFailureOf = (said: string[], accounts?: GhAccountsAsked): { why: string; gone?: true } => {
  const other = said.find(s => !GH_NOT_FOUND.test(s))
  if (other !== undefined) return { why: other }
  if (said[0] === undefined) return { why: 'gh is logged in to no account' }
  const unasked = unaskedOf(accounts)
  return unasked ? { why: `${said[0]}, and ${unasked}` } : { why: said[0], gone: true }
}

function unaskedOf(accounts: GhAccountsAsked | undefined): string | undefined {
  if (!accounts) return 'only the account gh is using was asked'
  if (accounts.list !== 'read') return 'gh auth status did not list the accounts gh is logged in to, so only the one in use was asked'
  const none = [...accounts.tokenUnread, ...accounts.tokenEmpty]
  if (none.length > 0) return `gh gave no token for ${accountsNamed(none)}, so not every account gh is logged in to was asked`
  const skipped = accounts.named.filter(name => !accounts.asked.includes(name))
  return skipped.length > 0 ? `${accountsNamed(skipped)} ${skipped.length === 1 ? 'was' : 'were'} not asked` : undefined
}

const accountsNamed = (names: string[]): string => (names.length === 1 ? `the account ${names[0]}` : `the accounts ${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`)

export const uncheckedAsk = (said: string): AskRefusal => ({
  what: 'start a workflow or rerun a run where the repository may not deploy',
  why: said,
  deny: `Blocked overnight: whether GitHub lets this workflow start or rerun through could not be checked (${said}), so it did not run. Leave it for the morning and note it.`,
  again: false,
})

const PAGE = 100
export const REPO_PICK = '{default_branch}'
export const PULLS_PICK = '[.[] | {number, state, ref: .head.ref, from: .head.repo.full_name}]'
export const RUN_PICK = '{event, run_attempt, head_branch, head_repo: .head_repository.full_name}'
export const JOB_PICK = '{run_id}'
export const repoEndpoint = (repo: string): string => `repos/${repo}`
export const pullsEndpoint = (repo: string, ref: string): string => `repos/${repo}/pulls?state=open&head=${encodeURIComponent(`${repo.split('/')[0] ?? ''}:${ref}`)}&per_page=${PAGE}`
export const runEndpoint = (repo: string, run: string): string => `repos/${repo}/actions/runs/${run}`
export const jobEndpoint = (repo: string, job: string): string => `repos/${repo}/actions/jobs/${job}`

export const rerunsDirOf = (sleepDir: string, generation: string): string => `${sleepDir.replace(/\/+$/, '')}/reruns/${generation.replace(/[^\w.-]/g, '_')}`
export const rerunFileOf = (repo: string, run: string): string => `${repo.toLowerCase().replace('/', '--')}.${run}.rerun.json`

const SOON = 'This refusal is not final: send the same command again once GitHub answers.'
const NOTE = 'write a note for the morning report saying what is waiting and why, and carry on with other work.'
const sameRepo = (a: string, b: string) => a.toLowerCase() === b.toLowerCase()
const said = (err: unknown) => (err instanceof Error ? err.message : String(err))
const isCount = (n: unknown): n is number => typeof n === 'number' && Number.isSafeInteger(n) && n > 0
const plainWord = (word: string, otherwise: string) => (/^[a-z_]+$/.test(word) ? word : otherwise)
const REPO_NAMED = /^[\w.-]+\/[\w.-]+$/

type Held = { why: string; next: string; again: boolean }
const unasked = (why: string): Held => ({ why, next: SOON, again: true })
const final = (why: string, next: string): Held => ({ why, next, again: false })
const SEEN_BY_NONE = 'that an account gh is logged in to can see'
const RIGHT_ONE = 'send the command with the right one; otherwise leave'

type Pull = { number: number; state: string; ref: string; from: string | null }
const pullsOf = (json: unknown): Pull[] | null => {
  if (!Array.isArray(json)) return null
  const out: Pull[] = []
  for (const entry of json) {
    const p = record(entry)
    if (!p || !isCount(p.number) || typeof p.state !== 'string' || typeof p.ref !== 'string' || (p.from !== null && typeof p.from !== 'string')) return null
    out.push({ number: p.number, state: p.state, ref: p.ref, from: p.from })
  }
  return out
}

type PullAsk = { repo: string; ref: string; lead: string; leave: string; none: string; noRepo: (why: string) => Held }
const heldForNoOpenPull = async ({ repo, ref, lead, leave, none, noRepo }: PullAsk, api: NightApi): Promise<Held | undefined> => {
  const listed = await api(pullsEndpoint(repo, ref), PULLS_PICK)
  if ('why' in listed && listed.gone) return noRepo(listed.why)
  const pulls = 'why' in listed ? null : pullsOf(listed.json)
  if (!pulls) return unasked(`${lead}GitHub could not be asked whether ${ref} has an open pull request in ${repo} (${'why' in listed ? listed.why : 'its answer was not a list of pull requests'})`)
  const from = pulls.filter(p => p.ref === ref)
  if (from.some(p => p.state === 'open' && p.from !== null && sameRepo(p.from, repo))) return undefined
  const elsewhere = from.find(p => p.state === 'open')
  if (elsewhere) return final(`${lead}the open pull request from a branch named ${ref} (#${elsewhere.number}) comes from ${elsewhere.from ?? 'a repository that is gone'}, not from ${repo} itself`, leave)
  if (pulls.length >= PAGE) return final(`${lead}GitHub answered with a full page of ${PAGE} pull requests, none of them from ${ref} in ${repo} itself, so whether one is open is not known`, leave)
  const shut = from[0]
  if (shut) return final(`${lead}GitHub shows pull request #${shut.number} from ${ref} in ${repo} as ${plainWord(shut.state, 'in a state this reader does not know')}, not open`, leave)
  return final(`${lead}GitHub shows no open pull request from ${ref} in ${repo}`, none)
}

const judgeStart = async (ask: { repo: string; file: string; ref: string }, api: NightApi): Promise<Held | undefined> => {
  const { repo, file, ref } = ask
  const leave = `Leave ${file} unstarted, ${NOTE}`
  const noRepo = (why: string) => final(`GitHub has no repository ${repo} ${SEEN_BY_NONE} (${why})`, `If the repository is mistyped, ${RIGHT_ONE} ${file} unstarted, ${NOTE}`)
  const home = await api(repoEndpoint(repo), REPO_PICK)
  if ('why' in home && home.gone) return noRepo(home.why)
  const named = 'why' in home ? undefined : record(home.json)?.default_branch
  if (typeof named !== 'string' || !named)
    return unasked(`GitHub could not be asked which branch is ${repo}'s default (${'why' in home ? home.why : 'its answer named none'}), so whether ${ref} is a pull request's own branch is not known`)
  if (named === ref) return final(`GitHub says ${ref} is ${repo}'s default branch, where a sleeping session starts a workflow only on the branch of an open pull request`, leave)
  return heldForNoOpenPull({ repo, ref, lead: '', leave, none: `If ${ref} is meant to have one, open it and send the same command again; otherwise leave ${file} unstarted, ${NOTE}`, noRepo }, api)
}

const keptAttempt = (text: string | null, repo: string, run: string): number | { unread: string } => {
  if (text === null) return { unread: 'it is gone' }
  let j: unknown
  try {
    j = JSON.parse(text)
  } catch {
    return { unread: 'it is not JSON' }
  }
  const k = record(j)
  if (!k || k.v !== 1 || typeof k.repo !== 'string' || !sameRepo(k.repo, repo) || k.run !== run || !isCount(k.attempt)) return { unread: 'it does not name this run and the attempt it was at' }
  return k.attempt
}

const noSuch = (what: string, repo: string, why: string): Held =>
  final(`GitHub has no ${what} in ${repo} ${SEEN_BY_NONE} (${why})`, `If the id or the repository is mistyped, ${RIGHT_ONE} the run as it is, ${NOTE}`)

const runOfJob = async (repo: string, job: string, api: NightApi): Promise<string | Held> => {
  const of = await api(jobEndpoint(repo, job), JOB_PICK)
  if ('why' in of && of.gone) return noSuch(`job ${job}`, repo, of.why)
  const id = 'why' in of ? undefined : record(of.json)?.run_id
  return isCount(id) ? String(id) : unasked(`GitHub could not be asked which run job ${job} in ${repo} belongs to (${'why' in of ? of.why : 'its answer named no run'})`)
}

const oncePerNight = async (repo: string, run: string, attempt: number, io: AskIo, leave: string): Promise<Held | undefined> => {
  const name = rerunFileOf(repo, run)
  const unread = (why: string) => final(`tonight's record of the rerun of run ${run} in ${repo} could not be read (${why}), so whether it was already rerun tonight is not known`, leave)
  let text: string | null
  try {
    text = await io.store.read(name)
  } catch (err) {
    return unread(said(err))
  }
  if (text === null) {
    try {
      if (await io.store.create(name, JSON.stringify({ v: 1, repo, run, attempt, at: io.now, session: io.session }))) return undefined
      text = await io.store.read(name)
    } catch (err) {
      return final(`tonight's record of the rerun of run ${run} in ${repo} could not be written (${said(err)}), so a second rerun of it could not be told from the first`, leave)
    }
  }
  const kept = keptAttempt(text, repo, run)
  if (typeof kept !== 'number') return unread(kept.unread)
  if (attempt < kept) return unread(`it says attempt ${kept}, later than the attempt ${attempt} GitHub shows`)
  if (attempt > kept)
    return final(`run ${run} in ${repo} was already rerun tonight (sleep mode let a rerun of it through at attempt ${kept}, and GitHub now shows attempt ${attempt}), and a run is rerun once a night so that a real failure cannot loop`, leave)
  return undefined
}

const judgeRerun = async (ask: { repo: string; tonight: string; run?: string; job?: string }, io: AskIo): Promise<Held | undefined> => {
  const { repo, job } = ask
  const run = ask.run ?? (await runOfJob(repo, job ?? '', io.api))
  if (typeof run !== 'string') return run
  const leave = `Leave the run as it is, ${NOTE}`
  const got = await io.api(runEndpoint(repo, run), RUN_PICK)
  if ('why' in got && got.gone) return noSuch(`run ${run}`, repo, got.why)
  const o = 'why' in got ? null : record(got.json)
  if (!o || typeof o.event !== 'string' || !o.event || !isCount(o.run_attempt))
    return unasked(`GitHub could not be asked what started run ${run} in ${repo} (${'why' in got ? got.why : 'its answer named no event and attempt'})`)
  if (o.event !== 'pull_request')
    return final(
      `GitHub says run ${run} in ${repo}${ask.run === undefined ? `, which job ${job} belongs to,` : ''} was started by ${plainWord(o.event, 'an event this reader does not know')}, not by a pull request, and ${ask.tonight}, where only a run a pull request started is rerun`,
      leave,
    )
  const ofRun = ask.run === undefined ? `run ${run}, which job ${job} belongs to,` : 'it'
  const branch = o.head_branch
  if (typeof branch !== 'string' || !BRANCH_WRITTEN.test(branch))
    return final(
      typeof branch === 'string' && branch
        ? `GitHub names a branch that run ${run} in ${repo} ran for in letters this reader does not take as a branch name, so whether its pull request is still open is not known`
        : `GitHub names no branch that run ${run} in ${repo} ran for, so whether its pull request is still open is not known`,
      leave,
    )
  const from = o.head_repo
  if (typeof from !== 'string' || !sameRepo(from, repo))
    return final(
      `GitHub says run ${run} in ${repo} ran for a branch of ${typeof from !== 'string' ? 'a repository that is gone' : REPO_NAMED.test(from) ? from : 'a repository this reader cannot name'}, not of ${repo} itself, and ${ask.tonight}, where a pull request's run is rerun only while its branch in ${repo} has an open pull request`,
      leave,
    )
  const noPull = await heldForNoOpenPull(
    {
      repo,
      ref: branch,
      lead: `${ofRun} ran for the branch ${branch}, whose pull request must still be open for a rerun where ${ask.tonight}, and `,
      leave,
      none: leave,
      noRepo: why => final(`GitHub has no repository ${repo} ${SEEN_BY_NONE} (${why})`, leave),
    },
    io.api,
  )
  if (noPull) return noPull
  return oncePerNight(repo, run, o.run_attempt, io, leave)
}

export const judgeNightAsks = async (asks: NightAsk[], io: AskIo): Promise<AskRefusal | undefined> => {
  for (const ask of asks) {
    const what = ask.kind === 'workflow' ? `start ${ask.file} on ${ask.ref} in ${ask.repo}` : `rerun ${ask.run === undefined ? `job ${ask.job}` : `run ${ask.run}`} in ${ask.repo}`
    const held = ask.kind === 'workflow' ? await judgeStart(ask, io.api) : await judgeRerun(ask, io)
    if (held) return { what, why: held.why, deny: `Blocked overnight: this would ${what}, and ${held.why}. ${held.next}`, again: held.again }
  }
  return undefined
}
