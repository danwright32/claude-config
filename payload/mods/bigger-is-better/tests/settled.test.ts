import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CLOSED_KEEP_MS, KEEP_DAYS, UNBUILT_BIGGER_PICK_KEEP_DAYS } from '../hooks/settled.ts'
import { TWO } from './fixtures.ts'
import { APP, KIT, T0, answered, ask, handed, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const DAY = 24 * 60 * 60 * 1000
const HOUR = 60 * 60 * 1000
const FILE = `${APP}/src/report.ts`
const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const DISPATCH = 'mcp__bigger-is-better__dispatch'
const URGENT = 'mcp__bigger-is-better__urgent'
const BILLING = '/w/billing'
const BROKEN = 'Sign in fails for every agent since the 2 PM deploy.'
const iso = (ms: number) => new Date(ms).toISOString()

const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], branch = '12-faster-report', issues = [12]) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(branch, issues)
  await start($, w)
  return w
}
const again = async ($: T$, w: TW, session: string) => {
  w.tctl.session = session
  await start($, w)
}
const elsewhere = async ($: T$, w: TW, session: string) => {
  w.tctl.session = session
  await $.session.start({ cwd: BILLING, surface: 'cli', isInteractive: true } as never)
  await w.clock.settle()
}
const open = (...ids: string[]) => ids.map((sessionId, i) => ({ pid: 500 + i, sessionId, cwd: APP, procStart: 'Tue Dec  1 09:00:00 2026', version: '2.1.320', kind: 'interactive', entrypoint: 'cli', name: 'Report work' }))
const keys = (w: TW, prefix: string) => Object.keys(w.store).filter(k => k.startsWith(prefix)).sort()
const swept = (w: TW) => w.events().filter(l => l.kind === 'swept')
const archived = (w: TW) => w.archive().map(l => String(l.key))
const result = (id: string, over: object = {}) => ({
  v: 1, offer: id, subject: `${APP}@7-old-report`, main: APP, shown: '7-old-report in app', at: iso(T0), session: 's1', headless: false,
  kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds', number: 2, unit: 'seconds', direction: 'lower' },
  label: 'measured', verdict: 'met', shipped: false, basis: 'timed over 20 loads', measured: { text: 'it loads in 1.8 seconds', number: 1.8 }, ...over,
})

test('#5555: an offer of a session that has closed is moved out a day after it is first seen closed, an offer of a session still open stays, and the closed session resumed is told no offer is stored and gets no pass', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.sessions = open('s1', 's2')
  await answered($, w, 'o1', TWO, 'As asked')
  const picker = handed(await offer($, TWO, 'p1'))
  await again($, w, 's2')
  await answered($, w, 'o2', TWO, 'As asked')
  w.ctl.sessions = open('s2', 's3')
  await w.clock.advance(2 * DAY)
  await again($, w, 's3')
  expect(keys(w, 'offer:')).toEqual(['offer:o1', 'offer:o2', 'offer:p1'])
  expect(w.archive()).toEqual([])
  w.ctl.sessions = open('s2', 's4')
  await w.clock.advance(CLOSED_KEEP_MS + HOUR)
  await again($, w, 's4')
  expect(keys(w, 'offer:')).toEqual(['offer:o2'])
  expect(archived(w).filter(k => k.startsWith('offer:')).sort()).toEqual(['offer:o1', 'offer:p1'])
  expect(swept(w).at(-1)).toMatchObject({ mode: 'start', offers: 2, short: false })
  w.tctl.session = 's1'
  const claim = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(claim.deny).toContain('No offer is stored under o1. Make the offer with mcp__bigger-is-better__offer and ask Dan first.')
  w.ctl.answer = 'Bigger (Recommended)'
  const late = await ask($, picker)
  expect(late.deny).toContain('No offer is stored under p1')
  expect(w.kept('pass:')).toEqual([])
  expect(keys(w, 'offer:')).toEqual(['offer:o2'])
})

test('#5555: where the sessions open on the Mac cannot be read, one of their records does not read, or the list does not name the session clearing out (an empty list, a list of other sessions), no session is taken for closed and every offer waits out its days', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.sessions = open('s1')
  await answered($, w, 'o1', TWO, 'As asked')
  const untrusted: (() => void)[] = [
    () => {
      w.ctl.sessions = undefined
      w.ctl.sessionsFail = 'ls: sessions: Permission denied'
    },
    () => {
      w.ctl.sessionsFail = undefined
      w.ctl.sessions = ['{"pid":'] as unknown[]
    },
    () => {
      w.ctl.sessions = []
    },
    () => {
      w.ctl.sessions = open('another')
    },
  ]
  await w.clock.advance(2 * DAY)
  for (const [i, list] of untrusted.entries()) {
    list()
    await again($, w, `a${i}`)
    await w.clock.advance(CLOSED_KEEP_MS + HOUR)
    await again($, w, `b${i}`)
    await w.clock.advance(CLOSED_KEEP_MS + HOUR)
    expect([i, keys(w, 'offer:')]).toEqual([i, ['offer:o1']])
  }
  expect(w.archive()).toEqual([])
  w.ctl.sessions = open('c1')
  await again($, w, 'c1')
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  await w.clock.advance(CLOSED_KEEP_MS + HOUR)
  await again($, w, 'c1')
  expect(keys(w, 'offer:')).toEqual([])
  expect(archived(w)).toContain('offer:o1')
})

test('#5555: the swept line says whether the list of open sessions was believed and, where it was not, why: it could not be read (with the error kept), one of its records did not read, or it did not name the session clearing out', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  const cases: { list: () => void; said: Record<string, unknown> }[] = [
    {
      list: () => {
        w.ctl.sessionsFail = 'ls: sessions: Permission denied'
      },
      said: { openSessions: 'not-read', openSessionsError: 'the records of the sessions open here could not be read: ls: sessions: Permission denied' },
    },
    {
      list: () => {
        w.ctl.sessionsFail = undefined
        w.ctl.sessions = ['{"pid":'] as unknown[]
      },
      said: { openSessions: 'a-record-unread' },
    },
    {
      list: () => {
        w.ctl.sessions = open('another')
      },
      said: { openSessions: 'this-session-not-listed' },
    },
    {
      list: () => {
        w.ctl.sessions = open('a3')
      },
      said: { openSessions: 'believed' },
    },
  ]
  for (const [i, c] of cases.entries()) {
    c.list()
    await w.clock.advance(2 * DAY)
    await again($, w, `a${i}`)
    const line = swept(w).at(-1) as Record<string, unknown>
    expect([i, line.openSessions, line.openSessionsError]).toEqual([i, c.said.openSessions, c.said.openSessionsError])
  }
  expect(swept(w)).toHaveLength(cases.length)
})

