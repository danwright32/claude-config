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
const run = (id: string, event: string, run_attempt = 1) => said(runEndpoint('o/r', id), RUN_PICK, { event, run_attempt })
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
  const first = world(on, { ...night(ONLY_MERGES), night: run('12', 'pull_request') })
  await start($ as never, first.clock)
  expect(await call($ as never, bash(RERUN))).toBe('ran')
  expect(githubAsks(first.w)).toEqual([`${runEndpoint('o/r', '12')} --jq ${RUN_PICK}`])
  const kept = `${RERUNS}/${rerunFileOf('o/r', '12')}`
  expect(JSON.parse(first.w.files[kept] as string)).toMatchObject({ v: 1, repo: 'o/r', run: '12', attempt: 1, session: 's1' })
  expect(Object.keys(first.w.files).filter(f => f.startsWith(`${RERUNS}/`))).toEqual([kept])
})

test('asleep, a second rerun of one run, after GitHub shows a later attempt, is refused and kept for the morning (#4919)', withDeps, async ($, on) => {
  const kept = { [`${RERUNS}/${rerunFileOf('o/r', '12')}`]: JSON.stringify({ v: 1, repo: 'o/r', run: '12', attempt: 1, at: 1, session: 's7' }) }
  const base = night(ONLY_MERGES)
  const { w, clock } = world(on, { files: { ...base.files, ...kept }, night: { ...run('12', 'pull_request', 2), ...said(jobEndpoint('o/r', '77'), JOB_PICK, { run_id: 12 }) } })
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
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: run('12', 'pull_request') })
  await start($ as never, clock)
  const ONE =
    'Send the rerun as a call of its own on one line: gh run rerun <run id> --failed, or gh api with its path and flags as plain words, with nothing before it but cd <folder> && and rtk, and nothing after it but output redirections and one pipe into tail, head or cat.'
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
  const { w, clock } = world(on, { ...night(SHUT), night: { ...run('12', 'push'), ...run('13', 'pull_request') } })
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

test('asleep, a listed workflow start behind any word that runs gh is asked of GitHub like a plain one, and refused when GitHub shows no open pull request (#4925)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, ...pulls() } })
  await start($ as never, clock)
  const got: { command: string; said: string }[] = []
  for (const [i, command] of spellings(NAMED_START).entries()) got.push({ command, said: await call($ as never, bash(command, `s${i}`)) })
  expect(got.filter(g => g.said === 'ran').map(g => g.command)).toEqual([])
  expect(got.filter(g => !g.said.includes('GitHub shows no open pull request from fix-1 in o/r'))).toEqual([])
})

test('asleep, a listed workflow start behind any word that runs gh is refused as one to send again when GitHub could not be asked (#4925)', withDeps, async ($, on) => {
  const { clock } = world(on, { ...night(ONLY_MERGES), night: { ...DEFAULT_IS_MAIN, [asks(pullsEndpoint('o/r', 'fix-1'), PULLS_PICK)]: { fails: 'HTTP 502: Bad Gateway' } } })
  await start($ as never, clock)
  const got: { command: string; said: string }[] = []
  for (const [i, command] of spellings(NAMED_START).entries()) got.push({ command, said: await call($ as never, bash(command, `s${i}`)) })
  expect(got.filter(g => g.said === 'ran').map(g => g.command)).toEqual([])
  expect(got.filter(g => !g.said.includes('GitHub could not be asked whether fix-1 has an open pull request in o/r (HTTP 502: Bad Gateway)'))).toEqual([])
})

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
