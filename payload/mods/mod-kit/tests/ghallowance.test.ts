import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { allowanceCall, allowanceLib, allowanceRun, allowanceStop, allowanceWarning, throughAllowance, viaAllowance } from '../hooks/ghallowance.ts'

// The mods' way onto the GitHub allowance floor, hooks/lib/gh-allowance.sh: a mod runs the library's
// call mode with its run's id, and reads the library's stop line back. hooks/test-gh-allowance.sh
// section 13 drives this same file against the real library; these hold the shapes it builds and reads.
const LIB = allowanceLib(`${'/Users'}/x`)
const STOP = 'STOPPED FOR THE GITHUB ALLOWANCE: the core allowance has 300 of 5000 left this hour. This call was not made.'

test('the library is the installed hooks copy under the home folder', () => {
  expect(LIB).toBe(`${'/Users'}/x/.claude/hooks/lib/gh-allowance.sh`)
})

test("a read is the library's call mode, carrying the run's id, and its gh words read back", () => {
  const a = allowanceRun(LIB, 'wake check', 1_000)
  expect(a.run).toMatch(/^wake_check\.1000\.[a-z0-9]+$/)
  const argv = viaAllowance(a, ['api', 'user', '--jq', '.login'])
  expect(argv).toEqual(['env', `GHA_RUN=${a.run}`, 'GH_ALLOWANCE_RETRIES=0', 'GH_ALLOWANCE_WAIT=0', 'bash', LIB, 'call', 'api', 'user', '--jq', '.login'])
  expect(allowanceCall(argv)).toEqual({ words: ['api', 'user', '--jq', '.login'], run: a.run })
})

test("a mod's read is never tried again nor waited on by the library, whatever the mod inherited", () => {
  // A hook bounds each read with its own timeout, which kills bash but not the sleep or gh under it,
  // so the library's retries (2, 8 and 32 s, or a Retry-After up to 300 s) and its wait for the reset
  // would only be cut short. The settings are in the command, so an inherited one cannot win.
  const argv = viaAllowance(allowanceRun(LIB, 'r', 1), ['api', 'x'])
  expect(argv.slice(0, argv.indexOf('bash')).filter(w => w.startsWith('GH_ALLOWANCE_'))).toEqual(['GH_ALLOWANCE_RETRIES=0', 'GH_ALLOWANCE_WAIT=0'])
})

test('two runs started at the same moment get ids of their own, so one never takes up the other\'s stop', () => {
  expect(allowanceRun(LIB, 'r', 5).run).not.toBe(allowanceRun(LIB, 'r', 5).run)
})

test('any other command is no allowance call', () => {
  expect(allowanceCall(['gh', 'api', 'user'])).toBeNull()
  expect(allowanceCall(['env', 'X=1', 'bash', LIB, 'call'])).toBeNull()
  expect(allowanceCall(['bash', LIB, 'call', 'api'])).toBeNull()
})

test("a stop is the library's exit and its line; anything else is not one", () => {
  expect(allowanceStop({ exitCode: 75, stderr: `gh: something\n${STOP}\n` })).toBe(STOP)
  expect(allowanceStop({ exitCode: 75, stderr: 'gh exited 75 on its own' })).toBeNull()
  expect(allowanceStop({ exitCode: 0, stderr: STOP })).toBeNull()
  expect(allowanceStop({ exitCode: 1, stderr: 'gh: Not Found (HTTP 404)' })).toBeNull()
})

test("the warning that the floor was not kept is the library's own line, never gh's nor another notice", () => {
  const warn = 'gh-allowance: no allowance header was read from gh\'s log of `gh api x` (GH_DEBUG=api). Said once a run.'
  expect(allowanceWarning(`gh: Not Found (HTTP 404)\n${warn}\n`)).toBe(warn)
  expect(allowanceWarning('gh-allowance: GitHub answered HTTP 502 to `gh api x` on each of 4 tries\n')).toBeNull()
  expect(allowanceWarning('gh: Not Found (HTTP 404)\n')).toBeNull()
})

test("a runner through the floor sends gh's reads through the library, leaves gh's own accounts and every other program as they are, and shows a refused read by the floor's line", async () => {
  const a = allowanceRun(LIB, 'r', 1)
  const seen: string[][] = []
  const notice = 'gh-allowance: GitHub answered HTTP 502 to `gh api x`; trying again in 2s (try 2 of 4).'
  const raw = async (argv: string[], env?: Record<string, string>) => {
    seen.push([...argv, ...(env ? [`with ${Object.keys(env).join(',')}`] : [])])
    return allowanceCall(argv) && argv.includes('refused') ? { exitCode: 75, stdout: '', stderr: `${notice}\n${STOP}\n` } : { exitCode: 0, stdout: 'ok', stderr: '' }
  }
  const run = throughAllowance(a, raw)
  await run(['gh', 'pr', 'list', '--repo', 'o/r'], { GH_TOKEN: 't' })
  await run(['gh', 'auth', 'token', '-u', 'dan'])
  await run(['git', 'status'])
  const held = await run(['gh', 'api', 'refused'])
  expect(seen).toEqual([
    [...viaAllowance(a, ['pr', 'list', '--repo', 'o/r']), 'with GH_TOKEN'],
    ['gh', 'auth', 'token', '-u', 'dan'],
    ['git', 'status'],
    viaAllowance(a, ['api', 'refused']),
  ])
  expect(held).toEqual({ exitCode: 75, stdout: '', stderr: STOP })
})