test('#5555: a session seen closed that has touched a record since is closed only from the clearing out that next finds it closed, so what it made after it was resumed is not moved out a day after it was first seen closed', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.sessions = open('s1', 's2')
  await answered($, w, 'o1', TWO, 'As asked')
  w.ctl.sessions = open('s2')
  await w.clock.advance(2 * DAY)
  await again($, w, 's2')
  expect(Object.keys((w.store['sweep:settled'] as { closed: object }).closed)).toEqual(['s1'])
  await w.clock.advance(HOUR)
  w.tctl.session = 's1'
  w.ctl.sessions = open('s1', 's2')
  expect((await offer($, TWO, 'p2')).deny).toBeUndefined()
  await w.clock.advance(21 * HOUR)
  w.ctl.sessions = open('s2')
  await w.clock.advance(3 * HOUR)
  await again($, w, 's2')
  expect(keys(w, 'offer:')).toEqual(['offer:o1', 'offer:p2'])
  expect(w.archive()).toEqual([])
  await w.clock.advance(CLOSED_KEEP_MS + HOUR)
  await again($, w, 's2')
  expect(keys(w, 'offer:')).toEqual([])
})

test('#5555: a session that starts takes itself out of the sessions seen closed, though no clearing out is due, so a session resumed and quit again is closed only from the clearing out that next finds it closed', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.sessions = open('s1', 's2')
  await answered($, w, 'o1', TWO, 'As asked')
  w.ctl.sessions = open('s2')
  await w.clock.advance(2 * DAY)
  await again($, w, 's2')
  expect(Object.keys((w.store['sweep:settled'] as { closed: object }).closed)).toEqual(['s1'])
  await w.clock.advance(HOUR)
  w.ctl.sessions = open('s1', 's2')
  await again($, w, 's1')
  expect(swept(w)).toHaveLength(1)
  expect((w.store['sweep:settled'] as { closed: object }).closed).toEqual({})
  w.ctl.sessions = open('s2')
  await w.clock.advance(24 * HOUR)
  await again($, w, 's2')
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  expect(w.archive()).toEqual([])
  await w.clock.advance(CLOSED_KEEP_MS + HOUR)
  await again($, w, 's2')
  expect(keys(w, 'offer:')).toEqual([])
})

test('#5555: an offer whose result still waits on Dan is kept past its days, with the result, whatever sessions have closed, while one whose result was met goes', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  w.store['result:o1'] = result('o1', { verdict: 'short', question: 'q1', measured: { text: 'it loads in 2.6 seconds', number: 2.6 } })
  w.store['result:o2'] = result('o2')
  w.trees[BILLING] = onBranch('main', [], { main: BILLING })
  await w.clock.advance((KEEP_DAYS + 2) * DAY)
  await elsewhere($, w, 's2')
  await w.clock.advance(2 * DAY)
  await elsewhere($, w, 's3')
  expect(keys(w, 'owed:')).toEqual([])
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  expect(keys(w, 'result:')).toEqual(['result:o1'])
  expect(archived(w)).toEqual(['result:o2', 'offer:o2'])
})

test('#5555: a pass that ended under a pick of the bigger version stays past its days, with its offer, until the result of the pick is settled', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  const [passKey] = keys(w, 'pass:')
  w.store[passKey as string] = { ...(w.store[passKey as string] as object), ended: { at: iso(T0 + HOUR), why: 'merged', pr: 34 } }
  const claimed = w.store['claimed:o1'] as { jobs: object[] }
  w.store['claimed:o1'] = { ...claimed, jobs: claimed.jobs.map(j => ({ ...j, ended: { at: iso(T0 + HOUR), pr: 34 } })) }
  w.trees[BILLING] = onBranch('main', [], { main: BILLING })
  await w.clock.advance((KEEP_DAYS + 2) * DAY)
  await elsewhere($, w, 's2')
  expect(swept(w)).toHaveLength(1)
  expect(keys(w, 'pass:')).toEqual([passKey])
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  expect(w.archive()).toEqual([])
  w.store['result:o1'] = result('o1', { subject: `${APP}@12-faster-report`, shown: '12-faster-report in app' })
  await w.clock.advance(DAY + HOUR)
  await elsewhere($, w, 's3')
  expect(keys(w, 'pass:')).toEqual([])
  expect(keys(w, 'offer:')).toEqual([])
  expect(archived(w).map(k => k.split(':')[0])).toEqual(['pass', 'claimed', 'result', 'offer'])
})

test('#5555: an offer a dispatch names is kept while the dispatch is, though the offer itself is past its days and its result is settled', KIT, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('main', [])
  w.trees[`${APP}/.claude/worktrees/agent-a1`] = onBranch('worktree-agent-a1', [], { gitdir: `${APP}/.git/worktrees/agent-a1` })
  w.ctl.sessions = open('s1')
  await start($, w)
  await answered($, w, 'o1')
  w.store['result:o1'] = result('o1')
  await w.clock.advance((KEEP_DAYS - 1) * DAY)
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })).deny).toBeUndefined()
  await w.clock.advance(3 * DAY)
  await again($, w, 's2')
  expect(keys(w, 'dispatch:')).toHaveLength(1)
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  expect(keys(w, 'result:')).toEqual(['result:o1'])
  expect(w.archive()).toEqual([])
  await w.clock.advance(KEEP_DAYS * DAY)
  await again($, w, 's3')
  expect(keys(w, 'offer:')).toEqual([])
  expect(archived(w).map(k => k.split(':')[0])).toEqual(['result', 'dispatch', 'offer'])
})

