import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { goalQuestion, NO_GOAL } from '../hooks/bedtime.ts'
import { asleepRecord, closingChecks, command, CURRENT, type Opts, type Session, start, withDeps, world } from './engine-harness.tsx'

const PROCESSES = `${'/Users'}/x/.claude/sessions`
const LISTS_PATH = `${'/Users'}/x/.claude/mods/sleep-repos.local.json`
const LISTED = `${JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/other', mergeDeploys: false }], mayDeploy: [] }, null, 2)}\n`

const recordOf = (w: { files: Record<string, string> }) => JSON.parse(w.files[CURRENT] as string) as Record<string, unknown>
const textOf = (r: unknown) => (r as { text: string }).text
const interactive = (sessionId: string): Session => ({ sessionId, repoRoot: '/other', extra: { 'scope-modes': { isInteractive: true } } })
const parkedWindow = (sessionId: string) => ({ [`${PROCESSES}/7546.json`]: JSON.stringify({ pid: 7546, sessionId, kind: 'interactive', status: 'idle', parkedJobId: '3f804254' }) })
const twoRepos = (o: Opts): Opts => ({
  origins: { '/other': 'git@github.com:o/other.git' },
  githubRepos: { default: ['o/r', 'o/other'] },
  ...o,
  files: { [LISTS_PATH]: LISTED, ...o.files },
})

test('/sleep never asks for the goal of a window that only shows a session resumed from the background', withDeps, async ($, on) => {
  const shown = { [`${PROCESSES}/97148.json`]: JSON.stringify({ pid: 97148, sessionId: 'shown', kind: 'bg', status: 'busy', jobId: '6861bc97' }) }
  const { w, clock } = world(on, twoRepos({ open: [interactive('front'), interactive('shown')], goals: { front: null, shown: 'Close #39' }, files: { ...parkedWindow('front'), ...shown } }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(recordOf(w).workers).toEqual(['s1', 'shown'])
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7', shown: 'Close #39' })
  expect(textOf(r)).toContain('Enrolled to work overnight: this session and 1 other. Left out: 1 window that only shows a session resumed from the background. The session it shows is counted as its own.')
})

test('/sleep never leaves out the session it was typed in, whatever its process file says', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED, ...parkedWindow('s1') } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(recordOf(w).workers).toEqual(['s1'])
  expect(textOf(r)).not.toContain('Left out')
})

test('when the process files cannot be read, /sleep asks about every session as before, and says so', withDeps, async ($, on) => {
  const question = goalQuestion('the session in o/other')
  const { w, clock } = world(on, twoRepos({ open: [interactive('front')], goals: { front: null }, files: parkedWindow('front'), listFails: [PROCESSES], issueAnswers: { [question]: NO_GOAL } }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([question])
  expect(recordOf(w).workers).toEqual(['s1', 'front'])
  expect(textOf(r)).toMatch(/ A window that only shows another session may be counted too, because Claude Code's process files could not all be read: .*\/\.claude\/sessions \(.*EACCES.*\)\./)
})

test('at wake, a window that only shows another session is not counted as open, and one recorded as a worker is not called closed', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [interactive('s2'), interactive('front')], files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2', 'front'] }), ...parkedWindow('front') } })
  await start($ as never, clock)
  const r = textOf(await command($ as never, 'wake'))
  expect(r).toContain('the other open session switches to home within a minute.')
  expect(r).toContain('The other open session puts to you within a minute')
  expect(r).not.toContain('closed since')
  expect(w.files[CURRENT]).toBeUndefined()
})

closingChecks({ holds: ['bedtime'], ownAsksOver: 0 })
