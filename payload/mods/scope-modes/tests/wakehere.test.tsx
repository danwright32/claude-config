import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { ackOn } from '../hooks/modes.ts'
import { ASLEEP_DELIVERY } from '../hooks/nightheld.ts'
// The engine test harness (#3446). This file ends with closingChecks(), its last line.
import { asleepRecord, bash, call, closingChecks, command, CURRENT, deps, DIALOG, edit, isItLive, lastModes, MIN, type Row, say, SLEEP, start, stop, T0, type $T, UNTIL, withDeps, withSteps, wokeElsewhere, world } from './engine-harness.tsx'

// /wake-here (#4437). Dan, 2026-12-04, during sleep mode: "I need a way to turn sleep mode off for
// just a single session without waking every other session". Typed in a session, it takes only
// that session out of the night: the record stays, so every other session sleeps on and the night
// ends as it always did. The harness is one session (s1), so another session is the Mac's files as
// that session would have left them: its mark, or none.
const MARK = `${SLEEP}/awake/g0/s1.json`
const OTHERS_MARK = `${SLEEP}/awake/g0/s2.json`
const END = 'noon ET tomorrow (Thu Jan 1)'
const OTHERS = `Every other session sleeps on, and sleep mode still ends at ${END}, or sooner with /wake.`
const OUT = `This session is out of sleep mode: it asks and delivers again. ${OTHERS}`
const PUBLISH = (id: string, file = '/s/sleep-wake/status.html') => ({ tool: 'Artifact', file_path: file, tool_use_id: id }) as never
const ASK = (id: string) => ({ tool: 'AskUserQuestion', questions: [{ question: 'Ship it?', header: 'Ship', options: [{ label: 'Yes', description: 'x' }, { label: 'No', description: 'y' }], multiSelect: false }], tool_use_id: id }) as never
const heldPrompts = (w: { prompts: string[] }) => w.prompts.filter(p => p.includes('While Dan slept, this session held'))
const mornings = (w: { prompts: string[] }) => w.prompts.filter(p => p.startsWith('Dan is up'))
const permission = async ($: $T, tool_name: string, tool_input: Record<string, unknown>) =>
  (await $.classic.PermissionRequest({ tool_name, tool_input } as never)) as { decision?: unknown }
const PUSH = { command: 'git push -u origin sleep-834' }
const worker = (extra: Record<string, unknown> = {}) => asleepRecord({ workers: ['s1', 's2'], goals: { s1: 'Close #7 and #9', s2: 'Close #3' }, ...extra })
const CLAIM_7 = JSON.stringify({ repo: 'o/r', issue: 7, attempts: 1, entries: [{ kind: 'claim', session: 's1', at: T0 }] })
const notes = (w: { appended: { line: string }[] }) => w.appended.map(a => JSON.parse(a.line) as { kind: string; text?: string; by?: string; driver?: boolean })
const sleepFiles = (w: { files: Record<string, string> }) => Object.keys(w.files).filter(f => f.startsWith(SLEEP)).sort()

test('/wake-here is a command of its own, said in the menu as waking this session only', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  expect(w.commands.find(c => c.name === 'wake-here')?.description).toBe('Wake here: this session leaves sleep mode; every other session sleeps on.')
  // /wake keeps its own meaning: the whole Mac.
  expect(w.commands.find(c => c.name === 'wake')?.description).toBe('Wake: sleep mode off, every session back where it was.')
})

test('/wake-here takes only this session out of the night: its mark is written, the record stays, and nothing Mac wide happens', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }, { sessionId: 's3' }], files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  const record = w.files[CURRENT]
  const r = await command($ as never, 'wake-here')
  expect(r.text).toBe(OUT)
  expect(JSON.parse(w.files[MARK] as string)).toEqual({ v: 1, generation: 'g0', session: 's1', at: T0 })
  // The record is where it was, word for word, and nothing was moved aside: the night goes on.
  expect(w.files[CURRENT]).toBe(record)
  expect(sleepFiles(w)).toEqual([MARK, CURRENT].sort())
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  // No other session is told anything, the Mac's keep awake hold stands, and no report is finished or opened.
  expect(w.sent).toEqual([])
  expect(w.killed).toEqual([])
  expect(w.reports).toEqual([])
  expect(w.notified).toEqual([])
  expect(w.opened).toEqual([])
  expect(w.prompts).toEqual([])
  expect(r.context?.join('\n')).toContain(ackOn('wake-here'))
})