test('#5555: an ended pass an urgent patch still waits on is kept past its days, so a start in its repository can still make the deeper fix due', KIT, async ($, on) => {
  const w = await app($, on, 'hotfix-signin', [])
  w.trees[BILLING] = onBranch('main', [], { main: BILLING })
  expect((await tool($, URGENT, { broken: BROKEN, path: FILE })).deny).toBeUndefined()
  const [passKey] = keys(w, 'pass:')
  const [owedKey] = keys(w, 'owed:')
  w.store[passKey as string] = { ...(w.store[passKey as string] as object), ended: { at: iso(T0 + HOUR), why: 'merged', pr: 31 } }
  await w.clock.advance((KEEP_DAYS + 2) * DAY)
  await elsewhere($, w, 's2')
  expect(swept(w)).toHaveLength(1)
  expect(keys(w, 'pass:')).toEqual([passKey])
  expect((w.store[owedKey as string] as { due?: unknown }).due).toBeUndefined()
  await w.clock.advance(HOUR)
  await again($, w, 's3')
  expect((w.store[owedKey as string] as { due?: { by?: string } }).due).toMatchObject({ by: 'merged' })
})

test('#5555: a record another write changes after it was judged settled stays as that write left it, with no archive line, and a clearing out another open session has under way is left to that session until its lease is half an hour old', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await answered($, w, 'o2', TWO, 'As asked')
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  const theirs = { ...(w.store['offer:o1'] as object), note: 'changed since it was judged' }
  w.tctl.raceAtRead = { key: 'offer:o1', value: theirs }
  w.store['sweep:settled'] = { v: 1, closed: {}, began: iso(w.clock.now() - 60_000), by: 'other' }
  w.ctl.sessions = open('s2', 's3', 'other')
  await again($, w, 's2')
  expect(swept(w)).toEqual([])
  expect(keys(w, 'offer:')).toEqual(['offer:o1', 'offer:o2'])
  await w.clock.advance(31 * 60_000)
  await again($, w, 's3')
  expect(w.store['offer:o1']).toEqual(theirs)
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  expect(archived(w)).toEqual(['offer:o2'])
  expect(swept(w).at(-1)).toMatchObject({ offers: 1, raced: 1, short: false })
})

test('#5555: a lease on the clearing out left by a session that is no longer open is taken at once, and one whose holder cannot be checked, because the list of open sessions does not name this session, is left', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.store['sweep:settled'] = { v: 1, closed: {}, began: iso(w.clock.now() - 60_000), by: 'quit' }
  w.ctl.sessions = open('another')
  await again($, w, 's2')
  expect(swept(w)).toEqual([])
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  w.ctl.sessions = open('s2')
  await again($, w, 's2')
  expect(keys(w, 'offer:')).toEqual([])
  expect(swept(w).at(-1)).toMatchObject({ mode: 'start', offers: 1, short: false })
  expect(Object.keys(w.store['sweep:settled'] as object).sort()).toEqual(['closed', 'gone', 'v'])
})

test('#5555: a lease whose holder began a moment after this run, having written its lease first, is left to that session and never taken as free, while one dated further ahead than a lease lasts is taken', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.store['sweep:settled'] = { v: 1, closed: {}, gone: {}, began: iso(w.clock.now() + 2_000), by: 'other' }
  w.ctl.sessions = open('s2', 'other')
  await again($, w, 's2')
  expect(swept(w)).toEqual([])
  expect(keys(w, 'offer:')).toEqual(['offer:o1'])
  expect(w.archive()).toEqual([])
  w.store['sweep:settled'] = { v: 1, closed: {}, gone: {}, began: iso(w.clock.now() + 31 * 60_000), by: 'other' }
  await again($, w, 's2')
  expect(archived(w)).toEqual(['offer:o1'])
  expect(swept(w).at(-1)).toMatchObject({ mode: 'start', offers: 1, short: false })
})

test('#5555: a clearing out that ran past its lease leaves the lease another session has taken since as that session wrote it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  const theirs = { v: 1, closed: {}, gone: {}, began: iso(w.clock.now() + 60_000), by: 'other' }
  w.tctl.raceAtRead = { key: 'offer:o1', value: theirs, landsAt: 'sweep:settled' }
  await again($, w, 's2')
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(archived(w)).toEqual(['offer:o1'])
  expect(w.store['sweep:settled']).toEqual(theirs)
})

test('#5555: a write that finds the store full while another open session is clearing it out is told that session began moving records out and when, never that this one is moving them, and one that finds the lease of a session since quit clears the store out itself and lands', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  oldOffers(w, 'seed', 12)
  await w.clock.advance(KEEP_DAYS * DAY - HOUR)
  await again($, w, 's2')
  await w.clock.advance(2 * HOUR)
  w.store['sweep:settled'] = { v: 1, closed: {}, gone: {}, began: iso(w.clock.now() - 2 * 60_000), by: 'other' }
  w.ctl.storeLimit = JSON.stringify(w.store).length + 500
  w.ctl.sessions = open('s2', 'other')
  const refused = await offer($, TWO, 'new')
  expect(said(refused)).toContain('its store is full: this write would bring it to ')
  expect(said(refused)).toContain('Another session began moving finished records out to its archive file 2 minutes ago: send this again in a few minutes')
  expect(said(refused)).not.toContain('It is moving')
  expect(w.archive()).toEqual([])
  w.ctl.sessions = open('s2')
  expect((await offer($, TWO, 'new')).deny).toBeUndefined()
  expect(archived(w).filter(k => k.startsWith('offer:'))).toHaveLength(13)
})

