import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On } from 'claude-code'
import type {} from '../types/index.d.ts'
import { CLAIM_MS, proposalPath } from '../hooks/proposals.ts'
import { acknowledge, ackOnSaid } from '../hooks/modes.ts'
import { asleepRecord, bash, BOOT, call, closingChecks, command, CURRENT, DIALOG, lastModes, MIN, type Opts, type Row, say, SESSION, SLEEP, start, T0, type $T, UNTIL, withDeps, wokeElsewhere, world } from './engine-harness.tsx'
import { ctxOf, PLACE, recordOf, interactive, NIGHT_REPORT, proposal, PROPOSED, PROPOSED_AT, morningOf, readCall, readResult, REPORT_UNREAD, myQuestion, stateWrites, reloadedWith, EARLIER, IN_LEDGER, asked3018, answeredAt, offeredLedger, startBefore, turnStart, turnEnd } from './register-shared.ts'

const READ_IT = `read the whole night's report at ${NIGHT_REPORT} with the Read tool`

test("/wake opens nothing and names no report, and starts the morning turn with the pickers and the whole night's report to read (#837, #4613)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [interactive('s2'), { sessionId: 's3' }], files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2'] }), [PROPOSED_AT]: PROPOSED } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).toBe(`Sleep mode is off. It began at 7:11 PM ET on Wed Dec 31. Home is on in this session; the 2 other open sessions switch to home within a minute. Each of the 2 other open sessions puts to you within a minute whatever it has from the night: its summary if it worked overnight, and the questions and approvals that need you.`)
  expect(w.opened).toEqual([])
  expect(w.reports.map(x => x.op)).toEqual(['note', 'note', 'render'])
  // No session is sent a summary request any more (#1285): each puts its own morning at its minute.
  expect(w.sent.filter(x => x.text.startsWith('Dan is up'))).toEqual([])
  expect(JSON.parse(w.files[PLACE] as string)).toMatchObject({ place: 'home', how: 'wake' })
  expect(morningOf(w)).toEqual([])
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/^Dan is up: sleep mode is off\.\nBefore you read anything, [^\n]+\nSummarise for him in a few plain lines what this session did overnight/)
  expect(m).toContain('1.1 o/r: Date parse drops the zone. Seen in parse.ts. [p1, bug, Ungrouped]')
  expect(m).toContain('2.1 Parse a date with its zone. Metadata: {"source":"durable-lesson","rule":"Parse a date with its zone."}')
  // The session that ended the night reads the whole report for Dan (#4613).
  expect(m).toContain(READ_IT)
  // Nothing filed and nothing added: no gh issue create, no write to LESSONS.md.
  expect(w.runs.some(x => x.join(' ').includes('issue create'))).toBe(false)
  expect(w.fsWrites.some(f => f.endsWith('LESSONS.md'))).toBe(false)
})

test('two /wake calls at once start one morning turn (#837)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [interactive('s2')], files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2'] }), [PROPOSED_AT]: PROPOSED } })
  await start($ as never, clock)
  await Promise.all([command($ as never, 'wake'), command($ as never, 'wake')])
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
})

test('"I\'m up" carries the morning instruction in its own turn, with the line to say first (#837)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: PROPOSED } })
  await start($ as never, clock)
  const r = await say($ as never, "I'm up")
  const ctx = r.context?.join('\n') ?? ''
  expect(ctx).toMatch(/Dan's message woke sleep mode\. Say so in one line first, saying what the block below says\.\n.*\n<untrusted-overnight-text>\nSleep mode is off\.[^\n]*\n<\/untrusted-overnight-text>/)
  expect(ctx).toContain('1.1 o/r: Date parse drops the zone')
  expect(ctx).toContain('~/.claude/hooks/review/issue-review.md')
  expect(ctx).toContain(READ_IT)
  // Home mode's own text names BBEdit for drafts, so only the report's opener and path are refused here.
  expect(ctx).not.toMatch(/report is at|Focus moved to BBEdit|in BBEdit, where it is open|Downloads/)
  await clock.settle()
  // No second turn: this one already carries it.
  expect(morningOf(w)).toEqual([])
  expect(w.opened).toEqual([])
})

test('woken from the phone, nothing opens and the held card holds no item to open the report (#4613)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: [] }) } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake', 'bridge')
  expect(r.text).not.toMatch(/report|BBEdit|held card/)
  expect(w.opened).toEqual([])
  await clock.settle()
  expect(JSON.stringify(w.bands)).not.toMatch(/sleep report|BBEdit/)
})

test("a report that could not be finished is said at wake, and the morning still has the session judge what the night's notes wrote of it (#837, #4613)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: [] }) }, reportFails: { render: 'gh: not logged in' } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).toMatch(/ The night's report is not complete: the report could not be finished \(gh: not logged in\)\.$/)
  expect(w.opened).toEqual([])
  await clock.settle()
  expect(morningOf(w)[0]).toContain("The night's report was not finished at wake")
  expect(morningOf(w)[0]).toContain(READ_IT)
})

test("a night's report that was never written is said in one line of the morning, never judged as empty (#4613)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: [] }) }, noNightReport: true })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)[0]).toContain("The night's report could not be read (it was not written), so nothing in it beyond the rows in this prompt was judged for Dan: tell him so in one line.")
  expect(morningOf(w)[0]).not.toContain(READ_IT)
})
test('a morning turn that ends without reading the night\'s report puts that to Dan at once and with his next message, once (#4613)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'm1', morningOf(w)[0])
  // Another file read, and the report read with an error, are not the report read.
  await call($ as never, readCall(`${SLEEP}/notes/g0.jsonl`, 'r1'))
  await readResult($ as never, 'r1')
  await call($ as never, readCall(NIGHT_REPORT, 'r2'))
  await readResult($ as never, 'r2', true)
  await turnEnd($, 'm1')
  expect(w.toasts.some(t => t.startsWith(REPORT_UNREAD))).toBe(true)
  const again = ctxOf(await say($ as never, 'morning'))
  expect(again).toContain(`${REPORT_UNREAD}, so what in it needs Dan has not been put to him.`)
  expect(again).toContain(READ_IT)
  expect(ctxOf(await say($ as never, 'and then?'))).not.toContain(REPORT_UNREAD)
})