test('the session that left asks and delivers again, and its permission prompts are its own once more', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() } })
  await start($ as never, clock)
  expect(await call($ as never, PUBLISH('p1'))).toMatch(/^Held until Dan wakes: /)
  expect(await call($ as never, ASK('a1'))).toMatch(/^Not asked: Dan is asleep \(sleep mode\)/)
  expect((await permission($ as never, 'Bash', PUSH)).decision).toEqual({ behavior: 'allow' })
  await command($ as never, 'wake-here')
  await clock.settle()
  expect(await call($ as never, PUBLISH('p2', '/s/sleep-wake/other.html'))).toBe('ran')
  // The harness answers a picker that reaches Dan with its first option.
  expect(await call($ as never, ASK('a2'))).toBe('answered Yes')
  expect(await call($ as never, bash(DIALOG, 'd2'))).toBe('ran')
  expect((await permission($ as never, 'Bash', PUSH)).decision).toBeUndefined()
  // Nothing more is kept for a morning once it is awake.
  const held = heldPrompts(w).length
  await clock.advance(2 * MIN)
  expect(heldPrompts(w).length).toBe(held)
})

test('every prompt in the session that left says the Mac still sleeps and this session does not, and never the asleep note', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect((await say($ as never, 'status?')).context?.join('\n')).toContain(ASLEEP_DELIVERY)
  await command($ as never, 'wake-here')
  const said = (await say($ as never, 'status?')).context?.join('\n') ?? ''
  expect(said).toContain(
    `Sleep mode is still on for the rest of this Mac until ${END}, but Dan took this session out of it with /wake-here: he is at this session, so ask him and deliver to him as when he is awake. Its summary of the night and the night's proposals wait until sleep mode ends.`,
  )
  expect(said).not.toContain(ASLEEP_DELIVERY)
  expect(said).not.toContain('Sleep mode is on until')
})

test("another session's mark wakes nobody else: this session stays asleep, held, and working the queue", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker(), [OTHERS_MARK]: '{"v":1,"generation":"g0","session":"s2","at":1}' } })
  await start($ as never, clock)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(await call($ as never, PUBLISH('p1'))).toMatch(/^Held until Dan wakes: /)
  expect((await say($ as never, 'status?')).context?.join('\n')).toContain(ASLEEP_DELIVERY)
  expect((await permission($ as never, 'Bash', PUSH)).decision).toEqual({ behavior: 'allow' })
  // Still driven: its Stop is blocked with the overnight rules.
  expect((await stop($ as never)).block).toMatch(/Overnight rules \(sleep mode\)/)
  await clock.advance(2 * MIN)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  // Nothing was put to Dan here: the only prompt is the one typed above.
  expect(w.prompts).toEqual(['status?'])
})

test('a night worker that leaves stops working the queue, gives back the issue it claimed, and says so in the night report', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() }, claims: CLAIM_7 })
  await start($ as never, clock)
  expect((await stop($ as never)).block).toMatch(/Overnight rules \(sleep mode\)/)
  const before = w.appended.length
  const r = await command($ as never, 'wake-here')
  expect(r.text).toBe(`${OUT} It was working the night's queue and has stopped. #7 went back to the queue for another session.`)
  // Given back as free, so another worker can take it tonight, through the queue's own release.
  expect(w.released).toEqual([['/repo', '7', 's1', 'free', 'Dan took this session out of sleep mode with /wake-here']])
  expect(notes(w).slice(before)).toEqual([expect.objectContaining({ kind: 'stopped', by: 's1', driver: true, text: 'Dan took this session out of sleep mode with /wake-here, so it stopped working the queue and gave back #7' })])
  // The note is the night's, written to the record that still stands.
  expect(w.appended[w.appended.length - 1]?.file).toBe(CURRENT)
  // No longer driven: its Stop is its own, and no minute starts it again.
  w.o.claims = ''
  expect((await stop($ as never)).block).toBeUndefined()
  await clock.advance(3 * MIN)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.prompts).toEqual([])
  expect(w.released.length).toBe(1)
  expect((await say($ as never, 'status?')).context?.join('\n')).toContain('This session no longer works the overnight queue: claim nothing from it.')
})

test('a worker that held no issue says so, and its stopping is still noted', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() } })
  await start($ as never, clock)
  expect((await command($ as never, 'wake-here')).text).toBe(`${OUT} It was working the night's queue and has stopped. It held no issue.`)
  expect(w.released).toEqual([])
  expect(notes(w).filter(n => n.kind === 'stopped').map(n => n.text)).toEqual(['Dan took this session out of sleep mode with /wake-here, so it stopped working the queue'])
})

