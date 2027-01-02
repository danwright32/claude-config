import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { JOB_PICK, jobEndpoint, PULLS_PICK, pullsEndpoint, REPO_PICK, repoEndpoint, rerunFileOf, RUN_PICK, runEndpoint } from '../hooks/nightruns.ts'
import { bash, call, closingChecks, command, night, SLEEP, start, withDeps, world } from './engine-harness.tsx'
import { stateWrites } from './register-shared.ts'

const LISTS_PATH = `${'/Users'}/x/.claude/mods/sleep-repos.local.json`
const ONLY_MERGES = { mayDeploy: ['o/deploys'], mergeOnly: [{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml'] }], closed: [] }
const MAY_DEPLOY = { mayDeploy: ['o/r'], mergeOnly: [{ repo: 'o/other', mergeDeploys: false, nightWorkflows: ['visual.yml'] }], closed: [] }
const asks = (endpoint: string, pick: string) => `gh api ${endpoint} --jq ${pick}`
const said = (endpoint: string, pick: string, answer: unknown): Record<string, string> => ({ [asks(endpoint, pick)]: JSON.stringify(answer) })
const START = 'gh workflow run visual.yml --ref fix-1'
const RERUN = 'gh run rerun 12 --failed'
const DEFAULT_IS_MAIN = said(repoEndpoint('o/r'), REPO_PICK, { default_branch: 'main' })
const pulls = (...list: unknown[]) => said(pullsEndpoint('o/r', 'fix-1'), PULLS_PICK, list)
const OPEN_PULL = { number: 41, state: 'open', ref: 'fix-1', from: 'o/r' }
const run = (id: string, event: string, run_attempt = 1) => said(runEndpoint('o/r', id), RUN_PICK, { event, run_attempt, head_branch: 'fix-1', head_repo: 'o/r' })
const githubAsks = (w: { runs: string[][] }) => w.runs.filter(r => r[0] === 'gh' && r[1] === 'api' && r.includes('--jq')).map(r => r.slice(2).join(' '))
const RERUNS = `${SLEEP}/reruns/g0`
const heldCalls = (w: { cards: Record<string, unknown>[] }) => w.cards.map(c => String(c.reason ?? ''))

test('asleep, a listed workflow is started on the branch of an open pull request where the repository only merges, and GitHub is asked first (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(START))).toBe('ran')
  expect(githubAsks(w)).toEqual([`${repoEndpoint('o/r')} --jq ${REPO_PICK}`, `${pullsEndpoint('o/r', 'fix-1')} --jq ${PULLS_PICK}`])
})

test('asleep, the same start with no open pull request from that branch is refused in words that say so, and shown as held for the morning (#4925)', withDeps, async ($, on) => {
  const none = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls() } })
  await start($ as never, none.clock)
  expect(await call($ as never, bash(START))).toBe(
    'Blocked overnight: this would start visual.yml on fix-1 in o/r, and GitHub shows no open pull request from fix-1 in o/r. If fix-1 is meant to have one, open it and send the same command again; otherwise leave visual.yml unstarted, write a note for the morning report saying what is waiting and why, and carry on with other work.',
  )
  expect(heldCalls(none.w)).toContain('Asleep, so this would not start visual.yml on fix-1 in o/r: GitHub shows no open pull request from fix-1 in o/r.')
})

test('asleep, GitHub is asked as each account gh is logged in to, until one that can see the repository answers (#4925)', withDeps, async ($, on) => {
  const asWork = (answers: Record<string, string>) => Object.fromEntries(Object.entries(answers).map(([asked, answer]) => [`GH_TOKEN=work ${asked}`, answer]))
  const hidden = { fails: 'HTTP 404: Not Found' }
  const { clock } = world(on, {
    ...night(ONLY_MERGES),
    githubRepos: { default: [], work: ['o/r'] },
    night: { [asks(repoEndpoint('o/r'), REPO_PICK)]: hidden, [asks(pullsEndpoint('o/r', 'fix-1'), PULLS_PICK)]: hidden, ...asWork(DEFAULT_IS_MAIN), ...asWork(pulls(OPEN_PULL)) },
  })
  await start($ as never, clock)
  expect(await call($ as never, bash(START))).toBe('ran')
})

test('asleep, a start and a rerun that name the repository with --repo are asked of GitHub like any other (#4925, #4919)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(), ...run('12', 'push') } })
  await start($ as never, clock)
  expect(await call($ as never, bash(`${START} --repo o/r`))).toMatch(/GitHub shows no open pull request from fix-1 in o\/r/)
  expect(await call($ as never, bash(`${RERUN} -R o/r`, 'c2'))).toMatch(/GitHub says run 12 in o\/r was started by push, not by a pull request/)
  expect(await call($ as never, bash(`cd /tmp && ${RERUN} -R o/r`, 'c3'))).toMatch(/GitHub says run 12 in o\/r was started by push, not by a pull request/)
  expect(githubAsks(w).length).toBe(4)
})

test('asleep, a start held for want of a pull request and let through once it has one is no longer kept for the morning, while one still held is (#4925)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const github = { ...DEFAULT_IS_MAIN, ...pulls(), ...run('12', 'push') }
  const { clock } = world(on, { ...night(ONLY_MERGES), night: github })
  await start($ as never, clock)
  const kept = () => ((s.writes.filter(x => x.key === 'wakeHeld').at(-1)?.value ?? []) as { call: string }[]).map(h => h.call)
  expect(await call($ as never, bash(START))).toMatch(/GitHub shows no open pull request from fix-1 in o\/r/)
  expect(await call($ as never, bash(RERUN, 'c2'))).toMatch(/was started by push, not by a pull request/)
  expect(kept()).toEqual([START, RERUN])
  Object.assign(github, pulls(OPEN_PULL))
  expect(await call($ as never, bash(START, 'c3'))).toBe('ran')
  expect(kept()).toEqual([RERUN])
})

test('asleep, a held start and a held rerun sleep mode then lets through and a guard beneath refuses are still kept for the morning, and the start comes off once it has run (#6133)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const github = { ...DEFAULT_IS_MAIN, ...pulls(), ...run('12', 'push') }
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: github, refusedBeneath: 'gh ' })
  await start($ as never, clock)
  const kept = () => ((s.writes.filter(x => x.key === 'wakeHeld').at(-1)?.value ?? []) as { call: string }[]).map(h => h.call)
  expect(await call($ as never, bash(START))).toMatch(/GitHub shows no open pull request from fix-1 in o\/r/)
  expect(await call($ as never, bash(RERUN, 'c2'))).toMatch(/was started by push, not by a pull request/)
  expect(kept()).toEqual([START, RERUN])
  Object.assign(github, pulls(OPEN_PULL), run('12', 'pull_request'))
  expect(await call($ as never, bash(START, 'c3'))).toBe('refused beneath')
  expect(await call($ as never, bash(RERUN, 'c4'))).toBe('refused beneath')
  expect(`${RERUNS}/${rerunFileOf('o/r', '12')}` in w.files).toBe(true)
  expect(kept()).toEqual([START, RERUN])
  w.o.refusedBeneath = undefined
  expect(await call($ as never, bash(START, 'c5'))).toBe('ran')
  expect(kept()).toEqual([RERUN])
})