test('#5555: a record beside a result that does not read holds every answered question, since it may name one whose answer it has not yet been given', KIT, async ($, on) => {
  const w = await app($, on, 'hotfix-signin', [])
  w.trees[BILLING] = onBranch('main', [], { main: BILLING })
  expect((await tool($, URGENT, { broken: BROKEN, path: FILE })).deny).toBeUndefined()
  const [owedKey] = keys(w, 'owed:') as [string]
  w.store[owedKey] = { ...(w.store[owedKey] as object), answer: { at: iso(w.clock.now()), session: 's1', chose: 'patch' } }
  w.store['resultAsked:o9'] = { v: 999 }
  await w.clock.advance(2 * DAY)
  await elsewhere($, w, 's2')
  expect(swept(w).at(-1)).toMatchObject({ unread: 1, owed: 0 })
  expect(keys(w, 'owed:')).toEqual([owedKey])
  delete w.store['resultAsked:o9']
  await w.clock.advance(DAY + HOUR)
  await elsewhere($, w, 's3')
  expect(keys(w, 'owed:')).toEqual([])
  expect(archived(w)).toContain(owedKey)
})

test('#5555: the record of a worktree built on no branch is moved out only once its folder has been seen gone for KEEP_DAYS on end, so a folder that was only out of sight for a while keeps the record that refuses a push from it', KIT, async ($, on) => {
  const w = await app($, on)
  const root = '/Volumes/work/app-agent-a1'
  const built = 'built-on-no-branch:0a1b2c'
  w.store[built] = { v: 1, root, made: 5 }
  const firstSeenGone = () => Object.keys((w.store['sweep:settled'] as { gone: object }).gone)
  await w.clock.advance(HOUR)
  await again($, w, 's2')
  expect(swept(w)).toHaveLength(1)
  expect(keys(w, 'built-on-no-branch:')).toEqual([built])
  expect(firstSeenGone()).toEqual([built])
  w.tctl.outside = [root]
  await w.clock.advance((KEEP_DAYS - 1) * DAY)
  await again($, w, 's2')
  expect(firstSeenGone()).toEqual([])
  w.tctl.outside = []
  await w.clock.advance(2 * DAY)
  await again($, w, 's2')
  expect(keys(w, 'built-on-no-branch:')).toEqual([built])
  expect(firstSeenGone()).toEqual([built])
  await w.clock.advance(KEEP_DAYS * DAY + HOUR)
  await again($, w, 's2')
  expect(keys(w, 'built-on-no-branch:')).toEqual([])
  expect(archived(w)).toEqual([built])
  expect(firstSeenGone()).toEqual([])
})

test('#5555: a pick of the bigger version that nothing was ever claimed under and that has no result is moved out to the archive UNBUILT_BIGGER_PICK_KEEP_DAYS after Dan picked it and counted in the line of the clearing out, while one with a job claimed under it stays', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'unbuilt')
  await answered($, w, 'building')
  expect((await tool($, CLAIM, { offer: 'building', path: FILE })).deny).toBeUndefined()
  w.trees[BILLING] = onBranch('main', [], { main: BILLING })
  expect(UNBUILT_BIGGER_PICK_KEEP_DAYS).toBe(90)
  await w.clock.advance((UNBUILT_BIGGER_PICK_KEEP_DAYS - 1) * DAY)
  await elsewhere($, w, 's2')
  expect(swept(w).at(-1)).toMatchObject({ offers: 0, unbuiltPicks: 0, short: false })
  expect(keys(w, 'offer:')).toEqual(['offer:building', 'offer:unbuilt'])
  await w.clock.advance(2 * DAY)
  await elsewhere($, w, 's3')
  expect(keys(w, 'offer:')).toEqual(['offer:building'])
  expect(archived(w)).toEqual(['offer:unbuilt'])
  expect(swept(w).at(-1)).toMatchObject({ offers: 1, unbuiltPicks: 1, short: false })
})

test('#5555: the daily pruning of the archive keeps for good the line of a pass that had ended, so a seeding years on still finds it, and drops a line as old of a pass that had not ended and of an offer', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  const line = (key: string, value: object) => `${JSON.stringify({ v: 1, kind: 'archived', at: iso(T0 - 800 * DAY), session: 's0', headless: false, key, value })}\n`
  w.appended[`${w.dir}/archive.jsonl`] = line('pass:0a1b2c', { subject: `${APP}@7-old-report`, ended: { at: iso(T0 - 801 * DAY), why: 'merged', pr: 9 } }) + line('pass:ffee00', { subject: `${APP}@8-left-unused` }) + line('offer:old', { id: 'old' })
  await w.clock.advance(HOUR)
  await again($, w, 's2')
  expect(archived(w)).toEqual(['pass:0a1b2c'])
  expect(w.events().filter(l => l.kind === 'archive-pruned').at(-1)).toMatchObject({ lines: 2, keepDays: 365 })
})

const ancientOfferLine = () => `${JSON.stringify({ v: 1, kind: 'archived', at: iso(T0 - 800 * DAY), session: 's0', headless: false, key: 'offer:ancient', value: { id: 'ancient' } })}\n`
const pruned = (w: TW) => w.events().filter(l => l.kind === 'archive-pruned')

test('#5555: the daily pruning of the archive runs while the clearing out still holds its lease, so no other clearing out that holds a lease appends to the file as it is moved aside, and the lease is given up after it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  w.appended[`${w.dir}/archive.jsonl`] = ancientOfferLine()
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  const turnAtEachPruning: unknown[] = []
  w.ctl.onArchivePrune = () => turnAtEachPruning.push(structuredClone(w.store['sweep:settled']))
  await again($, w, 's2')
  expect(turnAtEachPruning).toEqual([{ v: 1, closed: {}, gone: {}, began: iso(w.clock.now()), by: 's2' }])
  expect(Object.keys(w.store['sweep:settled'] as object).sort()).toEqual(['closed', 'gone', 'v'])
  expect(archived(w)).toEqual(['offer:o1'])
  expect(swept(w).at(-1)).toMatchObject({ mode: 'start', offers: 1, short: false, archivePruned: 1 })
  expect(pruned(w).at(-1)).toMatchObject({ lines: 1, keepDays: 365 })
})

test('#5555: a clearing out that finds another session has taken its lease does not prune the archive file, and its swept line says the turn was not held', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  w.appended[`${w.dir}/archive.jsonl`] = ancientOfferLine()
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.tctl.raceAtRead = { key: 'offer:o1', value: { v: 1, closed: {}, gone: {}, began: iso(w.clock.now() + 60_000), by: 'other' }, landsAt: 'sweep:settled' }
  let prunings = 0
  w.ctl.onArchivePrune = () => {
    prunings += 1
  }
  await again($, w, 's2')
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(prunings).toBe(0)
  expect(archived(w)).toEqual(['offer:ancient', 'offer:o1'])
  expect(swept(w).at(-1)).toMatchObject({ mode: 'start', offers: 1, archivePruned: 'turn-not-held' })
  expect(pruned(w)).toEqual([])
})