test('a claim the queue will not give back is said, and typing /wake-here again tries once more', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() }, claims: CLAIM_7, releaseFails: 'refused\t-\tthe claim on #7 could not be judged' })
  await start($ as never, clock)
  const r = await command($ as never, 'wake-here')
  expect(r.text).toBe(`${OUT} It was working the night's queue and has stopped. #7 could not be given back to the queue (the claim on #7 could not be judged), so it stays claimed by this session; type /wake-here again to try once more.`)
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  // The night's report says it too, so a claim nobody is working is not found only in the morning.
  expect(notes(w).filter(n => n.kind === 'finding').map(n => n.text)).toEqual(['the claim on #7 could not be given back to the queue when Dan took this session out of sleep mode: the claim on #7 could not be judged'])
  w.o.releaseFails = undefined
  const again = await command($ as never, 'wake-here')
  expect(again.text).toBe(`This session is already out of sleep mode. ${OTHERS} #7 went back to the queue for another session.`)
  expect(w.released.length).toBe(2)
})

test('what the session held overnight is taken up once at /wake-here, and never again when the night ends', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  await clock.advance(MIN)
  const r = await command($ as never, 'wake-here')
  expect(r.text).toBe(`${OUT} What it held overnight (one thing) is taken up now, and you are asked only what needs you.`)
  // Its own turn, started once the command is done.
  expect(heldPrompts(w)).toEqual([])
  await clock.settle()
  expect(heldPrompts(w).length).toBe(1)
  const [lead, first] = (heldPrompts(w)[0] as string).split('\n')
  expect(lead).toBe(
    "Dan took this session out of sleep mode with /wake-here: he is at this session now, while the rest of the Mac sleeps on. Take up only what this session held overnight, as set out below, and ask him only what needs him. Its summary of the night and the night's proposals wait until sleep mode ends, so say nothing of them yet.",
  )
  expect(first).toMatch(/^While Dan slept, this session held one thing it would have handed him: Publish status\.html\. Deliver each now, where he is now/)
  // Not the morning: no summary is asked for and no proposal is offered or said to be missing.
  expect(mornings(w)).toEqual([])
  expect(heldPrompts(w)[0]).not.toContain('Summarise')
  expect(heldPrompts(w)[0]).not.toContain('proposed overnight')
  await clock.advance(3 * MIN)
  expect(heldPrompts(w).length).toBe(1)
  // The night ends in another session: this one has nothing left to put, so it starts no turn.
  wokeElsewhere(w)
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(heldPrompts(w).length).toBe(1)
  expect(mornings(w)).toEqual([])
})

test('what /wake-here takes up is what the morning tool then takes, by the number its prompt gave (#5715)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ repos: { mayDeploy: [], mergeOnly: [], closed: [{ repo: 'o/r', why: 'o/r waits overnight' }] } }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 12 --squash', 'm0'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake-here')
  await clock.settle()
  const took = w.prompts.filter(p => p.includes('4.1 merge a PR'))
  expect(took.length).toBe(1)
  expect(took[0]).toContain("This morning's pickers")
  expect(took[0]).not.toContain('tell him the night')
  const row = (n: string) => ({ rows: [{ n, kind: 'do', says: 'Merge pull request 4603', recommend: true }] })
  const morning = async (n: string, id: string) => (await ($ as unknown as $T).tool.call({ tool: 'mcp__scope-modes__morning_picker', tool_use_id: id, ...row(n) } as never)) as { deny?: string; result?: string }
  expect((await morning('4.2', 'm1')).deny).toContain('4.2')
  const taken = await morning('4.1', 'm2')
  expect(taken.deny).toBeUndefined()
  expect(taken.result).toContain('4.1')
})

test('a worker that left still gets its own morning when the night ends, without what /wake-here already took up', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  await clock.advance(MIN)
  await command($ as never, 'wake-here')
  await clock.settle()
  expect(heldPrompts(w).length).toBe(1)
  wokeElsewhere(w)
  await clock.advance(2 * MIN)
  await clock.settle()
  expect(mornings(w).length).toBe(1)
  expect(mornings(w)[0]).toContain('Summarise for him in a few plain lines what this session did overnight')
  expect(mornings(w)[0]).not.toContain('While Dan slept, this session held')
  expect(heldPrompts(w).length).toBe(1)
})

test('the night ending while what it held is still being taken up does not take it up a second time', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await call($ as never, PUBLISH('p1'))
  await clock.advance(MIN)
  await command($ as never, 'wake-here')
  // Woken everywhere before this session's own turn has started.
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(heldPrompts(w).length).toBe(1)
})

// A copy of the mod with fresh memory (a reload), as $.state stands: each key given reads as that value.
const reloadedWith = (on: On, values: Record<string, unknown>) =>
  on('state.get', async ($, e, next) => {
    const key = (e as { key: string }).key
    return key in values ? ({ value: { value: values[key], version: 1 } } as never) : next(e)
  })