test('asleep, a start on the default branch is refused whatever pull request names it (#4925)', withDeps, async ($, on) => {
  const { clock } = world(on, { ...night(ONLY_MERGES), night: { ...said(repoEndpoint('o/r'), REPO_PICK, { default_branch: 'fix-1' }), ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(START))).toMatch(/^Blocked overnight: this would start visual\.yml on fix-1 in o\/r, and GitHub says fix-1 is o\/r's default branch, /)
})

test('asleep, a start GitHub could not be asked about is refused, may be sent again, and is not kept for the morning (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, [asks(pullsEndpoint('o/r', 'fix-1'), PULLS_PICK)]: { fails: 'HTTP 502: Bad Gateway' } } })
  await start($ as never, clock)
  expect(await call($ as never, bash(START))).toBe(
    'Blocked overnight: this would start visual.yml on fix-1 in o/r, and GitHub could not be asked whether fix-1 has an open pull request in o/r (HTTP 502: Bad Gateway). This refusal is not final: send the same command again once GitHub answers.',
  )
  expect(w.cards.map(c => c.safeWay)).toContain('Claude sends the same command again as the refusal says.')
})

test('asleep, a workflow the list does not name, and one with no --ref, are refused before GitHub is asked, and never called a deploy (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const unlisted = await call($ as never, bash('gh workflow run release.yml --ref fix-1'))
  expect(unlisted).toMatch(/^Blocked overnight: this would run a workflow \(gh workflow run\), and release\.yml is not among the workflows mods\/sleep-repos\.local\.json lets a sleeping session start in o\/r \(nightWorkflows: visual\.yml\)/)
  expect(unlisted).not.toMatch(/never deploy/)
  expect(await call($ as never, bash('gh workflow run visual.yml', 'c2'))).toMatch(/it names no branch with --ref, so it would run on the default branch/)
  expect(githubAsks(w)).toEqual([])
})