test('#5555: a pruning of the archive file that fails is said as a failure of the guard, the clearing out still completes and gives up its lease, and no archive-pruned line is written', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  w.appended[`${w.dir}/archive.jsonl`] = ancientOfferLine()
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.ctl.archivePruneFails = 'mv: archive.jsonl: Permission denied'
  await again($, w, 's2')
  expect(keys(w, 'offer:')).toEqual([])
  expect(archived(w)).toEqual(['offer:ancient', 'offer:o1'])
  expect(swept(w).at(-1)).toMatchObject({ mode: 'start', offers: 1, short: false, archivePruned: 'failed' })
  expect(pruned(w)).toEqual([])
  expect(w.logs.filter(l => l.includes('could not prune its archive file (mv: archive.jsonl: Permission denied)'))).toHaveLength(1)
  expect(w.errors().at(-1)).toMatchObject({ doing: 'prune its archive file', error: 'mv: archive.jsonl: Permission denied' })
  expect(Object.keys(w.store['sweep:settled'] as object).sort()).toEqual(['closed', 'gone', 'v'])
})

test('#5555: a clearing out that a full store asked for is not the clearing out of the day, so the daily one still runs after it, prunes the archive file and writes its own swept line', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  oldOffers(w, 'seed', 12)
  w.appended[`${w.dir}/archive.jsonl`] = ancientOfferLine()
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.ctl.storeLimit = JSON.stringify(w.store).length + 500
  expect((await offer($, TWO, 'new')).deny).toBeUndefined()
  await w.clock.settle()
  expect(swept(w).map(l => [l.mode, l.short, l.archivePruned])).toEqual([['full', false, undefined], ['write', false, 1]])
  expect(archived(w)).not.toContain('offer:ancient')
  expect(pruned(w).at(-1)).toMatchObject({ lines: 1, keepDays: 365 })
})

const oldOffers = (w: TW, from: string, count: number, name = 'old') => {
  for (let i = 0; i < count; i++) w.store[`offer:${name}${i}`] = { ...(structuredClone(w.store[`offer:${from}`]) as object), id: `${name}${i}` }
}

test('#5555: a write the store refuses for size moves what is settled out to the archive and lands at the second try, and where nothing is settled the refusal says how full the store is', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  await answered($, w, 'big')
  oldOffers(w, 'seed', 12)
  await w.clock.advance(KEEP_DAYS * DAY - HOUR)
  await again($, w, 's2')
  expect(w.archive()).toEqual([])
  await w.clock.advance(2 * HOUR)
  const size = () => JSON.stringify(w.store).length
  w.ctl.storeLimit = size() + 500
  const made = await offer($, TWO, 'new')
  expect(made.deny).toBeUndefined()
  expect(keys(w, 'offer:')).toEqual(['offer:big', 'offer:new'])
  expect(archived(w).filter(k => k.startsWith('offer:'))).toHaveLength(13)
  const line = swept(w).at(-1) as { charsBefore: number; platformWould: number; writeChars: number; chars: number }
  expect(line).toMatchObject({ mode: 'full', offers: 13, short: false, limit: 4_194_304, platformLimit: w.ctl.storeLimit })
  expect(line.platformWould).toBeGreaterThan(w.ctl.storeLimit)
  expect(Math.abs(line.charsBefore + line.writeChars - line.platformWould)).toBeLessThan(200)
  expect(line.chars).toBeLessThan(line.charsBefore)
  expect(size()).toBeLessThan(w.ctl.storeLimit)
  w.ctl.storeLimit = size() + 500
  const before = structuredClone(w.store)
  const refused = await offer($, TWO, 'more')
  expect(said(refused)).toContain(`its store is full: this write would bring it to `)
  expect(said(refused)).toContain(`characters, and it can hold ${w.ctl.storeLimit.toLocaleString('en-US')}. Nothing in it is finished and could be moved out to make room, so tell Dan`)
  expect(w.store['offer:more']).toBeUndefined()
  expect(w.store['offer:big']).toEqual(before['offer:big'])
  expect(w.store['offer:new']).toEqual(before['offer:new'])
})

test('#5555: a clearing out of a full store that runs out of the time a tool call has says it is still moving records out, carries on after the call, and the same write sent again lands', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  oldOffers(w, 'seed', 60)
  await w.clock.advance(KEEP_DAYS * DAY - HOUR)
  await again($, w, 's2')
  await w.clock.advance(2 * HOUR)
  w.ctl.storeLimit = JSON.stringify(w.store).length + 500
  w.ctl.offerReadMs = 200
  const first = await offer($, TWO, 'new')
  w.ctl.offerReadMs = undefined
  expect(said(first)).toContain('It is moving finished records out to its archive file now, which can take a few minutes: send this again then')
  expect(w.store['offer:new']).toBeUndefined()
  await w.clock.settle()
  expect(swept(w).filter(l => l.mode !== 'start').map(l => [l.mode, l.short])).toEqual([['full', true], ['late', false]])
  expect(keys(w, 'offer:')).toEqual([])
  expect((await offer($, TWO, 'new')).deny).toBeUndefined()
  expect(keys(w, 'offer:')).toEqual(['offer:new'])
})

const withAPassLeftIdle = async ($: T$, on: Parameters<typeof treeWorld>[1], offers: number) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  await answered($, w, 'held')
  expect((await tool($, COVER, { offer: 'held', issues: [12], path: APP })).deny).toBeUndefined()
  oldOffers(w, 'seed', offers)
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.ctl.storeLimit = JSON.stringify(w.store).length + 500
  return w
}