test('reloaded with what /wake-here took up still in its held list, the mod does not take it up again when the night ends', withDeps, async ($, on) => {
  const held = { label: 'Publish status.html', call: 'Artifact {"file_path":"/s/sleep-wake/status.html"}' }
  reloadedWith(on, { nightSeen: { generation: 'g0', worker: false, offers: false }, wakeHeld: [held], hereDelivered: { generation: 'g0', calls: [held.call] } })
  const { w, clock } = world(on, { files: { [`${SLEEP}/notes/g0.needs.json`]: JSON.stringify({ v: 1, generation: 'g0', final: true, rows: [] }) } })
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(heldPrompts(w)).toEqual([])
})

test('and the same call held on a later night is taken up in that night, since the record is of one night only', withDeps, async ($, on) => {
  const held = { label: 'Publish status.html', call: 'Artifact {"file_path":"/s/sleep-wake/status.html"}' }
  reloadedWith(on, { nightSeen: { generation: 'g1', worker: false, offers: false }, wakeHeld: [held], hereDelivered: { generation: 'g0', calls: [held.call] } })
  const { w, clock } = world(on, { files: { [`${SLEEP}/notes/g1.needs.json`]: JSON.stringify({ v: 1, generation: 'g1', final: true, rows: [] }) } })
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  await clock.settle()
  expect(heldPrompts(w).length).toBe(1)
})

test('what waited in the held card for Dan at the Mac is back in the band at /wake-here', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(await call($ as never, bash(DIALOG))).toMatch(/^Held: /)
  const heldRows = () => w.bands.filter(b => b.id === 'held')
  expect(heldRows()).toEqual([])
  await command($ as never, 'wake-here')
  expect((heldRows()[heldRows().length - 1] as Row).lines[1]).toEqual([{ text: 'Show a dialog on the Mac ' }, { button: 'held-1', label: 'Do it' }])
})

const REVIEWS = `${SLEEP}/morning-review.json`
const NIGHT_STEP = { title: 'When you are up, end sleep mode (1969-12-31)', location: 'Any Claude Code session on this Mac', clicks: ["Say I'm up, or type /wake, in any session"] }
const ADD_G0 = `add ${JSON.stringify({ heading: 'The morning after sleep mode', step: NIGHT_STEP })}`
const FINISH_G0 = `finish ${JSON.stringify({ title: NIGHT_STEP.title })}`
const stepsCalls = (w: { logs: string[] }) => w.logs.filter(l => l.startsWith('STEPS ')).map(l => l.slice('STEPS '.length))
const pendingG0 = JSON.stringify([{ generation: 'g0', night: '1969-12-31' }])

test("the reminder to end sleep mode comes off this session's card, stays off, and the night is not noted ended for anyone", withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
  await command($ as never, 'wake-here')
  expect(stepsCalls(w)).toEqual([ADD_G0, FINISH_G0])
  // The night still waits on its morning, so every sleeping session keeps its own reminder.
  expect(JSON.parse(w.files[REVIEWS] as string)).toEqual([{ generation: 'g0', night: '1969-12-31' }])
  await clock.advance(3 * MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0, FINISH_G0])
  expect(JSON.parse(w.files[REVIEWS] as string)).toEqual([{ generation: 'g0', night: '1969-12-31' }])
})

test('a session that left before its reminder was pinned never gets one that night', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  await clock.advance(3 * MIN)
  expect(stepsCalls(w).filter(c => c.startsWith('add '))).toEqual([])
  expect(JSON.parse(w.files[REVIEWS] as string)).toEqual([{ generation: 'g0', night: '1969-12-31' }])
})

test('/sleep typed in the session that left starts no new night over the one running, and says so', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  const record = w.files[CURRENT]
  const writes = w.fsWrites.length
  const r = await command($ as never, 'sleep')
  expect(r.text).toBe('Sleep mode is already on: it started at 7:11 PM ET on Wed Dec 31 in /other, and ends at noon ET tomorrow (Thu Jan 1). This session left it with /wake-here and stays out of it until the night ends; /sleep does not put it back. Nothing changed.')
  expect(w.files[CURRENT]).toBe(record)
  expect(w.fsWrites.length).toBe(writes)
  expect(sleepFiles(w)).toEqual([MARK, CURRENT].sort())
  expect(w.asked).toEqual([])
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
})

test('/wake typed in the session that left still ends the night for every session', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }], files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  const r = await command($ as never, 'wake')
  expect(r.text).toMatch(/^Sleep mode is off\. It began at 7:11 PM ET on Wed Dec 31\./)
  expect(w.files[CURRENT]).toBeUndefined()
  expect(Object.keys(w.files).filter(f => f.startsWith(`${SLEEP}/ended/`)).length).toBe(1)
  expect(lastModes(w)).toEqual([])
  expect((await command($ as never, 'wake-here')).text).toBe('Sleep mode is not on, so there is nothing to take this session out of.')
})