test("asleep, a rerun of a pull request's run goes ahead where the repository only merges, once GitHub is asked what started it, and is written to the night's record of reruns (#4919)", withDeps, async ($, on) => {
  const first = world(on, { ...night(ONLY_MERGES), night: { ...run('12', 'pull_request'), ...pulls(OPEN_PULL) } })
  await start($ as never, first.clock)
  expect(await call($ as never, bash(RERUN))).toBe('ran')
  expect(githubAsks(first.w)).toEqual([`${runEndpoint('o/r', '12')} --jq ${RUN_PICK}`, `${pullsEndpoint('o/r', 'fix-1')} --jq ${PULLS_PICK}`])
  const kept = `${RERUNS}/${rerunFileOf('o/r', '12')}`
  expect(JSON.parse(first.w.files[kept] as string)).toMatchObject({ v: 1, repo: 'o/r', run: '12', attempt: 1, session: 's1' })
  expect(Object.keys(first.w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([kept])
})

test('asleep, a second rerun of one run, after GitHub shows a later attempt, is refused and kept for the morning (#4919)', withDeps, async ($, on) => {
  const kept = { [`${RERUNS}/${rerunFileOf('o/r', '12')}`]: JSON.stringify({ v: 1, repo: 'o/r', run: '12', attempt: 1, at: 1, session: 's7' }) }
  const base = night(ONLY_MERGES)
  const { w, clock } = world(on, { files: { ...base.files, ...kept }, night: { ...run('12', 'pull_request', 2), ...pulls(OPEN_PULL), ...said(jobEndpoint('o/r', '77'), JOB_PICK, { run_id: 12 }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toMatch(/^Blocked overnight: this would rerun run 12 in o\/r, and run 12 in o\/r was already rerun tonight \(sleep mode let a rerun of it through at attempt 1, and GitHub now shows attempt 2\)/)
  expect(await call($ as never, bash('gh run rerun --job 77', 'c2'))).toMatch(/^Blocked overnight: this would rerun job 77 in o\/r, and run 12 in o\/r was already rerun tonight/)
  expect(w.cards.map(c => c.safeWay)).toContain('Claude leaves it for the morning report.')
})

test('asleep, a rerun of a run a push, a schedule or a dispatch started, or one GitHub could not be asked about, is refused where the repository only merges (#4919)', withDeps, async ($, on) => {
  const { clock } = world(on, { ...night(ONLY_MERGES), night: { ...run('12', 'push'), ...run('13', 'schedule'), ...run('14', 'workflow_dispatch'), [asks(runEndpoint('o/r', '15'), RUN_PICK)]: { fails: 'HTTP 502: Bad Gateway' } } })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toBe(
    'Blocked overnight: this would rerun run 12 in o/r, and GitHub says run 12 in o/r was started by push, not by a pull request, and o/r only merges overnight, where only a run a pull request started is rerun. Leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.',
  )
  expect(await call($ as never, bash('gh run rerun 13', 'c2'))).toMatch(/was started by schedule, not by a pull request/)
  expect(await call($ as never, bash('gh api -X POST repos/o/r/actions/runs/14/rerun-failed-jobs', 'c3'))).toMatch(/was started by workflow_dispatch, not by a pull request/)
  expect(await call($ as never, bash('gh run rerun 15 --failed', 'c4'))).toMatch(/GitHub could not be asked what started run 15 in o\/r \(HTTP 502: Bad Gateway\)\. This refusal is not final/)
  expect(await call($ as never, bash('gh run rerun "$RUN" --failed', 'c5'))).toMatch(/the run it names \(\$RUN\) is not a number written out/)
})

test('asleep, a rerun goes ahead only as one plain command that is the whole call, and any other call that makes one is refused before GitHub is asked or the record of reruns is written (#4919)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...run('12', 'pull_request'), ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const ONE =
    'Send the rerun as a call of its own on one line: gh run rerun <run id> --failed, or gh api with its path and flags as plain words, with nothing before it but cd <folder> &&, GH_TOKEN=$(gh auth token -u <account>) and rtk, and nothing after it but output redirections and one pipe into tail, head or cat.'
  expect(await call($ as never, bash(`${RERUN} && gh run watch 12 --exit-status || ${RERUN}`))).toBe(
    `Blocked overnight: this would rerun a workflow run (gh run rerun), and this call makes 2 reruns, and a run is rerun once a night, which is kept only where a call makes one rerun. ${ONE}`,
  )
  const notPlain = [`for i in 1 2 3; do ${RERUN}; sleep 60; done`, `find . -maxdepth 1 -exec ${RERUN} \\;`, `foreach i (1 2 3)\n${RERUN}\nend`, `${RERUN} && gh run watch 12 --exit-status`]
  for (const [i, command] of notPlain.entries())
    expect({ command, deny: await call($ as never, bash(command, `n${i}`)) }).toEqual({
      command,
      deny: `Blocked overnight: this would rerun a workflow run (gh run rerun), and a run is rerun once a night, which is kept only where the whole call is one plain rerun command, and this call is not. ${ONE}`,
    })
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
  expect(await call($ as never, bash(`cd /repo && ${RERUN} 2>&1 | tail -5`, 'c3'))).toBe('ran')
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([`${RERUNS}/${rerunFileOf('o/r', '12')}`])
})

const AS_WORK = 'GH_TOKEN=$(gh auth token -u work)'
const TOKEN_AND_MORE = [
  `${AS_WORK} GH_PAGER=cat ${RERUN}`,
  `GH_PAGER=cat ${AS_WORK} ${RERUN}`,
  `GIT_DIR=/other/.git ${AS_WORK} ${RERUN}`,
  `GH_TOKEN=$(gh auth token -u work --hostname ghe.example.com) ${RERUN}`,
  `GH_TOKEN=$(gh auth token --hostname ghe.example.com) ${RERUN}`,
  `GH_TOKEN=$(cat token.txt) ${RERUN}`,
  `GH_TOKEN=$(gh auth token -u work; echo x) ${RERUN}`,
  `GH_TOKEN=$TOKEN ${RERUN}`,
  `GITHUB_TOKEN=$(gh auth token -u work) ${RERUN}`,
  `rtk ${AS_WORK} ${RERUN}`,
  `${AS_WORK} env ${RERUN}`,
  `${AS_WORK} gh api --hostname ghe.example.com -X POST repos/o/r/actions/runs/12/rerun`,
]

test("asleep, a rerun may carry an account's token in front of gh as a listed start may, with nothing else set beside it and nothing else inside its substitution (#4919)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...run('12', 'pull_request'), ...run('13', 'pull_request'), ...run('14', 'pull_request'), ...run('15', 'pull_request'), ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const got: { command: string; said: string }[] = []
  for (const [i, command] of TOKEN_AND_MORE.entries()) got.push({ command, said: await call($ as never, bash(command, `t${i}`)) })
  expect(got.filter(g => !g.said.startsWith('Blocked overnight: this would rerun a workflow run '))).toEqual([])
  expect(got.filter(g => !g.said.includes('which is kept only where the whole call is one plain rerun command, and this call is not')).map(g => g.command)).toEqual([
    `${AS_WORK} gh api --hostname ghe.example.com -X POST repos/o/r/actions/runs/12/rerun`,
  ])
  expect(got[0]?.said).toContain('with nothing before it but cd <folder> &&, GH_TOKEN=$(gh auth token -u <account>) and rtk, and nothing after it but')
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
  const allowed = [
    `${AS_WORK} ${RERUN}`,
    'cd /repo && GH_TOKEN="$(gh auth token --user work)" rtk gh run rerun 13 --failed 2>&1 | tail -5',
    `${AS_WORK} gh api -X POST repos/o/r/actions/runs/14/rerun`,
    'GH_TOKEN=abc gh run rerun 15 --failed',
  ]
  for (const [i, command] of allowed.entries()) expect({ command, said: await call($ as never, bash(command, `k${i}`)) }).toEqual({ command, said: 'ran' })
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`)).sort()).toEqual(['12', '13', '14', '15'].map(id => `${RERUNS}/${rerunFileOf('o/r', id)}`))
})

test('asleep, a rerun with a token in front is asked about as every account gh is logged in to until one answers, as a rerun with none is, so the token never picks which answer counts (#4919)', withDeps, async ($, on) => {
  const asWork = (answers: Record<string, string>) => Object.fromEntries(Object.entries(answers).map(([asked, answer]) => [`GH_TOKEN=work ${asked}`, answer]))
  const hidden = { fails: 'gh: Not Found (HTTP 404)' }
  const { w, clock } = world(on, {
    ...night(ONLY_MERGES),
    githubRepos: { default: [], work: ['o/r'] },
    night: {
      [asks(runEndpoint('o/r', '12'), RUN_PICK)]: hidden,
      [asks(runEndpoint('o/r', '13'), RUN_PICK)]: hidden,
      [asks(pullsEndpoint('o/r', 'fix-1'), PULLS_PICK)]: hidden,
      ...asWork(run('12', 'pull_request')),
      ...asWork(run('13', 'push')),
      ...asWork(pulls(OPEN_PULL)),
    },
  })
  await start($ as never, clock)
  const asksAbout = (from: number, id: string) => w.runs.slice(from).filter(r => r.some(word => word.includes(`/runs/${id}`))).map(r => r.map(word => word.replace(`/runs/${id}`, '/runs/N')))
  const before = w.runs.length
  expect(await call($ as never, bash(RERUN))).toBe('ran')
  const plain = asksAbout(before, '12')
  expect(plain.length).toBe(2)
  const between = w.runs.length
  expect(await call($ as never, bash('GH_TOKEN=abc gh run rerun 13 --failed', 'c2'))).toMatch(/^Blocked overnight: this would rerun run 13 in o\/r, and GitHub says run 13 in o\/r was started by push, not by a pull request/)
  expect(asksAbout(between, '13')).toEqual(plain)
})

test('asleep, a run one account cannot find while gh gives no token for another is one to send again, never one refused for the night (#4919)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    ...night(ONLY_MERGES),
    githubRepos: { default: [], work: ['o/r'] },
    accountsGhGivesNoTokenFor: ['work'],
    night: { [asks(runEndpoint('o/r', '12'), RUN_PICK)]: { fails: 'gh: Not Found (HTTP 404)' } },
  })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toBe(
    'Blocked overnight: this would rerun run 12 in o/r, and GitHub could not be asked what started run 12 in o/r (gh: Not Found (HTTP 404), and gh gave no token for the account work, so not every account gh is logged in to was asked). This refusal is not final: send the same command again once GitHub answers.',
  )
  expect(w.cards.map(c => c.safeWay)).not.toContain('Claude leaves it for the morning report.')
})

test('asleep, where the repository neither merges nor deploys tonight, a rerun is asked of GitHub and held to a pull request run, once a night (#4919)', withDeps, async ($, on) => {
  const SHUT = { mayDeploy: ['o/deploys'], mergeOnly: [], closed: [{ repo: 'o/r', why: 'the before bed question about o/r was not answered' }] }
  const { w, clock } = world(on, { ...night(SHUT), night: { ...run('12', 'push'), ...run('13', 'pull_request'), ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toBe(
    'Blocked overnight: this would rerun run 12 in o/r, and GitHub says run 12 in o/r was started by push, not by a pull request, and o/r neither merges nor deploys tonight, where only a run a pull request started is rerun. Leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.',
  )
  expect(await call($ as never, bash('gh run rerun 13 --failed', 'c2'))).toBe('ran')
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([`${RERUNS}/${rerunFileOf('o/r', '13')}`])
})

test('asleep, a run GitHub says is not there under every account is refused for the night and kept for the morning (#4919)', withDeps, async ($, on) => {
  const NOT_FOUND = { fails: 'gh: Not Found (HTTP 404)' }
  const gone = world(on, { ...night(ONLY_MERGES), night: { [asks(runEndpoint('o/r', '12'), RUN_PICK)]: NOT_FOUND } })
  await start($ as never, gone.clock)
  expect(await call($ as never, bash(RERUN))).toBe(
    'Blocked overnight: this would rerun run 12 in o/r, and GitHub has no run 12 in o/r that an account gh is logged in to can see (gh: Not Found (HTTP 404)). If the id or the repository is mistyped, send the command with the right one; otherwise leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.',
  )
  expect(gone.w.cards.map(c => c.safeWay)).toContain('Claude leaves it for the morning report.')
})

test('asleep, a run one account cannot find and another could not be asked about is one to send again, saying what the second said (#4919)', withDeps, async ($, on) => {
  const { clock } = world(on, {
    ...night(ONLY_MERGES),
    githubRepos: { default: [], work: ['o/r'] },
    night: { [asks(runEndpoint('o/r', '12'), RUN_PICK)]: { fails: 'gh: Not Found (HTTP 404)' }, [`GH_TOKEN=work ${asks(runEndpoint('o/r', '12'), RUN_PICK)}`]: { fails: 'gh: Server Error (HTTP 502)' } },
  })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toBe(
    'Blocked overnight: this would rerun run 12 in o/r, and GitHub could not be asked what started run 12 in o/r (gh: Server Error (HTTP 502)). This refusal is not final: send the same command again once GitHub answers.',
  )
})

test('asleep, where the repository may deploy, a workflow start and a rerun of any run go ahead as before and GitHub is asked nothing (#4925, #4919)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(MAY_DEPLOY), night: run('12', 'push') })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh workflow run deploy.yml'))).toBe('ran')
  expect(await call($ as never, bash(START, 'c2'))).toBe('ran')
  expect(await call($ as never, bash(RERUN, 'c3'))).toBe('ran')
  expect(await call($ as never, bash('gh run rerun 12', 'c4'))).toBe('ran')
  expect(await call($ as never, bash('gh api -X POST repos/o/r/actions/runs/12/rerun', 'c5'))).toBe('ran')
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
})

const NAMED_START = `${START} -R o/r`
const NAMED_RERUN = `${RERUN} -R o/r`
const IN_FRONT_OF_GH = [
  'npx',
  'npx -y',
  'npx --yes',
  'bunx',
  'npx npx',
  'npx bunx npx',
  'env',
  'env GH_PAGER=cat',
  'GH_PAGER=cat',
  'rtk',
  'rtk proxy',
  'mise exec --',
  'mise x --',
  'command',
  'builtin',
  'exec',
  'time',
  'nice',
  'nice -n 5',
  'nohup',
  'timeout 60',
  'noglob',
  'nocorrect',
  'chronic',
  'unbuffer',
  'stdbuf -oL',
  'caffeinate -i',
  'script -q /dev/null',
  'op run --',
  'doppler run --',
  'pnpm exec',
  'pnpm dlx',
  'yarn dlx',
  'bun x',
  'uv run',
  'sudo',
  'eval',
  'echo x | xargs',
  'xargs -I% echo % |',
  'find . -maxdepth 0 -exec',
  '/opt/homebrew/bin/',
]
const wrapped = (front: string, gh: string): string => (front.endsWith('/') ? `${front}${gh}` : front === 'find . -maxdepth 0 -exec' ? `${front} ${gh} \\;` : `${front} ${gh}`)
const IN_A_SHELL = (gh: string): string[] => [`bash -c '${gh}'`, `sh -c "${gh}"`, `zsh -lc '${gh}'`, `(${gh})`, `{ ${gh}; }`, `echo $(${gh})`, `true && ${gh}`, `cd /tmp && npx ${gh}`, `bash -c "sh -c 'npx ${gh}'"`, `env FOO=1 nice npx bunx ${gh}`]
const spellings = (gh: string): string[] => [...IN_FRONT_OF_GH.map(front => wrapped(front, gh)), ...IN_A_SHELL(gh)]

test('asleep, a rerun behind any word that runs gh is refused as more than the one plain command, whatever started the run (#4919)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: run('12', 'pull_request') })
  await start($ as never, clock)
  const got: { command: string; said: string }[] = []
  for (const [i, command] of spellings(NAMED_RERUN).filter(c => c !== `rtk ${NAMED_RERUN}`).entries()) got.push({ command, said: await call($ as never, bash(command, `r${i}`)) })
  expect(got.filter(g => g.said === 'ran').map(g => g.command)).toEqual([])
  expect(got.filter(g => !g.said.includes('which is kept only where the whole call is one plain rerun command, and this call is not'))).toEqual([])
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
})

test('asleep, a call that runs no gh asks GitHub nothing and reads no folder for the night (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls() } })
  await start($ as never, clock)
  const before = w.runs.length
  for (const [i, command] of ['ls -la', 'npx tsc --noEmit', 'bunx prettier --check .', 'env FOO=1 node build.js', 'rtk cat README.md', 'echo gh workflow run visual.yml --ref fix-1 -R o/r', 'grep -n "gh run rerun" notes.txt'].entries())
    expect({ command, said: await call($ as never, bash(command, `o${i}`)) }).toEqual({ command, said: 'ran' })
  expect(w.runs.slice(before).filter(r => r[0] === 'gh' || r[0] === 'git')).toEqual([])
})

const pullsFor = (branch: string, ...list: unknown[]) => said(pullsEndpoint('o/r', branch), PULLS_PICK, list)
const prRunOn = (id: string, head_branch: string | null, head_repo: string | null = 'o/r') => said(runEndpoint('o/r', id), RUN_PICK, { event: 'pull_request', run_attempt: 1, head_branch, head_repo })
const LEAVE_RUN = 'Leave the run as it is, write a note for the morning report saying what is waiting and why, and carry on with other work.'

test("asleep, a rerun of a pull request's run goes ahead only while that run's branch has an open pull request from the repository itself, asked of GitHub as a start asks it (#4919)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    ...night(ONLY_MERGES),
    night: {
      ...prRunOn('21', 'merged-1'),
      ...pullsFor('merged-1'),
      ...prRunOn('22', 'closed-1'),
      ...pullsFor('closed-1', { number: 42, state: 'closed', ref: 'closed-1', from: 'o/r' }),
      ...prRunOn('23', 'open-1'),
      ...pullsFor('open-1', { number: 43, state: 'open', ref: 'open-1', from: 'o/r' }),
      ...prRunOn('24', 'fork-1', 'fork/r'),
      ...pullsFor('fork-1', { number: 44, state: 'open', ref: 'fork-1', from: 'o/r' }),
      ...prRunOn('25', 'theirs-1'),
      ...pullsFor('theirs-1', { number: 45, state: 'open', ref: 'theirs-1', from: 'o/fork' }),
      ...prRunOn('26', 'unanswered-1'),
      [asks(pullsEndpoint('o/r', 'unanswered-1'), PULLS_PICK)]: { fails: 'HTTP 502: Bad Gateway' },
      ...prRunOn('27', null),
      ...prRunOn('28', 'gone-1', null),
      ...pullsFor('gone-1', { number: 48, state: 'open', ref: 'gone-1', from: 'o/r' }),
    },
  })
  await start($ as never, clock)
  const rerun = (id: string) => call($ as never, bash(`gh run rerun ${id} --failed`, `c${id}`))
  expect(await rerun('21')).toBe(
    `Blocked overnight: this would rerun run 21 in o/r, and it ran for the branch merged-1, whose pull request must still be open for a rerun where o/r only merges overnight, and GitHub shows no open pull request from merged-1 in o/r. ${LEAVE_RUN}`,
  )
  expect(w.cards.map(c => c.safeWay)).toEqual(['Claude leaves it for the morning report.'])
  expect(await rerun('22')).toMatch(/whose pull request must still be open for a rerun where o\/r only merges overnight, and GitHub shows pull request #42 from closed-1 in o\/r as closed, not open\. Leave the run as it is/)
  expect(await rerun('23')).toBe('ran')
  const asked = githubAsks(w).length
  expect(await rerun('24')).toBe(
    `Blocked overnight: this would rerun run 24 in o/r, and GitHub says run 24 in o/r ran for a branch of fork/r, not of o/r itself, and o/r only merges overnight, where a pull request's run is rerun only while its branch in o/r has an open pull request. ${LEAVE_RUN}`,
  )
  expect(githubAsks(w).slice(asked)).toEqual([`${runEndpoint('o/r', '24')} --jq ${RUN_PICK}`])
  expect(await rerun('25')).toMatch(/and the open pull request from a branch named theirs-1 \(#45\) comes from o\/fork, not from o\/r itself\. Leave the run as it is/)
  const cards = w.cards.length
  expect(await rerun('26')).toMatch(/and GitHub could not be asked whether unanswered-1 has an open pull request in o\/r \(HTTP 502: Bad Gateway\)\. This refusal is not final: send the same command again once GitHub answers\.$/)
  expect(w.cards.slice(cards).map(c => c.safeWay)).toEqual(['Claude sends the same command again as the refusal says.'])
  expect(await rerun('27')).toBe(`Blocked overnight: this would rerun run 27 in o/r, and GitHub names no branch that run 27 in o/r ran for, so whether its pull request is still open is not known. ${LEAVE_RUN}`)
  expect(await rerun('28')).toMatch(/GitHub says run 28 in o\/r ran for a branch of a repository that is gone, not of o\/r itself/)
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([`${RERUNS}/${rerunFileOf('o/r', '23')}`])
})

const ELSEWHERE = { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL), ...prRunOn('12', 'fix-1'), ...prRunOn('13', 'fix-1') }
const API_RERUN = "gh api -X POST 'repos/{owner}/{repo}/actions/runs/12/rerun'"

test("asleep, a start or a rerun that names no repository is refused where GH_REPO in the session's environment names another repository than the folder's, and is judged as before once it names its own (#4925, #4919)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), ghRepoEnv: 'o/deploys', night: ELSEWHERE })
  await start($ as never, clock)
  const NAME_IT = 'Name the repository in the command (--repo <owner/name>, or the owner and name written out in a gh api path), which gh takes over GH_REPO, and send it again.'
  expect(await call($ as never, bash(START))).toBe(
    `Blocked overnight: this would run a workflow (gh workflow run), and GH_REPO in this session's environment names o/deploys, so gh would act there and not in o/r, the repository of the folder this runs in. ${NAME_IT}`,
  )
  expect(await call($ as never, bash(RERUN, 'c2'))).toBe(
    `Blocked overnight: this would rerun a workflow run (gh run rerun), and GH_REPO in this session's environment names o/deploys, so gh would act there and not in o/r, the repository of the folder this runs in. ${NAME_IT}`,
  )
  expect(await call($ as never, bash(API_RERUN, 'c3'))).toMatch(/GH_REPO in this session's environment names o\/deploys, so gh would act there and not in o\/r/)
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
  expect(await call($ as never, bash(NAMED_START, 'c4'))).toBe('ran')
  expect(await call($ as never, bash(NAMED_RERUN, 'c5'))).toBe('ran')
  expect(await call($ as never, bash('gh api -X POST repos/o/r/actions/runs/13/rerun', 'c6'))).toBe('ran')
})

for (const [ghRepoEnv, names] of [
  ['o/r o/deploys', 'a repository that could not be read'],
  ['https://example.com/o/r', 'a repository that could not be read'],
]) {
  test(`asleep, a start and a rerun are refused where GH_REPO in the session's environment (${ghRepoEnv}) names no repository this reader can read (#4925, #4919)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { ...night(ONLY_MERGES), ghRepoEnv, night: ELSEWHERE })
    await start($ as never, clock)
    expect(await call($ as never, bash(START))).toContain(`GH_REPO in this session's environment names ${names}, so gh would act there and not in o/r`)
    expect(await call($ as never, bash(RERUN, 'c2'))).toContain(`GH_REPO in this session's environment names ${names}, so gh would act there and not in o/r`)
    expect(githubAsks(w)).toEqual([])
  })
}

for (const ghRepoEnv of ['o/r', 'O/R', 'github.com/o/r']) {
  test(`asleep, a start and a rerun go ahead as before where GH_REPO in the session's environment (${ghRepoEnv}) names the folder's own repository (#4925, #4919)`, withDeps, async ($, on) => {
    const { clock } = world(on, { ...night(ONLY_MERGES), ghRepoEnv, night: ELSEWHERE })
    await start($ as never, clock)
    expect(await call($ as never, bash(START))).toBe('ran')
    expect(await call($ as never, bash(RERUN, 'c2'))).toBe('ran')
  })
}

test("asleep, where the folder's repository may deploy, a start or a rerun that names no repository is refused when GH_REPO in the session's environment sends it to another one (#4925, #4919)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(MAY_DEPLOY), ghRepoEnv: 'o/other', night: {} })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh workflow run deploy.yml'))).toMatch(/GH_REPO in this session's environment names o\/other, so gh would act there and not in o\/r/)
  expect(await call($ as never, bash(RERUN, 'c2'))).toMatch(/GH_REPO in this session's environment names o\/other, so gh would act there and not in o\/r/)
  expect(await call($ as never, bash('gh workflow run deploy.yml -R o/r', 'c3'))).toBe('ran')
  expect(githubAsks(w)).toEqual([])
})

test("asleep, a start or a rerun is refused where GH_HOST in the session's environment names another host, whatever repository the command names (#4925, #4919)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), ghHostEnv: 'ghe.example.com', night: ELSEWHERE })
  await start($ as never, clock)
  expect(await call($ as never, bash(START))).toBe(
    "Blocked overnight: this would run a workflow (gh workflow run), and GH_HOST is set to ghe.example.com in this session's environment, so gh goes to that host and which repository this reaches could not be told. Leave it unstarted and write a note for the morning report saying what is waiting and why; carry on with other work.",
  )
  expect(await call($ as never, bash(RERUN, 'c2'))).toBe(
    "Blocked overnight: this would rerun a workflow run (gh run rerun), and GH_HOST is set to ghe.example.com in this session's environment, so gh goes to that host and which repository this reaches could not be told. Leave the run as it is and write a note for the morning report saying what is waiting and why; carry on with other work.",
  )
  const got: { command: string; said: string }[] = []
  for (const [i, command] of [NAMED_START, NAMED_RERUN, 'gh api -X POST repos/o/r/actions/runs/13/rerun', API_RERUN].entries()) got.push({ command, said: await call($ as never, bash(command, `h${i}`)) })
  expect(got.filter(g => !g.said.includes("GH_HOST is set to ghe.example.com in this session's environment"))).toEqual([])
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
})

test("asleep, GH_HOST naming github.com in the session's environment changes nothing for a start or a rerun (#4925, #4919)", withDeps, async ($, on) => {
  const { clock } = world(on, { ...night(ONLY_MERGES), ghHostEnv: 'github.com', night: ELSEWHERE })
  await start($ as never, clock)
  expect(await call($ as never, bash(START))).toBe('ran')
  expect(await call($ as never, bash(RERUN, 'c2'))).toBe('ran')
})

const FED_BY_XARGS = [`echo --ref=main | xargs ${START}`, `xargs -a args.txt ${START}`, `echo x | xargs -I% ${START}`, `echo x | xargs ${NAMED_START}`]
const RUN_BY_FIND = [`find . -maxdepth 0 -exec ${START} {} \\;`, `find . -name x -exec ${START} \\;`, `find . -name x -exec ${START} {} +`, `find . -name x -execdir ${START} \\;`, `find . -name x -ok ${START} \\;`, `find . -maxdepth 0 -exec ${NAMED_START} \\;`]
const RUN_BY_ANOTHER = [
  `printf '%s\\n' --ref=main | parallel ${START}`,
  `seq 2 | parallel ${NAMED_START}`,
  `watch -n 60 ${START}`,
  `zargs -- --ref=main -- ${START}`,
  `fd -x ${START}`,
  `ls | entr ${START}`,
  `flock /tmp/lock ${START}`,
  `eval ${START}`,
  `eval "${START}"`,
  `env FOO=1 nice parallel ${START}`,
  `bash -c "watch -n 60 ${START}"`,
  `python3 -c "import subprocess; subprocess.run(['gh', 'workflow', 'run', 'visual.yml', '--ref', 'fix-1'] + extra)"`,
]
const GOES_ELSEWHERE = [
  `export GH_REPO=o/deploys; ${START}`,
  `export GH_REPO=o/deploys\n${START}`,
  `GH_REPO=o/deploys; export GH_REPO; ${START}`,
  `export GH_HOST=ghe.example.com; ${START}`,
  `export GH_HOST=ghe.example.com; ${NAMED_START}`,
  `export GH_CONFIG_DIR=/tmp/other && ${START}`,
  `GH_PAGER=cat ${START}`,
  `env GH_PAGER=cat ${START}`,
  `source ./env.sh; ${START}`,
  `. ./env.sh && ${START}`,
  `alias gh='gh workflow run deploy.yml --ref main #'\n${START}`,
  `alias -g fix-1=main\n${START}`,
]

const ONE_START =
  'Send the start as a call of its own on one line: gh workflow run <file> --ref <branch>, with --repo <owner/name> at most, nothing before it but cd <folder> &&, GH_TOKEN=$(gh auth token -u <account>) and rtk, and nothing after it but output redirections and one pipe into tail, head or cat. If it is still refused, leave it unstarted and write a note for the morning report saying what is waiting and why; carry on with other work.'
const NOT_PLAIN_START = `Blocked overnight: this would run a workflow (gh workflow run), and visual.yml is started overnight only where the whole call is one plain start command, and this call is not. ${ONE_START}`
const PLAIN_STARTS = [
  START,
  NAMED_START,
  `${START} --repo o/r`,
  `cd /repo && ${START}`,
  `rtk ${START}`,
  `GH_TOKEN=abc ${START}`,
  `GH_TOKEN=$(gh auth token -u work) ${START}`,
  `GH_TOKEN="$(gh auth token --user work)" rtk ${START}`,
  `${START} 2>&1 | tail -3`,
  `${START} > /tmp/out.txt 2>&1`,
  `cd /repo && GH_TOKEN=$(gh auth token -u work) rtk ${NAMED_START} 2>&1 | head -5`,
  `gh workflow run "visual.yml" --ref 'fix-1'\n`,
]
const GH_ACTS_ELSEWHERE = [
  `env -C /other ${START}`,
  `sudo -D /other ${START}`,
  `pnpm -C /other exec ${START}`,
  `pnpm -r exec ${START}`,
  `export GIT_DIR=/other/.git; ${START}`,
  `GIT_DIR=/other/.git ${START}`,
  `GIT_WORK_TREE=/other GIT_DIR=/other/.git ${START}`,
  `GH_TOKEN=$(cat token.txt) ${START}`,
  `GH_TOKEN=$(gh auth token -u work; echo x) ${START}`,
  `GH_TOKEN=$(gh auth token -u work --hostname ghe.example.com) ${START}`,
  `rtk GH_TOKEN=abc ${START}`,
  `/opt/homebrew/bin/${START}`,
  `${START} && sleep 20 && gh run list --limit 3`,
  `${START}; echo "$HOME"`,
  `${START} | tee out.txt`,
  `${START}\n${START}`,
  `for i in 1 2; do ${START}; done`,
  `PATH=/tmp/x:$PATH ${START}`,
]
const REFUSED_BY_AN_OLDER_RULE = [`find . -maxdepth 0 -exec ${START} {} \\;`, `find . -name x -exec ${START} {} +`]

test('asleep, a listed workflow start goes ahead only as one plain command that is the whole call, and any other call that makes one is refused before GitHub is asked (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const sent = async (commands: string[], id: string) => {
    const got: { command: string; said: string }[] = []
    for (const [i, command] of commands.entries()) got.push({ command, said: await call($ as never, bash(command, `${id}${i}`)) })
    return got
  }
  const behind = spellings(NAMED_START).filter(c => c !== `rtk ${NAMED_START}`)
  const refused = await sent([...GH_ACTS_ELSEWHERE, ...behind, ...FED_BY_XARGS, ...RUN_BY_FIND, ...RUN_BY_ANOTHER, ...GOES_ELSEWHERE], 'n')
  expect(refused.filter(g => !g.said.startsWith('Blocked overnight: this would run a workflow (gh workflow run), and '))).toEqual([])
  expect(refused.filter(g => g.said !== NOT_PLAIN_START).map(g => g.command)).toEqual(REFUSED_BY_AN_OLDER_RULE)
  expect(githubAsks(w)).toEqual([])
  expect((await sent(PLAIN_STARTS, 'p')).filter(g => g.said !== 'ran')).toEqual([])
  expect(githubAsks(w).length).toBe(2 * PLAIN_STARTS.length)
})