test('#5555: the swept line of a clearing out a full store asked for counts the passes left idle, as the daily one does, and never writes a zero it did not count', KIT, async ($, on) => {
  const w = await withAPassLeftIdle($, on, 12)
  expect((await offer($, TWO, 'new')).deny).toBeUndefined()
  expect(swept(w).at(-1)).toMatchObject({ mode: 'full', short: false, idle: 1, unread: 0 })
})

test('#5555: a clearing out cut short before it judged the store leaves idle and unread off its swept line, since neither was counted, and the one that carries on after the call counts both', KIT, async ($, on) => {
  const w = await withAPassLeftIdle($, on, 60)
  w.ctl.offerReadMs = 200
  await offer($, TWO, 'new')
  w.ctl.offerReadMs = undefined
  await w.clock.settle()
  const lines = swept(w).filter(l => l.mode === 'full' || l.mode === 'late')
  expect(lines.map(l => [l.mode, l.short, 'idle' in l, l.idle, 'unread' in l, l.unread])).toEqual([
    ['full', true, false, undefined, false, undefined],
    ['late', false, true, 1, true, 0],
  ])
})

test('#5555: a clearing out begun with no room for its lease stops where another session takes the lease, and leaves that lease as it found it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  oldOffers(w, 'seed', 12)
  await w.clock.advance(KEEP_DAYS * DAY - HOUR)
  await again($, w, 's2')
  await w.clock.advance(2 * HOUR)
  w.ctl.storeLimit = JSON.stringify(w.store).length
  const theirs = { v: 1, closed: {}, began: iso(w.clock.now()), by: 'other' }
  w.tctl.raceAtRead = { key: 'sweep:settled', value: theirs, skip: 1 }
  await offer($, TWO, 'new')
  await w.clock.settle()
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(archived(w).filter(k => k.startsWith('offer:'))).toHaveLength(1)
  expect(w.store['sweep:settled']).toEqual(theirs)
  expect(swept(w).at(-1)).toMatchObject({ mode: 'full', offers: 1, short: true })
})

const fullOfOldOffers = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = await app($, on)
  await answered($, w, 'seed', TWO, 'As asked')
  oldOffers(w, 'seed', 12)
  await w.clock.advance(KEEP_DAYS * DAY - HOUR)
  await again($, w, 's2')
  await w.clock.advance(2 * HOUR)
  return w
}

test('#5555: a write that finds the store full where the archive file cannot be written is told the finished records could not be written there and stay in the store, never that they are moving out, and no clearing out carries on after the call', KIT, async ($, on) => {
  const w = await fullOfOldOffers($, on)
  w.ctl.storeLimit = JSON.stringify(w.store).length + 500
  w.ctl.appendFails.push('archive.jsonl')
  const refused = await offer($, TWO, 'new')
  expect(said(refused)).toContain('its store is full: this write would bring it to ')
  expect(said(refused)).toContain('It could not write finished records to its archive file, and they stay in its store until it can, so tell Dan')
  expect(said(refused)).not.toContain('moving finished records out')
  await w.clock.settle()
  expect(swept(w).filter(l => l.mode !== 'start').map(l => [l.mode, l.short, l.cutShortBy])).toEqual([['full', true, 'archive-not-written']])
  expect(keys(w, 'offer:')).toHaveLength(13)
  expect(w.archive()).toEqual([])
})

test('#5555: a write that finds the store full, clears it out with no room for a lease and then finds another session has taken the turn is told that session began moving records out, never that this one is moving them, and no clearing out carries on after the call', KIT, async ($, on) => {
  const w = await fullOfOldOffers($, on)
  const oneOffer = JSON.stringify({ 'offer:old0': w.store['offer:old0'] }).length
  w.ctl.storeLimit = JSON.stringify(w.store).length - oneOffer + 10
  w.tctl.raceAtRead = { key: 'sweep:settled', value: { v: 1, closed: {}, began: iso(w.clock.now()), by: 'other' }, skip: 1 }
  const refused = await offer($, TWO, 'new')
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(said(refused)).toContain('Another session began moving finished records out to its archive file just now: send this again in a few minutes')
  expect(said(refused)).not.toContain('It is moving')
  await w.clock.settle()
  expect(swept(w).filter(l => l.mode !== 'start').map(l => [l.mode, l.short, l.cutShortBy])).toEqual([['full', true, 'turn-taken']])
})

test('#5555: a write that finds the store full and loses the write of its lease to a change that is no lease (a session taking itself out of the sessions seen closed) reads the record again and takes the turn, and is never told another session began moving records out', KIT, async ($, on) => {
  const w = await fullOfOldOffers($, on)
  w.ctl.storeLimit = JSON.stringify(w.store).length + 500
  w.tctl.race = { key: 'sweep:settled', value: { v: 1, closed: {}, gone: {} } }
  const made = await offer($, TWO, 'new')
  expect(w.tctl.race).toBeUndefined()
  expect(made.deny).toBeUndefined()
  expect(archived(w).filter(k => k.startsWith('offer:'))).toHaveLength(13)
  expect(swept(w).at(-1)).toMatchObject({ mode: 'full', offers: 13, short: false })
})