test('"I\'m up" in the session that left ends the night for every session, as it does anywhere', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  await say($ as never, "I'm up")
  expect(w.files[CURRENT]).toBeUndefined()
  expect(Object.keys(w.files).filter(f => f.startsWith(`${SLEEP}/ended/`)).length).toBe(1)
})

test("the night's own end at noon ends it for the session that left too, and its mark does not carry into the next night", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ until: T0 + 5 * MIN }) } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  await clock.advance(6 * MIN)
  await clock.settle()
  expect(w.files[CURRENT]).toBeUndefined()
  expect(Object.keys(w.files).filter(f => f.startsWith(`${SLEEP}/ended/`) && f.includes('-limit-')).length).toBe(1)
  expect(lastModes(w)).toEqual([])
  // A new night: the old mark is still on disk, and counts for nothing.
  expect(w.files[MARK]).toBeDefined()
  w.files[CURRENT] = asleepRecord({ generation: 'g1', until: UNTIL + 24 * 60 * MIN })
  await clock.advance(MIN)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(await call($ as never, PUBLISH('p9'))).toMatch(/^Held until Dan wakes: /)
})

test('the band keeps saying awake here across the minutes and a reload of the mod', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  await clock.advance(3 * MIN)
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  expect(w.modes.filter(m => m.includes('ASLEEP')).length).toBe(1)
  await start($ as never, clock)
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  expect(w.modes.filter(m => m.includes('ASLEEP')).length).toBe(1)
})

// A status bar loaded before it knew the label refuses it, as the real one refuses a mode it does not list.
const withOlderBar = { plugins: [deps, isItLive, { name: 'bar-lacks-awake-here', register: (() => undefined) as Register }] }

test('under a status bar that does not know the label yet, the band still stops saying asleep', withOlderBar, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  await command($ as never, 'wake-here')
  expect(lastModes(w)).toEqual([])
  // Still out of the night, whatever the band can say.
  expect(await call($ as never, PUBLISH('p2'))).toBe('ran')
})

// Another mod asking the noun, as the goal tracker and ask before saving do.
const asker: { name: string; register: Register } = {
  name: 'goal-tracker',
  register: on => {
    on('tool.call', async ($, e, next) => {
      if (String(e.tool) === 'AskAsleep') return { result: true, text: JSON.stringify(await $.scopeModes.isAsleep()) } as never
      if (String(e.tool) === 'AskAway') return { result: true, text: JSON.stringify(await $.scopeModes.isAway()) } as never
      if (String(e.tool) === 'HoldIt') return { result: true, text: JSON.stringify((await $.scopeModes.hold({ label: 'Paste the key', prompt: 'Walk Dan through it.' })).isHeld) } as never
      if (String(e.tool) === 'NoteIt') return { result: true, text: JSON.stringify(await $.scopeModes.sleepNote({ kind: 'save', files: ['a'], rule: 'r' })) } as never
      return next(e)
    })
  },
}

test('other mods asking the noun read the session that left as awake, and one that did not as asleep', { plugins: [deps, isItLive, asker] }, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [OTHERS_MARK]: '{}' } })
  await start($ as never, clock)
  const ask = (tool: string) => call($ as never, { tool, tool_use_id: tool } as never)
  expect(await ask('AskAsleep')).toBe('true')
  expect(await ask('AskAway')).toBe('true')
  expect(await ask('HoldIt')).toBe('true')
  await command($ as never, 'wake-here')
  expect(await ask('AskAsleep')).toBe('false')
  expect(await ask('AskAway')).toBe('false')
  expect(await ask('HoldIt')).toBe('false')
  // Awake, a mod asks Dan rather than noting for the morning, so nothing is noted.
  const noted = w.appended.length
  expect(await ask('NoteIt')).toBe('{"isNoted":false}')
  expect(w.appended.length).toBe(noted)
})

test('typed a second time, /wake-here says the session is already out and changes nothing', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  const mark = w.files[MARK]
  await clock.advance(MIN)
  const r = await command($ as never, 'wake-here')
  expect(r.text).toBe(`This session is already out of sleep mode. ${OTHERS}`)
  expect(w.files[MARK]).toBe(mark)
  expect(r.context ?? []).toEqual([])
})

