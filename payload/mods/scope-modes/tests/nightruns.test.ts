import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { DeployStore } from '../hooks/deploynight.ts'
import { dirsOf, judgeNight, nightAsksOf, nightRepos, policyOf, readRepoLists, refusalOf, type NightAsk, type Place } from '../hooks/mergedeploy.ts'
import { expandCommands } from '../hooks/nightbans.ts'
import { GH_NOT_FOUND, jobEndpoint, judgeNightAsks, pullsEndpoint, repoEndpoint, rerunFileOf, rerunsDirOf, runEndpoint, type NightApi } from '../hooks/nightruns.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { readCommands } from './read.ts'

const HOME = `${'/Users'}/x`
const WORKTREE = `${HOME}/wt`
const T = 1_791_360_000_000
const LIST = 'mods/sleep-repos.local.json'

const lists = (mergeOnly: unknown[], mayDeploy: string[] = ['o/deploys']) => readRepoLists(JSON.stringify({ v: 1, mergeOnly, mayDeploy }))
const NIGHT = nightRepos(lists([{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml', 'lint-fix.yaml'] }, { repo: 'o/bare', mergeDeploys: true }]), [{ repo: 'o/shut', why: 'the before bed question about o/shut was not answered' }])
const NO_MERGE_ONLY = nightRepos(lists([]), [])
const UNREAD_LISTS = nightRepos(readRepoLists('{'), [])

type Answers = Record<string, unknown>
const NOT_FOUND = 'gh: Not Found (HTTP 404)'
const GONE = { gone: true }
const apiOf = (answers: Answers, asked: string[] = []): NightApi => async (endpoint, pick) => {
  asked.push(`${endpoint} ${pick}`)
  if (!Object.prototype.hasOwnProperty.call(answers, endpoint)) return { why: `no answer set (${endpoint})` }
  const a = answers[endpoint]
  if (a === GONE) return { why: NOT_FOUND, gone: true }
  return a !== null && typeof a === 'object' && 'fails' in (a as Record<string, unknown>) ? { why: String((a as { fails: string }).fails) } : { json: a }
}
const storeOf = (files: Map<string, string> = new Map()): DeployStore => ({
  list: async () => [...files.keys()],
  read: async name => files.get(name) ?? null,
  create: async (name, text) => {
    if (files.has(name)) return false
    files.set(name, text)
    return true
  },
})

const read = async (command: string, tonight: unknown, own: string | undefined) => {
  const commands = await expandCommands(readCommands(command), async text => readCommands(text), commandWrites(command, WORKTREE, HOME))
  const places = dirsOf(commands, WORKTREE, HOME, command).map((d): Place | null => (d === null ? null : { defaultBranch: 'main', currentBranch: 'fix-1', scripts: null, own }))
  const over = judgeNight(tonight, commands, places, HOME, command)
  return { deny: over?.deny, asks: over ? [] : nightAsksOf(tonight, commands, places, HOME, command) }
}
type Sent = { command: string; tonight?: unknown; own?: string | null; answers?: Answers; files?: Map<string, string>; asked?: string[]; now?: number }
const sent = async ({ command, tonight = NIGHT, own = 'o/r', answers = {}, files, asked, now = T }: Sent): Promise<string | undefined> => {
  const { deny, asks } = await read(command, tonight, own ?? undefined)
  if (deny) return deny
  return (await judgeNightAsks(asks, { api: apiOf(answers, asked), store: storeOf(files), session: 's1', now }))?.deny
}

const pull = (o: Record<string, unknown> = {}) => ({ number: 41, state: 'open', ref: 'fix-1', from: 'o/r', ...o })
const DEFAULT_IS_MAIN: Answers = { [repoEndpoint('o/r')]: { default_branch: 'main' } }
const OPEN_PULL: Answers = { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [pull()] }
const START = 'gh workflow run visual.yml --ref fix-1'
const startWhereItMayDeploy = (night: unknown): string | undefined => {
  const commands = readCommands(START)
  return judgeNight(night, commands, commands.map((): Place => ({ defaultBranch: 'main', currentBranch: 'fix-1', scripts: null, own: 'o/deploys' })), HOME, START)?.deny
}

describe('the workflows a sleeping session may start, on the list this Mac keeps (#4925)', () => {
  test('nightWorkflows on a mergeOnly entry is read as a list of workflow file names, is off when unsaid, and reaches the night and its policy', () => {
    const r = lists([{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml', 'lint-fix.yaml'] }, { repo: 'o/q', mergeDeploys: false }])
    expect('lists' in r && r.lists.mergeOnly).toEqual([
      { repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml', 'lint-fix.yaml'] },
      { repo: 'o/q', mergeDeploys: false },
    ])
    const night = nightRepos(r, [])
    expect(policyOf(night, 'O/R')).toEqual({ kind: 'merge-only', repo: 'O/R', mergeDeploys: false, nightWorkflows: ['visual.yml', 'lint-fix.yaml'] })
    expect(policyOf(night, 'o/q')).toEqual({ kind: 'merge-only', repo: 'o/q', mergeDeploys: false })
  })
  test('a nightWorkflows that is not a list of file names makes the whole file untrusted, so every repository is closed, the ones that may deploy too', () => {
    const bad = [true, 'visual.yml', [], ['visual.yml', 5], ['Visual Baselines'], ['.github/workflows/visual.yml'], ['../visual.yml'], ['visual.yml', ''], ['12345'], { 0: 'visual.yml' }]
    for (const nightWorkflows of bad) {
      const r = lists([{ repo: 'o/r', mergeDeploys: false, nightWorkflows }])
      expect({ nightWorkflows, why: 'why' in r ? r.why : 'read' }).toEqual({
        nightWorkflows,
        why: `${LIST} gives o/r a nightWorkflows that is not a list of workflow file names, at least one, each a name with no folder that ends .yml or .yaml (such as "visual-baselines.yml")`,
      })
      const night = nightRepos(r, [])
      for (const repo of ['o/r', 'o/deploys']) expect(policyOf(night, repo)).toEqual({ kind: 'closed', repo, why: 'why' in r ? r.why : '' })
      expect(startWhereItMayDeploy(night)).toMatch(/gives o\/r a nightWorkflows that is not a list of workflow file names.*so tonight it neither merges nor deploys/)
    }
  })
  test('a sleep record read back from disk opts in only by a list of file names, never by another shape (L50)', () => {
    const stored = (nightWorkflows: unknown) => policyOf({ mayDeploy: [], mergeOnly: [{ repo: 'o/r', mergeDeploys: false, nightWorkflows }], closed: [] }, 'o/r')
    const none = { kind: 'merge-only', repo: 'o/r', mergeDeploys: false }
    for (const shape of ['visual.yml', true, [], ['visual.yml', 5], ['../visual.yml'], ['Visual Baselines'], { 0: 'visual.yml' }, null]) expect({ shape, policy: stored(shape) }).toEqual({ shape, policy: none })
    expect(stored(['visual.yml'])).toEqual({ ...none, nightWorkflows: ['visual.yml'] })
  })
})

describe('starting a workflow where the repository only merges overnight (#4925)', () => {
  test('a listed workflow, on a branch with an open pull request of the repository itself, is let through, and GitHub is asked for the default branch and that branch', async () => {
    const asked: string[] = []
    expect(await sent({ command: START, answers: OPEN_PULL, asked })).toBeUndefined()
    expect(asked).toEqual([
      'repos/o/r {default_branch}',
      'repos/o/r/pulls?state=open&head=o%3Afix-1&per_page=100 [.[] | {number, state, ref: .head.ref, from: .head.repo.full_name}]',
    ])
    for (const command of ['gh workflow run lint-fix.yaml --ref=fix-1', 'gh workflow run --ref fix-1 visual.yml', 'gh workflow run visual.yml --ref fix-1 -R o/r', 'gh workflow run visual.yml --ref fix-1 --repo O/R'])
      expect({ command, deny: await sent({ command, answers: OPEN_PULL, own: command.includes('-R') || command.includes('--repo') ? 'o/elsewhere' : 'o/r' }) }).toEqual({ command, deny: undefined })
  })
  test('with no open pull request from that branch it is refused, saying what GitHub showed and what to do', async () => {
    const deny = await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [] } })
    expect(deny).toBe(
      'Blocked overnight: this would start visual.yml on fix-1 in o/r, and GitHub shows no open pull request from fix-1 in o/r. If fix-1 is meant to have one, open it and send the same command again; otherwise leave visual.yml unstarted, write a note for the morning report saying what is waiting and why, and carry on with other work.',
    )
  })
  test('with only a closed pull request from that branch it is refused', async () => {
    expect(await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [pull({ state: 'closed' })] } })).toMatch(/and GitHub shows pull request #41 from fix-1 in o\/r as closed, not open\. /)
  })
  test('with only a pull request from a fork, or from a repository that is gone, it is refused', async () => {
    expect(await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [pull({ from: 'someone/r' })] } })).toMatch(
      /and the open pull request from a branch named fix-1 \(#41\) comes from someone\/r, not from o\/r itself\. /,
    )
    expect(await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [pull({ from: null })] } })).toMatch(/\(#41\) comes from a repository that is gone, not from o\/r itself\. /)
  })
  test('a pull request GitHub lists for another branch does not count', async () => {
    expect(await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [pull({ ref: 'fix-10' })] } })).toMatch(/GitHub shows no open pull request from fix-1 in o\/r\. /)
  })
  test('on the default branch it is refused whatever pull request names it, and the pull requests are not asked for', async () => {
    const asked: string[] = []
    const answers = { [repoEndpoint('o/r')]: { default_branch: 'fix-1' }, [pullsEndpoint('o/r', 'fix-1')]: [pull()] }
    expect(await sent({ command: START, answers, asked })).toBe(
      "Blocked overnight: this would start visual.yml on fix-1 in o/r, and GitHub says fix-1 is o/r's default branch, where a sleeping session starts a workflow only on the branch of an open pull request. Leave visual.yml unstarted, write a note for the morning report saying what is waiting and why, and carry on with other work.",
    )
    expect(asked).toHaveLength(1)
  })
  test('with no --ref, or a branch or a name this reader cannot read, it is refused before GitHub is asked, saying how to write it', async () => {
    const asked: string[] = []
    const cases: [string, RegExp][] = [
      ['gh workflow run visual.yml', /it names no branch with --ref, so it would run on the default branch/],
      ['gh workflow run visual.yml --ref "$BRANCH"', /its --ref \(\$BRANCH\) is not a branch name written out/],
      ['gh workflow run visual.yml --ref $(git branch --show-current)', /its --ref \(\$\(git branch --show-current\)\) is not a branch name written out/],
      ['gh workflow run visual.yml --ref fix-*', /its --ref \(fix-\*\) is not a branch name written out/],
      ['gh workflow run visual.yml --ref refs/heads/fix-1', /its --ref \(refs\/heads\/fix-1\) is not a branch name written out/],
      ['gh workflow run visual.yml --ref fix-1 --ref main', /it names more than one --ref/],
      ['gh workflow run visual.yml -r fix-1', /it carries -r, and only the file name, --ref and --repo are read/],
      ['gh workflow run visual.yml --ref fix-1 -f target=production', /it carries -f, and only the file name, --ref and --repo are read/],
      ['gh workflow run visual.yml --ref fix-1 --json', /it carries --json, and only the file name, --ref and --repo are read/],
      ['gh workflow run "$WORKFLOW" --ref fix-1', /it names the workflow as \$WORKFLOW, not by a file name written out/],
      ['gh workflow run "Visual Baselines" --ref fix-1', /it names the workflow as Visual Baselines, not by a file name written out/],
      ['gh workflow run 12345 --ref fix-1', /it names the workflow as 12345, not by a file name written out/],
      ['gh workflow run .github/workflows/visual.yml --ref fix-1', /it names the workflow as \.github\/workflows\/visual\.yml, not by a file name written out/],
      ['gh workflow run visual.y{a,}ml --ref fix-1', /not by a file name written out/],
      ['gh workflow run --ref fix-1', /it names no workflow/],
      ['gh workflow run visual.yml --ref fix-1 -- lint-fix.yaml', /it names more than one workflow/],
    ]
    for (const [command, why] of cases) {
      const deny = await sent({ command, answers: OPEN_PULL, asked })
      expect({ command, refused: deny !== undefined }).toEqual({ command, refused: true })
      expect(deny).toMatch(why)
      expect(deny).toMatch(/^Blocked overnight: this would run a workflow \(gh workflow run\), and in o\/r, which only merges overnight, a workflow is started only as gh workflow run <file> --ref <branch>, /)
      expect(deny).toMatch(/Send it that way if mods\/sleep-repos\.local\.json lists the workflow for o\/r; otherwise leave it unstarted and write a note for the morning report saying what is waiting and why; carry on with other work\.$/)
      expect(deny).not.toMatch(/never deploy/)
    }
    expect(asked).toEqual([])
  })
  test('with GitHub not answering, by an error, a time out, an answer that is not what was asked for or a full page, it is refused, saying which', async () => {
    const SOON = /This refusal is not final: send the same command again once GitHub answers\.$/
    const noRepo = await sent({ command: START, answers: { [repoEndpoint('o/r')]: { fails: 'HTTP 502: Bad Gateway' }, [pullsEndpoint('o/r', 'fix-1')]: [pull()] } })
    expect(noRepo).toMatch(/and GitHub could not be asked which branch is o\/r's default \(HTTP 502: Bad Gateway\), so whether fix-1 is a pull request's own branch is not known\. /)
    expect(noRepo).toMatch(SOON)
    expect(await sent({ command: START, answers: { [repoEndpoint('o/r')]: { default_branch: '' }, [pullsEndpoint('o/r', 'fix-1')]: [pull()] } })).toMatch(/which branch is o\/r's default \(its answer named none\)/)
    expect(await sent({ command: START, answers: { [repoEndpoint('o/r')]: ['main'], [pullsEndpoint('o/r', 'fix-1')]: [pull()] } })).toMatch(/which branch is o\/r's default \(its answer named none\)/)
    const timedOut = await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: { fails: 'timed out after 20000ms' } } })
    expect(timedOut).toMatch(/and GitHub could not be asked whether fix-1 has an open pull request in o\/r \(timed out after 20000ms\)\. /)
    expect(timedOut).toMatch(SOON)
    expect(await sent({ command: START, answers: DEFAULT_IS_MAIN })).toMatch(/whether fix-1 has an open pull request in o\/r \(no answer set/)
    for (const odd of [{ message: 'Not Found' }, 'fix-1', [pull(), 'fix-1'], [{ number: '41', state: 'open', ref: 'fix-1', from: 'o/r' }], [pull({ state: 7 })]])
      expect({ odd, deny: await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: odd } }) }).toEqual({
        odd,
        deny: expect.stringMatching(/whether fix-1 has an open pull request in o\/r \(its answer was not a list of pull requests\)\. .*once GitHub answers\.$/),
      })
    const page = Array.from({ length: 100 }, (_, i) => pull({ number: i + 1, ref: `other-${i}` }))
    const full = await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: page } })
    expect(full).toMatch(/and GitHub answered with a full page of 100 pull requests, none of them from fix-1 in o\/r itself, so whether one is open is not known\. Leave visual\.yml unstarted, /)
    expect(await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: [...page.slice(1), pull()] } })).toBeUndefined()
  })
  test('a repository GitHub says is not there, as every account gh is logged in to, refuses for the night and is not one to send again', async () => {
    const gone = await sent({ command: START, answers: { [repoEndpoint('o/r')]: GONE, [pullsEndpoint('o/r', 'fix-1')]: [pull()] } })
    expect(gone).toBe(
      `Blocked overnight: this would start visual.yml on fix-1 in o/r, and GitHub has no repository o/r that an account gh is logged in to can see (${NOT_FOUND}). If the repository is mistyped, send the command with the right one; otherwise leave visual.yml unstarted, write a note for the morning report saying what is waiting and why, and carry on with other work.`,
    )
    const pullsGone = await sent({ command: START, answers: { ...DEFAULT_IS_MAIN, [pullsEndpoint('o/r', 'fix-1')]: GONE } })
    expect(pullsGone).toMatch(/and GitHub has no repository o\/r that an account gh is logged in to can see \(gh: Not Found \(HTTP 404\)\)\. If the repository is mistyped, /)
    for (const deny of [gone, pullsGone]) expect(deny).not.toMatch(/once GitHub answers/)
  })
  test('an unlisted workflow is refused, saying it is not on the list and never that it deploys', async () => {
    const asked: string[] = []
    const deny = await sent({ command: 'gh workflow run release.yml --ref fix-1', answers: OPEN_PULL, asked })
    expect(deny).toBe(
      `Blocked overnight: this would run a workflow (gh workflow run), and release.yml is not among the workflows ${LIST} lets a sleeping session start in o/r (nightWorkflows: visual.yml, lint-fix.yaml), so it is not started overnight; whether it deploys was not read. Leave it unstarted and write a note for the morning report saying what is waiting and why; carry on with other work.`,
    )
    expect(await sent({ command: 'gh workflow run Visual.yml --ref fix-1', answers: OPEN_PULL, asked })).toMatch(/Visual\.yml is not among the workflows/)
    const bare = await sent({ command: START, own: 'o/bare', answers: OPEN_PULL, asked })
    expect(bare).toBe(
      `Blocked overnight: this would run a workflow (gh workflow run), and ${LIST} lists no workflow a sleeping session may start in o/bare (its entry has no nightWorkflows), so visual.yml is not started overnight; whether it deploys was not read. Leave it unstarted and write a note for the morning report saying what is waiting and why; carry on with other work.`,
    )
    expect(asked).toEqual([])
  })
  test('a workflow started through the GitHub API there is refused, saying which form is read, and never that it deploys', async () => {
    for (const command of [
      'gh api -X POST repos/o/r/actions/workflows/visual.yml/dispatches -f ref=fix-1',
      'gh api -X POST repos/o/r/dispatches -f event_type=baselines',
      `gh api -X POST 'repos/o/r/actions/workflows/visual.yml/dispatches?x=1' -f ref=fix-1`,
      `gh api -X POST 'repos/o/r/dispatches#x' -f event_type=baselines`,
      `curl -X POST https://api.github.com/repos/o/r/actions/workflows/visual.yml/dispatches -d '{"ref":"fix-1"}'`,
    ]) {
      const deny = await sent({ command, answers: OPEN_PULL })
      expect({ command, refused: deny !== undefined }).toEqual({ command, refused: true })
      expect(deny).toMatch(/and in o\/r, which only merges overnight, a workflow is started only as gh workflow run <file> --ref <branch>, .* and a start through the GitHub API is not read for either\. /)
      expect(deny).not.toMatch(/never deploy/)
    }
  })
  test('a deploy tool typed there is refused as before, in the words it always had', async () => {
    expect(await sent({ command: 'npx wrangler deploy' })).toMatch(/^Blocked overnight: this would deploy with wrangler, and o\/r may merge overnight but never deploy\. /)
    expect(refusalOf({ kind: 'deploy', what: 'deploy with wrangler' }, policyOf(NIGHT, 'o/r'))).toBe('o/r may merge overnight but never deploy')
  })
  test('a repository GH_REPO or a value the shell fills in names is one that cannot be told, and the start is refused', async () => {
    for (const command of ['GH_REPO=o/r gh workflow run visual.yml --ref fix-1', 'gh workflow run visual.yml --ref fix-1 -R "$REPO"'])
      expect({ command, deny: await sent({ command, answers: OPEN_PULL }) }).toEqual({ command, deny: expect.stringMatching(/which repository this reaches could not be told/) })
  })
  test('where the repository may deploy, every workflow start goes ahead as before and GitHub is not asked', async () => {
    const asked: string[] = []
    for (const command of [START, 'gh workflow run deploy.yml', 'gh workflow run "Deploy" --ref main -f target=production', 'gh api -X POST repos/o/deploys/actions/workflows/deploy.yml/dispatches -f ref=main'])
      expect({ command, deny: await sent({ command, own: 'o/deploys', asked }) }).toEqual({ command, deny: undefined })
    expect(asked).toEqual([])
  })
  test('where the repository is closed tonight, or on no list, a workflow start is refused as before', async () => {
    expect(await sent({ command: START, own: 'o/shut', answers: OPEN_PULL })).toMatch(/and the before bed question about o\/shut was not answered, so tonight it neither merges nor deploys\. /)
    expect(await sent({ command: START, own: 'o/new', answers: OPEN_PULL })).toMatch(/o\/new is on neither list in .*, so tonight it neither merges nor deploys/)
  })
})