test('#5555: a store filled past its limit with finished and unfinished work of many sessions comes back under the limit at the next write, and every hold, pass and open question is still in it, unchanged', KIT, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  w.trees[`${APP}/.claude/worktrees/agent-a1`] = onBranch('worktree-agent-a1', [], { gitdir: `${APP}/.git/worktrees/agent-a1` })
  w.trees[BILLING] = onBranch('hotfix-signin', [], { main: BILLING })
  w.ctl.sessions = open('s1')
  await start($, w)
  await answered($, w, 'seed', TWO, 'As asked')
  await answered($, w, 'done', TWO, 'As asked')
  expect((await tool($, COVER, { offer: 'done', issues: [31, 32, 33, 34, 35, 36], path: APP })).deny).toBeUndefined()
  for (const key of keys(w, 'pass:')) w.store[key] = { ...(w.store[key] as object), ended: { at: iso(T0 + HOUR), why: 'merged', pr: 40 } }
  await answered($, w, 'met')
  w.store['result:met'] = result('met')
  oldOffers(w, 'seed', 90)
  const finished = Object.keys(w.store).filter(k => !k.startsWith('sweep:') && k !== 'baseline:seeded' && k !== 'unguarded:said')
  await again($, w, 's0')
  for (let i = 0; i < 10; i++) expect((await offer($, TWO, `left${i}`)).deny).toBeUndefined()
  finished.push(...keys(w, 'offer:left'))

  await w.clock.advance(20 * DAY)
  w.ctl.sessions = open('s8', 's9')
  await again($, w, 's8')
  await w.clock.advance(CLOSED_KEEP_MS + HOUR)
  w.tctl.session = 's9'
  await start($, w)
  const settledAtStart = new Set(archived(w))
  await answered($, w, 'big')
  expect((await tool($, CLAIM, { offer: 'big', path: FILE })).deny).toBeUndefined()
  await answered($, w, 'short')
  w.store['result:short'] = result('short', { verdict: 'short', question: 'q-short', measured: { text: 'it loads in 2.6 seconds', number: 2.6 }, at: iso(w.clock.now()), session: 's9' })
  await answered($, w, 'sent')
  expect((await tool($, DISPATCH, { issue: 15, offer: 'sent', path: APP })).deny).toBeUndefined()
  const waiting = handed(await offer($, TWO, 'waiting'))
  expect((await tool($, URGENT, { broken: BROKEN, path: `${BILLING}/src/pay.ts` })).deny).toBeUndefined()
  const unfinished = Object.keys(w.store).filter(k => !finished.includes(k) && !k.startsWith('sweep:'))
  expect(unfinished.map(k => k.split(':')[0]).filter((p, i, all) => all.indexOf(p) === i).sort()).toEqual(expect.arrayContaining(['claimed', 'dispatch', 'offer', 'owed', 'pass', 'result']))
  const held = structuredClone(Object.fromEntries(unfinished.map(k => [k, w.store[k]])))

  expect(settledAtStart.size).toBeGreaterThan(90)
  for (const l of w.archive()) w.store[String(l.key)] = l.value
  w.appended[Object.keys(w.appended).find(f => f.endsWith('archive.jsonl')) as string] = ''
  const size = () => JSON.stringify(w.store).length
  const limit = Math.round(size() * 0.6)
  w.ctl.storeLimit = limit
  expect(size()).toBeGreaterThan(limit)

  const made = await offer($, TWO, 'next')
  expect(made.deny).toBeUndefined()
  expect(size()).toBeLessThan(limit)
  expect(swept(w).at(-1)).toMatchObject({ mode: 'full', short: false })
  for (const key of unfinished) expect([key, w.store[key]]).toEqual([key, held[key]])
  expect(archived(w).filter(k => unfinished.includes(k))).toEqual([])
  expect(archived(w).length).toBeGreaterThan(100)
  w.ctl.answer = 'Bigger (Recommended)'
  expect((await ask($, waiting)).deny).toBeUndefined()
  expect((await w.call($, 'Edit', { file_path: FILE, old_string: 'a', new_string: 'b' })).deny).toBeUndefined()
})

const began = (w: TW) => w.events().filter(l => l.kind === 'sweep-began')
const atTheFirstArchiveWrite = (w: TW, then: () => void) => {
  w.tctl.hangs = argv => {
    if (!argv.includes(`${w.dir}/archive.jsonl`)) return false
    w.tctl.hangs = undefined
    then()
    return false
  }
}
const oneOldOfferOfAClosedSession = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.ctl.sessions = open('s2', 'other')
  return w
}

test('#5716: the sessions seen closed are saved before the first record is moved, so a clearing out whose turn is taken over while it moves records leaves them to the session that took it', KIT, async ($, on) => {
  const w = await oneOldOfferOfAClosedSession($, on)
  let savedBeforeTheMove: unknown
  let takenOver: unknown
  atTheFirstArchiveWrite(w, () => {
    savedBeforeTheMove = structuredClone(w.store['sweep:settled'])
    takenOver = { ...(savedBeforeTheMove as object), began: iso(w.clock.now() + 60_000), by: 'other' }
    w.store['sweep:settled'] = structuredClone(takenOver)
  })
  const at = iso(w.clock.now())
  await again($, w, 's2')
  expect(savedBeforeTheMove).toEqual({ v: 1, closed: { s1: at }, gone: {}, began: at, by: 's2' })
  expect(archived(w)).toEqual(['offer:o1'])
  expect(w.store['sweep:settled']).toEqual(takenOver)
})

test('#5716: a clearing out whose turn was taken over before it saved the sessions it saw closed leaves the list of the session that took it as that session wrote it, whether that one is still at work or has finished', KIT, async ($, on) => {
  const w = await oneOldOfferOfAClosedSession($, on)
  const newer = { v: 1, closed: { s9: iso(w.clock.now() - HOUR) }, gone: {} }
  const atWork = { ...newer, began: iso(w.clock.now() + 60_000), by: 'other' }
  w.tctl.raceAtRead = { key: 'sweep:settled', value: atWork, skip: 1 }
  await again($, w, 's2')
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(archived(w)).toEqual(['offer:o1'])
  expect(w.store['sweep:settled']).toEqual(atWork)
  expect(swept(w).at(-1)).toMatchObject({ session: 's2', listsNotSaved: 'turn-taken' })
  await answered($, w, 'o3', TWO, 'As asked')
  w.store['sweep:settled'] = structuredClone(newer)
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.ctl.sessions = open('s4', 'other')
  w.tctl.raceAtRead = { key: 'sweep:settled', value: newer, skip: 2 }
  await again($, w, 's4')
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(archived(w)).toEqual(['offer:o1', 'offer:o3'])
  expect(w.store['sweep:settled']).toEqual(newer)
})

test('#5716: a clearing out begun with no room for its turn, which finds that another one has finished since and then takes the turn, keeps the list that other one saved', KIT, async ($, on) => {
  const w = await fullOfOldOffers($, on)
  w.ctl.storeLimit = JSON.stringify(w.store).length
  const newer = { v: 1, closed: { s9: iso(w.clock.now()) }, gone: {} }
  w.tctl.raceAtRead = { key: 'sweep:settled', value: newer, skip: 1 }
  await offer($, TWO, 'new')
  await w.clock.settle()
  expect(w.tctl.raceAtRead).toBeUndefined()
  expect(archived(w).filter(k => k.startsWith('offer:'))).toHaveLength(13)
  expect(w.store['sweep:settled']).toEqual(newer)
})