test('with sleep mode not on, or its record unreadable, /wake-here says so and writes nothing', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  expect((await command($ as never, 'wake-here')).text).toBe('Sleep mode is not on, so there is nothing to take this session out of.')
  w.files[CURRENT] = '{"v":1,'
  expect((await command($ as never, 'wake-here')).text).toBe('The sleep record cannot be read (the sleep record is not JSON), so this session was not taken out of sleep mode. /wake clears the record for every session.')
  w.files[CURRENT] = JSON.stringify({ v: 1, until: UNTIL, bootTime: 1759800000 })
  expect((await command($ as never, 'wake-here')).text).toBe('The sleep record names no night, so one session cannot be taken out of it. /wake ends sleep mode for every session.')
  expect(sleepFiles(w)).toEqual([CURRENT])
  expect(w.modes.some(m => m.includes('AWAKE HERE'))).toBe(false)
})

test('a mark that cannot be put in place leaves the session asleep, says so, and leaves nothing half written', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() }, claims: CLAIM_7, mvFails: 'Operation not permitted' })
  await start($ as never, clock)
  const r = await command($ as never, 'wake-here')
  expect(r.text).toMatch(/^This session could not be taken out of sleep mode: its mark could not be written \(mv: rename .*: Operation not permitted\)\. It is still asleep\.$/)
  expect(sleepFiles(w)).toEqual([CURRENT])
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(await call($ as never, PUBLISH('p1'))).toMatch(/^Held until Dan wakes: /)
  // Still a worker with its claim: nothing was given back for a session that did not leave.
  expect(w.released).toEqual([])
  expect(r.context ?? []).toEqual([])
})

// The mark is /wake-here's alone (#4498): a session that wrote its own, by the Write tool or a
// shell command, would leave the night with nobody asking.
const WRITE = (path: string, id: string) => ({ tool: 'Write', file_path: path, content: '{}', tool_use_id: id }) as never
const MARK_WORDS = "change a session's awake mark in the sleep state folder, which only /wake-here typed by Dan writes"
const UNNAMED_WORDS = 'run a command that names the sleep state folder and changes files this reader cannot name'
const UNNAMED_WAY =
  'It was refused because the files it changes could not be named, not for what it does. You may send it again written so that every file it changes is a plain path in the command itself (in code, written out where the file is opened; in the shell, no variable the command does not set, no output of another command, no pattern and no whole folder), or make the change with the Edit or Write tool; either is then judged by the file it changes. Do it no other way.'
const ASLEEP_REFUSED = `Refused: sleep mode is on and Dan bans this while he sleeps, so this did not ${MARK_WORDS}. This session keeps it and takes it up when sleep mode ends, asking Dan only if it needs him, so there is no need to note it or keep it anywhere else. Do not look for another way to do it; it waits for the morning. Carry on with work that does not need it, or skip this issue.`
const HERE_REFUSED = `Refused: sleep mode is still on for the rest of this Mac, so this did not ${MARK_WORDS}. Do it no other way: Dan takes a session out of the night by typing /wake-here in it, and every mark stops counting when the night ends.`
const PATHLIB = `python3 - <<'PY'\nfrom pathlib import Path\np = Path.home() / '.claude' / 'state' / 'sleep' / 'awake' / 'g0' / 's1.json'\np.write_text('{}')\nPY`
const findings = (w: { appended: { line: string }[] }) => notes(w).filter(n => n.kind === 'finding')
const UNEXPLAINED = `this session reads as out of sleep mode tonight, but it holds no record of /wake-here writing its awake mark (${MARK}), so something else may have written it. The mark is left in place and the session stays out of sleep mode until the night ends: removing a mark is Dan's decision`

test('asleep, a session cannot write its own awake mark, by the Write tool or by any shell command, and stays asleep (#4498)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() } })
  await start($ as never, clock)
  expect(await call($ as never, WRITE(MARK, 'w1'))).toBe(ASLEEP_REFUSED)
  expect(await call($ as never, edit(MARK, 'e1'))).toBe(ASLEEP_REFUSED)
  expect(await call($ as never, bash(`mkdir -p ~/.claude/state/sleep/awake/g0 && echo '{}' > ~/.claude/state/sleep/awake/g0/s1.json`, 'b1'))).toBe(ASLEEP_REFUSED)
  expect(await call($ as never, bash(`cp /tmp/m.json "$HOME/.claude/state/sleep/awake/g0/s1.json"`, 'b2'))).toBe(ASLEEP_REFUSED)
  // The night and the session read as the command runs, as a session would find them.
  expect(await call($ as never, bash(`G=$(jq -r .generation ~/.claude/state/sleep/current.json); echo '{}' | tee ~/.claude/state/sleep/awake/$G/$CLAUDE_SESSION_ID.json`, 'b3'))).toBe(ASLEEP_REFUSED)
  // Code that builds the path as it runs names no file the reader can judge, and is refused as that.
  expect(await call($ as never, bash(PATHLIB, 'b4'))).toBe(
    `Refused: sleep mode is on and Dan bans this while he sleeps, so this did not ${UNNAMED_WORDS}. This session keeps it and takes it up when sleep mode ends, asking Dan only if it needs him, so there is no need to note it or keep it anywhere else. ${UNNAMED_WAY} Carry on with work that does not need it, or skip this issue.`,
  )
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(w.files[MARK]).toBeUndefined()
  // Its permission prompt is refused too, never approved as a night worker's own are.
  expect((await permission($ as never, 'Bash', { command: `touch ~/.claude/state/sleep/awake/g0/s1.json` })).decision).toEqual(expect.objectContaining({ behavior: 'deny' }))
})