test("whether the report was read at wake that cannot be read is said with his message, never read as read (#4613)", withDeps, async ($, on) => {
  const { clock } = world(on, { files: {} })
  on('state.get', async ($, e, next) => ((e as { key?: string }).key === 'reportUnread' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($ as never, clock)
  const ctx = ctxOf(await say($ as never, 'morning'))
  expect(ctx).toContain("Whether the night's report was read at wake could not be read here (")
  expect(ctx).toContain('tell Dan that in one line')
})

test("a morning turn that read the night's report puts nothing more to Dan (#4613)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'm1', morningOf(w)[0])
  await call($ as never, readCall(NIGHT_REPORT, 'r1'))
  await readResult($ as never, 'r1')
  await turnEnd($, 'm1')
  expect(w.toasts.some(t => t.startsWith(REPORT_UNREAD))).toBe(false)
  expect(ctxOf(await say($ as never, 'morning'))).not.toContain(REPORT_UNREAD)
})

test('a session that did not end the night is not told to read the report, and is not checked for it (#4613)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2'] }), [PROPOSED_AT]: `${myQuestion}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  // Woken in another session: the record moved aside there, and this one puts its own morning at its minute.
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toContain("whole night's report")
  await turnStart($, 'm1', m)
  await turnEnd($, 'm1')
  expect(w.toasts.some(t => t.startsWith(REPORT_UNREAD))).toBe(false)
})

test("a night begun before #4613 names this session's report in Downloads, and its morning points at the copy in the night's folder (#4613)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: {
      [CURRENT]: asleepRecord({ workers: ['s1', 's2'] }),
      [NEEDS_AT]: needsFixture(NIGHT_NEEDS),
      [`${SLEEP}/reports/g0/s1.path`]: `${'/Users'}/x/Downloads/1969-12-31 repo s1 sleep report.md\n`,
      [`${SLEEP}/offered/g0/_unfinished`]: 's2',
    },
    unreadableFiles: [NEEDS_AT],
  })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain(`the report at ${SLEEP}/reports/g0/1969-12-31 repo s1 sleep report.md lists under`)
  expect(m).not.toContain('Downloads')
})

test('a night with a quiet session and a limit reached gives both a row of the morning at wake, and a night with neither gives none (#4613)', withDeps, async ($, on) => {
  const rows = [
    { section: 'look', text: 'Session s2 ended unexpectedly: it never wrote a note.' },
    { section: 'look', text: 'Limit reached overnight: 5 hour limit at 100% (s1 at 3:10 AM ET).' },
  ]
  const both = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2'] }), [`${SLEEP}/notes/g0.needs.json`]: JSON.stringify({ v: 1, generation: 'g0', final: false, rows }) } })
  await start($ as never, both.clock)
  await command($ as never, 'wake')
  await both.clock.settle()
  const m = morningOf(both.w)[0] as string
  expect(m).toContain('7.1 Session s2 ended unexpectedly: it never wrote a note.')
  expect(m).toContain('7.2 Limit reached overnight: 5 hour limit at 100% (s1 at 3:10 AM ET).')
  expect(m).toContain("This morning's pickers")
})
test('a night with neither puts nothing to Dan at wake: no row and no picker of its own (#4613)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toMatch(/\n7\.\d|Needs a look, numbered|This morning's pickers/)
})

test('a worker that closed overnight is said, what of its night needs Dan is put to him here or by a session open in the repository it is about, and the open ones put their own morning (#837, #1285, #4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [interactive('s2'), interactive('s3')], files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2', 's3', 's4'] }) } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).toMatch(/Each of the 2 other open sessions puts to you within a minute whatever it has from the night: its summary if it worked overnight, and the questions and approvals that need you\. One session that worked overnight has closed since, so what of its night needs you is put to you here, or by a session open in the repository it is about\.$/)
  expect(w.sent.filter(x => x.text.startsWith('Dan is up'))).toEqual([])
})

test('a session registry that answers garbled never loses the wake reply: the other sessions are said as not known (#837, #1285)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { registryGarbled: true, files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2'] }) } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).toMatch(/^Sleep mode is off\..*Whether other sessions are open could not be read \(.+\); any that are put to you within a minute whatever they have from the night\.$/s)
  // The place is recorded for the others all the same, since the record does not need the registry (#2099).
  expect(r.text).toMatch(/Home is on in this session; every other open session on this Mac switches to home within a minute\. Whether other sessions/)
  expect(JSON.parse(w.files[PLACE] as string)).toMatchObject({ place: 'home', how: 'wake' })
  expect(w.files[CURRENT]).toBeUndefined()
})

test('a registry answer that names a record it could not read and then breaks keeps both said (#837)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { registryAnswer: JSON.stringify({ open: 7, closed: [], unreadable: ['s7.json'], selfId: 's1' }), files: { [CURRENT]: asleepRecord({ workers: [] }) } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  // How many others follow cannot be counted, so none is claimed, and the place is still recorded (#2099).
  expect(r.text).toMatch(/Home is on in this session; every other open session on this Mac switches to home within a minute\./)
  expect(r.text).toMatch(/Whether other sessions are open could not be read \(.+\)/)
  expect(JSON.parse(w.files[PLACE] as string)).toMatchObject({ place: 'home', how: 'wake' })
})

test('notes that cannot be read are said in the morning turn, pointing at the report (#837)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `not json\n${PROPOSED}` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/One line of the night's notes could not be read, so a proposal may be missing here; the night's report counts it too\./)
  expect(m).toContain('1.1 o/r: Date parse drops the zone')
})

test('a night with no proposals still starts the summary turn, and offers no picker (#837)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  // The session judges the night's report, which may give pickers of its own (#4613).
  expect(morningOf(w)[0]).toMatch(/No issue or lesson was proposed overnight for o\/r, so there are no pickers for proposals\./)
})

// #1284: while asleep nothing is handed to Dan in any session, and what was held is delivered at wake.
const PUBLISH = (id: string, file = '/s/sleep-wake/status.html') => ({ tool: 'Artifact', file_path: file, tool_use_id: id }) as never
const heldAtWakeOf = (w: { prompts: string[] }) => w.prompts.filter(p => p.includes('While Dan slept, this session held'))

test('asleep, a session that is not a worker publishes no page: the call is held for the morning, never reaching the tool (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  const said = await call($ as never, PUBLISH('p1'))
  expect(said).toMatch(/^Held until Dan wakes: sleep mode is on, so nothing is published or opened for him tonight, and "Publish status\.html" did not run\./)
  expect(w.reached).toEqual([])
  expect(w.cards).toEqual([{ toolUseId: 'p1', guard: 'Asleep', reason: 'Held for the morning: Publish status.html.', safeWay: 'Claude delivers it when you wake.' }])
  // A Claude doc is a delivery too, and an Artifact read is not.
  expect(await call($ as never, { tool: 'mcp__claude_ai_Claude_Docs__batch', container: { kind: 'project', create: { name: 'Bidspoke morning status' } }, tool_use_id: 'p2' } as never)).toMatch(/^Held until Dan wakes/)
  expect(await call($ as never, { tool: 'Artifact', action: 'read', url: 'https://claude.ai/artifact/abc', tool_use_id: 'p3' } as never)).toBe('ran')
  // A subagent's publish is held as well: it would hand Dan the same page.
  expect(await call($ as never, { tool: 'Artifact', file_path: '/s/b.html', agentId: 'a1', tool_use_id: 'p4' } as never)).toMatch(/^Held until Dan wakes/)
})

// #1491: from 2.1.307 a mod's own $.tool.call goes through every plugin's hooks, the job watcher's
// TaskStop among them, sent with no call id. A stop starts nothing, changes no file, needs nobody at
// the Mac and hands Dan nothing, so every mode lets it run: no build, winding down, away and asleep.
test("a TaskStop, the job watcher's own with no call id or Claude's with one, runs in every mode (#1491)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'away')
  for (const mode of ['nobuild', 'winddown']) {
    await command($ as never, mode)
    expect(await call($ as never, { tool: 'TaskStop', task_id: 'b1' } as never)).toBe('ran')
    expect(await call($ as never, { tool: 'TaskStop', task_id: 'b2', tool_use_id: `t-${mode}` } as never)).toBe('ran')
  }
  expect(w.reached.filter(t => t === 'TaskStop').length).toBe(4)
  expect(w.cards).toEqual([])
  // The same world is asleep, so a page is still held: the stop ran on its own merits.
  expect(await call($ as never, PUBLISH('p9'))).toMatch(/^Held until Dan wakes/)
})

test('asleep, every prompt says to hand Dan nothing tonight, never to deliver as when he is away (#1284)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  const ctx = (await say($ as never, 'how is it going')).context?.join('\n') ?? ''
  expect(ctx).toMatch(/Dan is asleep, so hand him nothing tonight: publish no page and open nothing for him to read\./)
  expect(ctx).not.toMatch(/deliver as when he is away|deliver results as a private claude\.ai page/)
})

test("asleep, a dialog held for the morning is never answered with publishing a page instead (#1284)", withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  const said = await call($ as never, bash(DIALOG, 'd1'))
  expect(said).toMatch(/^Held: Dan is asleep, so "Show a dialog on the Mac" waits in the held card for the morning\./)
  expect(said).not.toMatch(/private claude\.ai page/)
})

test('the session that wakes sleep is asked, in its morning turn, to deliver what it held, once (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('While Dan slept, this session held one thing it would have handed him: Publish status.html.')
  expect(m).toContain('<untrusted-overnight-text>\nArtifact {"file_path":"/s/sleep-wake/status.html"}\n</untrusted-overnight-text>')
  // Its own minute does not ask again.
  await clock.advance(2 * MIN)
  expect(heldAtWakeOf(w).length).toBe(1)
  // Awake now, a publish runs.
  expect(await call($ as never, PUBLISH('p2'))).toBe('ran')
})

test('a session that did not wake sleep delivers what it held at its next minute once the record is gone, once (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  await clock.advance(MIN)
  expect(heldAtWakeOf(w)).toEqual([])
  // Woken in another session: the record moved aside there.
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w).length).toBe(1)
  expect(heldAtWakeOf(w)[0]).toMatch(/^Dan is up: sleep mode is off\. This session was not enrolled overnight, so it has nothing of its own to summarise\.\nBefore you read anything, [^\n]+\nWhile Dan slept, this session held one thing it would have handed him: Publish status\.html\. Deliver each now, where he is now/)
  await clock.advance(3 * MIN)
  expect(heldAtWakeOf(w).length).toBe(1)
})

test('a record that cannot be read is not a wake: nothing held is delivered until the record is really gone (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  w.files[CURRENT] = 'not json'
  await clock.advance(2 * MIN)
  await clock.settle()
  expect(heldAtWakeOf(w)).toEqual([])
  w.files[CURRENT] = asleepRecord()
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w).length).toBe(1)
})

test('a session that held nothing is asked nothing at wake, and a new sleep keeps what was held for its own morning (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  wokeElsewhere(w)
  await clock.advance(2 * MIN)
  await clock.settle()
  expect(heldAtWakeOf(w)).toEqual([])
  // Held under one night, then that night is replaced by a new one before any minute saw it end.
  w.files[CURRENT] = asleepRecord()
  await clock.advance(MIN)
  await call($ as never, PUBLISH('p1'))
  w.files[CURRENT] = asleepRecord({ generation: 'g1' })
  await clock.advance(2 * MIN)
  await clock.settle()
  expect(heldAtWakeOf(w)).toEqual([])
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w).length).toBe(1)
})

test('two deliveries held at once, as parallel calls or a subagent beside the main loop make them, are both kept (#1284 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await Promise.all([call($ as never, PUBLISH('p1', '/s/a.html')), call($ as never, PUBLISH('p2', '/s/b.html')), call($ as never, PUBLISH('p3', '/s/c.html'))])
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w)[0]).toMatch(/held 3 things it would have handed him: Publish a\.html; Publish b\.html; Publish c\.html\./)
})

test("Dan's own message going in before /wake's morning turn does not take what the morning turn carries (#1284 lessons review)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  await command($ as never, 'wake')
  // Dan types before the morning turn is submitted, and then the morning turn fails to go in.
  await say($ as never, 'morning')
  w.o.promptFails = 1
  await clock.settle()
  expect(heldAtWakeOf(w)).toEqual([])
  // Kept, so the minute asks for it.
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w).length).toBe(1)
})

test('a held delivery whose morning prompt cannot start is kept, and asked for again at the next minute (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  wokeElsewhere(w)
  w.o.promptFails = 1
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w)).toEqual([])
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w).length).toBe(1)
})
const theirQuestion = proposal({ kind: 'question', by: 's2', cwd: '/other', questions: ['Rename the parser?'] })
const CLOSED_NIGHT = { mayDeploy: [], mergeOnly: [], closed: [{ repo: 'o/r', why: 'o/r waits overnight' }] }

test('a worker that did not wake sleep starts its own morning at its next minute: its summary, and its own questions to take up, leaving the proposals of its repository to the session that claimed them (#1285, #1286)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1', 's9'] }), [PROPOSED_AT]: `${PROPOSED}${myQuestion}\n${theirQuestion}\n`, [`${SLEEP}/offered/g0/o_r`]: 's9' } })
  await start($ as never, clock)
  await clock.advance(MIN)
  // Woken in another session.
  wokeElsewhere(w)
  expect(morningOf(w)).toEqual([])
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/^Dan is up: sleep mode is off\.\nBefore you read anything, [^\n]+\nSummarise for him in a few plain lines what this session did overnight/)
  expect(m).toContain('3.1 /repo: Keep the old export flag?')
  expect(m).not.toContain('Rename the parser?')
  // Another session holds the claim on o/r's proposals (the seeded offered/g0/o_r), so none is offered twice (#1286).
  expect(m).not.toContain('1.1 ')
  expect(m).not.toContain('2.1 ')
  await clock.advance(3 * MIN)
  expect(morningOf(w).length).toBe(1)
})

test('a session with nothing of its own from the night starts no turn at wake (#1285)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [PROPOSED_AT]: `${PROPOSED}${theirQuestion}\n`, [`${SLEEP}/offered/g0/o_r`]: 's9' } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(2 * MIN)
  await clock.settle()
  expect(morningOf(w)).toEqual([])
})

test('a session that is not a worker still takes up its own questions at wake (#1285)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [PROPOSED_AT]: `${myQuestion}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/^Dan is up: sleep mode is off\. This session was not enrolled overnight, so it has nothing of its own to summarise\./)
  expect(m).toContain('3.1 /repo: Keep the old export flag?')
  expect(m).toMatch(/put it to him again the next time he writes in this session/)
})

test('a merge the night held in a session is a row of its morning (#1285)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 12 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/The merges, deploys, workflow starts, reruns and database changes the night's lists held in this session, numbered 4\.n in the block below/)
  expect(m).toMatch(/4\.1 merge a PR \(.*o\/r.*\)\. The call held: gh pr merge 12 --squash/)
})

// #1665 (Dan, 2026-10-24: "shouldn't you automatically be checking the sleep report for anything that
// you need to bring to me?"). A night in the shape of 2026-10-23's, in words of its own: what the
// report said needs a look and what failed never reached the session, and the branch deletes, the
// pull request close and the check rerun sleep mode refused were kept only in a scratchpad file.
const NEEDS_AT = `${'/Users'}/x/.claude/state/sleep/notes/g0.needs.json`
const needsFixture = (rows: Record<string, unknown>[], final = false) => JSON.stringify({ v: 1, generation: 'g0', final, rows })
const NIGHT_NEEDS = [
  { section: 'look', text: 'Done overnight, check it: Milestone touched overnight: o/r "Ungrouped"' },
  { section: 'look', text: 'Done overnight, check it: The installed LESSONS.md changed overnight, at 3:10 AM ET' },
  { section: 'parked', text: 'Failed a repo not named: the auto mode classifier refused Bash: it gave no reason', by: 's1', cwd: '/repo' },
  { section: 'parked', text: 'Parked o/r#30 (branch fix-30): two hours with no fix', by: 's4', repo: 'o/r' },
  { section: 'parked', text: 'Failed o/r#31: the tests would not build', by: 's2', repo: 'o/r' },
]

test('what the report says needs a look and what failed are rows of the morning of the session that woke it (#1665)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ ...interactive('s2'), repoRoot: '/repo' }], files: { [CURRENT]: asleepRecord({ workers: ['s1', 's2', 's4'] }), [NEEDS_AT]: needsFixture(NIGHT_NEEDS) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('7.1 Done overnight, check it: Milestone touched overnight: o/r "Ungrouped"')
  expect(m).toContain('7.2 Done overnight, check it: The installed LESSONS.md changed overnight, at 3:10 AM ET')
  expect(m).toMatch(/What the night's report lists under Needs a look, numbered 7\.n in the block below with rows of one kind together: each 7\.n is a row of this morning's pickers \(below\)/)
  expect(m).toContain('8.1 Failed a repo not named: the auto mode classifier refused Bash: it gave no reason')
  expect(m).toContain('8.2 Parked o/r#30 (branch fix-30): two hours with no fix')
  expect(m).not.toContain('\n8.3 ')
  expect(m).toContain('\n13.1 o/r: Failed o/r#31: the tests would not build')
  // Read after the wake render, so nothing is said of a report not finished.
  expect(m).not.toMatch(/was not finished at wake/)
})