const prRun = (o: Record<string, unknown> = {}) => ({ event: 'pull_request', run_attempt: 1, ...o })
const RERUN = 'gh run rerun 12 --failed'

describe('a rerun where the repository only merges overnight (#4919)', () => {
  test("a rerun of a run a pull request started is let through, in each form gh takes, and GitHub is asked what started it", async () => {
    const asked: string[] = []
    const answers = { [runEndpoint('o/r', '12')]: prRun(), [jobEndpoint('o/r', '77')]: { run_id: 12 } }
    expect(await sent({ command: RERUN, answers, asked })).toBeUndefined()
    expect(asked).toEqual(['repos/o/r/actions/runs/12 {event, run_attempt}'])
    asked.length = 0
    expect(await sent({ command: 'gh run rerun --job 77', answers, asked })).toBeUndefined()
    expect(asked).toEqual(['repos/o/r/actions/jobs/77 {run_id}', 'repos/o/r/actions/runs/12 {event, run_attempt}'])
    const forms = [
      'gh run rerun 12',
      'gh run rerun --failed 12 --debug',
      'gh run rerun 12 -d',
      'gh run rerun --job=77',
      'gh run rerun -j 77',
      'gh run rerun 12 --failed -R o/r',
      'gh run rerun 12 --failed --repo O/R',
      'mise exec -- gh run rerun 12 --failed',
      `python3 -c 'import subprocess; subprocess.run(["gh", "run", "rerun", "12", "--failed"])'`,
      'gh api -X POST repos/o/r/actions/runs/12/rerun',
      'gh api -X POST repos/o/r/actions/runs/12/rerun-failed-jobs',
      'gh api --method POST /repos/o/r/actions/jobs/77/rerun',
      'gh api -X POST repos/{owner}/{repo}/actions/runs/12/rerun-failed-jobs',
      'curl -X POST https://api.github.com/repos/o/r/actions/runs/12/rerun-failed-jobs',
    ]
    for (const command of forms) expect({ command, deny: await sent({ command, answers, own: / -R | --repo /.test(command) ? 'o/elsewhere' : 'o/r' }) }).toEqual({ command, deny: undefined })
  })
  test('a rerun of a run a push, a schedule, a dispatch or anything else started is refused, saying what GitHub said started it', async () => {
    for (const event of ['push', 'schedule', 'workflow_dispatch', 'repository_dispatch', 'pull_request_target', 'merge_group', 'workflow_run']) {
      const deny = await sent({ command: RERUN, answers: { [runEndpoint('o/r', '12')]: prRun({ event }) } })
      expect({ event, deny }).toEqual({
        event,
        deny: `Blocked overnight: this would rerun run 12 in o/r, and GitHub says run 12 in o/r was started by ${event}, not by a pull request, and o/r only merges overnight, where only a run a pull request started is rerun. Leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.`,
      })
    }
    expect(await sent({ command: 'gh run rerun --job 77', answers: { [runEndpoint('o/r', '12')]: prRun({ event: 'push' }), [jobEndpoint('o/r', '77')]: { run_id: 12 } } })).toMatch(
      /^Blocked overnight: this would rerun job 77 in o\/r, and GitHub says run 12 in o\/r, which job 77 belongs to, was started by push, not by a pull request/,
    )
    expect(await sent({ command: 'gh api -X POST repos/o/r/actions/runs/12/rerun', answers: { [runEndpoint('o/r', '12')]: prRun({ event: 'push' }) } })).toMatch(/was started by push, not by a pull request/)
    expect(await sent({ command: RERUN, answers: { [runEndpoint('o/r', '12')]: prRun({ event: 'Pull_Request; rm -rf' }) } })).toMatch(/was started by an event this reader does not know, not by a pull request/)
  })
  test('a rerun of a run GitHub could not be asked about is refused, saying which read failed, and may be sent again', async () => {
    const SOON = /This refusal is not final: send the same command again once GitHub answers\.$/
    const unread = await sent({ command: RERUN, answers: { [runEndpoint('o/r', '12')]: { fails: 'timed out after 20000ms' } } })
    expect(unread).toMatch(/and GitHub could not be asked what started run 12 in o\/r \(timed out after 20000ms\)\. /)
    expect(unread).toMatch(SOON)
    for (const odd of [{}, { event: 'pull_request' }, { event: '', run_attempt: 1 }, { event: 'pull_request', run_attempt: '1' }, { event: 'pull_request', run_attempt: 0 }, ['pull_request'], 'pull_request'])
      expect({ odd, deny: await sent({ command: RERUN, answers: { [runEndpoint('o/r', '12')]: odd } }) }).toEqual({ odd, deny: expect.stringMatching(/what started run 12 in o\/r \(its answer named no event and attempt\)\. .*once GitHub answers\.$/) })
    const noJob = await sent({ command: 'gh run rerun --job 77', answers: { [runEndpoint('o/r', '12')]: prRun() } })
    expect(noJob).toMatch(/and GitHub could not be asked which run job 77 in o\/r belongs to \(no answer set/)
    expect(noJob).toMatch(SOON)
    for (const odd of [{}, { run_id: '12' }, { run_id: -1 }, { run_id: 1.5 }])
      expect({ odd, deny: await sent({ command: 'gh run rerun --job 77', answers: { [runEndpoint('o/r', '12')]: prRun(), [jobEndpoint('o/r', '77')]: odd } }) }).toEqual({ odd, deny: expect.stringMatching(/which run job 77 in o\/r belongs to \(its answer named no run\)/) })
  })
  test('a rerun this reader cannot read is refused before GitHub is asked, saying how to write it', async () => {
    const asked: string[] = []
    const answers = { [runEndpoint('o/r', '12')]: prRun(), [jobEndpoint('o/r', '77')]: { run_id: 12 } }
    const cases: [string, RegExp][] = [
      ['gh run rerun', /it names no run/],
      ['gh run rerun --failed', /it names no run/],
      ['gh run rerun "$RUN" --failed', /the run it names \(\$RUN\) is not a number written out/],
      ['gh run rerun 12 13', /it names more than one run/],
      ['gh run rerun 12 --job 77', /it names a run and a job/],
      ['gh run rerun 12 --job=77', /it names a run and a job/],
      ['gh run rerun --job "$JOB"', /the job it names \(\$JOB\) is not a number written out/],
      ['gh run rerun --job', /it names no job after --job/],
      ['gh run rerun 77 --job', /it names no job after --job/],
      ['gh run rerun --job 77 --job 78', /it names more than one job/],
      ['gh run rerun 12 --failed --watch', /it carries --watch, which this reader does not know/],
      ['gh api -X POST "repos/o/r/actions/runs/$RUN/rerun"', /the run it names \(\$RUN\) is not a number written out/],
      ['gh api -X POST repos/o/r/check-suites/5/rerequest', /a check asked for again through the GitHub API names no workflow run/],
      ['gh api -X POST repos/o/r/check-runs/5/rerequest', /a check asked for again through the GitHub API names no workflow run/],
      [`gh api graphql -f query='mutation { rerequestCheckSuite(input: {repositoryId: "R_1", checkSuiteId: "CS_1"}) { clientMutationId } }'`, /a check asked for again through the GitHub API names no workflow run/],
    ]
    for (const [command, why] of cases) {
      const deny = await sent({ command, answers, asked })
      expect({ command, refused: deny !== undefined }).toEqual({ command, refused: true })
      expect(deny).toMatch(why)
      expect(deny).toMatch(/, and o\/r only merges overnight, where a run is rerun only if GitHub says a pull request started it, and /)
      expect(deny).toMatch(/Send it as gh run rerun <run id> --failed or gh run rerun --job <job id>, each id a number written out, so that GitHub can be asked what started the run\.$/)
    }
    expect(asked).toEqual([])
  })
  test('a run or a job GitHub says is not there, as every account gh is logged in to, refuses for the night and is not one to send again', async () => {
    const files = new Map<string, string>()
    const noRun = await sent({ command: RERUN, answers: { [runEndpoint('o/r', '12')]: GONE }, files })
    expect(noRun).toBe(
      `Blocked overnight: this would rerun run 12 in o/r, and GitHub has no run 12 in o/r that an account gh is logged in to can see (${NOT_FOUND}). If the id or the repository is mistyped, send the command with the right one; otherwise leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.`,
    )
    const noJob = await sent({ command: 'gh run rerun --job 77', answers: { [jobEndpoint('o/r', '77')]: GONE, [runEndpoint('o/r', '12')]: prRun() }, files })
    expect(noJob).toMatch(/^Blocked overnight: this would rerun job 77 in o\/r, and GitHub has no job 77 in o\/r that an account gh is logged in to can see \(gh: Not Found \(HTTP 404\)\)\. If the id or the repository is mistyped, /)
    for (const deny of [noRun, noJob]) expect(deny).not.toMatch(/once GitHub answers/)
    expect(files.size).toBe(0)
    const { asks } = await read(RERUN, NIGHT, 'o/r')
    const io = { store: storeOf(), session: 's1', now: T }
    expect(await judgeNightAsks(asks, { ...io, api: async () => ({ why: NOT_FOUND, gone: true }) })).toMatchObject({ again: false })
    expect(await judgeNightAsks(asks, { ...io, api: async () => ({ why: 'gh: Server Error (HTTP 502)' }) })).toMatchObject({ again: true })
    for (const [said, gone] of [[NOT_FOUND, true], ['gh: Not Found (HTTP 404) ', false], ['gh: Server Error (HTTP 502)', false], ['gh: API rate limit exceeded for user ID 1. (HTTP 403)', false], ['timed out after 20000ms', false], ['HTTP 404: Not Found', false], ['', false]] as const)
      expect({ said, gone: GH_NOT_FOUND.test(said) }).toEqual({ said, gone })
  })
  test('a call that could rerun a run more than once is refused before GitHub is asked or anything is written, saying to send one rerun as a command of its own', async () => {
    const asked: string[] = []
    const files = new Map<string, string>()
    const answers = { [runEndpoint('o/r', '12')]: prRun(), [runEndpoint('o/r', '13')]: prRun(), [jobEndpoint('o/r', '77')]: { run_id: 12 } }
    const ONE = /\. Send one rerun as a command of its own \(gh run rerun <run id> --failed\), with no other rerun and nothing that repeats it in the same call\.$/
    const cases: [string, RegExp][] = [
      [`${RERUN} && gh run watch 12 --exit-status || ${RERUN}`, /and this call makes 2 reruns, and a run is rerun once a night, which is kept only where a call makes one rerun\./],
      [`${RERUN}; gh run rerun --job 77`, /this call makes 2 reruns/],
      [`${RERUN} && gh run rerun 13 --failed`, /this call makes 2 reruns/],
      [`${RERUN}; gh api -X POST repos/o/r/actions/runs/12/rerun-failed-jobs`, /this call makes 2 reruns/],
      [`${RERUN} & ${RERUN} & ${RERUN}`, /this call makes 3 reruns/],
      [`for i in 1 2 3; do ${RERUN}; done`, /and the text of this call holds the loop word for, so the rerun could run more than once, and a run is rerun once a night\./],
      [`while ! ${RERUN}; do sleep 5; done`, /holds the loop word while, so/],
      [`until ${RERUN}; do sleep 5; done`, /holds the loop word until, so/],
      [`repeat 3 ${RERUN}`, /holds the loop word repeat, so/],
      [`again() { ${RERUN}; }; again; again`, /holds what reads as a function, so the rerun could run more than once/],
      [`function again { ${RERUN}; }; again; again`, /holds what reads as a function, so/],
      [`echo x | xargs -I% ${RERUN}`, /holds the word xargs, so the rerun could run more than once/],
      [`watch -n 60 ${RERUN}`, /holds the word watch, so the rerun could run more than once/],
      [`seq 3 | parallel ${RERUN}`, /holds the word parallel, so/],
      [`python3 -c 'import subprocess\nfor i in range(3): subprocess.run(["gh", "run", "rerun", "12", "--failed"])'`, /holds the loop word for, so/],
      [`bash -c 'while true; do ${RERUN}; done'`, /holds the loop word while, so/],
      [`git commit -m "wait for the check" && ${RERUN}`, /holds the loop word for, so/],
    ]
    for (const [command, why] of cases) {
      const deny = await sent({ command, answers, asked, files })
      expect({ command, refused: deny !== undefined }).toEqual({ command, refused: true })
      expect(deny).toMatch(why)
      expect(deny).toMatch(ONE)
    }
    expect(asked).toEqual([])
    expect(files.size).toBe(0)
    const plain = [`${RERUN} && gh run watch 12 --exit-status`, `rtk ${RERUN}`, `cd ${WORKTREE} && ${RERUN}`, `${RERUN} && ${START}`, `bash -c '${RERUN}'`, `${RERUN} --repo o/r 2>&1 | tail -5`]
    for (const command of plain) expect({ command, deny: await sent({ command, answers: { ...answers, ...OPEN_PULL } }) }).toEqual({ command, deny: undefined })
    expect(judgeNight(NIGHT, readCommands(RERUN), [{ defaultBranch: 'main', currentBranch: 'fix-1', scripts: null, own: 'o/r' }], HOME)?.deny).toMatch(/and the text of this call was not given to this reader, so whether it repeats the rerun is not known\./)
  })
  test('a rerun whose repository cannot be told is refused on any night but one whose lists read and hold only repositories that may deploy, saying how to name it', async () => {
    const answers = { [runEndpoint('o/r', '12')]: prRun() }
    const NAME_IT = 'Name the repository in the command (gh run rerun <run id> --failed --repo <owner/name>), from a folder this reader can follow, and send it again.'
    const RULE = 'and where a repository may not deploy overnight a run is rerun only if GitHub says a pull request started it'
    const untold = `Blocked overnight: this would rerun a workflow run (gh run rerun), and which repository this reaches could not be told, ${RULE}. ${NAME_IT}`
    const ONLY_SHUT = nightRepos(lists([]), [{ repo: 'o/shut', why: 'the before bed question about o/shut was not answered' }])
    const ONLY_OWNERS = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: ['o/deploys'], waitOwners: ['Studio'] })), [])
    for (const command of ['GH_REPO=o/r gh run rerun 12 --failed', 'gh run rerun 12 --failed -R "$REPO"', 'cd "$DIR" && gh run rerun 12 --failed', 'GH_HOST+=x gh run rerun 12 --failed -R o/r']) {
      for (const tonight of [NIGHT, ONLY_SHUT, ONLY_OWNERS, UNREAD_LISTS]) expect({ command, tonight, deny: await sent({ command, answers, tonight }) }).toEqual({ command, tonight, deny: untold })
      for (const tonight of [null, {}])
        expect({ command, tonight, deny: await sent({ command, answers, tonight }) }).toEqual({ command, tonight, deny: `Blocked overnight: this would rerun a workflow run (gh run rerun), and the sleep record carries no merge and deploy lists, ${RULE}. ${NAME_IT}` })
      expect({ command, deny: await sent({ command, answers, tonight: NO_MERGE_ONLY }) }).toEqual({ command, deny: undefined })
    }
    expect(await sent({ command: RERUN, own: null, answers })).toBe(untold)
  })
  test('where the repository neither merges nor deploys tonight (closed at bedtime, on no list, or on a night whose lists did not read), a rerun is held to the same rule as where it only merges', async () => {
    const nights: [string, unknown][] = [['o/shut', NIGHT], ['o/new', NIGHT], ['o/r', UNREAD_LISTS], ['o/deploys', UNREAD_LISTS], ['o/r', null], ['o/r', {}]]
    for (const [own, tonight] of nights) {
      const policy = policyOf(tonight, own)
      expect({ own, kind: policy.kind }).toEqual({ own, kind: 'closed' })
      const why = policy.kind === 'closed' ? policy.why : ''
      const asked: string[] = []
      const files = new Map<string, string>()
      const at = (o: Record<string, unknown>) => ({ [runEndpoint(own, '12')]: prRun(o), [jobEndpoint(own, '77')]: { run_id: 12 } })
      expect({ own, deny: await sent({ command: RERUN, own, tonight, answers: at({}), asked, files }) }).toEqual({ own, deny: undefined })
      expect(asked).toEqual([`repos/${own}/actions/runs/12 {event, run_attempt}`])
      expect([...files.keys()]).toEqual([rerunFileOf(own, '12')])
      expect({ own, deny: await sent({ command: 'gh run rerun --job 77', own, tonight, answers: at({ run_attempt: 2 }), files }) }).toEqual({ own, deny: expect.stringMatching(/was already rerun tonight/) })
      expect({ own, deny: await sent({ command: RERUN, own, tonight, answers: at({ event: 'push' }) }) }).toEqual({
        own,
        deny: `Blocked overnight: this would rerun run 12 in ${own}, and GitHub says run 12 in ${own} was started by push, not by a pull request, and ${own} neither merges nor deploys tonight, where only a run a pull request started is rerun. Leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.`,
      })
      for (const [command, unread] of [
        ['gh run rerun "$RUN" --failed', 'the run it names ($RUN) is not a number written out'],
        ['gh run rerun', 'it names no run'],
        ['gh api -X POST repos/{owner}/{repo}/check-suites/5/rerequest', 'a check asked for again through the GitHub API names no workflow run for GitHub to be asked about'],
        [`gh api graphql -f query='mutation { rerequestCheckSuite(input: {repositoryId: "R_1", checkSuiteId: "CS_1"}) { clientMutationId } }'`, 'a check asked for again through the GitHub API names no workflow run for GitHub to be asked about'],
      ] as const) {
        const deny = await sent({ command, own, tonight, answers: at({}) })
        expect({ own, command, has: deny?.includes(`, and ${why}, so ${own} neither merges nor deploys tonight, and a run is rerun there only if GitHub says a pull request started it, and ${unread}. Send it as gh run rerun <run id> --failed or gh run rerun --job <job id>, each id a number written out, so that GitHub can be asked what started the run.`) }).toEqual({ own, command, has: true })
      }
      expect({ own, deny: await sent({ command: `${RERUN} || ${RERUN}`, own, tonight, answers: at({}) }) }).toEqual({ own, deny: expect.stringMatching(/this call makes 2 reruns/) })
    }
  })
  test('a run is rerun once a night: a second rerun, once GitHub shows a later attempt, is refused, and one whose first never took is let through', async () => {
    const files = new Map<string, string>()
    const at = (run_attempt: number) => ({ [runEndpoint('o/r', '12')]: prRun({ run_attempt }), [jobEndpoint('o/r', '77')]: { run_id: 12 } })
    expect(await sent({ command: RERUN, answers: at(1), files })).toBeUndefined()
    expect([...files.keys()]).toEqual([rerunFileOf('o/r', '12')])
    expect(JSON.parse(files.get(rerunFileOf('o/r', '12')) ?? '')).toEqual({ v: 1, repo: 'o/r', run: '12', attempt: 1, at: T, session: 's1' })
    expect(await sent({ command: RERUN, answers: at(1), files, now: T + 60_000 })).toBeUndefined()
    const again = await sent({ command: RERUN, answers: at(2), files, now: T + 120_000 })
    expect(again).toBe(
      'Blocked overnight: this would rerun run 12 in o/r, and run 12 in o/r was already rerun tonight (sleep mode let a rerun of it through at attempt 1, and GitHub now shows attempt 2), and a run is rerun once a night so that a real failure cannot loop. Leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.',
    )
    for (const command of ['gh run rerun --job 77', 'gh api -X POST repos/o/r/actions/runs/12/rerun', 'gh run rerun 12'])
      expect({ command, deny: await sent({ command, answers: at(3), files }) }).toEqual({ command, deny: expect.stringMatching(/was already rerun tonight \(sleep mode let a rerun of it through at attempt 1, and GitHub now shows attempt 3\)/) })
    expect(JSON.parse(files.get(rerunFileOf('o/r', '12')) ?? '')).toMatchObject({ attempt: 1, at: T })
    expect(await sent({ command: 'gh run rerun 13 --failed', answers: { [runEndpoint('o/r', '13')]: prRun({ run_attempt: 4 }) }, files })).toBeUndefined()
    expect(files.size).toBe(2)
  })
  test("a record of tonight's reruns that cannot be read, or written, refuses the rerun", async () => {
    const answers = { [runEndpoint('o/r', '12')]: prRun({ run_attempt: 2 }) }
    for (const kept of ['{', '[]', '{"v":1,"repo":"o/r","run":"12","attempt":"1"}', '{"v":1,"repo":"o/r","run":"13","attempt":1}', '{"v":1,"repo":"o/other","run":"12","attempt":1}', '{"v":1,"repo":"o/r","run":"12","attempt":3}'])
      expect({ kept, deny: await sent({ command: RERUN, answers, files: new Map([[rerunFileOf('o/r', '12'), kept]]) }) }).toEqual({
        kept,
        deny: expect.stringMatching(/and tonight's record of the rerun of run 12 in o\/r could not be read \(.*\), so whether it was already rerun tonight is not known\. Leave the run as it is, /),
      })
    const { asks } = await read(RERUN, NIGHT, 'o/r')
    const broken: DeployStore = { list: async () => [], read: async () => null, create: async () => { throw new Error('EACCES: permission denied') } }
    const io = { api: apiOf(answers), session: 's1', now: T }
    expect((await judgeNightAsks(asks, { ...io, store: broken }))?.deny).toMatch(/tonight's record of the rerun of run 12 in o\/r could not be written \(EACCES: permission denied\), so a second rerun of it could not be told from the first\. /)
    const unreadable: DeployStore = { ...broken, read: async () => { throw new Error('EIO: i/o error') } }
    expect((await judgeNightAsks(asks, { ...io, store: unreadable }))?.deny).toMatch(/could not be read \(EIO: i\/o error\)/)
    const lostRace = new Map<string, string>()
    const racing: DeployStore = {
      ...storeOf(lostRace),
      read: async name => lostRace.get(name) ?? null,
      create: async (name, text) => {
        lostRace.set(name, text.replace('"session":"s1"', '"session":"s2"'))
        return false
      },
    }
    expect(await judgeNightAsks(asks, { ...io, store: racing })).toBeUndefined()
  })
  test('where the repository may deploy, every rerun goes ahead as before, more than one in a call and in a loop too, and GitHub is not asked', async () => {
    const asked: string[] = []
    const files = new Map<string, string>()
    const commands = [
      RERUN,
      'gh run rerun 12',
      'gh run rerun --job 77',
      'gh run rerun',
      'gh run rerun "$RUN" --failed',
      'gh api -X POST repos/{owner}/{repo}/actions/runs/12/rerun',
      'gh api -X POST repos/{owner}/{repo}/check-suites/5/rerequest',
      `gh api graphql -f query='mutation { rerequestCheckSuite(input: {repositoryId: "R_1", checkSuiteId: "CS_1"}) { clientMutationId } }'`,
      `${RERUN} && gh run watch 12 --exit-status || ${RERUN}`,
      `for i in 1 2 3; do ${RERUN}; done`,
    ]
    for (const tonight of [NIGHT, NO_MERGE_ONLY]) for (const command of commands) expect({ command, deny: await sent({ command, own: 'o/deploys', tonight, asked, files }) }).toEqual({ command, deny: undefined })
    expect(asked).toEqual([])
    expect(files.size).toBe(0)
  })
  test('reading a run, or asking for a rerun with a GET, is no rerun', async () => {
    const asked: string[] = []
    for (const command of ['gh run view 12', 'gh run list', 'gh run watch 12', 'gh api repos/o/r/actions/runs/12', 'gh api repos/o/r/actions/runs/12/rerun', 'gh run download 12']) expect({ command, deny: await sent({ command, asked }) }).toEqual({ command, deny: undefined })
    expect(asked).toEqual([])
  })
})