const roomForTheTurnAndNoMore = (w: TW, session: string) => {
  w.tctl.hangs = argv => {
    const settled = w.store['sweep:settled'] as { by?: string } | undefined
    if (!argv.includes(`${w.dir}/events.jsonl`) || settled?.by !== session) return false
    w.tctl.hangs = undefined
    w.ctl.storeLimit = JSON.stringify(w.store).length + 10
    return false
  }
}

test('#5716: where the store has room for the turn and not for the sessions seen closed, they are saved once the first record has left, so a clearing out overtaken at its next move leaves them to the session that took its turn', KIT, async ($, on) => {
  const w = await oneOldOfferOfAClosedSession($, on)
  oldOffers(w, 'o1', 45)
  roomForTheTurnAndNoMore(w, 's2')
  const limited = w.tctl.hangs
  let moves = 0
  let movedBeforeTheListsWereSaved = 0
  let atTheFirstMove: unknown
  let takenOver: unknown
  const watched = (argv: readonly string[]) => {
    if (w.ctl.storeLimit === undefined) limited?.(argv)
    w.tctl.hangs = watched
    if (!argv.includes(`${w.dir}/archive.jsonl`)) return false
    moves += 1
    if (moves === 1) atTheFirstMove = structuredClone(w.store['sweep:settled'])
    if (moves !== 2) return false
    movedBeforeTheListsWereSaved = w.archive().length
    takenOver = { ...(w.store['sweep:settled'] as object), began: iso(w.clock.now() + 60_000), by: 'other' }
    w.store['sweep:settled'] = structuredClone(takenOver)
    return false
  }
  w.tctl.hangs = watched
  const at = iso(w.clock.now())
  await again($, w, 's2')
  expect(atTheFirstMove).toMatchObject({ closed: {}, by: 's2' })
  expect(movedBeforeTheListsWereSaved).toBe(1)
  expect(takenOver).toMatchObject({ closed: { s1: at } })
  expect(w.store['sweep:settled']).toEqual(takenOver)
  expect(swept(w).at(-1)).toMatchObject({ session: 's2' })
  expect(swept(w).at(-1)).not.toHaveProperty('listsNotSaved')
  expect(archived(w)).toHaveLength(46)
  expect(moves).toBeLessThan(5)
})

test('#5716: the sessions seen closed that the store never had room for are recorded as not saved in the line of the clearing out', KIT, async ($, on) => {
  const w = await app($, on)
  for (const session of ['s1', 'a1', 'a2', 'a3', 'a4', 'a5']) {
    await again($, w, session)
    await answered($, w, `o-${session}`, TWO, 'As asked')
  }
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.ctl.sessions = open('s2')
  w.ctl.appendFails = ['archive.jsonl']
  roomForTheTurnAndNoMore(w, 's2')
  await again($, w, 's2')
  expect(w.ctl.storeLimit).toBeDefined()
  expect(w.archive()).toEqual([])
  expect((w.store['sweep:settled'] as { closed: object }).closed).toEqual({})
  expect(swept(w).at(-1)).toMatchObject({ session: 's2', cutShortBy: 'archive-not-written', listsNotSaved: 'store-full' })
})

test('#5716: a session saved as seen closed that starts again while records are still being moved is not put back among the closed ones when the clearing out ends', KIT, async ($, on) => {
  const w = await oneOldOfferOfAClosedSession($, on)
  atTheFirstArchiveWrite(w, () => {
    const kept = w.store['sweep:settled'] as { closed: Record<string, string> }
    expect(Object.keys(kept.closed)).toEqual(['s1'])
    w.store['sweep:settled'] = { ...kept, closed: {} }
  })
  await again($, w, 's2')
  expect(w.tctl.hangs).toBeUndefined()
  expect(w.store['sweep:settled']).toEqual({ v: 1, closed: {}, gone: {} })
})

test('#5716: the sessions seen closed that cannot be saved before the move are said as a failure of the guard, the records still move, and the list is saved when the clearing out ends', KIT, async ($, on) => {
  const w = await oneOldOfferOfAClosedSession($, on)
  const at = iso(w.clock.now())
  w.tctl.faultsOn = 'sweep:settled'
  w.tctl.writeFailsAt = 2
  await again($, w, 's2')
  expect(w.tctl.writeFailsAt).toBeUndefined()
  expect(w.logs.join(' ')).toContain('save the sessions it has seen closed before it moves any record (the store could not be written), so they are saved only once this clearing out ends')
  expect(archived(w)).toEqual(['offer:o1'])
  expect(w.store['sweep:settled']).toEqual({ v: 1, closed: { s1: at }, gone: {} })
})

test('#5716: a clearing out writes a line when it starts, before any record is moved, with the start its swept line carries too, and one not due or left to another session writes none', KIT, async ($, on) => {
  const w = await oneOldOfferOfAClosedSession($, on)
  const before = began(w).length
  let linesAtTheMove: unknown[] = []
  let sweptAtTheMove = -1
  atTheFirstArchiveWrite(w, () => {
    linesAtTheMove = began(w).slice(before)
    sweptAtTheMove = swept(w).length
  })
  const sweptBefore = swept(w).length
  const at = iso(w.clock.now())
  await again($, w, 's2')
  expect(linesAtTheMove).toHaveLength(1)
  expect(linesAtTheMove[0]).toMatchObject({ session: 's2', mode: 'start', began: at })
  expect(sweptAtTheMove).toBe(sweptBefore)
  expect(swept(w).at(-1)).toMatchObject({ session: 's2', mode: 'start', began: at })
  await again($, w, 's2')
  expect(began(w)).toHaveLength(before + 1)
  await w.clock.advance(2 * DAY)
  w.store['sweep:settled'] = { v: 1, closed: {}, gone: {}, began: iso(w.clock.now() - 60_000), by: 'other' }
  await again($, w, 's2')
  expect(began(w)).toHaveLength(before + 1)
})