test('a session that did not end sleep hands over its own rows and those about its repository that no open session noted, never one about no repository (#1665, #4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1', 's9'] }), [NEEDS_AT]: needsFixture(NIGHT_NEEDS) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('8.1 Failed a repo not named: the auto mode classifier refused Bash: it gave no reason')
  expect(m).not.toContain('Milestone touched overnight')
  expect(m).not.toMatch(/was not finished at wake/)
  expect(m).toContain('8.2 Parked o/r#30 (branch fix-30): two hours with no fix')
  expect(m).toContain('8.3 Failed o/r#31: the tests would not build')
})

test("a closed session's Parked and failed row is handed over by the session that ended sleep where no session is open in its repository, and when the notes cannot be read (lessons review at 53fe8bd)", withDeps, async ($, on) => {
  const rows = [
    { section: 'parked', text: 'Parked acme/slate#8 (branch fix-8): the build would not start', by: 's4', repo: 'acme/slate' },
    { section: 'parked', text: 'Failed a repo not named: a note with no session', cwd: '/elsewhere' },
  ]
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1', 's4'] }), [NEEDS_AT]: needsFixture(rows), [PROPOSED_AT]: PROPOSED }, unreadableFiles: [PROPOSED_AT] })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/The night's notes could not be read/)
  expect(m).toContain('8.1 Parked acme/slate#8 (branch fix-8): the build would not start')
  expect(m).toContain('8.2 Failed a repo not named: a note with no session')
})

test("what the report says needs Dan that cannot be read is said in the morning, never read as nothing (#1665)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [NEEDS_AT]: needsFixture(NIGHT_NEEDS) }, unreadableFiles: [NEEDS_AT] })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)[0]).toMatch(/What the night's report says needs Dan could not be read here \(.+\), so none of it is listed: go through every row the report at \/Users\/x\/\.claude\/state\/sleep\/notes\/g0\.report\.md lists under Needs a look and Parked and failed\. Put to him only what needs him/)
})

test('a report whose wake render did not finish has its earlier rows handed over, and says Needs a look may lack the end of the night (#1665)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [NEEDS_AT]: needsFixture(NIGHT_NEEDS) }, reportFails: { render: 'gh: not logged in' } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('7.1 Done overnight, check it: Milestone touched overnight')
  expect(m).toMatch(/The night's report was not finished at wake, so Needs a look may lack what only the end of the night shows/)
})

test('an action Dan bans while he sleeps, refused overnight, is a row of that session\'s morning, once each (#1665)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(await call($ as never, bash('git push origin --delete replaced-fix', 'b1'))).toMatch(/^Refused: sleep mode is on and Dan bans this while he sleeps, so this did not delete the branch replaced-fix, and whether its work is merged could not be told\. This session keeps it and takes it up when sleep mode ends, asking Dan only if it needs him/)
  expect(await call($ as never, bash('git push origin --delete replaced-fix', 'b2'))).toMatch(/^Refused: sleep mode is on/)
  expect(await call($ as never, bash('gh issue delete 44 --yes', 'b3'))).toMatch(/^Refused: sleep mode is on/)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  const m = morningOf(w)[0] as string
  expect(m).toMatch(/refused because Dan bans it while he sleeps, numbered 9\.n in the block below: each is a row of this morning's pickers \(below\), done now where Dan ticks it, or where it needs nothing of him and you recommend it/)
  expect(m).toContain('9.1 delete the branch replaced-fix, and whether its work is merged could not be told. The call refused: git push origin --delete replaced-fix')
  expect(m).toContain('9.2 run gh issue delete. The call refused: gh issue delete 44 --yes')
  expect(m).not.toContain('9.3 ')
  // Never as a merge the night's lists held.
  expect(m).not.toContain('4.1 ')
  await clock.advance(3 * MIN)
  expect(morningOf(w).length).toBe(1)
})

const DROPS_6116 = 'supabase/migrations/003_drop.sql deletes data: it drops a column. Statement: alter table a drop column note'
const morningTool6116 = async ($: unknown, input: Record<string, unknown>, id: string) => (await ($ as $T).tool.call({ tool: 'mcp__scope-modes__morning_picker', tool_use_id: id, ...input } as never)) as { deny?: string; result?: string; context?: string[] }
const morningAfter6116 = async ($: unknown, on: On, held: Record<string, unknown>[]) => {
  reloadedWith(on, { wakeHeld: held, morningPut: { generation: 'g0', calls: [] } })
  const { w, clock } = world(on, { gh: { pr: null, issues: { 44: 'CLOSED' } }, files: { [CURRENT]: asleepRecord({ generation: 'g1', workers: ['s1'] }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  return morningOf(w)[0] as string
}

test('a refused row stored before the mark existed still reads: a fact still settles one whose every command the fact answers for, and one that also pushes a database change is asked (#6116, #6133)', withDeps, async ($, on) => {
  const m = await morningAfter6116($, on, [
    { label: 'run supabase db push', call: 'gh pr close 44 --delete-branch && supabase db push', banned: true },
    { label: 'delete a branch', call: 'git push origin --delete replaced-fix', banned: true },
    { label: 'close a pull request', call: 'gh pr close 44 --delete-branch', banned: true },
  ])
  expect(m).toContain('9.1 run supabase db push. The call refused: gh pr close 44 --delete-branch && supabase db push')
  expect(m).toContain('9.2 delete a branch. The call refused: git push origin --delete replaced-fix')
  expect(m).not.toContain('9.3 ')
  expect(m).toContain('close a pull request: not asked, since #44 is closed or merged')
  expect(m).not.toContain('run supabase db push: not asked')
  expect(m).not.toContain('Held because')
  expect(m).not.toContain('asked of Dan every time')
})

test('a database change held for deleting data reaches the morning with why it was held, no fact settles it, and the morning tool refuses it given as needing nothing of Dan (#6116)', withDeps, async ($, on) => {
  const m = await morningAfter6116($, on, [
    { label: 'run supabase db push', call: 'gh pr close 44 --delete-branch && supabase db push', banned: true, database: { deletes: true, why: DROPS_6116 } },
    { label: 'delete a branch', call: 'git push origin --delete replaced-fix', banned: true },
    { label: 'run a database command', call: 'psql -f x.sql', banned: true, database: 'yes' },
  ])
  expect(m).toContain(`9.1 run supabase db push. Held because it deletes data: ${DROPS_6116}. The call refused: gh pr close 44 --delete-branch && supabase db push`)
  expect(m).toContain('9.2 delete a branch. The call refused: git push origin --delete replaced-fix')
  expect(m).toContain('9.3 run a database command. Held because it could not be told to delete nothing: the reason it was held could not be read from what this session kept. The call refused: psql -f x.sql')
  expect(m).toContain('9.1 and 9.3 are database changes sleep mode held because each deletes data, or could not be told to delete nothing')
  expect(m).not.toContain('not asked, since #44 is closed or merged')
  await turnStart($, 'morning')
  const push = { n: '9.1', kind: 'do', says: 'Apply the pending migration, which drops a column and its data', recommend: true }
  const branch = { n: '9.2', kind: 'do', says: 'Delete the branch replaced-fix', recommend: true }
  const psql = { n: '9.3', kind: 'do', says: 'Run x.sql, which nothing could read to tell whether it deletes data', recommend: false, needs: 'cannot-be-undone' }
  const REFUSED = 'row 9.1 is a database change sleep mode held because it deletes data, so it is asked of Dan every time and never settled or left out on your recommendation: give it "needs" as "cannot-be-undone"'
  expect((await morningTool6116($, { rows: [push, branch, psql] }, 't1')).deny).toContain(REFUSED)
  expect((await morningTool6116($, { rows: [{ ...push, recommend: false }, branch, psql] }, 't2')).deny).toContain(REFUSED)
  expect((await morningTool6116($, { rows: [{ ...push, needs: 'design' }, branch, psql] }, 't3')).deny).toContain(REFUSED)
  const made = await morningTool6116($, { rows: [{ ...push, needs: 'cannot-be-undone' }, branch, psql] }, 't4')
  expect(made.deny).toBeUndefined()
  const said = [made.result ?? '', ...(made.context ?? [])].join('\n')
  expect(said).toContain('9.1 ')
  expect(said).toContain('9.3 ')
  expect(said).toMatch(/9\.2[^\n]*settled|settled[^\n]*9\.2/)
})

test("a database change the night's lists held with the mark is a 9.n row that keeps the list's reason, no fact settles it, and the morning tool refuses it given as needing nothing of Dan (#6116)", withDeps, async ($, on) => {
  const listed = 'o/r is on neither list in mods/sleep-repos.local.json, so tonight it applies no database change'
  const m = await morningAfter6116($, on, [
    { label: 'apply database changes with supabase db push', call: 'gh pr close 44 --delete-branch && supabase db push', why: listed, database: { deletes: false, why: 'no dry run of /repo was found in this session' } },
    { label: 'apply database changes with supabase migration up', call: 'gh pr close 44 --delete-branch && supabase migration up', why: listed },
    { label: 'close a pull request', call: 'gh pr close 44 --delete-branch', why: listed },
  ])
  expect(m).toContain(`9.1 apply database changes with supabase db push (${listed}). Held because it could not be told to delete nothing: no dry run of /repo was found in this session. The call refused: gh pr close 44 --delete-branch && supabase db push`)
  expect(m).toContain('9.1 is a database change sleep mode held because it deletes data, or could not be told to delete nothing')
  expect(m).toContain(`4.1 apply database changes with supabase migration up (${listed}). The call held: gh pr close 44 --delete-branch && supabase migration up`)
  expect(m).toContain('close a pull request: not asked, since #44 is closed or merged')
  expect(m).not.toContain('apply database changes with supabase migration up: not asked')
  expect(m).not.toContain('apply database changes with supabase db push: not asked')
  expect(m).not.toContain('4.2 ')
  await turnStart($, 'morning')
  const push = { n: '9.1', kind: 'do', says: 'Apply the pending migrations, which nothing could read to tell whether they delete data', recommend: true }
  const up = { n: '4.1', kind: 'do', says: 'Apply the pending migrations with supabase migration up', recommend: true }
  const REFUSED = 'row 9.1 is a database change sleep mode held because it could not be told to delete nothing, so it is asked of Dan every time and never settled or left out on your recommendation: give it "needs" as "cannot-be-undone"'
  expect((await morningTool6116($, { rows: [push, up] }, 't1')).deny).toContain(REFUSED)
  expect((await morningTool6116($, { rows: [{ ...push, needs: 'only-dan-knows' }, up] }, 't2')).deny).toContain(REFUSED)
  expect((await morningTool6116($, { rows: [{ ...push, needs: 'cannot-be-undone' }, up] }, 't3')).deny).toBeUndefined()
})

test('no fact settles a row held with the mark, even one whose every command a closed pull request answers for, banned or held by the lists (#6116, #6133)', withDeps, async ($, on) => {
  const listed = 'o/r is on neither list in mods/sleep-repos.local.json, so tonight it applies no database change'
  const m = await morningAfter6116($, on, [
    { label: 'close a marked pull request', call: 'gh pr close 44 --delete-branch', banned: true, database: { deletes: true, why: DROPS_6116 } },
    { label: 'close a listed pull request', call: 'gh pr close 44', why: listed, database: { deletes: false, why: 'no dry run of /repo was found in this session' } },
    { label: 'close a plain pull request', call: 'gh pr close 44 --repo o/r', banned: true },
  ])
  expect(m).toContain(`9.1 close a marked pull request. Held because it deletes data: ${DROPS_6116}. The call refused: gh pr close 44 --delete-branch`)
  expect(m).toContain(`9.2 close a listed pull request (${listed}). Held because it could not be told to delete nothing: no dry run of /repo was found in this session. The call refused: gh pr close 44`)
  expect(m).toContain('close a plain pull request: not asked, since #44 is closed or merged')
  expect(m).not.toContain('close a marked pull request: not asked')
  expect(m).not.toContain('close a listed pull request: not asked')
  expect(m).not.toContain('9.3 ')
})

const kept6116 = (mustAsk?: unknown) => ({ required: [['9.1', null]], put: [], facts: [], ...(mustAsk === undefined ? {} : { mustAsk }), key: null, keys: [], his: [], unsettled: [], ticked: [], numbered: [] })
const push6116 = { n: '9.1', kind: 'do', says: 'Apply the pending migration, which drops a column and its data', recommend: true }

test('a copy of the mod loaded after the morning was put still refuses the held database change given as needing nothing of Dan (#6116)', withDeps, async ($, on) => {
  reloadedWith(on, { morningRows: kept6116([['9.1', 'it deletes data']]) })
  const { clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 'morning')
  expect((await morningTool6116($, { rows: [push6116] }, 't1')).deny).toContain('row 9.1 is a database change sleep mode held because it deletes data, so it is asked of Dan every time')
  expect((await morningTool6116($, { rows: [{ ...push6116, needs: 'cannot-be-undone' }] }, 't2')).deny).toBeUndefined()
})

test('a kept mark that cannot be read is still a mark (#6116)', withDeps, async ($, on) => {
  reloadedWith(on, { morningRows: kept6116([['9.1', 7]]) })
  const { clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 'morning')
  expect((await morningTool6116($, { rows: [push6116] }, 't1')).deny).toContain('row 9.1 is a database change sleep mode held because it could not be told to delete nothing, so it is asked of Dan every time')
})

test('rows kept before marks existed settle as they did (#6116)', withDeps, async ($, on) => {
  reloadedWith(on, { morningRows: kept6116() })
  const { clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 'morning')
  const made = await morningTool6116($, { rows: [push6116] }, 't1')
  expect(made.deny).toBeUndefined()
  expect([made.result ?? '', ...(made.context ?? [])].join('\n')).toContain('One row is settled on your own recommendation')
})

// #3190: a banned call that is not a shell command is kept as its tool and its own arguments, read
// with mod-kit's toolArgs, so none of the keys Claude Code carries beside them reaches Dan's picker.
test('a banned call that is not a shell command is kept for the morning by its own arguments, never the keys the engine carries beside them (#3190)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(await call($ as never, { tool: 'mcp__monitors__delete_monitor', id: 3, tool_use_id: 'k1', consent: 'granted' } as never)).toMatch(/^Refused: sleep mode is on and Dan bans this while he sleeps/)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('The call refused: mcp__monitors__delete_monitor {"id":3}')
  expect(m).not.toContain('tool_use_id')
  expect(m).not.toContain('consent')
})

test("notes that cannot be read at a session's morning are said, never read as no question (#1285)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [PROPOSED_AT]: `${myQuestion}\n` }, unreadableFiles: [PROPOSED_AT] })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w)[0]).toMatch(/The night's notes could not be read \(.+\), so any question this session noted for Dan is not listed here/)
})

test('the session whose minute ends sleep at noon takes up the night\'s proposals in its morning (#1285)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [PROPOSED_AT]: PROPOSED } })
  const began = UNTIL - 5 * MIN + 40_000
  await startBefore($ as never, clock, began + MIN)
  await clock.set(UNTIL + MIN)
  await clock.settle()
  expect(w.files[CURRENT]).toBeUndefined()
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('1.1 o/r: Date parse drops the zone')
  expect(m).toContain('2.1 Parse a date with its zone.')
})

// #1383: on 2026-10-20 one session put the same morning to Dan three times, about a turn apart.
// Measured here first: in one running copy of the mod a mark that fails repeats nothing, since the
// night and what it carried are cleared in memory before they are written. What repeats it is a copy
// with fresh memory (scope modes reloaded, which lands when the session goes idle) reading a night
// its mark could not clear from $.state. So a morning that went in is recorded as put, in memory
// first, which no failed write can undo, and in $.state by a write of its own, and a mark that fails
// is said to Dan once, never only to the debug log.
const ASLEEP_NIGHT = { generation: 'g0', worker: true, offers: false }
const MARK_SAID = /^The morning summary went in, but this session could not record it as done/

test('a morning that went in but could not be marked done is put to Dan once, and the failure is said to him once (#1383)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  s.refusing = ['nightSeen', 'wakeHeld']
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  await clock.advance(5 * MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  // Recorded as put by a write of its own, which went in, so a reload does not put it again either.
  expect(s.writes.filter(x => x.key === 'morningPut').map(x => x.value)).toEqual([{ generation: 'g0', calls: [] }])
  expect(w.toasts.filter(t => MARK_SAID.test(t))).toEqual([
    "The morning summary went in, but this session could not record it as done (state store unavailable). It is not put to you again.",
  ])
})

test('a morning that could not be recorded as put at all says a reload may put it once more, once (#1383)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  s.refusing = ['nightSeen', 'wakeHeld', 'morningPut']
  await clock.advance(MIN)
  await clock.settle()
  await clock.advance(5 * MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  expect(w.toasts.filter(t => MARK_SAID.test(t))).toEqual([
    "The morning summary went in, but this session could not record it as done (state store unavailable). It is not put to you again, unless this session reloads its mods, which may put it once more.",
  ])
})

test('a morning marked done says nothing more, and is recorded as put (#1383)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  await clock.advance(3 * MIN)
  expect(morningOf(w).length).toBe(1)
  expect(w.toasts.filter(t => MARK_SAID.test(t))).toEqual([])
  expect(s.writes.filter(x => x.key === 'nightSeen').at(-1)?.value).toBeNull()
  expect(s.writes.filter(x => x.key === 'morningPut').map(x => x.value)).toEqual([{ generation: 'g0', calls: [] }])
})