describe('a call that does more than one of these (#4925, #4919)', () => {
  test('each start and each rerun in one call is asked about, and the first refused refuses the call', async () => {
    const answers = { ...OPEN_PULL, [runEndpoint('o/r', '12')]: prRun(), [runEndpoint('o/r', '13')]: prRun({ event: 'push' }) }
    const both = `${RERUN} && ${START}`
    const asks = (await read(both, NIGHT, 'o/r')).asks
    expect(asks.map((a: NightAsk) => a.kind)).toEqual(['rerun', 'workflow'])
    expect(await sent({ command: both, answers })).toBeUndefined()
    expect(await sent({ command: `${START} && gh run rerun 13 --failed`, answers })).toMatch(/this would rerun run 13 in o\/r, and GitHub says run 13 in o\/r was started by push/)
    expect(await sent({ command: `${START} && gh workflow run release.yml --ref fix-1`, answers })).toMatch(/release\.yml is not among the workflows/)
  })
  test("the folder of tonight's reruns is the night's own, beside the record", () => {
    expect(rerunsDirOf(`${HOME}/.claude/state/sleep/`, 'night 1/x')).toBe(`${HOME}/.claude/state/sleep/reruns/night_1_x`)
    expect(rerunFileOf('Acme-Corp/Store.Front', '12')).toBe('acme-corp--store.front.12.rerun.json')
  })
})