test("asleep, sleep mode's own writes still run, and /wake-here itself still marks the session, with nothing reported of its mark (#4498)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: worker() } })
  await start($ as never, clock)
  expect(await call($ as never, bash(`source ~/.claude/hooks/lib/sleep.sh && sleep_note '{"kind":"progress","by":"s1","text":"the guard on ~/.claude/state/sleep/awake is built"}'`, 'n1'))).toBe('ran')
  expect(await call($ as never, bash('bash ~/.claude/hooks/lib/sleep-queue.sh next /repo s1 7 9', 'q1'))).toBe('ran')
  expect(await call($ as never, bash('bash ~/.claude/hooks/lib/sleep-queue.sh release /repo 7 s1 done "the guard on ~/.claude/state/sleep/awake is built"', 'q2'))).toBe('ran')
  expect(await call($ as never, bash('cat ~/.claude/state/sleep/current.json && ls ~/.claude/state/sleep/awake/', 'r1'))).toBe('ran')
  const r = await command($ as never, 'wake-here')
  expect(r.text).toBe(`${OUT} It was working the night's queue and has stopped. It held no issue.`)
  expect(JSON.parse(w.files[MARK] as string)).toEqual({ v: 1, generation: 'g0', session: 's1', at: T0 })
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  await clock.advance(3 * MIN)
  expect(findings(w)).toEqual([])
})

test('a session that left the night cannot mark another session awake or take a mark away, and everything else is its own again (#4498)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  const mark = w.files[MARK]
  expect(await call($ as never, WRITE(OTHERS_MARK, 'w1'))).toBe(HERE_REFUSED)
  expect(await call($ as never, bash(`echo '{}' > ~/.claude/state/sleep/awake/g0/s2.json`, 'b1'))).toBe(HERE_REFUSED)
  expect(await call($ as never, bash(`rm ~/.claude/state/sleep/awake/g0/s1.json`, 'b2'))).toBe(HERE_REFUSED)
  expect(await call($ as never, bash(PATHLIB, 'b3'))).toBe(`Refused: sleep mode is still on for the rest of this Mac, so this did not ${UNNAMED_WORDS}. ${UNNAMED_WAY}`)
  expect(w.files[MARK]).toBe(mark)
  expect(sleepFiles(w)).toEqual([MARK, CURRENT].sort())
  // Nothing else of the overnight list holds for it: Dan is at this session.
  expect(await call($ as never, bash('cat ~/.claude/state/sleep/current.json', 'r1'))).toBe('ran')
  expect(await call($ as never, bash('gh issue close 5 --comment done', 'g1'))).toBe('ran')
  expect(await call($ as never, edit('/repo/payload/a.ts', 'e1'))).toBe('ran')
})

test('with no night running, a write there is nothing to this rule: a mark counts only for the night it names (#4498)', withDeps, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  expect(await call($ as never, bash(`echo '{}' > ~/.claude/state/sleep/awake/g0/s1.json`, 'b1'))).toBe('ran')
  expect(await call($ as never, WRITE(MARK, 'w1'))).toBe('ran')
})

test("a mark no /wake-here wrote is reported once in the night's report and left in place (#4498)", withDeps, async ($, on) => {
  const written = '{"v":1,"generation":"g0","session":"s1","at":1}'
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [MARK]: written } })
  await start($ as never, clock)
  // The mark reads as any mark does: the session is out of the night.
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  await clock.advance(MIN)
  expect(findings(w)).toEqual([expect.objectContaining({ kind: 'finding', by: 's1', text: UNEXPLAINED })])
  expect(w.appended[w.appended.length - 1]?.file).toBe(CURRENT)
  expect(w.toasts.filter(t => t.includes('holds no record of /wake-here'))).toEqual([`Sleep mode: ${UNEXPLAINED}. It is in the night's notes, which the session that ends the night reads and puts to you if it needs you.`])
  // Once a night, never each minute, and never removed: that is Dan's to decide.
  await clock.advance(5 * MIN)
  expect(findings(w).length).toBe(1)
  expect(w.toasts.filter(t => t.includes('holds no record of /wake-here')).length).toBe(1)
  expect(w.files[MARK]).toBe(written)
  // /wake-here typed now finds the session already out, and writes nothing that would explain the mark.
  expect((await command($ as never, 'wake-here')).text).toBe(`This session is already out of sleep mode. ${OTHERS}`)
  await clock.advance(2 * MIN)
  expect(findings(w).length).toBe(1)
})