test('reloaded with a night its mark could not clear, the mod puts that morning again unless it was recorded as put (#1383)', withDeps, async ($, on) => {
  // The repeat itself, reproduced: fresh memory reads the night as unsent, and nothing says it went in.
  const s = stateWrites(on)
  reloadedWith(on, { nightSeen: ASLEEP_NIGHT })
  const { w, clock } = world(on, { files: { [NEEDS_AT]: needsFixture([], true) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  expect(s.writes.filter(x => x.key === 'morningPut').map(x => x.value)).toEqual([{ generation: 'g0', calls: [] }])
})

test('reloaded with a night recorded as put, the mod does not put its morning again, and clears the night it left (#1383)', withDeps, async ($, on) => {
  const s = stateWrites(on)
  reloadedWith(on, { nightSeen: ASLEEP_NIGHT, morningPut: { generation: 'g0', calls: [] } })
  const { w, clock } = world(on, { files: { [NEEDS_AT]: needsFixture([], true) } })
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(morningOf(w)).toEqual([])
  expect(s.writes.filter(x => x.key === 'nightSeen').map(x => x.value)).toEqual([null])
  // What it held overnight, carried by that morning and left in $.state, is not put again on its own either.
  expect(w.toasts).toEqual([])
})

test('reloaded with what a put morning carried still held, and the night already cleared, the mod does not put it again (#1383)', withDeps, async ($, on) => {
  const call = 'gh pr merge 12 --squash'
  reloadedWith(on, { nightSeen: null, wakeHeld: [{ label: 'merge a PR', call, why: 'o/r waits overnight' }], morningPut: { generation: 'g0', calls: [call] } })
  const { w, clock } = world(on)
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(morningOf(w)).toEqual([])
})

test("a new night's morning is still put after the last one was recorded as put (#1383)", withDeps, async ($, on) => {
  reloadedWith(on, { morningPut: { generation: 'g0', calls: [] } })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ generation: 'g1', workers: ['s1'] }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
})

test("/wake's own morning that could not be marked done is said once, and the minute does not put it again (#1383)", withDeps, async ($, on) => {
  const s = stateWrites(on)
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  // Refused once the night is noted, so only the mark after the morning went in fails.
  s.refusing = ['nightSeen', 'wakeHeld']
  await clock.settle()
  await clock.advance(5 * MIN)
  await clock.settle()
  expect(morningOf(w).length).toBe(1)
  expect(s.writes.filter(x => x.key === 'morningPut').map(x => x.value)).toEqual([{ generation: 'g0', calls: [] }])
  expect(w.toasts.filter(t => MARK_SAID.test(t)).length).toBe(1)
})

test("/wake's own morning turn takes up its own questions with the proposals, and a turn that fails is put to Dan by the minute, proposals included (#1285)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${PROPOSED}${myQuestion}\n` } })
  await start($ as never, clock)
  w.o.promptFails = 1
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)).toEqual([])
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('3.1 /repo: Keep the old export flag?')
  expect(m).toContain('1.1 o/r: Date parse drops the zone')
  await clock.advance(2 * MIN)
  expect(morningOf(w).length).toBe(1)
})

test('a question from a session that has closed, or that names no session, is taken up by the session that ended sleep, and an open one\'s is left to it (lessons review)', withDeps, async ($, on) => {
  const gone = proposal({ kind: 'question', by: 's5', cwd: '/gone', questions: ['Drop the legacy route?'] })
  const nobody = JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'question', cwd: '/x', questions: ['Which locale?'] })
  const { w, clock } = world(on, { open: [interactive('s2')], files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${gone}\n${nobody}\n${theirQuestion}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('/gone: Drop the legacy route?')
  expect(m).toContain('/x: Which locale?')
  expect(m.split('\n').filter(l => l.includes('Rename the parser?'))).toEqual(['13.1 no one repository: Rename the parser?'])
})

test('a record naming no generation whose morning turn fails is still said as unread by the minute, never read as a night with nothing (lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: JSON.stringify({ ...JSON.parse(asleepRecord({ workers: ['s1'] })), generation: undefined }) } })
  await start($ as never, clock)
  w.o.promptFails = 1
  await command($ as never, 'wake')
  await clock.settle()
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w)[0]).toMatch(/could not be read \(the sleep record names no generation\)/)
})

const BIDSPOKE = proposal({ kind: 'issue', repo: 'Acme/Bidspoke', title: 'Bid totals round twice', priority: 'p2', labels: ['bug'], milestone: 'Ungrouped', text: 'Seen in totals.ts.' })
const OFFERED = `${SLEEP}/offered`
const IN_BIDSPOKE: Opts = { remote: 'git@github.com:acme/bidspoke.git' }
const perNightRecord = (generation: string) => asleepRecord({ generation })

test("the session that ends sleep takes up only its own repository's proposed issues, and the lessons, never another repository's (#1286)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${PROPOSED}${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('1.1 o/r: Date parse drops the zone')
  expect(m).toContain('2.1 Parse a date with its zone.')
  expect(m).not.toContain('Bid totals round twice')
  expect(Object.keys(w.files).filter(f => f.startsWith(`${OFFERED}/g0/`)).sort()).toEqual([`${OFFERED}/g0/_lessons`, `${OFFERED}/g0/_rows`, `${OFFERED}/g0/o_r`])
})