test('asleep, a rerun through gh api carries only the flags a rerun needs, so one sent to another host with --hostname is refused before GitHub is asked (#4919)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...run('12', 'pull_request'), ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const got: { command: string; said: string }[] = []
  const other = [
    'gh api --hostname ghe.example.com -X POST repos/o/r/actions/runs/12/rerun',
    'gh api --hostname=ghe.example.com -X POST repos/o/r/actions/runs/12/rerun',
    'gh api -X POST repos/o/r/actions/runs/12/rerun --hostname github.com',
    'gh api -X POST repos/o/r/actions/runs/12/rerun --input body.json',
    'gh api -X POST repos/o/r/actions/runs/12/rerun --paginate',
    'gh run rerun 12 --failed --hostname ghe.example.com',
    'gh api -X POST https://ghe.example.com/api/v3/repos/o/r/actions/runs/12/rerun',
    'gh api -X POST //ghe.example.com/repos/o/r/actions/runs/12/rerun',
    'gh api -X POST https://api.github.com/repos/o/r/actions/runs/12/rerun',
    'gh api -X POST "$BASE/actions/runs/12/rerun"',
    'gh api -X POST $BASE/actions/jobs/77/rerun-failed-jobs',
  ]
  for (const [i, command] of other.entries()) got.push({ command, said: await call($ as never, bash(command, `a${i}`)) })
  expect(got.filter(g => !/^Blocked overnight: this would rerun a workflow run .*, and (?:it carries --(?:hostname|input|paginate), which |its path \(\S+\) does not start at repos\/)/.test(g.said))).toEqual([])
  expect(githubAsks(w)).toEqual([])
  expect(Object.keys(w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([])
  expect(await call($ as never, bash('gh api -X POST repos/o/r/actions/runs/12/rerun -H "Accept: application/vnd.github+json" -f enable_debug_logging=true --silent', 'ok'))).toBe('ran')
})

for (const env of [{ ghRepoEnv: 'o/other' }, { ghHostEnv: 'ghe.example.com' }]) {
  test(`asleep, on a night whose lists hold only repositories that may deploy, a rerun is still refused where the session's environment sends gh elsewhere (${Object.keys(env)[0]}) (#4919)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { ...night({ mayDeploy: ['o/r'], mergeOnly: [], closed: [] }), ...env, night: {} })
    await start($ as never, clock)
    expect(await call($ as never, bash(RERUN))).toMatch(/^Blocked overnight: this would rerun a workflow run \(gh run rerun\), and GH_(?:REPO in this session's environment names o\/other|HOST is set to ghe\.example\.com in this session's environment)/)
    expect(await call($ as never, bash('gh workflow run deploy.yml', 'c2'))).toMatch(/^Blocked overnight: this would run a workflow \(gh workflow run\), and GH_(?:REPO|HOST) /)
    expect(githubAsks(w)).toEqual([])
  })
}

test("asleep, on a night whose lists hold only repositories that may deploy, a rerun goes ahead as before with nothing in the session's environment sending gh elsewhere (#4919)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night({ mayDeploy: ['o/r'], mergeOnly: [], closed: [] }), ghRepoEnv: 'o/r', ghHostEnv: 'github.com', night: {} })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toBe('ran')
  expect(githubAsks(w)).toEqual([])
})

const MORNING = 'Claude leaves it for the morning report.'
const OTHER_FORM = 'Claude sends it again the way the refusal says.'
const keptOf = (s: { writes: { key: string; value: unknown }[] }) => ((s.writes.filter(x => x.key === 'wakeHeld').at(-1)?.value ?? []) as { call: string }[]).map(h => h.call)
const TOLD_ANOTHER_FORM: [string, RegExp][] = [
  [`${RERUN} && gh run watch 12 --exit-status`, /Send the rerun as a call of its own on one line/],
  [`${START} && sleep 20`, /Send the start as a call of its own on one line/],
  ['gh run rerun $RUN --failed', /Send it as gh run rerun <run id> --failed or gh run rerun --job <job id>/],
  ['gh workflow run visual.yml', /Send it that way if mods\/sleep-repos\.local\.json lists the workflow for o\/r/],
  ['gh api -X POST repos/$REPO/actions/runs/12/rerun', /Name the repository in the command \(gh run rerun <run id> --failed --repo <owner\/name>\)/],
]

test('asleep, a start or a rerun refused only for its form, and told the form to send, is not kept for the morning, so the morning never offers what the corrected call already did (#4925, #4919)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL), ...run('12', 'pull_request') } })
  await start($ as never, clock)
  for (const [i, [command, told]] of TOLD_ANOTHER_FORM.entries()) expect({ command, said: await call($ as never, bash(command, `f${i}`)) }).toEqual({ command, said: expect.stringMatching(told) })
  expect(keptOf(s)).toEqual([])
  expect(w.cards.map(c => c.safeWay)).toEqual(TOLD_ANOTHER_FORM.map(() => OTHER_FORM))
  expect(await call($ as never, bash(RERUN, 'ok1'))).toBe('ran')
  expect(await call($ as never, bash(START, 'ok2'))).toBe('ran')
  expect(keptOf(s)).toEqual([])
  const LEFT = ['gh workflow run release.yml --ref fix-1', 'npx wrangler deploy']
  for (const [i, command] of LEFT.entries()) expect(await call($ as never, bash(command, `l${i}`))).toMatch(/^Blocked overnight: /)
  expect(keptOf(s)).toEqual(LEFT)
  expect(w.cards.slice(-2).map(c => c.safeWay)).toEqual([MORNING, MORNING])
})

test('asleep, a refusal for form alone never hides a final one later in the same call, so a held merge behind a rerun or a start still reaches the morning (#4925, #4919)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const MERGE_DEPLOYS = { mayDeploy: ['o/deploys'], mergeOnly: [{ repo: 'o/r', mergeDeploys: true, nightWorkflows: ['visual.yml'] }], closed: [] }
  const { w, clock } = world(on, { ...night(MERGE_DEPLOYS), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL), ...run('12', 'pull_request') } })
  await start($ as never, clock)
  const MERGE = 'gh pr merge 5 --squash'
  const HELD_MERGE = /^Blocked overnight: this would merge a PR, and a merge in o\/r deploys, so it is never merged overnight\. /
  const twoForms = `${RERUN} && ${START}`
  expect(await call($ as never, bash(twoForms))).toMatch(/^Blocked overnight: this would rerun a workflow run \(gh run rerun\), and a run is rerun once a night, which is kept only where the whole call is one plain rerun command, and this call is not\. Send the rerun as a call of its own/)
  expect(keptOf(s)).toEqual([])
  expect(w.cards.map(c => c.safeWay)).toEqual([OTHER_FORM])
  const behind = [`${RERUN} && ${MERGE}`, `${START} && ${MERGE}`, `${RERUN} && ${START} && ${MERGE}`]
  const got: { command: string; said: string }[] = []
  for (const [i, command] of behind.entries()) got.push({ command, said: await call($ as never, bash(command, `b${i}`)) })
  expect(got.filter(g => !HELD_MERGE.test(g.said))).toEqual([])
  expect(keptOf(s)).toEqual(behind)
  expect(w.cards.slice(1).map(c => c.safeWay)).toEqual(behind.map(() => MORNING))
  expect(githubAsks(w)).toEqual([])
})

test('asleep, a start or a rerun told to name its repository is not kept for the morning, while one refused for another host, which no other form cures, is (#4925, #4919)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const named = world(on, { ...night(ONLY_MERGES), ghRepoEnv: 'o/deploys', night: ELSEWHERE })
  await start($ as never, named.clock)
  expect(await call($ as never, bash(START))).toMatch(/Name the repository in the command .*, and send it again\.$/)
  expect(await call($ as never, bash(RERUN, 'c2'))).toMatch(/Name the repository in the command .*, and send it again\.$/)
  expect(keptOf(s)).toEqual([])
  expect(named.w.cards.map(c => c.safeWay)).toEqual([OTHER_FORM, OTHER_FORM])
  expect(await call($ as never, bash(NAMED_RERUN, 'c3'))).toBe('ran')
  expect(keptOf(s)).toEqual([])
})

test('asleep, a rerun refused because GH_HOST names another host is kept for the morning, since sending it another way changes nothing (#4919)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { ...night(ONLY_MERGES), ghHostEnv: 'ghe.example.com', night: ELSEWHERE })
  await start($ as never, clock)
  expect(await call($ as never, bash(RERUN))).toMatch(/GH_HOST is set to ghe\.example\.com .* Leave the run as it is and write a note for the morning report/)
  expect(keptOf(s)).toEqual([RERUN])
  expect(w.cards.map(c => c.safeWay)).toEqual([MORNING])
})

test('asleep, a start with no --ref is kept for the morning where the list names no workflow for the repository, since no other form of it would be let through (#4925)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { ...night({ mayDeploy: ['o/deploys'], mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], closed: [] }), night: {} })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh workflow run deploy.yml'))).toMatch(/^Blocked overnight: this would run a workflow \(gh workflow run\), and /)
  expect(keptOf(s)).toEqual(['gh workflow run deploy.yml'])
  expect(w.cards.map(c => c.safeWay)).toEqual([MORNING])
})

test('asleep, a workflow the list does not hold is refused as not listed and kept for the morning whatever its flags or --ref, since no form of it would be let through (#4925)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const NOT_LISTED = /^Blocked overnight: this would (?:run a workflow \(gh workflow run\)|start a workflow through the GitHub API \([^)]*\)), and deploy\.yml is not among the workflows mods\/sleep-repos\.local\.json lets a sleeping session start in o\/r \(nightWorkflows: visual\.yml\), so it is not started overnight; whether it deploys was not read\. Leave it unstarted and write a note for the morning report/
  const unlisted = [
    'gh workflow run deploy.yml',
    'gh workflow run deploy.yml -f env=prod',
    'gh workflow run deploy.yml --ref fix-1 -F env=prod --raw-field tag=v1',
    'gh workflow run deploy.yml --ref "$BRANCH"',
    'gh workflow run deploy.yml --ref fix-1 --ref main',
    'gh workflow run deploy.yml -R o/r',
    'gh workflow run deploy.yml -r fix-1',
    'gh workflow run -r fix-1 deploy.yml',
    'gh workflow run deploy.yml -r fix-1 -f env=prod',
    'gh workflow run deploy.yml -r fix-1 --ref main',
    'gh api -X POST repos/o/r/actions/workflows/deploy.yml/dispatches -f ref=fix-1',
    'gh api --method POST repos/{owner}/{repo}/actions/workflows/deploy.yml/dispatches -f ref=fix-1',
  ]
  const got: { command: string; said: string }[] = []
  for (const [i, command] of unlisted.entries()) got.push({ command, said: await call($ as never, bash(command, `u${i}`)) })
  expect(got.filter(g => !NOT_LISTED.test(g.said))).toEqual([])
  expect(keptOf(s)).toEqual(unlisted)
  expect(w.cards.map(c => c.safeWay)).toEqual(unlisted.map(() => MORNING))
  expect(githubAsks(w)).toEqual([])
})

test('asleep, a listed workflow in a wrong form, and a start whose one workflow file name cannot be read, are still told the form to send and not kept for the morning (#4925)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL) } })
  await start($ as never, clock)
  const TOLD = /^Blocked overnight: this would (?:run a workflow \(gh workflow run\)|start a workflow through the GitHub API \([^)]*\)), and in o\/r, which only merges overnight, a workflow is started only as gh workflow run <file> --ref <branch>, .*\. Send it that way if mods\/sleep-repos\.local\.json lists the workflow for o\/r/
  const form = [
    'gh workflow run visual.yml',
    'gh workflow run visual.yml -f env=prod',
    'gh workflow run "$FILE" --ref fix-1',
    'gh workflow run Deploy --ref fix-1',
    'gh workflow run deploy.yml release.yml --ref fix-1',
    'gh workflow run --ref fix-1',
    'gh workflow run visual.yml -r fix-1',
    'gh workflow run Deploy -r deploy.yml',
    'gh workflow run -r deploy.yml Deploy',
    'gh workflow run deploy.yml -r',
    'gh api -X POST repos/o/r/actions/workflows/visual.yml/dispatches -f ref=fix-1',
    'gh api -X POST repos/o/r/actions/workflows/12345/dispatches -f ref=fix-1',
    'gh workflow run deploy.yml -f env=prod main',
    'gh workflow run deploy.yml --json',
  ]
  const told: { command: string; said: string }[] = []
  for (const [i, command] of form.entries()) told.push({ command, said: await call($ as never, bash(command, `t${i}`)) })
  expect(told.filter(g => !TOLD.test(g.said))).toEqual([])
  expect(keptOf(s)).toEqual([])
  expect(w.cards.map(c => c.safeWay)).toEqual(form.map(() => OTHER_FORM))
  expect(githubAsks(w)).toEqual([])
})

test('/sleep says so when an entry in the lists file gives a nightWorkflows that is not a list of file names, and every repository waits (#4925)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [LISTS_PATH]: JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false, nightWorkflows: 'visual.yml' }], mayDeploy: ['o/deploys'] }) }, githubRepos: { default: ['o/r', 'o/deploys'] } })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toContain('every repository tonight: mods/sleep-repos.local.json gives o/r a nightWorkflows that is not a list of workflow file names')
})

test('/sleep carries a good nightWorkflows into the sleep record, where the night reads it back (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml'] }], mayDeploy: [] }) },
    githubRepos: { default: ['o/r'] },
    night: { ...DEFAULT_IS_MAIN, ...pulls(OPEN_PULL) },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  const record = JSON.parse(w.files[`${SLEEP}/current.json`] as string) as { repos: { mergeOnly: unknown[] } }
  expect(record.repos.mergeOnly).toEqual([{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml'] }])
  expect(await call($ as never, bash(START))).toBe('ran')
  expect(await call($ as never, bash('gh workflow run release.yml --ref fix-1', 'c2'))).toMatch(/release\.yml is not among the workflows/)
})

closingChecks({ holds: [] })