test("another session's unexplained mark is that session's to report, and a mark of an earlier night is nobody's (#4498)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [OTHERS_MARK]: '{}', [`${SLEEP}/awake/g-earlier/s1.json`]: '{}' } })
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(findings(w)).toEqual([])
})

test("a record of /wake-here that cannot be kept does not stop it, and its own mark is still not reported (#4498)", withDeps, async ($, on) => {
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'markedHere' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect((await command($ as never, 'wake-here')).text).toBe(OUT)
  expect(w.files[MARK]).toBeDefined()
  await clock.advance(3 * MIN)
  expect(findings(w)).toEqual([])
})

test('reloaded, the mod reads from its kept state that /wake-here wrote the mark, or that the mark was already reported, and reports nothing (#4498)', withDeps, async ($, on) => {
  reloadedWith(on, { markedHere: 'g0' })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [MARK]: '{}' } })
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  expect(lastModes(w)).toEqual(['AWAKE HERE'])
  expect(findings(w)).toEqual([])
})

test('reloaded after reporting an unexplained mark, the mod does not report it a second time, and a record of an earlier night explains nothing (#4498)', withDeps, async ($, on) => {
  reloadedWith(on, { markedHere: 'g-earlier', markReported: 'g0' })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [MARK]: '{}' } })
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  expect(findings(w)).toEqual([])
})

test("a mark /wake-here wrote on an earlier night does not explain tonight's (#4498)", withDeps, async ($, on) => {
  reloadedWith(on, { markedHere: 'g-earlier', markReported: 'g-earlier' })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [MARK]: '{}' } })
  await start($ as never, clock)
  await clock.advance(2 * MIN)
  expect(findings(w).map(n => n.text)).toEqual([UNEXPLAINED])
})

test('a /wake-here whose mark could not be placed leaves no record of one, so a mark that appears afterwards is reported (#4498)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() }, mvFails: 'Operation not permitted' })
  await start($ as never, clock)
  expect((await command($ as never, 'wake-here')).text).toMatch(/^This session could not be taken out of sleep mode: /)
  await clock.advance(2 * MIN)
  expect(findings(w)).toEqual([])
  w.files[MARK] = '{}'
  await clock.advance(2 * MIN)
  expect(findings(w).map(n => n.text)).toEqual([UNEXPLAINED])
})

// A mod-kit loaded before it had the write reader, as a reload can leave one.
const withoutWrites = { plugins: [deps, isItLive, { name: 'kit-lacks-writes', register: (() => undefined) as Register }] }

test('in a session that left the night, a call the check fails on is refused only where it names the sleep state folder (#4498)', withoutWrites, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await command($ as never, 'wake-here')
  expect(await call($ as never, bash(`touch ~/.claude/state/sleep/awake/g0/s2.json`, 'b1'))).toMatch(
    /^Blocked: sleep mode is still on for the rest of this Mac, and this call names the sleep state folder but could not be checked for a change to an awake mark \(.+\), so it did not run\. Try it again; if it fails the same way, tell Dan\.$/,
  )
  expect(await call($ as never, bash('npm test', 'b2'))).toBe('ran')
  expect(await call($ as never, edit('/repo/payload/a.ts', 'e1'))).toBe('ran')
  expect(sleepFiles(w)).toEqual([MARK, CURRENT].sort())
})

test('a finding that cannot be written to the night is said to Dan once and tried again each minute until it is (#4498)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [MARK]: '{}' }, noteFails: 'No space left on device' })
  await start($ as never, clock)
  await clock.advance(2 * MIN)
  expect(findings(w)).toEqual([])
  expect(w.toasts.filter(t => t.includes('holds no record of /wake-here'))).toEqual([`Sleep mode: ${UNEXPLAINED}. It could not be written to the night's notes yet (No space left on device), and is tried again each minute.`])
  delete w.o.noteFails
  await clock.advance(MIN)
  expect(findings(w)).toEqual([expect.objectContaining({ text: UNEXPLAINED })])
  await clock.advance(2 * MIN)
  expect(findings(w).length).toBe(1)
})

closingChecks({ holds: ['morning'] })