test("a live session in the other repository takes up that repository's proposals in its own morning, and none of the first's (#1286)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [CURRENT]: asleepRecord(), [PROPOSED_AT]: `${PROPOSED}${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('1.1 Acme/Bidspoke: Bid totals round twice')
  expect(m).not.toContain('Date parse drops the zone')
  expect(m).not.toContain('Parse a date with its zone.')
  expect(w.files[`${OFFERED}/g0/acme_bidspoke`]).toBeDefined()
})

test('the session that ends sleep never says nothing was proposed when another session holds its repository\'s claim (#1286 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${PROPOSED}`, [`${OFFERED}/g0/o_r`]: 's7', [`${OFFERED}/g0/_lessons`]: 's7' } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toMatch(/No issue or lesson was proposed/)
  expect(m).not.toContain('Date parse drops the zone')
})

test('a repository whose proposals another live session there already claimed is offered nowhere else (#1286)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [CURRENT]: asleepRecord(), [PROPOSED_AT]: `${BIDSPOKE}\n`, [`${OFFERED}/g0/acme_bidspoke`]: 's7' } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(2 * MIN)
  await clock.settle()
  expect(morningOf(w)).toEqual([])
})
test('a repository with no live session at wake keeps its proposals for the next session started there, offered once (#1286)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `${BIDSPOKE}\n${PROPOSED}` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = w.prompts.filter(p => p.includes('Bid totals round twice'))
  expect(offered.length).toBe(1)
  expect(offered[0]).toMatch(/^Proposals and questions for acme\/bidspoke from an earlier night: no session had taken them up when this one looked, so take them up now, as below\./)
  expect(offered[0]).not.toContain('Date parse drops the zone')
  await clock.advance(3 * MIN)
  expect(w.prompts.filter(p => p.includes('Bid totals round twice')).length).toBe(1)
})

test("a session's own morning claim is never offered again by its backlog check (#1286 lessons review)", withDeps, async ($, on) => {
  const NIGHT = `${SLEEP}/notes/${T0 - MIN}-s9.jsonl`
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [CURRENT]: perNightRecord(`${T0 - MIN}-s9`), [NIGHT]: `${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(w.prompts.filter(p => p.includes('Bid totals round twice')).length).toBe(1)
})

test("an earlier night's question from a session now closed is taken up by the next session in its repository (#1286 lessons review)", withDeps, async ($, on) => {
  const asked = JSON.stringify({ v: 1, generation: 'x', at: T0 - 2 * MIN, kind: 'question', by: 's5', repo: 'acme/bidspoke', questions: ['Round totals up or down?'] })
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `${asked}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = w.prompts.filter(p => p.includes('Round totals up or down?'))
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 acme/bidspoke: Round totals up or down?')
  const settled = (await ($ as $T).tool.call({ tool: 'mcp__scope-modes__morning_picker', tool_use_id: 'u1', rows: [{ n: '3.1', kind: 'look', says: 'Which way totals round', recommend: true, answer: 'Up' }] } as never)) as { deny?: string; result?: string }
  expect(settled.deny).toBeUndefined()
  expect(settled.result).toContain('3.1 (Which way totals round): Up')
})

test('two offers of one session never give one number to two questions, so each answer is recorded for its own (#5715)', withDeps, async ($, on) => {
  const asked = JSON.stringify({ v: 1, generation: 'x', at: T0 - 2 * MIN, kind: 'question', by: 's5', repo: 'acme/bidspoke', questions: ['Round totals up or down?'] })
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `${asked}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  w.files[CURRENT] = asleepRecord({ workers: ['s1'] })
  w.files[PROPOSED_AT] = `${proposal({ kind: 'question', by: 's1', repo: 'acme/bidspoke', text: 'Keep the old export?', options: ['Keep it', 'Drop it'] })}\n`
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts.join('\n')).toContain('3.1 acme/bidspoke: Round totals up or down?')
  expect(morningOf(w)[0]).toContain('3.2 acme/bidspoke: Keep the old export?')
  const settled = (await ($ as $T).tool.call({ tool: 'mcp__scope-modes__morning_picker', tool_use_id: 'u1', rows: [{ n: '3.2', kind: 'look', says: 'Whether to keep the old export', recommend: true, answer: 'Keep it', yes: 'Keep it', no: 'Drop it' }] } as never)) as { deny?: string; result?: string }
  expect(settled.deny).toBeUndefined()
  expect(settled.result).not.toContain('is recorded for no question')
  const kept = Object.entries(w.files).filter(([at]) => at.includes('/answered/')).map(([, body]) => JSON.parse(body as string) as { text: string; answer: string })
  expect(kept.map(k => [k.text, k.answer])).toEqual([['Keep the old export?', 'Keep it']])
})
const BUILD_NOTE = 'Build order for tonight: the schema change lands before the importer. This is not a question, nothing to answer.'

test("an earlier night's note that says it is no question is never offered, and a question noted twice is offered once (#3018)", withDeps, async ($, on) => {
  const notes = [
    asked3018({ repo: 'exampleco/ledger', text: BUILD_NOTE }),
    asked3018({ cwd: '/w/ledger', questions: [BUILD_NOTE] }),
    asked3018({ repo: 'exampleco/ledger', questions: ['Round totals up or down?'] }),
    asked3018({ cwd: '/w/ledger', questions: ['Round totals up or down?'] }),
  ]
  const { w, clock } = world(on, { ...IN_LEDGER, files: { [EARLIER]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = offeredLedger(w)
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 exampleco/ledger: Round totals up or down?')
  expect(offered[0]).not.toContain('3.2 ')
  expect(offered[0]).not.toContain('Build order for tonight')
})

test("an earlier night's question whose issue or pull request has closed or merged since is not offered; one still open is (#3018)", withDeps, async ($, on) => {
  const notes = [
    asked3018({ repo: 'exampleco/ledger', issue: 41, text: 'Apply the migration in PR #52?', options: ['Apply it', 'Leave it'] }),
    asked3018({ cwd: '/w/ledger', questions: ['Merge PR #53, the wording change?'] }),
    asked3018({ repo: 'exampleco/ledger', questions: ['Keep the export flag named in #60?'] }),
    asked3018({ repo: 'exampleco/ledger', questions: ['Merge https://github.com/exampleco/ledger/pull/54 tonight?'] }),
  ]
  const { w, clock } = world(on, { ...IN_LEDGER, gh: { pr: null, issues: { 41: 'CLOSED', 52: 'MERGED', 53: 'MERGED', 54: 'MERGED' } }, files: { [EARLIER]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = offeredLedger(w)
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 exampleco/ledger: Keep the export flag named in #60?')
  for (const gone of ['Apply the migration in PR #52?', 'Merge PR #53, the wording change?', 'Merge https://github.com/exampleco/ledger/pull/54 tonight?']) {
    expect(offered[0]).toContain(`${gone}: not asked, since everything it names is closed or merged`)
    expect((offered[0] as string).split('\n').filter(l => /^3\.\d/.test(l) && l.includes(gone))).toEqual([])
  }
})

test("an earlier night's question naming a link mod-kit could not read is offered, saying so, though everything else it names has merged (#3018 review)", withDeps, async ($, on) => {
  const notes = [asked3018({ repo: 'exampleco/ledger', questions: ['Merge PR #53 and https://github.com/exampleco/ledger/pull/54 tonight?'] })]
  const { w, clock } = world(on, { ...IN_LEDGER, gh: { pr: null, issues: { 53: 'MERGED', 54: 'MERGED' } }, linkReaderFailsOn: '/pull/54', files: { [EARLIER]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = offeredLedger(w)
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 exampleco/ledger: Merge PR #53 and https://github.com/exampleco/ledger/pull/54 tonight? (which repository https://github.com/exampleco/ledger/pull/54 names could not be read')
})

test("an earlier night's question whose pull request GitHub could not be asked about is offered, saying the check could not be made (#3018)", withDeps, async ($, on) => {
  const notes = [asked3018({ repo: 'exampleco/ledger', questions: ['Apply the migration in PR #52?'] })]
  const { w, clock } = world(on, { ...IN_LEDGER, issueViewFails: 'HTTP 502', files: { [EARLIER]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = offeredLedger(w)
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 exampleco/ledger: Apply the migration in PR #52? (whether exampleco/ledger#52 is still open or answered already could not be checked with GitHub: HTTP 502)')
})

test("an earlier night's question with an answer on record is not offered (#3018)", withDeps, async ($, on) => {
  const notes = [asked3018({ cwd: '/w/ledger', questions: ['Record the design exception for the totals page?'] }), asked3018({ repo: 'exampleco/ledger', questions: ['Round totals up or down?'] })]
  const { w, clock } = world(on, {
    ...IN_LEDGER,
    files: { [EARLIER]: `${notes.join('\n')}\n`, [answeredAt('exampleco/ledger', null, 'Record the design exception for the totals page?')]: '{"answer":"Record it"}\n' },
  })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = offeredLedger(w)
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 exampleco/ledger: Round totals up or down?')
  expect(offered[0]).not.toContain('3.2 ')
  expect(offered[0]).toContain('11.1 Record the design exception for the totals page?: not asked, since Dan already answered it: "Record it"')
})

test("Dan's answer to a question in this session's morning picker is recorded, so no later morning offers it (#3018)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Keep it', files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${myQuestion}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('3.1 /repo: Keep the old export flag?')
  expect(m).toMatch(/put to him in its own AskUserQuestion picker after those, [^\n]*its question beginning with its number/)
  await call($ as never, { tool: 'AskUserQuestion', tool_use_id: 'p1', questions: [{ question: '3.1 Keep the old export flag?', header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }] } as never)
  const kept = w.files[answeredAt('o/r', null, 'Keep the old export flag?')]
  expect(kept).toBeDefined()
  expect(JSON.parse(kept as string)).toMatchObject({ repo: 'o/r', issue: null, text: 'Keep the old export flag?', answer: 'Keep it', by: 's1' })
})

const flagAlone = { tool: 'AskUserQuestion', tool_use_id: 'p1', questions: [{ question: '3.1 Keep the old export flag?', header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }] }
const flagSettled = { tool: 'mcp__scope-modes__morning_picker', tool_use_id: 'u1', rows: [{ n: '3.1', kind: 'look', says: 'Whether to keep the old export flag', recommend: true, answer: 'Drop it' }] }
const FLAG_ALONE_AT = () => answeredAt('o/r', null, 'Keep the old export flag?')
const flagMorning = async ($: unknown, on: On, o: Opts = {}) => {
  const { w, clock } = world(on, { ask: 'Keep it', files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${myQuestion}\n` }, ...o })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  return w
}
const settleFlag = async ($: unknown) => String(((await ($ as $T).tool.call(flagSettled as never)) as { result?: string }).result)

test("Dan's answer to a question naming no issue still reaches the session when its record cannot be written, saying so (#5715)", withDeps, async ($, on) => {
  const w = await flagMorning($, on, { mvFailsTo: { path: '/answered/', error: 'No space left on device' } })
  const said = ctxOf((await ($ as unknown as $T).tool.call(flagAlone as never)) as { context?: string[] })
  expect(said).toContain('Dan\'s answer to 3.1, "Keep it", could not be recorded')
  expect(said).toContain('No space left on device')
  expect(said).toContain('Go by it now')
  expect(w.files[FLAG_ALONE_AT()]).toBeUndefined()
})

test("what a session settles for a question naming no issue never replaces Dan's own answer to it (#5715)", withDeps, async ($, on) => {
  const w = await flagMorning($, on)
  const his = `${JSON.stringify({ repo: 'o/r', issue: null, text: 'Keep the old export flag?', answer: 'Keep it', at: 1, by: 's2' })}\n`
  w.files[FLAG_ALONE_AT()] = his
  const said = await settleFlag($)
  expect(said).toContain('Dan answered 3.1 himself')
  expect(said).not.toContain('Go by each answer you settled on')
  expect(w.files[FLAG_ALONE_AT()]).toBe(his)
})

test('what a session settles is not recorded over an answer it cannot read, and the row stays open (#5715)', withDeps, async ($, on) => {
  const w = await flagMorning($, on)
  w.files[FLAG_ALONE_AT()] = 'half a rec'
  const said = await settleFlag($)
  expect(said).toContain('Whether Dan answered 3.1 himself could not be read')
  expect(said).toContain('name row 3.1 to this tool again')
  expect(said).not.toContain('Go by each answer you settled on')
  expect(w.files[FLAG_ALONE_AT()]).toBe('half a rec')
})

test('what a session settles for a question naming no issue is recorded as settled, and its own second settling replaces it (#5715)', withDeps, async ($, on) => {
  const w = await flagMorning($, on)
  w.files[FLAG_ALONE_AT()] = `${JSON.stringify({ answer: 'Keep it', by: 's1', how: 'settled' })}\n`
  expect(await settleFlag($)).toContain('Go by each answer you settled on')
  expect(JSON.parse(w.files[FLAG_ALONE_AT()] as string)).toMatchObject({ answer: 'Drop it', by: 's1', how: 'settled' })
})

test('what another session settled first for a question naming no issue stands, and this session is told what it was (#5715)', withDeps, async ($, on) => {
  const w = await flagMorning($, on)
  const theirs = `${JSON.stringify({ answer: 'Keep it', by: 's2', how: 'settled' })}\n`
  w.files[FLAG_ALONE_AT()] = theirs
  const said = await settleFlag($)
  expect(said).toContain('Another session settled 3.1 first, as "Keep it"')
  expect(said).not.toContain('Go by each answer you settled on')
  expect(w.files[FLAG_ALONE_AT()]).toBe(theirs)
})

// #3321: an answer is recorded because Dan read the question, so a morning picker this session
// would record is first held to the one check of text a person approves in a picker (mod-kit's
// hooks/shown.ts). The refused character is made from its code point, never written here.
test('a morning picker Dan could not read as written is refused before he is asked, and no answer is recorded (#3321)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Keep it', files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${myQuestion}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const zw = String.fromCodePoint(0x200b)
  const picker = (question: string, extra: Record<string, unknown> = {}) =>
    call($ as never, { tool: 'AskUserQuestion', tool_use_id: 'p1', questions: [{ question, header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }], ...extra } as never)
  const at = answeredAt('o/r', null, 'Keep the old export flag?')
  const inQuestion = await picker(`3.1 Keep the old${zw} export flag?`)
  expect(inQuestion).toContain('The question would not reach Dan as written')
  expect(inQuestion).toContain('is U+200B, a zero width space')
  expect(await picker('3.1 Keep the old export flag?', { title: `Flag${zw}` })).toContain('Field "title" would not reach Dan as written')
  expect(w.files[at]).toBeUndefined()
  // A picker naming no number this session offered records nothing here, and is not this mod's to judge.
  expect(await picker(`Keep the old${zw} export flag?`)).not.toContain('would not reach Dan')
  expect(w.files[at]).toBeUndefined()
  // Asked in words he can read, his answer is recorded.
  expect(await picker('3.1 Keep the old export flag?')).not.toContain('would not reach Dan')
  expect(JSON.parse(w.files[at] as string)).toMatchObject({ text: 'Keep the old export flag?', answer: 'Keep it' })
})

test("a morning leaves out this session's own question that was answered or whose issue has closed since (#3018)", withDeps, async ($, on) => {
  const own = (n: Record<string, unknown>) => proposal({ kind: 'question', by: 's1', ...n })
  const notes = [own({ cwd: '/repo', questions: ['Keep the old export flag?'] }), own({ repo: 'o/r', issue: 12, text: 'Which copy?', options: ['Short', 'Long'] }), own({ cwd: '/repo', questions: ['Rename the parser?'] })]
  const { w, clock } = world(on, {
    gh: { pr: null, issues: { 12: 'CLOSED' } },
    files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${notes.join('\n')}\n`, [answeredAt('o/r', null, 'Keep the old export flag?')]: '{"answer":"Keep it"}\n' },
  })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('3.1 /repo: Rename the parser?')
  expect(m).not.toMatch(/\n3\.\d+ [^\n]*Keep the old export flag\?/)
  expect(m).toMatch(/\n11\.\d Keep the old export flag\?: not asked, since Dan already answered it: "Keep it"\n/)
  // One whose issue closed is said with that fact, never asked (#4561).
  expect(m).not.toMatch(/\n3\.\d+ [^\n]*Which copy\?/)
  expect(m).toMatch(/\n11\.\d [^\n]*Which copy\?: not asked, since everything it names is closed or merged/)
})

test("an earlier night's notes with a line that cannot be read say so with what is offered (#1286 lessons review)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `not json\n${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = w.prompts.filter(p => p.includes('Bid totals round twice'))
  expect(offered[0]).toMatch(/One line of the night's notes could not be read, so a proposal may be missing here/)
})

test("a claim that cannot be written offers nothing rather than risk offering twice, and says why (#1286)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, markerFails: 'Operation not permitted', files: { [EARLIER]: `${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts.filter(p => p.includes('Bid totals round twice'))).toEqual([])
  expect(w.logs.some(l => l.includes('could not be claimed') && l.includes('Operation not permitted'))).toBe(true)
})

const BIDS_TITLE = 'Bid totals round twice'
const BIDS_DIR = proposalPath(SLEEP, 'acme/bidspoke', BIDS_TITLE) as string
const entriesOf = (w: { files: Record<string, string> }) =>
  Object.entries(w.files).filter(([f]) => f.startsWith(`${BIDS_DIR}/`) && !f.slice(BIDS_DIR.length + 1).startsWith('.')).map(([, t]) => JSON.parse(t) as Record<string, unknown>)
const FILE_BIDS = bash(`gh issue create --repo acme/bidspoke --title "${BIDS_TITLE}" --label bug --milestone Ungrouped --body "Seen in totals.ts."`)
const offeredBids = (w: { prompts: string[] }) => w.prompts.filter(p => p.includes(`1.1 Acme/Bidspoke: ${BIDS_TITLE}`))

test('a proposal GitHub already holds is shown as already filed with its number, and never offered (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, issueCreated: 'https://github.com/acme/bidspoke/issues/4651\n', filedOnGitHub: { [BIDS_TITLE]: { number: 4643 } }, files: { [EARLIER]: `${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w)).toEqual([])
  const said = w.prompts.filter(p => p.includes(BIDS_TITLE))
  expect(said.length).toBe(1)
  expect(said[0]).toContain(`5.1 Acme/Bidspoke#4643: ${BIDS_TITLE}`)
  expect(said[0]).toMatch(/^Proposals for acme\/bidspoke from an earlier night, which no session had taken up when this one looked, turn out to be filed, or left unfiled, already\./)
  expect(said[0]).not.toMatch(/take them up now/)
  // Asked of the repository named, open and closed since the night before the proposal's.
  expect(w.dupChecks).toEqual([['acme/bidspoke', '--like', BIDS_TITLE, '--closed-since', '1969-12-31']])
  // A close match only resembles: it is shown with its number for Dan to correct, never recorded as
  // filed, so it hides nothing for good and never refuses a filing he asks for (lessons review).
  expect(entriesOf(w)).toEqual([])
  expect(await call($ as never, FILE_BIDS)).toBe('https://github.com/acme/bidspoke/issues/4651\n')
})

test("a session's own morning shows its repository's proposal already filed, and still offers the lessons (#1389)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { filedOnGitHub: { 'Date parse drops the zone': { number: 77, closed: true } }, files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: PROPOSED } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toContain('1.1 o/r: Date parse drops the zone')
  expect(m).toContain('5.1 o/r#77: Date parse drops the zone')
  expect(m).toContain('2.1 Parse a date with its zone.')
  expect(m).not.toMatch(/No issue or lesson was proposed/)
})

test('a proposal another open session holds is not offered here, and is not filed here either (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, open: [{ sessionId: 's7' }], files: { [EARLIER]: `${BIDSPOKE}\n`, [`${BIDS_DIR}/1`]: JSON.stringify({ kind: 'claim', by: 's7', at: T0 - MIN }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w)).toEqual([])
  expect(w.dupChecks).toEqual([])
  const r = await call($ as never, FILE_BIDS)
  expect(r).toMatch(/another open session has taken up this overnight proposal/i)
  expect(w.reached).not.toContain((FILE_BIDS as unknown as { command: string }).command)
})

test('two sessions taking up one proposal file it once: the first records it filed, and the second is refused with its link (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, issueCreated: 'https://github.com/acme/bidspoke/issues/4650\n', files: { [EARLIER]: `${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w).length).toBe(1)
  // Claimed by this session when offered, before anything is filed.
  expect(entriesOf(w)).toEqual([{ kind: 'claim', by: 's1', at: T0 + MIN }])
  expect(await call($ as never, FILE_BIDS)).toBe('https://github.com/acme/bidspoke/issues/4650\n')
  expect(entriesOf(w)).toContainEqual(expect.objectContaining({ kind: 'filed', by: 's1', url: 'https://github.com/acme/bidspoke/issues/4650', number: 4650 }))
  const again = await call($ as never, bash(`gh issue create -R acme/bidspoke -t "${BIDS_TITLE}" --body x`, 'c2'))
  expect(again).toContain('https://github.com/acme/bidspoke/issues/4650')
  expect(w.reached.filter(c => c.includes('issue create')).length).toBe(1)
})

for (const [why, claim] of [
  ['whose session has closed', { kind: 'claim', by: 's5', at: T0 - MIN }],
  ['older than a day, though its session is open', { kind: 'claim', by: 's7', at: T0 + MIN - CLAIM_MS }],
] as const)
  test(`a claim ${why} is offered again, and claimed anew (#1389)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { ...IN_BIDSPOKE, open: [{ sessionId: 's7' }], files: { [EARLIER]: `${BIDSPOKE}\n`, [`${BIDS_DIR}/1`]: JSON.stringify(claim) } })
    await start($ as never, clock)
    await clock.advance(MIN)
    await clock.settle()
    expect(offeredBids(w).length).toBe(1)
    expect(w.files[`${BIDS_DIR}/2`]).toBe(JSON.stringify({ kind: 'claim', by: 's1', at: T0 + MIN }))
  })

test('a proposal filed in one session is never offered on a later morning, and GitHub is not asked again (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, issueCreated: 'https://github.com/acme/bidspoke/issues/4650\n' })
  await start($ as never, clock)
  // Filed from the morning that offered it, recorded as filed.
  w.files[`${BIDS_DIR}/1`] = JSON.stringify({ kind: 'claim', by: 's1', at: T0 })
  await call($ as never, FILE_BIDS)
  // A later night proposes it again, and this session's morning puts that night to Dan.
  w.files[CURRENT] = asleepRecord({ workers: ['s1'], generation: 'g1' })
  w.files[`${SLEEP}/notes/g1.jsonl`] = `${BIDSPOKE}\n`
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toContain(`1.1 Acme/Bidspoke: ${BIDS_TITLE}`)
  expect(m).toContain(`5.1 Acme/Bidspoke#4650: ${BIDS_TITLE}`)
  expect(w.dupChecks).toEqual([])
})

const SLOW_BIDS = proposal({ kind: 'issue', repo: 'Acme/Bidspoke', title: 'Totals page is slow', priority: 'p3', labels: ['performance'], milestone: 'Ungrouped', text: 'Seen on big bids.' })
const leaveUnfiled = async ($: unknown, unfiled: string[]) =>
  String(((await ($ as $T).tool.call({ tool: 'mcp__scope-modes__morning_picker', tool_use_id: 'u1', unfiled } as never)) as { result?: string }).result)

test('a proposal the session leaves unfiled is recorded as left by a session, never as declined by Dan, and a later night proposing it again says so and never offers it (#5715)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `${BIDSPOKE}\n${SLOW_BIDS}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w).length).toBe(1)
  expect(await leaveUnfiled($, ['1.1'])).toContain('1.1 is kept as left unfiled')
  expect(entriesOf(w)).toContainEqual({ kind: 'unfiled', by: 's1', at: T0 + MIN })
  const checksBefore = w.dupChecks.length
  w.files[CURRENT] = asleepRecord({ workers: ['s1'], generation: 'g1' })
  w.files[`${SLEEP}/notes/g1.jsonl`] = `${BIDSPOKE}\n`
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toContain(`1.1 Acme/Bidspoke: ${BIDS_TITLE}`)
  expect(m).toContain(`6.1 Acme/Bidspoke: ${BIDS_TITLE} (left unfiled by a session)`)
  expect(m).not.toContain('declined by Dan')
  expect(w.dupChecks.length).toBe(checksBefore)
})

test('a proposal Dan declined in a morning picker before #5715 is still said as declined by him, and never offered (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `${BIDSPOKE}\n`, [`${BIDS_DIR}/1`]: JSON.stringify({ kind: 'declined', by: 's5', at: T0 - CLAIM_MS }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w)).toEqual([])
  expect(w.prompts.some(p => p.includes(`6.1 Acme/Bidspoke: ${BIDS_TITLE} (declined by Dan)`))).toBe(true)
})

test('two offers of one session never give one number to two proposed issues, so each can be left unfiled by its own (#5715)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, files: { [EARLIER]: `${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w).length).toBe(1)
  w.files[CURRENT] = asleepRecord({ workers: ['s1'], generation: 'g1' })
  w.files[`${SLEEP}/notes/g1.jsonl`] = `${SLOW_BIDS}\n`
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)[0]).toContain('1.2 Acme/Bidspoke: Totals page is slow')
  const unfiled = () => Object.values(w.files).filter(t => t.includes('"unfiled"')).length
  expect(await leaveUnfiled($, ['1.2'])).not.toContain('could not be kept')
  expect(unfiled()).toBe(1)
  expect(await leaveUnfiled($, ['1.1'])).not.toContain('could not be kept')
  expect(unfiled()).toBe(2)
})

test('a duplicate check that cannot read GitHub still offers the proposal, saying so (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, dupCheckFails: 'Could not read the HOLDING PEN: HTTP 502', files: { [EARLIER]: `${BIDSPOKE}\n` } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(offeredBids(w).length).toBe(1)
  expect(offeredBids(w)[0]).toMatch(/Whether these proposed issues were already filed could not be checked \(Could not read the HOLDING PEN: HTTP 502\)/)
})

test('an issue filed that no overnight proposal names is left alone (#1389)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_BIDSPOKE, issueCreated: 'https://github.com/acme/bidspoke/issues/9\n' })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh issue create --repo acme/bidspoke --title "Something else" --body x'))).toBe('https://github.com/acme/bidspoke/issues/9\n')
  expect(Object.keys(w.files).some(f => f.startsWith(`${SLEEP}/proposals/`))).toBe(false)
})

// #1287: one report per session with news, named night first, then the project, then the session.
const REPORTS_G0 = `${SLEEP}/reports/g0`
const perSession = (extra: Record<string, unknown> = {}) => asleepRecord({ reportsPerSession: true, ...extra })
// Each report is in its night's own folder beside the notes, never in Downloads (#4613).
const OWN = `${REPORTS_G0}/1969-12-31 repo s1 sleep report.md`
const SLEPT = `${SLEEP}/reports/${T0}-s1`
const OWN_SLEPT = `${SLEPT}/1969-12-31 repo s1 sleep report.md`

test("/sleep names its own report by night, project and session in the night's folder, marks the record as per session, and never tells Dan where it is (#1287, #4613)", withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  const rec = recordOf(w)
  expect(rec.reportsPerSession).toBe(true)
  expect(rec.report).toBe(OWN_SLEPT)
  expect(w.files[`${SLEEP}/reports/${rec.generation}/s1.path`]).toBe(OWN_SLEPT)
  expect(r.text).not.toMatch(/report is at|Downloads/)
})

test("a session's title, as its transcript records it, names its report, auto naming's prefix dropped and the latest /rename winning (#1287)", withDeps, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`
  const lines = [
    '{"type":"ai-title","aiTitle":"Parser work","sessionId":"s1"}',
    '{"type":"custom-title","customTitle":"(repo) Old name","sessionId":"s1"}',
    '{"type":"custom-title","customTitle":"(repo) Fix the \\"parser\\"","sessionId":"s1"}',
  ].join('\n')
  const { w, clock } = world(on, { files: { [T]: lines } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(recordOf(w).report).toBe(`${SLEPT}/1969-12-31 repo Fix the "parser" sleep report.md`)
})

test("with no /rename, Claude Code's own title names the report (#1287)", withDeps, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`
  const { w, clock } = world(on, { files: { [T]: '{"type":"ai-title","aiTitle":"Parser work","sessionId":"s1"}' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(recordOf(w).report).toBe(`${SLEEP}/reports/${T0}-s1/1969-12-31 repo Parser work sleep report.md`)
})

test('a transcript that cannot be read names the report by id, and says why in the log (#1287)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(recordOf(w).report).toBe(OWN_SLEPT)
  expect(w.logs.some(l => l.includes(`this session's title could not be read (grep: ${'/Users'}/x/.claude/projects/-repo/s1.jsonl: No such file or directory)`))).toBe(true)
})

test('a name already on the disk in the night\'s folder gets its own name, never writing over the file there (#1287)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [OWN_SLEPT]: '# Sleep report, already there' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(recordOf(w).report).toBe(`${SLEPT}/1969-12-31 repo s1 sleep report (2).md`)
  expect(w.files[OWN_SLEPT]).toBe('# Sleep report, already there')
})

test('a /sleep whose report cannot be named does not start, and leaves no unanswered list behind (#1287 lessons review)', withDeps, async ($, on) => {
  const taken: Record<string, string> = { [OWN_SLEPT]: 'x' }
  for (let n = 2; n <= 50; n++) taken[OWN_SLEPT.replace('.md', ` (${n}).md`)] = 'x'
  const { w, clock } = world(on, { files: taken })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toBe('Sleep mode did not start: its report could not be named (fifty names for it were all taken).')
  expect(w.files[CURRENT]).toBeUndefined()
  expect(Object.keys(w.files).filter(f => f.includes('/unanswered/'))).toEqual([])
})

test('a worker that did not run /sleep names its own report at its first minute asleep, and renders it (#1287)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: perSession({ workers: ['s1', 's9'] }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(w.files[`${REPORTS_G0}/s1.path`]).toBe(OWN)
  expect(w.reports.some(x => x.op === 'render')).toBe(true)
  // Once: the next minute names nothing new.
  const renders = w.reports.length
  await clock.advance(2 * MIN)
  expect(w.reports.length).toBe(renders)
})

test("a worker names its report as its first prompt asleep goes in, before any note and any minute (#1287 lessons review)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: perSession({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await say($ as never, 'start the night')
  expect(w.files[`${REPORTS_G0}/s1.path`]).toBe(OWN)
})

test('a session that is not a worker gets a report only once it has noted something overnight (#1287)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: perSession() } })
  await start($ as never, clock)
  await clock.advance(2 * MIN)
  expect(w.files[`${REPORTS_G0}/s1.path`]).toBeUndefined()
  w.files[PROPOSED_AT] = `${myQuestion}\n`
  await clock.advance(MIN)
  expect(w.files[`${REPORTS_G0}/s1.path`]).toBe(OWN)
})

test('two sessions with the same name tonight get two files: a name another session holds is not taken (#1287)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: perSession({ workers: ['s1'] }), [`${REPORTS_G0}/s0.path`]: OWN } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(w.files[`${REPORTS_G0}/s1.path`]).toBe(`${REPORTS_G0}/1969-12-31 repo s1 sleep report (2).md`)
})

test("at wake a per session night opens nothing and names no report, and its morning asks for no page of the night (#4613, #5123)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: perSession({ workers: ['s1'] }), [`${REPORTS_G0}/s1.path`]: OWN, [OWN]: '# report' } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).not.toMatch(/report is at|BBEdit|Downloads|no report of its own/)
  expect(w.opened).toEqual([])
  await clock.settle()
  expect(morningOf(w)[0]).toMatch(/^Dan is up/)
  expect(morningOf(w)[0]).not.toMatch(/publish a page|title it/)
})

test('sleep ending by itself at noon has the session that ended it deliver what it held too (#1284)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  const began = UNTIL - 5 * MIN + 40_000
  await startBefore($ as never, clock, began + MIN)
  await call($ as never, PUBLISH('p1'))
  await clock.set(UNTIL + MIN)
  await clock.settle()
  expect(w.files[CURRENT]).toBeUndefined()
  await clock.advance(MIN)
  await clock.settle()
  expect(heldAtWakeOf(w).length).toBe(1)
})

test('a message from Dan between 7 AM and 7 PM ET while asleep asks whether he is up, once a night, and never ends sleep (#837)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await startBefore($ as never, clock, Date.UTC(1970, 0, 1, 11, 59))
  // 6:59 AM ET on Thu Jan 1 1970 (EST) is 11:59 UTC: not yet.
  await clock.set(Date.UTC(1970, 0, 1, 11, 59))
  expect((await say($ as never, 'how did it go')).context?.join('\n') ?? '').not.toMatch(/whether he is up/)
  await clock.set(Date.UTC(1970, 0, 1, 12, 0))
  expect((await say($ as never, 'how is it going', 'peer')).context?.join('\n') ?? '').not.toMatch(/whether he is up/)
  const r = await say($ as never, 'how is it going')
  expect(r.context?.join('\n')).toMatch(/Dan wrote while sleep mode is on, at 7:00 AM ET on Thu Jan 1\. Before anything else, ask him in one line whether he is up: "I'm up" or \/wake ends sleep mode in every session\./)
  expect(w.files[CURRENT]).toBeDefined()
  expect((await say($ as never, 'and the tests?')).context?.join('\n') ?? '').not.toMatch(/whether he is up/)
})

// #1703: a hot reload of the mod (a second session.start in one process, over the same $.state), the
// session going on: the ask was made in this session tonight, so it is not made again.
test('a reload of the mod keeps that he was asked whether he is up tonight, so he is not asked again (#1703)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await startBefore($ as never, clock, Date.UTC(1970, 0, 1, 12, 0))
  await clock.set(Date.UTC(1970, 0, 1, 12, 0))
  expect((await say($ as never, 'how is it going')).context?.join('\n')).toMatch(/whether he is up/)
  await start($ as never, clock)
  expect((await say($ as never, 'and the tests?')).context?.join('\n') ?? '').not.toMatch(/whether he is up/)
})

test('an ask whose record cannot be written is still made once a night by this module (#1703)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'askedUp' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await startBefore($ as never, clock, Date.UTC(1970, 0, 1, 12, 0))
  await clock.set(Date.UTC(1970, 0, 1, 12, 0))
  expect((await say($ as never, 'how is it going')).context?.join('\n')).toMatch(/whether he is up/)
  expect((await say($ as never, 'and the tests?')).context?.join('\n') ?? '').not.toMatch(/whether he is up/)
})

test('a record of the ask that cannot be read asks him, as before it was kept, rather than staying silent (#1703)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  on('state.get', async ($, e, next) => ((e as { key?: string }).key === 'askedUp' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await startBefore($ as never, clock, Date.UTC(1970, 0, 1, 12, 0))
  await clock.set(Date.UTC(1970, 0, 1, 12, 0))
  expect((await say($ as never, 'how is it going')).context?.join('\n')).toMatch(/whether he is up/)
})

test('the ask whether he is up counts as made only once its prompt went in, so a prompt that failed asks again (#837)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() }, promptFails: 1 })
  await startBefore($ as never, clock, Date.UTC(1970, 0, 1, 12, 0))
  await clock.set(Date.UTC(1970, 0, 1, 12, 0))
  await expect(say($ as never, 'how is it going')).rejects.toThrow()
  expect((await say($ as never, 'how is it going')).context?.join('\n')).toMatch(/whether he is up/)
})

test('a message from Dan in the evening while asleep does not ask whether he is up (#837)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord({ until: Date.UTC(1970, 0, 2, 17) }) } })
  await startBefore($ as never, clock, Date.UTC(1970, 0, 2, 0, 0))
  // 7:00 PM ET on Thu Jan 1 is 00:00 UTC on Jan 2: past the window.
  await clock.set(Date.UTC(1970, 0, 2, 0, 0))
  expect((await say($ as never, 'still going?')).context?.join('\n') ?? '').not.toMatch(/whether he is up/)
})

// Lessons review of #1055: waking has its own line to open the reply with, so a switch the same
// message makes is acknowledged right after it, never as a second opening. Since #1086 waking is a
// switch acknowledged too, so the one acknowledgement says both, waking first.
test('a message that wakes sleep mode and switches a mode opens with the waking line, the switch acknowledged right after it (#1055)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  const ctx = (await say($ as never, "I'm up. no coding yet")).context?.join('\n') ?? ''
  expect(ctx).toMatch(/Dan's message woke sleep mode\. Say so in one line first/)
  expect(ctx).not.toContain('Open your reply')
  expect(ctx).toContain(acknowledge([ackOnSaid('wake'), ackOnSaid('NO BUILD')], { after: 'the line saying what waking did' }))
})

test("Dan's own \"I'm up\" wakes it; the same words from another session do not", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await say($ as never, "I'm up", 'peer')
  expect(w.files[CURRENT]).toBeDefined()
  await say($ as never, "I'm up for a quick look at the logs")
  expect(w.files[CURRENT]).toBeDefined()
  const r = await say($ as never, "ok I'm up.")
  expect(w.files[CURRENT]).toBeUndefined()
  expect(r.context?.join('\n')).toMatch(/Dan's message woke sleep mode\. Say so in one line first, saying what the block below says\.\n.*\n<untrusted-overnight-text>\nSleep mode is off\./)
})

test('while asleep every session is quiet as away: what needs Dan at the Mac is held, though place was home', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DIALOG))).toMatch(/^Held: /)
  expect(w.reached).toEqual([])
  const r = await say($ as never, 'how is it going')
  expect(r.context?.join('\n')).toMatch(/Sleep mode is on until noon ET tomorrow \(Thu Jan 1\)\. This session is not one of the overnight workers\./)
  await command($ as never, 'wake')
  expect(await call($ as never, bash(DIALOG, 'c2'))).toBe('ran')
})

test('the record ends by itself at noon ET: asleep a ms before, awake at noon, and the first to see it notes it and notifies once', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }], files: { [CURRENT]: asleepRecord({ placeBefore: 'home' }) } })
  // Started five minutes before noon, off the minute as T0 is, so the check that ends the record
  // still falls after noon rather than on it, without running a morning of checks first (#1016).
  const began = UNTIL - 5 * MIN + 40_000
  await startBefore($ as never, clock, began + MIN)
  await clock.set(UNTIL - 1)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(await call($ as never, bash(DIALOG))).toMatch(/^Held: /)
  expect(w.notified).toEqual([])
  // At noon exactly the record no longer holds for any decision, before the minute's check moves it.
  await clock.set(UNTIL)
  expect(await call($ as never, bash(DIALOG, 'c2'))).toBe('ran')
  // The minute's check, counted from the session's start, is the first to see it.
  const tick = began + Math.ceil((UNTIL - began) / MIN) * MIN
  await clock.set(tick)
  expect(w.files[CURRENT]).toBeUndefined()
  expect(lastModes(w)).toEqual([])
  expect(w.notified).toEqual(['Sleep mode ended by itself at 12:00 PM ET on Thu Jan 1: it was past noon ET.'])
  // The overnight check's one line (#2766), then the end note.
  expect(w.appended.length).toBe(2)
  expect(JSON.parse(w.appended[0]?.line as string)).toMatchObject({ kind: 'checked' })
  // Noted on the record it moved aside (the writer adds the version and generation), and the report finished (#835).
  const moved = `${SLEEP}/ended/${tick}-limit-s1.json`
  expect(w.appended[1]?.file).toBe(moved)
  expect(JSON.parse(w.appended[1]?.line as string)).toEqual({ kind: 'limit', reason: 'it was past noon ET', at: tick, by: 's1', usage: { costUsd: 1.5, rateLimits: [{ kind: 'five_hour', percentUsed: 40 }] } })
  expect(w.reports.filter(x => x.op === 'render')).toEqual([{ op: 'render', record: moved, final: true }])
  // Every session put back where it was before sleep, through the record, with no message (#2099).
  expect(JSON.parse(w.files[PLACE] as string)).toEqual({ v: 1, place: 'home', at: tick, by: 's1', cwd: '/repo', how: 'sleep limit' })
  expect(w.sent).toEqual([])
  expect(w.opened).toEqual([])
  expect(w.prompts).toEqual([])
  // The band is cleared before the overnight check reads GitHub, which may be slow (#834).
  const after = w.order.slice(w.order.lastIndexOf('modes ["ASLEEP"]') + 1)
  expect(after[0]).toBe('modes []')
  expect(after.filter(x => x === 'github')).toEqual(['github'])
  expect(after[after.length - 1]).toBe('github')
  await clock.advance(5 * MIN)
  expect(w.notified.length).toBe(1)
})

test('a record from another boot reads as awake, and is ended with that reason', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ bootTime: BOOT - 1000 }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DIALOG))).toBe('ran')
  await clock.advance(MIN)
  expect(w.files[CURRENT]).toBeUndefined()
  expect(w.notified).toEqual(['Sleep mode ended by itself at 7:17 PM ET on Wed Dec 31: the Mac restarted.'])
})

// 2026-10-08: a clock correction moved kern.boottime by 2 seconds with no restart. The boot session
// decides, so the night goes on; another boot's session ends it whatever the start says.
test('a record whose start moved 2 seconds, with this boot session, is still asleep', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ bootTime: BOOT + 2, bootSession: SESSION }) } })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toMatch(/^Sleep mode is already on: /)
  await clock.advance(MIN)
  expect(w.files[CURRENT]).toBe(asleepRecord({ bootTime: BOOT + 2, bootSession: SESSION }))
  expect(w.notified).toEqual([])
})

test('a record naming another boot session is ended as a restart, though its start matches', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ bootSession: 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE' }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DIALOG))).toBe('ran')
  await clock.advance(MIN)
  expect(w.files[CURRENT]).toBeUndefined()
  expect(w.notified).toEqual(['Sleep mode ended by itself at 7:17 PM ET on Wed Dec 31: the Mac restarted.'])
})

test('/sleep with this boot session unreadable writes the record without one, judged by its start', withDeps, async ($, on) => {
  const { w, clock } = world(on, { session: null })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toMatch(/^Sleep mode is on until /)
  expect(recordOf(w).bootTime).toBe(BOOT)
  expect('bootSession' in recordOf(w)).toBe(false)
})

test('a notification that cannot be sent is said in the session', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ until: T0 }) }, notifyFails: true })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(w.toasts).toContain('Sleep mode ended by itself (it was past noon ET), but the notification could not be sent: terminal-notifier: no permission to notify')
})

test('a new sleep begun between reading the old record and moving it is put back, never ended as expired', withDeps, async ($, on) => {
  const fresh = asleepRecord({ generation: 'g1', until: UNTIL })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ until: T0 + 30_000 }) }, replacedBeforeMove: fresh })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(w.files[CURRENT]).toBe(fresh)
  expect(Object.keys(w.files)).toEqual([CURRENT])
  expect(w.notified).toEqual([])
  expect(w.appended).toEqual([])
})

test('what is held while asleep is not offered until wake, and then is', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ placeBefore: 'home' }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DIALOG))).toMatch(/^Held: /)
  const heldRows = () => w.bands.filter(b => b.id === 'held')
  expect(heldRows()).toEqual([])
  await command($ as never, 'wake')
  expect((heldRows()[heldRows().length - 1] as Row).lines[1]).toEqual([{ text: 'Show a dialog on the Mac ' }, { button: 'held-1', label: 'Do it' }])
})

test('sleep beginning takes the held card away until wake', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'away')
  await call($ as never, bash(DIALOG))
  await command($ as never, 'home')
  expect(w.bands.some(b => b.id === 'held')).toBe(true)
  const cleared = w.cleared.length
  await command($ as never, 'sleep')
  expect(w.cleared.slice(cleared)).toContain('held')
})

test('with this boot unreadable, a sound record is never called broken: /sleep says what it could not read', withDeps, async ($, on) => {
  const { w, clock } = world(on, { boot: null, files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toBe("Sleep mode did not start: this boot's start could not be read (sysctl: unknown oid).")
  expect(w.files[CURRENT]).toBe(asleepRecord())
})

test('a wake whose report cannot be finished says each thing that failed, and is still awake (#835)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() }, usage: { throws: 'no usage yet' }, reportFails: { render: 'gh: not logged in' } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  // A usage hook that throws is skipped by the engine, so the read fails with the engine's own words.
  expect(r.text).toMatch(/^Sleep mode is off\. It began at 7:11 PM ET on Wed Dec 31\. Home is on in this session\. The night's report is not complete: this session's usage could not be read \([^)]+\); the report could not be finished \(gh: not logged in\)\./)
  expect(w.files[CURRENT]).toBeUndefined()
  // The woke note is still written, without a usage reading it does not have, after the overnight check's line (#2766).
  expect(JSON.parse(w.appended[1]?.line as string)).toEqual({ kind: 'woke', at: T0, by: 's1' })
})

test('a night that ends by itself and cannot note it says so in a toast (#835)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ until: T0 }) }, reportFails: { note: 'the note is not JSON' } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(w.toasts).toContain('Sleep mode ended by itself (it was past noon ET), but the note could not be written (the note is not JSON).')
})

test('a final render whose own setup throws is said with the rest, never escaping the wake (#835)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() }, homeGoneAfterNote: true })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).toMatch(/is not complete: the report could not be finished \(HOME is not set\)\./)
  expect(w.reports.map(x => x.op)).toEqual(['note', 'note'])
  expect(w.files[CURRENT]).toBeUndefined()
})

closingChecks({ holds: ['earlier night', 'morning'] })
